import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/providers/auth_provider.dart' as app_auth;
import 'package:medday_flow/providers/care_circle_provider.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/settings_provider.dart';
import 'package:medday_flow/providers/sync_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/providers/theme_provider.dart';
import 'package:medday_flow/screens/medication_list_page.dart';
import 'package:medday_flow/screens/settings.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/native_preferences_service.dart';
import 'package:medday_flow/services/neural_localization_service.dart';
import 'package:medday_flow/services/on_device_ml_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDownAll(() async {
    await OnDeviceMlService.disposeWorker();
  });

  group('MedDayTranslatorNet & Clinical Dosage Shield', () {
    test('translates core UI and clinical phrases across all 6 target languages', () async {
      const langs = ['es', 'fr', 'de', 'ar', 'ur', 'hi'];
      for (final lang in langs) {
        final single = await OnDeviceMlService.translateText('Medications', lang);
        expect(single.trim(), isNotEmpty);

        final batch = await OnDeviceMlService.translateBatch(
          const ['Home', 'Settings', 'Save', 'Today'],
          lang,
        );
        expect(batch.length, 4);
        for (final item in batch) {
          expect(item.trim(), isNotEmpty);
        }
      }
    });

    test('Placeholder & Clinical Dosage Shield preserves {count}, 20 mg, and 5 mL intact', () async {
      const source = 'Take 20 mg and 5 mL with {count} reminders at 8:00 AM';
      final shielded = NeuralLocalizationService.shieldClinicalTokens(source);
      expect(shielded.protectedTokens, contains('20 mg'));
      expect(shielded.protectedTokens, contains('5 mL'));
      expect(shielded.protectedTokens, contains('{count}'));
      expect(shielded.protectedTokens, contains('8:00 AM'));
      expect(shielded.maskedText, isNot(contains('20 mg')));
      expect(shielded.maskedText, isNot(contains('{count}')));

      for (final lang in ['es', 'fr', 'de', 'ar', 'ur', 'hi']) {
        final translated = await NeuralLocalizationService.instance
            .translateDynamicText(source, targetLangCode: lang);
        expect(translated, contains('20 mg'));
        expect(translated, contains('5 mL'));
        expect(translated, contains('{count}'));
        expect(translated, contains('8:00 AM'));
      }
    });

    test('setLanguageAndPreWarm populates synchronous translation table and RTL flag', () async {
      NativePreferencesService.setMockInitialValues({});
      final l10n = NeuralLocalizationService.instance;
      l10n.clearForTest();

      await l10n.setLanguageAndPreWarm('ar');
      expect(l10n.isRtl, isTrue);
      expect(l10n.translateSync('Home'), isNotEmpty);
      expect(l10n.translateSync('Medications'), isNotEmpty);

      await l10n.setLanguageAndPreWarm('es');
      expect(l10n.isRtl, isFalse);
      expect(l10n.translateSync('Settings'), isNotEmpty);
    });
  });

  group('LTR & RTL Compact 375x812 @ 1.3x Rendering', () {
    for (final code in ['de', 'es', 'ar', 'ur']) {
      testWidgets(
        'MedicationListPage & SettingsPage render with zero overflow in $code @ 375x812 1.3x',
        (tester) async {
          NativePreferencesService.setMockInitialValues({});
          tester.view.physicalSize = const Size(375, 812);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.runAsync(() async {
            await NeuralLocalizationService.instance.setLanguageAndPreWarm(code);
          });

          final settingsProvider = SettingsProvider();
          final medProvider = MedicationProvider();
          final themeProvider = ThemeProvider();
          final careCircleProvider = CareCircleProvider();
          final authProvider = app_auth.AuthProvider();
          final taskProvider = TaskProvider();
          final syncProvider = SyncProvider();

          Widget wrapWithProviders(Widget home) {
            return MultiProvider(
              providers: [
                ChangeNotifierProvider<app_auth.AuthProvider>.value(
                  value: authProvider,
                ),
                ChangeNotifierProvider<CareCircleProvider>.value(
                  value: careCircleProvider,
                ),
                ChangeNotifierProvider<SettingsProvider>.value(
                  value: settingsProvider,
                ),
                ChangeNotifierProvider<MedicationProvider>.value(
                  value: medProvider,
                ),
                ChangeNotifierProvider<ThemeProvider>.value(
                  value: themeProvider,
                ),
                ChangeNotifierProvider<TaskProvider>.value(
                  value: taskProvider,
                ),
                ChangeNotifierProvider<SyncProvider>.value(
                  value: syncProvider,
                ),
              ],
              child: MediaQuery(
                data: const MediaQueryData(
                  size: Size(375, 812),
                  textScaler: TextScaler.linear(1.3),
                ),
                child: MaterialApp(
                  locale: Locale(code),
                  supportedLocales: const [
                    Locale('en'),
                    Locale('es'),
                    Locale('fr'),
                    Locale('de'),
                    Locale('ar'),
                    Locale('ur'),
                    Locale('hi'),
                  ],
                  localizationsDelegates: const [
                    GlobalMaterialLocalizations.delegate,
                    GlobalWidgetsLocalizations.delegate,
                    GlobalCupertinoLocalizations.delegate,
                  ],
                  home: home,
                ),
              ),
            );
          }

          await tester.pumpWidget(wrapWithProviders(const MedicationListPage()));
          await tester.pump(const Duration(milliseconds: 50));
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(wrapWithProviders(const SettingsPage()));
          await tester.pump(const Duration(milliseconds: 50));
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
