import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';
import 'package:medday_flow/utils/medication_model/medication_classes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Provider Initial Hydration & Reset Lifecycle', () {
    test('TaskProvider initializes with isInitialLoading = true and resets on clearTasks', () {
      final taskProvider = TaskProvider();
      expect(taskProvider.isInitialLoading, isTrue);
      expect(taskProvider.isLoading, isTrue);
      expect(taskProvider.tasks, isEmpty);

      // Reset / clear tasks
      taskProvider.clearTasks();
      expect(taskProvider.isInitialLoading, isTrue);
      expect(taskProvider.isLoading, isFalse);
      expect(taskProvider.tasks, isEmpty);
      expect(taskProvider.displayTasks, isEmpty);
    });

    test('MedicationProvider initializes with isInitialLoading = true and resets on reset()', () {
      final medProvider = MedicationProvider();
      expect(medProvider.isInitialLoading, isTrue);
      expect(medProvider.medications, isEmpty);
      expect(medProvider.schedules, isEmpty);
      expect(medProvider.selectedDateIntakes, isEmpty);

      // Reset
      medProvider.reset();
      expect(medProvider.isInitialLoading, isTrue);
      expect(medProvider.medications, isEmpty);
      expect(medProvider.schedules, isEmpty);
      expect(medProvider.selectedDateIntakes, isEmpty);
    });
  });

  group('Medication & Intake Models', () {
    test('Medication serialization and deserialization with advanced formula and visual properties', () {
      final med = Medication(
        medicationId: 'med_adv_123',
        name: 'Lipitor',
        formula: 'Atorvastatin Calcium 20mg',
        medicationClass: 'Statin',
        shape: 'capsule',
        secondaryColor: '#F1F5F9',
        dosage: 20.0,
        unit: DosageUnit.mg,
        color: '#2563EB',
        icon: '💊',
        description: 'Take at night for cholesterol',
        createdAt: DateTime(2026, 1, 1),
      );

      final map = med.toMap();
      expect(map['name'], 'Lipitor');
      expect(map['formula'], 'Atorvastatin Calcium 20mg');
      expect(map['medicationClass'], 'Statin');
      expect(map['shape'], 'capsule');
      expect(map['secondaryColor'], '#F1F5F9');
      expect(map['dosage'], 20.0);
      expect(map['unit'], 'mg');

      final fromMap = Medication.fromMap(map, 'med_adv_123');
      expect(fromMap.medicationId, 'med_adv_123');
      expect(fromMap.name, 'Lipitor');
      expect(fromMap.formula, 'Atorvastatin Calcium 20mg');
      expect(fromMap.medicationClass, 'Statin');
      expect(fromMap.shape, 'capsule');
      expect(fromMap.secondaryColor, '#F1F5F9');
      expect(fromMap.dosage, 20.0);
      expect(fromMap.unit, DosageUnit.mg);
    });

    test('MedicationClassCatalog provides comprehensive classifications', () {
      expect(MedicationClassCatalog.classes.length, greaterThanOrEqualTo(15));
      final statin = MedicationClassCatalog.findByName('Statin');
      expect(statin, isNotNull);
      expect(statin!.category, 'Cardiovascular');

      final analgesic = MedicationClassCatalog.findByName('Analgesic');
      expect(analgesic, isNotNull);
      expect(analgesic!.category, 'Pain & Fever');
    });
    test('Medication serialization and deserialization', () {
      final med = Medication(
        medicationId: 'med_123',
        name: 'Aspirin',
        dosage: 100.0,
        unit: DosageUnit.mg,
        color: '#e74c3c',
        icon: '💊',
        description: 'Take after meal',
        createdAt: DateTime(2026, 1, 1),
      );

      final map = med.toMap();
      expect(map['name'], 'Aspirin');
      expect(map['dosage'], 100.0);
      expect(map['unit'], 'mg');

      final fromMap = Medication.fromMap(map, 'med_123');
      expect(fromMap.medicationId, 'med_123');
      expect(fromMap.name, 'Aspirin');
      expect(fromMap.dosage, 100.0);
      expect(fromMap.unit, DosageUnit.mg);
    });

    test('MedicationSchedule serialization and parsing', () {
      final med = Medication(
        medicationId: 'med_123',
        name: 'Aspirin',
        dosage: 100.0,
        unit: DosageUnit.mg,
        color: '#e74c3c',
        icon: '💊',
        createdAt: DateTime(2026, 1, 1),
      );

      final schedule = MedicationSchedule(
        scheduleId: 'sched_123',
        medication: med,
        startDate: DateTime(2026, 1, 1),
        frequency: MedicationFrequency.daily,
        timesPerDay: [const TimeOfDay(hour: 9, minute: 0), const TimeOfDay(hour: 21, minute: 0)],
        reminderMinutesBefore: 15,
        createdAt: DateTime(2026, 1, 1),
      );

      final map = schedule.toMap();
      expect(map['frequency'], 'daily');
      expect(map['timesPerDay'], [
        {'hour': 9, 'minute': 0},
        {'hour': 21, 'minute': 0},
      ]);

      final parsed = MedicationSchedule.fromMap(map, 'sched_123', med);
      expect(parsed.scheduleId, 'sched_123');
      expect(parsed.timesPerDay.length, 2);
      expect(parsed.timesPerDay.first.hour, 9);
      expect(parsed.timesPerDay.last.hour, 21);
    });

    test('MedicationIntake ID generation and status updates', () {
      final med = Medication(
        medicationId: 'med_123',
        name: 'Aspirin',
        dosage: 100.0,
        unit: DosageUnit.mg,
        color: '#e74c3c',
        icon: '💊',
        createdAt: DateTime(2026, 1, 1),
      );

      final schedule = MedicationSchedule(
        scheduleId: 'sched_123',
        medication: med,
        startDate: DateTime(2026, 1, 1),
        frequency: MedicationFrequency.daily,
        timesPerDay: [const TimeOfDay(hour: 8, minute: 30)],
        reminderMinutesBefore: 15,
        createdAt: DateTime(2026, 1, 1),
      );

      final scheduledTime = DateTime(2026, 8, 4, 8, 30);
      final intakeId = MedicationIntake.generateIntakeId('sched_123', scheduledTime);
      expect(intakeId, 'intake_sched_123_2026_8_4_8_30');

      final intake = MedicationIntake(
        intakeId: intakeId,
        schedule: schedule,
        scheduledTime: scheduledTime,
      );

      expect(intake.status, IntakeStatus.pending);

      final takenIntake = intake.copyWith(
        status: IntakeStatus.taken,
        actualTime: DateTime(2026, 8, 4, 8, 35),
      );

      expect(takenIntake.status, IntakeStatus.taken);
      expect(takenIntake.actualTime, isNotNull);
    });
  });

  group('Optimistic & Non-Blocking Persistence Pipeline Tests', () {
    test('MedicationProvider.saveMedication, markIntake, toggleMedicationActive, and deleteMedication update state optimistically in <16ms', () async {
      final medProvider = MedicationProvider();
      final now = DateTime.now();

      final med = Medication(
        medicationId: 'med_opt_1',
        name: 'Metformin ER',
        dosage: 500,
        unit: DosageUnit.mg,
        createdAt: now,
      );
      final schedule = MedicationSchedule(
        scheduleId: 'sched_opt_1',
        medication: med,
        startDate: now.subtract(const Duration(days: 1)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0), TimeOfDay(hour: 20, minute: 0)],
        createdAt: now,
      );

      final sw = Stopwatch()..start();
      await medProvider.saveMedication(medication: med, schedule: schedule);
      sw.stop();

      // Must complete synchronously in memory well under a single 16ms frame budget
      expect(sw.elapsedMilliseconds, lessThan(16));
      expect(medProvider.medications.length, equals(1));
      expect(medProvider.medications.first.name, equals('Metformin ER'));
      expect(medProvider.schedules.length, equals(1));
      expect(medProvider.selectedDateIntakes.length, equals(2));

      // Optimistic markIntake updates both selectedDateIntakes and historicalIntakes immediately
      final targetIntake = medProvider.selectedDateIntakes.first;
      final markSw = Stopwatch()..start();
      await medProvider.markIntake(
        intake: targetIntake,
        status: IntakeStatus.taken,
        actualTime: now,
      );
      markSw.stop();
      expect(markSw.elapsedMilliseconds, lessThan(16));
      expect(medProvider.takenIntakesCount, equals(1));
      expect(medProvider.historicalIntakes.any((i) => i.intakeId == targetIntake.intakeId && i.status == IntakeStatus.taken), isTrue);

      // Optimistic toggleMedicationActive updates activeMedicationCount & clears active intakes immediately
      await medProvider.toggleMedicationActive('med_opt_1', false);
      expect(medProvider.activeMedicationCount, equals(0));
      expect(medProvider.selectedDateIntakes, isEmpty);

      // Optimistic deleteMedication removes medication, schedule, and intakes immediately
      await medProvider.deleteMedication('med_opt_1');
      expect(medProvider.medications, isEmpty);
      expect(medProvider.schedules, isEmpty);
      expect(medProvider.historicalIntakes, isEmpty);

      medProvider.dispose();
    });

    test('TaskProvider optimistic insert, replace, delete, and bounded query limit constant work in <16ms', () async {
      final taskProvider = TaskProvider();
      expect(TaskProvider.maxActiveTasksQueryLimit, equals(250));

      final sw = Stopwatch()..start();
      final created = await taskProvider.addTask(
        title: 'Refill Prescription',
        detail: 'Call pharmacy',
        date: DateTime.now().add(const Duration(hours: 1)),
      );
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(16));
      expect(created, isNotNull);
      expect(taskProvider.tasks.length, equals(1));

      final edited = created!.copyWith(title: 'Refill Prescription Updated');
      taskProvider.replaceTaskOptimistically(edited);
      expect(taskProvider.displayTasks.first.title, equals('Refill Prescription Updated'));

      taskProvider.deleteTaskOptimistically(created.docId!);
      expect(taskProvider.tasks, isEmpty);
      expect(taskProvider.displayTasks, isEmpty);

      taskProvider.dispose();
    });
  });
}
