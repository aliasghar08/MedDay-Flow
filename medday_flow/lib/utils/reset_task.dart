import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

Future<void> resetAllTasksIfNeeded() async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return;

  final taskCollection = FirebaseFirestore.instance
      .collection('users')
      .doc(user.uid)
      .collection('tasks');

  try {
    // Try to get data from cache first (works offline)
    final snapshot = await taskCollection.get(const GetOptions(source: Source.cache));
    
    // Process task reset with cached data
    await _processTaskReset(snapshot, taskCollection);
    
    // Try to get server data and process resets only on live server snapshot
    try {
      final serverSnapshot = await taskCollection.get(const GetOptions(source: Source.server));
      await _processTaskReset(serverSnapshot, taskCollection);
    } catch (e) {
      debugPrint("Server reset check failed (offline): $e");
      // Continue with cached data - this is normal in offline mode
    }
  } catch (e) {
    debugPrint("Error resetting tasks (cache unavailable): $e");
    // If cache is not available, try server but don't block
    _tryServerResetInBackground(taskCollection);
  }
}

/// Pure helper determining if a recurring task requires a reset write for the current waking day.
bool shouldWriteTaskReset({
  required Task task,
  required Map<String, dynamic> rawData,
  required DateTime now,
  required bool isFromCache,
  int wakingDayCutoffHour = MedicationIntake.defaultCircadianCutoffHour,
}) {
  // Never write recurring task resets from stale local disk cache
  if (isFromCache) return false;

  // Already reset in Firestore
  if (!task.isCompleted && task.completedAt == null) return false;

  // Check if already reset during the current logical waking day
  final lastResetRaw = rawData['lastResetAt'];
  if (lastResetRaw is Timestamp) {
    final lastResetLogical = MedicationIntake.getLogicalDate(
      lastResetRaw.toDate().toLocal(),
      cutoffHour: wakingDayCutoffHour,
    );
    final currentLogical = MedicationIntake.getLogicalDate(
      now,
      cutoffHour: wakingDayCutoffHour,
    );
    if (lastResetLogical == currentLogical) {
      return false;
    }
  }

  if (task is DailyTask && task.shouldResetToday()) {
    return !_shouldSkipResetDueToRecentCompletion(task.completedAt, now);
  } else if (task is WeeklyTask && task.shouldResetThisWeek()) {
    return !_shouldSkipResetDueToRecentCompletion(task.completedAt, now);
  } else if (task is MonthlyTask && task.shouldResetThisMonth()) {
    return !_shouldSkipResetDueToRecentCompletion(task.completedAt, now);
  }

  return false;
}

Future<void> _processTaskReset(QuerySnapshot snapshot, CollectionReference taskCollection) async {
  // Gate recurring task resets until live server snapshot arrives
  if (snapshot.metadata.isFromCache) return;

  final now = DateTime.now();
  final batch = FirebaseFirestore.instance.batch();
  int resetCount = 0;
  
  for (final doc in snapshot.docs) {
    final data = doc.data() as Map<String, dynamic>?;
    if (data == null) continue;

    try {
      final Task task = parseTaskFromMap(data, docId: doc.id);
      if (!shouldWriteTaskReset(
        task: task,
        rawData: data,
        now: now,
        isFromCache: snapshot.metadata.isFromCache,
      )) {
        continue;
      }

      final updates = _prepareResetUpdates(task);
      if (updates.isNotEmpty) {
        batch.set(doc.reference, updates, SetOptions(merge: true));
        resetCount++;
      }
    } catch (e) {
      debugPrint("Error processing task ${doc.id}: $e");
    }
  }

  if (resetCount > 0) {
    try {
      await batch.commit();
    } catch (e) {
      debugPrint("Error committing task reset batch: $e");
    }
  }
}

bool _shouldSkipResetDueToRecentCompletion(DateTime? completedAt, DateTime now) {
  if (completedAt == null) return false;
  
  // Convert both times to local for comparison
  final completedAtLocal = completedAt.toLocal();
  final nowLocal = now.toLocal();
  
  return completedAtLocal.day == nowLocal.day &&
         completedAtLocal.month == nowLocal.month &&
         completedAtLocal.year == nowLocal.year;
}

/// Computes a habit's current streak in days, automatically applying up to
/// 1 rest/freeze day per ISO week so a single missed day preserves the streak.
({int streak, bool usedFreezeThisWeek, String? freezeWeekIso})
    computeHabitStreakWithFreeze(
  Task task, {
  DateTime? now,
}) {
  final ref = (now ?? DateTime.now()).toLocal();
  final today = DateTime(ref.year, ref.month, ref.day);
  final currentWeek = Task.isoWeekKey(today);

  final Set<DateTime> completedDays = {};
  for (final s in task.completionStamps) {
    final l = s.toLocal();
    completedDays.add(DateTime(l.year, l.month, l.day));
  }
  if (task.isCompleted && task.completedAt != null) {
    final l = task.completedAt!.toLocal();
    completedDays.add(DateTime(l.year, l.month, l.day));
  }

  int streak = 0;
  final Set<String> frozenWeeks = {};
  if (task.streakFreezeUsedWeekIso != null &&
      task.streakFreezeUsedWeekIso!.isNotEmpty) {
    frozenWeeks.add(task.streakFreezeUsedWeekIso!);
  }

  // Start checking from today (or yesterday if today isn't completed yet)
  DateTime cursor = completedDays.contains(today)
      ? today
      : today.subtract(const Duration(days: 1));

  while (true) {
    if (completedDays.contains(cursor)) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
      continue;
    }
    final weekKey = Task.isoWeekKey(cursor);
    // Allow 1 automatic freeze day per ISO week if there is an earlier completion
    final hasEarlierCompletion =
        completedDays.any((d) => d.isBefore(cursor));
    if (hasEarlierCompletion && !frozenWeeks.contains(weekKey)) {
      frozenWeeks.add(weekKey);
      cursor = cursor.subtract(const Duration(days: 1));
      continue;
    }
    break;
  }

  return (
    streak: streak,
    usedFreezeThisWeek: frozenWeeks.contains(currentWeek),
    freezeWeekIso: frozenWeeks.contains(currentWeek) ? currentWeek : null,
  );
}

Map<String, dynamic> _prepareResetUpdates(Task task) {
  final now = DateTime.now();
  final updates = <String, dynamic>{
    'isCompleted': false,
    'completedAt': null,
    'lastResetAt': FieldValue.serverTimestamp(),
  };

  // Preserve completion stamps
  if (task.completedAt != null &&
      !task.completionStamps.any((ts) => ts.isAtSameMomentAs(task.completedAt!))) {
    final updatedStamps = [...task.completionStamps, task.completedAt!];
    updates['completionStamps'] = updatedStamps.map((dt) => dt.toIso8601String()).toList();
  }

  // Record 1-day/week automatic streak freeze if triggered
  final streakResult = computeHabitStreakWithFreeze(task, now: now);
  if (streakResult.usedFreezeThisWeek &&
      streakResult.freezeWeekIso != null &&
      task.streakFreezeUsedWeekIso != streakResult.freezeWeekIso) {
    updates['streakFreezeUsedWeekIso'] = streakResult.freezeWeekIso;
  }

  return updates;
}

void _tryServerResetInBackground(CollectionReference taskCollection) {
  // This runs in background and won't block the app startup
  taskCollection.get(const GetOptions(source: Source.server)).then((serverSnapshot) {
    _processTaskReset(serverSnapshot, taskCollection);
  }).catchError((e) {
    debugPrint("Background server reset failed: $e");
  });
}