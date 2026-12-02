import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/services/native_preferences_service.dart';
import 'package:medday_flow/services/native_siri_service.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';
import 'package:medday_flow/utils/reset_task.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    NativePreferencesService.setMockInitialValues({});
  });

  tearDown(() {
    NativePreferencesService.reset();
    NativeSiriService.isTesting = false;
  });

  group('1. Dose Write-Once & Monotonic Status Precedence Guards', () {
    test('markIntake skips redundant writes when dose is already taken (0 writes, 0 side effects)', () async {
      final now = DateTime.now();
      final med = Medication(
        medicationId: 'med_wo_1',
        name: 'Metformin',
        dosage: 500,
        unit: DosageUnit.mg,
        isActive: true,
      );
      final sched = MedicationSchedule(
        scheduleId: 'sched_wo_1',
        medication: med,
        startDate: now.subtract(const Duration(days: 2)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0)],
      );
      final pendingIntake = MedicationIntake(
        intakeId: 'intake_wo_1',
        schedule: sched,
        scheduledTime: DateTime(now.year, now.month, now.day, 8, 0),
        status: IntakeStatus.pending,
      );

      final medProvider = MedicationProvider();
      medProvider.setTestData(
        medications: [med],
        schedules: [sched],
        intakes: [pendingIntake],
      );

      // First mark as taken -> triggers 1 mutation/side-effect
      await medProvider.markIntake(
        intake: pendingIntake,
        status: IntakeStatus.taken,
        actualTime: now,
      );
      expect(medProvider.takenIntakesCount, equals(1));
      expect(medProvider.debugSideEffectCount, equals(1));
      expect(medProvider.debugFirestoreWriteCount, equals(0)); // _userId == null in unit test

      // Second call with IntakeStatus.taken -> must be strict no-op
      await medProvider.markIntake(
        intake: pendingIntake,
        status: IntakeStatus.taken,
        actualTime: now.add(const Duration(minutes: 5)),
      );
      expect(medProvider.takenIntakesCount, equals(1));
      expect(medProvider.debugSideEffectCount, equals(1)); // Unchanged!
      expect(medProvider.debugFirestoreWriteCount, equals(0));

      // Attempting to downgrade taken -> pending or missed without allowDowngrade must be a no-op
      await medProvider.markIntake(
        intake: pendingIntake,
        status: IntakeStatus.pending,
      );
      await medProvider.markIntake(
        intake: pendingIntake,
        status: IntakeStatus.missed,
      );
      expect(medProvider.takenIntakesCount, equals(1));
      expect(medProvider.debugSideEffectCount, equals(1)); // Still unchanged!

      // Explicit user undo with allowDowngrade: true is permitted
      await medProvider.markIntake(
        intake: pendingIntake,
        status: IntakeStatus.pending,
        allowDowngrade: true,
      );
      expect(medProvider.takenIntakesCount, equals(0));
      expect(medProvider.pendingIntakesCount, equals(1));
      expect(medProvider.debugSideEffectCount, equals(2));

      medProvider.dispose();
    });

    test('statusPrecedence enforces taken (3) > skipped (2) > missed (1) > pending (0)', () {
      expect(MedicationProvider.statusPrecedence(IntakeStatus.taken), equals(3));
      expect(MedicationProvider.statusPrecedence(IntakeStatus.skipped), equals(2));
      expect(MedicationProvider.statusPrecedence(IntakeStatus.missed), equals(1));
      expect(MedicationProvider.statusPrecedence(IntakeStatus.pending), equals(0));

      expect(MedicationProvider.shouldSkipIntakeWrite(IntakeStatus.taken, IntakeStatus.taken), isTrue);
      expect(MedicationProvider.shouldSkipIntakeWrite(IntakeStatus.taken, IntakeStatus.pending), isTrue);
      expect(MedicationProvider.shouldSkipIntakeWrite(IntakeStatus.taken, IntakeStatus.missed), isTrue);
      expect(MedicationProvider.shouldSkipIntakeWrite(IntakeStatus.skipped, IntakeStatus.missed), isTrue);
      expect(MedicationProvider.shouldSkipIntakeWrite(IntakeStatus.pending, IntakeStatus.taken), isFalse);
      expect(MedicationProvider.shouldSkipIntakeWrite(IntakeStatus.missed, IntakeStatus.taken), isFalse);
    });
  });

  group('2. Task Write-Once, Unchanged Save & Habit-Stack Guards', () {
    test('Completing an already-completed task or saving an unchanged task is a strict no-op', () {
      final now = DateTime.now();
      final med = Medication(
        medicationId: 'med_hs_1',
        name: 'Vitamin D',
        dosage: 1000,
        unit: DosageUnit.mg,
        isActive: true,
        linkedTaskId: 'task_wo_1',
        linkedTaskTitle: 'Morning Coffee',
      );
      final sched = MedicationSchedule(
        scheduleId: 'sched_hs_1',
        medication: med,
        startDate: now.subtract(const Duration(days: 1)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0)],
        linkedTaskId: 'task_wo_1',
        linkedTaskTitle: 'Morning Coffee',
      );
      final intake = MedicationIntake(
        intakeId: 'intake_hs_1',
        schedule: sched,
        scheduledTime: DateTime(now.year, now.month, now.day, 8, 0),
        status: IntakeStatus.pending,
      );

      final medProvider = MedicationProvider();
      medProvider.setTestData(
        medications: [med],
        schedules: [sched],
        intakes: [intake],
      );

      final task = Task(
        docId: 'task_wo_1',
        title: 'Morning Coffee',
        detail: 'Drink water & coffee',
        date: now,
        isCompleted: false,
        taskType: 'oneTime',
      );

      final taskProvider = TaskProvider();
      taskProvider.insertTaskOptimistically(task);
      taskProvider.clearDirtyTasks();

      // 1. First completion: updates state, marks dirty, triggers habit stack once
      expect(taskProvider.shouldSkipTaskCompletion('task_wo_1', true), isFalse);
      taskProvider.updateTaskOptimistically('task_wo_1', true, now);
      taskProvider.checkHabitStackOnTaskCompleted(
        task: task,
        medicationProvider: medProvider,
      );
      expect(taskProvider.dirtyTaskIds, contains('task_wo_1'));
      expect(taskProvider.debugHabitStackTriggerCount, equals(1));

      // Clear dirty queue
      taskProvider.clearDirtyTasks();

      // 2. Second completion on already-completed task: strict no-op
      expect(taskProvider.shouldSkipTaskCompletion('task_wo_1', true), isTrue);
      taskProvider.updateTaskOptimistically('task_wo_1', true, now.add(const Duration(minutes: 1)));
      expect(taskProvider.dirtyTaskIds, isEmpty); // Not marked dirty again!
      expect(taskProvider.debugFirestoreWriteCount, equals(0));

      // 3. Saving an unchanged task skips dirty marking & write
      final unchangedCopy = taskProvider.displayTasks.first.copyWith();
      taskProvider.replaceTaskOptimistically(unchangedCopy);
      expect(taskProvider.dirtyTaskIds, isEmpty);

      medProvider.dispose();
      taskProvider.dispose();
    });
  });

  group('3. Cross-Device Cache Gate (isFromCache) & Recurring Reset Idempotency', () {
    test('Cached snapshots (isFromCache == true) and retriggerGenerateMedicine never overwrite taken doses', () async {
      final now = DateTime.now();
      final logicalToday = MedicationIntake.getLogicalDate(now);
      final med = Medication(
        medicationId: 'med_cache_1',
        name: 'Atorvastatin',
        dosage: 20,
        unit: DosageUnit.mg,
        isActive: true,
      );
      final sched = MedicationSchedule(
        scheduleId: 'sched_cache_1',
        medication: med,
        startDate: logicalToday.subtract(const Duration(days: 2)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0)],
      );
      final takenIntake = MedicationIntake(
        intakeId: 'intake_cache_1',
        schedule: sched,
        scheduledTime: DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 8, 0),
        status: IntakeStatus.taken,
        actualTime: now,
      );

      final medProvider = MedicationProvider();
      medProvider.setTestData(
        medications: [med],
        schedules: [sched],
        intakes: [takenIntake],
      );

      // Simulate stale cache snapshot arriving with pending status
      final staleCachedPending = takenIntake.copyWith(
        status: IntakeStatus.pending,
        actualTime: null,
      );
      medProvider.simulateSnapshotMergeForTesting(
        [staleCachedPending],
        isFromCache: true,
      );

      // Must remain taken!
      expect(medProvider.takenIntakesCount, equals(1));

      // Running retriggerGenerateMedicine must keep it taken with 0 writes
      await medProvider.retriggerGenerateMedicine();
      expect(medProvider.takenIntakesCount, equals(1));
      expect(medProvider.debugFirestoreWriteCount, equals(0));

      medProvider.dispose();
    });

    test('shouldWriteTaskReset skips cached snapshots and already-reset waking-day tasks', () {
      final now = DateTime(2026, 12, 2, 10, 0);
      final yesterday = DateTime(2026, 12, 1, 9, 0);

      final completedYesterday = DailyTask(
        docId: 'daily_1',
        title: 'Take Vitamins',
        detail: '',
        date: yesterday,
        createdAt: yesterday,
        notificationTimes: const [],
        isCompleted: true,
        completedAt: yesterday,
      );

      // 1. Stale cache snapshot must NOT write resets
      expect(
        shouldWriteTaskReset(
          task: completedYesterday,
          rawData: const {},
          now: now,
          isFromCache: true,
        ),
        isFalse,
      );

      // 2. Live server snapshot where task was already reset this waking day must NOT write again
      expect(
        shouldWriteTaskReset(
          task: completedYesterday,
          rawData: {'lastResetAt': Timestamp.fromDate(DateTime(2026, 12, 2, 5, 0))},
          now: now,
          isFromCache: false,
        ),
        isFalse,
      );

      // 3. Live server snapshot where task is already isCompleted == false must NOT write
      final alreadyIncomplete = completedYesterday.copyWith(
        isCompleted: false,
        completedAt: null,
      );
      expect(
        shouldWriteTaskReset(
          task: alreadyIncomplete,
          rawData: const {},
          now: now,
          isFromCache: false,
        ),
        isFalse,
      );

      // 4. Live server snapshot needing reset for new waking day SHOULD write once
      expect(
        shouldWriteTaskReset(
          task: completedYesterday,
          rawData: {'lastResetAt': Timestamp.fromDate(yesterday)},
          now: now,
          isFromCache: false,
        ),
        isTrue,
      );
    });
  });

  group('4. Siri Queue Idempotency & Waking-Day Parity', () {
    test('processDrainedActions skips already-taken doses and already-completed tasks', () async {
      NativeSiriService.isTesting = true;
      int doseCallbacks = 0;
      int taskCompleteCallbacks = 0;

      const codec = StandardMethodCodec();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(NativeSiriService.channel.name, (ByteData? message) async {
        final call = codec.decodeMethodCall(message);
        if (call.method == 'drainPendingSiriActions') {
          return codec.encodeSuccessEnvelope([
            {
              'actionType': 'logDose',
              'medicationId': 'med_already_taken',
              'timestamp': DateTime.now().toIso8601String(),
            },
            {
              'actionType': 'completeTask',
              'taskId': 'task_already_done',
              'taskTitle': 'Morning Stretch',
              'timestamp': DateTime.now().toIso8601String(),
            },
            {
              'actionType': 'take',
              'medicationId': 'med_pending',
              'timestamp': DateTime.now().toIso8601String(),
            },
          ]);
        }
        return codec.encodeSuccessEnvelope(null);
      });

      final count = await NativeSiriService.processDrainedActions(
        isDoseAlreadyTaken: (medId) => medId == 'med_already_taken',
        isTaskAlreadyCompleted: (taskId, _) => taskId == 'task_already_done',
        onDoseAction: (medId, action, ts) async {
          doseCallbacks++;
        },
        onTaskAdded: (_) async {},
        onTaskCompleted: (taskId, title) async {
          taskCompleteCallbacks++;
        },
      );

      // Only 'med_pending' should have been processed; the 2 already-completed actions were skipped
      expect(count, equals(1));
      expect(doseCallbacks, equals(1));
      expect(taskCompleteCallbacks, equals(0));

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(NativeSiriService.channel.name, null);
    });
  });
}
