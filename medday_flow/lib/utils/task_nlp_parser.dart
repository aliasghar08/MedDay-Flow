import 'package:medday_flow/services/task_ml_service.dart';

/// Parsed natural-language result for smart task capture.
class TaskNlpParseResult {
  final String cleanTitle;
  final DateTime? date;
  final String? dateLabel;
  final int? scheduledTimeMinutes;
  final String? timeLabel;
  final String? priority; // 'high', 'medium', 'low'
  final int? estimatedMinutes;
  final String? durationLabel;
  final String? categoryTag;
  final String? recurrenceType; // 'DailyTask', 'WeeklyTask', 'MonthlyTask'
  final List<int> recurrenceWeekdays; // 1=Mon..7=Sun
  final int? weeklyTargetCount;
  final String? recurrenceLabel;
  // On-device ML suggestions for untimed/untagged tasks
  final String? suggestedCategory;
  final int? suggestedDurationMinutes;
  final String? suggestedOptimalSlot;
  final int? suggestedTimeMinutes;
  final double? deferralRiskScore;

  const TaskNlpParseResult({
    required this.cleanTitle,
    this.date,
    this.dateLabel,
    this.scheduledTimeMinutes,
    this.timeLabel,
    this.priority,
    this.estimatedMinutes,
    this.durationLabel,
    this.categoryTag,
    this.recurrenceType,
    this.recurrenceWeekdays = const [],
    this.weeklyTargetCount,
    this.recurrenceLabel,
    this.suggestedCategory,
    this.suggestedDurationMinutes,
    this.suggestedOptimalSlot,
    this.suggestedTimeMinutes,
    this.deferralRiskScore,
  });

  TaskNlpParseResult copyWithMlSuggestions(TaskIntentPrediction ml) {
    return TaskNlpParseResult(
      cleanTitle: cleanTitle,
      date: date,
      dateLabel: dateLabel,
      scheduledTimeMinutes: scheduledTimeMinutes,
      timeLabel: timeLabel,
      priority: priority,
      estimatedMinutes: estimatedMinutes,
      durationLabel: durationLabel,
      categoryTag: categoryTag,
      recurrenceType: recurrenceType,
      recurrenceWeekdays: recurrenceWeekdays,
      weeklyTargetCount: weeklyTargetCount,
      recurrenceLabel: recurrenceLabel,
      suggestedCategory: categoryTag ?? ml.predictedCategory,
      suggestedDurationMinutes:
          estimatedMinutes ?? ml.estimatedDurationMinutes,
      suggestedOptimalSlot: ml.optimalSlot,
      suggestedTimeMinutes: scheduledTimeMinutes ?? ml.suggestedTimeMinutes,
      deferralRiskScore: ml.deferralRiskScore,
    );
  }

  bool get hasAnyMetadata =>
      date != null ||
      scheduledTimeMinutes != null ||
      priority != null ||
      estimatedMinutes != null ||
      categoryTag != null ||
      recurrenceType != null ||
      weeklyTargetCount != null;
}

/// Pure-Dart natural-language task parser 2.0.
class TaskNlpParser {
  static final RegExp _priorityRegex = RegExp(
    r'(?:^|\s)(!(high|urgent|med|medium|low))\b',
    caseSensitive: false,
  );
  static final RegExp _tagRegex = RegExp(
    r'(?:^|\s)#([a-zA-Z][a-zA-Z0-9_-]*)\b',
  );
  static final RegExp _durationRegex = RegExp(
    r'(?:^|\s)(\d+(?:\.\d+)?)\s*(h|hr|hrs|hour|hours|m|min|mins|minute|minutes)\b',
    caseSensitive: false,
  );
  static final RegExp _clockTimeRegex = RegExp(
    r'(?:^|\s)(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b|(?:^|\s)(?:at\s+)?([01]?\d|2[0-3]):([0-5]\d)\b',
    caseSensitive: false,
  );
  static final RegExp _weeklyTargetRegex = RegExp(
    r'(?:^|\s)(\d+)\s*x\s*/\s*week\b',
    caseSensitive: false,
  );
  static final RegExp _everyDaysRegex = RegExp(
    r'\bevery\s+((?:(?:mon|monday|tue|tues|tuesday|wed|wednesday|thu|thur|thurs|thursday|fri|friday|sat|saturday|sun|sunday)(?:\s*,\s*|\s+and\s+|\s+)?)+)',
    caseSensitive: false,
  );
  static final RegExp _inNDaysRegex = RegExp(
    r'\bin\s+(\d+)\s+days?\b',
    caseSensitive: false,
  );

  static const Map<String, int> _weekdayMap = {
    'mon': DateTime.monday,
    'monday': DateTime.monday,
    'tue': DateTime.tuesday,
    'tues': DateTime.tuesday,
    'tuesday': DateTime.tuesday,
    'wed': DateTime.wednesday,
    'wednesday': DateTime.wednesday,
    'thu': DateTime.thursday,
    'thur': DateTime.thursday,
    'thurs': DateTime.thursday,
    'thursday': DateTime.thursday,
    'fri': DateTime.friday,
    'friday': DateTime.friday,
    'sat': DateTime.saturday,
    'saturday': DateTime.saturday,
    'sun': DateTime.sunday,
    'sunday': DateTime.sunday,
  };

  static TaskNlpParseResult parse(String rawInput, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    String working = rawInput;

    // 1. Priority (!high, !urgent, !med, !medium, !low)
    String? priority;
    final prioMatch = _priorityRegex.firstMatch(working);
    if (prioMatch != null) {
      final token = (prioMatch.group(2) ?? '').toLowerCase();
      if (token == 'high' || token == 'urgent') {
        priority = 'high';
      } else if (token == 'med' || token == 'medium') {
        priority = 'medium';
      } else if (token == 'low') {
        priority = 'low';
      }
      working = working.replaceRange(prioMatch.start, prioMatch.end, ' ');
    }

    // 2. Category tag (#work, #personal, etc.)
    String? categoryTag;
    final tagMatch = _tagRegex.firstMatch(working);
    if (tagMatch != null) {
      categoryTag = tagMatch.group(1)?.toLowerCase();
      working = working.replaceRange(tagMatch.start, tagMatch.end, ' ');
    }

    // 3. Duration (15m, 30m, 1h, 1.5h, 2h)
    int? estimatedMinutes;
    String? durationLabel;
    final durMatch = _durationRegex.firstMatch(working);
    if (durMatch != null) {
      final numVal = double.tryParse(durMatch.group(1) ?? '');
      final unit = (durMatch.group(2) ?? '').toLowerCase();
      if (numVal != null && numVal > 0) {
        if (unit.startsWith('h')) {
          estimatedMinutes = (numVal * 60).round();
          durationLabel = numVal == numVal.roundToDouble()
              ? '${numVal.toInt()}h'
              : '${numVal}h';
        } else {
          estimatedMinutes = numVal.round();
          durationLabel = '${estimatedMinutes}m';
        }
        working = working.replaceRange(durMatch.start, durMatch.end, ' ');
      }
    }

    // 4. Recurrence (4x/week, every mon, wed, fri, daily, every day, weekly, monthly)
    String? recurrenceType;
    List<int> recurrenceWeekdays = [];
    int? weeklyTargetCount;
    String? recurrenceLabel;

    final targetMatch = _weeklyTargetRegex.firstMatch(working);
    if (targetMatch != null) {
      weeklyTargetCount = int.tryParse(targetMatch.group(1) ?? '');
      if (weeklyTargetCount != null && weeklyTargetCount > 0) {
        recurrenceType = 'WeeklyTask';
        recurrenceLabel = '${weeklyTargetCount}x/week';
        working = working.replaceRange(targetMatch.start, targetMatch.end, ' ');
      }
    } else {
      final everyDaysMatch = _everyDaysRegex.firstMatch(working);
      if (everyDaysMatch != null) {
        final daysPart = (everyDaysMatch.group(1) ?? '').toLowerCase();
        final tokens = daysPart
            .split(RegExp(r'[\s,]+'))
            .where((t) => t.isNotEmpty && t != 'and');
        final parsedDays = <int>{};
        for (final t in tokens) {
          final wd = _weekdayMap[t];
          if (wd != null) parsedDays.add(wd);
        }
        if (parsedDays.isNotEmpty) {
          recurrenceType = 'WeeklyTask';
          recurrenceWeekdays = parsedDays.toList()..sort();
          recurrenceLabel = 'Weekly';
          working = working.replaceRange(
            everyDaysMatch.start,
            everyDaysMatch.end,
            ' ',
          );
        }
      }
    }

    if (recurrenceType == null) {
      final simpleRec = RegExp(
        r'\b(every\s+day|daily|weekly|monthly)\b',
        caseSensitive: false,
      ).firstMatch(working);
      if (simpleRec != null) {
        final tok = simpleRec.group(1)!.toLowerCase();
        if (tok == 'daily' || tok.contains('every')) {
          recurrenceType = 'DailyTask';
          recurrenceLabel = 'Daily';
        } else if (tok == 'weekly') {
          recurrenceType = 'WeeklyTask';
          recurrenceLabel = 'Weekly';
        } else if (tok == 'monthly') {
          recurrenceType = 'MonthlyTask';
          recurrenceLabel = 'Monthly';
        }
        working = working.replaceRange(simpleRec.start, simpleRec.end, ' ');
      }
    }

    // 5. Clock Time (at 2:30 pm, 2:30pm, 9am, 16:30)
    int? scheduledTimeMinutes;
    String? timeLabel;
    final timeMatch = _clockTimeRegex.firstMatch(working);
    if (timeMatch != null) {
      int? hour;
      int minute = 0;
      if (timeMatch.group(1) != null) {
        hour = int.tryParse(timeMatch.group(1)!);
        minute = int.tryParse(timeMatch.group(2) ?? '0') ?? 0;
        final ampm = (timeMatch.group(3) ?? '').toLowerCase();
        if (hour != null && hour >= 1 && hour <= 12) {
          if (ampm == 'pm' && hour < 12) hour += 12;
          if (ampm == 'am' && hour == 12) hour = 0;
        }
      } else if (timeMatch.group(4) != null) {
        hour = int.tryParse(timeMatch.group(4)!);
        minute = int.tryParse(timeMatch.group(5) ?? '0') ?? 0;
      }
      if (hour != null && hour >= 0 && hour <= 23 && minute >= 0 && minute <= 59) {
        scheduledTimeMinutes = hour * 60 + minute;
        final period = hour >= 12 ? 'PM' : 'AM';
        final h12 = hour > 12 ? hour - 12 : (hour == 0 ? 12 : hour);
        timeLabel = '$h12:${minute.toString().padLeft(2, '0')} $period';
        working = working.replaceRange(timeMatch.start, timeMatch.end, ' ');
      }
    }

    // 6. Date (today, tomorrow, in N days, next week, weekday names)
    DateTime? date;
    String? dateLabel;
    final inDaysMatch = _inNDaysRegex.firstMatch(working);
    if (inDaysMatch != null) {
      final n = int.tryParse(inDaysMatch.group(1) ?? '');
      if (n != null && n >= 0) {
        date = today.add(Duration(days: n));
        dateLabel = n == 0 ? 'Today' : (n == 1 ? 'Tomorrow' : 'In ${n}d');
        working = working.replaceRange(inDaysMatch.start, inDaysMatch.end, ' ');
      }
    } else {
      final relMatch = RegExp(
        r'\b(today|tomorrow|next\s+week)\b',
        caseSensitive: false,
      ).firstMatch(working);
      if (relMatch != null) {
        final tok = relMatch.group(1)!.toLowerCase();
        if (tok == 'today') {
          date = today;
          dateLabel = 'Today';
        } else if (tok == 'tomorrow') {
          date = today.add(const Duration(days: 1));
          dateLabel = 'Tomorrow';
        } else {
          date = today.add(const Duration(days: 7));
          dateLabel = 'Next Week';
        }
        working = working.replaceRange(relMatch.start, relMatch.end, ' ');
      } else {
        final wdMatch = RegExp(
          r'\b(mon|monday|tue|tues|tuesday|wed|wednesday|thu|thur|thurs|thursday|fri|friday|sat|saturday|sun|sunday)\b',
          caseSensitive: false,
        ).firstMatch(working);
        if (wdMatch != null) {
          final tok = wdMatch.group(1)!.toLowerCase();
          final targetWd = _weekdayMap[tok];
          if (targetWd != null) {
            int delta = (targetWd - today.weekday) % 7;
            if (delta == 0) delta = 7;
            date = today.add(Duration(days: delta));
            dateLabel = _weekdayShort(targetWd);
            working = working.replaceRange(wdMatch.start, wdMatch.end, ' ');
          }
        }
      }
    }

    final cleanTitle = working.replaceAll(RegExp(r'\s+'), ' ').trim();
    return TaskNlpParseResult(
      cleanTitle: cleanTitle.isEmpty ? rawInput.trim() : cleanTitle,
      date: date,
      dateLabel: dateLabel,
      scheduledTimeMinutes: scheduledTimeMinutes,
      timeLabel: timeLabel,
      priority: priority,
      estimatedMinutes: estimatedMinutes,
      durationLabel: durationLabel,
      categoryTag: categoryTag,
      recurrenceType: recurrenceType,
      recurrenceWeekdays: recurrenceWeekdays,
      weeklyTargetCount: weeklyTargetCount,
      recurrenceLabel: recurrenceLabel,
    );
  }

  /// Splits multi-line notes, bulleted lists, and spoken clauses (`and`, `then`)
  /// into individual [TaskNlpParseResult] items.
  static List<TaskNlpParseResult> parseMultiLine(
    String bulkText, {
    DateTime? now,
  }) {
    if (bulkText.trim().isEmpty) return const [];
    final ref = now ?? DateTime.now();

    final rawLines = bulkText
        .split(RegExp(r'[\r\n]+'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty);

    final List<String> clauses = [];
    for (final line in rawLines) {
      // Strip leading bullets / numbering
      final stripped = line
          .replaceFirst(RegExp(r'^(?:[-*•]+|\d+[.)])\s+'), '')
          .replaceFirst(
            RegExp(r'^(?:remind me to|i need to|please)\s+', caseSensitive: false),
            '',
          )
          .trim();
      if (stripped.isEmpty) continue;

      // Split spoken multi-clause sentences on ", and ", " and ", or ", then "
      final parts = stripped.split(
        RegExp(r'\s*(?:,\s*and\s+|,\s*then\s+|\s+and\s+|\s+then\s+)\s*',
            caseSensitive: false),
      );
      if (parts.length > 1) {
        for (final part in parts) {
          final clean = part.trim();
          if (clean.isNotEmpty) clauses.add(clean);
        }
      } else {
        clauses.add(stripped);
      }
    }

    return clauses
        .map((c) => parse(c, now: ref))
        .where((r) => r.cleanTitle.isNotEmpty)
        .toList();
  }

  /// Parses natural language and enriches untimed/untagged tasks with
  /// off-thread [TaskMLService] category, duration, and optimal circadian slot
  /// suggestions plus proactive [deferralRiskScore].
  static Future<TaskNlpParseResult> parseWithMl(
    String rawInput, {
    DateTime? now,
    int rolloverCount = 0,
    double historicalCompletionRate = 0.75,
    String? preferredSlot,
  }) async {
    final base = parse(rawInput, now: now);
    if (base.cleanTitle.isEmpty) return base;
    final ml = await TaskMLService.predictTaskIntent(
      TaskIntentInput(
        title: base.cleanTitle,
        explicitCategory: base.categoryTag,
        explicitDurationMinutes: base.estimatedMinutes,
        scheduledTimeMinutes: base.scheduledTimeMinutes,
        rolloverCount: rolloverCount,
        historicalCompletionRate: historicalCompletionRate,
        preferredSlot: preferredSlot,
      ),
    );
    return base.copyWithMlSuggestions(ml);
  }

  static String _weekdayShort(int wd) {
    switch (wd) {
      case DateTime.monday:
        return 'Mon';
      case DateTime.tuesday:
        return 'Tue';
      case DateTime.wednesday:
        return 'Wed';
      case DateTime.thursday:
        return 'Thu';
      case DateTime.friday:
        return 'Fri';
      case DateTime.saturday:
        return 'Sat';
      default:
        return 'Sun';
    }
  }
}
