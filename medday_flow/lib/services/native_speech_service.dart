import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Zero-dependency bridge to native on-device speech recognition
/// (`SFSpeechRecognizer` on iOS, `SpeechRecognizer` on Android).
class NativeSpeechService {
  static const MethodChannel _defaultChannel =
      MethodChannel('daily_planner/native_speech');

  @visibleForTesting
  static MethodChannel channel = _defaultChannel;

  @visibleForTesting
  static bool isTesting = false;

  static bool get _isSupportedPlatform =>
      (!kIsWeb && (Platform.isIOS || Platform.isAndroid)) || isTesting;

  /// Starts on-device speech recognition and returns the recognized transcript,
  /// or `null` if permissions are denied or speech recognition is unavailable.
  static Future<String?> startListening() async {
    if (!_isSupportedPlatform) return null;
    try {
      final text = await channel.invokeMethod<String>('startListening');
      if (text == null || text.trim().isEmpty) return null;
      return text.trim();
    } catch (e) {
      debugPrint('NativeSpeechService.startListening fallback: $e');
      return null;
    }
  }

  /// Stops active speech recognition and returns any final transcript.
  static Future<String?> stopListening() async {
    if (!_isSupportedPlatform) return null;
    try {
      final text = await channel.invokeMethod<String>('stopListening');
      if (text == null || text.trim().isEmpty) return null;
      return text.trim();
    } catch (_) {
      return null;
    }
  }
}
