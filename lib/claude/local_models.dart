import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../l10n/words.dart';
import 'claude_dm.dart';
import 'uplink_project.dart';

// Explicit Ollama library tags only. Never offer cloud aliases or arbitrary
// user-supplied registries. Approximate downloads, not RAM requirements.
typedef LocalModel = ({
  String tag,
  String name,
  String size,
  String description,
});
List<LocalModel> get localModels => [
  (
    tag: 'qwen3:0.6b',
    name: 'Qwen 3 · 0.6B',
    size: '523 MB',
    description: 'Quick questions on low-memory devices.'.t,
  ),
  (
    tag: 'gemma3:1b',
    name: 'Gemma 3 · 1B',
    size: '806 MB',
    description: 'Lightweight rewriting and short summaries.'.t,
  ),
  (
    tag: 'deepseek-r1:1.5b',
    name: 'DeepSeek R1 · 1.5B',
    size: '1.1 GB',
    description: 'Small distilled model for simple reasoning.'.t,
  ),
  (
    tag: 'llama3.2:3b',
    name: 'Llama 3.2 · 3B',
    size: '2 GB',
    description: 'Everyday chat and drafting.'.t,
  ),
  (
    tag: 'qwen3.5:4b',
    name: 'Qwen 3.5 · 4B',
    size: '3.3 GB',
    description: 'Compact multilingual chat and translation.'.t,
  ),
  (
    tag: 'qwen3.5:9b',
    name: 'Qwen 3.5 · 9B',
    size: '6.6 GB',
    description: 'Balanced Chinese and English writing and code.'.t,
  ),
  (
    tag: 'deepseek-r1:14b',
    name: 'DeepSeek R1 · 14B',
    size: '9 GB',
    description: 'Distilled reasoning for math and logic.'.t,
  ),
  (
    tag: 'gpt-oss:20b',
    name: 'GPT-OSS · 20B',
    size: '14 GB',
    description: 'OpenAI’s open-weight model for analysis.'.t,
  ),
  (
    tag: 'qwen3.5:27b',
    name: 'Qwen 3.5 · 27B',
    size: '17 GB',
    description: 'Dense model for detailed analysis and writing.'.t,
  ),
  (
    tag: 'qwen3-coder:30b',
    name: 'Qwen 3 Coder · 30B',
    size: '19 GB',
    description: 'Code generation, review and debugging.'.t,
  ),
  (
    tag: 'glm-4.7-flash:latest',
    name: 'GLM-4.7 Flash',
    size: '19 GB',
    description: 'Z.ai’s efficient model for coding and reasoning.'.t,
  ),
  (
    tag: 'qwen3.5:35b',
    name: 'Qwen 3.5 · 35B',
    size: '22 GB',
    description: 'Mixture of experts for complex multilingual tasks.'.t,
  ),
  (
    tag: 'deepseek-r1:70b',
    name: 'DeepSeek R1 · 70B',
    size: '43 GB',
    description: 'Large distilled model for multi-step problems.'.t,
  ),
  (
    tag: 'qwen3.5:122b',
    name: 'Qwen 3.5 · 122B',
    size: '81 GB',
    description: 'High-memory model for advanced coding and analysis.'.t,
  ),
  (
    tag: 'deepseek-r1:671b',
    name: 'DeepSeek R1 · 671B',
    size: '404 GB',
    description: 'Full reasoning model for server-class hardware.'.t,
  ),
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

  Stream<Map> _request(String path, [Map? body]) async* {
    final gen = _generation;
    final client = _http();
    var completed = false;
    try {
      final req = await client.openUrl(
        body == null ? 'GET' : 'POST',
        Uri.http('127.0.0.1:$port', '/api/$path'),
      );
      if (_generation != gen) {
        req.abort();
        throw StateError('Cancelled');
      }
      req.followRedirects = false;
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (_generation != gen) {
        throw StateError('Cancelled');
      }
      var sawLine = false;
      await for (final line
          in res
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .timeout(const Duration(minutes: 5))) {
        if (_generation != gen) {
          throw StateError('Cancelled');
        }
        if (line.trim().isEmpty) continue;
        sawLine = true;
        final data = jsonDecode(line) as Map;
        if (data['error'] != null || res.statusCode != 200) {
          throw StateError(
            data['error']?.toString() ?? 'HTTP ${res.statusCode}',
          );
        }
        yield data;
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
    final tags = {
      for (final m in data['models'] as List)
        if (m['remote_host'] == null && m['remote_model'] == null)
          m['name'] as String,
    };
    if (metadataTtl > Duration.zero) {
      _installedTags = tags;
      _installedAt = _clock();
    }
    return tags;
  }

  Future<void> pull(String tag, ValueChanged<String> progress) async {
    if (!localModels.any((m) => m.tag == tag)) throw ArgumentError.value(tag);
    _invalidateMetadataCache();
    try {
      await for (final data in _request('pull', {'model': tag, 'stream': true})) {
        if (data['status'] == 'success') return;
        final total = data['total'], done = data['completed'];
        progress(
          total is num && total > 0 && done is num
              ? '${(100 * done / total).floor()}%'
              : 'Downloading…'.t,
        );
      }
      throw StateError('Download interrupted'.t);
    } finally {
      _invalidateMetadataCache();
    }
  }

  Future<String> chat(String tag, List<Map<String, String>> messages, {int? context}) =>
      _chat(tag, messages, context: context);

  // Use the same loopback-only, local-model checks as an interactive chat.
  // Summaries get no agent tools, project files or assistant chat history.
  static const summaryTag = 'qwen3.5:27b';
  Future<String> summarize(String system, String user, {int? threads, bool Function()? wanted}) => _chat(summaryTag, [
    {'role': 'system', 'content': system},
    {'role': 'user', 'content': user},
  ], context: 2048, summary: true, threads: threads, wanted: wanted);

  Future<void> _verifyLocal(String tag, {bool Function()? wanted}) async {
    if (!localModels.any((m) => m.tag == tag)) {
      throw StateError('Choose an installed model first.'.t);
    }
    final now = _clock();
    if (metadataTtl > Duration.zero &&
        _verifiedTag == tag &&
        _verifiedAt != null &&
        now.difference(_verifiedAt!) < metadataTtl) {
      return;
    }
    if (wanted?.call() == false) throw StateError('Cancelled');
    final cachedTags = metadataTtl > Duration.zero &&
            _installedTags != null &&
            _installedAt != null &&
            now.difference(_installedAt!) < metadataTtl
        ? _installedTags
        : null;
    final tags = cachedTags ?? await installed();
    if (!tags.contains(tag)) {
      _invalidateMetadataCache();
      throw StateError('Choose an installed model first.'.t);
    }
    if (wanted?.call() == false) throw StateError('Cancelled');
    final show = await _request('show', {'model': tag}).single;
    if (show['remote_host'] != null || show['remote_model'] != null) {
      _invalidateMetadataCache();
      throw StateError('Cloud models are not supported.'.t);
    }
    if (metadataTtl > Duration.zero) {
      _verifiedTag = tag;
      _verifiedAt = _clock();
    }
  }

  Future<String> _chat(
    String tag,
    List<Map<String, String>> messages, {
    int? context,
    bool summary = false,
    int? threads,
    bool Function()? wanted,
  }) async {
    if (wanted?.call() == false) throw StateError('Cancelled');
    await _verifyLocal(tag, wanted: wanted);
    if (wanted?.call() == false) throw StateError('Cancelled');
    final answer = StringBuffer();
    await for (final data in _request('chat', {
      'model': tag,
      'messages': messages,
      'stream': true,
      if (summary) ...{'think': false, 'keep_alive': '3m'},
      if (context != null) 'options': {
        'num_ctx': context,
        if (summary) ...{'num_predict': 160, 'temperature': 0},
        if (summary && threads != null) ...{'num_thread': threads, 'num_batch': 256},
      },
    })) {
      if (wanted?.call() == false) {
        cancel();
        throw StateError('Cancelled');
      }
      answer.write(data['message']?['content'] ?? '');
      if (data['done'] == true && answer.toString().trim().isNotEmpty) {
        return answer.toString().trim();
      }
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
      error = e is StateError
          ? e.message
          : 'Install or start Ollama on this computer, then retry.'.t;
    } finally {
      pulling = null;
      checking = false;
      notifyListeners();
    }
  }
}

// Text only. No agent, credentials, browser, files or shell. Serialize turns
// so a second request cannot evict a large model while it is answering.
class LocalRunner {
  LocalRunner(this.dm, this.api);
  final ClaudeDm dm;
  final Ollama api;
  String? _active;
  bool _on = false;
  void start() {
    _on = true;
    for (final t in dm.tasks) {
      final s = dm.stateOf(t.id);
      if (s.status == ClaudeTaskStatus.running) {
        dm.say(s.copyWith(status: ClaudeTaskStatus.waiting));
      }
    }
    dm.addListener(_look);
    _look();
  }

  void stop() {
    _on = false;
    dm.removeListener(_look);
    api.cancel();
    if (_active case final task?) {
      dm.say(
        dm.stateOf(task).copyWith(status: ClaudeTaskStatus.stopped, doing: ''),
      );
    }
  }

  void _look() {
    if (_active case final task?) {
      if (dm.stateOf(task).status != ClaudeTaskStatus.running) api.cancel();
      return;
    }
    final next = dm.tasks
        .where((t) => dm.stateOf(t.id).status == ClaudeTaskStatus.waiting)
        .firstOrNull;
    if (next != null) unawaited(_run(next));
  }

  Future<void> _run(ClaudeMessage root) async {
    final task = _active = root.id;
    final tag = dm.picksOf(task).model;
    dm.say(
      dm.stateOf(task).copyWith(status: ClaudeTaskStatus.running, doing: tag),
    );
    final beat = Timer.periodic(const Duration(seconds: 20), (_) {
      if (_on && dm.stateOf(task).status == ClaudeTaskStatus.running) {
        dm.say(dm.stateOf(task), live: true);
      }
    });
    final turns = [root, ...dm.threadOf(task).where((m) => !m.progress)];
    var status = ClaudeTaskStatus.done;
    String answer;
    try {
      // A task about Uplink gets the same project guide Claude and Codex get (UplinkProject), as a system message:
      // the model can't read the checkout, push or open PRs from here.
      final guide = UplinkProject.mentionedIn(root.text);
      answer = await api.chat(tag, context: guide ? 8192 : null, [
        if (guide) {'role': 'system', 'content': UplinkProject.guide(push: false, prs: false)},
        for (final m in turns)
          {
            'role': m.by == ClaudeBy.me ? 'user' : 'assistant',
            'content': m.text,
          },
      ]);
    } catch (e) {
      answer = e is StateError
          ? e.message
          : 'Check that Ollama is running and reply to retry.'.t;
      status = ClaudeTaskStatus.failed;
    } finally {
      beat.cancel();
    }
    if (_on && dm.stateOf(task).status == ClaudeTaskStatus.running) {
      final pending =
          dm.threadOf(task).where((m) => !m.progress).length >= turns.length;
      if (!pending) {
        dm.write(
          answer,
          root: task,
          by: ClaudeBy.claude,
          progress: status == ClaudeTaskStatus.failed,
        );
      }
      dm.say(
        dm
            .stateOf(task)
            .copyWith(
              status: pending ? ClaudeTaskStatus.waiting : status,
              doing: '',
            ),
      );
    }
    _active = null;
    if (_on) _look();
  }
}
