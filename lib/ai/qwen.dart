import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';

import '../perf/profile.dart';
import '../platform_info.dart';
import 'apple_ai.dart';
import 'qwen_files_io.dart' if (dart.library.js_interop) 'qwen_files_web.dart' as files;
import 'summary_pacer.dart';
import 'summary_prompt.dart';

/// The fetch the model's own file is brought in by, for whatever else is fetched whole and believed only by its
/// SHA-256 (the other networks' helpers, lib/inbox/helper_store.dart): into [path]`.part`, going on from what an
/// earlier try left. A browser has no files, and its half refuses.
Future<void> fetchFileInto(String url, String path, {int? most, required void Function(int got, int? whole) got, required bool Function() stop}) =>
    files.fetchInto(url, path, most: most, got: got, stop: stop);

/// Where the device's own model stands (lib/ai/qwen.dart).
enum QwenState {
  /// Not on this device: a browser, or before the app's folder is known.
  unsupported,

  /// Not fetched yet (or deleted): it can be.
  absent,

  /// Being fetched: [Qwen.got] of [QwenModel.bytes].
  downloading,

  /// On the device, checked, ready to be asked.
  ready,

  /// The last fetch failed ([Qwen.error]); it can be tried again, and goes on from where it stopped.
  failed,
}

/// The original filename stays unchanged so existing installs need no migration.
/// The newer GGUFs are Unsloth's text weights pinned to verified revisions.
enum QwenModel {
  qwen25(
    'Qwen2.5 1.5B', 'qwen2.5-1.5b-instruct-q4_k_m.gguf', 1117320736,
    'Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main',
    '6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e',
  ),
  qwen35Two(
    'Qwen3.5 2B', 'Qwen3.5-2B-Q4_K_M.gguf', 1280835840,
    'unsloth/Qwen3.5-2B-GGUF/resolve/f6d5376be1edb4d416d56da11e5397a961aca8ae',
    'aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223',
  ),
  qwen35Four(
    'Qwen3.5 4B', 'Qwen3.5-4B-Q4_K_M.gguf', 2740937888,
    'unsloth/Qwen3.5-4B-GGUF/resolve/e87f176479d0855a907a41277aca2f8ee7a09523',
    '00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4',
  ),
  qwen35Nine(
    'Qwen3.5 9B', 'Qwen3.5-9B-Q4_K_M.gguf', 5680522464,
    'unsloth/Qwen3.5-9B-GGUF/resolve/3885219b6810b007914f3a7950a8d1b469d598a5',
    '03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8',
  ),
  qwen35TwentySeven(
    'Qwen3.5 27B', 'Qwen3.5-27B-Q4_K_M.gguf', 16740812704,
    'unsloth/Qwen3.5-27B-GGUF/resolve/3221f178a6b842d04f1fb42f1c413534adcc0a6a',
    '84b5f7f112156d63836a01a69dc3f11a6ba63b10a23b8ca7a7efaf52d5a2d806',
  );

  // Phones recognize the model on received summaries, but never download it.
  bool get summaryOnly => this == qwen35Nine || this == qwen35TwentySeven;
  bool get supportedHere => !summaryOnly || PlatformInfo.isMacOS || PlatformInfo.isLinux || PlatformInfo.isWindows;

  const QwenModel(this.label, this.file, this.bytes, this._source, this.sha256);

  final String label, file, _source, sha256;
  final int bytes;
  String get url => 'https://huggingface.co/$_source/$file';
}

// A different provider for the same model must also invalidate cached answers.
class _SummarySelection extends ValueNotifier<QwenModel?> {
  _SummarySelection() : super(null);
  void select(QwenModel? model, bool providerChanged) {
    if (value == model && providerChanged) {
      notifyListeners();
    } else {
      value = model;
    }
  }
}

/// On-device summaries, replies and moderation reviews. Downloads are explicit
/// and independent. Only one llama.cpp engine is resident at a time.
class Qwen extends ChangeNotifier {
  Qwen._();
  static final Qwen instance = Qwen._();

  /// [error] where the file that came was not the one it should be.
  static const wrongFile = 'The model downloaded wrong';

  /// How long it stays loaded without a question.
  static const idle = Duration(minutes: 3);

  /// The app's folder, set as a computer's app starts (lib/desktop/main.dart; a phone's is its files folder); the
  /// model is kept in its `models/`. Null in a browser.
  static String? folder;

  /// Stands in for the model in tests: answers [system] and [user] (a JSON object where [json]).
  static Future<String?> Function(String system, String user, {bool json})? debugAsk;

  // Consumers of AI answers only need notification when the producer changes,
  // not on every progress tick or when an unused file is deleted.
  final _selection = ValueNotifier<QwenModel?>(null);
  ValueListenable<QwenModel?> get selection => _selection;
  QwenModel? get active => _selection.value;
  bool get ready => debugAsk != null || active != null;

  // Automatic prefers system AI. Only an already installed lightweight model
  // can be selected automatically. Replies never opt summaries into a larger model.
  bool _nativeAvailable = false;
  QwenModel? get _automatic => !_nativeAvailable && deviceRunsIt && _installed.contains(QwenModel.qwen25) ? QwenModel.qwen25 : null;

  // Only changes to the effective producer invalidate stored summaries.
  QwenModel? _summaryOverride;
  QwenModel? get summaryOverride => _summaryOverride;
  final _summarySelection = _SummarySelection();
  static const _ollamaChoice = 'ollama:qwen3.5:27b';
  bool _usingOllama = false;
  bool get usingOllama => _usingOllama;
  String? _summaryFailure;
  String? get summaryFailure => _summaryFailure;

  void retrySummaries() {
    if (_summaryFailure == null) return;
    _summaryFailure = null;
    notifyListeners();
  }

  @visibleForTesting
  static String failureMessage(Object error, {required bool ollama}) {
    // Never display a local service's raw error (it may include prompt text).
    final message = error.toString().toLowerCase();
    if (message.contains('memory') || message.contains('model requires') || message.contains('allocate')) {
      return 'Not enough memory. Choose a smaller model under Summary quality.';
    }
    return ollama ? 'Check that Ollama is running with Qwen 3.5 27B installed.' : 'Could not load the summary model. Choose a smaller model or retry.';
  }
  static Future<bool> hasOllamaModel() => files.hasOllamaModel();
  ValueListenable<QwenModel?> get summarySelection => _summarySelection;
  QwenModel? get summaryModel => _summarySelection.value;
  bool get summaryReady => debugAsk != null || summaryModel != null;

  void _selected(QwenModel? general, QwenModel? summaries, {bool ollama = false}) {
    final changed = ollama != _usingOllama;
    _usingOllama = ollama;
    _summaryFailure = null;
    _summaryOverride = summaries;
    _selection.value = general;
    _summarySelection.select(summaries ?? _automatic, changed);
  }

  final _installed = <QwenModel>{};
  final _partial = <QwenModel, int>{};
  int partialBytes(QwenModel model) => _partial[model] ?? 0;
  QwenModel? _downloading, _failed, _summaryDownload;
  bool forSummaries(QwenModel model) => _summaryDownload == model;
  bool _busy = false;
  bool get busy => _busy;
  bool _supported = false;

  QwenState stateOf(QwenModel model) {
    if (!_supported || !model.supportedHere) return QwenState.unsupported;
    if (_installed.contains(model)) return QwenState.ready;
    if (_downloading == model) return QwenState.downloading;
    if (_failed == model) return QwenState.failed;
    return QwenState.absent;
  }

  /// A new download does not interrupt the model that's already in use.
  QwenState get state {
    if (active != null) return QwenState.ready;
    if (_downloading != null) return QwenState.downloading;
    if (_failed != null) return QwenState.failed;
    return _supported ? QwenState.absent : QwenState.unsupported;
  }

  int get got => _got;
  int _got = 0;
  String? get error => _error;
  String? errorFor(QwenModel model) => _failed == model ? _error : null;
  String? _error;

  String? get _directory {
    final f = folder ?? files.defaultFolder();
    return f == null ? null : '$f/models';
  }

  String _path(QwenModel model) => '$_directory/${model.file}';

  Future<void>? _scan;
  bool _stop = false;
  LlamaEngine? _engine;
  QwenModel? _loadedModel;
  bool _loadedPaced = false;
  Future<LlamaEngine>? _loading;
  Timer? _letGo;
  Future<void> _turn = Future.value();

  /// Phones use the system provider even if an older version selected a GGUF.
  static bool get deviceRunsIt => !PlatformInfo.isWeb && supportsInference(PlatformInfo.operatingSystem, PlatformInfo.operatingSystemVersion);

  @visibleForTesting
  static bool supportsInference(String os, String version) =>
      os == 'windows' || os == 'linux' || (os == 'macos' && macRunsIt(version));

  // Keep the delete controls for old Android downloads without selecting them.
  static bool get canManageFiles => deviceRunsIt || PlatformInfo.isAndroid;

  /// A Mac saying [version] of itself ("Version 14.5 (Build 23F79)") is macOS 13.3 or newer.
  @visibleForTesting
  static bool macRunsIt(String version) {
    final m = RegExp(r'(\d+)\.(\d+)').firstMatch(version);
    if (m == null) return false;
    final major = int.parse(m[1]!), minor = int.parse(m[2]!);
    return major > 13 || (major == 13 && minor >= 3);
  }

  /// Concurrent callers all wait for the same selection and file checks.
  Future<void> look() => _scan ??= _discover();

  Future<void> _discover() async {
    final directory = _directory;
    if (directory == null || !files.filesHere || !canManageFiles) return;
    String? selected, summaries;
    try {
      if (deviceRunsIt) selected = await files.selectedFile(directory);
      for (final model in QwenModel.values) {
        if (!model.supportedHere) continue;
        final path = _path(model);
        if (await files.sizeOf(path) == model.bytes) {
          _installed.add(model);
        } else {
          _partial[model] = await files.sizeOf('$path.part') ?? 0;
        }
      }
      if (deviceRunsIt) summaries = await files.selectedFile(directory, summaries: true);
    } catch (_) {
      // An inaccessible file must not prevent startup or the system fallback.
    }
    _supported = true;
    if (!deviceRunsIt) {
      notifyListeners();
      return;
    }
    _nativeAvailable = await hasNativeMacModel();
    QwenModel? installed(String? name) => _installed.where((m) => m.file == name).firstOrNull;
    final general = installed(selected ?? QwenModel.qwen25.file);
    final ollama = summaries == _ollamaChoice && QwenModel.qwen35TwentySeven.supportedHere;
    _selected(general?.summaryOnly == true ? null : general, ollama ? QwenModel.qwen35TwentySeven : installed(summaries), ollama: ollama);
    notifyListeners();
  }

  /// Serialize changes to the model files, including Stop while verifying.
  Future<void> _manage(QwenModel model, Future<void> Function() action, String failure) async {
    await look();
    if (_busy || !_supported) return;
    _busy = true;
    _failed = null;
    _error = null;
    try {
      await action();
    } catch (e) {
      _failed = model;
      _error = e is FormatException ? e.message : failure;
    } finally {
      _downloading = null;
      _busy = false;
      notifyListeners();
    }
  }

  /// Download and select only after verification. An interrupted download is
  /// kept under this model's own filename, even when another is tried next.
  Future<void> download([QwenModel model = QwenModel.qwen25]) => _download(model, summaries: false);

  /// Only an explicit choice in Settings can start this download.
  Future<void> useForSummaries(QwenModel? model) {
    if (model != null) return _download(model, summaries: true);
    return _manage(_summaryOverride ?? QwenModel.qwen25, () async {
      await _setSummaryModel(null);
    }, 'Couldn\'t switch models');
  }

  /// An explicit choice to reuse the copy managed by Local AI. Never pull a
  /// model automatically or remove Ollama files through the GGUF manager.
  Future<void> useOllamaForSummaries() => _manage(QwenModel.qwen35TwentySeven, () async {
    if (!QwenModel.qwen35TwentySeven.supportedHere || !await hasOllamaModel()) return;
    await files.selectFile(_directory!, _ollamaChoice, summaries: true);
    await _switchTo(active, summaries: QwenModel.qwen35TwentySeven, ollama: true);
  }, 'Couldn’t select Ollama');

  Future<void> _setSummaryModel(QwenModel? model) async {
    if (model == null) _nativeAvailable = await hasNativeMacModel();
    await files.selectFile(_directory!, model?.file ?? '', summaries: true);
    await _switchTo(active, summaries: model);
  }

  Future<void> _download(QwenModel model, {required bool summaries}) => _manage(model, () async {
    if (!deviceRunsIt || !model.supportedHere || (model.summaryOnly && !summaries)) return;
    if (_installed.contains(model)) {
      if (summaries && (model != _summaryOverride || usingOllama)) await _setSummaryModel(model);
      return;
    }
    _summaryDownload = summaries ? model : null;
    final path = _path(model);
    _stop = false;
    _got = partialBytes(model);
    _downloading = model;
    notifyListeners();
    var told = DateTime.fromMillisecondsSinceEpoch(0);
    await files.fetchInto(model.url, path, most: model.bytes, stop: () => _stop, got: (got, _) {
      _got = _partial[model] = got;
      final now = DateTime.now();
      if (now.difference(told) > const Duration(milliseconds: 200)) {
        told = now;
        notifyListeners();
      }
    });
    if (_stop) return;
    final hash = await files.partSha256(path);
    if (_stop) return;
    if (hash != model.sha256) {
      await files.deleteModel(path);
      _partial.remove(model);
      throw const FormatException(wrongFile);
    }
    await files.keepPart(path);
    _partial.remove(model);
    _installed.add(model);
    _summaryDownload = null;
    if (summaries) {
      await _setSummaryModel(model);
    } else {
      await _activate(model);
    }
  }, 'Couldn\'t download the model');

  void stop() => _stop = true;

  Future<void> use(QwenModel model) => _manage(model, () async {
    if (!deviceRunsIt || model.summaryOnly || !_installed.contains(model) || active == model) return;
    notifyListeners();
    await _activate(model);
  }, 'Couldn\'t switch models');

  Future<void> _activate(QwenModel model) async {
    await files.selectFile(_directory!, model.file);
    await _switchTo(model, summaries: _summaryOverride, ollama: usingOllama);
  }

  /// An in-flight generation may still own the engine. Queue its disposal
  /// before the next generation can load the replacement.
  Future<void> _switchTo(QwenModel? next, {required QwenModel? summaries, bool ollama = false}) {
    final change = _turn.then((_) async {
      await _unload();
      _selected(next, summaries, ollama: ollama);
    });
    _turn = change.catchError((Object _) {});
    return change;
  }

  Future<void> delete([QwenModel model = QwenModel.qwen25]) => _manage(model, () async {
    notifyListeners();
    final selected = model == _summaryOverride && !usingOllama;
    if (selected) await files.selectFile(_directory!, '', summaries: true);
    if (selected) _nativeAvailable = await hasNativeMacModel();
    _installed.remove(model);
    if (active == model || (summaryModel == model && !usingOllama)) {
      await _switchTo(active == model ? null : active, summaries: selected ? null : _summaryOverride, ollama: usingOllama);
    }
    await files.deleteModel(_path(model));
    if (_summaryDownload == model) _summaryDownload = null;
    _partial.remove(model);
    _got = 0;
  }, 'Couldn\'t delete the model');

  /// One recap of a conversation or a single long message.
  Future<String?> summarize(String transcript, {SummaryKind kind = SummaryKind.conversation, bool Function()? wanted}) async {
    final message = kind == SummaryKind.message;
    final brief = summaryModel == QwenModel.qwen25 && kind == SummaryKind.tldr;
    final said = await _ask(
      brief ? SummaryKind.briefDashboard : kind.instructions(transcript) ?? (message
          ? 'Summarize the message below for me in one sentence of at most 25 words. Only use facts from the message. No preamble.'
          : 'Summarize the chat below for me in one sentence of at most 25 words. Each line is "name: message". Lines starting "You:" are mine; everyone else is someone else. Say who said what by name, and say plainly if anyone asked me for something. Only use facts from the chat. No preamble.'),
      '${message ? 'Message' : 'Chat'}:\n$transcript',
      recap: kind.isRecap,
      brief: brief,
      summary: true,
      wanted: wanted,
    );
    final s = said?.trim().replaceAll(RegExp(r'^summary:\s*', caseSensitive: false), '');
    return s == null || s.isEmpty ? null : s;
  }

  /// Three short replies the person could send next in [transcript] (as [summarize] reads it); null where it can't.
  Future<List<String>?> replies(String transcript) async {
    final said = await _ask(
      'Suggest three different short replies I could send next in the chat below, each at most 8 words, written casually like a text, in the chat\'s language. Each line is "name: message"; lines starting "You:" are mine. Reply to the newest messages from others. Do not start a reply with a name.',
      'Chat:\n$transcript',
      json: true,
    );
    if (said == null) return null;
    try {
      final list = (jsonDecode(said) as Map)['replies'] as List;
      final out = [
        for (final r in list)
          if (r is String && r.trim().isNotEmpty) r.trim().replaceAll(RegExp(r'^you:\s*', caseSensitive: false), ''),
      ];
      return out.isEmpty ? null : out.take(3).toList();
    } catch (_) {
      return null;
    }
  }

  /// What [transcript] (as [summarize] reads it) is about, in one to three words, as a heading: for the chat's map
  /// (lib/chat_topics.dart). [earlier] are the chat's topics so far, so a return to one is named as it was.
  Future<String?> topic(String transcript, {List<String> earlier = const []}) => _ask(
        'Name the topic of the chat below in one to three words, like a short heading (for example: New game, Sam\'s dog, Money). '
        '${earlier.isEmpty ? '' : 'Topics earlier in this chat: ${earlier.join(', ')}. If the chat below is about one of them, answer with that topic exactly. '}'
        'Answer with the topic only, no punctuation.',
        'Chat:\n$transcript',
      );

  /// [system]'s question of [user]'s words, answered in a line or two; null where it can't. For the automod's second
  /// look at what it held (lib/automod/automod_ai.dart).
  Future<String?> answer(String system, String user) => _ask(system, user);

  static const _repliesFormat = {
    'type': 'json_schema',
    'json_schema': {
      'schema': {
        'type': 'object',
        'properties': {
          'replies': {
            'type': 'array',
            'items': {'type': 'string', 'maxLength': 60},
            'minItems': 3,
            'maxItems': 3,
          },
        },
        'required': ['replies'],
      },
    },
  };

  /// Asks the model, one question at a time, loading it where it isn't; null where it isn't here or fails.
  Future<String?> _ask(String system, String user, {bool json = false, bool recap = false, bool brief = false, bool summary = false, bool Function()? wanted}) {
    if (!deviceRunsIt) return Future.value(null);
    final test = debugAsk;
    if (test != null) return test(system, user, json: json);
    final waiting = ProfileSession.begin(ProfileTask.engineWait);
    final asked = _turn.then((_) async {
      waiting?.end();
      await look();
      final model = summary ? summaryModel : active;
      if (model == null || (summary && _summaryFailure != null) || wanted?.call() == false) return null;
      _letGo?.cancel();
      ProfileSpan? generating;
      String? answer;
      try {
        // Keep one configuration when replies and summaries share an engine.
        // Alternating configurations would repeatedly reload gigabytes.
        final paced = model == summaryModel && SummaryPacer.instance.paced();
        if (_loadedModel != null && (_loadedModel != model || _loadedPaced != paced)) await _unload();
        if (wanted?.call() == false) return null;
        if (summary && usingOllama) {
          generating = ProfileSession.begin(ProfileTask.generate, model: model);
          answer = await files.ollamaSummary(system, user, threads: paced ? _workerCount : null);
          return answer;
        }
        final engine = await (_loading ??= _load(model, paced));
        if (wanted?.call() == false) return null;
        generating = ProfileSession.begin(ProfileTask.generate, model: model);
        answer = await engine
            .create(
              [
                LlamaChatMessage.fromText(role: LlamaChatRole.system, text: system),
                LlamaChatMessage.fromText(role: LlamaChatRole.user, text: user),
              ],
              // Qwen3.5 must spend the short output budget on the answer.
              enableThinking: false,
              params: recap
                  ? GenerationParams(maxTokens: brief ? 80 : 160, temp: 0, penalty: 1.05)
                  : GenerationParams(maxTokens: json ? 90 : 70, temp: json ? 0.5 : 0.2),
              responseFormat: json ? _repliesFormat : null,
            )
            .text();
        return answer;
      } catch (error) {
        // A failed load should not be repeated for every message in the week.
        if (summary && (usingOllama || _engine == null)) {
          _summaryFailure = failureMessage(error, ollama: usingOllama);
          notifyListeners();
        }
        return null;
      } finally {
        generating?.end(empty: answer == null || answer.isEmpty);
        _letGo = Timer(idle, () => unawaited(_unload()));
      }
    });
    _turn = asked.then((_) {}, onError: (_) {});
    return asked;
  }

  static int get _workerCount => (PlatformInfo.numberOfProcessors ~/ 2).clamp(1, 2);

  static ModelParams modelParams({required bool paced}) {
    if (!paced) return const ModelParams(contextSize: 2048);
    final threads = _workerCount;
    return ModelParams(contextSize: 2048, numberOfThreads: threads, numberOfThreadsBatch: threads, batchSize: 256, microBatchSize: 64);
  }

  Future<LlamaEngine> _load(QwenModel model, bool paced) async {
    final loading = ProfileSession.begin(ProfileTask.load, model: model);
    try {
      final engine = await LlamaEngine.load(LlamaModel(ModelSource.parse(_path(model))), params: modelParams(paced: paced));
      _engine = engine;
      _loadedModel = model;
      _loadedPaced = paced;
      return engine;
    } catch (_) {
      _loading = null;
      rethrow;
    } finally {
      loading?.end(empty: _engine == null);
    }
  }

  Future<void> _unload() async {
    _letGo?.cancel();
    final engine = _engine;
    _engine = null;
    _loadedModel = null;
    _loading = null;
    if (engine != null) await engine.dispose();
  }

  /// Puts it back as it was before anything was asked, for tests.
  @visibleForTesting
  void debugReset({QwenState state = QwenState.unsupported, int got = 0, QwenModel model = QwenModel.qwen25}) {
    _supported = state != QwenState.unsupported;
    _scan = _supported ? Future.value() : null;
    _nativeAvailable = false;
    _installed.clear();
    _partial.clear();
    if (state == QwenState.ready) _installed.add(model);
    _downloading = state == QwenState.downloading ? model : null;
    _failed = state == QwenState.failed ? model : null;
    _summaryDownload = null;
    _busy = _downloading != null;
    _got = got;
    _error = null;
    _stop = false;
    // A ready fixture explicitly chooses its producer for both kinds of requests.
    final chosen = state == QwenState.ready ? model : null;
    _selected(chosen, chosen);
  }
}
