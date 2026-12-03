import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:medday_flow/utils/alarm_helper.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/task_templates.dart';
import 'package:medday_flow/widgets/ad_banner_widget.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class ItemDetailPage extends StatefulWidget {
  final Task task;

  const ItemDetailPage({super.key, required this.task});

  @override
  State<ItemDetailPage> createState() => _ItemDetailPageState();
}

class _ItemDetailPageState extends State<ItemDetailPage> {
  List<DateTime> completedList = [];
  List<DateTime> notificationTimes = [];
  bool? _currentCompletionStatus;
  bool _isLoading = true;
  bool _nativeAlarmInitialized = false;
  final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();

  // Store recurrence information from task
  NotificationRecurrence? _notificationRecurrence;
  TimeOfDay? _recurrenceTime;
  Map<String, bool>? _selectedDays;

  @override
  void initState() {
    super.initState();
    _currentCompletionStatus = widget.task.isCompleted;

    // Parse recurrence information from task
    _parseRecurrenceInfo();

    // Initialize NativeAlarmHelper and load data
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _initializeNativeAlarmHelper();
      await _loadTaskData();
    });
  }

  void _parseRecurrenceInfo() {
    // Parse notification recurrence type
    if (widget.task.notificationRecurrence != null) {
      final recurrenceString = widget.task.notificationRecurrence!;
      _notificationRecurrence = NotificationRecurrence.values.firstWhere(
        (e) => e.name == recurrenceString,
        orElse: () => NotificationRecurrence.none,
      );
    } else {
      _notificationRecurrence = NotificationRecurrence.none;
    }

    // Parse recurrence time
    if (widget.task.notificationRecurrenceTime != null) {
      final timeMap = widget.task.notificationRecurrenceTime!;
      _recurrenceTime = TimeOfDay(
        hour: timeMap['hour'] ?? 21,
        minute: timeMap['minute'] ?? 0,
      );
    }

    // Parse selected days
    if (widget.task.selectedDays != null) {
      _selectedDays = widget.task.selectedDays!;
    }
  }

  Future<void> _initializeNativeAlarmHelper() async {
    try {
      await NativeAlarmHelper.initialize();
      setState(() {
        _nativeAlarmInitialized = true;
      });
      debugPrint('✅ NativeAlarmHelper initialized successfully');
    } catch (e) {
      debugPrint('❌ NativeAlarmHelper initialization failed: $e');
      setState(() {
        _nativeAlarmInitialized = false;
      });
    }
  }

  // ✅ Helper function to format dates in "Saturday, 23rd August 2025" format
  String _formatDateTime(DateTime? date) {
    if (date == null) return "Not set";

    // Format: Saturday, 23rd August 2025 at 3:30 PM
    final daySuffix = _getDaySuffix(date.day);
    final dateFormat = DateFormat("EEEE, d'$daySuffix' MMMM yyyy 'at' h:mm a");
    return dateFormat.format(date);
  }

  // ✅ Helper function to get day suffix (st, nd, rd, th)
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

  // ✅ Helper function for shorter date format (for lists)
  String _formatShortDateTime(DateTime date) {
    final daySuffix = _getDaySuffix(date.day);
    final dateFormat = DateFormat("EEE, d'$daySuffix' MMM yyyy 'at' h:mm a");
    return dateFormat.format(date);
  }

  Future<void> _loadTaskData() async {
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return;

      final docRef = FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('tasks')
          .doc(widget.task.docId);

      DocumentSnapshot<Map<String, dynamic>> doc;
      try {
        doc = await docRef.get(const GetOptions(source: Source.cache));
        if (!doc.exists) {
          doc = await docRef.get();
        }
      } catch (_) {
        doc = await docRef.get();
      }

      if (!doc.exists) return;

      final data = doc.data()!;
      final loadedCompletionStatus = data['isCompleted'] ?? false;

      final loadedStamps =
          (data['completionStamps'] as List<dynamic>?)
              ?.whereType<Timestamp>()
              .map((ts) => ts.toDate())
              .toList() ??
          [];
      final loadedNotifications =
          (data['notificationTimes'] as List<dynamic>?)
              ?.whereType<Timestamp>()
              .map((ts) => ts.toDate())
              .toList() ??
          [];

      // ✅ Load edit history from Firestore
      final loadedEditHistory =
          (data['editHistory'] as List<dynamic>?)
              ?.map((editMap) => _parseEditHistory(editMap))
              .whereType<TaskEdit>()
              .toList() ??
          [];

      loadedStamps.sort((a, b) => b.compareTo(a));
      loadedNotifications.sort((a, b) => b.compareTo(a));
      loadedEditHistory.sort((a, b) => b.timestamp.compareTo(a.timestamp));

      if (!mounted) return;
      setState(() {
        _currentCompletionStatus = loadedCompletionStatus;
        completedList = loadedStamps;
        notificationTimes = loadedNotifications;
        // ✅ Update the task with loaded edit history
        widget.task.editHistory = loadedEditHistory;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint("Error loading task data: $e");
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ✅ ADD: Helper function to parse EditHistory from Firestore data
  TaskEdit? _parseEditHistory(dynamic editMap) {
    try {
      if (editMap is Map<String, dynamic>) {
        final timestamp = editMap['timestamp'] as Timestamp?;
        final note = editMap['note'] as String?;

        if (timestamp != null) {
          return TaskEdit(timestamp: timestamp.toDate(), note: note);
        }
      }
      return null;
    } catch (e) {
      debugPrint("Error parsing edit history: $e");
      return null;
    }
  }

  @override
  void didUpdateWidget(ItemDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task.docId != widget.task.docId) _loadTaskData();
  }

  // ✅ NEW: Format recurrence information for display
  String _getRecurrenceDescription() {
    if (_notificationRecurrence == null ||
        _notificationRecurrence == NotificationRecurrence.none) {
      return "No recurring notifications";
    }

    final timeStr = _recurrenceTime != null
        ? " at ${_formatTimeOfDay(_recurrenceTime!)}"
        : "";

    switch (_notificationRecurrence!) {
      case NotificationRecurrence.daily:
        return "Daily$timeStr";
      case NotificationRecurrence.weekly:
        final dayOfWeek = widget.task.date?.weekday ?? DateTime.now().weekday;
        final dayName = DateFormat('EEEE').format(
          DateTime(2024, 1, dayOfWeek)
        );
        return "Every $dayName$timeStr";
      case NotificationRecurrence.monthly:
        final dayOfMonth = widget.task.date?.day ?? DateTime.now().day;
        return "Monthly on $dayOfMonth${_getDaySuffix(dayOfMonth)}$timeStr";
      case NotificationRecurrence.custom:
        if (_selectedDays != null && _selectedDays!.isNotEmpty) {
          final selectedDayNames = _getSelectedDayNames();
          return "Custom: ${selectedDayNames.join(', ')} at ${_recurrenceTime != null ? _formatTimeOfDay(_recurrenceTime!) : 'specified time'}";
        }
        return "Custom schedule";
      default:
        return "Single notifications";
    }
  }

  // ✅ NEW: Get selected day names
  List<String> _getSelectedDayNames() {
    if (_selectedDays == null) return [];

    final days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return _selectedDays!.entries
        .where((entry) => entry.value)
        .map((entry) {
          final index = int.tryParse(entry.key);
          return index != null && index >= 1 && index <= 7
              ? days[index - 1]
              : 'Day $entry.key';
        })
        .toList();
  }

  String _formatTimeOfDay(TimeOfDay time) {
    final now = DateTime.now();
    final dateTime = DateTime(now.year, now.month, now.day, time.hour, time.minute);
    return DateFormat.jm().format(dateTime);
  }

  // ✅ NEW: Get recurrence icon
  IconData _getRecurrenceIcon() {
    switch (_notificationRecurrence) {
      case NotificationRecurrence.daily:
        return Icons.repeat;
      case NotificationRecurrence.weekly:
        return Icons.calendar_today;
      case NotificationRecurrence.monthly:
        return Icons.date_range;
      case NotificationRecurrence.custom:
        return Icons.settings;
      case NotificationRecurrence.none:
        return Icons.notifications_none;
      default:
        return Icons.notifications;
    }
  }

  // ✅ NEW: Get recurrence color
  Color _getRecurrenceColor() {
    switch (_notificationRecurrence) {
      case NotificationRecurrence.daily:
        return Colors.blue;
      case NotificationRecurrence.weekly:
        return Colors.green;
      case NotificationRecurrence.monthly:
        return Colors.orange;
      case NotificationRecurrence.custom:
        return Colors.purple;
      case NotificationRecurrence.none:
        return Colors.grey;
      default:
        return Colors.blueGrey;
    }
  }


  Future<void> _toggleCompletion(bool value) async {
    if (!value) {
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

    final user = FirebaseAuth.instance.currentUser;
    if (user == null || widget.task.docId == null) return;

    final now = DateTime.now();
    final nowStamp = Timestamp.fromDate(now.toUtc());

    final currentStamps = List<Timestamp>.from(
      widget.task.completionStamps.map((dt) => Timestamp.fromDate(dt)),
    );

    if (value) {
      final bool exists = currentStamps.any((ts) {
        final dt = ts.toDate().toLocal();
        if (widget.task.taskType == 'DailyTask') return _isSameDay(dt, now);
        if (widget.task.taskType == 'WeeklyTask') return _isSameWeek(dt, now);
        if (widget.task.taskType == 'MonthlyTask') return _isSameMonth(dt, now);
        return false;
      });

      if (!exists) currentStamps.add(nowStamp);
    } else {
      currentStamps.removeWhere((ts) {
        final dt = ts.toDate().toLocal();
        if (widget.task.taskType == 'DailyTask') return _isSameDay(dt, now);
        if (widget.task.taskType == 'WeeklyTask') return _isSameWeek(dt, now);
        if (widget.task.taskType == 'MonthlyTask') return _isSameMonth(dt, now);
        return false;
      });
    }

    setState(() {
      _currentCompletionStatus = value;
      completedList =
          currentStamps.map((ts) => ts.toDate()).toList()
            ..sort((a, b) => b.compareTo(a));
    });

    if (!mounted) return;
    Navigator.pop(context);

    final updateData = <String, dynamic>{
      'isCompleted': value,
      'completedAt': value ? nowStamp : null,
      'completionStamps': currentStamps,
    };

    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('tasks')
          .doc(widget.task.docId)
          .set(updateData, SetOptions(merge: true));
    } catch (e) {
      debugPrint('Failed to update Firestore: $e');
    }
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  bool _isSameWeek(DateTime a, DateTime b) =>
      a.year == b.year && (a.weekday - b.weekday).abs() < 7;

  bool _isSameMonth(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month;

  // ✅ Get task type display info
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

  @override
  Widget build(BuildContext context) {
    final task = widget.task;

    // ✅ Removed: no more full-page spinner. Page renders instantly with
    // the data already on `widget.task`. Async sections fill in when
    // _loadTaskData() completes.

    // ✅ Use new date formatting functions
    final formattedDeadline = _formatDateTime(task.date);
    final formattedCreatedAt = _formatDateTime(task.createdAt);
    final lastCompleted = completedList.isNotEmpty ? completedList.first : null;

    return ScaffoldMessenger(
      key: scaffoldMessengerKey,
      child: Scaffold(
        appBar: AppBar(
          title: const Text("Task Detail"),
          backgroundColor: _getTaskTypeColor().withValues(alpha: 0.1),
          foregroundColor: _getTaskTypeColor(),
          actions: [
            IconButton(
              icon: const Icon(Icons.bookmark_add_outlined),
              tooltip: 'Save as Template',
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                await TaskTemplateStore.saveUserTemplate(
                  TaskTemplate(
                    id: 'tpl_${DateTime.now().millisecondsSinceEpoch}',
                    title: widget.task.title,
                    estimatedMinutes: widget.task.estimatedMinutes,
                    categoryTag: widget.task.categoryTag,
                    isSequential: widget.task.isSequential,
                    steps: widget.task.subtasks.map((s) => s.title).toList(),
                  ),
                );
                if (!mounted) return;
                messenger.showSnackBar(
                  SnackBar(content: Text('Saved "${widget.task.title}" as template.')),
                );
              },
            ),
          ],
        ),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Task Type Header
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
                                task.date == null &&
                                        _getTaskTypeLabel() != 'One-Time Task'
                                    ? "Continues indefinitely"
                                    : "Created ${_formatShortDateTime(task.createdAt)}",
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

                const SizedBox(height: 16),

                // Add initialization status indicator
                if (!_nativeAlarmInitialized)
                  Container(
                    padding: const EdgeInsets.all(8),
                    color: Colors.orange[100],
                    child: Row(
                      children: [
                        Icon(Icons.info, color: Colors.orange[800]),
                        const SizedBox(width: 8),
                        const Text(
                          'Initializing alarm system...',
                          style: TextStyle(color: Colors.orange),
                        ),
                      ],
                    ),
                  ),

                // Task Title and Details
                Card(
                  elevation: 2,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          task.title,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          task.detail.isNotEmpty ? task.detail : "No details.",
                          style: const TextStyle(
                            fontSize: 18,
                            color: Colors.grey,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 16),

                // ✅ Date & Time Information with new formatting
                Card(
                  elevation: 2,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          task.date == null &&
                                  _getTaskTypeLabel() != 'One-Time Task'
                              ? "Recurring Schedule"
                              : "Deadline",
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Icon(
                              Icons.calendar_today,
                              color:
                                  task.date == null ? Colors.grey : Colors.blue,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                task.date == null
                                    ? (_getTaskTypeLabel() != 'One-Time Task'
                                        ? "Recurs indefinitely"
                                        : "No deadline set")
                                    : formattedDeadline,
                                style: TextStyle(
                                  color: Colors.grey,
                                  fontStyle:
                                      task.date == null
                                          ? FontStyle.italic
                                          : FontStyle.normal,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const Icon(Icons.history, color: Colors.grey),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                "Created on: $formattedCreatedAt",
                                style: const TextStyle(color: Colors.grey),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 16),

                // ✅ NEW: Notification Type Information
                Card(
                  elevation: 2,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              _getRecurrenceIcon(),
                              color: _getRecurrenceColor(),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                "Notification Schedule",
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: _getRecurrenceColor(),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: _getRecurrenceColor().withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: _getRecurrenceColor().withValues(alpha: 0.3),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _getRecurrenceDescription(),
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                  color: _getRecurrenceColor(),
                                ),
                              ),
                              if (_notificationRecurrence != NotificationRecurrence.none)
                                ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    _getNotificationDetails(),
                                    style: const TextStyle(
                                      fontSize: 14,
                                      color: Colors.grey,
                                    ),
                                  ),
                                ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (_notificationRecurrence == NotificationRecurrence.none &&
                            notificationTimes.isNotEmpty)
                          Text(
                            "${notificationTimes.length} single notification(s) scheduled",
                            style: const TextStyle(
                              fontSize: 14,
                              color: Colors.grey,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 16),

                // Completion Status
                Card(
                  elevation: 2,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          "Completion Status",
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            const Icon(Icons.flag),
                            const SizedBox(width: 8),
                            GestureDetector(
                              onTap:
                                  () => _toggleCompletion(
                                    !(_currentCompletionStatus ?? false),
                                  ),
                              child: Chip(
                                label: Text(
                                  _currentCompletionStatus!
                                      ? "Completed"
                                      : "Pending",
                                ),
                                backgroundColor:
                                    _currentCompletionStatus!
                                        ? Colors.green
                                        : Colors.red,
                              ),
                            ),
                          ],
                        ),
                        if (lastCompleted != null) ...[
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              const Icon(Icons.check_circle_outline),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  task.taskType != 'oneTime'
                                      ? "Last Completed: ${_formatDateTime(lastCompleted)}"
                                      : "Completed At: ${_formatDateTime(lastCompleted)}",
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

                if (task.taskType != 'oneTime') ...[
                  const SizedBox(height: 16),
                  _buildCompletionTimesExpansion(),
                ],
                const SizedBox(height: 16),
                _buildNotificationTimesExpansion(),
                const SizedBox(height: 16),
                _buildEditHistory(),
              ],
            ),
          ),
        ),
        bottomNavigationBar: const AdBannerWidget(),
      ),
    );
  }

  // ✅ NEW: Get detailed notification information
  String _getNotificationDetails() {
    switch (_notificationRecurrence) {
      case NotificationRecurrence.daily:
        return "• Will repeat every day\n• Uses exact Android alarms for reliability\n• Can work offline";
      case NotificationRecurrence.weekly:
        return "• Will repeat every week on the same day\n• Android AlarmManager ensures delivery\n• Persistent until dismissed";
      case NotificationRecurrence.monthly:
        return "• Will repeat every month on the same date\n• Hybrid system: Android alarms + push\n• Adaptive to system restrictions";
      case NotificationRecurrence.custom:
        if (_selectedDays != null && _selectedDays!.isNotEmpty) {
          final selectedCount = _selectedDays!.values.where((v) => v).length;
          return "• Will repeat on $selectedCount selected day(s)\n• Smart scheduling to avoid conflicts\n• Battery-optimized where possible";
        }
        return "• Custom schedule configured\n• Flexible notification timing";
      case NotificationRecurrence.none:
        return "• Single notifications only\n• Schedule multiple times if needed\n• Direct to alarm system for reliability";
      default:
        return "• Standard notification schedule";
    }
  }

  // ✅ UPDATED: Show loading indicator inside the expansion instead of
  // blocking the whole page.
  Widget _buildCompletionTimesExpansion() => Card(
    elevation: 2,
    child: ExpansionTile(
      leading: const Icon(Icons.list_alt),
      title: const Text("Completion History"),
      children: _isLoading
          ? [
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
            ]
          : completedList.isEmpty
              ? [
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Center(
                      child: Text(
                        "No completion times available",
                        style: TextStyle(color: Colors.grey),
                      ),
                    ),
                  ),
                ]
              : completedList
                  .map(
                    (date) => ListTile(
                      leading: const Icon(Icons.check, color: Colors.green),
                      title: Text(_formatShortDateTime(date)),
                    ),
                  )
                  .toList(),
    ),
  );

  // ✅ UPDATED: Same loading-in-place pattern.
  Widget _buildNotificationTimesExpansion() {
    final slots = widget.task.sortedNotificationTimeSlots;
    final lead = widget.task.reminderLeadMinutes;
    return Card(
      elevation: 2,
      child: ExpansionTile(
        leading: const Icon(Icons.notifications),
        title: const Text("Scheduled Notifications"),
        subtitle: Text(
          widget.task.formattedNotificationSummary(context),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        children: _isLoading
            ? [
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
              ]
            : (slots.isEmpty && notificationTimes.isEmpty)
                ? [
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: Text(
                          "No notifications scheduled",
                          style: TextStyle(color: Colors.grey),
                        ),
                      ),
                    ),
                  ]
                : [
                    if (slots.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: slots.map((slot) {
                                final tod = Task.parseHhMm(slot);
                                final formatted = tod != null
                                    ? MaterialLocalizations.of(context)
                                        .formatTimeOfDay(tod)
                                    : slot;
                                return Chip(
                                  avatar: Icon(
                                    Icons.notifications_active,
                                    size: 16,
                                    color: _getRecurrenceColor(),
                                  ),
                                  label: Text(
                                    lead > 0
                                        ? '$formatted (-${lead}m)'
                                        : formatted,
                                  ),
                                );
                              }).toList(),
                            ),
                            if (_notificationRecurrence !=
                                NotificationRecurrence.none) ...[
                              const SizedBox(height: 8),
                              Text(
                                _getRecurrenceDescription(),
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey,
                                ),
                              ),
                            ],
                          ],
                        ),
                      )
                    else
                      ...notificationTimes.map(
                        (date) => ListTile(
                          leading: Icon(
                            Icons.notifications_active,
                            color: _getRecurrenceColor(),
                          ),
                          title: Text(_formatShortDateTime(date)),
                          subtitle: _notificationRecurrence !=
                                  NotificationRecurrence.none
                              ? Text(_getRecurrenceDescription())
                              : const Text("Single notification"),
                        ),
                      ),
                  ],
      ),
    );
  }

  // ✅ UPDATED: Same loading-in-place pattern.
  Widget _buildEditHistory() => Card(
    elevation: 2,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "📜 Edit History",
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (widget.task.editHistory.isEmpty)
            const Text(
              "No edits made yet.",
              style: TextStyle(fontSize: 16, color: Colors.grey),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children:
                  widget.task.editHistory.map((edit) {
                    final formattedEditTime = _formatShortDateTime(
                      edit.timestamp,
                    );
                    return ListTile(
                      leading: const Icon(Icons.edit_note),
                      title: Text(formattedEditTime),
                      subtitle:
                          edit.note != null && edit.note!.isNotEmpty
                              ? Text(edit.note!)
                              : const Text("No note"),
                      contentPadding: EdgeInsets.zero,
                    );
                  }).toList(),
            ),
        ],
      ),
    ),
  );

}

// ✅ ADD: NotificationRecurrence enum (same as in AddTaskPage)
enum NotificationRecurrence { none, daily, weekly, monthly, custom }