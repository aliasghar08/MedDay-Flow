import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:medday_flow/services/native_preferences_service.dart';
import 'package:medday_flow/services/watch_vitals_service.dart';

/// State provider for watch-synced and manually logged biometric vitals.
/// Persists snapshots locally via NativePreferencesService and syncs
/// timestamped BP/HR entries to Firestore for PDF report correlation.
class VitalsProvider extends ChangeNotifier {
  static const String _snapshotPrefsKey = 'medday_watch_vitals_snapshot_v1';
  static const String _historyPrefsKey = 'medday_watch_vitals_history_v1';
  static const String _permissionPrefsKey = 'medday_watch_vitals_permission_v1';

  final WatchVitalsService _service;
  final NativePreferencesService? _customPrefs;
  final FirebaseFirestore? _customFirestore;
  final FirebaseAuth? _customAuth;

  WatchVitalsSnapshot _snapshot = WatchVitalsSnapshot.empty();
  List<VitalReadingEntry> _history = [];
  bool _isAvailable = false;
  bool _hasPermission = false;
  bool _isLoading = false;
  bool _initialized = false;
  DateTime? _lastNativeSyncAt;
  static const Duration _nativeSyncTtl = Duration(seconds: 60);

  VitalsProvider({
    WatchVitalsService? service,
    NativePreferencesService? prefsService,
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    bool autoLoad = true,
  })  : _service = service ?? WatchVitalsService(),
        _customPrefs = prefsService,
        _customFirestore = firestore,
        _customAuth = auth {
    if (autoLoad) {
      initialize();
    }
  }

  WatchVitalsSnapshot get snapshot => _snapshot;
  List<VitalReadingEntry> get history => List.unmodifiable(_history);
  DerivedVitalsAnalytics get derivedAnalytics =>
      DerivedVitalsAnalytics.compute(snapshot: _snapshot, history: _history);
  bool get isAvailable => _isAvailable;
  bool get hasPermission => _hasPermission;
  bool get isLoading => _isLoading;
  bool get initialized => _initialized;

  Future<NativePreferencesService> _getPrefs() async {
    return _customPrefs ?? await NativePreferencesService.getInstance();
  }

  String? _currentUid() {
    try {
      return (_customAuth ?? FirebaseAuth.instance).currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  FirebaseFirestore? _getFirestore() {
    try {
      return _customFirestore ?? FirebaseFirestore.instance;
    } catch (_) {
      return null;
    }
  }

  Future<void> initialize() async {
    if (_initialized) return;
    await _loadLocalCache();
    _isAvailable = await _service.checkAvailability();
    _initialized = true;
    notifyListeners();
    if (_hasPermission && _isAvailable) {
      Future.delayed(const Duration(milliseconds: 1200), () {
        if (_hasPermission && _isAvailable) {
          refreshVitals(silent: true);
        }
      });
    }
  }

  Future<void> _loadLocalCache() async {
    try {
      final prefs = await _getPrefs();
      _hasPermission = prefs.getBool(_permissionPrefsKey) ?? false;

      final rawSnap = prefs.getString(_snapshotPrefsKey);
      if (rawSnap != null && rawSnap.isNotEmpty) {
        final decoded = jsonDecode(rawSnap);
        if (decoded is Map<String, dynamic>) {
          _snapshot = WatchVitalsSnapshot.fromMap(decoded);
        }
      }

      final rawHistory = prefs.getString(_historyPrefsKey);
      if (rawHistory != null && rawHistory.isNotEmpty) {
        final decoded = jsonDecode(rawHistory);
        if (decoded is List) {
          _history = decoded
              .whereType<Map>()
              .map((m) => VitalReadingEntry.fromMap(m))
              .toList()
            ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
        }
      }
    } catch (e) {
      debugPrint('VitalsProvider._loadLocalCache error: $e');
    }
  }

  Future<void> _saveLocalCache() async {
    try {
      final prefs = await _getPrefs();
      await prefs.setBool(_permissionPrefsKey, _hasPermission);
      await prefs.setString(_snapshotPrefsKey, jsonEncode(_snapshot.toMap()));
      final trimmed = _history.take(120).map((e) => e.toMap()).toList();
      await prefs.setString(_historyPrefsKey, jsonEncode(trimmed));
    } catch (e) {
      debugPrint('VitalsProvider._saveLocalCache error: $e');
    }
  }

  Future<bool> requestPermissionsAndSync() async {
    _isLoading = true;
    notifyListeners();
    try {
      _isAvailable = await _service.checkAvailability();
      final granted = await _service.requestVitalsPermissions();
      _hasPermission = granted;
      _initialized = true;
      await _saveLocalCache();
      if (granted) {
        await refreshVitals(silent: true, force: true);
      }
      return granted;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> refreshVitals({bool silent = false, bool force = false}) async {
    if (!force &&
        _lastNativeSyncAt != null &&
        DateTime.now().difference(_lastNativeSyncAt!) < _nativeSyncTtl) {
      return;
    }
    if (!silent) {
      _isLoading = true;
      notifyListeners();
    }
    try {
      final fetched = await _service.fetchWatchVitalsSummary(
        stepGoal: _snapshot.stepGoal,
      );
      _lastNativeSyncAt = DateTime.now();
      if (fetched != null) {
        final mergedCaps = <VitalMetricType>{
          ...fetched.supportedMetrics,
          if ((_snapshot.systolicBp != null && _snapshot.systolicBp! > 0) ||
              (_snapshot.diastolicBp != null && _snapshot.diastolicBp! > 0))
            VitalMetricType.bloodPressure,
          if (_snapshot.latestHeartRate != null) VitalMetricType.heartRate,
        };
        _snapshot = fetched.copyWith(
          supportedMetrics: mergedCaps,
          systolicBp: fetched.systolicBp ?? _snapshot.systolicBp,
          systolicTimestamp:
              fetched.systolicTimestamp ?? _snapshot.systolicTimestamp,
          systolicSource: fetched.systolicSource ?? _snapshot.systolicSource,
          diastolicBp: fetched.diastolicBp ?? _snapshot.diastolicBp,
          diastolicTimestamp:
              fetched.diastolicTimestamp ?? _snapshot.diastolicTimestamp,
          diastolicSource: fetched.diastolicSource ?? _snapshot.diastolicSource,
          bpTimestamp: fetched.bpTimestamp ?? _snapshot.bpTimestamp,
          hrvMs: fetched.hrvMs ?? _snapshot.hrvMs,
          hrvTimestamp: fetched.hrvTimestamp ?? _snapshot.hrvTimestamp,
          hrvSource: fetched.hrvSource ?? _snapshot.hrvSource,
          latestHeartRate: fetched.latestHeartRate ?? _snapshot.latestHeartRate,
        );
        _recordSyncedHistoryEntries(fetched);
        await _saveLocalCache();
      }
      await _syncHistoryFromFirestore();
    } finally {
      if (!silent) {
        _isLoading = false;
      }
      notifyListeners();
    }
  }

  bool _isDuplicateWithin60s(VitalReadingEntry candidate) {
    return _history.any((e) {
      if (e.id == candidate.id) return true;
      if (e.type != candidate.type) return false;
      if ((e.recordedAt.difference(candidate.recordedAt).inSeconds).abs() > 60) {
        return false;
      }
      if (candidate.type == VitalMetricType.bloodPressure) {
        return e.systolicBp == candidate.systolicBp &&
            e.diastolicBp == candidate.diastolicBp;
      }
      return e.heartRateBpm?.round() == candidate.heartRateBpm?.round();
    });
  }

  void _recordSyncedHistoryEntries(WatchVitalsSnapshot fetched) {
    final ts = fetched.bpTimestamp ??
        fetched.systolicTimestamp ??
        fetched.diastolicTimestamp;
    if ((fetched.systolicBp != null || fetched.diastolicBp != null) &&
        ts != null) {
      final entry = VitalReadingEntry(
        id: 'bp_${ts.millisecondsSinceEpoch}',
        type: VitalMetricType.bloodPressure,
        systolicBp: fetched.systolicBp,
        diastolicBp: fetched.diastolicBp,
        source: fetched.systolicSource ??
            fetched.diastolicSource ??
            fetched.connectedSourceName,
        recordedAt: ts,
      );
      if (!_isDuplicateWithin60s(entry)) {
        _history.insert(0, entry);
      }
    }
    if (fetched.hrvMs != null && fetched.hrvMs! > 0) {
      final hrvTs = fetched.hrvTimestamp ?? fetched.lastUpdated;
      final hrvEntry = VitalReadingEntry(
        id: 'hrv_${hrvTs.millisecondsSinceEpoch}',
        type: VitalMetricType.hrv,
        hrvMs: fetched.hrvMs,
        restingHeartRate: fetched.restingHeartRate,
        spo2Percent: fetched.spo2Percent,
        source: fetched.hrvSource ?? fetched.connectedSourceName,
        recordedAt: hrvTs,
      );
      if (!_isDuplicateWithin60s(hrvEntry)) {
        _history.insert(0, hrvEntry);
      }
    }
  }

  Future<bool> logBloodPressure({
    required int systolic,
    required int diastolic,
    DateTime? recordedAt,
  }) async {
    if (systolic <= 0 || diastolic <= 0) return false;
    final now = recordedAt ?? DateTime.now();
    await _service.writeBloodPressure(
      systolic: systolic,
      diastolic: diastolic,
      timestamp: now,
    );

    final updatedCaps = <VitalMetricType>{
      ..._snapshot.supportedMetrics,
      VitalMetricType.bloodPressure,
    };
    _snapshot = _snapshot.copyWith(
      supportedMetrics: updatedCaps,
      systolicBp: systolic,
      systolicTimestamp: now,
      systolicSource: 'Manual Entry',
      diastolicBp: diastolic,
      diastolicTimestamp: now,
      diastolicSource: 'Manual Entry',
      bpTimestamp: now,
      lastUpdated: now,
    );

    final entry = VitalReadingEntry(
      id: 'bp_${now.millisecondsSinceEpoch}',
      type: VitalMetricType.bloodPressure,
      systolicBp: systolic,
      diastolicBp: diastolic,
      source: _snapshot.isWatchSource ? _snapshot.connectedSourceName : 'Manual Entry',
      recordedAt: now,
    );
    _history.insert(0, entry);
    await _saveLocalCache();
    await _persistEntryToFirestore(entry);
    notifyListeners();
    return true;
  }

  Future<bool> logHeartRate({
    required double bpm,
    DateTime? recordedAt,
  }) async {
    if (bpm <= 0) return false;
    final now = recordedAt ?? DateTime.now();
    await _service.writeHeartRate(bpm: bpm, timestamp: now);

    final updatedCaps = <VitalMetricType>{
      ..._snapshot.supportedMetrics,
      VitalMetricType.heartRate,
    };
    final currentMin = _snapshot.minHeartRate;
    final currentMax = _snapshot.maxHeartRate;
    _snapshot = _snapshot.copyWith(
      supportedMetrics: updatedCaps,
      latestHeartRate: bpm,
      minHeartRate: currentMin == null || bpm < currentMin ? bpm : currentMin,
      maxHeartRate: currentMax == null || bpm > currentMax ? bpm : currentMax,
      lastUpdated: now,
    );

    final entry = VitalReadingEntry(
      id: 'hr_${now.millisecondsSinceEpoch}',
      type: VitalMetricType.heartRate,
      heartRateBpm: bpm,
      source: _snapshot.isWatchSource ? _snapshot.connectedSourceName : 'Manual Entry',
      recordedAt: now,
    );
    _history.insert(0, entry);
    await _saveLocalCache();
    await _persistEntryToFirestore(entry);
    notifyListeners();
    return true;
  }

  Future<void> _persistEntryToFirestore(VitalReadingEntry entry) async {
    final uid = _currentUid();
    final db = _getFirestore();
    if (uid == null || db == null) return;
    try {
      await db
          .collection('users')
          .doc(uid)
          .collection('vitals_history')
          .doc(entry.id)
          .set(entry.toMap(), SetOptions(merge: true));
    } catch (e) {
      debugPrint('VitalsProvider._persistEntryToFirestore error: $e');
    }
  }

  Future<void> _syncHistoryFromFirestore() async {
    final uid = _currentUid();
    final db = _getFirestore();
    if (uid == null || db == null) return;
    try {
      final snap = await db
          .collection('users')
          .doc(uid)
          .collection('vitals_history')
          .orderBy('timestamp', descending: true)
          .limit(90)
          .get();
      if (snap.docs.isEmpty) return;
      for (final doc in snap.docs) {
        final entry = VitalReadingEntry.fromMap(doc.data());
        if (!_isDuplicateWithin60s(entry)) {
          _history.add(entry);
        }
      }
      _history.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    } catch (e) {
      debugPrint('VitalsProvider._syncHistoryFromFirestore error: $e');
    }
  }
}
