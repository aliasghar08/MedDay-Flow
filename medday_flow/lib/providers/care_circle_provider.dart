import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:medday_flow/models/care_circle_model.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/services/care_circle_service.dart';
import 'package:medday_flow/utils/alarm_helper.dart';

class CareCircleProvider extends ChangeNotifier {
  final CareCircleService? _customService;
  final FirebaseFirestore? _customFirestore;

  FirebaseFirestore get _firestore => _customFirestore ?? FirebaseFirestore.instance;
  CareCircleService get _service =>
      _customService ?? CareCircleService(firestore: _firestore);

  CareCircleProvider({
    CareCircleService? service,
    FirebaseFirestore? firestore,
  })  : _customFirestore = firestore,
        _customService = service;

  String? _currentUserId;
  String? _currentUserDisplayName;

  List<CaregiverMember> _caregivers = [];
  List<MonitoredPatient> _monitoredMembers = [];
  List<ManagedDependent> _dependents = [];
  ActiveProfileContext _activeProfile = const ActiveProfileContext.self();

  final List<MissedDoseAlert> _recentMissedDoseAlerts = [];
  final Set<String> _notifiedOrDismissedAlertKeys = {};

  StreamSubscription? _caregiversSub;
  StreamSubscription? _monitoredSub;
  StreamSubscription? _dependentsSub;
  Timer? _missedDoseCheckTimer;

  bool _isLoading = false;
  String? _errorMessage;

  // Getters
  List<CaregiverMember> get caregivers => List.unmodifiable(_caregivers);
  List<MonitoredPatient> get monitoredMembers => List.unmodifiable(_monitoredMembers);
  List<ManagedDependent> get dependents => List.unmodifiable(_dependents);
  ActiveProfileContext get activeProfile => _activeProfile;
  List<MissedDoseAlert> get recentMissedDoseAlerts =>
      List.unmodifiable(_recentMissedDoseAlerts);
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  int get totalCircleMembers =>
      _caregivers.length + _monitoredMembers.length + _dependents.length;

  bool get hasAdditionalProfiles =>
      _dependents.isNotEmpty || _monitoredMembers.isNotEmpty;

  List<ActiveProfileContext> get allAvailableProfiles {
    final List<ActiveProfileContext> list = [
      ActiveProfileContext.self(
        uid: _currentUserId,
        displayName: _currentUserDisplayName ?? 'My Schedule',
      ),
    ];
    for (final d in _dependents) {
      list.add(ActiveProfileContext.fromDependent(d));
    }
    for (final m in _monitoredMembers) {
      list.add(ActiveProfileContext.fromMonitored(m));
    }
    return list;
  }

  /// Initializes streams for a signed-in user.
  void initialize(String uid, String displayName) {
    if (_currentUserId == uid && _caregiversSub != null) return;

    _currentUserId = uid;
    _currentUserDisplayName = displayName;
    _activeProfile = ActiveProfileContext.self(
      uid: uid,
      displayName: displayName,
    );

    _cancelSubscriptions();

    // 1. Stream caregivers
    _caregiversSub = _service.streamCaregivers(uid).listen(
      (list) {
        _caregivers = list;
        notifyListeners();
      },
      onError: (e) {
        debugPrint('Error streaming caregivers: $e');
      },
    );

    // 2. Stream monitored members
    _monitoredSub = _service.streamMonitoredMembers(uid).listen(
      (list) {
        _monitoredMembers = list;
        notifyListeners();
        checkMonitoredMissedDoses();
      },
      onError: (e) {
        debugPrint('Error streaming monitored members: $e');
      },
    );

    // 3. Stream managed dependents
    _dependentsSub = _service.streamDependents(uid).listen(
      (list) {
        _dependents = list;
        notifyListeners();
      },
      onError: (e) {
        debugPrint('Error streaming dependents: $e');
      },
    );

    // 4. Periodic check for missed doses every 10 minutes
    _missedDoseCheckTimer?.cancel();
    _missedDoseCheckTimer = Timer.periodic(
      const Duration(minutes: 10),
      (_) => checkMonitoredMissedDoses(),
    );
  }

  /// Resets state on sign-out.
  void reset() {
    _cancelSubscriptions();
    _currentUserId = null;
    _currentUserDisplayName = null;
    _caregivers = [];
    _monitoredMembers = [];
    _dependents = [];
    _activeProfile = const ActiveProfileContext.self();
    _recentMissedDoseAlerts.clear();
    _notifiedOrDismissedAlertKeys.clear();
    _isLoading = false;
    _errorMessage = null;
    notifyListeners();
  }

  void _cancelSubscriptions() {
    _caregiversSub?.cancel();
    _caregiversSub = null;
    _monitoredSub?.cancel();
    _monitoredSub = null;
    _dependentsSub?.cancel();
    _dependentsSub = null;
    _missedDoseCheckTimer?.cancel();
    _missedDoseCheckTimer = null;
  }

  /// Switches active profile context and reloads MedicationProvider.
  Future<void> switchProfile(
    ActiveProfileContext profile,
    MedicationProvider medProvider,
  ) async {
    if (_activeProfile == profile) return;
    _activeProfile = profile;
    notifyListeners();

    await medProvider.switchProfileContext(profile);
  }

  /// Generates a 24h invite code.
  Future<CareInvite> createInvite(CareSharingScope scope) async {
    if (_currentUserId == null) throw Exception('User not signed in');
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final invite = await _service.createInvite(
        ownerUid: _currentUserId!,
        ownerName: _currentUserDisplayName ?? 'Family Member',
        scope: scope,
      );
      _isLoading = false;
      notifyListeners();
      return invite;
    } catch (e) {
      _isLoading = false;
      _errorMessage = 'Failed to create invite: $e';
      notifyListeners();
      rethrow;
    }
  }

  /// Redeems an invite code to monitor a family member.
  Future<CareInvite> redeemInvite(String code) async {
    if (_currentUserId == null) throw Exception('User not signed in');
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final invite = await _service.redeemInvite(
        rawCode: code,
        caregiverUid: _currentUserId!,
        caregiverName: _currentUserDisplayName ?? 'Caregiver',
      );
      _isLoading = false;
      notifyListeners();
      return invite;
    } catch (e) {
      _isLoading = false;
      _errorMessage = e.toString().replaceAll('Exception: ', '');
      notifyListeners();
      rethrow;
    }
  }

  /// Revokes a caregiver's access to user's medications.
  Future<void> revokeCaregiver(String caregiverUid) async {
    if (_currentUserId == null) return;
    _isLoading = true;
    notifyListeners();

    try {
      await _service.revokeCaregiver(
        patientUid: _currentUserId!,
        caregiverUid: caregiverUid,
      );
      _caregivers.removeWhere((c) => c.caregiverUid == caregiverUid);
    } catch (e) {
      _errorMessage = 'Failed to revoke caregiver: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Removes a monitored member.
  Future<void> removeMonitoredMember(
    String patientUid,
    MedicationProvider medProvider,
  ) async {
    if (_currentUserId == null) return;
    _isLoading = true;
    notifyListeners();

    try {
      await _service.removeMonitoredMember(
        caregiverUid: _currentUserId!,
        patientUid: patientUid,
      );
      _monitoredMembers.removeWhere((m) => m.patientUid == patientUid);

      // If active profile was this member, switch back to self
      if (_activeProfile.isMonitoredMember &&
          _activeProfile.profileId == patientUid) {
        final self = ActiveProfileContext.self(
          uid: _currentUserId,
          displayName: _currentUserDisplayName ?? 'My Schedule',
        );
        await switchProfile(self, medProvider);
      }
    } catch (e) {
      _errorMessage = 'Failed to remove member: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Updates sharing scope for a caregiver.
  Future<void> updateCaregiverScope(
    String caregiverUid,
    CareSharingScope scope,
  ) async {
    if (_currentUserId == null) return;
    try {
      await _service.updateCaregiverScope(
        patientUid: _currentUserId!,
        caregiverUid: caregiverUid,
        scope: scope,
      );
    } catch (e) {
      _errorMessage = 'Failed to update scope: $e';
      notifyListeners();
    }
  }

  /// Adds a managed dependent profile on this device.
  Future<ManagedDependent> addDependent(
    String name,
    String relationship, {
    int wakingDayCutoffHour = 4,
  }) async {
    if (_currentUserId == null) throw Exception('User not signed in');
    _isLoading = true;
    notifyListeners();

    try {
      final dependent = await _service.createDependent(
        uid: _currentUserId!,
        name: name,
        relationship: relationship,
        wakingDayCutoffHour: wakingDayCutoffHour,
      );
      _isLoading = false;
      notifyListeners();
      return dependent;
    } catch (e) {
      _isLoading = false;
      _errorMessage = 'Failed to add dependent: $e';
      notifyListeners();
      rethrow;
    }
  }

  /// Deletes a managed dependent profile.
  Future<void> deleteDependent(
    String dependentId,
    MedicationProvider medProvider,
  ) async {
    if (_currentUserId == null) return;
    _isLoading = true;
    notifyListeners();

    try {
      await _service.deleteDependent(
        uid: _currentUserId!,
        dependentId: dependentId,
      );
      _dependents.removeWhere((d) => d.id == dependentId);

      // If active profile was this dependent, switch back to self
      if (_activeProfile.isDependent && _activeProfile.profileId == dependentId) {
        final self = ActiveProfileContext.self(
          uid: _currentUserId,
          displayName: _currentUserDisplayName ?? 'My Schedule',
        );
        await switchProfile(self, medProvider);
      }
    } catch (e) {
      _errorMessage = 'Failed to delete dependent: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Dismisses an active missed-dose alert.
  void dismissAlert(String deduplicationKey) {
    _notifiedOrDismissedAlertKeys.add(deduplicationKey);
    _recentMissedDoseAlerts.removeWhere(
      (a) => a.deduplicationKey == deduplicationKey,
    );
    notifyListeners();
  }

  /// Checks for overdue doses (> 30 mins) on monitored family members.
  Future<void> checkMonitoredMissedDoses() async {
    if (_monitoredMembers.isEmpty) return;

    final now = DateTime.now();

    for (final member in _monitoredMembers) {
      try {
        // Query candidate intakes from member's subcollections
        final medsSnap = await _firestore
            .collection('users')
            .doc(member.patientUid)
            .collection('medications')
            .get();

        for (final medDoc in medsSnap.docs) {
          final medId = medDoc.id;
          if (!member.scope.isMedicationAllowed(medId)) continue;

          final medData = medDoc.data();
          final medName = medData['name'] as String? ?? 'Medication';

          // Query today's intakes that are overdue
          final intakesSnap = await _firestore
              .collection('users')
              .doc(member.patientUid)
              .collection('medications')
              .doc(medId)
              .collection('intakes')
              .where('scheduledTime',
                  isLessThan: Timestamp.fromDate(now.subtract(const Duration(minutes: 30))))
              .where('status', isEqualTo: 'pending')
              .limit(5)
              .get();

          for (final intakeDoc in intakesSnap.docs) {
            final intakeData = intakeDoc.data();
            final schedTimestamp = intakeData['scheduledTime'] as Timestamp?;
            final schedTime = schedTimestamp?.toDate() ?? now;

            final alert = MissedDoseAlert(
              intakeId: intakeDoc.id,
              patientUid: member.patientUid,
              patientName: member.displayName,
              medicationName: medName,
              scheduledTime: schedTime,
              detectedAt: now,
            );

            if (!_notifiedOrDismissedAlertKeys.contains(alert.deduplicationKey)) {
              _notifiedOrDismissedAlertKeys.add(alert.deduplicationKey);
              _recentMissedDoseAlerts.add(alert);

              // Trigger immediate local notification
              NativeAlarmHelper.showNow(
                id: alert.deduplicationKey.hashCode.abs() % 100000,
                title: '⚠️ Missed Dose Alert: ${member.displayName}',
                body:
                    '${member.displayName} has not logged $medName (scheduled for ${_formatTime(schedTime)}).',
              );

              notifyListeners();
            }
          }
        }
      } catch (e) {
        debugPrint('Error checking missed doses for ${member.displayName}: $e');
      }
    }
  }

  static String _formatTime(DateTime dt) {
    final hour = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
    final minute = dt.minute.toString().padLeft(2, '0');
    final period = dt.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $period';
  }
}
