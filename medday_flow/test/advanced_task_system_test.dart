import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/personalization_service.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/item.dart';
import 'package:medday_flow/utils/reset_task.dart';
import 'package:medday_flow/utils/task_nlp_parser.dart';

void main() {
  group('1. TaskNlpParser 2.0', () {
    test('extracts date, clock time, priority, duration, #tag, and recurrence',
        () {
      final now = DateTime(2026, 12, 3, 9, 0); // Thursday
      final res = TaskNlpParser.parse(
        'Prepare Q4 slides tomorrow at 3:30 pm !high 45m #work',
        now: now,
      );

      expect(res.cleanTitle, 'Prepare Q4 slides');
      expect(res.date, DateTime(2026, 12, 4));
      expect(res.dateLabel, 'Tomorrow');
      expect(res.scheduledTimeMinutes, 15 * 60 + 30);
      expect(res.timeLabel, '3:30 PM');
      expect(res.priority, 'high');
      expect(res.estimatedMinutes, 45);
      expect(res.durationLabel, '45m');
      expect(res.categoryTag, 'work');

      final habit = TaskNlpParser.parse(
        'Strength training 4x/week 1.5h #health',
        now: now,
      );
      expect(habit.cleanTitle, 'Strength training');
      expect(habit.weeklyTargetCount, 4);
      expect(habit.estimatedMinutes, 90);
      expect(habit.categoryTag, 'health');
      expect(habit.recurrenceType, 'WeeklyTask');
    });
  });

  group('2. Day Flow Circadian Grouping & Focus Load', () {
    test('groups tasks into Morning/Afternoon/Evening/Night/Anytime and sums Focus Load',
        () {
      final provider = TaskProvider();
      final now = DateTime(2026, 12, 3, 10, 0);

      final tMorning = Task(
        docId: 't_am',
        title: 'Standup',
        detail: '',
        date: now,
        isCompleted: false,
        scheduledTimeMinutes: 9 * 60,
        estimatedMinutes: 30,
      );
      final tAfternoon = Task(
        docId: 't_pm',
        title: 'Design review',
        detail: '',
        date: now,
        isCompleted: false,
        scheduledTimeMinutes: 14 * 60,
        estimatedMinutes: 60,
      );
      final tEvening = Task(
        docId: 't_ev',
        title: 'Gym',
        detail: '',
        date: now,
        isCompleted: false,
        scheduledTimeMinutes: 18 * 60 + 30,
        estimatedMinutes: 45,
      );
      final tNight = Task(
        docId: 't_nt',
        title: 'Journal',
        detail: '',
        date: now,
        isCompleted: false,
        scheduledTimeMinutes: 22 * 60,
        estimatedMinutes: 15,
      );
      final tAnytime = Task(
        docId: 't_any',
        title: 'Order supplies',
        detail: '',
        date: now,
        isCompleted: false,
        estimatedMinutes: 20,
      );

      for (final t in [tMorning, tAfternoon, tEvening, tNight, tAnytime]) {
        provider.insertTaskOptimistically(t);
      }

      final buckets = provider.groupTodayTasksByDayFlow(now: now);
      expect(buckets['Morning'], [tMorning]);
      expect(buckets['Afternoon'], [tAfternoon]);
      expect(buckets['Evening'], [tEvening]);
      expect(buckets['Night'], [tNight]);
      expect(buckets['Anytime'], [tAnytime]);

      expect(provider.plannedFocusMinutesToday(now: now), 170);
    });
  });

  group('3. Inline Subtask Toggling & Sequential Up Next + 375px Compact Viewport',
      () {
    testWidgets(
        'ItemWidget expands inline subtasks, highlights Up Next, and renders cleanly at 375px',
        (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final taskProvider = TaskProvider();
      final task = Task(
        docId: 'seq_1',
        title: 'Weekly Review',
        detail: 'End-of-week checklist',
        date: DateTime(2026, 12, 3),
        isCompleted: false,
        estimatedMinutes: 45,
        priority: 'high',
        categoryTag: 'work',
        isSequential: true,
        rolloverCount: 3,
        subtasks: const [
          TaskSubtask(id: 's1', title: 'Clear inbox', isCompleted: false),
          TaskSubtask(id: 's2', title: 'Plan next week', isCompleted: false),
        ],
      );
      taskProvider.insertTaskOptimistically(task);

      await tester.pumpWidget(
        ChangeNotifierProvider<TaskProvider>.value(
          value: taskProvider,
          child: MaterialApp(
            home: Scaffold(
              body: Consumer<TaskProvider>(
                builder: (context, tp, _) => ListView(
                  children: tp.tasks.map((t) => ItemWidget(item: t)).toList(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('0/2'), findsOneWidget);
      expect(find.text('Rescue Task'), findsOneWidget);

      await tester.tap(find.text('0/2'));
      await tester.pumpAndSettle();

      expect(find.text('Clear inbox'), findsOneWidget);
      expect(find.text('Up Next'), findsOneWidget);

      await tester.tap(find.text('Clear inbox'));
      await tester.pumpAndSettle();

      expect(find.text('1/2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('4. Morning Rollover Triage & Isolate Deferral Rescue', () {
    test('rolloverTasksToDate increments rolloverCount and Isolate.run flags >= 3',
        () async {
      final provider = TaskProvider();
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final task = Task(
        docId: 'roll_1',
        title: 'File taxes',
        detail: '',
        date: yesterday,
        isCompleted: false,
        rolloverCount: 2,
      );
      provider.insertTaskOptimistically(task);

      expect(provider.unfinishedYesterdayTasks().length, 1);

      await provider.rolloverTasksToDate([task], DateTime.now());
      final updated = provider.tasks.firstWhere((t) => t.docId == 'roll_1');
      expect(updated.rolloverCount, 3);

      final completedPeak = Task(
        docId: 'done_1',
        title: 'Morning jog',
        detail: '',
        date: yesterday,
        isCompleted: true,
        completedAt: DateTime(2026, 12, 2, 10, 15),
      );

      final analysis = await analyzeTaskPatternsInIsolate([updated, completedPeak]);
      expect(analysis.rescueTaskIds, contains('roll_1'));
      expect(analysis.peakCompletionHour, 10);
    });
  });

  group('5. Flexible Weekly Target & 1-Day Streak Freeze', () {
    test('weeklyTargetCount tracks weekly progress and 1-day freeze preserves streak',
        () {
      final wednesday = DateTime(2026, 12, 2, 10, 0); // 2026-W49
      final monday = DateTime(2026, 11, 30, 10, 0);
      final sunday = DateTime(2026, 11, 29, 10, 0);

      final habit = Task(
        docId: 'hab_1',
        title: 'Workout',
        detail: '',
        date: wednesday,
        isCompleted: false,
        taskType: 'WeeklyTask',
        weeklyTargetCount: 4,
        completionStamps: [
          sunday,
          monday,
          // Tuesday skipped -> automatic 1-day freeze for W49!
          wednesday,
        ],
      );

      expect(habit.weeklyCompletionsCount(wednesday), 2); // Mon + Wed in W49
      final streakRes = computeHabitStreakWithFreeze(habit, now: wednesday);
      expect(streakRes.streak, 3); // Wed + (Tue frozen) + Mon + Sun
      expect(streakRes.usedFreezeThisWeek, isTrue);
    });
  });
}
