import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/notification_formatter.dart';
import 'package:medday_flow/widgets/task_notification_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Multi-Notification Task Model & Backward Compatibility', () {
    test('serializes and deserializes multiple daily notificationTimeSlots, days, and lead time', () {
      final task = Task(
        docId: 'multi_1',
        title: 'Hydrate & Stretch',
        detail: 'Drink 300ml water',
        date: DateTime(2026, 12, 3),
        isCompleted: false,
        notificationRecurrence: 'daily',
        notificationTimeSlots: ['20:00', '08:00', '13:30', '08:00'],
        notificationDays: [1, 3, 5],
        reminderLeadMinutes: 15,
        isHighUrgencyAlert: true,
      );

      expect(task.sortedNotificationTimeSlots, ['08:00', '13:30', '20:00']);
      expect(task.scheduledTimeMinutes, 480); // earliest slot 08:00 synced

      task.addNotificationTime('18:00');
      expect(task.sortedNotificationTimeSlots, ['08:00', '13:30', '18:00', '20:00']);

      task.removeNotificationTime('13:30');
      expect(task.sortedNotificationTimeSlots, ['08:00', '18:00', '20:00']);

      final map = task.toMap();
      final restored = Task.fromMap(map, docId: 'multi_1');
      expect(restored.sortedNotificationTimeSlots, ['08:00', '18:00', '20:00']);
      expect(restored.notificationDays, [1, 3, 5]);
      expect(restored.reminderLeadMinutes, 15);
      expect(restored.isHighUrgencyAlert, isTrue);
    });

    test('hydrates notificationTimeSlots automatically from legacy single-time Firestore documents', () {
      final legacyMap = <String, dynamic>{
        'title': 'Legacy Task',
        'detail': '',
        'isCompleted': false,
        'createdAt': Timestamp.fromDate(DateTime(2026, 12, 1, 9, 0)),
        'taskType': 'oneTime',
        'notificationTimes': [
          Timestamp.fromDate(DateTime(2026, 12, 3, 14, 45)),
        ],
        'notificationRecurrence': 'custom',
        'selectedDays': {'1': true, '2': false, '5': true},
      };

      final restored = Task.fromMap(legacyMap, docId: 'legacy_1');
      expect(restored.sortedNotificationTimeSlots, ['14:45']);
      expect(restored.notificationDays, [1, 5]);
      expect(restored.reminderLeadMinutes, 0);
    });
  });

  group('NotificationFormatter & Deterministic Multi-Slot IDs', () {
    test('formats all 5 notification types including smartwatch compact mode', () {
      final task = Task(
        docId: 'fmt_1',
        title: 'Take Vitamins & Walk',
        detail: '15m brisk walk outdoors',
        date: DateTime(2026, 12, 3),
        isCompleted: false,
        categoryTag: 'Health',
        estimatedMinutes: 20,
        priority: 'high',
        rolloverCount: 2,
        reminderLeadMinutes: 10,
        subtasks: const [
          TaskSubtask(id: 's1', title: 'Fill bottle', isCompleted: true),
          TaskSubtask(id: 's2', title: 'Walk block', isCompleted: false),
        ],
      );

      final daily = NotificationFormatter.formatDailyTask(
        task: task,
        slotHhMm: '08:00',
        slotIndex: 0,
        totalSlots: 3,
        streakDays: 5,
      );
      expect(daily.title, '🔁 Take Vitamins & Walk (1/3)');
      expect(daily.subtitle, contains('8:00 AM • Daily • #Health • 20m'));
      expect(daily.body, contains('🔥 5d streak'));
      expect(daily.body, contains('Up next: Walk block'));

      final compactDaily = NotificationFormatter.formatDailyTask(
        task: task,
        slotHhMm: '13:30',
        slotIndex: 1,
        totalSlots: 3,
        smartwatchCompactAlerts: true,
      );
      expect(compactDaily.title, '🔁 Take Vitamins & Walk • 1:30 PM');

      final oneTime = NotificationFormatter.formatOneTimeTask(
        task: task,
        slotHhMm: '09:30',
      );
      expect(oneTime.title, '⚡ Take Vitamins & Walk');
      expect(oneTime.subtitle, contains('Starts in 10m (9:30 AM)'));

      final overdue = NotificationFormatter.formatOverdueTask(
        task: task,
        slotHhMm: '09:30',
      );
      expect(overdue.title, '⏰ Still Pending • Take Vitamins & Walk');
      expect(overdue.subtitle, contains('Deferred 2×'));

      final stacked = NotificationFormatter.formatHabitStackedMedication(
        task: task,
        linkedMedName: 'Finerenone',
        dosage: '10 mg',
        foodOrSpacingTip: 'Take with water',
      );
      expect(stacked.title, '✨ Routine Complete • Finerenone');
      expect(stacked.body, contains('Take with water'));

      final dose = NotificationFormatter.formatMedicationDose(
        medicationName: 'Herbessor',
        dosage: '90 mg',
        timeOfDayLabel: 'Morning',
        scheduleLabel: 'Daily',
        formulaOrInstructions: 'Diltiazem • Take with food',
      );
      expect(dose.title, '💊 Herbessor • 90 mg');
      expect(dose.subtitle, 'Morning • Daily');
      expect(dose.body, 'Diltiazem • Take with food');
    });

    test('generates unique deterministic iOS & Android IDs for 3 daily slots', () {
      const taskId = 'daily_3x_task';
      final iosIds = {
        NotificationFormatter.iosSlotIdentifier(taskId, 0, 'daily'),
        NotificationFormatter.iosSlotIdentifier(taskId, 1, 'daily'),
        NotificationFormatter.iosSlotIdentifier(taskId, 2, 'daily'),
      };
      final androidIds = {
        NotificationFormatter.androidSlotId(taskId, 0, 'daily'),
        NotificationFormatter.androidSlotId(taskId, 1, 'daily'),
        NotificationFormatter.androidSlotId(taskId, 2, 'daily'),
      };

      expect(iosIds.length, 3);
      expect(androidIds.length, 3);
      for (final id in androidIds) {
        expect(id, greaterThan(0));
      }
      expect(
        NotificationFormatter.androidSlotId(taskId, 1, 'daily'),
        NotificationFormatter.androidSlotId(taskId, 1, 'daily'),
      );
    });
  });

  group('TaskNotificationCard Overflow & Interactive State Tests', () {
    for (final width in [320.0, 375.0]) {
      testWidgets(
        'renders cleanly at ${width.toInt()}px @ 1.3x scale and supports multi-slot & custom days',
        (tester) async {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          bool enabled = true;
          List<String> slots = ['08:00', '13:30'];
          String recurrence = 'daily';
          List<int> days = [1, 3, 5];
          int lead = 10;
          bool urgent = false;

          await tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: MaterialApp(
                home: Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: StatefulBuilder(
                      builder: (context, setState) {
                        return TaskNotificationCard(
                          enabled: enabled,
                          timeSlots: slots,
                          recurrence: recurrence,
                          customDays: days,
                          leadMinutes: lead,
                          isHighUrgency: urgent,
                          previewTitle: 'Review Lab Results',
                          previewCategoryTag: 'Health',
                          previewEstimatedMinutes: 30,
                          previewNotes: 'Check potassium panel',
                          onToggleEnabled: (v) => setState(() => enabled = v),
                          onTimeSlotsChanged: (v) => setState(() => slots = v),
                          onRecurrenceChanged: (v) => setState(() => recurrence = v),
                          onCustomDaysChanged: (v) => setState(() => days = v),
                          onLeadMinutesChanged: (v) => setState(() => lead = v),
                          onHighUrgencyChanged: (v) => setState(() => urgent = v),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('2 daily alerts active'), findsOneWidget);
          expect(find.text('LIVE NOTIFICATION PREVIEW'), findsOneWidget);

          // Add Evening quick slot
          await tester.tap(find.text('+ Evening 6:30 PM'));
          await tester.pumpAndSettle();
          expect(find.text('3 daily alerts active'), findsOneWidget);

          // Switch to Custom Days
          await tester.tap(find.text('Custom Days'));
          await tester.pumpAndSettle();
          expect(find.text('3 custom alerts active'), findsOneWidget);

          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
