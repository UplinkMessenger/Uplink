// All data is synthetic. The fake desktop records commands without starting
// any subprocess, joining a room, signing, or using provider credentials.
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/blend.dart';
import 'package:ghost_messaging/circles/claude_fix.dart';
import 'package:ghost_messaging/mcp_images/auth.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/stores.dart' show MemoryFsStore;

void main() {
  final old = jsonDecode(File('native/core/vectors/blends_old_dart.json').readAsStringSync()) as Map;
  test('recorded fix reports, saved setup and grant bytes', () {
    for (final row in old['reports']) {
      final ClaudeRunResult result = (code: row['code'], out: row['out'], err: row['err']);
      expect(
        ClaudeFixer.reportFor(branch: 'claude/fix-1', dir: 'dir', result: result, commits: row['commits'], stat: 'stat', stopped: row['stopped']),
        row['fix'],
      );
      expect(ClaudeFixer.releaseReportFor(version: '1.2.3', dir: 'dir', result: result, stopped: row['stopped']).words, row['release']);
    }
    for (final row in old['setups']) {
      expect(ClaudeFixSetup.fromJson(row['in']).toJson(), row['out']);
    }
    for (final row in old['grants']) {
      expect(McpImageGrant.decode(row).encode(), row);
    }
  });
  test('recorded host, guest, member, tag, and roster records', () {
    for (final row in old['blends']) {
      final j = row['in'];
      expect(BlendCircle.fromJson(j)?.toJson(), row['circle']);
      expect(BlendHost.fromJson(j)?.toJson(), row['host']);
      expect(BlendGuest.fromJson(j)?.toJson(), row['guest']);
      expect(BlendMember.fromJson(j)?.toJson(), row['member']);
      expect(BlendTag.fromJson(j)?.toJson(), row['tag']);
      expect(BlendRoster.fromJson(j)?.toJson(), row['roster']);
    }
  });
  test('replacement, grace and settlement match the recorded synchronous player', () {
    final seed = 'ab' * 32;
    var time = 20;
    final keys = BlendKeys()..clock = () => time;
    expect([
      for (final n in [0, 1, 2, 2, 3, 4, 5, 6, 7]) keys.take(seed, n, List.filled(32, n)),
      keys.take(seed, 7, List.filled(32, 8), settle: true),
    ], old['steps']);
    expect(keys.toJson(), old['kept']);
    time += 120000;
    expect(keys.stale(seed, 6), old['stale']);
    time++;
    expect(keys.stale(seed, 6), old['older']);
    expect([keys.settled(seed), keys.settled(seed)], old['settled']);
    final copy = BlendKeys()..show(old['kept'], {seed: 20});
    expect(copy.forCall(seed).epochs, [2, 3, 4, 5, 6, 7]);
    expect(copy.newest(seed), 7);
    expect(copy.keyOf(seed, 7), List.filled(32, 8));
    copy.forget(seed);
    expect(copy.has(seed), isFalse);
  });
  test('a mock checkout and an empty landing execute only the requested operations', () async {
    final commands = <List<String>>[];
    final fixer = ClaudeFixer.forTest(
      store: MemoryFsStore(),
      read: (path) async => 'name: ghost_messaging',
      run: (exe, args, dir, {env}) {
        commands.add([exe, ...args]);
        return (done: Future.value((code: 0, out: '', err: '')), kill: () {});
      },
    );
    expect(await fixer.checkRepo('  /mock  '), isNull);
    final landing = await fixer.landAll('/mock');
    expect(ClaudeFixer.landReportFor(landing), 'There are no fixes of mine to land.');
    expect(commands, [
      ['git', '-C', '/mock', 'rev-parse', '--is-inside-work-tree'],
      ['git', '-C', '/mock', 'for-each-ref', '--format=%(refname:short)', 'refs/heads/claude/fix-*'],
    ]);
  });
  test('full drawer reuses a pending link, never one that lapsed', () {
    for (final expired in [false, true]) {
      final result = core.blendDrawerOptions(edit: true, room: 0, held: ['id'], link: 'id', pending: ['id'], lapsed: expired, sent: ['gone', 'id']);
      expect(result.full, isTrue);
      expect(result.linkDisabled, expired);
      expect(result.sent, ['id']);
    }
  });
  test('open floor drops old lines, filters duplicates, and resolves a closed group to the side', () {
    final input = [
      for (final i in [1, 2, 3, 4, 5, 5]) (id: '$i', name: 'A', text: 'hello', shown: 0, group: 'left', from: 'a'),
    ];
    final state = core.floorChatUpdate(seen: [], lines: [], incoming: input, groups: [], now: 0, age: false);
    expect(core.floorChatStack(lines: state.lines, groups: []).map((m) => m.id), ['2', '3', '4', '5']);
    expect(core.floorChatUpdate(seen: state.seen, lines: state.lines, incoming: [], groups: [], now: 10000, age: true).lines, isEmpty);
  });
  test('drag anchors and member matches keep the original drawer answers', () {
    final old = jsonDecode(File('native/core/vectors/circle_drawer_old_dart.json').readAsStringSync()) as Map;
    const groups = ['a', 'b', 'c'];
    final moves = <int?>[];
    final drops = <String?>[];
    for (final source in [...groups, 'x']) {
      for (final (i, target) in groups.indexed) {
        for (final after in [false, true]) {
          moves.add(core.circleGroupDrop(groups: groups, source: source, target: target, after: after));
          drops.add(core.circleSpaceDrop(rows: groups, source: source, target: i, after: after));
        }
      }
    }
    expect(moves, old['moves']);
    expect(drops, old['drops']);
    const people = <core.DrawerSearch>[
      (name: 'A', me: true, here: true, owner: true, admin: false, role: null, status: '', shown: 'Online'),
      (name: 'B', me: false, here: true, owner: false, admin: true, role: 'Blue', status: 'Resting', shown: 'Resting'),
    ];
    const labels = (you: 'You', online: 'Online', owner: 'Owner', admin: 'Admin', admins: 'Admins', members: 'Members');
    expect([for (final p in people) core.drawerTerms(p, labels)], old['terms']);
    expect([
      for (final raw in ['', '  ADMins ', ' OwNer ', 'blue', 'resting', 'you', 'absent'])
        [for (final i in core.drawerMatches(term: core.drawerQuery(raw), title: 'Admins', people: people, labels: labels)) people[i].name],
    ], old['search']);
  });
  test('space history, tie breaking and call previews match the recorded screen', () {
    final old = jsonDecode(File('native/core/vectors/circle_screen_old_dart.json').readAsStringSync()) as Map;
    const rooms = <core.CircleHistory?>[
      null,
      (unread: 2, mentions: 0, at: null),
      (unread: 5, mentions: 1, at: 2),
      (unread: 1, mentions: 0, at: 2),
      (unread: 1, mentions: 0, at: 3),
    ];
    final rows = <List<Object?>>[];
    for (final voices in <List<String>>[[], ['a', 'b', 'c', 'd']]) {
      for (var n = 0; n <= rooms.length; n++) {
        final s = core.circleSummary(loading: n == 0, voices: voices, rooms: rooms.take(n).toList());
        rows.add([s.unread, s.mentioned, s.newest, s.pending, s.speakers, s.live]);
      }
    }
    expect(rows, old['summaries']);
    final speakers = <List<Object?>>[];
    for (final voice in [false, true]) {
      for (final here in [false, true]) {
        final preview = core.circleSpacePreview((
          voice: voice,
          joined: here ? ['a', 'b'] : null,
          nearby: ['b', 'c'],
          stageMe: 'x',
          gathering: false,
          historyLoading: false,
          kind: core.SpaceKind.voice,
          fileLoading: false,
          files: null,
          blend: false,
          removed: false,
        ));
        speakers.add([
          preview.people.map((p) => p.id).toList(),
          core.circleListeners([for (final p in preview.people) if (p.listener case final id?) ['x', 'b'].contains(id)]),
        ]);
      }
    }
    expect(speakers, old['speakers']);
  });
}
