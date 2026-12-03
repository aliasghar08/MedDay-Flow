import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:medday_flow/services/native_preferences_service.dart';
import 'package:medday_flow/services/on_device_ml_service.dart';

/// Masked text payload + extracted protected tokens for clinical dosage
/// and placeholder preservation.
class ShieldedText {
  final String maskedText;
  final List<String> protectedTokens;

  const ShieldedText({
    required this.maskedText,
    required this.protectedTokens,
  });
}

/// Pure-Dart on-device neural localization engine powered by MedDayTranslatorNet
/// inside the persistent Float32List worker isolate.
class NeuralLocalizationService extends ChangeNotifier {
  NeuralLocalizationService._();
  static final NeuralLocalizationService instance = NeuralLocalizationService._();

  static const List<String> supportedLanguageCodes = [
    'en',
    'es',
    'fr',
    'de',
    'ar',
    'ur',
    'hi',
  ];

  static const Set<String> rtlLanguageCodes = {'ar', 'ur'};

  static const List<String> coreUiStrings = [
    'Home',
    'Medications',
    'Insights',
    'Settings',
    'Tasks',
    'Add Medication',
    'Add Task',
    'Save',
    'Cancel',
    'Delete',
    'Edit',
    'Close',
    'Done',
    'Search',
    'Refresh',
    'All',
    'Upcoming',
    'Incomplete',
    'Morning',
    'Afternoon',
    'Evening',
    'Night',
    'Taken',
    'Pending',
    'Missed',
    'Skipped',
    'Due Next',
    'Log Dose Now',
    'Take with food',
    'Take on an empty stomach',
    'Scan Bottle or Box',
    'Identify Loose Pill',
    'Refill Due Soon',
    'Language',
    'System Default',
    'Today',
    'Tomorrow',
    'Completed',
    'Overdue',
    'Auto-Plan My Day',
    'Brain Dump',
    'Daily Adherence',
    'Drug Interaction Warning',
    'Consult your doctor or pharmacist',
    'Watch & Vitals',
    'Health & Watch Vitals',
    'Steps',
    'Heart Rate',
    'Blood Pressure',
    'Sync & Integrations',
    'Care Circle',
    'Reminders & Alerts',
    'Daily Schedule',
    'My Medications',
    'Appearance',
    'Sign Out',
    'Privacy Policy',
  ];

  static const String _cachePrefsPrefix = 'medday_neural_l10n_cache_v1_';

  String _activeLangCode = 'en';
  final Map<String, Map<String, String>> _tables = {};
  final Set<String> _pendingBatchKeys = {};
  Timer? _batchTimer;

  String get activeLangCode => _activeLangCode;
  bool get isRtl => rtlLanguageCodes.contains(_activeLangCode);

  static String resolveEffectiveLangCode(Locale? appLocale) {
    final code = (appLocale ?? WidgetsBinding.instance.platformDispatcher.locale)
        .languageCode
        .toLowerCase();
    return supportedLanguageCodes.contains(code) ? code : 'en';
  }

  /// Placeholder & Clinical Dosage Shield:
  /// Masks `{placeholders}`, timestamps, numeric dosages (`20 mg`, `5 mL`,
  /// `1000 IU`), and standalone numbers into `__MASK_N__` tokens.
  static ShieldedText shieldClinicalTokens(String input) {
    final protected = <String>[];
    final pattern = RegExp(
      r'\{[a-zA-Z0-9_]+\}|\b\d{1,2}:\d{2}(?:\s?(?:AM|PM|am|pm))?\b|\b\d+(?:\.\d+)?\s?(?:mg|mL|ml|mcg|IU|iu|g|tablets?|capsules?|drops?|puffs?)\b|\b\d+(?:\.\d+)?\b',
    );
    final masked = input.replaceAllMapped(pattern, (match) {
      final idx = protected.length;
      protected.add(match.group(0)!);
      return '__MASK_${idx}__';
    });
    return ShieldedText(maskedText: masked, protectedTokens: protected);
  }

  static String restoreClinicalTokens(
    String translated,
    List<String> protectedTokens,
  ) {
    if (protectedTokens.isEmpty) return translated;
    var restored = translated;
    for (int i = 0; i < protectedTokens.length; i++) {
      final token = protectedTokens[i];
      final exactRegex = RegExp('__\\s*mask_\\s*$i\\s*__', caseSensitive: false);
      if (exactRegex.hasMatch(restored)) {
        restored = restored.replaceAll(exactRegex, token);
      } else if (!restored.contains(token)) {
        restored = '$restored $token'.trim();
      }
    }
    return restored;
  }

  Future<void> setLanguageAndPreWarm(String langCode) async {
    final normalized = supportedLanguageCodes.contains(langCode) ? langCode : 'en';
    _activeLangCode = normalized;
    if (normalized == 'en') {
      notifyListeners();
      return;
    }

    await _loadPersistedTable(normalized);
    final table = _tables.putIfAbsent(normalized, () => {});
    final missing =
        coreUiStrings.where((k) => !table.containsKey(k)).toList();
    if (missing.isNotEmpty) {
      final shielded = missing.map(shieldClinicalTokens).toList();
      final translated = await OnDeviceMlService.translateBatch(
        shielded.map((s) => s.maskedText).toList(),
        normalized,
      );
      for (int i = 0; i < missing.length && i < translated.length; i++) {
        table[missing[i]] = restoreClinicalTokens(
          translated[i],
          shielded[i].protectedTokens,
        );
      }
      await _persistTable(normalized);
    }
    notifyListeners();
  }

  String translateSync(
    String englishText, {
    Map<String, String>? params,
  }) {
    String output = englishText;
    if (_activeLangCode != 'en') {
      final table = _tables[_activeLangCode];
      final cached = table?[englishText];
      if (cached != null && cached.isNotEmpty) {
        output = cached;
      } else {
        _scheduleBackgroundTranslate(englishText);
      }
    }
    if (params != null && params.isNotEmpty) {
      params.forEach((k, v) {
        output = output.replaceAll('{$k}', v);
      });
    }
    return output;
  }

  void _scheduleBackgroundTranslate(String englishText) {
    if (_activeLangCode == 'en' || englishText.trim().isEmpty) return;
    _pendingBatchKeys.add(englishText);
    _batchTimer?.cancel();
    _batchTimer = Timer(const Duration(milliseconds: 24), _flushPendingBatch);
  }

  Future<void> _flushPendingBatch() async {
    final lang = _activeLangCode;
    if (lang == 'en' || _pendingBatchKeys.isEmpty) return;
    final batch = _pendingBatchKeys.toList();
    _pendingBatchKeys.clear();

    final shielded = batch.map(shieldClinicalTokens).toList();
    final translated = await OnDeviceMlService.translateBatch(
      shielded.map((s) => s.maskedText).toList(),
      lang,
    );
    final table = _tables.putIfAbsent(lang, () => {});
    for (int i = 0; i < batch.length && i < translated.length; i++) {
      table[batch[i]] = restoreClinicalTokens(
        translated[i],
        shielded[i].protectedTokens,
      );
    }
    await _persistTable(lang);
    notifyListeners();
  }

  Future<String> translateDynamicText(
    String userText, {
    String? targetLangCode,
  }) async {
    final lang = targetLangCode ?? _activeLangCode;
    if (lang == 'en' || userText.trim().isEmpty) return userText;
    final shielded = shieldClinicalTokens(userText);
    final raw = await OnDeviceMlService.translateText(shielded.maskedText, lang);
    return restoreClinicalTokens(raw, shielded.protectedTokens);
  }

  Future<void> _loadPersistedTable(String langCode) async {
    if (_tables.containsKey(langCode)) return;
    try {
      final prefs = await NativePreferencesService.getInstance();
      final raw = prefs.getString('$_cachePrefsPrefix$langCode');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _tables[langCode] =
              decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
        }
      }
    } catch (_) {}
  }

  Future<void> _persistTable(String langCode) async {
    try {
      final prefs = await NativePreferencesService.getInstance();
      final table = _tables[langCode];
      if (table != null) {
        await prefs.setString('$_cachePrefsPrefix$langCode', jsonEncode(table));
      }
    } catch (_) {}
  }

  @visibleForTesting
  void clearForTest() {
    _batchTimer?.cancel();
    _pendingBatchKeys.clear();
    _tables.clear();
    _activeLangCode = 'en';
  }
}

extension NeuralLocalizationContextX on BuildContext {
  /// Returns the cached neural translation for [englishText] in the active
  /// locale, preserving `{placeholders}` and clinical dosages.
  String tr(String englishText, {Map<String, String>? params}) {
    return NeuralLocalizationService.instance.translateSync(
      englishText,
      params: params,
    );
  }
}
