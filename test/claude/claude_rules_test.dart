// Synthetic task snapshots and local project trees. No API, account or device state.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/claude/assistant.dart';
import 'package:ghost_messaging/claude/claude_dm.dart';
import 'package:ghost_messaging/claude/claude_files.dart';
import 'package:ghost_messaging/claude/claude_network.dart';
import 'package:ghost_messaging/claude/claude_runner.dart';
import 'package:ghost_messaging/claude/uplink_project.dart';

class _Chat extends Fake implements ClaudeDm {
  late ClaudeTaskState state;
  bool away = false;
  int? quiet;
  @override
  void addListener(void Function() listener) {}
  @override
  ClaudeMessage? message(String id) => null;
  @override
  ClaudeTaskState stateOf(String task) => state;
  @override
  int get runningCount => 2;
  @override
  int aheadOf(String task) => 3;
  @override
  Duration? quietFor(String task) => quiet == null ? null : Duration(minutes: quiet!);
  @override
  bool archived(String task) => away;
}

class _Thread extends _Chat {
  @override
  Future<String> write(
    String text, {
    String? root,
    ClaudeBy by = ClaudeBy.me,
    bool progress = false,
    Map<String, Object?>? files,
    String model = '',
    String effort = '',
  }) async {
    expect((root, text, away), ('task', 'photo', true));
    return 'reply';
  }

  @override
  Future<void> archive(String task, {bool on = true}) async {
    expect(task, 'task');
    away = on;
  }
}

List<Object> _cards() {
  final rows = <Object>[];
  for (final assistant in Assistant.values) {
    final chat = _Chat();
    final network = ClaudeNetwork.over(chat, assistant: assistant);
    void read(ClaudeTaskStatus status, {String doing = '', int? quiet, bool away = false}) {
      chat.state = ClaudeTaskState(task: 'task', status: status, at: 10, runner: 'desk', cost: 1.25, doing: doing);
      chat.quiet = quiet;
      chat.away = away;
      final card = network.cardOf(chat.state);
      final busy = network.busyIn(network.id, thread: 'task');
      rows.add([
        assistant.name, status.name, doing, quiet, away, card.title, card.text, card.footer,
        card.buttons.single.url, busy?.words, busy?.live, network.canStopIn(network.id, thread: 'task'),
      ]);
    }
    for (final status in ClaudeTaskStatus.values) {
      read(status);
    }
    read(ClaudeTaskStatus.done, away: true);
    for (final activity in [' Starting ', 'Thinking', 'Reading code']) {
      read(ClaudeTaskStatus.running, doing: activity);
    }
    read(ClaudeTaskStatus.running, quiet: 0);
    read(ClaudeTaskStatus.running, quiet: 20000);
  }
  return rows;
}

Future<List<String>> _notes() async {
  final temp = await Directory.systemTemp.createTemp('assistant-rules-');
  addTearDown(() => temp.delete(recursive: true));
  final home = temp.path;
  final root = '$home/code';
  await File('$home/.claude/CLAUDE.md').create(recursive: true).then((f) => f.writeAsString('  Global notes.\n'));
  for (final name in ['z', 'a/sub', '.hidden', 'node_modules', 'build', 'z/sub', 'a/b/c/d']) {
    final dir = '$root/$name';
    await Directory('$dir/.git').create(recursive: true);
    final project = dir.replaceAll('/', '-');
    final note = await File('$home/.claude/projects/$project/memory/MEMORY.md').create(recursive: true);
    await note.writeAsString('  Notes about $name. ');
  }
  return [
    for (final limit in [0, 4, 17, 60000])
      (await ClaudeRunner.notesFor(root, home, most: limit)).replaceAll(home, '/home').replaceAll(home.replaceAll('/', '-'), '-home'),
  ];
}

void main() {
  test('project guidance depends on the task and both permissions', () {
    for (final text in ['Uplink', 'the UplinkPlugin kit', '(uplinkmessenger)']) {
      expect(UplinkProject.mentionedIn(text), isTrue, reason: text);
    }
    for (final text in ['Uplinks', 'anuplink', 'the plugin kit']) {
      expect(UplinkProject.mentionedIn(text), isFalse, reason: text);
    }
    for (final push in [true, false]) {
      for (final prs in [true, false]) {
        final guide = UplinkProject.guide(push: push, prs: prs);
        expect(guide, contains(UplinkProject.plugins));
        expect(guide.contains('Pushing is disabled.'), !push);
        expect(guide.contains('Opening PRs is disabled.'), !prs);
        expect(guide.contains('gh pr create --draft'), prs);
      }
    }
  });

  test('a file reply restores a task archived during the upload', () async {
    final chat = _Thread();
    final network = ClaudeNetwork.over(chat);
    final put = ClaudeFiles.put;
    addTearDown(() {
      ClaudeFiles.put = put;
      network.dispose();
    });
    ClaudeFiles.put = (paths) async {
      chat.away = true;
      return {'file': paths.single};
    };
    await network.sendFilesInThread(network.id, 'task', ['/photo.png'], caption: ' photo ');
    expect(chat.away, isFalse);
  });

  test('task cards, busy lines, stop and standing notes keep their original answers', () async {
    final actual = {'tasks': _cards(), 'notes': await _notes()};
    final file = File('native/core/vectors/assistant_host_v2.json');
    expect(actual, jsonDecode(file.readAsStringSync()));
  });
}
