import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/services/settings_service.dart';
import '../intent/product_matcher.dart';

enum LlmState { notInstalled, installed, incompatible, loaded, runtimeMissing }

class LlmStatus {
  final LlmState state;
  final String? path;
  final int? bytes;
  final int? deviceRamKb;
  final String message;
  const LlmStatus(this.state, this.message, {this.path, this.bytes, this.deviceRamKb});
}

/// On-device inference runtime. The model can only ever return *text*; the app
/// turns that text into a validated structured intent (see IntentValidator).
abstract class LlmEngine {
  /// True when the native runtime is part of this build.
  Future<bool> isAvailable();
  bool get isLoaded;
  Future<void> load(String modelPath);
  Future<String?> generate(String prompt);
  Future<void> unload();
}

class UnavailableLlmEngine implements LlmEngine {
  @override
  Future<bool> isAvailable() async => false;
  @override
  bool get isLoaded => false;
  @override
  Future<void> load(String modelPath) async =>
      throw UnsupportedError('No AI runtime in this build');
  @override
  Future<String?> generate(String prompt) async => null;
  @override
  Future<void> unload() async {}
}

/// Talks to the Kotlin side (Google MediaPipe LLM Inference) over a channel.
/// If the Android project was built without the runtime, [isAvailable] is false.
class MediaPipeLlmEngine implements LlmEngine {
  static const MethodChannel _ch = MethodChannel('localbiz/llm');
  bool _loaded = false;

  @override
  Future<bool> isAvailable() async {
    try {
      return (await _ch.invokeMethod<bool>('ping')) == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  bool get isLoaded => _loaded;

  @override
  Future<void> load(String modelPath) async {
    await _ch.invokeMethod<bool>('load', {'path': modelPath, 'maxTokens': 1024});
    _loaded = true;
  }

  @override
  Future<String?> generate(String prompt) async {
    return _ch.invokeMethod<String>('generate', {'prompt': prompt});
  }

  @override
  Future<void> unload() async {
    try {
      await _ch.invokeMethod<bool>('unload');
    } catch (_) {}
    _loaded = false;
  }
}

class LlmTestResult {
  final String raw;
  final Map<String, Object?>? json;
  final int millis;
  const LlmTestResult(this.raw, this.json, this.millis);
}

/// Model file management and "ask the model" helper.
class LocalLlmService {
  static const supportedExtensions = ['.task', '.bin'];
  static const suggestedModels =
      'Gemma-2B-IT (cpu, int4) .bin about 1.3 GB, or Qwen2.5-0.5B/1.5B-Instruct .task '
      '(litert-community on Hugging Face), or Gemma-3-1B-IT int4 .task about 0.55 GB. '
      'Needs about 2 GB of free RAM.';

  final SettingsService settings;
  LlmEngine engine;
  Timer? _idle;

  LocalLlmService(this.settings, {LlmEngine? engine})
      : engine = engine ?? MediaPipeLlmEngine();

  Future<Directory> modelDir() async {
    final base = await getApplicationSupportDirectory();
    final d = Directory(p.join(base.path, 'models'));
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  static Future<int?> deviceTotalRamKb() async {
    try {
      final lines = await File('/proc/meminfo').readAsLines();
      for (final l in lines) {
        if (l.startsWith('MemTotal:')) {
          final m = RegExp(r'(\d+)').firstMatch(l);
          return m == null ? null : int.parse(m.group(1)!);
        }
      }
    } catch (_) {}
    return null;
  }

  Future<bool> get enabled => settings.getBool('llm_enabled', def: true);

  Future<String?> installedPath() async {
    final path = await settings.get('llm_model_path');
    if (path == null || path.isEmpty) return null;
    return await File(path).exists() ? path : null;
  }

  Future<LlmStatus> status() async {
    final path = await installedPath();
    if (path == null) {
      return const LlmStatus(LlmState.notInstalled,
          'No AI model installed. The built-in command engine handles everything.');
    }
    final bytes = await File(path).length();
    final ram = await deviceTotalRamKb();
    if (ram != null && bytes * 1.4 > ram * 1024) {
      return LlmStatus(LlmState.incompatible,
          'This model is too big for this phone\'s memory.',
          path: path, bytes: bytes, deviceRamKb: ram);
    }
    if (!await engine.isAvailable()) {
      return LlmStatus(LlmState.runtimeMissing,
          'The model file is saved, but this app build has no AI runtime.',
          path: path, bytes: bytes, deviceRamKb: ram);
    }
    if (engine.isLoaded) {
      return LlmStatus(LlmState.loaded, 'AI model is loaded and ready.',
          path: path, bytes: bytes, deviceRamKb: ram);
    }
    return LlmStatus(LlmState.installed,
        'AI model installed. It loads the first time it is needed.',
        path: path, bytes: bytes, deviceRamKb: ram);
  }

  /// Copies a user-selected model into app storage after basic validation.
  Future<String> importModel(String sourcePath,
      {void Function(double)? onProgress}) async {
    final src = File(sourcePath);
    if (!await src.exists()) throw StateError('File not found');
    final lower = sourcePath.toLowerCase();
    if (lower.endsWith('.gguf')) {
      throw StateError(
          'GGUF files are not supported by this app version. Use a MediaPipe model '
          'with the extension .task or .bin (see "Suggested models").');
    }
    if (!supportedExtensions.any(lower.endsWith)) {
      throw StateError('Unsupported file. Choose a .task or .bin model file.');
    }
    final total = await src.length();
    if (total < 20 * 1024 * 1024) {
      throw StateError('This file is too small to be a language model.');
    }
    final dir = await modelDir();
    final dest = File(p.join(dir.path, p.basename(sourcePath)));
    final sink = dest.openWrite();
    var done = 0;
    try {
      await for (final chunk in src.openRead()) {
        sink.add(chunk);
        done += chunk.length;
        onProgress?.call(total == 0 ? 1 : done / total);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    final old = await settings.get('llm_model_path');
    await engine.unload();
    await settings.set('llm_model_path', dest.path);
    if (old != null && old.isNotEmpty && old != dest.path) {
      try {
        await File(old).delete();
      } catch (_) {}
    }
    return dest.path;
  }

  Future<void> removeModel() async {
    final path = await settings.get('llm_model_path');
    await engine.unload();
    if (path != null && path.isNotEmpty) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
    await settings.set('llm_model_path', '');
  }

  Future<void> unload() async {
    _idle?.cancel();
    await engine.unload();
  }

  void _touch() {
    _idle?.cancel();
    // free the RAM when the assistant has been idle for a while
    _idle = Timer(const Duration(minutes: 4), () => engine.unload());
  }

  // ------------------------------------------------------------ prompting

  static String _template(String modelFile, String text) {
    final f = modelFile.toLowerCase();
    if (f.contains('gemma')) {
      return '<start_of_turn>user\n$text<end_of_turn>\n<start_of_turn>model\n';
    }
    if (f.contains('qwen') || f.contains('smol') || f.contains('phi')) {
      return '<|im_start|>system\nYou output only JSON.<|im_end|>\n'
          '<|im_start|>user\n$text<|im_end|>\n<|im_start|>assistant\n';
    }
    return text;
  }

  static const _intents =
      'price_query, stock_query, low_stock, add_to_bill, complete_bill, price_set, '
      'price_adjust, stock_in, sales_query, show_bills, price_history';

  /// Builds the intent-extraction prompt. At most 40 products are listed,
  /// preferring those that look related to the message.
  static String buildPrompt(String modelFile, String message, List<ProductRef> products) {
    final msg = message.replaceAll('"', "'").trim();
    var list = products;
    if (list.length > 40) {
      final low = msg.toLowerCase();
      final related = list.where((pr) => pr.candidates.any((c) =>
          c.length >= 3 && (low.contains(c) || low.contains(c.substring(0, 3))))).toList();
      list = related.isNotEmpty ? related.take(40).toList() : list.take(40).toList();
    }
    final b = StringBuffer()
      ..writeln('You are the command parser of a shop assistant app.')
      ..writeln('Convert the shop owner\'s message into ONE JSON object and output nothing else.')
      ..writeln('"intent" must be one of: $_intents.')
      ..writeln('Fields: "intent", "product_id" (a number from the list below or null), '
          '"qty" (number or null), "unit" (kg, g, l, ml, piece, packet, box, dozen or null), '
          '"amount" (rupees, number or null), "price_type" ("retail", "wholesale" or null), '
          '"sign" (1 to increase or -1 to decrease, only for price_adjust).')
      ..writeln('The message can be Tamil, English, Tanglish, Malayalam, Kannada, Telugu or Hindi.')
      ..writeln('Products (id: name, other names):');
    for (final pr in list) {
      final others = pr.candidates.where((c) => c != pr.name.toLowerCase()).take(4).join(', ');
      b.writeln('${pr.id}: ${pr.name}${others.isEmpty ? '' : ' ($others)'}');
    }
    b
      ..writeln('Message: "$msg"')
      ..write('JSON:');
    return _template(modelFile, b.toString());
  }

  /// Extracts the first JSON object from model output.
  static Map<String, Object?>? extractJson(String? raw) {
    if (raw == null) return null;
    final start = raw.indexOf('{');
    if (start < 0) return null;
    var depth = 0;
    for (var i = start; i < raw.length; i++) {
      final c = raw[i];
      if (c == '{') depth++;
      if (c == '}') {
        depth--;
        if (depth == 0) {
          try {
            final v = jsonDecode(raw.substring(start, i + 1));
            if (v is Map) return Map<String, Object?>.from(v);
          } catch (_) {}
          return null;
        }
      }
    }
    return null;
  }

  Future<String?> _ensureLoaded() async {
    final path = await installedPath();
    if (path == null) return null;
    if (!await engine.isAvailable()) return null;
    if (!engine.isLoaded) {
      await engine.load(path).timeout(const Duration(minutes: 4));
    }
    return path;
  }

  /// Asks the model for a structured intent. Returns null when the model is
  /// not installed/enabled/available or produced nothing usable.
  Future<Map<String, Object?>?> suggestIntent(
      String text, List<ProductRef> products) async {
    try {
      if (!await enabled) return null;
      final path = await _ensureLoaded();
      if (path == null) return null;
      _touch();
      final raw = await engine
          .generate(buildPrompt(p.basename(path), text, products))
          .timeout(const Duration(seconds: 90));
      _touch();
      return extractJson(raw);
    } catch (_) {
      return null;
    }
  }

  /// For the "Test AI model" screen: shows exactly what the model returned.
  Future<LlmTestResult> test(String text, List<ProductRef> products) async {
    final sw = Stopwatch()..start();
    final path = await _ensureLoaded();
    if (path == null) throw StateError('AI model or runtime is not available');
    final raw = await engine
        .generate(buildPrompt(p.basename(path), text, products))
        .timeout(const Duration(seconds: 120));
    _touch();
    sw.stop();
    return LlmTestResult(raw ?? '', extractJson(raw), sw.elapsedMilliseconds);
  }
}
