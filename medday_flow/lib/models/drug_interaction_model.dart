import 'package:flutter/material.dart';

/// Severity level for drug interactions and safety notices.
enum InteractionSeverity {
  severe,
  moderate,
  timingTip,
}

/// Category of the safety evaluation finding.
enum InteractionType {
  duplicateTherapy,
  drugInteraction,
  foodSpacing,
}

/// Represents an alert emitted by the offline drug interaction guard.
class DrugInteractionAlert {
  final InteractionSeverity severity;
  final InteractionType type;
  final String title;
  final String description;
  final String candidateMedicationName;
  final String? conflictingMedicationName;
  final String recommendation;
  final String? ruleId;

  const DrugInteractionAlert({
    required this.severity,
    required this.type,
    required this.title,
    required this.description,
    required this.candidateMedicationName,
    this.conflictingMedicationName,
    required this.recommendation,
    this.ruleId,
  });

  bool get isSevere => severity == InteractionSeverity.severe;
  bool get isModerate => severity == InteractionSeverity.moderate;
  bool get isTimingTip => severity == InteractionSeverity.timingTip;

  String get badgeText => switch (severity) {
        InteractionSeverity.severe => 'Severe Risk',
        InteractionSeverity.moderate => 'Duplicate / Moderate',
        InteractionSeverity.timingTip => 'Timing & Food Tip',
      };

  Color get badgeColor => switch (severity) {
        InteractionSeverity.severe => const Color(0xFFEF4444),
        InteractionSeverity.moderate => const Color(0xFFF59E0B),
        InteractionSeverity.timingTip => const Color(0xFF2563EB),
      };

  Color get badgeBgColor => switch (severity) {
        InteractionSeverity.severe => const Color(0xFFFEF2F2),
        InteractionSeverity.moderate => const Color(0xFFFFFBEB),
        InteractionSeverity.timingTip => const Color(0xFFEFF6FF),
      };

  IconData get icon => switch (severity) {
        InteractionSeverity.severe => Icons.warning_rounded,
        InteractionSeverity.moderate => Icons.error_outline_rounded,
        InteractionSeverity.timingTip => Icons.restaurant_rounded,
      };

  static const String disclaimer =
      'Informational check only — always verify with your pharmacist or doctor.';
}
