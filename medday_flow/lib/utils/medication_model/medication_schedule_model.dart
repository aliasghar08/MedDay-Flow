import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:medday_flow/models/tapering_model.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:flutter/material.dart';

class MedicationSchedule {
  final String scheduleId;
  final Medication medication;
  final DateTime startDate;
  final DateTime? endDate;
  final MedicationFrequency frequency;
  final List<TimeOfDay> timesPerDay;
  final List<int> daysOfWeek; // 0-6 for Monday-Sunday
  final List<DateTime> specificDates;
  final String? instructions;
  final int reminderMinutesBefore;
  final DateTime createdAt;
  final String? linkedTaskId;
  final String? linkedTaskTitle;
  final int triggerOffsetMinutes;
  final List<TaperingStep>? taperingSteps;

  // Smart PRN ("As-Needed") Guardrails
  final double? minHoursBetweenDoses;
  final double? maxDailyDoseAmount;

  MedicationSchedule({
    String? scheduleId,
    required this.medication,
    required this.startDate,
    this.endDate,
    this.frequency = MedicationFrequency.daily,
    this.timesPerDay = const [],
    this.daysOfWeek = const [],
    this.specificDates = const [],
    this.instructions,
    this.reminderMinutesBefore = 15,
    DateTime? createdAt,
    this.linkedTaskId,
    this.linkedTaskTitle,
    this.triggerOffsetMinutes = 0,
    this.taperingSteps,
    this.minHoursBetweenDoses,
    this.maxDailyDoseAmount,
  })  : scheduleId =
            scheduleId ?? 'sched_${DateTime.now().millisecondsSinceEpoch}',
        createdAt = createdAt ?? DateTime.now();

  bool get isHabitStacked => linkedTaskId != null && linkedTaskId!.isNotEmpty;
  bool get isTapering => taperingSteps != null && taperingSteps!.isNotEmpty;

  TaperingStep? getActiveTaperingStep(DateTime date) {
    if (!isTapering) return null;
    final norm = DateTime(date.year, date.month, date.day);
    for (final step in taperingSteps!) {
      if (step.containsDate(norm)) return step;
    }
    return null;
  }

  bool isTaperingCompleted(DateTime date) {
    if (!isTapering) return false;
    final norm = DateTime(date.year, date.month, date.day);
    DateTime maxEnd = taperingSteps!.first.endDate;
    for (final s in taperingSteps!) {
      if (s.endDate.isAfter(maxEnd)) maxEnd = s.endDate;
    }
    final maxEndNorm = DateTime(maxEnd.year, maxEnd.month, maxEnd.day);
    return norm.isAfter(maxEndNorm);
  }

  MedicationSchedule copyWith({
    String? scheduleId,
    Medication? medication,
    DateTime? startDate,
    DateTime? endDate,
    bool clearEndDate = false,
    MedicationFrequency? frequency,
    List<TimeOfDay>? timesPerDay,
    List<int>? daysOfWeek,
    List<DateTime>? specificDates,
    String? instructions,
    int? reminderMinutesBefore,
    DateTime? createdAt,
    String? linkedTaskId,
    String? linkedTaskTitle,
    int? triggerOffsetMinutes,
    List<TaperingStep>? taperingSteps,
    double? minHoursBetweenDoses,
    double? maxDailyDoseAmount,
    bool clearPrnGuardrails = false,
  }) {
    return MedicationSchedule(
      scheduleId: scheduleId ?? this.scheduleId,
      medication: medication ?? this.medication,
      startDate: startDate ?? this.startDate,
      endDate: clearEndDate ? null : (endDate ?? this.endDate),
      frequency: frequency ?? this.frequency,
      timesPerDay: timesPerDay ?? this.timesPerDay,
      daysOfWeek: daysOfWeek ?? this.daysOfWeek,
      specificDates: specificDates ?? this.specificDates,
      instructions: instructions ?? this.instructions,
      reminderMinutesBefore:
          reminderMinutesBefore ?? this.reminderMinutesBefore,
      createdAt: createdAt ?? this.createdAt,
      linkedTaskId: linkedTaskId ?? this.linkedTaskId,
      linkedTaskTitle: linkedTaskTitle ?? this.linkedTaskTitle,
      triggerOffsetMinutes: triggerOffsetMinutes ?? this.triggerOffsetMinutes,
      taperingSteps: taperingSteps ?? this.taperingSteps,
      minHoursBetweenDoses: clearPrnGuardrails
          ? null
          : (minHoursBetweenDoses ?? this.minHoursBetweenDoses),
      maxDailyDoseAmount: clearPrnGuardrails
          ? null
          : (maxDailyDoseAmount ?? this.maxDailyDoseAmount),
    );
  }

  List<MedicationIntake> generateIntakesForDate(DateTime date) {
    final List<MedicationIntake> intakes = [];

    // Normalize dates for comparison (remove time component)
    final normalizedDate = DateTime(date.year, date.month, date.day);
    final normalizedStartDate = DateTime(
      startDate.year,
      startDate.month,
      startDate.day,
    );
    final normalizedEndDate =
        endDate != null
            ? DateTime(endDate!.year, endDate!.month, endDate!.day)
            : null;

    // Check if date is within schedule range
    if (normalizedDate.isBefore(normalizedStartDate) ||
        (normalizedEndDate != null &&
            normalizedDate.isAfter(normalizedEndDate))) {
      return intakes;
    }

    // Check if date matches the schedule frequency
    if (!_isDateApplicable(date)) {
      return intakes;
    }

    // If schedule is a tapering/titration schedule, resolve the active step
    final activeStep = getActiveTaperingStep(date);
    if (isTapering && activeStep == null) {
      return intakes;
    }

    // Generate intakes for each time of day
    for (final time in timesPerDay) {
      // If time is before circadian cutoff (e.g. 1:00 AM), it occurs on the calendar morning following this logical day
      final targetDate = (time.hour < MedicationIntake.defaultCircadianCutoffHour)
          ? normalizedDate.add(const Duration(days: 1))
          : normalizedDate;

      final scheduledTime = DateTime(
        targetDate.year,
        targetDate.month,
        targetDate.day,
        time.hour,
        time.minute,
      );

      final intakeId = MedicationIntake.generateIntakeId(scheduleId, scheduledTime);

      final intake = MedicationIntake(
        intakeId: intakeId,
        schedule: this,
        scheduledTime: scheduledTime,
        status: IntakeStatus.pending,
        dosageTaken: activeStep?.dosageAmount,
        notes: activeStep?.label,
      );

      intakes.add(intake);
    }

    return intakes;
  }

  bool _isDateApplicable(DateTime date) {
    switch (frequency) {
      case MedicationFrequency.daily:
        return true;
      case MedicationFrequency.weekly:
        // DateTime.weekday: Monday is 1, Sunday is 7.
        // We use 0 for Monday to 6 for Sunday.
        return daysOfWeek.contains(date.weekday - 1);
      case MedicationFrequency.monthly:
        return date.day == startDate.day;
      case MedicationFrequency.asNeeded:
        return false;
      case MedicationFrequency.custom:
        return specificDates.any(
          (specificDate) =>
              specificDate.year == date.year &&
              specificDate.month == date.month &&
              specificDate.day == date.day,
        );
    }
  }

  List<MedicationIntake> generateIntakesForDateRange(
    DateTime rangeStart,
    DateTime rangeEnd,
  ) {
    final List<MedicationIntake> intakes = [];
    DateTime currentDate = DateTime(
      rangeStart.year,
      rangeStart.month,
      rangeStart.day,
    );
    final lastDate = DateTime(rangeEnd.year, rangeEnd.month, rangeEnd.day);

    while (!currentDate.isAfter(lastDate)) {
      intakes.addAll(generateIntakesForDate(currentDate));
      currentDate = currentDate.add(const Duration(days: 1));
    }

    return intakes;
  }

  Map<String, dynamic> toMap() {
    return {
      'scheduleId': scheduleId,
      'medicationId': medication.medicationId,
      'medication': medication.toMap(),
      'startDate': Timestamp.fromDate(startDate.toUtc()),
      'endDate': endDate != null ? Timestamp.fromDate(endDate!.toUtc()) : null,
      'frequency': frequency.name,
      'timesPerDay':
          timesPerDay.map((time) => {'hour': time.hour, 'minute': time.minute}).toList(),
      'daysOfWeek': daysOfWeek,
      'specificDates':
          specificDates.map((date) => Timestamp.fromDate(date.toUtc())).toList(),
      'instructions': instructions,
      'reminderMinutesBefore': reminderMinutesBefore,
      'createdAt': Timestamp.fromDate(createdAt.toUtc()),
      'linkedTaskId': linkedTaskId,
      'linkedTaskTitle': linkedTaskTitle,
      'triggerOffsetMinutes': triggerOffsetMinutes,
      'taperingSteps': taperingSteps?.map((s) => s.toMap()).toList(),
      if (minHoursBetweenDoses != null)
        'minHoursBetweenDoses': minHoursBetweenDoses,
      if (maxDailyDoseAmount != null) 'maxDailyDoseAmount': maxDailyDoseAmount,
    };
  }

  factory MedicationSchedule.fromMap(Map<String, dynamic> map, [String? docId, Medication? fallbackMedication]) {
    DateTime parseDate(dynamic value, [DateTime? defaultVal]) {
      if (value is int) return DateTime.fromMillisecondsSinceEpoch(value).toLocal();
      if (value is Timestamp) return value.toDate().toLocal();
      if (value is String) return (DateTime.tryParse(value) ?? (defaultVal ?? DateTime.now())).toLocal();
      return (defaultVal ?? DateTime.now()).toLocal();
    }

    List<TimeOfDay> parseTimes(dynamic rawList) {
      if (rawList is! List) return [];
      final List<TimeOfDay> results = [];
      for (final item in rawList) {
        if (item is Map) {
          final h = (item['hour'] as num?)?.toInt() ?? 0;
          final m = (item['minute'] as num?)?.toInt() ?? 0;
          results.add(TimeOfDay(hour: h, minute: m));
        } else if (item is String) {
          final parts = item.split(':');
          if (parts.length == 2) {
            results.add(
              TimeOfDay(
                hour: int.tryParse(parts[0]) ?? 0,
                minute: int.tryParse(parts[1]) ?? 0,
              ),
            );
          }
        }
      }
      return results;
    }

    List<int> parseDays(dynamic rawList) {
      if (rawList is! List) return [];
      return rawList.map((e) => (e as num).toInt()).toList();
    }

    List<DateTime> parseSpecificDates(dynamic rawList) {
      if (rawList is! List) return [];
      final List<DateTime> results = [];
      for (final item in rawList) {
        if (item is int) results.add(DateTime.fromMillisecondsSinceEpoch(item));
        if (item is Timestamp) results.add(item.toDate());
        if (item is String) {
          final dt = DateTime.tryParse(item);
          if (dt != null) results.add(dt);
        }
      }
      return results;
    }

    Medication med;
    if (map['medication'] is Map<String, dynamic>) {
      med = Medication.fromMap(map['medication'] as Map<String, dynamic>);
    } else if (fallbackMedication != null) {
      med = fallbackMedication;
    } else {
      med = Medication(
        medicationId: map['medicationId'] ?? 'unknown',
        name: map['medicationName'] ?? 'Medication',
        dosage: (map['dosage'] as num?)?.toDouble() ?? 0.0,
        unit: DosageUnit.tablet,
      );
    }

    List<TaperingStep>? parseTaperingSteps(dynamic rawList) {
      if (rawList is! List) return null;
      final List<TaperingStep> results = [];
      for (final item in rawList) {
        if (item is Map<String, dynamic>) {
          results.add(TaperingStep.fromMap(item));
        } else if (item is Map) {
          results.add(TaperingStep.fromMap(Map<String, dynamic>.from(item)));
        }
      }
      return results.isEmpty ? null : results;
    }

    return MedicationSchedule(
      scheduleId: docId ?? map['scheduleId'] ?? 'sched_${DateTime.now().millisecondsSinceEpoch}',
      medication: med,
      startDate: parseDate(map['startDate']),
      endDate: map['endDate'] != null ? parseDate(map['endDate']) : null,
      frequency: MedicationFrequency.values.firstWhere(
        (e) => e.name == map['frequency'],
        orElse: () => MedicationFrequency.daily,
      ),
      timesPerDay: parseTimes(map['timesPerDay']),
      daysOfWeek: parseDays(map['daysOfWeek']),
      specificDates: parseSpecificDates(map['specificDates']),
      instructions: map['instructions'],
      reminderMinutesBefore: map['reminderMinutesBefore'] ?? 15,
      createdAt: parseDate(map['createdAt']),
      linkedTaskId: map['linkedTaskId'] as String?,
      linkedTaskTitle: map['linkedTaskTitle'] as String?,
      triggerOffsetMinutes: (map['triggerOffsetMinutes'] as num?)?.toInt() ?? 0,
      taperingSteps: parseTaperingSteps(map['taperingSteps']),
      minHoursBetweenDoses:
          (map['minHoursBetweenDoses'] as num?)?.toDouble(),
      maxDailyDoseAmount: (map['maxDailyDoseAmount'] as num?)?.toDouble(),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MedicationSchedule && other.scheduleId == scheduleId;
  }

  @override
  int get hashCode => scheduleId.hashCode;
}

/// Classifies an edit to an existing [Medication] + [MedicationSchedule] into
/// two independent propagation scopes:
/// - [hasIntrinsicMedicineChanges]: identity/appearance/instructions that
///   propagate globally and automatically across all historical & future logs.
/// - [hasTimingOrDosageChanges]: schedule timing/dosage/tapering changes that
///   immediately update today's upcoming & future doses, and optionally prompt
///   whether to update today's previous doses.
class MedicationEditDiff {
  final bool hasIntrinsicMedicineChanges;
  final bool hasTimingOrDosageChanges;
  final bool hasDosageChange;
  final bool hasTimeChange;

  const MedicationEditDiff({
    required this.hasIntrinsicMedicineChanges,
    required this.hasTimingOrDosageChanges,
    this.hasDosageChange = false,
    this.hasTimeChange = false,
  });

  bool get hasAnyChange =>
      hasIntrinsicMedicineChanges || hasTimingOrDosageChanges;

  factory MedicationEditDiff.compare({
    required Medication oldMedication,
    required Medication newMedication,
    required MedicationSchedule oldSchedule,
    required MedicationSchedule newSchedule,
  }) {
    final bool intrinsicChanged =
        oldMedication.name.trim() != newMedication.name.trim() ||
        (oldMedication.formula ?? '').trim() !=
            (newMedication.formula ?? '').trim() ||
        (oldMedication.medicationClass ?? '').trim() !=
            (newMedication.medicationClass ?? '').trim() ||
        oldMedication.shape != newMedication.shape ||
        oldMedication.color.toUpperCase() != newMedication.color.toUpperCase() ||
        (oldMedication.secondaryColor ?? '').toUpperCase() !=
            (newMedication.secondaryColor ?? '').toUpperCase() ||
        (oldMedication.description ?? '').trim() !=
            (newMedication.description ?? '').trim() ||
        (oldSchedule.instructions ?? '').trim() !=
            (newSchedule.instructions ?? '').trim() ||
        (oldMedication.pharmacyName ?? '').trim() !=
            (newMedication.pharmacyName ?? '').trim() ||
        (oldMedication.rxNumber ?? '').trim() !=
            (newMedication.rxNumber ?? '').trim() ||
        (oldMedication.pharmacyPhone ?? '').trim() !=
            (newMedication.pharmacyPhone ?? '').trim() ||
        oldMedication.icon != newMedication.icon ||
        !_sameDay(
          oldMedication.prescriptionExpiryDate,
          newMedication.prescriptionExpiryDate,
        );

    final bool dosageChanged =
        (oldMedication.dosage - newMedication.dosage).abs() > 1e-6 ||
        oldMedication.unit != newMedication.unit;

    final bool timesChanged =
        !_sameTimes(oldSchedule.timesPerDay, newSchedule.timesPerDay);

    final bool scheduleChanged =
        dosageChanged ||
        timesChanged ||
        oldSchedule.frequency != newSchedule.frequency ||
        !_sameIntSet(oldSchedule.daysOfWeek, newSchedule.daysOfWeek) ||
        !_sameDateList(oldSchedule.specificDates, newSchedule.specificDates) ||
        !_sameTaperingSteps(
          oldSchedule.taperingSteps,
          newSchedule.taperingSteps,
        ) ||
        (oldSchedule.linkedTaskId ?? oldMedication.linkedTaskId ?? '') !=
            (newSchedule.linkedTaskId ?? newMedication.linkedTaskId ?? '') ||
        oldSchedule.triggerOffsetMinutes != newSchedule.triggerOffsetMinutes ||
        oldMedication.triggerOffsetMinutes !=
            newMedication.triggerOffsetMinutes ||
        !_sameDay(oldSchedule.startDate, newSchedule.startDate) ||
        !_sameDay(oldSchedule.endDate, newSchedule.endDate) ||
        oldSchedule.reminderMinutesBefore !=
            newSchedule.reminderMinutesBefore ||
        oldSchedule.minHoursBetweenDoses != newSchedule.minHoursBetweenDoses ||
        oldSchedule.maxDailyDoseAmount != newSchedule.maxDailyDoseAmount;

    return MedicationEditDiff(
      hasIntrinsicMedicineChanges: intrinsicChanged,
      hasTimingOrDosageChanges: scheduleChanged,
      hasDosageChange: dosageChanged,
      hasTimeChange: timesChanged,
    );
  }

  static bool _sameDay(DateTime? a, DateTime? b) {
    if (a == null && b == null) return true;
    if (a == null || b == null) return false;
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  static bool _sameTimes(List<TimeOfDay> a, List<TimeOfDay> b) {
    if (a.length != b.length) return false;
    final aMins = a.map((t) => t.hour * 60 + t.minute).toList()..sort();
    final bMins = b.map((t) => t.hour * 60 + t.minute).toList()..sort();
    for (int i = 0; i < aMins.length; i++) {
      if (aMins[i] != bMins[i]) return false;
    }
    return true;
  }

  static bool _sameIntSet(List<int> a, List<int> b) {
    final sa = a.toSet();
    final sb = b.toSet();
    return sa.length == sb.length && sa.containsAll(sb);
  }

  static bool _sameDateList(List<DateTime> a, List<DateTime> b) {
    if (a.length != b.length) return false;
    final normA = a.map((d) => DateTime(d.year, d.month, d.day)).toSet();
    final normB = b.map((d) => DateTime(d.year, d.month, d.day)).toSet();
    return normA.length == normB.length && normA.containsAll(normB);
  }

  static bool _sameTaperingSteps(
    List<TaperingStep>? a,
    List<TaperingStep>? b,
  ) {
    final listA = a ?? const <TaperingStep>[];
    final listB = b ?? const <TaperingStep>[];
    if (listA.length != listB.length) return false;
    for (int i = 0; i < listA.length; i++) {
      final sa = listA[i];
      final sb = listB[i];
      if (sa.stepNumber != sb.stepNumber ||
          !_sameDay(sa.startDate, sb.startDate) ||
          !_sameDay(sa.endDate, sb.endDate) ||
          (sa.dosageAmount - sb.dosageAmount).abs() > 1e-6 ||
          sa.dosesPerDay != sb.dosesPerDay ||
          sa.label != sb.label) {
        return false;
      }
    }
    return true;
  }
}
