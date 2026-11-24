import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:medday_flow/models/care_circle_model.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';

class CareCircleService {
  final FirebaseFirestore _firestore;

  CareCircleService({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  static const String _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  /// Generates a clean, unambiguous 6-character uppercase alphanumeric code.
  static String generateInviteCode() {
    final random = Random.secure();
    final buffer = StringBuffer();
    for (int i = 0; i < 6; i++) {
      buffer.write(_alphabet[random.nextInt(_alphabet.length)]);
    }
    return buffer.toString();
  }

  /// Creates a 24-hour caregiver invitation in `care_invites/{code}`.
  Future<CareInvite> createInvite({
    required String ownerUid,
    required String ownerName,
    required CareSharingScope scope,
  }) async {
    final code = generateInviteCode();
    final now = DateTime.now();
    final expiresAt = now.add(const Duration(hours: 24));

    final invite = CareInvite(
      code: code,
      ownerUid: ownerUid,
      ownerName: ownerName,
      scope: scope,
      createdAt: now,
      expiresAt: expiresAt,
    );

    try {
      await _firestore.collection('care_invites').doc(code).set(invite.toMap());
      return invite;
    } catch (e) {
      debugPrint('Error creating care invite: $e');
      rethrow;
    }
  }

  /// Fetches an invite code if it exists.
  Future<CareInvite?> getInvite(String code) async {
    try {
      final doc = await _firestore
          .collection('care_invites')
          .doc(code.trim().toUpperCase())
          .get();
      if (!doc.exists || doc.data() == null) return null;
      return CareInvite.fromMap(doc.data()!, doc.id);
    } catch (e) {
      debugPrint('Error fetching care invite: $e');
      return null;
    }
  }

  /// Redeems an invite code: links caregiver and patient bidirectionally.
  Future<CareInvite> redeemInvite({
    required String rawCode,
    required String caregiverUid,
    required String caregiverName,
    String? caregiverEmail,
  }) async {
    final code = rawCode.trim().toUpperCase();
    final docRef = _firestore.collection('care_invites').doc(code);
    final doc = await docRef.get();

    if (!doc.exists || doc.data() == null) {
      throw Exception('Invalid invite code. Please check and try again.');
    }

    final invite = CareInvite.fromMap(doc.data()!, doc.id);
    if (invite.isUsed) {
      throw Exception('This invite code has already been used.');
    }
    if (invite.isExpired) {
      throw Exception('This invite code has expired. Please ask for a new one.');
    }
    if (invite.ownerUid == caregiverUid) {
      throw Exception('You cannot join your own care circle.');
    }

    final now = DateTime.now();

    // 1. Mark invite as used
    await docRef.set({
      'isUsed': true,
      'usedByUid': caregiverUid,
      'usedAt': Timestamp.fromDate(now),
    }, SetOptions(merge: true));

    // 2. Add caregiver to patient's list: users/{patientUid}/caregivers/{caregiverUid}
    final caregiverMember = CaregiverMember(
      caregiverUid: caregiverUid,
      displayName: caregiverName,
      email: caregiverEmail,
      scope: invite.scope,
      joinedAt: now,
    );
    await _firestore
        .collection('users')
        .doc(invite.ownerUid)
        .collection('caregivers')
        .doc(caregiverUid)
        .set(caregiverMember.toMap(), SetOptions(merge: true));

    // 3. Mirror under caregiver's monitored list: users/{caregiverUid}/monitored_members/{patientUid}
    final monitoredPatient = MonitoredPatient(
      patientUid: invite.ownerUid,
      displayName: invite.ownerName,
      scope: invite.scope,
      linkedAt: now,
    );
    await _firestore
        .collection('users')
        .doc(caregiverUid)
        .collection('monitored_members')
        .doc(invite.ownerUid)
        .set(monitoredPatient.toMap(), SetOptions(merge: true));

    return invite;
  }

  /// Revokes a caregiver's access from the primary patient's account.
  Future<void> revokeCaregiver({
    required String patientUid,
    required String caregiverUid,
  }) async {
    try {
      await _firestore
          .collection('users')
          .doc(patientUid)
          .collection('caregivers')
          .doc(caregiverUid)
          .delete();

      await _firestore
          .collection('users')
          .doc(caregiverUid)
          .collection('monitored_members')
          .doc(patientUid)
          .delete();
    } catch (e) {
      debugPrint('Error revoking caregiver: $e');
      rethrow;
    }
  }

  /// Removes a monitored member from the caregiver's account.
  Future<void> removeMonitoredMember({
    required String caregiverUid,
    required String patientUid,
  }) async {
    try {
      await _firestore
          .collection('users')
          .doc(caregiverUid)
          .collection('monitored_members')
          .doc(patientUid)
          .delete();

      await _firestore
          .collection('users')
          .doc(patientUid)
          .collection('caregivers')
          .doc(caregiverUid)
          .delete();
    } catch (e) {
      debugPrint('Error removing monitored member: $e');
      rethrow;
    }
  }

  /// Updates sharing scope for a caregiver.
  Future<void> updateCaregiverScope({
    required String patientUid,
    required String caregiverUid,
    required CareSharingScope scope,
  }) async {
    try {
      final scopeMap = scope.toMap();
      await _firestore
          .collection('users')
          .doc(patientUid)
          .collection('caregivers')
          .doc(caregiverUid)
          .set({'scope': scopeMap}, SetOptions(merge: true));

      await _firestore
          .collection('users')
          .doc(caregiverUid)
          .collection('monitored_members')
          .doc(patientUid)
          .set({'scope': scopeMap}, SetOptions(merge: true));
    } catch (e) {
      debugPrint('Error updating caregiver scope: $e');
      rethrow;
    }
  }

  /// Streams the list of caregivers connected to this patient.
  Stream<List<CaregiverMember>> streamCaregivers(String patientUid) {
    return _firestore
        .collection('users')
        .doc(patientUid)
        .collection('caregivers')
        .snapshots()
        .map((snapshot) {
      return snapshot.docs
          .map((doc) => CaregiverMember.fromMap(doc.data(), doc.id))
          .toList();
    });
  }

  /// Streams the list of family members this user is monitoring.
  Stream<List<MonitoredPatient>> streamMonitoredMembers(String caregiverUid) {
    return _firestore
        .collection('users')
        .doc(caregiverUid)
        .collection('monitored_members')
        .snapshots()
        .map((snapshot) {
      return snapshot.docs
          .map((doc) => MonitoredPatient.fromMap(doc.data(), doc.id))
          .toList();
    });
  }

  /// Creates a local managed dependent profile under `users/{uid}/dependents/{dependentId}`.
  Future<ManagedDependent> createDependent({
    required String uid,
    required String name,
    required String relationship,
    int wakingDayCutoffHour = 4,
  }) async {
    final docRef = _firestore
        .collection('users')
        .doc(uid)
        .collection('dependents')
        .doc();

    final dependent = ManagedDependent(
      id: docRef.id,
      name: name.trim(),
      relationship: relationship.trim(),
      wakingDayCutoffHour: wakingDayCutoffHour,
      createdAt: DateTime.now(),
    );

    try {
      await docRef.set(dependent.toMap());
      return dependent;
    } catch (e) {
      debugPrint('Error creating managed dependent: $e');
      rethrow;
    }
  }

  /// Deletes a managed dependent profile.
  Future<void> deleteDependent({
    required String uid,
    required String dependentId,
  }) async {
    try {
      await _firestore
          .collection('users')
          .doc(uid)
          .collection('dependents')
          .doc(dependentId)
          .delete();
    } catch (e) {
      debugPrint('Error deleting managed dependent: $e');
      rethrow;
    }
  }

  /// Streams the list of managed dependents for a user.
  Stream<List<ManagedDependent>> streamDependents(String uid) {
    return _firestore
        .collection('users')
        .doc(uid)
        .collection('dependents')
        .snapshots()
        .map((snapshot) {
      return snapshot.docs
          .map((doc) => ManagedDependent.fromMap(doc.data(), doc.id))
          .toList();
    });
  }

  /// Filters a list of intakes based on a CareSharingScope.
  static List<MedicationIntake> filterIntakesByScope(
    List<MedicationIntake> intakes,
    CareSharingScope scope,
  ) {
    if (scope.isAllMedications) return intakes;
    return intakes.where((intake) {
      final medId = intake.schedule.medication.medicationId;
      return scope.isMedicationAllowed(medId);
    }).toList();
  }

  /// Detects doses that are actively overdue by > [overdueThreshold] (default 30 mins)
  /// for a monitored patient, filtering out taken/skipped doses.
  static List<MissedDoseAlert> checkMissedDoses({
    required String patientUid,
    required String patientName,
    required List<MedicationIntake> intakes,
    required DateTime now,
    Duration overdueThreshold = const Duration(minutes: 30),
  }) {
    final List<MissedDoseAlert> alerts = [];

    for (final intake in intakes) {
      // Taken or skipped doses are never missed alerts
      if (intake.status == IntakeStatus.taken ||
          intake.status == IntakeStatus.skipped) {
        continue;
      }

      // If scheduled time has passed and delay exceeds overdueThreshold (e.g. 30 min)
      final difference = now.difference(intake.scheduledTime);
      if (difference >= overdueThreshold) {
        alerts.add(MissedDoseAlert(
          intakeId: intake.intakeId,
          patientUid: patientUid,
          patientName: patientName,
          medicationName: intake.schedule.medication.name,
          scheduledTime: intake.scheduledTime,
          detectedAt: now,
        ));
      }
    }

    return alerts;
  }
}
