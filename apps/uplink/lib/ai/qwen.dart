import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';

import '../perf/profile.dart';
import '../platform_info.dart';
import 'qwen_files_io.dart' if (dart.library.js_interop) 'qwen_files_web.dart' as files;
import 'summary_pacer.dart';
import 'summary_prompt.dart';
import 'summary_language.dart';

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

  /// Cooldown after a failed llama.cpp load so broken or too-large models
  /// are not retried on every prompt.
  static const loadRetryCooldown = Duration(minutes: 2);

  /// The app's folder, set as a computer's app starts (lib/desktop/main.dart; a phone's is its files folder); the
  /// model is kept in its `models/`. Null in a browser.
  static String? folder;

  /// Stands in for the model in tests: answers [system] and [user] (a JSON object where [json]).
  static Future<String?> Function(String system, String user, {bool json})? debugAsk;

  /// Stands in for [LlamaEngine.load] in tests so resident-engine and cooldown behavior can be verified without weights.
  @visibleForTesting
  static Future<LlamaEngine> Function(QwenModel model, ModelParams params)? debugLoadEngine;

  static VoidCallback? _cancelOllama;
  static VoidCallback? _resetOllama;

  static void registerOllamaHooks({required VoidCallback cancel, required VoidCallback reset}) {
    _cancelOllama = cancel;
    _resetOllama = reset;
  }

  static bool isActiveWanted() => instance._activeWanted?.call() ?? true;

  // Consumers of AI answers only need notification when the producer changes,
  // not on every progress tick or when an unused file is deleted.
  final _selection = ValueNotifier<QwenModel?>(null);
  ValueListenable<QwenModel?> get selection => _selection;
  QwenModel? get active => _selection.value;
  bool get ready => debugAsk != null || active != null;

  // Automatic uses the system provider. No installed file or reply choice
  // opts background summaries into running a downloaded model.
  QwenModel? get summaryOverride => summaryModel;
  final _summarySelection = _SummarySelection();
  static const _ollamaChoice = 'ollama:qwen3.5:27b';
  bool _usingOllama = false;
  bool get usingOllama => _usingOllama;
  String? _summaryFailure;
  String? get summaryFailure => _summaryFailure;

  void retrySummaries() {
    _clearLoadFailure();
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
  // All consumers must discard an old answer when either input changes.
  late final Listenable summaryChanges = Listenable.merge([summarySelection, SummaryLanguage.changes]);
  QwenModel? get summaryModel => _summarySelection.value;
  bool get summaryReady => debugAsk != null || summaryModel != null;

  void _selected(QwenModel? general, QwenModel? summaries, {bool ollama = false}) {
    final changed = ollama != _usingOllama;
    _usingOllama = ollama;
    _summaryFailure = null;
    _clearLoadFailure();
    _selection.value = general;
    _summarySelection.select(summaries, changed);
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
  Future<void> _unloading = Future.value();
  Timer? _letGo;
  Future<void> _turn = Future.value();
  bool Function()? _activeWanted;
  bool _activeIsSummary = false;
  VoidCallback? _cancelActive;
  QwenModel? _failedLoadModel;
  DateTime? _loadRetryAfter;

  @visibleForTesting
  QwenModel? get debugLoadedModel => _loadedModel;

  /// Cancels the active generation if its caller no longer wants the result.
  void cancelUnwanted() {
    if (_activeWanted?.call() == false) _cancelActive?.call();
  }

  /// Cancels any in-flight generation immediately.
  void cancelGeneration() => _cancelActive?.call();

  bool _loadCoolingDown(QwenModel model) {
    final until = _loadRetryAfter;
    if (until == null || _failedLoadModel != model) return false;
    if (!clock.now().isBefore(until)) {
      _clearLoadFailure();
      return false;
    }
    return true;
  }

  void _clearLoadFailure() {
    _failedLoadModel = null;
    _loadRetryAfter = null;
  }

  // Local AI chat owns a separate Ollama client. Apple's background features
  // never select a downloaded weight, including on Macs with old choices.
  @visibleForTesting
  static bool? debugInference;
  static bool get deviceRunsIt => debugInference ?? supportsInference(PlatformInfo.operatingSystem);

  @visibleForTesting
  static bool supportsInference(String os) => os == 'windows' || os == 'linux';

  static bool get canManageFiles => deviceRunsIt || PlatformInfo.isAndroid || PlatformInfo.isMacOS;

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
    return _manage(summaryOverride ?? QwenModel.qwen25, () async {
      if (summaryOverride != null) await _setSummaryModel(null);
    }, 'Couldn\'t switch models');
  }

  /// An explicit choice to reuse the copy managed by Local AI. Never pull a
  /// model automatically or remove Ollama files through the GGUF manager.
  Future<void> useOllamaForSummaries() => _manage(QwenModel.qwen35TwentySeven, () async {
    if (!deviceRunsIt || !QwenModel.qwen35TwentySeven.supportedHere || !await hasOllamaModel()) return;
    await files.selectFile(_directory!, _ollamaChoice, summaries: true);
    await _switchTo(active, summaries: QwenModel.qwen35TwentySeven, ollama: true);
  }, 'Couldn’t select Ollama');

  Future<void> _setSummaryModel(QwenModel? model) async {
    await files.selectFile(_directory!, model?.file ?? '', summaries: true);
    await _switchTo(active, summaries: model);
  }

  Future<void> _download(QwenModel model, {required bool summaries}) => _manage(model, () async {
    if (!deviceRunsIt || !model.supportedHere || (model.summaryOnly && !summaries)) return;
    if (_installed.contains(model)) {
      if (summaries && (model != summaryOverride || usingOllama)) await _setSummaryModel(model);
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
    await _switchTo(model, summaries: summaryOverride, ollama: usingOllama);
  }

  /// An in-flight generation may still own the engine. Queue its disposal
  /// before the next generation can load the replacement.
  Future<void> _switchTo(QwenModel? next, {required QwenModel? summaries, bool ollama = false}) {
    final activeChanges = next != active;
    final summaryChanges = summaries != summaryOverride || ollama != usingOllama;
    if ((_activeIsSummary && summaryChanges) || (!_activeIsSummary && activeChanges)) {
      _cancelActive?.call();
    }
    final change = _turn.then((_) async {
      final keepLoaded =
          _loadedModel != null &&
          _loadedModel == next &&
          _loadedPaced == (!ollama && next != null && next == summaries && SummaryPacer.instance.paced());
      if (!keepLoaded) await _unload();
      _selected(next, summaries, ollama: ollama);
    });
    _turn = change.catchError((Object _) {});
    return change;
  }

  Future<void> delete([QwenModel model = QwenModel.qwen25]) => _manage(model, () async {
    notifyListeners();
    final selected = model == summaryOverride && !usingOllama;
    if (selected) await files.selectFile(_directory!, '', summaries: true);
    if (active == model || selected) {
      await _switchTo(active == model ? null : active, summaries: selected ? null : summaryOverride, ollama: usingOllama);
    }
    await files.deleteModel(_path(model));
    if (_summaryDownload == model) _summaryDownload = null;
    _installed.remove(model);
    _partial.remove(model);
    _got = 0;
  }, 'Couldn\'t delete the model');

  /// One recap of a conversation or a single long message.
  Future<String?> summarize(String transcript, {SummaryKind kind = SummaryKind.conversation, bool Function()? wanted}) async {
    final message = kind == SummaryKind.message;
    final brief = summaryModel == QwenModel.qwen25 && kind == SummaryKind.tldr;
    final instruction = brief ? SummaryKind.briefDashboard : kind.instructions(transcript) ?? (message
          ? 'Summarize the message below for me in one sentence of at most 25 words. Only use facts from the message. No preamble.'
          : 'Summarize the chat below for me in one sentence of at most 25 words. Each line is "name: message". Lines starting "You:" are mine; everyone else is someone else. Say who said what by name, and say plainly if anyone asked me for something. Only use facts from the chat. No preamble.');
    final said = await _ask(
      kind.isRecap ? instruction : '$instruction Write in ${SummaryLanguage.output}.',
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
  Future<List<String>?> replies(String transcript, {bool Function()? wanted}) async {
    final said = await _ask(
      'Suggest three different short replies I could send next in the chat below, each at most 8 words, written casually like a text, in the chat\'s language. Each line is "name: message"; lines starting "You:" are mine. Reply to the newest messages from others. Do not start a reply with a name.',
      'Chat:\n$transcript',
      json: true,
      wanted: wanted,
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
  /// (lib/topics/chat_topics.dart). [earlier] are the chat's topics so far, so a return to one is named as it was.
  Future<String?> topic(String transcript, {List<String> earlier = const []}) => _ask(
        'Name the topic of the chat below in one to three words, like a short heading (for example: New game, Sam\'s dog, Money). '
        '${earlier.isEmpty ? '' : 'Topics earlier in this chat: ${earlier.join(', ')}. If the chat below is about one of them, answer with that topic exactly. '}'
        'Answer with the topic only, in ${SummaryLanguage.output}, no punctuation.',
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
      final useOllama = summary && usingOllama;
      if (model == null ||
          (summary && _summaryFailure != null) ||
          (!useOllama && _loadCoolingDown(model)) ||
          wanted?.call() == false) {
        return null;
      }
      final paced = useOllama
          ? SummaryPacer.instance.paced()
          : !usingOllama && model == summaryModel && SummaryPacer.instance.paced();
      ProfileSpan? generating;
      String? answer;
      var cancelled = false;
      Timer? watchWanted;
      void cancelNow() {
        if (cancelled) return;
        cancelled = true;
        if (useOllama) {
          _cancelOllama?.call();
        } else {
          _engine?.cancelGeneration();
        }
      }
      _activeWanted = wanted;
      _activeIsSummary = summary;
      _cancelActive = cancelNow;
      if (wanted != null) {
        watchWanted = Timer.periodic(const Duration(milliseconds: 250), (_) {
          if (wanted() == false) cancelNow();
        });
      }
      try {
        if (useOllama) {
          // Ollama runs out of process; never evict a resident llama.cpp engine.
          generating = ProfileSession.begin(ProfileTask.generate, model: model);
          answer = await files.ollamaSummary(system, user, threads: paced ? _workerCount : null);
          if (cancelled || wanted?.call() == false) return null;
          return answer;
        }
        _letGo?.cancel();
        _letGo = null;
        // Keep one configuration when replies and summaries share an engine.
        // Alternating configurations would repeatedly reload gigabytes.
        if (_loadedModel != null && (_loadedModel != model || _loadedPaced != paced)) await _unload();
        if (cancelled || wanted?.call() == false) return null;
        final engine = await (_loading ??= _load(model, paced));
        if (cancelled || wanted?.call() == false) return null;
        generating = ProfileSession.begin(ProfileTask.generate, model: model);
        final out = StringBuffer();
        await for (final chunk in engine.create(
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
        )) {
          if (cancelled || wanted?.call() == false) {
            cancelNow();
            return null;
          }
          final delta = chunk.text;
          if (delta.isNotEmpty) out.write(delta);
        }
        if (cancelled || wanted?.call() == false) return null;
        answer = out.toString();
        return answer;
      } catch (error) {
        if (cancelled || wanted?.call() == false) return null;
        // A failed load should not be repeated for every message or prompt.
        if (summary && (useOllama || _engine == null)) {
          _summaryFailure = failureMessage(error, ollama: useOllama);
          if (!useOllama && _engine == null) {
            _failedLoadModel = model;
            _loadRetryAfter = clock.now().add(loadRetryCooldown);
          }
          notifyListeners();
        } else if (!useOllama && _engine == null) {
          _failedLoadModel = model;
          _loadRetryAfter = clock.now().add(loadRetryCooldown);
        }
        return null;
      } finally {
        watchWanted?.cancel();
        if (identical(_cancelActive, cancelNow)) {
          _cancelActive = null;
          _activeWanted = null;
          _activeIsSummary = false;
        }
        generating?.end(empty: answer == null || answer.isEmpty);
        if (!useOllama && _engine != null) {
          _letGo?.cancel();
          _letGo = Timer(idle, () => unawaited(_unload()));
        }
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
      await _unloading;
      final params = modelParams(paced: paced);
      final loader = debugLoadEngine;
      final engine = loader != null
          ? await loader(model, params)
          : await LlamaEngine.load(LlamaModel(ModelSource.parse(_path(model))), params: params);
      _engine = engine;
      _loadedModel = model;
      _loadedPaced = paced;
      _clearLoadFailure();
      return engine;
    } catch (_) {
      _loading = null;
      rethrow;
    } finally {
      loading?.end(empty: _engine == null);
    }
  }

  Future<void> _unload() {
    _letGo?.cancel();
    _letGo = null;
    final engine = _engine;
    _engine = null;
    _loadedModel = null;
    _loadedPaced = false;
    _loading = null;
    if (engine == null) return _unloading;
    final next = _unloading.then((_) => engine.dispose()).catchError((Object _) {});
    _unloading = next;
    return next;
  }

  /// Puts it back as it was before anything was asked, for tests.
  @visibleForTesting
  void debugReset({
    QwenState state = QwenState.unsupported,
    int got = 0,
    QwenModel model = QwenModel.qwen25,
    Object? summaryError,
    bool ollama = false,
  }) {
    _letGo?.cancel();
    _letGo = null;
    _cancelActive?.call();
    _cancelActive = null;
    _activeWanted = null;
    _activeIsSummary = false;
    final engine = _engine;
    _engine = null;
    _loadedModel = null;
    _loadedPaced = false;
    _loading = null;
    if (engine != null) unawaited(engine.dispose());
    _unloading = Future.value();
    _clearLoadFailure();
    _resetOllama?.call();
    _turn = Future.value();
    _supported = state != QwenState.unsupported;
    _scan = _supported ? Future.value() : null;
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
    _selected(chosen, ollama ? QwenModel.qwen35TwentySeven : chosen, ollama: ollama);
    if (summaryError != null) _summaryFailure = failureMessage(summaryError, ollama: ollama);
  }
}
