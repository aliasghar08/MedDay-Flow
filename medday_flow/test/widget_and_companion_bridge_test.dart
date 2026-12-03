import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/services/native_siri_service.dart';
import 'package:medday_flow/utils/alarm_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const testChannel = MethodChannel('daily_planner/native_siri_phase2_test');

  setUp(() {
    NativeSiriService.isTesting = true;
    NativeSiriService.channel = testChannel;
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(testChannel, null);
    NativeSiriService.isTesting = false;
  });

  group('Phase 2: Smartwatch, App Group Widget & Companion Bridge', () {
    test(
        'watch-triggered TAKE_DOSE_ACTION pending queue logs dose without duplicates',
        () async {
      final logged = <String>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        if (call.method == 'drainPendingSiriActions') {
          return [
            {
              'actionType': 'TAKE_DOSE_ACTION',
              'medicationId': 'med_lisinopril',
              'medicationName': 'Lisinopril',
              'timestamp': '2026-12-03T09:00:00.000',
            },
            {
              'actionType': 'TAKE_DOSE_ACTION',
              'medicationId': 'med_lisinopril',
              'medicationName': 'Lisinopril',
              'timestamp': '2026-12-03T09:00:01.000',
            },
          ];
        }
        return null;
      });

      final count = await NativeSiriService.processDrainedActions(
        isDoseAlreadyTaken: (medId) => logged.contains(medId),
        onDoseAction: (medId, action, _) async {
          expect(action, 'take');
          logged.add(medId);
        },
        onTaskAdded: (_) async {},
      );

      expect(count, 1);
      expect(logged, ['med_lisinopril']);
    });

    test(
        'smartwatchCompactAlerts formats concise <MedName> • <Dosage> under 36 chars',
        () {
      final compact = NativeAlarmHelper.formatMedicationNotificationTitle(
        medicationName: 'Atorvastatin Calcium',
        dosage: 20,
        unit: 'mg',
        compact: true,
      );
      expect(compact, '💊 Atorvastatin Calcium • 20 mg');
      expect(compact.length, lessThanOrEqualTo(36));

      final veryLong = NativeAlarmHelper.formatMedicationNotificationTitle(
        medicationName: 'Piperacillin Tazobactam Sodium Intravenous',
        dosage: 4500,
        unit: 'mg',
        compact: true,
      );
      expect(veryLong.length, lessThanOrEqualTo(36));
      expect(veryLong, endsWith('• 4500 mg'));
    });

    test(
        'App Group snapshot payload serialization and maskWidgetMedNames privacy masking',
        () async {
      Map<dynamic, dynamic>? syncedArgs;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        if (call.method == 'syncSiriSnapshot') {
          syncedArgs = call.arguments as Map<dynamic, dynamic>?;
          return true;
        }
        return null;
      });

      final ok = await NativeSiriService.syncSnapshot(
        dueNextId: 'med_1',
        dueNextName: 'Sertraline',
        dueNextDosage: '50 mg',
        dueNextTime: '8:00 AM',
        dueNextColor: '#2563EB',
        dueNextShape: 'oval',
        remainingCount: 2,
        takenCount: 1,
        totalCount: 3,
        adherenceRate: 0.33,
        maskWidgetMedNames: true,
      );

      expect(ok, isTrue);
      expect(syncedArgs?['appGroupId'], NativeSiriService.appGroupIdentifier);
      expect(syncedArgs?['dueNextName'], 'Sertraline');
      expect(syncedArgs?['dueNextShape'], 'oval');
      expect(syncedArgs?['maskWidgetMedNames'], isTrue);

      expect(
        NativeSiriService.formatLockScreenMedName(
          'Sertraline',
          maskWidgetMedNames: true,
        ),
        'Scheduled Medication',
      );
      expect(
        NativeSiriService.formatLockScreenMedName(
          'Sertraline',
          maskWidgetMedNames: false,
        ),
        'Sertraline',
      );
    });

    test(
        'sendTestWatchNotification handles platform channel calls and unsupported platforms safely',
        () async {
      String? method;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        method = call.method;
        return true;
      });

      expect(await NativeSiriService.sendTestWatchNotification(), isTrue);
      expect(method, 'sendTestWatchNotification');

      NativeSiriService.isTesting = false;
      expect(await NativeSiriService.sendTestWatchNotification(), isFalse);
    });
  });
}
