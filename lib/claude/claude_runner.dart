/// The computer's side of the Claude chat (lib/claude/claude_dm.dart): takes the tasks written in it, on any of the
/// account's devices, and works on each with Claude through the Anthropic API ([ClaudeAgent]) in the folder of the
/// person's code, several at once, each with its conversation kept here so a reply in its thread carries it on.
///
/// **What it may do** is the person's to say, in Settings › Claude ([ClaudeDeskSetup]): read and edit the code and run
/// commands there, always; and each of push, open pull requests, merge them and release, a switch each (all on by
/// default: Matt, 2026-12-09, "Everything you listed"). What is off is refused here, command by command
/// ([ClaudeDeskSetup.refusal]), and said in what Claude is told.
///
/// **Many at once.** Each task works in a git worktree of its own for each repository it changes (it is told so), so
/// two tasks in one repository never write over each other; at most [ClaudeDeskSetup.most] run at a time, and the rest
/// wait their turn in the chat.
///
/// **Pictures and files**. What the person sends
/// with their words is brought to this computer, kept in the task's folder ([ClaudeTaskLog.filesOf]) and handed to
/// Claude with them, a picture or PDF as one it sees. Claude sends files to the thread with its send_files tool, and
/// browses with Anthropic's own browser use tool, run here in a headless Chrome of the task's own
/// (lib/claude/claude_browser.dart); a task begun before keeps the two tools it had ([ClaudeTaskLog.readTools]).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:uplink_crypto/aside.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../desktop/profile.dart' show DeskProfile;
import '../l10n/words.dart';
import '../platform_info.dart';
import '../friends/file_card.dart';
import 'assistant.dart';
import 'claude_agent.dart';
import 'claude_browser.dart';
import 'claude_dm.dart';

/// What this computer is set to do for the Claude chat: kept here alone (Settings › Claude).
@immutable
class ClaudeDeskSetup {
  const ClaudeDeskSetup({
    this.assistant = Assistant.claude,
    this.runHere = true,
    this.folder = '',
    String? model,
    this.effort = 'high',
    this.budget = 20,
    this.most = 3,
    this.push = true,
    this.prs = true,
    this.merge = true,
    this.release = true,
  }) : model = model ?? (assistant == Assistant.codex ? Assistant.codexDefault : 'opus');

  /// Whether tasks are taken up here.
  final bool runHere;
  final Assistant assistant;

  /// The folder the person's repositories are in, or are cloned into: the home folder's Development, or the home
  /// folder, where none is chosen ([folderOr]).
  final String folder;

  /// Claude's short model name or the full OpenAI model ID for Codex.
  final String model;
  static List<String> get models => Assistant.claude.models;

  /// How hard it thinks: the API's effort, low to max (each of the four models takes all five).
  final String effort;
  static List<String> get efforts => Assistant.claude.efforts;

  /// The most one turn of a task may spend, in US dollars, counted from Anthropic's usage ([ClaudeAgent.costOf]).
  final double budget;
  static List<double> get budgets => Assistant.claude.options.budgets;

  /// The most tasks that run at once here.
  final int most;
  static final mosts = ClaudeAgent.limits.concurrency;

  /// What it may do besides reading, editing and running commands.
  final bool push, prs, merge, release;

  String folderOr(String home) => core.assistantFolder(
    setting: folder, home: home, development: folder.isEmpty && Directory('$home/Development').existsSync(),
  );

  ClaudeDeskSetup copyWith({
    bool? runHere,
    String? folder,
    String? model,
    String? effort,
    double? budget,
    int? most,
    bool? push,
    bool? prs,
    bool? merge,
    bool? release,
  }) => ClaudeDeskSetup(
    assistant: assistant,
    runHere: runHere ?? this.runHere,
    folder: folder ?? this.folder,
    model: model ?? this.model,
    effort: effort ?? this.effort,
    budget: budget ?? this.budget,
    most: most ?? this.most,
    push: push ?? this.push,
    prs: prs ?? this.prs,
    merge: merge ?? this.merge,
    release: release ?? this.release,
  );

  String get encoded => core.assistantSetupJson((
    who: assistant.who, run: runHere, folder: folder, model: model, effort: effort, budget: budget,
    most: most, push: push, prs: prs, merge: merge, release: release,
  ));

  Map<String, Object> toJson() => (jsonDecode(encoded) as Map).cast<String, Object>();

  static ClaudeDeskSetup fromJson(Object? j, {Assistant assistant = Assistant.claude}) => read(jsonEncode(j), assistant);

  static ClaudeDeskSetup read(String text, Assistant assistant) {
    final s = core.assistantSetupChoice(assistant.who, text);
    return ClaudeDeskSetup(
      assistant: assistant, runHere: s.run, folder: s.folder, model: s.model, effort: s.effort,
      budget: s.budget, most: s.most, push: s.push, prs: s.prs, merge: s.merge, release: s.release,
    );
  }

  /// Why [command] may not run here, where Settings › Claude turned off what it does; null where it may. Told to
  /// Claude as the tool's answer, so it says what is ready instead.
  String? refusal(String command) => core.assistantRefusal(who: assistant.who, settings: encoded, command: command);
}

/// Where each task's conversation is kept on this computer, so a reply carries it on.
abstract class ClaudeTaskLog {
  Future<List<Map<String, Object?>>?> read(String task);
  Future<void> write(String task, List<Map<String, Object?>> messages);

  /// What Claude was told for [task], kept from its first turn: the same every turn, so its earlier thinking holds.
  Future<String?> readSystem(String task);
  Future<void> writeSystem(String task, String system);

  /// The tools [task] was given at its first turn, kept as its system is; null for a task from before they were.
  Future<List<Map<String, Object?>>?> readTools(String task);
  Future<void> writeTools(String task, List<Map<String, Object?>> tools);

  /// Where [task]'s files are kept: what the person sent with their words, the browser's screenshots.
  Directory filesOf(String task);
}

/// A file a task, in the app's own folder.
class ClaudeTaskFiles implements ClaudeTaskLog {
  ClaudeTaskFiles([Directory? dir, Assistant assistant = Assistant.claude, DeskProfile? profile])
    : dir = dir ?? (profile ?? DeskProfile.current).taskLogsDir(assistant.name);
  final Directory dir;

  File _file(String task) => File('${dir.path}/${core.assistantLogPaths(task).messages}');
  File _toolsFile(String task) => File('${dir.path}/${core.assistantLogPaths(task).tools}');
  File _systemFile(String task) => File('${dir.path}/${core.assistantLogPaths(task).system}');

  @override
  Directory filesOf(String task) => Directory('${dir.path}/${core.assistantLogPaths(task).files}');

  Future<List<Map<String, Object?>>?> _rows(File file) async {
    try {
      final rows = await core.assistantLogRows(await file.readAsString());
      return rows == null ? null : (jsonDecode(rows) as List).cast<Map<String, Object?>>();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<Map<String, Object?>>?> readTools(String task) => _rows(_toolsFile(task));

  @override
  Future<void> writeTools(String task, List<Map<String, Object?>> tools) async {
    await dir.create(recursive: true);
    await _toolsFile(task).writeAsString(jsonEncode(tools));
  }

  @override
  Future<List<Map<String, Object?>>?> read(String task) => _rows(_file(task));

  @override
  Future<String?> readSystem(String task) async {
    try {
      return await _systemFile(task).readAsString();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeSystem(String task, String system) async {
    await dir.create(recursive: true);
    await _systemFile(task).writeAsString(system);
  }

  /// Each task's writes, one after another: two at once (a round's, unawaited, and the run's last) wrote one temporary
  /// file, and the second's rename then failed, which ended the run before its answer was said: the task was left
  /// running on every device, its answer only in this file (0.13.57's release, 2026-12-10). Here the one under way of
  /// each task's, as its end, and the one that waits for it, for all who ask meanwhile.
  final Map<String, Future<void>> _writing = {};
  final Map<String, _NextWrite> _next = {};
  int _writes = 0;

  /// How many times a whole conversation was gone through on the isolate that asked, to make its JSON or its bytes (each
  /// isolate counts its own); and how many were written to their file: a test's.
  @visibleForTesting
  static int debugWholeHere = 0, debugFiles = 0;

  /// Writes [messages] as they stand now; or, where a write of [task]'s is under way, once that is over and as they stand
  /// then: one write for all who ask meanwhile, of what the last of them gave, which is what the file is to hold. Over
  /// once it is on the disk, and failed for each of them where it fails.
  @override
  Future<void> write(String task, List<Map<String, Object?>> messages) => _queue(task, messages);

  Future<Uint8List> readBytes(String task) async {
    try {
      return await _file(task).readAsBytes();
    } catch (_) {
      return Uint8List(0);
    }
  }

  Future<void> writeBytes(String task, Uint8List bytes) => _queue(task, bytes);

  Future<void> _queue(String task, Object messages) {
    final next = _next[task];
    final under = _writing[task];
    switch (core.assistantLogWait(under != null, next != null)) {
      case core.AssistantWait.replace:
        final queued = next!;
        queued.messages = messages;
        return queued.done.future;
      case core.AssistantWait.write:
        return _begin(task, messages);
      case core.AssistantWait.queue:
        break;
    }
    final waits = _next[task] = _NextWrite(messages);
    unawaited(
      under!.then((_) {
        _next.remove(task);
        waits.done.complete(_begin(task, waits.messages));
      }),
    );
    return waits.done.future;
  }

  Future<void> _begin(String task, Object messages) {
    final going = _write(task, messages);
    final end = _writing[task] = going.then((_) {}, onError: (Object _) {});
    unawaited(
      end.then((_) {
        if (identical(_writing[task], end)) _writing.remove(task);
      }),
    );
    return going;
  }

  Future<void> _write(String task, Object messages) async {
    final path = _file(task).path, tmp = core.assistantSaving(path: path, process: pid, sequence: ++_writes);
    try {
      if (messages is Uint8List) {
        await dir.create(recursive: true);
        await File(tmp).writeAsBytes(messages);
        await File(tmp).rename(path);
        return;
      }
      await _aside(messages as List<Map<String, Object?>>, path, tmp);
    } on FileSystemException {
      rethrow;
    } catch (_) {
      // Another isolate could not be had: here, as it always was.
      _put(messages as List<Map<String, Object?>>, path, tmp);
    }
    assert(() {
      debugFiles++;
      return true;
    }());
  }

  /// [_put] on another isolate, so the screen keeps moving: a long conversation, its pictures in it, is tens of
  /// milliseconds of JSON and as much again of bytes, twice a step. What is written is [messages] as they stood when
  /// this was called, whatever is changed in them after. A function of its own, so what the other isolate is handed is
  /// these three and nothing of this object.
  static Future<void> _aside(List<Map<String, Object?>> messages, String path, String tmp) => runAside(() => _put(messages, path, tmp));

  static void _put(List<Map<String, Object?>> messages, String path, String tmp) {
    assert(() {
      debugWholeHere += 2;
      return true;
    }());
    final f = File(tmp);
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(jsonEncode(messages));
    f.renameSync(path);
  }
}

/// A write of a task's conversation that waits for the one under way: what is to be written, the newest asked for, and
/// its end, for everyone who asked ([ClaudeTaskFiles.write]).
class _NextWrite {
  _NextWrite(this.messages);
  Object messages;
  final done = Completer<void>();
}

/// Kept in memory: a test's.
class ClaudeTaskMemory implements ClaudeTaskLog {
  ClaudeTaskMemory({Directory? files}) : files = files ?? Directory.systemTemp.createTempSync('claude-task-files-');
  final Map<String, List<Map<String, Object?>>> kept = {};
  final Map<String, String> systems = {};
  final Map<String, List<Map<String, Object?>>> tools = {};

  /// Where its tasks' files are kept: a folder of the system's for things kept a while.
  final Directory files;
  @override
  Directory filesOf(String task) => Directory('${files.path}/${core.assistantLogName(task)}');
  @override
  Future<List<Map<String, Object?>>?> readTools(String task) async => tools[task];
  @override
  Future<void> writeTools(String task, List<Map<String, Object?>> tools) async => this.tools[task] = tools;
  @override
  Future<String?> readSystem(String task) async => systems[task];
  @override
  Future<void> writeSystem(String task, String system) async => systems[task] = system;
  @override
  Future<List<Map<String, Object?>>?> read(String task) async =>
      kept[task] == null ? null : jsonDecode(jsonEncode(kept[task])).cast<Map<String, Object?>>() as List<Map<String, Object?>>;
  @override
  Future<void> write(String task, List<Map<String, Object?>> messages) async =>
      kept[task] = (jsonDecode(jsonEncode(messages)) as List).cast<Map<String, Object?>>();
}

/// The shell and browser belong to one task. Interruptions must not queue behind the work they interrupt.
class TaskDriver {
  TaskDriver(this.shell, this.browser, {required this.folder});
  final String folder;
  final ClaudeShell shell;
  final ClaudeBrowsing? browser;
  HttpClient? client;
  int? request;
  int lost = 0;
  bool runningCommand = false, interrupted = false;
  Future<void>? closing;
  Future<void> ready = Future.value();
  bool get stopped => closing != null;
  void cancel() {
    request = null;
    client?.close(force: true);
    client = null;
  }

  Future<void> interrupt() async {
    if (!stopped && runningCommand) {
      interrupted = true;
      await shell.interrupt();
    }
  }

  Future<void> use(core.Core engine, core.TaskJob job, Future<String> Function(List<String>, String)? share) async {
    Future<void> used(Object content, {bool error = false, int? code}) =>
        engine.assistantUsed(id: job.id, content: code == null ? jsonEncode(content) : '$content', error: error, code: code);
    try {
      switch (job.step) {
        case core.TaskStep.command:
          runningCommand = true;
          interrupted = false;
          late final ({int code, String out}) r;
          try {
            r = await shell.run(job.words);
          } finally {
            runningCommand = false;
          }
          await used(r.out, code: r.code, error: interrupted);
        case core.TaskStep.restart:
          await shell.restart();
          await used('The shell was restarted.');
        case core.TaskStep.browse:
          final browser = this.browser;
          if (browser == null) {
            await used('Error: There is no browser on this computer (Chrome, Chromium, Edge or Brave).', error: true);
            return;
          }
          final r = await browser.call(job.words, jsonDecode(job.args.single) as Map<String, Object?>);
          if (r.error) {
            await used(core.assistantBrowserError(job.words, jsonEncode(r.content)), error: true);
          } else {
            await used(r.content);
          }
        case core.TaskStep.edit:
          final edit = await ClaudeAgent.edit(folder, job.words);
          await engine.assistantUsed(id: job.id, content: edit.content, error: edit.failed, code: null);
        case core.TaskStep.sendFiles:
          final paths = job.args;
          final missing = [
            for (final path in paths)
              if (!await File(path).exists()) path,
          ];
          final error = core.assistantSendError(missing, share != null);
          if (error != null) {
            await used(error, error: true);
          } else {
            await used(await share!(paths, job.words));
          }
        default:
          return;
      }
    } catch (e) {
      if (!stopped) await used('Error: ${e.runtimeType}', error: true);
    }
  }

  static String words(ClaudeDeskSetup s, core.TaskJob job, [core.TaskEnd? override]) {
    final a = s.assistant, company = a.company;
    final last = job.words.isEmpty ? '' : '${job.words}\n\n';
    return switch (override ?? job.end!) {
      core.TaskEnd.said => job.words.trim().isEmpty ? 'Done.'.t : job.words.trim(),
      core.TaskEnd.stopped => 'Stopped.'.t,
      core.TaskEnd.noKey =>
        a.isCodex
            ? 'Add an OpenAI API key in Settings › Codex on this computer, then reply here to try again.'.t
            : 'There\'s no Anthropic API key on this computer. Add one in Settings › Claude, then reply here to try again.'.t,
      core.TaskEnd.wrongKey => 'Check the ${a.keyLabel} in Settings › ${a.label}.',
      core.TaskEnd.keyRefused =>
        '$company refused the API key on this computer. Give it a new one in Settings › ${a.label}, then reply here to try again.',
      core.TaskEnd.noCredit => 'The $company account is out of credit. Top it up at ${a.console}, then reply here to try again.',
      core.TaskEnd.unreached => 'I couldn\'t reach $company from this computer, after trying for a few minutes. Reply to try again.',
      core.TaskEnd.unreadable => 'I couldn\'t read $company\'s answer. Reply to try again.',
      core.TaskEnd.declined => '$company declined to carry on with this task.',
      core.TaskEnd.atBudget =>
        '${last}I stopped at the \$${s.budget.toStringAsFixed(0)} limit for one reply (Settings › ${a.label}). Carry on?',
      core.TaskEnd.atSteps => '${last}I stopped after 250 steps. Carry on?',
      core.TaskEnd.refused =>
        a.isCodex
            ? 'OpenAI returned ${job.status}. Check the model and account, then reply to try again.'
            : 'Anthropic answered ${job.status}: ${job.words}. Reply to try again.',
    };
  }

  Future<void> close() => closing ??= _close();
  Future<void> _close() async {
    cancel();
    await ClaudeRunner._quietly(shell.close());
    await ClaudeRunner._quietly(browser?.close());
  }
}

/// Takes the chat's tasks on this computer.
class ClaudeRunner extends ChangeNotifier {
  ClaudeRunner(
    this.dm, {
    required this.device,
    required this.setup,
    required this.key,
    DeskProfile? profile,
    ClaudeApiSend? send,
    ClaudeTaskLog? log,
    ClaudeShell Function(String dir)? shellFor,
    Future<String> Function(String dir)? notes,
    String? home,
    this.fetchFile,
    this.putFiles,
    ClaudeBrowsing Function(Directory saveDir)? browserFor,
    Duration? claimWait,
    Duration? beat,
    Duration? doingEvery,
    bool repeatReady = true,
    this.reachWait,
  }) : readyEvery = repeatReady ? ClaudeDm.readyEvery : null,
       claimWait = claimWait ?? Duration(milliseconds: ClaudeAgent.limits.claim),
       beat = beat ?? Duration(milliseconds: ClaudeAgent.limits.beat),
       doingEvery = doingEvery ?? Duration(milliseconds: ClaudeAgent.limits.doing),
       _send = send,
       _log = log ?? ClaudeTaskFiles(null, setup().assistant, profile),
       _shellFor = shellFor ?? ClaudeShell.new,
       _notes = notes,
       _browserFor = browserFor,
       _home = home ?? PlatformInfo.environment['HOME'] ?? '/';

  final ClaudeDm dm;

  /// A test can shorten the wait before the next attempt.
  final Duration Function(int n)? reachWait;

  /// This device's name among the account's (HubCarrier.device), said as the task's runner.
  final String device;

  /// What Settings › Claude says, read each time a task starts.
  final ClaudeDeskSetup Function() setup;

  /// The Anthropic API key kept on this computer; null where there is none.
  final Future<String?> Function() key;

  final ClaudeApiSend? _send;
  final ClaudeTaskLog _log;
  final ClaudeShell Function(String dir) _shellFor;
  final Future<String> Function(String dir)? _notes;
  final String _home;

  /// Brings the file numbered [i] on a message's card of files (ClaudeMessage.files) to this computer: its path. Null
  /// where files can't be had here.
  final Future<String> Function(Map<String, Object?> card, int i)? fetchFile;

  /// Puts the files at the paths up as the chat's are: their card (ClaudeMessage.files). Null where files can't be
  /// sent from here.
  final Future<Map<String, Object?>> Function(List<String> paths)? putFiles;

  /// The browser a task's browser calls are run in, its screenshots kept in the folder given; a headless Chrome
  /// ([ClaudeBrowser]) where null.
  final ClaudeBrowsing Function(Directory saveDir)? _browserFor;

  /// Whether a task begun now is given the browser: a test's stand-in, or a Chrome on this computer.
  bool get _canBrowse => _browserFor != null || ClaudeBrowser.find() != null;

  /// How long a computer waits before it takes a task, at most (a random part of it), so two of them don't both.
  final Duration claimWait;

  /// How often a task at work here says so again, with what it is doing, so the account's other devices see it is
  /// (ClaudeDm.quietFor): well within [ClaudeDm.quietAfter].
  final Duration beat;

  /// The least time between two words of what a task is doing now, to the devices that are there.
  final Duration doingEvery;

  /// How often it says it is ready for tasks ([sayReady]); null for only at its start and stop (a test's screens,
  /// which may leave no timer behind).
  final Duration? readyEvery;

  final _running = <String, TaskDriver>{};
  final _opening = <String, int>{};
  int _revision = 0;
  bool _disposed = false, _on = false;
  Set<String> get running => _running.keys.toSet();

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  void start() {
    if (_on) return;
    _on = true;
    dm.onJob = _job;
    dm.restart = _restart;
    unawaited(sayReady());
  }

  void _restart() {
    _opening.clear();
    for (final work in _running.values) {
      unawaited(work.close());
    }
    _running.clear();
    if (_on) unawaited(sayReady());
  }

  Future<String> _key() async {
    try {
      return (await key())?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> sayReady() async {
    final revision = ++_revision;
    final hasKey = (await _key()).isNotEmpty;
    if (!_on || dm.closed || revision != _revision) return;
    final s = setup();
    await dm.running.assistantDesk(
      who: dm.who,
      device: device,
      settings: s.encoded,
      hasKey: hasKey,
      times: (claim: claimWait.inMilliseconds, doing: doingEvery.inMilliseconds, beat: beat.inMilliseconds, ready: readyEvery?.inMilliseconds),
    );
  }

  Future<void> stop() async {
    if (!_on) return;
    _on = false;
    _opening.clear();
    if (!dm.closed) await dm.running.assistantLeave(dm.who);
    await Future.wait([for (final work in _running.values) work.close()]);
  }

  @override
  void dispose() {
    unawaited(stop());
    _disposed = true;
    super.dispose();
  }

  void stopTask(String task) => unawaited(dm.stop(task));

  static final fileWait = Duration(milliseconds: ClaudeAgent.limits.transfer);
  static final endWait = Duration(milliseconds: ClaudeAgent.limits.finish);
  static Future<void> _quietly(Future<void>? action) async {
    try {
      await action?.timeout(endWait);
    } catch (_) {}
  }

  static List<Map<String, Object?>> _rows(Uint8List bytes) => (jsonDecode(utf8.decode(bytes)) as List).cast<Map<String, Object?>>();

  Future<void> _save(String task, Uint8List bytes) async {
    if (bytes.isEmpty) return;
    if (_log case final ClaudeTaskFiles files) {
      await files.writeBytes(task, bytes);
    } else {
      await _log.write(task, _rows(bytes));
    }
  }

  Future<void> _job(core.TaskJob job) async {
    final task = job.id.task;
    final work = _running[task];
    final action = core.assistantJobAction((
      step: job.step, end: job.end, enabled: _on, live: work != null && !work.stopped, closed: dm.closed,
    ));
    try {
      if (action == core.DeskJobAction.ignore) return;
      if (action == core.DeskJobAction.interrupted) {
        await dm.running.assistantUsed(id: job.id, content: jsonEncode('Stopped by the person.'), error: true);
        return;
      }
      switch (job.step) {
        case core.TaskStep.begin:
          _opening[task] = job.id.number;
          await _begin(job);
        case core.TaskStep.over:
          if (action == core.DeskJobAction.checkKey) {
            _opening[task] = job.id.number;
            final hasKey = (await _key()).isNotEmpty;
            if (_opening[task] != job.id.number) return;
            if (hasKey) {
              await _begin(job);
              return;
            }
          }
          await _over(job, TaskDriver.words(setup(), job));
        case core.TaskStep.close:
          _opening.remove(task);
          await work?.close();
        case core.TaskStep.letGo:
          work?.cancel();
        case core.TaskStep.interrupt:
          await work?.interrupt();
        case core.TaskStep.save:
          await _quietly(_save(task, job.body));
        case core.TaskStep.keep:
          if (work != null) {
            work.ready = Future.wait([_log.writeSystem(task, job.words), _log.writeTools(task, _rows(job.body))]).then((_) {});
            work.ready.ignore();
          }
        case core.TaskStep.bring:
          final dir = _log.filesOf(task);
          final files = [for (final id in job.args) await _bring(dm.message(id)?.files, dir)];
          if (work != null && !work.stopped) await dm.running.assistantBrought(job.id, files);
        case core.TaskStep.ask:
          work!.request = job.id.number;
          await work.ready;
          if (work.request == job.id.number) await _answer(job, work);
        default:
          await work!.use(dm.running, job, (paths, caption) async {
            final card = await putFiles!(paths).timeout(fileWait);
            if (work.stopped || dm.closed) throw StateError('Stopped');
            await dm.write(caption, root: task, by: ClaudeBy.claude, progress: true, files: card);
            return core.assistantSentFiles(paths);
          });
      }
    } catch (e) {
      if (dm.closed || work != null && work.stopped) return;
      if (job.step == core.TaskStep.begin && _opening[task] != job.id.number) return;
      final message = 'Something went wrong on this computer: {error}. Reply to try again.'.tf({
        'error': e is FileSystemException ? e.message : e.runtimeType.toString(),
      });
      await _over(job, message);
    } finally {
      if (_opening[task] == job.id.number) _opening.remove(task);
    }
  }

  Future<void> _begin(core.TaskJob job) async {
    final task = job.id.task, s = setup(), dir = s.folderOr(_home);
    final bytes = _log is ClaudeTaskFiles ? await _log.readBytes(task) : utf8.encode(jsonEncode(await _log.read(task) ?? []));
    final tools = await _log.readTools(task);
    final system = await _log.readSystem(task);
    var notes = '';
    if (system == null) {
      try {
        if (_notes != null) {
          notes = await _notes(dir);
        } else {
          notes = await core.assistantNotes(who: s.assistant.who, folder: dir, home: _home, most: ClaudeAgent.limits.notes);
        }
      } catch (_) {}
    }
    if (!core.assistantBeginCurrent(
      enabled: _on, closed: dm.closed, current: _opening[task], number: job.id.number, status: dm.stateOf(task).kind,
    )) {
      return;
    }
    final available = _canBrowse;
    final encoded = tools == null ? null : jsonEncode(tools);
    final browser = core.assistantBrowses(tools: encoded, bytes: bytes.length, available: available);
    _running[task] = TaskDriver(_shellFor(dir), browser ? (_browserFor ?? ClaudeBrowser.new)(_log.filesOf(task)) : null, folder: dir);
    notifyListeners();
    await dm.running.assistantHistory(job.id, (
      turns: bytes,
      tools: encoded,
      system: system,
      folder: dir,
      notes: notes,
      browser: available,
      canSend: putFiles != null,
    ));
  }

  Future<void> _answer(core.TaskJob job, TaskDriver work) async {
    final k = await _key();
    bool active() => !dm.closed && work.request == job.id.number && !work.stopped;
    if (!active()) return;
    if (core.assistantKeyProblem(job.id.who, k) case final reason?) {
      await _over(job, TaskDriver.words(setup(), job, reason), refusal: reason);
      return;
    }
    final args = job.args;
    final headers = {args[0]: '${args[1]}$k', for (int i = 2; i < args.length; i += 2) args[i]: args[i + 1]};
    final url = Uri.parse(job.words);
    Future<void> answer(int? status, Uint8List bytes, {bool done = false, bool lost = false}) async {
      if (!active()) return;
      final retry = lost ? reachWait?.call(work.lost++).inMilliseconds : null;
      if (!lost) work.lost = 0;
      await dm.running.assistantAnswer(id: job.id, status: status, bytes: bytes, done: done, lost: lost, retry: retry);
    }

    if (_send != null) {
      try {
        final r = await _send('POST', url, headers, utf8.decode(job.body));
        await answer(r.status, utf8.encode(r.body), done: true);
      } catch (_) {
        await answer(null, Uint8List(0), done: true, lost: true);
      }
      return;
    }
    final client = work.client = HttpClient()..connectionTimeout = ClaudeAgent.connectWait;
    final sleep = ClaudeAgent.sleepWatch(() => client.close(force: true));
    try {
      final req = await client.postUrl(url);
      if (!active()) return;
      req.followRedirects = false;
      headers.forEach(req.headers.set);
      req.contentLength = job.body.length;
      req.add(job.body);
      final response = await req.close().timeout(ClaudeAgent.receiveWait);
      int? status = response.statusCode;
      await for (final piece in response.timeout(ClaudeAgent.receiveWait)) {
        if (!active()) return;
        await answer(status, Uint8List.fromList(piece));
        status = null;
      }
      await answer(status, Uint8List(0), done: true);
    } catch (_) {
      await answer(null, Uint8List(0), done: true, lost: true);
    } finally {
      sleep.cancel();
      client.close(force: true);
      if (identical(work.client, client)) work.client = null;
    }
  }

  Future<void> _over(core.TaskJob job, String words, {core.TaskEnd? refusal}) async {
    final task = job.id.task;
    final work = _running.remove(task);
    await work?.close();
    if (job.step == core.TaskStep.over) await _quietly(_save(task, job.body));
    notifyListeners();
    if (!dm.closed) await dm.running.assistantOver(id: job.id, words: words, refusal: refusal);
  }

  Future<List<core.TaskFile>> _bring(Map<String, Object?>? files, Directory dir) async {
    final brought = <core.TaskFile>[], card = FileCard.fromJson(files);
    if (card == null) return brought;
    for (final (i, file) in card.files.indexed) {
      String? path;
      String? shown;
      try {
        final fetch = fetchFile;
        if (fetch != null) path = await _keep(await fetch(files!, i).timeout(fileWait), dir, file.name);
        if (path != null) {
          shown = switch (core.assistantMedium(path)) {
            core.AssistantMedium.picture => await ClaudeAgent.pictureContent(path),
            core.AssistantMedium.pdf => await core.assistantPdf(path),
            core.AssistantMedium.plain => null,
          };
        }
      } catch (_) {}
      brought.add((path: path, shown: shown));
    }
    return brought;
  }

  static Future<String> _keep(String from, Directory dir, String name) async {
    await dir.create(recursive: true);
    for (var n = 0; ; n++) {
      final to = File('${dir.path}/${core.assistantFileName(name, n)}');
      if (!await to.exists()) return (await File(from).copy(to.path)).path;
    }
  }

  static bool asks(String words) => core.assistantAsks(words);

  /// The person's standing notes for their work: the global ~/.claude/CLAUDE.md, and the memory index Claude Code keeps
  /// for each project in [dir] (`~/.claude/projects/<its path, / as ->/memory/MEMORY.md`), its folder named so the notes
  /// it points to can be read. '' where there are none.
  static Future<String> notesFor(String dir, String home, {int? most}) =>
      core.assistantNotes(who: core.Assistant.claude, folder: dir, home: home, most: most ?? ClaudeAgent.limits.notes);

  /// What Claude is told besides the person's words.
  @visibleForTesting
  static String systemFor(ClaudeDeskSetup s, String dir, String task, {List<Map<String, Object?>>? tools, String request = ''}) {
    return core.assistantSystem(
      who: s.assistant.who,
      settings: s.encoded,
      folder: dir,
      task: task,
      tools: jsonEncode(tools ?? ClaudeAgent.tools),
      request: request,
    );
  }
}
