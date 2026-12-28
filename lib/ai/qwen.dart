import 'package:uplink_core/uplink_core.dart' as core;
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
import '../l10n/words.dart';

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
    _retry = null;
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
  // All consumers must discard an old answer when either input changes.
  late final Listenable summaryChanges = Listenable.merge([_summarySelection, SummaryLanguage.changes]);
  QwenModel? get summaryModel => _summarySelection.value;
  bool get summaryReady => debugAsk != null || summaryModel != null;

  void _selected(QwenModel? general, QwenModel? summaries, {bool ollama = false}) {
    final changed = ollama != _usingOllama;
    _usingOllama = ollama;
    _summaryFailure = null;
    _retry = null;
    _selection.value = general;
    _summarySelection.select(summaries, changed);
  }

  core.RecapInventory _files = (supported: false, busy: false, installed: const [], downloading: null, failed: null, summary: null);
  // Streaming byte counters stay beside the file handles.
  final _partial = <QwenModel, int>{};
  int partialBytes(QwenModel model) => _partial[model] ?? 0;
  bool forSummaries(QwenModel model) => _files.summary == model.name;
  bool get busy => _files.busy;

  // These five flags completely describe the core's answer. The same
  // values are requested for every entry on each settings page rebuild.
  static final _states = <(bool, bool, bool, bool, bool), QwenState>{};
  static QwenState _state({required bool supported, required bool installed, required bool downloading, required bool failed, required bool individual}) {
    final key = (supported, installed, downloading, failed, individual);
    return _states.putIfAbsent(key, () => QwenState.values.byName(core.recapModelState(
      supported: supported, installed: installed, downloading: downloading, failed: failed, individual: individual,
    )));
  }

  QwenState stateOf(QwenModel model) => _state(
    supported: _files.supported && model.supportedHere, installed: _files.installed.contains(model.name),
    downloading: _files.downloading == model.name, failed: _files.failed == model.name, individual: true,
  );

  QwenState get state => _state(
    supported: _files.supported, installed: active != null, downloading: _files.downloading != null, failed: _files.failed != null, individual: false,
  );

  int get got => _got;
  int _got = 0;
  String? get error => _error;
  String? errorFor(QwenModel model) => _files.failed == model.name ? _error : null;
  String? _error;

  String? get _directory {
    return _probe(folder ?? files.defaultFolder()).directory;
  }

  String _path(QwenModel model) => core.recapWeightFile(_directory!, model.file);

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
  core.RecapRetry? _retry;

  @visibleForTesting
  QwenModel? get debugLoadedModel => _loadedModel;

  /// Cancels the active generation if its caller no longer wants the result.
  void cancelUnwanted() {
    if (_activeWanted?.call() == false) _cancelActive?.call();
  }

  /// Cancels any in-flight generation immediately.
  void cancelGeneration() => _cancelActive?.call();

  // Local AI chat owns a separate Ollama client. Apple's background features
  // never select a downloaded weight, including on Macs with old choices.
  @visibleForTesting
  static bool? debugInference;
  static bool get deviceRunsIt => debugInference ?? supportsInference(PlatformInfo.operatingSystem);

  @visibleForTesting
  static bool supportsInference(String os) => QwenModel.table(os).inference;

  static core.RecapProbe _probe([String? path]) => core.recapModelProbe(
    inference: deviceRunsIt, manage: QwenModel.here.manage, native: QwenModel.here.inference, files: files.filesHere, folder: path,
  );
  static bool get canManageFiles => _probe().manage;

  /// Concurrent callers all wait for the same selection and file checks.
  Future<void> look() => _scan ??= _discover();

  Future<void> _discover() async {
    final directory = _directory;
    if (directory == null) return;
    String? selected, summaries;
    final installed = <String>[];
    try {
      if (deviceRunsIt) selected = await files.selectedFile(directory);
      for (final row in core.recapWeights(directory, PlatformInfo.operatingSystem)) {
        final model = QwenModel.values.byName(row.model);
        if (core.recapComplete(await files.sizeOf(row.file), row.bytes)) {
          installed.add(row.model);
        } else {
          _partial[model] = await files.sizeOf(core.recapPart(row.file)) ?? 0;
        }
      }
      if (deviceRunsIt) summaries = await files.selectedFile(directory, summaries: true);
    } catch (_) {
      // An inaccessible file must not prevent startup or the system fallback.
    }
    final found = core.recapDiscover(installed: installed, general: selected, summaries: summaries,
        inference: deviceRunsIt, desktop: QwenModel.qwen35TwentySeven.supportedHere);
    _files = found.files;
    if (found.selected case final choice?) {
      _selected(QwenModel.named(choice.general), QwenModel.named(choice.summaries), ollama: choice.ollama);
    }
    notifyListeners();
  }

  void _fileEvent(QwenModel model, core.RecapFileEvent event) {
    _files = core.recapFiles(prior: _files, event: event, model: model.name)!;
  }

  /// Serialize changes to the model files, including Stop while verifying.
  Future<void> _manage(QwenModel model, Future<void> Function() action, String failure) async {
    await look();
    final reserved = core.recapFiles(prior: _files, event: core.RecapFileEvent.reserve, model: model.name);
    if (reserved == null) return;
    _files = reserved;
    _error = null;
    try {
      await action();
      _fileEvent(model, core.RecapFileEvent.finished);
    } catch (e) {
      _fileEvent(model, core.RecapFileEvent.failed);
      _error = e is FormatException ? e.message : failure;
    } finally {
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
    final step = core.recapFilePlan((
      name: model.name, action: action, installed: _files.installed.contains(model.name), inference: deviceRunsIt,
      supported: model.supportedHere, busy: false, selected: _current,
      ollamaHere: core.recapModelProbeOllama(action: action, inference: deviceRunsIt, supported: model.supportedHere) && await hasOllamaModel(),
    ));
    if (step == null) return;
    final plan = step.change;
    for (final op in step.ops) {
      switch (op) {
        case core.RecapFileOp.fetch:
          if (!await _fetch(model, plan.summaries)) return;
        case core.RecapFileOp.notify:
          notifyListeners();
        case core.RecapFileOp.write:
          await files.selectFile(_directory!, plan.write!, summaries: plan.summaries);
        case core.RecapFileOp.select:
          await _switchTo(plan.next);
        case core.RecapFileOp.delete:
          await files.deleteModel(_path(model));
          _fileEvent(model, core.RecapFileEvent.removed);
          _partial.remove(model);
          _got = 0;
      }
    }
  }, failure);

  Future<bool> _fetch(QwenModel model, bool summaries) async {
    _fileEvent(model, summaries ? core.RecapFileEvent.fetchSummaries : core.RecapFileEvent.fetch);
    final path = _path(model);
    _stop = false;
    _got = partialBytes(model);
    notifyListeners();
    var told = DateTime.fromMillisecondsSinceEpoch(0);
    await files.fetchInto(model.url, path, most: model.bytes, stop: () => _stop, got: (got, _) {
      _got = _partial[model] = got;
      final now = DateTime.now();
      if (core.recapProgressDue(now.difference(told).inMicroseconds)) {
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
    _fileEvent(model, core.RecapFileEvent.kept);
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
    final question = core.recapLocal(kind: kind.name, text: transcript, code: SummaryLanguage.code,
        language: Words.languages[SummaryLanguage.code] ?? '', model: summaryModel?.name);
    final said = await _ask(question.system, question.user,
        recap: question.recap, brief: question.brief, summary: true, wanted: wanted);
    return core.recapLocalResult(said);
  }

  Future<List<String>?> replies(String transcript, {bool Function()? wanted}) async {
    final question = core.recapLocal(kind: 'replies', text: transcript, code: '', language: '');
    final said = await _ask(question.system, question.user, json: true, wanted: wanted);
    return said == null ? null : core.modelReplies(said);
  }

  Future<String?> answer(String system, String user) => _ask(system, user);

  static final _settings = core.recapLocalSettings();
  static final _repliesFormat = jsonDecode(_settings.schema) as Map<String, dynamic>;

  Future<String?> _ask(String system, String user, {bool json = false, bool recap = false, bool brief = false, bool summary = false, bool Function()? wanted}) {
    // There is no local model store in a browser. Keep the native inference engine and its
    // template parsers out of the page even though device capabilities come from the core.
    if (kIsWeb || !deviceRunsIt) return Future.value(null);
    final test = debugAsk;
    if (test != null) return test(system, user, json: json);
    final waiting = ProfileSession.begin(ProfileTask.engineWait);
    final asked = _turn.then((_) async {
      waiting?.end();
      await look();
      final plan = core.recapInference((
        selected: _current, summary: summary, failed: _summaryFailure != null,
        retry: _retry, now: clock.now().millisecondsSinceEpoch, wanted: wanted?.call(),
        paced: SummaryPacer.instance.paced(), loaded: _loadedModel?.name,
        loadedPaced: _loadedPaced, processors: PlatformInfo.numberOfProcessors, recap: recap, brief: brief, json: json,
      ));
      _retry = plan.retry;
      final job = plan.job;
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
      if (plan.watch) {
        watchWanted = Timer.periodic(Duration(milliseconds: _settings.poll), (_) {
          if (wanted!() == false) cancelNow();
        });
      }
      try {
        if (useOllama) {
          // Ollama runs out of process; never evict a resident llama.cpp engine.
          generating = ProfileSession.begin(ProfileTask.generate, model: model);
          answer = await files.ollamaSummary(system, user, threads: plan.threads);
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
          _retry = (model: model.name, until: at);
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
        if (plan.idle && _engine != null) {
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
      _retry = null;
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
    _retry = null;
    _resetOllama?.call();
    _turn = Future.value();
    _files = (
      supported: state != QwenState.unsupported, busy: state == QwenState.downloading,
      installed: [if (state == QwenState.ready) model.name],
      downloading: state == QwenState.downloading ? model.name : null,
      failed: state == QwenState.failed ? model.name : null, summary: null,
    );
    _scan = _files.supported ? Future.value() : null;
    _partial.clear();
    _got = got;
    _error = null;
    _stop = false;
    // A ready fixture explicitly chooses its producer for both kinds of requests.
    final chosen = state == QwenState.ready ? model : null;
    _selected(chosen, ollama ? QwenModel.qwen35TwentySeven : chosen, ollama: ollama);
    if (summaryError != null) _summaryFailure = failureMessage(summaryError, ollama: ollama);
  }
}
