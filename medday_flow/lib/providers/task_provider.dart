import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/screens/home.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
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

      if (_searchQuery.isEmpty) return true;
      return task.title.toLowerCase().contains(_searchQuery) ||
          task.detail.toLowerCase().contains(_searchQuery);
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
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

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
}
