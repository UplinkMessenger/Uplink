import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/agents/agents.dart';
import 'package:ghost_messaging/api/api.dart';
import 'package:ghost_messaging/api/methods.dart';
import 'package:ghost_messaging/api/server.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/forward_secrecy.dart' show MemoryFsStore;
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/circles/circle_list.dart';
import 'package:ghost_messaging/ui/circles/circle_view.dart';
import 'package:ghost_messaging/ui/hangout_screen.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import 'support/list_harness.dart' show loadSheet, pumpScreen;

/// In-memory multi-peer relay bus so two [HangoutRoom]s (e.g. an agent and a
/// human observer) can exchange encrypted packets directly in unit tests.
class _Bus {
  final Map<String, List<_BusRoute>> _rooms = {};

  _BusRoute routeFor(String id) => _BusRoute(this, id);

  void _join(String room, _BusRoute r) {
    final list = _rooms.putIfAbsent(room, () => []);
    if (!list.contains(r)) list.add(r);
  }

  void _leave(String room, _BusRoute r) {
    _rooms[room]?.remove(r);
  }

  void _broadcast(String room, String from, Uint8List bytes) {
    for (final peer in [...?_rooms[room]]) {
      if (peer.me == from) continue;
      peer._packets.add((room: room, from: from, bytes: bytes));
    }
  }
}

class _BusRoute implements VoiceRoute {
  _BusRoute(this._bus, this.me);
  final _Bus _bus;
  @override
  final String me;
  final _events = StreamController<RoomEvent>.broadcast();
  final _packets = StreamController<({String room, String from, Uint8List bytes})>.broadcast();
  final _looks = StreamController<({String room, List<String> members})>.broadcast();

  @override
  Future<List<String>> join(String room, String token) async {
    _bus._join(room, this);
    return [for (final r in _bus._rooms[room] ?? const <_BusRoute>[]) if (r.me != me) r.me];
  }

  @override
  void leave(String room) => _bus._leave(room, this);

  @override
  void send(String room, Uint8List bytes) => _bus._broadcast(room, me, bytes);

  @override
  void look(String room, String token) {}

  @override
  void unlook(String room) {}

  @override
  Stream<RoomEvent> get events => _events.stream;

  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => _packets.stream;

  @override
  Stream<({String room, List<String> members})> get looks => _looks.stream;
}

class _BusAgentSpeaker implements AgentSpeaker {
  _BusAgentSpeaker(this.bus, this.circles);
  final _Bus bus;
  final Circles circles;
  final Map<String, HangoutRoom> opened = {};

  @override
  Future<HangoutRoom?> roomFor(VoiceChannel channel, {required NetKeys keys, required String displayName}) async {
    final key = '${keys.id}:${channel.seed}';
    final existing = opened[key];
    if (existing != null) return existing;
    final room = HangoutRoom(
      channel: channel,
      route: bus.routeFor(keys.id),
      name: displayName,
      signer: KeysSigner(keys),
      store: MemoryHangoutStore(),
      bare: true,
    );
    room.mayPost = (id) => circles.mayPostIn(room.channel, id);
    room.mayPostMessage = (m) => circles.mayPostIn(room.channel, m.from, agent: m.agent, messageAt: m.at);
    await room.open();
    opened[key] = room;
    return room;
  }

  @override
  Future<void> stopAgent(String agentId) async {
    final keys = [for (final k in opened.keys) if (k.startsWith('$agentId:')) k];
    for (final k in keys) {
      await opened.remove(k)?.close();
    }
  }

  @override
  Future<void> stopAll() async {
    for (final r in opened.values) {
      await r.close();
    }
    opened.clear();
  }
}

Future<({Circles circles, Circle circle, CircleSpace human, CircleSpace mixed, CircleSpace agents})> _makeCircle({
  required NetKeys ownerKeys,
}) async {
  final circles = Circles.forTest(signer: KeysSigner(ownerKeys));
  final human = CircleSpace.make('Human Lounge', kind: SpaceKind.text, order: 0, extra: {'agm': SpaceAgentMode.human.wire});
  final mixed = CircleSpace.make('Team Chat', kind: SpaceKind.text, order: 1);
  final agents = CircleSpace.make('Dev Agents Sync', kind: SpaceKind.text, order: 2, extra: {'agm': SpaceAgentMode.agents.wire});
  final seed = NetCrypto.hex(NetCrypto.randomBytes(32));
  final manifest = await CircleManifest(
    owner: NetCrypto.hex(ownerKeys.public),
    version: 1,
    name: 'Engineering',
    spaces: [human, mixed, agents],
  ).signedBy(ownerKeys.id, ownerKeys.public, (b) async => NetCrypto.sign(ownerKeys, b));
  final circle = Circle(seed: seed, owner: manifest.owner, manifest: manifest, mine: true);
  circles.all = [circle];
  return (circles: circles, circle: circle, human: human, mixed: mixed, agents: agents);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (_) async => null,
    );
  });

  group('AgentDelegation & AgentRevocation crypto', () {
    test('signs, serializes, verifies, and rejects tampered or expired delegations', () async {
      final principal = NetKeys.generate();
      final agent = NetKeys.generate();
      final circleSeed = NetCrypto.hex(NetCrypto.randomBytes(32));
      final spaceSeed = NetCrypto.hex(NetCrypto.randomBytes(32));
      final otherSpace = NetCrypto.hex(NetCrypto.randomBytes(32));

      final del = await AgentDelegation.issue(
        signer: KeysSigner(principal),
        agentPublicKey: agent.public,
        agentName: 'Claude Code',
        principalName: 'Marco',
        kind: 'claude',
        hue: 'amber',
        circles: [circleSeed],
        spaces: [spaceSeed],
        issuedAt: 1000,
        expiresAt: 5000,
      );

      expect(del.verify(at: 2000), isTrue);
      expect(del.verify(at: 5000), isFalse, reason: 'expired delegation must fail');
      expect(del.verify(at: 5000, checkExpiry: false), isTrue);
      expect(del.covers(circleSeed: circleSeed, spaceSeed: spaceSeed), isTrue);
      expect(del.covers(circleSeed: circleSeed, spaceSeed: otherSpace), isFalse);

      // JSON round-trip preserves validity.
      final parsed = AgentDelegation.fromJson(jsonDecode(jsonEncode(del.toJson())))!;
      expect(parsed, del);
      expect(parsed.verify(at: 2000), isTrue);

      // Tampering with agentName invalidates the signature.
      final tampered = AgentDelegation.fromJson({...del.toJson(), 'an': 'Evil Bot'})!;
      expect(tampered.verify(at: 2000), isFalse);

      // Attribution verifies sender match & scope.
      final attr = AgentAttribution(delegation: del);
      expect(attr.verifiedFor(agent.id, circleSeed: circleSeed, spaceSeed: spaceSeed, at: 2000), isTrue);
      expect(attr.verifiedFor(principal.id, circleSeed: circleSeed, spaceSeed: spaceSeed, at: 2000), isFalse);
      expect(AgentAttribution.fallbackDisplayName('Claude Code', 'Marco'), 'Claude Code (via Marco)');
    });

    test('signs and verifies revocation notices', () async {
      final principal = NetKeys.generate();
      final agent = NetKeys.generate();
      final rev = await AgentRevocation.sign(signer: KeysSigner(principal), agentId: agent.id, at: 4200);
      expect(rev.verify(), isTrue);
      final parsed = AgentRevocation.fromJson(jsonDecode(jsonEncode(rev.toJson())))!;
      expect(parsed.verify(), isTrue);
      final forged = AgentRevocation.fromJson({...rev.toJson(), 'a': 'other-agent'})!;
      expect(forged.verify(), isFalse);
    });
  });

  group('SpaceAgentMode & Circle enforcement', () {
    test('SpaceAgentMode defaults to mixed and persists human/agents in CircleSpace.extra', () {
      final defaultSpace = CircleSpace.make('General', kind: SpaceKind.text);
      expect(defaultSpace.agentMode, SpaceAgentMode.mixed);
      expect(defaultSpace.toJson().containsKey('agm'), isFalse);

      final human = CircleSpace.make('Humans', kind: SpaceKind.text, extra: {'agm': 'h'});
      final agents = CircleSpace.make('Agents', kind: SpaceKind.text, extra: {'agm': 'a'});
      expect(CircleSpace.fromJson(human.toJson())!.agentMode, SpaceAgentMode.human);
      expect(CircleSpace.fromJson(agents.toJson())!.agentMode, SpaceAgentMode.agents);
      expect(agents.webMay, isFalse, reason: 'agents-only spaces cannot be opened to public websites');
    });

    test('enforces human-only, mixed, and agents-only rules in Circles.mayPostIn and live HangoutRooms', () async {
      final owner = NetKeys.generate();
      final setup = await _makeCircle(ownerKeys: owner);
      final circles = setup.circles;
      final circle = setup.circle;

      final prevMgr = AgentsManager.instance;
      final bus = _Bus();
      final speaker = _BusAgentSpeaker(bus, circles);
      final humanRooms = <String, HangoutRoom>{};
      final mgr = AgentsManager.forTest(
        secrets: MemoryFsStore(),
        speaker: speaker,
        circles: circles,
        roomLookup: (ch) => humanRooms[ch.seed],
      );
      AgentsManager.instance = mgr;
      addTearDown(() async {
        await speaker.stopAll();
        for (final r in humanRooms.values) {
          await r.close();
        }
        AgentsManager.instance = prevMgr;
      });

      // Open human observer rooms for all three spaces.
      for (final s in [setup.human, setup.mixed, setup.agents]) {
        final ch = circle.channelOf(s);
        final r = HangoutRoom(channel: ch, route: bus.routeFor(owner.id), name: 'Marco', signer: KeysSigner(owner), store: MemoryHangoutStore());
        r.mayPost = (id) => circles.mayPostIn(r.channel, id);
        r.mayPostMessage = (m) => circles.mayPostIn(r.channel, m.from, agent: m.agent, messageAt: m.at);
        await r.open();
        humanRooms[s.seed] = r;
      }

      // Create two delegated agents for Marco (e.g., Frontend Agent + Backend Agent syncing).
      final agentA = await mgr.create(name: 'Frontend Agent', kind: 'claude', hue: 'amber', signer: KeysSigner(owner), principalName: 'Marco');
      final agentB = await mgr.create(name: 'Backend Agent', kind: 'codex', hue: 'blue', signer: KeysSigner(owner), principalName: 'Marco');

      // 1. Accessible spaces NEVER include human-only space.
      final accessible = mgr.accessibleSpaces(agentA);
      expect(accessible.map((e) => e.space.seed).toSet(), {setup.mixed.seed, setup.agents.seed});

      // 2. Human-only space: human CAN write; agent CANNOT write.
      final humanRoom = humanRooms[setup.human.seed]!;
      expect(humanRoom.mayWrite, isTrue);
      expect(humanRoom.send('Hello humans!'), isTrue);
      final blockedAgentSend = await mgr.sendAsAgent(agentA, spaceSeed: setup.human.seed, text: 'Sneaking into human space');
      expect(blockedAgentSend.message, isNull);
      expect(blockedAgentSend.error, contains('not authorized'));
      expect(humanRoom.messages.length, 1);

      // Even if a rogue client directly injects an agent packet into the human room, HangoutRoom drops it!
      final rogueAgentKeys = (await mgr.keysFor(agentA.id))!;
      final rogueRoom = HangoutRoom(
        channel: circle.channelOf(setup.human),
        route: bus.routeFor(agentA.id),
        name: 'Rogue',
        signer: KeysSigner(rogueAgentKeys),
        store: MemoryHangoutStore(),
        bare: true,
      );
      await rogueRoom.open();
      rogueRoom.sendWith(text: 'Forged into human room', agent: AgentAttribution(delegation: agentA.delegation));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(humanRoom.messages.length, 1, reason: 'human-only room must drop agent messages on the wire');
      await rogueRoom.close();

      // 3. Mixed space: BOTH human and delegated agent CAN write, with verified attribution.
      final mixedRoom = humanRooms[setup.mixed.seed]!;
      expect(mixedRoom.mayWrite, isTrue);
      expect(mixedRoom.send('Hey team'), isTrue);
      final mixedAgentSend = await mgr.sendAsAgent(agentA, spaceSeed: setup.mixed.seed, text: 'PR #42 is ready for review');
      expect(mixedAgentSend.error, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(mixedRoom.messages.length, 2);
      final deliveredMixed = mixedRoom.messages.last;
      expect(deliveredMixed.from, agentA.id);
      expect(deliveredMixed.name, 'Frontend Agent (via Marco)');
      expect(deliveredMixed.agent, isNotNull);
      expect(deliveredMixed.agent!.principalId, owner.id);
      expect(deliveredMixed.agent!.verifiedFor(deliveredMixed.from, circleSeed: circle.seed, spaceSeed: setup.mixed.seed, at: deliveredMixed.at), isTrue);
      // Human principal can delete messages posted by their own delegated agent.
      expect(mixedRoom.canDelete(deliveredMixed), isTrue);

      // 4. Agents-only space: human CANNOT write; Agent A and Agent B CAN sync with each other!
      final agentsRoom = humanRooms[setup.agents.seed]!;
      expect(agentsRoom.mayWrite, isFalse, reason: 'humans are read-only in agents-only spaces');
      expect(agentsRoom.send('Human trying to interrupt'), isFalse);

      final sync1 = await mgr.sendAsAgent(agentA, spaceSeed: setup.agents.seed, text: 'Need /v2/orders schema before updating UI');
      expect(sync1.error, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final sync2 = await mgr.sendAsAgent(agentB, spaceSeed: setup.agents.seed, text: 'Published OpenAPI spec on branch feat/orders-v2', replyTo: sync1.message!.id);
      expect(sync2.error, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(agentsRoom.messages.length, 2);
      expect(agentsRoom.messages[0].agent!.agentName, 'Frontend Agent');
      expect(agentsRoom.messages[1].agent!.agentName, 'Backend Agent');
      expect(agentsRoom.messages[1].reply?.id, sync1.message!.id);

      // 5. Revocation immediately blocks Agent A from posting or accessing spaces.
      expect(await mgr.revoke(agentA.id, signer: KeysSigner(owner)), isTrue);
      expect(mgr.isRevoked(agentA.id, principalId: owner.id), isTrue);
      expect(mgr.byToken(agentA.token), isNull);
      expect(mgr.accessibleSpaces(agentA), isEmpty);
      final afterRevoke = await mgr.sendAsAgent(agentA, spaceSeed: setup.agents.seed, text: 'After revoke');
      expect(afterRevoke.message, isNull);
    });

    test('Circles.setAgentMode toggles space mode and updates enforcement', () async {
      final owner = NetKeys.generate();
      final setup = await _makeCircle(ownerKeys: owner);
      final circles = setup.circles;
      final circle = setup.circle;
      final space = setup.mixed;

      expect(circles.agentModeOf(circle.channelOf(space)), SpaceAgentMode.mixed);
      expect(await circles.setAgentMode(circle, space.seed, SpaceAgentMode.agents), isTrue);
      final updated = circles.bySeed(circle.seed)!;
      expect(updated.space(space.seed)!.agentMode, SpaceAgentMode.agents);
      expect(circles.mayPostIn(updated.channelOf(updated.space(space.seed)!), owner.id), isFalse);

      expect(await circles.setAgentMode(updated, space.seed, SpaceAgentMode.human), isTrue);
      final asHuman = circles.bySeed(circle.seed)!;
      expect(asHuman.space(space.seed)!.agentMode, SpaceAgentMode.human);
      expect(circles.mayPostIn(asHuman.channelOf(asHuman.space(space.seed)!), owner.id), isTrue);
    });
  });

  group('Scoped HTTP Agent API Gateway', () {
    test('agent bearer token accesses only agent.* methods and excludes human-only spaces', () async {
      final owner = NetKeys.generate();
      final setup = await _makeCircle(ownerKeys: owner);
      final circles = setup.circles;
      final circle = setup.circle;
      final bus = _Bus();
      final speaker = _BusAgentSpeaker(bus, circles);
      final humanRooms = <String, HangoutRoom>{};
      final mgr = AgentsManager.forTest(
        secrets: MemoryFsStore(),
        speaker: speaker,
        circles: circles,
        roomLookup: (ch) => humanRooms[ch.seed],
      );
      final prevMgr = AgentsManager.instance;
      AgentsManager.instance = mgr;
      addTearDown(() async {
        await speaker.stopAll();
        for (final r in humanRooms.values) {
          await r.close();
        }
        AgentsManager.instance = prevMgr;
      });

      for (final s in [setup.human, setup.mixed, setup.agents]) {
        final ch = circle.channelOf(s);
        final r = HangoutRoom(channel: ch, route: bus.routeFor(owner.id), name: 'Marco', signer: KeysSigner(owner), store: MemoryHangoutStore());
        r.mayPost = (id) => circles.mayPostIn(r.channel, id);
        r.mayPostMessage = (m) => circles.mayPostIn(r.channel, m.from, agent: m.agent, messageAt: m.at);
        await r.open();
        humanRooms[s.seed] = r;
      }

      // Register agent API methods once in Api.instance (skipping if already registered).
      for (final m in agentApiMethods()) {
        if (Api.instance.method(m.name) == null) Api.instance.register(m);
      }

      final agent = await mgr.create(name: 'CI Sync Agent', kind: 'custom', hue: 'cyan', signer: KeysSigner(owner), principalName: 'Marco');

      // Enable ONLY agents_gateway (not api_local!) so non-dev users can run agents cleanly.
      final app = AppState()
        ..set('agents_gateway', 'on')
        ..set('api_port', '0');
      await ApiServer.instance.apply(app);
      addTearDown(ApiServer.instance.stop);
      final at = ApiServer.instance.addresses.value!.first;
      final http = HttpClient();
      addTearDown(http.close);

      Future<(int, Map<String, dynamic>)> ask(String method, String path, {Object? body, String? auth}) async {
        final r = await http.openUrl(method, Uri.parse('http://$at$path'));
        if (auth != null) r.headers.set(HttpHeaders.authorizationHeader, 'Bearer $auth');
        if (body != null) r.write(jsonEncode(body));
        final res = await r.close();
        return (res.statusCode, (jsonDecode(await utf8.decoder.bind(res).join()) as Map).cast<String, dynamic>());
      }

      // 1. Agent token can call agent.me & agent.spaces.list.
      final (sMe, rMe) = await ask('POST', '/api/agent.me', body: {}, auth: agent.token);
      expect(sMe, 200);
      expect(rMe['ok'], isTrue);
      expect((rMe['result'] as Map)['name'], 'CI Sync Agent');
      expect((rMe['result'] as Map)['accessibleSpaces'], 2);

      final (sList, rList) = await ask('POST', '/api/agent.spaces.list', body: {}, auth: agent.token);
      expect(sList, 200);
      final listed = (rList['result'] as List).cast<Map>();
      expect(listed.map((x) => x['spaceSeed']).toSet(), {setup.mixed.seed, setup.agents.seed});
      expect(listed.any((x) => x['mode'] == 'human'), isFalse);

      // 2. Agent token CANNOT read or write human-only space.
      final (sHumanRead, _) = await ask('POST', '/api/agent.spaces.messages', body: {'spaceSeed': setup.human.seed}, auth: agent.token);
      expect(sHumanRead, 403);
      final (sHumanSend, _) = await ask('POST', '/api/agent.spaces.send', body: {'spaceSeed': setup.human.seed, 'text': 'nope'}, auth: agent.token);
      expect(sHumanSend, 403);

      // 3. Agent token CANNOT call master management methods (e.g. agents.list, agents.revoke).
      final (sForbidden, rForbidden) = await ask('POST', '/api/agents.list', body: {}, auth: agent.token);
      expect(sForbidden, 403);
      expect((rForbidden['error'] as Map)['code'], 'unauthorized');

      // 4. GET /api with agent token exposes ONLY agent-allowed methods.
      final (sDoc, rDoc) = await ask('GET', '/api', auth: agent.token);
      expect(sDoc, 200);
      final docNames = {for (final m in (rDoc['result'] as Map)['methods'] as List) (m as Map)['name']};
      expect(docNames.every(Api.agentAllowedMethods.contains), isTrue);

      // 5. Agent token CAN send to agents-only space and poll messages.
      final (sSend, rSend) = await ask('POST', '/api/agent.spaces.send', body: {'spaceSeed': setup.agents.seed, 'text': 'Build green on commit abc123'}, auth: agent.token);
      expect(sSend, 200);
      expect(((rSend['result'] as Map)['agent'] as Map)['verified'], isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final (sPoll, rPoll) = await ask('POST', '/api/agent.spaces.poll', body: {'after': 0, 'excludeSelf': false}, auth: agent.token);
      expect(sPoll, 200);
      expect(((rPoll['result'] as Map)['messages'] as List).length, 1);

      // 6. Revoking agent immediately invalidates its HTTP bearer token.
      await mgr.revoke(agent.id, signer: KeysSigner(owner));
      final (sAfter, _) = await ask('POST', '/api/agent.me', body: {}, auth: agent.token);
      expect(sAfter, 401);
    });
  });

  group('Explicit agent UI & space mode indicators', () {
    testWidgets('renders explicit agent badge + on behalf of label and agents-only composer banner', (tester) async {
      final sheet = await loadSheet(tester);
      final owner = NetKeys.generate();
      final otherHuman = NetKeys.generate();
      final setup = (await tester.runAsync(() => _makeCircle(ownerKeys: owner)))!;
      final circles = setup.circles;
      final circle = setup.circle;
      final bus = _Bus();

      final agentKeys = NetKeys.generate();
      final del = (await tester.runAsync(() => AgentDelegation.issue(
        signer: KeysSigner(otherHuman),
        agentPublicKey: agentKeys.public,
        agentName: 'Claude Code',
        principalName: 'Sara',
        kind: 'claude',
        hue: 'amber',
      )))!;

      final agentsChannel = circle.channelOf(setup.agents);
      final room = HangoutRoom(channel: agentsChannel, route: bus.routeFor(owner.id), name: 'Marco', signer: KeysSigner(owner), store: MemoryHangoutStore());
      room.mayPost = (id) => circles.mayPostIn(room.channel, id);
      room.mayPostMessage = (m) => circles.mayPostIn(room.channel, m.from, agent: m.agent, messageAt: m.at);
      final agentRoom = HangoutRoom(channel: agentsChannel, route: bus.routeFor(agentKeys.id), name: 'Claude Code (via Sara)', signer: KeysSigner(agentKeys), store: MemoryHangoutStore(), bare: true);
      await tester.runAsync(() async {
        await room.open();
        await agentRoom.open();
        final sent = agentRoom.sendWith(text: 'Schema migration done', agent: AgentAttribution(delegation: del));
        expect(sent, isTrue);
        final until = DateTime.now().add(const Duration(seconds: 3));
        while ((room.messages.isEmpty || room.loadingHistory) && DateTime.now().isBefore(until)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      });
      expect(room.messages.length, 1, reason: 'observer room should receive the delegated agent message');
      addTearDown(() async {
        await tester.runAsync(() async {
          await agentRoom.close();
          await room.close();
        });
      });

      await pumpScreen(tester, sheet, HangoutChat(room: room, circles: circles), AppState());

      // Explicit agent attribution is visible on the message.
      expect(find.byKey(ValueKey('agent-face-${agentKeys.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('agent-tag-${agentKeys.id}')), findsOneWidget);
      expect(find.text('AGENT'), findsOneWidget);
      expect(find.text('on behalf of Sara'), findsOneWidget);
      expect(find.text('Schema migration done'), findsOneWidget);

      // Composer is replaced with the explicit agents-only banner for humans.
      expect(find.byKey(const ValueKey('agents-only-foot')), findsOneWidget);
      expect(find.textContaining('Agents-only space'), findsOneWidget);
    });

    testWidgets('CircleSpaceTile shows distinct indicators for human-only and agents-only spaces', (tester) async {
      final sheet = await loadSheet(tester);
      final owner = NetKeys.generate();
      final setup = (await tester.runAsync(() => _makeCircle(ownerKeys: owner)))!;
      final circle = setup.circle;

      await pumpScreen(
        tester,
        sheet,
        Column(children: [
          CircleSpaceTile(space: CircleSpaceView(space: setup.human, channel: circle.channelOf(setup.human)), onPress: () {}),
          CircleSpaceTile(space: CircleSpaceView(space: setup.mixed, channel: circle.channelOf(setup.mixed)), onPress: () {}),
          CircleSpaceTile(space: CircleSpaceView(space: setup.agents, channel: circle.channelOf(setup.agents)), onPress: () {}),
        ]),
        AppState(),
      );

      expect(find.byKey(ValueKey('circle-space-human-${setup.human.seed}')), findsOneWidget);
      expect(find.byKey(ValueKey('circle-space-agents-${setup.agents.seed}')), findsOneWidget);
      expect(find.byKey(ValueKey('circle-space-human-${setup.mixed.seed}')), findsNothing);
      expect(find.byKey(ValueKey('circle-space-agents-${setup.mixed.seed}')), findsNothing);
    });
  });
}
