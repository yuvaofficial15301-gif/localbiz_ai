import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

/// Wraps Android speech recognition and text-to-speech.
///
/// Recognition starts ONLY from an explicit user tap; there is no background
/// or continuous listening. By default only on-device recognition is allowed
/// ("offline only"); online recognition must be enabled explicitly by the user.
class VoiceService {
  final stt.SpeechToText _stt = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();
  bool _sttReady = false;
  String lastError = '';
  void Function(String status)? onStatus;
  void Function(String error)? onError;

  bool get isListening => _stt.isListening;
  bool get sttReady => _sttReady;

  Future<bool> init() async {
    if (_sttReady) return true;
    try {
      _sttReady = await _stt.initialize(
        onError: (e) {
          lastError = e.errorMsg;
          onError?.call(e.errorMsg);
        },
        onStatus: (s) => onStatus?.call(s),
      );
    } catch (e) {
      lastError = '$e';
      _sttReady = false;
    }
    return _sttReady;
  }

  /// Locale ids reported by the device recogniser (may be empty).
  Future<List<String>> availableLocales() async {
    if (!await init()) return const [];
    try {
      final l = await _stt.locales();
      return l.map((e) => e.localeId).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Finds the device's id for [wanted] (e.g. ta_IN), or null if unsupported.
  Future<String?> resolveLocale(String wanted) async {
    final all = await availableLocales();
    String norm(String s) => s.replaceAll('-', '_').toLowerCase();
    final w = norm(wanted);
    for (final l in all) {
      if (norm(l) == w) return l;
    }
    final lang = w.split('_').first;
    for (final l in all) {
      if (norm(l).split('_').first == lang) return l;
    }
    return null;
  }

  /// Listens once. [onResult] receives the best text plus the recogniser's
  /// alternative transcriptions (useful when a product name is misheard).
  Future<bool> listen({
    required String localeId,
    required bool onDeviceOnly,
    required void Function(String text, bool isFinal, List<String> alternates) onResult,
    void Function(double level)? onLevel,
  }) async {
    if (!await init()) return false;
    try {
      await _stt.listen(
        onResult: (r) => onResult(
          r.recognizedWords,
          r.finalResult,
          r.alternates.map((a) => a.recognizedWords).toList(),
        ),
        localeId: localeId,
        listenFor: const Duration(seconds: 40),
        pauseFor: const Duration(seconds: 5),
        onSoundLevelChange: onLevel,
        listenOptions: stt.SpeechListenOptions(
          partialResults: true,
          onDevice: onDeviceOnly,
          cancelOnError: false,
          listenMode: stt.ListenMode.dictation,
        ),
      );
      return true;
    } catch (e) {
      lastError = '$e';
      return false;
    }
  }

  Future<void> stopListening() async {
    try {
      await _stt.stop();
    } catch (_) {}
  }

  Future<void> cancelListening() async {
    try {
      await _stt.cancel();
    } catch (_) {}
  }

  /// Returns true when the Android TTS engine has this language available.
  Future<bool> ttsSupports(String locale) async {
    try {
      final r = await _tts.isLanguageAvailable(locale);
      return r == true || r == 1;
    } catch (_) {
      return false;
    }
  }

  /// Installed text-to-speech voices whose locale starts with [languagePrefix]
  /// (e.g. "en", "ta"). Offline ("local") voices are listed first.
  Future<List<TtsVoice>> voicesFor(String languagePrefix) async {
    try {
      final raw = await _tts.getVoices;
      if (raw is! List) return const [];
      final out = <TtsVoice>[];
      for (final v in raw) {
        if (v is! Map) continue;
        final name = '${v['name'] ?? ''}';
        final locale = '${v['locale'] ?? ''}';
        if (name.isEmpty || locale.isEmpty) continue;
        final lang = locale.replaceAll('_', '-').toLowerCase().split('-').first;
        if (lang != languagePrefix.toLowerCase()) continue;
        final network = name.toLowerCase().contains('network') ||
            '${v['features'] ?? ''}'.contains('networkTts') ||
            '${v['network_required'] ?? ''}' == '1';
        out.add(TtsVoice(name, locale, network));
      }
      out.sort((a, b) {
        if (a.needsNetwork != b.needsNetwork) return a.needsNetwork ? 1 : -1;
        final ai = a.locale.toLowerCase().contains('in') ? 0 : 1;
        final bi = b.locale.toLowerCase().contains('in') ? 0 : 1;
        if (ai != bi) return ai - bi;
        return a.name.compareTo(b.name);
      });
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Speaks [text]. [voice] is "name|locale" as saved by the voice settings.
  Future<void> speak(
    String text,
    String locale, {
    double rate = 0.5,
    double pitch = 1.0,
    String? voice,
  }) async {
    try {
      await _tts.stop();
      if (await ttsSupports(locale)) {
        await _tts.setLanguage(locale);
      }
      if (voice != null && voice.contains('|')) {
        final parts = voice.split('|');
        await _tts.setVoice({'name': parts[0], 'locale': parts[1]});
      }
      await _tts.setSpeechRate(rate);
      await _tts.setPitch(pitch);
      await _tts.setVolume(1.0);
      await _tts.speak(text);
    } catch (_) {}
  }

  Future<void> stopSpeaking() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}

class TtsVoice {
  final String name;
  final String locale;
  final bool needsNetwork;
  const TtsVoice(this.name, this.locale, this.needsNetwork);
  String get key => '$name|$locale';
}
