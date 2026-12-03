import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/providers/sync_provider.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/utils/alarm_helper.dart';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/notification_formatter.dart';
import 'package:medday_flow/widgets/ad_banner_widget.dart';
import 'package:medday_flow/widgets/task_notification_card.dart';
import 'package:intl/intl.dart';

// Add this enum (same as in AddTaskPage)
enum NotificationRecurrence { none, daily, weekly, monthly, custom }

extension NotificationRecurrenceExtension on NotificationRecurrence {
  String get label {
    switch (this) {
      case NotificationRecurrence.none:
        return "Once";
      case NotificationRecurrence.daily:
        return "Daily";
      case NotificationRecurrence.weekly:
        return "Weekly";
      case NotificationRecurrence.monthly:
        return "Monthly";
      case NotificationRecurrence.custom:
        return "Custom Days";
    }
  }

  IconData get icon {
    switch (this) {
      case NotificationRecurrence.none:
        return Icons.notifications_none;
      case NotificationRecurrence.daily:
        return Icons.repeat;
      case NotificationRecurrence.weekly:
        return Icons.calendar_today;
      case NotificationRecurrence.monthly:
        return Icons.date_range;
      case NotificationRecurrence.custom:
        return Icons.settings;
    }
  }

  Color get color {
    switch (this) {
      case NotificationRecurrence.none:
        return Colors.grey;
      case NotificationRecurrence.daily:
        return Colors.blue;
      case NotificationRecurrence.weekly:
        return Colors.green;
      case NotificationRecurrence.monthly:
        return Colors.orange;
      case NotificationRecurrence.custom:
        return Colors.purple;
    }
  }
}

class EditTaskPage extends StatefulWidget {
  final Task task;
  const EditTaskPage({super.key, required this.task});

  @override
  State<EditTaskPage> createState() => _EditTaskPageState();
}

class _EditTaskPageState extends State<EditTaskPage> {
  late TextEditingController _titleController;
  late TextEditingController _detailController;
  late TextEditingController _editNoteController;

  final ValueNotifier<DateTime?> _selectedDateNotifier =
      ValueNotifier<DateTime?>(null);
  final ValueNotifier<bool> _isCompletedNotifier = ValueNotifier(false);
  final ValueNotifier<List<DateTime>> _notificationTimesNotifier =
      ValueNotifier([]);
  final ValueNotifier<bool> _hasEndDateNotifier = ValueNotifier(true);

  // New variables for recurring notifications
  final ValueNotifier<NotificationRecurrence> _notificationRecurrenceNotifier =
      ValueNotifier(NotificationRecurrence.none);
  final ValueNotifier<TimeOfDay> _recurringTimeNotifier = ValueNotifier(
    const TimeOfDay(hour: 21, minute: 0),
  );
  final ValueNotifier<Map<String, bool>> _selectedDaysNotifier = ValueNotifier({
    '1': false, // Monday
    '2': false, // Tuesday
    '3': false, // Wednesday
    '4': false, // Thursday
    '5': false, // Friday
    '6': false, // Saturday
    '7': false, // Sunday
  });
  final ValueNotifier<bool> _showCustomDaysNotifier = ValueNotifier(false);

  bool _isSaving = false;
  bool _remindersEnabled = false;
  List<String> _notificationTimeSlots = [];
  List<int> _notificationDays = [];
  int _reminderLeadMinutes = 0;
  bool _isHighUrgencyAlert = false;
  String _recurrenceKey = 'none';
  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.task.title);
    _detailController = TextEditingController(text: widget.task.detail);
    _editNoteController = TextEditingController();

    _selectedDateNotifier.value = widget.task.date;
    _isCompletedNotifier.value = widget.task.isCompleted;
    _hasEndDateNotifier.value = widget.task.date != null;

    // Load notification recurrence info from task
    _loadNotificationRecurrenceInfo();

    loadNotificationTimes(widget.task).then((times) {
      _notificationTimesNotifier.value = times;
    });
  }

  void _loadNotificationRecurrenceInfo() {
    // ✅ FIXED: Use safe getters from Task model
    final recurrenceString = widget.task.safeNotificationRecurrence;

    // Convert string to enum
    final recurrence = NotificationRecurrence.values.firstWhere(
      (e) => e.name == recurrenceString,
      orElse: () => NotificationRecurrence.none,
    );
    _notificationRecurrenceNotifier.value = recurrence;

    // ✅ FIXED: Use safe getter for recurrence time
    final timeMap = widget.task.safeNotificationRecurrenceTime;
    _recurringTimeNotifier.value = TimeOfDay(
      hour: timeMap['hour'] ?? 21,
      minute: timeMap['minute'] ?? 0,
    );

    // ✅ FIXED: Use safe getter for selected days
    _selectedDaysNotifier.value = Map<String, bool>.from(
      widget.task.safeSelectedDays,
    );

    // Show custom days selector if needed
    _showCustomDaysNotifier.value =
        recurrence == NotificationRecurrence.custom;

    _notificationTimeSlots = List<String>.from(widget.task.sortedNotificationTimeSlots);
    _notificationDays = List<int>.from(widget.task.notificationDays);
    _reminderLeadMinutes = widget.task.reminderLeadMinutes;
    _isHighUrgencyAlert = widget.task.isHighUrgencyAlert;
    _remindersEnabled = _notificationTimeSlots.isNotEmpty ||
        recurrence != NotificationRecurrence.none;
    if (recurrence == NotificationRecurrence.daily) {
      _recurrenceKey = 'daily';
    } else if (recurrence == NotificationRecurrence.custom) {
      final isWeekdays = _notificationDays.length == 5 &&
          _notificationDays.every((d) => d >= 1 && d <= 5);
      _recurrenceKey = isWeekdays ? 'weekdays' : 'custom';
    } else {
      _recurrenceKey = 'none';
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _detailController.dispose();
    _editNoteController.dispose();
    _selectedDateNotifier.dispose();
    _isCompletedNotifier.dispose();
    _notificationTimesNotifier.dispose();
    _hasEndDateNotifier.dispose();
    _notificationRecurrenceNotifier.dispose();
    _recurringTimeNotifier.dispose();
    _selectedDaysNotifier.dispose();
    _showCustomDaysNotifier.dispose();
    super.dispose();
  }

  int generateNotificationId(String taskId, DateTime time) =>
      (taskId + time.toIso8601String()).hashCode.abs();

  Future<List<DateTime>> loadNotificationTimes(Task task) async {
    if (task.notificationTimes.isNotEmpty) {
      return List<DateTime>.from(task.notificationTimes);
    }
    List<DateTime> notificationTimes = [];
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return notificationTimes;

      final docRef = FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('tasks')
          .doc(task.docId);

      DocumentSnapshot<Map<String, dynamic>> snapshot;
      try {
        snapshot = await docRef.get(const GetOptions(source: Source.cache));
      } catch (_) {
        snapshot = await docRef.get();
      }

      final data = snapshot.data();
      if (data != null && data['notificationTimes'] != null) {
        final List<dynamic> rawList = data['notificationTimes'];
        notificationTimes =
            rawList
                .whereType<Timestamp>()
                .map((ts) => ts.toDate().toLocal())
                .toList();
      }
    } catch (e) {
      debugPrint("Error loading Notification Times: $e");
    }
    return notificationTimes;
  }

  Future<void> _pickDateTime() async {
    final initialDate = _selectedDateNotifier.value ?? DateTime.now();

    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (pickedDate == null) return;

    if (!mounted) return;
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initialDate),
    );
    if (pickedTime == null) return;

    _selectedDateNotifier.value = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime.hour,
      pickedTime.minute,
    );
  }

  // ignore: unused_element
  Future<void> _pickRecurringTime() async {
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: _recurringTimeNotifier.value,
    );

    if (pickedTime != null) {
      _recurringTimeNotifier.value = pickedTime;
    }
  }

  // ignore: unused_element
  Future<void> _pickNotificationTime() async {
    final now = DateTime.now();
    final taskDate = _selectedDateNotifier.value;

    final pickedDate = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: taskDate ?? DateTime(2100),
    );
    if (pickedDate == null) return;

    if (!mounted) return;
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now),
    );
    if (pickedTime == null) return;

    final newTime = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime.hour,
      pickedTime.minute,
    );

    if (newTime.isBefore(now)) {
      _showSnackBar("❌ Notification must be in the future");
      return;
    }

    if (taskDate != null && newTime.isAfter(taskDate)) {
      _showSnackBar("❌ Notification must be before task time");
      return;
    }

    if (_notificationTimesNotifier.value.any(
      (t) => t.isAtSameMomentAs(newTime),
    )) {
      _showSnackBar("❌ Notification already added");
      return;
    }

    _notificationTimesNotifier.value = [
      ..._notificationTimesNotifier.value,
      newTime,
    ]..sort();
  }

  void removeNotificationTime(DateTime time) {
    _notificationTimesNotifier.value =
        _notificationTimesNotifier.value.where((t) => t != time).toList();
  }

  String _formatTimeOfDay(TimeOfDay time) {
    final now = DateTime.now();
    final dateTime = DateTime(
      now.year,
      now.month,
      now.day,
      time.hour,
      time.minute,
    );
    return DateFormat.jm().format(dateTime);
  }

  String _getRecurrenceDescription() {
    if (_notificationRecurrenceNotifier.value == NotificationRecurrence.none) {
      return "Single Notifications";
    }

    final timeStr = " at ${_formatTimeOfDay(_recurringTimeNotifier.value)}";

    switch (_notificationRecurrenceNotifier.value) {
      case NotificationRecurrence.daily:
        return "Daily$timeStr";
      case NotificationRecurrence.weekly:
        final dayOfWeek = widget.task.date?.weekday ?? DateTime.now().weekday;
        final dayName = DateFormat('EEEE').format(DateTime(2024, 1, dayOfWeek));
        return "Every $dayName$timeStr";
      case NotificationRecurrence.monthly:
        final dayOfMonth = widget.task.date?.day ?? DateTime.now().day;
        final suffix = _getDaySuffix(dayOfMonth);
        return "Monthly on $dayOfMonth$suffix$timeStr";
      case NotificationRecurrence.custom:
        if (_selectedDaysNotifier.value.values.any((v) => v)) {
          final selectedDayNames = _getSelectedDayNames();
          return "Custom: ${selectedDayNames.join(', ')}$timeStr";
        }
        return "Custom schedule";
      default:
        return "Single notifications";
    }
  }

  String _getDaySuffix(int day) {
    if (day >= 11 && day <= 13) return 'th';
    switch (day % 10) {
      case 1:
        return 'st';
      case 2:
        return 'nd';
      case 3:
        return 'rd';
      default:
        return 'th';
    }
  }

  List<String> _getSelectedDayNames() {
    final days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return _selectedDaysNotifier.value.entries
        .where((entry) => entry.value)
        .map((entry) {
          final index = int.tryParse(entry.key);
          return index != null && index >= 1 && index <= 7
              ? days[index - 1]
              : 'Day $entry.key';
        })
        .toList();
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
  bool _isSameWeek(DateTime a, DateTime b) =>
      a
          .subtract(Duration(days: a.weekday - 1))
          .difference(b.subtract(Duration(days: b.weekday - 1)))
          .inDays ==
      0;
  bool _isSameMonth(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month;

  // ✅ Check if task type supports no end date
  bool get _supportsNoEndDate {
    final taskType = widget.task.taskType;
    return taskType == 'DailyTask' ||
        taskType == 'WeeklyTask' ||
        taskType == 'MonthlyTask';
  }

  // 🚀 NEW: Calculate next recurring notifications
  // ignore: unused_element
  List<DateTime> _calculateNextRecurringNotifications(
    DateTime? taskDate,
    int count,
  ) {
    final now = DateTime.now();
    final List<DateTime> times = [];

    if (_notificationRecurrenceNotifier.value == NotificationRecurrence.none) {
      return times;
    }

    DateTime startDate = taskDate ?? now;
    if (taskDate != null && taskDate.isBefore(now)) {
      startDate = now;
    }

    DateTime baseTime = DateTime(
      startDate.year,
      startDate.month,
      startDate.day,
      _recurringTimeNotifier.value.hour,
      _recurringTimeNotifier.value.minute,
    );

    if (baseTime.isBefore(now)) {
      baseTime = baseTime.add(const Duration(days: 1));
    }

    int scheduled = 0;
    DateTime currentTime = baseTime;

    while (scheduled < count) {
      if (taskDate != null && currentTime.isAfter(taskDate)) {
        break;
      }

      bool shouldSchedule = true;

      switch (_notificationRecurrenceNotifier.value) {
        case NotificationRecurrence.daily:
          break;

        case NotificationRecurrence.weekly:
          if (currentTime.weekday != startDate.weekday) {
            shouldSchedule = false;
            currentTime = currentTime.add(const Duration(days: 1));
            continue;
          }
          break;

        case NotificationRecurrence.monthly:
          if (currentTime.day != startDate.day) {
            shouldSchedule = false;
            currentTime = DateTime(
              currentTime.year,
              currentTime.month + 1,
              startDate.day,
              _recurringTimeNotifier.value.hour,
              _recurringTimeNotifier.value.minute,
            );
            continue;
          }
          break;

        case NotificationRecurrence.custom:
          final weekdayKey = currentTime.weekday.toString();
          final isSelected = _selectedDaysNotifier.value[weekdayKey] ?? false;
          if (!isSelected) {
            shouldSchedule = false;
            currentTime = currentTime.add(const Duration(days: 1));
            continue;
          }
          break;

        case NotificationRecurrence.none:
          shouldSchedule = false;
          break;
      }

      if (shouldSchedule) {
        times.add(currentTime);
        scheduled++;

        switch (_notificationRecurrenceNotifier.value) {
          case NotificationRecurrence.daily:
            currentTime = currentTime.add(const Duration(days: 1));
            break;
          case NotificationRecurrence.weekly:
            currentTime = currentTime.add(const Duration(days: 7));
            break;
          case NotificationRecurrence.monthly:
            currentTime = DateTime(
              currentTime.year,
              currentTime.month + 1,
              currentTime.day,
              _recurringTimeNotifier.value.hour,
              _recurringTimeNotifier.value.minute,
            );
            break;
          case NotificationRecurrence.custom:
            currentTime = currentTime.add(const Duration(days: 1));
            break;
          case NotificationRecurrence.none:
            break;
        }
      }
    }

    return times;
  }

  // 🚀 UPDATED: Handle notifications with recurring support
  Future<void> _handleNotifications(
    String taskId,
    String title,
    DateTime? selectedDate,
  ) async {
    final now = DateTime.now();

    // Cancel all existing notifications for this task
    await NativeAlarmHelper.cancelAlarmsForTask(taskId);
    await NativeAlarmHelper.cancelAlarmById(widget.task.docId.hashCode & 0x7FFFFFFF);

    if (!_remindersEnabled || _notificationTimeSlots.isEmpty) {
      return;
    }

    final baseDate = (selectedDate ?? now).toLocal();
    final totalSlots = _notificationTimeSlots.length;
    final tempTask = widget.task.copyWith(
      title: title,
      detail: _detailController.text.trim(),
      date: baseDate,
      priority: _isHighUrgencyAlert ? 'high' : widget.task.priority,
      notificationRecurrence: _notificationRecurrenceNotifier.value.name,
      notificationTimeSlots: _notificationTimeSlots,
      notificationDays: _notificationDays,
      reminderLeadMinutes: _reminderLeadMinutes,
      isHighUrgencyAlert: _isHighUrgencyAlert,
    );

    // Schedule new notifications based on type
    if (_notificationRecurrenceNotifier.value != NotificationRecurrence.none) {
      final targetDays = _recurrenceKey == 'custom' || _recurrenceKey == 'weekdays'
          ? (_notificationDays.isEmpty ? [1, 2, 3, 4, 5, 6, 7] : _notificationDays)
          : const [0];

      for (int slotIndex = 0; slotIndex < totalSlots; slotIndex++) {
        final slot = _notificationTimeSlots[slotIndex];
        final tod = Task.parseHhMm(slot) ?? const TimeOfDay(hour: 9, minute: 0);
        final formatted = NotificationFormatter.formatDailyTask(
          task: tempTask,
          slotHhMm: slot,
          slotIndex: slotIndex,
          totalSlots: totalSlots,
        );

        for (final dayCode in targetDays) {
          final dayKey = dayCode == 0 ? 'daily' : 'd$dayCode';
          final alarmId = NotificationFormatter.androidSlotId(taskId, slotIndex, dayKey);
          final iosId = NotificationFormatter.iosSlotIdentifier(taskId, slotIndex, dayKey);
          DateTime trigger = DateTime(
            baseDate.year,
            baseDate.month,
            baseDate.day,
            tod.hour,
            tod.minute,
          ).subtract(Duration(minutes: _reminderLeadMinutes));
          while (!trigger.isAfter(now) ||
              (dayCode > 0 && trigger.weekday != dayCode)) {
            trigger = trigger.add(const Duration(days: 1));
          }

          try {
            await NativeAlarmHelper.scheduleHybridAlarm(
              id: alarmId,
              title: formatted.title,
              body: '${formatted.subtitle}\n${formatted.body}',
              dateTime: trigger,
              payload: {
                'type': 'task',
                'alarmId': alarmId,
                'iosRequestId': iosId,
                'taskId': taskId,
                'title': formatted.title,
                'subtitle': formatted.subtitle,
                'body': formatted.body,
                'categoryIdentifier': formatted.categoryIdentifier,
                'recurrence': _recurrenceKey,
                'weekday': dayCode > 0 ? dayCode : null,
                'repeats': true,
              },
            );
          } catch (e) {
            debugPrint("❌ Failed to schedule recurring slot $slot: $e");
          }
        }
      }
    } else {
      for (int slotIndex = 0; slotIndex < totalSlots; slotIndex++) {
        final slot = _notificationTimeSlots[slotIndex];
        final tod = Task.parseHhMm(slot) ?? const TimeOfDay(hour: 9, minute: 0);
        final trigger = DateTime(
          baseDate.year,
          baseDate.month,
          baseDate.day,
          tod.hour,
          tod.minute,
        ).subtract(Duration(minutes: _reminderLeadMinutes));
        if (!trigger.isAfter(now)) continue;

        final formatted = NotificationFormatter.formatOneTimeTask(
          task: tempTask,
          slotHhMm: slot,
        );
        final alarmId = NotificationFormatter.androidSlotId(taskId, slotIndex, 'once');
        final iosId = NotificationFormatter.iosSlotIdentifier(taskId, slotIndex, 'once');
        try {
          await NativeAlarmHelper.scheduleHybridAlarm(
            id: alarmId,
            title: formatted.title,
            body: '${formatted.subtitle}\n${formatted.body}',
            dateTime: trigger,
            payload: {
              'type': 'task',
              'alarmId': alarmId,
              'iosRequestId': iosId,
              'taskId': taskId,
              'title': formatted.title,
              'subtitle': formatted.subtitle,
              'body': formatted.body,
              'categoryIdentifier': formatted.categoryIdentifier,
              'repeats': false,
            },
          );
        } catch (e) {
          debugPrint("❌ Failed to schedule single slot $slot: $e");
        }
      }
    }
  }

  Future<void> _saveChanges() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw Exception("User not signed in");
      if (widget.task.docId == null) throw Exception("Task ID not found");

      final now = DateTime.now();
      final newTitle = _titleController.text.trim();
      if (newTitle.isEmpty) throw Exception("Task title cannot be empty");

      final isCompleted = _isCompletedNotifier.value;
      final hasEndDate = _hasEndDateNotifier.value;
      final selectedDate = hasEndDate ? _selectedDateNotifier.value : null;

      // ✅ FIXED: Prepare Firestore update with safe defaults
      final updateData = <String, dynamic>{
        'title': newTitle,
        'detail': _detailController.text.trim(),
        'isCompleted': isCompleted,
        'completedAt': isCompleted ? Timestamp.fromDate(now.toUtc()) : null,
        'notificationTimes':
            _notificationTimesNotifier.value
                .map((dt) => Timestamp.fromDate(dt.toUtc()))
                .toList(),
        // Add recurrence information - always include these fields
        'notificationRecurrence': _notificationRecurrenceNotifier.value.name,
        'notificationRecurrenceTime': {
          'hour': _recurringTimeNotifier.value.hour,
          'minute': _recurringTimeNotifier.value.minute,
        },
        'selectedDays': _selectedDaysNotifier.value,
      };

      // ✅ Only add date if it exists
      if (selectedDate != null) {
        updateData['date'] = Timestamp.fromDate(selectedDate.toUtc());
      } else {
        updateData['date'] = null;
      }

      // Add edit history if there's a note
      final editNote = _editNoteController.text.trim();
      if (editNote.isNotEmpty) {
        updateData['editHistory'] = FieldValue.arrayUnion([
          {'timestamp': Timestamp.now(), 'note': editNote},
        ]);
      }

      // Task Type Info
      if (widget.task.taskType == "DailyTask") {
        updateData['taskType'] = 'DailyTask';
      } else if (widget.task.taskType == "WeeklyTask") {
        updateData['taskType'] = 'WeeklyTask';
      } else if (widget.task.taskType == "MonthlyTask") {
        updateData['taskType'] = 'MonthlyTask';
        updateData['dayOfMonth'] = (widget.task as MonthlyTask).dayOfMonth;
      } else {
        updateData['taskType'] = 'oneTime';
      }

      // Completion Stamps
      final currentStamps = widget.task.completionStamps;
      final nowStamp = Timestamp.fromDate(now.toUtc());

      if (widget.task.taskType == 'oneTime') {
        updateData['completionStamps'] = isCompleted ? [nowStamp] : [];
      } else {
        final stampsInPeriod =
            currentStamps.where((ts) {
              final dt = ts.toLocal();
              if (widget.task.taskType == 'DailyTask') {
                return _isSameDay(dt, now);
              }
              if (widget.task.taskType == 'WeeklyTask') {
                return _isSameWeek(dt, now);
              }
              if (widget.task.taskType == 'MonthlyTask') {
                return _isSameMonth(dt, now);
              }
              return false;
            }).toList();

        if (isCompleted && stampsInPeriod.isEmpty) {
          updateData['completionStamps'] = FieldValue.arrayUnion([nowStamp]);
        } else if (!isCompleted && stampsInPeriod.isNotEmpty) {
          updateData['completionStamps'] = FieldValue.arrayRemove(
            stampsInPeriod,
          );
        }
      }

      // 🚀 FIRST: Optimistically update TaskProvider in memory (<1ms)
      final taskId = widget.task.docId!;
      final optimisticTask = widget.task.copyWith(
        title: newTitle,
        detail: _detailController.text.trim(),
        date: selectedDate,
        isCompleted: isCompleted,
        completedAt: isCompleted ? now : null,
        notificationTimes: _notificationTimesNotifier.value,
        notificationRecurrence: _notificationRecurrenceNotifier.value.name,
        notificationRecurrenceTime: {
          'hour': _recurringTimeNotifier.value.hour,
          'minute': _recurringTimeNotifier.value.minute,
        },
        selectedDays: _selectedDaysNotifier.value,
        notificationTimeSlots: _remindersEnabled ? _notificationTimeSlots : const [],
        notificationDays: _notificationDays,
        reminderLeadMinutes: _reminderLeadMinutes,
        isHighUrgencyAlert: _isHighUrgencyAlert,
      );
      updateData['notificationTimeSlots'] =
          _remindersEnabled ? _notificationTimeSlots : [];
      updateData['notificationDays'] = _notificationDays;
      updateData['reminderLeadMinutes'] = _reminderLeadMinutes;
      updateData['isHighUrgencyAlert'] = _isHighUrgencyAlert;

      // Write-once guard: if no task fields changed and no edit note was added, skip Firestore write & sync
      if (TaskProvider.areTaskFieldsEqual(widget.task, optimisticTask) &&
          editNote.isEmpty) {
        if (mounted) Navigator.pop(context, true);
        return;
      }

      try {
        final tp = context.read<TaskProvider>();
        tp.replaceTaskOptimistically(optimisticTask);
        try {
          final sp = context.read<SyncProvider>();
          sp.queueDirtyTasksSync(
            allTasks: tp.displayTasks,
            dirtyTaskIds: tp.dirtyTaskIds,
          );
        } catch (_) {}
      } catch (_) {}

      // 🚀 SECOND: Show immediate success message and navigate back without blocking
      _showSnackBar("✅ Task updated successfully!");
      if (mounted) Navigator.pop(context, true);

      // 🚀 THIRD: Persist to Firestore & reschedule notifications in the background
      unawaited(() async {
        try {
          await FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .collection('tasks')
              .doc(taskId)
              .update(updateData);
          debugPrint("✅ Task '$newTitle' successfully updated in Firestore");
        } catch (e) {
          debugPrint("❌ Background Firestore task update error: $e");
        }
        try {
          await _handleNotifications(taskId, newTitle, selectedDate);
        } catch (e) {
          debugPrint("❌ Background task notification update error: $e");
        }
      }());
    } catch (e, stack) {
      debugPrint("❌ Error updating task: $e\n$stack");
      _showSnackBar("❌ Failed to update task: ${e.toString()}");
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: message.contains("❌") ? Colors.red : Colors.green,
          duration: const Duration(seconds: 3),
        ),
      );
  }

  String _getTaskTypeLabel() {
    final taskType = widget.task.taskType;
    switch (taskType) {
      case 'oneTime':
        return 'One-Time Task';
      case 'DailyTask':
        return 'Daily Task';
      case 'WeeklyTask':
        return 'Weekly Task';
      case 'MonthlyTask':
        return 'Monthly Task';
      default:
        return 'Task';
    }
  }

  IconData _getTaskTypeIcon() {
    final taskType = widget.task.taskType;
    switch (taskType) {
      case 'oneTime':
        return Icons.push_pin;
      case 'DailyTask':
        return Icons.loop;
      case 'WeeklyTask':
        return Icons.calendar_today;
      case 'MonthlyTask':
        return Icons.date_range;
      default:
        return Icons.task;
    }
  }

  Color _getTaskTypeColor() {
    final taskType = widget.task.taskType;
    switch (taskType) {
      case 'oneTime':
        return Colors.blue;
      case 'DailyTask':
        return Colors.green;
      case 'WeeklyTask':
        return Colors.orange;
      case 'MonthlyTask':
        return Colors.purple;
      default:
        return Colors.grey;
    }
  }

  // ✅ NEW: Build recurring notification section
  Widget _buildRecurringNotificationSection() {
    return TaskNotificationCard(
      enabled: _remindersEnabled,
      timeSlots: _notificationTimeSlots,
      recurrence: _recurrenceKey,
      customDays: _notificationDays,
      leadMinutes: _reminderLeadMinutes,
      isHighUrgency: _isHighUrgencyAlert,
      previewTitle: _titleController.text,
      previewCategoryTag: widget.task.categoryTag,
      previewEstimatedMinutes: widget.task.estimatedMinutes,
      previewNotes: _detailController.text,
      onToggleEnabled: (val) {
        setState(() {
          _remindersEnabled = val;
          if (!val) {
            _notificationRecurrenceNotifier.value = NotificationRecurrence.none;
          }
        });
      },
      onTimeSlotsChanged: (slots) {
        setState(() {
          _notificationTimeSlots = slots;
          if (slots.isNotEmpty) {
            final first = Task.parseHhMm(slots.first);
            if (first != null) _recurringTimeNotifier.value = first;
          }
          final base = (_selectedDateNotifier.value ?? DateTime.now()).toLocal();
          _notificationTimesNotifier.value = slots.map((s) {
            final tod = Task.parseHhMm(s) ?? const TimeOfDay(hour: 9, minute: 0);
            return DateTime(base.year, base.month, base.day, tod.hour, tod.minute);
          }).toList();
        });
      },
      onRecurrenceChanged: (recKey) {
        setState(() {
          _recurrenceKey = recKey;
          if (recKey == 'daily') {
            _notificationRecurrenceNotifier.value = NotificationRecurrence.daily;
            _showCustomDaysNotifier.value = false;
          } else if (recKey == 'weekdays') {
            _notificationRecurrenceNotifier.value = NotificationRecurrence.custom;
            _notificationDays = [1, 2, 3, 4, 5];
            final map = Map<String, bool>.from(_selectedDaysNotifier.value);
            for (int d = 1; d <= 7; d++) {
              map['$d'] = d <= 5;
            }
            _selectedDaysNotifier.value = map;
            _showCustomDaysNotifier.value = false;
          } else if (recKey == 'custom') {
            _notificationRecurrenceNotifier.value = NotificationRecurrence.custom;
            _showCustomDaysNotifier.value = true;
          } else {
            _notificationRecurrenceNotifier.value = NotificationRecurrence.none;
            _showCustomDaysNotifier.value = false;
          }
        });
      },
      onCustomDaysChanged: (days) {
        setState(() {
          _notificationDays = days;
          final map = Map<String, bool>.from(_selectedDaysNotifier.value);
          for (int d = 1; d <= 7; d++) {
            map['$d'] = days.contains(d);
          }
          _selectedDaysNotifier.value = map;
        });
      },
      onLeadMinutesChanged: (mins) {
        setState(() => _reminderLeadMinutes = mins);
      },
      onHighUrgencyChanged: (urgent) {
        setState(() => _isHighUrgencyAlert = urgent);
      },
    );
  }

  // ✅ NEW: Build custom days selector
  // ignore: unused_element
  Widget _buildCustomDaysSelector() {
    final days = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey[300]!),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "Select days:",
            style: TextStyle(fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<Map<String, bool>>(
            valueListenable: _selectedDaysNotifier,
            builder: (_, selectedDays, _) {
              return Wrap(
                spacing: 8,
                children: List.generate(7, (index) {
                  final dayKey = (index + 1).toString();
                  final isSelected = selectedDays[dayKey] ?? false;

                  return FilterChip(
                    label: Text(days[index]),
                    selected: isSelected,
                    onSelected: (selected) {
                      final newMap = Map<String, bool>.from(selectedDays);
                      newMap[dayKey] = selected;
                      _selectedDaysNotifier.value = newMap;
                    },
                    labelStyle: TextStyle(
                      color: isSelected ? Colors.white : Colors.black,
                    ),
                    selectedColor: Theme.of(context).primaryColor,
                    checkmarkColor: Colors.white,
                  );
                }),
              );
            },
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<Map<String, bool>>(
            valueListenable: _selectedDaysNotifier,
            builder: (_, selectedDays, _) {
              final selectedDayNames = _getSelectedDayNames();
              return Text(
                selectedDayNames.isEmpty
                    ? "No days selected"
                    : "Selected: ${selectedDayNames.join(', ')}",
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.grey[600],
                  fontStyle: FontStyle.italic,
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          "Edit Task",
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        elevation: 0,
      ),
      body: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Task Type Info
              Card(
                elevation: 2,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: _getTaskTypeColor().withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          _getTaskTypeIcon(),
                          color: _getTaskTypeColor(),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _getTaskTypeLabel(),
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: _getTaskTypeColor(),
                              ),
                            ),
                            Text(
                              "Created ${DateFormat('MMM d, yyyy').format(widget.task.createdAt)}",
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 20),

              // Task Details
              Card(
                elevation: 2,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "Task Details",
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.grey,
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _titleController,
                        decoration: InputDecoration(
                          labelText: "Title *",
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          prefixIcon: const Icon(Icons.title),
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _detailController,
                        decoration: InputDecoration(
                          labelText: "Description",
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          prefixIcon: const Icon(Icons.description),
                        ),
                        maxLines: 3,
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 20),

              // ✅ End Date Toggle for recurring tasks
              if (_supportsNoEndDate) ...[
                Card(
                  elevation: 2,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          "End Date",
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            ValueListenableBuilder<bool>(
                              valueListenable: _hasEndDateNotifier,
                              builder:
                                  (_, hasEndDate, _) => Icon(
                                    hasEndDate
                                        ? Icons.event_available
                                        : Icons.event_busy,
                                    color:
                                        hasEndDate ? Colors.green : Colors.grey,
                                    size: 28,
                                  ),
                            ),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Text(
                                "Set an end date",
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            ValueListenableBuilder<bool>(
                              valueListenable: _hasEndDateNotifier,
                              builder:
                                  (_, value, _) => Switch(
                                    value: value,
                                    onChanged: (val) {
                                      _hasEndDateNotifier.value = val;
                                      if (!val) {
                                        _selectedDateNotifier.value = null;
                                      } else {
                                        _selectedDateNotifier.value ??=
                                            DateTime.now();
                                      }
                                    },
                                    activeThumbColor: Colors.green,
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ValueListenableBuilder<bool>(
                          valueListenable: _hasEndDateNotifier,
                          builder: (_, hasEndDate, _) {
                            return Text(
                              hasEndDate
                                  ? "This task will end on the selected date"
                                  : "This task will continue indefinitely",
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey[600],
                                fontStyle: FontStyle.italic,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
              ],

              // Date & Time Selection (only show if hasEndDate is true)
              ValueListenableBuilder<bool>(
                valueListenable: _hasEndDateNotifier,
                builder: (context, hasEndDate, _) {
                  if (!hasEndDate) return const SizedBox.shrink();

                  return Card(
                    elevation: 2,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            "End Date & Time",
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Colors.grey,
                            ),
                          ),
                          const SizedBox(height: 16),
                          ValueListenableBuilder<DateTime?>(
                            valueListenable: _selectedDateNotifier,
                            builder: (context, date, _) {
                              return Row(
                                children: [
                                  Expanded(
                                    child: _buildInfoChip(
                                      Icons.calendar_today,
                                      date != null
                                          ? DateFormat(
                                            'EEE, MMM d, yyyy',
                                          ).format(date)
                                          : "Not set",
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: _buildInfoChip(
                                      Icons.access_time,
                                      date != null
                                          ? DateFormat('h:mm a').format(date)
                                          : "Not set",
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: _pickDateTime,
                              icon: const Icon(Icons.edit_calendar),
                              label: const Text("Set End Date & Time"),
                              style: ElevatedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),

              const SizedBox(height: 20),

              // ✅ NEW: Recurring Notifications Section
              _buildRecurringNotificationSection(),

              const SizedBox(height: 20),

              // Completion Status
              Card(
                elevation: 2,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      ValueListenableBuilder<bool>(
                        valueListenable: _isCompletedNotifier,
                        builder: (_, isCompleted, _) {
                          return Icon(
                            isCompleted
                                ? Icons.check_circle
                                : Icons.radio_button_unchecked,
                            color: isCompleted ? Colors.green : Colors.grey,
                            size: 28,
                          );
                        },
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          "Mark as completed",
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      ValueListenableBuilder<bool>(
                        valueListenable: _isCompletedNotifier,
                        builder:
                            (_, value, _) => Switch(
                              value: value,
                              onChanged:
                                  (val) => _isCompletedNotifier.value = val,
                              activeThumbColor: Colors.green,
                            ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 20),

              // Edit Note
              Card(
                elevation: 2,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "Edit Note (Optional)",
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.grey,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        "Why did you update this task?",
                        style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _editNoteController,
                        decoration: InputDecoration(
                          hintText: "Add a note about this edit...",
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          prefixIcon: const Icon(Icons.note),
                        ),
                        maxLines: 2,
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 20),

              // ✅ NEW: Delete Recurring Notifications Button
              ValueListenableBuilder<NotificationRecurrence>(
                valueListenable: _notificationRecurrenceNotifier,
                builder: (_, recurrence, _) {
                  if (recurrence == NotificationRecurrence.none) {
                    return const SizedBox.shrink();
                  }

                  return Card(
                    elevation: 2,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            "Manage Recurring Notifications",
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Colors.grey,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            "You have ${_getRecurrenceDescription()} notifications set up.",
                            style: const TextStyle(
                              fontSize: 14,
                              color: Colors.grey,
                            ),
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: () {
                                // Clear all recurring settings
                                _notificationRecurrenceNotifier.value =
                                    NotificationRecurrence.none;
                                _showCustomDaysNotifier.value = false;
                                _selectedDaysNotifier.value = {
                                  '1': false,
                                  '2': false,
                                  '3': false,
                                  '4': false,
                                  '5': false,
                                  '6': false,
                                  '7': false,
                                };
                                _showSnackBar(
                                  "✅ Recurring notifications removed",
                                );
                              },
                              icon: const Icon(Icons.delete_outline),
                              label: const Text(
                                "Remove Recurring Notifications",
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.red,
                                foregroundColor: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),

              const SizedBox(height: 30),

              // Save Button
              _isSaving
                  ? const Center(child: CircularProgressIndicator())
                  : SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.save, size: 24),
                      label: const Text(
                        "Save Changes",
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      onPressed: _saveChanges,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _getTaskTypeColor(),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),

              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
      bottomNavigationBar: const AdBannerWidget(),
    );
  }

  Widget _buildInfoChip(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey[300]!),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17, color: Colors.grey[600]),
          const SizedBox(width: 6),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                text,
                maxLines: 1,
                style: TextStyle(color: Colors.grey[800], fontWeight: FontWeight.w500),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
