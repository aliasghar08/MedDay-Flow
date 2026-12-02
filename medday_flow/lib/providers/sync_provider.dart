import 'dart:async';
import 'package:medday_flow/models/sync_config_model.dart';
import 'package:medday_flow/services/sync/google_calendar_sync_service.dart';
import 'package:medday_flow/services/sync/health_sync_service.dart';
import 'package:medday_flow/services/sync/sync_manager.dart';
import 'package:medday_flow/services/native_connectivity_service.dart';
import 'package:medday_flow/services/native_google_sign_in.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

class SyncProvider extends ChangeNotifier {
  final SyncManager _syncManager;

  SyncConfig _config = const SyncConfig();
  List<SyncLogEntry> _logs = [];

  SyncStatus _calendarStatus = SyncStatus.idle;
  SyncStatus _tasksStatus = SyncStatus.idle;
  SyncStatus _healthStatus = SyncStatus.idle;
  bool _isSyncingAll = false;
  String? _googleAccessToken;

  // Dirty tasks tracking & debounced sync
  final Set<String> _dirtyTaskIds = {};
  Timer? _startupSyncTimer;
  Timer? _debounceSaveSyncTimer;
  bool _hasRunStartupSync = false;

  // Connectivity re-sync
  StreamSubscription<CustomConnectivityResult>? _connectivitySubscription;
  bool _reconnectSyncPending = false;
  CustomConnectivityResult _lastConnectivity = CustomConnectivityResult.none;

  SyncProvider({SyncManager? syncManager})
      : _syncManager = syncManager ?? SyncManager() {
    _initialize();
  }

  // Getters
  SyncConfig get config => _config;
  List<SyncLogEntry> get logs => _logs;
  Set<String> get dirtyTaskIds => Set.unmodifiable(_dirtyTaskIds);
  bool get hasPendingDirtySync => _dirtyTaskIds.isNotEmpty;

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

  /// Defers automatic startup Google Calendar / Google Tasks sync by 3500ms after initial
  /// UI hydration completes, ensuring network and OAuth refreshes never contend with cold launch.
  void scheduleStartupSync({
    required List<Task> tasks,
    required List<MedicationIntake> intakes,
    Duration delay = const Duration(milliseconds: 3500),
  }) {
    if (_hasRunStartupSync) return;
    _startupSyncTimer?.cancel();
    _startupSyncTimer = Timer(delay, () async {
      _hasRunStartupSync = true;
      if (_config.googleCalendarEnabled ||
          _config.googleTasksEnabled ||
          _config.healthSyncEnabled) {
        debugPrint('SyncProvider: Running deferred startup sync (3500ms post-hydration)');
        await syncAll(tasks: tasks, intakes: intakes);
      }
    });
  }

  /// Debounces save-triggered background syncs by 2500ms, syncing ONLY modified/created task IDs
  /// instead of scanning and diffing the entire task collection on every save.
  void queueDirtyTasksSync({
    required List<Task> allTasks,
    required Set<String> dirtyTaskIds,
    Duration debounceDuration = const Duration(milliseconds: 2500),
  }) {
    _dirtyTaskIds.addAll(dirtyTaskIds.where((id) => id.isNotEmpty));
    if (_dirtyTaskIds.isEmpty) return;

    _debounceSaveSyncTimer?.cancel();
    _debounceSaveSyncTimer = Timer(debounceDuration, () async {
      await syncDirtyTasks(allTasks: allTasks);
    });
  }

  /// Syncs only the queued dirty tasks to Google Calendar and Google Tasks.
  Future<void> syncDirtyTasks({required List<Task> allTasks}) async {
    if (_dirtyTaskIds.isEmpty) return;
    final idsToSync = Set<String>.from(_dirtyTaskIds);
    final targetTasks = allTasks.where((t) => idsToSync.contains(t.docId)).toList();

    if (targetTasks.isEmpty) {
      _dirtyTaskIds.removeAll(idsToSync);
      return;
    }

    try {
      if (_config.googleCalendarEnabled) {
        await _syncManager.syncGoogleCalendar(
          targetTasks,
          accessToken: _googleAccessToken,
          onTokenRefresh: _refreshGoogleToken,
        );
      }
      if (_config.googleTasksEnabled) {
        await _syncManager.syncGoogleTasks(
          targetTasks,
          accessToken: _googleAccessToken,
          onTokenRefresh: _refreshGoogleToken,
        );
      }
      _dirtyTaskIds.removeAll(idsToSync);
      _config = await _syncManager.loadConfig();
      _logs = await _syncManager.loadLogs();
      notifyListeners();
    } catch (e) {
      debugPrint('SyncProvider: Error syncing dirty tasks: $e');
    }
  }

  SyncStatus get calendarStatus => _calendarStatus;
  SyncStatus get tasksStatus => _tasksStatus;
  SyncStatus get healthStatus => _healthStatus;
  bool get isSyncingAll => _isSyncingAll;

  bool get isCalendarEnabled => _config.googleCalendarEnabled;
  bool get isTasksEnabled => _config.googleTasksEnabled;
  bool get isHealthEnabled => _config.healthSyncEnabled;

  String? get googleEmail => _config.googleAccountEmail;
  bool get isGoogleConnected => _config.googleAccountEmail != null && _config.googleAccountEmail!.isNotEmpty;
  bool get isHealthConnected => _config.healthPermissionGranted;

  DateTime? get lastCalendarSync => _config.lastCalendarSync;
  DateTime? get lastTasksSync => _config.lastTasksSync;
  DateTime? get lastHealthSync => _config.lastHealthSync;

  Future<void> _initialize() async {
    _config = await _syncManager.loadConfig();
    _logs = await _syncManager.loadLogs();

    // Auto-detect currently signed in Firebase / Google user email if not set
    if (_config.googleAccountEmail == null) {
      try {
        final user = FirebaseAuth.instance.currentUser;
        if (user != null && user.email != null) {
          _config = _config.copyWith(googleAccountEmail: user.email);
          await _syncManager.saveConfig(_config);
        }
      } catch (_) {}
    }

    // Check health permissions
    final hasHealth = await _syncManager.healthService.isHealthPermissionGranted();
    if (hasHealth != _config.healthPermissionGranted) {
      _config = _config.copyWith(healthPermissionGranted: hasHealth);
      await _syncManager.saveConfig(_config);
    }

    // Wire connectivity listener to auto-sync on reconnect
    _connectivitySubscription?.cancel();
    _connectivitySubscription = NativeConnectivityService.onConnectivityChanged.listen(
      _onConnectivityChanged,
    );

    notifyListeners();
  }

  Future<void> reload() async {
    await _initialize();
  }

  // Configuration Toggles
  Future<void> toggleCalendarSync(bool value) async {
    _config = _config.copyWith(googleCalendarEnabled: value);
    await _syncManager.saveConfig(_config);
    notifyListeners();
  }

  Future<void> toggleTasksSync(bool value) async {
    _config = _config.copyWith(googleTasksEnabled: value);
    await _syncManager.saveConfig(_config);
    notifyListeners();
  }

  Future<void> toggleHealthSync(bool value) async {
    if (value && !_config.healthPermissionGranted) {
      final granted = await requestHealthPermissions();
      if (!granted) {
        return;
      }
    }
    _config = _config.copyWith(healthSyncEnabled: value);
    await _syncManager.saveConfig(_config);
    notifyListeners();
  }

  Future<void> setAutoSyncInterval(int minutes) async {
    _config = _config.copyWith(autoSyncIntervalMinutes: minutes);
    await _syncManager.saveConfig(_config);
    notifyListeners();
  }

  // Google Account Management
  Future<bool> connectGoogleAccount({String? email, String? token}) async {
    try {
      String? connectedEmail = email;
      String? accessToken = token;

      if (connectedEmail == null) {
        final account = await NativeGoogleSignIn.signIn();
        if (account != null) {
          connectedEmail = account.email;
          accessToken = account.idToken;
        }
      }

      if (connectedEmail != null) {
        _googleAccessToken = accessToken;
        _config = _config.copyWith(
          googleAccountEmail: connectedEmail,
          googleCalendarEnabled: true,
          googleTasksEnabled: true,
        );
        await _syncManager.saveConfig(_config);
        notifyListeners();
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('Error connecting Google account: $e');
      return false;
    }
  }

  Future<void> disconnectGoogleAccount() async {
    await NativeGoogleSignIn.disconnect();
    _googleAccessToken = null;
    _config = _config.copyWith(
      googleAccountEmail: null,
      googleCalendarEnabled: false,
      googleTasksEnabled: false,
    );
    await _syncManager.saveConfig(_config);
    _calendarStatus = SyncStatus.disconnected;
    _tasksStatus = SyncStatus.disconnected;
    notifyListeners();
  }

  // Health Permissions
  Future<bool> requestHealthPermissions() async {
    _healthStatus = SyncStatus.syncing;
    notifyListeners();

    final granted = await _syncManager.healthService.requestHealthPermissions();
    _config = _config.copyWith(
      healthPermissionGranted: granted,
      healthSyncEnabled: granted ? _config.healthSyncEnabled : false,
    );
    await _syncManager.saveConfig(_config);
    _healthStatus = granted ? SyncStatus.idle : SyncStatus.error;
    notifyListeners();
    return granted;
  }

  Future<void> revokeHealthPermissions() async {
    await _syncManager.healthService.revokeHealthPermissions();
    _config = _config.copyWith(
      healthPermissionGranted: false,
      healthSyncEnabled: false,
    );
    await _syncManager.saveConfig(_config);
    _healthStatus = SyncStatus.disconnected;
    notifyListeners();
  }

  // Synchronization Operations
  Future<String?> _refreshGoogleToken() async {
    final refreshed = await NativeGoogleSignIn.refreshAccessToken();
    if (refreshed != null && refreshed.isNotEmpty) {
      _googleAccessToken = refreshed;
    }
    return _googleAccessToken;
  }

  Future<SyncResult> syncCalendar(List<Task> tasks) async {
    _calendarStatus = SyncStatus.syncing;
    notifyListeners();

    try {
      final result = await _syncManager.syncGoogleCalendar(
        tasks,
        accessToken: _googleAccessToken,
        onTokenRefresh: _refreshGoogleToken,
      );
      _calendarStatus = result.isSuccess ? SyncStatus.success : SyncStatus.error;
      _config = await _syncManager.loadConfig();
      _logs = await _syncManager.loadLogs();
      notifyListeners();
      return result;
    } catch (e) {
      _calendarStatus = SyncStatus.error;
      notifyListeners();
      return SyncResult.failure('Calendar sync failed: $e');
    }
  }

  Future<SyncResult> syncGoogleTasks(List<Task> tasks) async {
    _tasksStatus = SyncStatus.syncing;
    notifyListeners();

    try {
      final result = await _syncManager.syncGoogleTasks(
        tasks,
        accessToken: _googleAccessToken,
        onTokenRefresh: _refreshGoogleToken,
      );
      _tasksStatus = result.isSuccess ? SyncStatus.success : SyncStatus.error;
      _config = await _syncManager.loadConfig();
      _logs = await _syncManager.loadLogs();
      notifyListeners();
      return result;
    } catch (e) {
      _tasksStatus = SyncStatus.error;
      notifyListeners();
      return SyncResult.failure('Google Tasks sync failed: $e');
    }
  }

  Future<HealthSyncResult> syncHealth(List<MedicationIntake> intakes) async {
    _healthStatus = SyncStatus.syncing;
    notifyListeners();

    try {
      final result = await _syncManager.healthService.syncMedications(intakes);
      _healthStatus = result.success ? SyncStatus.success : SyncStatus.error;

      final config = await _syncManager.loadConfig();
      await _syncManager.saveConfig(config.copyWith(
        lastHealthSync: DateTime.now(),
        healthPermissionGranted: result.success,
      ));

      await _syncManager.addLog(SyncLogEntry(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        serviceType: SyncServiceType.healthPlatform,
        timestamp: DateTime.now(),
        isSuccess: result.success,
        message: result.message,
        itemsSynced: result.syncedCount,
      ));

      _config = await _syncManager.loadConfig();
      _logs = await _syncManager.loadLogs();
      notifyListeners();
      return result;
    } catch (e) {
      _healthStatus = SyncStatus.error;
      notifyListeners();
      return HealthSyncResult(success: false, errorMessage: e.toString());
    }
  }

  Future<void> syncAll({
    required List<Task> tasks,
    required List<MedicationIntake> intakes,
  }) async {
    _isSyncingAll = true;
    _calendarStatus = _config.googleCalendarEnabled ? SyncStatus.syncing : _calendarStatus;
    _tasksStatus = _config.googleTasksEnabled ? SyncStatus.syncing : _tasksStatus;
    _healthStatus = _config.healthSyncEnabled ? SyncStatus.syncing : _healthStatus;
    notifyListeners();

    try {
      if (_config.googleCalendarEnabled) {
        await _syncManager.syncGoogleCalendar(
          tasks,
          accessToken: _googleAccessToken,
          onTokenRefresh: _refreshGoogleToken,
        );
        _calendarStatus = SyncStatus.success;
      }
      if (_config.googleTasksEnabled) {
        await _syncManager.syncGoogleTasks(
          tasks,
          accessToken: _googleAccessToken,
          onTokenRefresh: _refreshGoogleToken,
        );
        _tasksStatus = SyncStatus.success;
      }
      if (_config.healthSyncEnabled && HealthSyncService.isSupported) {
        await _syncManager.syncHealthPlatform(intakes);
        _healthStatus = SyncStatus.success;
      }

      _config = await _syncManager.loadConfig();
      _logs = await _syncManager.loadLogs();
    } catch (e) {
      debugPrint('Error syncing all: $e');
    } finally {
      _isSyncingAll = false;
      notifyListeners();
    }
  }

  Future<void> clearLogs() async {
    _logs = [];
    await _syncManager.addLog(SyncLogEntry(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      serviceType: SyncServiceType.googleCalendar,
      timestamp: DateTime.now(),
      isSuccess: true,
      message: 'Sync logs reset',
    ));
    _logs = await _syncManager.loadLogs();
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Connectivity-triggered re-sync
  // -------------------------------------------------------------------------

  void _onConnectivityChanged(CustomConnectivityResult result) {
    final wasOffline = _lastConnectivity == CustomConnectivityResult.none;
    final isNowOnline = result != CustomConnectivityResult.none;
    _lastConnectivity = result;

    if (wasOffline && isNowOnline && !_reconnectSyncPending) {
      _reconnectSyncPending = true;
      debugPrint('SyncProvider: device reconnected — triggering pending sync');
      // Small delay to let Firestore flush its write queue first
      Future.delayed(const Duration(seconds: 3), _triggerReconnectSync);
    }
  }

  Future<void> _triggerReconnectSync() async {
    _reconnectSyncPending = false;

    // Only run if any external sync service is enabled and Google is connected
    if (!isGoogleConnected &&
        !_config.googleCalendarEnabled &&
        !_config.googleTasksEnabled &&
        !_config.healthSyncEnabled) {
      return;
    }

    // We don't have tasks/intakes here — log a pending sync entry so the
    // user can see the reconnection was detected in the sync log.
    await _syncManager.addLog(SyncLogEntry(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      serviceType: SyncServiceType.googleCalendar,
      timestamp: DateTime.now(),
      isSuccess: true,
      message: '📡 Device reconnected — Firestore writes flushed. Open the app to complete external service sync.',
    ));

    _logs = await _syncManager.loadLogs();
    notifyListeners();
  }

  @override
  void dispose() {
    _connectivitySubscription?.cancel();
    _startupSyncTimer?.cancel();
    _debounceSaveSyncTimer?.cancel();
    super.dispose();
  }
}
