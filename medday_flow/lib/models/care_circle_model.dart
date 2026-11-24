import 'package:cloud_firestore/cloud_firestore.dart';

/// Scope of medications shared with a caregiver.
enum SharingScopeType {
  allMedications,
  selectedOnly,
}

class CareSharingScope {
  final SharingScopeType type;
  final List<String> allowedMedicationIds;

  const CareSharingScope({
    this.type = SharingScopeType.allMedications,
    this.allowedMedicationIds = const [],
  });

  bool get isAllMedications => type == SharingScopeType.allMedications;
  bool get isSelectedOnly => type == SharingScopeType.selectedOnly;

  bool isMedicationAllowed(String medicationId) {
    if (isAllMedications) return true;
    return allowedMedicationIds.contains(medicationId);
  }

  Map<String, dynamic> toMap() {
    return {
      'type': type.name,
      'allowedMedicationIds': allowedMedicationIds,
    };
  }

  factory CareSharingScope.fromMap(Map<String, dynamic>? map) {
    if (map == null) return const CareSharingScope();

    final typeStr = map['type'] as String?;
    final type = typeStr == SharingScopeType.selectedOnly.name
        ? SharingScopeType.selectedOnly
        : SharingScopeType.allMedications;

    final allowed = (map['allowedMedicationIds'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        const [];

    return CareSharingScope(
      type: type,
      allowedMedicationIds: allowed,
    );
  }

  CareSharingScope copyWith({
    SharingScopeType? type,
    List<String>? allowedMedicationIds,
  }) {
    return CareSharingScope(
      type: type ?? this.type,
      allowedMedicationIds: allowedMedicationIds ?? this.allowedMedicationIds,
    );
  }
}

/// A 6-character alphanumeric invitation to link as a caregiver.
class CareInvite {
  final String code;
  final String ownerUid;
  final String ownerName;
  final CareSharingScope scope;
  final DateTime createdAt;
  final DateTime expiresAt;
  final bool isUsed;
  final String? usedByUid;

  CareInvite({
    required this.code,
    required this.ownerUid,
    required this.ownerName,
    required this.scope,
    required this.createdAt,
    required this.expiresAt,
    this.isUsed = false,
    this.usedByUid,
  });

  bool get isExpired => DateTime.now().isAfter(expiresAt);
  bool get isValid => !isUsed && !isExpired;

  Map<String, dynamic> toMap() {
    return {
      'code': code,
      'ownerUid': ownerUid,
      'ownerName': ownerName,
      'scope': scope.toMap(),
      'createdAt': Timestamp.fromDate(createdAt),
      'expiresAt': Timestamp.fromDate(expiresAt),
      'isUsed': isUsed,
      'usedByUid': usedByUid,
    };
  }

  factory CareInvite.fromMap(Map<String, dynamic> map, String code) {
    DateTime parseDate(dynamic val) {
      if (val is Timestamp) return val.toDate();
      if (val is String) return DateTime.tryParse(val) ?? DateTime.now();
      return DateTime.now();
    }

    final createdAt = parseDate(map['createdAt']);
    final expiresAt = map['expiresAt'] != null
        ? parseDate(map['expiresAt'])
        : createdAt.add(const Duration(hours: 24));

    return CareInvite(
      code: code,
      ownerUid: map['ownerUid'] as String? ?? '',
      ownerName: map['ownerName'] as String? ?? 'Family Member',
      scope: CareSharingScope.fromMap(map['scope'] as Map<String, dynamic>?),
      createdAt: createdAt,
      expiresAt: expiresAt,
      isUsed: map['isUsed'] as bool? ?? false,
      usedByUid: map['usedByUid'] as String?,
    );
  }
}

/// A caregiver who has linked to the current user's profile.
class CaregiverMember {
  final String caregiverUid;
  final String displayName;
  final String? email;
  final CareSharingScope scope;
  final DateTime joinedAt;

  CaregiverMember({
    required this.caregiverUid,
    required this.displayName,
    this.email,
    required this.scope,
    required this.joinedAt,
  });

  Map<String, dynamic> toMap() {
    return {
      'caregiverUid': caregiverUid,
      'displayName': displayName,
      'email': email,
      'scope': scope.toMap(),
      'joinedAt': Timestamp.fromDate(joinedAt),
    };
  }

  factory CaregiverMember.fromMap(Map<String, dynamic> map, String caregiverUid) {
    DateTime parseDate(dynamic val) {
      if (val is Timestamp) return val.toDate();
      if (val is String) return DateTime.tryParse(val) ?? DateTime.now();
      return DateTime.now();
    }

    return CaregiverMember(
      caregiverUid: caregiverUid,
      displayName: map['displayName'] as String? ?? 'Caregiver',
      email: map['email'] as String?,
      scope: CareSharingScope.fromMap(map['scope'] as Map<String, dynamic>?),
      joinedAt: parseDate(map['joinedAt']),
    );
  }
}

/// A patient / family member that the current user is monitoring.
class MonitoredPatient {
  final String patientUid;
  final String displayName;
  final CareSharingScope scope;
  final DateTime linkedAt;

  MonitoredPatient({
    required this.patientUid,
    required this.displayName,
    required this.scope,
    required this.linkedAt,
  });

  Map<String, dynamic> toMap() {
    return {
      'patientUid': patientUid,
      'displayName': displayName,
      'scope': scope.toMap(),
      'linkedAt': Timestamp.fromDate(linkedAt),
    };
  }

  factory MonitoredPatient.fromMap(Map<String, dynamic> map, String patientUid) {
    DateTime parseDate(dynamic val) {
      if (val is Timestamp) return val.toDate();
      if (val is String) return DateTime.tryParse(val) ?? DateTime.now();
      return DateTime.now();
    }

    return MonitoredPatient(
      patientUid: patientUid,
      displayName: map['displayName'] as String? ?? 'Family Member',
      scope: CareSharingScope.fromMap(map['scope'] as Map<String, dynamic>?),
      linkedAt: parseDate(map['linkedAt']),
    );
  }
}

/// A dependent profile managed on the same device (e.g. child, elderly parent).
class ManagedDependent {
  final String id;
  final String name;
  final String relationship; // e.g., 'Parent', 'Child', 'Spouse', 'Other'
  final int wakingDayCutoffHour;
  final DateTime createdAt;

  ManagedDependent({
    required this.id,
    required this.name,
    required this.relationship,
    this.wakingDayCutoffHour = 4,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'relationship': relationship,
      'wakingDayCutoffHour': wakingDayCutoffHour,
      'createdAt': Timestamp.fromDate(createdAt),
    };
  }

  factory ManagedDependent.fromMap(Map<String, dynamic> map, String id) {
    DateTime parseDate(dynamic val) {
      if (val is Timestamp) return val.toDate();
      if (val is String) return DateTime.tryParse(val) ?? DateTime.now();
      return DateTime.now();
    }

    return ManagedDependent(
      id: id,
      name: map['name'] as String? ?? 'Dependent',
      relationship: map['relationship'] as String? ?? 'Other',
      wakingDayCutoffHour: map['wakingDayCutoffHour'] as int? ?? 4,
      createdAt: parseDate(map['createdAt']),
    );
  }
}

/// Profile viewing context types.
enum ProfileType {
  self,
  dependent,
  monitoredMember,
}

/// Active viewing context for the medication system.
class ActiveProfileContext {
  final ProfileType type;
  final String? profileId; // null for self, dependentId, or patientUid
  final String displayName;
  final String? relationship;
  final CareSharingScope? sharingScope;

  const ActiveProfileContext({
    required this.type,
    this.profileId,
    required this.displayName,
    this.relationship,
    this.sharingScope,
  });

  const ActiveProfileContext.self({
    String? uid,
    String displayName = 'My Schedule',
  }) : this(
          type: ProfileType.self,
          profileId: uid,
          displayName: displayName,
        );

  factory ActiveProfileContext.fromDependent(ManagedDependent dependent) {
    return ActiveProfileContext(
      type: ProfileType.dependent,
      profileId: dependent.id,
      displayName: dependent.name,
      relationship: dependent.relationship,
    );
  }

  factory ActiveProfileContext.fromMonitored(MonitoredPatient patient) {
    return ActiveProfileContext(
      type: ProfileType.monitoredMember,
      profileId: patient.patientUid,
      displayName: patient.displayName,
      relationship: 'Family Member',
      sharingScope: patient.scope,
    );
  }

  bool get isSelf => type == ProfileType.self;
  bool get isDependent => type == ProfileType.dependent;
  bool get isMonitoredMember => type == ProfileType.monitoredMember;
  bool get isReadOnly => type == ProfileType.monitoredMember;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ActiveProfileContext &&
          runtimeType == other.runtimeType &&
          type == other.type &&
          profileId == other.profileId;

  @override
  int get hashCode => type.hashCode ^ (profileId?.hashCode ?? 0);
}

/// Alert emitted when an active dose is overdue by > 30 minutes for a monitored member.
class MissedDoseAlert {
  final String intakeId;
  final String patientUid;
  final String patientName;
  final String medicationName;
  final DateTime scheduledTime;
  final DateTime detectedAt;

  MissedDoseAlert({
    required this.intakeId,
    required this.patientUid,
    required this.patientName,
    required this.medicationName,
    required this.scheduledTime,
    required this.detectedAt,
  });

  String get deduplicationKey =>
      '${patientUid}_${intakeId}_${scheduledTime.year}_${scheduledTime.month}_${scheduledTime.day}';
}
