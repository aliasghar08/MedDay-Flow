import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:medday_flow/utils/alarm_helper.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';
import 'package:medday_flow/models/care_circle_model.dart';
import 'package:medday_flow/services/sync/sync_manager.dart';
import 'package:medday_flow/services/personalization_service.dart';
import 'package:medday_flow/services/analytics_service.dart';
import 'package:medday_flow/models/drug_interaction_model.dart';
import 'package:medday_flow/services/drug_interaction_service.dart';
import 'package:medday_flow/services/native_siri_service.dart';
import 'package:medday_flow/utils/catalog.dart';
import 'package:flutter/material.dart';

class MedicationProvider extends ChangeNotifier {
  final FirebaseFirestore? _customFirestore;
  FirebaseFirestore get _firestore => _customFirestore ?? FirebaseFirestore.instance;

  MedicationProvider({FirebaseFirestore? firestore}) : _customFirestore = firestore;

  List<Medication> _medications = [];
  List<MedicationSchedule> _schedules = [];
  List<MedicationIntake> _selectedDateIntakes = [];
  DateTime _selectedDate = MedicationIntake.getLogicalDate(DateTime.now());
  bool _isLoading = false;
  bool _isInitialLoading = true;
  bool _hasReceivedMedicationsSnapshot = false;
  bool _hasReceivedSchedulesSnapshot = false;
  Timer? _initialLoadingTimeout;
  String? _errorMessage;
  String? _userId;

  StreamSubscription<QuerySnapshot>? _medicationsSubscription;
  StreamSubscription<QuerySnapshot>? _schedulesSubscription;
  final Map<String, StreamSubscription<QuerySnapshot>> _intakesSubscriptions =
      {};

  /// Periodic timer to re-compute intakes (catches pending → missed transitions)
  Timer? _periodicRefreshTimer;

  /// Timer that fires at the next 4:00 AM circadian boundary to regenerate intakes
  Timer? _circadianResetTimer;

  List<QueryDocumentSnapshot> _rawSchedulesDocs = [];
  final Map<String, MedicationIntake> _rawRecordedIntakes = {};
  bool _hasBackfilled = false;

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

  // Getters
  List<Medication> get medications => List.unmodifiable(_medications);
  List<MedicationSchedule> get schedules => List.unmodifiable(_schedules);
  List<MedicationIntake> get selectedDateIntakes =>
      List.unmodifiable(_selectedDateIntakes);
  List<MedicationIntake> get todayIntakes => selectedDateIntakes;
  DateTime get selectedDate => _selectedDate;
  bool get isLoading => _isLoading;
  bool get isInitialLoading => _isInitialLoading;
  String? get errorMessage => _errorMessage;
  int get activeMedicationCount => _medications.where((m) => m.isActive).length;

  @visibleForTesting
  void setTestData({
    List<Medication>? medications,
    List<MedicationSchedule>? schedules,
    List<MedicationIntake>? intakes,
  }) {
    if (medications != null) _medications = List.from(medications);
    if (schedules != null) _schedules = List.from(schedules);
    if (intakes != null) _selectedDateIntakes = List.from(intakes);
    notifyListeners();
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

  /// Current circadian logical date (runs 4 AM to 3:59 AM next day)
  DateTime get currentLogicalDate =>
      MedicationIntake.getLogicalDate(DateTime.now());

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
      final alerts = DrugInteractionService.evaluate(
        candidate: next.schedule.medication,
        activeMedications: _medications,
      );
      if (alerts.isNotEmpty) {
        dueNextSafety = alerts.first.description;
      }
      dueNextColor = next.schedule.medication.color;
    }

    final now = DateTime.now();
    final activeMedsList = _medications.where((m) => m.isActive).map((m) {
      final alerts = DrugInteractionService.evaluate(
        candidate: m,
        activeMedications: _medications,
      );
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
      remainingCount: remaining,
      takenCount: takenIntakesCount,
      totalCount: totalIntakesCount,
      adherenceRate: adherencePercentage,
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

  /// Drains offline voice actions (take/skip) queued while the app was closed and syncs to Firestore
  Future<int> drainAndProcessSiriLogs({
    Future<void> Function(String taskTitle)? onTaskAdded,
    dynamic taskProvider,
  }) async {
    return await NativeSiriService.processDrainedActions(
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
    );
  }

  // Adherence Stats for Selected Date
  int get totalIntakesCount => _selectedDateIntakes.length;
  int get takenIntakesCount =>
      _selectedDateIntakes.where((i) => i.status == IntakeStatus.taken).length;
  int get skippedIntakesCount =>
      _selectedDateIntakes
          .where((i) => i.status == IntakeStatus.skipped)
          .length;
  int get pendingIntakesCount =>
      _selectedDateIntakes
          .where((i) => i.status == IntakeStatus.pending)
          .length;
  int get missedIntakesCount =>
      _selectedDateIntakes.where((i) => i.status == IntakeStatus.missed).length;

  double get adherencePercentage {
    if (totalIntakesCount == 0) return 0.0;
    return takenIntakesCount / totalIntakesCount;
  }

  /// Apple Health style time-of-day groups: Morning, Afternoon, Evening, Night
  Map<String, List<MedicationIntake>> get intakesByTimeOfDay {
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

    return groups;
  }

  void _checkInitialLoadingComplete() {
    if (_hasReceivedMedicationsSnapshot && _hasReceivedSchedulesSnapshot) {
      if (_isInitialLoading) {
        _isInitialLoading = false;
        _isLoading = false;
        _initialLoadingTimeout?.cancel();
        _initialLoadingTimeout = null;
        notifyListeners();
        drainAndProcessSiriLogs();
        syncSiriSnapshot();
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
    _rawRecordedIntakes.clear();
    _rawSchedulesDocs.clear();
    _medications = [];
    _schedules = [];
    _selectedDateIntakes = [];
    _hasReceivedMedicationsSnapshot = false;
    _hasReceivedSchedulesSnapshot = false;
    _isInitialLoading = true;
    _isLoading = true;
    notifyListeners();

    if (_userId != null) {
      await loadMedications(_userId!);
    }
  }

  /// Initialize and load all medication data for a user
  Future<void> loadMedications(String userId) async {
    _userId = userId;
    _isLoading = true;
    _isInitialLoading = true;
    _errorMessage = null;
    _hasReceivedMedicationsSnapshot = false;
    _hasReceivedSchedulesSnapshot = false;
    notifyListeners();

    _initialLoadingTimeout?.cancel();
    _initialLoadingTimeout = Timer(const Duration(seconds: 3), () {
      if (_isInitialLoading) {
        debugPrint('MedicationProvider: Initial hydration safety timeout reached (3s fallback)');
        _isInitialLoading = false;
        _isLoading = false;
        notifyListeners();
      }
    });

    try {
      _medicationsSubscription?.cancel();
      _schedulesSubscription?.cancel();

      final targetRoot = _getTargetRootDoc();

      // 1. Fetch medications via stream
      _medicationsSubscription = targetRoot
          .collection('medications')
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

            _medications = loaded;
            _hasReceivedMedicationsSnapshot = true;
            _rebuildSchedulesAndIntakes();
            _checkInitialLoadingComplete();
          }, onError: (error) {
            debugPrint('❌ Medication stream error: $error');
            _hasReceivedMedicationsSnapshot = true;
            _checkInitialLoadingComplete();
          });

      // 2. Fetch schedules via stream
      _schedulesSubscription = targetRoot
          .collection('schedules')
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

      // 3. Start periodic timers for automatic intake lifecycle management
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

    _setupIntakeListeners(_selectedDate);
    _scheduleMedicationNotifications();

    if (!_hasBackfilled && _schedules.isNotEmpty) {
      _hasBackfilled = true;
      _backfillMissedIntakes();
    }
  }

  Future<void> _backfillMissedIntakes() async {
    if (_userId == null || isCurrentProfileReadOnly) return;
    final now = DateTime.now();

    // Backfill up to 3 days in the past to catch any missed days the user didn't open the app
    for (int i = 1; i <= 3; i++) {
      final pastLogicalDate = MedicationIntake.getLogicalDate(
        now.subtract(Duration(days: i)),
      );

      for (final schedule in _schedules) {
        final generated = schedule.generateIntakesForDate(pastLogicalDate);
        for (final intake in generated) {
          if (intake.isOverdue(now)) {
            final docRef = _getTargetRootDoc()
                .collection('medications')
                .doc(schedule.medication.medicationId)
                .collection('intakes')
                .doc(intake.intakeId);

            // Using get() to ensure we don't overwrite if it was already marked
            final doc = await docRef.get();
            if (!doc.exists) {
              final missed = intake.copyWith(status: IntakeStatus.missed);
              await docRef.set(missed.toMap(), SetOptions(merge: true));
            } else {
              final data = doc.data();
              if (data != null && data['status'] == 'pending') {
                final missed = intake.copyWith(status: IntakeStatus.missed);
                await docRef.set(missed.toMap(), SetOptions(merge: true));
              }
            }
          }
        }
      }
    }
  }

  /// Change selected date (Apple Health calendar strip)
  Future<void> selectDate(DateTime date) async {
    _selectedDate = DateTime(date.year, date.month, date.day);
    _setupIntakeListeners(_selectedDate);
  }

  /// Setup listeners for candidate intakes for logical date
  void _setupIntakeListeners(DateTime date) {
    if (_userId == null) return;

    final logicalDate = DateTime(date.year, date.month, date.day);

    // A logical day runs from 4:00 AM on the calendar date to 3:59 AM the next calendar date.
    // This means scheduled times can range from logicalDate 04:00 to logicalDate+1 03:59.
    // Night/bedtime doses (e.g. 1 AM) are shifted to logicalDate+1 by generateIntakesForDate.
    const cutoff = MedicationIntake.defaultCircadianCutoffHour;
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

    for (var sub in _intakesSubscriptions.values) {
      sub.cancel();
    }
    _intakesSubscriptions.clear();
    _rawRecordedIntakes.clear();

    for (final medication in _medications) {
      _intakesSubscriptions[medication.medicationId] = _getTargetRootDoc()
          .collection('medications')
          .doc(medication.medicationId)
          .collection('intakes')
          .where('scheduledTime',
              isGreaterThanOrEqualTo: Timestamp.fromDate(startOfHistoryWindow))
          .where('scheduledTime',
              isLessThan: Timestamp.fromDate(endOfLogicalWindow))
          .snapshots()
          .listen((snapshot) {
            // Rebuild full recorded intakes map from the snapshot docs (not just docChanges)
            // to avoid stale data after re-subscribe or on the initial snapshot.
            final Set<String> currentDocIds = {};
            for (final doc in snapshot.docs) {
              try {
                final data = doc.data();
                final scheduleId = data['scheduleId'];
                MedicationSchedule? sched;
                try {
                  sched = _schedules.firstWhere(
                    (s) => s.scheduleId == scheduleId,
                  );
                } catch (_) {
                  sched = null;
                }
                final intake = MedicationIntake.fromMap(data, doc.id, sched);
                
                // Local filtering: retain intakes within the active history window
                if (intake.scheduledTime.isBefore(startOfHistoryWindow) || 
                    !intake.scheduledTime.isBefore(endOfLogicalWindow)) {
                  continue;
                }

                currentDocIds.add(doc.id);
                _rawRecordedIntakes[intake.intakeId] = intake;
              } catch (e) {
                debugPrint('Error parsing recorded intake ${doc.id}: $e');
              }
            }

            // Remove any intakes from this medication that are no longer in the snapshot
            _rawRecordedIntakes.removeWhere(
              (key, intake) =>
                  intake.schedule.medication.medicationId ==
                      medication.medicationId &&
                  !currentDocIds.contains(key),
            );

            // Always auto-mark missed since _rawRecordedIntakes prevents infinite loops
            _computeFinalIntakes(logicalDate, autoMarkMissed: true);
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
    for (final schedule in _schedules) {
      if (!schedule.medication.isActive) continue;
      generatedIntakes.addAll(schedule.generateIntakesForDate(logicalDate));
    }

    // 2. Merge: If a recorded intake exists in Firestore, use its status & actual time
    final List<MedicationIntake> resolvedIntakes = [];
    final now = DateTime.now();

    for (final candidate in generatedIntakes) {
      if (_rawRecordedIntakes.containsKey(candidate.intakeId)) {
        final recorded = _rawRecordedIntakes[candidate.intakeId]!;
        if (recorded.status == IntakeStatus.pending && recorded.isOverdue(now)) {
          final missed = recorded.copyWith(status: IntakeStatus.missed);
          resolvedIntakes.add(missed);
          if (autoMarkMissed) {
            _autoMarkMissedInFirestore(missed);
          }
        } else {
          resolvedIntakes.add(recorded);
        }
      } else {
        // Mark as missed if the grace period has ended (overdue), regardless of
        // whether this is today's logical date or a past one. Previously this
        // only marked past-day intakes as missed, leaving today's overdue
        // intakes stuck as "pending" forever.
        if (candidate.isOverdue(now)) {
          final missed = candidate.copyWith(status: IntakeStatus.missed);
          resolvedIntakes.add(missed);
          if (autoMarkMissed) {
            _autoMarkMissedInFirestore(missed);
          }
        } else {
          resolvedIntakes.add(candidate);
        }
      }
    }

    // Also include any extra as-needed or ad-hoc recorded intakes for this logical date
    for (final recorded in _rawRecordedIntakes.values) {
      if (recorded.isForLogicalDate(logicalDate) &&
          !resolvedIntakes.any((i) => i.intakeId == recorded.intakeId)) {
        resolvedIntakes.add(recorded);
      }
    }

    resolvedIntakes.sort((a, b) => a.scheduledTime.compareTo(b.scheduledTime));
    _selectedDateIntakes = resolvedIntakes;
    notifyListeners();
    refreshPersonalizationInsights();
    syncSiriSnapshot();
  }

  Future<void> _autoMarkMissedInFirestore(MedicationIntake intake) async {
    if (_userId == null || isCurrentProfileReadOnly) return;
    final docRef = _getTargetRootDoc()
        .collection('medications')
        .doc(intake.schedule.medication.medicationId)
        .collection('intakes')
        .doc(intake.intakeId);

    try {
      final doc = await docRef.get();
      if (doc.exists) {
        final data = doc.data();
        if (data != null && data['status'] != 'pending') {
          return;
        }
      }
      await docRef.set(intake.toMap(), SetOptions(merge: true));
      _autoSyncIntakeToHealth(intake);
    } catch (e) {
      debugPrint('Error auto-marking missed intake: $e');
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

  /// Mark an intake (taken, skipped, pending, etc.) and persist to Firestore
  Future<void> markIntake({
    required MedicationIntake intake,
    required IntakeStatus status,
    DateTime? actualTime,
    String? notes,
  }) async {
    if (isCurrentProfileReadOnly) {
      debugPrint('⚠️ Cannot mark intake in read-only caregiver view');
      return;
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

    // Update local state immediately for instant responsive UI
    final index = _selectedDateIntakes.indexWhere(
      (i) => i.intakeId == intake.intakeId,
    );
    if (index >= 0) {
      _selectedDateIntakes[index] = updated;
    } else {
      _selectedDateIntakes.add(updated);
    }
    notifyListeners();

    if (_userId == null) return;

    // Persist to Firestore: targetDoc/medications/{medId}/intakes/{intakeId}
    try {
      final docRef = _getTargetRootDoc()
          .collection('medications')
          .doc(intake.schedule.medication.medicationId)
          .collection('intakes')
          .doc(intake.intakeId);

      await docRef.set(updated.toMap(), SetOptions(merge: true));

      // If taken or skipped, cancel pending alarm for this intake
      if (status == IntakeStatus.taken || status == IntakeStatus.skipped) {
        final alarmId = _getNotificationId(intake.intakeId);
        await NativeAlarmHelper.cancelHybridAlarm(alarmId);
      }

      // ✅ AUTOMATIC HEALTH SYNC: Instantly push the recorded intake to Google Fit (Android only)
      _autoSyncIntakeToHealth(updated);
    } catch (e) {
      debugPrint('ERROR saving intake to Firestore: $e');
      // Revert the optimistic local update so UI reflects the actual state
      final idx = _selectedDateIntakes.indexWhere(
        (i) => i.intakeId == intake.intakeId,
      );
      if (idx >= 0) {
        _selectedDateIntakes[idx] = intake; // restore original
      }
      notifyListeners();
      rethrow;
    }
  }

  /// Add or update a medication and its schedule
  Future<void> saveMedication({
    required Medication medication,
    required MedicationSchedule schedule,
  }) async {
    if (_userId == null) return;
    if (isCurrentProfileReadOnly) {
      debugPrint('⚠️ Cannot save medication in read-only caregiver view');
      return;
    }

    _isLoading = true;
    notifyListeners();

    try {
      final userDoc = _getTargetRootDoc();

      // 1. Save medication document
      final medRef = userDoc
          .collection('medications')
          .doc(medication.medicationId);
      await medRef.set(medication.toMap(), SetOptions(merge: true));

      // 2. Save schedule document (explicitly delete endDate in Firestore if cleared/null)
      final schedRef = userDoc.collection('schedules').doc(schedule.scheduleId);
      final scheduleMap = schedule.toMap();
      if (schedule.endDate == null) {
        scheduleMap['endDate'] = FieldValue.delete();
      }
      await schedRef.set(scheduleMap, SetOptions(merge: true));

      // 3. Update local collections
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

      // 4. Retrigger full generation of intakes and upcoming cards
      await retriggerGenerateMedicine();
    } catch (e) {
      debugPrint('❌ Error saving medication: $e');
      _errorMessage = 'Failed to save medication: $e';
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Delete a medication, its schedules, intakes, and scheduled alarms
  Future<void> deleteMedication(String medicationId) async {
    if (_userId == null) return;
    if (isCurrentProfileReadOnly) {
      debugPrint('⚠️ Cannot delete medication in read-only caregiver view');
      return;
    }

    _isLoading = true;
    notifyListeners();

    try {
      final userDoc = _getTargetRootDoc();

      // 1. Cancel alarms for all intakes belonging to this medication
      final schedulesToDelete =
          _schedules
              .where((s) => s.medication.medicationId == medicationId)
              .toList();
      await NativeAlarmHelper.cancelAlarmsForMedication(medicationId);

      // 2. Delete medication intakes subcollection
      final intakesSnapshot =
          await userDoc
              .collection('medications')
              .doc(medicationId)
              .collection('intakes')
              .get();

      for (final doc in intakesSnapshot.docs) {
        await doc.reference.delete();
      }

      // 3. Delete medication doc
      await userDoc.collection('medications').doc(medicationId).delete();

      // 4. Delete associated schedules from Firestore
      for (final s in schedulesToDelete) {
        await userDoc.collection('schedules').doc(s.scheduleId).delete();
      }

      // 5. Update local state
      _medications.removeWhere((m) => m.medicationId == medicationId);
      _schedules.removeWhere((s) => s.medication.medicationId == medicationId);
      _selectedDateIntakes.removeWhere(
        (i) => i.schedule.medication.medicationId == medicationId,
      );

      // 6. Retrigger full generation of intakes and upcoming cards
      await retriggerGenerateMedicine();
    } catch (e) {
      debugPrint('❌ Error deleting medication: $e');
      _errorMessage = 'Failed to delete medication: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Toggle medication active status and immediately re-trigger card/intake generation
  Future<void> toggleMedicationActive(String medicationId, bool isActive) async {
    if (_userId == null) return;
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

    notifyListeners();

    try {
      await _firestore
          .collection('users')
          .doc(_userId)
          .collection('medications')
          .doc(medicationId)
          .set({'isActive': isActive}, SetOptions(merge: true));

      await retriggerGenerateMedicine();
    } catch (e) {
      debugPrint('Error toggling medication active: $e');
    }
  }

  /// Retriggers the medicine generation engine to compute cards,
  /// regenerate intakes for today and tomorrow, update upcoming doses,
  /// reschedule notification alarms, and notify all UI listeners.
  Future<void> retriggerGenerateMedicine() async {
    _setupIntakeListeners(_selectedDate);
    _computeFinalIntakes(_selectedDate, autoMarkMissed: true);
    _scheduleMedicationNotifications();
    notifyListeners();
  }

  /// Schedule notifications for all upcoming pending intakes today & tomorrow
  void _scheduleMedicationNotifications() {
    final now = DateTime.now();
    final logicalToday = MedicationIntake.getLogicalDate(now);
    final logicalTomorrow = logicalToday.add(const Duration(days: 1));

    for (final schedule in _schedules) {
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
          final title = '💊 Time for ${med.name}';
          final body =
              'Take ${med.dosage} ${med.unit.name}${schedule.instructions != null && schedule.instructions!.isNotEmpty ? ' (${schedule.instructions})' : ''}';

          NativeAlarmHelper.scheduleHybridAlarm(
            id: alarmId,
            title: title,
            body: body,
            dateTime: reminderTime,
            payload: {
              'type': 'medication',
              'intakeId': intake.intakeId,
              'medicationId': med.medicationId,
            },
          ).catchError((e) {
            debugPrint('Error scheduling alarm for intake: $e');
          });
        }
      }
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
  Future<void> refreshPersonalizationInsights([List<Task>? tasks]) async {
    if (tasks != null) {
      _cachedTasksForPersonalization = tasks;
    }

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

    // 1. Analyze reminder shifts across all active medications
    ReminderShiftSuggestion? shiftSuggestion;
    for (final med in _medications) {
      if (!med.isActive) continue;
      final sched = _schedules.cast<MedicationSchedule?>().firstWhere(
        (s) => s?.medication.medicationId == med.medicationId,
        orElse: () => null,
      );
      final res = PersonalizationService.analyzeReminderShift(
        history: history,
        medicationId: med.medicationId,
        medicationName: med.name,
        schedule: sched,
        dismissedMedicationIds: dismissedMedIds,
      );
      if (res != null) {
        shiftSuggestion = res;
        break;
      }
    }
    _activeReminderShiftSuggestion = shiftSuggestion;

    // 2. Analyze circadian cutoff
    _activeCircadianCutoffSuggestion = PersonalizationService.analyzeCircadianCutoff(
      medicationHistory: history,
      taskHistory: _cachedTasksForPersonalization,
      currentCutoffHour: currentCutoff,
      dismissedCutoffHours: dismissedCutoffs,
    );

    // 3. Adherence-aware notification profile
    _notificationProfileConfig = PersonalizationService.computeNotificationProfile(
      history: history,
    );

    // 4. Smart "Up Next" ranking
    _rankedUpNextItems = PersonalizationService.rankUpNextItems(
      pendingMedications: _selectedDateIntakes.where((i) => i.status == IntakeStatus.pending).toList(),
      pendingTasks: _cachedTasksForPersonalization.where((t) => !t.isCompleted).toList(),
      historyMedications: history,
      historyTasks: _cachedTasksForPersonalization,
    );

    notifyListeners();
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

  /// One-tap Apply: updates the circadian day cutoff hour.
  Future<void> applyCircadianCutoff(CircadianCutoffSuggestion suggestion) async {
    try {
      await PersonalizationService.setCircadianCutoffHour(suggestion.suggestedCutoffHour);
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
    const cutoff = MedicationIntake.defaultCircadianCutoffHour;
    DateTime nextReset = DateTime(now.year, now.month, now.day, cutoff, 0);
    if (!nextReset.isAfter(now)) {
      nextReset = nextReset.add(const Duration(days: 1));
    }
    final durationUntilReset = nextReset.difference(now);

    debugPrint(
      'MedicationProvider: Next circadian reset (4 AM) in $durationUntilReset',
    );

    _circadianResetTimer = Timer(durationUntilReset, () {
      debugPrint(
        'MedicationProvider: 4 AM circadian reset — regenerating intakes',
      );

      // Move selected date to the new logical today
      _selectedDate = MedicationIntake.getLogicalDate(DateTime.now());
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
  }

  /// Reset all medication data and listeners (e.g. on user sign-out)
  void reset() {
    _initialLoadingTimeout?.cancel();
    _initialLoadingTimeout = null;
    _medicationsSubscription?.cancel();
    _schedulesSubscription?.cancel();
    for (var sub in _intakesSubscriptions.values) {
      sub.cancel();
    }
    _intakesSubscriptions.clear();
    _rawRecordedIntakes.clear();
    _rawSchedulesDocs.clear();
    _medications = [];
    _schedules = [];
    _selectedDateIntakes = [];
    _hasReceivedMedicationsSnapshot = false;
    _hasReceivedSchedulesSnapshot = false;
    _isLoading = false;
    _isInitialLoading = true;
    _userId = null;
    _activeProfile = const ActiveProfileContext.self();
    _stopPeriodicTimers();
    notifyListeners();
  }

  @override
  void dispose() {
    _initialLoadingTimeout?.cancel();
    _medicationsSubscription?.cancel();
    _schedulesSubscription?.cancel();
    for (var sub in _intakesSubscriptions.values) {
      sub.cancel();
    }
    _stopPeriodicTimers();
    super.dispose();
  }
}
