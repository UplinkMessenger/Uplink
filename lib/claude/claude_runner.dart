/// The computer's side of the Claude chat (lib/claude/claude_dm.dart): takes the tasks written in it, on any of the
/// account's devices, and works on each with Claude Code run headless in the folder of the person's code, several at
/// once, each with a session of its own that a reply in its thread takes up again.
///
/// **What it may do** is the person's to say, in Settings › Claude ([ClaudeDeskSetup]): read and edit the code and run
/// commands there, always; and each of push, open pull requests, merge them and release, a switch each (all on by
/// default: Matt, 2026-12-09, "Everything you listed"). What is off is refused to Claude Code itself
/// (--disallowedTools), and said in what it is told.
///
/// **Many at once.** Each task works in a git worktree of its own for each repository it changes (it is told so), so
/// two tasks in one repository never write over each other; at most [ClaudeDeskSetup.most] run at a time, and the rest
/// wait their turn in the chat.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../l10n/words.dart';
import '../platform_info.dart';
import 'claude_dm.dart';

/// What this computer is set to do for the Claude chat: kept here alone (Settings › Claude).
@immutable
class ClaudeDeskSetup {
  const ClaudeDeskSetup({this.runHere = true, this.folder = '', this.model = 'opus', this.budget = 20, this.most = 3, this.push = true, this.prs = true, this.merge = true, this.release = true});

  /// Whether tasks are taken up here.
  final bool runHere;

  /// The folder the person's repositories are in, or are cloned into: the home folder's Development, or the home
  /// folder, where none is chosen ([folderOr]).
  final String folder;

  /// Claude Code's model: opus, sonnet or haiku.
  final String model;
  static const models = ['opus', 'sonnet', 'haiku'];

  /// The most one turn of a task may spend, in US dollars (claude --max-budget-usd).
  final double budget;
  static const budgets = [5.0, 10.0, 20.0, 50.0, 100.0];

  /// The most tasks that run at once here.
  final int most;
  static const mosts = [1, 2, 3, 5, 8];

  /// What it may do besides reading, editing and running commands.
  final bool push, prs, merge, release;

  String folderOr(String home) {
    if (folder.isNotEmpty) return folder;
    final dev = '$home/Development';
    return Directory(dev).existsSync() ? dev : home;
  }

  ClaudeDeskSetup copyWith({bool? runHere, String? folder, String? model, double? budget, int? most, bool? push, bool? prs, bool? merge, bool? release}) => ClaudeDeskSetup(
        runHere: runHere ?? this.runHere,
        folder: folder ?? this.folder,
        model: model ?? this.model,
        budget: budget ?? this.budget,
        most: most ?? this.most,
        push: push ?? this.push,
        prs: prs ?? this.prs,
        merge: merge ?? this.merge,
        release: release ?? this.release,
      );

  Map<String, Object> toJson() => {'run': runHere, 'folder': folder, 'model': model, 'budget': budget, 'most': most, 'push': push, 'prs': prs, 'merge': merge, 'release': release};

  static ClaudeDeskSetup fromJson(Object? j) {
    if (j is! Map) return const ClaudeDeskSetup();
    return ClaudeDeskSetup(
      runHere: j['run'] != false,
      folder: j['folder'] is String ? j['folder'] as String : '',
      model: models.contains(j['model']) ? j['model'] as String : 'opus',
      budget: j['budget'] is num ? (j['budget'] as num).toDouble() : 20,
      most: j['most'] is int ? (j['most'] as int).clamp(1, 8) : 3,
      push: j['push'] != false,
      prs: j['prs'] != false,
      merge: j['merge'] != false,
      release: j['release'] != false,
    );
  }

  /// Claude Code's tools: everything, less what is off.
  List<String> get refused => [
        if (!push) ...['Bash(git push:*)', 'Bash(gh repo sync:*)'],
        if (!prs) 'Bash(gh pr create:*)',
        if (!merge) ...['Bash(gh pr merge:*)', 'Bash(gh api:*/merge*)'],
      ];

  static const tools = ['Read', 'Edit', 'Write', 'MultiEdit', 'Glob', 'Grep', 'Bash', 'WebFetch', 'WebSearch', 'Task', 'TodoWrite', 'NotebookEdit'];
}

/// One run of Claude Code, as [ClaudeRunner] starts it: its lines of stream-json as they come, and its end.
class ClaudeProcess {
  ClaudeProcess({required this.lines, required this.done, required this.kill});
  final Stream<String> lines;
  final Future<int> done;
  final void Function() kill;
}

typedef ClaudeLaunch = Future<ClaudeProcess> Function(String exe, List<String> args, String dir);

/// What Claude Code said in one run, read off its stream ([ClaudeRunner.read]).
class ClaudeTurn {
  String session = '';
  String result = '';
  bool error = false;
  double cost = 0;
  String lastText = '';
}

/// Takes the chat's tasks on this computer.
class ClaudeRunner extends ChangeNotifier {
  ClaudeRunner(this.dm, {required this.device, required this.setup, ClaudeLaunch? launch, String? home, this.claimWait = const Duration(milliseconds: 1500)})
      : _launch = launch ?? _start,
        _home = home ?? PlatformInfo.environment['HOME'] ?? '/';

  final ClaudeDm dm;

  /// This device's name among the account's (HubCarrier.device), said as the task's runner.
  final String device;

  /// What Settings › Claude says, read each time a task starts.
  final ClaudeDeskSetup Function() setup;
  final ClaudeLaunch _launch;
  final String _home;

  /// How long a computer waits before it takes a task, at most (a random part of it), so two of them don't both.
  final Duration claimWait;

  final Map<String, ClaudeProcess> _running = {};
  final Set<String> _claiming = {};

  /// Claimed here and not over yet: counted against [ClaudeDeskSetup.most] from the claim until the run ends.
  final Set<String> _busy = {};
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }
  final _rng = math.Random();
  bool _on = false;

  /// The tasks running here now.
  Set<String> get running => _running.keys.toSet();

  void start() {
    if (_on) return;
    _on = true;
    dm.addListener(_look);
    _look();
  }

  Future<void> stop() async {
    _on = false;
    dm.removeListener(_look);
    for (final p in _running.values) {
      p.kill();
    }
  }

  @override
  void dispose() {
    unawaited(stop());
    _disposed = true;
    super.dispose();
  }

  /// Stops [task], here or (by saying so) wherever it runs.
  void stopTask(String task) {
    _running[task]?.kill();
    final s = dm.stateOf(task);
    if (s.status.open) dm.say(s.copyWith(status: ClaudeTaskStatus.stopped, doing: ''));
  }

  /// Takes up tasks that wait, as many as there is room for.
  void _look() {
    if (!_on || !setup().runHere) return;
    // "stop" written in a task's thread stops it.
    for (final t in dm.tasks) {
      final s = dm.stateOf(t.id);
      if (_running.containsKey(t.id) && s.status == ClaudeTaskStatus.stopped) _running[t.id]?.kill();
    }
    for (final t in dm.tasks) {
      if (_busy.length + _claiming.length >= setup().most) return;
      final s = dm.stateOf(t.id);
      if (s.status != ClaudeTaskStatus.waiting || _busy.contains(t.id) || _claiming.contains(t.id)) continue;
      _claiming.add(t.id);
      unawaited(_claim(t.id));
    }
  }

  Future<void> _claim(String task) async {
    final before = dm.stateOf(task);
    await Future<void>.delayed(claimWait * _rng.nextDouble());
    final now = dm.stateOf(task);
    // Another computer took it meanwhile, or it was stopped.
    if (!_on || now.status != ClaudeTaskStatus.waiting || now.at != before.at) {
      _claiming.remove(task);
      return _look();
    }
    _busy.add(task);
    _claiming.remove(task);
    dm.say(now.copyWith(status: ClaudeTaskStatus.running, runner: device, doing: 'Starting'));
    try {
      await _run(task);
    } finally {
      _busy.remove(task);
    }
    if (_on) _look();
  }

  /// What the person has said since Claude last spoke in [task]: the task's own words where it hasn't yet.
  String _ask(String task) {
    final t = dm.message(task)!;
    final thread = dm.threadOf(task);
    final lastClaude = thread.lastIndexWhere((m) => m.by == ClaudeBy.claude);
    if (lastClaude < 0) {
      final more = thread.where((m) => m.by == ClaudeBy.me).map((m) => m.text);
      return [t.text, ...more].join('\n\n');
    }
    return thread.sublist(lastClaude + 1).where((m) => m.by == ClaudeBy.me).map((m) => m.text).join('\n\n');
  }

  Future<void> _run(String task) async {
    final s = setup();
    final state = dm.stateOf(task);
    final dir = s.folderOr(_home);
    final args = [
      '-p', _ask(task),
      if (state.session.isNotEmpty) ...['--resume', state.session],
      '--output-format', 'stream-json',
      '--verbose',
      '--model', s.model,
      '--max-budget-usd', s.budget.toStringAsFixed(2),
      '--permission-mode', 'dontAsk',
      '--allowedTools', ClaudeDeskSetup.tools.join(' '),
      if (s.refused.isNotEmpty) ...['--disallowedTools', s.refused.join(' ')],
      '--append-system-prompt', systemFor(s, dir, task),
    ];
    ClaudeProcess p;
    try {
      // The binary is looked for only by the real launch: a test's stands in for it whole.
      p = await _launch(identical(_launch, _start) ? await _exe() : 'claude', args, dir);
    } catch (e) {
      dm.write('I couldn\'t start Claude Code on this computer: {error}'.tf({'error': '$e'}), root: task, by: ClaudeBy.claude);
      dm.say(dm.stateOf(task).copyWith(status: ClaudeTaskStatus.failed, doing: ''));
      return;
    }
    _running[task] = p;
    notifyListeners();
    final turn = ClaudeTurn();
    var lastSaid = 0;
    final sub = p.lines.listen((line) {
      final doing = read(line, turn);
      if (doing == null) return;
      // What it is doing now, to the devices that are there: at most every few seconds.
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - lastSaid < 2500) return;
      lastSaid = now;
      final st = dm.stateOf(task);
      if (st.status == ClaudeTaskStatus.running) dm.say(st.copyWith(doing: doing, session: turn.session.isEmpty ? null : turn.session), live: true);
    });
    final code = await p.done;
    await sub.cancel();
    _running.remove(task);
    notifyListeners();

    final now = dm.stateOf(task);
    final cost = now.cost + turn.cost;
    final session = turn.session.isEmpty ? now.session : turn.session;
    if (!_on && now.status == ClaudeTaskStatus.running) {
      // The app closing, or this computer told to run nothing: the task waits for a computer again, its session kept,
      // so it carries on where it was.
      if (!_disposed) dm.say(now.copyWith(status: ClaudeTaskStatus.waiting, session: session, cost: cost, doing: ''));
      return;
    }
    if (now.status == ClaudeTaskStatus.stopped) {
      dm.write('Stopped.'.t, root: task, by: ClaudeBy.claude);
      dm.say(now.copyWith(session: session, cost: cost, doing: ''));
      return;
    }
    final words = turn.result.isNotEmpty ? turn.result : turn.lastText;
    if (notSignedIn(words)) {
      dm.write('Claude Code isn\'t signed in on this computer. Open a terminal there, run claude, sign in with /login, then reply here to try again.'.t, root: task, by: ClaudeBy.claude);
      dm.say(now.copyWith(status: ClaudeTaskStatus.failed, session: session, doing: ''));
      return;
    }
    if (words.trim().isEmpty) {
      dm.write(code == 0 ? 'Done.'.t : 'Claude Code stopped without saying why (exit code {code}). Reply to try again.'.tf({'code': '$code'}), root: task, by: ClaudeBy.claude);
    } else {
      dm.write(words.trim(), root: task, by: ClaudeBy.claude);
    }
    final status = turn.error || (code != 0 && words.trim().isEmpty)
        ? ClaudeTaskStatus.failed
        : asks(words)
            ? ClaudeTaskStatus.asking
            : ClaudeTaskStatus.done;
    dm.say(now.copyWith(status: status, session: session, cost: cost, doing: ''));
  }

  /// Reads one line of Claude Code's stream-json into [turn]: what it is doing now, in a few words, where the line
  /// says (a tool begun, words written); null otherwise.
  @visibleForTesting
  static String? read(String line, ClaudeTurn turn) {
    Object? j;
    try {
      j = jsonDecode(line);
    } catch (_) {
      return null;
    }
    if (j is! Map) return null;
    if (j['session_id'] is String && turn.session.isEmpty) turn.session = j['session_id'] as String;
    switch (j['type']) {
      case 'result':
        turn.result = j['result'] is String ? j['result'] as String : '';
        turn.error = j['is_error'] == true;
        if (j['total_cost_usd'] is num) turn.cost = (j['total_cost_usd'] as num).toDouble();
        if (j['session_id'] is String) turn.session = j['session_id'] as String;
        return null;
      case 'assistant':
        final content = (j['message'] is Map ? (j['message'] as Map)['content'] : null);
        if (content is! List) return null;
        String? doing;
        for (final c in content) {
          if (c is! Map) continue;
          if (c['type'] == 'text' && c['text'] is String && (c['text'] as String).trim().isNotEmpty) {
            turn.lastText = (c['text'] as String).trim();
            doing ??= 'Thinking';
          } else if (c['type'] == 'tool_use') {
            doing = doingOf('${c['name']}', c['input'] is Map ? (c['input'] as Map).cast<String, Object?>() : const {});
          }
        }
        return doing;
    }
    return null;
  }

  /// A tool's use in a few words: "Running flutter test", "Editing lib/tldr.dart".
  @visibleForTesting
  static String doingOf(String tool, Map<String, Object?> input) {
    String short(Object? s, [int most = 60]) {
      final t = '${s ?? ''}'.split('\n').first.trim();
      return t.length > most ? '${t.substring(0, most - 1)}…' : t;
    }

    String file(Object? p) {
      final s = '${p ?? ''}';
      final parts = s.split('/').where((x) => x.isNotEmpty).toList();
      return parts.length <= 2 ? s : parts.sublist(parts.length - 2).join('/');
    }

    return switch (tool) {
      'Bash' => 'Running ${short(input['command'])}',
      'Edit' || 'MultiEdit' => 'Editing ${file(input['file_path'])}',
      'Write' => 'Writing ${file(input['file_path'])}',
      'Read' => 'Reading ${file(input['file_path'])}',
      'Grep' => 'Searching for ${short(input['pattern'], 40)}',
      'Glob' => 'Looking for ${short(input['pattern'], 40)}',
      'WebFetch' => 'Reading ${short(input['url'], 50)}',
      'WebSearch' => 'Searching the web for ${short(input['query'], 40)}',
      'Task' => 'Working on ${short(input['description'], 50)}',
      'TodoWrite' => 'Planning',
      _ => 'Using $tool',
    };
  }

  /// Whether Claude Code's words say it is not signed in.
  static bool notSignedIn(String words) => words.contains('Not logged in') || words.contains('Please run /login') || words.contains('Invalid API key');

  /// Whether a turn ended asking the person something: its last line is a question.
  static bool asks(String words) {
    final lines = words.trim().split('\n').where((l) => l.trim().isNotEmpty).toList();
    if (lines.isEmpty) return false;
    final last = lines.last.trim().replaceAll(RegExp(r'[*_`]+$'), '');
    return last.endsWith('?');
  }

  /// What Claude Code is told besides the person's words.
  @visibleForTesting
  static String systemFor(ClaudeDeskSetup s, String dir, String task) {
    final may = [
      'commit',
      if (s.push) 'push',
      if (s.prs) 'open pull requests',
      if (s.merge) 'merge pull requests',
      if (s.release) 'run releases',
    ];
    final mayNot = [
      if (!s.push) 'push',
      if (!s.prs) 'open pull requests',
      if (!s.merge) 'merge pull requests',
      if (!s.release) 'release',
    ];
    return [
      'You are working for the person through the Claude chat in their Uplink app, often from their phone. They cannot see your tool calls or this computer\'s screen: only what you write as your final reply reaches them.',
      'Your working folder is $dir, where their repositories are. Clone a repository into it (git clone or gh repo clone) when one asked for is not there.',
      'Several tasks may run at once. Before changing a repository, make a git worktree of your own for this task (branch claude/${task.substring(0, math.min(8, task.length))}-<short name>, under the repository\'s .claude/worktrees/) and work there, never in the shared checkout\'s files; when the work is meant for the main branch, land it as that repository\'s own instructions say.',
      'Follow each repository\'s own instructions (CLAUDE.md, AGENTS.md, its docs on releasing) as you would in a terminal session.',
      'You may ${may.join(', ')}.${mayNot.isEmpty ? '' : ' You may not ${mayNot.join(', ')}: the person turned that off in Settings › Claude; say what is ready and how they can do it.'}',
      'When you need a decision or information only the person has, stop and ask one clear question as the last line of your reply; they answer in this thread and you carry on from there. Ask before anything hard to undo that they did not clearly ask for.',
      'End every reply with a short plain summary: what you did, the branches, commits and pull requests (with their links), and what is left. Keep it brief; it is read on a phone.',
    ].join('\n');
  }

  static String? _claude;
  static Future<String> _exe() async {
    if (_claude != null) return _claude!;
    final home = PlatformInfo.environment['HOME'] ?? '';
    for (final p in ['/opt/homebrew/bin/claude', '/usr/local/bin/claude', '$home/.local/bin/claude', '$home/.claude/local/claude', '$home/.npm-global/bin/claude']) {
      if (await File(p).exists()) return _claude = p;
    }
    return _claude = 'claude';
  }

  /// What [version] answers in a test, where nothing is run.
  @visibleForTesting
  static Future<String?> Function()? versionForTest;

  /// Whether Claude Code is on this computer, and its version ("2.1.81 (Claude Code)"); null where it isn't.
  static Future<String?> version() async {
    if (versionForTest != null) return versionForTest!();
    try {
      final r = await Process.run(await _exe(), ['--version'], environment: {'PATH': await _shellPath()}).timeout(const Duration(seconds: 15));
      return r.exitCode == 0 ? '${r.stdout}'.trim() : null;
    } catch (_) {
      return null;
    }
  }

  static String? _path;
  static Future<String> _shellPath() async {
    if (_path != null) return _path!;
    try {
      final shell = PlatformInfo.environment['SHELL'] ?? '/bin/zsh';
      final r = await Process.run(shell, ['-lic', 'printf "__PATH__%s" "\$PATH"']).timeout(const Duration(seconds: 10));
      final out = '${r.stdout}';
      final at = out.lastIndexOf('__PATH__');
      if (at >= 0) return _path = out.substring(at + 8).trim();
    } catch (_) {}
    return _path = '/opt/homebrew/bin:/usr/local/bin:${PlatformInfo.environment['PATH'] ?? '/usr/bin:/bin'}';
  }

  static Future<ClaudeProcess> _start(String exe, List<String> args, String dir) async {
    final p = await Process.start(exe, args, workingDirectory: dir, environment: {'PATH': await _shellPath()});
    unawaited(p.stdin.close());
    unawaited(p.stderr.drain<void>());
    return ClaudeProcess(lines: p.stdout.transform(utf8.decoder).transform(const LineSplitter()), done: p.exitCode, kill: () => p.kill());
  }
}
