import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/models/drug_interaction_model.dart';
import 'package:medday_flow/models/tapering_model.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/services/drug_interaction_service.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('1. Offline Drug Interaction, Duplicate-Therapy & Timing Guard', () {
    test('Detects duplicate active molecule (Paracetamol / Acetaminophen)', () {
      final existingMed = Medication(
        medicationId: 'med_tylenol',
        name: 'Tylenol Extra Strength',
        formula: 'Acetaminophen 500mg',
        dosage: 500.0,
        unit: DosageUnit.mg,
      );

      final candidateMed = Medication(
        medicationId: 'med_panadol',
        name: 'Panadol Advance',
        formula: 'Paracetamol 500mg',
        dosage: 500.0,
        unit: DosageUnit.mg,
      );

      final alerts = DrugInteractionService.evaluate(
        candidate: candidateMed,
        activeMedications: [existingMed],
      );

      expect(alerts.isNotEmpty, isTrue);
      final dupAlert = alerts.firstWhere(
        (a) => a.type == InteractionType.duplicateTherapy,
      );
      expect(dupAlert.title, contains('Duplicate Active Molecule'));
      expect(dupAlert.conflictingMedicationName, equals('Tylenol Extra Strength'));
    });

    test('Detects duplicate pharmacological class (two NSAIDs: Ibuprofen & Naproxen)', () {
      final existingMed = Medication(
        medicationId: 'med_aleve',
        name: 'Aleve',
        formula: 'Naproxen Sodium 220mg',
        medicationClass: 'NSAID / Non-Steroidal Anti-Inflammatory',
        dosage: 220.0,
        unit: DosageUnit.mg,
      );

      final candidateMed = Medication(
        medicationId: 'med_advil',
        name: 'Advil',
        formula: 'Ibuprofen 400mg',
        medicationClass: 'NSAID / Non-Steroidal Anti-Inflammatory',
        dosage: 400.0,
        unit: DosageUnit.mg,
      );

      final alerts = DrugInteractionService.evaluate(
        candidate: candidateMed,
        activeMedications: [existingMed],
      );

      final dupAlert = alerts.firstWhere(
        (a) => a.type == InteractionType.duplicateTherapy,
      );
      expect(dupAlert.isSevere, isTrue);
      expect(dupAlert.title, contains('Duplicate Therapy'));
    });

    test('Flags major severe drug-to-drug interactions (Anticoagulant + NSAID)', () {
      final warfarin = Medication(
        medicationId: 'med_coumadin',
        name: 'Coumadin',
        formula: 'Warfarin Sodium 5mg',
        dosage: 5.0,
        unit: DosageUnit.mg,
      );

      final ibuprofen = Medication(
        medicationId: 'med_motrin',
        name: 'Motrin',
        formula: 'Ibuprofen 600mg',
        dosage: 600.0,
        unit: DosageUnit.mg,
      );

      final alerts = DrugInteractionService.evaluate(
        candidate: ibuprofen,
        activeMedications: [warfarin],
      );

      final severeDdi = alerts.firstWhere((a) => a.isSevere && a.type == InteractionType.drugInteraction);
      expect(severeDdi.title, contains('Major Bleeding Risk: Anticoagulant + NSAID'));
      expect(severeDdi.recommendation, contains('alternative pain relief'));
    });

    test('Flags severe drug interaction (ACE Inhibitor + Potassium-Sparing Diuretic)', () {
      final lisinopril = Medication(
        medicationId: 'med_lisinopril',
        name: 'Prinivil',
        formula: 'Lisinopril 20mg',
        dosage: 20.0,
        unit: DosageUnit.mg,
      );

      final spironolactone = Medication(
        medicationId: 'med_spironolactone',
        name: 'Aldactone',
        formula: 'Spironolactone 25mg',
        dosage: 25.0,
        unit: DosageUnit.mg,
      );

      final alerts = DrugInteractionService.evaluate(
        candidate: spironolactone,
        activeMedications: [lisinopril],
      );

      final severeDdi = alerts.firstWhere((a) => a.isSevere && a.type == InteractionType.drugInteraction);
      expect(severeDdi.title, contains('Severe Hyperkalemia Risk'));
    });

    test('Flags severe drug interaction (SSRI + Triptan / Tramadol)', () {
      final zoloft = Medication(
        medicationId: 'med_zoloft',
        name: 'Zoloft',
        formula: 'Sertraline HCl 50mg',
        dosage: 50.0,
        unit: DosageUnit.mg,
      );

      final imitrex = Medication(
        medicationId: 'med_imitrex',
        name: 'Imitrex',
        formula: 'Sumatriptan Succinate 50mg',
        dosage: 50.0,
        unit: DosageUnit.mg,
      );

      final alerts = DrugInteractionService.evaluate(
        candidate: imitrex,
        activeMedications: [zoloft],
      );

      final severeDdi = alerts.firstWhere((a) => a.isSevere && a.type == InteractionType.drugInteraction);
      expect(severeDdi.title, contains('Serotonin Syndrome Warning'));
    });

    test('Surfaces evidence-based food & mineral timing tips (Levothyroxine)', () {
      final synthroid = Medication(
        medicationId: 'med_synthroid',
        name: 'Synthroid',
        formula: 'Levothyroxine Sodium 100mcg',
        dosage: 100.0,
        unit: DosageUnit.mcg,
      );

      final alerts = DrugInteractionService.evaluate(
        candidate: synthroid,
        activeMedications: [],
      );

      final timingTip = alerts.firstWhere((a) => a.type == InteractionType.foodSpacing);
      expect(timingTip.isTimingTip, isTrue);
      expect(timingTip.title, contains('Empty Stomach & Mineral Spacing: Levothyroxine'));
      expect(timingTip.recommendation, contains('4 hours'));
    });

    test('Passes cleanly with zero alerts for compatible, non-conflicting medications', () {
      final amoxicillin = Medication(
        medicationId: 'med_amox',
        name: 'Amoxil',
        formula: 'Amoxicillin Trihydrate 500mg',
        dosage: 500.0,
        unit: DosageUnit.mg,
      );

      final paracetamol = Medication(
        medicationId: 'med_para',
        name: 'Panadol',
        formula: 'Paracetamol 500mg',
        dosage: 500.0,
        unit: DosageUnit.mg,
      );

      final alerts = DrugInteractionService.evaluate(
        candidate: amoxicillin,
        activeMedications: [paracetamol],
      );

      // Amoxicillin + Paracetamol has no dangerous DDI or duplicate class
      final severeOrDupAlerts = alerts.where((a) => a.type != InteractionType.foodSpacing).toList();
      expect(severeOrDupAlerts, isEmpty);
    });
  });

  group('2. Routine-Anchored Habit-Stacking Triggers', () {
    test('Habit stacking properties serialize and deserialize seamlessly', () {
      final med = Medication(
        medicationId: 'med_habit_1',
        name: 'Metformin',
        dosage: 500.0,
        unit: DosageUnit.mg,
        linkedTaskId: 'task_coffee',
        linkedTaskTitle: 'Morning Coffee',
        triggerOffsetMinutes: 15,
      );

      expect(med.isHabitStacked, isTrue);
      expect(med.linkedTaskId, equals('task_coffee'));
      expect(med.linkedTaskTitle, equals('Morning Coffee'));
      expect(med.triggerOffsetMinutes, equals(15));

      final map = med.toMap();
      final fromMap = Medication.fromMap(map, 'med_habit_1');
      expect(fromMap.isHabitStacked, isTrue);
      expect(fromMap.linkedTaskId, equals('task_coffee'));
      expect(fromMap.linkedTaskTitle, equals('Morning Coffee'));
      expect(fromMap.triggerOffsetMinutes, equals(15));

      final schedule = MedicationSchedule(
        scheduleId: 'sched_habit_1',
        medication: med,
        startDate: DateTime(2026, 1, 1),
        timesPerDay: [const TimeOfDay(hour: 8, minute: 0)],
        linkedTaskId: 'task_coffee',
        linkedTaskTitle: 'Morning Coffee',
        triggerOffsetMinutes: 15,
      );

      expect(schedule.isHabitStacked, isTrue);
      final schedMap = schedule.toMap();
      final schedFromMap = MedicationSchedule.fromMap(schedMap, 'sched_habit_1');
      expect(schedFromMap.isHabitStacked, isTrue);
      expect(schedFromMap.linkedTaskId, equals('task_coffee'));
      expect(schedFromMap.linkedTaskTitle, equals('Morning Coffee'));
      expect(schedFromMap.triggerOffsetMinutes, equals(15));
    });

    test('TaskProvider checkHabitStackOnTaskCompleted triggers prompt for due dose', () {
      final taskProvider = TaskProvider();
      final medProvider = MedicationProvider();

      final med = Medication(
        medicationId: 'med_bp',
        name: 'Lisinopril',
        dosage: 10.0,
        unit: DosageUnit.mg,
        linkedTaskId: 'task_breakfast_99',
        linkedTaskTitle: 'Breakfast',
      );

      final schedule = MedicationSchedule(
        scheduleId: 'sched_bp',
        medication: med,
        startDate: DateTime(2026, 1, 1),
        timesPerDay: [const TimeOfDay(hour: 8, minute: 0)],
        linkedTaskId: 'task_breakfast_99',
        linkedTaskTitle: 'Breakfast',
      );

      medProvider.setTestData(
        schedules: [schedule],
        medications: [med],
      );

      final completedTask = Task(
        docId: 'task_breakfast_99',
        title: 'Breakfast',
        detail: 'Morning breakfast',
        date: DateTime.now(),
        isCompleted: true,
        completedAt: DateTime.now(),
      );

      // Trigger habit stack
      taskProvider.checkHabitStackOnTaskCompleted(
        task: completedTask,
        medicationProvider: medProvider,
      );

      expect(taskProvider.habitStackTrigger.value, isNotNull);
      final trigger = taskProvider.habitStackTrigger.value!;
      expect(trigger.taskId, equals('task_breakfast_99'));
      expect(trigger.taskTitle, equals('Breakfast'));
      expect(trigger.schedule.medication.name, equals('Lisinopril'));
      expect(trigger.intake.status, equals(IntakeStatus.pending));

      // Reset
      taskProvider.clearTasks();
      expect(taskProvider.habitStackTrigger.value, isNull);
    });
  });

  group('3. Visual Tapering & Titration Schedule Engine', () {
    test('Calculates multi-step dates, doses, and exact total units', () {
      final start = DateTime(2026, 11, 1);
      final steps = [
        TaperingStep(
          stepNumber: 1,
          startDate: start,
          endDate: start.add(const Duration(days: 6)), // 7 days (Nov 1 - Nov 7)
          dosageAmount: 40.0,
          dosesPerDay: 1,
          label: 'Phase 1 • 40 mg',
        ),
        TaperingStep(
          stepNumber: 2,
          startDate: start.add(const Duration(days: 7)), // Nov 8 - Nov 14
          endDate: start.add(const Duration(days: 13)),
          dosageAmount: 30.0,
          dosesPerDay: 1,
          label: 'Phase 2 • 30 mg',
        ),
        TaperingStep(
          stepNumber: 3,
          startDate: start.add(const Duration(days: 14)), // Nov 15 - Nov 21
          endDate: start.add(const Duration(days: 20)),
          dosageAmount: 20.0,
          dosesPerDay: 1,
          label: 'Phase 3 • 20 mg',
        ),
        TaperingStep(
          stepNumber: 4,
          startDate: start.add(const Duration(days: 21)), // Nov 22 - Nov 28
          endDate: start.add(const Duration(days: 27)),
          dosageAmount: 10.0,
          dosesPerDay: 1,
          label: 'Phase 4 • 10 mg',
        ),
      ];

      // Exact total tablets: 7 + 7 + 7 + 7 = 28 tablets
      final totalPills = TaperingStep.calculateTotalUnits(steps);
      expect(totalPills, equals(28));

      final med = Medication(
        medicationId: 'med_prednisone',
        name: 'Prednisone',
        dosage: 40.0,
        unit: DosageUnit.mg,
      );

      final schedule = MedicationSchedule(
        scheduleId: 'sched_prednisone',
        medication: med,
        startDate: start,
        endDate: steps.last.endDate,
        timesPerDay: [const TimeOfDay(hour: 8, minute: 0)],
        taperingSteps: steps,
      );

      expect(schedule.isTapering, isTrue);

      // Phase 1 check (Nov 3)
      final stepDay3 = schedule.getActiveTaperingStep(DateTime(2026, 11, 3));
      expect(stepDay3, isNotNull);
      expect(stepDay3!.stepNumber, equals(1));
      expect(stepDay3.dosageAmount, equals(40.0));

      // Phase 3 check (Nov 18)
      final stepDay18 = schedule.getActiveTaperingStep(DateTime(2026, 11, 18));
      expect(stepDay18, isNotNull);
      expect(stepDay18!.stepNumber, equals(3));
      expect(stepDay18.dosageAmount, equals(20.0));

      // Intakes generated on Phase 3 inherit step dosage and label
      final intakesDay18 = schedule.generateIntakesForDate(DateTime(2026, 11, 18));
      expect(intakesDay18.length, equals(1));
      expect(intakesDay18.first.dosageTaken, equals(20.0));
      expect(intakesDay18.first.notes, equals('Phase 3 • 20 mg'));

      // Check course completion (Nov 29 is after last step end date)
      expect(schedule.isTaperingCompleted(DateTime(2026, 11, 29)), isTrue);
      // Intakes after final date are empty
      final intakesAfter = schedule.generateIntakesForDate(DateTime(2026, 11, 29));
      expect(intakesAfter, isEmpty);
    });

    test('TaperingStep serialization and deserialization', () {
      final step = TaperingStep(
        stepNumber: 1,
        startDate: DateTime(2026, 1, 1),
        endDate: DateTime(2026, 1, 7),
        dosageAmount: 50.0,
        dosesPerDay: 2,
        label: 'Phase 1 • 50 mg BID',
      );

      expect(step.durationDays, equals(7));
      expect(step.totalUnits, equals(14)); // 7 days * 2 doses/day

      final map = step.toMap();
      expect(map['stepNumber'], equals(1));
      expect(map['dosageAmount'], equals(50.0));
      expect(map['dosesPerDay'], equals(2));

      final fromMap = TaperingStep.fromMap(map);
      expect(fromMap.stepNumber, equals(1));
      expect(fromMap.dosageAmount, equals(50.0));
      expect(fromMap.dosesPerDay, equals(2));
      expect(fromMap.label, equals('Phase 1 • 50 mg BID'));
    });
  });

  group('4. Backward Compatibility with Legacy Firestore Documents', () {
    test('Handles legacy Medication document without habit-stacking fields', () {
      final legacyMap = <String, dynamic>{
        'medicationId': 'legacy_med_001',
        'name': 'Aspirin',
        'dosage': 81.0,
        'unit': 'mg',
        'color': '#2563EB',
        'icon': '💊',
        'createdAt': Timestamp.now(),
        'isActive': true,
      };

      final med = Medication.fromMap(legacyMap);
      expect(med.medicationId, equals('legacy_med_001'));
      expect(med.name, equals('Aspirin'));
      expect(med.isHabitStacked, isFalse);
      expect(med.linkedTaskId, isNull);
      expect(med.linkedTaskTitle, isNull);
      expect(med.triggerOffsetMinutes, equals(0));
    });

    test('Handles legacy MedicationSchedule document without habit-stacking or tapering steps', () {
      final legacyScheduleMap = <String, dynamic>{
        'scheduleId': 'legacy_sched_001',
        'medicationId': 'legacy_med_001',
        'medicationName': 'Aspirin',
        'dosage': 81.0,
        'startDate': Timestamp.now(),
        'frequency': 'daily',
        'timesPerDay': [
          {'hour': 9, 'minute': 0}
        ],
        'daysOfWeek': [0, 1, 2, 3, 4, 5, 6],
        'createdAt': Timestamp.now(),
      };

      final schedule = MedicationSchedule.fromMap(legacyScheduleMap);
      expect(schedule.scheduleId, equals('legacy_sched_001'));
      expect(schedule.isHabitStacked, isFalse);
      expect(schedule.isTapering, isFalse);
      expect(schedule.linkedTaskId, isNull);
      expect(schedule.taperingSteps, isNull);
      expect(schedule.getActiveTaperingStep(DateTime.now()), isNull);
      expect(schedule.isTaperingCompleted(DateTime.now()), isFalse);

      final intakes = schedule.generateIntakesForDate(DateTime.now());
      expect(intakes.length, equals(1));
      expect(intakes.first.notes, isNull);
    });
  });
}
