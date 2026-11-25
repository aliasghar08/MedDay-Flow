import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:medday_flow/providers/medication_provider.dart';
import 'package:medday_flow/services/native_siri_service.dart';
import 'package:medday_flow/utils/medication_model/frequency_and_dosage.dart';
import 'package:medday_flow/utils/medication_model/medication_intake.dart';
import 'package:medday_flow/utils/medication_model/medication_model.dart';
import 'package:medday_flow/utils/medication_model/medication_schedule_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<MethodCall> methodCalls = [];

  setUp(() {
    NativeSiriService.isTesting = true;
    methodCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeSiriService.channel, (MethodCall call) async {
      methodCalls.add(call);
      switch (call.method) {
        case 'syncSiriSnapshot':
          return true;
        case 'drainPendingSiriActions':
        case 'drainPendingSiriLogs':
          return [
            {
              'actionType': 'take',
              'medicationId': 'med_atorvastatin',
              'medicationName': 'Atorvastatin',
              'timestamp': '2026-11-25T08:30:00.000Z',
            },
            {
              'actionType': 'skip',
              'medicationId': 'med_lisinopril',
              'medicationName': 'Lisinopril',
              'timestamp': '2026-11-25T09:00:00.000Z',
            },
            {
              'actionType': 'addTask',
              'taskTitle': 'Buy prescription refill',
              'timestamp': '2026-11-25T09:15:00.000Z',
            },
          ];
        case 'isSiriSupported':
          return true;
        case 'openShortcutsApp':
          return true;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    NativeSiriService.isTesting = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeSiriService.channel, null);
    NativeSiriService.onVoiceDoseLogged = null;
    NativeSiriService.onVoiceDoseAction = null;
    NativeSiriService.onVoiceTaskAdded = null;
    NativeSiriService.onNavigateToSchedule = null;
    NativeSiriService.onFocusFilterChanged = null;
  });

  group('NativeSiriService Core Tests', () {
    test('syncSnapshot serializes rich medication metadata and adherence metrics', () async {
      final success = await NativeSiriService.syncSnapshot(
        medications: [
          {
            'id': 'med_atorvastatin',
            'name': 'Atorvastatin',
            'dosage': '20 mg',
            'safetyNote': 'Avoid large amounts of grapefruit juice.',
          }
        ],
        dueNextId: 'med_atorvastatin',
        dueNextName: 'Atorvastatin',
        dueNextDosage: '20 mg',
        dueNextTime: '8:00 AM',
        dueNextSafety: 'Take with evening meal',
        dueNextColor: '#2563EB',
        remainingCount: 2,
        takenCount: 1,
        totalCount: 3,
        adherenceRate: 0.33,
        dependentName: 'Mom',
      );

      expect(success, isTrue);
      expect(methodCalls.length, equals(1));
      expect(methodCalls.first.method, equals('syncSiriSnapshot'));
      final args = methodCalls.first.arguments as Map;
      expect(args['dueNextId'], equals('med_atorvastatin'));
      expect(args['dueNextName'], equals('Atorvastatin'));
      expect(args['dueNextDosage'], equals('20 mg'));
      expect(args['dueNextTime'], equals('8:00 AM'));
      expect(args['dueNextSafety'], equals('Take with evening meal'));
      expect(args['dueNextColor'], equals('#2563EB'));
      expect(args['remainingCount'], equals(2));
      expect(args['takenCount'], equals(1));
      expect(args['totalCount'], equals(3));
      expect(args['adherenceRate'], equals(0.33));
      expect(args['dependentName'], equals('Mom'));
      expect((args['medications'] as List).length, equals(1));
    });

    test('syncSnapshot handles empty/completed daily schedule cleanly', () async {
      final success = await NativeSiriService.syncSnapshot(
        dueNextId: null,
        dueNextName: null,
        dueNextDosage: null,
        dueNextTime: null,
        remainingCount: 0,
      );

      expect(success, isTrue);
      expect(methodCalls.length, equals(1));
      final args = methodCalls.first.arguments as Map;
      expect(args['dueNextId'], isNull);
      expect(args['dueNextName'], isNull);
      expect(args['remainingCount'], equals(0));
    });

    test('drainPendingActions retrieves and deserializes queued actions', () async {
      final actions = await NativeSiriService.drainPendingActions();

      expect(actions.length, equals(3));
      expect(actions[0]['actionType'], equals('take'));
      expect(actions[0]['medicationId'], equals('med_atorvastatin'));
      expect(actions[1]['actionType'], equals('skip'));
      expect(actions[1]['medicationId'], equals('med_lisinopril'));
      expect(actions[2]['actionType'], equals('addTask'));
      expect(actions[2]['taskTitle'], equals('Buy prescription refill'));
    });

    test('processDrainedActions routes take, skip, and addTask to callbacks', () async {
      final List<String> dosesHandled = [];
      final List<String> tasksHandled = [];

      final count = await NativeSiriService.processDrainedActions(
        onDoseAction: (medId, action, time) async {
          dosesHandled.add('$medId:$action');
        },
        onTaskAdded: (title) async {
          tasksHandled.add(title);
        },
      );

      expect(count, equals(3));
      expect(dosesHandled, containsAll(['med_atorvastatin:take', 'med_lisinopril:skip']));
      expect(tasksHandled, contains('Buy prescription refill'));
    });

    test('Incoming onSiriDoseAction triggers onVoiceDoseAction callback', () async {
      String? doseMedId;
      String? doseAction;

      NativeSiriService.onVoiceDoseAction = (medId, action, time) async {
        doseMedId = medId;
        doseAction = action;
      };

      final result = await NativeSiriService.handleNativeCallForTesting(
        const MethodCall('onSiriDoseAction', {
          'medicationId': 'med_metformin',
          'action': 'skip',
        }),
      );

      expect(result, isTrue);
      expect(doseMedId, equals('med_metformin'));
      expect(doseAction, equals('skip'));
    });

    test('Incoming onSiriTaskAdded triggers onVoiceTaskAdded callback', () async {
      String? addedTask;

      NativeSiriService.onVoiceTaskAdded = (title, {dueDate, isRecurring = false}) async {
        addedTask = title;
      };

      final result = await NativeSiriService.handleNativeCallForTesting(
        const MethodCall('onSiriTaskAdded', {
          'title': 'Call Dr. Smith',
        }),
      );

      expect(result, isTrue);
      expect(addedTask, equals('Call Dr. Smith'));
    });

    test('Incoming onFocusFilterChanged updates currentFocusConfig and fires callback', () async {
      FocusFilterConfig? receivedConfig;

      NativeSiriService.onFocusFilterChanged = (config) {
        receivedConfig = config;
      };

      final result = await NativeSiriService.handleNativeCallForTesting(
        const MethodCall('onFocusFilterChanged', {
          'hideNonUrgentTasks': true,
          'prioritizeBedtimeMeds': true,
        }),
      );

      expect(result, isTrue);
      expect(receivedConfig, isNotNull);
      expect(receivedConfig!.hideNonUrgentTasks, isTrue);
      expect(receivedConfig!.prioritizeBedtimeMeds, isTrue);
      expect(NativeSiriService.currentFocusConfig.hideNonUrgentTasks, isTrue);
    });

    test('FocusFilterConfig maps to and from Map correctly', () {
      const config = FocusFilterConfig(
        hideNonUrgentTasks: true,
        prioritizeBedtimeMeds: false,
      );
      final map = config.toMap();
      expect(map['hideNonUrgentTasks'], isTrue);
      expect(map['prioritizeBedtimeMeds'], isFalse);

      final restored = FocusFilterConfig.fromMap(map);
      expect(restored.hideNonUrgentTasks, isTrue);
      expect(restored.prioritizeBedtimeMeds, isFalse);
    });

    test('isSiriSupported and openShortcutsApp return expected channel results', () async {
      final supported = await NativeSiriService.isSiriSupported();
      expect(supported, isTrue);

      final opened = await NativeSiriService.openShortcutsApp();
      expect(opened, isTrue);
    });
  });

  group('MedicationProvider Siri & AppIntents Integration Tests', () {
    test('dueNextIntake returns earliest pending intake', () {
      final provider = MedicationProvider();

      final med = Medication(
        medicationId: 'med_test_1',
        name: 'Aspirin',
        dosage: 81.0,
        unit: DosageUnit.mg,
      );

      final sched = MedicationSchedule(
        scheduleId: 'sched_1',
        medication: med,
        startDate: DateTime(2026, 1, 1),
        timesPerDay: [const TimeOfDay(hour: 9, minute: 0)],
      );

      final now = DateTime.now();
      final intake1 = MedicationIntake(
        intakeId: 'intake_1',
        schedule: sched,
        scheduledTime: DateTime(now.year, now.month, now.day, 9, 0),
        status: IntakeStatus.pending,
      );

      provider.setTestData(
        medications: [med],
        schedules: [sched],
        intakes: [intake1],
      );

      expect(provider.dueNextIntake, isNotNull);
      expect(provider.dueNextIntake?.schedule.medication.name, equals('Aspirin'));
      expect(provider.pendingIntakesCount, equals(1));
    });

    test('syncSiriSnapshot serializes full medications list, Due Next and adherence', () async {
      final provider = MedicationProvider();

      final med = Medication(
        medicationId: 'med_test_2',
        name: 'Metformin',
        dosage: 500.0,
        unit: DosageUnit.mg,
      );

      final sched = MedicationSchedule(
        scheduleId: 'sched_2',
        medication: med,
        startDate: DateTime(2026, 1, 1),
        timesPerDay: [const TimeOfDay(hour: 12, minute: 30)],
      );

      final now = DateTime.now();
      final intake = MedicationIntake(
        intakeId: 'intake_2',
        schedule: sched,
        scheduledTime: DateTime(now.year, now.month, now.day, 12, 30),
        status: IntakeStatus.pending,
      );

      provider.setTestData(
        medications: [med],
        schedules: [sched],
        intakes: [intake],
      );

      await provider.syncSiriSnapshot();

      expect(methodCalls.any((c) => c.method == 'syncSiriSnapshot'), isTrue);
      final syncCall = methodCalls.firstWhere((c) => c.method == 'syncSiriSnapshot');
      final args = syncCall.arguments as Map;
      expect(args['dueNextId'], equals('med_test_2'));
      expect(args['dueNextName'], equals('Metformin'));
      expect(args['dueNextDosage'], equals('500 mg'));
      expect(args['remainingCount'], equals(1));
      expect((args['medications'] as List).isNotEmpty, isTrue);
      final serializedMed = (args['medications'] as List).first as Map;
      expect(serializedMed['id'], equals('med_test_2'));
      expect(serializedMed['name'], equals('Metformin'));
      expect(serializedMed['dosage'], equals('500 mg'));
      expect(serializedMed.containsKey('formula'), isTrue);
      expect(serializedMed.containsKey('colorHex'), isTrue);
      expect(serializedMed.containsKey('mealRule'), isTrue);
      expect(serializedMed.containsKey('safetyNote'), isTrue);
      expect(serializedMed.containsKey('isDueNow'), isTrue);
      expect(serializedMed.containsKey('nextTimeFormatted'), isTrue);
      expect(serializedMed.containsKey('isTakenToday'), isTrue);
    });

    test('processDrainedActions deduplicates repetitive queue items with same timestamp', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeSiriService.channel, (MethodCall call) async {
        if (call.method == 'drainPendingSiriActions') {
          return [
            {
              'actionType': 'take',
              'medicationId': 'med_dup_1',
              'timestamp': '2026-11-25T10:00:00.000Z',
            },
            {
              'actionType': 'take',
              'medicationId': 'med_dup_1',
              'timestamp': '2026-11-25T10:00:00.000Z', // Exact duplicate
            },
            {
              'actionType': 'addTask',
              'taskTitle': 'Pick up refill',
              'timestamp': '2026-11-25T10:05:00.000Z',
            },
            {
              'actionType': 'addTask',
              'taskTitle': 'Pick up refill',
              'timestamp': '2026-11-25T10:05:00.000Z', // Exact duplicate
            },
          ];
        }
        return null;
      });

      final List<String> doses = [];
      final List<String> tasks = [];

      final count = await NativeSiriService.processDrainedActions(
        onDoseAction: (medId, action, time) async => doses.add('$medId:$action'),
        onTaskAdded: (title) async => tasks.add(title),
      );

      expect(count, equals(2)); // Duplicates discarded
      expect(doses.length, equals(1));
      expect(tasks.length, equals(1));
    });

    test('logVoiceDoseAction correctly sets status to skipped when action is skip', () async {
      final provider = MedicationProvider();

      final med = Medication(
        medicationId: 'med_test_3',
        name: 'Vitamin D',
        dosage: 1000.0,
        unit: DosageUnit.capsule,
      );

      final sched = MedicationSchedule(
        scheduleId: 'sched_3',
        medication: med,
        startDate: DateTime(2026, 1, 1),
        timesPerDay: [const TimeOfDay(hour: 8, minute: 0)],
      );

      final now = DateTime.now();
      final intake = MedicationIntake(
        intakeId: 'intake_3',
        schedule: sched,
        scheduledTime: DateTime(now.year, now.month, now.day, 8, 0),
        status: IntakeStatus.pending,
      );

      provider.setTestData(
        medications: [med],
        schedules: [sched],
        intakes: [intake],
      );

      await provider.logVoiceDoseAction(
        medId: 'med_test_3',
        action: 'skip',
      );

      final updated = provider.selectedDateIntakes.firstWhere((i) => i.intakeId == 'intake_3');
      expect(updated.status, equals(IntakeStatus.skipped));
    });
  });
}
