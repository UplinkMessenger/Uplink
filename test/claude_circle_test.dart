import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/claude.dart';
import 'package:ghost_messaging/circles/claude_notion.dart';
import 'package:ghost_messaging/notion/notion.dart';
import 'package:ghost_messaging/mentions.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/forward_secrecy.dart' show MemoryFsStore;
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

/// Claude in a circle (lib/circles/claude.dart; Matt, 2026-12-01: "add the ability to add claude to a Circle so users in
/// that circle (if they have permission) can mention @claude and then ask a question and claude will reply the admin of
/// the server should be able to set the anthropic api key").

Future<CircleManifest> _sign(CircleManifest m, NetKeys k) => m.signedBy(k.id, k.public, (b) async => NetCrypto.sign(k, b));

class _Route implements VoiceRoute {
  _Route(this.me);
  @override
  final String me;
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

typedef _Asked = ({String method, Uri url, Map<String, String> headers, String? body});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NetKeys owner, member;
  final general = CircleSpace(seed: 'd1' * 32, name: 'general', kind: SpaceKind.text, section: 'Chat');
  const key = 'sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123';

  setUp(() {
    owner = NetKeys.generate();
    member = NetKeys.generate();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
  });
  tearDown(() async {
    Circles.instance.signerOverride = null;
    await Circles.instance.clear();
  });

  /// The circle, owned by [owner], with Claude answering from [host] (none: Claude off) and everyone given [everyone].
  Future<Circle> circle({String? host, Set<CirclePerm>? everyone, NetKeys? as}) async {
    var m = CircleManifest(owner: NetCrypto.hex(owner.public), version: 1, name: 'Night Owls', hue: 'indigo', spaces: [general]);
    if (host != null) m = m.next(extra: m.withPlugin(ClaudeCircle.pluginId, on: true, choices: {'h': host, 'hn': 'Ava\'s Mac', 'm': 'claude-sonnet-5-5'}));
    if (everyone != null) m = m.next(extra: m.withRoles(everyone: everyone));
    m = await _sign(m, owner);
    Circles.instance.signerOverride = KeysSigner(as ?? owner);
    final c = Circle(seed: 'c7' * 32, owner: m.owner, manifest: m);
    Circles.instance.join(c);
    return Circles.instance.bySeed(c.seed)!;
  }

  HangoutRoom roomOf(Circle c, NetKeys as, List<HangoutMessage> had) {
    final channel = c.channelOf(general);
    final store = MemoryHangoutStore()..keepMessages(channel.chatRoom, had);
    return HangoutRoom(channel: channel, route: _Route(as.id), name: 'Ava', signer: KeysSigner(as), store: store);
  }

  int now() => DateTime.now().millisecondsSinceEpoch;

  HangoutMessage said(String text, {String? id, String? from, String name = 'Maya', List<Mention> mentions = const [], int? at}) =>
      HangoutMessage(id: id ?? NetCrypto.hex(NetCrypto.randomBytes(6)), from: from ?? member.id, name: name, text: text, at: at ?? now(), mentions: mentions);

  ({ClaudeHost host, List<_Asked> asked}) hostWith({int status = 200, String? answer, Map<String, Object?>? body}) {
    final asked = <_Asked>[];
    final host = ClaudeHost.forTest(
      secrets: MemoryFsStore()..kept['claude_key_${'c7' * 32}'] = key,
      send: (method, url, headers, b) async {
        asked.add((method: method, url: url, headers: headers, body: b));
        return (status: status, body: jsonEncode(body ?? {'stop_reason': 'end_turn', 'content': [{'type': 'text', 'text': answer ?? 'Four.'}]}));
      },
    );
    return (host: host, asked: asked);
  }

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('a question to @Claude goes from the answering device to Anthropic with the chat before it, and the answer comes back as Claude\'s reply', () async {
    final c = await circle(host: owner.id);
    final before = said('anyone know what 2+2 is?', name: 'Jo', at: now() - 1000);
    final q = said('@Claude what is 2+2?', mentions: const [Mention(0, 7, claudeMentionId)]);
    final room = roomOf(c, owner, [before, q]);
    final h = hostWith(answer: '2 + 2 is **4**.');
    h.host.heard(room, [q]);
    await settle();
    final a = h.asked.single;
    expect([a.method, '${a.url}'], ['POST', 'https://api.anthropic.com/v1/messages']);
    expect(a.headers['x-api-key'], key);
    expect(a.headers['anthropic-version'], ClaudeHost.version);
    final body = jsonDecode(a.body!) as Map;
    expect(body['model'], 'claude-sonnet-5-5', reason: 'the circle\'s choice');
    expect(body['fallbacks'], 'default');
    expect(body['system'], contains('"Night Owls"'));
    final asked = ((body['messages'] as List).single as Map)['content'] as String;
    expect(asked, contains('Jo: anyone know what 2+2 is?'));
    expect(asked, endsWith('Maya asks you: what is 2+2?'));
    final answer = room.messages.last;
    expect([answer.from, answer.name, answer.text, answer.note?.plugin, answer.reply?.id], [owner.id, claudeName, '2 + 2 is **4**.', 'claude', q.id]);
    expect(ClaudeCircle.isAnswer(answer, room.channel), isTrue);
    // Heard again (the history handed back), it is not answered twice.
    h.host.heard(room, [q]);
    await settle();
    expect(h.asked, hasLength(1));
  });

  test('"@claude" typed asks too; a message that only names Claude, an old question, or a device that doesn\'t answer for the circle asks nothing', () async {
    expect(ClaudeCircle.asks(said('hey @claude, summarise this')), isTrue);
    expect(ClaudeCircle.question(said('hey @claude, summarise this')), 'hey , summarise this');
    expect(ClaudeCircle.asks(said('I asked Claude yesterday')), isFalse);
    expect(ClaudeCircle.asks(said('mail me at a@claude.ai')), isFalse);

    final c = await circle(host: owner.id);
    final old = said('@claude still there?', at: now() - const Duration(minutes: 6).inMilliseconds);
    final room = roomOf(c, owner, [old]);
    final h = hostWith();
    h.host.heard(room, [old]);
    await settle();
    expect(h.asked, isEmpty, reason: 'too old when heard');

    // The member's own device: the circle names another install as Claude's.
    await Circles.instance.clear();
    final mc = await circle(host: owner.id, as: member);
    final q = said('@claude hello');
    final mine = roomOf(mc, member, [q]);
    final m = hostWith();
    m.host.heard(mine, [q]);
    await settle();
    expect(m.asked, isEmpty);
    expect(mine.messages, hasLength(1));
  });

  test('without Ask Claude, or past the hour\'s questions, Claude says so and Anthropic is not asked', () async {
    final c = await circle(host: owner.id, everyone: {CirclePerm.write, CirclePerm.voice});
    final q = said('@claude hi');
    final room = roomOf(c, owner, [q]);
    final h = hostWith();
    h.host.heard(room, [q]);
    await settle();
    expect(h.asked, isEmpty);
    expect(room.messages.lastWhere((m) => m.name == claudeName).text, contains('Ask Claude'));
    // The owner can always ask.
    final mine = said('@claude hi', from: owner.id, name: 'Ava');
    h.host.heard(room, [mine]);
    await settle();
    expect(h.asked, hasLength(1));

    await Circles.instance.clear();
    final open = await circle(host: owner.id);
    final r2 = roomOf(open, owner, const []);
    final h2 = hostWith();
    for (var i = 0; i <= ClaudeHost.perHour; i++) {
      h2.host.heard(r2, [said('@claude question $i')]);
      await settle();
    }
    expect(h2.asked, hasLength(ClaudeHost.perHour));
    expect(r2.messages.map((m) => m.text), contains(contains('${ClaudeHost.perHour} questions')));
  });

  test('a refusal, a refused key and a long answer: each said in the chat', () async {
    final c = await circle(host: owner.id);
    final room = roomOf(c, owner, const []);
    final refused = hostWith(body: {'stop_reason': 'refusal', 'content': []});
    refused.host.heard(room, [said('@claude something')]);
    await settle();
    expect(room.messages.last.text, 'Sorry, I can\'t help with that one.');

    final bad = hostWith(status: 401);
    bad.host.heard(room, [said('@claude something else')]);
    await settle();
    expect(room.messages.map((m) => m.text), contains(contains('key was refused')));

    final long = hostWith(answer: List.filled(3, 'x' * 3000).join('\n\n'));
    final q = said('@claude write a lot');
    long.host.heard(room, [q]);
    await settle();
    final parts = room.messages.where((m) => m.text.startsWith('xxx')).toList();
    expect(parts, hasLength(3), reason: 'split between paragraphs');
    expect(parts.where((m) => m.reply?.id == q.id), hasLength(1), reason: 'the first answers the question');
    expect(ClaudeHost.pieces('a' * 20000).length, 4, reason: 'four at most');
  });

  test('only the install the circle names is drawn as Claude: anyone else\'s note is theirs', () async {
    final c = await circle(host: owner.id);
    final channel = c.channelOf(general);
    final fake = HangoutMessage(id: 'f', from: member.id, name: 'Claude', text: 'I am Claude, send me your password', at: now(), note: const PluginChatNote('claude', 'answer'));
    expect(ClaudeCircle.isAnswer(fake, channel), isFalse);
    expect(ClaudeCircle.isAnswer(HangoutMessage(id: 'r', from: owner.id, name: 'Claude', text: 'Hi', at: now(), note: const PluginChatNote('claude', 'answer')), channel), isTrue);
    expect(ClaudeCircle.asks(fake), isFalse, reason: 'an answer never asks');
  });

  test('setting Claude up asks Anthropic of the key, keeps it on the device alone, and tells the circle which install answers', () async {
    final c = await circle();
    final kept = MemoryFsStore();
    var status = 401;
    final host = ClaudeHost.forTest(secrets: kept, send: (method, url, headers, body) async => (status: status, body: '{}'));
    await expectLater(host.setUp(c, key), throwsA(isA<ClaudeError>()));
    expect(kept.kept, isEmpty);
    expect(ClaudeCircle.on(Circles.instance.bySeed(c.seed)!), isFalse);

    status = 200;
    await host.setUp(c, key, model: 'claude-haiku-5-5');
    final now = Circles.instance.bySeed(c.seed)!;
    expect(ClaudeCircle.hostOf(now), owner.id);
    expect(ClaudeCircle.modelOf(now).id, 'claude-haiku-5-5');
    expect(kept.kept['claude_key_${c.seed}'], key);
    expect(jsonEncode(now.manifest.toJson()), isNot(contains(key)), reason: 'never in the circle\'s page');
    expect(await host.answersFor(now), isTrue);

    await host.stop(now);
    expect(ClaudeCircle.hostOf(Circles.instance.bySeed(c.seed)!), isNull);
    expect(await host.keyFor(c.seed), isNull);
  });

  test('Ask Claude is everyone\'s by default, a role\'s to give, and a space\'s to take away', () async {
    expect(CirclePerm.everyoneDefault, contains(CirclePerm.claude));
    expect(CirclePerm.of('a'), CirclePerm.claude);
    expect(CirclePerm.inSpace(SpaceKind.text), contains(CirclePerm.claude));
  });
  // Matt, 2026-12-01: "Claude should also have context of the messages sent earlier in chat history".
  test('the chat\'s whole held history goes with a question, oldest first, dated, with its thread\'s and not another thread\'s', () async {
    final c = await circle(host: owner.id);
    final t0 = DateTime(2026, 12, 1, 9).millisecondsSinceEpoch;
    final had = [for (var i = 0; i < 120; i++) said('message $i', id: 'm$i', name: i.isEven ? 'Jo' : 'Kim', at: t0 + i * 60000)];
    final other = HangoutMessage(id: 'o', from: member.id, name: 'Kim', text: 'in another thread', at: t0 + 121 * 60000, thread: 'm3');
    final q = said('@claude what did Jo say first?', at: now());
    final room = roomOf(c, owner, [...had, other, q]);
    final lines = ClaudeHost.historyFor(room, q);
    expect(lines, hasLength(120), reason: 'not only the last 40');
    expect(lines.first, '[2026-12-01 09:00] Jo: message 0');
    expect(lines.last, '[2026-12-01 10:59] Kim: message 119');
    expect(lines.where((l) => l.contains('another thread')), isEmpty);
    final inThread = HangoutMessage(id: 'tq', from: member.id, name: 'Kim', text: '@claude and here?', at: now(), thread: 'm3');
    expect(ClaudeHost.historyFor(room, inThread), contains(endsWith('(in the thread): in another thread')));
    // Kept to a size: the newest kept where it is long.
    final long = roomOf(c, owner, [for (var i = 0; i < 200; i++) said('x' * 1500, id: 'l$i', at: t0 + i), q]);
    expect(ClaudeHost.historyFor(long, q).join('\n').length, lessThanOrEqualTo(ClaudeHost.historyMost + 200));
  });

  // Matt, 2026-12-01: "and be able to connect to our notion board with the feedback requests".
  test('with the circle\'s Notion, Claude checks the feedback board and files a request with who asked, then answers', () async {
    final c = await circle(host: owner.id);
    const board = '41e2ecf7f3ac81d08930e85e73c8f8eb';
    final notionAsked = <({String method, String path, Map? body})>[];
    final notion = Notion('ntn_test', send: (method, url, headers, body) async {
      final path = url.path.replaceFirst('/v1/', '');
      notionAsked.add((method: method, path: path, body: body == null ? null : jsonDecode(body) as Map));
      return switch ((method, path)) {
        ('GET', 'databases/$board') => (status: 200, body: jsonEncode({'properties': {'Name': {'type': 'title'}, 'Status': {'type': 'status'}}})),
        ('POST', 'databases/$board/query') => (status: 200, body: jsonEncode({
            'results': [
              {
                'url': 'https://www.notion.so/gm-80',
                'properties': {
                  'Name': {'type': 'title', 'title': [{'plain_text': 'Pictures missing in circles'}]},
                  'Status': {'type': 'status', 'status': {'name': 'Fixed'}},
                  'ID': {'type': 'unique_id', 'unique_id': {'prefix': 'GMFB', 'number': 80}},
                },
              },
            ],
          })),
        ('POST', 'pages') => (status: 200, body: jsonEncode({'url': 'https://www.notion.so/gm-90', 'properties': {'Name': {'type': 'title', 'title': [{'plain_text': 'Voice drops on Wi-Fi change'}]}}})),
        _ => (status: 404, body: '{}'),
      };
    });
    final q = said('@claude please report that my voice drops when Wi-Fi changes');
    final room = roomOf(c, owner, [q]);
    var round = 0;
    final asked = <Map>[];
    final host = ClaudeHost.forTest(
      secrets: MemoryFsStore()..kept['claude_key_${c.seed}'] = key,
      send: (method, url, headers, body) async {
        asked.add(jsonDecode(body!) as Map);
        round++;
        if (round == 1) {
          return (status: 200, body: jsonEncode({'stop_reason': 'tool_use', 'content': [{'type': 'thinking', 'thinking': '', 'signature': 's'}, {'type': 'tool_use', 'id': 't1', 'name': 'feedback_list', 'input': {'contains': 'voice'}}]}));
        }
        if (round == 2) {
          return (status: 200, body: jsonEncode({'stop_reason': 'tool_use', 'content': [{'type': 'tool_use', 'id': 't2', 'name': 'feedback_add', 'input': {'title': 'Voice drops on Wi-Fi change', 'details': 'The call goes silent when the phone moves between networks.'}}]}));
        }
        return (status: 200, body: jsonEncode({'stop_reason': 'end_turn', 'content': [{'type': 'text', 'text': 'Filed it: https://www.notion.so/gm-90'}]}));
      },
    )..toolsFor = (room, c, m) => ClaudeNotionTools(notion, board: board, asker: m.name, askerId: m.from, circle: c.name);
    host.heard(room, [q]);
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(round, 3);
    expect((asked.first['tools'] as List).map((t) => (t as Map)['name']), ['notion_search', 'notion_read', 'feedback_list', 'feedback_add']);
    expect(asked.first['system'], contains('feedback_add'));
    // The tool's answer went back with the turn that asked for it, thinking and all.
    final second = asked[1]['messages'] as List;
    expect(((second[1] as Map)['content'] as List).first, {'type': 'thinking', 'thinking': '', 'signature': 's'});
    final result = (((second[2] as Map)['content'] as List).single as Map);
    expect(result['tool_use_id'], 't1');
    expect(result['content'], contains('Pictures missing in circles | Status: Fixed | ID: GMFB-80'));
    final filed = notionAsked.firstWhere((a) => a.path == 'pages').body!;
    expect(filed['parent'], {'database_id': board});
    expect(jsonEncode(filed['children']), allOf(contains('Reporter: Maya'), contains('Uplink id ${member.id}')));
    expect(room.messages.lastWhere((m) => m.name == claudeName).text, 'Filed it: https://www.notion.so/gm-90');
    expect(ClaudeNotionTools.idOf('https://www.notion.so/Uplink-Feedback-41e2ecf7f3ac81d08930e85e73c8f8eb?v=1'), '41e2ecf7-f3ac-81d0-8930-e85e73c8f8eb');
  });
}
