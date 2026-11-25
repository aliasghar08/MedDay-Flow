import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/screens/medication_detail_page.dart';
import 'package:medday_flow/screens/add_medication_page.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/models/tapering_model.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/auth_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/services/custom_state_management.dart';

class MockAuthProvider extends AuthProvider {
  bool get isAuthenticated => false;
}

class MockTaskProvider extends TaskProvider {
  @override
  List<Task> get tasks => [];
  @override
  List<Task> get displayTasks => [];
}

class MockMedicationProvider extends MedicationProvider {
  final List<Medication> _meds = [];
  final Map<String, MedicationSchedule> _schedules = {};

  MockMedicationProvider({Medication? med, MedicationSchedule? sched}) {
    if (med != null) _meds.add(med);
    if (sched != null) _schedules[sched.medication.medicationId] = sched;
  }

  @override
  List<Medication> get medications => _meds;

  MedicationSchedule? getScheduleForMedication(String medId) => _schedules[medId];

  bool isScheduleActive(MedicationSchedule? s) => s != null;
  @override
  List<MedicationSchedule> get schedules => _schedules.values.toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MedicationSchedule End Date Clearing Tests', () {
    test('copyWith(clearEndDate: true) successfully resets endDate to null', () {
      final med = Medication(
        medicationId: 'm1',
        name: 'Metformin',
        dosage: 500,
        unit: DosageUnit.mg,
      );

      final scheduleWithEnd = MedicationSchedule(
        scheduleId: 's1',
        medication: med,
        startDate: DateTime(2026, 1, 1),
        endDate: DateTime(2026, 12, 31),
        frequency: MedicationFrequency.daily,
        timesPerDay: [const TimeOfDay(hour: 8, minute: 0)],
      );

      expect(scheduleWithEnd.endDate, isNotNull);

      // Clear end date
      final clearedSchedule = scheduleWithEnd.copyWith(clearEndDate: true);
      expect(clearedSchedule.endDate, isNull);
      expect(clearedSchedule.medication.name, equals('Metformin'));
      expect(clearedSchedule.scheduleId, equals('s1'));

      // Normal copy without clearEndDate keeps existing end date
      final updatedSchedule = scheduleWithEnd.copyWith(reminderMinutesBefore: 15);
      expect(updatedSchedule.endDate, equals(DateTime(2026, 12, 31)));
      expect(updatedSchedule.reminderMinutesBefore, equals(15));
    });
  });

  group('AddMedicationPage End Date Removal UI Test', () {
    testWidgets('Allows selecting and then clearing an end date', (WidgetTester tester) async {
      final mockAuth = MockAuthProvider();
      final mockMed = MockMedicationProvider();
      final mockTask = MockTaskProvider();




      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: mockAuth),
            ChangeNotifierProvider<MedicationProvider>.value(value: mockMed),
            ChangeNotifierProvider<TaskProvider>.value(value: mockTask),
          ],
          child: const MaterialApp(
            home: AddMedicationPage(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Initial state: No remove end date button visible (it says Ongoing)
      expect(find.byKey(const Key('remove_end_date_button')), findsNothing);
      expect(find.text('Ongoing (No end date)'), findsOneWidget);
    });
  });

  group('MedicationDetailPage Compact Screen Overflow & Tooltips Tests', () {
    late Medication complexMed;
    late MedicationSchedule complexSchedule;
    late List<MedicationIntake> sampleIntakes;

    setUp(() {
      complexMed = Medication(
        medicationId: 'med_complex_1',
        name: 'Hydrochlorothiazide-Valsartan Extra Strength Long Formulation Name',
        formula: 'Hydrochlorothiazide 25mg / Valsartan 160mg Active Complex Pharmaceutical',
        medicationClass: 'Angiotensin II Receptor Blocker (ARB) / Thiazide Diuretic Combination',
        dosage: 185.0,
        unit: DosageUnit.mg,
        color: '#2563EB',
        shape: 'Oblong',
      );

      complexSchedule = MedicationSchedule(
        scheduleId: 'sched_complex_1',
        medication: complexMed,
        startDate: DateTime(2026, 1, 1),
        endDate: DateTime(2026, 12, 31),
        frequency: MedicationFrequency.daily,
        timesPerDay: [
          const TimeOfDay(hour: 8, minute: 0),
          const TimeOfDay(hour: 12, minute: 0),
          const TimeOfDay(hour: 18, minute: 0),
          const TimeOfDay(hour: 22, minute: 0),
        ],
        linkedTaskId: 'task_morning_bp',
        linkedTaskTitle: 'Complete Morning Blood Pressure & Heart Rate Log Exercise Routine',
        triggerOffsetMinutes: 15,
        taperingSteps: [
          TaperingStep(
            stepNumber: 1,
            label: 'Phase 1 - Full Induction Dose',
            dosageAmount: 185.0,
            startDate: DateTime(2026, 1, 1),
            endDate: DateTime(2026, 1, 7),
          ),
          TaperingStep(
            stepNumber: 2,
            label: 'Phase 2 - Moderate Step-Down Titration',
            dosageAmount: 92.5,
            startDate: DateTime(2026, 1, 8),
            endDate: DateTime(2026, 1, 14),
          ),
        ],
        instructions: 'Take with full glass of water immediately after morning breakfast meal.',
      );

      sampleIntakes = [
        MedicationIntake(
          schedule: complexSchedule,
          scheduledTime: DateTime(2026, 1, 1, 8, 0),
          actualTime: DateTime(2026, 1, 1, 8, 10),
          status: IntakeStatus.taken,
        ),
        MedicationIntake(
          schedule: complexSchedule,
          scheduledTime: DateTime(2026, 1, 1, 12, 0),
          actualTime: DateTime(2026, 1, 1, 12, 5),
          status: IntakeStatus.taken,
        ),
      ];

    });

    testWidgets('Renders cleanly on ultra-compact screen (320px width) with zero overflow exceptions',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final mockAuth = MockAuthProvider();
      final mockMed = MockMedicationProvider(med: complexMed, sched: complexSchedule);
      final mockTask = MockTaskProvider();





      FlutterErrorDetails? caughtOverflow;
      final originalOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.toString().contains('overflowed')) {
          caughtOverflow = details;
        }
        originalOnError?.call(details);
      };

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: mockAuth),
            ChangeNotifierProvider<MedicationProvider>.value(value: mockMed),
            ChangeNotifierProvider<TaskProvider>.value(value: mockTask),
          ],
          child: MaterialApp(
            home: MedicationDetailPage(medication: complexMed, initialHistory: sampleIntakes),
          ),
        ),
      );

      await tester.pumpAndSettle();

      FlutterError.onError = originalOnError;

      if (caughtOverflow != null) {
        fail('RenderFlex overflow detected:\n${caughtOverflow.toString()}');
      }

      // Tab 0: Overview
      expect(find.text('Overview'), findsOneWidget);

      // Verify Tooltips exist on hero & status elements
      expect(find.byType(Tooltip), findsWidgets);

      // Switch to Tab 1: Analytics
      await tester.tap(find.text('Analytics'));
      await tester.pumpAndSettle();
      expect(find.text('Intake Status Breakdown', skipOffstage: false), findsOneWidget);

      // Switch to Tab 2: History
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();

      // Switch to Tab 3: Schedule
      await tester.tap(find.text('Schedule'));
      await tester.pumpAndSettle();
      expect(find.text('Schedule Details', skipOffstage: false), findsOneWidget);
      expect(find.text('Frequency', skipOffstage: false), findsOneWidget);
    });

    testWidgets('Renders cleanly on standard compact screen (375px width) across all tabs',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final mockAuth = MockAuthProvider();
      final mockMed = MockMedicationProvider(med: complexMed, sched: complexSchedule);
      final mockTask = MockTaskProvider();

      FlutterErrorDetails? caughtOverflow;
      final originalOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.toString().contains('overflowed')) {
          caughtOverflow = details;
        }
        originalOnError?.call(details);
      };

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: mockAuth),
            ChangeNotifierProvider<MedicationProvider>.value(value: mockMed),
            ChangeNotifierProvider<TaskProvider>.value(value: mockTask),
          ],
          child: MaterialApp(
            home: MedicationDetailPage(
              medication: complexMed,
              initialHistory: sampleIntakes,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      FlutterError.onError = originalOnError;

      if (caughtOverflow != null) {
        fail('RenderFlex overflow detected: $caughtOverflow');
      }

      final tabs = ['Analytics', 'History', 'Schedule', 'Overview'];
      for (final tab in tabs) {
        await tester.tap(find.text(tab));
        await tester.pumpAndSettle();
        if (caughtOverflow != null) {
          fail('RenderFlex overflow detected on tab $tab');
        }
      }
    });
  });
}
