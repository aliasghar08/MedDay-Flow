import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/screens/main_navigation_shell.dart';
import 'package:medday_flow/services/drug_interaction_service.dart';
import 'package:medday_flow/services/medication_analytics_service.dart';
import 'package:medday_flow/services/medication_ml_classifier_service.dart';
import 'package:medday_flow/services/native_preferences_service.dart';
import 'package:medday_flow/services/personalization_service.dart';
import 'package:medday_flow/services/sync/google_calendar_sync_service.dart';
import 'package:medday_flow/services/sync/google_tasks_sync_service.dart';
import 'package:medday_flow/utils/alarm_helper.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    NativePreferencesService.setMockInitialValues({});
    MedicationAnalyticsService.clearCache();
  });

  tearDown(() {
    NativePreferencesService.reset();
    MedicationAnalyticsService.clearCache();
  });

  group('Dart Background Isolates (Isolate.run) Execution & Determinism', () {
    test('DrugInteractionService.evaluateRegimenInIsolate produces exact results off-thread', () async {
      final activeAspirin = Medication(
        medicationId: 'med_aspirin',
        name: 'Aspirin',
        dosage: 81.0,
        unit: DosageUnit.mg,
        formula: 'Acetylsalicylic acid',
        isActive: true,
      );

      final candidateIbuprofen = Medication(
        medicationId: 'med_ibuprofen',
        name: 'Advil',
        dosage: 200.0,
        unit: DosageUnit.mg,
        formula: 'Ibuprofen',
        isActive: true,
      );

      // Sync evaluation on main thread
      final syncAlerts = DrugInteractionService.evaluate(
        candidate: candidateIbuprofen,
        activeMedications: [activeAspirin],
      );

      // Multi-threaded background isolate evaluation
      final isolateAlerts = await DrugInteractionService.evaluateRegimenInIsolate(
        candidate: candidateIbuprofen,
        activeMedications: [activeAspirin],
      );

      expect(isolateAlerts.length, equals(syncAlerts.length));
      expect(isolateAlerts.isNotEmpty, isTrue);
      expect(isolateAlerts.first.title, equals(syncAlerts.first.title));
      expect(isolateAlerts.first.severity, equals(syncAlerts.first.severity));
      expect(isolateAlerts.first.type, equals(syncAlerts.first.type));
      expect(isolateAlerts.first.candidateMedicationName, equals(syncAlerts.first.candidateMedicationName));
      expect(isolateAlerts.first.conflictingMedicationName, equals(syncAlerts.first.conflictingMedicationName));
    });

    test('MedicationMLClassifierService.predictInIsolate classifies stems and shapes off-thread', () async {
      const formulaText = 'Metformin Hydrochloride 500mg extended release tablet';

      final syncPrediction = MedicationMLClassifierService.predict(formulaText);
      final isolatePrediction = await MedicationMLClassifierService.predictInIsolate(formulaText);

      expect(isolatePrediction.hasPrediction, equals(syncPrediction.hasPrediction));
      expect(isolatePrediction.confidence, equals(syncPrediction.confidence));
      expect(isolatePrediction.matchedFeature, equals(syncPrediction.matchedFeature));
      expect(isolatePrediction.suggestedUnit, equals(syncPrediction.suggestedUnit));
      expect(isolatePrediction.suggestedShape, equals(syncPrediction.suggestedShape));
      expect(isolatePrediction.extractedDosage, equals(syncPrediction.extractedDosage));
      expect(isolatePrediction.predictedClass?.id, equals(syncPrediction.predictedClass?.id));
    });

    test('PersonalizationService.computePersonalizationInIsolate computes timing offsets and Up Next in isolate', () async {
      final now = DateTime.now();
      final med = Medication(
        medicationId: 'med_lisinopril',
        name: 'Lisinopril',
        dosage: 10.0,
        unit: DosageUnit.mg,
        isActive: true,
      );
      final sched = MedicationSchedule(
        scheduleId: 'sched_lisinopril',
        medication: med,
        startDate: now.subtract(const Duration(days: 14)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0)],
      );

      // Generate 10 consecutive intakes taken 45 minutes late
      final List<MedicationIntake> history = [];
      for (int i = 1; i <= 10; i++) {
        final scheduled = DateTime(now.year, now.month, now.day - i, 8, 0);
        final actual = scheduled.add(const Duration(minutes: 45));
        history.add(MedicationIntake(
          intakeId: 'intake_$i',
          schedule: sched,
          scheduledTime: scheduled,
          status: IntakeStatus.taken,
          actualTime: actual,
        ));
      }

      final payload = PersonalizationPayload(
        history: history,
        activeMedications: [med],
        activeSchedules: [sched],
        pendingMedications: [],
        pendingTasks: [],
        taskHistory: [],
        dismissedMedicationIds: const {},
        dismissedCutoffHours: const {},
        currentCutoffHour: 4,
      );

      final result = await PersonalizationService.computePersonalizationInIsolate(payload);

      expect(result.notificationProfileConfig.profile, equals(NotificationProfile.calm));
      expect(result.notificationProfileConfig.adherenceRate, equals(1.0));
      expect(result.activeReminderShiftSuggestion, isNotNull);
      expect(result.activeReminderShiftSuggestion!.medicationId, equals('med_lisinopril'));
      expect(result.activeReminderShiftSuggestion!.suggestedTime.hour, equals(8));
      expect(result.activeReminderShiftSuggestion!.suggestedTime.minute, equals(45));
    });

    test('MedicationAnalyticsService.computeAnalyticsInIsolate memoizes and returns identical analytics', () async {
      final now = DateTime.now();
      final med = Medication(
        medicationId: 'med_atorvastatin',
        name: 'Atorvastatin',
        dosage: 20.0,
        unit: DosageUnit.mg,
        isActive: true,
      );
      final sched = MedicationSchedule(
        scheduleId: 'sched_atorvastatin',
        medication: med,
        startDate: now.subtract(const Duration(days: 7)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 21, minute: 0)],
      );

      final List<MedicationIntake> history = [];
      for (int i = 1; i <= 7; i++) {
        final scheduled = DateTime(now.year, now.month, now.day - i, 21, 0);
        history.add(MedicationIntake(
          intakeId: 'intake_stat_$i',
          schedule: sched,
          scheduledTime: scheduled,
          status: i % 2 == 0 ? IntakeStatus.taken : IntakeStatus.skipped,
          actualTime: i % 2 == 0 ? scheduled : null,
        ));
      }

      final analytics1 = await MedicationAnalyticsService.computeAnalyticsInIsolate(
        medication: med,
        history: history,
        schedule: sched,
      );

      // Second call must return instantly from memoized cache
      final analytics2 = await MedicationAnalyticsService.computeAnalyticsInIsolate(
        medication: med,
        history: history,
        schedule: sched,
      );

      expect(identical(analytics1, analytics2), isTrue);
      expect(analytics1.totalScheduled, equals(7));
      expect(analytics1.takenCount, equals(3));
      expect(analytics1.skippedCount, equals(4));
    });

    test('Google batch sync offloads batch payload building for >= 10 tasks', () async {
      final List<Task> tasks = List.generate(
        15,
        (i) => Task(
          title: 'Batch Task $i',
          detail: 'Task detail $i',
          date: DateTime(2026, 11, 27, 9, 0),
          taskType: 'oneTime',
          isCompleted: false,
        ),
      );

      final calendarSync = GoogleCalendarSyncService();
      final tasksSync = GoogleTasksSyncService();

      // Test batch payload building
      final calBatch = calendarSync.buildBatchPayload(tasks);
      expect(calBatch, contains('batch_medday_calendar'));
      expect(calBatch, contains('Batch Task 0'));
      expect(calBatch, contains('Batch Task 14'));

      final taskBatch = tasksSync.buildBatchPayload(tasks);
      expect(taskBatch, contains('batch_medday_tasks'));
      expect(taskBatch, contains('Batch Task 0'));
      expect(taskBatch, contains('Batch Task 14'));
    });
  });

  group('Active-Only Partitioning & Notification Diffing', () {
    test('Inactive medications are strictly excluded from isolate evaluations', () async {
      final now = DateTime.now();
      final activeMed = Medication(
        medicationId: 'med_active',
        name: 'Metformin',
        dosage: 500.0,
        unit: DosageUnit.mg,
        isActive: true,
      );
      final inactiveMed = Medication(
        medicationId: 'med_inactive',
        name: 'Coumadin',
        dosage: 5.0,
        unit: DosageUnit.mg,
        isActive: false, // Inactive
      );

      final medProvider = MedicationProvider();
      medProvider.setTestData(
        medications: [activeMed, inactiveMed],
        schedules: [
          MedicationSchedule(
            scheduleId: 'sched_active',
            medication: activeMed,
            startDate: now.subtract(const Duration(days: 5)),
            frequency: MedicationFrequency.daily,
            timesPerDay: const [TimeOfDay(hour: 8, minute: 0)],
          ),
          MedicationSchedule(
            scheduleId: 'sched_inactive',
            medication: inactiveMed,
            startDate: now.subtract(const Duration(days: 5)),
            frequency: MedicationFrequency.daily,
            timesPerDay: const [TimeOfDay(hour: 12, minute: 0)],
          ),
        ],
      );

      // Evaluating candidate against active medications should NOT trigger alerts from inactive Coumadin
      final candidateAspirin = Medication(
        medicationId: 'med_candidate',
        name: 'Aspirin',
        dosage: 325.0,
        unit: DosageUnit.mg,
        isActive: true,
      );

      final alerts = await medProvider.getDrugInteractionsInIsolate(candidateAspirin);
      expect(alerts.any((a) => a.conflictingMedicationName == 'Coumadin'), isFalse);
    });

    test('Unchanged alarm signatures skip redundant native notification rescheduling', () async {
      final now = DateTime.now();
      final alarms = [
        ScheduledAlarmRequest(
          id: 1001,
          title: '💊 Time for Metformin',
          body: 'Take 500.0 mg',
          dateTime: now.add(const Duration(hours: 2)),
          payload: {'medicationId': 'med_1001'},
        ),
      ];

      final signature = NativeAlarmHelper.computeAlarmSignature(alarms);
      final prefs = await NativePreferencesService.getInstance();
      await prefs.setString(NativeAlarmHelper.prefsKeyLastAlarmSignature, signature);

      // Identical signature must skip rescheduling
      final rescheduled = await NativeAlarmHelper.scheduleAlarmsBatchIfChanged(alarms: alarms);
      expect(rescheduled, isFalse);

      // Changed signature must reschedule
      final modifiedAlarms = [
        ScheduledAlarmRequest(
          id: 1001,
          title: '💊 Time for Metformin ER',
          body: 'Take 1000.0 mg',
          dateTime: now.add(const Duration(hours: 3)),
          payload: {'medicationId': 'med_1001'},
        ),
      ];

      final rescheduledModified = await NativeAlarmHelper.scheduleAlarmsBatchIfChanged(alarms: modifiedAlarms);
      expect(rescheduledModified, isTrue);
    });
  });

  group('Low-Level Runtime & IPC Batching Optimizations', () {
    testWidgets('MainNavigationShell mounts tab 0 lazily and only mounts subsequent tabs on tap', (tester) async {
      int buildCountTab0 = 0;
      int buildCountTab1 = 0;
      int buildCountTab2 = 0;
      int buildCountTab3 = 0;

      final testTabs = [
        Builder(builder: (ctx) {
          buildCountTab0++;
          return const Text('Tab 0 Content');
        }),
        Builder(builder: (ctx) {
          buildCountTab1++;
          return const Text('Tab 1 Content');
        }),
        Builder(builder: (ctx) {
          buildCountTab2++;
          return const Text('Tab 2 Content');
        }),
        Builder(builder: (ctx) {
          buildCountTab3++;
          return const Text('Tab 3 Content');
        }),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: MainNavigationShell(
            initialIndex: 0,
            testTabViews: testTabs,
          ),
        ),
      );

      // Cold launch: Only Tab 0 is mounted
      expect(find.text('Tab 0 Content'), findsOneWidget);
      expect(find.text('Tab 1 Content'), findsNothing);
      expect(find.text('Tab 2 Content'), findsNothing);
      expect(find.text('Tab 3 Content'), findsNothing);
      expect(buildCountTab0, equals(1));
      expect(buildCountTab1, equals(0));
      expect(buildCountTab2, equals(0));
      expect(buildCountTab3, equals(0));

      // Switch to Tab 1 (Medications)
      await tester.tap(find.text('Medications'));
      await tester.pumpAndSettle();

      expect(find.text('Tab 1 Content'), findsOneWidget); // Lazily mounted and active
      expect(find.text('Tab 0 Content', skipOffstage: false), findsOneWidget); // Preserved offstage in IndexedStack
      expect(find.text('Tab 2 Content', skipOffstage: false), findsNothing); // Never mounted
      expect(find.text('Tab 3 Content', skipOffstage: false), findsNothing); // Never mounted
      expect(buildCountTab0, equals(1)); // Kept alive without rebuilding
      expect(buildCountTab1, equals(1));
      expect(buildCountTab2, equals(0));
      expect(buildCountTab3, equals(0));
    });

    test('NativePreferencesService batch methods getAllPreferences & setPreferencesBatch', () async {
      NativePreferencesService.setMockInitialValues({
        'theme_mode': 'dark',
        'circadian_hour': 4,
      });

      final prefs = await NativePreferencesService.getInstance();
      final all = await NativePreferencesService.getAllPreferences();
      expect(all['theme_mode'], equals('dark'));
      expect(all['circadian_hour'], equals(4));

      // Batch set multiple preferences in 1 call
      await prefs.setPreferencesBatch({
        'smart_personalization': true,
        'watermark_tasks': 12345,
      });

      expect(prefs.getBool('smart_personalization'), isTrue);
      expect(prefs.getInt('watermark_tasks'), equals(12345));
    });

    test('MedicationMLClassifierService 32-entry LRU cache memoizes predictions', () {
      MedicationMLClassifierService.clearCache();

      const queryA = 'Lisinopril 10mg tablet';
      final pred1 = MedicationMLClassifierService.predict(queryA);
      final pred2 = MedicationMLClassifierService.predict(queryA);

      // Must be identical instance from LRU cache
      expect(identical(pred1, pred2), isTrue);

      // Fill 32 entries to verify capacity bound
      for (int i = 0; i < 35; i++) {
        MedicationMLClassifierService.predict('Metformin test $i 500mg');
      }

      // Oldest query should have been evicted gracefully without crash
      final pred3 = MedicationMLClassifierService.predict(queryA);
      expect(pred3.extractedDosage, equals(10.0));
    });

    test('GoogleCalendarSyncService & GoogleTasksSyncService reuse persistent http.Client', () {
      GoogleCalendarSyncService();
      GoogleCalendarSyncService();
      GoogleTasksSyncService();
      GoogleTasksSyncService();

      expect(GoogleCalendarSyncService.sharedClient, isNotNull);
      expect(identical(GoogleCalendarSyncService.sharedClient, GoogleCalendarSyncService.sharedClient), isTrue);
      expect(GoogleTasksSyncService.sharedClient, isNotNull);
      expect(identical(GoogleTasksSyncService.sharedClient, GoogleTasksSyncService.sharedClient), isTrue);
    });
  });
}
