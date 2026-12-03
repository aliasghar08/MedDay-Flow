import 'package:flutter/material.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/notification_formatter.dart';
import 'package:medday_flow/widgets/app_elevation.dart';

/// Reusable, overflow-safe multi-notification configuration card for
/// AddTaskPage (AddItemPage) and EditTaskPage (ItemDetailEdit).
class TaskNotificationCard extends StatelessWidget {
  final bool enabled;
  final List<String> timeSlots; // sorted unique "HH:mm" strings
  final String recurrence; // 'none', 'daily', 'weekdays', 'custom'
  final List<int> customDays; // 1 = Mon .. 7 = Sun
  final int leadMinutes; // 0, 10, 30, 60
  final bool isHighUrgency;
  final String previewTitle;
  final String? previewCategoryTag;
  final int? previewEstimatedMinutes;
  final String? previewNotes;

  final ValueChanged<bool> onToggleEnabled;
  final ValueChanged<List<String>> onTimeSlotsChanged;
  final ValueChanged<String> onRecurrenceChanged;
  final ValueChanged<List<int>> onCustomDaysChanged;
  final ValueChanged<int> onLeadMinutesChanged;
  final ValueChanged<bool> onHighUrgencyChanged;

  const TaskNotificationCard({
    super.key,
    required this.enabled,
    required this.timeSlots,
    required this.recurrence,
    required this.customDays,
    required this.leadMinutes,
    required this.isHighUrgency,
    required this.previewTitle,
    this.previewCategoryTag,
    this.previewEstimatedMinutes,
    this.previewNotes,
    required this.onToggleEnabled,
    required this.onTimeSlotsChanged,
    required this.onRecurrenceChanged,
    required this.onCustomDaysChanged,
    required this.onLeadMinutesChanged,
    required this.onHighUrgencyChanged,
  });

  static const List<({String label, String hhMm})> _quickSlots = [
    (label: '+ Morning 9:00 AM', hhMm: '09:00'),
    (label: '+ Afternoon 1:30 PM', hhMm: '13:30'),
    (label: '+ Evening 6:30 PM', hhMm: '18:30'),
    (label: '+ Night 9:00 PM', hhMm: '21:00'),
  ];

  static const List<({String key, String label})> _recurrenceOptions = [
    (key: 'none', label: 'Once'),
    (key: 'daily', label: 'Daily'),
    (key: 'weekdays', label: 'Weekdays'),
    (key: 'custom', label: 'Custom Days'),
  ];

  static const List<({int minutes, String label})> _leadOptions = [
    (minutes: 0, label: 'At time'),
    (minutes: 10, label: '10m early'),
    (minutes: 30, label: '30m early'),
    (minutes: 60, label: '1h early'),
  ];

  static const List<({int day, String label})> _weekdayLabels = [
    (day: 1, label: 'M'),
    (day: 2, label: 'T'),
    (day: 3, label: 'W'),
    (day: 4, label: 'T'),
    (day: 5, label: 'F'),
    (day: 6, label: 'S'),
    (day: 7, label: 'S'),
  ];

  List<String> _normalized(Iterable<String> raw) {
    final set = raw.toSet().toList()..sort();
    return set;
  }

  void _addSlot(String hhMm) {
    final next = _normalized([...timeSlots, hhMm]);
    if (!enabled) onToggleEnabled(true);
    onTimeSlotsChanged(next);
  }

  void _removeSlot(String hhMm) {
    final next = timeSlots.where((s) => s != hhMm).toList();
    onTimeSlotsChanged(next);
    if (next.isEmpty && enabled) {
      onToggleEnabled(false);
    }
  }

  Future<void> _pickTimeSlot(BuildContext context, {String? existingSlot}) async {
    final initial = existingSlot != null
        ? (Task.parseHhMm(existingSlot) ?? const TimeOfDay(hour: 9, minute: 0))
        : const TimeOfDay(hour: 9, minute: 0);
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
    );
    if (picked == null) return;
    final formatted = Task.formatHhMm(picked.hour, picked.minute);
    final updated = List<String>.from(timeSlots);
    if (existingSlot != null) {
      updated.remove(existingSlot);
    }
    updated.add(formatted);
    if (!enabled) onToggleEnabled(true);
    onTimeSlotsChanged(_normalized(updated));
  }

  String _subtitleStatus() {
    if (!enabled || timeSlots.isEmpty) return 'Off';
    final count = timeSlots.length;
    final recLabel = recurrence == 'daily'
        ? 'daily'
        : recurrence == 'weekdays'
            ? 'weekday'
            : recurrence == 'custom'
                ? 'custom'
                : 'scheduled';
    return '$count $recLabel ${count == 1 ? 'alert' : 'alerts'} active';
  }

  FormattedNotificationContent _buildPreview() {
    final firstSlot = timeSlots.isNotEmpty ? timeSlots.first : '09:00';
    final task = Task(
      title: previewTitle.trim().isEmpty ? 'Daily Check-in' : previewTitle.trim(),
      detail: previewNotes?.trim() ?? '',
      date: DateTime.now(),
      isCompleted: false,
      categoryTag: previewCategoryTag,
      estimatedMinutes: previewEstimatedMinutes,
      priority: isHighUrgency ? 'high' : 'medium',
      notificationRecurrence: recurrence,
      notificationTimeSlots: timeSlots.isNotEmpty ? timeSlots : [firstSlot],
      notificationDays: customDays,
      reminderLeadMinutes: leadMinutes,
      isHighUrgencyAlert: isHighUrgency,
    );

    if (recurrence == 'daily' || recurrence == 'weekdays' || recurrence == 'custom') {
      return NotificationFormatter.formatDailyTask(
        task: task,
        slotHhMm: firstSlot,
        slotIndex: 0,
        totalSlots: timeSlots.isEmpty ? 1 : timeSlots.length,
      );
    }
    return NotificationFormatter.formatOneTimeTask(
      task: task,
      slotHhMm: firstSlot,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final borderColor =
        isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.08);
    final preview = _buildPreview();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: AppElevation.decoration(
        context,
        ElevationTier.card,
        borderRadius: BorderRadius.circular(18),
        accentColor: enabled ? primary : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // a) Header Row
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.notifications_active_rounded,
                  color: primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Reminders & Alerts',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      _subtitleStatus(),
                      style: TextStyle(
                        fontSize: 12,
                        color: enabled
                            ? primary
                            : (isDark ? Colors.white60 : Colors.black54),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: enabled,
                onChanged: (val) {
                  onToggleEnabled(val);
                  if (val && timeSlots.isEmpty) {
                    onTimeSlotsChanged(['09:00']);
                  }
                },
              ),
            ],
          ),

          if (enabled) ...[
            const SizedBox(height: 14),
            // b) Scheduled Times Tray
            if (timeSlots.isNotEmpty) ...[
              Text(
                'Scheduled Times (${timeSlots.length})',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: timeSlots.map((slot) {
                  final label = NotificationFormatter.formatTime24To12(slot);
                  return InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => _pickTimeSlot(context, existingSlot: slot),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: primary.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.access_time_rounded,
                            size: 14,
                            color: primary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: primary,
                            ),
                          ),
                          if (leadMinutes > 0) ...[
                            const SizedBox(width: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: primary.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '-${leadMinutes}m',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: primary,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () => _removeSlot(slot),
                            child: SizedBox(
                              width: 24,
                              height: 24,
                              child: Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
            ],

            // Quick Add Slot Chips
            Text(
              'Quick Add Slot',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ..._quickSlots.map((q) {
                  final alreadyAdded = timeSlots.contains(q.hhMm);
                  return ActionChip(
                    label: Text(
                      q.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: alreadyAdded ? primary : null,
                      ),
                    ),
                    backgroundColor:
                        alreadyAdded ? primary.withValues(alpha: 0.14) : null,
                    onPressed: () => _addSlot(q.hhMm),
                  );
                }),
                ActionChip(
                  avatar: Icon(Icons.add_alarm_rounded, size: 15, color: primary),
                  label: const Text(
                    '+ Custom Time',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                  onPressed: () => _pickTimeSlot(context),
                ),
              ],
            ),

            const SizedBox(height: 14),
            // c) Recurrence & Day-of-Week Selector
            Text(
              'Repeat Schedule',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _recurrenceOptions.map((opt) {
                final selected = recurrence == opt.key;
                return ChoiceChip(
                  label: Text(
                    opt.label,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  selected: selected,
                  onSelected: (_) => onRecurrenceChanged(opt.key),
                );
              }).toList(),
            ),

            if (recurrence == 'custom') ...[
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: _weekdayLabels.map((d) {
                  final active = customDays.contains(d.day);
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () {
                          final next = List<int>.from(customDays);
                          if (active) {
                            next.remove(d.day);
                          } else {
                            next.add(d.day);
                          }
                          next.sort();
                          onCustomDaysChanged(next);
                        },
                        child: Container(
                          height: 34,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: active
                                ? primary
                                : (isDark
                                    ? Colors.white10
                                    : Colors.black.withValues(alpha: 0.05)),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              d.label,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: active
                                    ? Colors.white
                                    : (isDark ? Colors.white70 : Colors.black87),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],

            const SizedBox(height: 14),
            // d) Advance Lead-Time & Urgency Chips
            Text(
              'Lead Time & Urgency',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ..._leadOptions.map((opt) {
                  final selected = leadMinutes == opt.minutes;
                  return ChoiceChip(
                    label: Text(
                      opt.label,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    selected: selected,
                    onSelected: (_) => onLeadMinutesChanged(opt.minutes),
                  );
                }),
                FilterChip(
                  avatar: Icon(
                    Icons.bolt_rounded,
                    size: 15,
                    color: isHighUrgency ? Colors.orange : null,
                  ),
                  label: const Text(
                    'High Priority',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                  selected: isHighUrgency,
                  onSelected: onHighUrgencyChanged,
                ),
              ],
            ),

            const SizedBox(height: 14),
            // e) Live Notification Preview Card
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF0F172A)
                    : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderColor),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.notifications_none_rounded,
                        size: 14,
                        color: primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'LIVE NOTIFICATION PREVIEW',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: primary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    preview.title,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    preview.subtitle,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (preview.body.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      preview.body,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
