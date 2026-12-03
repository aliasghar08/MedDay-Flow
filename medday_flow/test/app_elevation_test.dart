import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/providers/auth_provider.dart' as app_auth;
import 'package:medday_flow/providers/care_circle_provider.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/settings_provider.dart';
import 'package:medday_flow/providers/sync_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/providers/theme_provider.dart';
import 'package:medday_flow/screens/add_medication_page.dart';
import 'package:medday_flow/screens/care_circle_page.dart';
import 'package:medday_flow/screens/medication_detail_page.dart';
import 'package:medday_flow/screens/unified_insights_view.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/native_preferences_service.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/widgets/app_elevation.dart';
import 'package:medday_flow/widgets/premium_animations.dart';
import 'package:medday_flow/widgets/tapering_wizard_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppElevation 4-Tier System (Light & Dark)', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      for (final size in [
        const Size(320, 568),
        const Size(375, 812),
        const Size(430, 932),
      ]) {
        testWidgets(
          'renders all 4 tiers & TactilePressScale cleanly in ${brightness.name} at ${size.width.toInt()}x${size.height.toInt()}',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(() {
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });

            await tester.pumpWidget(
              MaterialApp(
                theme: ThemeData(brightness: brightness),
                home: Scaffold(
                  body: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const ElevatedSurface(
                        tier: ElevationTier.recessed,
                        padding: EdgeInsets.all(12),
                        child: Text('Tier 0 Recessed Completed Task'),
                      ),
                      const SizedBox(height: 12),
                      const ElevatedSurface(
                        tier: ElevationTier.card,
                        padding: EdgeInsets.all(14),
                        child: Text('Tier 1 Standard Content Card'),
                      ),
                      const SizedBox(height: 12),
                      TactilePressScale(
                        elevationTier: ElevationTier.hero,
                        accentColor: const Color(0xFF2563EB),
                        onTap: () {},
                        child: const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('Tier 2 Hero Interactive Card'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const ElevatedSurface(
                        tier: ElevationTier.floating,
                        isBottomDock: true,
                        padding: EdgeInsets.all(14),
                        child: Text('Tier 3 Floating Dock'),
                      ),
                    ],
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(find.text('Tier 0 Recessed Completed Task'), findsOneWidget);
            expect(find.text('Tier 1 Standard Content Card'), findsOneWidget);
            expect(find.text('Tier 2 Hero Interactive Card'), findsOneWidget);
            expect(find.text('Tier 3 Floating Dock'), findsOneWidget);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });

  group('Pass 2 Screen Elevation & Overflow Audit (Light & Dark)', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      for (final size in [
        const Size(320, 568),
        const Size(375, 812),
        const Size(430, 932),
      ]) {
        testWidgets(
          'MedicationDetailPage, AddMedicationPage, UnifiedInsightsView, CareCirclePage & TaperingWizardSheet render cleanly in ${brightness.name} @ ${size.width.toInt()}x${size.height.toInt()}',
          (tester) async {
            NativePreferencesService.setMockInitialValues({});
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(() {
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });

            final med = Medication(
              medicationId: 'elev_med_1',
              name: 'Herbessor',
              dosage: 90,
              unit: DosageUnit.mg,
              shape: 'round',
              color: '#2563EB',
              createdAt: DateTime(2026, 12, 1),
            );

            final authProv = app_auth.AuthProvider();
            final medProv = MedicationProvider();
            final taskProv = TaskProvider();
            final circleProv = CareCircleProvider();
            final settingsProv = SettingsProvider();
            final themeProv = ThemeProvider();
            final syncProv = SyncProvider();

            Widget wrap(Widget child) {
              return MultiProvider(
                providers: [
                  ChangeNotifierProvider<app_auth.AuthProvider>.value(value: authProv),
                  ChangeNotifierProvider<MedicationProvider>.value(value: medProv),
                  ChangeNotifierProvider<TaskProvider>.value(value: taskProv),
                  ChangeNotifierProvider<CareCircleProvider>.value(value: circleProv),
                  ChangeNotifierProvider<SettingsProvider>.value(value: settingsProv),
                  ChangeNotifierProvider<ThemeProvider>.value(value: themeProv),
                  ChangeNotifierProvider<SyncProvider>.value(value: syncProv),
                ],
                child: MaterialApp(
                  theme: ThemeData(brightness: brightness),
                  home: child,
                ),
              );
            }

            await tester.pumpWidget(wrap(MedicationDetailPage(medication: med)));
            await tester.pump(const Duration(milliseconds: 80));
            expect(tester.takeException(), isNull);

            await tester.pumpWidget(wrap(const AddMedicationPage()));
            await tester.pump(const Duration(milliseconds: 80));
            expect(tester.takeException(), isNull);

            await tester.pumpWidget(wrap(const UnifiedInsightsView()));
            await tester.pump(const Duration(milliseconds: 80));
            expect(tester.takeException(), isNull);

            await tester.pumpWidget(wrap(const CareCirclePage()));
            await tester.pump(const Duration(milliseconds: 80));
            expect(tester.takeException(), isNull);

            await tester.pumpWidget(
              wrap(
                Scaffold(
                  body: TaperingWizardSheet(
                    initialDose: 20,
                    unit: DosageUnit.mg,
                    onScheduleGenerated: (_) {},
                  ),
                ),
              ),
            );
            await tester.pump(const Duration(milliseconds: 80));
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });
}
