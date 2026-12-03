import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/screens/home.dart';
import 'package:medday_flow/services/on_device_ml_service.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/task_nlp_parser.dart';
import 'package:medday_flow/widgets/habit_stack_prompt_banner.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

class TaskProvider extends ChangeNotifier {
  List<Task> _tasks = [];
  List<Task> _displayTasks = [];
  final Map<String, Task> _tasksById = {};
  List<Task> _activeIncompleteTasks = [];
  List<Task> _recentCompletedTasks = [];
  final Set<String> _dirtyTaskIds = {};
  final Set<String> _pendingTaskWriteIds = {};
  bool _isLoading = true;
  bool _isInitialLoading = true;
  Timer? _initialLoadingTimeout;
  String _searchQuery = "";
  String? _subscribedUserId;
  final ValueNotifier<HabitStackTrigger?> habitStackTrigger = ValueNotifier<HabitStackTrigger?>(null);

  @visibleForTesting
  int debugFirestoreWriteCount = 0;

  @visibleForTesting
  int debugHabitStackTriggerCount = 0;

  @visibleForTesting
  int debugBehaviorBatchCallCount = 0;

  // Batched O(1) ML behavioral predictions per task ID
  final Map<String, TaskBehaviorPrediction> _behaviorPredictionsByTaskId = {};
  String? _lastBehaviorFingerprint;
  int _behaviorBatchSeq = 0;

  TaskBehaviorPrediction? behaviorPredictionForTask(String? taskId) {
    if (taskId == null || taskId.isEmpty) return null;
    return _behaviorPredictionsByTaskId[taskId];
  }

  Future<void> refreshBatchedBehaviorPredictions({bool force = false}) async {
    final candidates = _activeIncompleteTasks
        .where(
          (t) =>
              !t.isCompleted &&
              (t.docId != null && t.docId!.isNotEmpty) &&
              (t.rolloverCount > 0 || (t.estimatedMinutes ?? 0) >= 45),
        )
        .toList();

    final fingerprint = candidates
        .map(
          (t) =>
              '${t.docId}:${t.rolloverCount}:${t.estimatedMinutes ?? 30}:${t.subtasks.length}:${t.priority ?? ""}:${t.scheduledTimeMinutes ?? -1}',
        )
        .join('|');

    if (!force && fingerprint == _lastBehaviorFingerprint) {
      return;
    }

    if (candidates.isEmpty) {
      _lastBehaviorFingerprint = fingerprint;
      if (_behaviorPredictionsByTaskId.isNotEmpty) {
        _behaviorPredictionsByTaskId.clear();
        notifyListeners();
      }
      return;
    }

    final seq = ++_behaviorBatchSeq;
    debugBehaviorBatchCallCount++;
    final now = DateTime.now();
    final inputs = candidates
        .map(
          (t) => TaskBehaviorInput(
            hour: now.hour,
            dayOfWeek: now.weekday,
            estimatedMinutes: t.estimatedMinutes ?? 30,
            rolloverCount: t.rolloverCount,
            subtasksCount: t.subtasks.length,
            isHighPriority: (t.priority ?? '').toLowerCase() == 'high',
            hasScheduledTime: t.scheduledTimeMinutes != null,
          ),
        )
        .toList();

    final preds = await OnDeviceMlService.predictTaskBehaviorBatch(inputs);
    if (seq != _behaviorBatchSeq) return;

    _behaviorPredictionsByTaskId.clear();
    for (int i = 0; i < candidates.length && i < preds.length; i++) {
      final id = candidates[i].docId;
      if (id != null && id.isNotEmpty) {
        _behaviorPredictionsByTaskId[id] = preds[i];
      }
    }
    _lastBehaviorFingerprint = fingerprint;
    notifyListeners();
  }

  // Memoized task filtering & counts for O(1) widget builds
  final Map<TaskFilter, List<Task>> _filteredTasksCache = {};
  int? _cachedCompletedCount;
  int? _cachedIncompleteCount;
  int? _cachedOverdueCount;
  DateTime? _cacheTimestampDay;

  void _invalidateTaskCache() {
    _filteredTasksCache.clear();
    _cachedCompletedCount = null;
    _cachedIncompleteCount = null;
    _cachedOverdueCount = null;
    unawaited(refreshBatchedBehaviorPredictions());
  }

  void _checkDayRolloverCache() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_cacheTimestampDay != today) {
      _cacheTimestampDay = today;
      _invalidateTaskCache();
    }
  }

  List<Task> get tasks => _tasks;
  List<Task> get displayTasks => _displayTasks;
  List<Task> get activeIncompleteTasks => List.unmodifiable(_activeIncompleteTasks);
  List<Task> get recentCompletedTasks => List.unmodifiable(_recentCompletedTasks);
  Set<String> get dirtyTaskIds => Set.unmodifiable(_dirtyTaskIds);
  Set<String> get pendingTaskWriteIds => Set.unmodifiable(_pendingTaskWriteIds);
  bool get isLoading => _isLoading;
  bool get isInitialLoading => _isInitialLoading;
  String get searchQuery => _searchQuery;

  bool isTaskWriteInFlight(String docId) => _pendingTaskWriteIds.contains(docId);

  void markTaskWriteInFlight(String docId) {
    if (docId.isNotEmpty) {
      _pendingTaskWriteIds.add(docId);
    }
  }

  void clearTaskWriteInFlight(String docId) {
    _pendingTaskWriteIds.remove(docId);
  }

  /// Write-once guard: returns true if marking [docId] as [targetIsCompleted]
  /// is redundant (already completed in memory or write already in flight) in strict O(1) time.
  bool shouldSkipTaskCompletion(String docId, bool targetIsCompleted) {
    if (_pendingTaskWriteIds.contains(docId)) return true;
    if (!targetIsCompleted) return false;

    final existing = _tasksById[docId];
    if (existing != null) {
      return existing.isCompleted || getEffectiveCompletionStatus(existing);
    }
    return false;
  }

  /// Compares two [Task] instances field-by-field to skip redundant Firestore updates.
  static bool areTaskFieldsEqual(Task a, Task b) {
    if (a.title.trim() != b.title.trim()) return false;
    if (a.detail.trim() != b.detail.trim()) return false;
    if (a.isCompleted != b.isCompleted) return false;
    if (a.taskType != b.taskType) return false;
    if (a.date?.millisecondsSinceEpoch != b.date?.millisecondsSinceEpoch) return false;
    if (a.notificationRecurrence != b.notificationRecurrence) return false;
    if ((a.notificationRecurrenceTime?['hour']) != (b.notificationRecurrenceTime?['hour']) ||
        (a.notificationRecurrenceTime?['minute']) != (b.notificationRecurrenceTime?['minute'])) {
      return false;
    }
    final daysA = a.selectedDays ?? const <String, bool>{};
    final daysB = b.selectedDays ?? const <String, bool>{};
    if (daysA.length != daysB.length) return false;
    for (final entry in daysA.entries) {
      if (daysB[entry.key] != entry.value) return false;
    }
    if (a.notificationTimes.length != b.notificationTimes.length) return false;
    for (int i = 0; i < a.notificationTimes.length; i++) {
      if (a.notificationTimes[i].millisecondsSinceEpoch !=
          b.notificationTimes[i].millisecondsSinceEpoch) {
        return false;
      }
    }
    return true;
  }

  void markTaskDirty(String taskId) {
    if (taskId.isNotEmpty) {
      _dirtyTaskIds.add(taskId);
    }
  }

  void markTasksDirty(Iterable<String> taskIds) {
    _dirtyTaskIds.addAll(taskIds.where((id) => id.isNotEmpty));
  }

  void clearDirtyTasks() {
    _dirtyTaskIds.clear();
  }

  void _partitionActiveAndCompletedTasks(List<Task> sourceTasks) {
    final now = DateTime.now();
    final fourteenDaysAgo = now.subtract(const Duration(days: 14));
    final List<Task> active = [];
    final List<Task> completed = [];

    for (final task in sourceTasks) {
      if (getEffectiveCompletionStatus(task)) {
        final compDate = task.completedAt ?? task.date ?? task.createdAt;
        if (!compDate.isBefore(fourteenDaysAgo)) {
          completed.add(task);
        }
      } else {
        active.add(task);
      }
    }

    if (completed.length > 100) {
      completed.sort((a, b) =>
          (b.completedAt ?? b.createdAt).compareTo(a.completedAt ?? a.createdAt));
      _recentCompletedTasks = completed.take(100).toList();
    } else {
      _recentCompletedTasks = completed;
    }
    _activeIncompleteTasks = active;
  }

  // Analytics & Dashboard Summary Getters (Memoized)
  int get totalTasksCount => _displayTasks.length;
  
  int get completedTasksCount {
    _checkDayRolloverCache();
    return _cachedCompletedCount ??=
        _displayTasks.where((t) => getEffectiveCompletionStatus(t)).length;
  }

  int get incompleteTasksCount {
    _checkDayRolloverCache();
    return _cachedIncompleteCount ??=
        _displayTasks.where((t) => !getEffectiveCompletionStatus(t) && !isTaskOverdue(t)).length;
  }

  int get overdueTasksCount {
    _checkDayRolloverCache();
    return _cachedOverdueCount ??=
        _displayTasks.where((t) => !getEffectiveCompletionStatus(t) && isTaskOverdue(t)).length;
  }

  double get completionRate {
    if (_displayTasks.isEmpty) return 0.0;
    return (completedTasksCount / _displayTasks.length).clamp(0.0, 1.0);
  }

  void setSearchQuery(String query) {
    final trimmed = query.trim().toLowerCase();
    if (_searchQuery != trimmed) {
      _searchQuery = trimmed;
      _filteredTasksCache.clear();
      notifyListeners();
    }
  }

  void clearSearch() {
    if (_searchQuery.isNotEmpty) {
      _searchQuery = "";
      _filteredTasksCache.clear();
      notifyListeners();
    }
  }

  bool _quickWinsOnly = false;
  bool get quickWinsOnly => _quickWinsOnly;

  bool _highPriorityOnly = false;
  bool get highPriorityOnly => _highPriorityOnly;

  String? _activeTagFilter;
  String? get activeTagFilter => _activeTagFilter;

  DateTime? _selectedWorkloadDate;
  DateTime? get selectedWorkloadDate => _selectedWorkloadDate;

  List<Task> _recentlyUnblockedTasks = [];
  List<Task> get recentlyUnblockedTasks => List.unmodifiable(_recentlyUnblockedTasks);

  void clearRecentlyUnblockedTasks() {
    _recentlyUnblockedTasks = [];
  }

  void toggleQuickWinsOnly() {
    _quickWinsOnly = !_quickWinsOnly;
    _filteredTasksCache.clear();
    notifyListeners();
  }

  void toggleHighPriorityOnly() {
    _highPriorityOnly = !_highPriorityOnly;
    _filteredTasksCache.clear();
    notifyListeners();
  }

  void setTagFilter(String? tag) {
    final normalized = tag?.trim().toLowerCase();
    _activeTagFilter = (_activeTagFilter == normalized) ? null : normalized;
    _filteredTasksCache.clear();
    notifyListeners();
  }

  void setSelectedWorkloadDate(DateTime? date) {
    if (date == null) {
      _selectedWorkloadDate = null;
    } else {
      final norm = DateTime(date.year, date.month, date.day);
      if (_selectedWorkloadDate == norm) {
        _selectedWorkloadDate = null;
      } else {
        _selectedWorkloadDate = norm;
      }
    }
    _filteredTasksCache.clear();
    notifyListeners();
  }

  List<String> get availableCategoryTags {
    final Set<String> tags = {};
    for (final t in _displayTasks) {
      if (t.categoryTag != null && t.categoryTag!.trim().isNotEmpty) {
        tags.add(t.categoryTag!.trim().toLowerCase());
      }
    }
    final list = tags.toList()..sort();
    return list;
  }

  bool isTaskBlocked(Task task) {
    final blockerId = task.blockedByTaskId;
    if (blockerId == null || blockerId.isEmpty) return false;
    final blocker = _tasksById[blockerId];
    if (blocker == null) return false;
    return !getEffectiveCompletionStatus(blocker);
  }

  List<Task> waitingOnPrerequisiteTasks() {
    return _displayTasks
        .where((t) => !getEffectiveCompletionStatus(t) && isTaskBlocked(t))
        .toList();
  }

  /// Returns whether [task] matches [rawQuery] including power operators
  /// (`p:high`, `tag:work`, `due:today`, `due:week`, `time:<30m`).
  bool matchesSearchQuery(Task task, String rawQuery, {DateTime? now}) {
    final query = rawQuery.trim().toLowerCase();
    if (query.isEmpty) return true;

    final refNow = now ?? DateTime.now();
    final today = DateTime(refNow.year, refNow.month, refNow.day);
    final tokens = query.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
    final List<String> plainTerms = [];

    for (final token in tokens) {
      if (token.startsWith('p:')) {
        final targetPrio = token.substring(2);
        if ((task.priority ?? '').toLowerCase() != targetPrio) return false;
      } else if (token.startsWith('tag:')) {
        final targetTag = token.substring(4);
        if ((task.categoryTag ?? '').toLowerCase() != targetTag) return false;
      } else if (token == 'due:today') {
        if (task.date == null) return false;
        final d = task.date!.toLocal();
        if (d.year != today.year || d.month != today.month || d.day != today.day) {
          return false;
        }
      } else if (token == 'due:week') {
        if (task.date == null) return false;
        final d = task.date!.toLocal();
        final norm = DateTime(d.year, d.month, d.day);
        if (norm.isBefore(today) ||
            norm.isAfter(today.add(const Duration(days: 7)))) {
          return false;
        }
      } else if (token.startsWith('time:<')) {
        final rawMins = token.substring(6).replaceAll('m', '');
        final maxMins = int.tryParse(rawMins);
        if (maxMins != null) {
          if (task.estimatedMinutes == null || task.estimatedMinutes! >= maxMins) {
            return false;
          }
        }
      } else {
        plainTerms.add(token);
      }
    }

    if (plainTerms.isEmpty) return true;
    final haystack =
        '${task.title} ${task.detail} ${task.categoryTag ?? ''}'.toLowerCase();
    return plainTerms.every(haystack.contains);
  }

  // Helper to get start of week (Monday)
  DateTime _getWeekStart(DateTime date) {
    final weekday = date.weekday;
    final daysFromMonday = (weekday + 6) % 7;
    return DateTime(date.year, date.month, date.day - daysFromMonday);
  }

  // Check and update ALL tasks' completion status when fetched
  Future<List<Task>> _updateTasksCompletionStatus(List<Task> fetchedTasks, User user, bool isFromCache) async {
    final List<Task> updatedTasks = [];
    final List<Task> tasksToReset = [];
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final currentWeekStart = _getWeekStart(now);
    final currentMonth = DateTime(now.year, now.month);

    for (var task in fetchedTasks) {
      Task updatedTask = Task(
        docId: task.docId,
        title: task.title,
        detail: task.detail,
        date: task.date,
        createdAt: task.createdAt,
        isCompleted: task.isCompleted,
        completedAt: task.completedAt,
        taskType: task.taskType,
      );

      // For one-time tasks, just use the stored status
      if (task.taskType == 'oneTime') {
        updatedTasks.add(updatedTask);
        continue;
      }

      // For recurring tasks that are marked as completed
      if (task.isCompleted && task.completedAt != null) {
        final completedDate = task.completedAt!;
        bool needsReset = false;

        switch (task.taskType) {
          case 'DailyTask':
            final completedDay = DateTime(
              completedDate.year,
              completedDate.month,
              completedDate.day,
            );
            needsReset = completedDay.isBefore(today);
            break;

          case 'WeeklyTask':
            final completedWeekStart = _getWeekStart(completedDate);
            needsReset = completedWeekStart.isBefore(currentWeekStart);
            break;

          case 'MonthlyTask':
            final completedMonth = DateTime(completedDate.year, completedDate.month);
            needsReset = completedMonth.isBefore(currentMonth);
            break;
        }

        if (needsReset) {
          updatedTask = updatedTask.copyWith(
            isCompleted: false,
            completedAt: null,
          );
          tasksToReset.add(task);
        }
      }

      updatedTasks.add(updatedTask);
    }

    // Update Firestore for tasks that need reset in background (only if we have true server data)
    // We don't want to overwrite the server based on stale offline cache!
    if (tasksToReset.isNotEmpty && !isFromCache) {
      _resetTasksInFirestore(tasksToReset, user);
    }

    return updatedTasks;
  }

  // Reset tasks in Firestore
  Future<void> _resetTasksInFirestore(List<Task> tasksToReset, User user) async {
    try {
      final batch = FirebaseFirestore.instance.batch();

      for (var task in tasksToReset) {
        final taskRef = FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .collection('tasks')
            .doc(task.docId);

        batch.update(taskRef, {
          'isCompleted': false,
          'completedAt': null,
          'lastResetAt': FieldValue.serverTimestamp(),
        });
      }

      await batch.commit();
      debugPrint("✅ Auto-reset ${tasksToReset.length} recurring tasks");
    } catch (e) {
      debugPrint("❌ Error auto-resetting tasks: $e");
    }
  }

  // Get effective completion status for display (synchronous)
  bool getEffectiveCompletionStatus(Task task) {
    if (task.taskType == 'oneTime') {
      return task.isCompleted;
    }

    if (!task.isCompleted || task.completedAt == null) {
      return false;
    }

    final now = DateTime.now();
    final completedDate = task.completedAt!;

    switch (task.taskType) {
      case 'DailyTask':
        return completedDate.year == now.year &&
            completedDate.month == now.month &&
            completedDate.day == now.day;

      case 'WeeklyTask':
        final currentWeekStart = _getWeekStart(now);
        final completedWeekStart = _getWeekStart(completedDate);
        return completedWeekStart.year == currentWeekStart.year &&
            completedWeekStart.month == currentWeekStart.month &&
            completedWeekStart.day == currentWeekStart.day;

      case 'MonthlyTask':
        return completedDate.year == now.year &&
            completedDate.month == now.month;

      default:
        return task.isCompleted;
    }
  }

  bool isTaskOverdue(Task task) {
    if (getEffectiveCompletionStatus(task)) return false;
    if (task.date == null) return false;
    return task.date!.isBefore(DateTime.now());
  }

  bool isTaskUpcoming(Task task) {
    if (getEffectiveCompletionStatus(task)) return false;
    if (task.date == null) return false;
    final now = DateTime.now();
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);
    return task.date!.isAfter(todayEnd);
  }

  List<Task> getFilteredTasks(TaskFilter filter) {
    _checkDayRolloverCache();
    final cached = _filteredTasksCache[filter];
    if (cached != null) return cached;

    final computed = _displayTasks.where((task) {
      final effectiveCompleted = getEffectiveCompletionStatus(task);

      final matchesFilter = switch (filter) {
        TaskFilter.upcoming => isTaskUpcoming(task),
        TaskFilter.completed => effectiveCompleted,
        TaskFilter.incomplete => !effectiveCompleted && !isTaskOverdue(task),
        TaskFilter.overdue => !effectiveCompleted && isTaskOverdue(task),
        TaskFilter.all => true,
      };

      if (!matchesFilter) return false;
      if (_quickWinsOnly &&
          (task.estimatedMinutes == null || task.estimatedMinutes! > 15)) {
        return false;
      }
      if (_highPriorityOnly && (task.priority ?? '').toLowerCase() != 'high') {
        return false;
      }
      if (_activeTagFilter != null &&
          (task.categoryTag ?? '').toLowerCase() != _activeTagFilter) {
        return false;
      }
      if (_selectedWorkloadDate != null) {
        if (task.date == null) return false;
        final d = task.date!.toLocal();
        if (d.year != _selectedWorkloadDate!.year ||
            d.month != _selectedWorkloadDate!.month ||
            d.day != _selectedWorkloadDate!.day) {
          return false;
        }
      }

      if (_searchQuery.isEmpty) return true;
      return matchesSearchQuery(task, _searchQuery);
    }).toList();

    _filteredTasksCache[filter] = computed;
    return computed;
  }

  int getTaskCount(TaskFilter filter) {
    return getFilteredTasks(filter).length;
  }

  Color getFilterColor(TaskFilter filter) {
    return switch (filter) {
      TaskFilter.all => const Color(0xFF2563EB),
      TaskFilter.upcoming => const Color(0xFF8B5CF6),
      TaskFilter.completed => const Color(0xFF10B981),
      TaskFilter.incomplete => const Color(0xFFF59E0B),
      TaskFilter.overdue => const Color(0xFFEF4444),
    };
  }

  StreamSubscription<QuerySnapshot>? _taskSubscription;
  StreamSubscription<QuerySnapshot>? _recentCompletedSubscription;
  List<Task> _latestIncompleteStreamTasks = [];
  List<Task> _latestCompletedStreamTasks = [];

  /// Maximum active/recent tasks hydrated on startup to keep cold-start LevelDB reads fast.
  static const int maxActiveTasksQueryLimit = 250;
  static const int maxRecentCompletedLimit = 50;

  void _rebuildCombinedTaskLists() {
    final Map<String, Task> merged = {};
    for (final t in _latestIncompleteStreamTasks) {
      if (t.docId != null) merged[t.docId!] = t;
    }
    for (final t in _latestCompletedStreamTasks) {
      if (t.docId != null && !merged.containsKey(t.docId!)) {
        merged[t.docId!] = t;
      }
    }
    final combined = merged.values.toList()
      ..sort((a, b) {
        final orderCmp = a.sortOrder.compareTo(b.sortOrder);
        if (orderCmp != 0) return orderCmp;
        return b.createdAt.compareTo(a.createdAt);
      });

    _tasks = combined;
    _displayTasks = List<Task>.from(combined);
    _tasksById
      ..clear()
      ..addEntries(
        _displayTasks
            .where((t) => t.docId != null && t.docId!.isNotEmpty)
            .map((t) => MapEntry(t.docId!, t)),
      );
    _partitionActiveAndCompletedTasks(_displayTasks);
    _invalidateTaskCache();
    _isLoading = false;
    _isInitialLoading = false;
    notifyListeners();
  }

  Future<void> fetchTasks(User user, {bool showLoading = false}) async {
    if (!showLoading &&
        _subscribedUserId == user.uid &&
        _taskSubscription != null &&
        !_isInitialLoading) {
      return;
    }
    _subscribedUserId = user.uid;

    if (showLoading || _tasks.isEmpty) {
      _isLoading = true;
      notifyListeners();
    }

    _initialLoadingTimeout?.cancel();
    _initialLoadingTimeout = Timer(const Duration(milliseconds: 1200), () {
      if (_isInitialLoading) {
        debugPrint("TaskProvider: Initial hydration safety timeout reached (1200ms fallback)");
        _isInitialLoading = false;
        _isLoading = false;
        notifyListeners();
      }
    });

    _taskSubscription?.cancel();
    _recentCompletedSubscription?.cancel();

    final tasksRef = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('tasks');

    // 1. Primary stream: active/incomplete tasks (single-field filter, no composite index needed; sorted in Dart)
    _taskSubscription = tasksRef
        .where('isCompleted', isEqualTo: false)
        .limit(maxActiveTasksQueryLimit)
        .snapshots()
        .listen((snapshot) async {
      _initialLoadingTimeout?.cancel();
      _initialLoadingTimeout = null;

      final tasks = snapshot.docs
          .map((doc) => Task.fromMap(doc.data(), docId: doc.id))
          .toList();

      _latestIncompleteStreamTasks = await _updateTasksCompletionStatus(
        tasks,
        user,
        snapshot.metadata.isFromCache,
      );
      _rebuildCombinedTaskLists();
    }, onError: (error) {
      debugPrint("Error listening to active tasks: $error");
      _initialLoadingTimeout?.cancel();
      _initialLoadingTimeout = null;
      _isLoading = false;
      _isInitialLoading = false;
      notifyListeners();
    });

    // 2. Bounded recent-completed stream (.limit(50)) without composite index requirement
    _recentCompletedSubscription = tasksRef
        .where('isCompleted', isEqualTo: true)
        .limit(maxRecentCompletedLimit)
        .snapshots()
        .listen((snapshot) async {
      final completed = snapshot.docs
          .map((doc) => Task.fromMap(doc.data(), docId: doc.id))
          .toList();
      _latestCompletedStreamTasks = await _updateTasksCompletionStatus(
        completed,
        user,
        snapshot.metadata.isFromCache,
      );
      _rebuildCombinedTaskLists();
    }, onError: (error) {
      debugPrint("Error listening to recent completed tasks: $error");
    });
  }

  @override
  void dispose() {
    _initialLoadingTimeout?.cancel();
    _taskSubscription?.cancel();
    _recentCompletedSubscription?.cancel();
    habitStackTrigger.dispose();
    super.dispose();
  }

  /// Evaluates whether completing [task] triggers any habit-stacked medication doses.
  void checkHabitStackOnTaskCompleted({
    required Task task,
    required MedicationProvider medicationProvider,
  }) {
    final now = DateTime.now();
    final todayLogical = MedicationIntake.getLogicalDate(now);

    for (final schedule in medicationProvider.activeSchedules) {
      if (!schedule.isHabitStacked) continue;

      final matchesTask = (schedule.linkedTaskId != null && schedule.linkedTaskId == task.docId) ||
          (schedule.linkedTaskTitle != null &&
              schedule.linkedTaskTitle!.trim().toLowerCase() == task.title.trim().toLowerCase());

      if (!matchesTask) continue;

      // Find today's intakes for this schedule
      final intakesForToday = schedule.generateIntakesForDate(todayLogical);
      for (final candidateIntake in intakesForToday) {
        // Resolve latest status from provider
        final liveIntake = medicationProvider.selectedDateIntakes.firstWhere(
          (i) => i.intakeId == candidateIntake.intakeId,
          orElse: () => candidateIntake,
        );

        if (liveIntake.status != IntakeStatus.taken &&
            liveIntake.status != IntakeStatus.skipped) {
          debugHabitStackTriggerCount++;
          habitStackTrigger.value = HabitStackTrigger(
            taskId: task.docId ?? '',
            taskTitle: task.title,
            completedAt: now,
            schedule: schedule,
            intake: liveIntake,
          );
          return;
        }
      }
    }
  }

  // Optimistic UI state updaters
  void insertTaskOptimistically(Task newTask) {
    _tasks.removeWhere((t) => t.docId == newTask.docId);
    _displayTasks.removeWhere((t) => t.docId == newTask.docId);
    _tasks.insert(0, newTask);
    _displayTasks.insert(0, newTask);
    if (newTask.docId != null && newTask.docId!.isNotEmpty) {
      _tasksById[newTask.docId!] = newTask;
      markTaskDirty(newTask.docId!);
    }
    _partitionActiveAndCompletedTasks(_displayTasks);
    _invalidateTaskCache();
    notifyListeners();
  }

  void replaceTaskOptimistically(Task updatedTask) {
    final docId = updatedTask.docId;
    if (docId != null && _tasksById.containsKey(docId)) {
      if (areTaskFieldsEqual(_tasksById[docId]!, updatedTask)) {
        return; // Unchanged task: skip dirty marking & UI rebuild in O(1)
      }
      _tasksById[docId] = updatedTask;
    }
    final index = _displayTasks.indexWhere((t) => t.docId == docId);
    if (index != -1) {
      _displayTasks[index] = updatedTask;
    }
    final taskIndex = _tasks.indexWhere((t) => t.docId == docId);
    if (taskIndex != -1) {
      _tasks[taskIndex] = updatedTask;
    }
    if (docId != null && docId.isNotEmpty) {
      markTaskDirty(docId);
    }
    _partitionActiveAndCompletedTasks(_displayTasks);
    _invalidateTaskCache();
    notifyListeners();
  }

  void updateTaskOptimistically(String docId, bool isCompleted, DateTime? completedAt) {
    if (isCompleted && shouldSkipTaskCompletion(docId, true)) {
      return; // Write-once guard: already completed or in flight
    }

    final existingById = _tasksById[docId];
    if (existingById != null &&
        existingById.isCompleted == isCompleted &&
        existingById.completedAt == completedAt) {
      return;
    }

    final index = _displayTasks.indexWhere((t) => t.docId == docId);
    if (index != -1) {
      final updated = _displayTasks[index].copyWith(
        isCompleted: isCompleted,
        completedAt: completedAt,
      );
      _displayTasks[index] = updated;
      _tasksById[docId] = updated;
    }
    final taskIndex = _tasks.indexWhere((t) => t.docId == docId);
    if (taskIndex != -1) {
      _tasks[taskIndex] = _tasks[taskIndex].copyWith(
        isCompleted: isCompleted,
        completedAt: completedAt,
      );
    }
    markTaskDirty(docId);
    if (isCompleted) {
      final unblocked = _displayTasks
          .where((t) =>
              t.blockedByTaskId == docId && !getEffectiveCompletionStatus(t))
          .toList();
      if (unblocked.isNotEmpty) {
        _recentlyUnblockedTasks = unblocked;
      }
    }
    _partitionActiveAndCompletedTasks(_displayTasks);
    _invalidateTaskCache();
    notifyListeners();
  }

  void deleteTaskOptimistically(String docId) {
    _displayTasks.removeWhere((t) => t.docId == docId);
    _tasks.removeWhere((t) => t.docId == docId);
    _tasksById.remove(docId);
    markTaskDirty(docId);
    _partitionActiveAndCompletedTasks(_displayTasks);
    _invalidateTaskCache();
    notifyListeners();
  }

  static int _localTaskCounter = 0;

  /// Creates a new task optimistically (<1ms UI response) and persists it to Firestore in the background
  Future<Task?> addTask({
    required String title,
    String detail = '',
    DateTime? date,
    String taskType = 'oneTime',
    String? notificationRecurrence,
    Map<String, int>? notificationRecurrenceTime,
    int? estimatedMinutes,
    int? scheduledTimeMinutes,
    String? priority,
    String? categoryTag,
    bool isSequential = false,
    int? weeklyTargetCount,
    List<TaskSubtask> subtasks = const [],
  }) async {
    User? user;
    try {
      user = FirebaseAuth.instance.currentUser;
    } catch (_) {
      user = null;
    }
    if (title.trim().isEmpty) return null;

    final now = DateTime.now();
    final dueDate = date ?? now;
    final taskMap = {
      'title': title.trim(),
      'detail': detail,
      'date': dueDate,
      'createdAt': now,
      'isCompleted': false,
      'taskType': taskType,
      'notificationTimes': [],
      'completionStamps': [],
      if (notificationRecurrence != null) 'notificationRecurrence': notificationRecurrence,
      if (notificationRecurrenceTime != null) 'notificationRecurrenceTime': notificationRecurrenceTime,
      if (estimatedMinutes != null) 'estimatedMinutes': estimatedMinutes,
      if (scheduledTimeMinutes != null) 'scheduledTimeMinutes': scheduledTimeMinutes,
      if (priority != null) 'priority': priority,
      if (categoryTag != null) 'categoryTag': categoryTag,
      if (isSequential) 'isSequential': isSequential,
      if (weeklyTargetCount != null) 'weeklyTargetCount': weeklyTargetCount,
      if (subtasks.isNotEmpty)
        'subtasks': subtasks.map((s) => s.toMap()).toList(),
    };

    if (user != null) {
      try {
        final docRef = FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .collection('tasks')
            .doc();

        final newTask = Task(
          docId: docRef.id,
          title: title.trim(),
          detail: detail,
          date: dueDate,
          createdAt: now,
          isCompleted: false,
          taskType: taskType,
          notificationRecurrence: notificationRecurrence,
          notificationRecurrenceTime: notificationRecurrenceTime,
          estimatedMinutes: estimatedMinutes,
          scheduledTimeMinutes: scheduledTimeMinutes,
          priority: priority,
          categoryTag: categoryTag,
          isSequential: isSequential,
          weeklyTargetCount: weeklyTargetCount,
          subtasks: List<TaskSubtask>.from(subtasks),
        );

        // 1. Optimistic in-memory insertion (<1ms)
        insertTaskOptimistically(newTask);

        // 2. Non-blocking Firestore persistence in background
        debugFirestoreWriteCount++;
        unawaited(
          docRef.set(taskMap).catchError((Object e) {
            debugPrint('Error writing task to Firestore: $e');
            deleteTaskOptimistically(docRef.id);
          }),
        );
        return newTask;
      } catch (e) {
        debugPrint('Error preparing Firestore task ref: $e');
      }
    }

    // Local/Offline/Test fallback
    final localTask = Task(
      docId: 'local_${DateTime.now().millisecondsSinceEpoch}_${_localTaskCounter++}',
      title: title.trim(),
      detail: detail,
      date: dueDate,
      createdAt: now,
      isCompleted: false,
      taskType: taskType,
      notificationRecurrence: notificationRecurrence,
      notificationRecurrenceTime: notificationRecurrenceTime,
      estimatedMinutes: estimatedMinutes,
      scheduledTimeMinutes: scheduledTimeMinutes,
      priority: priority,
      categoryTag: categoryTag,
      isSequential: isSequential,
      weeklyTargetCount: weeklyTargetCount,
      subtasks: List<TaskSubtask>.from(subtasks),
    );
    insertTaskOptimistically(localTask);
    return localTask;
  }

  /// Quick add task from Siri voice command ("Add a task in MedDay Flow")
  Future<void> addVoiceTask(String title, {DateTime? dueDate, bool isRecurring = false}) async {
    await addTask(
      title: title,
      detail: 'Created via Siri',
      date: dueDate ?? DateTime.now(),
      notificationRecurrence: isRecurring ? 'Daily' : null,
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // INLINE SUBTASKS, DAY FLOW TIMELINE, ROLLOVER TRIAGE & WIDGET SNAPSHOT
  // ═══════════════════════════════════════════════════════════════════════════

  Future<void> toggleSubtask(String taskId, String subtaskId) async {
    final task = _tasksById[taskId];
    if (task == null) return;

    final updated = task.subtasks
        .map((s) => s.id == subtaskId ? s.copyWith(isCompleted: !s.isCompleted) : s)
        .toList();
    final updatedTask = task.copyWith(subtasks: updated);
    insertTaskOptimistically(updatedTask);

    await _persistTaskPatch(taskId, {
      'subtasks': updated.map((s) => s.toMap()).toList(),
    });
  }

  Future<void> addSubtask(String taskId, String title) async {
    final clean = title.trim();
    if (clean.isEmpty) return;
    final task = _tasksById[taskId];
    if (task == null) return;

    final step = TaskSubtask(
      id: 'sub_${DateTime.now().microsecondsSinceEpoch}',
      title: clean,
      isCompleted: false,
    );
    final updated = [...task.subtasks, step];
    insertTaskOptimistically(task.copyWith(subtasks: updated));

    await _persistTaskPatch(taskId, {
      'subtasks': updated.map((s) => s.toMap()).toList(),
    });
  }

  Future<void> updateTaskFields(
    String taskId, {
    DateTime? date,
    int? scheduledTimeMinutes,
    bool clearScheduledTime = false,
    int? estimatedMinutes,
    List<TaskSubtask>? subtasks,
    bool? isSequential,
    String? blockedByTaskId,
    bool clearBlockedBy = false,
    int? sortOrder,
  }) async {
    final task = _tasksById[taskId];
    if (task == null) return;

    final updatedTask = task.copyWith(
      date: date ?? task.date,
      estimatedMinutes: estimatedMinutes ?? task.estimatedMinutes,
      scheduledTimeMinutes: clearScheduledTime
          ? null
          : (scheduledTimeMinutes ?? task.scheduledTimeMinutes),
      isSequential: isSequential ?? task.isSequential,
      subtasks: subtasks ?? task.subtasks,
      blockedByTaskId: clearBlockedBy ? null : (blockedByTaskId ?? task.blockedByTaskId),
      clearBlockedByTaskId: clearBlockedBy,
      sortOrder: sortOrder ?? task.sortOrder,
    );
    insertTaskOptimistically(updatedTask);

    final patch = <String, dynamic>{
      if (date != null) 'date': Timestamp.fromDate(date),
      if (estimatedMinutes != null) 'estimatedMinutes': estimatedMinutes,
      if (clearScheduledTime)
        'scheduledTimeMinutes': null
      else if (scheduledTimeMinutes != null)
        'scheduledTimeMinutes': scheduledTimeMinutes,
      if (subtasks != null)
        'subtasks': subtasks.map((s) => s.toMap()).toList(),
      if (isSequential != null) 'isSequential': isSequential,
      if (clearBlockedBy)
        'blockedByTaskId': null
      else if (blockedByTaskId != null)
        'blockedByTaskId': blockedByTaskId,
      if (sortOrder != null) 'sortOrder': sortOrder,
    };
    if (patch.isNotEmpty) {
      await _persistTaskPatch(taskId, patch);
    }
  }

  Future<void> _persistTaskPatch(
    String taskId,
    Map<String, dynamic> patch,
  ) async {
    User? user;
    try {
      user = FirebaseAuth.instance.currentUser;
    } catch (_) {
      user = null;
    }
    if (user == null || taskId.startsWith('local_')) return;
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('tasks')
          .doc(taskId)
          .set(patch, SetOptions(merge: true));
    } catch (e) {
      debugPrint('Error persisting task patch: $e');
    }
  }

  /// Unfinished one-time tasks from previous waking days.
  List<Task> unfinishedYesterdayTasks({
    int wakingCutoffHour = MedicationIntake.defaultCircadianCutoffHour,
    DateTime? now,
  }) {
    final refNow = now ?? DateTime.now();
    final currentLogical = MedicationIntake.getLogicalDate(
      refNow,
      cutoffHour: wakingCutoffHour,
    );

    return _displayTasks.where((t) {
      if (t.isCompleted || t.taskType != 'oneTime' || t.date == null) {
        return false;
      }
      final taskLogical = MedicationIntake.getLogicalDate(
        t.date!.toLocal(),
        cutoffHour: wakingCutoffHour,
      );
      return taskLogical.isBefore(currentLogical);
    }).toList();
  }

  /// Moves [tasks] to [targetDate] and increments `rolloverCount` in a single Firestore WriteBatch.
  Future<void> rolloverTasksToDate(List<Task> tasks, DateTime targetDate) async {
    if (tasks.isEmpty) return;
    User? user;
    try {
      user = FirebaseAuth.instance.currentUser;
    } catch (_) {
      user = null;
    }

    final WriteBatch? batch =
        user != null ? FirebaseFirestore.instance.batch() : null;

    for (final t in tasks) {
      final updated = t.copyWith(
        date: targetDate,
        rolloverCount: t.rolloverCount + 1,
      );
      insertTaskOptimistically(updated);

      if (batch != null && user != null && t.docId != null && !t.docId!.startsWith('local_')) {
        final ref = FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .collection('tasks')
            .doc(t.docId!);
        batch.set(
          ref,
          {
            'date': Timestamp.fromDate(targetDate),
            'rolloverCount': t.rolloverCount + 1,
          },
          SetOptions(merge: true),
        );
      }
    }

    if (batch != null) {
      try {
        await batch.commit();
      } catch (e) {
        debugPrint('Error committing rollover batch: $e');
      }
    }
  }

  /// Archives/completes unfinished rollover tasks in a single Firestore WriteBatch.
  Future<void> archiveRolloverTasks(List<Task> tasks) async {
    if (tasks.isEmpty) return;
    User? user;
    try {
      user = FirebaseAuth.instance.currentUser;
    } catch (_) {
      user = null;
    }

    final now = DateTime.now();
    final WriteBatch? batch =
        user != null ? FirebaseFirestore.instance.batch() : null;

    for (final t in tasks) {
      final updated = t.copyWith(isCompleted: true, completedAt: now);
      insertTaskOptimistically(updated);

      if (batch != null && user != null && t.docId != null && !t.docId!.startsWith('local_')) {
        final ref = FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .collection('tasks')
            .doc(t.docId!);
        batch.set(
          ref,
          {
            'isCompleted': true,
            'completedAt': Timestamp.fromDate(now),
          },
          SetOptions(merge: true),
        );
      }
    }

    if (batch != null) {
      try {
        await batch.commit();
      } catch (e) {
        debugPrint('Error committing archive batch: $e');
      }
    }
  }

  /// Groups today's tasks into Day Flow circadian buckets:
  /// `Morning`, `Afternoon`, `Evening`, `Night`, and `Anytime`.
  Map<String, List<Task>> groupTodayTasksByDayFlow({
    int wakingCutoffHour = MedicationIntake.defaultCircadianCutoffHour,
    DateTime? now,
    List<Task>? sourceTasks,
  }) {
    final refNow = now ?? DateTime.now();
    final currentLogical = MedicationIntake.getLogicalDate(
      refNow,
      cutoffHour: wakingCutoffHour,
    );

    final Map<String, List<Task>> buckets = {
      'Morning': [],
      'Afternoon': [],
      'Evening': [],
      'Night': [],
      'Anytime': [],
    };

    final list = sourceTasks ?? _displayTasks;
    for (final t in list) {
      if (t.date != null && t.taskType == 'oneTime') {
        final taskLogical = MedicationIntake.getLogicalDate(
          t.date!.toLocal(),
          cutoffHour: wakingCutoffHour,
        );
        if (taskLogical != currentLogical) continue;
      }

      final mins = t.scheduledTimeMinutes;
      if (mins == null) {
        buckets['Anytime']!.add(t);
        continue;
      }
      final hour = (mins ~/ 60) % 24;
      if (hour >= wakingCutoffHour && hour < 12) {
        buckets['Morning']!.add(t);
      } else if (hour >= 12 && hour < 17) {
        buckets['Afternoon']!.add(t);
      } else if (hour >= 17 && hour < 21) {
        buckets['Evening']!.add(t);
      } else {
        buckets['Night']!.add(t);
      }
    }

    for (final key in ['Morning', 'Afternoon', 'Evening', 'Night']) {
      buckets[key]!.sort((a, b) =>
          (a.scheduledTimeMinutes ?? 0).compareTo(b.scheduledTimeMinutes ?? 0));
    }
    return buckets;
  }

  /// Total planned focus minutes for today's active tasks.
  int plannedFocusMinutesToday({DateTime? now}) {
    final buckets = groupTodayTasksByDayFlow(now: now);
    int total = 0;
    for (final list in buckets.values) {
      for (final t in list) {
        if (!t.isCompleted && t.estimatedMinutes != null) {
          total += t.estimatedMinutes!;
        }
      }
    }
    return total;
  }

  /// Top pending/today tasks formatted for the Home/Lock Screen widget.
  List<Map<String, dynamic>> topTasksForWidget({int limit = 4}) {
    final pending = _displayTasks.where((t) => !t.isCompleted).toList()
      ..sort((a, b) {
        int prioScore(String? p) {
          if (p == 'high') return 0;
          if (p == 'medium') return 1;
          if (p == 'low') return 2;
          return 3;
        }
        final cmp = prioScore(a.priority).compareTo(prioScore(b.priority));
        if (cmp != 0) return cmp;
        return (a.scheduledTimeMinutes ?? 9999)
            .compareTo(b.scheduledTimeMinutes ?? 9999);
      });

    return pending.take(limit).map((t) {
      String dueStr = '';
      if (t.scheduledTimeMinutes != null) {
        final h = (t.scheduledTimeMinutes! ~/ 60) % 24;
        final m = (t.scheduledTimeMinutes! % 60).toString().padLeft(2, '0');
        final period = h >= 12 ? 'PM' : 'AM';
        final h12 = h > 12 ? h - 12 : (h == 0 ? 12 : h);
        dueStr = '$h12:$m $period';
      }
      return {
        'id': t.docId ?? '',
        'title': t.title,
        'dueTimeFormatted': dueStr,
        'priority': t.priority ?? 'normal',
        'isCompleted': t.isCompleted,
      };
    }).toList();
  }

  void clearTasks() {
    _initialLoadingTimeout?.cancel();
    _initialLoadingTimeout = null;
    _taskSubscription?.cancel();
    _taskSubscription = null;
    _recentCompletedSubscription?.cancel();
    _recentCompletedSubscription = null;
    _latestIncompleteStreamTasks = [];
    _latestCompletedStreamTasks = [];
    _subscribedUserId = null;
    habitStackTrigger.value = null;
    _tasks.clear();
    _displayTasks.clear();
    _tasksById.clear();
    _pendingTaskWriteIds.clear();
    _invalidateTaskCache();
    _isLoading = false;
    _isInitialLoading = true;
    notifyListeners();
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // 7-DAY WORKLOAD, BRAIN DUMP BATCHING, AUTO-PLAN & BATCH MULTI-SELECT
  // ═══════════════════════════════════════════════════════════════════════════

  List<({DateTime date, int taskCount, int plannedMinutes})> sevenDayWorkload({
    DateTime? startDate,
  }) {
    final base = startDate ?? DateTime.now();
    final today = DateTime(base.year, base.month, base.day);
    return List.generate(7, (idx) {
      final day = today.add(Duration(days: idx));
      int count = 0;
      int mins = 0;
      for (final t in _displayTasks) {
        if (getEffectiveCompletionStatus(t) || t.date == null) continue;
        final d = t.date!.toLocal();
        if (d.year == day.year && d.month == day.month && d.day == day.day) {
          count++;
          mins += t.estimatedMinutes ?? 0;
        }
      }
      return (date: day, taskCount: count, plannedMinutes: mins);
    });
  }

  Future<List<Task>> addTasksBatch(List<TaskNlpParseResult> items) async {
    if (items.isEmpty) return [];
    User? user;
    try {
      user = FirebaseAuth.instance.currentUser;
    } catch (_) {
      user = null;
    }

    final now = DateTime.now();
    final WriteBatch? batch =
        user != null ? FirebaseFirestore.instance.batch() : null;
    final List<Task> created = [];

    for (final item in items) {
      if (item.cleanTitle.trim().isEmpty) continue;
      final dueDate = item.date ?? now;
      final docRef = user != null
          ? FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .collection('tasks')
              .doc()
          : null;
      final docId = docRef?.id ??
          'local_${now.millisecondsSinceEpoch}_${_localTaskCounter++}';

      final task = Task(
        docId: docId,
        title: item.cleanTitle.trim(),
        detail: '',
        date: dueDate,
        createdAt: now,
        isCompleted: false,
        taskType: item.recurrenceType ?? 'oneTime',
        estimatedMinutes: item.estimatedMinutes,
        scheduledTimeMinutes: item.scheduledTimeMinutes,
        priority: item.priority,
        categoryTag: item.categoryTag,
        weeklyTargetCount: item.weeklyTargetCount,
      );

      insertTaskOptimistically(task);
      created.add(task);

      if (batch != null && docRef != null) {
        batch.set(docRef, {
          'title': task.title,
          'detail': task.detail,
          'date': Timestamp.fromDate(dueDate),
          'createdAt': Timestamp.fromDate(now),
          'isCompleted': false,
          'taskType': task.taskType,
          'notificationTimes': const <dynamic>[],
          'completionStamps': const <dynamic>[],
          if (task.estimatedMinutes != null)
            'estimatedMinutes': task.estimatedMinutes,
          if (task.scheduledTimeMinutes != null)
            'scheduledTimeMinutes': task.scheduledTimeMinutes,
          if (task.priority != null) 'priority': task.priority,
          if (task.categoryTag != null) 'categoryTag': task.categoryTag,
          if (task.weeklyTargetCount != null)
            'weeklyTargetCount': task.weeklyTargetCount,
        });
      }
    }

    if (batch != null) {
      try {
        await batch.commit();
      } catch (e) {
        debugPrint('Error committing Brain Dump batch: $e');
      }
    }
    return created;
  }

  Future<void> applyAutoSchedulePlan(
    List<({Task task, int scheduledTimeMinutes})> assignments,
  ) async {
    if (assignments.isEmpty) return;
    await _runBatchFieldUpdate(
      assignments.map((a) => a.task.docId).whereType<String>().toList(),
      buildTask: (task) {
        final match = assignments
            .firstWhere((a) => a.task.docId == task.docId)
            .scheduledTimeMinutes;
        return task.copyWith(scheduledTimeMinutes: match);
      },
      buildFirestorePatch: (task) {
        final match = assignments
            .firstWhere((a) => a.task.docId == task.docId)
            .scheduledTimeMinutes;
        return {'scheduledTimeMinutes': match};
      },
    );
  }

  Future<void> batchMoveDate(List<String> taskIds, DateTime targetDate) async {
    await _runBatchFieldUpdate(
      taskIds,
      buildTask: (t) => t.copyWith(date: targetDate),
      buildFirestorePatch: (_) => {'date': Timestamp.fromDate(targetDate)},
    );
  }

  Future<void> batchSetPriority(List<String> taskIds, String priority) async {
    await _runBatchFieldUpdate(
      taskIds,
      buildTask: (t) => t.copyWith(priority: priority),
      buildFirestorePatch: (_) => {'priority': priority},
    );
  }

  Future<void> batchApplyTag(List<String> taskIds, String tag) async {
    final clean = tag.trim().toLowerCase().replaceAll('#', '');
    await _runBatchFieldUpdate(
      taskIds,
      buildTask: (t) => t.copyWith(categoryTag: clean),
      buildFirestorePatch: (_) => {'categoryTag': clean},
    );
  }

  Future<void> batchCompleteTasks(List<String> taskIds) async {
    final now = DateTime.now();
    await _runBatchFieldUpdate(
      taskIds,
      buildTask: (t) => t.copyWith(isCompleted: true, completedAt: now),
      buildFirestorePatch: (_) => {
        'isCompleted': true,
        'completedAt': Timestamp.fromDate(now),
      },
    );
  }

  Future<void> batchDeleteTasks(List<String> taskIds) async {
    if (taskIds.isEmpty) return;
    User? user;
    try {
      user = FirebaseAuth.instance.currentUser;
    } catch (_) {
      user = null;
    }
    final WriteBatch? batch =
        user != null ? FirebaseFirestore.instance.batch() : null;

    for (final id in taskIds) {
      deleteTaskOptimistically(id);
      if (batch != null && user != null && !id.startsWith('local_')) {
        batch.delete(
          FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .collection('tasks')
              .doc(id),
        );
      }
    }

    if (batch != null) {
      try {
        await batch.commit();
      } catch (e) {
        debugPrint('Error committing batch delete: $e');
      }
    }
  }

  Future<void> _runBatchFieldUpdate(
    List<String> taskIds, {
    required Task Function(Task existing) buildTask,
    required Map<String, dynamic> Function(Task existing) buildFirestorePatch,
  }) async {
    if (taskIds.isEmpty) return;
    User? user;
    try {
      user = FirebaseAuth.instance.currentUser;
    } catch (_) {
      user = null;
    }
    final WriteBatch? batch =
        user != null ? FirebaseFirestore.instance.batch() : null;

    for (final id in taskIds) {
      final existing = _tasksById[id];
      if (existing == null) continue;
      final updated = buildTask(existing);
      insertTaskOptimistically(updated);

      if (batch != null && user != null && !id.startsWith('local_')) {
        batch.set(
          FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .collection('tasks')
              .doc(id),
          buildFirestorePatch(existing),
          SetOptions(merge: true),
        );
      }
    }

    if (batch != null) {
      try {
        await batch.commit();
      } catch (e) {
        debugPrint('Error committing batch update: $e');
      }
    }
  }
}
