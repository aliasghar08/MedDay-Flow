import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';

/// Standard 1-tap post-dose check-in symptom tags.
const List<String> kDefaultPostDoseSymptomTags = [
  'Energized',
  'Fatigued',
  'Dizzy',
  'Nausea',
  'Headache',
  'Stomach Upset',
];

@immutable
class SymptomLog {
  final String id;
  final String? medicationId;
  final DateTime logicalDate;
  final DateTime timestamp;
  final List<String> symptomTags;
  final int? systolicBp;
  final int? diastolicBp;
  final double? bloodGlucose;
  final double? weight;
  final String? notes;

  SymptomLog({
    String? id,
    this.medicationId,
    DateTime? logicalDate,
    DateTime? timestamp,
    this.symptomTags = const [],
    this.systolicBp,
    this.diastolicBp,
    this.bloodGlucose,
    this.weight,
    this.notes,
  })  : timestamp = timestamp ?? DateTime.now(),
        logicalDate = logicalDate ??
            MedicationIntake.getLogicalDate(timestamp ?? DateTime.now()),
        id = id ??
            'sym_${(timestamp ?? DateTime.now()).millisecondsSinceEpoch}';

  bool get hasVitals =>
      systolicBp != null ||
      diastolicBp != null ||
      bloodGlucose != null ||
      weight != null;

  SymptomLog copyWith({
    String? id,
    String? medicationId,
    DateTime? logicalDate,
    DateTime? timestamp,
    List<String>? symptomTags,
    int? systolicBp,
    int? diastolicBp,
    double? bloodGlucose,
    double? weight,
    String? notes,
  }) {
    return SymptomLog(
      id: id ?? this.id,
      medicationId: medicationId ?? this.medicationId,
      logicalDate: logicalDate ?? this.logicalDate,
      timestamp: timestamp ?? this.timestamp,
      symptomTags: symptomTags ?? this.symptomTags,
      systolicBp: systolicBp ?? this.systolicBp,
      diastolicBp: diastolicBp ?? this.diastolicBp,
      bloodGlucose: bloodGlucose ?? this.bloodGlucose,
      weight: weight ?? this.weight,
      notes: notes ?? this.notes,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      if (medicationId != null) 'medicationId': medicationId,
      'logicalDate': Timestamp.fromDate(
        DateTime(logicalDate.year, logicalDate.month, logicalDate.day).toUtc(),
      ),
      'timestamp': Timestamp.fromDate(timestamp.toUtc()),
      'symptomTags': symptomTags,
      if (systolicBp != null) 'systolicBp': systolicBp,
      if (diastolicBp != null) 'diastolicBp': diastolicBp,
      if (bloodGlucose != null) 'bloodGlucose': bloodGlucose,
      if (weight != null) 'weight': weight,
      if (notes != null && notes!.trim().isNotEmpty) 'notes': notes!.trim(),
    };
  }

  factory SymptomLog.fromMap(Map<String, dynamic> map, [String? docId]) {
    DateTime parseDateTime(dynamic value, [DateTime? fallback]) {
      if (value is Timestamp) return value.toDate().toLocal();
      if (value is int) return DateTime.fromMillisecondsSinceEpoch(value).toLocal();
      if (value is String) {
        return (DateTime.tryParse(value) ?? (fallback ?? DateTime.now()))
            .toLocal();
      }
      return (fallback ?? DateTime.now()).toLocal();
    }

    final ts = parseDateTime(map['timestamp']);
    final ld = map['logicalDate'] != null
        ? parseDateTime(map['logicalDate'], MedicationIntake.getLogicalDate(ts))
        : MedicationIntake.getLogicalDate(ts);

    final rawTags = map['symptomTags'];
    final tags = rawTags is List
        ? rawTags.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : <String>[];

    return SymptomLog(
      id: docId ??
          (map['id'] as String?) ??
          'sym_${ts.millisecondsSinceEpoch}',
      medicationId: map['medicationId'] as String?,
      logicalDate: DateTime(ld.year, ld.month, ld.day),
      timestamp: ts,
      symptomTags: tags,
      systolicBp: (map['systolicBp'] as num?)?.toInt(),
      diastolicBp: (map['diastolicBp'] as num?)?.toInt(),
      bloodGlucose: (map['bloodGlucose'] as num?)?.toDouble(),
      weight: (map['weight'] as num?)?.toDouble(),
      notes: map['notes'] as String?,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SymptomLog && other.id == id;
  }

  @override
  int get hashCode => id.hashCode;
}
