import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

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
  qwen25('Qwen2.5 1.5B'),
  qwen35Two('Qwen3.5 2B'),
  qwen35Four('Qwen3.5 4B'),
  qwen35Nine('Qwen3.5 9B'),
  qwen35TwentySeven('Qwen3.5 27B');

  const QwenModel(this.label);
  final String label;
  static final _catalogue = <String, core.ModelTable>{};
  static core.ModelTable table(String os) => _catalogue.putIfAbsent(os, () => core.modelTable(os));
  static core.ModelTable get here => table(PlatformInfo.operatingSystem);
  core.DeviceModel get _info => here.models.firstWhere((m) => m.name == name);
  bool get summaryOnly => _info.summaryOnly;
  bool get supportedHere => _info.supported;
  String get file => _info.file;
  String get sha256 => _info.sha;
  int get bytes => _info.bytes;
  String get url => _info.url;
  static QwenModel? named(String? name) => name == null ? null : values.byName(name);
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
  static Duration get idle => Duration(milliseconds: QwenModel.here.idleMs);

  /// Cooldown after a failed llama.cpp load so broken or too-large models
  /// are not retried on every prompt.
  static Duration get loadRetryCooldown => Duration(milliseconds: QwenModel.here.retryMs);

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
  core.ModelSelection get _current => (general: active?.name, summaries: summaryOverride?.name, ollama: usingOllama);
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
    final failure = core.modelFailure(reason: error.toString(), ollama: ollama, summary: true, loaded: false, now: 0);
    return _failureWords(failure);
  }

  static String _failureWords(core.ModelError failure) => switch (failure.reason) {
    'memory' => 'Not enough memory. Choose a smaller model under Summary quality.',
    'ollama' => 'Check that Ollama is running with Qwen 3.5 27B installed.',
    _ => 'Could not load the summary model. Choose a smaller model or retry.',
  };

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
  static bool supportsInference(String os) => QwenModel.table(os).inference;

  static bool get canManageFiles => deviceRunsIt || QwenModel.here.manage && !QwenModel.here.inference;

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
    final choice = core.modelSelected(installed: [for (final model in _installed) model.name], general: selected,
        summaries: summaries, inference: deviceRunsIt, desktop: QwenModel.qwen35TwentySeven.supportedHere);
    _selected(QwenModel.named(choice.general), QwenModel.named(choice.summaries), ollama: choice.ollama);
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

  Future<void> download([QwenModel model = QwenModel.qwen25]) => _change(model, 'download', 'Couldn\'t download the model');

  Future<void> useForSummaries(QwenModel? model) => model == null
      ? _change(summaryOverride ?? QwenModel.qwen25, 'clear', 'Couldn\'t switch models')
      : _change(model, 'summaries', 'Couldn\'t download the model');

  Future<void> useOllamaForSummaries() => _change(QwenModel.qwen35TwentySeven, 'ollama', 'Couldn’t select Ollama');
  Future<void> use(QwenModel model) => _change(model, 'use', 'Couldn\'t switch models');
  Future<void> delete([QwenModel model = QwenModel.qwen25]) => _change(model, 'delete', 'Couldn\'t delete the model');

  Future<void> _change(QwenModel model, String action, String failure) => _manage(model, () async {
    final plan = core.modelManage((
      name: model.name, action: action, installed: _installed.contains(model), inference: deviceRunsIt,
      supported: model.supportedHere, busy: false, selected: _current,
      ollamaHere: action == 'ollama' && deviceRunsIt && model.supportedHere && await hasOllamaModel(),
    ));
    if (plan == null) return;
    if (plan.action == 'download' && !await _fetch(model, plan.summaries)) return;
    if (action == 'use' || plan.action == 'delete') notifyListeners();
    if (plan.write case final file?) await files.selectFile(_directory!, file, summaries: plan.summaries);
    if (plan.next != _current || plan.action != 'delete') await _switchTo(plan.next);
    if (plan.action == 'delete') {
      await files.deleteModel(_path(model));
      if (_summaryDownload == model) _summaryDownload = null;
      _installed.remove(model);
      _partial.remove(model);
      _got = 0;
    }
  }, failure);

  Future<bool> _fetch(QwenModel model, bool summaries) async {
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
    if (_stop) return false;
    final hash = await files.partSha256(path);
    final result = core.modelFinish(name: model.name, stopped: _stop, digest: hash);
    if (result == 'stop') return false;
    if (result != 'keep') {
      await files.deleteModel(path);
      _partial.remove(model);
      throw const FormatException(wrongFile);
    }
    await files.keepPart(path);
    _partial.remove(model);
    _installed.add(model);
    _summaryDownload = null;
    return true;
  }

  void stop() => _stop = true;

  Future<void> _switchTo(core.ModelSelection next) {
    core.ModelSwitch plan() => core.modelSwitch(old: _current, next: next, activeSummary: _activeIsSummary,
        loaded: _loadedModel?.name, loadedPaced: _loadedPaced, pace: SummaryPacer.instance.paced());
    if (plan().cancel) _cancelActive?.call();
    // Re-read the actual resident engine when the active request releases it.
    final change = _turn.then((_) async {
      if (plan().unload) await _unload();
      _selected(QwenModel.named(next.general), QwenModel.named(next.summaries), ollama: next.ollama);
    });
    _turn = change.catchError((Object _) {});
    return change;
  }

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
    return said == null ? null : core.modelReplies(said);
  }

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
      final selected = summary ? summaryModel : active;
      final job = core.modelRun((
        selected: _current, summary: summary, failed: _summaryFailure != null, cooling: selected != null && _loadCoolingDown(selected),
        wanted: wanted?.call() ?? true, paced: SummaryPacer.instance.paced(), loaded: _loadedModel?.name,
        loadedPaced: _loadedPaced, processors: PlatformInfo.numberOfProcessors, recap: recap, brief: brief, json: json,
      ));
      if (job == null) return null;
      final model = QwenModel.values.byName(job.model);
      final useOllama = job.ollama;
      final paced = job.paced;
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
          answer = await files.ollamaSummary(system, user, threads: paced ? job.threads : null);
          if (cancelled || wanted?.call() == false) return null;
          return answer;
        }
        _letGo?.cancel();
        _letGo = null;
        // Keep one configuration when replies and summaries share an engine.
        // Alternating configurations would repeatedly reload gigabytes.
        if (job.unload) await _unload();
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
          params: job.penalty == null
              ? GenerationParams(maxTokens: job.tokens, temp: job.temp)
              : GenerationParams(maxTokens: job.tokens, temp: job.temp, penalty: job.penalty!),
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
        final failure = core.modelFailure(reason: error.toString(), ollama: useOllama, summary: summary,
            loaded: _engine != null, now: clock.now().millisecondsSinceEpoch);
        if (failure.retryAt case final at?) {
          _failedLoadModel = model;
          _loadRetryAfter = DateTime.fromMillisecondsSinceEpoch(at);
        }
        if (failure.hold) {
          _summaryFailure = _failureWords(failure);
          notifyListeners();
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

  static ModelParams modelParams({required bool paced}) {
    final settings = core.modelSettings(PlatformInfo.numberOfProcessors);
    if (!paced) return ModelParams(contextSize: settings.contextSize);
    return ModelParams(contextSize: settings.contextSize, numberOfThreads: settings.threads, numberOfThreadsBatch: settings.threads,
        batchSize: settings.batch, microBatchSize: settings.microBatch);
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
