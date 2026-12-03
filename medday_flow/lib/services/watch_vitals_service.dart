import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';

/// Biometric metric types supported across all smartwatches (Apple Watch,
/// CO-FIT, Da Fit, FitCloudPro, GloryFit, VeryFit, Amazfit/Zepp, Galaxy Watch,
/// Pixel Watch / Wear OS, Garmin, Fitbit, Xiaomi, Huawei, Withings) and manual logging.
enum VitalMetricType {
  steps,
  heartRate,
  restingHeartRate,
  hrv,
  bloodPressure,
  spo2,
  activeCalories,
  sleep,
}

/// Autonomic stress load classification derived from HRV & Resting HR.
enum AutonomicStressCategory {
  unknown,
  lowStress,
  mildLoad,
  moderateStress,
  highStrain,
}

extension AutonomicStressCategoryX on AutonomicStressCategory {
  String get label {
    switch (this) {
      case AutonomicStressCategory.lowStress:
        return 'Low Stress';
      case AutonomicStressCategory.mildLoad:
        return 'Mild Load';
      case AutonomicStressCategory.moderateStress:
        return 'Moderate';
      case AutonomicStressCategory.highStrain:
        return 'High Strain';
      case AutonomicStressCategory.unknown:
        return 'Not Recorded';
    }
  }

  int get badgeColorValue {
    switch (this) {
      case AutonomicStressCategory.lowStress:
        return 0xFF16A34A;
      case AutonomicStressCategory.mildLoad:
        return 0xFF0284C7;
      case AutonomicStressCategory.moderateStress:
        return 0xFFD97706;
      case AutonomicStressCategory.highStrain:
        return 0xFFDC2626;
      case AutonomicStressCategory.unknown:
        return 0xFF64748B;
    }
  }
}

/// AHA/ACC clinical blood pressure classification.
enum BpClinicalCategory {
  unknown,
  normal,
  elevated,
  stage1,
  stage2,
  crisis,
}

extension BpClinicalCategoryX on BpClinicalCategory {
  String get label {
    switch (this) {
      case BpClinicalCategory.normal:
        return 'Normal';
      case BpClinicalCategory.elevated:
        return 'Elevated';
      case BpClinicalCategory.stage1:
        return 'Stage 1 High';
      case BpClinicalCategory.stage2:
        return 'Stage 2 High';
      case BpClinicalCategory.crisis:
        return 'Hypertensive Crisis';
      case BpClinicalCategory.unknown:
        return 'Not Recorded';
    }
  }

  int get badgeColorValue {
    switch (this) {
      case BpClinicalCategory.normal:
        return 0xFF16A34A;
      case BpClinicalCategory.elevated:
        return 0xFFD97706;
      case BpClinicalCategory.stage1:
        return 0xFFEA580C;
      case BpClinicalCategory.stage2:
      case BpClinicalCategory.crisis:
        return 0xFFDC2626;
      case BpClinicalCategory.unknown:
        return 0xFF64748B;
    }
  }
}

/// Individual Systolic or Diastolic AHA/ACC clinical classification.
enum BpComponentCategory {
  unknown,
  normal,
  elevated,
  highStage1,
  highStage2,
}

extension BpComponentCategoryX on BpComponentCategory {
  String get label {
    switch (this) {
      case BpComponentCategory.normal:
        return 'Normal';
      case BpComponentCategory.elevated:
        return 'Elevated';
      case BpComponentCategory.highStage1:
        return 'High Stage 1';
      case BpComponentCategory.highStage2:
        return 'High Stage 2';
      case BpComponentCategory.unknown:
        return 'Not Recorded';
    }
  }

  String get shortLabel {
    switch (this) {
      case BpComponentCategory.normal:
        return 'Normal';
      case BpComponentCategory.elevated:
        return 'Elevated';
      case BpComponentCategory.highStage1:
      case BpComponentCategory.highStage2:
        return 'High';
      case BpComponentCategory.unknown:
        return '—';
    }
  }

  int get badgeColorValue {
    switch (this) {
      case BpComponentCategory.normal:
        return 0xFF16A34A;
      case BpComponentCategory.elevated:
        return 0xFFD97706;
      case BpComponentCategory.highStage1:
        return 0xFFEA580C;
      case BpComponentCategory.highStage2:
        return 0xFFDC2626;
      case BpComponentCategory.unknown:
        return 0xFF64748B;
    }
  }
}

/// Immutable snapshot of watch-synced and manually logged biometric vitals.
class WatchVitalsSnapshot {
  final String connectedSourceName;
  final Set<VitalMetricType> supportedMetrics;
  final int steps;
  final int stepGoal;
  final double? latestHeartRate;
  final double? restingHeartRate;
  final double? minHeartRate;
  final double? maxHeartRate;
  final double? hrvMs;
  final DateTime? hrvTimestamp;
  final String? hrvSource;
  final int? systolicBp;
  final DateTime? systolicTimestamp;
  final String? systolicSource;
  final int? diastolicBp;
  final DateTime? diastolicTimestamp;
  final String? diastolicSource;
  final DateTime? bpTimestamp;
  final double? spo2Percent;
  final double activeCalories;
  final double? sleepHours;
  final DateTime lastUpdated;

  const WatchVitalsSnapshot({
    this.connectedSourceName = 'Phone / Manual',
    this.supportedMetrics = const <VitalMetricType>{},
    this.steps = 0,
    this.stepGoal = 8000,
    this.latestHeartRate,
    this.restingHeartRate,
    this.minHeartRate,
    this.maxHeartRate,
    this.hrvMs,
    this.hrvTimestamp,
    this.hrvSource,
    this.systolicBp,
    this.systolicTimestamp,
    this.systolicSource,
    this.diastolicBp,
    this.diastolicTimestamp,
    this.diastolicSource,
    this.bpTimestamp,
    this.spo2Percent,
    this.activeCalories = 0.0,
    this.sleepHours,
    required this.lastUpdated,
  });

  factory WatchVitalsSnapshot.empty({int stepGoal = 8000}) {
    return WatchVitalsSnapshot(
      stepGoal: stepGoal,
      lastUpdated: DateTime.now(),
    );
  }

  /// Classifies blood pressure using AHA/ACC clinical thresholds.
  static BpClinicalCategory classifyBloodPressure(int? systolic, int? diastolic) {
    if (systolic == null || diastolic == null || systolic <= 0 || diastolic <= 0) {
      return BpClinicalCategory.unknown;
    }
    if (systolic > 180 || diastolic > 120) {
      return BpClinicalCategory.crisis;
    }
    if (systolic >= 140 || diastolic >= 90) {
      return BpClinicalCategory.stage2;
    }
    if (systolic >= 130 || diastolic >= 80) {
      return BpClinicalCategory.stage1;
    }
    if (systolic >= 120 && diastolic < 80) {
      return BpClinicalCategory.elevated;
    }
    return BpClinicalCategory.normal;
  }

  /// Individual Systolic classification (Normal <120, Elevated 120-129, Stage 1 130-139, Stage 2 >=140).
  static BpComponentCategory classifySystolic(int? systolic) {
    if (systolic == null || systolic <= 0) return BpComponentCategory.unknown;
    if (systolic >= 140) return BpComponentCategory.highStage2;
    if (systolic >= 130) return BpComponentCategory.highStage1;
    if (systolic >= 120) return BpComponentCategory.elevated;
    return BpComponentCategory.normal;
  }

  /// Individual Diastolic classification (Normal <80, Stage 1 80-89, Stage 2 >=90).
  static BpComponentCategory classifyDiastolic(int? diastolic) {
    if (diastolic == null || diastolic <= 0) return BpComponentCategory.unknown;
    if (diastolic >= 90) return BpComponentCategory.highStage2;
    if (diastolic >= 80) return BpComponentCategory.highStage1;
    return BpComponentCategory.normal;
  }

  BpClinicalCategory get bpCategory => classifyBloodPressure(systolicBp, diastolicBp);
  BpComponentCategory get systolicCategory => classifySystolic(systolicBp);
  BpComponentCategory get diastolicCategory => classifyDiastolic(diastolicBp);

  /// Pulse Pressure = SYS - DIA (mmHg).
  int? get pulsePressure {
    if (systolicBp == null ||
        diastolicBp == null ||
        systolicBp! <= 0 ||
        diastolicBp! <= 0) {
      return null;
    }
    return systolicBp! - diastolicBp!;
  }

  /// Mean Arterial Pressure (MAP) = DIA + 1/3 * (SYS - DIA) rounded (mmHg).
  int? get meanArterialPressure {
    final pp = pulsePressure;
    if (pp == null || diastolicBp == null) return null;
    return (diastolicBp! + (pp / 3.0)).round();
  }

  /// Normalizes raw HealthKit / Health Connect source names into user-friendly
  /// universal smartwatch labels across all major wearable ecosystems.
  static String normalizeWatchSource(String? rawName) {
    final trimmed = rawName?.trim() ?? '';
    if (trimmed.isEmpty) return 'Phone / Manual';
    final lower = trimmed.toLowerCase();
    if (lower.contains('apple watch') || lower == 'watch') {
      return 'Apple Watch';
    }
    if (lower.contains('co-fit') ||
        lower.contains('cofit') ||
        lower.contains('codingiot')) {
      return 'CO-FIT';
    }
    if (lower.contains('da fit') ||
        lower.contains('dafit') ||
        lower.contains('crrepa')) {
      return 'Da Fit';
    }
    if (lower.contains('fitcloud')) return 'FitCloudPro';
    if (lower.contains('gloryfit') || lower.contains('glory fit')) {
      return 'GloryFit';
    }
    if (lower.contains('veryfit') || lower.contains('very fit')) {
      return 'VeryFit';
    }
    if (lower.contains('hband') || lower.contains('h band')) {
      return 'H Band';
    }
    if (lower.contains('zepp') ||
        lower.contains('amazfit') ||
        lower.contains('huami')) {
      return 'Amazfit / Zepp';
    }
    if (lower.contains('shealth') ||
        lower.contains('samsung') ||
        lower.contains('galaxy watch')) {
      return 'Samsung Galaxy Watch';
    }
    if (lower.contains('wear') ||
        lower.contains('pixel watch') ||
        lower.contains('google fit')) {
      return 'Wear OS';
    }
    if (lower.contains('xiaomi') ||
        lower.contains('mi fitness') ||
        lower.contains('mifit')) {
      return 'Xiaomi Mi Fitness';
    }
    if (lower.contains('huawei')) return 'Huawei Health';
    if (lower.contains('garmin')) return 'Garmin Connect';
    if (lower.contains('fitbit')) return 'Fitbit';
    if (lower.contains('withings')) return 'Withings';
    return trimmed;
  }

  static VitalMetricType? metricFromKey(String raw) {
    switch (raw) {
      case 'steps':
        return VitalMetricType.steps;
      case 'heartRate':
        return VitalMetricType.heartRate;
      case 'restingHeartRate':
        return VitalMetricType.restingHeartRate;
      case 'hrv':
        return VitalMetricType.hrv;
      case 'bloodPressure':
        return VitalMetricType.bloodPressure;
      case 'spo2':
        return VitalMetricType.spo2;
      case 'activeCalories':
        return VitalMetricType.activeCalories;
      case 'sleep':
        return VitalMetricType.sleep;
      default:
        return null;
    }
  }

  static String metricToKey(VitalMetricType metric) {
    switch (metric) {
      case VitalMetricType.steps:
        return 'steps';
      case VitalMetricType.heartRate:
        return 'heartRate';
      case VitalMetricType.restingHeartRate:
        return 'restingHeartRate';
      case VitalMetricType.hrv:
        return 'hrv';
      case VitalMetricType.bloodPressure:
        return 'bloodPressure';
      case VitalMetricType.spo2:
        return 'spo2';
      case VitalMetricType.activeCalories:
        return 'activeCalories';
      case VitalMetricType.sleep:
        return 'sleep';
    }
  }

  bool supports(VitalMetricType metric) => supportedMetrics.contains(metric);

  bool get isWatchSource {
    final lower = connectedSourceName.toLowerCase();
    return lower != 'phone / manual' && lower != 'health connect';
  }

  WatchVitalsSnapshot copyWith({
    String? connectedSourceName,
    Set<VitalMetricType>? supportedMetrics,
    int? steps,
    int? stepGoal,
    double? latestHeartRate,
    double? restingHeartRate,
    double? minHeartRate,
    double? maxHeartRate,
    double? hrvMs,
    DateTime? hrvTimestamp,
    String? hrvSource,
    int? systolicBp,
    DateTime? systolicTimestamp,
    String? systolicSource,
    int? diastolicBp,
    DateTime? diastolicTimestamp,
    String? diastolicSource,
    DateTime? bpTimestamp,
    double? spo2Percent,
    double? activeCalories,
    double? sleepHours,
    DateTime? lastUpdated,
  }) {
    return WatchVitalsSnapshot(
      connectedSourceName: connectedSourceName ?? this.connectedSourceName,
      supportedMetrics: supportedMetrics ?? this.supportedMetrics,
      steps: steps ?? this.steps,
      stepGoal: stepGoal ?? this.stepGoal,
      latestHeartRate: latestHeartRate ?? this.latestHeartRate,
      restingHeartRate: restingHeartRate ?? this.restingHeartRate,
      minHeartRate: minHeartRate ?? this.minHeartRate,
      maxHeartRate: maxHeartRate ?? this.maxHeartRate,
      hrvMs: hrvMs ?? this.hrvMs,
      hrvTimestamp: hrvTimestamp ?? this.hrvTimestamp,
      hrvSource: hrvSource ?? this.hrvSource,
      systolicBp: systolicBp ?? this.systolicBp,
      systolicTimestamp: systolicTimestamp ?? this.systolicTimestamp,
      systolicSource: systolicSource ?? this.systolicSource,
      diastolicBp: diastolicBp ?? this.diastolicBp,
      diastolicTimestamp: diastolicTimestamp ?? this.diastolicTimestamp,
      diastolicSource: diastolicSource ?? this.diastolicSource,
      bpTimestamp: bpTimestamp ?? this.bpTimestamp,
      spo2Percent: spo2Percent ?? this.spo2Percent,
      activeCalories: activeCalories ?? this.activeCalories,
      sleepHours: sleepHours ?? this.sleepHours,
      lastUpdated: lastUpdated ?? this.lastUpdated,
    );
  }

  factory WatchVitalsSnapshot.fromMap(Map<dynamic, dynamic> map, {int stepGoal = 8000}) {
    final rawCaps = map['supportedCapabilities'] as List<dynamic>? ?? const [];
    final parsedCaps = <VitalMetricType>{};
    for (final cap in rawCaps) {
      final metric = metricFromKey(cap.toString());
      if (metric != null) parsedCaps.add(metric);
    }

    final stepsVal = (map['steps'] as num?)?.toInt() ?? 0;
    final calVal = (map['activeCalories'] as num?)?.toDouble() ?? 0.0;
    final hrVal = (map['latestHeartRate'] as num?)?.toDouble();
    final rhrVal = (map['restingHeartRate'] as num?)?.toDouble();
    final hrvVal = (map['hrvMs'] as num?)?.toDouble();
    final sysVal = (map['systolicBp'] as num?)?.toInt();
    final diaVal = (map['diastolicBp'] as num?)?.toInt();
    final spo2Val = (map['spo2Percent'] as num?)?.toDouble();
    final sleepVal = (map['sleepHours'] as num?)?.toDouble();

    if (stepsVal > 0) parsedCaps.add(VitalMetricType.steps);
    if (calVal > 0) parsedCaps.add(VitalMetricType.activeCalories);
    if (hrVal != null && hrVal > 0) parsedCaps.add(VitalMetricType.heartRate);
    if (rhrVal != null && rhrVal > 0) parsedCaps.add(VitalMetricType.restingHeartRate);
    if (hrvVal != null && hrvVal > 0) parsedCaps.add(VitalMetricType.hrv);
    if ((sysVal != null && sysVal > 0) || (diaVal != null && diaVal > 0)) {
      parsedCaps.add(VitalMetricType.bloodPressure);
    }
    if (spo2Val != null && spo2Val > 0) parsedCaps.add(VitalMetricType.spo2);
    if (sleepVal != null && sleepVal > 0) parsedCaps.add(VitalMetricType.sleep);

    final sysMs = (map['systolicTimestamp'] as num?)?.toInt();
    final diaMs = (map['diastolicTimestamp'] as num?)?.toInt();
    final bpMs = (map['bpTimestampMs'] as num?)?.toInt() ??
        (map['bpTimestamp'] as num?)?.toInt() ??
        sysMs ??
        diaMs;
    final updatedMs = (map['lastUpdatedMs'] as num?)?.toInt();
    final rawSysSrc = map['systolicSource']?.toString();
    final rawDiaSrc = map['diastolicSource']?.toString();
    final rawHrvSrc = map['hrvSource']?.toString();
    DateTime? parsedHrvTs;
    final rawHrvTs = map['hrvTimestamp'];
    if (rawHrvTs is num) {
      parsedHrvTs = DateTime.fromMillisecondsSinceEpoch(rawHrvTs.toInt());
    } else if (rawHrvTs is String && rawHrvTs.isNotEmpty) {
      parsedHrvTs = DateTime.tryParse(rawHrvTs)?.toLocal();
    }

    return WatchVitalsSnapshot(
      connectedSourceName: normalizeWatchSource(map['connectedSourceName']?.toString()),
      supportedMetrics: parsedCaps,
      steps: stepsVal,
      stepGoal: (map['stepGoal'] as num?)?.toInt() ?? stepGoal,
      latestHeartRate: hrVal,
      restingHeartRate: rhrVal,
      minHeartRate: (map['minHeartRate'] as num?)?.toDouble(),
      maxHeartRate: (map['maxHeartRate'] as num?)?.toDouble(),
      hrvMs: hrvVal,
      hrvTimestamp: parsedHrvTs,
      hrvSource: rawHrvSrc != null && rawHrvSrc.trim().isNotEmpty
          ? normalizeWatchSource(rawHrvSrc)
          : null,
      systolicBp: sysVal,
      systolicTimestamp: sysMs != null ? DateTime.fromMillisecondsSinceEpoch(sysMs) : null,
      systolicSource: rawSysSrc != null && rawSysSrc.trim().isNotEmpty
          ? normalizeWatchSource(rawSysSrc)
          : null,
      diastolicBp: diaVal,
      diastolicTimestamp: diaMs != null ? DateTime.fromMillisecondsSinceEpoch(diaMs) : null,
      diastolicSource: rawDiaSrc != null && rawDiaSrc.trim().isNotEmpty
          ? normalizeWatchSource(rawDiaSrc)
          : null,
      bpTimestamp: bpMs != null ? DateTime.fromMillisecondsSinceEpoch(bpMs) : null,
      spo2Percent: spo2Val,
      activeCalories: calVal,
      sleepHours: sleepVal,
      lastUpdated: updatedMs != null
          ? DateTime.fromMillisecondsSinceEpoch(updatedMs)
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'connectedSourceName': connectedSourceName,
      'supportedCapabilities': supportedMetrics.map(metricToKey).toList(),
      'steps': steps,
      'stepGoal': stepGoal,
      if (latestHeartRate != null) 'latestHeartRate': latestHeartRate,
      if (restingHeartRate != null) 'restingHeartRate': restingHeartRate,
      if (minHeartRate != null) 'minHeartRate': minHeartRate,
      if (maxHeartRate != null) 'maxHeartRate': maxHeartRate,
      if (hrvMs != null) 'hrvMs': hrvMs,
      if (hrvTimestamp != null) 'hrvTimestamp': hrvTimestamp!.millisecondsSinceEpoch,
      if (hrvSource != null) 'hrvSource': hrvSource,
      if (systolicBp != null) 'systolicBp': systolicBp,
      if (systolicTimestamp != null)
        'systolicTimestamp': systolicTimestamp!.millisecondsSinceEpoch,
      if (systolicSource != null) 'systolicSource': systolicSource,
      if (diastolicBp != null) 'diastolicBp': diastolicBp,
      if (diastolicTimestamp != null)
        'diastolicTimestamp': diastolicTimestamp!.millisecondsSinceEpoch,
      if (diastolicSource != null) 'diastolicSource': diastolicSource,
      if (bpTimestamp != null) 'bpTimestampMs': bpTimestamp!.millisecondsSinceEpoch,
      if (spo2Percent != null) 'spo2Percent': spo2Percent,
      'activeCalories': activeCalories,
      if (sleepHours != null) 'sleepHours': sleepHours,
      'lastUpdatedMs': lastUpdated.millisecondsSinceEpoch,
    };
  }
}

/// Timestamped blood pressure or heart rate reading for history & PDF correlation.
class VitalReadingEntry {
  final String id;
  final VitalMetricType type;
  final int? systolicBp;
  final int? diastolicBp;
  final double? heartRateBpm;
  final double? restingHeartRate;
  final double? hrvMs;
  final double? spo2Percent;
  final String source;
  final DateTime recordedAt;

  const VitalReadingEntry({
    required this.id,
    required this.type,
    this.systolicBp,
    this.diastolicBp,
    this.heartRateBpm,
    this.restingHeartRate,
    this.hrvMs,
    this.spo2Percent,
    required this.source,
    required this.recordedAt,
  });

  BpClinicalCategory get bpCategory =>
      WatchVitalsSnapshot.classifyBloodPressure(systolicBp, diastolicBp);
  BpComponentCategory get systolicCategory =>
      WatchVitalsSnapshot.classifySystolic(systolicBp);
  BpComponentCategory get diastolicCategory =>
      WatchVitalsSnapshot.classifyDiastolic(diastolicBp);

  int? get pulsePressure {
    if (systolicBp == null ||
        diastolicBp == null ||
        systolicBp! <= 0 ||
        diastolicBp! <= 0) {
      return null;
    }
    return systolicBp! - diastolicBp!;
  }

  int? get meanArterialPressure {
    final pp = pulsePressure;
    if (pp == null || diastolicBp == null) return null;
    return (diastolicBp! + (pp / 3.0)).round();
  }

  factory VitalReadingEntry.fromMap(Map<dynamic, dynamic> map) {
    final typeKey = map['type']?.toString() ?? 'bloodPressure';
    return VitalReadingEntry(
      id: map['id']?.toString() ?? '${DateTime.now().millisecondsSinceEpoch}',
      type: WatchVitalsSnapshot.metricFromKey(typeKey) ?? VitalMetricType.bloodPressure,
      systolicBp: (map['systolicBp'] as num?)?.toInt(),
      diastolicBp: (map['diastolicBp'] as num?)?.toInt(),
      heartRateBpm: (map['heartRateBpm'] as num?)?.toDouble(),
      restingHeartRate: (map['restingHeartRate'] as num?)?.toDouble(),
      hrvMs: (map['hrvMs'] as num?)?.toDouble(),
      spo2Percent: (map['spo2Percent'] as num?)?.toDouble(),
      source: map['source']?.toString() ?? 'Manual Entry',
      recordedAt: DateTime.fromMillisecondsSinceEpoch(
        (map['timestamp'] as num?)?.toInt() ??
            (map['recordedAtMs'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'type': WatchVitalsSnapshot.metricToKey(type),
      if (systolicBp != null) 'systolicBp': systolicBp,
      if (diastolicBp != null) 'diastolicBp': diastolicBp,
      if (heartRateBpm != null) 'heartRateBpm': heartRateBpm,
      if (restingHeartRate != null) 'restingHeartRate': restingHeartRate,
      if (hrvMs != null) 'hrvMs': hrvMs,
      if (spo2Percent != null) 'spo2Percent': spo2Percent,
      'source': source,
      'timestamp': recordedAt.millisecondsSinceEpoch,
      'recordedAtMs': recordedAt.millisecondsSinceEpoch,
    };
  }
}

/// Native MethodChannel bridge for biometric vitals across iOS HealthKit
/// (Apple Watch, CO-FIT, Da Fit) and Android Health Connect.
class WatchVitalsService {
  static const MethodChannel _channel = MethodChannel('daily_planner/native_vitals_health');

  final MethodChannel _activeChannel;

  WatchVitalsService({MethodChannel? channel}) : _activeChannel = channel ?? _channel;

  static bool get isSupportedPlatform => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  Future<T?> _invoke<T>(String method, [Object? args]) async {
    if (!isSupportedPlatform && _activeChannel == _channel) {
      return null;
    }
    try {
      return await _activeChannel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('WatchVitalsService.$method platform error: ${e.message}');
      return null;
    } catch (e) {
      debugPrint('WatchVitalsService.$method error: $e');
      return null;
    }
  }

  Future<bool> checkAvailability() async {
    return await _invoke<bool>('checkAvailability') ?? false;
  }

  Future<bool> requestVitalsPermissions() async {
    return await _invoke<bool>('requestVitalsPermissions') ?? false;
  }

  Future<WatchVitalsSnapshot?> fetchWatchVitalsSummary({
    int stepGoal = 8000,
    int? wakingDayStartMs,
  }) async {
    final logicalDay = MedicationIntake.getLogicalDate(DateTime.now());
    final cutoffStart = DateTime(
      logicalDay.year,
      logicalDay.month,
      logicalDay.day,
      MedicationIntake.defaultCircadianCutoffHour,
    );
    final result = await _invoke<Map<dynamic, dynamic>>(
      'fetchWatchVitalsSummary',
      {
        'wakingDayStartMs': wakingDayStartMs ?? cutoffStart.millisecondsSinceEpoch,
      },
    );
    if (result == null) return null;
    return WatchVitalsSnapshot.fromMap(result, stepGoal: stepGoal);
  }

  Future<bool> writeBloodPressure({
    required int systolic,
    required int diastolic,
    DateTime? timestamp,
  }) async {
    if (systolic <= 0 || diastolic <= 0) return false;
    final ts = (timestamp ?? DateTime.now()).millisecondsSinceEpoch;
    return await _invoke<bool>('writeVitalReading', {
          'type': 'bloodPressure',
          'systolic': systolic,
          'diastolic': diastolic,
          'timestampMs': ts,
        }) ??
        false;
  }

  Future<bool> writeHeartRate({
    required double bpm,
    DateTime? timestamp,
  }) async {
    if (bpm <= 0) return false;
    final ts = (timestamp ?? DateTime.now()).millisecondsSinceEpoch;
    return await _invoke<bool>('writeVitalReading', {
          'type': 'heartRate',
          'bpm': bpm,
          'timestampMs': ts,
        }) ??
        false;
  }
}

/// Derived clinical & behavioral telemetry computed from raw watch/OS vitals
/// and the user's rolling 14-day personal baseline.
class DerivedVitalsAnalytics {
  final double baselineHrvMs;
  final bool hasPersonalHrvBaseline;
  final double baselineRestingHr;
  final bool hasPersonalRhrBaseline;
  final double baselineSpo2;
  final bool hasPersonalSpo2Baseline;

  final int? recoveryScore;
  final int? stressLoadScore;
  final AutonomicStressCategory stressCategory;
  final double? hrvBaselineDeltaMs;

  final int? dailyHeartRateSpan;
  final int? ratePressureProduct;
  final double? shockIndex;

  final double? spo2Delta;
  final String? spo2TierLabel;

  final double stepsPerWakingHour;
  final int projectedWakingDaySteps;
  final double estimatedDistanceKm;
  final double elapsedWakingHours;

  const DerivedVitalsAnalytics({
    required this.baselineHrvMs,
    required this.hasPersonalHrvBaseline,
    required this.baselineRestingHr,
    required this.hasPersonalRhrBaseline,
    required this.baselineSpo2,
    required this.hasPersonalSpo2Baseline,
    required this.recoveryScore,
    required this.stressLoadScore,
    required this.stressCategory,
    required this.hrvBaselineDeltaMs,
    required this.dailyHeartRateSpan,
    required this.ratePressureProduct,
    required this.shockIndex,
    required this.spo2Delta,
    required this.spo2TierLabel,
    required this.stepsPerWakingHour,
    required this.projectedWakingDaySteps,
    required this.estimatedDistanceKm,
    required this.elapsedWakingHours,
  });

  factory DerivedVitalsAnalytics.compute({
    required WatchVitalsSnapshot snapshot,
    List<VitalReadingEntry> history = const [],
    DateTime? now,
    int wakingCutoffHour = 4,
  }) {
    final referenceNow = now ?? DateTime.now();
    final fourteenDaysAgo = referenceNow.subtract(const Duration(days: 14));

    final hrvSamples = <double>[];
    final hrvDays = <DateTime>{};
    final rhrSamples = <double>[];
    final rhrDays = <DateTime>{};
    final spo2Samples = <double>[];
    final spo2Days = <DateTime>{};

    for (final entry in history) {
      if (entry.recordedAt.isBefore(fourteenDaysAgo)) continue;
      final day = MedicationIntake.getLogicalDate(
        entry.recordedAt,
        cutoffHour: wakingCutoffHour,
      );
      if (entry.hrvMs != null && entry.hrvMs! > 0) {
        hrvSamples.add(entry.hrvMs!);
        hrvDays.add(day);
      }
      if (entry.restingHeartRate != null && entry.restingHeartRate! > 0) {
        rhrSamples.add(entry.restingHeartRate!);
        rhrDays.add(day);
      }
      if (entry.spo2Percent != null && entry.spo2Percent! > 0) {
        spo2Samples.add(entry.spo2Percent!);
        spo2Days.add(day);
      }
    }

    final hasPersonalHrv = hrvDays.length >= 3;
    final baselineHrv = hasPersonalHrv
        ? hrvSamples.reduce((a, b) => a + b) / hrvSamples.length
        : 45.0;

    final hasPersonalRhr = rhrDays.length >= 3;
    final baselineRhr = hasPersonalRhr
        ? rhrSamples.reduce((a, b) => a + b) / rhrSamples.length
        : 65.0;

    final hasPersonalSpo2 = spo2Days.length >= 3;
    final baselineSpo2Val = hasPersonalSpo2
        ? spo2Samples.reduce((a, b) => a + b) / spo2Samples.length
        : 97.0;

    int? recovery;
    int? stress;
    AutonomicStressCategory stressCat = AutonomicStressCategory.unknown;
    double? hrvDelta;

    if (snapshot.hrvMs != null && snapshot.hrvMs! > 0) {
      hrvDelta = snapshot.hrvMs! - baselineHrv;
      double rawRecovery = 65.0 * (snapshot.hrvMs! / baselineHrv);
      if (snapshot.restingHeartRate != null && snapshot.restingHeartRate! > 0) {
        final rhrDelta = snapshot.restingHeartRate! - baselineRhr;
        rawRecovery -= rhrDelta * 1.5;
      }
      recovery = rawRecovery.round().clamp(0, 100);
      stress = (100 - recovery).clamp(0, 100);
      if (stress <= 30) {
        stressCat = AutonomicStressCategory.lowStress;
      } else if (stress <= 55) {
        stressCat = AutonomicStressCategory.mildLoad;
      } else if (stress <= 75) {
        stressCat = AutonomicStressCategory.moderateStress;
      } else {
        stressCat = AutonomicStressCategory.highStrain;
      }
    }

    final int? hrSpan = (snapshot.minHeartRate != null &&
            snapshot.maxHeartRate != null &&
            snapshot.maxHeartRate! >= snapshot.minHeartRate!)
        ? (snapshot.maxHeartRate! - snapshot.minHeartRate!).round()
        : null;

    final int? rpp = (snapshot.systolicBp != null &&
            snapshot.systolicBp! > 0 &&
            snapshot.latestHeartRate != null &&
            snapshot.latestHeartRate! > 0)
        ? (snapshot.systolicBp! * snapshot.latestHeartRate!).round()
        : null;

    final double? shock = (snapshot.systolicBp != null &&
            snapshot.systolicBp! > 0 &&
            snapshot.latestHeartRate != null &&
            snapshot.latestHeartRate! > 0)
        ? (snapshot.latestHeartRate! / snapshot.systolicBp!)
        : null;

    double? spo2DeltaVal;
    String? spo2Tier;
    if (snapshot.spo2Percent != null && snapshot.spo2Percent! > 0) {
      spo2DeltaVal = snapshot.spo2Percent! - baselineSpo2Val;
      if (snapshot.spo2Percent! >= 95.0) {
        spo2Tier = 'Optimal';
      } else if (snapshot.spo2Percent! >= 92.0) {
        spo2Tier = 'Monitor';
      } else {
        spo2Tier = 'Low';
      }
    }

    final logicalDay = MedicationIntake.getLogicalDate(
      referenceNow,
      cutoffHour: wakingCutoffHour,
    );
    final wakingDayStart = DateTime(
      logicalDay.year,
      logicalDay.month,
      logicalDay.day,
      wakingCutoffHour,
    );
    final elapsedHours =
        (referenceNow.difference(wakingDayStart).inMinutes / 60.0)
            .clamp(0.25, 24.0);
    final pace = snapshot.steps / elapsedHours;
    final remainingHours = (18.0 - elapsedHours).clamp(0.0, 18.0);
    final projected = (snapshot.steps + (pace * remainingHours)).round();
    final distanceKm = snapshot.steps * 0.000762;

    return DerivedVitalsAnalytics(
      baselineHrvMs: baselineHrv,
      hasPersonalHrvBaseline: hasPersonalHrv,
      baselineRestingHr: baselineRhr,
      hasPersonalRhrBaseline: hasPersonalRhr,
      baselineSpo2: baselineSpo2Val,
      hasPersonalSpo2Baseline: hasPersonalSpo2,
      recoveryScore: recovery,
      stressLoadScore: stress,
      stressCategory: stressCat,
      hrvBaselineDeltaMs: hrvDelta,
      dailyHeartRateSpan: hrSpan,
      ratePressureProduct: rpp,
      shockIndex: shock,
      spo2Delta: spo2DeltaVal,
      spo2TierLabel: spo2Tier,
      stepsPerWakingHour: pace,
      projectedWakingDaySteps: projected,
      estimatedDistanceKm: distanceKm,
      elapsedWakingHours: elapsedHours,
    );
  }
}
