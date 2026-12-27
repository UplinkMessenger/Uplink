/// A task's connection, shell, pictures and files on this computer.
/// The assistant in the core decides its next step, for private tasks and for a circle's fixes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:uplink_crypto/aside.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../platform_info.dart';
import '../app_core.dart';
import 'claude_browser.dart' show ClaudeBrowsing;
import 'claude_runner.dart' show ClaudeDeskSetup, TaskDriver;

/// Anthropic asked: the status and the body. The same shape as the circles' Claude ([ClaudeHost.send]).
typedef ClaudeApiSend = Future<({int status, String body})> Function(String method, Uri url, Map<String, String> headers, String? body);

/// What one turn of work came to.
class ClaudeOutcome {
  ClaudeOutcome({required this.text, required this.cost, this.error = false, this.overBudget = false, this.refused = false});

  /// What Claude said at the end, for the thread; or why it couldn't go on, in the person's words.
  final String text;

  /// What this turn cost, in US dollars, from Anthropic's count of the tokens.
  final double cost;

  /// It failed: the key refused, Anthropic not reached, out of credit.
  final bool error;

  /// It stopped at Settings › Claude's limit for one reply.
  final bool overBudget;

  /// Anthropic declined it.
  final bool refused;
}

/// What the person wrote in a task's thread since it was last asked: their words, and what they sent with them as
/// blocks for Claude (pictures, PDFs, and where each file was saved).
typedef ClaudeHeard = ({List<String> words, List<Map<String, Object?>> blocks});

/// Asks Anthropic and runs Claude's tools, until Claude has nothing more to do.
class ClaudeAgent {
  ClaudeAgent({
    required this.send,
    required this.key,
    required this.setup,
    required this.root,
    required this.shell,
    this.browser,
    this.share,
    this.maxRounds = 250,
  });

  final ClaudeApiSend send;
  final String key;
  final ClaudeDeskSetup setup;

  /// The folder of the person's code: where the shell starts, and the only place the editor reaches.
  final String root;

  /// The task's shell.
  final ClaudeShell shell;

  /// Where the browser toolset's members are run: the task's headless Chrome; null where there is none.
  final ClaudeBrowsing? browser;

  /// Puts the files at the paths in the task's thread, the words with them; what to tell Claude it did (send_files).
  final Future<String> Function(List<String> paths, String caption)? share;

  /// The most rounds of asking in one turn, whatever the budget.
  final int maxRounds;

  /// The model and charge reported for a reply.
  static String modelOf(String word) => core.assistantModel(core.Assistant.claude, word);
  static double costOf(String model, Object? usage) => core.assistantCost(who: core.Assistant.claude, model: model, usage: jsonEncode(usage));

  static List<Map<String, Object?>> _tools(bool old, bool browser) =>
      (jsonDecode(core.assistantTools(old, browser)) as List).cast<Map<String, Object?>>();
  static final legacyTools = _tools(true, false);
  static final tools = _tools(false, true);
  static final toolsWithoutBrowser = _tools(false, false);
  static final bashTool = legacyTools.first;
  static final editorTool = legacyTools.last;
  static final browserTool = tools.firstWhere((it) => it['type'] == 'browser_toolset_20260801');
  static final sendFilesTool = tools.last;
  static const notExecuted = 'Not executed: an earlier action in this turn failed.';
  static const carryOn = 'Carry on where you left off.';
  static const pictureLeftOut = '(A picture shown here earlier was left out to keep the conversation small.)';

  /// A circle's fix runs by itself. It has its own folder, shell, instructions and tools.
  Future<ClaudeOutcome> work(
    List<Map<String, Object?>> messages, {
    required String system,
    required bool Function() stopped,
    void Function(String doing)? doing,
    void Function()? saved,
    void Function(String text)? said,
    Future<ClaudeHeard> Function()? heard,
    Future<void> Function()? poked,
    List<Map<String, Object?>>? tools,
    String model = '',
    String effort = '',
  }) async {
    final who = setup.assistant.who;
    if (core.assistantWrongKey(who, key)) {
      return ClaudeOutcome(text: 'Check the ${setup.assistant.keyLabel} in Settings › ${setup.assistant.label}.', cost: 0, error: true);
    }
    if (stopped()) return ClaudeOutcome(text: '', cost: 0);
    final seat = AppCore(), done = Completer<ClaudeOutcome>();
    final driver = TaskDriver(shell, browser, folder: root);
    final engine = seat.running;

    Future<void> ask(core.TaskJob job) async {
      final args = job.args;
      final headers = {args.first: args[1] + key, for (var i = 2; i < args.length; i += 2) args[i]: args[i + 1]};
      final url = Uri.parse(job.words);
      var letGo = false;
      ({int status, String body})? response;
      try {
        final call = job.body.length < longFrom
            ? send('POST', url, headers, _body(job.body))
            : _bodyAside(job.body).then((text) => letGo ? throw StateError('Cancelled') : send('POST', url, headers, text));
        final poke = poked?.call();
        response = poke == null ? await call : await Future.any<({int status, String body})?>([call, poke.then((_) => null)]);
      } catch (_) {
        await engine.assistantAnswer(id: job.id, status: null, bytes: Uint8List(0), done: true, lost: true);
        return;
      }
      if (response == null || stopped()) {
        letGo = true;
        await engine.assistantPoke(job.id, stopped());
        return;
      }
      await engine.assistantAnswer(id: job.id, status: response.status, bytes: utf8.encode(response.body), done: true, lost: false);
    }

    Future<void> step(core.TaskJob job) async {
      if (done.isCompleted) return;
      try {
        switch (job.step) {
          case core.TaskStep.interrupt:
            await driver.interrupt();
          case core.TaskStep.letGo:
            driver.cancel();
          case core.TaskStep.doing:
            doing?.call(job.words);
          case core.TaskStep.said:
            said?.call(job.words);
          case core.TaskStep.save:
            driver.ready = driver.ready.then((_) async {
              final next = job.body.length < longFrom ? _rows(job.body) : await _rowsAside(job.body);
              messages
                ..clear()
                ..addAll(next);
              saved?.call();
            });
            await driver.ready;
          case core.TaskStep.over:
            await driver.ready;
            final end = job.end;
            final budget = end == core.TaskEnd.atBudget || end == core.TaskEnd.atSteps;
            final declined = end == core.TaskEnd.declined;
            final text = switch (end) {
              core.TaskEnd.stopped => '',
              core.TaskEnd.said => job.words,
              _ => TaskDriver.words(setup, job),
            };
            done.complete(
              ClaudeOutcome(
                text: text,
                cost: job.cost,
                overBudget: budget,
                refused: declined,
                error: !budget && !declined && end != core.TaskEnd.said && end != core.TaskEnd.stopped,
              ),
            );
          case core.TaskStep.hear:
            final more = await heard?.call();
            await engine.assistantTold(id: job.id, words: more?.words ?? [], pictures: jsonEncode(more?.blocks ?? []));
          default:
            await driver.ready;
            if (stopped()) {
              await engine.assistantPoke(job.id, true);
              if (job.step != core.TaskStep.ask) {
                await engine.assistantUsed(id: job.id, content: jsonEncode('Stopped by the person.'), error: true);
              }
            } else if (job.step == core.TaskStep.ask) {
              await ask(job);
            } else {
              var active = true;
              if (job.step == core.TaskStep.command) {
                unawaited(
                  poked?.call().then((_) async {
                    if (active && !done.isCompleted) await engine.assistantPoke(job.id, stopped());
                  }),
                );
              }
              await driver.use(engine, job, share);
              active = false;
            }
        }
      } catch (error, trace) {
        if (!done.isCompleted) done.completeError(error, trace);
      }
    }

    seat.separateTask = step;
    try {
      final turns = isLong(messages) ? await _turnsAside(messages) : utf8.encode(jsonEncode(messages));
      final began = await engine.assistantWork(who, (
        settings: jsonEncode(setup.toJson()),
        turns: turns,
        model: model,
        effort: effort,
        system: system,
        tools: jsonEncode(tools ?? ClaudeAgent.tools),
        folder: root,
        canSend: share != null,
        rounds: maxRounds,
        tries: 8,
      ));
      if (!began) throw StateError('Assistant unavailable');
      return await done.future;
    } finally {
      seat.separateTask = null;
      await seat.end();
    }
  }

  static List<Map<String, Object?>> _rows(Uint8List bytes) => (jsonDecode(utf8.decode(bytes)) as List).cast<Map<String, Object?>>();
  static Future<List<Map<String, Object?>>> _rowsAside(Uint8List bytes) => runAside(() => _rows(bytes));
  static Future<Uint8List> _turnsAside(List<Map<String, Object?>> messages) => runAside(() => utf8.encode(jsonEncode(messages)));

  @visibleForTesting
  static bool dropEmptyText(List<Map<String, Object?>> messages) => _trim(messages, false);
  @visibleForTesting
  static bool trimPictures(List<Map<String, Object?>> messages) => _trim(messages, true);
  static bool _trim(List<Map<String, Object?>> messages, bool pictures) {
    final trimmed = core.assistantTrim(jsonEncode(messages), pictures);
    if (trimmed == null) return false;
    messages
      ..clear()
      ..addAll((jsonDecode(trimmed) as List).cast<Map<String, Object?>>());
    return true;
  }

  /// The kinds of picture Claude reads, by their file's ending: as they are, or turned into a JPEG first (HEIC).
  static const pictureEndings = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'heif', 'bmp', 'tif', 'tiff'};

  /// The picture at [path] as an image block for Claude: no larger than Claude reads, and light enough to send. Null
  /// where it isn't a picture this can read.
  static Future<Map<String, Object?>?> pictureBlock(String path) async {
    var file = path;
    String? made;
    final lower = path.toLowerCase();
    try {
      if ((lower.endsWith('.heic') || lower.endsWith('.heif') || lower.endsWith('.tif') || lower.endsWith('.tiff')) && PlatformInfo.isMacOS) {
        // The Mac's own converter: the core reads no HEIC.
        made = '${Directory.systemTemp.path}/uplink-claude-${DateTime.now().microsecondsSinceEpoch}.jpg';
        final r = await Process.run('sips', ['-s', 'format', 'jpeg', path, '--out', made]);
        if (r.exitCode != 0) return null;
        file = made;
      }
      final ready = await core.assistantPicture(file);
      if (ready == null) return null;
      return {
        'type': 'image',
        'source': {'type': 'base64', 'media_type': ready.mime, 'data': base64Encode(ready.picture)},
      };
    } catch (_) {
      return null;
    } finally {
      if (made != null) {
        try {
          File(made).deleteSync();
        } catch (_) {}
      }
    }
  }

  static Future<Map<String, Object?>?> pdfBlock(String path) async {
    final block = await core.assistantPdf(path);
    return block == null ? null : jsonDecode(block) as Map<String, Object?>;
  }

  /// The core confines each edit to the code folder. The device prepares pictures for the model.
  static Future<core.TaskEdit> edit(String root, String input) async {
    final edit = await core.assistantEdit(root, input);
    final path = edit.picture;
    if (path == null) return edit;
    final block = await pictureBlock(path);
    final content = block == null
        ? 'The picture at $path could not be read.'
        : [
            block,
            {'type': 'text', 'text': 'The picture at $path.'},
          ];
    return (content: jsonEncode(content), picture: null, failed: block == null);
  }

  static String doingOf(String tool, Map<String, Object?> input, [String root = '', bool browser = false]) =>
      core.assistantDoing(tool: tool, input: jsonEncode(input), browser: browser);

  /// Anthropic asked over HTTP, waiting as long as a long answer takes. Where this computer slept meanwhile (a laptop's
  /// lid closed), the connection is let go of as it wakes, so the question is asked again ([work]) rather than waited on
  /// for the ten minutes a connection that died in its sleep would hold.
  static Future<({int status, String body})> http(String method, Uri url, Map<String, String> headers, String? body) async {
    final client = HttpClient()..connectionTimeout = connectWait;
    final woke = Completer<({int status, String body})>();
    final sleep = sleepWatch(() {
      client.close(force: true);
      if (!woke.isCompleted) woke.completeError(const SocketException('this computer slept; the connection was let go of'));
    });
    try {
      return await Future.any([_ask(client, method, url, headers, body), woke.future]);
    } finally {
      sleep.cancel();
      client.close(force: true);
    }
  }

  /// How often [sleepWatch] looks, and how far behind a look may come before the computer is taken to have slept.
  static final limits = core.assistantLimits();
  static final sleepTick = Duration(milliseconds: limits.interval);
  static final sleptAfter = Duration(milliseconds: limits.slack);
  static final connectWait = Duration(milliseconds: limits.connect);
  static final receiveWait = Duration(milliseconds: limits.receive);

  /// Calls [slept] where a look every [sleepTick] comes more than [sleptAfter] late: the computer slept (no timer
  /// fires while it does) and has woken.
  static Timer sleepWatch(void Function() slept, {DateTime Function() now = DateTime.now}) {
    var last = now();
    return Timer.periodic(sleepTick, (_) {
      final now_ = now();
      if (core.assistantSlept(now_.difference(last).inMicroseconds)) slept();
      last = now_;
    });
  }

  /// How many times a whole request was gone through on the isolate that asked, to make its JSON or its bytes (each
  /// isolate counts its own): a test's.
  @visibleForTesting
  static int debugWholeHere = 0;

  static String _body(Uint8List body) {
    assert(() {
      debugWholeHere++;
      return true;
    }());
    return utf8.decode(body);
  }

  static Uint8List _bytes(String body) {
    assert(() {
      debugWholeHere++;
      return true;
    }());
    return utf8.encode(body);
  }

  /// From how many characters a conversation is long ([isLong]): past it, making its JSON or its bytes can hold the
  /// screen for more than a frame (tens of milliseconds at a few megabytes, as one with pictures or many steps is), so
  /// it is done on another isolate. Below it that would cost more than it saves.
  static const longFrom = 256 << 10;

  /// Whether [conversation]'s words and pictures come to [longFrom] characters: looked at no further than that.
  @visibleForTesting
  static bool isLong(Object? conversation) {
    var left = longFrom;
    bool past(Object? x) => switch (x) {
      final String s => (left -= s.length) <= 0,
      final List<Object?> l => l.any(past),
      final Map<Object?, Object?> m => m.values.any(past),
      _ => false,
    };
    return past(conversation);
  }

  // Functions of their own, so what the other isolate is handed is the request alone: as it stands when this is called,
  // whatever is changed in the conversation after. Where no other isolate can be had it is done here.
  static Future<String> _bodyAside(Uint8List body) => runAside(() => _body(body)).catchError((Object _) => _body(body));
  static Future<Uint8List> _bytesAside(String body) => runAside(() => _bytes(body)).catchError((Object _) => _bytes(body));

  static Future<({int status, String body})> _ask(HttpClient client, String method, Uri url, Map<String, String> headers, String? body) async {
    // Before the connection is opened, so none waits open while they are made.
    final bytes = body == null
        ? null
        : body.length < longFrom
        ? _bytes(body)
        : await _bytesAside(body);
    final req = await client.openUrl(method, url);
    headers.forEach(req.headers.set);
    if (bytes != null) {
      req.contentLength = bytes.length;
      req.add(bytes);
    }
    final res = await req.close().timeout(receiveWait);
    final text = await res.transform(utf8.decoder).join().timeout(receiveWait);
    return (status: res.statusCode, body: text);
  }
}

/// The task's shell: one, kept between commands, so what one does (a `cd`, a variable) holds for the next; started as
/// a login shell in [dir], so the PATH is the person's own (flutter, gh, node).
class ClaudeShell {
  ClaudeShell(this.dir, {Duration? timeout}) : timeout = timeout ?? Duration(milliseconds: ClaudeAgent.limits.shell);
  final String dir;
  final Duration timeout;

  Process? _p;
  final _out = StringBuffer();
  Completer<void>? _wake;

  /// Counted up each time the shell is ended ([restart]): a command waiting on one that was ended stops waiting.
  int _ended = 0;

  Future<void> _start() async {
    final sh = PlatformInfo.isWindows ? 'bash' : (PlatformInfo.environment['SHELL'] ?? '/bin/zsh');
    final p = await Process.start(
      sh,
      ['-l'],
      workingDirectory: dir,
      environment: {
        'TERM': 'dumb',
        'GIT_TERMINAL_PROMPT': '0',
        'GIT_PAGER': 'cat',
        'PAGER': 'cat',
        // A push or fetch whose connection died (the network gone, the computer asleep) given up on after two minutes
        // with next to nothing moving, not left to the shell's twenty.
        'GIT_HTTP_LOW_SPEED_LIMIT': '1000',
        'GIT_HTTP_LOW_SPEED_TIME': '120',
      },
    );
    void heard(String s) {
      _out.write(s);
      _wake?.complete();
      _wake = null;
    }

    p.stdout.transform(utf8.decoder).listen(heard);
    p.stderr.transform(utf8.decoder).listen(heard);
    _p = p;
  }

  /// Runs [command]; its output and exit code. A command that runs past [timeout] is stopped with the shell.
  Future<({int code, String out})> run(String command) async {
    _inRun = true;
    try {
      return await _run(command);
    } finally {
      _inRun = false;
    }
  }

  bool _inRun = false;

  Future<({int code, String out})> _run(String command) async {
    if (_p == null) await _start();
    final mark = '__uplink_${DateTime.now().microsecondsSinceEpoch}_${math.Random().nextInt(1 << 30)}__';
    final ended = _ended;
    _out.clear();
    // stdin from nowhere, so nothing waits for a keyboard; the end marked with the exit code.
    _p!.stdin.writeln('{\n$command\n} < /dev/null 2>&1; echo "$mark \$?"');
    final until = DateTime.now().add(timeout);
    while (true) {
      final s = _out.toString();
      final at = s.indexOf(mark);
      final step = core.assistantPoll(
        trailer: at < 0 ? null : s.substring(at + mark.length),
        ended: _ended != ended,
        leftUs: until.difference(DateTime.now()).inMicroseconds,
      );
      if (step.code case final code?) {
        if (step.restart) {
          await restart();
          return (code: code, out: '$s\n(stopped after ${timeout.inMinutes} minutes; the shell was restarted)');
        }
        return (code: code, out: at < 0 ? '${s.trimRight()}\n(stopped)'.trimLeft() : s.substring(0, at).trimRight());
      }
      _wake = Completer<void>();
      await _wake!.future.timeout(Duration(microseconds: step.waitUs!), onTimeout: () {});
    }
  }

  /// Ends this shell; the next command starts a new one in [dir].
  Future<void> restart() async {
    final p = _p;
    _p = null;
    _ended++;
    _wake?.complete();
    _wake = null;
    if (p == null) return;
    try {
      // Everything the shell started, however deep (a test run's own testers, a build's compilers), then the shell:
      // its children alone left the rest running on after a task was stopped.
      await killTree(p.pid);
      p.kill(ProcessSignal.sigkill);
    } catch (_) {}
  }

  /// Stops the command running now, and all it started, keeping the shell (where it is, what it was told): the
  /// person wrote in the thread meanwhile. Where the command is the shell's own loop and goes on, the shell is ended.
  Future<void> interrupt() async {
    final p = _p;
    if (p == null) return;
    try {
      await killTree(p.pid, self: false);
    } catch (_) {}
    final ended = _ended;
    await Future<void>.delayed(Duration(milliseconds: ClaudeAgent.limits.interrupt));
    if (_ended == ended && identical(_p, p) && _busy) await restart();
  }

  /// Whether a command is running ([run] waits on it).
  bool get _busy => _inRun;

  /// Kills every process under [pid], deepest first, and [pid] too where [self]. Read from one listing of every
  /// process and its parent (`ps`), on macOS and Linux; Windows' processes are left to the shell's own end.
  static Future<void> killTree(int pid, {bool self = true}) async {
    if (PlatformInfo.isWindows) return;
    final r = await Process.run('ps', ['-A', '-o', 'pid=,ppid=']);
    final kids = <int, List<int>>{};
    for (final line in '${r.stdout}'.split('\n')) {
      final f = line.trim().split(RegExp(r'\s+'));
      if (f.length < 2) continue;
      final c = int.tryParse(f[0]), parent = int.tryParse(f[1]);
      if (c != null && parent != null) (kids[parent] ??= []).add(c);
    }
    final order = <int>[];
    void walk(int p) {
      for (final c in kids[p] ?? const <int>[]) {
        walk(c);
        order.add(c);
      }
    }

    walk(pid);
    if (self) order.add(pid);
    for (final p in order) {
      Process.killPid(p, ProcessSignal.sigkill);
    }
  }

  /// The shell and what it runs, ended (a task stopped).
  Future<void> close() => restart();
}

/// Kept for tests: the shell's commands answered by [answer].
@visibleForTesting
class FakeClaudeShell extends ClaudeShell {
  FakeClaudeShell(this.answer) : super('/');
  final Future<({int code, String out})> Function(String command) answer;
  final commands = <String>[];
  @override
  Future<({int code, String out})> run(String command) {
    commands.add(command);
    return answer(command);
  }

  @override
  Future<void> restart() async {}

  @override
  Future<void> interrupt() async {}
}
