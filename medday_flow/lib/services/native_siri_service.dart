import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Configuration for iOS 16+ Focus Filters (Sleep / Work / Personal Focus)
class FocusFilterConfig {
  final bool hideNonUrgentTasks;
  final bool prioritizeBedtimeMeds;

  const FocusFilterConfig({
    this.hideNonUrgentTasks = false,
    this.prioritizeBedtimeMeds = false,
  });

  factory FocusFilterConfig.fromMap(Map<dynamic, dynamic> map) {
    return FocusFilterConfig(
      hideNonUrgentTasks: map['hideNonUrgentTasks'] == true,
      prioritizeBedtimeMeds: map['prioritizeBedtimeMeds'] == true,
    );
  }

  Map<String, dynamic> toMap() => {
        'hideNonUrgentTasks': hideNonUrgentTasks,
        'prioritizeBedtimeMeds': prioritizeBedtimeMeds,
      };
}

/// Service bridging native iOS Siri AppIntents, Apple Shortcuts, Focus Filters,
/// and CoreSpotlight search to Flutter.
class NativeSiriService {
  static const MethodChannel _defaultChannel =
      MethodChannel('daily_planner/native_siri');

  @visibleForTesting
  static MethodChannel channel = _defaultChannel;

  @visibleForTesting
  static bool isTesting = false;

  static bool get _isSupportedPlatform =>
      (!kIsWeb && Platform.isIOS) || isTesting;

  static bool _initialized = false;

  /// Active Focus Filter configuration pushed from iOS Focus modes.
  static FocusFilterConfig currentFocusConfig = const FocusFilterConfig();

  /// Callback when Siri triggers a dose action (take or skip).
  static Future<void> Function(
    String medicationId,
    String action, // 'take' or 'skip'
    DateTime timestamp,
  )? onVoiceDoseAction;

  /// Legacy callback for single dose logs.
  static Future<void> Function(
    String medicationId,
    String? medicationName,
    DateTime takenAt,
  )? onVoiceDoseLogged;

  /// Callback when a quick task is added via Siri ("Schedule a task in MedDay Flow").
  static Future<void> Function(
    String taskTitle, {
    DateTime? dueDate,
    bool isRecurring,
  })? onVoiceTaskAdded;

  /// Callback when a task is marked complete via Siri ("Complete [task] in MedDay Flow").
  static Future<void> Function(String taskId, String? taskTitle)? onVoiceTaskCompleted;

  /// Callback when a task is rescheduled via Siri.
  static Future<void> Function(String taskId, String? taskTitle, DateTime newDate)? onVoiceTaskRescheduled;

  /// Callback when Siri triggers opening the schedule view.
  static VoidCallback? onNavigateToSchedule;

  /// Callback when an iOS Focus Filter activates/deactivates.
  static void Function(FocusFilterConfig config)? onFocusFilterChanged;

  /// Initializes method call handlers from the native side.
  static void initialize() {
    if (_initialized) return;
    _initialized = true;

    if (_isSupportedPlatform) {
      channel.setMethodCallHandler(_handleNativeCall);
    }
  }

  @visibleForTesting
  static Future<dynamic> handleNativeCallForTesting(MethodCall call) =>
      _handleNativeCall(call);

  static Future<dynamic> _handleNativeCall(MethodCall call) async {
    try {
      switch (call.method) {
        case 'onSiriDoseAction':
          final args = call.arguments as Map?;
          final medId = args?['medicationId'] as String?;
          final action = args?['action'] as String? ?? 'take';
          if (medId != null && medId.isNotEmpty) {
            if (onVoiceDoseAction != null) {
              await onVoiceDoseAction!(medId, action, DateTime.now());
            } else if (onVoiceDoseLogged != null && action == 'take') {
              await onVoiceDoseLogged!(medId, null, DateTime.now());
            }
          }
          return true;

        case 'logNextDose':
          final args = call.arguments as Map?;
          final medId = args?['medicationId'] as String?;
          final medName = args?['medicationName'] as String?;
          if (medId != null && medId.isNotEmpty) {
            if (onVoiceDoseAction != null) {
              await onVoiceDoseAction!(medId, 'take', DateTime.now());
            } else if (onVoiceDoseLogged != null) {
              await onVoiceDoseLogged!(medId, medName, DateTime.now());
            }
          }
          return true;

        case 'onSiriTaskAdded':
          final args = call.arguments as Map?;
          final title = args?['title'] as String?;
          final dueIso = args?['dueDateIso'] as String?;
          final isRecurring = args?['isRecurring'] == true;
          DateTime? dueDate;
          if (dueIso != null && dueIso.isNotEmpty) {
            dueDate = DateTime.tryParse(dueIso);
          }
          if (title != null && title.trim().isNotEmpty) {
            if (onVoiceTaskAdded != null) {
              await onVoiceTaskAdded!(
                title.trim(),
                dueDate: dueDate,
                isRecurring: isRecurring,
              );
            }
          }
          return true;

        case 'onSiriTaskCompleted':
          final args = call.arguments as Map?;
          final taskId = args?['taskId'] as String?;
          final taskTitle = args?['taskTitle'] as String?;
          if ((taskId != null && taskId.isNotEmpty) || (taskTitle != null && taskTitle.isNotEmpty)) {
            if (onVoiceTaskCompleted != null) {
              await onVoiceTaskCompleted!(taskId ?? '', taskTitle);
            }
          }
          return true;

        case 'onSiriTaskRescheduled':
          final args = call.arguments as Map?;
          final taskId = args?['taskId'] as String?;
          final taskTitle = args?['taskTitle'] as String?;
          final dueIso = args?['newDueDateIso'] as String?;
          DateTime newDate = DateTime.now().add(const Duration(days: 1));
          if (dueIso != null && dueIso.isNotEmpty) {
            newDate = DateTime.tryParse(dueIso) ?? newDate;
          }
          if ((taskId != null && taskId.isNotEmpty) || (taskTitle != null && taskTitle.isNotEmpty)) {
            if (onVoiceTaskRescheduled != null) {
              await onVoiceTaskRescheduled!(taskId ?? '', taskTitle, newDate);
            }
          }
          return true;

        case 'onFocusFilterChanged':
          final args = call.arguments as Map?;
          if (args != null) {
            currentFocusConfig = FocusFilterConfig.fromMap(args);
            if (onFocusFilterChanged != null) {
              onFocusFilterChanged!(currentFocusConfig);
            }
          }
          return true;

        case 'navigateToSchedule':
          if (onNavigateToSchedule != null) {
            onNavigateToSchedule!();
          }
          return true;

        default:
          return null;
      }
    } catch (e) {
      debugPrint('NativeSiriService._handleNativeCall error: $e');
      return null;
    }
  }

  /// Syncs the complete active medication list, Spotlight index, Due Next item,
  /// and adherence metrics into native UserDefaults so Siri AppIntents can run
  /// with zero latency even when the app is terminated.
  static Future<bool> syncSnapshot({
    List<Map<String, dynamic>>? medications,
    String? dueNextId,
    String? dueNextName,
    String? dueNextDosage,
    String? dueNextTime,
    String? dueNextSafety,
    String? dueNextColor,
    required int remainingCount,
    int takenCount = 0,
    int totalCount = 0,
    double adherenceRate = 0.0,
    String? dependentName,
    List<Map<String, dynamic>>? tasks,
    int completedTaskCount = 0,
    int totalTodayTaskCount = 0,
    int upcomingAdvanceTaskCount = 0,
    String? upNextTaskId,
    String? upNextTaskTitle,
    String? upNextTaskDue,
  }) async {
    if (!_isSupportedPlatform) return false;

    try {
      final res = await channel.invokeMethod<bool>('syncSiriSnapshot', {
        'medications': medications ?? [],
        'dueNextId': dueNextId,
        'dueNextName': dueNextName,
        'dueNextDosage': dueNextDosage,
        'dueNextTime': dueNextTime,
        'dueNextSafety': dueNextSafety,
        'dueNextColor': dueNextColor,
        'remainingCount': remainingCount,
        'takenCount': takenCount,
        'totalCount': totalCount,
        'adherenceRate': adherenceRate,
        'dependentName': dependentName,
        'tasks': tasks ?? [],
        'completedTaskCount': completedTaskCount,
        'totalTodayTaskCount': totalTodayTaskCount,
        'upcomingAdvanceTaskCount': upcomingAdvanceTaskCount,
        'upNextTaskId': upNextTaskId,
        'upNextTaskTitle': upNextTaskTitle,
        'upNextTaskDue': upNextTaskDue,
      });
      return res ?? false;
    } on PlatformException catch (e) {
      debugPrint('NativeSiriService.syncSnapshot platform error: $e');
      return false;
    } on MissingPluginException {
      return false;
    } catch (e) {
      debugPrint('NativeSiriService.syncSnapshot error: $e');
      return false;
    }
  }

  /// Drains any offline actions (take, skip, addTask) queued in UserDefaults.
  static Future<List<Map<String, dynamic>>> drainPendingActions() async {
    if (!_isSupportedPlatform) return [];

    try {
      final List? raw =
          await channel.invokeListMethod('drainPendingSiriActions');
      if (raw == null || raw.isEmpty) return [];

      final List<Map<String, dynamic>> result = [];
      for (final item in raw) {
        if (item is Map) {
          result.add(Map<String, dynamic>.from(item));
        }
      }
      return result;
    } on PlatformException catch (e) {
      debugPrint('NativeSiriService.drainPendingActions platform error: $e');
      return [];
    } on MissingPluginException {
      return [];
    } catch (e) {
      debugPrint('NativeSiriService.drainPendingActions error: $e');
      return [];
    }
  }

  /// Backward-compatible drain for legacy logs.
  static Future<List<Map<String, dynamic>>> drainPendingLogs() =>
      drainPendingActions();

  /// Checks if Siri and AppIntents are supported on this device (iOS 16+).
  static Future<bool> isSiriSupported() async {
    if (!_isSupportedPlatform) return false;

    try {
      final res = await channel.invokeMethod<bool>('isSiriSupported');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the iOS Shortcuts app (shortcuts://)
  static Future<bool> openShortcutsApp() async {
    if (!_isSupportedPlatform) return false;
    try {
      final res = await channel.invokeMethod<bool>('openShortcutsApp');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Processes drained offline actions (take, skip, addTask, completeTask) and executes them.
  /// Enforces write-once idempotency via [isDoseAlreadyTaken] and [isTaskAlreadyCompleted] guards.
  static Future<int> processDrainedActions({
    required Future<void> Function(
      String medId,
      String action,
      DateTime timestamp,
    ) onDoseAction,
    required Future<void> Function(String taskTitle) onTaskAdded,
    Future<void> Function(String taskTitle, {DateTime? dueDate, bool isRecurring})? onAdvanceTaskAdded,
    Future<void> Function(String? taskId, String? taskTitle)? onTaskCompleted,
    Future<void> Function(String? taskId, String? taskTitle, DateTime? newDate)? onTaskRescheduled,
    bool Function(String medId)? isDoseAlreadyTaken,
    bool Function(String? taskId, String? taskTitle)? isTaskAlreadyCompleted,
  }) async {
    final pending = await drainPendingActions();
    if (pending.isEmpty) return 0;

    int processedCount = 0;
    final Set<String> processedKeys = {};

    for (final action in pending) {
      final actionType = action['actionType'] as String? ?? 'take';
      final timestampStr = action['timestamp'] as String? ?? '';
      final medId = action['medicationId'] as String?;
      final taskId = action['taskId'] as String?;
      final taskTitle = action['taskTitle'] as String? ?? action['title'] as String?;

      // Deduplicate actions that share type, target ID/title, and timestamp
      final dedupKey = '$actionType:${medId ?? taskId ?? taskTitle ?? ""}:$timestampStr';
      if (!processedKeys.add(dedupKey)) {
        continue;
      }

      DateTime actionTime = DateTime.now();
      if (timestampStr.isNotEmpty) {
        actionTime = DateTime.tryParse(timestampStr) ?? actionTime;
      }

      if (actionType == 'addTask') {
        if (taskTitle != null && taskTitle.trim().isNotEmpty) {
          final dueIso = action['dueDate'] as String? ?? action['dueDateIso'] as String?;
          final isRecurring = action['isRecurring'] == true;
          DateTime? dueDate;
          if (dueIso != null && dueIso.isNotEmpty) {
            dueDate = DateTime.tryParse(dueIso);
          }
          if (onAdvanceTaskAdded != null) {
            await onAdvanceTaskAdded(taskTitle.trim(), dueDate: dueDate, isRecurring: isRecurring);
          } else {
            await onTaskAdded(taskTitle.trim());
          }
          processedCount++;
        }
      } else if (actionType == 'completeTask') {
        if (isTaskAlreadyCompleted != null &&
            isTaskAlreadyCompleted(taskId, taskTitle)) {
          continue; // Write-once guard: task already completed
        }
        if (onTaskCompleted != null) {
          await onTaskCompleted(taskId, taskTitle);
          processedCount++;
        }
      } else if (actionType == 'rescheduleTask') {
        if (onTaskRescheduled != null) {
          final dueIso = action['newDate'] as String? ?? action['dueDateIso'] as String?;
          DateTime? newDate;
          if (dueIso != null && dueIso.isNotEmpty) {
            newDate = DateTime.tryParse(dueIso);
          }
          await onTaskRescheduled(taskId, taskTitle, newDate);
          processedCount++;
        }
      } else {
        if (medId != null && medId.isNotEmpty) {
          final normalizedAction = actionType == 'logDose' ? 'take' : actionType;
          if (normalizedAction == 'take' &&
              isDoseAlreadyTaken != null &&
              isDoseAlreadyTaken(medId)) {
            continue; // Write-once guard: dose already taken
          }
          await onDoseAction(medId, normalizedAction, actionTime);
          processedCount++;
        }
      }
    }
    return processedCount;
  }

  /// Legacy helper for backward compatibility with existing tests.
  static Future<int> processDrainedLogs({
    required Future<void> Function(String medId, DateTime takenAt)
    logDoseCallback,
  }) {
    return processDrainedActions(
      onDoseAction: (medId, action, time) => logDoseCallback(medId, time),
      onTaskAdded: (_) async {},
    );
  }
}
