import 'package:medday_flow/services/native_preferences_service.dart';
import 'package:medday_flow/services/neural_localization_service.dart';
import 'package:flutter/material.dart';

class SettingsProvider extends ChangeNotifier {
  static const String _localePrefsKey = 'medday_app_locale_code';

  bool _notificationsEnabled = true;
  String _selectedLanguage = 'System Default';
  Locale? _appLocale;

  /// Guards against calling notifyListeners() after the provider is disposed.
  bool _disposed = false;

  bool get notificationsEnabled => _notificationsEnabled;
  String get selectedLanguage => _selectedLanguage;
  Locale? get appLocale => _appLocale;
  String get effectiveLanguageCode =>
      NeuralLocalizationService.resolveEffectiveLangCode(_appLocale);

  static const List<({String? code, String nativeName})> supportedLocaleOptions = [
    (code: null, nativeName: 'System Default'),
    (code: 'en', nativeName: 'English'),
    (code: 'es', nativeName: 'Español'),
    (code: 'fr', nativeName: 'Français'),
    (code: 'de', nativeName: 'Deutsch'),
    (code: 'ar', nativeName: 'العربية'),
    (code: 'ur', nativeName: 'اردو'),
    (code: 'hi', nativeName: 'हिन्दी'),
  ];

  final List<String> languages =
      supportedLocaleOptions.map((o) => o.nativeName).toList();

  SettingsProvider() {
    _loadPreferences();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Safe notify — skips if the provider has been disposed.
  void _safeNotify() {
    if (_disposed) return;
    notifyListeners();
  }

  Future<void> _loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _notificationsEnabled = prefs.getBool('notifications_enabled') ?? true;
      final savedCode = prefs.getString(_localePrefsKey);
      if (savedCode != null && savedCode.isNotEmpty) {
        _appLocale = Locale(savedCode);
        _selectedLanguage = supportedLocaleOptions
            .firstWhere(
              (o) => o.code == savedCode,
              orElse: () => (code: null, nativeName: 'System Default'),
            )
            .nativeName;
      } else {
        _appLocale = null;
        _selectedLanguage = 'System Default';
      }
      await NeuralLocalizationService.instance
          .setLanguageAndPreWarm(effectiveLanguageCode);
      _safeNotify();
    } catch (e) {
      debugPrint('SettingsProvider: Error loading preferences: $e');
    }
  }

  Future<void> toggleNotifications(bool val) async {
    _notificationsEnabled = val;
    _safeNotify();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('notifications_enabled', val);
    } catch (e) {
      debugPrint('SettingsProvider: Error saving notifications setting: $e');
    }
  }

  Future<void> setAppLocale(Locale? locale) async {
    _appLocale = locale;
    _selectedLanguage = supportedLocaleOptions
        .firstWhere(
          (o) => o.code == locale?.languageCode,
          orElse: () => (code: null, nativeName: 'System Default'),
        )
        .nativeName;
    final targetCode = effectiveLanguageCode;
    await NeuralLocalizationService.instance.setLanguageAndPreWarm(targetCode);
    _safeNotify();

    try {
      final prefs = await SharedPreferences.getInstance();
      if (locale == null) {
        await prefs.remove(_localePrefsKey);
      } else {
        await prefs.setString(_localePrefsKey, locale.languageCode);
      }
      await prefs.setString('language', _selectedLanguage);
    } catch (e) {
      debugPrint('SettingsProvider: Error saving locale setting: $e');
    }
  }

  Future<void> changeLanguage(String lang) async {
    final match = supportedLocaleOptions.firstWhere(
      (o) => o.nativeName == lang || o.code == lang,
      orElse: () => (code: null, nativeName: 'System Default'),
    );
    await setAppLocale(match.code != null ? Locale(match.code!) : null);
  }
}