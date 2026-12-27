// A loaded machine takes its time over sixty signed spaces.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart' show Account;
import 'package:ghost_messaging/agents/agents.dart';
import 'package:ghost_messaging/api/api.dart';
import 'package:ghost_messaging/api/methods.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/github/github.dart';
import 'package:ghost_messaging/github/link.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:uplink_core/uplink_core.dart' show apiResult, apiRoute;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/sms.dart' show Attachment;
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/chat/chat_rows.dart';
import 'package:ghost_messaging/ui/chat/chat_text_file.dart';
import 'package:ghost_messaging/ui/work/work_card.dart';
import 'package:ghost_messaging/ui/work/work_source.dart';
import 'package:ghost_messaging/ui/work/work_watch.dart';
import 'package:ghost_messaging/work/work_link.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart';
import 'package:ghost_messaging/ui/chat/text_attachment.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_notes/uplink_notes.dart' show MarkdownView;

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/space_store.dart';

/// The sixth performance audit, batch "cards": an agent's poll of every space it may read (cards1: lib/agents,
/// lib/api/methods.dart), the first frame of a text file's and a GitHub link's card when its row comes back (cards2:
/// lib/ui/chat/chat_text_file.dart, lib/ui/work/work_card.dart) and what the GitHub cards ask GitHub (cards3:
/// lib/github/github.dart). Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`. Counts are exact; the one
/// line that says "noisy timing" is a timing on a busy machine and only says roughly.
void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|${number is int ? number : double.parse(number.toStringAsFixed(3))}|$unit');
}

// --- cards1: agents -------------------------------------------------------------------------------------------------

/// A room on no relay: it is read here, and what is said in it goes nowhere.
class _NoRoute implements VoiceRoute {
  _NoRoute(this.me);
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

/// Agents that speak in rooms on no relay, under the app's own rules for them.
class _Speaker implements AgentSpeaker {
  _Speaker(this.circles);
  final Circles circles;
  final opened = <String, HangoutRoom>{};

  @override
  Future<HangoutRoom?> roomFor(VoiceChannel channel, {required NetKeys keys, required String displayName}) async {
    final key = '${keys.id}:${channel.seed}';
    if (opened[key] case final room?) return room;
    final room = opened[key] = HangoutRoom(channel: channel, route: _NoRoute(keys.id), name: displayName, signer: KeysSigner(keys), store: MemoryHangoutStore(), bare: true);
    wireAgentRoomPolicies(room, circles: circles);
    await room.open();
    return room;
  }

  @override
  Future<void> stopAgent(String agentId) async {}

  @override
  Future<void> stopAll() async {
    for (final room in opened.values) {
      await room.close();
    }
    opened.clear();
  }
}

/// A handle worked out here, so that what the test compares with is neither counted nor kept by the app.
String _handle(String of, String seed) => NetCrypto.hex(NetCrypto.sha256(utf8.encode('uplink-agent-$of-id v1|$seed'))).substring(0, 32);

const _t0 = 1764000000000;

/// A member, the circles they are in with what was said there, and an agent of theirs.
class _Member {
  _Member() : keys = NetKeys.generate() {
    circles = Circles.forTest(signer: KeysSigner(keys));
    speaker = _Speaker(circles);
    mgr = AgentsManager.forTest(speaker: speaker, circles: circles, roomLookup: (channel) => rooms[channel.seed], now: () => now);
    addTearDown(speaker.stopAll);
  }

  final NetKeys keys;
  late final Circles circles;
  late final _Speaker speaker;
  late final AgentsManager mgr;
  final rooms = <String, HangoutRoom>{};
  final app = AppState();
  DateTime now = DateTime.now();
  late LocalAgentRecord agent;

  Future<void> begin({Duration? ttl}) async {
    await mgr.start(app);
    agent = await mgr.create(name: 'Reader', kind: 'claude', signer: KeysSigner(keys), principalName: 'Sara', ttl: ttl);
  }

  Future<Circle> circle(String name, List<CircleSpace> spaces, {NetKeys? owner, Map<String, Object?> extra = const {}}) async {
    final by = owner ?? keys;
    final manifest = await CircleManifest(owner: NetCrypto.hex(by.public), version: 1, name: name, spaces: spaces, extra: extra)
        .signedBy(by.id, by.public, (bytes) async => NetCrypto.sign(by, bytes));
    final circle = Circle(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), owner: manifest.owner, manifest: manifest, mine: owner == null);
    circles.all = [...circles.all, circle];
    return circle;
  }

  /// [texts] said in [space], a second apart.
  Future<void> say(Circle circle, CircleSpace space, int count, {int from = _t0, String by = 'maya'}) async {
    final channel = circle.channelOf(space);
    final room = rooms[space.seed] ??= HangoutRoom(channel: channel, route: _NoRoute(keys.id), name: 'Sara', signer: KeysSigner(keys), store: MemoryHangoutStore());
    for (var i = 0; i < count; i++) {
      await room.says(
        HangoutMessage(id: '${space.name}-${by == 'maya' ? '' : 'own-'}${from + i * 1000}'.replaceAll(' ', ''), from: by, name: 'Maya', text: 'Message $i in ${space.name}', at: from + i * 1000),
      );
    }
  }

  /// Use the gateway's checked arguments and defaults before reading authorized
  /// rows. The core then orders the page and supplies the cursor and hasMore.
  Future<Object?> ask(String method, [Map<String, Object?> p = const {}]) async {
    final host = agentApiMethods(manager: mgr).firstWhere((m) => m.name == method);
    final request = apiRoute(
      verb: 'POST',
      path: '/api',
      body: jsonEncode({'method': method, 'params': p}),
      registry: jsonEncode([host.toJson()]),
      agent: true,
    );
    expect(request.answer, isNull, reason: 'The authenticated request must reach the device');
    final raw = await host.run({...jsonDecodeObject(request.params), Api.authenticatedAgentParam: agent});
    return jsonDecode(apiResult(method: request.method, params: request.params, raw: jsonEncode(jsonSafe(raw))));
  }

  /// What was said in [space], as the API gives it. Worked out from the rooms here, with nothing of the manager's.
  List<Map<String, Object?>> _said(CircleSpace space, int after, String? afterId, int most, bool excludeSelf) => [
        for (final m in (rooms[space.seed]?.messages ?? const <HangoutMessage>[])
            .where((m) => !excludeSelf || m.from != agent.id)
            .where((m) => m.at > after || (m.at == after && (afterId ?? '').isNotEmpty && m.id.compareTo(afterId!) > 0))
            .take(most))
          {'id': m.id, 'from': m.from, 'name': m.name, 'text': m.text, 'at': m.at},
      ];

  /// What a poll is to answer where the agent may read [open] and nothing else.
  Map<String, Object?> polled(List<(Circle, CircleSpace)> open, {int after = 0, String? afterId, int limit = 50, bool excludeSelf = true}) {
    final all = [
      for (final (circle, space) in open)
        for (final m in _said(space, after, afterId, limit + 1, excludeSelf))
          {'circleId': _handle('circle', circle.seed), 'circleName': circle.name, 'spaceId': _handle('space', space.seed), 'spaceName': space.name, 'mode': space.agentMode.name, ...m},
    ]..sort((a, b) {
        final byTime = (a['at'] as int).compareTo(b['at'] as int);
        return byTime != 0 ? byTime : (a['id'] as String).compareTo(b['id'] as String);
      });
    final page = all.take(limit).toList();
    return {'cursor': page.isEmpty ? after : page.last['at'], 'cursorId': page.isEmpty ? afterId : page.last['id'], 'hasMore': all.length > limit, 'messages': page};
  }
}

CircleSpace _text(String name, int order, {Map<String, Object?> extra = const {}}) => CircleSpace.make(name, kind: SpaceKind.text, order: order, extra: extra);

/// [circles] circles of [spaces] spaces anyone's agents may read, three messages in each.
Future<(_Member, List<(Circle, CircleSpace)>)> _member({int circles = 10, int spaces = 6}) async {
  final m = _Member();
  final open = <(Circle, CircleSpace)>[];
  for (var c = 0; c < circles; c++) {
    final list = [for (var s = 0; s < spaces; s++) _text('Space $c.$s', s)];
    final circle = await m.circle('Circle $c', list);
    for (final space in list) {
      // Some at the very same moment in several spaces, so that the page falls back on the ids.
      await m.say(circle, space, 3, from: _t0 + (c % 3) * 1000);
      open.add((circle, space));
    }
  }
  await m.begin();
  return (m, open);
}

/// The walks over the circles and the handles worked out while [run] went.
Future<(int walks, int handles)> _cost(Future<void> Function() run) async {
  final walks = AgentsManager.debugWalks, handles = AgentDelegation.debugHandles;
  await run();
  return (AgentsManager.debugWalks - walks, AgentDelegation.debugHandles - handles);
}

// --- cards2: a row that comes back ------------------------------------------------------------------------------------

const _row = ValueKey('the row');

/// [row] on a screen, settled. What this gives takes the row away and brings it back, as a chat's list does with one
/// scrolled off the screen and on again, and draws one frame of it.
Future<Future<void> Function()> _shown(WidgetTester tester, Widget Function() row, {Size size = const Size(412, 892)}) async {
  final on = ValueNotifier(true);
  addTearDown(on.dispose);
  await pumpScreen(
    tester,
    await loadSheet(tester),
    Align(
      alignment: Alignment.topLeft,
      child: ValueListenableBuilder(valueListenable: on, builder: (context, on, _) => on ? KeyedSubtree(key: _row, child: row()) : const SizedBox()),
    ),
    AppState(),
    size: size,
  );
  return () async {
    on.value = false;
    await tester.pump();
    expect(find.byKey(_row), findsNothing);
    on.value = true;
    await tester.pump();
  };
}

double _height(WidgetTester tester) => tester.getSize(find.byKey(_row)).height;

/// A space's files held as a browser holds them, counting how often one is asked for.
class _Files extends Fake implements FilesStore {
  _Files(this.url);
  String? url;
  int reads = 0;

  @override
  bool get browser => true;

  @override
  String? cached(SpaceFile f) => null;

  @override
  Future<String> fetch(VoiceChannel c, SpaceFile f) async {
    reads++;
    return url ?? (throw const FileSystemException());
  }
}

String _hold(List<int> bytes) {
  final url = (HeldFiles.sink()..add(Uint8List.fromList(bytes))).finish('text/plain');
  addTearDown(() => HeldFiles.release(url));
  return url;
}

final _lounge = VoiceChannel.make('Lounge', owner: NetCrypto.hex(NetKeys.generate().public));

const _notes = '# Weekend in Maine\n\nMeet at **the dock** at 9 am.\n\n- Pack a lunch\n- Bring binoculars\n- Check the tide chart\n- Charge the camera\n';

/// A network signed in to, with one file.
class _Net extends InboxNetwork {
  _Net(this.path);
  final String path;
  int asked = 0, exits = 0;
  @override
  InboxState state = InboxState.ready;
  @override
  String get id => 'mastodon';
  @override
  String get name => 'Mastodon';
  @override
  String? get error => null;
  @override
  String? get account => 'maya';
  @override
  List<InboxChat> get chats => const [];
  @override
  List<InboxMessage> messagesOf(String chatId) => const [];
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<String?> fileOf(int fileId) async {
    asked++;
    return path;
  }

  @override
  Future<void> signOut() async {
    exits++;
    state = InboxState.signedOut;
  }
}

/// A message with one file in a space's chat, as the chat draws it.
Widget _fileRow(FilesStore files, {String id = 'notes', String name = 'notes.md', String mime = 'text/markdown', int size = _notes.length}) => SpaceChatFiles(
      channel: _lounge,
      message: HangoutMessage(id: 'msg-$id', from: 'maya', name: 'Maya', text: '', at: 0, files: [
        SpaceFile(id: id, name: name, size: size, mime: mime, sha: '', key: Uint8List(32), prefix: Uint8List(8), by: 'maya', byName: 'Maya', at: 0),
      ]),
      maxWidth: 242,
      ground: const Color(0xFFFFFFFF),
      ink: const Color(0xFF000000),
      store: files,
    );

// --- cards2 and cards3: GitHub ----------------------------------------------------------------------------------------

const _url = 'https://github.com/octo/client';
const _work = 'github_pat_work', _home = 'github_pat_home';
const _repo = {
  'private': true,
  'description': 'Desktop client for the team',
  'language': 'Dart',
  'stargazers_count': 24,
  'forks_count': 3,
  'default_branch': 'main',
  'updated_at': '2026-10-05T03:20:00Z',
};
final _public = {..._repo, 'private': false};
const _pull = {
  'title': 'Keep drafts when switching rooms',
  'body': 'Restore unsent text after navigation.',
  'state': 'closed',
  'merged': true,
  'comments': 2,
  'user': {'login': 'dev'},
  'additions': 17,
  'deletions': 5,
};
const GitHubResponse _missing = (status: 404, data: {});

/// The card of the pull request, in the look that has everything in view.
Widget _gitHubCard(GitHub github) => WorkCard(entry: WorkEntry(WorkLink.parse('$_url/pull/12')!, from: GitHubWork(github)));

GitHubLink _link(String after) => GitHubLink.parse('$_url$after')!;
GitHubResponse _ok(Map data) => (status: 200, data: data);

/// The [n]th pull request, titled by its number, so that no two cards are the same.
Map _pullOf(String path) => {..._pull, 'title': 'Pull ${path.split('/').last}'};

/// GitHub, answering from here and keeping what it was asked, by whom.
class _GitHubApi {
  _GitHubApi([this.respond]);
  final calls = <(String, String?)>[];
  Future<GitHubResponse> Function(String path, String? token)? respond;
  String? _saved;

  int asked(String path) => calls.where((c) => c.$1 == path).length;

  GitHub client() => GitHub(
        read: () async => _saved,
        write: (value) async => _saved = value,
        send: (uri, token, form) async {
          if (uri.path == '/user') return _ok({'login': token == _work ? 'work' : 'home', 'id': token == _work ? 1 : 2});
          calls.add((uri.path, token));
          return respond!(uri.path, token);
        },
      );
}

/// What a card says, to compare one with another.
List<Object> _says(GitHubPreview p) => [p.title, p.summary, p.visibility, p.state, ...p.facts];

/// Every client the app makes goes to [port] here, on a plain connection, whatever host it is for.
class _LocalOnly extends HttpOverrides {
  _LocalOnly(this.port);
  final int port;
  int clients = 0, connections = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    clients++;
    return super.createHttpClient(context)
      ..connectionFactory = (uri, host, asked) {
        connections++;
        return Socket.startConnect(InternetAddress.loopbackIPv4, port);
      };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => ListPhone([]).install());

  group('cards1: an agent polls', () {
    test('every space of ten circles of six', () async {
      final (m, open) = await _member();
      late Object? answer;
      final (walks, first) = await _cost(() async => answer = await m.ask('agent.spaces.poll', {'after': 0, 'limit': 200}));
      expect(jsonEncode(answer), jsonEncode(m.polled(open, limit: 200)));
      expect((answer as Map)['messages'], hasLength(180));
      perf('cards1', 'walks over all circles and what the member may do there, one poll of 60 spaces', walks, 'walks');
      perf('cards1', 'space and circle handles hashed, first poll of 60 spaces', first, 'handles');
      expect(walks, 1);
      expect(first, 70, reason: 'one for each space and circle');

      final cursor = {'after': (answer as Map)['cursor'], 'afterId': (answer as Map)['cursorId']};
      final (_, later) = await _cost(() async => answer = await m.ask('agent.spaces.poll', cursor));
      expect(jsonEncode(answer), jsonEncode(m.polled(open, after: cursor['after'] as int, afterId: cursor['afterId'] as String)));
      perf('cards1', 'space and circle handles hashed, each later poll of 60 spaces', later, 'handles');
      expect(later, 0);

      // In pages, as a waiting agent reads a burst: each page is what is owed, and together they are everything once.
      final read = <Object?>[];
      Map<String, Object?> at = {'after': 0};
      while (true) {
        final page = await m.ask('agent.spaces.poll', {...at, 'limit': 7}) as Map;
        expect(jsonEncode(page), jsonEncode(m.polled(open, after: at['after'] as int, afterId: at['afterId'] as String?, limit: 7)));
        read.addAll([for (final x in page['messages'] as List) (x as Map)['id']]);
        if (page['hasMore'] != true) break;
        at = {'after': page['cursor'], 'afterId': page['cursorId']};
      }
      expect(read, hasLength(180));
      expect(read.toSet(), hasLength(180));

      final took = <int>[];
      for (var i = 0; i < 9; i++) {
        final clock = Stopwatch()..start();
        await m.ask('agent.spaces.poll', cursor);
        took.add(clock.elapsedMicroseconds);
      }
      perf('cards1', 'one later poll of 60 spaces, in one unbroken run (noisy timing, median of 9)', (took..sort())[4] / 1000, 'ms');
    });

    test('by handles that are what they always were', () {
      final seed = NetCrypto.hex(NetCrypto.randomBytes(32));
      for (var i = 0; i < 2; i++) {
        expect(AgentDelegation.circleHandle(seed), _handle('circle', seed));
        expect(AgentDelegation.spaceHandle(seed), _handle('space', seed), reason: 'a space is never taken for a circle of its seed');
      }
    });

    test('one space, or reads its messages', () async {
      final (m, open) = await _member();
      final (circle, space) = open[29];
      final id = _handle('space', space.seed);
      late Object? answer;
      final (polls, _) = await _cost(() async => answer = await m.ask('agent.spaces.poll', {'spaceId': id}));
      expect(jsonEncode(answer), jsonEncode(m.polled([(circle, space)])));
      perf('cards1', 'walks over all circles, a poll of one space', polls, 'walks');
      expect(polls, 1);
      final (reads, _) = await _cost(() async => answer = await m.ask('agent.spaces.messages', {'spaceId': id, 'circleId': _handle('circle', circle.seed), 'limit': 2}));
      expect((answer as List).map((x) => (x as Map)['id']), [for (final x in m.rooms[space.seed]!.messages.skip(1)) x.id]);
      perf('cards1', "walks over all circles, reading one space's messages", reads, 'walks');
      expect(reads, 1);
      await expectLater(m.ask('agent.spaces.messages', {'spaceId': 'f' * 32}), throwsA(isA<ApiError>()));
      await expectLater(m.ask('agent.spaces.poll', {'spaceId': 'f' * 32}), throwsA(isA<ApiError>()));
    });

    test('only what it may read, as that is when it asks', () async {
      final m = _Member();
      final other = NetKeys.generate();
      final mixed = _text('Team', 0), agents = _text('Agents', 1, extra: {'agm': SpaceAgentMode.agents.wire}), human = _text('Humans', 2, extra: {'agm': SpaceAgentMode.human.wire});
      final news = _text('News', 3, extra: {'rdo': true}), docs = CircleSpace.make('Docs', kind: SpaceKind.files, order: 4);
      final home = await m.circle('Home', [mixed, agents, human, news, docs]);
      final guest = _text('Guests', 0), theirs = await m.circle('Theirs', [guest], owner: other);
      // Everyone there may do all but have agents write for them.
      final shy = _text('No agents', 0);
      final noAgents = await m.circle('Shy', [shy], owner: other, extra: {'re': [for (final p in CircleManifest(owner: '', name: 'Shy').everyone) if (p != CirclePerm.delegate) p.wire]});
      final dear = _text('Paid', 0), paid = await m.circle('Paid', [dear], extra: {'pay': {'cents': 500}});
      final gone = _text('Gone', 0), out = await m.circle('Out', [gone], owner: other, extra: {'rm': [m.keys.id]});
      for (final (circle, space) in [(home, mixed), (home, agents), (home, human), (home, news), (home, docs), (theirs, guest), (noAgents, shy), (paid, dear), (out, gone)]) {
        await m.say(circle, space, 2);
      }
      await m.begin(ttl: const Duration(hours: 1));
      Future<void> gives(List<(Circle, CircleSpace)> open) async {
        expect(jsonEncode(await m.ask('agent.spaces.poll')), jsonEncode(m.polled(open)));
        for (final (circle, space) in [(home, mixed), (home, human), (theirs, guest), (noAgents, shy), (paid, dear), (out, gone)]) {
          final read = m.ask('agent.spaces.messages', {'spaceId': _handle('space', space.seed), 'circleId': _handle('circle', circle.seed)});
          if (open.any((o) => o.$2.seed == space.seed)) {
            expect(await read, hasLength(m.rooms[space.seed]!.messages.length));
          } else {
            await expectLater(read, throwsA(isA<ApiError>()));
          }
        }
      }

      await gives([(home, mixed), (home, agents), (theirs, guest)]);

      // Each change is there at the next question: a message, a space made for people alone, a circle left, one joined.
      await m.say(home, mixed, 1, from: _t0 + 9000);
      await m.say(home, mixed, 1, from: _t0 + 9500, by: m.agent.id);
      await gives([(home, mixed), (home, agents), (theirs, guest)]);
      expect(jsonEncode(await m.ask('agent.spaces.poll', {'excludeSelf': false})), jsonEncode(m.polled([(home, mixed), (home, agents), (theirs, guest)], excludeSelf: false)));
      final closed = home.copyWith(
          manifest: await home.manifest.next(spaces: [mixed, agents.copyWith(extra: human.extra), human, news, docs]).signedBy(m.keys.id, m.keys.public, (b) async => NetCrypto.sign(m.keys, b)));
      m.circles.all = [closed, noAgents, paid, out];
      await gives([(closed, mixed)]);
      final late = _text('Late', 0);
      final joined = await m.circle('Joined', [late], owner: other);
      await m.say(joined, late, 2, from: _t0 + 500);
      await gives([(closed, mixed), (joined, late)]);

      // And the agent's own standing: past its time, then in time again, then revoked while its call was under way.
      final then = m.now;
      m.now = then.add(const Duration(hours: 2));
      await gives([]);
      m.now = then;
      await gives([(closed, mixed), (joined, late)]);
      await m.mgr.revoke(m.agent.id);
      await gives([]);
    });

    test('and posts: the app is not drawn again for when it last did', () async {
      final (m, open) = await _member(circles: 1, spaces: 1);
      var app = 0, agents = 0;
      m.app.addListener(() => app++);
      m.mgr.addListener(() => agents++);
      final sent = await m.ask('agent.spaces.send', {'spaceId': _handle('space', open.single.$2.seed), 'text': 'Done.'}) as Map;
      expect(sent['text'], 'Done.');
      expect((sent['agent'] as Map)['verified'], isTrue);
      perf('cards1', "times the whole app is told to draw again for one message an agent posts", app, 'times');
      expect(app, 0);
      expect(agents, 1, reason: 'the Agents page listens to the manager itself');
      final kept = (jsonDecode(m.app.choice('agents_records_v2', '')) as List).single as Map;
      expect(kept['lu'], m.now.millisecondsSinceEpoch);
      expect(jsonEncode(kept), jsonEncode(m.mgr.all.single.toMetadataJson()));

      // How many agents there are is drawn in Settings from the app's choices: that is still told.
      app = 0;
      final second = await m.mgr.create(name: 'Second', signer: KeysSigner(m.keys), principalName: 'Sara');
      expect(app, 1);
      await m.mgr.revoke(second.id);
      expect(app, 3, reason: 'its record and its revocation');
      await m.mgr.removeRecord(second.id);
      expect(app, 4);
    });
  });

  group('cards2: a card whose row comes back', () {
    testWidgets("a text file's, ten times", (tester) async {
      final files = _Files(_hold(utf8.encode(_notes)));
      final again = await _shown(tester, () => _fileRow(files));
      final settled = _height(tester);
      expect(find.byType(MarkdownView), findsOneWidget);
      var grew = 0.0, bare = 0;
      for (var i = 1; i < 10; i++) {
        await again();
        grew = settled - _height(tester);
        if (find.byType(MarkdownView).evaluate().isEmpty) bare++;
        await settle(tester);
        expect(_height(tester), settled);
        expect(find.byType(MarkdownView), findsOneWidget);
      }
      perf('cards2', "times a text file's card came back without its preview in the first frame, of 9", bare, 'times');
      perf('cards2', "how much a text file's row grew after its first frame, each time it came back", grew, 'px');
      perf('cards2', 'times the file was asked for and opened, the row shown ten times', files.reads, 'times');
      expect([bare, grew, files.reads], [0, 0, 1]);
    });

    // What is kept, and what never may be: every way a preview gets in or out of what the rows look in.

    Widget Function() note(_Files files, {String id = 'a', String name = 'todo.txt', int size = 4}) => () => _fileRow(files, id: id, name: name, mime: 'text/plain', size: size);
    _Files holding(String words) => _Files(_hold(utf8.encode(words)));

    testWidgets("a text file's is never another's of its name and size", (tester) async {
      final here = holding('mine'), there = holding('ours');
      var row = note(here);
      final again = await _shown(tester, () => row());
      expect(find.text('mine'), findsOneWidget);
      here.url = _hold(utf8.encode('next'));
      for (final (other, words) in [(note(here, id: 'b'), 'next'), (note(there), 'ours'), (note(here, name: 'list.txt'), 'next'), (note(here, size: 5), 'next')]) {
        row = other;
        await again();
        expect(find.text('mine'), findsNothing);
        expect(find.text(words), findsNothing);
        await settle(tester);
        expect(find.text(words), findsOneWidget);
      }
      row = note(here);
      await again();
      expect(find.text('mine'), findsOneWidget, reason: 'the first one is still kept, under its own');
    });

    testWidgets('a text file that could not be had is looked for again, and one that says nothing is not', (tester) async {
      final late = _Files(null);
      var row = note(late, id: 'late');
      final again = await _shown(tester, () => row());
      await again();
      await settle(tester);
      expect(late.reads, 2);
      late.url = _hold(utf8.encode('here'));
      await again();
      await settle(tester);
      expect(find.text('here'), findsOneWidget);
      await again();
      expect(find.text('here'), findsOneWidget);
      expect(late.reads, 3);

      for (final bytes in [<int>[], [0x68, 0, 0x69], [0xff, 0xfe, 0x41]]) {
        final nothing = _Files(_hold(bytes));
        row = note(nothing, id: 'nothing');
        for (var i = 0; i < 3; i++) {
          await again();
          await settle(tester);
          expect(find.descendant(of: find.byKey(_row), matching: find.byType(Text)), findsNWidgets(2), reason: 'its name and its size');
        }
        expect(nothing.reads, 1);
      }
    });

    testWidgets('a large file is not fetched for its preview, which comes once the file is here', (tester) async {
      var asked = 0;
      String? local;
      final again = await _shown(
          tester,
          () => ChatTextFile(
              key: const ValueKey('large'), name: 'log.txt', kind: ChatTextKind.text, size: 1 << 20, held: true, local: local, resolve: () async {
                asked++;
                return null;
              }));
      await again();
      await settle(tester);
      expect(asked, 0);
      local = _hold(utf8.encode('line one'));
      await again();
      await settle(tester);
      expect(find.text('line one'), findsOneWidget);
      await again();
      expect(find.text('line one'), findsOneWidget);
      // Let go of on this device: it has no preview until it is here again, as before one was kept.
      local = null;
      await again();
      expect(find.text('line one'), findsNothing);
      await settle(tester);
      expect(find.text('line one'), findsNothing);
      expect(asked, 0);
    });

    testWidgets('previews go with the account they were read for', (tester) async {
      addTearDown(() => Account.instance = null);
      void signIn(String address) => Account.instance.store.set('acct_address', address);
      signIn('0xA');
      final files = holding('for A');
      final wait = Completer<String>();
      var row = note(files);
      final again = await _shown(tester, () => row());
      await again();
      expect(find.text('for A'), findsOneWidget);
      signIn('0xB');
      files.url = _hold(utf8.encode('for B'));
      await again();
      expect(find.text('for A'), findsNothing);
      await settle(tester);
      expect(find.text('for B'), findsOneWidget);

      // One still being read as the account changes is not kept for the next.
      var asked = 0;
      row = () => ChatTextFile(key: const ValueKey('slow'), name: 'slow.txt', kind: ChatTextKind.text, size: 4, held: true, resolve: () {
            asked++;
            return wait.future;
          });
      await again();
      signIn('0xC');
      await tester.pump();
      wait.complete(_hold(utf8.encode('slow')));
      await settle(tester);
      await again();
      expect(find.text('slow'), findsNothing);
      await settle(tester);
      expect(asked, 2);
    });

    testWidgets('a preview is not drawn or read for a row in bones, nor kept for one with no key', (tester) async {
      final files = holding('real words');
      var row = note(files);
      final again = await _shown(tester, () => row());
      row = () => Boned(child: note(files)());
      await again();
      await settle(tester);
      expect(find.text('real words'), findsNothing);
      row = () => Boned(child: note(files, id: 'unseen')());
      await again();
      await settle(tester);
      expect(files.reads, 1);

      var asked = 0;
      final path = _hold(utf8.encode('no key'));
      row = () => ChatTextFile(name: 'a.txt', kind: ChatTextKind.text, size: 4, held: true, resolve: () async {
            asked++;
            return path;
          });
      for (var i = 1; i < 4; i++) {
        await again();
        await settle(tester);
        expect(find.text('no key'), findsOneWidget);
        expect(asked, i);
      }
    });

    testWidgets('the sixty-four previews read last are kept', (tester) async {
      final files = holding('note');
      final again = await _shown(tester, () => SingleChildScrollView(child: Column(children: [for (var i = 0; i < 70; i++) note(files, id: 'n$i')()])));
      expect(files.reads, 70);
      await again();
      expect(find.text('note'), findsNWidgets(64));
      await settle(tester);
      expect(find.text('note'), findsNWidgets(70));
      expect(files.reads, 76);
    });

    testWidgets("a network's and a text's come back whole too, read from the disk once", (tester) async {
      final dir = Directory.systemTemp.createTempSync('perf-cards');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = (File('${dir.path}/notes.md')..writeAsStringSync(_notes)).path;
      final net = _Net(path);
      var parts = 0;
      final view = find.byType(MarkdownView);
      for (final row in [
        () => InboxMediaView(network: net, media: const InboxMedia(kind: 'file', fileId: 7, name: 'notes.md', mime: 'text/markdown', size: _notes.length), ink: const Color(0xFF111111)),
        () => TextAttachmentPill(attachment: const Attachment(id: 7, type: 'text/markdown', name: 'notes.md'), ground: const Color(0xFFEEEEEE), ink: const Color(0xFF111111), folder: dir, read: (id) async {
              parts++;
              return Uint8List.fromList(utf8.encode(_notes));
            }),
      ]) {
        final again = await _shown(tester, row);
        for (var i = 0; i < 500 && view.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          // With time passing: the program that marks a text's file as received is started by a timer.
          await tester.pump(const Duration(milliseconds: 1));
        }
        expect(view, findsOneWidget);
        final settled = _height(tester);
        await again();
        expect(view, findsOneWidget);
        expect(_height(tester), settled);
        await tester.pumpWidget(const SizedBox());
      }
      expect([net.asked, parts], [1, 1]);

      // Signed out of the network: signed in again, its seventh file may be another.
      final again = await _shown(tester, () => InboxMediaView(network: net, media: const InboxMedia(kind: 'file', fileId: 7, name: 'notes.md', mime: 'text/markdown', size: _notes.length), ink: const Color(0xFF111111)));
      expect(view, findsOneWidget);
      unawaited(turnOffNetwork(tester.element(find.byKey(_row)), net));
      await settle(tester);
      await tester.tap(find.text('Turn off and sign out'));
      await settle(tester);
      expect(net.exits, 1);
      await again();
      expect(view, findsNothing);
    });

    testWidgets("a GitHub link's, in the three minutes its answer is kept and after", (tester) async {
      final api = _GitHubApi((path, token) async => token != _work ? _missing : _ok(path.contains('/pulls/') ? _pull : _repo));
      final github = api.client();
      await github.connect(_work, current: () => true);
      final again = await _shown(tester, () => _gitHubCard(github), size: const Size(300, 600));
      final title = find.text(_pull['title'] as String);
      final settled = _height(tester), calls = api.calls.length;
      expect(title, findsOneWidget);
      expect(find.byType(Boned), findsNothing);
      var grew = 0.0, bones = 0;
      for (var i = 1; i < 10; i++) {
        await again();
        grew = (settled - _height(tester)).abs();
        bones += find.byType(Boned).evaluate().length;
        await settle(tester);
        expect(_height(tester), settled);
      }
      expect(api.calls, hasLength(calls), reason: 'the kept answer is used');
      perf('cards2', "times a GitHub card came back as a skeleton in the first frame, of 9", bones, 'times');
      perf('cards2', "how much a GitHub card's row changed height after its first frame, each time it came back", grew, 'px');
      expect([bones, grew], [0, 0]);

      // Past its time it is asked for again, and the answer takes a while.
      final answer = Completer<void>();
      final respond = api.respond!;
      api.respond = (path, token) async {
        await answer.future;
        return respond(path, token);
      };
      github.now = () => DateTime.now().add(const Duration(minutes: 5));
      await again();
      perf('cards2', 'skeletons drawn over a card seen five minutes ago while GitHub is asked again', find.byType(Boned).evaluate().length, 'cards');
      expect(find.byType(Boned), findsNothing);
      expect(title, findsOneWidget);
      answer.complete();
      await settle(tester);
      expect(title, findsOneWidget);
      expect(api.calls.length, greaterThan(calls));

      // Signed out, nothing of a private repository is drawn in any frame.
      await github.disconnect(1);
      await again();
      expect(title, findsNothing);
      await settle(tester);
      expect(title, findsNothing);
      expect(find.text(GitHubProblem.missing.message), findsOneWidget);
    });

    testWidgets('read back toward the newest, what is on the screen moves by the scroll alone', (tester) async {
      final files = _Files(_hold(utf8.encode(_notes)));
      final list = ScrollController();
      addTearDown(list.dispose);
      await pumpScreen(
        tester,
        await loadSheet(tester),
        SizedBox(
          width: 400,
          height: 600,
          child: ChatListView.builder(
            controller: list,
            reverse: true,
            itemCount: 80,
            itemBuilder: (context, i) => KeyedSubtree(
              key: ValueKey('row-$i'),
              child: i == 12 ? Align(alignment: Alignment.centerLeft, child: _fileRow(files, id: 'in a chat')) : const SizedBox(height: 60),
            ),
          ),
        ),
        AppState(),
      );
      // Up past the file, which is seen on the way, and on until its row is far under the screen and let go.
      while (list.offset < 2400) {
        list.jumpTo(list.offset + 60);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.byKey(const ValueKey('row-12')), findsNothing);
      expect(files.reads, 1);
      var most = 0.0;
      while (list.offset > 60) {
        final rows = [for (var i = 0; i < 80; i++) if (find.byKey(ValueKey('row-$i')).evaluate().isNotEmpty) i];
        final seen = rows.firstWhere((i) {
          final top = tester.getTopLeft(find.byKey(ValueKey('row-$i'))).dy;
          return top > 100 && top < 400;
        });
        final row = find.byKey(ValueKey('row-$seen'));
        final top = tester.getTopLeft(row).dy, at = list.offset;
        list.jumpTo(at - 40);
        await tester.pump();
        final moved = tester.getTopLeft(row).dy - top + 40;
        if (moved.abs() > most) most = moved.abs();
      }
      perf('cards2', "how far the messages on the screen jump as a text file's row comes back under them", most, 'px');
      expect(most, lessThan(0.1));
      expect(files.reads, 1);
    });

    testWidgets("an old GitHub card gives way to the new answer, and is gone where there is none", (tester) async {
      var title = 'First title';
      final api = _GitHubApi((path, token) async => title.isEmpty ? _missing : _ok(path.contains('/pulls/') ? {..._pull, 'title': title} : _public));
      final github = api.client();
      var at = DateTime(2026, 12, 21, 9);
      github.now = () => at;
      final again = await _shown(tester, () => _gitHubCard(github), size: const Size(300, 600));
      expect(find.text('First title'), findsOneWidget);
      at = at.add(const Duration(minutes: 4));
      title = 'Second title';
      await again();
      expect(find.text('First title'), findsOneWidget);
      await settle(tester);
      expect(find.text('First title'), findsNothing);
      expect(find.text('Second title'), findsOneWidget);
      await again();
      expect(find.text('Second title'), findsOneWidget);

      at = at.add(const Duration(minutes: 4));
      title = '';
      await again();
      await settle(tester);
      expect(find.text(GitHubProblem.missing.message), findsOneWidget);
      await again();
      expect(find.text('Second title'), findsNothing, reason: 'what can no longer be read is not drawn again');

      // Read again after Retry, and forgotten with it: its next row starts in bones.
      title = 'Third title';
      github.forget(_link('/pull/12'));
      await again();
      expect(find.byType(Boned), findsOneWidget);
      await settle(tester);
      expect(find.text('Third title'), findsOneWidget);

      // Another account's GitHub knows nothing of it.
      expect(github.shown(_link('/pull/12'))?.title, 'Third title');
      expect(api.client().shown(_link('/pull/12')), isNull);
    });

    testWidgets('a card that could not be read, tried again', (tester) async {
      var open = false;
      Completer<void>? answer;
      final api = _GitHubApi((path, token) async {
        await answer?.future;
        return open ? _ok(path.contains('/pulls/') ? _pull : _public) : _missing;
      });
      final client = api.client();
      final again = await _shown(tester, () => _gitHubCard(client), size: const Size(300, 600));
      final problem = find.text(GitHubProblem.missing.message);
      expect(problem, findsOneWidget);
      open = true;
      answer = Completer();
      await tester.tap(find.byKey(const ValueKey('work-again')), warnIfMissed: false);
      await tester.pump();
      // The problem stays while GitHub is asked: the card keeps what it says until it has something else to say.
      expect(problem, findsOneWidget);
      answer.complete();
      await settle(tester);
      expect(problem, findsNothing);
      expect(find.text(_pull['title'] as String), findsOneWidget);
      await again();
    });
  });

  group('cards3: GitHub is asked', () {
    Future<GitHubResponse> public(String path, String? token) async => _ok(path.contains('/pulls/') ? _pullOf(path) : _public);
    final ten = [for (var i = 1; i <= 10; i++) _link('/pull/$i')];

    test('for ten pull requests of one repository seen at once', () async {
      final api = _GitHubApi(public);
      final cards = await Future.wait(ten.map(api.client().preview));
      // Each card as it is when asked for alone.
      for (final (i, card) in cards.indexed) {
        expect(_says(card), _says(await _GitHubApi(public).client().preview(ten[i])));
        expect(card.title, 'Pull ${i + 1}');
      }
      perf('cards3', 'requests for ten pull requests of one repository seen at once', api.calls.length, 'requests');
      perf('cards3', "of those, for the repository's own answer", api.asked('/repos/octo/client'), 'requests');
      expect(api.calls, hasLength(11));
      expect(api.asked('/repos/octo/client'), 1);
    });

    test('for the same ten in a chat opened three times, four minutes apart', () async {
      final api = _GitHubApi(public);
      final github = api.client();
      var at = DateTime(2026, 12, 21, 9);
      github.now = () => at;
      for (var i = 0; i < 3; i++) {
        await Future.wait(ten.map(github.preview));
        at = at.add(const Duration(minutes: 4));
      }
      perf('cards3', 'requests for a chat with ten pull requests opened three times, of the 60 an hour GitHub allows', api.calls.length, 'requests');
      expect(api.calls, hasLength(33));
    });

    test("on how many connections one pull request's card comes", () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final asked = <String>[];
      server.listen((request) {
        final path = request.uri.path, refused = request.headers.value('authorization') == 'Bearer $_home';
        asked.add(path);
        request.response
          ..statusCode = refused ? 404 : 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(refused ? {'message': 'Not Found'} : path.contains('/pulls/') ? _pullOf(path) : _public))
          ..close();
      });
      final local = _LocalOnly(server.port);
      final card = await HttpOverrides.runWithHttpOverrides(
        () => GitHub(read: () async => null, write: (_) async {}).preview(_link('/pull/7')),
        local,
      );
      expect(card.title, 'Pull 7');
      expect(asked, ['/repos/octo/client', '/repos/octo/client/pulls/7'], reason: 'one after the other');
      perf('cards3', "connections made for one pull request's card", local.connections, 'connections');
      perf('cards3', "web clients made for one pull request's card", local.clients, 'clients');
      expect([local.connections, local.clients], [1, 1]);

      // Signed in to two accounts, the first of which cannot read the repository.
      local.connections = local.clients = 0;
      asked.clear();
      final both = GitHub(read: () async => jsonEncode([for (final (id, token) in [(2, _home), (1, _work)]) {'id': id, 'login': '$id', 'token': token}]), write: (_) async {});
      expect((await HttpOverrides.runWithHttpOverrides(() => both.preview(_link('/pull/7')), local)).title, 'Pull 7');
      expect(asked, ['/repos/octo/client', '/repos/octo/client', '/repos/octo/client/pulls/7']);
      perf('cards3', 'connections made for the card of a pull request that only the second of two accounts can read', local.connections, 'connections');
      expect([local.connections, local.clients], [1, 1]);

      // Each card has its own, let go of with it: none is held for the next.
      local.connections = local.clients = 0;
      asked.clear();
      final github = GitHub(read: () async => null, write: (_) async {});
      await HttpOverrides.runWithHttpOverrides(() => github.preview(_link('')), local);
      await HttpOverrides.runWithHttpOverrides(() => github.preview(_link('/pull/8')), local);
      await HttpOverrides.runWithHttpOverrides(() => github.preview(_link('/tree/main/lib')), local);
      expect(asked, ['/repos/octo/client', '/repos/octo/client/pulls/8']);
      expect([local.connections, local.clients], [2, 2]);
    });

    test('once more on a new connection, where the one kept is closed as the next request goes out on it', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final asked = <String>[], answered = <int>{};
      var most = 1;
      server.listen((request) async {
        final path = request.uri.path.split('/').last;
        asked.add(path);
        // One answer on each connection and no word of closing it, for as many connections as there may be.
        if (answered.length == most || !answered.add(request.connectionInfo!.remotePort)) {
          return (await request.response.detachSocket(writeHeaders: false)).destroy();
        }
        request.response
          ..write(jsonEncode(path == '7' ? _pullOf(path) : _public))
          ..close();
      });
      final local = _LocalOnly(server.port);
      Future<GitHubPreview> card() {
        asked.clear();
        answered.clear();
        local.connections = local.clients = 0;
        return HttpOverrides.runWithHttpOverrides(() => GitHub(read: () async => null, write: (_) async {}).preview(_link('/pull/7')), local);
      }

      most = 2;
      expect((await card()).title, 'Pull 7');
      expect(asked, ['client', '7', '7']);
      expect([local.connections, local.clients], [2, 1]);

      // Closed on the new one too, or on the first of all: nothing is to be had, and it isn't asked for over and over.
      most = 1;
      await expectLater(card(), throwsA(GitHubProblem.offline));
      expect(asked, ['client', '7', '7']);
      most = 0;
      await expectLater(card(), throwsA(GitHubProblem.offline));
      expect(asked, ['client']);
    });

    test('for a repository once by each account, where it could be read, and no longer than its cards last', () async {
      final repo = '/repos/octo/client';
      var answer = _missing;
      final api = _GitHubApi((path, token) async {
        await pumpEventQueue(times: 2);
        if (path.contains('/pulls/')) return _ok(_pullOf(path));
        return token == null ? answer : _missing;
      });
      final github = api.client();
      var at = DateTime(2026, 12, 21, 9);
      github.now = () => at;
      await github.connect(_work, current: () => true);
      Future<int> asks(Iterable<GitHubLink> links, {bool fail = false}) async {
        api.calls.clear();
        await Future.wait([for (final link in links) fail ? expectLater(github.preview(link), throwsA(isA<GitHubProblem>())) : github.preview(link)]);
        return api.asked(repo);
      }

      // Refused: shared by those asking at once, once for each account, and asked again by the next.
      expect(await asks(ten.take(3), fail: true), 2);
      answer = (status: 429, data: const {});
      expect(await asks(ten.skip(3).take(2), fail: true), 2);
      answer = _ok(_public);
      // This device's own account still can't read it, so it is asked again for it; without one it is known.
      expect(await asks([ten[5]]), 2);
      expect(await asks([ten[6]]), 1);
      expect(api.calls, [(repo, _work), ('$repo/pulls/7', null)]);
      // The next card goes with the answer it was made from, three minutes after that was asked for and not after its own.
      at = at.add(const Duration(minutes: 2));
      expect(await asks([ten[7]]), 1);
      at = at.add(const Duration(seconds: 59));
      expect(await asks([ten[7]]), 0);
      at = at.add(const Duration(seconds: 2));
      expect(await asks([ten[7]]), 2);
      expect(await asks([_link(''), _link('/tree/main'), _link('/pull/8')]), 1, reason: 'the repository itself, from the same answer');
    });

    test('again after a sign-in, a sign-out and a token taken back', () async {
      final revoked = <String>{};
      final api = _GitHubApi((path, token) async => revoked.contains(token) ? (status: 401, data: const {}) : _ok(path.contains('/pulls/') ? _pullOf(path) : {..._repo, 'private': token != null}));
      final github = api.client();
      Future<List<(String, String?)>> calls(GitHubLink link) async {
        api.calls.clear();
        await github.preview(link);
        return [...api.calls];
      }

      const repo = '/repos/octo/client';
      expect(await calls(ten[0]), [(repo, null), ('$repo/pulls/1', null)]);
      await github.connect(_work, current: () => true);
      expect(await calls(ten[0]), [(repo, _work), ('$repo/pulls/1', _work)]);
      expect(await calls(ten[1]), [('$repo/pulls/2', _work)]);
      revoked.add(_work);
      // The item is refused, so everything is asked anew, without that account.
      expect(await calls(ten[2]), [('$repo/pulls/3', _work), (repo, null), ('$repo/pulls/3', null)]);
      expect(github.accounts.single.expired, isTrue);
      expect((await github.preview(ten[1])).visibility, 'Public');
      await github.disconnect(1);
      expect(await calls(ten[0]), [(repo, null), ('$repo/pulls/1', null)]);

      // And what comes for an account signed out meanwhile is thrown away, for every card that waited for it.
      await github.connect(_home, current: () => true);
      final wait = Completer<void>();
      final respond = api.respond!;
      api.respond = (path, token) async {
        await wait.future;
        return respond(path, token);
      };
      final reads = [for (final link in ten.take(4)) expectLater(github.preview(link), throwsA(GitHubProblem.cancelled))];
      await pumpEventQueue();
      await github.disconnect(2);
      wait.complete();
      await Future.wait(reads);
      expect(github.shown(ten[0]), isNull);
      api.calls.clear();
      expect((await github.preview(ten[0])).visibility, 'Public');
      expect(api.calls, [(repo, null), ('$repo/pulls/1', null)]);
    });

    test('by each account, by a new sign-in, and again after Retry', () async {
      // Only the second account can read the repository, and it is in both accounts' names that it is asked.
      final api = _GitHubApi((path, token) async => token == _home ? _missing : token == _work ? _ok(path.contains('/pulls/') ? _pullOf(path) : _repo) : _missing);
      final github = api.client();
      await github.connect(_work, current: () => true);
      await github.connect(_home, current: () => true);
      expect((await github.preview(ten[0])).visibility, 'Private');
      expect(api.calls, [('/repos/octo/client', _home), ('/repos/octo/client', _work), ('/repos/octo/client/pulls/1', _work)]);

      api.calls.clear();
      github.forget(ten[0]);
      await github.preview(ten[0]);
      expect(api.calls, contains(('/repos/octo/client', _work)), reason: 'Retry asks for all of it');

      api.calls.clear();
      await github.disconnect(1);
      await expectLater(github.preview(ten[0]), throwsA(GitHubProblem.missing));
      await expectLater(github.preview(ten[1]), throwsA(GitHubProblem.missing));
      expect(api.calls.map((c) => c.$2), isNot(contains(_work)));
      expect(api.calls, containsAll([('/repos/octo/client', _home), ('/repos/octo/client', null)]));
    });
  });
}
