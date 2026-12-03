import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:flutter/foundation.dart';

@immutable
class Medication {
  final String medicationId;
  final String name;
  final double dosage;
  final DosageUnit unit;
  final String? description;
  final String? formula; // Active chemical ingredient / generic formula
  final String? medicationClass; // Pharmacological / therapeutic class
  final String shape; // Physical shape: capsule, round, oval, oblong, liquid, etc.
  final String color; // Primary color hex
  final String? secondaryColor; // Secondary color hex (for dual-tone capsules)
  final String icon;
  final DateTime createdAt;
  final bool isActive;
  final String? linkedTaskId;
  final String? linkedTaskTitle;
  final int triggerOffsetMinutes;

  // Pharmacy & Refill Forecaster fields
  final double? currentSupply;
  final int? remainingRefills;
  final String? rxNumber;
  final String? pharmacyName;
  final String? pharmacyPhone;
  final DateTime? prescriptionExpiryDate;

  Medication({
    String? medicationId,
    required this.name,
    required this.dosage,
    required this.unit,
    this.description,
    this.formula,
    this.medicationClass,
    this.shape = 'capsule',
    this.color = '#3498db',
    this.secondaryColor,
    this.icon = '💊',
    DateTime? createdAt,
    this.isActive = true,
    this.linkedTaskId,
    this.linkedTaskTitle,
    this.triggerOffsetMinutes = 0,
    this.currentSupply,
    this.remainingRefills,
    this.rxNumber,
    this.pharmacyName,
    this.pharmacyPhone,
    this.prescriptionExpiryDate,
  })  : medicationId =
            medicationId ?? 'med_${DateTime.now().millisecondsSinceEpoch}',
        createdAt = createdAt ?? DateTime.now();

  bool get isHabitStacked => linkedTaskId != null && linkedTaskId!.isNotEmpty;

  Medication copyWith({
    String? medicationId,
    String? name,
    double? dosage,
    DosageUnit? unit,
    String? description,
    String? formula,
    String? medicationClass,
    String? shape,
    String? color,
    String? secondaryColor,
    String? icon,
    DateTime? createdAt,
    bool? isActive,
    String? linkedTaskId,
    String? linkedTaskTitle,
    int? triggerOffsetMinutes,
    double? currentSupply,
    int? remainingRefills,
    String? rxNumber,
    String? pharmacyName,
    String? pharmacyPhone,
    DateTime? prescriptionExpiryDate,
  }) {
    return Medication(
      medicationId: medicationId ?? this.medicationId,
      name: name ?? this.name,
      dosage: dosage ?? this.dosage,
      unit: unit ?? this.unit,
      description: description ?? this.description,
      formula: formula ?? this.formula,
      medicationClass: medicationClass ?? this.medicationClass,
      shape: shape ?? this.shape,
      color: color ?? this.color,
      secondaryColor: secondaryColor ?? this.secondaryColor,
      icon: icon ?? this.icon,
      createdAt: createdAt ?? this.createdAt,
      isActive: isActive ?? this.isActive,
      linkedTaskId: linkedTaskId ?? this.linkedTaskId,
      linkedTaskTitle: linkedTaskTitle ?? this.linkedTaskTitle,
      triggerOffsetMinutes: triggerOffsetMinutes ?? this.triggerOffsetMinutes,
      currentSupply: currentSupply ?? this.currentSupply,
      remainingRefills: remainingRefills ?? this.remainingRefills,
      rxNumber: rxNumber ?? this.rxNumber,
      pharmacyName: pharmacyName ?? this.pharmacyName,
      pharmacyPhone: pharmacyPhone ?? this.pharmacyPhone,
      prescriptionExpiryDate:
          prescriptionExpiryDate ?? this.prescriptionExpiryDate,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'medicationId': medicationId,
      'name': name,
      'dosage': dosage,
      'unit': unit.name,
      'description': description,
      'formula': formula,
      'medicationClass': medicationClass,
      'shape': shape,
      'color': color,
      'secondaryColor': secondaryColor,
      'icon': icon,
      'createdAt': Timestamp.fromDate(createdAt.toUtc()),
      'isActive': isActive,
      'linkedTaskId': linkedTaskId,
      'linkedTaskTitle': linkedTaskTitle,
      'triggerOffsetMinutes': triggerOffsetMinutes,
      if (currentSupply != null) 'currentSupply': currentSupply,
      if (remainingRefills != null) 'remainingRefills': remainingRefills,
      if (rxNumber != null) 'rxNumber': rxNumber,
      if (pharmacyName != null) 'pharmacyName': pharmacyName,
      if (pharmacyPhone != null) 'pharmacyPhone': pharmacyPhone,
      if (prescriptionExpiryDate != null)
        'prescriptionExpiryDate':
            Timestamp.fromDate(prescriptionExpiryDate!.toUtc()),
    };
  }

  factory Medication.fromMap(Map<String, dynamic> map, [String? docId]) {
    DateTime parseCreatedAt(dynamic value) {
      if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
      if (value is Timestamp) return value.toDate();
      if (value is String) return DateTime.tryParse(value) ?? DateTime.now();
      return DateTime.now();
    }

    DateTime? parseOptionalDate(dynamic value) {
      if (value == null) return null;
      if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
      if (value is Timestamp) return value.toDate();
      if (value is String) return DateTime.tryParse(value);
      return null;
    }

    return Medication(
      medicationId: docId ?? map['medicationId'] ?? 'med_${DateTime.now().millisecondsSinceEpoch}',
      name: map['name'] ?? '',
      dosage: (map['dosage'] as num?)?.toDouble() ?? 0.0,
      unit: DosageUnit.values.firstWhere(
        (e) => e.name == map['unit'],
        orElse: () => DosageUnit.tablet,
      ),
      description: map['description'] as String?,
      formula: map['formula'] as String?,
      medicationClass: map['medicationClass'] as String?,
      shape: map['shape'] as String? ?? 'capsule',
      color: map['color'] as String? ?? '#3498db',
      secondaryColor: map['secondaryColor'] as String?,
      icon: map['icon'] as String? ?? '💊',
      createdAt: parseCreatedAt(map['createdAt']),
      isActive: map['isActive'] as bool? ?? true,
      linkedTaskId: map['linkedTaskId'] as String?,
      linkedTaskTitle: map['linkedTaskTitle'] as String?,
      triggerOffsetMinutes: (map['triggerOffsetMinutes'] as num?)?.toInt() ?? 0,
      currentSupply: (map['currentSupply'] as num?)?.toDouble(),
      remainingRefills: (map['remainingRefills'] as num?)?.toInt(),
      rxNumber: map['rxNumber'] as String?,
      pharmacyName: map['pharmacyName'] as String?,
      pharmacyPhone: map['pharmacyPhone'] as String?,
      prescriptionExpiryDate: parseOptionalDate(map['prescriptionExpiryDate']),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Medication && other.medicationId == medicationId;
  }

  @override
  int get hashCode => medicationId.hashCode;
}
