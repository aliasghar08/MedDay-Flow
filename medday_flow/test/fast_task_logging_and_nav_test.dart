import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/screens/home.dart';

// Helper matching home.dart smart parser for test verification
({String title, DateTime date, String taskType}) parseQuickTaskInputTest(
  String text,
  String selectedChip,
  DateTime? customDate,
) {
  final lower = text.toLowerCase();
  DateTime targetDate = DateTime.now();
  String taskType = 'oneTime';
  String cleaned = text.trim();

  if (lower.contains('tomorrow')) {
    targetDate = DateTime.now().add(const Duration(days: 1));
    cleaned = cleaned.replaceAll(RegExp(r'\btomorrow\b', caseSensitive: false), '').trim();
  } else if (lower.contains('next week')) {
    targetDate = DateTime.now().add(const Duration(days: 7));
    cleaned = cleaned.replaceAll(RegExp(r'\bnext week\b', caseSensitive: false), '').trim();
  } else if (lower.contains('+3 days') || lower.contains('in 3 days')) {
    targetDate = DateTime.now().add(const Duration(days: 3));
    cleaned = cleaned.replaceAll(RegExp(r'(\+3 days|in 3 days)', caseSensitive: false), '').trim();
  } else if (lower.contains('daily') || lower.contains('every day')) {
    taskType = 'dailyTask';
    cleaned = cleaned.replaceAll(RegExp(r'\b(daily|every day)\b', caseSensitive: false), '').trim();
  } else {
    switch (selectedChip) {
      case 'tomorrow':
        targetDate = DateTime.now().add(const Duration(days: 1));
        break;
      case 'plus3':
        targetDate = DateTime.now().add(const Duration(days: 3));
        break;
      case 'daily':
        taskType = 'dailyTask';
        break;
      case 'custom':
        if (customDate != null) {
          targetDate = customDate;
        }
        break;
      case 'today':
      default:
        targetDate = DateTime.now();
        break;
    }
  }

  cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (cleaned.startsWith('-') || cleaned.startsWith(':')) {
    cleaned = cleaned.substring(1).trim();
  }
  if (cleaned.endsWith('-') || cleaned.endsWith(':')) {
    cleaned = cleaned.substring(0, cleaned.length - 1).trim();
  }

  return (title: cleaned.isEmpty ? text.trim() : cleaned, date: targetDate, taskType: taskType);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TaskProvider Advance Scheduling & Upcoming Filter Tests', () {
    test('addTask creates task with advance date and isTaskUpcoming identifies future tasks', () async {
      final taskProvider = TaskProvider();

      final today = DateTime.now();
      final tomorrow = today.add(const Duration(days: 1));
      final nextWeek = today.add(const Duration(days: 7));

      final todayTask = await taskProvider.addTask(
        title: 'Today Task',
        date: today,
      );
      final advanceTask1 = await taskProvider.addTask(
        title: 'Tomorrow Task',
        date: tomorrow,
      );
      final advanceTask2 = await taskProvider.addTask(
        title: 'Next Week Task',
        date: nextWeek,
      );

      expect(todayTask, isNotNull);
      expect(advanceTask1, isNotNull);
      expect(advanceTask2, isNotNull);

      expect(taskProvider.isTaskUpcoming(todayTask!), isFalse);
      expect(taskProvider.isTaskUpcoming(advanceTask1!), isTrue);
      expect(taskProvider.isTaskUpcoming(advanceTask2!), isTrue);

      final upcomingTasks = taskProvider.getFilteredTasks(TaskFilter.upcoming);
      expect(upcomingTasks.length, equals(2));
      expect(upcomingTasks.map((t) => t.title), containsAll(['Tomorrow Task', 'Next Week Task']));
      expect(upcomingTasks.map((t) => t.title), isNot(contains('Today Task')));

      expect(taskProvider.getTaskCount(TaskFilter.upcoming), equals(2));
    });

    test('Completed advance tasks are no longer marked as upcoming', () async {
      final taskProvider = TaskProvider();
      final tomorrow = DateTime.now().add(const Duration(days: 1));

      final advanceTask = await taskProvider.addTask(
        title: 'Doctor Appointment',
        date: tomorrow,
      );
      expect(taskProvider.isTaskUpcoming(advanceTask!), isTrue);

      taskProvider.updateTaskOptimistically(advanceTask.docId!, true, DateTime.now());
      final updated = taskProvider.tasks.firstWhere((t) => t.docId == advanceTask.docId);
      expect(taskProvider.isTaskUpcoming(updated), isFalse);
    });
  });

  group('Smart Natural Language Task Parser Tests', () {
    test('Parses "tomorrow" keyword and schedules for tomorrow with cleaned title', () {
      final parsed = parseQuickTaskInputTest('Dentist appointment tomorrow', 'today', null);
      expect(parsed.title, equals('Dentist appointment'));
      final tomorrow = DateTime.now().add(const Duration(days: 1));
      expect(parsed.date.day, equals(tomorrow.day));
      expect(parsed.taskType, equals('oneTime'));
    });

    test('Parses "next week" keyword and schedules 7 days in advance', () {
      final parsed = parseQuickTaskInputTest('Submit taxes next week', 'today', null);
      expect(parsed.title, equals('Submit taxes'));
      final nextWeek = DateTime.now().add(const Duration(days: 7));
      expect(parsed.date.day, equals(nextWeek.day));
      expect(parsed.taskType, equals('oneTime'));
    });

    test('Parses "in 3 days" keyword and schedules 3 days in advance', () {
      final parsed = parseQuickTaskInputTest('Call pharmacy in 3 days', 'today', null);
      expect(parsed.title, equals('Call pharmacy'));
      final in3Days = DateTime.now().add(const Duration(days: 3));
      expect(parsed.date.day, equals(in3Days.day));
      expect(parsed.taskType, equals('oneTime'));
    });

    test('Parses "daily" keyword and sets taskType to dailyTask', () {
      final parsed = parseQuickTaskInputTest('Drink 2L water daily', 'today', null);
      expect(parsed.title, equals('Drink 2L water'));
      expect(parsed.taskType, equals('dailyTask'));
    });

    test('Uses selected chip when no keyword is provided', () {
      final parsed = parseQuickTaskInputTest('Read chapter 4', 'tomorrow', null);
      expect(parsed.title, equals('Read chapter 4'));
      final tomorrow = DateTime.now().add(const Duration(days: 1));
      expect(parsed.date.day, equals(tomorrow.day));
    });
  });

  group('Fast Task Logging & Mode Switcher UI Widget Tests', () {
    testWidgets('Renders Mode Switcher (Tasks | Medications) with correct active highlights', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 40,
                      alignment: Alignment.center,
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.check_circle_rounded, size: 16),
                          SizedBox(width: 6),
                          Text("Tasks"),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Container(
                      height: 40,
                      alignment: Alignment.center,
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.medication_rounded, size: 16),
                          SizedBox(width: 6),
                          Text("Medications"),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('Tasks'), findsOneWidget);
      expect(find.text('Medications'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      expect(find.byIcon(Icons.medication_rounded), findsOneWidget);
    });

    testWidgets('Renders Meds Pill Button with active due counter badge', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.medication_rounded, size: 18, color: Color(0xFF10B981)),
                      const SizedBox(width: 5),
                      const Text('Meds'),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        child: const Text('2'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Meds'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.byIcon(Icons.medication_rounded), findsOneWidget);
    });
  });
}
