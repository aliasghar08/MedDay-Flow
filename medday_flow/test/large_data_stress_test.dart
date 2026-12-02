import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/providers/auth_provider.dart' as app_auth;
import 'package:medday_flow/providers/care_circle_provider.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/sync_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/providers/theme_provider.dart';
import 'package:medday_flow/screens/home.dart';
import 'package:medday_flow/screens/medication_list_page.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/medication_analytics_service.dart';
import 'package:medday_flow/services/native_connectivity_service.dart';
import 'package:medday_flow/services/native_preferences_service.dart';
import 'package:medday_flow/services/personalization_service.dart';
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
    NativeConnectivityService.dispose();
  });

  group('Large-Data Stress Benchmark (500 meds, 1,000 intakes, 500 tasks)', () {
    test('Partitioning, retriggerGenerateMedicine, and O(1) write-once guards run under 50ms', () async {
      final now = DateTime.now();
      final List<Medication> meds = [];
      final List<MedicationSchedule> schedules = [];
      final List<MedicationIntake> intakes = [];

      // Seed 500 medications/schedules (250 active, 250 inactive) & 1,000 intakes
      for (int i = 0; i < 500; i++) {
        final isActive = i < 250;
        final med = Medication(
          medicationId: 'stress_med_$i',
          name: 'Medication $i',
          dosage: 100.0 + i,
          unit: DosageUnit.mg,
          isActive: isActive,
        );
        final sched = MedicationSchedule(
          scheduleId: 'stress_sched_$i',
          medication: med,
          startDate: now.subtract(const Duration(days: 30)),
          frequency: MedicationFrequency.daily,
          timesPerDay: const [TimeOfDay(hour: 8, minute: 0), TimeOfDay(hour: 20, minute: 0)],
        );
        meds.add(med);
        schedules.add(sched);

        for (int j = 0; j < 2; j++) {
          final scheduled = DateTime(now.year, now.month, now.day, j == 0 ? 8 : 20, 0);
          intakes.add(
            MedicationIntake(
              intakeId: 'stress_intake_${i}_$j',
              schedule: sched,
              scheduledTime: scheduled,
              status: i % 2 == 0 ? IntakeStatus.taken : IntakeStatus.pending,
              actualTime: i % 2 == 0 ? scheduled : null,
            ),
          );
        }
      }

      // Seed 500 tasks
      final taskProvider = TaskProvider();
      for (int i = 0; i < 500; i++) {
        taskProvider.insertTaskOptimistically(
          Task(
            docId: 'stress_task_$i',
            title: 'Stress Task $i',
            detail: 'Benchmark detail $i',
            date: now,
            createdAt: now.subtract(Duration(minutes: i)),
            isCompleted: i % 3 == 0,
            completedAt: i % 3 == 0 ? now : null,
            taskType: 'oneTime',
          ),
        );
      }

      final medProvider = MedicationProvider();
      final swPartition = Stopwatch()..start();
      medProvider.setTestData(
        medications: meds,
        schedules: schedules,
        intakes: intakes,
      );
      swPartition.stop();
      expect(medProvider.activeMedications.length, equals(250));
      expect(swPartition.elapsedMilliseconds, lessThan(50));

      final swRetrigger = Stopwatch()..start();
      await medProvider.retriggerGenerateMedicine();
      swRetrigger.stop();
      expect(swRetrigger.elapsedMilliseconds, lessThan(50));

      // O(1) write-once guard checks across 1,000 intakes & 500 tasks
      final swGuards = Stopwatch()..start();
      for (int i = 0; i < 500; i++) {
        MedicationProvider.shouldSkipIntakeWrite(IntakeStatus.taken, IntakeStatus.taken);
        taskProvider.shouldSkipTaskCompletion('stress_task_$i', true);
      }
      swGuards.stop();
      expect(swGuards.elapsedMilliseconds, lessThan(50));

      medProvider.dispose();
      taskProvider.dispose();
    });

    test('Isolate analytics and personalization process 1,000 intakes off the UI thread accurately', () async {
      final now = DateTime.now();
      final med = Medication(
        medicationId: 'iso_med_1',
        name: 'Metformin',
        dosage: 500,
        unit: DosageUnit.mg,
        isActive: true,
      );
      final sched = MedicationSchedule(
        scheduleId: 'iso_sched_1',
        medication: med,
        startDate: now.subtract(const Duration(days: 500)),
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0), TimeOfDay(hour: 20, minute: 0)],
      );

      final List<MedicationIntake> history = List.generate(1000, (idx) {
        final dayOffset = idx ~/ 2;
        final hour = idx % 2 == 0 ? 8 : 20;
        final scheduled = DateTime(now.year, now.month, now.day - dayOffset, hour, 0);
        final isTaken = idx % 5 != 0;
        return MedicationIntake(
          intakeId: 'iso_intake_$idx',
          schedule: sched,
          scheduledTime: scheduled,
          status: isTaken ? IntakeStatus.taken : IntakeStatus.skipped,
          actualTime: isTaken ? scheduled.add(const Duration(minutes: 15)) : null,
        );
      });

      final analytics = await MedicationAnalyticsService.computeAnalyticsInIsolate(
        medication: med,
        history: history,
        schedule: sched,
      );
      expect(analytics.totalScheduled, equals(1000));
      expect(analytics.takenCount, equals(800));
      expect(analytics.skippedCount, equals(200));

      final personalization = await PersonalizationService.computePersonalizationInIsolate(
        PersonalizationPayload(
          history: history,
          activeMedications: [med],
          activeSchedules: [sched],
          pendingMedications: const [],
          pendingTasks: const [],
          taskHistory: const [],
          dismissedMedicationIds: const {},
          dismissedCutoffHours: const {},
          currentCutoffHour: 4,
        ),
      );
      expect(personalization.notificationProfileConfig.totalScheduledDoses, greaterThan(0));
    });

    testWidgets('Home and MedicationListPage render 200+ items cleanly with zero exceptions', (tester) async {
      final now = DateTime.now();
      final taskProvider = TaskProvider();
      for (int i = 0; i < 220; i++) {
        taskProvider.insertTaskOptimistically(
          Task(
            docId: 'ui_task_$i',
            title: 'Task Item $i',
            detail: 'Detail $i',
            date: now,
            createdAt: now.subtract(Duration(minutes: i)),
            isCompleted: false,
            taskType: 'oneTime',
          ),
        );
      }

      final medProvider = MedicationProvider();
      final List<Medication> meds = [];
      final List<MedicationSchedule> scheds = [];
      final List<MedicationIntake> intakes = [];
      for (int i = 0; i < 220; i++) {
        final med = Medication(
          medicationId: 'ui_med_$i',
          name: 'Med $i',
          dosage: 50,
          unit: DosageUnit.mg,
          isActive: true,
        );
        final sched = MedicationSchedule(
          scheduleId: 'ui_sched_$i',
          medication: med,
          startDate: now.subtract(const Duration(days: 1)),
          frequency: MedicationFrequency.daily,
          timesPerDay: const [TimeOfDay(hour: 8, minute: 0)],
        );
        meds.add(med);
        scheds.add(sched);
        intakes.add(
          MedicationIntake(
            intakeId: 'ui_intake_$i',
            schedule: sched,
            scheduledTime: DateTime(now.year, now.month, now.day, 8, 0),
            status: IntakeStatus.pending,
          ),
        );
      }
      medProvider.setTestData(medications: meds, schedules: scheds, intakes: intakes);

      Widget wrapWithProviders(Widget child) {
        return MultiProvider(
          providers: [
            ChangeNotifierProvider<app_auth.AuthProvider>(create: (_) => app_auth.AuthProvider()),
            ChangeNotifierProvider<TaskProvider>.value(value: taskProvider),
            ChangeNotifierProvider<MedicationProvider>.value(value: medProvider),
            ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
            ChangeNotifierProvider<SyncProvider>(create: (_) => SyncProvider()),
            ChangeNotifierProvider<CareCircleProvider>(create: (_) => CareCircleProvider()),
          ],
          child: MaterialApp(home: child),
        );
      }

      await tester.pumpWidget(wrapWithProviders(const MyHome(isInsideNavShell: true)));
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(wrapWithProviders(const MedicationListPage(isInsideNavShell: true)));
      await tester.pump();
      expect(tester.takeException(), isNull);

      NativeConnectivityService.dispose();
      medProvider.dispose();
      taskProvider.dispose();
    });
  });
}
