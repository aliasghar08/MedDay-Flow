import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:flutter/services.dart' show rootBundle;

/// Input features for [TaskMLService.predictTaskIntent].
class TaskIntentInput {
  final String title;
  final String? explicitCategory;
  final int? explicitDurationMinutes;
  final int? scheduledTimeMinutes;
  final int rolloverCount;
  final double historicalCompletionRate;
  final String? preferredSlot;

  const TaskIntentInput({
    required this.title,
    this.explicitCategory,
    this.explicitDurationMinutes,
    this.scheduledTimeMinutes,
    this.rolloverCount = 0,
    this.historicalCompletionRate = 0.75,
    this.preferredSlot,
  });
}

/// Output of on-device task intent & deferral risk inference.
class TaskIntentPrediction {
  final String predictedCategory;
  final int estimatedDurationMinutes;
  final String optimalSlot; // Morning, Afternoon, Evening, Night
  final double deferralRiskScore; // 0.0 - 1.0
  final double confidence; // 0.0 - 1.0
  final bool shouldNudgeReschedule;
  final bool shouldSuggestSubtaskSplit;

  const TaskIntentPrediction({
    required this.predictedCategory,
    required this.estimatedDurationMinutes,
    required this.optimalSlot,
    required this.deferralRiskScore,
    required this.confidence,
    required this.shouldNudgeReschedule,
    required this.shouldSuggestSubtaskSplit,
  });

  /// Recommended clock minute-of-day corresponding to [optimalSlot].
  int get suggestedTimeMinutes {
    switch (optimalSlot) {
      case 'Morning':
        return 9 * 60;
      case 'Afternoon':
        return 13 * 60 + 30;
      case 'Evening':
        return 18 * 60;
      case 'Night':
        return 21 * 60;
      default:
        return 10 * 60;
    }
  }
}

/// Pure-Dart on-device Task Intent & Deferral Risk ML service.
///
/// Loads compact deterministic weights from `assets/ml/task_intent_weights.json`
/// and runs inference off the UI thread via `Isolate.run(...)`.
class TaskMLService {
  static const String assetPath = 'assets/ml/task_intent_weights.json';
  static Map<String, dynamic>? _cachedWeights;

  static const Map<String, dynamic> _fallbackWeights = {
    'categories': ['Work', 'Health', 'Errands', 'Home', 'Personal', 'Study'],
    'slots': ['Morning', 'Afternoon', 'Evening', 'Night'],
    'categoryDefaultDurations': [45, 30, 30, 30, 25, 60],
    'categoryDefaultSlots': [
      [1.6, 1.3, 0.3, 0.1],
      [1.4, 0.8, 1.0, 0.6],
      [0.8, 1.5, 1.0, 0.1],
      [0.6, 0.9, 1.5, 0.4],
      [0.8, 0.9, 1.3, 1.1],
      [1.4, 1.2, 0.9, 0.4],
    ],
    'deferralLogisticWeights': {
      'bias': -1.35,
      'durationOver45': 0.85,
      'untimed': 0.65,
      'slotMismatch': 0.90,
      'rolloverWeight': 0.62,
      'lowCompletionRate': 0.95,
      'longTitle': 0.35,
    },
    'vocab': {
      'report': {
        'cat': [2.2, 0.0, 0.0, 0.0, 0.0, 0.4],
        'slot': [1.4, 1.1, 0.2, 0.0],
        'dur': 60,
      },
      'doctor': {
        'cat': [0.0, 2.5, 0.6, 0.0, 0.2, 0.0],
        'slot': [1.4, 1.3, 0.2, 0.0],
        'dur': 60,
      },
      'workout': {
        'cat': [0.0, 2.4, 0.0, 0.1, 0.5, 0.0],
        'slot': [1.5, 0.6, 1.2, 0.1],
        'dur': 45,
      },
      'grocery': {
        'cat': [0.0, 0.2, 2.5, 0.6, 0.2, 0.0],
        'slot': [0.7, 1.4, 1.3, 0.0],
        'dur': 40,
      },
      'clean': {
        'cat': [0.0, 0.1, 0.1, 2.5, 0.3, 0.0],
        'slot': [0.7, 0.9, 1.5, 0.3],
        'dur': 35,
      },
      'study': {
        'cat': [0.3, 0.0, 0.0, 0.0, 0.2, 2.6],
        'slot': [1.4, 1.3, 0.9, 0.3],
        'dur': 60,
      },
    },
  };

  /// Loads and caches the JSON weights from [assetPath], falling back cleanly
  /// in pure-unit-test environments where asset bundles aren't mounted.
  static Future<Map<String, dynamic>> loadWeights() async {
    if (_cachedWeights != null) return _cachedWeights!;
    try {
      final raw = await rootBundle.loadString(assetPath);
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        _cachedWeights = decoded;
        return decoded;
      }
    } catch (_) {}
    _cachedWeights = _fallbackWeights;
    return _fallbackWeights;
  }

  /// Runs task intent, optimal circadian slot, duration, and deferral risk
  /// inference off the UI thread inside `Isolate.run(...)`.
  static Future<TaskIntentPrediction> predictTaskIntent(
    TaskIntentInput input,
  ) async {
    final weights = await loadWeights();
    return Isolate.run(() => _runInferenceSync(input, weights));
  }

  /// Synchronous pure-Dart inference helper (safe to run inside `Isolate.run`).
  static TaskIntentPrediction predictSyncWithWeights(
    TaskIntentInput input,
    Map<String, dynamic> weights,
  ) =>
      _runInferenceSync(input, weights);

  /// Synchronous pure-Dart inference helper (safe to run inside `Isolate.run`).
  static TaskIntentPrediction _runInferenceSync(
    TaskIntentInput input,
    Map<String, dynamic> weights,
  ) {
    final categories = (weights['categories'] as List<dynamic>? ??
            const ['Work', 'Health', 'Errands', 'Home', 'Personal', 'Study'])
        .map((e) => e.toString())
        .toList();
    final slots = (weights['slots'] as List<dynamic>? ??
            const ['Morning', 'Afternoon', 'Evening', 'Night'])
        .map((e) => e.toString())
        .toList();
    final defaultDurs = (weights['categoryDefaultDurations'] as List<dynamic>? ??
            const [45, 30, 30, 30, 25, 60])
        .map((e) => (e as num).toInt())
        .toList();
    final catDefaultSlots =
        weights['categoryDefaultSlots'] as List<dynamic>? ?? const [];
    final vocab = weights['vocab'] as Map<String, dynamic>? ?? const {};
    final deferralWeights =
        weights['deferralLogisticWeights'] as Map<String, dynamic>? ?? const {};

    final catScores = List<double>.filled(categories.length, 0.0);
    final slotScores = List<double>.filled(slots.length, 0.0);

    final tokens = input.title
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();

    int matchedKeywords = 0;
    double durationSum = 0.0;

    for (final token in tokens) {
      final entry = vocab[token];
      if (entry is Map) {
        matchedKeywords++;
        final cw = entry['cat'] as List<dynamic>? ?? const [];
        for (int i = 0; i < categories.length && i < cw.length; i++) {
          catScores[i] += (cw[i] as num).toDouble();
        }
        final sw = entry['slot'] as List<dynamic>? ?? const [];
        for (int i = 0; i < slots.length && i < sw.length; i++) {
          slotScores[i] += (sw[i] as num).toDouble();
        }
        final dur = (entry['dur'] as num?)?.toDouble();
        if (dur != null) durationSum += dur;
      }
    }

    // If explicit category is provided, anchor on it
    int bestCatIdx = 4; // Personal fallback
    double bestCatScore = -1.0;
    if (input.explicitCategory != null &&
        input.explicitCategory!.trim().isNotEmpty) {
      final lowerExplicit = input.explicitCategory!.trim().toLowerCase();
      final idx = categories.indexWhere(
        (c) => c.toLowerCase() == lowerExplicit,
      );
      if (idx >= 0) {
        bestCatIdx = idx;
        bestCatScore = 3.0;
      }
    }
    if (bestCatScore < 0) {
      if (matchedKeywords == 0) {
        bestCatIdx = 4; // Personal
        catScores[bestCatIdx] = 0.8;
      } else {
        for (int i = 0; i < catScores.length; i++) {
          if (catScores[i] > bestCatScore) {
            bestCatScore = catScores[i];
            bestCatIdx = i;
          }
        }
      }
    }

    // Add category slot prior
    if (bestCatIdx < catDefaultSlots.length &&
        catDefaultSlots[bestCatIdx] is List) {
      final prior = catDefaultSlots[bestCatIdx] as List<dynamic>;
      for (int i = 0; i < slots.length && i < prior.length; i++) {
        slotScores[i] += (prior[i] as num).toDouble();
      }
    }

    // Boost preferred slot if user has an established completion peak
    if (input.preferredSlot != null) {
      final prefIdx = slots.indexWhere(
        (s) => s.toLowerCase() == input.preferredSlot!.toLowerCase(),
      );
      if (prefIdx >= 0) {
        slotScores[prefIdx] += 0.35;
      }
    }

    int bestSlotIdx = 0;
    double bestSlotScore = -double.infinity;
    for (int i = 0; i < slotScores.length; i++) {
      if (slotScores[i] > bestSlotScore) {
        bestSlotScore = slotScores[i];
        bestSlotIdx = i;
      }
    }

    final predictedCategory = input.explicitCategory != null &&
            input.explicitCategory!.trim().isNotEmpty
        ? input.explicitCategory!.trim()
        : categories[bestCatIdx];
    final optimalSlot = slots[bestSlotIdx];

    final estimatedDuration = input.explicitDurationMinutes ??
        (matchedKeywords > 0
            ? (durationSum / matchedKeywords).round().clamp(5, 180)
            : (bestCatIdx < defaultDurs.length ? defaultDurs[bestCatIdx] : 30));

    // Compute time-of-day mismatch when scheduled
    double slotMismatch = 0.0;
    if (input.scheduledTimeMinutes != null) {
      final scheduledSlot = slotForMinutes(input.scheduledTimeMinutes!);
      if (scheduledSlot != optimalSlot) {
        slotMismatch = 1.0;
      }
    }

    final bias = (deferralWeights['bias'] as num?)?.toDouble() ?? -1.35;
    final wDur45 =
        (deferralWeights['durationOver45'] as num?)?.toDouble() ?? 0.85;
    final wUntimed = (deferralWeights['untimed'] as num?)?.toDouble() ?? 0.65;
    final wMismatch =
        (deferralWeights['slotMismatch'] as num?)?.toDouble() ?? 0.90;
    final wRollover =
        (deferralWeights['rolloverWeight'] as num?)?.toDouble() ?? 0.62;
    final wLowRate =
        (deferralWeights['lowCompletionRate'] as num?)?.toDouble() ?? 0.95;
    final wLongTitle =
        (deferralWeights['longTitle'] as num?)?.toDouble() ?? 0.35;

    final double z = bias +
        (estimatedDuration >= 45 ? wDur45 : 0.0) +
        (input.scheduledTimeMinutes == null ? wUntimed : 0.0) +
        (slotMismatch * wMismatch) +
        (input.rolloverCount.clamp(0, 5) * wRollover) +
        ((1.0 - input.historicalCompletionRate.clamp(0.0, 1.0)) * wLowRate) +
        (input.title.trim().length > 48 ? wLongTitle : 0.0);

    final double deferralRisk = (1.0 / (1.0 + math.exp(-z))).clamp(0.0, 1.0);

    // Softmax confidence over category scores
    final double maxScore = catScores.reduce(math.max);
    final exps = catScores.map((s) => math.exp(s - maxScore)).toList();
    final sumExp = exps.reduce((a, b) => a + b);
    final confidence = (exps[bestCatIdx] / sumExp).clamp(0.0, 1.0);

    return TaskIntentPrediction(
      predictedCategory: predictedCategory,
      estimatedDurationMinutes: estimatedDuration,
      optimalSlot: optimalSlot,
      deferralRiskScore: deferralRisk,
      confidence: confidence,
      shouldNudgeReschedule: deferralRisk >= 0.60,
      shouldSuggestSubtaskSplit:
          estimatedDuration >= 45 && deferralRisk >= 0.60,
    );
  }

  /// Maps minute-of-day (`0..1439`) to circadian slot name.
  static String slotForMinutes(int minutes) {
    final hour = (minutes ~/ 60) % 24;
    if (hour >= 5 && hour < 12) return 'Morning';
    if (hour >= 12 && hour < 17) return 'Afternoon';
    if (hour >= 17 && hour < 21) return 'Evening';
    return 'Night';
  }
}
