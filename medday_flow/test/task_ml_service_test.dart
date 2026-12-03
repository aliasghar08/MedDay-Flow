import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/services/personalization_service.dart';
import 'package:medday_flow/services/task_ml_service.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/task_nlp_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TaskMLService Isolate Inference & Deferral Risk', () {
    test('Predicts category, duration, and circadian slot for untimed tasks', () async {
      final workPred = await TaskMLService.predictTaskIntent(
        const TaskIntentInput(title: 'Prepare quarterly report and email team'),
      );
      expect(workPred.predictedCategory, 'Work');
      expect(workPred.optimalSlot, 'Morning');
      expect(workPred.estimatedDurationMinutes, greaterThanOrEqualTo(30));
      expect(workPred.confidence, greaterThan(0.25));

      final healthPred = await TaskMLService.predictTaskIntent(
        const TaskIntentInput(title: 'Morning workout at gym'),
      );
      expect(healthPred.predictedCategory, 'Health');
      expect(healthPred.optimalSlot, 'Morning');

      final errandsPred = await TaskMLService.predictTaskIntent(
        const TaskIntentInput(title: 'Buy groceries at pharmacy'),
      );
      expect(errandsPred.predictedCategory, 'Errands');
      expect(errandsPred.optimalSlot, 'Afternoon');
    });

    test('Computes elevated deferralRiskScore for mismatched/untimed long tasks before rollover >= 3', () async {
      // Long work report scheduled at Night with 1 rollover -> high deferral risk
      final highRisk = await TaskMLService.predictTaskIntent(
        const TaskIntentInput(
          title: 'Write comprehensive annual architecture review report and presentation',
          scheduledTimeMinutes: 22 * 60, // Night mismatch for Work
          rolloverCount: 1,
          historicalCompletionRate: 0.45,
        ),
      );
      expect(highRisk.deferralRiskScore, greaterThanOrEqualTo(0.60));
      expect(highRisk.shouldNudgeReschedule, isTrue);
      expect(highRisk.shouldSuggestSubtaskSplit, isTrue);

      // Short well-timed morning task -> low deferral risk
      final lowRisk = await TaskMLService.predictTaskIntent(
        const TaskIntentInput(
          title: 'Take morning pill',
          scheduledTimeMinutes: 8 * 60,
          rolloverCount: 0,
          historicalCompletionRate: 0.95,
        ),
      );
      expect(lowRisk.deferralRiskScore, lessThan(0.45));
      expect(lowRisk.shouldNudgeReschedule, isFalse);
    });
  });

  group('TaskNlpParser.parseWithMl & PersonalizationService Proactive Nudges', () {
    test('TaskNlpParser.parseWithMl enriches untimed/untagged input', () async {
      final res = await TaskNlpParser.parseWithMl('Finish quarterly report');
      expect(res.cleanTitle, 'Finish quarterly report');
      expect(res.suggestedCategory, 'Work');
      expect(res.suggestedOptimalSlot, 'Morning');
      expect(res.suggestedDurationMinutes, greaterThanOrEqualTo(45));
      expect(res.deferralRiskScore, isNotNull);
    });

    test('analyzeTaskPatternsInIsolate surfaces proactive nudges before rolloverCount >= 3', () async {
      final now = DateTime.now();
      final highRiskTask = Task(
        docId: 'task_nudge_1',
        title: 'Write comprehensive annual architecture review report and presentation',
        detail: '',
        date: now,
        scheduledTimeMinutes: 22 * 60, // Night mismatch
        estimatedMinutes: 60,
        rolloverCount: 1, // < 3!
        isCompleted: false,
      );
      final healthyTask = Task(
        docId: 'task_ok_1',
        title: 'Take morning pill',
        detail: '',
        date: now,
        scheduledTimeMinutes: 8 * 60,
        estimatedMinutes: 5,
        rolloverCount: 0,
        isCompleted: true,
        completedAt: DateTime(now.year, now.month, now.day, 8, 5),
      );

      final analysis = await analyzeTaskPatternsInIsolate([
        highRiskTask,
        healthyTask,
      ]);
      expect(analysis.rescueTaskIds, isEmpty);
      expect(analysis.proactiveNudgeTaskIds, contains('task_nudge_1'));
      expect(
        analysis.deferralRiskScoresByTaskId['task_nudge_1'] ?? 0.0,
        greaterThanOrEqualTo(0.60),
      );
    });
  });
}
