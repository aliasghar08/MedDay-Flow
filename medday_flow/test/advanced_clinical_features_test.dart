import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/services/drug_interaction_service.dart';
import 'package:medday_flow/services/medication_analytics_service.dart';
import 'package:medday_flow/services/medication_pdf_report_service.dart';
import 'package:medday_flow/services/native_ocr_service.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';
import 'package:medday_flow/utils/medication_model/symptom_log.dart';
import 'package:medday_flow/widgets/digital_pillbox_view.dart';
import 'package:medday_flow/widgets/medication_pill_graphic.dart';
import 'package:medday_flow/widgets/pill_identifier_sheet.dart';

void main() {
  group('1. Digital Pillbox & Loose Pill Visual Matcher', () {
    testWidgets('DigitalPillboxView renders 4 compartments and All Taken lid',
        (tester) async {
      final morningMed = Medication(
        medicationId: 'med_am',
        name: 'Lisinopril',
        dosage: 10,
        unit: DosageUnit.mg,
        shape: 'round',
        color: '#2563EB',
      );
      final nightMed = Medication(
        medicationId: 'med_pm',
        name: 'Atorvastatin',
        dosage: 20,
        unit: DosageUnit.mg,
        shape: 'oval',
        color: '#F1F5F9',
      );

      final morningSchedule = MedicationSchedule(
        scheduleId: 'sched_am',
        medication: morningMed,
        startDate: DateTime(2026, 12, 1),
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0)],
      );
      final nightSchedule = MedicationSchedule(
        scheduleId: 'sched_pm',
        medication: nightMed,
        startDate: DateTime(2026, 12, 1),
        timesPerDay: const [TimeOfDay(hour: 22, minute: 0)],
      );

      final loggedIds = <String>[];
      final intakesByWindow = <String, List<MedicationIntake>>{
        'Morning': [
          MedicationIntake(
            intakeId: 'i_am',
            schedule: morningSchedule,
            scheduledTime: DateTime(2026, 12, 3, 8, 0),
            status: IntakeStatus.taken,
            actualTime: DateTime(2026, 12, 3, 8, 5),
          ),
        ],
        'Afternoon': const [],
        'Evening': const [],
        'Night': [
          MedicationIntake(
            intakeId: 'i_pm',
            schedule: nightSchedule,
            scheduledTime: DateTime(2026, 12, 3, 22, 0),
            status: IntakeStatus.pending,
          ),
        ],
      };

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DigitalPillboxView(
                intakesByWindow: intakesByWindow,
                onLogIntake: (intake) async {
                  loggedIds.add(intake.intakeId);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Morning'), findsOneWidget);
      expect(find.text('Afternoon'), findsOneWidget);
      expect(find.text('Evening'), findsOneWidget);
      expect(find.text('Night'), findsOneWidget);
      expect(find.text('All Taken'), findsOneWidget);

      await tester.tap(find.text('Atorvastatin'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(loggedIds, ['i_pm']);
    });

    test('PillCabinetIndex matches loose pill by shape and colors in O(1)', () {
      final med1 = Medication(
        medicationId: 'm1',
        name: 'Amoxicillin',
        dosage: 500,
        unit: DosageUnit.mg,
        shape: 'capsule',
        color: '#EF4444',
        secondaryColor: '#F1F5F9',
      );
      final med2 = Medication(
        medicationId: 'm2',
        name: 'Metformin',
        dosage: 500,
        unit: DosageUnit.mg,
        shape: 'oval',
        color: '#F1F5F9',
      );
      final inactive = Medication(
        medicationId: 'm3',
        name: 'Old Pill',
        dosage: 10,
        unit: DosageUnit.mg,
        shape: 'capsule',
        color: '#EF4444',
        isActive: false,
      );

      final index = PillCabinetIndex([med1, med2, inactive]);

      expect(
        index.match(
          shape: MedicationShape.capsule,
          primaryColorHex: '#EF4444',
          secondaryColorHex: '#F1F5F9',
        ),
        [med1],
      );
      expect(
        index.match(shape: MedicationShape.oval, primaryColorHex: '#F1F5F9'),
        [med2],
      );
      expect(index.match(shape: MedicationShape.inhaler), isEmpty);
    });
  });

  group('2. OCR Text-to-ML Pipeline', () {
    test('parseOcrLines extracts formula, dosage, unit, shape, and drug class',
        () {
      final result = NativeOcrService.parseOcrLines([
        'Rx #4489120',
        'Atorvastatin Calcium 20 mg Tablets',
        'Take 1 tablet by mouth once daily at bedtime',
      ]);

      expect(result.hasAnyData, isTrue);
      expect(result.dosage, 20.0);
      expect(result.unit, DosageUnit.mg);
      expect(result.shape, MedicationShape.round);
      expect(result.medicationClass, isNotNull);
      expect(result.formula?.toLowerCase(), contains('atorvastatin'));
    });
  });

  group('3. Post-Dose Symptom & Vitals Correlation + PDF Report', () {
    test('correlates symptoms within 90 minutes of intake and includes in PDF',
        () async {
      final med = Medication(
        medicationId: 'med_bp',
        name: 'Lisinopril',
        dosage: 10,
        unit: DosageUnit.mg,
      );
      final schedule = MedicationSchedule(
        scheduleId: 'sched_bp',
        medication: med,
        startDate: DateTime(2026, 12, 1),
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0)],
      );
      final intakeTime = DateTime(2026, 12, 3, 8, 0);
      final intake = MedicationIntake(
        intakeId: 'intake_bp_1',
        schedule: schedule,
        scheduledTime: intakeTime,
        actualTime: intakeTime,
        status: IntakeStatus.taken,
      );

      final withinWindow = SymptomLog(
        id: 'sym_1',
        medicationId: 'med_bp',
        timestamp: intakeTime.add(const Duration(minutes: 45)),
        symptomTags: const ['Dizzy'],
        systolicBp: 112,
        diastolicBp: 74,
      );
      final outsideWindow = SymptomLog(
        id: 'sym_2',
        medicationId: 'med_bp',
        timestamp: intakeTime.add(const Duration(minutes: 150)),
        symptomTags: const ['Headache'],
      );

      final summary = MedicationAnalyticsService.correlateSymptomsWithIntakes(
        intakes: [intake],
        symptomLogs: [withinWindow, outsideWindow],
      );

      expect(summary.totalLogs, 2);
      expect(summary.correlatedCount, 1);
      expect(summary.tagCounts['Dizzy'], 1);
      expect(summary.tagCounts.containsKey('Headache'), isFalse);
      expect(summary.averageSystolicBp, 112);

      final pdfBytes = await MedicationPdfReportService.generatePdfDocument(
        medication: med,
        history: [intake],
        schedule: schedule,
        symptomLogs: [withinWindow, outsideWindow],
      );
      expect(pdfBytes.isNotEmpty, isTrue);
    });
  });

  group('4. PRN Cooldown & 24h Cumulative Molecule Ceiling', () {
    test('sums Paracetamol & Acetaminophen across combination drugs over 24h',
        () {
      final now = DateTime(2026, 12, 3, 18, 0);
      final panadol = Medication(
        medicationId: 'med_panadol',
        name: 'Panadol',
        formula: 'Paracetamol',
        dosage: 500,
        unit: DosageUnit.mg,
      );
      final tylenol = Medication(
        medicationId: 'med_tylenol',
        name: 'Tylenol Extra',
        formula: 'Acetaminophen',
        dosage: 1000,
        unit: DosageUnit.mg,
      );

      final s1 = MedicationSchedule(
        scheduleId: 's_panadol',
        medication: panadol,
        startDate: now.subtract(const Duration(days: 2)),
        frequency: MedicationFrequency.asNeeded,
        minHoursBetweenDoses: 6,
        maxDailyDoseAmount: 3000,
      );
      final s2 = MedicationSchedule(
        scheduleId: 's_tylenol',
        medication: tylenol,
        startDate: now.subtract(const Duration(days: 2)),
        frequency: MedicationFrequency.asNeeded,
      );

      final roundTrip = MedicationSchedule.fromMap(s1.toMap());
      expect(roundTrip.minHoursBetweenDoses, 6);
      expect(roundTrip.maxDailyDoseAmount, 3000);

      final intakes = [
        MedicationIntake(
          intakeId: 'p1',
          schedule: s1,
          scheduledTime: now.subtract(const Duration(hours: 4)),
          actualTime: now.subtract(const Duration(hours: 4)),
          status: IntakeStatus.taken,
          dosageTaken: 1000,
        ),
        MedicationIntake(
          intakeId: 't1',
          schedule: s2,
          scheduledTime: now.subtract(const Duration(hours: 10)),
          actualTime: now.subtract(const Duration(hours: 10)),
          status: IntakeStatus.taken,
          dosageTaken: 1500,
        ),
        // Older than 24h — must be excluded
        MedicationIntake(
          intakeId: 'old',
          schedule: s1,
          scheduledTime: now.subtract(const Duration(hours: 30)),
          actualTime: now.subtract(const Duration(hours: 30)),
          status: IntakeStatus.taken,
          dosageTaken: 1000,
        ),
      ];

      final cumulative = DrugInteractionService.calculateCumulativeMolecule24h(
        candidate: panadol,
        intakes: intakes,
        referenceTime: now,
      );

      expect(cumulative, 2500.0);
    });
  });

  group('5. Pharmacy Refill Forecaster & Serialization', () {
    test('Medication pharmacy fields round-trip cleanly', () {
      final expiry = DateTime(2027, 6, 15);
      final med = Medication(
        medicationId: 'med_rx',
        name: 'Metformin',
        dosage: 500,
        unit: DosageUnit.mg,
        currentSupply: 8,
        remainingRefills: 2,
        rxNumber: 'RX-99102',
        pharmacyName: 'CVS Pharmacy',
        pharmacyPhone: '555-0199',
        prescriptionExpiryDate: expiry,
      );

      final restored = Medication.fromMap(med.toMap());
      expect(restored.currentSupply, 8);
      expect(restored.remainingRefills, 2);
      expect(restored.rxNumber, 'RX-99102');
      expect(restored.pharmacyName, 'CVS Pharmacy');
      expect(restored.pharmacyPhone, '555-0199');
      expect(restored.prescriptionExpiryDate?.year, 2027);
    });
  });
}
