import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/claude/assistant.dart';
import 'package:ghost_messaging/claude/claude_dm.dart';
import 'package:ghost_messaging/claude/claude_runner.dart';
import 'package:uplink_core/uplink_core.dart' as core;

void main() {
  test('a local chat never adopts another account or reports a task', () {
    final owner = core.assistantOwner(who: core.Assistant.local, address: 'A', fallback: 'B', read: 'bad');
    expect(owner, (owner: 'local', at: 0));
    expect(Assistant.local.keys.sync, isFalse);
    expect(core.assistantRemoteMark(who: core.Assistant.local, old: 19, next: '20'), isNull);
    expect(core.assistantCompose(who: core.Assistant.local, text: ' hi ', reply: true),
        (words: 'hi', reveal: false, report: null));
  });

  test('account fallback and monotone read marks use the old keys and numbers', () {
    const who = core.Assistant.codex;
    expect(core.assistantOwner(who: who, address: '', fallback: 'AbC', read: ' 0x10 '), (owner: 'abc', at: 16));
    expect(Assistant.codex.keys.read, 'codex_dm_read');
    expect(core.assistantSaveMark(who: who, turned: false, old: '15', next: ' 0x10 '), isTrue);
    expect(core.assistantSaveMark(who: who, turned: false, old: '16', next: ' 0x10 '), isFalse);
    expect(core.assistantSaveMark(who: who, turned: true, old: '15', next: ' 0x10 '), isFalse);
    expect(core.assistantRemoteMark(who: who, old: 19, next: '20'), 20);
  });

  test('message, standing and desk setup still use the saved fields', () {
    final line = {'i': '1', 'b': 'me', 't': 'hi', 'at': 1, 'r': '1', 'p': 1, 'f': <String, Object?>{}, 'mo': 'opus', 'ef': 'high'};
    expect(ClaudeMessage.fromJson(line)!.toJson(), line);
    expect(ClaudeMessage.fromJson({...line, 'b': 'unknown'})!.by, ClaudeBy.me);
    expect(ClaudeMessage.fromJson({...line, 'at': 1.5}), isNull);
    const state = ClaudeTaskState(task: '1', status: ClaudeTaskStatus.running, at: 2, runner: 'PC');
    expect(state.toJson(), {'k': '1', 's': 'running', 'at': 2, 'w': 'PC'});
    const setup = ClaudeDeskSetup(most: 25);
    expect(jsonDecode(setup.encoded), {
      'run': true, 'folder': '', 'model': 'opus', 'effort': 'high', 'budget': 20.0,
      'most': 25, 'push': true, 'prs': true, 'merge': true, 'release': true,
    });
    expect(ClaudeDeskSetup.read(setup.encoded, Assistant.claude).most, 8);
    expect(core.assistantLogPaths('a/b'), (messages: 'a_b.json', tools: 'a_b.tools.json', system: 'a_b.system.txt', files: 'a_b.files'));
  });

  test('verified metadata expires independently of installed tags', () {
    const tag = 'gemma3:1b';
    const cache = (listed: 1, checked: 0, tag: tag);
    final body = core.assistantModelPull(tag)!;
    expect(jsonDecode(body), {'model': tag, 'stream': true});
    expect(core.assistantModelCheck(body: body, cache: cache, now: 59, ttl: 60)!.verified, isTrue);
    final step = core.assistantModelCheck(body: body, cache: cache, now: 60, ttl: 60)!;
    expect(step.verified, isFalse);
    expect(step.fetch, isFalse);
    expect(jsonDecode(step.show), {'model': tag});
    expect(core.assistantLocalReply(404, '{"error":"busy"}').error, 'busy');
    expect(core.assistantLocalReply(404, null).error, 'HTTP 404');
  });

  test('browser replies and events use distinct routes', () {
    final empty = core.driverReset(0);
    expect(core.driverFrame(empty, 'malformed'), isNull);
    expect(core.driverFrame(empty, '{}')!.signal, isNotNull);
    final frame = core.driverFrame(empty, '{"id":2,"result":{"ok":true}}')!;
    expect(frame.signal, isNull);
    expect(frame.id, 2);
    expect(jsonDecode(frame.result), {'ok': true});
    expect(core.driverFrame(empty, '{"id":2,"error":{"message":"failed"}}')!.error, 'failed');
  });
}
