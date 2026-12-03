import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

class TaskEdit {
  final DateTime timestamp;
  final String? note;

  TaskEdit({required this.timestamp, this.note});

  factory TaskEdit.fromMap(Map<String, dynamic> map) {
    DateTime ts;
    if (map['timestamp'] is Timestamp) {
      ts = (map['timestamp'] as Timestamp).toDate();
    } else {
      ts = DateTime.tryParse(map['timestamp']) ?? DateTime.now();
    }

    return TaskEdit(timestamp: ts, note: map['note']);
  }

  Map<String, dynamic> toMap() {
    return {
      'timestamp': Timestamp.fromDate(timestamp),
      if (note != null) 'note': note,
    };
  }
}

class TaskSubtask {
  final String id;
  final String title;
  final bool isCompleted;

  const TaskSubtask({
    required this.id,
    required this.title,
    this.isCompleted = false,
  });

  TaskSubtask copyWith({String? id, String? title, bool? isCompleted}) {
    return TaskSubtask(
      id: id ?? this.id,
      title: title ?? this.title,
      isCompleted: isCompleted ?? this.isCompleted,
    );
  }

  factory TaskSubtask.fromMap(Map<String, dynamic> map) {
    return TaskSubtask(
      id: (map['id'] as String?) ??
          'sub_${DateTime.now().microsecondsSinceEpoch}',
      title: (map['title'] as String?) ?? '',
      isCompleted: map['isCompleted'] == true,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'isCompleted': isCompleted,
      };
}

class Task {
  String? docId;
  String title;
  String detail;
  DateTime? date;
  bool isCompleted;
  DateTime createdAt;
  DateTime? completedAt;
  List<TaskEdit> editHistory;
  String taskType;
  List<DateTime> notificationTimes;
  List<DateTime> completionStamps;

  // New fields for recurring notifications
  String? notificationRecurrence;
  Map<String, int>? notificationRecurrenceTime; // {'hour': 21, 'minute': 0}
  Map<String, bool>? selectedDays; // For custom days selection

  // Habit-stacking linked medication
  String? linkedMedicationId;
  String? linkedMedicationName;

  // Phase 3 Task System extensions (null-safe & backward-compatible)
  int? estimatedMinutes;
  int? scheduledTimeMinutes;
  int rolloverCount;
  bool isSequential;
  int? weeklyTargetCount;
  String? streakFreezeUsedWeekIso;
  String? priority; // 'high', 'medium', 'low'
  String? categoryTag; // e.g. 'work', 'personal', 'study'
  List<TaskSubtask> subtasks;
  String? blockedByTaskId;
  int sortOrder;

  // Multi-notification & rich alert extensions (backward-compatible)
  List<String> notificationTimeSlots; // sorted unique "HH:mm" 24h strings
  List<int> notificationDays; // 1 = Mon .. 7 = Sun
  int reminderLeadMinutes; // 0, 10, 15, 30, 60
  bool isHighUrgencyAlert;

  Task({
    this.docId,
    required this.title,
    required this.detail,
    required this.date,
    required this.isCompleted,
    DateTime? createdAt,
    this.completedAt,
    List<TaskEdit>? editHistory,
    this.taskType = 'oneTime',
    List<DateTime>? notificationTimes,
    List<DateTime>? completionStamps,

    // New fields
    this.notificationRecurrence,
    this.notificationRecurrenceTime,
    this.selectedDays,
    this.linkedMedicationId,
    this.linkedMedicationName,
    this.estimatedMinutes,
    this.scheduledTimeMinutes,
    this.rolloverCount = 0,
    this.isSequential = false,
    this.weeklyTargetCount,
    this.streakFreezeUsedWeekIso,
    this.priority,
    this.categoryTag,
    List<TaskSubtask>? subtasks,
    this.blockedByTaskId,
    this.sortOrder = 0,
    List<String>? notificationTimeSlots,
    List<int>? notificationDays,
    this.reminderLeadMinutes = 0,
    this.isHighUrgencyAlert = false,
  }) : createdAt = createdAt ?? DateTime.now(),
       editHistory = editHistory ?? [],
       notificationTimes = notificationTimes ?? [],
       completionStamps = completionStamps ?? [],
       subtasks = subtasks ?? [],
       notificationTimeSlots = _hydrateNotificationTimeSlots(
         explicitSlots: notificationTimeSlots,
         notificationTimes: notificationTimes,
         recurrenceTime: notificationRecurrenceTime,
         scheduledTimeMinutes: scheduledTimeMinutes,
       ),
       notificationDays = _hydrateNotificationDays(
         explicitDays: notificationDays,
         selectedDays: selectedDays,
       ) {
    _syncLegacyFieldsFromSlots();
  }

  static String formatHhMm(int hour, int minute) {
    final h = hour.clamp(0, 23).toString().padLeft(2, '0');
    final m = minute.clamp(0, 59).toString().padLeft(2, '0');
    return '$h:$m';
  }

  static TimeOfDay? parseHhMm(String hhMm) {
    final parts = hhMm.trim().split(':');
    if (parts.length != 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return TimeOfDay(hour: h, minute: m);
  }

  static List<String> _normalizeSlots(Iterable<String> raw) {
    final unique = <String>{};
    for (final s in raw) {
      final parsed = parseHhMm(s);
      if (parsed != null) {
        unique.add(formatHhMm(parsed.hour, parsed.minute));
      }
    }
    final list = unique.toList()..sort();
    return list;
  }

  static List<String> _hydrateNotificationTimeSlots({
    List<String>? explicitSlots,
    List<DateTime>? notificationTimes,
    Map<String, int>? recurrenceTime,
    int? scheduledTimeMinutes,
  }) {
    if (explicitSlots != null && explicitSlots.isNotEmpty) {
      return _normalizeSlots(explicitSlots);
    }
    final derived = <String>[];
    if (notificationTimes != null && notificationTimes.isNotEmpty) {
      for (final dt in notificationTimes) {
        final local = dt.toLocal();
        derived.add(formatHhMm(local.hour, local.minute));
      }
    } else if (recurrenceTime != null &&
        recurrenceTime.containsKey('hour') &&
        recurrenceTime.containsKey('minute')) {
      derived.add(
        formatHhMm(recurrenceTime['hour'] ?? 9, recurrenceTime['minute'] ?? 0),
      );
    } else if (scheduledTimeMinutes != null && scheduledTimeMinutes >= 0) {
      derived.add(
        formatHhMm(scheduledTimeMinutes ~/ 60, scheduledTimeMinutes % 60),
      );
    }
    return _normalizeSlots(derived);
  }

  static List<int> _hydrateNotificationDays({
    List<int>? explicitDays,
    Map<String, bool>? selectedDays,
  }) {
    if (explicitDays != null && explicitDays.isNotEmpty) {
      final clean = explicitDays.where((d) => d >= 1 && d <= 7).toSet().toList()
        ..sort();
      return clean;
    }
    if (selectedDays == null || selectedDays.isEmpty) return [];
    const nameToDay = {
      'mon': 1,
      'monday': 1,
      'tue': 2,
      'tuesday': 2,
      'wed': 3,
      'wednesday': 3,
      'thu': 4,
      'thursday': 4,
      'fri': 5,
      'friday': 5,
      'sat': 6,
      'saturday': 6,
      'sun': 7,
      'sunday': 7,
    };
    final out = <int>{};
    selectedDays.forEach((key, active) {
      if (!active) return;
      final asInt = int.tryParse(key.trim());
      if (asInt != null && asInt >= 1 && asInt <= 7) {
        out.add(asInt);
      } else {
        final mapped = nameToDay[key.trim().toLowerCase()];
        if (mapped != null) out.add(mapped);
      }
    });
    return out.toList()..sort();
  }

  void _syncLegacyFieldsFromSlots() {
    notificationTimeSlots = _normalizeSlots(notificationTimeSlots);
    if (notificationTimeSlots.isNotEmpty) {
      final first = parseHhMm(notificationTimeSlots.first);
      if (first != null) {
        notificationRecurrenceTime ??= {
          'hour': first.hour,
          'minute': first.minute,
        };
        scheduledTimeMinutes ??= first.hour * 60 + first.minute;
      }
      if (notificationTimes.isEmpty) {
        final base = (date ?? DateTime.now()).toLocal();
        notificationTimes = notificationTimeSlots.map((slot) {
          final tod = parseHhMm(slot) ?? const TimeOfDay(hour: 9, minute: 0);
          return DateTime(base.year, base.month, base.day, tod.hour, tod.minute);
        }).toList();
      }
    }
  }

  List<String> get sortedNotificationTimeSlots =>
      _normalizeSlots(notificationTimeSlots);

  void addNotificationTime(String hhMm) {
    final parsed = parseHhMm(hhMm);
    if (parsed == null) return;
    final normalized = formatHhMm(parsed.hour, parsed.minute);
    notificationTimeSlots = _normalizeSlots([...notificationTimeSlots, normalized]);
    final base = (date ?? DateTime.now()).toLocal();
    notificationTimes = notificationTimeSlots.map((slot) {
      final tod = parseHhMm(slot)!;
      return DateTime(base.year, base.month, base.day, tod.hour, tod.minute);
    }).toList();
    final first = parseHhMm(notificationTimeSlots.first)!;
    notificationRecurrenceTime = {'hour': first.hour, 'minute': first.minute};
    scheduledTimeMinutes ??= first.hour * 60 + first.minute;
  }

  void removeNotificationTime(String hhMm) {
    final parsed = parseHhMm(hhMm);
    final normalized =
        parsed != null ? formatHhMm(parsed.hour, parsed.minute) : hhMm.trim();
    notificationTimeSlots =
        notificationTimeSlots.where((s) => s != normalized).toList();
    final base = (date ?? DateTime.now()).toLocal();
    notificationTimes = notificationTimeSlots.map((slot) {
      final tod = parseHhMm(slot)!;
      return DateTime(base.year, base.month, base.day, tod.hour, tod.minute);
    }).toList();
    if (notificationTimeSlots.isNotEmpty) {
      final first = parseHhMm(notificationTimeSlots.first)!;
      notificationRecurrenceTime = {'hour': first.hour, 'minute': first.minute};
    } else {
      notificationRecurrenceTime = null;
    }
  }

  String formattedNotificationSummary(BuildContext context) {
    final slots = sortedNotificationTimeSlots;
    if (slots.isEmpty) return 'Off';
    final localizations = MaterialLocalizations.of(context);
    final formattedTimes = slots.map((slot) {
      final tod = parseHhMm(slot);
      if (tod == null) return slot;
      return localizations.formatTimeOfDay(tod);
    }).join(', ');
    final rec = safeNotificationRecurrence;
    final prefix = rec == 'daily'
        ? 'Daily'
        : rec == 'weekdays'
            ? 'Weekdays'
            : rec == 'custom'
                ? 'Custom days'
                : 'Once';
    final leadSuffix =
        reminderLeadMinutes > 0 ? ' (${reminderLeadMinutes}m early)' : '';
    return '$prefix at $formattedTimes$leadSuffix';
  }

  /// Returns an ISO week identifier (e.g., `2026-W49`) for streak-freeze & weekly habit tracking.
  static String isoWeekKey(DateTime date) {
    final local = DateTime(date.year, date.month, date.day);
    final thursday = local.add(Duration(days: DateTime.thursday - local.weekday));
    final firstJan = DateTime(thursday.year, 1, 1);
    final weekNumber = ((thursday.difference(firstJan).inDays) / 7).floor() + 1;
    return '${thursday.year}-W${weekNumber.toString().padLeft(2, '0')}';
  }

  /// Counts distinct days completed during the ISO week of [reference].
  int weeklyCompletionsCount([DateTime? reference]) {
    final ref = reference ?? DateTime.now();
    final targetWeek = isoWeekKey(ref);
    final Set<String> days = {};
    for (final stamp in completionStamps) {
      final local = stamp.toLocal();
      if (isoWeekKey(local) == targetWeek) {
        days.add('${local.year}-${local.month}-${local.day}');
      }
    }
    if (isCompleted && completedAt != null) {
      final local = completedAt!.toLocal();
      if (isoWeekKey(local) == targetWeek) {
        days.add('${local.year}-${local.month}-${local.day}');
      }
    }
    return days.length;
  }

  bool get isWeeklyTargetHabit =>
      weeklyTargetCount != null && weeklyTargetCount! > 0;

  // ✅ ADDED: Safe getter for notificationRecurrence with default
  String get safeNotificationRecurrence {
    return notificationRecurrence ?? 'none';
  }

  // ✅ ADDED: Safe getter for notificationRecurrenceTime with default
  Map<String, int> get safeNotificationRecurrenceTime {
    if (notificationRecurrenceTime != null) {
      return notificationRecurrenceTime!;
    }
    // Default to 9 PM
    return {'hour': 21, 'minute': 0};
  }

  // ✅ ADDED: Safe getter for selectedDays with default
  Map<String, bool> get safeSelectedDays {
    if (selectedDays != null) {
      return selectedDays!;
    }
    // Return empty map
    return {};
  }

  // ✅ ADDED: Safe getter for notificationRecurrenceTime as TimeOfDay
  TimeOfDay get safeRecurrenceTimeAsTimeOfDay {
    final timeMap = safeNotificationRecurrenceTime;
    return TimeOfDay(
      hour: timeMap['hour'] ?? 21,
      minute: timeMap['minute'] ?? 0,
    );
  }

  factory Task.fromMap(Map<String, dynamic> map, {String? docId}) {
    return parseTaskFromMap(map, docId: docId);
  }

  Map<String, dynamic> toMap() {
    final data = {
      'id': docId,
      'title': title,
      'detail': detail,
      'isCompleted': isCompleted,
      'createdAt': Timestamp.fromDate(createdAt),
      'editHistory': editHistory.map((e) => e.toMap()).toList(),
      'taskType': taskType,
      'notificationTimes':
          notificationTimes.map((dt) => Timestamp.fromDate(dt)).toList(),
      'completionStamps':
          completionStamps.map((dt) => Timestamp.fromDate(dt)).toList(),

      // ✅ FIXED: Use safe getters to ensure data is never null
      'notificationRecurrence': safeNotificationRecurrence,
      'notificationRecurrenceTime': safeNotificationRecurrenceTime,
      'selectedDays': safeSelectedDays,
    };

    if (date != null) {
      data['date'] = Timestamp.fromDate(date!);
    }

    if (completedAt != null) {
      data['completedAt'] = Timestamp.fromDate(completedAt!);
    }

    if (linkedMedicationId != null) {
      data['linkedMedicationId'] = linkedMedicationId;
    }
    if (linkedMedicationName != null) {
      data['linkedMedicationName'] = linkedMedicationName;
    }
    if (estimatedMinutes != null) {
      data['estimatedMinutes'] = estimatedMinutes;
    }
    if (scheduledTimeMinutes != null) {
      data['scheduledTimeMinutes'] = scheduledTimeMinutes;
    }
    if (rolloverCount > 0) {
      data['rolloverCount'] = rolloverCount;
    }
    if (isSequential) {
      data['isSequential'] = isSequential;
    }
    if (weeklyTargetCount != null) {
      data['weeklyTargetCount'] = weeklyTargetCount;
    }
    if (streakFreezeUsedWeekIso != null) {
      data['streakFreezeUsedWeekIso'] = streakFreezeUsedWeekIso;
    }
    if (priority != null) {
      data['priority'] = priority;
    }
    if (categoryTag != null) {
      data['categoryTag'] = categoryTag;
    }
    if (subtasks.isNotEmpty) {
      data['subtasks'] = subtasks.map((s) => s.toMap()).toList();
    }
    if (blockedByTaskId != null && blockedByTaskId!.isNotEmpty) {
      data['blockedByTaskId'] = blockedByTaskId;
    }
    if (sortOrder != 0) {
      data['sortOrder'] = sortOrder;
    }
    if (notificationTimeSlots.isNotEmpty) {
      data['notificationTimeSlots'] = sortedNotificationTimeSlots;
    }
    if (notificationDays.isNotEmpty) {
      data['notificationDays'] = notificationDays;
    }
    if (reminderLeadMinutes > 0) {
      data['reminderLeadMinutes'] = reminderLeadMinutes;
    }
    if (isHighUrgencyAlert) {
      data['isHighUrgencyAlert'] = isHighUrgencyAlert;
    }

    return data;
  }

  String get type => 'Task';

  Task copyWith({
    String? docId,
    String? title,
    String? detail,
    DateTime? date,
    bool? isCompleted,
    DateTime? createdAt,
    DateTime? completedAt,
    List<TaskEdit>? editHistory,
    String? taskType,
    List<DateTime>? notificationTimes,
    List<DateTime>? completionStamps,

    // New fields
    String? notificationRecurrence,
    Map<String, int>? notificationRecurrenceTime,
    Map<String, bool>? selectedDays,
    String? linkedMedicationId,
    String? linkedMedicationName,
    int? estimatedMinutes,
    int? scheduledTimeMinutes,
    int? rolloverCount,
    bool? isSequential,
    int? weeklyTargetCount,
    String? streakFreezeUsedWeekIso,
    String? priority,
    String? categoryTag,
    List<TaskSubtask>? subtasks,
    String? blockedByTaskId,
    bool clearBlockedByTaskId = false,
    int? sortOrder,
    List<String>? notificationTimeSlots,
    List<int>? notificationDays,
    int? reminderLeadMinutes,
    bool? isHighUrgencyAlert,
  }) {
    return Task(
      docId: docId ?? this.docId,
      title: title ?? this.title,
      detail: detail ?? this.detail,
      date: date ?? this.date,
      isCompleted: isCompleted ?? this.isCompleted,
      createdAt: createdAt ?? this.createdAt,
      completedAt: completedAt ?? this.completedAt,
      editHistory: editHistory ?? this.editHistory,
      taskType: taskType ?? this.taskType,
      notificationTimes: notificationTimes ?? this.notificationTimes,
      completionStamps: completionStamps ?? this.completionStamps,

      // ✅ FIXED: Use null-coalescing with safe getters
      notificationRecurrence:
          notificationRecurrence ?? this.notificationRecurrence,
      notificationRecurrenceTime:
          notificationRecurrenceTime ?? this.notificationRecurrenceTime,
      selectedDays: selectedDays ?? this.selectedDays,
      linkedMedicationId: linkedMedicationId ?? this.linkedMedicationId,
      linkedMedicationName: linkedMedicationName ?? this.linkedMedicationName,
      estimatedMinutes: estimatedMinutes ?? this.estimatedMinutes,
      scheduledTimeMinutes: scheduledTimeMinutes ?? this.scheduledTimeMinutes,
      rolloverCount: rolloverCount ?? this.rolloverCount,
      isSequential: isSequential ?? this.isSequential,
      weeklyTargetCount: weeklyTargetCount ?? this.weeklyTargetCount,
      streakFreezeUsedWeekIso:
          streakFreezeUsedWeekIso ?? this.streakFreezeUsedWeekIso,
      priority: priority ?? this.priority,
      categoryTag: categoryTag ?? this.categoryTag,
      subtasks: subtasks ?? this.subtasks,
      blockedByTaskId: clearBlockedByTaskId
          ? null
          : (blockedByTaskId ?? this.blockedByTaskId),
      sortOrder: sortOrder ?? this.sortOrder,
      notificationTimeSlots: notificationTimeSlots ?? this.notificationTimeSlots,
      notificationDays: notificationDays ?? this.notificationDays,
      reminderLeadMinutes: reminderLeadMinutes ?? this.reminderLeadMinutes,
      isHighUrgencyAlert: isHighUrgencyAlert ?? this.isHighUrgencyAlert,
    );
  }
}

class DailyTask extends Task {
  final bool morning;

  DailyTask({
    required super.docId,
    required super.title,
    required super.detail,
    super.date,
    required super.isCompleted,
    required DateTime super.createdAt,
    super.completedAt,
    this.morning = true,
    super.completionStamps,
    required List<DateTime> super.notificationTimes,

    // New fields
    String? notificationRecurrence,
    super.notificationRecurrenceTime,
    super.selectedDays,
  }) : super(
         taskType: 'DailyTask',

         // ✅ FIXED: Use null-coalescing
         notificationRecurrence: notificationRecurrence ?? 'none',
       );

  @override
  Map<String, dynamic> toMap() => {
    ...super.toMap(),
    'type': 'DailyTask',
    'taskType': 'DailyTask',
    'morning': morning,
  };

  factory DailyTask.fromMap(Map<String, dynamic> map, {String? docId}) {
    DateTime parseTime(dynamic val) {
      if (val is Timestamp) return val.toDate();
      if (val is String) return DateTime.tryParse(val) ?? DateTime.now();
      return DateTime.now();
    }

    List<DateTime> parseStamps(dynamic list) {
      if (list == null) return [];
      return (list as List).map((e) => parseTime(e)).toList();
    }

    List<DateTime> parseNotificationTimes(dynamic list) {
      if (list == null || list is! List) return [];
      return list
          .map((e) {
            if (e is Timestamp) return e.toDate();
            if (e is String) return DateTime.tryParse(e);
            return null;
          })
          .whereType<DateTime>()
          .toList();
    }

    DateTime? parseTimeNullable(dynamic val) {
      if (val == null) return null;
      if (val is Timestamp) return val.toDate();
      if (val is String) return DateTime.tryParse(val);
      return null;
    }

    // Parse notification recurrence time
    Map<String, int>? parseRecurrenceTime(dynamic val) {
      if (val == null) return null;
      if (val is Map<String, dynamic>) {
        return {
          'hour': (val['hour'] ?? 21) as int,
          'minute': (val['minute'] ?? 0) as int,
        };
      }
      return null;
    }

    // Parse selected days
    Map<String, bool>? parseSelectedDays(dynamic val) {
      if (val == null) return null;
      if (val is Map<String, dynamic>) {
        return val.map((key, value) => MapEntry(key, value as bool));
      }
      return null;
    }

    return DailyTask(
      docId: docId,
      title: map['title'] ?? '',
      detail: map['detail'] ?? '',
      date: parseTimeNullable(map['date']),
      isCompleted: map['isCompleted'] ?? false,
      createdAt: parseTime(map['createdAt']),
      completedAt: parseTimeNullable(map['completedAt']),
      morning: map['morning'] ?? true,
      completionStamps: parseStamps(map['completionStamps']),
      notificationTimes: parseNotificationTimes(map['notificationTimes']),

      // ✅ FIXED: Use null-coalescing for safety
      notificationRecurrence: map['notificationRecurrence'] ?? 'none',
      notificationRecurrenceTime: parseRecurrenceTime(
        map['notificationRecurrenceTime'],
      ),
      selectedDays: parseSelectedDays(map['selectedDays']),
    );
  }

  bool shouldResetToday() {
    if (completedAt == null) return true;

    final lastCompleted = completedAt!.toLocal();
    final now = DateTime.now().toLocal();

    return !(lastCompleted.year == now.year &&
        lastCompleted.month == now.month &&
        lastCompleted.day == now.day);
  }
}

class WeeklyTask extends Task {
  WeeklyTask({
    required super.docId,
    required super.title,
    required super.detail,
    super.date,
    required super.isCompleted,
    required DateTime super.createdAt,
    super.completedAt,
    super.completionStamps,
    required List<DateTime> super.notificationTimes,

    // New fields
    String? notificationRecurrence,
    super.notificationRecurrenceTime,
    super.selectedDays,
  }) : super(
         taskType: 'WeeklyTask',

         // ✅ FIXED: Use null-coalescing
         notificationRecurrence: notificationRecurrence ?? 'none',
       );

  @override
  Map<String, dynamic> toMap() => {
    ...super.toMap(),
    'type': 'WeeklyTask',
    'taskType': 'WeeklyTask',
  };

  factory WeeklyTask.fromMap(Map<String, dynamic> map, {String? docId}) {
    DateTime parseTime(dynamic val) {
      if (val is Timestamp) return val.toDate();
      if (val is String) return DateTime.tryParse(val) ?? DateTime.now();
      return DateTime.now();
    }

    List<DateTime> parseStamps(dynamic list) {
      if (list == null) return [];
      return (list as List).map((e) => parseTime(e)).toList();
    }

    List<DateTime> parseNotificationTimes(dynamic list) {
      if (list == null || list is! List) return [];
      return list
          .map((e) {
            if (e is Timestamp) return e.toDate();
            if (e is String) return DateTime.tryParse(e);
            return null;
          })
          .whereType<DateTime>()
          .toList();
    }

    DateTime? parseTimeNullable(dynamic val) {
      if (val == null) return null;
      if (val is Timestamp) return val.toDate();
      if (val is String) return DateTime.tryParse(val);
      return null;
    }

    // Parse notification recurrence time
    Map<String, int>? parseRecurrenceTime(dynamic val) {
      if (val == null) return null;
      if (val is Map<String, dynamic>) {
        return {
          'hour': (val['hour'] ?? 21) as int,
          'minute': (val['minute'] ?? 0) as int,
        };
      }
      return null;
    }

    // Parse selected days
    Map<String, bool>? parseSelectedDays(dynamic val) {
      if (val == null) return null;
      if (val is Map<String, dynamic>) {
        return val.map((key, value) => MapEntry(key, value as bool));
      }
      return null;
    }

    return WeeklyTask(
      docId: docId,
      title: map['title'] ?? '',
      detail: map['detail'] ?? '',
      date: parseTimeNullable(map['date']),
      isCompleted: map['isCompleted'] ?? false,
      createdAt: parseTime(map['createdAt']),
      completedAt: parseTimeNullable(map['completedAt']),
      completionStamps: parseStamps(map['completionStamps']),
      notificationTimes: parseNotificationTimes(map['notificationTimes']),

      // ✅ FIXED: Use null-coalescing for safety
      notificationRecurrence: map['notificationRecurrence'] ?? 'none',
      notificationRecurrenceTime: parseRecurrenceTime(
        map['notificationRecurrenceTime'],
      ),
      selectedDays: parseSelectedDays(map['selectedDays']),
    );
  }

  bool shouldResetThisWeek() {
  if (completedAt == null) return true;

  final now = DateTime.now().toLocal();
  final last = completedAt!.toLocal();
  
  // Calculate the difference in days using local times
  final daysDifference = now.difference(last).inDays;
  
  return !(daysDifference < 7 && now.weekday != last.weekday);
}
}

class MonthlyTask extends Task {
  final int dayOfMonth;

  MonthlyTask({
    required super.docId,
    required super.title,
    required super.detail,
    super.date,
    required super.isCompleted,
    required DateTime super.createdAt,
    super.completedAt,
    required this.dayOfMonth,
    super.completionStamps,
    required List<DateTime> super.notificationTimes,

    // New fields
    String? notificationRecurrence,
    super.notificationRecurrenceTime,
    super.selectedDays,
  }) : super(
         taskType: 'MonthlyTask',

         // ✅ FIXED: Use null-coalescing
         notificationRecurrence: notificationRecurrence ?? 'none',
       );

  @override
  Map<String, dynamic> toMap() => {
    ...super.toMap(),
    'type': 'MonthlyTask',
    'taskType': 'MonthlyTask',
    'dayOfMonth': dayOfMonth,
  };

  factory MonthlyTask.fromMap(Map<String, dynamic> map, {String? docId}) {
    DateTime parseTime(dynamic val) {
      if (val is Timestamp) return val.toDate();
      if (val is String) return DateTime.tryParse(val) ?? DateTime.now();
      return DateTime.now();
    }

    List<DateTime> parseStamps(dynamic list) {
      if (list == null) return [];
      return (list as List).map((e) => parseTime(e)).toList();
    }

    List<DateTime> parseNotificationTimes(dynamic list) {
      if (list == null || list is! List) return [];
      return list
          .map((e) {
            if (e is Timestamp) return e.toDate();
            if (e is String) return DateTime.tryParse(e);
            return null;
          })
          .whereType<DateTime>()
          .toList();
    }

    DateTime? parseTimeNullable(dynamic val) {
      if (val == null) return null;
      if (val is Timestamp) return val.toDate();
      if (val is String) return DateTime.tryParse(val);
      return null;
    }

    // Parse notification recurrence time
    Map<String, int>? parseRecurrenceTime(dynamic val) {
      if (val == null) return null;
      if (val is Map<String, dynamic>) {
        return {
          'hour': (val['hour'] ?? 21) as int,
          'minute': (val['minute'] ?? 0) as int,
        };
      }
      return null;
    }

    // Parse selected days
    Map<String, bool>? parseSelectedDays(dynamic val) {
      if (val == null) return null;
      if (val is Map<String, dynamic>) {
        return val.map((key, value) => MapEntry(key, value as bool));
      }
      return null;
    }

    return MonthlyTask(
      docId: docId,
      title: map['title'] ?? '',
      detail: map['detail'] ?? '',
      date: parseTimeNullable(map['date']),
      isCompleted: map['isCompleted'] ?? false,
      createdAt: parseTime(map['createdAt']),
      completedAt: parseTimeNullable(map['completedAt']),
      dayOfMonth: map['dayOfMonth'] ?? 1,
      completionStamps: parseStamps(map['completionStamps']),
      notificationTimes: parseNotificationTimes(map['notificationTimes']),

      // ✅ FIXED: Use null-coalescing for safety
      notificationRecurrence: map['notificationRecurrence'] ?? 'none',
      notificationRecurrenceTime: parseRecurrenceTime(
        map['notificationRecurrenceTime'],
      ),
      selectedDays: parseSelectedDays(map['selectedDays']),
    );
  }

  bool shouldResetThisMonth() {
    if (completedAt == null) return true;

    final now = DateTime.now().toLocal();
    final last = completedAt!.toLocal();

    return !(now.year == last.year &&
        now.month == last.month &&
        now.day == last.day);
  }
}

/// Helper to determine correct subclass when decoding
Task parseTaskFromMap(Map<String, dynamic> map, {String? docId}) {
  final String type = map['type'] ?? map['taskType'] ?? 'oneTime';

  switch (type) {
    case 'DailyTask':
      return DailyTask.fromMap(map, docId: docId);
    case 'WeeklyTask':
      return WeeklyTask.fromMap(map, docId: docId);
    case 'MonthlyTask':
      return MonthlyTask.fromMap(map, docId: docId);
    default:
      DateTime parseTime(dynamic val) {
        if (val is Timestamp) return val.toDate();
        if (val is String) return DateTime.tryParse(val) ?? DateTime.now();
        return DateTime.now();
      }

      List<DateTime> parseStamps(dynamic list) {
        if (list == null) return [];
        return (list as List).map((e) => parseTime(e)).toList();
      }

      List<DateTime> parseNotificationTimes(dynamic list) {
        if (list == null || list is! List) return [];
        return list
            .map((e) {
              if (e is Timestamp) return e.toDate();
              if (e is String) return DateTime.tryParse(e);
              return null;
            })
            .whereType<DateTime>()
            .toList();
      }

      DateTime? parseTimeNullable(dynamic val) {
        if (val == null) return null;
        if (val is Timestamp) return val.toDate();
        if (val is String) return DateTime.tryParse(val);
        return null;
      }

      // Parse notification recurrence time
      Map<String, int>? parseRecurrenceTime(dynamic val) {
        if (val == null) return null;
        if (val is Map<String, dynamic>) {
          return {
            'hour': (val['hour'] ?? 21) as int,
            'minute': (val['minute'] ?? 0) as int,
          };
        }
        return null;
      }

      // Parse selected days
      Map<String, bool>? parseSelectedDays(dynamic val) {
        if (val == null) return null;
        if (val is Map<String, dynamic>) {
          return val.map((key, value) => MapEntry(key, value as bool));
        }
        return null;
      }

      List<TaskEdit> history = [];
      if (map['editHistory'] is List) {
        history =
            (map['editHistory'] as List)
                .map((e) => TaskEdit.fromMap(Map<String, dynamic>.from(e)))
                .toList();
      }

      return Task(
        docId: docId,
        title: map['title'] ?? '',
        detail: map['detail'] ?? '',
        date: parseTimeNullable(map['date']),
        isCompleted: map['isCompleted'] ?? false,
        createdAt: parseTime(map['createdAt']),
        completedAt: parseTimeNullable(map['completedAt']),
        editHistory: history,
        taskType: type,
        notificationTimes: parseNotificationTimes(map['notificationTimes']),
        completionStamps: parseStamps(map['completionStamps']),

        // ✅ FIXED: Use null-coalescing for safety
        notificationRecurrence: map['notificationRecurrence'] ?? 'none',
        notificationRecurrenceTime: parseRecurrenceTime(
          map['notificationRecurrenceTime'],
        ),
        selectedDays: parseSelectedDays(map['selectedDays']),
        linkedMedicationId: map['linkedMedicationId'] as String?,
        linkedMedicationName: map['linkedMedicationName'] as String?,
        estimatedMinutes: (map['estimatedMinutes'] as num?)?.toInt(),
        scheduledTimeMinutes: (map['scheduledTimeMinutes'] as num?)?.toInt(),
        rolloverCount: (map['rolloverCount'] as num?)?.toInt() ?? 0,
        isSequential: map['isSequential'] == true,
        weeklyTargetCount: (map['weeklyTargetCount'] as num?)?.toInt(),
        streakFreezeUsedWeekIso: map['streakFreezeUsedWeekIso'] as String?,
        priority: map['priority'] as String?,
        categoryTag: map['categoryTag'] as String?,
        subtasks: (map['subtasks'] is List)
            ? (map['subtasks'] as List)
                .whereType<Map>()
                .map((e) => TaskSubtask.fromMap(Map<String, dynamic>.from(e)))
                .toList()
            : const [],
        blockedByTaskId: map['blockedByTaskId'] as String?,
        sortOrder: (map['sortOrder'] as num?)?.toInt() ?? 0,
        notificationTimeSlots: (map['notificationTimeSlots'] is List)
            ? (map['notificationTimeSlots'] as List)
                .map((e) => e.toString())
                .toList()
            : null,
        notificationDays: (map['notificationDays'] is List)
            ? (map['notificationDays'] as List)
                .whereType<num>()
                .map((e) => e.toInt())
                .toList()
            : null,
        reminderLeadMinutes:
            (map['reminderLeadMinutes'] as num?)?.toInt() ?? 0,
        isHighUrgencyAlert: map['isHighUrgencyAlert'] == true,
      );
  }
}
