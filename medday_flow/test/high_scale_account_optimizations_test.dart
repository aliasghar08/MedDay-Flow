import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/providers/sync_provider.dart';
import 'package:medday_flow/services/native_preferences_service.dart';
import 'package:medday_flow/utils/alarm_helper.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';
import 'package:medday_flow/utils/catalog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    NativePreferencesService.setMockInitialValues({});
  });

  tearDown(() {
    NativePreferencesService.reset();
  });

  group('Active-Only Regimen Partitioning & Isolation', () {
    test('MedicationProvider partitions active vs inactive/expired regimens immediately', () async {
      final now = DateTime.now();
      final activeMed = Medication(
        medicationId: 'med_active_1',
        name: 'Metformin',
        dosage: 500.0,
        unit: DosageUnit.mg,
        isActive: true,
      );
      final activeSchedule = MedicationSchedule(
        scheduleId: 'sched_active_1',
        medication: activeMed,
        startDate: now.subtract(const Duration(days: 10)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0)],
      );

      final inactiveMed = Medication(
        medicationId: 'med_inactive_2',
        name: 'Old Antibiotic',
        dosage: 250.0,
        unit: DosageUnit.mg,
        isActive: false, // Inactive
      );
      final inactiveSchedule = MedicationSchedule(
        scheduleId: 'sched_inactive_2',
        medication: inactiveMed,
        startDate: now.subtract(const Duration(days: 60)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 12, minute: 0)],
      );

      final expiredMed = Medication(
        medicationId: 'med_expired_3',
        name: 'Completed Steroid',
        dosage: 10.0,
        unit: DosageUnit.mg,
        isActive: true,
      );
      final expiredSchedule = MedicationSchedule(
        scheduleId: 'sched_expired_3',
        medication: expiredMed,
        startDate: now.subtract(const Duration(days: 30)),
        endDate: now.subtract(const Duration(days: 7)), // Expired last week
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 20, minute: 0)],
      );

      final medProvider = MedicationProvider();
      medProvider.setTestData(
        medications: [activeMed, inactiveMed, expiredMed],
        schedules: [activeSchedule, inactiveSchedule, expiredSchedule],
      );

      // Verify full vs active partitioning
      expect(medProvider.medications.length, equals(3));
      expect(medProvider.schedules.length, equals(3));

      expect(medProvider.activeMedications.length, equals(1));
      expect(medProvider.activeMedications.first.medicationId, equals('med_active_1'));

      expect(medProvider.activeSchedules.length, equals(1));
      expect(medProvider.activeSchedules.first.scheduleId, equals('sched_active_1'));

      expect(medProvider.activeMedicationCount, equals(1));

      // Re-triggering generation should only produce intakes for active medications
      await medProvider.retriggerGenerateMedicine();
      for (final intake in medProvider.selectedDateIntakes) {
        expect(intake.schedule.medication.medicationId, equals('med_active_1'));
      }
    });

    test('Drug interaction scans evaluate only against active medications', () {
      final medA = Medication(
        medicationId: 'med_a',
        name: 'Warfarin',
        formula: 'Warfarin Sodium',
        medicationClass: 'Anticoagulant',
        dosage: 5.0,
        unit: DosageUnit.mg,
        isActive: true,
      );
      final schedA = MedicationSchedule(
        scheduleId: 'sched_a',
        medication: medA,
        startDate: DateTime.now().subtract(const Duration(days: 5)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 9, minute: 0)],
      );

      final medB = Medication(
        medicationId: 'med_b',
        name: 'Aspirin',
        formula: 'Acetylsalicylic acid',
        medicationClass: 'Antiplatelet',
        dosage: 81.0,
        unit: DosageUnit.mg,
        isActive: false, // Inactive historical medication
      );
      final schedB = MedicationSchedule(
        scheduleId: 'sched_b',
        medication: medB,
        startDate: DateTime.now().subtract(const Duration(days: 30)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 9, minute: 0)],
      );

      final medProvider = MedicationProvider();
      medProvider.setTestData(
        medications: [medA, medB],
        schedules: [schedA, schedB],
      );

      // Candidate is Warfarin. Since Aspirin is inactive, no active-regimen interaction should trigger
      final alerts = medProvider.getDrugInteractions(medA);
      final severeInteractions = alerts.where((a) => a.severity.name == 'severe' || a.severity.name == 'contraindicated');
      expect(severeInteractions, isEmpty);
    });
  });

  group('Deterministic Notification Diffing', () {
    test('scheduleAlarmsBatchIfChanged skips reschedule when payload signature is unchanged', () async {
      final now = DateTime.now().add(const Duration(hours: 2));
      final alarms = [
        ScheduledAlarmRequest(
          id: 101,
          title: '💊 Time for Metformin',
          body: 'Take 500 mg',
          dateTime: now,
          payload: {'type': 'medication', 'intakeId': 'intake_101'},
        ),
        ScheduledAlarmRequest(
          id: 102,
          title: '💊 Time for Lisinopril',
          body: 'Take 10 mg',
          dateTime: now.add(const Duration(hours: 4)),
          payload: {'type': 'medication', 'intakeId': 'intake_102'},
        ),
      ];

      // First pass: Signature is new, should schedule
      final firstResult = await NativeAlarmHelper.scheduleAlarmsBatchIfChanged(alarms: alarms);
      expect(firstResult, isTrue);

      // Second pass: Identical signature, should skip (0 platform calls)
      final secondResult = await NativeAlarmHelper.scheduleAlarmsBatchIfChanged(alarms: alarms);
      expect(secondResult, isFalse);

      // Third pass: Modified alarm payload, signature changes, should reschedule
      final modifiedAlarms = [
        alarms[0],
        ScheduledAlarmRequest(
          id: 102,
          title: '💊 Time for Lisinopril',
          body: 'Take 20 mg', // Dose increased
          dateTime: now.add(const Duration(hours: 4)),
          payload: {'type': 'medication', 'intakeId': 'intake_102'},
        ),
      ];
      final thirdResult = await NativeAlarmHelper.scheduleAlarmsBatchIfChanged(alarms: modifiedAlarms);
      expect(thirdResult, isTrue);

      // Clearing signature forces reschedule even with identical payload
      await NativeAlarmHelper.clearAlarmSignature();
      final fourthResult = await NativeAlarmHelper.scheduleAlarmsBatchIfChanged(alarms: modifiedAlarms);
      expect(fourthResult, isTrue);
    });
  });

  group('Decoupled Dirty-Only Sync & Queue Management', () {
    test('TaskProvider tracks dirty tasks and separates active vs completed tasks', () {
      final taskProvider = TaskProvider();
      final now = DateTime.now();

      final activeTask1 = Task(
        docId: 'task_active_1',
        title: 'Call Doctor',
        detail: 'Routine follow-up',
        date: now,
        isCompleted: false,
        createdAt: now,
      );
      final activeTask2 = Task(
        docId: 'task_active_2',
        title: 'Pick up prescription',
        detail: 'At CVS',
        date: now,
        isCompleted: false,
        createdAt: now,
      );
      final completedOldTask = Task(
        docId: 'task_completed_old',
        title: 'Old blood test',
        detail: 'LabCorp',
        date: now.subtract(const Duration(days: 45)),
        isCompleted: true,
        completedAt: now.subtract(const Duration(days: 45)), // >14 days ago
        createdAt: now.subtract(const Duration(days: 45)),
      );
      final completedRecentTask = Task(
        docId: 'task_completed_recent',
        title: 'Check blood pressure',
        detail: 'Morning read',
        date: now.subtract(const Duration(days: 2)),
        isCompleted: true,
        completedAt: now.subtract(const Duration(days: 2)), // Within 14 days
        createdAt: now.subtract(const Duration(days: 2)),
      );

      // Inserting optimistic task marks it dirty and updates active list
      taskProvider.insertTaskOptimistically(activeTask1);
      taskProvider.insertTaskOptimistically(activeTask2);
      taskProvider.insertTaskOptimistically(completedOldTask);
      taskProvider.insertTaskOptimistically(completedRecentTask);

      expect(taskProvider.dirtyTaskIds, contains('task_active_1'));
      expect(taskProvider.dirtyTaskIds, contains('task_active_2'));

      // Active list excludes completed tasks
      expect(taskProvider.activeIncompleteTasks.map((t) => t.docId), containsAll(['task_active_1', 'task_active_2']));
      expect(taskProvider.activeIncompleteTasks.map((t) => t.docId), isNot(contains('task_completed_recent')));

      // Recent completed tasks excludes entries older than 14 days
      expect(taskProvider.recentCompletedTasks.map((t) => t.docId), contains('task_completed_recent'));
      expect(taskProvider.recentCompletedTasks.map((t) => t.docId), isNot(contains('task_completed_old')));

      // Clear dirty queue
      taskProvider.clearDirtyTasks();
      expect(taskProvider.dirtyTaskIds, isEmpty);
    });

    test('SyncProvider manages dirty task queues and startup sync scheduling', () {
      final syncProvider = SyncProvider();

      expect(syncProvider.dirtyTaskIds, isEmpty);
      expect(syncProvider.hasPendingDirtySync, isFalse);

      syncProvider.markTaskDirty('task_dirty_1');
      syncProvider.markTasksDirty(['task_dirty_2', 'task_dirty_3']);

      expect(syncProvider.dirtyTaskIds.length, equals(3));
      expect(syncProvider.hasPendingDirtySync, isTrue);

      syncProvider.clearDirtyTasks();
      expect(syncProvider.dirtyTaskIds, isEmpty);
      expect(syncProvider.hasPendingDirtySync, isFalse);

      // Defer startup sync doesn't crash and initializes safely
      syncProvider.scheduleStartupSync(
        tasks: [],
        intakes: [],
        delay: const Duration(milliseconds: 50),
      );
    });
  });

  group('One-Tap Storage & Cache Optimization', () {
    test('optimizeStorageAndCache resets signatures, clears caches, and returns successful result', () async {
      final now = DateTime.now();
      final med = Medication(
        medicationId: 'med_opt_1',
        name: 'Aspirin',
        dosage: 81.0,
        unit: DosageUnit.mg,
        isActive: true,
      );
      final sched = MedicationSchedule(
        scheduleId: 'sched_opt_1',
        medication: med,
        startDate: now.subtract(const Duration(days: 2)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0)],
      );

      final medProvider = MedicationProvider();
      medProvider.setTestData(
        medications: [med],
        schedules: [sched],
      );

      // Set a mock alarm signature
      final prefs = await NativePreferencesService.getInstance();
      await prefs.setString(NativeAlarmHelper.prefsKeyLastAlarmSignature, 'stale_sig_123');
      expect(prefs.getString(NativeAlarmHelper.prefsKeyLastAlarmSignature), equals('stale_sig_123'));

      // Run optimization without remote Firestore purge
      final result = await medProvider.optimizeStorageAndCache(purgeOrphanedLogs: false);

      expect(result.success, isTrue);
      expect(result.purgedRecordsCount, equals(0));
      expect(result.message, contains('Storage optimized'));

      // The signature should have been cleared / refreshed to a new active signature
      final newSig = prefs.getString(NativeAlarmHelper.prefsKeyLastAlarmSignature);
      expect(newSig, isNot(equals('stale_sig_123')));
    });
  });
}
