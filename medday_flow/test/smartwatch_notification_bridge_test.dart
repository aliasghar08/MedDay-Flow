import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/services/native_siri_service.dart';
import 'package:medday_flow/utils/alarm_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const testChannel = MethodChannel('daily_planner/native_siri_test_watch');

  setUp(() {
    NativeSiriService.isTesting = true;
    NativeSiriService.channel = testChannel;
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(testChannel, null);
    NativeSiriService.isTesting = false;
  });

  group('Smartwatch & Wearable Notification Bridge', () {
    test(
        'watch-triggered TAKE_DOSE_ACTION drains and reconciles cleanly without duplicates',
        () async {
      final loggedMedIds = <String>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        if (call.method == 'drainPendingSiriActions') {
          return [
            {
              'actionType': 'TAKE_DOSE_ACTION',
              'medicationId': 'med_atorvastatin',
              'medicationName': 'Atorvastatin',
              'timestamp': '2026-12-03T08:00:00.000',
            },
            // Duplicate rapid tap on watch
            {
              'actionType': 'TAKE_DOSE_ACTION',
              'medicationId': 'med_atorvastatin',
              'medicationName': 'Atorvastatin',
              'timestamp': '2026-12-03T08:00:02.000',
            },
            // Test watch notification tap should be ignored
            {
              'actionType': 'TAKE_DOSE_ACTION',
              'medicationId': 'test_watch_med',
              'medicationName': 'Test Medication',
              'timestamp': '2026-12-03T08:01:00.000',
            },
          ];
        }
        return null;
      });

      final count = await NativeSiriService.processDrainedActions(
        isDoseAlreadyTaken: (medId) => loggedMedIds.contains(medId),
        onDoseAction: (medId, action, ts) async {
          expect(action, 'take');
          loggedMedIds.add(medId);
        },
        onTaskAdded: (_) async {},
      );

      expect(count, 1);
      expect(loggedMedIds, ['med_atorvastatin']);
    });

    test(
        'smartwatchCompactAlerts formats concise <MedName> • <Dosage> strings under 36 characters',
        () {
      final standard = NativeAlarmHelper.formatMedicationNotificationTitle(
        medicationName: 'Atorvastatin',
        dosage: 20,
        unit: 'mg',
        compact: false,
      );
      expect(standard, '💊 Time for Atorvastatin');

      final compactShort = NativeAlarmHelper.formatMedicationNotificationTitle(
        medicationName: 'Atorvastatin',
        dosage: 20,
        unit: 'mg',
        compact: true,
      );
      expect(compactShort, '💊 Atorvastatin • 20 mg');
      expect(compactShort.length, lessThanOrEqualTo(36));

      final compactLong = NativeAlarmHelper.formatMedicationNotificationTitle(
        medicationName: 'Amoxicillin Clavulanate Potassium Extended Release',
        dosage: 875,
        unit: 'mg',
        compact: true,
      );
      expect(compactLong.length, lessThanOrEqualTo(36));
      expect(compactLong, endsWith('• 875 mg'));
      expect(compactLong, startsWith('💊 '));
    });

    test(
        'sendTestWatchNotification handles platform channel calls and errors safely',
        () async {
      String? invokedMethod;
      Map<dynamic, dynamic>? invokedArgs;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        invokedMethod = call.method;
        invokedArgs = call.arguments as Map<dynamic, dynamic>?;
        return true;
      });

      final ok = await NativeSiriService.sendTestWatchNotification();
      expect(ok, isTrue);
      expect(invokedMethod, 'sendTestWatchNotification');
      expect(invokedArgs?['medicationId'], 'test_watch_med');

      // MissingPluginException / error fallback should return false without throwing
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, null);
      final fallback = await NativeSiriService.sendTestWatchNotification();
      expect(fallback, isFalse);

      // Non-supported platform check
      NativeSiriService.isTesting = false;
      final unsupported = await NativeSiriService.sendTestWatchNotification();
      expect(unsupported, isFalse);
    });
  });
}
