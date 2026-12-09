import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/claude/claude_dm.dart';
import 'package:ghost_messaging/claude/claude_runner.dart';

/// The Claude chat (lib/claude/claude_dm.dart) between a phone and a computer, and the computer's runner
/// (lib/claude/claude_runner.dart) with Claude Code stood in for: the lines it writes are its stream-json.
class _Port implements ClaudeDmPort {
  _Port(this.clock);
  final int Function() clock;
  String kept = '';
  final List<_Port> others = [];
  ClaudeDm? dm;
  final sent = <Map<String, Object?>>[];

  @override
  String read() => kept;
  @override
  void write(String json) => kept = json;
  @override
  int now() => clock();
  @override
  Future<bool> send(Map<String, Object?> body, {required bool keep}) async {
    sent.add(body);
    // Through JSON, as the routes carry it.
    final copy = (jsonDecode(jsonEncode(body)) as Map).cast<String, Object?>();
    for (final o in others) {
      scheduleMicrotask(() => o.dm?.heard(copy));
    }
    return true;
  }
}

/// A Claude Code run that writes [lines] when told ([finish]), or is killed.
class _Run {
  _Run(this.args);
  final List<String> args;
  final _lines = StreamController<String>();
  final _done = Completer<int>();
  bool killed = false;

  void say(Map<String, Object?> line) => _lines.add(jsonEncode(line));

  void finish(String result, {String session = 'sess-1', double cost = 0.12, bool error = false, int code = 0}) {
    say({'type': 'result', 'subtype': 'success', 'is_error': error, 'result': result, 'session_id': session, 'total_cost_usd': cost});
    unawaited(_lines.close());
    _done.complete(code);
  }

  ClaudeProcess get process => ClaudeProcess(
        lines: _lines.stream,
        done: _done.future,
        kill: () {
          killed = true;
          if (!_done.isCompleted) {
            unawaited(_lines.close());
            _done.complete(-9);
          }
        },
      );

  String get prompt => args[args.indexOf('-p') + 1];
  String? arg(String name) => args.contains(name) ? args[args.indexOf(name) + 1] : null;
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  var t = 1000;
  int clock() => t += 10;

  late _Port phonePort, deskPort;
  late ClaudeDm phone, desk;
  late List<_Run> runs;
  var setup = const ClaudeDeskSetup();
  late ClaudeRunner runner;

  setUp(() {
    phonePort = _Port(clock);
    deskPort = _Port(clock);
    phonePort.others.add(deskPort);
    deskPort.others.add(phonePort);
    phone = phonePort.dm = ClaudeDm(phonePort);
    desk = deskPort.dm = ClaudeDm(deskPort);
    runs = [];
    setup = const ClaudeDeskSetup(folder: '/code');
    runner = ClaudeRunner(desk, device: 'Matt\'s Mac', setup: () => setup, home: '/home', claimWait: Duration.zero, launch: (exe, args, dir) async {
      expect(dir, '/code');
      final r = _Run(args);
      runs.add(r);
      return r.process;
    });
  });
  tearDown(() => runner.dispose());

  test('a task written on the phone is taken up on the computer, worked on, and answered in its thread on both', () async {
    runner.start();
    final task = phone.write('Fix the crash on the TL;DR page and release it');
    await _settle();
    expect(runs, hasLength(1));
    expect(runs.single.prompt, 'Fix the crash on the TL;DR page and release it');
    expect(runs.single.arg('--resume'), isNull);
    expect(runs.single.arg('--output-format'), 'stream-json');
    expect(runs.single.arg('--permission-mode'), 'dontAsk');
    expect(runs.single.arg('--disallowedTools'), isNull, reason: 'everything is on by default');
    expect(runs.single.arg('--append-system-prompt'), contains('worktree'));
    expect(phone.stateOf(task).status, ClaudeTaskStatus.running);
    expect(phone.stateOf(task).runner, 'Matt\'s Mac');

    runs.single.say({'type': 'system', 'subtype': 'init', 'session_id': 'sess-1'});
    runs.single.say({
      'type': 'assistant',
      'message': {
        'content': [
          {'type': 'tool_use', 'name': 'Bash', 'input': {'command': 'flutter test test/tldr_dashboard_test.dart'}},
        ],
      },
    });
    await _settle();
    expect(phone.stateOf(task).doing, 'Running flutter test test/tldr_dashboard_test.dart', reason: 'what it is doing now reaches the phone');

    runs.single.finish('Fixed and released 0.13.52.\n\nBranch claude/fix-tldr, merged to main.');
    await _settle();
    for (final dm in [phone, desk]) {
      expect(dm.threadOf(task).single.text, startsWith('Fixed and released 0.13.52.'));
      expect(dm.threadOf(task).single.by, ClaudeBy.claude);
      expect(dm.stateOf(task).status, ClaudeTaskStatus.done);
      expect(dm.stateOf(task).session, 'sess-1');
      expect(dm.stateOf(task).cost, closeTo(0.12, 1e-9));
    }
  });

  test('Claude asks; the answer in the thread takes the same session up again, with only the new words', () async {
    runner.start();
    final task = phone.write('Release Uplink');
    await _settle();
    runs.last.finish('The suite has two failures in profile_bubble_test.\nRelease anyway?');
    await _settle();
    expect(phone.stateOf(task).status, ClaudeTaskStatus.asking);

    phone.write('Yes, they are known failures', root: task);
    await _settle();
    expect(runs, hasLength(2));
    expect(runs.last.arg('--resume'), 'sess-1');
    expect(runs.last.prompt, 'Yes, they are known failures');
    runs.last.finish('Released 0.13.52 on all five platforms.', cost: 1.5);
    await _settle();
    expect(phone.stateOf(task).status, ClaudeTaskStatus.done);
    expect(phone.stateOf(task).cost, closeTo(1.62, 1e-9), reason: 'what each turn cost, added up');
    expect(phone.threadOf(task).map((m) => m.by), [ClaudeBy.claude, ClaudeBy.me, ClaudeBy.claude]);
  });

  test('several tasks at once, as many as Settings › Claude allows; the rest wait their turn', () async {
    setup = const ClaudeDeskSetup(folder: '/code', most: 2);
    runner.start();
    final a = phone.write('one'), b = phone.write('two'), c = phone.write('three');
    await _settle();
    expect(runs.map((r) => r.prompt), ['one', 'two']);
    expect(phone.stateOf(c).status, ClaudeTaskStatus.waiting);
    runs.first.finish('Done one.');
    await _settle();
    expect(runs.map((r) => r.prompt), ['one', 'two', 'three']);
    expect([a, b, c].map((x) => phone.stateOf(x).status), [ClaudeTaskStatus.done, ClaudeTaskStatus.running, ClaudeTaskStatus.running]);
  });

  test('stopped from the phone: the computer kills it and says so', () async {
    runner.start();
    final task = phone.write('a long one');
    await _settle();
    phone.say(phone.stateOf(task).copyWith(status: ClaudeTaskStatus.stopped));
    await _settle();
    expect(runs.single.killed, isTrue);
    expect(phone.threadOf(task).last.text, 'Stopped.');
    expect(phone.stateOf(task).status, ClaudeTaskStatus.stopped);
  });

  test('turned off mid-task here: the task waits for a computer again, with its session', () async {
    runner.start();
    final task = phone.write('long task');
    await _settle();
    runs.single.say({'type': 'system', 'subtype': 'init', 'session_id': 'sess-9'});
    await _settle();
    await runner.stop();
    await _settle();
    expect(runs.single.killed, isTrue);
    expect(phone.stateOf(task).status, ClaudeTaskStatus.waiting);
    expect(phone.stateOf(task).session, 'sess-9');
    expect(phone.threadOf(task), isEmpty, reason: 'nothing said: it is not over');
  });

  test('what is turned off is refused to Claude Code and said in what it is told', () async {
    setup = const ClaudeDeskSetup(folder: '/code', push: false, merge: false, release: false);
    runner.start();
    phone.write('ship it');
    await _settle();
    final refused = runs.single.arg('--disallowedTools')!;
    expect(refused, contains('Bash(git push:*)'));
    expect(refused, contains('Bash(gh pr merge:*)'));
    expect(refused, isNot(contains('gh pr create')));
    expect(runs.single.arg('--append-system-prompt'), contains('You may not push, merge pull requests, release'));
  });

  test('not signed in: said plainly, and a reply tries again', () async {
    runner.start();
    final task = phone.write('hello');
    await _settle();
    runs.single.finish('Not logged in · Please run /login', error: true);
    await _settle();
    expect(phone.stateOf(task).status, ClaudeTaskStatus.failed);
    expect(phone.threadOf(task).single.text, contains('sign in with /login'));
    phone.write('signed in now', root: task);
    await _settle();
    expect(runs, hasLength(2));
  });

  test('a computer with "Run tasks here" off takes nothing', () async {
    setup = const ClaudeDeskSetup(runHere: false);
    runner.start();
    final task = phone.write('anything');
    await _settle();
    expect(runs, isEmpty);
    expect(phone.stateOf(task).status, ClaudeTaskStatus.waiting);
  });

  test('a device that was away asks, and is handed the chat', () async {
    final task = phone.write('kept on the phone');
    phone.say(phone.stateOf(task).copyWith(status: ClaudeTaskStatus.done, cost: 2));
    await _settle();
    final laterPort = _Port(clock)..others.add(phonePort);
    final later = laterPort.dm = ClaudeDm(laterPort);
    phonePort.others.add(laterPort);
    await later.ask();
    await _settle();
    expect(later.tasks.single.text, 'kept on the phone');
    expect(later.stateOf(task).status, ClaudeTaskStatus.done);
  });

  test('kept between runs of the app', () {
    final task = phone.write('remember me');
    final again = ClaudeDm(phonePort);
    expect(again.tasks.single.id, task);
  });

  test('reading Claude Code\'s lines, and what a tool\'s use is called', () {
    final turn = ClaudeTurn();
    expect(ClaudeRunner.read('not json', turn), isNull);
    expect(ClaudeRunner.read(jsonEncode({'type': 'system', 'session_id': 's'}), turn), isNull);
    expect(turn.session, 's');
    expect(ClaudeRunner.doingOf('Edit', {'file_path': '/Users/m/Uplink/lib/ui/tldr.dart'}), 'Editing ui/tldr.dart');
    expect(ClaudeRunner.doingOf('Grep', {'pattern': 'Qwen'}), 'Searching for Qwen');
    expect(ClaudeRunner.asks('Done.\n\nShould I merge it?'), isTrue);
    expect(ClaudeRunner.asks('Merged. **Anything else?**'), isTrue);
    expect(ClaudeRunner.asks('Merged and pushed.'), isFalse);
  });
}
