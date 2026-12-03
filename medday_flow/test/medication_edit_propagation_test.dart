import 'package:firebase_auth/firebase_auth.dart' as firebase_auth;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/providers/auth_provider.dart' as app_auth;
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/screens/add_medication_page.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';

class _FakeFirebaseUser extends Fake implements firebase_auth.User {
  @override
  String get uid => 'test_user_1';
}

class _FakeAuthProvider extends ChangeNotifier
    implements app_auth.AuthProvider {
  final firebase_auth.User _user = _FakeFirebaseUser();

  @override
  firebase_auth.User? get user => _user;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}


class _TestMedicationProvider extends MedicationProvider {
  _TestMedicationProvider({
    required List<Medication> meds,
    required List<MedicationSchedule> scheds,
    required List<MedicationIntake> intakes,
  }) {
    setTestData(
      medications: meds,
      schedules: scheds,
      intakes: intakes,
    );
  }

  @override
  bool get isInitialLoading => false;

  @override
  bool get isLoading => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MedicationEditDiff Classification', () {
    final baseDate = DateTime(2026, 12, 3);
    final baseMed = Medication(
      medicationId: 'med_1',
      name: 'Metformin',
      formula: 'Metformin HCl',
      medicationClass: 'Biguanide',
      shape: 'oval',
      color: '#FFFFFF',
      dosage: 500,
      unit: DosageUnit.mg,
    );
    final baseSched = MedicationSchedule(
      scheduleId: 'sched_1',
      medication: baseMed,
      startDate: baseDate,
      frequency: MedicationFrequency.daily,
      timesPerDay: const [TimeOfDay(hour: 8, minute: 0), TimeOfDay(hour: 20, minute: 0)],
      instructions: 'Take with meals',
    );

    test('Intrinsic-only edits set hasIntrinsicMedicineChanges without timing/dosage', () {
      final editedMed = baseMed.copyWith(
        name: 'Glucophage XR',
        formula: 'Metformin Extended Release',
        shape: 'capsule',
        color: '#2563EB',
        secondaryColor: '#93C5FD',
      );
      final editedSched = baseSched.copyWith(
        medication: editedMed,
        instructions: 'Take after dinner',
      );

      final diff = MedicationEditDiff.compare(
        oldMedication: baseMed,
        newMedication: editedMed,
        oldSchedule: baseSched,
        newSchedule: editedSched,
      );

      expect(diff.hasIntrinsicMedicineChanges, isTrue);
      expect(diff.hasTimingOrDosageChanges, isFalse);
    });

    test('Timing & dosage edits set hasTimingOrDosageChanges without intrinsic changes', () {
      final editedMed = baseMed.copyWith(dosage: 1000);
      final editedSched = baseSched.copyWith(
        medication: editedMed,
        timesPerDay: const [TimeOfDay(hour: 9, minute: 0), TimeOfDay(hour: 21, minute: 0)],
      );

      final diff = MedicationEditDiff.compare(
        oldMedication: baseMed,
        newMedication: editedMed,
        oldSchedule: baseSched,
        newSchedule: editedSched,
      );

      expect(diff.hasIntrinsicMedicineChanges, isFalse);
      expect(diff.hasTimingOrDosageChanges, isTrue);
      expect(diff.hasDosageChange, isTrue);
      expect(diff.hasTimeChange, isTrue);
    });
  });

  group('MedicationProvider Smart Edit Propagation', () {
    test('Intrinsic medicine edit propagates globally to upcoming, completed today, and historical intakes', () async {
      final now = DateTime.now();
      final logicalToday = MedicationIntake.getLogicalDate(now);
      final yesterday = logicalToday.subtract(const Duration(days: 1));

      final med = Medication(
        medicationId: 'med_global_1',
        name: 'Lisinopril',
        formula: 'Lisinopril Dihydrate',
        shape: 'round',
        color: '#EF4444',
        dosage: 10,
        unit: DosageUnit.mg,
      );
      final sched = MedicationSchedule(
        scheduleId: 'sched_global_1',
        medication: med,
        startDate: yesterday,
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0), TimeOfDay(hour: 23, minute: 30)],
      );

      final yesterdayTaken = MedicationIntake(
        schedule: sched,
        scheduledTime: DateTime(yesterday.year, yesterday.month, yesterday.day, 8, 0),
        actualTime: DateTime(yesterday.year, yesterday.month, yesterday.day, 8, 5),
        status: IntakeStatus.taken,
        dosageTaken: 10,
      );
      final todayTaken = MedicationIntake(
        schedule: sched,
        scheduledTime: DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 8, 0),
        actualTime: DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 8, 3),
        status: IntakeStatus.taken,
        dosageTaken: 10,
      );
      final todayUpcoming = MedicationIntake(
        schedule: sched,
        scheduledTime: DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 23, 30),
        status: IntakeStatus.pending,
      );

      final provider = _TestMedicationProvider(
        meds: [med],
        scheds: [sched],
        intakes: [todayTaken, todayUpcoming],
      );
      // Seed historical yesterday intake into _rawRecordedIntakes
      provider.simulateSnapshotMergeForTesting([yesterdayTaken], isFromCache: false);

      final updatedMed = med.copyWith(
        name: 'Prinivil',
        formula: 'Lisinopril USP',
        shape: 'capsule',
        color: '#10B981',
        secondaryColor: '#FFFFFF',
      );
      final updatedSched = sched.copyWith(medication: updatedMed);

      await provider.saveMedication(
        medication: updatedMed,
        schedule: updatedSched,
      );

      // Today's completed & upcoming intakes updated
      final todayCompletedAfter = provider.selectedDateIntakes.firstWhere(
        (i) => i.intakeId == todayTaken.intakeId,
      );
      final todayPendingAfter = provider.selectedDateIntakes.firstWhere(
        (i) => i.intakeId == todayUpcoming.intakeId,
      );
      expect(todayCompletedAfter.schedule.medication.name, 'Prinivil');
      expect(todayCompletedAfter.schedule.medication.shape, 'capsule');
      expect(todayCompletedAfter.schedule.medication.color, '#10B981');
      expect(todayPendingAfter.schedule.medication.name, 'Prinivil');
      expect(todayPendingAfter.schedule.medication.formula, 'Lisinopril USP');

      // Yesterday's historical intake updated globally
      final histAfter = provider.historicalIntakes.firstWhere(
        (i) => i.intakeId == yesterdayTaken.intakeId,
      );
      expect(histAfter.schedule.medication.name, 'Prinivil');
      expect(histAfter.schedule.medication.shape, 'capsule');
      expect(histAfter.schedule.medication.color, '#10B981');
      expect(provider.resolveMedicationForIntake(histAfter).name, 'Prinivil');
    });

    test('Timing & dosage edit updates upcoming doses immediately while preserving previous doses when updatePreviousTodayDoses is false', () async {
      final now = DateTime.now();
      final logicalToday = MedicationIntake.getLogicalDate(now);
      final refNow = DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 12, 0);

      final med = Medication(
        medicationId: 'med_forward_1',
        name: 'Metformin',
        shape: 'oval',
        color: '#2563EB',
        dosage: 500,
        unit: DosageUnit.mg,
      );
      final sched = MedicationSchedule(
        scheduleId: 'sched_forward_1',
        medication: med,
        startDate: logicalToday.subtract(const Duration(days: 2)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0), TimeOfDay(hour: 21, minute: 0)],
      );

      final morningTaken = MedicationIntake(
        schedule: sched,
        scheduledTime: DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 8, 0),
        actualTime: DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 8, 5),
        status: IntakeStatus.taken,
        dosageTaken: 500,
      );
      final eveningPending = MedicationIntake(
        schedule: sched,
        scheduledTime: DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 21, 0),
        status: IntakeStatus.pending,
      );

      final provider = _TestMedicationProvider(
        meds: [med],
        scheds: [sched],
        intakes: [morningTaken, eveningPending],
      );

      final editedMed = med.copyWith(dosage: 1000);
      final editedSched = sched.copyWith(
        medication: editedMed,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0), TimeOfDay(hour: 22, minute: 30)],
      );

      await provider.saveMedication(
        medication: editedMed,
        schedule: editedSched,
        updatePreviousTodayDoses: false,
        referenceNow: refNow,
      );

      final morningAfter = provider.selectedDateIntakes.firstWhere(
        (i) => i.intakeId == morningTaken.intakeId,
      );
      expect(morningAfter.dosageTaken, 500);
      expect(morningAfter.schedule.medication.dosage, 500);

      final pendingIntakes = provider.selectedDateIntakes
          .where((i) => i.status == IntakeStatus.pending)
          .toList();
      expect(pendingIntakes.length, 1);
      expect(pendingIntakes.first.scheduledTime.hour, 22);
      expect(pendingIntakes.first.scheduledTime.minute, 30);
      expect(pendingIntakes.first.schedule.medication.dosage, 1000);
    });

    test('Timing & dosage edit retroactively updates previous doses when updatePreviousTodayDoses is true', () async {
      final now = DateTime.now();
      final logicalToday = MedicationIntake.getLogicalDate(now);
      final refNow = DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 12, 0);

      final med = Medication(
        medicationId: 'med_retro_1',
        name: 'Metformin',
        shape: 'oval',
        color: '#2563EB',
        dosage: 500,
        unit: DosageUnit.mg,
      );
      final sched = MedicationSchedule(
        scheduleId: 'sched_retro_1',
        medication: med,
        startDate: logicalToday.subtract(const Duration(days: 2)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0), TimeOfDay(hour: 21, minute: 0)],
      );

      final morningTaken = MedicationIntake(
        schedule: sched,
        scheduledTime: DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 8, 0),
        actualTime: DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 8, 5),
        status: IntakeStatus.taken,
        dosageTaken: 500,
      );
      final eveningPending = MedicationIntake(
        schedule: sched,
        scheduledTime: DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 21, 0),
        status: IntakeStatus.pending,
      );

      final provider = _TestMedicationProvider(
        meds: [med],
        scheds: [sched],
        intakes: [morningTaken, eveningPending],
      );

      final editedMed = med.copyWith(dosage: 850);
      final editedSched = sched.copyWith(
        medication: editedMed,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 30), TimeOfDay(hour: 22, minute: 0)],
      );

      await provider.saveMedication(
        medication: editedMed,
        schedule: editedSched,
        updatePreviousTodayDoses: true,
        referenceNow: refNow,
      );

      final morningAfter = provider.selectedDateIntakes.firstWhere(
        (i) => i.intakeId == morningTaken.intakeId,
      );
      expect(morningAfter.dosageTaken, 850);
      expect(morningAfter.schedule.medication.dosage, 850);
      expect(morningAfter.scheduledTime.hour, 8);
      expect(morningAfter.scheduledTime.minute, 30);

      final pendingIntakes = provider.selectedDateIntakes
          .where((i) => i.status == IntakeStatus.pending)
          .toList();
      expect(pendingIntakes.length, 1);
      expect(pendingIntakes.first.scheduledTime.hour, 22);
      expect(pendingIntakes.first.schedule.medication.dosage, 850);
    });
  });

  group('AddMedicationPage Edit Propagation Prompt Widget Tests', () {
    Future<void> pumpEditPage(
      WidgetTester tester, {
      required _TestMedicationProvider medProvider,
      required Medication med,
      required MedicationSchedule sched,
    }) async {
      await tester.binding.setSurfaceSize(const Size(393, 852));
      addTearDown(() {
        medProvider.dispose();
        tester.binding.setSurfaceSize(null);
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<app_auth.AuthProvider>.value(
              value: _FakeAuthProvider(),
            ),
            ChangeNotifierProvider<MedicationProvider>.value(
              value: medProvider,
            ),
            ChangeNotifierProvider<TaskProvider>.value(
              value: TaskProvider(),
            ),
          ],
          child: MaterialApp(
            home: AddMedicationPage(
              existingMedication: med,
              existingSchedule: sched,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Intrinsic edit saves immediately with zero timing/dose prompt', (tester) async {
      final logicalToday = MedicationIntake.getLogicalDate(DateTime.now());
      final med = Medication(
        medicationId: 'med_w1',
        name: 'Aspirin',
        shape: 'round',
        color: '#FFFFFF',
        dosage: 81,
        unit: DosageUnit.mg,
      );
      final sched = MedicationSchedule(
        scheduleId: 'sched_w1',
        medication: med,
        startDate: logicalToday,
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0), TimeOfDay(hour: 23, minute: 0)],
      );
      final takenMorning = MedicationIntake(
        schedule: sched,
        scheduledTime: DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 8, 0),
        status: IntakeStatus.taken,
        dosageTaken: 81,
      );

      final medProvider = _TestMedicationProvider(
        meds: [med],
        scheds: [sched],
        intakes: [takenMorning],
      );

      await pumpEditPage(
        tester,
        medProvider: medProvider,
        med: med,
        sched: sched,
      );

      // Change only the medication name (intrinsic change)
      final nameField = find.byType(TextFormField).first;
      await tester.enterText(nameField, 'Aspirin Protect');
      await tester.pump();

      // Tap Save Medication in AppBar
      await tester.tap(find.byIcon(Icons.save));
      await tester.pump();

      // Prompt must NOT appear
      expect(find.text('Apply Timing & Dose Changes'), findsNothing);
      await tester.pumpAndSettle();

      expect(medProvider.medications.first.name, 'Aspirin Protect');
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('Dosage edit with previous today dose shows prompt and respects Next Due & Future Doses Only', (tester) async {
      final logicalToday = MedicationIntake.getLogicalDate(DateTime.now());
      final med = Medication(
        medicationId: 'med_w2',
        name: 'Metformin',
        shape: 'oval',
        color: '#2563EB',
        dosage: 500,
        unit: DosageUnit.mg,
      );
      final sched = MedicationSchedule(
        scheduleId: 'sched_w2',
        medication: med,
        startDate: logicalToday,
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0), TimeOfDay(hour: 23, minute: 30)],
      );
      final takenMorning = MedicationIntake(
        schedule: sched,
        scheduledTime: DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 8, 0),
        status: IntakeStatus.taken,
        dosageTaken: 500,
      );

      final medProvider = _TestMedicationProvider(
        meds: [med],
        scheds: [sched],
        intakes: [takenMorning],
      );

      await pumpEditPage(
        tester,
        medProvider: medProvider,
        med: med,
        sched: sched,
      );

      // Change dosage field
      final dosageField = find.widgetWithText(TextFormField, '500.0');
      await tester.ensureVisible(dosageField);
      await tester.enterText(dosageField, '1000');
      await tester.pump();

      await tester.tap(find.byIcon(Icons.save));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Prompt MUST appear
      expect(find.text('Apply Timing & Dose Changes'), findsOneWidget);
      expect(find.text('Next Due & Future Doses Only'), findsOneWidget);
      expect(find.text("Also Update Today's Previous Doses"), findsOneWidget);

      // Choose Next Due & Future Doses Only
      await tester.tap(find.text('Next Due & Future Doses Only'));
      await tester.pumpAndSettle();

      final morningAfter = medProvider.selectedDateIntakes.firstWhere(
        (i) => i.intakeId == takenMorning.intakeId,
      );
      expect(morningAfter.dosageTaken, 500);
      expect(medProvider.medications.first.dosage, 1000);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('Dosage edit with no previous today doses skips prompt and saves directly', (tester) async {
      final logicalToday = MedicationIntake.getLogicalDate(DateTime.now());
      final med = Medication(
        medicationId: 'med_w3',
        name: 'Atorvastatin',
        shape: 'oval',
        color: '#F59E0B',
        dosage: 20,
        unit: DosageUnit.mg,
      );
      final sched = MedicationSchedule(
        scheduleId: 'sched_w3',
        medication: med,
        startDate: logicalToday,
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 23, minute: 45)],
      );
      final upcomingOnly = MedicationIntake(
        schedule: sched,
        scheduledTime: DateTime(logicalToday.year, logicalToday.month, logicalToday.day, 23, 45),
        status: IntakeStatus.pending,
      );

      final medProvider = _TestMedicationProvider(
        meds: [med],
        scheds: [sched],
        intakes: [upcomingOnly],
      );

      await pumpEditPage(
        tester,
        medProvider: medProvider,
        med: med,
        sched: sched,
      );

      final dosageField = find.widgetWithText(TextFormField, '20.0');
      await tester.ensureVisible(dosageField);
      await tester.enterText(dosageField, '40');
      await tester.pump();

      await tester.tap(find.byIcon(Icons.save));
      await tester.pump();

      // No previous today doses -> prompt skipped
      expect(find.text('Apply Timing & Dose Changes'), findsNothing);
      await tester.pumpAndSettle();

      expect(medProvider.medications.first.dosage, 40);
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
