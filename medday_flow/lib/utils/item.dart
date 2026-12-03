import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/providers/task_provider.dart';
import 'package:medday_flow/screens/itemdetailedit.dart';
import 'package:medday_flow/screens/itemdetailpage.dart';
import 'package:medday_flow/screens/task_insights.dart';
import 'package:medday_flow/utils/alarm_helper.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/native_share_service.dart';
import 'package:medday_flow/services/personalization_service.dart';
import 'package:medday_flow/widgets/app_elevation.dart';
import 'package:medday_flow/widgets/focus_sprint_sheet.dart';

class ItemWidget extends StatefulWidget {
  final Task item;
  final VoidCallback? onEditDone;
  final String searchQuery;
  final VoidCallback? onTaskStatusChanged;
  final bool isSelectionMode;
  final bool isSelected;
  final VoidCallback? onToggleSelect;
  final VoidCallback? onLongPressSelect;

  const ItemWidget({
    super.key,
    required this.item,
    this.onEditDone,
    this.searchQuery = '',
    this.onTaskStatusChanged,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.onToggleSelect,
    this.onLongPressSelect,
  });

  @override
  State<ItemWidget> createState() => _ItemWidgetState();
}

class _ItemWidgetState extends State<ItemWidget> {
  bool _isChecked = false;
  bool _isProcessing = false;
  bool _subtasksExpanded = false;
  final TextEditingController _newStepController = TextEditingController();

  @override
  void dispose() {
    _newStepController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _isChecked = widget.item.isCompleted;
  }

  @override
  void didUpdateWidget(ItemWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.isCompleted != widget.item.isCompleted ||
        oldWidget.item.docId != widget.item.docId) {
      _isChecked = widget.item.isCompleted;
    }
  }

  int get notificationId {
    if (widget.item.docId == null) {
      return widget.item.title.hashCode & 0x7FFFFFFF;
    }
    return widget.item.docId!.hashCode & 0x7FFFFFFF;
  }

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  int _weekNumber(DateTime d) {
    final startOfYear = DateTime(d.year, 1, 1);
    final dayOfYear = d.toLocal().difference(startOfYear).inDays + 1;
    return ((dayOfYear - d.weekday + 10) / 7).floor();
  }

  bool _isSameWeek(DateTime date1, DateTime date2) {
    final d1 = date1.toLocal();
    final d2 = date2.toLocal();
    return d1.year == d2.year && _weekNumber(d1) == _weekNumber(d2);
  }

  bool _isSameMonth(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month;
  }

  Future<void> _toggleCompleted() async {
    if (_isProcessing) return;

    final newStatus = !_isChecked;

    if (!newStatus) {
      final bool? confirm = await showDialog<bool>(
        context: context,
        builder: (BuildContext context) {
          return AlertDialog(
            title: const Text('Undo Completed Task?'),
            content: const Text('Are you sure you want to mark this task as incomplete?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Confirm', style: TextStyle(color: Colors.red)),
              ),
            ],
          );
        },
      );

      if (confirm != true) {
        return;
      }
    }

    if (!mounted) return;

    final previousStatus = _isChecked;
    final now = DateTime.now();
    final docId = widget.item.docId;
    final taskProvider = context.read<TaskProvider>();

    if (docId != null) {
      if (taskProvider.isTaskWriteInFlight(docId)) {
        return;
      }
      if (newStatus && taskProvider.shouldSkipTaskCompletion(docId, true)) {
        return; // Write-once guard: already completed, 0 Firestore writes, 0 habit-stack triggers
      }
      taskProvider.markTaskWriteInFlight(docId);
    }

    // Optimistic UI update
    setState(() {
      _isChecked = newStatus;
      _isProcessing = true;
    });

    if (docId != null) {
      taskProvider.updateTaskOptimistically(
        docId,
        newStatus,
        newStatus ? now : null,
      );
      if (newStatus) {
        taskProvider.checkHabitStackOnTaskCompleted(
          task: widget.item,
          medicationProvider: context.read<MedicationProvider>(),
        );
      }
    }

    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null || docId == null) throw Exception("User or Task not found");

      final taskRef = FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('tasks')
          .doc(docId);

      // Use cache-first read so this works offline.
      // Falls back gracefully if the document isn't cached yet.
      Map<String, dynamic>? currentData;
      try {
        final snapshot = await taskRef.get(const GetOptions(source: Source.cache));
        currentData = snapshot.data();
      } catch (_) {
        // Cache miss (first install or cache cleared) — proceed without stamps.
        debugPrint('item.dart: cache miss for task $docId, proceeding without stamps');
      }

      List<Timestamp> updatedStamps = [];

      if (currentData != null && currentData['completionStamps'] != null) {
        updatedStamps = (currentData['completionStamps'] as List).map((e) {
          if (e is Timestamp) return e;
          if (e is int) return Timestamp.fromMillisecondsSinceEpoch(e);
          if (e is String) return Timestamp.fromDate(DateTime.parse(e));
          if (e is DateTime) return Timestamp.fromDate(e);
          return Timestamp.now();
        }).toList();
      }

      final Map<String, dynamic> updateData = {'isCompleted': newStatus};

      if (newStatus) {
        final ts = Timestamp.fromDate(now);
        final taskType = widget.item.taskType.toLowerCase();
        bool shouldAddStamp = true;

        if (taskType != 'onetime') {
          shouldAddStamp = !updatedStamps.any((stamp) {
            final date = stamp.toDate();
            if (taskType == 'dailytask') return _isSameDay(date, now);
            if (taskType == 'weeklytask') return _isSameWeek(date, now);
            if (taskType == 'monthlytask') return _isSameMonth(date, now);
            return false;
          });
        }

        if (shouldAddStamp) {
          updatedStamps.add(ts);
          updateData['completedAt'] = ts;
          updateData['completionStamps'] = updatedStamps;
        }

        await NativeAlarmHelper.cancelAlarmById(notificationId);
      } else {
        final taskType = widget.item.taskType.toLowerCase();
        updatedStamps = updatedStamps.where((stamp) {
          final date = stamp.toDate();
          if (taskType == 'onetime') return false;
          if (taskType == 'dailytask') return !_isSameDay(date, now);
          if (taskType == 'weeklytask') return !_isSameWeek(date, now);
          if (taskType == 'monthlytask') return !_isSameMonth(date, now);
          return true;
        }).toList();

        updateData['completedAt'] = null;
        updateData['completionStamps'] = updatedStamps;

        if (widget.item.date != null && widget.item.date!.isAfter(DateTime.now())) {
          await NativeAlarmHelper.scheduleAlarmAtTime(
            id: notificationId,
            title: widget.item.title,
            body: widget.item.detail,
            dateTime: widget.item.date!,
          );
        }
      }

      await taskRef.update(updateData);
      widget.item.isCompleted = newStatus;
      widget.item.completedAt = newStatus ? now : null;

      widget.onTaskStatusChanged?.call();
    } catch (e) {
      debugPrint('Error toggling task completion: $e');
      if (mounted) {
        setState(() {
          _isChecked = previousStatus;
        });
        if (docId != null) {
          context.read<TaskProvider>().updateTaskOptimistically(
            docId,
            previousStatus,
            previousStatus ? now : null,
          );
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update task: $e')),
        );
      }
    } finally {
      if (docId != null) {
        taskProvider.clearTaskWriteInFlight(docId);
      }
      if (mounted) {
        setState(() {
          _isProcessing = false;
        });
      }
    }
  }

  Future<void> _deleteTask(Task task) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.delete_outline, color: Colors.red),
            SizedBox(width: 8),
            Text("Delete Task"),
          ],
        ),
        content: Text("Are you sure you want to delete '${task.title}'?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Cancel"),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Delete"),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final user = FirebaseAuth.instance.currentUser;
    final docId = task.docId;
    if (user == null || docId == null) return;

    // 1. Optimistically remove from TaskProvider immediately (<1ms)
    if (mounted) {
      context.read<TaskProvider>().deleteTaskOptimistically(docId);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Task deleted successfully"),
          behavior: SnackBarBehavior.floating,
        ),
      );
      widget.onEditDone?.call();
      widget.onTaskStatusChanged?.call();
    }

    // 2. Cancel alarms and delete from Firestore in background without blocking UI
    final alarmId = notificationId;
    Future(() async {
      try {
        await NativeAlarmHelper.cancelAlarmsForTask(docId);
        await NativeAlarmHelper.cancelAlarmById(alarmId);
        await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .collection('tasks')
            .doc(docId)
            .delete();
      } catch (e) {
        debugPrint("Background error deleting task: $e");
      }
    });
  }

  TextSpan _highlightSearchText(String text, String query, TextStyle defaultStyle) {
    if (query.isEmpty) return TextSpan(text: text, style: defaultStyle);

    final matches = RegExp(
      RegExp.escape(query),
      caseSensitive: false,
    ).allMatches(text);

    if (matches.isEmpty) return TextSpan(text: text, style: defaultStyle);

    final List<TextSpan> spans = [];
    int lastMatchEnd = 0;

    for (final match in matches) {
      if (match.start > lastMatchEnd) {
        spans.add(
          TextSpan(
            text: text.substring(lastMatchEnd, match.start),
            style: defaultStyle,
          ),
        );
      }

      spans.add(
        TextSpan(
          text: text.substring(match.start, match.end),
          style: defaultStyle.copyWith(
            color: const Color(0xFF2563EB),
            backgroundColor: const Color(0xFF2563EB).withValues(alpha: 0.15),
            fontWeight: FontWeight.bold,
          ),
        ),
      );

      lastMatchEnd = match.end;
    }

    if (lastMatchEnd < text.length) {
      spans.add(
        TextSpan(text: text.substring(lastMatchEnd), style: defaultStyle),
      );
    }

    return TextSpan(children: spans);
  }

  Color _getTaskTypeColor(String? type) {
    switch (type?.toLowerCase()) {
      case 'dailytask':
        return const Color(0xFF3B82F6); // Blue
      case 'weeklytask':
        return const Color(0xFF10B981); // Emerald
      case 'monthlytask':
        return const Color(0xFF8B5CF6); // Purple
      default:
        return const Color(0xFF64748B); // Slate
    }
  }

  String _getTaskTypeLabel(String? type) {
    switch (type?.toLowerCase()) {
      case 'dailytask':
        return 'Daily';
      case 'weeklytask':
        return 'Weekly';
      case 'monthlytask':
        return 'Monthly';
      default:
        return 'One-Time';
    }
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.item;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isOverdue = task.date != null &&
        task.date!.isBefore(DateTime.now()) &&
        !_isChecked;

    final typeColor = _getTaskTypeColor(task.taskType);
    final typeLabel = _getTaskTypeLabel(task.taskType);

    final titleStyle = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      decoration: _isChecked ? TextDecoration.lineThrough : null,
      color: _isChecked
          ? (isDark ? Colors.grey.shade500 : Colors.grey.shade400)
          : (isDark ? Colors.white : const Color(0xFF0F172A)),
    );

    final card = Container(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: AppElevation.decoration(
        context,
        _isChecked ? ElevationTier.recessed : ElevationTier.card,
        borderRadius: BorderRadius.circular(_isChecked ? 16 : 18),
        accentColor: (!_isChecked && isOverdue) ? const Color(0xFFEF4444) : null,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            if (widget.isSelectionMode) {
              widget.onToggleSelect?.call();
              return;
            }
            Navigator.push(
              context,
              CupertinoPageRoute(builder: (_) => ItemDetailPage(task: task)),
            );
          },
          onLongPress: widget.onLongPressSelect,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Left Accent Bar
                Container(
                  width: 4,
                  height: 48,
                  margin: const EdgeInsets.only(right: 8, top: 2),
                  decoration: BoxDecoration(
                    color: _isChecked ? Colors.grey.shade400 : typeColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),

                if (widget.isSelectionMode)
                  Padding(
                    padding: const EdgeInsets.only(right: 10, top: 8),
                    child: Icon(
                      widget.isSelected
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: widget.isSelected
                          ? const Color(0xFF2563EB)
                          : Colors.grey,
                    ),
                  )
                else
                // 2. Interactive Checkbox (44x44 minimum touch target)
                Semantics(
                  button: true,
                  label: 'Mark "${task.title}" as ${_isChecked ? "incomplete" : "completed"}',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _toggleCompleted,
                    child: Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: _isChecked
                              ? const Color(0xFF10B981)
                              : Colors.transparent,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _isChecked
                                ? const Color(0xFF10B981)
                                : (isDark ? Colors.grey.shade600 : Colors.grey.shade400),
                            width: 2,
                          ),
                        ),
                        child: _isChecked
                            ? const Icon(
                                Icons.check,
                                size: 16,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ),
                  ),
                ),

                // 3. Main Content (Title, Detail, Metadata Chips)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Title
                      RichText(
                        text: _highlightSearchText(
                          task.title,
                          widget.searchQuery,
                          titleStyle,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),

                      // Optional Detail Preview
                      if (task.detail.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          task.detail.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                          ),
                        ),
                      ],

                      const SizedBox(height: 8),

                      // Badges Row
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          // Frequency Badge
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: typeColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  task.taskType.toLowerCase() == 'dailytask'
                                      ? Icons.repeat
                                      : task.taskType.toLowerCase() == 'weeklytask'
                                          ? Icons.calendar_view_week
                                          : task.taskType.toLowerCase() == 'monthlytask'
                                              ? Icons.calendar_month
                                              : Icons.push_pin_outlined,
                                  size: 11,
                                  color: typeColor,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  typeLabel,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: typeColor,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Date / Time Badge
                          if (task.date != null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: isOverdue
                                    ? const Color(0xFFEF4444).withValues(alpha: 0.12)
                                    : (isDark
                                        ? Colors.white.withValues(alpha: 0.06)
                                        : const Color(0xFFF1F5F9)),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    isOverdue
                                        ? Icons.error_outline
                                        : Icons.access_time_rounded,
                                    size: 11,
                                    color: isOverdue
                                        ? const Color(0xFFEF4444)
                                        : (isDark
                                            ? Colors.grey.shade400
                                            : Colors.grey.shade600),
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      isOverdue
                                          ? "Overdue • ${DateFormat('MMM d, h:mm a').format(task.date!)}"
                                          : DateFormat('MMM d, h:mm a').format(task.date!),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: isOverdue ? FontWeight.bold : FontWeight.w500,
                                        color: isOverdue
                                            ? const Color(0xFFEF4444)
                                            : (isDark
                                                ? Colors.grey.shade300
                                                : Colors.grey.shade700),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),

                          if (task.estimatedMinutes != null)
                            _buildMetaChip(
                              '${task.estimatedMinutes}m',
                              const Color(0xFF0284C7),
                            ),

                          if (task.priority != null && task.priority!.isNotEmpty)
                            _buildMetaChip(
                              task.priority!.toUpperCase(),
                              task.priority == 'high'
                                  ? const Color(0xFFDC2626)
                                  : (task.priority == 'medium'
                                      ? const Color(0xFFD97706)
                                      : const Color(0xFF64748B)),
                            ),

                          if (task.categoryTag != null && task.categoryTag!.isNotEmpty)
                            _buildMetaChip(
                              '#${task.categoryTag}',
                              const Color(0xFF6366F1),
                            ),

                          if (task.isWeeklyTargetHabit)
                            _buildMetaChip(
                              '${task.weeklyCompletionsCount()}/${task.weeklyTargetCount} this week',
                              const Color(0xFF10B981),
                            ),

                          if (task.subtasks.isNotEmpty)
                            GestureDetector(
                              onTap: () => setState(
                                () => _subtasksExpanded = !_subtasksExpanded,
                              ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF2563EB).withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.checklist_rounded,
                                      size: 11,
                                      color: Color(0xFF2563EB),
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      '${task.subtasks.where((s) => s.isCompleted).length}/${task.subtasks.length}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF2563EB),
                                      ),
                                    ),
                                    const SizedBox(width: 2),
                                    Icon(
                                      _subtasksExpanded
                                          ? Icons.expand_less_rounded
                                          : Icons.expand_more_rounded,
                                      size: 13,
                                      color: const Color(0xFF2563EB),
                                    ),
                                  ],
                                ),
                              ),
                            ),

                          if (!task.isCompleted && task.rolloverCount >= 3)
                            GestureDetector(
                              onTap: () => _openRescueTaskSheet(task),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.auto_fix_high_rounded,
                                      size: 11,
                                      color: Color(0xFFD97706),
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'Rescue Task',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFFD97706),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),

                          if (!task.isCompleted &&
                              (task.rolloverCount > 0 ||
                                  (task.estimatedMinutes ?? 0) >= 45))
                            Builder(
                              builder: (ctx) {
                                final pred = ctx
                                    .read<TaskProvider>()
                                    .behaviorPredictionForTask(task.docId);
                                if (pred == null ||
                                    pred.deferralRiskProbability < 0.70) {
                                  return const SizedBox.shrink();
                                }
                                return GestureDetector(
                                  onTap: () => _openRescueTaskSheet(task),
                                  child: _buildMetaChip(
                                    '✨ AI Risk • Split or Time-Block',
                                    const Color(0xFFD97706),
                                  ),
                                );
                              },
                            ),
                        ],
                      ),

                      if (_subtasksExpanded && task.subtasks.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        _buildInlineSubtaskAccordion(task, isDark),
                      ],
                    ],
                  ),
                ),

                if (!task.isCompleted)
                  IconButton(
                    icon: const Icon(
                      Icons.play_circle_outline_rounded,
                      size: 21,
                      color: Color(0xFF2563EB),
                    ),
                    tooltip: 'Focus Sprint',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: () {
                      FocusSprintSheet.show(
                        context,
                        task: task,
                        taskProvider: context.read<TaskProvider>(),
                      );
                    },
                  ),

                // 4. Quick Action Popup Menu
                PopupMenuButton<String>(
                  icon: Icon(
                    Icons.more_vert,
                    size: 20,
                    color: isDark ? Colors.grey.shade400 : Colors.grey.shade500,
                  ),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  onSelected: (value) {
                    if (value == 'edit') {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => EditTaskPage(task: task)),
                      ).then((_) {
                        widget.onEditDone?.call();
                        widget.onTaskStatusChanged?.call();
                      });
                    } else if (value == 'delete') {
                      _deleteTask(task);
                    } else if (value == 'share') {
                      NativeShareService.share(
                        task.detail.trim().isNotEmpty
                            ? "${task.title}\n\n${task.detail}"
                            : task.title,
                      );
                    } else if (value == 'details') {
                      Navigator.push(
                        context,
                        CupertinoPageRoute(builder: (_) => ItemDetailPage(task: task)),
                      );
                    } else if (value == 'analytics') {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => AnalyticsPage(task: task)),
                      );
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: 'edit',
                      child: Row(
                        children: [
                          Icon(Icons.edit_outlined, size: 18),
                          SizedBox(width: 8),
                          Text('Edit'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'details',
                      child: Row(
                        children: [
                          Icon(Icons.info_outline, size: 18),
                          SizedBox(width: 8),
                          Text('Details'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'analytics',
                      child: Row(
                        children: [
                          Icon(Icons.insights, size: 18),
                          SizedBox(width: 8),
                          Text('Analytics'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'share',
                      child: Row(
                        children: [
                          Icon(Icons.share_outlined, size: 18),
                          SizedBox(width: 8),
                          Text('Share'),
                        ],
                      ),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(Icons.delete_outline, size: 18, color: Colors.red),
                          SizedBox(width: 8),
                          Text('Delete', style: TextStyle(color: Colors.red)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Dismissible(
      key: ValueKey('dismiss_task_${task.docId ?? task.title}_${task.date?.millisecondsSinceEpoch}'),
      direction: DismissDirection.horizontal,
      secondaryBackground: Container(
        margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: const Color(0xFF2563EB),
          borderRadius: BorderRadius.circular(16),
        ),
        alignment: Alignment.centerRight,
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Snooze / Focus',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            ),
            SizedBox(width: 8),
            Icon(Icons.schedule_rounded, color: Colors.white, size: 22),
          ],
        ),
      ),
      background: Container(
        margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: const Color(0xFF10B981),
          borderRadius: BorderRadius.circular(16),
        ),
        alignment: Alignment.centerLeft,
        child: const Row(
          children: [
            Icon(Icons.check_circle_rounded, color: Colors.white, size: 26),
            SizedBox(width: 8),
            Text(
              "Complete",
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
      confirmDismiss: (direction) async {
        HapticFeedback.mediumImpact();
        if (direction == DismissDirection.endToStart) {
          await _openQuickSnoozeSheet(task);
          return false;
        }
        await _toggleCompleted();
        if (!context.mounted) return false;
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Task "${task.title}" updated'),
            behavior: SnackBarBehavior.floating,
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () {
                _toggleCompleted();
              },
            ),
          ),
        );
        return false;
      },
      child: card,
    );
  }

  Future<void> _openQuickSnoozeSheet(Task task) async {
    final taskProvider = context.read<TaskProvider>();
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.wb_sunny_outlined, color: Color(0xFF2563EB)),
              title: const Text('Tomorrow AM (9:00 AM)'),
              onTap: () async {
                Navigator.pop(sheetCtx);
                if (task.docId == null) return;
                final tmrw = DateTime.now().add(const Duration(days: 1));
                await taskProvider.updateTaskFields(
                  task.docId!,
                  date: DateTime(tmrw.year, tmrw.month, tmrw.day, 9, 0),
                  scheduledTimeMinutes: 9 * 60,
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.update_rounded, color: Color(0xFF0284C7)),
              title: const Text('+3 Hours'),
              onTap: () async {
                Navigator.pop(sheetCtx);
                if (task.docId == null) return;
                final later = DateTime.now().add(const Duration(hours: 3));
                await taskProvider.updateTaskFields(
                  task.docId!,
                  date: later,
                  scheduledTimeMinutes: later.hour * 60 + later.minute,
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.calendar_today_outlined, color: Color(0xFF64748B)),
              title: const Text('Pick Date'),
              onTap: () async {
                Navigator.pop(sheetCtx);
                final picked = await showDatePicker(
                  context: context,
                  initialDate: task.date ?? DateTime.now(),
                  firstDate: DateTime.now().subtract(const Duration(days: 1)),
                  lastDate: DateTime.now().add(const Duration(days: 365)),
                );
                if (!mounted || picked == null || task.docId == null) return;
                await taskProvider.updateTaskFields(task.docId!, date: picked);
              },
            ),
            ListTile(
              leading: const Icon(Icons.play_circle_outline_rounded, color: Color(0xFF10B981)),
              title: const Text('Focus Sprint'),
              onTap: () {
                Navigator.pop(sheetCtx);
                FocusSprintSheet.show(
                  context,
                  task: task,
                  taskProvider: taskProvider,
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetaChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  Widget _buildInlineSubtaskAccordion(Task task, bool isDark) {
    final taskProvider = context.read<TaskProvider>();
    final firstIncompleteIdx =
        task.subtasks.indexWhere((s) => !s.isCompleted);

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.black.withValues(alpha: 0.25)
            : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (int i = 0; i < task.subtasks.length; i++) ...[
            InkWell(
              onTap: task.docId == null
                  ? null
                  : () => taskProvider.toggleSubtask(
                        task.docId!,
                        task.subtasks[i].id,
                      ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      task.subtasks[i].isCompleted
                          ? Icons.check_box_rounded
                          : Icons.check_box_outline_blank_rounded,
                      size: 18,
                      color: task.subtasks[i].isCompleted
                          ? const Color(0xFF10B981)
                          : Colors.grey,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        task.subtasks[i].title,
                        style: TextStyle(
                          fontSize: 12,
                          decoration: task.subtasks[i].isCompleted
                              ? TextDecoration.lineThrough
                              : null,
                          color: isDark
                              ? Colors.white70
                              : const Color(0xFF334155),
                        ),
                      ),
                    ),
                    if (task.isSequential && i == firstIncompleteIdx)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2563EB).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Up Next',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF2563EB),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _newStepController,
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    hintText: '+ Add step',
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(vertical: 4),
                  ),
                  onSubmitted: (val) async {
                    if (task.docId == null || val.trim().isEmpty) return;
                    await taskProvider.addSubtask(task.docId!, val);
                    if (mounted) _newStepController.clear();
                  },
                ),
              ),
              IconButton(
                icon: const Icon(Icons.add_rounded, size: 18),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                onPressed: () async {
                  final val = _newStepController.text;
                  if (task.docId == null || val.trim().isEmpty) return;
                  await taskProvider.addSubtask(task.docId!, val);
                  if (mounted) _newStepController.clear();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openRescueTaskSheet(Task task) async {
    final taskProvider = context.read<TaskProvider>();
    final analysis = await analyzeTaskPatternsInIsolate(taskProvider.tasks);
    if (!mounted) return;
    final peakHour = analysis.peakCompletionHour;
    final peakPeriod = peakHour >= 12 ? 'PM' : 'AM';
    final peakH12 = peakHour > 12 ? peakHour - 12 : (peakHour == 0 ? 12 : peakHour);
    final peakLabel = '$peakH12:00 $peakPeriod';

    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.call_split_rounded, color: Color(0xFF2563EB)),
              title: const Text('Split into 3 Subtasks'),
              subtitle: const Text('Break down into small actionable steps'),
              onTap: () async {
                Navigator.pop(sheetCtx);
                if (task.docId == null) return;
                final now = DateTime.now().microsecondsSinceEpoch;
                await taskProvider.updateTaskFields(
                  task.docId!,
                  isSequential: true,
                  subtasks: [
                    TaskSubtask(id: 'sub_${now}_1', title: 'Draft outline for ${task.title}'),
                    TaskSubtask(id: 'sub_${now}_2', title: 'Complete core work'),
                    TaskSubtask(id: 'sub_${now}_3', title: 'Final review & wrap up'),
                  ],
                );
                if (mounted) setState(() => _subtasksExpanded = true);
              },
            ),
            ListTile(
              leading: const Icon(Icons.schedule_rounded, color: Color(0xFF10B981)),
              title: Text('Move to Peak Hour ($peakLabel)'),
              subtitle: const Text('Matched to your highest historical completion hour'),
              onTap: () async {
                Navigator.pop(sheetCtx);
                if (task.docId == null) return;
                await taskProvider.updateTaskFields(
                  task.docId!,
                  scheduledTimeMinutes: peakHour * 60,
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.all_inclusive_rounded, color: Color(0xFF64748B)),
              title: const Text('Make Anytime'),
              subtitle: const Text('Clear fixed time and keep in Anytime Today'),
              onTap: () async {
                Navigator.pop(sheetCtx);
                if (task.docId == null) return;
                await taskProvider.updateTaskFields(
                  task.docId!,
                  clearScheduledTime: true,
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}