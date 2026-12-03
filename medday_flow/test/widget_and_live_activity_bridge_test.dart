import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/providers/care_circle_provider.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/screens/care_circle_page.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/medication_pdf_report_service.dart';
import 'package:medday_flow/services/native_siri_service.dart';
import 'package:medday_flow/utils/alarm_helper.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';
import 'package:medday_flow/widgets/tapering_wizard_sheet.dart';

class _UnlockedCareCircleProvider extends CareCircleProvider {
  @override
  bool get isLoading => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const testChannel = MethodChannel('daily_planner/native_siri_batch2_test');

  setUp(() {
    NativeSiriService.isTesting = true;
    NativeSiriService.channel = testChannel;
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(testChannel, null);
    NativeSiriService.isTesting = false;
  });

  group('Batch 2: Free Widgets, Live Activities, ANCS & Zero-Paywall Audit', () {
    test('App Group snapshot payload serialization and maskWidgetMedNames privacy masking', () async {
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
        dueNextId: 'med_batch2_1',
        dueNextName: 'Escitalopram',
        dueNextDosage: '10 mg',
        dueNextTime: '8:00 AM',
        dueNextColor: '#2563EB',
        dueNextShape: 'oval',
        remainingCount: 1,
        takenCount: 0,
        totalCount: 1,
        adherenceRate: 0.0,
        maskWidgetMedNames: true,
      );

      expect(ok, isTrue);
      expect(syncedArgs?['appGroupId'], 'group.com.dartnexuslab.meddayflow');
      expect(syncedArgs?['dueNextShape'], 'oval');
      expect(syncedArgs?['maskWidgetMedNames'], isTrue);
      expect(
        NativeSiriService.formatLockScreenMedName(
          'Escitalopram',
          maskWidgetMedNames: true,
        ),
        'Scheduled Medication',
      );
    });

    test('TAKE_DOSE_ACTION pending queue reconciles without duplicate dose logs', () async {
      final logged = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        if (call.method == 'drainPendingSiriActions') {
          return [
            {
              'actionType': 'TAKE_DOSE_ACTION',
              'medicationId': 'med_amox',
              'medicationName': 'Amoxicillin',
              'timestamp': '2026-12-03T08:00:00.000',
            },
            {
              'actionType': 'TAKE_DOSE_ACTION',
              'medicationId': 'med_amox',
              'medicationName': 'Amoxicillin',
              'timestamp': '2026-12-03T08:00:02.000',
            },
          ];
        }
        return null;
      });

      final processed = await NativeSiriService.processDrainedActions(
        isDoseAlreadyTaken: (medId) => logged.contains(medId),
        onDoseAction: (medId, action, _) async {
          expect(action, 'take');
          logged.add(medId);
        },
        onTaskAdded: (_) async {},
      );

      expect(processed, 1);
      expect(logged, ['med_amox']);
    });

    test('smartwatchCompactAlerts formats <MedName> • <Dosage> under 36 chars & sendTestWatchNotification works safely', () async {
      final title = NativeAlarmHelper.formatMedicationNotificationTitle(
        medicationName: 'Metformin Hydrochloride Extended Release',
        dosage: 500,
        unit: 'mg',
        compact: true,
      );
      expect(title.length, lessThanOrEqualTo(36));
      expect(title, startsWith('💊 '));
      expect(title, endsWith('• 500 mg'));

      String? invokedMethod;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        invokedMethod = call.method;
        return true;
      });

      final sent = await NativeSiriService.sendTestWatchNotification();
      expect(sent, isTrue);
      expect(invokedMethod, 'sendTestWatchNotification');
    });

    test('PDF Reports remain 100% free and generate bytes without paywall gates', () async {
      final now = DateTime.now();
      final med = Medication(
        medicationId: 'med_pdf_free',
        name: 'Lisinopril',
        dosage: 10,
        unit: DosageUnit.mg,
      );
      final sched = MedicationSchedule(
        scheduleId: 'sched_pdf_free',
        medication: med,
        startDate: now.subtract(const Duration(days: 3)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0)],
      );
      final intake = MedicationIntake(
        schedule: sched,
        scheduledTime: DateTime(now.year, now.month, now.day, 8, 0),
        actualTime: DateTime(now.year, now.month, now.day, 8, 5),
        status: IntakeStatus.taken,
        dosageTaken: 10,
      );

      final bytes = await MedicationPdfReportService.generatePdfDocument(
        medication: med,
        history: [intake],
        schedule: sched,
      );
      expect(bytes, isNotEmpty);
    });

    testWidgets('CareCirclePage and TaperingWizardSheet render completely unlocked with zero paywall prompts', (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 812));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final careProvider = _UnlockedCareCircleProvider();
      final medProvider = MedicationProvider();
      addTearDown(() {
        careProvider.dispose();
        medProvider.dispose();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CareCircleProvider>.value(
              value: careProvider,
            ),
            ChangeNotifierProvider<MedicationProvider>.value(
              value: medProvider,
            ),
          ],
          child: const MaterialApp(
            home: CareCirclePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(CareCirclePage), findsOneWidget);
      expect(find.text('Managed Dependents'), findsOneWidget);
      expect(find.textContaining('Upgrade to Pro'), findsNothing);
      expect(find.textContaining('Subscribe'), findsNothing);
      expect(find.textContaining('Paywall'), findsNothing);

      // Verify TaperingWizardSheet renders freely with zero paywall
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TaperingWizardSheet(
              unit: DosageUnit.mg,
              initialDose: 40,
              onScheduleGenerated: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Tapering'), findsWidgets);
      expect(find.textContaining('Subscribe'), findsNothing);
      expect(find.textContaining('Unlock'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
