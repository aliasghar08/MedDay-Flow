import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class TaskNlpMlPrediction {
  final String categoryTag;
  final double categoryConfidence;
  final String priority; // 'low', 'medium', 'high'
  final double priorityConfidence;
  final int estimatedMinutes;
  final bool usedNeuralWeights;

  const TaskNlpMlPrediction({
    required this.categoryTag,
    required this.categoryConfidence,
    required this.priority,
    required this.priorityConfidence,
    required this.estimatedMinutes,
    this.usedNeuralWeights = false,
  });

  Map<String, dynamic> toMap() => {
        'categoryTag': categoryTag,
        'categoryConfidence': categoryConfidence,
        'priority': priority,
        'priorityConfidence': priorityConfidence,
        'estimatedMinutes': estimatedMinutes,
        'usedNeuralWeights': usedNeuralWeights,
      };

  factory TaskNlpMlPrediction.fromMap(Map<dynamic, dynamic> map) {
    return TaskNlpMlPrediction(
      categoryTag: map['categoryTag']?.toString() ?? 'Personal',
      categoryConfidence: (map['categoryConfidence'] as num?)?.toDouble() ?? 0.72,
      priority: map['priority']?.toString() ?? 'medium',
      priorityConfidence: (map['priorityConfidence'] as num?)?.toDouble() ?? 0.68,
      estimatedMinutes: (map['estimatedMinutes'] as num?)?.toInt() ?? 30,
      usedNeuralWeights: map['usedNeuralWeights'] as bool? ?? false,
    );
  }
}

class TaskBehaviorInput {
  final int hour;
  final int dayOfWeek; // 1..7 (Monday..Sunday)
  final int estimatedMinutes;
  final int rolloverCount;
  final int subtasksCount;
  final bool isHighPriority;
  final bool hasScheduledTime;

  const TaskBehaviorInput({
    required this.hour,
    required this.dayOfWeek,
    this.estimatedMinutes = 30,
    this.rolloverCount = 0,
    this.subtasksCount = 0,
    this.isHighPriority = false,
    this.hasScheduledTime = false,
  });

  List<double> toFeatureVector() {
    final dowZero = (dayOfWeek - 1).clamp(0, 6);
    final isWeekend =
        (dayOfWeek == DateTime.saturday || dayOfWeek == DateTime.sunday) ? 1.0 : 0.0;
    return [
      math.sin(2 * math.pi * hour / 24.0),
      math.cos(2 * math.pi * hour / 24.0),
      math.sin(2 * math.pi * dowZero / 7.0),
      math.cos(2 * math.pi * dowZero / 7.0),
      estimatedMinutes / 120.0,
      rolloverCount / 5.0,
      subtasksCount / 10.0,
      isHighPriority ? 1.0 : 0.0,
      isWeekend,
      hasScheduledTime ? 1.0 : 0.0,
    ];
  }

  Map<String, dynamic> toWorkerMap() => {
        'vec': toFeatureVector(),
        'hour': hour,
        'estimatedMinutes': estimatedMinutes,
        'rolloverCount': rolloverCount,
        'isHighPriority': isHighPriority,
        'hasScheduledTime': hasScheduledTime,
      };
}

class TaskBehaviorPrediction {
  final double deferralRiskProbability;
  final String recommendedBucket; // Morning, Afternoon, Evening, Night
  final bool usedNeuralWeights;

  const TaskBehaviorPrediction({
    required this.deferralRiskProbability,
    required this.recommendedBucket,
    this.usedNeuralWeights = false,
  });

  Map<String, dynamic> toMap() => {
        'deferralRiskProbability': deferralRiskProbability,
        'recommendedBucket': recommendedBucket,
        'usedNeuralWeights': usedNeuralWeights,
      };

  factory TaskBehaviorPrediction.fromMap(Map<dynamic, dynamic> map) {
    return TaskBehaviorPrediction(
      deferralRiskProbability:
          (map['deferralRiskProbability'] as num?)?.toDouble() ?? 0.0,
      recommendedBucket: map['recommendedBucket']?.toString() ?? 'Morning',
      usedNeuralWeights: map['usedNeuralWeights'] as bool? ?? false,
    );
  }
}

class AdherenceRiskInput {
  final int hour;
  final int dayOfWeek; // 1..7
  final int streakDays;
  final double rollingCompletionRate; // 0..1
  final double medianOffsetMinutes;
  final bool isHighPriority;
  final int rolloverCount;

  const AdherenceRiskInput({
    required this.hour,
    required this.dayOfWeek,
    this.streakDays = 0,
    this.rollingCompletionRate = 0.8,
    this.medianOffsetMinutes = 0.0,
    this.isHighPriority = false,
    this.rolloverCount = 0,
  });

  List<double> toFeatureVector() {
    final dowZero = (dayOfWeek - 1).clamp(0, 6);
    final isWeekend =
        (dayOfWeek == DateTime.saturday || dayOfWeek == DateTime.sunday) ? 1.0 : 0.0;
    return [
      math.sin(2 * math.pi * hour / 24.0),
      math.cos(2 * math.pi * hour / 24.0),
      math.sin(2 * math.pi * dowZero / 7.0),
      math.cos(2 * math.pi * dowZero / 7.0),
      isWeekend,
      streakDays / 30.0,
      rollingCompletionRate.clamp(0.0, 1.0),
      medianOffsetMinutes / 60.0,
      (rolloverCount / 5.0) + (isHighPriority ? 0.1 : 0.0),
    ];
  }

  Map<String, dynamic> toWorkerMap() => {
        'vec': toFeatureVector(),
        'rollingCompletionRate': rollingCompletionRate,
        'rolloverCount': rolloverCount,
        'medianOffsetMinutes': medianOffsetMinutes,
      };
}

/// Persistent long-lived ML worker isolate with contiguous `Float32List`
/// weight buffers, batched inference endpoints, 1500ms watchdog timeout,
/// and automatic respawn on error/exit.
class OnDeviceMlService {
  static String? _nlpRawJson;
  static String? _behaviorRawJson;
  static String? _dropoffRawJson;
  static String? _translatorRawJson;
  static bool _assetsAttempted = false;

  static const int _maxCacheSize = 128;
  static final Map<String, TaskNlpMlPrediction> _nlpCache = {};
  static final Map<String, TaskBehaviorPrediction> _behaviorCache = {};
  static final Map<String, double> _dropoffCache = {};
  static final Map<String, String> _translationCache = {};

  static Isolate? _workerIsolate;
  static SendPort? _workerSendPort;
  static ReceivePort? _mainReceivePort;
  static ReceivePort? _errorPort;
  static ReceivePort? _exitPort;
  static Future<SendPort?>? _spawnFuture;
  static int _nextMsgId = 1;
  static final Map<int, Completer<dynamic>> _pending = {};
  static Duration _requestTimeout = const Duration(milliseconds: 1500);

  @visibleForTesting
  static bool get isWorkerAlive => _workerIsolate != null && _workerSendPort != null;

  @visibleForTesting
  static void setRequestTimeoutForTest(Duration timeout) {
    _requestTimeout = timeout;
  }

  /// Identical word + `<word>` character 3-gram tokenization used during PyTorch training.
  static List<String> tokenizeText(String text) {
    final cleaned = text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
    final words = cleaned.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final tokens = <String>[];
    for (final w in words) {
      tokens.add(w);
      final padded = '<$w>';
      if (padded.length >= 3) {
        for (int i = 0; i <= padded.length - 3; i++) {
          tokens.add(padded.substring(i, i + 3));
        }
      }
    }
    return tokens.isEmpty ? ['<unk>'] : tokens;
  }

  static Future<void> _ensureAssetsLoaded() async {
    if (_assetsAttempted) return;
    _assetsAttempted = true;
    try {
      _nlpRawJson = await rootBundle.loadString('assets/ml/task_multitask_net.json');
    } catch (_) {
      _nlpRawJson = null;
    }
    try {
      _behaviorRawJson =
          await rootBundle.loadString('assets/ml/task_behavioral_net.json');
    } catch (_) {
      _behaviorRawJson = null;
    }
    try {
      _dropoffRawJson =
          await rootBundle.loadString('assets/ml/adherence_dropoff_net.json');
    } catch (_) {
      _dropoffRawJson = null;
    }
    try {
      _translatorRawJson =
          await rootBundle.loadString('assets/ml/medday_translator_net.json');
    } catch (_) {
      _translatorRawJson = null;
    }
  }

  static Future<SendPort?> _ensureWorker() async {
    if (_workerSendPort != null) return _workerSendPort;
    if (_spawnFuture != null) return _spawnFuture;

    _spawnFuture = _spawnWorkerInternal();
    try {
      return await _spawnFuture;
    } finally {
      _spawnFuture = null;
    }
  }

  static Future<SendPort?> _spawnWorkerInternal() async {
    await _ensureAssetsLoaded();
    try {
      final mainPort = ReceivePort();
      final errorPort = ReceivePort();
      final exitPort = ReceivePort();
      final readyCompleter = Completer<SendPort>();

      mainPort.listen((message) {
        if (message is SendPort) {
          if (!readyCompleter.isCompleted) {
            readyCompleter.complete(message);
          }
          return;
        }
        if (message is Map) {
          final id = message['id'] as int?;
          if (id != null) {
            final completer = _pending.remove(id);
            if (completer != null && !completer.isCompleted) {
              if (message['error'] != null) {
                completer.completeError(Exception(message['error'].toString()));
              } else {
                completer.complete(message['data']);
              }
            }
          }
        }
      });

      errorPort.listen((_) {
        _handleWorkerTermination();
      });

      exitPort.listen((_) {
        _handleWorkerTermination();
      });

      final isolate = await Isolate.spawn(
        _mlWorkerEntry,
        {
          'replyPort': mainPort.sendPort,
          'nlpJson': _nlpRawJson,
          'behaviorJson': _behaviorRawJson,
          'dropoffJson': _dropoffRawJson,
          'translatorJson': _translatorRawJson,
        },
        onError: errorPort.sendPort,
        onExit: exitPort.sendPort,
      );

      _mainReceivePort = mainPort;
      _errorPort = errorPort;
      _exitPort = exitPort;
      _workerIsolate = isolate;

      final sendPort = await readyCompleter.future.timeout(_requestTimeout);
      _workerSendPort = sendPort;
      return sendPort;
    } catch (_) {
      _handleWorkerTermination();
      return null;
    }
  }

  static void _handleWorkerTermination() {
    _workerSendPort = null;
    _workerIsolate = null;
    _mainReceivePort?.close();
    _mainReceivePort = null;
    _errorPort?.close();
    _errorPort = null;
    _exitPort?.close();
    _exitPort = null;

    final pendingCopy = Map<int, Completer<dynamic>>.from(_pending);
    _pending.clear();
    for (final c in pendingCopy.values) {
      if (!c.isCompleted) {
        c.completeError(StateError('ML worker isolate terminated'));
      }
    }
  }

  @visibleForTesting
  static Future<void> simulateWorkerCrashForTest() async {
    final iso = _workerIsolate;
    if (iso != null) {
      iso.kill(priority: Isolate.immediate);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    _handleWorkerTermination();
  }

  static Future<void> disposeWorker() async {
    final iso = _workerIsolate;
    _handleWorkerTermination();
    iso?.kill(priority: Isolate.immediate);
    _nlpCache.clear();
    _behaviorCache.clear();
    _dropoffCache.clear();
    _translationCache.clear();
  }

  static Future<T> _sendRequest<T>(
    String op,
    Map<String, dynamic> payload,
    T Function() fallback,
  ) async {
    Timer? watchdog;
    try {
      final sendPort = await _ensureWorker();
      if (sendPort == null) return fallback();

      final id = _nextMsgId++;
      final completer = Completer<dynamic>();
      _pending[id] = completer;

      watchdog = Timer(_requestTimeout, () {
        final pending = _pending.remove(id);
        if (pending != null && !pending.isCompleted) {
          pending.completeError(TimeoutException('ML worker timeout', _requestTimeout));
        }
      });

      sendPort.send({
        'id': id,
        'op': op,
        ...payload,
      });

      final raw = await completer.future;
      return raw as T;
    } catch (_) {
      return fallback();
    } finally {
      watchdog?.cancel();
    }
  }

  static void _putCache<V>(Map<String, V> cache, String key, V value) {
    if (cache.length >= _maxCacheSize) {
      cache.remove(cache.keys.first);
    }
    cache[key] = value;
  }

  static Future<TaskNlpMlPrediction> predictTaskNlp(String rawTitle) async {
    final trimmed = rawTitle.trim();
    if (trimmed.isEmpty) {
      return const TaskNlpMlPrediction(
        categoryTag: 'Personal',
        categoryConfidence: 0.0,
        priority: 'medium',
        priorityConfidence: 0.0,
        estimatedMinutes: 30,
      );
    }

    final cacheKey = trimmed.toLowerCase();
    final cached = _nlpCache[cacheKey];
    if (cached != null) return cached;

    final raw = await _sendRequest<Map<dynamic, dynamic>>(
      'nlp',
      {'title': trimmed},
      () => _fallbackTaskNlp(trimmed).toMap(),
    );
    final pred = TaskNlpMlPrediction.fromMap(raw);
    _putCache(_nlpCache, cacheKey, pred);
    return pred;
  }

  static Future<List<TaskNlpMlPrediction>> predictTaskNlpBatch(
    List<String> rawTitles,
  ) async {
    if (rawTitles.isEmpty) return const [];
    final results = List<TaskNlpMlPrediction?>.filled(rawTitles.length, null);
    final uncachedIndices = <int>[];
    final uncachedTitles = <String>[];

    for (int i = 0; i < rawTitles.length; i++) {
      final trimmed = rawTitles[i].trim();
      if (trimmed.isEmpty) {
        results[i] = const TaskNlpMlPrediction(
          categoryTag: 'Personal',
          categoryConfidence: 0.0,
          priority: 'medium',
          priorityConfidence: 0.0,
          estimatedMinutes: 30,
        );
        continue;
      }
      final cached = _nlpCache[trimmed.toLowerCase()];
      if (cached != null) {
        results[i] = cached;
      } else {
        uncachedIndices.add(i);
        uncachedTitles.add(trimmed);
      }
    }

    if (uncachedTitles.isNotEmpty) {
      final rawList = await _sendRequest<List<dynamic>>(
        'nlpBatch',
        {'titles': uncachedTitles},
        () => uncachedTitles.map((t) => _fallbackTaskNlp(t).toMap()).toList(),
      );
      for (int k = 0; k < uncachedIndices.length; k++) {
        final idx = uncachedIndices[k];
        final pred = TaskNlpMlPrediction.fromMap(
          rawList[k] as Map<dynamic, dynamic>,
        );
        _putCache(_nlpCache, uncachedTitles[k].toLowerCase(), pred);
        results[idx] = pred;
      }
    }

    return results.map((e) => e!).toList();
  }

  static Future<TaskBehaviorPrediction> predictTaskBehavior(
    TaskBehaviorInput input,
  ) async {
    final workerMap = input.toWorkerMap();
    final vec = workerMap['vec'] as List<double>;
    final cacheKey = vec.map((e) => e.toStringAsFixed(3)).join(',');
    final cached = _behaviorCache[cacheKey];
    if (cached != null) return cached;

    final raw = await _sendRequest<Map<dynamic, dynamic>>(
      'behavior',
      workerMap,
      () => _fallbackBehavior(
        hour: input.hour,
        estimatedMinutes: input.estimatedMinutes,
        rolloverCount: input.rolloverCount,
        isHighPriority: input.isHighPriority,
        hasScheduledTime: input.hasScheduledTime,
      ).toMap(),
    );
    final pred = TaskBehaviorPrediction.fromMap(raw);
    _putCache(_behaviorCache, cacheKey, pred);
    return pred;
  }

  static Future<List<TaskBehaviorPrediction>> predictTaskBehaviorBatch(
    List<TaskBehaviorInput> inputs,
  ) async {
    if (inputs.isEmpty) return const [];
    final results = List<TaskBehaviorPrediction?>.filled(inputs.length, null);
    final uncachedIndices = <int>[];
    final uncachedPayloads = <Map<String, dynamic>>[];
    final uncachedKeys = <String>[];

    for (int i = 0; i < inputs.length; i++) {
      final workerMap = inputs[i].toWorkerMap();
      final vec = workerMap['vec'] as List<double>;
      final cacheKey = vec.map((e) => e.toStringAsFixed(3)).join(',');
      final cached = _behaviorCache[cacheKey];
      if (cached != null) {
        results[i] = cached;
      } else {
        uncachedIndices.add(i);
        uncachedPayloads.add(workerMap);
        uncachedKeys.add(cacheKey);
      }
    }

    if (uncachedPayloads.isNotEmpty) {
      final rawList = await _sendRequest<List<dynamic>>(
        'behaviorBatch',
        {'items': uncachedPayloads},
        () => uncachedIndices
            .map((idx) {
              final inp = inputs[idx];
              return _fallbackBehavior(
                hour: inp.hour,
                estimatedMinutes: inp.estimatedMinutes,
                rolloverCount: inp.rolloverCount,
                isHighPriority: inp.isHighPriority,
                hasScheduledTime: inp.hasScheduledTime,
              ).toMap();
            })
            .toList(),
      );
      for (int k = 0; k < uncachedIndices.length; k++) {
        final idx = uncachedIndices[k];
        final pred = TaskBehaviorPrediction.fromMap(
          rawList[k] as Map<dynamic, dynamic>,
        );
        _putCache(_behaviorCache, uncachedKeys[k], pred);
        results[idx] = pred;
      }
    }

    return results.map((e) => e!).toList();
  }

  static Future<double> predictDropOffRisk(AdherenceRiskInput input) async {
    final workerMap = input.toWorkerMap();
    final vec = workerMap['vec'] as List<double>;
    final cacheKey = vec.map((e) => e.toStringAsFixed(3)).join(',');
    final cached = _dropoffCache[cacheKey];
    if (cached != null) return cached;

    final risk = await _sendRequest<double>(
      'dropoff',
      workerMap,
      () => _fallbackDropOff(
        rollingCompletionRate: input.rollingCompletionRate,
        rolloverCount: input.rolloverCount,
        medianOffsetMinutes: input.medianOffsetMinutes,
      ),
    );
    _putCache(_dropoffCache, cacheKey, risk);
    return risk;
  }

  static Future<List<double>> predictDropOffRiskBatch(
    List<AdherenceRiskInput> inputs,
  ) async {
    if (inputs.isEmpty) return const [];
    final results = List<double?>.filled(inputs.length, null);
    final uncachedIndices = <int>[];
    final uncachedPayloads = <Map<String, dynamic>>[];
    final uncachedKeys = <String>[];

    for (int i = 0; i < inputs.length; i++) {
      final workerMap = inputs[i].toWorkerMap();
      final vec = workerMap['vec'] as List<double>;
      final cacheKey = vec.map((e) => e.toStringAsFixed(3)).join(',');
      final cached = _dropoffCache[cacheKey];
      if (cached != null) {
        results[i] = cached;
      } else {
        uncachedIndices.add(i);
        uncachedPayloads.add(workerMap);
        uncachedKeys.add(cacheKey);
      }
    }

    if (uncachedPayloads.isNotEmpty) {
      final rawList = await _sendRequest<List<dynamic>>(
        'dropoffBatch',
        {'items': uncachedPayloads},
        () => uncachedIndices
            .map((idx) {
              final inp = inputs[idx];
              return _fallbackDropOff(
                rollingCompletionRate: inp.rollingCompletionRate,
                rolloverCount: inp.rolloverCount,
                medianOffsetMinutes: inp.medianOffsetMinutes,
              );
            })
            .toList(),
      );
      for (int k = 0; k < uncachedIndices.length; k++) {
        final idx = uncachedIndices[k];
        final risk = (rawList[k] as num).toDouble().clamp(0.0, 1.0);
        _putCache(_dropoffCache, uncachedKeys[k], risk);
        results[idx] = risk;
      }
    }

    return results.map((e) => e!).toList();
  }

  static Future<String> translateText(
    String englishText,
    String targetLangCode,
  ) async {
    final trimmed = englishText.trim();
    if (trimmed.isEmpty || targetLangCode == 'en') return englishText;
    final cacheKey = '$targetLangCode::$trimmed';
    final cached = _translationCache[cacheKey];
    if (cached != null) return cached;

    final out = await _sendRequest<String>(
      'translate',
      {'text': trimmed, 'lang': targetLangCode},
      () => _fallbackTranslate(trimmed, targetLangCode),
    );
    _putCache(_translationCache, cacheKey, out);
    return out;
  }

  static Future<List<String>> translateBatch(
    List<String> englishTexts,
    String targetLangCode,
  ) async {
    if (englishTexts.isEmpty) return const [];
    if (targetLangCode == 'en') return List<String>.from(englishTexts);

    final results = List<String?>.filled(englishTexts.length, null);
    final uncachedIndices = <int>[];
    final uncachedTexts = <String>[];

    for (int i = 0; i < englishTexts.length; i++) {
      final trimmed = englishTexts[i].trim();
      if (trimmed.isEmpty) {
        results[i] = englishTexts[i];
        continue;
      }
      final cacheKey = '$targetLangCode::$trimmed';
      final cached = _translationCache[cacheKey];
      if (cached != null) {
        results[i] = cached;
      } else {
        uncachedIndices.add(i);
        uncachedTexts.add(trimmed);
      }
    }

    if (uncachedTexts.isNotEmpty) {
      final rawList = await _sendRequest<List<dynamic>>(
        'translateBatch',
        {'texts': uncachedTexts, 'lang': targetLangCode},
        () => uncachedTexts
            .map((t) => _fallbackTranslate(t, targetLangCode))
            .toList(),
      );
      for (int k = 0; k < uncachedIndices.length; k++) {
        final idx = uncachedIndices[k];
        final translated = rawList[k].toString();
        _putCache(_translationCache, '$targetLangCode::${uncachedTexts[k]}', translated);
        results[idx] = translated;
      }
    }

    return results.map((e) => e!).toList();
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PERSISTENT WORKER ISOLATE WITH FLAT FLOAT32LIST BUFFERS
// ─────────────────────────────────────────────────────────────────────────────

void _mlWorkerEntry(Map<String, dynamic> initArgs) {
  final replyPort = initArgs['replyPort'] as SendPort;
  final workerPort = ReceivePort();

  final nlpModel = _CompiledNlpModel.tryCompile(initArgs['nlpJson'] as String?);
  final behaviorModel =
      _CompiledBehaviorModel.tryCompile(initArgs['behaviorJson'] as String?);
  final dropoffModel =
      _CompiledDropoffModel.tryCompile(initArgs['dropoffJson'] as String?);
  final translatorModel =
      _CompiledTranslatorModel.tryCompile(initArgs['translatorJson'] as String?);

  replyPort.send(workerPort.sendPort);

  workerPort.listen((message) {
    if (message is! Map) return;
    final id = message['id'] as int?;
    final op = message['op']?.toString();
    if (id == null || op == null) return;

    try {
      switch (op) {
        case 'nlp':
          final title = message['title']?.toString() ?? '';
          final res = nlpModel?.predict(title) ?? _fallbackTaskNlp(title);
          replyPort.send({'id': id, 'data': res.toMap()});
          break;
        case 'nlpBatch':
          final titles = (message['titles'] as List?) ?? const [];
          final out = titles
              .map((t) {
                final title = t.toString();
                return (nlpModel?.predict(title) ?? _fallbackTaskNlp(title)).toMap();
              })
              .toList();
          replyPort.send({'id': id, 'data': out});
          break;
        case 'behavior':
          final res = behaviorModel?.predictFromMap(message) ??
              _fallbackBehaviorFromMap(message);
          replyPort.send({'id': id, 'data': res.toMap()});
          break;
        case 'behaviorBatch':
          final items = (message['items'] as List?) ?? const [];
          final out = items
              .map((item) {
                final m = item as Map;
                return (behaviorModel?.predictFromMap(m) ??
                        _fallbackBehaviorFromMap(m))
                    .toMap();
              })
              .toList();
          replyPort.send({'id': id, 'data': out});
          break;
        case 'dropoff':
          final risk = dropoffModel?.predictFromMap(message) ??
              _fallbackDropOffFromMap(message);
          replyPort.send({'id': id, 'data': risk});
          break;
        case 'dropoffBatch':
          final items = (message['items'] as List?) ?? const [];
          final out = items
              .map((item) {
                final m = item as Map;
                return dropoffModel?.predictFromMap(m) ??
                    _fallbackDropOffFromMap(m);
              })
              .toList();
          replyPort.send({'id': id, 'data': out});
          break;
        case 'translate':
          final text = message['text']?.toString() ?? '';
          final lang = message['lang']?.toString() ?? 'en';
          final out = translatorModel?.translate(text, lang) ??
              _fallbackTranslate(text, lang);
          replyPort.send({'id': id, 'data': out});
          break;
        case 'translateBatch':
          final texts = (message['texts'] as List?) ?? const [];
          final lang = message['lang']?.toString() ?? 'en';
          final out = texts
              .map((t) {
                final s = t.toString();
                return translatorModel?.translate(s, lang) ??
                    _fallbackTranslate(s, lang);
              })
              .toList();
          replyPort.send({'id': id, 'data': out});
          break;
        default:
          replyPort.send({'id': id, 'error': 'Unknown op: $op'});
      }
    } catch (e) {
      replyPort.send({'id': id, 'error': e.toString()});
    }
  });
}

Float32List _toFloat32List(dynamic raw) {
  final list = raw as List;
  final out = Float32List(list.length);
  for (int i = 0; i < list.length; i++) {
    out[i] = (list[i] as num).toDouble();
  }
  return out;
}

Float32List _flattenMatrix(dynamic raw, int expectedCols) {
  final rows = raw as List;
  final rowCount = rows.length;
  final out = Float32List(rowCount * expectedCols);
  for (int r = 0; r < rowCount; r++) {
    final row = rows[r] as List;
    final base = r * expectedCols;
    for (int c = 0; c < expectedCols; c++) {
      out[base + c] = (row[c] as num).toDouble();
    }
  }
  return out;
}

Float32List _layerNormF32(
  Float32List x,
  Float32List weight,
  Float32List bias, {
  double eps = 1e-5,
}) {
  final n = x.length;
  double mean = 0.0;
  for (int i = 0; i < n; i++) {
    mean += x[i];
  }
  mean /= n;

  double variance = 0.0;
  for (int i = 0; i < n; i++) {
    final d = x[i] - mean;
    variance += d * d;
  }
  variance /= n;

  final invStd = 1.0 / math.sqrt(variance + eps);
  final out = Float32List(n);
  for (int i = 0; i < n; i++) {
    out[i] = ((x[i] - mean) * invStd) * weight[i] + bias[i];
  }
  return out;
}

Float32List _linearF32(
  Float32List x,
  Float32List weightFlat,
  Float32List bias,
) {
  final outDim = bias.length;
  final inDim = x.length;
  final out = Float32List(outDim);
  for (int i = 0; i < outDim; i++) {
    double acc = bias[i];
    final base = i * inDim;
    for (int j = 0; j < inDim; j++) {
      acc += weightFlat[base + j] * x[j];
    }
    out[i] = acc;
  }
  return out;
}

double _geluScalar(double x) {
  const c = 0.7978845608028654; // sqrt(2 / pi)
  final inner = c * (x + 0.044715 * x * x * x);
  final clamped = inner.clamp(-20.0, 20.0);
  final e2 = math.exp(2.0 * clamped);
  final tanhVal = (e2 - 1.0) / (e2 + 1.0);
  return 0.5 * x * (1.0 + tanhVal);
}

Float32List _geluF32(Float32List x) {
  final out = Float32List(x.length);
  for (int i = 0; i < x.length; i++) {
    out[i] = _geluScalar(x[i]);
  }
  return out;
}

List<double> _softmaxF32(Float32List logits) {
  double maxVal = logits[0];
  for (int i = 1; i < logits.length; i++) {
    if (logits[i] > maxVal) maxVal = logits[i];
  }
  final exps = List<double>.filled(logits.length, 0.0);
  double sum = 0.0;
  for (int i = 0; i < logits.length; i++) {
    final e = math.exp(logits[i] - maxVal);
    exps[i] = e;
    sum += e;
  }
  for (int i = 0; i < exps.length; i++) {
    exps[i] /= sum;
  }
  return exps;
}

double _sigmoid(double z) {
  if (z >= 0) {
    return 1.0 / (1.0 + math.exp(-z));
  }
  final ez = math.exp(z);
  return ez / (1.0 + ez);
}

class _CompiledNlpModel {
  final Map<String, int> vocab;
  final List<String> categories;
  final List<String> priorities;
  final int embDim;
  final Float32List embFlat;
  final Float32List normW;
  final Float32List normB;
  final Float32List fcW;
  final Float32List fcB;
  final Float32List catW;
  final Float32List catB;
  final Float32List prioW;
  final Float32List prioB;
  final Float32List durW;
  final Float32List durB;

  const _CompiledNlpModel({
    required this.vocab,
    required this.categories,
    required this.priorities,
    required this.embDim,
    required this.embFlat,
    required this.normW,
    required this.normB,
    required this.fcW,
    required this.fcB,
    required this.catW,
    required this.catB,
    required this.prioW,
    required this.prioB,
    required this.durW,
    required this.durB,
  });

  static _CompiledNlpModel? tryCompile(String? jsonStr) {
    if (jsonStr == null || jsonStr.isEmpty) return null;
    try {
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      final vocab = (decoded['vocab'] as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, (v as num).toInt()));
      final categories =
          (decoded['categories'] as List).map((e) => e.toString()).toList();
      final priorities =
          (decoded['priorities'] as List).map((e) => e.toString()).toList();
      final w = decoded['weights'] as Map<String, dynamic>;

      final normW = _toFloat32List(w['norm_weight']);
      final embDim = normW.length;
      final fcB = _toFloat32List(w['fc_bias']);
      final hidDim = fcB.length;

      return _CompiledNlpModel(
        vocab: vocab,
        categories: categories,
        priorities: priorities,
        embDim: embDim,
        embFlat: _flattenMatrix(w['emb'], embDim),
        normW: normW,
        normB: _toFloat32List(w['norm_bias']),
        fcW: _flattenMatrix(w['fc_weight'], embDim),
        fcB: fcB,
        catW: _flattenMatrix(w['cat_weight'], hidDim),
        catB: _toFloat32List(w['cat_bias']),
        prioW: _flattenMatrix(w['prio_weight'], hidDim),
        prioB: _toFloat32List(w['prio_bias']),
        durW: _flattenMatrix(w['dur_weight'], hidDim),
        durB: _toFloat32List(w['dur_bias']),
      );
    } catch (_) {
      return null;
    }
  }

  TaskNlpMlPrediction predict(String rawTitle) {
    final tokens = OnDeviceMlService.tokenizeText(rawTitle);
    final unkIdx = vocab['<unk>'] ?? 0;
    final pooled = Float32List(embDim);

    for (final tok in tokens) {
      final idx = vocab[tok] ?? unkIdx;
      final base = idx * embDim;
      for (int j = 0; j < embDim; j++) {
        pooled[j] += embFlat[base + j];
      }
    }
    final invLen = 1.0 / tokens.length;
    for (int j = 0; j < embDim; j++) {
      pooled[j] *= invLen;
    }

    final normed = _layerNormF32(pooled, normW, normB);
    final hidden = _geluF32(_linearF32(normed, fcW, fcB));

    final catProbs = _softmaxF32(_linearF32(hidden, catW, catB));
    final prioProbs = _softmaxF32(_linearF32(hidden, prioW, prioB));
    final durOut = _linearF32(hidden, durW, durB)[0];

    int bestCat = 0;
    for (int i = 1; i < catProbs.length; i++) {
      if (catProbs[i] > catProbs[bestCat]) bestCat = i;
    }
    int bestPrio = 0;
    for (int i = 1; i < prioProbs.length; i++) {
      if (prioProbs[i] > prioProbs[bestPrio]) bestPrio = i;
    }

    final estMins = (durOut * 60.0).round().clamp(10, 180);
    return TaskNlpMlPrediction(
      categoryTag: categories[bestCat],
      categoryConfidence: catProbs[bestCat],
      priority: priorities[bestPrio].toLowerCase(),
      priorityConfidence: prioProbs[bestPrio],
      estimatedMinutes: estMins,
      usedNeuralWeights: true,
    );
  }
}

class _CompiledBehaviorModel {
  final List<String> buckets;
  final Float32List fc1W;
  final Float32List fc1B;
  final Float32List normW;
  final Float32List normB;
  final Float32List fc2W;
  final Float32List fc2B;
  final Float32List deferW;
  final Float32List deferB;
  final Float32List bucketW;
  final Float32List bucketB;

  const _CompiledBehaviorModel({
    required this.buckets,
    required this.fc1W,
    required this.fc1B,
    required this.normW,
    required this.normB,
    required this.fc2W,
    required this.fc2B,
    required this.deferW,
    required this.deferB,
    required this.bucketW,
    required this.bucketB,
  });

  static _CompiledBehaviorModel? tryCompile(String? jsonStr) {
    if (jsonStr == null || jsonStr.isEmpty) return null;
    try {
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      final buckets =
          (decoded['buckets'] as List).map((e) => e.toString()).toList();
      final w = decoded['weights'] as Map<String, dynamic>;
      final fc1B = _toFloat32List(w['fc1_bias']);
      final fc2B = _toFloat32List(w['fc2_bias']);
      return _CompiledBehaviorModel(
        buckets: buckets,
        fc1W: _flattenMatrix(w['fc1_weight'], 10),
        fc1B: fc1B,
        normW: _toFloat32List(w['norm_weight']),
        normB: _toFloat32List(w['norm_bias']),
        fc2W: _flattenMatrix(w['fc2_weight'], fc1B.length),
        fc2B: fc2B,
        deferW: _flattenMatrix(w['defer_weight'], fc2B.length),
        deferB: _toFloat32List(w['defer_bias']),
        bucketW: _flattenMatrix(w['bucket_weight'], fc2B.length),
        bucketB: _toFloat32List(w['bucket_bias']),
      );
    } catch (_) {
      return null;
    }
  }

  TaskBehaviorPrediction predictFromMap(Map<dynamic, dynamic> map) {
    final vec = _toFloat32List(map['vec']);
    final h1 = _geluF32(_layerNormF32(_linearF32(vec, fc1W, fc1B), normW, normB));
    final h2 = _geluF32(_linearF32(h1, fc2W, fc2B));
    final deferLogit = _linearF32(h2, deferW, deferB)[0];
    final bucketProbs = _softmaxF32(_linearF32(h2, bucketW, bucketB));

    int bestBucket = 0;
    for (int i = 1; i < bucketProbs.length; i++) {
      if (bucketProbs[i] > bucketProbs[bestBucket]) bestBucket = i;
    }

    return TaskBehaviorPrediction(
      deferralRiskProbability: _sigmoid(deferLogit),
      recommendedBucket: buckets[bestBucket],
      usedNeuralWeights: true,
    );
  }
}

class _CompiledDropoffModel {
  final Float32List fc1W;
  final Float32List fc1B;
  final Float32List normW;
  final Float32List normB;
  final Float32List fc2W;
  final Float32List fc2B;
  final Float32List missW;
  final Float32List missB;

  const _CompiledDropoffModel({
    required this.fc1W,
    required this.fc1B,
    required this.normW,
    required this.normB,
    required this.fc2W,
    required this.fc2B,
    required this.missW,
    required this.missB,
  });

  static _CompiledDropoffModel? tryCompile(String? jsonStr) {
    if (jsonStr == null || jsonStr.isEmpty) return null;
    try {
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      final w = decoded['weights'] as Map<String, dynamic>;
      final fc1B = _toFloat32List(w['fc1_bias']);
      final fc2B = _toFloat32List(w['fc2_bias']);
      return _CompiledDropoffModel(
        fc1W: _flattenMatrix(w['fc1_weight'], 9),
        fc1B: fc1B,
        normW: _toFloat32List(w['norm_weight']),
        normB: _toFloat32List(w['norm_bias']),
        fc2W: _flattenMatrix(w['fc2_weight'], fc1B.length),
        fc2B: fc2B,
        missW: _flattenMatrix(w['miss_weight'], fc2B.length),
        missB: _toFloat32List(w['miss_bias']),
      );
    } catch (_) {
      return null;
    }
  }

  double predictFromMap(Map<dynamic, dynamic> map) {
    final vec = _toFloat32List(map['vec']);
    final h1 = _geluF32(_layerNormF32(_linearF32(vec, fc1W, fc1B), normW, normB));
    final h2 = _geluF32(_linearF32(h1, fc2W, fc2B));
    final missLogit = _linearF32(h2, missW, missB)[0];
    return _sigmoid(missLogit).clamp(0.0, 1.0);
  }
}

TaskNlpMlPrediction _fallbackTaskNlp(String rawTitle) {
  final lower = rawTitle.toLowerCase();
  String cat = 'Personal';
  int dur = 30;
  if (RegExp(r'bill|tax|bank|invoice|rent|budget|pay').hasMatch(lower)) {
    cat = 'Finance';
    dur = 20;
  } else if (RegExp(r'slide|meeting|mtg|email|sprint|review|client|deck').hasMatch(lower)) {
    cat = 'Work';
    dur = 45;
  } else if (RegExp(r'doctor|doc|rx|gym|run|workout|dentist|water').hasMatch(lower)) {
    cat = 'Health';
    dur = 30;
  } else if (RegExp(r'study|read|exam|chapter|homework|hw|notes').hasMatch(lower)) {
    cat = 'Study';
    dur = 60;
  } else if (RegExp(r'clean|grocer|laundry|kitchen|trash|vacuum').hasMatch(lower)) {
    cat = 'Home';
    dur = 25;
  }

  final prio = RegExp(r'urgent|asap|critical|immediately|before 5').hasMatch(lower)
      ? 'high'
      : 'medium';

  return TaskNlpMlPrediction(
    categoryTag: cat,
    categoryConfidence: 0.72,
    priority: prio,
    priorityConfidence: 0.68,
    estimatedMinutes: dur,
    usedNeuralWeights: false,
  );
}

TaskBehaviorPrediction _fallbackBehavior({
  required int hour,
  required int estimatedMinutes,
  required int rolloverCount,
  required bool isHighPriority,
  required bool hasScheduledTime,
}) {
  final risk = ((rolloverCount / 5.0) * 0.5 +
          (estimatedMinutes / 120.0) * 0.3 +
          (hasScheduledTime ? 0.0 : 0.2))
      .clamp(0.0, 0.95);
  final bucket = isHighPriority
      ? 'Morning'
      : (hour < 12 ? 'Morning' : (hour < 17 ? 'Afternoon' : 'Evening'));
  return TaskBehaviorPrediction(
    deferralRiskProbability: risk,
    recommendedBucket: bucket,
    usedNeuralWeights: false,
  );
}

TaskBehaviorPrediction _fallbackBehaviorFromMap(Map<dynamic, dynamic> map) {
  return _fallbackBehavior(
    hour: (map['hour'] as num?)?.toInt() ?? 10,
    estimatedMinutes: (map['estimatedMinutes'] as num?)?.toInt() ?? 30,
    rolloverCount: (map['rolloverCount'] as num?)?.toInt() ?? 0,
    isHighPriority: map['isHighPriority'] as bool? ?? false,
    hasScheduledTime: map['hasScheduledTime'] as bool? ?? false,
  );
}

double _fallbackDropOff({
  required double rollingCompletionRate,
  required int rolloverCount,
  required double medianOffsetMinutes,
}) {
  return ((1.0 - rollingCompletionRate) * 0.6 +
          (rolloverCount / 5.0) * 0.25 +
          (medianOffsetMinutes / 90.0) * 0.15)
      .clamp(0.0, 1.0);
}

double _fallbackDropOffFromMap(Map<dynamic, dynamic> map) {
  return _fallbackDropOff(
    rollingCompletionRate:
        (map['rollingCompletionRate'] as num?)?.toDouble() ?? 0.8,
    rolloverCount: (map['rolloverCount'] as num?)?.toInt() ?? 0,
    medianOffsetMinutes: (map['medianOffsetMinutes'] as num?)?.toDouble() ?? 0.0,
  );
}

double _tanh(double x) {
  final c = x.clamp(-20.0, 20.0);
  final e2 = math.exp(2.0 * c);
  return (e2 - 1.0) / (e2 + 1.0);
}

Float32List _gruStepF32(
  Float32List input,
  Float32List prevHidden,
  Float32List weightIh,
  Float32List weightHh,
  Float32List biasIh,
  Float32List biasHh,
  int inDim,
  int hidDim,
) {
  final gates3 = hidDim * 3;
  final gi = Float32List(gates3);
  final gh = Float32List(gates3);

  for (int i = 0; i < gates3; i++) {
    double accI = biasIh[i];
    final baseI = i * inDim;
    for (int j = 0; j < inDim; j++) {
      accI += weightIh[baseI + j] * input[j];
    }
    gi[i] = accI;

    double accH = biasHh[i];
    final baseH = i * hidDim;
    for (int j = 0; j < hidDim; j++) {
      accH += weightHh[baseH + j] * prevHidden[j];
    }
    gh[i] = accH;
  }

  final nextHidden = Float32List(hidDim);
  for (int i = 0; i < hidDim; i++) {
    final r = _sigmoid(gi[i] + gh[i]);
    final z = _sigmoid(gi[hidDim + i] + gh[hidDim + i]);
    final n = _tanh(gi[2 * hidDim + i] + r * gh[2 * hidDim + i]);
    nextHidden[i] = (1.0 - z) * n + z * prevHidden[i];
  }
  return nextHidden;
}

class _CompiledTranslatorModel {
  final Map<String, int> srcVocab;
  final List<String> idToTgtToken;
  final Map<String, int> tgtVocab;
  final int embDim;
  final int hidDim;
  final Float32List srcEmb;
  final Float32List encWeightIh;
  final Float32List encWeightHh;
  final Float32List encBiasIh;
  final Float32List encBiasHh;
  final Float32List tgtEmb;
  final Float32List decWeightIh;
  final Float32List decWeightHh;
  final Float32List decBiasIh;
  final Float32List decBiasHh;
  final Float32List outWeight;
  final Float32List outBias;

  const _CompiledTranslatorModel({
    required this.srcVocab,
    required this.idToTgtToken,
    required this.tgtVocab,
    required this.embDim,
    required this.hidDim,
    required this.srcEmb,
    required this.encWeightIh,
    required this.encWeightHh,
    required this.encBiasIh,
    required this.encBiasHh,
    required this.tgtEmb,
    required this.decWeightIh,
    required this.decWeightHh,
    required this.decBiasIh,
    required this.decBiasHh,
    required this.outWeight,
    required this.outBias,
  });

  static _CompiledTranslatorModel? tryCompile(String? jsonStr) {
    if (jsonStr == null || jsonStr.isEmpty) return null;
    try {
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      final srcVocab = (decoded['src_vocab'] as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, (v as num).toInt()));
      final tgtVocab = (decoded['tgt_vocab'] as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, (v as num).toInt()));
      final embDim = (decoded['emb_dim'] as num).toInt();
      final hidDim = (decoded['hid_dim'] as num).toInt();
      final w = decoded['weights'] as Map<String, dynamic>;

      final idToTgt = List<String>.filled(tgtVocab.length, '<unk>');
      tgtVocab.forEach((tok, idx) {
        if (idx >= 0 && idx < idToTgt.length) idToTgt[idx] = tok;
      });

      return _CompiledTranslatorModel(
        srcVocab: srcVocab,
        idToTgtToken: idToTgt,
        tgtVocab: tgtVocab,
        embDim: embDim,
        hidDim: hidDim,
        srcEmb: _flattenMatrix(w['src_emb.weight'], embDim),
        encWeightIh: _flattenMatrix(w['enc_gru.weight_ih_l0'], embDim),
        encWeightHh: _flattenMatrix(w['enc_gru.weight_hh_l0'], hidDim),
        encBiasIh: _toFloat32List(w['enc_gru.bias_ih_l0']),
        encBiasHh: _toFloat32List(w['enc_gru.bias_hh_l0']),
        tgtEmb: _flattenMatrix(w['tgt_emb.weight'], embDim),
        decWeightIh: _flattenMatrix(w['dec_gru.weight_ih_l0'], embDim + hidDim),
        decWeightHh: _flattenMatrix(w['dec_gru.weight_hh_l0'], hidDim),
        decBiasIh: _toFloat32List(w['dec_gru.bias_ih_l0']),
        decBiasHh: _toFloat32List(w['dec_gru.bias_hh_l0']),
        outWeight: _flattenMatrix(w['out_proj.weight'], hidDim * 2),
        outBias: _toFloat32List(w['out_proj.bias']),
      );
    } catch (_) {
      return null;
    }
  }

  static List<String> _tokenizeUnicode(String text) {
    final matches =
        RegExp(r'[^\W_]+|[^\w\s]', unicode: true).allMatches(text.toLowerCase());
    final tokens = matches.map((m) => m.group(0)!).toList();
    return tokens.isEmpty ? ['<unk>'] : tokens;
  }

  String translate(String englishText, String targetLangCode) {
    final sosId = tgtVocab['<sos_$targetLangCode>'];
    if (sosId == null) return englishText;
    final eosId = tgtVocab['<eos>'] ?? 2;
    final unkId = srcVocab['<unk>'] ?? 1;

    final srcTokens = _tokenizeUnicode(englishText);
    final srcIds = <int>[
      for (final tok in srcTokens) srcVocab[tok] ?? unkId,
      srcVocab['<eos>'] ?? 2,
    ];

    // 1. Encode source sequence
    final encStates = <Float32List>[];
    var hidden = Float32List(hidDim);
    for (final sid in srcIds) {
      final embSlice = Float32List(embDim);
      final base = sid * embDim;
      for (int i = 0; i < embDim; i++) {
        embSlice[i] = srcEmb[base + i];
      }
      hidden = _gruStepF32(
        embSlice,
        hidden,
        encWeightIh,
        encWeightHh,
        encBiasIh,
        encBiasHh,
        embDim,
        hidDim,
      );
      encStates.add(hidden);
    }

    // 2. Greedy autoregressive decoding (maxLen = 24) with Dot-Product Attention
    final decodedTokens = <String>[];
    int currentToken = sosId;
    final scale = 1.0 / math.sqrt(hidDim.toDouble());
    final ts = encStates.length;
    final decIn = Float32List(embDim + hidDim);
    final outConcat = Float32List(hidDim * 2);

    for (int step = 0; step < 24; step++) {
      // Scaled dot-product attention
      final scores = Float32List(ts);
      double maxScore = -1e9;
      for (int t = 0; t < ts; t++) {
        final enc = encStates[t];
        double dot = 0.0;
        for (int h = 0; h < hidDim; h++) {
          dot += hidden[h] * enc[h];
        }
        final s = dot * scale;
        scores[t] = s;
        if (s > maxScore) maxScore = s;
      }

      double sumExp = 0.0;
      for (int t = 0; t < ts; t++) {
        final e = math.exp(scores[t] - maxScore);
        scores[t] = e;
        sumExp += e;
      }
      final context = Float32List(hidDim);
      for (int t = 0; t < ts; t++) {
        final w = scores[t] / sumExp;
        final enc = encStates[t];
        for (int h = 0; h < hidDim; h++) {
          context[h] += w * enc[h];
        }
      }

      final embBase = currentToken * embDim;
      for (int i = 0; i < embDim; i++) {
        decIn[i] = tgtEmb[embBase + i];
      }
      for (int i = 0; i < hidDim; i++) {
        decIn[embDim + i] = context[i];
      }

      hidden = _gruStepF32(
        decIn,
        hidden,
        decWeightIh,
        decWeightHh,
        decBiasIh,
        decBiasHh,
        embDim + hidDim,
        hidDim,
      );

      for (int i = 0; i < hidDim; i++) {
        outConcat[i] = hidden[i];
        outConcat[hidDim + i] = context[i];
      }

      final vocabLen = outBias.length;
      int bestId = eosId;
      double bestLogit = -1e18;
      for (int v = 0; v < vocabLen; v++) {
        if (v == 0) continue; // ignore <pad>
        double logit = outBias[v];
        final rowBase = v * (hidDim * 2);
        for (int k = 0; k < hidDim * 2; k++) {
          logit += outWeight[rowBase + k] * outConcat[k];
        }
        if (logit > bestLogit) {
          bestLogit = logit;
          bestId = v;
        }
      }

      if (bestId == eosId) break;
      final tok = bestId < idToTgtToken.length ? idToTgtToken[bestId] : '';
      if (tok.isNotEmpty && !tok.startsWith('<')) {
        decodedTokens.add(tok);
      }
      currentToken = bestId;
    }

    if (decodedTokens.isEmpty) return _fallbackTranslate(englishText, targetLangCode);
    return _detokenize(decodedTokens, englishText);
  }

  static String _detokenize(List<String> tokens, String sourceText) {
    final buf = StringBuffer();
    for (int i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      if (i > 0 && !RegExp(r'^[,.;:!?%)]$').hasMatch(tok)) {
        buf.write(' ');
      }
      buf.write(tok);
    }
    final joined = buf.toString().trim();
    if (joined.isEmpty) return sourceText;
    final startsUpper =
        sourceText.isNotEmpty && sourceText[0] == sourceText[0].toUpperCase() && sourceText[0] != sourceText[0].toLowerCase();
    if (startsUpper && joined.isNotEmpty) {
      return joined[0].toUpperCase() + joined.substring(1);
    }
    return joined;
  }
}

String _fallbackTranslate(String englishText, String targetLangCode) {
  const dict = <String, Map<String, String>>{
    'Home': {'es': 'Inicio', 'fr': 'Accueil', 'de': 'Startseite', 'ar': 'الرئيسية', 'ur': 'ہوم', 'hi': 'होम'},
    'Medications': {'es': 'Medicamentos', 'fr': 'Médicaments', 'de': 'Medikamente', 'ar': 'الأدوية', 'ur': 'ادویات', 'hi': 'दवाइयाँ'},
    'Insights': {'es': 'Estadísticas', 'fr': 'Analyses', 'de': 'Einblicke', 'ar': 'الإحصائيات', 'ur': 'جائزہ', 'hi': 'इनसाइट्स'},
    'Settings': {'es': 'Ajustes', 'fr': 'Paramètres', 'de': 'Einstellungen', 'ar': 'الإعدادات', 'ur': 'ترتیبات', 'hi': 'सेटिंग्स'},
    'Language': {'es': 'Idioma', 'fr': 'Langue', 'de': 'Sprache', 'ar': 'اللغة', 'ur': 'زبان', 'hi': 'भाषा'},
    'Add Medication': {'es': 'Agregar medicamento', 'fr': 'Ajouter un médicament', 'de': 'Medikament hinzufügen', 'ar': 'إضافة دواء', 'ur': 'دوا شامل کریں', 'hi': 'दवा जोड़ें'},
    'Add Task': {'es': 'Agregar tarea', 'fr': 'Ajouter une tâche', 'de': 'Aufgabe hinzufügen', 'ar': 'إضافة مهمة', 'ur': 'کام شامل کریں', 'hi': 'कार्य जोड़ें'},
    'Save': {'es': 'Guardar', 'fr': 'Enregistrer', 'de': 'Speichern', 'ar': 'حفظ', 'ur': 'محفوظ کریں', 'hi': 'सहेजें'},
    'Cancel': {'es': 'Cancelar', 'fr': 'Annuler', 'de': 'Abbrechen', 'ar': 'إلغاء', 'ur': 'منسوخ کریں', 'hi': 'रद्द करें'},
    'Today': {'es': 'Hoy', 'fr': "Aujourd'hui", 'de': 'Heute', 'ar': 'اليوم', 'ur': 'آج', 'hi': 'आज'},
  };
  return dict[englishText]?[targetLangCode] ?? englishText;
}
