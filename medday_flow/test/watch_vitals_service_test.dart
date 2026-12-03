import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/providers/vitals_provider.dart';
import 'package:medday_flow/screens/vitals_health_page.dart';
import 'package:medday_flow/services/custom_state_management.dart';
import 'package:medday_flow/services/medication_pdf_report_service.dart';
import 'package:medday_flow/services/native_preferences_service.dart';
import 'package:medday_flow/services/watch_vitals_service.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';

class _InMemoryPrefs implements NativePreferencesService {
  final Map<String, Object> _store = {};

  @override
  bool containsKey(String key) => _store.containsKey(key);

  @override
  Object? get(String key) => _store[key];

  @override
  Future<void> reload() async {}

  @override
  Future<bool> setPreferencesBatch(Map<String, dynamic> updates) async {
    updates.forEach((k, v) {
      if (v != null) _store[k] = v as Object;
    });
    return true;
  }

  @override
  bool? getBool(String key) => _store[key] as bool?;

  @override
  double? getDouble(String key) => _store[key] as double?;

  @override
  int? getInt(String key) => _store[key] as int?;

  @override
  String? getString(String key) => _store[key] as String?;

  @override
  List<String>? getStringList(String key) => _store[key] as List<String>?;

  @override
  Set<String> getKeys() => _store.keys.toSet();

  @override
  Future<bool> remove(String key) async {
    _store.remove(key);
    return true;
  }

  @override
  Future<bool> clear() async {
    _store.clear();
    return true;
  }

  @override
  Future<bool> setBool(String key, bool value) async {
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> setDouble(String key, double value) async {
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> setInt(String key, int value) async {
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> setString(String key, String value) async {
    _store[key] = value;
    return true;
  }

  @override
  Future<bool> setStringList(String key, List<String> value) async {
    _store[key] = value;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WatchVitalsSnapshot & Clinical Classification', () {
    test('normalizes Apple Watch, CO-FIT, Da Fit, FitCloudPro, and Zepp sources', () {
      expect(WatchVitalsSnapshot.normalizeWatchSource('Apple Watch Series 10'), 'Apple Watch');
      expect(WatchVitalsSnapshot.normalizeWatchSource('CO-FIT Pro'), 'CO-FIT');
      expect(WatchVitalsSnapshot.normalizeWatchSource('com.codingiot.co.fit'), 'CO-FIT');
      expect(WatchVitalsSnapshot.normalizeWatchSource('com.crrepa.band.dafit'), 'Da Fit');
      expect(WatchVitalsSnapshot.normalizeWatchSource('FitCloudPro'), 'FitCloudPro');
      expect(WatchVitalsSnapshot.normalizeWatchSource('GloryFit'), 'GloryFit');
      expect(WatchVitalsSnapshot.normalizeWatchSource('VeryFit'), 'VeryFit');
      expect(WatchVitalsSnapshot.normalizeWatchSource('H Band'), 'H Band');
      expect(WatchVitalsSnapshot.normalizeWatchSource('Amazfit Zepp'), 'Amazfit / Zepp');
      expect(WatchVitalsSnapshot.normalizeWatchSource('Samsung Health'), 'Samsung Galaxy Watch');
      expect(WatchVitalsSnapshot.normalizeWatchSource('Garmin Connect'), 'Garmin Connect');
      expect(WatchVitalsSnapshot.normalizeWatchSource('Fitbit'), 'Fitbit');
      expect(WatchVitalsSnapshot.normalizeWatchSource('Xiaomi Mi Fitness'), 'Xiaomi Mi Fitness');
      expect(WatchVitalsSnapshot.normalizeWatchSource('Huawei Health'), 'Huawei Health');
      expect(WatchVitalsSnapshot.normalizeWatchSource('Withings'), 'Withings');
      expect(WatchVitalsSnapshot.normalizeWatchSource('Google Pixel Watch Wear OS'), 'Wear OS');
      expect(WatchVitalsSnapshot.normalizeWatchSource(null), 'Phone / Manual');

      final watchSnap = WatchVitalsSnapshot.fromMap({'connectedSourceName': 'Garmin Connect'});
      final phoneSnap = WatchVitalsSnapshot.fromMap({'connectedSourceName': null});
      expect(watchSnap.isWatchSource, isTrue);
      expect(phoneSnap.isWatchSource, isFalse);
    });

    test('classifies blood pressure according to AHA/ACC thresholds', () {
      expect(WatchVitalsSnapshot.classifyBloodPressure(null, null), BpClinicalCategory.unknown);
      expect(WatchVitalsSnapshot.classifyBloodPressure(116, 74), BpClinicalCategory.normal);
      expect(WatchVitalsSnapshot.classifyBloodPressure(124, 78), BpClinicalCategory.elevated);
      expect(WatchVitalsSnapshot.classifyBloodPressure(134, 82), BpClinicalCategory.stage1);
      expect(WatchVitalsSnapshot.classifyBloodPressure(146, 92), BpClinicalCategory.stage2);
      expect(WatchVitalsSnapshot.classifyBloodPressure(185, 122), BpClinicalCategory.crisis);
    });

    test('fromMap enables only supported capabilities from connected watch', () {
      final snap = WatchVitalsSnapshot.fromMap({
        'connectedSourceName': 'CO-FIT',
        'supportedCapabilities': ['steps', 'heartRate', 'bloodPressure'],
        'steps': 5420,
        'latestHeartRate': 74.0,
        'systolicBp': 122,
        'diastolicBp': 78,
      });

      expect(snap.connectedSourceName, 'CO-FIT');
      expect(snap.isWatchSource, isTrue);
      expect(snap.supports(VitalMetricType.steps), isTrue);
      expect(snap.supports(VitalMetricType.heartRate), isTrue);
      expect(snap.supports(VitalMetricType.bloodPressure), isTrue);
      expect(snap.supports(VitalMetricType.spo2), isFalse);
      expect(snap.supports(VitalMetricType.sleep), isFalse);
      expect(snap.bpCategory, BpClinicalCategory.elevated);
    });
  });

  group('WatchVitalsService Safe Platform Fallback & Mock Channel', () {
    const testChannel = MethodChannel('daily_planner/native_vitals_health_test');

    test('handles MissingPluginException gracefully without throwing', () async {
      final service = WatchVitalsService(channel: testChannel);
      expect(await service.checkAvailability(), isFalse);
      expect(await service.requestVitalsPermissions(), isFalse);
      expect(await service.fetchWatchVitalsSummary(), isNull);
      expect(await service.writeBloodPressure(systolic: 120, diastolic: 80), isFalse);
      expect(await service.writeHeartRate(bpm: 72), isFalse);
    });

    test('parses native summary and writes readings via MethodChannel', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        switch (call.method) {
          case 'checkAvailability':
            return true;
          case 'requestVitalsPermissions':
            return true;
          case 'fetchWatchVitalsSummary':
            return {
              'connectedSourceName': 'Da Fit',
              'supportedCapabilities': ['steps', 'heartRate', 'spo2'],
              'steps': 6800,
              'latestHeartRate': 70.0,
              'spo2Percent': 98.0,
              'lastUpdatedMs': DateTime.now().millisecondsSinceEpoch,
            };
          case 'writeVitalReading':
            return true;
          default:
            return null;
        }
      });

      final service = WatchVitalsService(channel: testChannel);
      expect(await service.checkAvailability(), isTrue);
      expect(await service.requestVitalsPermissions(), isTrue);

      final summary = await service.fetchWatchVitalsSummary();
      expect(summary, isNotNull);
      expect(summary!.connectedSourceName, 'Da Fit');
      expect(summary.steps, 6800);
      expect(summary.spo2Percent, 98.0);
      expect(summary.supports(VitalMetricType.spo2), isTrue);
      expect(summary.supports(VitalMetricType.bloodPressure), isFalse);

      expect(await service.writeBloodPressure(systolic: 118, diastolic: 76), isTrue);
      expect(await service.writeHeartRate(bpm: 68), isTrue);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, null);
    });
  });

  group('VitalsProvider, PDF Correlation & Adaptive UI', () {
    test('logs BP and HR and includes them in MedicationPDFReportService', () async {
      final prefs = _InMemoryPrefs();
      final provider = VitalsProvider(
        service: WatchVitalsService(
          channel: const MethodChannel('daily_planner/native_vitals_health_noop'),
        ),
        prefsService: prefs,
        autoLoad: false,
      );

      final bpOk = await provider.logBloodPressure(systolic: 128, diastolic: 82);
      final hrOk = await provider.logHeartRate(bpm: 74);
      expect(bpOk, isTrue);
      expect(hrOk, isTrue);
      expect(provider.snapshot.systolicBp, 128);
      expect(provider.snapshot.diastolicBp, 82);
      expect(provider.snapshot.latestHeartRate, 74);
      expect(provider.history.length, 2);

      final med = Medication(
        medicationId: 'med_bp_1',
        name: 'Herbessor',
        dosage: 90,
        unit: DosageUnit.mg,
        shape: 'round',
        color: '#2563EB',
        createdAt: DateTime.now(),
      );
      final schedule = MedicationSchedule(
        scheduleId: 'sched_1',
        medication: med,
        frequency: MedicationFrequency.daily,
        timesPerDay: const [TimeOfDay(hour: 8, minute: 0)],
        startDate: DateTime.now().subtract(const Duration(days: 1)),
      );
      final intake = MedicationIntake(
        intakeId: 'intake_1',
        schedule: schedule,
        scheduledTime: DateTime.now().subtract(const Duration(minutes: 25)),
        actualTime: DateTime.now().subtract(const Duration(minutes: 20)),
        status: IntakeStatus.taken,
      );

      final pdfBytes = await MedicationPdfReportService.generatePdfDocument(
        medication: med,
        history: [intake],
        schedule: schedule,
        vitalsSnapshot: provider.snapshot,
        vitalReadings: provider.history,
      );
      expect(pdfBytes, isNotEmpty);
    });

    testWidgets('VitalsHealthPage renders adaptive cards cleanly at 375px compact width',
        (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      const channel = MethodChannel('daily_planner/native_vitals_health_ui_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'checkAvailability') return true;
        if (call.method == 'requestVitalsPermissions') return true;
        if (call.method == 'fetchWatchVitalsSummary') {
          return {
            'connectedSourceName': 'CO-FIT',
            'supportedCapabilities': ['steps', 'heartRate', 'bloodPressure'],
            'steps': 4200,
            'latestHeartRate': 72.0,
            'systolicBp': 118,
            'diastolicBp': 76,
            'lastUpdatedMs': DateTime.now().millisecondsSinceEpoch,
          };
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final provider = VitalsProvider(
        service: WatchVitalsService(channel: channel),
        prefsService: _InMemoryPrefs(),
        autoLoad: false,
      );
      await provider.requestPermissionsAndSync();

      await tester.pumpWidget(
        ChangeNotifierProvider<VitalsProvider>.value(
          value: provider,
          child: const MaterialApp(
            home: VitalsHealthPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Connected via CO-FIT'), findsOneWidget);
      expect(find.text('Steps'), findsOneWidget);
      expect(find.text('Heart Rate'), findsOneWidget);
      expect(find.text('Blood Pressure'), findsOneWidget);
      expect(find.text('Systolic (SYS)'), findsOneWidget);
      expect(find.text('Diastolic (DIA)'), findsOneWidget);
      expect(find.text('118'), findsOneWidget);
      expect(find.text('76'), findsOneWidget);
      expect(find.textContaining('Pulse Pressure: 42 mmHg'), findsOneWidget);
      expect(find.textContaining('MAP: 90 mmHg'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Connect Any Smartwatch • 2-Step Setup'),
        250,
      );
      expect(find.text('Connect Any Smartwatch • 2-Step Setup'), findsOneWidget);
      expect(find.text('Send Test Watch Alert'), findsOneWidget);
      // Unsupported sensors (HRV, SpO2, Sleep, Calories) are hidden automatically
      expect(find.text('HRV & Stress Load'), findsNothing);
      expect(find.text('Blood Oxygen (SpO₂)'), findsNothing);
      expect(find.text('Sleep & Recovery'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('VitalsHealthPage renders HRV & Stress card when Apple Watch exports HRV on 375x812',
        (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      const channel = MethodChannel('daily_planner/native_vitals_health_hrv_ui');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'checkAvailability') return true;
        if (call.method == 'requestVitalsPermissions') return true;
        if (call.method == 'fetchWatchVitalsSummary') {
          return {
            'connectedSourceName': 'Apple Watch Series 10',
            'supportedCapabilities': ['steps', 'heartRate', 'restingHeartRate', 'hrv', 'bloodPressure', 'spo2'],
            'steps': 5400,
            'latestHeartRate': 76.0,
            'restingHeartRate': 62.0,
            'minHeartRate': 54.0,
            'maxHeartRate': 118.0,
            'hrvMs': 58.0,
            'hrvSource': 'Apple Watch',
            'systolicBp': 120,
            'diastolicBp': 78,
            'spo2Percent': 98.0,
            'lastUpdatedMs': DateTime.now().millisecondsSinceEpoch,
          };
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final provider = VitalsProvider(
        service: WatchVitalsService(channel: channel),
        prefsService: _InMemoryPrefs(),
        autoLoad: false,
      );
      await provider.requestPermissionsAndSync();

      await tester.pumpWidget(
        ChangeNotifierProvider<VitalsProvider>.value(
          value: provider,
          child: const MaterialApp(
            home: VitalsHealthPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Connected via Apple Watch'), findsOneWidget);
      expect(find.text('HRV & Stress Load'), findsOneWidget);
      expect(find.text('58 ms SDNN'), findsOneWidget);
      expect(find.textContaining('Recovery Score:'), findsOneWidget);
      expect(find.textContaining('RPP: 9,120'), findsOneWidget);
      expect(find.textContaining('Shock Index: 0.63'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('DerivedVitalsAnalytics computes personal 14-day baseline, cold-start fallback, RPP, SI, SpO2 delta, and 4:00 AM step velocity', () {
      final refNow = DateTime(2026, 12, 3, 12, 0); // 8 hours after 4:00 AM
      final snap = WatchVitalsSnapshot(
        connectedSourceName: 'Apple Watch',
        supportedMetrics: const {
          VitalMetricType.steps,
          VitalMetricType.heartRate,
          VitalMetricType.restingHeartRate,
          VitalMetricType.hrv,
          VitalMetricType.bloodPressure,
          VitalMetricType.spo2,
        },
        steps: 4000,
        stepGoal: 8000,
        latestHeartRate: 80.0,
        restingHeartRate: 68.0,
        minHeartRate: 56.0,
        maxHeartRate: 120.0,
        hrvMs: 40.0,
        systolicBp: 125,
        diastolicBp: 80,
        spo2Percent: 98.0,
        lastUpdated: refNow,
      );

      // 1. Cold-start fallback (< 3 baseline days -> ref 45 ms HRV, 65 bpm RHR, 97% SpO2)
      final coldStart = DerivedVitalsAnalytics.compute(
        snapshot: snap,
        history: const [],
        now: refNow,
      );
      expect(coldStart.hasPersonalHrvBaseline, isFalse);
      expect(coldStart.baselineHrvMs, 45.0);
      expect(coldStart.dailyHeartRateSpan, 64);
      expect(coldStart.ratePressureProduct, 10000);
      expect(coldStart.shockIndex, closeTo(0.64, 0.01));
      expect(coldStart.spo2Delta, closeTo(1.0, 0.01));
      expect(coldStart.spo2TierLabel, 'Optimal');
      expect(coldStart.elapsedWakingHours, closeTo(8.0, 0.01));
      expect(coldStart.stepsPerWakingHour, closeTo(500.0, 0.1));
      expect(coldStart.projectedWakingDaySteps, 9000); // 4000 + 500 * 10h
      expect(coldStart.recoveryScore, isNotNull);
      expect(coldStart.stressLoadScore, 100 - coldStart.recoveryScore!);

      // 2. Personal 14-day baseline mode (>= 3 distinct days)
      final history = [
        VitalReadingEntry(
          id: 'h1',
          type: VitalMetricType.hrv,
          hrvMs: 60.0,
          restingHeartRate: 60.0,
          spo2Percent: 99.0,
          source: 'Apple Watch',
          recordedAt: refNow.subtract(const Duration(days: 1)),
        ),
        VitalReadingEntry(
          id: 'h2',
          type: VitalMetricType.hrv,
          hrvMs: 60.0,
          restingHeartRate: 60.0,
          spo2Percent: 99.0,
          source: 'Apple Watch',
          recordedAt: refNow.subtract(const Duration(days: 2)),
        ),
        VitalReadingEntry(
          id: 'h3',
          type: VitalMetricType.hrv,
          hrvMs: 60.0,
          restingHeartRate: 60.0,
          spo2Percent: 99.0,
          source: 'Apple Watch',
          recordedAt: refNow.subtract(const Duration(days: 3)),
        ),
      ];
      final personal = DerivedVitalsAnalytics.compute(
        snapshot: snap,
        history: history,
        now: refNow,
      );
      expect(personal.hasPersonalHrvBaseline, isTrue);
      expect(personal.baselineHrvMs, closeTo(60.0, 0.01));
      expect(personal.hrvBaselineDeltaMs, closeTo(-20.0, 0.01));
      expect(personal.spo2Delta, closeTo(-1.0, 0.01));
      expect(personal.stressLoadScore!, greaterThan(coldStart.stressLoadScore!));
    });

    test('Separate systolic/diastolic classification, Pulse Pressure, MAP, and partial sample parsing', () {
      expect(WatchVitalsSnapshot.classifySystolic(115), BpComponentCategory.normal);
      expect(WatchVitalsSnapshot.classifySystolic(124), BpComponentCategory.elevated);
      expect(WatchVitalsSnapshot.classifySystolic(135), BpComponentCategory.highStage1);
      expect(WatchVitalsSnapshot.classifySystolic(148), BpComponentCategory.highStage2);
      expect(WatchVitalsSnapshot.classifySystolic(null), BpComponentCategory.unknown);

      expect(WatchVitalsSnapshot.classifyDiastolic(74), BpComponentCategory.normal);
      expect(WatchVitalsSnapshot.classifyDiastolic(84), BpComponentCategory.highStage1);
      expect(WatchVitalsSnapshot.classifyDiastolic(94), BpComponentCategory.highStage2);
      expect(WatchVitalsSnapshot.classifyDiastolic(null), BpComponentCategory.unknown);

      final nowMs = DateTime(2026, 12, 3, 9, 30).millisecondsSinceEpoch;
      final pairedSnap = WatchVitalsSnapshot.fromMap({
        'connectedSourceName': 'CO-FIT Pro',
        'systolicBp': 132,
        'systolicTimestamp': nowMs,
        'systolicSource': 'CO-FIT Pro',
        'diastolicBp': 78,
        'diastolicTimestamp': nowMs + 5000,
        'diastolicSource': 'CO-FIT Pro',
      });
      expect(pairedSnap.systolicCategory, BpComponentCategory.highStage1);
      expect(pairedSnap.diastolicCategory, BpComponentCategory.normal);
      expect(pairedSnap.pulsePressure, 54);
      expect(pairedSnap.meanArterialPressure, 96); // 78 + round(54 / 3) = 96
      expect(pairedSnap.systolicSource, 'CO-FIT');
      expect(pairedSnap.diastolicSource, 'CO-FIT');
      expect(pairedSnap.supports(VitalMetricType.bloodPressure), isTrue);

      // Partial watch sync where only systolic arrived first
      final partialSnap = WatchVitalsSnapshot.fromMap({
        'connectedSourceName': 'Da Fit',
        'systolicBp': 126,
        'systolicTimestamp': nowMs,
        'systolicSource': 'com.crrepa.band.dafit',
      });
      expect(partialSnap.supports(VitalMetricType.bloodPressure), isTrue);
      expect(partialSnap.systolicBp, 126);
      expect(partialSnap.diastolicBp, isNull);
      expect(partialSnap.pulsePressure, isNull);
      expect(partialSnap.meanArterialPressure, isNull);
      expect(partialSnap.systolicSource, 'Da Fit');
    });
  });
}
