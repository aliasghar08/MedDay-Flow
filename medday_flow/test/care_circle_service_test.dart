import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/models/care_circle_model.dart';
import 'package:medday_flow/services/care_circle_service.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';

void main() {
  group('CareCircleService & Models Tests', () {
    test('generateInviteCode produces 6-character uppercase alphanumeric code with unambiguous chars', () {
      final code = CareCircleService.generateInviteCode();
      expect(code.length, equals(6));
      expect(RegExp(r'^[A-Z0-9]{6}$').hasMatch(code), isTrue);
      // Ensure excluded ambiguous chars (0, O, 1, I) are not present
      expect(code.contains('0'), isFalse);
      expect(code.contains('O'), isFalse);
      expect(code.contains('1'), isFalse);
      expect(code.contains('I'), isFalse);
    });

    test('CareSharingScope serializes and deserializes accurately', () {
      const scopeAll = CareSharingScope(type: SharingScopeType.allMedications);
      expect(scopeAll.isAllMedications, isTrue);
      expect(scopeAll.isSelectedOnly, isFalse);
      expect(scopeAll.isMedicationAllowed('med_123'), isTrue);

      final mapAll = scopeAll.toMap();
      final fromMapAll = CareSharingScope.fromMap(mapAll);
      expect(fromMapAll.isAllMedications, isTrue);

      const scopeSelected = CareSharingScope(
        type: SharingScopeType.selectedOnly,
        allowedMedicationIds: ['med_1', 'med_2'],
      );
      expect(scopeSelected.isSelectedOnly, isTrue);
      expect(scopeSelected.isMedicationAllowed('med_1'), isTrue);
      expect(scopeSelected.isMedicationAllowed('med_3'), isFalse);

      final mapSelected = scopeSelected.toMap();
      final fromMapSelected = CareSharingScope.fromMap(mapSelected);
      expect(fromMapSelected.isSelectedOnly, isTrue);
      expect(fromMapSelected.allowedMedicationIds, containsAll(['med_1', 'med_2']));
    });

    test('CareInvite validation and expiration', () {
      final now = DateTime.now();
      final validInvite = CareInvite(
        code: 'ABC999',
        ownerUid: 'user_1',
        ownerName: 'Alice',
        scope: const CareSharingScope(),
        createdAt: now.subtract(const Duration(hours: 1)),
        expiresAt: now.add(const Duration(hours: 23)),
      );

      expect(validInvite.isValid, isTrue);
      expect(validInvite.isExpired, isFalse);
      expect(validInvite.isUsed, isFalse);

      final expiredInvite = CareInvite(
        code: 'EXP123',
        ownerUid: 'user_1',
        ownerName: 'Alice',
        scope: const CareSharingScope(),
        createdAt: now.subtract(const Duration(hours: 25)),
        expiresAt: now.subtract(const Duration(hours: 1)),
      );

      expect(expiredInvite.isExpired, isTrue);
      expect(expiredInvite.isValid, isFalse);

      final usedInvite = CareInvite(
        code: 'USD123',
        ownerUid: 'user_1',
        ownerName: 'Alice',
        scope: const CareSharingScope(),
        createdAt: now.subtract(const Duration(hours: 2)),
        expiresAt: now.add(const Duration(hours: 22)),
        isUsed: true,
        usedByUid: 'caregiver_42',
      );

      expect(usedInvite.isUsed, isTrue);
      expect(usedInvite.isValid, isFalse);
    });

    test('ActiveProfileContext correctly identifies self vs dependent vs monitored member and readOnly', () {
      const selfContext = ActiveProfileContext.self(uid: 'uid_1', displayName: 'My Schedule');
      expect(selfContext.isSelf, isTrue);
      expect(selfContext.isDependent, isFalse);
      expect(selfContext.isMonitoredMember, isFalse);
      expect(selfContext.isReadOnly, isFalse);

      final dep = ManagedDependent(
        id: 'dep_1',
        name: 'Tommy',
        relationship: 'Child',
        wakingDayCutoffHour: 4,
        createdAt: DateTime.now(),
      );
      final depContext = ActiveProfileContext.fromDependent(dep);
      expect(depContext.isSelf, isFalse);
      expect(depContext.isDependent, isTrue);
      expect(depContext.isMonitoredMember, isFalse);
      expect(depContext.isReadOnly, isFalse);
      expect(depContext.displayName, equals('Tommy'));

      final patient = MonitoredPatient(
        patientUid: 'patient_99',
        displayName: 'Grandma',
        scope: const CareSharingScope(),
        linkedAt: DateTime.now(),
      );
      final monitoredContext = ActiveProfileContext.fromMonitored(patient);
      expect(monitoredContext.isSelf, isFalse);
      expect(monitoredContext.isDependent, isFalse);
      expect(monitoredContext.isMonitoredMember, isTrue);
      expect(monitoredContext.isReadOnly, isTrue);
      expect(monitoredContext.displayName, equals('Grandma'));
    });

    test('CareSharingScope filters intakes correctly in CareCircleService.filterIntakesByScope', () {
      final med1 = Medication(
        medicationId: 'med_1',
        name: 'Metformin',
        dosage: 500.0,
        unit: DosageUnit.mg,
        color: '#2563EB',
        icon: '💊',
        createdAt: DateTime.now(),
      );
      final med2 = Medication(
        medicationId: 'med_2',
        name: 'Lisinopril',
        dosage: 10.0,
        unit: DosageUnit.mg,
        color: '#10B981',
        icon: '💊',
        createdAt: DateTime.now(),
      );

      final intake1 = MedicationIntake(
        intakeId: 'int_1',
        scheduledTime: DateTime.now(),
        schedule: MedicationSchedule(
          scheduleId: 'sch_1',
          startDate: DateTime(2026, 1, 1),
          timesPerDay: [const TimeOfDay(hour: 8, minute: 0)],
          frequency: MedicationFrequency.daily,
          medication: med1,
        ),
      );

      final intake2 = MedicationIntake(
        intakeId: 'int_2',
        scheduledTime: DateTime.now(),
        schedule: MedicationSchedule(
          scheduleId: 'sch_2',
          startDate: DateTime(2026, 1, 1),
          timesPerDay: [const TimeOfDay(hour: 12, minute: 0)],
          frequency: MedicationFrequency.daily,
          medication: med2,
        ),
      );

      final allIntakes = [intake1, intake2];

      // All scope
      const allScope = CareSharingScope(type: SharingScopeType.allMedications);
      final filteredAll = CareCircleService.filterIntakesByScope(allIntakes, allScope);
      expect(filteredAll.length, equals(2));

      // Selected scope (only med_1)
      const selectedScope = CareSharingScope(
        type: SharingScopeType.selectedOnly,
        allowedMedicationIds: ['med_1'],
      );
      final filteredSelected = CareCircleService.filterIntakesByScope(allIntakes, selectedScope);
      expect(filteredSelected.length, equals(1));
      expect(filteredSelected.first.schedule.medication.medicationId, equals('med_1'));
    });

    test('CareCircleService.checkMissedDoses identifies overdue doses > 30 minutes', () {
      final now = DateTime(2026, 11, 18, 14, 0); // 2:00 PM

      final med = Medication(
        medicationId: 'med_cardio',
        name: 'Amlodipine',
        dosage: 5.0,
        unit: DosageUnit.mg,
        color: '#3B82F6',
        icon: '💊',
        createdAt: DateTime.now(),
      );

      // Dose 1: Scheduled at 1:15 PM (45 mins ago, overdue > 30 mins) -> Should trigger alert
      final overdueIntake = MedicationIntake(
        intakeId: 'overdue_1',
        scheduledTime: DateTime(2026, 11, 18, 13, 15),
        status: IntakeStatus.pending,
        schedule: MedicationSchedule(
          scheduleId: 'sch_overdue',
          startDate: DateTime(2026, 1, 1),
          timesPerDay: [const TimeOfDay(hour: 13, minute: 15)],
          frequency: MedicationFrequency.daily,
          medication: med,
        ),
      );

      // Dose 2: Scheduled at 1:45 PM (15 mins ago, overdue < 30 mins grace window) -> Should NOT trigger
      final recentIntake = MedicationIntake(
        intakeId: 'recent_1',
        scheduledTime: DateTime(2026, 11, 18, 13, 45),
        status: IntakeStatus.pending,
        schedule: MedicationSchedule(
          scheduleId: 'sch_recent',
          startDate: DateTime(2026, 1, 1),
          timesPerDay: [const TimeOfDay(hour: 13, minute: 45)],
          frequency: MedicationFrequency.daily,
          medication: med,
        ),
      );

      // Dose 3: Scheduled at 1:00 PM (60 mins ago), but already marked taken -> Should NOT trigger
      final takenIntake = MedicationIntake(
        intakeId: 'taken_1',
        scheduledTime: DateTime(2026, 11, 18, 13, 0),
        status: IntakeStatus.taken,
        actualTime: DateTime(2026, 11, 18, 13, 5),
        schedule: MedicationSchedule(
          scheduleId: 'sch_taken',
          startDate: DateTime(2026, 1, 1),
          timesPerDay: [const TimeOfDay(hour: 13, minute: 0)],
          frequency: MedicationFrequency.daily,
          medication: med,
        ),
      );

      // Dose 4: Scheduled at 1:00 PM, but marked skipped -> Should NOT trigger
      final skippedIntake = MedicationIntake(
        intakeId: 'skipped_1',
        scheduledTime: DateTime(2026, 11, 18, 13, 0),
        status: IntakeStatus.skipped,
        schedule: MedicationSchedule(
          scheduleId: 'sch_skipped',
          startDate: DateTime(2026, 1, 1),
          timesPerDay: [const TimeOfDay(hour: 13, minute: 0)],
          frequency: MedicationFrequency.daily,
          medication: med,
        ),
      );

      final alerts = CareCircleService.checkMissedDoses(
        patientUid: 'patient_42',
        patientName: 'Grandma Mary',
        intakes: [overdueIntake, recentIntake, takenIntake, skippedIntake],
        now: now,
      );

      expect(alerts.length, equals(1));
      final alert = alerts.first;
      expect(alert.intakeId, equals('overdue_1'));
      expect(alert.patientUid, equals('patient_42'));
      expect(alert.patientName, equals('Grandma Mary'));
      expect(alert.medicationName, equals('Amlodipine'));
      expect(alert.deduplicationKey, equals('patient_42_overdue_1_2026_11_18'));
    });
  });
}
