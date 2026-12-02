import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/models/drug_interaction_model.dart';
import 'package:medday_flow/models/sync_config_model.dart';
import 'package:medday_flow/models/tapering_model.dart';
import 'package:medday_flow/providers/auth_provider.dart';
import 'package:medday_flow/providers/care_circle_provider.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/sync_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/screens/add_item_page.dart';
import 'package:medday_flow/screens/add_medication_page.dart';
import 'package:medday_flow/screens/care_circle_page.dart';
import 'package:medday_flow/screens/home.dart';
import 'package:medday_flow/screens/legal_view.dart';
import 'package:medday_flow/screens/medication_detail_page.dart';
import 'package:medday_flow/screens/medication_list_page.dart';
import 'package:medday_flow/screens/sync_integrations_page.dart';
import 'package:medday_flow/screens/unified_insights_view.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/native_connectivity_service.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';
import 'package:medday_flow/widgets/charts/custom_bar_chart.dart';
import 'package:medday_flow/widgets/charts/custom_chart_models.dart';
import 'package:medday_flow/widgets/charts/custom_pie_chart.dart';
import 'package:medday_flow/widgets/drug_safety_card.dart';
import 'package:medday_flow/widgets/medication_pill_graphic.dart';
import 'package:medday_flow/widgets/tapering_wizard_sheet.dart';

class _MockAuthProvider extends AuthProvider {
  bool get isAuthenticated => false;
}

class _MockSyncProvider extends SyncProvider {
  @override
  SyncConfig get config => const SyncConfig(
        googleAccountEmail: 'patient.long.email.address@meddayflow.health',
        googleCalendarEnabled: true,
        googleTasksEnabled: true,
      );

  @override
  DateTime? get lastCalendarSync => DateTime(2026, 11, 25, 14, 30);

  @override
  DateTime? get lastTasksSync => DateTime(2026, 11, 25, 14, 30);
}

class _MockMedicationProvider extends MedicationProvider {
  _MockMedicationProvider({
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

  @override
  Future<void> loadMedications(String userId, {bool forceReload = false}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const viewports = <String, Size>{
    'iPhone SE / Compact (320x568)': Size(320, 568),
    'iPhone mini (375x812)': Size(375, 812),
    'iPhone 16 / 17 Standard (393x852)': Size(393, 852),
    'iPhone Pro Max (430x932)': Size(430, 932),
  };

  const textScales = <double>[1.0, 1.3];

  late Medication complexMed;
  late MedicationSchedule complexSchedule;
  late List<MedicationIntake> sampleIntakes;

  setUp(() {
    final now = DateTime.now();
    complexMed = Medication(
      medicationId: 'med_viewport_1',
      name: 'Atorvastatin Calcium Extended-Release Formulation',
      formula: 'Atorvastatin Calcium Trihydrate 40mg Pharmaceutical Grade',
      medicationClass: 'HMG-CoA Reductase Inhibitor (Statin) Lipid-Lowering Agent',
      dosage: 40,
      unit: DosageUnit.mg,
      color: '#2563EB',
      shape: 'Oblong',
    );

    complexSchedule = MedicationSchedule(
      scheduleId: 'sched_viewport_1',
      medication: complexMed,
      startDate: now.subtract(const Duration(days: 10)),
      endDate: now.add(const Duration(days: 60)),
      frequency: MedicationFrequency.daily,
      timesPerDay: const [
        TimeOfDay(hour: 8, minute: 0),
        TimeOfDay(hour: 21, minute: 30),
      ],
      linkedTaskId: 'task_1',
      linkedTaskTitle: 'Complete Morning Hydration & Blood Pressure Check Routine',
      triggerOffsetMinutes: 15,
      instructions: 'Take with a full glass of water after evening meal.',
      taperingSteps: [
        TaperingStep(
          stepNumber: 1,
          label: 'Phase 1 - Initial Induction',
          dosageAmount: 40,
          startDate: now.subtract(const Duration(days: 5)),
          endDate: now.add(const Duration(days: 5)),
        ),
        TaperingStep(
          stepNumber: 2,
          label: 'Phase 2 - Maintenance Step',
          dosageAmount: 20,
          startDate: now.add(const Duration(days: 6)),
          endDate: now.add(const Duration(days: 20)),
        ),
      ],
    );

    sampleIntakes = [
      MedicationIntake(
        intakeId: 'intake_morning',
        schedule: complexSchedule,
        scheduledTime: DateTime(now.year, now.month, now.day, 8, 0),
        actualTime: DateTime(now.year, now.month, now.day, 8, 5),
        status: IntakeStatus.taken,
        notes: 'Logged via Habit Stack',
      ),
      MedicationIntake(
        intakeId: 'intake_night',
        schedule: complexSchedule,
        scheduledTime: DateTime(now.year, now.month, now.day, 21, 30),
        status: IntakeStatus.pending,
      ),
    ];
  });

  Widget wrapWithProviders({
    required Widget child,
    required double textScale,
    required MedicationProvider medProvider,
    required TaskProvider taskProvider,
    required AuthProvider authProvider,
    required SyncProvider syncProvider,
  }) {
    final careCircleProvider = CareCircleProvider();
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
        ChangeNotifierProvider<MedicationProvider>.value(value: medProvider),
        ChangeNotifierProvider<TaskProvider>.value(value: taskProvider),
        ChangeNotifierProvider<SyncProvider>.value(value: syncProvider),
        ChangeNotifierProvider<CareCircleProvider>.value(value: careCircleProvider),
      ],
      child: MaterialApp(
        builder: (context, widget) {
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear(textScale)),
            child: widget!,
          );
        },
        home: child,
      ),
    );
  }

  group('Multi-Viewport & Dynamic Type (1.0x / 1.3x) Zero-Overflow Audit', () {
    for (final entry in viewports.entries) {
      final viewportName = entry.key;
      final size = entry.value;

      for (final scale in textScales) {
        testWidgets(
          'MedicationListPage (Daily Schedule & My Medications tabs) renders cleanly at $viewportName @ ${scale}x scale',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(() {
              NativeConnectivityService.dispose();
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });

            final medProvider = _MockMedicationProvider(
              meds: [complexMed],
              scheds: [complexSchedule],
              intakes: sampleIntakes,
            );
            final taskProvider = TaskProvider();
            final authProvider = _MockAuthProvider();
            final syncProvider = _MockSyncProvider();

            FlutterErrorDetails? overflowError;
            final prevOnError = FlutterError.onError;
            FlutterError.onError = (details) {
              if (details.toString().contains('overflowed')) {
                overflowError = details;
              }
              prevOnError?.call(details);
            };

            await tester.pumpWidget(
              wrapWithProviders(
                child: const MedicationListPage(),
                textScale: scale,
                medProvider: medProvider,
                taskProvider: taskProvider,
                authProvider: authProvider,
                syncProvider: syncProvider,
              ),
            );
            await tester.pumpAndSettle();

            // Switch to "My Medications" tab
            await tester.tap(find.text('My Medications'));
            await tester.pumpAndSettle();

            FlutterError.onError = prevOnError;
            expect(tester.takeException(), isNull);
            expect(overflowError, isNull);
          },
        );

        testWidgets(
          'MedicationDetailPage, AddMedicationPage & TaperingWizardSheet render cleanly at $viewportName @ ${scale}x scale',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(() {
              NativeConnectivityService.dispose();
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });

            final medProvider = _MockMedicationProvider(
              meds: [complexMed],
              scheds: [complexSchedule],
              intakes: sampleIntakes,
            );
            final taskProvider = TaskProvider();
            await taskProvider.addTask(
              title: 'Morning Coffee & Blood Pressure Routine Check',
              date: DateTime.now(),
            );
            final authProvider = _MockAuthProvider();
            final syncProvider = _MockSyncProvider();

            FlutterErrorDetails? overflowError;
            final prevOnError = FlutterError.onError;
            FlutterError.onError = (details) {
              if (details.toString().contains('overflowed')) {
                overflowError = details;
              }
              prevOnError?.call(details);
            };

            // 1. MedicationDetailPage
            await tester.pumpWidget(
              wrapWithProviders(
                child: MedicationDetailPage(
                  medication: complexMed,
                  initialHistory: sampleIntakes,
                ),
                textScale: scale,
                medProvider: medProvider,
                taskProvider: taskProvider,
                authProvider: authProvider,
                syncProvider: syncProvider,
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            // 2. AddMedicationPage (with existing medication & schedule)
            await tester.pumpWidget(
              wrapWithProviders(
                child: AddMedicationPage(
                  existingMedication: complexMed,
                  existingSchedule: complexSchedule,
                ),
                textScale: scale,
                medProvider: medProvider,
                taskProvider: taskProvider,
                authProvider: authProvider,
                syncProvider: syncProvider,
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            // 3. TaperingWizardSheet & DrugSafetyCard
            await tester.pumpWidget(
              wrapWithProviders(
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: Column(
                      children: [
                        const DrugSafetyCard(
                          alerts: [
                            DrugInteractionAlert(
                              type: InteractionType.duplicateTherapy,
                              severity: InteractionSeverity.severe,
                              title: 'Duplicate Statin Class Warning',
                              description: 'Two HMG-CoA reductase inhibitors are active.',
                              candidateMedicationName: 'Atorvastatin',
                              conflictingMedicationName: 'Rosuvastatin',
                              recommendation: 'Consult prescriber before combining.',
                            ),
                          ],
                        ),
                        SizedBox(
                          height: 520,
                          child: TaperingWizardSheet(
                            initialDose: 40,
                            unit: DosageUnit.mg,
                            initialStartDate: DateTime.now(),
                            onScheduleGenerated: (_) {},
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                textScale: scale,
                medProvider: medProvider,
                taskProvider: taskProvider,
                authProvider: authProvider,
                syncProvider: syncProvider,
              ),
            );
            await tester.pumpAndSettle();

            FlutterError.onError = prevOnError;
            NativeConnectivityService.dispose();
            expect(tester.takeException(), isNull);
            expect(overflowError, isNull);
          },
        );

        testWidgets(
          'UnifiedInsightsView, SyncIntegrationsPage, AddTaskPage & LegalInfoPage render cleanly at $viewportName @ ${scale}x scale',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(() {
              NativeConnectivityService.dispose();
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });

            final medProvider = _MockMedicationProvider(
              meds: [complexMed],
              scheds: [complexSchedule],
              intakes: sampleIntakes,
            );
            final taskProvider = TaskProvider();
            await taskProvider.addTask(
              title: 'Prepare Weekly Pill Organizer & Refill Prescription',
              date: DateTime.now(),
            );
            final authProvider = _MockAuthProvider();
            final syncProvider = _MockSyncProvider();

            FlutterErrorDetails? overflowError;
            final prevOnError = FlutterError.onError;
            FlutterError.onError = (details) {
              if (details.exceptionAsString().contains('overflowed')) {
                overflowError = details;
              }
              prevOnError?.call(details);
            };

            // 1. UnifiedInsightsView (Medications & Tasks segments)
            await tester.pumpWidget(
              wrapWithProviders(
                child: const UnifiedInsightsView(),
                textScale: scale,
                medProvider: medProvider,
                taskProvider: taskProvider,
                authProvider: authProvider,
                syncProvider: syncProvider,
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await tester.tap(find.text('Tasks & Habits'));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            // 2. SyncIntegrationsPage
            await tester.pumpWidget(
              wrapWithProviders(
                child: const SyncIntegrationsPage(),
                textScale: scale,
                medProvider: medProvider,
                taskProvider: taskProvider,
                authProvider: authProvider,
                syncProvider: syncProvider,
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            // 3. AddTaskPage
            await tester.pumpWidget(
              wrapWithProviders(
                child: const AddTaskPage(),
                textScale: scale,
                medProvider: medProvider,
                taskProvider: taskProvider,
                authProvider: authProvider,
                syncProvider: syncProvider,
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            // 4. LegalInfoPage
            await tester.pumpWidget(
              wrapWithProviders(
                child: const LegalInfoPage(),
                textScale: scale,
                medProvider: medProvider,
                taskProvider: taskProvider,
                authProvider: authProvider,
                syncProvider: syncProvider,
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            // 5. CareCirclePage
            await tester.pumpWidget(
              wrapWithProviders(
                child: const CareCirclePage(),
                textScale: scale,
                medProvider: medProvider,
                taskProvider: taskProvider,
                authProvider: authProvider,
                syncProvider: syncProvider,
              ),
            );
            await tester.pumpAndSettle();

            FlutterError.onError = prevOnError;
            NativeConnectivityService.dispose();
            expect(tester.takeException(), isNull);
            expect(overflowError, isNull);
          },
        );
      }
    }
  });

  group('Performance Memoization & RepaintBoundary Verification', () {
    test('MedicationProvider memoizes intakesByTimeOfDay and adherence status counts', () {
      final medProvider = MedicationProvider();
      medProvider.setTestData(
        medications: [complexMed],
        schedules: [complexSchedule],
        intakes: sampleIntakes,
      );

      final firstGroupMap = medProvider.intakesByTimeOfDay;
      final secondGroupMap = medProvider.intakesByTimeOfDay;

      // Must return identical cached map instance without re-allocating or re-sorting
      expect(identical(firstGroupMap, secondGroupMap), isTrue);
      expect(medProvider.takenIntakesCount, equals(1));
      expect(medProvider.pendingIntakesCount, equals(1));
      expect(medProvider.skippedIntakesCount, equals(0));
      expect(medProvider.missedIntakesCount, equals(0));
      expect(medProvider.adherencePercentage, equals(0.5));

      // Updating test data invalidates cache and recomputes accurately
      medProvider.setTestData(
        intakes: [
          sampleIntakes.first,
          sampleIntakes.last.markTaken(actualTime: DateTime.now()),
        ],
      );
      final updatedGroupMap = medProvider.intakesByTimeOfDay;
      expect(identical(firstGroupMap, updatedGroupMap), isFalse);
      expect(medProvider.takenIntakesCount, equals(2));
      expect(medProvider.pendingIntakesCount, equals(0));
      expect(medProvider.adherencePercentage, equals(1.0));
    });

    test('TaskProvider memoizes getFilteredTasks and task status counts until mutation', () async {
      final taskProvider = TaskProvider();
      final now = DateTime.now();
      final todayNoon = DateTime(now.year, now.month, now.day, 12, 0);
      final tomorrowNoon = todayNoon.add(const Duration(days: 1));
      final t1 = await taskProvider.addTask(
        title: 'Morning Walk',
        date: todayNoon,
      );
      await taskProvider.addTask(
        title: 'Tomorrow Lab Test',
        date: tomorrowNoon,
      );

      final firstAll = taskProvider.getFilteredTasks(TaskFilter.all);
      final secondAll = taskProvider.getFilteredTasks(TaskFilter.all);
      expect(identical(firstAll, secondAll), isTrue);

      final firstUpcoming = taskProvider.getFilteredTasks(TaskFilter.upcoming);
      final secondUpcoming = taskProvider.getFilteredTasks(TaskFilter.upcoming);
      expect(identical(firstUpcoming, secondUpcoming), isTrue);
      expect(firstUpcoming.length, equals(1));

      // Mutating task completion invalidates cache
      taskProvider.updateTaskOptimistically(t1!.docId!, true, DateTime.now());
      final thirdAll = taskProvider.getFilteredTasks(TaskFilter.all);
      expect(identical(firstAll, thirdAll), isFalse);
      expect(taskProvider.completedTasksCount, equals(1));
    });

    testWidgets('MedicationPillGraphic, CustomPieChart, and CustomBarChart isolate repaints with RepaintBoundary',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                MedicationPillGraphic(
                  shape: MedicationShape.capsule,
                  primaryColor: Colors.blue,
                ),
                SizedBox(
                  height: 120,
                  child: CustomPieChart(
                    sections: [
                      CustomPieSliceData(value: 75, color: Colors.green, title: '75%'),
                      CustomPieSliceData(value: 25, color: Colors.orange, title: '25%'),
                    ],
                  ),
                ),
                SizedBox(
                  height: 120,
                  child: CustomBarChart(
                    barGroups: [
                      CustomBarGroupData(
                        x: 0,
                        label: 'Mon',
                        barRods: [CustomBarRodData(toY: 3, color: Colors.blue)],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(MedicationPillGraphic),
          matching: find.byType(RepaintBoundary),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(CustomPieChart),
          matching: find.byType(RepaintBoundary),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(CustomBarChart),
          matching: find.byType(RepaintBoundary),
        ),
        findsOneWidget,
      );
    });
  });
}
