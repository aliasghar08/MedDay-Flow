import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

/// Represents a single phase in a step-down taper or step-up titration schedule.
@immutable
class TaperingStep {
  final int stepNumber; // 1-based index (e.g. 1, 2, 3...)
  final DateTime startDate;
  final DateTime endDate;
  final double dosageAmount;
  final int dosesPerDay;
  final String label; // e.g. "Week 1 • 40 mg"

  const TaperingStep({
    required this.stepNumber,
    required this.startDate,
    required this.endDate,
    required this.dosageAmount,
    this.dosesPerDay = 1,
    required this.label,
  });

  /// Total days included in this step (inclusive).
  int get durationDays {
    final startNorm = DateTime(startDate.year, startDate.month, startDate.day);
    final endNorm = DateTime(endDate.year, endDate.month, endDate.day);
    return endNorm.difference(startNorm).inDays + 1;
  }

  /// Total units/pills needed for this specific phase.
  int get totalUnits => durationDays * dosesPerDay;

  /// Checks if a given date falls within this step's date range.
  bool containsDate(DateTime date) {
    final norm = DateTime(date.year, date.month, date.day);
    final startNorm = DateTime(startDate.year, startDate.month, startDate.day);
    final endNorm = DateTime(endDate.year, endDate.month, endDate.day);
    return !norm.isBefore(startNorm) && !norm.isAfter(endNorm);
  }

  TaperingStep copyWith({
    int? stepNumber,
    DateTime? startDate,
    DateTime? endDate,
    double? dosageAmount,
    int? dosesPerDay,
    String? label,
  }) {
    return TaperingStep(
      stepNumber: stepNumber ?? this.stepNumber,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      dosageAmount: dosageAmount ?? this.dosageAmount,
      dosesPerDay: dosesPerDay ?? this.dosesPerDay,
      label: label ?? this.label,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'stepNumber': stepNumber,
      'startDate': Timestamp.fromDate(startDate.toUtc()),
      'endDate': Timestamp.fromDate(endDate.toUtc()),
      'dosageAmount': dosageAmount,
      'dosesPerDay': dosesPerDay,
      'label': label,
    };
  }

  factory TaperingStep.fromMap(Map<String, dynamic> map) {
    DateTime parseDate(dynamic val) {
      if (val is Timestamp) return val.toDate().toLocal();
      if (val is int) return DateTime.fromMillisecondsSinceEpoch(val).toLocal();
      if (val is String) return DateTime.tryParse(val)?.toLocal() ?? DateTime.now();
      return DateTime.now();
    }

    return TaperingStep(
      stepNumber: (map['stepNumber'] as num?)?.toInt() ?? 1,
      startDate: parseDate(map['startDate']),
      endDate: parseDate(map['endDate']),
      dosageAmount: (map['dosageAmount'] as num?)?.toDouble() ?? 0.0,
      dosesPerDay: (map['dosesPerDay'] as num?)?.toInt() ?? 1,
      label: map['label'] as String? ?? 'Phase ${(map['stepNumber'] ?? 1)}',
    );
  }

  /// Calculates total pills/units needed for the entire taper.
  static int calculateTotalUnits(List<TaperingStep> steps) {
    return steps.fold<int>(0, (acc, step) => acc + step.totalUnits);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TaperingStep &&
          runtimeType == other.runtimeType &&
          stepNumber == other.stepNumber &&
          dosageAmount == other.dosageAmount &&
          label == other.label;

  @override
  int get hashCode => stepNumber.hashCode ^ dosageAmount.hashCode ^ label.hashCode;
}
