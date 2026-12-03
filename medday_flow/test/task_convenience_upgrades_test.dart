import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/personalization_service.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/item.dart';
import 'package:medday_flow/utils/task_nlp_parser.dart';
import 'package:medday_flow/widgets/brain_dump_sheet.dart';

void main() {
  group('1. TaskNlpParser.parseMultiLine', () {
    test('splits bullets, newlines, and spoken clauses into structured tasks',
        () {
      final now = DateTime(2026, 12, 3, 9, 0);
      final results = TaskNlpParser.parseMultiLine(
        '- Call bank tomorrow 10am !high\n'
        '• Buy groceries #personal 30m\n'
        'Remind me to pay electricity bill today, and review notes for 45m #work',
        now: now,
      );

      expect(results.length, 4);
      expect(results[0].cleanTitle, 'Call bank');
      expect(results[0].priority, 'high');
      expect(results[0].scheduledTimeMinutes, 10 * 60);

      expect(results[1].cleanTitle, 'Buy groceries');
      expect(results[1].categoryTag, 'personal');
      expect(results[1].estimatedMinutes, 30);

      expect(results[2].cleanTitle, 'pay electricity bill');
      expect(results[2].date, DateTime(2026, 12, 3));

      expect(results[3].cleanTitle, 'review notes for');
      expect(results[3].estimatedMinutes, 45);
      expect(results[3].categoryTag, 'work');
    });
  });

  group('2. PersonalizationService.autoScheduleDay', () {
    test('assigns conflict-free peak-hour time blocks', () {
      final today = DateTime(2026, 12, 3);
      final fixedMeeting = Task(
        docId: 'fixed_1',
        title: 'Standup',
        detail: '',
        date: today,
        isCompleted: false,
        scheduledTimeMinutes: 9 * 60, // 9:00 AM - 10:00 AM occupied
        estimatedMinutes: 60,
      );
      final untimedHigh = Task(
        docId: 'u_high',
        title: 'Prepare board deck',
        detail: '',
        date: today,
        isCompleted: false,
        priority: 'high',
        estimatedMinutes: 45,
      );
      final untimedLow = Task(
        docId: 'u_low',
        title: 'Clean inbox',
        detail: '',
        date: today,
        isCompleted: false,
        priority: 'low',
        estimatedMinutes: 30,
      );

      final plan = PersonalizationService.autoScheduleDay(
        todayTasks: [fixedMeeting, untimedHigh, untimedLow],
        wakingStartHour: 8,
        wakingEndHour: 20,
        preferredPeakHours: [9, 10, 14],
      );

      expect(plan.length, 2);
      // 9 AM is occupied (9:00-10:00), so high-priority task gets 10:00 AM
      expect(plan[0].task.docId, 'u_high');
      expect(plan[0].scheduledTimeMinutes, 10 * 60);
      // Next available slot is 14:00 (2:00 PM peak hour)
      expect(plan[1].task.docId, 'u_low');
      expect(plan[1].scheduledTimeMinutes, 14 * 60);
    });
  });

  group('3. Task Dependencies (blockedByTaskId)', () {
    test('promotes dependent task when prerequisite completes', () {
      final provider = TaskProvider();
      final taskA = Task(
        docId: 'task_a',
        title: 'Draft proposal',
        detail: '',
        date: DateTime(2026, 12, 3),
        isCompleted: false,
      );
      final taskB = Task(
        docId: 'task_b',
        title: 'Send proposal to client',
        detail: '',
        date: DateTime(2026, 12, 3),
        isCompleted: false,
        blockedByTaskId: 'task_a',
      );

      provider.insertTaskOptimistically(taskA);
      provider.insertTaskOptimistically(taskB);

      expect(provider.isTaskBlocked(taskB), isTrue);
      expect(provider.waitingOnPrerequisiteTasks(), [taskB]);

      provider.updateTaskOptimistically('task_a', true, DateTime.now());

      expect(provider.isTaskBlocked(taskB), isFalse);
      expect(provider.waitingOnPrerequisiteTasks(), isEmpty);
      expect(provider.recentlyUnblockedTasks.map((t) => t.docId), ['task_b']);
    });
  });

  group('4. Power Search Operators & Batch Multi-Select', () {
    test('filters with p:high, tag:work, time:<30m and runs batch updates',
        () async {
      final provider = TaskProvider();
      final t1 = Task(
        docId: 't1',
        title: 'Quick email',
        detail: '',
        date: DateTime.now(),
        isCompleted: false,
        priority: 'high',
        categoryTag: 'work',
        estimatedMinutes: 15,
      );
      final t2 = Task(
        docId: 't2',
        title: 'Long report',
        detail: '',
        date: DateTime.now(),
        isCompleted: false,
        priority: 'low',
        categoryTag: 'personal',
        estimatedMinutes: 60,
      );

      provider.insertTaskOptimistically(t1);
      provider.insertTaskOptimistically(t2);

      expect(
        provider.matchesSearchQuery(t1, 'p:high tag:work time:<30m'),
        isTrue,
      );
      expect(
        provider.matchesSearchQuery(t2, 'p:high tag:work time:<30m'),
        isFalse,
      );

      await provider.batchSetPriority(['t2'], 'high');
      await provider.batchApplyTag(['t2'], 'work');
      await provider.batchCompleteTasks(['t1', 't2']);

      final updated1 = provider.tasks.firstWhere((t) => t.docId == 't1');
      final updated2 = provider.tasks.firstWhere((t) => t.docId == 't2');
      expect(updated1.isCompleted, isTrue);
      expect(updated2.isCompleted, isTrue);
      expect(updated2.priority, 'high');
      expect(updated2.categoryTag, 'work');
    });
  });

  group('5. 375px Compact Viewport Zero-Overflow Verification', () {
    testWidgets('ItemWidget and BrainDumpSheet render cleanly at 375px width',
        (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final provider = TaskProvider();
      final task = Task(
        docId: 'compact_1',
        title: 'Prepare presentation for client review',
        detail: 'Include Q4 charts',
        date: DateTime(2026, 12, 3, 14, 30),
        isCompleted: false,
        priority: 'high',
        categoryTag: 'work',
        estimatedMinutes: 15,
        blockedByTaskId: 'other',
      );
      provider.insertTaskOptimistically(task);

      await tester.pumpWidget(
        ChangeNotifierProvider<TaskProvider>.value(
          value: provider,
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  ItemWidget(item: task, isSelectionMode: true, isSelected: true),
                  Expanded(child: BrainDumpSheet(taskProvider: provider)),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
