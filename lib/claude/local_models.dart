import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../l10n/words.dart';
import 'claude_dm.dart';
import 'package:uplink_core/uplink_core.dart' as core;

// Explicit Ollama library tags only. Never offer cloud aliases or arbitrary
// user-supplied registries. Approximate downloads, not RAM requirements.
typedef LocalModel = ({String tag, String name, String size, String description});
List<LocalModel> get localModels => [
  (tag: 'qwen3:0.6b', name: 'Qwen 3 · 0.6B', size: '523 MB', description: 'Quick questions on low-memory devices.'.t),
  (tag: 'gemma3:1b', name: 'Gemma 3 · 1B', size: '806 MB', description: 'Lightweight rewriting and short summaries.'.t),
  (tag: 'deepseek-r1:1.5b', name: 'DeepSeek R1 · 1.5B', size: '1.1 GB', description: 'Small distilled model for simple reasoning.'.t),
  (tag: 'llama3.2:3b', name: 'Llama 3.2 · 3B', size: '2 GB', description: 'Everyday chat and drafting.'.t),
  (tag: 'qwen3.5:4b', name: 'Qwen 3.5 · 4B', size: '3.3 GB', description: 'Compact multilingual chat and translation.'.t),
  (tag: 'qwen3.5:9b', name: 'Qwen 3.5 · 9B', size: '6.6 GB', description: 'Balanced Chinese and English writing and code.'.t),
  (tag: 'deepseek-r1:14b', name: 'DeepSeek R1 · 14B', size: '9 GB', description: 'Distilled reasoning for math and logic.'.t),
  (tag: 'gpt-oss:20b', name: 'GPT-OSS · 20B', size: '14 GB', description: 'OpenAI’s open-weight model for analysis.'.t),
  (tag: 'qwen3.5:27b', name: 'Qwen 3.5 · 27B', size: '17 GB', description: 'Dense model for detailed analysis and writing.'.t),
  (tag: 'qwen3-coder:30b', name: 'Qwen 3 Coder · 30B', size: '19 GB', description: 'Code generation, review and debugging.'.t),
  (tag: 'glm-4.7-flash:latest', name: 'GLM-4.7 Flash', size: '19 GB', description: 'Z.ai’s efficient model for coding and reasoning.'.t),
  (tag: 'qwen3.5:35b', name: 'Qwen 3.5 · 35B', size: '22 GB', description: 'Mixture of experts for complex multilingual tasks.'.t),
  (tag: 'deepseek-r1:70b', name: 'DeepSeek R1 · 70B', size: '43 GB', description: 'Large distilled model for multi-step problems.'.t),
  (tag: 'qwen3.5:122b', name: 'Qwen 3.5 · 122B', size: '81 GB', description: 'High-memory model for advanced coding and analysis.'.t),
  (tag: 'deepseek-r1:671b', name: 'DeepSeek R1 · 671B', size: '404 GB', description: 'Full reasoning model for server-class hardware.'.t),
];

class Ollama {
  // An isolated test service can run alongside the user's local server.
  // Release builds always use the standard loopback endpoint.
  Ollama({
    this.port = kDebugMode ? const int.fromEnvironment('UPLINK_TEST_OLLAMA_PORT', defaultValue: 11434) : 11434,
    this.metadataTtl = Duration.zero,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const defaultMetadataTtl = Duration(seconds: 60);
  final int port;
  final Duration metadataTtl;
  final DateTime Function() _clock;
  HttpClient? _client;
  int _generation = 0;
  Set<String>? _installedTags;
  DateTime? _installedAt;
  String? _verifiedTag;
  DateTime? _verifiedAt;

  HttpClient _http() => _client ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 4)
    ..idleTimeout = const Duration(seconds: 30)
    ..findProxy = (_) => 'DIRECT';

  void _invalidateMetadataCache() {
    _installedTags = null;
    _installedAt = null;
    _verifiedTag = null;
    _verifiedAt = null;
  }

  void cancel() {
    _generation++;
    _invalidateMetadataCache();
    final client = _client;
    _client = null;
    client?.close(force: true);
  }

  void close({bool force = false}) {
    _generation++;
    _invalidateMetadataCache();
    final client = _client;
    _client = null;
    client?.close(force: force);
  }

  Stream<String> _request(String path, [String? body]) async* {
    final gen = _generation;
    final client = _http();
    var completed = false;
    try {
      final req = await client.openUrl(body == null ? 'GET' : 'POST', Uri.http('127.0.0.1:$port', '/api/$path'));
      if (_generation != gen) {
        req.abort();
        throw StateError('Cancelled');
      }
      req.followRedirects = false;
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(body);
      }
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (_generation != gen) {
        throw StateError('Cancelled');
      }
      var sawLine = false;
      await for (final line in res.transform(utf8.decoder).transform(const LineSplitter()).timeout(const Duration(minutes: 5))) {
        if (_generation != gen) {
          throw StateError('Cancelled');
        }
        if (line.trim().isEmpty) continue;
        sawLine = true;
        final data = jsonDecode(line) as Map;
        if (data['error'] != null || res.statusCode != 200) {
          throw StateError(data['error']?.toString() ?? 'HTTP ${res.statusCode}');
        }
        yield line;
      }
      if (_generation != gen) {
        throw StateError('Cancelled');
      }
      if (!sawLine && res.statusCode != 200) {
        throw StateError('HTTP ${res.statusCode}');
      }
      completed = true;
    } catch (e) {
      _invalidateMetadataCache();
      if (e is! StateError && identical(_client, client)) {
        _client = null;
        client.close(force: true);
      }
      rethrow;
    } finally {
      if (!completed && _generation != gen && identical(_client, client)) {
        _client = null;
        client.close(force: true);
      }
    }
  }

  Future<Set<String>> installed() async {
    final data = await _request('tags').single;
    final tags = core.localInstalled(data).toSet();
    if (metadataTtl > Duration.zero) {
      _installedTags = tags;
      _installedAt = _clock();
    }
    return tags;
  }

  Future<void> pull(String tag, ValueChanged<String> progress) async {
    if (!core.localKnown(tag)) throw ArgumentError.value(tag);
    _invalidateMetadataCache();
    try {
      await for (final line in _request('pull', jsonEncode({'model': tag, 'stream': true}))) {
        final part = core.localDownload(line);
        if (part == null) break;
        if (part.done) return;
        progress(part.percent == null ? 'Downloading…'.t : '${part.percent}%');
      }
      throw StateError('Download interrupted'.t);
    } finally {
      _invalidateMetadataCache();
    }
  }

  Future<String> chat(String tag, List<Map<String, String>> messages, {int? context}) async {
    final body = core.localChat(tag: tag, messages: [for (final m in messages) (role: m['role']!, content: m['content']!)], context: context);
    if (body == null) throw StateError('Choose an installed model first.'.t);
    return answer(body);
  }

  static const summaryTag = 'qwen3.5:27b';
  Future<String> summarize(String system, String user, {int? threads, bool Function()? wanted}) => answer(
    core.localSummary(system: system, words: user, threads: threads),
    wanted: wanted,
  );

  Future<void> _verifyLocal(String tag, {bool Function()? wanted}) async {
    if (!core.localKnown(tag)) {
      throw StateError('Choose an installed model first.'.t);
    }
    final now = _clock();
    if (metadataTtl > Duration.zero && _verifiedTag == tag && _verifiedAt != null && now.difference(_verifiedAt!) < metadataTtl) {
      return;
    }
    if (wanted?.call() == false) throw StateError('Cancelled');
    final cachedTags =
        metadataTtl > Duration.zero && _installedTags != null && _installedAt != null && now.difference(_installedAt!) < metadataTtl
        ? _installedTags
        : null;
    final tags = cachedTags ?? await installed();
    if (!tags.contains(tag)) {
      _invalidateMetadataCache();
      throw StateError('Choose an installed model first.'.t);
    }
    if (wanted?.call() == false) throw StateError('Cancelled');
    final show = await _request('show', jsonEncode({'model': tag})).single;
    if (!core.localVerified(show)) {
      _invalidateMetadataCache();
      throw StateError('Cloud models are not supported.'.t);
    }
    if (metadataTtl > Duration.zero) {
      _verifiedTag = tag;
      _verifiedAt = _clock();
    }
  }

  /// Only send the question once the model has been verified on this computer.
  Future<String> answer(String body, {bool Function()? wanted}) async {
    if (wanted?.call() == false) throw StateError('Cancelled');
    await _verifyLocal(jsonDecode(body)['model'] as String, wanted: wanted);
    if (wanted?.call() == false) throw StateError('Cancelled');
    final answer = StringBuffer();
    await for (final line in _request('chat', body)) {
      if (wanted?.call() == false) {
        cancel();
        throw StateError('Cancelled');
      }
      final part = core.localToken(line);
      if (part == null) break;
      answer.write(part.text);
      if (part.done && answer.toString().trim().isNotEmpty) return answer.toString().trim();
    }
    throw StateError('No complete answer received.'.t);
  }
}

// One download per desktop. Closing the picker does not interrupt the pull.
class ModelLibrary extends ChangeNotifier {
  ModelLibrary(this.api);
  final Ollama api;
  Set<String> installed = {};
  String? pulling, error;
  String progress = '';
  bool checking = false;
  Future<void> refresh([String? tag]) async {
    if (checking) return;
    checking = true;
    error = null;
    pulling = tag;
    progress = 'Downloading…'.t;
    notifyListeners();
    try {
      if (tag != null) {
        await api.pull(tag, (value) {
          if (progress != value) {
            progress = value;
            notifyListeners();
          }
        });
      }
      installed = await api.installed();
      if (tag != null && !installed.contains(tag)) {
        error = 'Download interrupted'.t;
      }
    } catch (e) {
      error = e is StateError ? e.message : 'Install or start Ollama on this computer, then retry.'.t;
    } finally {
      pulling = null;
      checking = false;
      notifyListeners();
    }
  }
}

/// Only the device's loopback client sees a question for a local model.
class LocalRunner {
  LocalRunner(this.dm, this.api);
  final ClaudeDm dm;
  final Ollama api;
  bool _on = false;

  void start() {
    if (_on) return;
    _on = true;
    dm.onLocal = _ask;
    dm.restart = _start;
    _start();
  }

  void _start() {
    if (!_on) return;
    api.cancel();
    unawaited(dm.running.assistantLocalStart(true));
  }

  void stop() {
    _on = false;
    api.cancel();
    if (!dm.closed) unawaited(dm.running.assistantLocalStart(false));
  }

  Future<void> _ask(int number, String? body) async {
    var failed = false, answer = '';
    try {
      if (body == null) {
        api.cancel();
      } else {
        if (body.isEmpty) throw StateError('Choose an installed model first.'.t);
        answer = await api.answer(body);
      }
    } catch (e) {
      answer = e is StateError ? e.message : 'Check that Ollama is running and reply to retry.'.t;
      failed = true;
    }
    if (_on && !dm.closed) await dm.running.assistantLocalOver(number: number, answer: answer, failed: failed);
  }
}
