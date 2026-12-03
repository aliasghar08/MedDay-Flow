import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:medday_flow/utils/alarm_helper.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';
import 'package:medday_flow/utils/medication_model/symptom_log.dart';
import 'package:medday_flow/models/care_circle_model.dart';
import 'package:medday_flow/services/sync/sync_manager.dart';
import 'package:medday_flow/services/personalization_service.dart';
import 'package:medday_flow/services/analytics_service.dart';
import 'package:medday_flow/models/drug_interaction_model.dart';
import 'package:medday_flow/services/drug_interaction_service.dart';
import 'package:medday_flow/services/medication_analytics_service.dart';
import 'package:medday_flow/services/native_preferences_service.dart';
import 'package:medday_flow/services/native_siri_service.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:flutter/material.dart';

class StorageOptimizationResult {
  final int purgedRecordsCount;
  final bool success;
  final String message;

  const StorageOptimizationResult({
    required this.purgedRecordsCount,
    required this.success,
    required this.message,
  });
}

/// Result of evaluating PRN cooldown and 24-hour cumulative molecule ceiling.
class PrnSafetyStatus {
  final Duration? cooldownRemaining;
  final double cumulative24h;
  final double? maxDailyDoseAmount;
  final double nextDoseAmount;

  const PrnSafetyStatus({
    this.cooldownRemaining,
    required this.cumulative24h,
    this.maxDailyDoseAmount,
    required this.nextDoseAmount,
  });

  bool get isCooldownActive =>
      cooldownRemaining != null && cooldownRemaining! > Duration.zero;

  bool get wouldExceedDailyCeiling =>
      maxDailyDoseAmount != null &&
      maxDailyDoseAmount! > 0 &&
      (cumulative24h + nextDoseAmount) > maxDailyDoseAmount!;

  bool get hasWarning => isCooldownActive || wouldExceedDailyCeiling;
}

/// Forecasted supply & run-out calculation for a medication.
class RefillForecast {
  final Medication medication;
  final double dailyBurnRate;
  final double? daysOfSupplyRemaining;
  final DateTime? estimatedRunOutDate;

  const RefillForecast({
    required this.medication,
    required this.dailyBurnRate,
    this.daysOfSupplyRemaining,
    this.estimatedRunOutDate,
  });

  bool get isLowStock =>
      daysOfSupplyRemaining != null && daysOfSupplyRemaining! <= 5.0;
}

class MedicationProvider extends ChangeNotifier {
  final FirebaseFirestore? _customFirestore;
  FirebaseFirestore get _firestore => _customFirestore ?? FirebaseFirestore.instance;

  MedicationProvider({FirebaseFirestore? firestore}) : _customFirestore = firestore;

  List<Medication> _medications = [];
  List<MedicationSchedule> _schedules = [];
  List<Medication> _activeMedications = [];
  List<MedicationSchedule> _activeSchedules = [];
  List<MedicationIntake> _selectedDateIntakes = [];
  DateTime _selectedDate = MedicationIntake.getLogicalDate(DateTime.now());
  bool _isLoading = false;
  bool _isInitialLoading = true;
  bool _hasReceivedMedicationsSnapshot = false;
  bool _hasReceivedSchedulesSnapshot = false;
  Timer? _initialLoadingTimeout;
  String? _errorMessage;
  String? _userId;

  // Fingerprint caches for safety & personalization memoization
  String? _cachedPersonalizationFingerprint;
  String? _cachedDrugInteractionFingerprint;
  final Map<String, List<DrugInteractionAlert>> _cachedDrugInteractions = {};

  StreamSubscription<QuerySnapshot>? _medicationsSubscription;
  StreamSubscription<QuerySnapshot>? _schedulesSubscription;
  StreamSubscription<DocumentSnapshot>? _userProfileSubscription;
  StreamSubscription<QuerySnapshot>? _symptomLogsSubscription;
  final Map<String, StreamSubscription<QuerySnapshot>> _intakesSubscriptions =
      {};

  List<SymptomLog> _symptomLogs = [];
  List<SymptomLog> get symptomLogs => List.unmodifiable(_symptomLogs);

  /// Periodic timer to re-compute intakes (catches pending → missed transitions)
  Timer? _periodicRefreshTimer;

  /// Timer that fires at the next 4:00 AM circadian boundary to regenerate intakes
  Timer? _circadianResetTimer;

  /// Coalescing timers for debouncing rapid back-to-back generation & notification passes
  Timer? _retriggerDebounceTimer;
  Timer? _notificationDebounceTimer;
  Timer? _postIntakeSideEffectsTimer;
  Timer? _initialSiriSyncTimer;
  Timer? _intakeCacheFallbackTimer;
  bool _hasCompletedFirstHydrationRender = false;
  bool _hasReceivedLiveIntakeSnapshot = false;
  bool _allowCachedSweepFallback = false;
  String? _activeIntakeListenerDateKey;

  int _wakingDayCutoffHour = MedicationIntake.defaultCircadianCutoffHour;
  int get wakingDayCutoffHour => _wakingDayCutoffHour;

  /// In-flight intake slot IDs currently being written to Firestore
  final Set<String> _pendingIntakeIds = {};
  Set<String> get pendingIntakeIds => Set.unmodifiable(_pendingIntakeIds);

  @visibleForTesting
  int debugFirestoreWriteCount = 0;

  @visibleForTesting
  int debugSideEffectCount = 0;

  /// Strict monotonic precedence for intake statuses:
  /// taken (3) > skipped (2) > missed (1) > pending (0).
  static int statusPrecedence(IntakeStatus status) {
    switch (status) {
      case IntakeStatus.taken:
        return 3;
      case IntakeStatus.skipped:
        return 2;
      case IntakeStatus.missed:
        return 1;
      case IntakeStatus.pending:
      case IntakeStatus.upcoming:
        return 0;
    }
  }

  /// Returns true if writing [targetStatus] over [existingStatus] should be skipped
  /// because the slot already has the exact same or higher-priority status.
  static bool shouldSkipIntakeWrite(
    IntakeStatus existingStatus,
    IntakeStatus targetStatus, {
    bool allowDowngrade = false,
  }) {
    if (existingStatus == targetStatus) return true;
    if (!allowDowngrade && statusPrecedence(existingStatus) > statusPrecedence(targetStatus)) {
      return true;
    }
    return false;
  }

  List<QueryDocumentSnapshot> _rawSchedulesDocs = [];
  final Map<String, MedicationIntake> _rawRecordedIntakes = {};
  final Map<String, MedicationIntake> _selectedDateIntakesById = {};
  final Set<String> _activeMedicationIds = {};
  bool _hasBackfilled = false;
  bool _hasLoadedArchivedMedications = false;
  bool get hasLoadedArchivedMedications => _hasLoadedArchivedMedications;

  // Active Family & Caregiver Profile Context
  ActiveProfileContext _activeProfile = const ActiveProfileContext.self();

  // Personalization state
  bool _isPersonalizationEnabled = true;
  ReminderShiftSuggestion? _activeReminderShiftSuggestion;
  CircadianCutoffSuggestion? _activeCircadianCutoffSuggestion;
  NotificationProfileConfig _notificationProfileConfig = const NotificationProfileConfig(
    profile: NotificationProfile.standard,
    adherenceRate: 1.0,
    totalScheduledDoses: 0,
    takenDoses: 0,
    preDoseLeadMinutes: 0,
    followUpCheckInEnabled: false,
  );
  List<RankedUpNextItem> _rankedUpNextItems = [];
  List<Task> _cachedTasksForPersonalization = [];

  // Memoized intake stats & groupings for O(1) widget builds
  Map<String, List<MedicationIntake>>? _cachedIntakesByTimeOfDay;
  int? _cachedTakenCount;
  int? _cachedSkippedCount;
  int? _cachedPendingCount;
  int? _cachedMissedCount;

  void _invalidateIntakesCache() {
    _cachedIntakesByTimeOfDay = null;
    _cachedTakenCount = null;
    _cachedSkippedCount = null;
    _cachedPendingCount = null;
    _cachedMissedCount = null;
  }

  void _ensureIntakesCountsComputed() {
    if (_cachedTakenCount != null) return;
    int taken = 0;
    int skipped = 0;
    int pending = 0;
    int missed = 0;
    for (final i in _selectedDateIntakes) {
      switch (i.status) {
        case IntakeStatus.taken:
          taken++;
          break;
        case IntakeStatus.skipped:
          skipped++;
          break;
        case IntakeStatus.pending:
          pending++;
          break;
        case IntakeStatus.missed:
          missed++;
          break;
        case IntakeStatus.upcoming:
          break;
      }
    }
    _cachedTakenCount = taken;
    _cachedSkippedCount = skipped;
    _cachedPendingCount = pending;
    _cachedMissedCount = missed;
  }

  // Getters
  List<Medication> get medications => List.unmodifiable(_medications);
  List<MedicationSchedule> get schedules => List.unmodifiable(_schedules);
  List<Medication> get activeMedications => List.unmodifiable(_activeMedications);
  List<MedicationSchedule> get activeSchedules => List.unmodifiable(_activeSchedules);
  List<MedicationIntake> get selectedDateIntakes =>
      List.unmodifiable(_selectedDateIntakes);
  List<MedicationIntake> get todayIntakes => selectedDateIntakes;
  DateTime get selectedDate => _selectedDate;
  bool get isLoading => _isLoading;
  bool get isInitialLoading => _isInitialLoading;
  String? get errorMessage => _errorMessage;
  int get activeMedicationCount => _activeMedications.length;

  bool _isScheduleActive(MedicationSchedule schedule) {
    if (!schedule.medication.isActive) return false;
    if (schedule.endDate != null) {
      final now = DateTime.now();
      final yesterdayStart = DateTime(now.year, now.month, now.day - 1);
      if (schedule.endDate!.isBefore(yesterdayStart)) {
        return false;
      }
    }
    return true;
  }

  void _partitionActiveRegimens() {
    final Map<String, List<MedicationSchedule>> schedulesByMedId = {};
    final List<MedicationSchedule> activeScheds = [];
    for (final s in _schedules) {
      schedulesByMedId.putIfAbsent(s.medication.medicationId, () => []).add(s);
      if (_isScheduleActive(s)) {
        activeScheds.add(s);
      }
    }
    _activeSchedules = activeScheds;

    final List<Medication> activeMeds = [];
    final Set<String> activeIds = {};
    for (final m in _medications) {
      if (!m.isActive) continue;
      final medScheds = schedulesByMedId[m.medicationId];
      final isActive = medScheds == null || medScheds.isEmpty || medScheds.any(_isScheduleActive);
      if (isActive) {
        activeMeds.add(m);
        activeIds.add(m.medicationId);
      }
    }
    _activeMedications = activeMeds;
    _activeMedicationIds
      ..clear()
      ..addAll(activeIds);
  }

  /// Lazily loads archived/inactive medications & schedules only when the user opens an archived filter.
  Future<void> loadArchivedMedications() async {
    if (_userId == null || _hasLoadedArchivedMedications) return;
    _hasLoadedArchivedMedications = true;
    try {
      final targetRoot = _getTargetRootDoc();
      final medSnap = await targetRoot
          .collection('medications')
          .where('isActive', isEqualTo: false)
          .get();
      final schedSnap = await targetRoot
          .collection('schedules')
          .where('medication.isActive', isEqualTo: false)
          .get();

      final existingMedIds = _medications.map((m) => m.medicationId).toSet();
      for (final doc in medSnap.docs) {
        final med = Medication.fromMap(doc.data(), doc.id);
        if (!existingMedIds.contains(med.medicationId)) {
          _medications.add(med);
          existingMedIds.add(med.medicationId);
        }
      }

      final existingSchedIds = _schedules.map((s) => s.scheduleId).toSet();
      final medById = {for (final m in _medications) m.medicationId: m};
      for (final doc in schedSnap.docs) {
        final data = doc.data();
        final sched = MedicationSchedule.fromMap(
          data,
          doc.id,
          medById[data['medicationId']],
        );
        if (!existingSchedIds.contains(sched.scheduleId)) {
          _schedules.add(sched);
          existingSchedIds.add(sched.scheduleId);
        }
      }
      _partitionActiveRegimens();
      notifyListeners();
    } catch (e) {
      _hasLoadedArchivedMedications = false;
      debugPrint('MedicationProvider: Error loading archived medications: $e');
    }
  }

  String _computeSafetyAndPersonalizationFingerprint() {
    final activeMedIds = _activeMedications.map((m) => m.medicationId).toList()..sort();
    final intakeCount = _rawRecordedIntakes.length;
    int latestIntakeTs = 0;
    for (final intake in _rawRecordedIntakes.values) {
      final ts = intake.actualTime?.millisecondsSinceEpoch ?? intake.scheduledTime.millisecondsSinceEpoch;
      if (ts > latestIntakeTs) latestIntakeTs = ts;
    }
    return '${activeMedIds.join(",")}_intakes:${intakeCount}_ts:$latestIntakeTs';
  }

  /// Memoized drug interaction alerts evaluation behind an active-regimen fingerprint.
  List<DrugInteractionAlert> getDrugInteractions(Medication candidate) {
    final currentFp = _computeSafetyAndPersonalizationFingerprint();
    if (_cachedDrugInteractionFingerprint != currentFp) {
      _cachedDrugInteractions.clear();
      _cachedDrugInteractionFingerprint = currentFp;
    }
    return _cachedDrugInteractions.putIfAbsent(candidate.medicationId, () {
      return DrugInteractionService.evaluate(
        candidate: candidate,
        activeMedications: _activeMedications,
      );
    });
  }

  /// Evaluates drug interaction alerts in a background Dart isolate, caching behind active-regimen fingerprint.
  Future<List<DrugInteractionAlert>> getDrugInteractionsInIsolate(Medication candidate) async {
    final currentFp = _computeSafetyAndPersonalizationFingerprint();
    if (_cachedDrugInteractionFingerprint != currentFp) {
      _cachedDrugInteractions.clear();
      _cachedDrugInteractionFingerprint = currentFp;
    }
    final cached = _cachedDrugInteractions[candidate.medicationId];
    if (cached != null) return cached;

    final alerts = await DrugInteractionService.evaluateRegimenInIsolate(
      candidate: candidate,
      activeMedications: _activeMedications,
    );
    _cachedDrugInteractions[candidate.medicationId] = alerts;
    return alerts;
  }

  @visibleForTesting
  void setTestData({
    List<Medication>? medications,
    List<MedicationSchedule>? schedules,
    List<MedicationIntake>? intakes,
  }) {
    if (medications != null) _medications = List.from(medications);
    if (schedules != null) _schedules = List.from(schedules);
    _partitionActiveRegimens();
    if (intakes != null) {
      _selectedDateIntakes = List.from(intakes);
      _selectedDateIntakesById
        ..clear()
        ..addEntries(intakes.map((i) => MapEntry(i.intakeId, i)));
      for (final intake in intakes) {
        if (intake.status != IntakeStatus.pending) {
          _rawRecordedIntakes[intake.intakeId] = intake;
        }
      }
      _invalidateIntakesCache();
    }
    notifyListeners();
  }

  @visibleForTesting
  void simulateSnapshotMergeForTesting(
    List<MedicationIntake> incomingIntakes, {
    required bool isFromCache,
    DateTime? logicalDate,
  }) {
    final targetDate = logicalDate ?? _selectedDate;
    for (final intake in incomingIntakes) {
      if (_pendingIntakeIds.contains(intake.intakeId)) continue;
      final existing = _rawRecordedIntakes[intake.intakeId];
      if (isFromCache &&
          existing != null &&
          statusPrecedence(existing.status) > statusPrecedence(intake.status)) {
        continue;
      }
      _rawRecordedIntakes[intake.intakeId] = intake;
    }
    final canAutoMarkMissed = !isFromCache || _hasReceivedLiveIntakeSnapshot || _allowCachedSweepFallback;
    _computeFinalIntakes(targetDate, autoMarkMissed: canAutoMarkMissed);
  }

  // Active Profile Getters
  ActiveProfileContext get activeProfile => _activeProfile;
  bool get isCurrentProfileReadOnly => _activeProfile.isReadOnly;

  // Personalization Getters
  bool get isPersonalizationEnabled => _isPersonalizationEnabled;
  ReminderShiftSuggestion? get activeReminderShiftSuggestion => _activeReminderShiftSuggestion;
  CircadianCutoffSuggestion? get activeCircadianCutoffSuggestion => _activeCircadianCutoffSuggestion;
  NotificationProfileConfig get notificationProfileConfig => _notificationProfileConfig;
  List<RankedUpNextItem> get rankedUpNextItems => List.unmodifiable(_rankedUpNextItems);
  RankedUpNextItem? get topRankedItem => _rankedUpNextItems.isNotEmpty ? _rankedUpNextItems.first : null;
  List<MedicationIntake> get historicalIntakes => List.unmodifiable(_rawRecordedIntakes.values);

  /// Current circadian logical date (runs wakingDayCutoffHour to next day cutoff)
  DateTime get currentLogicalDate =>
      MedicationIntake.getLogicalDate(DateTime.now(), cutoffHour: _wakingDayCutoffHour);

  /// Whether the currently viewed date is the active logical day
  bool get isSelectedDateToday {
    final sel = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day);
    final cur = currentLogicalDate;
    return sel.year == cur.year && sel.month == cur.month && sel.day == cur.day;
  }

  /// Whether current wall-clock time is in the bedtime/night cycle (9 PM - 4 AM)
  bool get isNightCycleActive {
    final h = DateTime.now().hour;
    return h >= 21 || h < 5;
  }

  /// Returns intakes that are actively "Due Now" or needing attention right now
  List<MedicationIntake> get dueNowIntakes {
    final now = DateTime.now();
    return _selectedDateIntakes.where((i) => i.isDueNow(now)).toList();
  }

  /// Returns the next upcoming intake scheduled in the future for today or tomorrow
  MedicationIntake? get nextUpcomingIntake {
    final now = DateTime.now();

    // 1. Check selected date intakes if viewed date is today
    if (isSelectedDateToday) {
      final upcoming = _selectedDateIntakes
          .where(
            (i) =>
                i.status == IntakeStatus.pending &&
                i.scheduledTime.isAfter(now),
          )
          .toList();
      if (upcoming.isNotEmpty) {
        upcoming.sort((a, b) => a.scheduledTime.compareTo(b.scheduledTime));
        return upcoming.first;
      }
    }

    // 2. Scan active schedules for logical today and tomorrow to ensure upcoming card is always accurate
    final logicalToday = currentLogicalDate;
    final logicalTomorrow = logicalToday.add(const Duration(days: 1));

    final List<MedicationIntake> allCandidates = [];
    for (final schedule in _schedules) {
      if (!schedule.medication.isActive) continue;
      allCandidates.addAll(schedule.generateIntakesForDate(logicalToday));
      allCandidates.addAll(schedule.generateIntakesForDate(logicalTomorrow));
    }

    final List<MedicationIntake> upcomingList = [];
    for (final candidate in allCandidates) {
      final actual = _rawRecordedIntakes[candidate.intakeId] ?? candidate;
      if (actual.status == IntakeStatus.pending && actual.scheduledTime.isAfter(now)) {
        upcomingList.add(actual);
      }
    }

    if (upcomingList.isNotEmpty) {
      upcomingList.sort((a, b) => a.scheduledTime.compareTo(b.scheduledTime));
      return upcomingList.first;
    }
    return null;
  }

  /// Returns the immediate pending or upcoming intake to be taken next
  MedicationIntake? get dueNextIntake {
    final pending = _selectedDateIntakes
        .where((i) => i.status == IntakeStatus.pending)
        .toList();
    if (pending.isNotEmpty) {
      pending.sort((a, b) => a.scheduledTime.compareTo(b.scheduledTime));
      return pending.first;
    }
    return nextUpcomingIntake;
  }

  /// Syncs current medication catalog, Due Next dose, and adherence metrics to native UserDefaults
  Future<void> syncSiriSnapshot() async {
    final next = dueNextIntake;
    final remaining = pendingIntakesCount;
    String? dueNextTime;
    if (next != null) {
      final hour = next.scheduledTime.hour;
      final minute = next.scheduledTime.minute.toString().padLeft(2, '0');
      final period = hour >= 12 ? 'PM' : 'AM';
      final formattedHour = hour > 12 ? hour - 12 : (hour == 0 ? 12 : hour);
      dueNextTime = '$formattedHour:$minute $period';
    }

    String? dueNextSafety;
    String? dueNextColor;
    if (next != null) {
      final alerts = getDrugInteractions(next.schedule.medication);
      if (alerts.isNotEmpty) {
        dueNextSafety = alerts.first.description;
      }
      dueNextColor = next.schedule.medication.color;
    }

    final now = DateTime.now();
    final activeMedsList = _activeMedications.map((m) {
      final alerts = getDrugInteractions(m);
      final safetyText = alerts.isNotEmpty ? alerts.first.description : '';

      final foodAlerts = alerts.where((a) => a.type == InteractionType.foodSpacing);
      final mealRule = foodAlerts.isNotEmpty
          ? foodAlerts.first.recommendation
          : (m.description ?? '');

      final intakesForMed = _selectedDateIntakes
          .where((i) => i.schedule.medication.medicationId == m.medicationId)
          .toList();

      final isTakenToday = intakesForMed.isNotEmpty &&
          intakesForMed.every((i) => i.status == IntakeStatus.taken);

      final pendingIntakes = intakesForMed
          .where((i) => i.status == IntakeStatus.pending)
          .toList()
        ..sort((a, b) => a.scheduledTime.compareTo(b.scheduledTime));

      final nextPending = pendingIntakes.isNotEmpty ? pendingIntakes.first : null;
      final isDueNow = nextPending != null &&
          nextPending.scheduledTime.difference(now).inMinutes.abs() <= 60;

      String nextTimeFormatted = '';
      if (nextPending != null) {
        final hour = nextPending.scheduledTime.hour;
        final minute = nextPending.scheduledTime.minute.toString().padLeft(2, '0');
        final period = hour >= 12 ? 'PM' : 'AM';
        final formattedHour = hour > 12 ? hour - 12 : (hour == 0 ? 12 : hour);
        nextTimeFormatted = '$formattedHour:$minute $period';
      }

      return {
        'id': m.medicationId,
        'name': m.name,
        'formula': m.formula ?? '',
        'dosage': '${m.dosage.toStringAsFixed(0)} ${m.unit.name}',
        'instructions': m.description ?? '',
        'colorHex': m.color,
        'mealRule': mealRule,
        'safetyNote': safetyText,
        'isDueNow': isDueNow,
        'nextTimeFormatted': nextTimeFormatted,
        'isTakenToday': isTakenToday,
      };
    }).toList();

    bool maskWidgetMedNames = false;
    try {
      final prefs = await NativePreferencesService.getInstance();
      maskWidgetMedNames =
          prefs.getBool(NativeSiriService.prefsKeyMaskWidgetMedNames) ?? false;
    } catch (_) {}

    await NativeSiriService.syncSnapshot(
      medications: activeMedsList,
      dueNextId: next?.schedule.medication.medicationId,
      dueNextName: next?.schedule.medication.name,
      dueNextDosage: next != null
          ? '${next.schedule.medication.dosage.toStringAsFixed(0)} ${next.schedule.medication.unit.name}'
          : null,
      dueNextTime: dueNextTime,
      dueNextSafety: dueNextSafety,
      dueNextColor: dueNextColor,
      dueNextShape: next?.schedule.medication.shape,
      remainingCount: remaining,
      takenCount: takenIntakesCount,
      totalCount: totalIntakesCount,
      adherenceRate: adherencePercentage,
      maskWidgetMedNames: maskWidgetMedNames,
      dependentName: _activeProfile.isDependent ? _activeProfile.displayName : null,
    );
  }

  /// Logs or skips a dose triggered by Siri voice command or background AppIntent
  Future<void> logVoiceDoseAction({
    required String medId,
    required String action, // 'take' or 'skip'
    DateTime? takenAt,
  }) async {
    final actualTime = takenAt ?? DateTime.now();
    final targetStatus = action == 'skip' ? IntakeStatus.skipped : IntakeStatus.taken;

    final pendingMatches = _selectedDateIntakes
        .where(
          (i) =>
              i.schedule.medication.medicationId == medId &&
              i.status == IntakeStatus.pending,
        )
        .toList();

    if (pendingMatches.isNotEmpty) {
      pendingMatches.sort((a, b) => a.scheduledTime.compareTo(b.scheduledTime));
      await markIntake(
        intake: pendingMatches.first,
        status: targetStatus,
        actualTime: actualTime,
      );
      await syncSiriSnapshot();
      return;
    }

    // Fallback: match any schedule for this medication
    final sched = _schedules.cast<MedicationSchedule?>().firstWhere(
      (s) => s?.medication.medicationId == medId,
      orElse: () => null,
    );

    if (sched != null) {
      final now = DateTime.now();
      final syntheticIntake = MedicationIntake(
        intakeId: '${sched.scheduleId}_${now.millisecondsSinceEpoch}',
        schedule: sched,
        scheduledTime: now,
        status: targetStatus,
        actualTime: actualTime,
      );
      await markIntake(
        intake: syntheticIntake,
        status: targetStatus,
        actualTime: actualTime,
      );
      await syncSiriSnapshot();
    }
  }

  /// Logs a dose triggered by Siri voice command (take)
  Future<void> logVoiceDose({
    required String medId,
    DateTime? takenAt,
  }) => logVoiceDoseAction(medId: medId, action: 'take', takenAt: takenAt);

  /// Drains offline voice actions (take/skip/completeTask) queued while the app was closed and syncs to Firestore.
  /// Enforces write-once idempotency so already-taken doses or already-completed tasks are skipped.
  Future<int> drainAndProcessSiriLogs({
    Future<void> Function(String taskTitle)? onTaskAdded,
    dynamic taskProvider,
  }) async {
    return await NativeSiriService.processDrainedActions(
      isDoseAlreadyTaken: (medId) {
        final matching = _selectedDateIntakes
            .where((i) => i.schedule.medication.medicationId == medId)
            .toList();
        if (matching.isEmpty) return false;
        final hasPending = matching.any((i) => i.status == IntakeStatus.pending);
        final hasTaken = matching.any((i) => i.status == IntakeStatus.taken);
        return !hasPending && hasTaken;
      },
      isTaskAlreadyCompleted: (taskId, taskTitle) {
        if (taskProvider == null) return false;
        try {
          final List<dynamic> list = taskProvider.displayTasks as List<dynamic>;
          for (final t in list) {
            final matchesId = taskId != null && taskId.isNotEmpty && t.docId == taskId;
            final matchesTitle = taskTitle != null &&
                taskTitle.trim().isNotEmpty &&
                (t.title as String).trim().toLowerCase() == taskTitle.trim().toLowerCase();
            if (matchesId || matchesTitle) {
              return t.isCompleted == true;
            }
          }
        } catch (_) {}
        return false;
      },
      onDoseAction: (medId, action, time) async {
        await logVoiceDoseAction(medId: medId, action: action, takenAt: time);
      },
      onTaskAdded: (title) async {
        if (onTaskAdded != null) {
          await onTaskAdded(title);
        } else if (taskProvider != null) {
          await taskProvider.addVoiceTask(title);
        }
      },
      onTaskCompleted: (taskId, taskTitle) async {
        if (taskProvider == null) return;
        try {
          final List<dynamic> list = taskProvider.displayTasks as List<dynamic>;
          for (final t in list) {
            final matchesId = taskId != null && taskId.isNotEmpty && t.docId == taskId;
            final matchesTitle = taskTitle != null &&
                taskTitle.trim().isNotEmpty &&
                (t.title as String).trim().toLowerCase() == taskTitle.trim().toLowerCase();
            if ((matchesId || matchesTitle) && t.docId != null) {
              taskProvider.updateTaskOptimistically(t.docId as String, true, DateTime.now());
              break;
            }
          }
        } catch (_) {}
      },
    );
  }

  // Adherence Stats for Selected Date (Memoized O(1))
  int get totalIntakesCount => _selectedDateIntakes.length;
  int get takenIntakesCount {
    _ensureIntakesCountsComputed();
    return _cachedTakenCount!;
  }

  int get skippedIntakesCount {
    _ensureIntakesCountsComputed();
    return _cachedSkippedCount!;
  }

  int get pendingIntakesCount {
    _ensureIntakesCountsComputed();
    return _cachedPendingCount!;
  }

  int get missedIntakesCount {
    _ensureIntakesCountsComputed();
    return _cachedMissedCount!;
  }

  double get adherencePercentage {
    if (totalIntakesCount == 0) return 0.0;
    return takenIntakesCount / totalIntakesCount;
  }

  /// Apple Health style time-of-day groups: Morning, Afternoon, Evening, Night (Memoized)
  Map<String, List<MedicationIntake>> get intakesByTimeOfDay {
    if (_cachedIntakesByTimeOfDay != null) {
      return _cachedIntakesByTimeOfDay!;
    }
    final Map<String, List<MedicationIntake>> groups = {
      'Morning': [],
      'Afternoon': [],
      'Evening': [],
      'Night': [],
    };

    for (final intake in _selectedDateIntakes) {
      final hour = intake.scheduledTime.hour;
      if (hour >= 5 && hour < 12) {
        groups['Morning']!.add(intake);
      } else if (hour >= 12 && hour < 17) {
        groups['Afternoon']!.add(intake);
      } else if (hour >= 17 && hour < 21) {
        groups['Evening']!.add(intake);
      } else {
        // Night: 9 PM - 4:59 AM (Bedtime)
        groups['Night']!.add(intake);
      }
    }

    // Sort each group chronologically
    for (final key in groups.keys) {
      groups[key]!.sort((a, b) => a.scheduledTime.compareTo(b.scheduledTime));
    }

    _cachedIntakesByTimeOfDay = groups;
    return groups;
  }

  void _checkInitialLoadingComplete() {
    // Mark initial loading complete as soon as the primary medications stream (or schedules stream) emits
    // so the startup CircularProgressIndicator never hangs waiting on secondary sub-streams.
    if (_hasReceivedMedicationsSnapshot || _hasReceivedSchedulesSnapshot) {
      if (_isInitialLoading) {
        _isInitialLoading = false;
        _isLoading = false;
        _initialLoadingTimeout?.cancel();
        _initialLoadingTimeout = null;
        notifyListeners();

        // Defer Siri snapshot syncing & offline drain by 800ms after initial hydration
        // so the dashboard renders and settles at 60fps first.
        _initialSiriSyncTimer?.cancel();
        _initialSiriSyncTimer = Timer(const Duration(milliseconds: 800), () {
          _hasCompletedFirstHydrationRender = true;
          drainAndProcessSiriLogs();
          syncSiriSnapshot();
        });
      }
    }
  }

  /// Document reference root for current active profile
  DocumentReference<Map<String, dynamic>> _getTargetRootDoc() {
    if (_activeProfile.isDependent && _activeProfile.profileId != null) {
      return _firestore
          .collection('users')
          .doc(_userId)
          .collection('dependents')
          .doc(_activeProfile.profileId!);
    } else if (_activeProfile.isMonitoredMember && _activeProfile.profileId != null) {
      return _firestore.collection('users').doc(_activeProfile.profileId!);
    } else {
      return _firestore.collection('users').doc(_userId);
    }
  }

  /// Switches active profile context and reloads medications
  Future<void> switchProfileContext(ActiveProfileContext profile) async {
    _activeProfile = profile;
    _initialLoadingTimeout?.cancel();
    _medicationsSubscription?.cancel();
    _schedulesSubscription?.cancel();
    for (var sub in _intakesSubscriptions.values) {
      sub.cancel();
    }
    _intakesSubscriptions.clear();
    _activeIntakeListenerDateKey = null;
    _rawRecordedIntakes.clear();
    _rawSchedulesDocs.clear();
    _medications = [];
    _schedules = [];
    _activeMedications = [];
    _activeSchedules = [];
    _cachedPersonalizationFingerprint = null;
    _cachedDrugInteractionFingerprint = null;
    _cachedDrugInteractions.clear();
    _selectedDateIntakes = [];
    _invalidateIntakesCache();
    _hasReceivedMedicationsSnapshot = false;
    _hasReceivedSchedulesSnapshot = false;
    _hasCompletedFirstHydrationRender = false;
    _isInitialLoading = true;
    _isLoading = true;
    notifyListeners();

    if (_userId != null) {
      await loadMedications(_userId!, forceReload: true);
    }
  }

  /// Initialize and load all medication data for a user
  Future<void> loadMedications(String userId, {bool forceReload = false}) async {
    if (!forceReload &&
        _userId == userId &&
        _medicationsSubscription != null &&
        _schedulesSubscription != null &&
        !_isInitialLoading) {
      return;
    }
    _userId = userId;
    _isLoading = true;
    _isInitialLoading = true;
    _errorMessage = null;
    _hasReceivedMedicationsSnapshot = false;
    _hasReceivedSchedulesSnapshot = false;
    _hasCompletedFirstHydrationRender = false;
    notifyListeners();

    _initialLoadingTimeout?.cancel();
    _initialLoadingTimeout = Timer(const Duration(milliseconds: 1200), () {
      if (_isInitialLoading) {
        debugPrint('MedicationProvider: Initial hydration safety timeout reached (1200ms fallback)');
        _isInitialLoading = false;
        _isLoading = false;
        _hasCompletedFirstHydrationRender = true;
        notifyListeners();
      }
    });

    try {
      _medicationsSubscription?.cancel();
      _schedulesSubscription?.cancel();
      _userProfileSubscription?.cancel();
      _symptomLogsSubscription?.cancel();
      _hasReceivedLiveIntakeSnapshot = false;
      _allowCachedSweepFallback = false;
      _intakeCacheFallbackTimer?.cancel();
      _intakeCacheFallbackTimer = Timer(const Duration(milliseconds: 1500), () {
        _allowCachedSweepFallback = true;
        if (!_hasBackfilled &&
            _hasReceivedMedicationsSnapshot &&
            _hasReceivedSchedulesSnapshot &&
            _activeSchedules.isNotEmpty) {
          _hasBackfilled = true;
          _backfillMissedIntakes();
        }
      });

      // 0. Sync wakingDayCutoffHour from user profile for cross-device parity (iPhone/iPad/Mac)
      _userProfileSubscription = _firestore
          .collection('users')
          .doc(userId)
          .snapshots()
          .listen((docSnap) {
            final data = docSnap.data();
            if (data != null && data['wakingDayCutoffHour'] is int) {
              final remoteCutoff = (data['wakingDayCutoffHour'] as int).clamp(0, 12);
              if (remoteCutoff != _wakingDayCutoffHour) {
                _wakingDayCutoffHour = remoteCutoff;
                PersonalizationService.setCircadianCutoffHour(remoteCutoff);
                _selectedDate = MedicationIntake.getLogicalDate(
                  DateTime.now(),
                  cutoffHour: _wakingDayCutoffHour,
                );
                _setupIntakeListeners(_selectedDate, forceResubscribe: true);
                _scheduleCircadianResetTimer();
              }
            }
          }, onError: (e) {
            debugPrint('MedicationProvider: User profile cutoff listener error: $e');
          });

      final targetRoot = _getTargetRootDoc();

      // 1. Fetch ONLY active medications via server-side filter to avoid deserializing years of stopped meds
      _medicationsSubscription = targetRoot
          .collection('medications')
          .where('isActive', isEqualTo: true)
          .snapshots()
          .listen((snapshot) {
            var loaded = snapshot.docs.map((doc) {
              return Medication.fromMap(doc.data(), doc.id);
            }).toList();

            // Filter for monitored members by allowed scope
            if (_activeProfile.isMonitoredMember &&
                _activeProfile.sharingScope != null &&
                !_activeProfile.sharingScope!.isAllMedications) {
              loaded = loaded
                  .where((m) => _activeProfile.sharingScope!
                      .isMedicationAllowed(m.medicationId))
                  .toList();
            }

            // Preserve any lazily loaded archived medications if already fetched
            if (_hasLoadedArchivedMedications) {
              final archived = _medications.where((m) => !m.isActive).toList();
              final activeIds = loaded.map((m) => m.medicationId).toSet();
              loaded.addAll(archived.where((a) => !activeIds.contains(a.medicationId)));
            }

            _medications = loaded;
            _hasReceivedMedicationsSnapshot = true;
            _rebuildSchedulesAndIntakes();
            _checkInitialLoadingComplete();
          }, onError: (error) {
            debugPrint('❌ Medication stream error: $error');
            _hasReceivedMedicationsSnapshot = true;
            _checkInitialLoadingComplete();
          });

      // 2. Fetch ONLY active schedules via server-side filter
      _schedulesSubscription = targetRoot
          .collection('schedules')
          .where('medication.isActive', isEqualTo: true)
          .snapshots()
          .listen((snapshot) {
            _rawSchedulesDocs = snapshot.docs;
            _hasReceivedSchedulesSnapshot = true;
            _rebuildSchedulesAndIntakes();
            _checkInitialLoadingComplete();
          }, onError: (error) {
            debugPrint('❌ Schedules stream error: $error');
            _hasReceivedSchedulesSnapshot = true;
            _checkInitialLoadingComplete();
          });

      // 3. Subscribe to symptom & vitals logs
      _symptomLogsSubscription = targetRoot
          .collection('symptom_logs')
          .orderBy('timestamp', descending: true)
          .limit(200)
          .snapshots()
          .listen((snapshot) {
            _symptomLogs = snapshot.docs
                .map((doc) => SymptomLog.fromMap(doc.data(), doc.id))
                .toList();
            notifyListeners();
          }, onError: (error) {
            debugPrint('⚠️ Symptom logs stream error: $error');
          });

      // 4. Start periodic timers for automatic intake lifecycle management
      _startPeriodicTimers();
    } catch (e) {
      debugPrint('❌ Error loading medications: $e');
      _errorMessage = 'Failed to load medications: $e';
      _isInitialLoading = false;
      _isLoading = false;
      _initialLoadingTimeout?.cancel();
      _initialLoadingTimeout = null;
      notifyListeners();
    }
  }

  void _rebuildSchedulesAndIntakes() {
    _schedules =
        _rawSchedulesDocs.map((doc) {
          final data = doc.data() as Map<String, dynamic>;
          final medId = data['medicationId'];
          Medication? matchedMed;
          try {
            matchedMed = _medications.firstWhere(
              (m) => m.medicationId == medId,
            );
          } catch (_) {
            matchedMed = null;
          }
          return MedicationSchedule.fromMap(data, doc.id, matchedMed);
        }).toList();

    _partitionActiveRegimens();
    _setupIntakeListeners(_selectedDate);
    _scheduleCoalescedNotifications();

    if (!_hasBackfilled &&
        _hasReceivedMedicationsSnapshot &&
        _hasReceivedSchedulesSnapshot &&
        _activeSchedules.isNotEmpty &&
        (_hasReceivedLiveIntakeSnapshot || _allowCachedSweepFallback)) {
      _hasBackfilled = true;
      _backfillMissedIntakes();
    }
  }

  /// Coalesces rapid back-to-back notification scheduling requests into a single pass.
  /// During initial hydration, defers bulk alarm rescheduling by 1000ms so the dashboard renders at 60fps first.
  void _scheduleCoalescedNotifications() {
    _notificationDebounceTimer?.cancel();
    final delayMs = _hasCompletedFirstHydrationRender ? 60 : 1000;
    _notificationDebounceTimer = Timer(Duration(milliseconds: delayMs), () {
      _scheduleMedicationNotifications();
    });
  }

  /// Coalesces post-write side effects (Siri snapshot + personalization insights) off the critical UI path.
  /// Defers initial startup computation by 1500ms after first frame render.
  void _scheduleCoalescedPostWriteSideEffects() {
    _postIntakeSideEffectsTimer?.cancel();
    final delayMs = _hasCompletedFirstHydrationRender ? 40 : 1500;
    _postIntakeSideEffectsTimer = Timer(Duration(milliseconds: delayMs), () {
      refreshPersonalizationInsights();
      syncSiriSnapshot();
    });
  }

  /// Backfills missed intakes over the past 3 days using in-memory `_rawRecordedIntakes`
  /// and a single atomic Firestore WriteBatch (eliminating N+1 `.get()` and `.set()` loops).
  Future<void> _backfillMissedIntakes() async {
    if (_userId == null || isCurrentProfileReadOnly) return;
    final now = DateTime.now();

    try {
      final batch = _firestore.batch();
      int batchCount = 0;
      final rootDoc = _getTargetRootDoc();

      for (int i = 1; i <= 3; i++) {
        final pastLogicalDate = MedicationIntake.getLogicalDate(
          now.subtract(Duration(days: i)),
          cutoffHour: _wakingDayCutoffHour,
        );

        for (final schedule in _activeSchedules) {
          final generated = schedule.generateIntakesForDate(pastLogicalDate);
          for (final intake in generated) {
            if (!intake.isOverdue(now)) continue;
            if (_pendingIntakeIds.contains(intake.intakeId)) continue;

            final existing = _rawRecordedIntakes[intake.intakeId];
            if (existing != null &&
                shouldSkipIntakeWrite(existing.status, IntakeStatus.missed)) {
              continue;
            }
            if (existing == null || existing.status == IntakeStatus.pending) {
              final missed = (existing ?? intake).copyWith(status: IntakeStatus.missed);
              _rawRecordedIntakes[missed.intakeId] = missed;
              final docRef = rootDoc
                  .collection('medications')
                  .doc(schedule.medication.medicationId)
                  .collection('intakes')
                  .doc(intake.intakeId);
              final missedMap = missed.toMap();
              missedMap['updatedAt'] = FieldValue.serverTimestamp();
              batch.set(docRef, missedMap, SetOptions(merge: true));
              batchCount++;
              debugFirestoreWriteCount++;
            }
          }
        }
      }

      if (batchCount > 0) {
        await batch.commit();
      }
    } catch (e) {
      debugPrint('Error batch-backfilling missed intakes: $e');
    }
  }

  /// Change selected date (Apple Health calendar strip)
  Future<void> selectDate(DateTime date) async {
    _selectedDate = DateTime(date.year, date.month, date.day);
    _setupIntakeListeners(_selectedDate, forceResubscribe: true);
  }

  /// Setup listeners for candidate intakes for logical date
  void _setupIntakeListeners(DateTime date, {bool forceResubscribe = false}) {
    if (_userId == null) return;

    final logicalDate = DateTime(date.year, date.month, date.day);
    final dateKey = '${_userId}_${_activeProfile.profileId ?? "self"}_${logicalDate.year}_${logicalDate.month}_${logicalDate.day}';

    // A logical day runs from wakingDayCutoffHour on the calendar date to the next calendar date.
    // This means scheduled times can range from logicalDate cutoff to logicalDate+1 cutoff.
    // Night/bedtime doses (e.g. 1 AM) are shifted to logicalDate+1 by generateIntakesForDate.
    final cutoff = _wakingDayCutoffHour;
    final startOfLogicalWindow = DateTime(
      logicalDate.year,
      logicalDate.month,
      logicalDate.day,
      cutoff,
      0,
    );
    final nextDay = logicalDate.add(const Duration(days: 1));
    final endOfLogicalWindow = DateTime(
      nextDay.year,
      nextDay.month,
      nextDay.day,
      cutoff,
      0,
    );
    final startOfHistoryWindow = startOfLogicalWindow.subtract(const Duration(days: 15));

    final currentActiveMedIds = _activeMedications.map((m) => m.medicationId).toSet();

    if (forceResubscribe || _activeIntakeListenerDateKey != dateKey) {
      for (var sub in _intakesSubscriptions.values) {
        sub.cancel();
      }
      _intakesSubscriptions.clear();
      _rawRecordedIntakes.clear();
      _activeIntakeListenerDateKey = dateKey;
    } else {
      final removedIds = _intakesSubscriptions.keys
          .where((id) => !currentActiveMedIds.contains(id))
          .toList();
      for (final id in removedIds) {
        _intakesSubscriptions.remove(id)?.cancel();
      }
    }

    for (final medication in _activeMedications) {
      if (_intakesSubscriptions.containsKey(medication.medicationId)) {
        continue;
      }
      _intakesSubscriptions[medication.medicationId] = _getTargetRootDoc()
          .collection('medications')
          .doc(medication.medicationId)
          .collection('intakes')
          .where('scheduledTime',
              isGreaterThanOrEqualTo: Timestamp.fromDate(startOfHistoryWindow))
          .where('scheduledTime',
              isLessThan: Timestamp.fromDate(endOfLogicalWindow))
          .limit(300)
          .snapshots()
          .listen((snapshot) {
            final isFromCache = snapshot.metadata.isFromCache;
            if (!isFromCache) {
              _hasReceivedLiveIntakeSnapshot = true;
              _intakeCacheFallbackTimer?.cancel();
            }

            // Rebuild full recorded intakes map from the snapshot docs (not just docChanges)
            // to avoid stale data after re-subscribe or on the initial snapshot.
            final Set<String> currentDocIds = {};
            for (final doc in snapshot.docs) {
              try {
                final data = doc.data();
                final scheduleId = data['scheduleId'];
                MedicationSchedule? sched;
                try {
                  sched = _activeSchedules.firstWhere(
                    (s) => s.scheduleId == scheduleId,
                  );
                } catch (_) {
                  sched = null;
                }
                if (sched == null || !sched.medication.isActive) {
                  continue; // Skip orphaned records not in active regimens
                }
                final intake = MedicationIntake.fromMap(data, doc.id, sched);
                
                // Local filtering: retain intakes within the active history window
                if (intake.scheduledTime.isBefore(startOfHistoryWindow) || 
                    !intake.scheduledTime.isBefore(endOfLogicalWindow)) {
                  continue;
                }

                currentDocIds.add(doc.id);

                // Never overwrite an in-flight local write or downgrade from a stale cache
                if (_pendingIntakeIds.contains(intake.intakeId)) {
                  continue;
                }
                final existing = _rawRecordedIntakes[intake.intakeId];
                if (isFromCache &&
                    existing != null &&
                    statusPrecedence(existing.status) > statusPrecedence(intake.status)) {
                  continue;
                }

                _rawRecordedIntakes[intake.intakeId] = intake;
              } catch (e) {
                debugPrint('Error parsing recorded intake ${doc.id}: $e');
              }
            }

            // Remove any intakes from this medication that are no longer in the snapshot
            // (unless an optimistic write for that slot is currently in flight)
            _rawRecordedIntakes.removeWhere(
              (key, intake) =>
                  intake.schedule.medication.medicationId ==
                      medication.medicationId &&
                  !currentDocIds.contains(key) &&
                  !_pendingIntakeIds.contains(key),
            );

            // Gate missed-dose auto-persistence until live server snapshot arrives (or fallback timeout)
            final canAutoMarkMissed =
                !isFromCache || _hasReceivedLiveIntakeSnapshot || _allowCachedSweepFallback;
            _computeFinalIntakes(logicalDate, autoMarkMissed: canAutoMarkMissed);

            if (!_hasBackfilled &&
                canAutoMarkMissed &&
                _hasReceivedMedicationsSnapshot &&
                _hasReceivedSchedulesSnapshot &&
                _activeSchedules.isNotEmpty) {
              _hasBackfilled = true;
              _backfillMissedIntakes();
            }
          });
    }

    // Generate intakes from schedules immediately (Firestore data will merge in via listener)
    _computeFinalIntakes(logicalDate, autoMarkMissed: false);
  }

  void _computeFinalIntakes(
    DateTime logicalDate, {
    bool autoMarkMissed = false,
  }) {
    // 1. Generate scheduled intakes for this logical date
    final List<MedicationIntake> generatedIntakes = [];
    for (final schedule in _activeSchedules) {
      generatedIntakes.addAll(schedule.generateIntakesForDate(logicalDate));
    }

    // 2. Merge: If a recorded intake exists in Firestore, use its status & actual time
    final List<MedicationIntake> resolvedIntakes = [];
    final List<MedicationIntake> newlyMissedToPersist = [];
    final now = DateTime.now();

    for (final candidate in generatedIntakes) {
      if (_rawRecordedIntakes.containsKey(candidate.intakeId)) {
        final recorded = _rawRecordedIntakes[candidate.intakeId]!;
        if (recorded.status == IntakeStatus.pending &&
            recorded.isOverdue(now) &&
            !_pendingIntakeIds.contains(recorded.intakeId)) {
          final missed = recorded.copyWith(status: IntakeStatus.missed);
          resolvedIntakes.add(missed);
          if (autoMarkMissed) {
            _rawRecordedIntakes[missed.intakeId] = missed;
            newlyMissedToPersist.add(missed);
          }
        } else {
          resolvedIntakes.add(recorded);
        }
      } else if (_pendingIntakeIds.contains(candidate.intakeId)) {
        // In-flight write: do not emit missed/pending overwrite
        resolvedIntakes.add(candidate);
      } else {
        if (candidate.isOverdue(now)) {
          final missed = candidate.copyWith(status: IntakeStatus.missed);
          resolvedIntakes.add(missed);
          if (autoMarkMissed) {
            _rawRecordedIntakes[missed.intakeId] = missed;
            newlyMissedToPersist.add(missed);
          }
        } else {
          resolvedIntakes.add(candidate);
        }
      }
    }

    if (newlyMissedToPersist.isNotEmpty) {
      _autoMarkMissedInFirestore(newlyMissedToPersist);
    }

    // Also include any extra as-needed or ad-hoc recorded intakes for this logical date
    final resolvedIds = resolvedIntakes.map((i) => i.intakeId).toSet();
    for (final recorded in _rawRecordedIntakes.values) {
      if (!_activeMedicationIds.contains(recorded.schedule.medication.medicationId)) {
        continue;
      }
      if (recorded.isForLogicalDate(logicalDate, cutoffHour: _wakingDayCutoffHour) &&
          !resolvedIds.contains(recorded.intakeId)) {
        resolvedIntakes.add(recorded);
        resolvedIds.add(recorded.intakeId);
      }
    }

    resolvedIntakes.sort((a, b) => a.scheduledTime.compareTo(b.scheduledTime));
    _selectedDateIntakes = resolvedIntakes;
    _selectedDateIntakesById
      ..clear()
      ..addEntries(resolvedIntakes.map((i) => MapEntry(i.intakeId, i)));
    _invalidateIntakesCache();
    notifyListeners();
    _scheduleCoalescedPostWriteSideEffects();
  }

  /// Transactionally verifies on the server that each overdue intake slot does not already
  /// exist as taken, skipped, or missed before writing `missed` with server timestamp.
  /// Caps/chunks server-verified transactions to at most 10 per sweep to prevent transaction storms.
  Future<void> _autoMarkMissedInFirestore(List<MedicationIntake> missedIntakes) async {
    if (_userId == null || isCurrentProfileReadOnly || missedIntakes.isEmpty) return;
    final rootDoc = _getTargetRootDoc();

    const int maxTransactionsPerSweep = 10;
    final Set<String> seenSlotIds = {};
    int transactionCount = 0;

    for (final intake in missedIntakes) {
      if (transactionCount >= maxTransactionsPerSweep) break;
      if (!seenSlotIds.add(intake.intakeId)) continue;
      if (_pendingIntakeIds.contains(intake.intakeId)) continue;

      final existingLocal = _rawRecordedIntakes[intake.intakeId];
      if (existingLocal != null &&
          (existingLocal.status == IntakeStatus.taken ||
              existingLocal.status == IntakeStatus.skipped)) {
        continue;
      }

      transactionCount++;
      _pendingIntakeIds.add(intake.intakeId);
      try {
        final docRef = rootDoc
            .collection('medications')
            .doc(intake.schedule.medication.medicationId)
            .collection('intakes')
            .doc(intake.intakeId);

        await _firestore.runTransaction((transaction) async {
          final snap = await transaction.get(docRef);
          if (snap.exists) {
            final serverStatus = snap.data()?['status'] as String?;
            if (serverStatus == IntakeStatus.taken.name ||
                serverStatus == IntakeStatus.skipped.name ||
                serverStatus == IntakeStatus.missed.name) {
              return; // Server already has same or higher-priority status
            }
          }
          final missedMap = intake.toMap();
          missedMap['updatedAt'] = FieldValue.serverTimestamp();
          transaction.set(docRef, missedMap, SetOptions(merge: true));
          debugFirestoreWriteCount++;
        });
      } catch (e) {
        debugPrint('Error transactionally marking missed intake ${intake.intakeId}: $e');
      } finally {
        _pendingIntakeIds.remove(intake.intakeId);
      }
    }
  }

  /// Automatically sync recorded intake to Google Fit (Android only) without requiring manual sync
  Future<void> _autoSyncIntakeToHealth(MedicationIntake intake) async {
    // Only historical taken doses can be logged to Google Fit (Android only)
    if (intake.status != IntakeStatus.taken) return;

    try {
      final syncManager = SyncManager();
      final config = await syncManager.loadConfig();
      if (!config.healthSyncEnabled) return;

      final isPermitted = await syncManager.healthService.isHealthPermissionGranted();
      if (isPermitted) {
        debugPrint('🩺 Auto-syncing taken dose ${intake.intakeId} to Health Platform...');
        final result = await syncManager.syncHealthPlatform([intake]);
        debugPrint('✅ Health auto-sync completed: ${result.message}');
      }
    } catch (e) {
      debugPrint('⚠️ Health platform auto-sync background note: $e');
    }
  }

  /// Mark an intake (taken, skipped, pending, etc.) and persist to Firestore.
  /// Enforces write-once / monotonic status precedence guard:
  /// taken (3) > skipped (2) > missed (1) > pending (0).
  Future<void> markIntake({
    required MedicationIntake intake,
    required IntakeStatus status,
    DateTime? actualTime,
    String? notes,
    bool allowDowngrade = false,
  }) async {
    if (isCurrentProfileReadOnly) {
      debugPrint('⚠️ Cannot mark intake in read-only caregiver view');
      return;
    }

    // 1. In-flight write-once guard
    if (_pendingIntakeIds.contains(intake.intakeId)) {
      return;
    }

    // 2. Check existing in-memory slot status in O(1) via Map lookups
    final MedicationIntake? existing =
        _rawRecordedIntakes[intake.intakeId] ?? _selectedDateIntakesById[intake.intakeId];

    if (existing != null &&
        shouldSkipIntakeWrite(
          existing.status,
          status,
          allowDowngrade: allowDowngrade,
        )) {
      return; // Idempotent no-op: 0 Firestore writes, 0 side effects
    }

    MedicationIntake updated;
    if (status == IntakeStatus.taken) {
      updated = intake.markTaken(
        actualTime: actualTime ?? DateTime.now(),
        notes: notes,
      );
    } else if (status == IntakeStatus.skipped) {
      updated = intake.markSkipped(notes: notes);
    } else if (status == IntakeStatus.missed) {
      updated = intake.markMissed(notes: notes);
    } else {
      updated = intake.copyWith(
        status: IntakeStatus.pending,
        actualTime: null,
        notes: notes,
      );
    }

    // Update local state immediately for instant responsive UI (<16ms)
    final previousRecorded = _rawRecordedIntakes[intake.intakeId];
    _rawRecordedIntakes[updated.intakeId] = updated;
    _selectedDateIntakesById[updated.intakeId] = updated;
    final index = _selectedDateIntakes.indexWhere(
      (i) => i.intakeId == intake.intakeId,
    );
    if (index >= 0) {
      _selectedDateIntakes[index] = updated;
    } else {
      _selectedDateIntakes.add(updated);
    }
    _invalidateIntakesCache();
    debugSideEffectCount++;
    notifyListeners();
    _scheduleCoalescedPostWriteSideEffects();

    if (_userId == null) return;

    // Persist to Firestore & cancel alarms unawaited in background so UI never stalls
    _pendingIntakeIds.add(intake.intakeId);
    debugFirestoreWriteCount++;
    unawaited(() async {
      try {
        final docRef = _getTargetRootDoc()
            .collection('medications')
            .doc(intake.schedule.medication.medicationId)
            .collection('intakes')
            .doc(intake.intakeId);

        final dataToWrite = updated.toMap();
        dataToWrite['updatedAt'] = FieldValue.serverTimestamp();
        await docRef.set(dataToWrite, SetOptions(merge: true));

        if (status == IntakeStatus.taken || status == IntakeStatus.skipped) {
          final alarmId = _getNotificationId(intake.intakeId);
          await NativeAlarmHelper.cancelHybridAlarm(alarmId);
        }

        _autoSyncIntakeToHealth(updated);
      } catch (e) {
        debugPrint('ERROR saving intake to Firestore: $e');
        if (previousRecorded != null) {
          _rawRecordedIntakes[intake.intakeId] = previousRecorded;
        } else {
          _rawRecordedIntakes.remove(intake.intakeId);
        }
        final idx = _selectedDateIntakes.indexWhere(
          (i) => i.intakeId == intake.intakeId,
        );
        if (idx >= 0) {
          _selectedDateIntakes[idx] = previousRecorded ?? intake;
        }
        _invalidateIntakesCache();
        notifyListeners();
      } finally {
        _pendingIntakeIds.remove(intake.intakeId);
      }
    }());
  }

  /// Resolves the live [Medication] record for an intake so cards always reflect
  /// the latest intrinsic attributes (name, shape, colors, formula, class),
  /// falling back to the intake's snapshot only if the medication was deleted.
  Medication resolveMedicationForIntake(MedicationIntake intake) {
    final id = intake.schedule.medication.medicationId;
    for (final med in _medications) {
      if (med.medicationId == id) return med;
    }
    return intake.schedule.medication;
  }

  /// Returns true if [medicationId] already has logged (`taken`, `skipped`,
  /// `missed`) or elapsed (`scheduledTime < now`) intakes in today's waking day.
  bool hasPreviousTodayIntakesForMedication(
    String medicationId, {
    DateTime? now,
  }) {
    final referenceNow = now ?? DateTime.now();
    final logicalToday = MedicationIntake.getLogicalDate(
      referenceNow,
      cutoffHour: _wakingDayCutoffHour,
    );
    final Map<String, MedicationIntake> todayCandidates = {};
    for (final intake in _rawRecordedIntakes.values) {
      if (intake.schedule.medication.medicationId == medicationId &&
          intake.isForLogicalDate(
            logicalToday,
            cutoffHour: _wakingDayCutoffHour,
          )) {
        todayCandidates[intake.intakeId] = intake;
      }
    }
    for (final intake in _selectedDateIntakes) {
      if (intake.schedule.medication.medicationId == medicationId &&
          intake.isForLogicalDate(
            logicalToday,
            cutoffHour: _wakingDayCutoffHour,
          )) {
        todayCandidates.putIfAbsent(intake.intakeId, () => intake);
      }
    }
    for (final intake in todayCandidates.values) {
      if (intake.status == IntakeStatus.taken ||
          intake.status == IntakeStatus.skipped ||
          intake.status == IntakeStatus.missed) {
        return true;
      }
      if (intake.status == IntakeStatus.pending &&
          intake.scheduledTime.isBefore(referenceNow)) {
        return true;
      }
    }
    return false;
  }

  MedicationIntake _applyIntrinsicMedicationToIntake(
    MedicationIntake intake,
    Medication updatedMed,
    MedicationSchedule updatedSchedule,
  ) {
    final preservedMed = intake.schedule.medication.copyWith(
      name: updatedMed.name,
      formula: updatedMed.formula,
      medicationClass: updatedMed.medicationClass,
      shape: updatedMed.shape,
      color: updatedMed.color,
      secondaryColor: updatedMed.secondaryColor,
      description: updatedMed.description,
      icon: updatedMed.icon,
      pharmacyName: updatedMed.pharmacyName,
      rxNumber: updatedMed.rxNumber,
      pharmacyPhone: updatedMed.pharmacyPhone,
      prescriptionExpiryDate: updatedMed.prescriptionExpiryDate,
    );
    final preservedSched = intake.schedule.copyWith(
      medication: preservedMed,
      instructions: updatedSchedule.instructions,
    );
    return intake.copyWith(schedule: preservedSched);
  }

  Future<void> _commitChunkedBatchOps(
    List<void Function(WriteBatch batch)> ops,
  ) async {
    const int maxBatchSize = 450;
    for (int i = 0; i < ops.length; i += maxBatchSize) {
      final chunk = ops.sublist(
        i,
        i + maxBatchSize > ops.length ? ops.length : i + maxBatchSize,
      );
      final batch = _firestore.batch();
      for (final op in chunk) {
        op(batch);
      }
      await batch.commit();
    }
  }

  /// Add or update a medication and its schedule optimistically and commit atomically via WriteBatch.
  ///
  /// When editing an existing medication:
  /// - Intrinsic medicine changes (name, shape, color, formula, class, instructions)
  ///   propagate globally across all historical and today's intakes.
  /// - Timing & dosage changes immediately update today's upcoming & future doses,
  ///   and optionally update today's previous doses when [updatePreviousTodayDoses] is true.
  Future<void> saveMedication({
    required Medication medication,
    required MedicationSchedule schedule,
    bool updatePreviousTodayDoses = false,
    DateTime? referenceNow,
  }) async {
    if (isCurrentProfileReadOnly) {
      debugPrint('⚠️ Cannot save medication in read-only caregiver view');
      return;
    }

    final prevMedications = List<Medication>.from(_medications);
    final prevSchedules = List<MedicationSchedule>.from(_schedules);
    final prevRawRecorded = Map<String, MedicationIntake>.from(
      _rawRecordedIntakes,
    );

    Medication? oldMed;
    for (final m in _medications) {
      if (m.medicationId == medication.medicationId) {
        oldMed = m;
        break;
      }
    }
    MedicationSchedule? oldSchedule;
    for (final s in _schedules) {
      if (s.scheduleId == schedule.scheduleId) {
        oldSchedule = s;
        break;
      }
    }

    final MedicationEditDiff? editDiff = (oldMed != null && oldSchedule != null)
        ? MedicationEditDiff.compare(
            oldMedication: oldMed,
            newMedication: medication,
            oldSchedule: oldSchedule,
            newSchedule: schedule,
          )
        : null;

    // 1. Optimistically update local collections in <1ms so UI cards reflect changes immediately
    final medIdx = _medications.indexWhere(
      (m) => m.medicationId == medication.medicationId,
    );
    if (medIdx >= 0) {
      _medications[medIdx] = medication;
    } else {
      _medications.insert(0, medication);
    }

    final schedIdx = _schedules.indexWhere(
      (s) => s.scheduleId == schedule.scheduleId,
    );
    if (schedIdx >= 0) {
      _schedules[schedIdx] = schedule;
    } else {
      _schedules.insert(0, schedule);
    }

    _partitionActiveRegimens();

    final List<String> stalePendingIdsToDelete = [];
    final List<MedicationIntake> previousIntakesToUpdate = [];

    if (editDiff != null) {
      // A) Intrinsic Medicine Changes -> Global propagation across all in-memory intakes
      if (editDiff.hasIntrinsicMedicineChanges) {
        for (final entry in _rawRecordedIntakes.entries.toList()) {
          if (entry.value.schedule.medication.medicationId ==
              medication.medicationId) {
            _rawRecordedIntakes[entry.key] = _applyIntrinsicMedicationToIntake(
              entry.value,
              medication,
              schedule,
            );
          }
        }
        for (int i = 0; i < _selectedDateIntakes.length; i++) {
          final intake = _selectedDateIntakes[i];
          if (intake.schedule.medication.medicationId ==
              medication.medicationId) {
            final updated = _applyIntrinsicMedicationToIntake(
              intake,
              medication,
              schedule,
            );
            _selectedDateIntakes[i] = updated;
            _selectedDateIntakesById[updated.intakeId] = updated;
          }
        }
      }

      // B) Timing & Dosage Changes -> Forward-first reconciliation + optional previous-dose update
      if (editDiff.hasTimingOrDosageChanges) {
        final now = referenceNow ?? DateTime.now();
        final logicalToday = MedicationIntake.getLogicalDate(
          now,
          cutoffHour: _wakingDayCutoffHour,
        );
        final newTodayIntakes = schedule.generateIntakesForDate(logicalToday);
        final newTodayById = {
          for (final i in newTodayIntakes) i.intakeId: i,
        };
        final activeStep = schedule.getActiveTaperingStep(logicalToday);
        final effectiveNewDose = activeStep?.dosageAmount ?? medication.dosage;

        for (final entry in _rawRecordedIntakes.entries.toList()) {
          final existing = entry.value;
          if (existing.schedule.medication.medicationId !=
              medication.medicationId) {
            continue;
          }
          if (!existing.isForLogicalDate(
            logicalToday,
            cutoffHour: _wakingDayCutoffHour,
          )) {
            continue;
          }

          if (existing.status == IntakeStatus.pending) {
            if (newTodayById.containsKey(existing.intakeId)) {
              _rawRecordedIntakes[existing.intakeId] = existing.copyWith(
                schedule: newTodayById[existing.intakeId]!.schedule,
              );
            } else if (!existing.scheduledTime.isBefore(now) ||
                updatePreviousTodayDoses ||
                !existing.isOverdue(now)) {
              _rawRecordedIntakes.remove(existing.intakeId);
              stalePendingIdsToDelete.add(existing.intakeId);
            }
          } else if (updatePreviousTodayDoses) {
            DateTime updatedScheduledTime = existing.scheduledTime;
            if (editDiff.hasTimeChange &&
                oldSchedule!.timesPerDay.length == schedule.timesPerDay.length &&
                schedule.timesPerDay.isNotEmpty) {
              final oldIdx = oldSchedule.timesPerDay.indexWhere(
                (t) =>
                    t.hour == existing.scheduledTime.hour &&
                    t.minute == existing.scheduledTime.minute,
              );
              if (oldIdx >= 0) {
                final newTime = schedule.timesPerDay[oldIdx];
                updatedScheduledTime = DateTime(
                  existing.scheduledTime.year,
                  existing.scheduledTime.month,
                  existing.scheduledTime.day,
                  newTime.hour,
                  newTime.minute,
                );
              }
            }
            final updatedMedForPrev = existing.schedule.medication.copyWith(
              name: medication.name,
              formula: medication.formula,
              medicationClass: medication.medicationClass,
              shape: medication.shape,
              color: medication.color,
              secondaryColor: medication.secondaryColor,
              description: medication.description,
              icon: medication.icon,
              dosage: effectiveNewDose,
              unit: medication.unit,
              pharmacyName: medication.pharmacyName,
              rxNumber: medication.rxNumber,
              pharmacyPhone: medication.pharmacyPhone,
              prescriptionExpiryDate: medication.prescriptionExpiryDate,
            );
            final updatedSchedForPrev = schedule.copyWith(
              medication: updatedMedForPrev,
            );
            final updatedIntake = existing.copyWith(
              schedule: updatedSchedForPrev,
              scheduledTime: updatedScheduledTime,
              dosageTaken: existing.status == IntakeStatus.taken
                  ? effectiveNewDose
                  : existing.dosageTaken,
            );
            _rawRecordedIntakes[updatedIntake.intakeId] = updatedIntake;
            previousIntakesToUpdate.add(updatedIntake);
          }
        }
      }
    }

    // Recompute today's intakes synchronously in memory & notify listeners immediately
    _computeFinalIntakes(_selectedDate, autoMarkMissed: false);
    _scheduleCoalescedRetrigger();

    if (_userId == null) return;

    // 2. Commit medication + schedule + propagated intake updates in chunked WriteBatches
    unawaited(() async {
      try {
        final userDoc = _getTargetRootDoc();
        final List<void Function(WriteBatch)> ops = [];

        final medRef = userDoc
            .collection('medications')
            .doc(medication.medicationId);
        ops.add((b) => b.set(medRef, medication.toMap(), SetOptions(merge: true)));

        final schedRef = userDoc.collection('schedules').doc(schedule.scheduleId);
        final scheduleMap = schedule.toMap();
        if (schedule.endDate == null) {
          scheduleMap['endDate'] = FieldValue.delete();
        }
        ops.add((b) => b.set(schedRef, scheduleMap, SetOptions(merge: true)));

        final intakesCol = medRef.collection('intakes');

        if (editDiff != null && editDiff.hasIntrinsicMedicineChanges) {
          QuerySnapshot<Map<String, dynamic>>? intakesSnap;
          try {
            intakesSnap = await intakesCol.get();
          } catch (_) {
            try {
              intakesSnap = await intakesCol.get(
                const GetOptions(source: Source.cache),
              );
            } catch (_) {}
          }
          if (intakesSnap != null) {
            for (final doc in intakesSnap.docs) {
              if (stalePendingIdsToDelete.contains(doc.id)) continue;
              final data = doc.data();
              final Map<String, dynamic> updatePayload = {
                'medicationName': medication.name,
                'formula': medication.formula,
                'drugClass': medication.medicationClass,
                'shape': medication.shape,
                'colorHex': medication.color,
                'secondaryColorHex': medication.secondaryColor,
                'updatedAt': Timestamp.now(),
              };
              if (data['schedule'] is Map) {
                final existingSchedMap = Map<String, dynamic>.from(
                  data['schedule'] as Map,
                );
                existingSchedMap['instructions'] = schedule.instructions;
                if (existingSchedMap['medication'] is Map) {
                  final existingMedMap = Map<String, dynamic>.from(
                    existingSchedMap['medication'] as Map,
                  );
                  existingMedMap['name'] = medication.name;
                  existingMedMap['formula'] = medication.formula;
                  existingMedMap['medicationClass'] =
                      medication.medicationClass;
                  existingMedMap['shape'] = medication.shape;
                  existingMedMap['color'] = medication.color;
                  existingMedMap['secondaryColor'] = medication.secondaryColor;
                  existingMedMap['description'] = medication.description;
                  existingMedMap['icon'] = medication.icon;
                  existingMedMap['pharmacyName'] = medication.pharmacyName;
                  existingMedMap['rxNumber'] = medication.rxNumber;
                  existingMedMap['pharmacyPhone'] = medication.pharmacyPhone;
                  existingSchedMap['medication'] = existingMedMap;
                }
                updatePayload['schedule'] = existingSchedMap;
              }
              ops.add(
                (b) => b.set(doc.reference, updatePayload, SetOptions(merge: true)),
              );
            }
          }
        }

        for (final staleId in stalePendingIdsToDelete) {
          ops.add((b) => b.delete(intakesCol.doc(staleId)));
        }
        for (final prevIntake in previousIntakesToUpdate) {
          ops.add(
            (b) => b.set(
              intakesCol.doc(prevIntake.intakeId),
              prevIntake.toMap(),
              SetOptions(merge: true),
            ),
          );
        }

        await _commitChunkedBatchOps(ops);
      } catch (e) {
        debugPrint('❌ Error saving medication batch: $e');
        _errorMessage = 'Failed to save medication: $e';
        _medications = prevMedications;
        _schedules = prevSchedules;
        _rawRecordedIntakes
          ..clear()
          ..addAll(prevRawRecorded);
        _partitionActiveRegimens();
        _computeFinalIntakes(_selectedDate, autoMarkMissed: false);
      }
    }());
  }

  /// Delete a medication, its schedules, intakes, and scheduled alarms optimistically with batch commit
  Future<void> deleteMedication(String medicationId) async {
    if (isCurrentProfileReadOnly) {
      debugPrint('⚠️ Cannot delete medication in read-only caregiver view');
      return;
    }

    final prevMedications = List<Medication>.from(_medications);
    final prevSchedules = List<MedicationSchedule>.from(_schedules);
    final schedulesToDelete = _schedules
        .where((s) => s.medication.medicationId == medicationId)
        .toList();

    // 1. Optimistically update local state immediately
    _intakesSubscriptions.remove(medicationId)?.cancel();
    _medications.removeWhere((m) => m.medicationId == medicationId);
    _schedules.removeWhere((s) => s.medication.medicationId == medicationId);
    _rawRecordedIntakes.removeWhere(
      (_, i) => i.schedule.medication.medicationId == medicationId,
    );
    _selectedDateIntakes.removeWhere(
      (i) => i.schedule.medication.medicationId == medicationId,
    );
    _partitionActiveRegimens();
    _invalidateIntakesCache();
    notifyListeners();
    _scheduleCoalescedRetrigger();

    if (_userId == null) return;

    // 2. Cancel alarms and commit all Firestore deletes in a single WriteBatch in the background
    unawaited(() async {
      try {
        await NativeAlarmHelper.cancelAlarmsForMedication(medicationId);

        final userDoc = _getTargetRootDoc();
        final intakesCol = userDoc
            .collection('medications')
            .doc(medicationId)
            .collection('intakes');

        QuerySnapshot<Map<String, dynamic>> intakesSnapshot;
        try {
          intakesSnapshot = await intakesCol.get(const GetOptions(source: Source.cache));
        } catch (_) {
          intakesSnapshot = await intakesCol.get();
        }

        final batch = _firestore.batch();
        for (final doc in intakesSnapshot.docs) {
          batch.delete(doc.reference);
        }
        batch.delete(userDoc.collection('medications').doc(medicationId));
        for (final s in schedulesToDelete) {
          batch.delete(userDoc.collection('schedules').doc(s.scheduleId));
        }
        await batch.commit();
      } catch (e) {
        debugPrint('❌ Error deleting medication batch: $e');
        _errorMessage = 'Failed to delete medication: $e';
        _medications = prevMedications;
        _schedules = prevSchedules;
        _partitionActiveRegimens();
        _computeFinalIntakes(_selectedDate, autoMarkMissed: false);
      }
    }());
  }

  /// Toggle medication active status optimistically and re-trigger card/intake generation
  Future<void> toggleMedicationActive(String medicationId, bool isActive) async {
    if (isCurrentProfileReadOnly) {
      debugPrint('⚠️ Cannot toggle medication active status in read-only caregiver view');
      return;
    }
    final medIdx = _medications.indexWhere((m) => m.medicationId == medicationId);
    if (medIdx < 0) return;

    final updated = _medications[medIdx].copyWith(isActive: isActive);
    _medications[medIdx] = updated;

    for (int i = 0; i < _schedules.length; i++) {
      if (_schedules[i].medication.medicationId == medicationId) {
        _schedules[i] = _schedules[i].copyWith(medication: updated);
      }
    }

    _partitionActiveRegimens();
    _computeFinalIntakes(_selectedDate, autoMarkMissed: false);
    _scheduleCoalescedRetrigger();

    if (_userId == null) return;

    unawaited(() async {
      try {
        await _getTargetRootDoc()
            .collection('medications')
            .doc(medicationId)
            .set({'isActive': isActive}, SetOptions(merge: true));
      } catch (e) {
        debugPrint('Error toggling medication active: $e');
      }
    }());
  }

  /// Coalesces rapid calls to `retriggerGenerateMedicine()` into a single execution pass.
  void _scheduleCoalescedRetrigger() {
    _retriggerDebounceTimer?.cancel();
    _retriggerDebounceTimer = Timer(const Duration(milliseconds: 50), () {
      retriggerGenerateMedicine();
    });
  }

  /// Retriggers the medicine generation engine to compute cards,
  /// regenerate intakes for today and tomorrow, update upcoming doses,
  /// reschedule notification alarms, and notify all UI listeners.
  Future<void> retriggerGenerateMedicine() async {
    _retriggerDebounceTimer?.cancel();
    _setupIntakeListeners(_selectedDate);
    final canAutoMarkMissed =
        _userId == null || _hasReceivedLiveIntakeSnapshot || _allowCachedSweepFallback;
    _computeFinalIntakes(_selectedDate, autoMarkMissed: canAutoMarkMissed);
    _scheduleCoalescedNotifications();
    notifyListeners();
  }

  /// Called on AppLifecycleState.resumed to refresh intakes only after live server data
  /// (or 1500ms offline fallback) has settled.
  void onAppResumed() {
    if (_userId == null) return;
    if (_hasReceivedLiveIntakeSnapshot || _allowCachedSweepFallback) {
      retriggerGenerateMedicine();
    } else {
      _intakeCacheFallbackTimer?.cancel();
      _intakeCacheFallbackTimer = Timer(const Duration(milliseconds: 1500), () {
        _allowCachedSweepFallback = true;
        retriggerGenerateMedicine();
      });
    }
  }

  /// Schedule notifications for all upcoming pending intakes today & tomorrow.
  /// Uses deterministic signature diffing to skip redundant native platform IPC calls.
  bool _smartwatchCompactAlerts = false;
  bool get smartwatchCompactAlerts => _smartwatchCompactAlerts;

  Future<void> setSmartwatchCompactAlerts(bool enabled) async {
    _smartwatchCompactAlerts = enabled;
    final prefs = await NativePreferencesService.getInstance();
    await prefs.setBool(NativeAlarmHelper.prefsKeySmartwatchCompactAlerts, enabled);
    await NativeAlarmHelper.clearAlarmSignature();
    _scheduleMedicationNotifications(force: true);
    notifyListeners();
  }

  void _scheduleMedicationNotifications({bool force = false}) {
    unawaited(_scheduleMedicationNotificationsAsync(force: force));
  }

  Future<void> _scheduleMedicationNotificationsAsync({bool force = false}) async {
    try {
      final prefs = await NativePreferencesService.getInstance();
      _smartwatchCompactAlerts =
          prefs.getBool(NativeAlarmHelper.prefsKeySmartwatchCompactAlerts) ??
              _smartwatchCompactAlerts;
    } catch (_) {}

    final now = DateTime.now();
    final logicalToday = MedicationIntake.getLogicalDate(now);
    final logicalTomorrow = logicalToday.add(const Duration(days: 1));
    final List<ScheduledAlarmRequest> alarmRequests = [];

    for (final schedule in _activeSchedules) {
      final med = schedule.medication;
      if (!med.isActive) continue;

      final todayIntakes = schedule.generateIntakesForDate(logicalToday);
      final tomorrowIntakes = schedule.generateIntakesForDate(logicalTomorrow);

      final allUpcoming = [...todayIntakes, ...tomorrowIntakes];

      for (final intake in allUpcoming) {
        // Calculate reminder time (apply reminderMinutesBefore if configured)
        final reminderTime = intake.scheduledTime.subtract(
          Duration(minutes: schedule.reminderMinutesBefore),
        );

        if (reminderTime.isAfter(now)) {
          final alarmId = _getNotificationId(intake.intakeId);
          final title = NativeAlarmHelper.formatMedicationNotificationTitle(
            medicationName: med.name,
            dosage: med.dosage,
            unit: med.unit.name,
            compact: _smartwatchCompactAlerts,
          );
          final body =
              'Take ${med.dosage} ${med.unit.name}${schedule.instructions != null && schedule.instructions!.isNotEmpty ? ' (${schedule.instructions})' : ''}';

          alarmRequests.add(ScheduledAlarmRequest(
            id: alarmId,
            title: title,
            body: body,
            dateTime: reminderTime,
            payload: {
              'type': 'medication',
              'intakeId': intake.intakeId,
              'medicationId': med.medicationId,
              'medicationName': med.name,
            },
          ));
        }
      }
    }

    try {
      await NativeAlarmHelper.scheduleAlarmsBatchIfChanged(
        alarms: alarmRequests,
        force: force,
      );
    } catch (e) {
      debugPrint('Error scheduling batch alarms for intakes: $e');
    }
  }

  /// Deterministic integer ID for notifications
  int _getNotificationId(String key) {
    return (key.hashCode.abs() % 100000000);
  }

  // ---------------------------------------------------------------------------
  // Periodic timers for automatic intake lifecycle management
  // ---------------------------------------------------------------------------

  /// Start periodic refresh (10 min) and circadian reset (4 AM) timers.
  /// These ensure pending→missed transitions happen automatically and
  /// new-day intakes are generated without user interaction.
  void _startPeriodicTimers() {
    _stopPeriodicTimers();

    // Re-compute intakes every 10 minutes so overdue pending intakes
    // transition to "missed" even if the user doesn't interact with the app.
    _periodicRefreshTimer = Timer.periodic(const Duration(minutes: 10), (_) {
      debugPrint('MedicationProvider: Periodic refresh — recomputing intakes');
      final logicalDate = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day);
      _computeFinalIntakes(logicalDate);
    });

    // Schedule a one-shot timer for the next 4:00 AM circadian boundary.
    _scheduleCircadianResetTimer();
  }

  // ─────────────────────────────────────────────────────────────────────────────
  // USAGE-BASED PERSONALIZATION & ADAPTIVE INTELLIGENCE
  // ─────────────────────────────────────────────────────────────────────────────

  /// Re-evaluates personalization suggestions, notification modes, and up-next rankings.
  /// Reuses in-memory cached streams and tasks with zero extra Firestore reads.
  /// Memoized behind an input fingerprint so it recomputes only when underlying data changes.
  Future<void> refreshPersonalizationInsights([List<Task>? tasks, bool force = false]) async {
    if (tasks != null) {
      _cachedTasksForPersonalization = tasks;
    }

    // Yield to the event loop before running PersonalizationService analysis
    // so CircularProgressIndicator and dashboard frames never drop during initial calculation.
    await Future<void>.delayed(Duration.zero);

    try {
      _isPersonalizationEnabled = await PersonalizationService.isPersonalizationEnabled();
    } catch (_) {
      _isPersonalizationEnabled = true;
    }

    if (!_isPersonalizationEnabled) {
      _activeReminderShiftSuggestion = null;
      _activeCircadianCutoffSuggestion = null;
      _rankedUpNextItems = [];
      notifyListeners();
      return;
    }

    final currentFp = _computeSafetyAndPersonalizationFingerprint();
    if (!force && _cachedPersonalizationFingerprint == currentFp && tasks == null) {
      return;
    }
    _cachedPersonalizationFingerprint = currentFp;

    final history = _rawRecordedIntakes.values.toList();
    Set<String> dismissedMedIds = const {};
    Set<int> dismissedCutoffs = const {};
    int currentCutoff = MedicationIntake.defaultCircadianCutoffHour;

    try {
      dismissedMedIds = await PersonalizationService.getActiveDismissedReminderShifts();
      dismissedCutoffs = await PersonalizationService.getActiveDismissedCircadianCutoffs();
      currentCutoff = await PersonalizationService.getCircadianCutoffHour();
    } catch (e) {
      debugPrint('MedicationProvider: Error reading personalization preferences: $e');
    }

    // Execute 14-day rolling offset analysis, circadian cutoff detection,
    // notification profiling, and smart Up Next ranking in a background Dart isolate.
    final payload = PersonalizationPayload(
      history: history,
      activeMedications: List.unmodifiable(_activeMedications),
      activeSchedules: List.unmodifiable(_activeSchedules),
      pendingMedications: _selectedDateIntakes.where((i) => i.status == IntakeStatus.pending).toList(),
      pendingTasks: _cachedTasksForPersonalization.where((t) => !t.isCompleted).toList(),
      taskHistory: _cachedTasksForPersonalization,
      dismissedMedicationIds: dismissedMedIds,
      dismissedCutoffHours: dismissedCutoffs,
      currentCutoffHour: currentCutoff,
    );

    final result = await PersonalizationService.computePersonalizationInIsolate(payload);

    _activeReminderShiftSuggestion = result.activeReminderShiftSuggestion;
    _activeCircadianCutoffSuggestion = result.activeCircadianCutoffSuggestion;
    _notificationProfileConfig = result.notificationProfileConfig;
    _rankedUpNextItems = result.rankedUpNextItems;

    notifyListeners();
  }

  /// One-tap storage & sync cache optimization.
  /// 1. Clears persisted notification signatures and forces compact re-index.
  /// 2. Purges stale in-memory fingerprints and caches.
  /// 3. Optionally deletes orphaned intake logs older than 30 days belonging to deleted/inactive medications.
  Future<StorageOptimizationResult> optimizeStorageAndCache({
    bool purgeOrphanedLogs = true,
  }) async {
    int purgedCount = 0;

    // 1. Clear persisted notification diff signature to force fresh native alarm sync
    await NativeAlarmHelper.clearAlarmSignature();

    // 2. Invalidate in-memory caches and fingerprints
    _cachedPersonalizationFingerprint = null;
    _cachedDrugInteractionFingerprint = null;
    _cachedDrugInteractions.clear();
    MedicationAnalyticsService.clearCache();
    _invalidateIntakesCache();

    // 3. Purge orphaned intake records from Firestore if requested
    if (purgeOrphanedLogs && _userId != null && !isCurrentProfileReadOnly) {
      try {
        final now = DateTime.now();
        final cutoffDate = now.subtract(const Duration(days: 30));
        final rootDoc = _getTargetRootDoc();
        final allMedIds = _medications.map((m) => m.medicationId).toSet();

        final orphanedIntakes = _rawRecordedIntakes.values.where((intake) {
          final medId = intake.schedule.medication.medicationId;
          final isOrphaned = !allMedIds.contains(medId);
          final isOld = intake.scheduledTime.isBefore(cutoffDate);
          return isOrphaned || (isOld && !intake.schedule.medication.isActive);
        }).toList();

        if (orphanedIntakes.isNotEmpty) {
          final batch = _firestore.batch();
          for (final intake in orphanedIntakes) {
            final docRef = rootDoc
                .collection('medications')
                .doc(intake.schedule.medication.medicationId)
                .collection('intakes')
                .doc(intake.intakeId);
            batch.delete(docRef);
            _rawRecordedIntakes.remove(intake.intakeId);
            purgedCount++;
          }
          await batch.commit();
        }
      } catch (e) {
        debugPrint('Error purging orphaned intake logs during optimization: $e');
      }
    }

    // 4. Force clean re-generation and notifications pass
    await retriggerGenerateMedicine();
    await refreshPersonalizationInsights(null, true);
    _scheduleMedicationNotifications(force: true);
    await syncSiriSnapshot();

    notifyListeners();

    return StorageOptimizationResult(
      purgedRecordsCount: purgedCount,
      success: true,
      message: 'Storage optimized. $purgedCount orphaned records purged, index compacted.',
    );
  }

  /// One-tap Apply: updates the schedule's reminder time in Firestore and local collections.
  Future<void> applyReminderShift(ReminderShiftSuggestion suggestion) async {
    try {
      final sched = _schedules.firstWhere(
        (s) => s.scheduleId == suggestion.scheduleId || s.medication.medicationId == suggestion.medicationId,
      );
      final med = _medications.firstWhere(
        (m) => m.medicationId == suggestion.medicationId,
      );

      final updatedTimes = List<TimeOfDay>.from(sched.timesPerDay);
      final idx = updatedTimes.indexWhere(
        (t) => t.hour == suggestion.currentTime.hour && t.minute == suggestion.currentTime.minute,
      );
      if (idx >= 0) {
        updatedTimes[idx] = suggestion.suggestedTime;
      } else if (updatedTimes.isNotEmpty) {
        updatedTimes[0] = suggestion.suggestedTime;
      } else {
        updatedTimes.add(suggestion.suggestedTime);
      }

      final updatedSchedule = sched.copyWith(timesPerDay: updatedTimes);
      await saveMedication(medication: med, schedule: updatedSchedule);

      AnalyticsService.logPersonalizationApplied(
        type: 'reminder_shift',
        parameters: {
          'medicationId': suggestion.medicationId,
          'oldTime': '${suggestion.currentTime.hour}:${suggestion.currentTime.minute}',
          'newTime': '${suggestion.suggestedTime.hour}:${suggestion.suggestedTime.minute}',
          'offsetMinutes': suggestion.averageOffsetMinutes,
        },
      );

      _activeReminderShiftSuggestion = null;
      await refreshPersonalizationInsights();
    } catch (e) {
      debugPrint('MedicationProvider applyReminderShift error: $e');
      rethrow;
    }
  }

  /// One-tap Dismiss: snoozes this reminder shift suggestion for 14 days.
  Future<void> dismissReminderShift(ReminderShiftSuggestion suggestion) async {
    try {
      await PersonalizationService.dismissReminderShift(suggestion.medicationId);
      AnalyticsService.logPersonalizationDismissed(
        type: 'reminder_shift',
        parameters: {
          'medicationId': suggestion.medicationId,
        },
      );
    } catch (e) {
      debugPrint('MedicationProvider dismissReminderShift error: $e');
    }
    _activeReminderShiftSuggestion = null;
    notifyListeners();
  }

  /// One-tap Apply: updates the circadian day cutoff hour and syncs to Firestore profile.
  Future<void> applyCircadianCutoff(CircadianCutoffSuggestion suggestion) async {
    try {
      await setWakingDayCutoffHour(suggestion.suggestedCutoffHour);
      AnalyticsService.logPersonalizationApplied(
        type: 'circadian_cutoff',
        parameters: {
          'oldCutoff': suggestion.currentCutoffHour,
          'newCutoff': suggestion.suggestedCutoffHour,
          'lateNightCount': suggestion.lateNightCount,
        },
      );
      _activeCircadianCutoffSuggestion = null;
      await retriggerGenerateMedicine();
      await refreshPersonalizationInsights();
    } catch (e) {
      debugPrint('MedicationProvider applyCircadianCutoff error: $e');
      rethrow;
    }
  }

  /// Updates wakingDayCutoffHour in local preferences and syncs to users/{uid} in Firestore
  /// for cross-device parity (iPhone, iPad, Mac).
  Future<void> setWakingDayCutoffHour(int cutoffHour) async {
    final normalized = cutoffHour.clamp(0, 12);
    _wakingDayCutoffHour = normalized;
    await PersonalizationService.setCircadianCutoffHour(normalized);
    if (_userId != null) {
      try {
        await _firestore.collection('users').doc(_userId).set({
          'wakingDayCutoffHour': normalized,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      } catch (e) {
        debugPrint('MedicationProvider: Error syncing wakingDayCutoffHour to Firestore: $e');
      }
    }
    _selectedDate = MedicationIntake.getLogicalDate(
      DateTime.now(),
      cutoffHour: _wakingDayCutoffHour,
    );
    _scheduleCircadianResetTimer();
  }

  /// One-tap Dismiss: snoozes this circadian cutoff suggestion for 14 days.
  Future<void> dismissCircadianCutoff(CircadianCutoffSuggestion suggestion) async {
    try {
      await PersonalizationService.dismissCircadianCutoff(suggestion.suggestedCutoffHour);
      AnalyticsService.logPersonalizationDismissed(
        type: 'circadian_cutoff',
        parameters: {
          'cutoffHour': suggestion.suggestedCutoffHour,
        },
      );
    } catch (e) {
      debugPrint('MedicationProvider dismissCircadianCutoff error: $e');
    }
    _activeCircadianCutoffSuggestion = null;
    notifyListeners();
  }

  /// Toggles smart personalization globally.
  Future<void> setPersonalizationEnabled(bool enabled) async {
    _isPersonalizationEnabled = enabled;
    try {
      await PersonalizationService.setPersonalizationEnabled(enabled);
    } catch (e) {
      debugPrint('MedicationProvider setPersonalizationEnabled error: $e');
    }
    await refreshPersonalizationInsights();
  }

  /// Schedule a timer that fires at the next 4:00 AM to regenerate intakes
  /// for the new logical day and re-schedule itself for the following 4:00 AM.
  void _scheduleCircadianResetTimer() {
    _circadianResetTimer?.cancel();

    final now = DateTime.now();
    final cutoff = _wakingDayCutoffHour;
    DateTime nextReset = DateTime(now.year, now.month, now.day, cutoff, 0);
    if (!nextReset.isAfter(now)) {
      nextReset = nextReset.add(const Duration(days: 1));
    }
    final durationUntilReset = nextReset.difference(now);

    debugPrint(
      'MedicationProvider: Next circadian reset ($cutoff:00) in $durationUntilReset',
    );

    _circadianResetTimer = Timer(durationUntilReset, () {
      debugPrint(
        'MedicationProvider: $cutoff:00 circadian reset — regenerating intakes',
      );

      // Move selected date to the new logical today
      _selectedDate = MedicationIntake.getLogicalDate(
        DateTime.now(),
        cutoffHour: _wakingDayCutoffHour,
      );
      _setupIntakeListeners(_selectedDate);
      _scheduleMedicationNotifications();

      // Re-schedule for next 4 AM
      _scheduleCircadianResetTimer();
    });
  }

  void _stopPeriodicTimers() {
    _periodicRefreshTimer?.cancel();
    _periodicRefreshTimer = null;
    _circadianResetTimer?.cancel();
    _circadianResetTimer = null;
    _retriggerDebounceTimer?.cancel();
    _retriggerDebounceTimer = null;
    _notificationDebounceTimer?.cancel();
    _notificationDebounceTimer = null;
    _postIntakeSideEffectsTimer?.cancel();
    _postIntakeSideEffectsTimer = null;
    _initialSiriSyncTimer?.cancel();
    _initialSiriSyncTimer = null;
    _intakeCacheFallbackTimer?.cancel();
    _intakeCacheFallbackTimer = null;
  }

  /// Reset all medication data and listeners (e.g. on user sign-out)
  void reset() {
    _initialLoadingTimeout?.cancel();
    _initialLoadingTimeout = null;
    _medicationsSubscription?.cancel();
    _schedulesSubscription?.cancel();
    _userProfileSubscription?.cancel();
    _userProfileSubscription = null;
    for (var sub in _intakesSubscriptions.values) {
      sub.cancel();
    }
    _intakesSubscriptions.clear();
    _activeIntakeListenerDateKey = null;
    _rawRecordedIntakes.clear();
    _selectedDateIntakesById.clear();
    _rawSchedulesDocs.clear();
    _pendingIntakeIds.clear();
    _medications = [];
    _schedules = [];
    _activeMedications = [];
    _activeSchedules = [];
    _activeMedicationIds.clear();
    _hasLoadedArchivedMedications = false;
    _cachedPersonalizationFingerprint = null;
    _cachedDrugInteractionFingerprint = null;
    _cachedDrugInteractions.clear();
    _selectedDateIntakes = [];
    _invalidateIntakesCache();
    _hasReceivedMedicationsSnapshot = false;
    _hasReceivedSchedulesSnapshot = false;
    _hasReceivedLiveIntakeSnapshot = false;
    _allowCachedSweepFallback = false;
    _isLoading = false;
    _isInitialLoading = true;
    _userId = null;
    _activeProfile = const ActiveProfileContext.self();
    _stopPeriodicTimers();
    notifyListeners();
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // FEATURE 3: POST-DOSE SYMPTOM, SIDE-EFFECT & VITALS JOURNAL
  // ═══════════════════════════════════════════════════════════════════════════

  List<SymptomLog> symptomLogsForMedication(String medicationId) {
    return _symptomLogs
        .where((s) => s.medicationId == medicationId)
        .toList();
  }

  Future<SymptomLog> logSymptom({
    String? medicationId,
    List<String> symptomTags = const [],
    int? systolicBp,
    int? diastolicBp,
    double? bloodGlucose,
    double? weight,
    String? notes,
    DateTime? timestamp,
  }) async {
    final ts = timestamp ?? DateTime.now();
    final log = SymptomLog(
      medicationId: medicationId,
      logicalDate: MedicationIntake.getLogicalDate(ts),
      timestamp: ts,
      symptomTags: symptomTags,
      systolicBp: systolicBp,
      diastolicBp: diastolicBp,
      bloodGlucose: bloodGlucose,
      weight: weight,
      notes: notes,
    );

    _symptomLogs = [log, ..._symptomLogs];
    notifyListeners();

    if (_userId != null) {
      try {
        await _getTargetRootDoc()
            .collection('symptom_logs')
            .doc(log.id)
            .set(log.toMap());
      } catch (e) {
        debugPrint('⚠️ Offline/queued symptom log write: $e');
      }
    }
    return log;
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // FEATURE 4: SMART PRN COOLDOWN & 24-HOUR CUMULATIVE MOLECULE CEILING
  // ═══════════════════════════════════════════════════════════════════════════

  PrnSafetyStatus evaluatePrnSafety(
    MedicationSchedule schedule, {
    double? nextDoseAmount,
    DateTime? now,
  }) {
    final refNow = now ?? DateTime.now();
    final doseAmount = nextDoseAmount ?? schedule.medication.dosage;
    final recordedList = _rawRecordedIntakes.values.toList();

    Duration? cooldownRemaining;
    final minHours = schedule.minHoursBetweenDoses;
    if (minHours != null && minHours > 0) {
      DateTime? lastTakenAt;
      for (final intake in recordedList) {
        if (intake.status != IntakeStatus.taken) continue;
        if (intake.schedule.medication.medicationId !=
            schedule.medication.medicationId) {
          continue;
        }
        final t = intake.actualTime ?? intake.scheduledTime;
        if (t.isAfter(refNow)) continue;
        if (lastTakenAt == null || t.isAfter(lastTakenAt)) {
          lastTakenAt = t;
        }
      }
      if (lastTakenAt != null) {
        final safeAt = lastTakenAt.add(
          Duration(minutes: (minHours * 60).round()),
        );
        if (safeAt.isAfter(refNow)) {
          cooldownRemaining = safeAt.difference(refNow);
        }
      }
    }

    final cumulative24h = DrugInteractionService.calculateCumulativeMolecule24h(
      candidate: schedule.medication,
      intakes: recordedList,
      referenceTime: refNow,
    );

    return PrnSafetyStatus(
      cooldownRemaining: cooldownRemaining,
      cumulative24h: cumulative24h,
      maxDailyDoseAmount: schedule.maxDailyDoseAmount,
      nextDoseAmount: doseAmount,
    );
  }

  Future<void> logPrnDose(
    MedicationSchedule schedule, {
    double? dosage,
    DateTime? actualTime,
    String? notes,
  }) async {
    final takenAt = actualTime ?? DateTime.now();
    final intake = MedicationIntake(
      intakeId:
          'prn_${schedule.scheduleId}_${takenAt.millisecondsSinceEpoch}',
      schedule: schedule,
      scheduledTime: takenAt,
      actualTime: takenAt,
      status: IntakeStatus.taken,
      dosageTaken: dosage ?? schedule.medication.dosage,
      notes: notes,
    );
    await markIntake(
      intake: intake,
      status: IntakeStatus.taken,
      actualTime: takenAt,
      notes: notes,
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // FEATURE 5: PREDICTIVE PHARMACY REFILL FORECASTER
  // ═══════════════════════════════════════════════════════════════════════════

  double dailyBurnRate(Medication medication, {DateTime? now}) {
    final refNow = now ?? DateTime.now();
    final medSchedules = _activeSchedules
        .where((s) => s.medication.medicationId == medication.medicationId)
        .toList();

    double scheduledDaily = 0.0;
    for (final s in medSchedules) {
      if (s.frequency == MedicationFrequency.asNeeded) continue;
      final dosesPerScheduledDay = s.timesPerDay.length * medication.dosage;
      switch (s.frequency) {
        case MedicationFrequency.daily:
          scheduledDaily += dosesPerScheduledDay;
          break;
        case MedicationFrequency.weekly:
          final daysCount = s.daysOfWeek.isEmpty ? 1 : s.daysOfWeek.length;
          scheduledDaily += (dosesPerScheduledDay * daysCount) / 7.0;
          break;
        case MedicationFrequency.monthly:
          scheduledDaily += dosesPerScheduledDay / 30.0;
          break;
        case MedicationFrequency.custom:
          scheduledDaily += dosesPerScheduledDay / 7.0;
          break;
        case MedicationFrequency.asNeeded:
          break;
      }
    }

    // Trailing 14-day PRN usage rate
    final windowStart = refNow.subtract(const Duration(days: 14));
    double prnConsumed14d = 0.0;
    for (final intake in _rawRecordedIntakes.values) {
      if (intake.status != IntakeStatus.taken) continue;
      if (intake.schedule.medication.medicationId != medication.medicationId) {
        continue;
      }
      if (intake.schedule.frequency != MedicationFrequency.asNeeded) continue;
      final t = intake.actualTime ?? intake.scheduledTime;
      if (!t.isBefore(windowStart) && !t.isAfter(refNow)) {
        prnConsumed14d += intake.dosageTaken ?? medication.dosage;
      }
    }

    return scheduledDaily + (prnConsumed14d / 14.0);
  }

  RefillForecast forecastRefill(Medication medication, {DateTime? now}) {
    final refNow = now ?? DateTime.now();
    final burn = dailyBurnRate(medication, now: refNow);

    double? daysRemaining;
    DateTime? runOutDate;

    if (medication.currentSupply != null && burn > 0) {
      daysRemaining = medication.currentSupply! / burn;
      runOutDate = refNow.add(
        Duration(hours: (daysRemaining * 24).round()),
      );
    } else if (medication.prescriptionExpiryDate != null) {
      final diffDays =
          medication.prescriptionExpiryDate!.difference(refNow).inHours / 24.0;
      daysRemaining = diffDays < 0 ? 0.0 : diffDays;
      runOutDate = medication.prescriptionExpiryDate;
    }

    return RefillForecast(
      medication: medication,
      dailyBurnRate: burn,
      daysOfSupplyRemaining: daysRemaining,
      estimatedRunOutDate: runOutDate,
    );
  }

  double? daysOfSupplyRemaining(Medication medication, {DateTime? now}) =>
      forecastRefill(medication, now: now).daysOfSupplyRemaining;

  DateTime? estimatedRunOutDate(Medication medication, {DateTime? now}) =>
      forecastRefill(medication, now: now).estimatedRunOutDate;

  List<RefillForecast> lowStockMedications({
    int thresholdDays = 5,
    DateTime? now,
  }) {
    final List<RefillForecast> alerts = [];
    for (final med in _activeMedications) {
      final forecast = forecastRefill(med, now: now);
      if (forecast.daysOfSupplyRemaining != null &&
          forecast.daysOfSupplyRemaining! <= thresholdDays) {
        alerts.add(forecast);
      }
    }
    alerts.sort((a, b) =>
        (a.daysOfSupplyRemaining ?? 999).compareTo(b.daysOfSupplyRemaining ?? 999));
    return alerts;
  }

  @override
  void dispose() {
    _initialLoadingTimeout?.cancel();
    _medicationsSubscription?.cancel();
    _schedulesSubscription?.cancel();
    _userProfileSubscription?.cancel();
    _symptomLogsSubscription?.cancel();
    for (var sub in _intakesSubscriptions.values) {
      sub.cancel();
    }
    _stopPeriodicTimers();
    super.dispose();
  }
}
