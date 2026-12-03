import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/on_device_ml_service.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDownAll(() async {
    await OnDeviceMlService.disposeWorker();
  });

  group('OnDeviceMlService PyTorch Inference & Fallback', () {
    test('tokenizeText produces word + <word> character 3-grams', () {
      final tokens = OnDeviceMlService.tokenizeText('Pay bill!');
      expect(tokens, contains('pay'));
      expect(tokens, contains('<pa'));
      expect(tokens, contains('pay'));
      expect(tokens, contains('ay>'));
      expect(tokens, contains('bill'));
    });

    test('predictTaskNlp runs TaskMultiTaskNet in Isolate.run', () async {
      final financePred = await OnDeviceMlService.predictTaskNlp(
        'Pay electricity bill urgent',
      );
      expect(financePred.categoryTag, 'Finance');
      expect(financePred.priority, 'high');
      expect(financePred.estimatedMinutes, greaterThanOrEqualTo(10));

      final workPred = await OnDeviceMlService.predictTaskNlp(
        'Prepare quarterly slides for team meeting',
      );
      expect(workPred.categoryTag, 'Work');
      expect(workPred.estimatedMinutes, greaterThanOrEqualTo(10));
    });

    test('predictTaskBehavior returns valid bucket and deferral probability',
        () async {
      final highRisk = await OnDeviceMlService.predictTaskBehavior(
        const TaskBehaviorInput(
          hour: 19,
          dayOfWeek: DateTime.friday,
          estimatedMinutes: 120,
          rolloverCount: 4,
          subtasksCount: 0,
          isHighPriority: false,
          hasScheduledTime: false,
        ),
      );

      expect(highRisk.deferralRiskProbability, inInclusiveRange(0.0, 1.0));
      expect(
        ['Morning', 'Afternoon', 'Evening', 'Night'],
        contains(highRisk.recommendedBucket),
      );
    });

    test('predictDropOffRisk scores low adherence higher than strong streak',
        () async {
      final lowRisk = await OnDeviceMlService.predictDropOffRisk(
        const AdherenceRiskInput(
          hour: 9,
          dayOfWeek: DateTime.tuesday,
          streakDays: 20,
          rollingCompletionRate: 0.95,
          medianOffsetMinutes: 0,
          rolloverCount: 0,
        ),
      );

      final highRisk = await OnDeviceMlService.predictDropOffRisk(
        const AdherenceRiskInput(
          hour: 22,
          dayOfWeek: DateTime.sunday,
          streakDays: 0,
          rollingCompletionRate: 0.25,
          medianOffsetMinutes: 75,
          rolloverCount: 4,
        ),
      );

      expect(lowRisk, inInclusiveRange(0.0, 1.0));
      expect(highRisk, inInclusiveRange(0.0, 1.0));
      expect(highRisk, greaterThan(lowRisk));
    });

    testWidgets('375px compact rendering with ML deferral risk chip',
        (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final provider = TaskProvider();
      final task = Task(
        docId: 'ml_compact_1',
        title: 'Write full architecture specification',
        detail: '',
        date: DateTime(2026, 12, 3),
        isCompleted: false,
        estimatedMinutes: 120,
        rolloverCount: 4,
      );
      provider.insertTaskOptimistically(task);
      await tester.runAsync(() => provider.refreshBatchedBehaviorPredictions(force: true));

      await tester.pumpWidget(
        ChangeNotifierProvider<TaskProvider>.value(
          value: provider,
          child: MaterialApp(
            home: Scaffold(
              body: ListView(
                children: [ItemWidget(item: task)],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    test('persistent worker handles 50 concurrent & batched predictions deterministically',
        () async {
      final titles = List<String>.generate(
        50,
        (i) => i % 2 == 0
            ? 'Pay invoice #$i urgent'
            : 'Prepare sprint slides #$i',
      );
      final batchedNlp = await OnDeviceMlService.predictTaskNlpBatch(titles);
      expect(batchedNlp.length, 50);
      expect(batchedNlp[0].categoryTag, 'Finance');
      expect(batchedNlp[1].categoryTag, 'Work');

      final concurrentBehaviors = await Future.wait(
        List.generate(
          50,
          (i) => OnDeviceMlService.predictTaskBehavior(
            TaskBehaviorInput(
              hour: (8 + i) % 24,
              dayOfWeek: (i % 7) + 1,
              estimatedMinutes: 30 + (i % 4) * 15,
              rolloverCount: i % 5,
            ),
          ),
        ),
      );
      expect(concurrentBehaviors.length, 50);
      for (final p in concurrentBehaviors) {
        expect(p.deferralRiskProbability, inInclusiveRange(0.0, 1.0));
      }
      expect(OnDeviceMlService.isWorkerAlive, isTrue);
    });

    test('worker isolate recovers gracefully and respawns after crash', () async {
      final before = await OnDeviceMlService.predictTaskNlp(
        'Review pull request #42',
      );
      expect(before.categoryTag, 'Work');
      expect(OnDeviceMlService.isWorkerAlive, isTrue);

      await OnDeviceMlService.simulateWorkerCrashForTest();
      expect(OnDeviceMlService.isWorkerAlive, isFalse);

      final after = await OnDeviceMlService.predictTaskNlp(
        'Schedule dentist appointment tomorrow',
      );
      expect(after.categoryTag, 'Health');
      expect(OnDeviceMlService.isWorkerAlive, isTrue);
    });

    test('TaskProvider batches behavioral risk scoring in O(1) lookup without per-card calls',
        () async {
      final provider = TaskProvider();
      for (int i = 0; i < 12; i++) {
        provider.insertTaskOptimistically(
          Task(
            docId: 'batch_task_$i',
            title: 'Task $i',
            detail: '',
            date: DateTime(2026, 12, 3),
            isCompleted: false,
            estimatedMinutes: 60,
            rolloverCount: 3,
          ),
        );
      }

      await provider.refreshBatchedBehaviorPredictions(force: true);
      final callsAfterBatch = provider.debugBehaviorBatchCallCount;
      expect(callsAfterBatch, greaterThanOrEqualTo(1));

      for (int i = 0; i < 12; i++) {
        final pred = provider.behaviorPredictionForTask('batch_task_$i');
        expect(pred, isNotNull);
        expect(pred!.deferralRiskProbability, inInclusiveRange(0.0, 1.0));
      }

      // Calling refresh again without fingerprint change is an O(1) no-op
      await provider.refreshBatchedBehaviorPredictions();
      expect(provider.debugBehaviorBatchCallCount, callsAfterBatch);
    });
  });
}
