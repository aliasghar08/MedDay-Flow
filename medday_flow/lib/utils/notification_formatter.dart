import 'package:medday_flow/utils/catalog.dart';

/// Structured rich notification payload for iOS UNUserNotificationCenter,
/// Android NotificationCompat.BigTextStyle, and live UI previews.
class FormattedNotificationContent {
  final String title;
  final String subtitle;
  final String body;
  final String categoryIdentifier;

  const FormattedNotificationContent({
    required this.title,
    required this.subtitle,
    required this.body,
    required this.categoryIdentifier,
  });
}

/// Standardized notification formatting & deterministic multi-slot ID helpers
/// across all 5 MedDay Flow notification types.
class NotificationFormatter {
  static const String taskCategoryIdentifier = 'MEDDAY_TASK_CATEGORY';
  static const String doseCategoryIdentifier = 'MEDDAY_DOSE_CATEGORY';

  static String formatTime24To12(String hhMm) {
    final tod = Task.parseHhMm(hhMm);
    if (tod == null) return hhMm;
    final hour12 = tod.hourOfPeriod == 0 ? 12 : tod.hourOfPeriod;
    final min = tod.minute.toString().padLeft(2, '0');
    final period = tod.hour >= 12 ? 'PM' : 'AM';
    return '$hour12:$min $period';
  }

  /// Deterministic iOS request identifier for a task notification slot.
  static String iosSlotIdentifier(
    String taskId,
    int slotIndex,
    String dayKey,
  ) {
    final safeTask = taskId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return 'task_${safeTask}_slot_${slotIndex}_$dayKey';
  }

  /// Deterministic positive 32-bit Android AlarmManager ID for a task slot.
  static int androidSlotId(String taskId, int slotIndex, String dayKey) {
    final key = iosSlotIdentifier(taskId, slotIndex, dayKey);
    int hash = 0x811c9dc5;
    for (int i = 0; i < key.length; i++) {
      hash ^= key.codeUnitAt(i);
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash == 0 ? 1 : hash;
  }

  static String _cleanTag(String? tag) {
    if (tag == null) return '';
    return tag.trim().replaceFirst(RegExp(r'^#+'), '');
  }

  static String _buildTaskBody(Task task, {String? fallback}) {
    final parts = <String>[];
    if (task.subtasks.isNotEmpty) {
      final done = task.subtasks.where((s) => s.isCompleted).length;
      final next = task.subtasks.where((s) => !s.isCompleted).firstOrNull;
      if (next != null) {
        parts.add('Up next: ${next.title} ($done/${task.subtasks.length} done)');
      } else {
        parts.add('Subtasks: $done/${task.subtasks.length} done');
      }
    }
    final notes = task.detail.trim();
    if (notes.isNotEmpty) {
      parts.add(notes.length > 90 ? '${notes.substring(0, 87)}...' : notes);
    }
    if (parts.isEmpty && fallback != null) {
      parts.add(fallback);
    }
    return parts.join(' • ');
  }

  /// 1. Daily Multi-Time Task / Habit
  static FormattedNotificationContent formatDailyTask({
    required Task task,
    required String slotHhMm,
    required int slotIndex,
    required int totalSlots,
    int streakDays = 0,
    bool smartwatchCompactAlerts = false,
  }) {
    final formattedTime = formatTime24To12(slotHhMm);
    final title = smartwatchCompactAlerts
        ? '🔁 ${task.title} • $formattedTime'
        : (totalSlots > 1
            ? '🔁 ${task.title} (${slotIndex + 1}/$totalSlots)'
            : '🔁 ${task.title}');

    final subParts = <String>[formattedTime, 'Daily'];
    final tag = _cleanTag(task.categoryTag);
    if (tag.isNotEmpty) subParts.add('#$tag');
    if (task.estimatedMinutes != null) subParts.add('${task.estimatedMinutes}m');

    final bodyParts = <String>[];
    if (streakDays > 0) bodyParts.add('🔥 ${streakDays}d streak');
    final details = _buildTaskBody(task);
    if (details.isNotEmpty) bodyParts.add(details);
    if (bodyParts.isEmpty) {
      bodyParts.add('Tap Mark Done or Snooze 15m');
    }

    return FormattedNotificationContent(
      title: title,
      subtitle: subParts.join(' • '),
      body: bodyParts.join(' • '),
      categoryIdentifier: taskCategoryIdentifier,
    );
  }

  /// 2. One-Time & Advance Scheduled Task
  static FormattedNotificationContent formatOneTimeTask({
    required Task task,
    required String slotHhMm,
    bool smartwatchCompactAlerts = false,
  }) {
    final formattedTime = formatTime24To12(slotHhMm);
    final isHigh = (task.priority ?? '').toLowerCase() == 'high' ||
        task.isHighUrgencyAlert;
    final title = smartwatchCompactAlerts
        ? '${isHigh ? '⚡' : '📋'} ${task.title} • $formattedTime'
        : '${isHigh ? '⚡ ' : '📋 '}${task.title}';

    final lead = task.reminderLeadMinutes;
    final timeLead =
        lead > 0 ? 'Starts in ${lead}m ($formattedTime)' : 'Due at $formattedTime';
    final subParts = <String>[timeLead];
    final tag = _cleanTag(task.categoryTag);
    if (tag.isNotEmpty) subParts.add('#$tag');
    if (task.estimatedMinutes != null) subParts.add('${task.estimatedMinutes}m');

    final body = _buildTaskBody(
      task,
      fallback: task.blockedByTaskId != null && task.blockedByTaskId!.isNotEmpty
          ? 'Check prerequisite before starting'
          : 'Tap Mark Done, Snooze 15m, or Push 1h',
    );

    return FormattedNotificationContent(
      title: title,
      subtitle: subParts.join(' • '),
      body: body,
      categoryIdentifier: taskCategoryIdentifier,
    );
  }

  /// 3. Overdue / Rollover Rescue Reminder
  static FormattedNotificationContent formatOverdueTask({
    required Task task,
    required String slotHhMm,
  }) {
    final formattedTime = formatTime24To12(slotHhMm);
    final rolloverSuffix =
        task.rolloverCount > 0 ? ' • Deferred ${task.rolloverCount}×' : '';
    final focusMins = task.estimatedMinutes ?? 15;
    return FormattedNotificationContent(
      title: '⏰ Still Pending • ${task.title}',
      subtitle: 'Scheduled for $formattedTime$rolloverSuffix',
      body: 'Quick $focusMins-minute focus block to clear this today.',
      categoryIdentifier: taskCategoryIdentifier,
    );
  }

  /// 4. Habit-Stacked Routine + Medication Prompt
  static FormattedNotificationContent formatHabitStackedMedication({
    required Task task,
    required String linkedMedName,
    required String dosage,
    String? foodOrSpacingTip,
  }) {
    return FormattedNotificationContent(
      title: '✨ Routine Complete • $linkedMedName',
      subtitle: 'Habit-stacked after ${task.title} • $dosage',
      body: (foodOrSpacingTip != null && foodOrSpacingTip.trim().isNotEmpty)
          ? '$foodOrSpacingTip • Tap Take Dose to log.'
          : 'Tap Take Dose to log your stacked medication.',
      categoryIdentifier: doseCategoryIdentifier,
    );
  }

  /// 5. Medication Dose Alert
  static FormattedNotificationContent formatMedicationDose({
    required String medicationName,
    required String dosage,
    required String timeOfDayLabel,
    required String scheduleLabel,
    String? formulaOrInstructions,
    bool smartwatchCompactAlerts = false,
    bool maskMedName = false,
  }) {
    final displayName = maskMedName ? 'Scheduled Dose' : medicationName.trim();
    final title = smartwatchCompactAlerts
        ? '💊 $displayName • $dosage'
        : '💊 $displayName • $dosage';
    final subtitle = '$timeOfDayLabel • $scheduleLabel';
    final body = (formulaOrInstructions != null &&
            formulaOrInstructions.trim().isNotEmpty)
        ? formulaOrInstructions.trim()
        : 'Tap Take Dose or Snooze 15m.';
    return FormattedNotificationContent(
      title: title,
      subtitle: subtitle,
      body: body,
      categoryIdentifier: doseCategoryIdentifier,
    );
  }
}
