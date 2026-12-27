import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/agents/agents.dart';
import 'package:ghost_messaging/api/methods.dart';
import 'package:ghost_messaging/api/server.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show SettingRow;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/stores.dart' show MemoryFsStore;
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/settings/agents_pane.dart';
import 'package:ghost_messaging/ui/circles/circle_list.dart';
import 'package:ghost_messaging/ui/circles/circle_view.dart';
import 'package:ghost_messaging/ui/common/agent_badge.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/circle_records.dart';
import '../support/list_harness.dart' show loadSheet, pumpScreen;
import '../support/space_store.dart';

/// In-memory multi-peer relay bus so [HangoutRoom]s (agents and human peers)
/// can exchange encrypted packets directly in unit and widget tests.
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

/// Test speaker using the exact same [wireAgentRoomPolicies] helper as
/// production [AgentVoice] (H5 parity).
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
    wireAgentRoomPolicies(room, circles: circles);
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
  Map<String, Object?> extra = const {},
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
    extra: extra,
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

  group('AgentDelegation, message binding & revocation crypto (C1, H2, H7, H8)', () {
    test('uses opaque handles, signs principalName, enforces time bounds & message binding', () async {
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
        issuedAt: 100000,
        expiresAt: 200000,
      );

      // C1: Serialized delegation stores ONLY 32-hex opaque handles, NEVER raw seeds!
      final encoded = jsonEncode(del.toJson());
      expect(encoded, isNot(contains(circleSeed)));
      expect(encoded, isNot(contains(spaceSeed)));
      expect(del.circles, [AgentDelegation.circleHandle(circleSeed)]);
      expect(del.spaces, [AgentDelegation.spaceHandle(spaceSeed)]);
      expect(del.allCircles, isFalse);

      // H8: Lower bound (`issuedAt - 60s`) AND upper bound (`expiresAt`) enforced.
      expect(del.verify(at: 100000), isTrue);
      expect(del.verify(at: 150000), isTrue);
      expect(del.verify(at: 10000), isFalse, reason: 'timestamps before issuedAt must fail');
      expect(del.verify(at: 200000), isFalse, reason: 'expired delegation must fail');
      expect(del.verify(at: 200000, checkTime: false), isTrue);
      expect(del.covers(circleSeed: circleSeed, spaceSeed: spaceSeed), isTrue);
      expect(del.covers(circleSeed: circleSeed, spaceSeed: otherSpace), isFalse);

      // JSON round-trip preserves validity.
      final parsed = AgentDelegation.fromJson(jsonDecode(encoded))!;
      expect(parsed, del);
      expect(parsed.paper, del.paper);
      expect(jsonDecode(del.paper), del.toJson());
      final detached = del.toJson();
      (detached['c']! as List).clear();
      expect(del.toJson()['c'], [AgentDelegation.circleHandle(circleSeed)]);
      expect(() => del.spaces.clear(), throwsUnsupportedError);
      expect(parsed.verify(at: 150000), isTrue);

      // H2: Tampering with agentName OR principalName invalidates signature!
      final tamperedName = AgentDelegation.fromJson({...del.toJson(), 'an': 'Evil Bot'})!;
      final tamperedPrincipal = AgentDelegation.fromJson({...del.toJson(), 'pn': 'Fake Admin'})!;
      expect(tamperedName.verify(at: 150000), isFalse);
      expect(tamperedPrincipal.verify(at: 150000), isFalse);

      // H2: Message-bound attribution rejects unbound, wrong room, or wrong messageId!
      final bound = await AgentAttribution(delegation: del).bind(
        signer: KeysSigner(agent),
        chatRoom: 'room-abc',
        messageId: 'msg-1',
        at: 150000,
      );
      expect(bound.verifiedFor(agent.id, circleSeed: circleSeed, spaceSeed: spaceSeed, at: 150000, chatRoom: 'room-abc', messageId: 'msg-1'), isTrue);
      expect(bound.verifiedFor(agent.id, circleSeed: circleSeed, spaceSeed: spaceSeed, at: 150000, chatRoom: 'room-other', messageId: 'msg-1'), isFalse);
      expect(bound.verifiedFor(agent.id, circleSeed: circleSeed, spaceSeed: spaceSeed, at: 150000, chatRoom: 'room-abc', messageId: 'msg-2'), isFalse);
      expect(AgentAttribution(delegation: del).verifiedFor(agent.id, circleSeed: circleSeed, spaceSeed: spaceSeed, at: 150000, chatRoom: 'room-abc', messageId: 'msg-1'), isFalse);
      expect(AgentAttribution.fallbackDisplayName('Claude Code', 'Marco'), 'Claude Code (via Marco)');
    });

    test('rejects malformed scopes, silent global widening, and invalid TTLs (H7)', () async {
      final principal = NetKeys.generate();
      final agent = NetKeys.generate();

      await expectLater(
        AgentDelegation.issue(signer: KeysSigner(principal), agentPublicKey: agent.public, agentName: 'A', principalName: 'P', circles: ['not-hex']),
        throwsArgumentError,
      );
      await expectLater(
        AgentDelegation.issue(signer: KeysSigner(principal), agentPublicKey: agent.public, agentName: 'A', principalName: 'P', allCircles: false),
        throwsArgumentError,
      );
      await expectLater(
        AgentDelegation.issue(signer: KeysSigner(principal), agentPublicKey: agent.public, agentName: 'A', principalName: 'P', issuedAt: 1000, expiresAt: 1000),
        throwsArgumentError,
      );
    });

    test('keys revocations per (principalId, agentId) pair and rejects forged notices (H8)', () async {
      final principal = NetKeys.generate();
      final stranger = NetKeys.generate();
      final agent = NetKeys.generate();

      final mgr = AgentsManager.forTest(secrets: MemoryFsStore());
      final strangerRev = await AgentRevocation.sign(signer: KeysSigner(stranger), agentId: agent.id, at: 4200);
      expect(strangerRev.verify(), isTrue);
      expect(await mgr.hearRevocation(strangerRev), isTrue);
      // Stranger's revocation does NOT revoke principal's delegation!
      expect(mgr.isRevoked(agent.id, principalId: principal.id), isFalse);
      expect(mgr.isRevoked(agent.id, principalId: stranger.id), isTrue);

      final realRev = await AgentRevocation.sign(signer: KeysSigner(principal), agentId: agent.id, at: 5000);
      expect(await mgr.hearRevocation(realRev), isTrue);
      expect(mgr.isRevoked(agent.id, principalId: principal.id), isTrue);
      expect(mgr.isRevoked(agent.id, principalId: principal.id, at: 4000), isFalse, reason: 'messages before revocation remain valid in history');
      expect(mgr.isRevoked(agent.id, principalId: principal.id, at: 5000), isTrue);

      final forged = AgentRevocation.fromJson({...realRev.toJson(), 'a': 'other-agent'})!;
      expect(forged.verify(), isFalse);
    });
  });

  group('SpaceAgentMode, Circle enforcement & edge cases (H1, H5, H6, Medium)', () {
    test('enforces human-only, mixed, agents-only, forged pn:claude rejection, non-admin principal delete & revocation sync', () async {
      final owner = NetKeys.generate();
      final ordinaryMember = NetKeys.generate();
      final bystander = NetKeys.generate();
      final setup = await _makeCircle(ownerKeys: owner);
      final circles = setup.circles;
      final circle = setup.circle;

      final prevMgr = AgentsManager.instance;
      final bus = _Bus();
      final speaker = _BusAgentSpeaker(bus, circles);
      final memberRooms = <String, HangoutRoom>{};
      final mgr = AgentsManager.forTest(
        secrets: MemoryFsStore(),
        speaker: speaker,
        circles: circles,
        roomLookup: (ch) => memberRooms[ch.seed],
      );
      AgentsManager.instance = mgr;
      addTearDown(() async {
        await speaker.stopAll();
        for (final r in memberRooms.values) {
          await r.close();
        }
        AgentsManager.instance = prevMgr;
      });

      // Open rooms as an ORDINARY non-admin member (verifies non-admin principal deletion too!).
      for (final s in [setup.human, setup.mixed, setup.agents]) {
        final ch = circle.channelOf(s);
        final r = HangoutRoom(channel: ch, route: bus.routeFor(ordinaryMember.id), name: 'Sara', signer: KeysSigner(ordinaryMember), store: MemoryHangoutStore());
        wireAgentRoomPolicies(r, circles: circles);
        await r.open();
        memberRooms[s.seed] = r;
      }

      final agentA = await mgr.create(name: 'Frontend Agent', kind: 'claude', hue: 'amber', signer: KeysSigner(ordinaryMember), principalName: 'Sara');
      final agentB = await mgr.create(name: 'Backend Agent', kind: 'codex', hue: 'blue', signer: KeysSigner(ordinaryMember), principalName: 'Sara');

      // 1. Human-only space is never in accessibleSpaces.
      expect(mgr.accessibleSpaces(agentA).map((e) => e.space.seed).toSet(), {setup.mixed.seed, setup.agents.seed});

      // 2. Human-only space: human writes; agent blocked both in gateway and on wire.
      final humanRoom = memberRooms[setup.human.seed]!;
      expect(humanRoom.mayWrite, isTrue);
      expect(await humanRoom.send('Hello humans!'), isTrue);
      final blocked = await mgr.sendAsAgent(agentA, spaceId: AgentDelegation.spaceHandle(setup.human.seed), text: 'nope');
      expect(blocked.message, isNull);

      // 3. H1: A human CANNOT bypass agents-only by forging a `pn: claude` note!
      final agentsRoom = memberRooms[setup.agents.seed]!;
      expect(agentsRoom.mayWrite, isFalse);
      final forgedHumanRoom = HangoutRoom(
        channel: circle.channelOf(setup.agents),
        route: bus.routeFor(bystander.id),
        name: 'Sneaky Human',
        signer: KeysSigner(bystander),
        store: MemoryHangoutStore(),
      );
      await forgedHumanRoom.open();
      forgedHumanRoom.sendWith(text: 'Pretending to be Claude', note: const PluginChatNote('claude', 'answer'));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(agentsRoom.messages, isEmpty, reason: 'H1: forged pn:claude from non-host human must be dropped in agents-only space');
      await forgedHumanRoom.close();

      // 4. Agents sync in agents-only space + deterministic message ID + non-admin principal canDelete!
      final sync1 = await mgr.sendAsAgent(agentA, spaceId: AgentDelegation.spaceHandle(setup.agents.seed), text: 'Need /v2/orders schema');
      expect(sync1.error, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final sync2 = await mgr.sendAsAgent(agentB, spaceId: AgentDelegation.spaceHandle(setup.agents.seed), text: 'Spec pushed', replyTo: sync1.message!.id);
      expect(sync2.error, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(agentsRoom.messages.length, 2);
      expect(agentsRoom.messages[0].id, sync1.message!.id);
      expect(agentsRoom.messages[1].id, sync2.message!.id);
      expect(agentsRoom.messages[1].reply?.id, sync1.message!.id);

      // Ordinary non-admin principal (Sara) CAN delete her own delegated agent's message.
      expect(agentsRoom.canDelete(agentsRoom.messages[0]), isTrue);
      // Unrelated ordinary non-admin bystander CANNOT delete Sara's agent's message.
      final bystanderRoom = HangoutRoom(channel: circle.channelOf(setup.agents), route: bus.routeFor(bystander.id), name: 'Bob', signer: KeysSigner(bystander), store: MemoryHangoutStore());
      wireAgentRoomPolicies(bystanderRoom, circles: circles);
      expect(bystanderRoom.canDelete(agentsRoom.messages[0]), isFalse);
      await bystanderRoom.close();

      // 5. Revocation broadcasts `agrev` and blocks live posts immediately.
      expect(await mgr.revoke(agentA.id, signer: KeysSigner(ordinaryMember)), isTrue);
      expect(await mgr.byToken(agentA.token), isNull);
      expect(mgr.accessibleSpaces(agentA), isEmpty);
    });

    test('prevents contradictory agents + readOnly, webOpen reactivation, blend conversion, and paid circle access', () async {
      final owner = NetKeys.generate();
      final setup = await _makeCircle(ownerKeys: owner);
      final circles = setup.circles;
      final circle = setup.circle;

      // agents-only space refuses setReadOnly(true) and blends.enable().
      expect(await circles.setReadOnly(circle, setup.agents.seed, true), isFalse);
      expect(await circles.setSystemSpace(circle, setup.agents.seed), isFalse);
      expect(await circles.blends.enable(circle, setup.agents.seed), isFalse);
      expect(await circles.blends.enable(circle, setup.human.seed), isFalse);

      // Converting a web-open mixed space to agents permanently closes web (web: 0) so returning to mixed won't re-open it.
      final webSpace = setup.mixed.copyWith(extra: {'web': 123456789});
      final webManifest = await circle.manifest
          .next(spaces: [setup.human, webSpace, setup.agents])
          .signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b));
      final webCircle = circle.copyWith(manifest: webManifest);
      circles.all = [webCircle];
      expect(webCircle.space(webSpace.seed)!.webOpen, isTrue);

      expect(await circles.setAgentMode(webCircle, webSpace.seed, SpaceAgentMode.agents), isTrue);
      final afterAgents = circles.bySeed(webCircle.seed)!;
      expect(afterAgents.space(webSpace.seed)!.web, 0);
      expect(afterAgents.space(webSpace.seed)!.webOpen, isFalse);

      expect(await circles.setAgentMode(afterAgents, webSpace.seed, SpaceAgentMode.mixed), isTrue);
      final backToMixed = circles.bySeed(webCircle.seed)!;
      expect(backToMixed.space(webSpace.seed)!.webOpen, isFalse, reason: 'old web link must stay closed after returning to mixed');

      // Making a space read-only hides its web link without clearing the timestamp.
      // The agent-mode change must retire that link even while it is hidden.
      circles.all = [webCircle];
      expect(await circles.setReadOnly(webCircle, webSpace.seed, true), isTrue);
      final readOnly = circles.bySeed(webCircle.seed)!;
      expect(readOnly.space(webSpace.seed)!.webOpen, isFalse);
      expect(await circles.setAgentMode(readOnly, webSpace.seed, SpaceAgentMode.agents), isTrue);
      expect(await circles.setAgentMode(circles.bySeed(webCircle.seed)!, webSpace.seed, SpaceAgentMode.mixed), isTrue);
      expect(circles.bySeed(webCircle.seed)!.space(webSpace.seed)!.webOpen, isFalse);

      final files = await circles.addSpace(circles.bySeed(webCircle.seed)!, 'Documents', kind: SpaceKind.files);
      expect(await circles.setAgentMode(circles.bySeed(webCircle.seed)!, files!.seed, SpaceAgentMode.agents), isFalse);

      // Paid circles are excluded from accessibleSpaces (H5).
      final paidSetup = await _makeCircle(ownerKeys: owner, extra: {'pay': {'cents': 500}});
      final paidMgr = AgentsManager.forTest(secrets: MemoryFsStore(), circles: paidSetup.circles);
      final paidAgent = await paidMgr.create(name: 'Bot', signer: KeysSigner(owner), principalName: 'Marco');
      expect(paidMgr.accessibleSpaces(paidAgent), isEmpty);
    });

    test('H6: fails closed on unknown reply target in web-open space', () async {
      final owner = NetKeys.generate();
      final setup = await _makeCircle(ownerKeys: owner);
      final circles = setup.circles;
      final webSpace = setup.mixed.copyWith(extra: {'web': 123456789});
      final webManifest = await setup.circle.manifest
          .next(spaces: [setup.human, webSpace, setup.agents])
          .signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b));
      final webCircle = setup.circle.copyWith(manifest: webManifest);
      circles.all = [webCircle];

      final bus = _Bus();
      final speaker = _BusAgentSpeaker(bus, circles);
      final mgr = AgentsManager.forTest(secrets: MemoryFsStore(), speaker: speaker, circles: circles, roomLookup: (_) => null);
      addTearDown(speaker.stopAll);

      final agent = await mgr.create(name: 'WebSafe Bot', signer: KeysSigner(owner), principalName: 'Marco');
      final res = await mgr.sendAsAgent(
        agent,
        spaceId: AgentDelegation.spaceHandle(webSpace.seed),
        text: 'Replying without knowing visibility',
        replyTo: 'unknown-msg-id',
      );
      expect(res.message, isNull);
      expect(res.error, contains('visibility is unknown'));
    });

    test('H4 & secure tokens: tokens stay in FsStore (not AppState prefs), persist across restart, and expired agents can be removed', () async {
      final owner = NetKeys.generate();
      final app = AppState();
      final secrets = MemoryFsStore();
      var now = DateTime.fromMillisecondsSinceEpoch(1000000);

      final mgr1 = AgentsManager.forTest(secrets: secrets, now: () => now);
      await mgr1.start(app);
      final created = await mgr1.create(name: 'Persisted Bot', ttl: const Duration(hours: 1), signer: KeysSigner(owner), principalName: 'Marco');

      // Token must NOT appear in plaintext AppState prefs!
      expect(app.choice('agents_records_v2', ''), isNot(contains(created.token)));

      // Restart into a fresh AgentsManager sharing AppState + FsStore.
      final mgr2 = AgentsManager.forTest(secrets: secrets, now: () => now);
      await mgr2.start(app);
      expect((await mgr2.byToken(created.token))?.id, created.id);

      // Advance clock past expiry -> token invalid and removeRecord succeeds (deleting secrets).
      now = now.add(const Duration(hours: 2));
      expect(await mgr2.byToken(created.token), isNull);
      expect(await mgr2.removeRecord(created.id), isTrue);
      expect(mgr2.all, isEmpty);
      expect(await mgr2.keysFor(created.id), isNull);
    });
  });

  group('Scoped HTTP Agent API Gateway & polling pagination (C1, H3, H4, Medium)', () {
    test('enforces api_local x agents_gateway consent matrix, opaque IDs, and oldest-first burst polling', () async {
      final owner = NetKeys.generate();
      final setup = await _makeCircle(ownerKeys: owner);
      final circles = setup.circles;
      final circle = setup.circle;
      final bus = _Bus();
      final speaker = _BusAgentSpeaker(bus, circles);
      final humanRooms = <String, HangoutRoom>{};
      final secrets = MemoryFsStore();
      final mgr = AgentsManager.forTest(
        secrets: secrets,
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
        wireAgentRoomPolicies(r, circles: circles);
        await r.open();
        humanRooms[s.seed] = r;
      }

      final app = AppState()
        ..set('api_local', 'on')
        ..set('agents_gateway', 'off')
        ..set('api_port', '0');
      await startAgentsGateway(app);
      addTearDown(ApiServer.instance.stop);

      final agent = await mgr.create(name: 'CI Sync Agent', kind: 'custom', hue: 'cyan', signer: KeysSigner(owner), principalName: 'Marco');
      final at = ApiServer.instance.addresses.value!.first;
      final masterToken = ApiServer.token(app);
      final http = HttpClient();
      addTearDown(http.close);

      Future<(int, Map<String, dynamic>)> ask(String method, String path, {Object? body, String? auth}) async {
        final r = await http.openUrl(method, Uri.parse('http://$at$path'));
        if (auth != null) r.headers.set(HttpHeaders.authorizationHeader, 'Bearer $auth');
        if (body != null) r.write(jsonEncode(body));
        final res = await r.close();
        return (res.statusCode, (jsonDecode(await utf8.decoder.bind(res).join()) as Map).cast<String, dynamic>());
      }

      // H3: With api_local=on and agents_gateway=off, master token works while agent token is REJECTED (401)!
      final (sMaster, _) = await ask('POST', '/api/api.ping', body: {}, auth: masterToken);
      final (sAgentOff, _) = await ask('POST', '/api/agent.me', body: {}, auth: agent.token);
      expect([sMaster, sAgentOff], [200, 401]);

      // H7: Master agents.create rejects ttlHours <= 0 and empty scope lists.
      final (sBadTtl, _) = await ask('POST', '/api/agents.create', body: {'name': 'X', 'ttlHours': 0}, auth: masterToken);
      final (sEmptyScope, _) = await ask('POST', '/api/agents.create', body: {'name': 'X', 'circles': []}, auth: masterToken);
      expect([sBadTtl, sEmptyScope], [400, 400]);

      // Flip to api_local=off, agents_gateway=on -> agent works, master rejected (401)!
      app
        ..setFlag('api_local', false)
        ..setFlag('agents_gateway', true);
      await ApiServer.instance.apply(app);
      final at2 = ApiServer.instance.addresses.value!.first;

      Future<(int, Map<String, dynamic>)> ask2(String method, String path, {Object? body, String? auth}) async {
        final r = await http.openUrl(method, Uri.parse('http://$at2$path'));
        if (auth != null) r.headers.set(HttpHeaders.authorizationHeader, 'Bearer $auth');
        if (body != null) r.write(jsonEncode(body));
        final res = await r.close();
        return (res.statusCode, (jsonDecode(await utf8.decoder.bind(res).join()) as Map).cast<String, dynamic>());
      }

      final (sMasterOff, _) = await ask2('POST', '/api/api.ping', body: {}, auth: masterToken);
      expect(sMasterOff, 401);

      // C1: agent.spaces.list returns opaque 32-hex IDs and NEVER leaks raw seeds!
      final (sList, rList) = await ask2('POST', '/api/agent.spaces.list', body: {}, auth: agent.token);
      expect(sList, 200);
      final listJson = jsonEncode(rList);
      expect(listJson, isNot(contains(circle.seed)));
      expect(listJson, isNot(contains(setup.human.seed)));
      expect(listJson, isNot(contains(setup.mixed.seed)));
      expect(listJson, isNot(contains(setup.agents.seed)));

      final listed = (rList['result'] as List).cast<Map>();
      final agentsSpaceId = AgentDelegation.spaceHandle(setup.agents.seed);
      final mixedSpaceId = AgentDelegation.spaceHandle(setup.mixed.seed);
      final humanSpaceId = AgentDelegation.spaceHandle(setup.human.seed);
      expect(listed.map((x) => x['spaceId']).toSet(), {mixedSpaceId, agentsSpaceId});

      // Raw seed rejected; human space opaque ID rejected; master methods rejected.
      expect((await ask2('POST', '/api/agent.spaces.messages', body: {'spaceId': setup.agents.seed}, auth: agent.token)).$1, 403);
      expect((await ask2('POST', '/api/agent.spaces.messages', body: {'spaceId': humanSpaceId}, auth: agent.token)).$1, 403);
      expect((await ask2('POST', '/api/agents.list', body: {}, auth: agent.token)).$1, 403);

      // Send 5 messages in a burst and poll with limit: 2 -> oldest-first pagination delivers ALL 5 with zero gaps!
      for (var i = 1; i <= 5; i++) {
        final (sc, _) = await ask2('POST', '/api/agent.spaces.send', body: {'spaceId': agentsSpaceId, 'text': 'burst-$i'}, auth: agent.token);
        expect(sc, 200);
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final seenTexts = <String>[];
      var cursor = 0;
      String? cursorId;
      var pages = 0;
      while (pages < 5) {
        pages++;
        final (sc, res) = await ask2(
          'POST',
          '/api/agent.spaces.poll',
          body: {'after': cursor, 'afterId': ?cursorId, 'spaceId': agentsSpaceId, 'limit': 2, 'excludeSelf': false},
          auth: agent.token,
        );
        expect(sc, 200);
        final data = res['result'] as Map;
        for (final m in data['messages'] as List) {
          seenTexts.add((m as Map)['text'] as String);
        }
        cursor = data['cursor'] as int;
        cursorId = data['cursorId'] as String?;
        if (data['hasMore'] != true) break;
      }
      expect(seenTexts, ['burst-1', 'burst-2', 'burst-3', 'burst-4', 'burst-5']);
      expect(pages, 3);

      // A full page of our own posts must not hide the next incoming message.
      final room = humanRooms[setup.mixed.seed]!;
      await room.holds([
        for (var i = 0; i < 3; i++) HangoutMessage(id: 'a$i', from: agent.id, name: agent.name, text: 'ours', at: 10),
        for (var i = 0; i < 201; i++) HangoutMessage(id: 'b${i.toString().padLeft(3, '0')}', from: owner.id, name: 'Marco', text: 'message $i', at: 10),
      ]);
      Future<Map> poll(int limit, {String? afterId}) async {
        final (status, response) = await ask2(
          'POST',
          '/api/agent.spaces.poll',
          body: {'spaceId': mixedSpaceId, 'limit': limit, 'after': afterId == null ? 0 : 10, 'afterId': ?afterId},
          auth: agent.token,
        );
        expect(status, 200);
        return response['result'] as Map;
      }

      final small = await poll(2);
      expect((small['messages'] as List).map((m) => m['id']), ['b000', 'b001']);
      expect(small['hasMore'], isTrue);
      final full = await poll(200);
      expect(full['messages'], hasLength(200));
      expect(full['cursorId'], 'b199');
      expect(full['hasMore'], isTrue);
      final last = await poll(200, afterId: full['cursorId'] as String);
      expect((last['messages'] as List).single['id'], 'b200');
      expect(last['hasMore'], isFalse);
    });
  });

  group('Explicit agent UI & space mode indicators', () {
    testWidgets('new agent form exposes scope and expiration before creation', (tester) async {
      final app = AppState();
      await pumpScreen(tester, await loadSheet(tester), NewAgentScreen(app: app), app);
      expect(find.byKey(const ValueKey('new-agent-name')), findsOneWidget);
      expect(find.byKey(const ValueKey('new-agent-circle')), findsOneWidget);
      expect(find.byKey(const ValueKey('new-agent-ttl')), findsOneWidget);
      expect(find.text('All circles'), findsOneWidget);
      expect(find.text('Never (until revoked)'), findsOneWidget);
    });

    testWidgets('agent details list only authorized spaces and disable copy actions on revocation', (tester) async {
      final sheet = await loadSheet(tester);
      final owner = NetKeys.generate();
      final setup = (await tester.runAsync(() => _makeCircle(ownerKeys: owner)))!;
      final previous = AgentsManager.instance;
      final mgr = AgentsManager.forTest(circles: setup.circles, roomLookup: (_) => null);
      AgentsManager.instance = mgr;
      addTearDown(() => AgentsManager.instance = previous);
      final agent = (await tester.runAsync(() => mgr.create(name: 'Build Bot', signer: KeysSigner(owner), principalName: 'Marco')))!;
      final app = AppState();
      await pumpScreen(tester, sheet, AgentDetailScreen(agentId: agent.id, app: app), app, size: const Size(440, 1200));
      SettingRow action(String key) => tester.widget<SettingRow>(find.byKey(ValueKey(key)));
      Finder spaceRow(CircleSpace space) => find.byWidgetPredicate((widget) => widget is SettingRow && widget.label == '# ${space.name}');
      expect(action('agent-copy-token').onPress, isNotNull);
      expect(action('agent-copy-mcp').onPress, isNotNull);
      expect(spaceRow(setup.mixed), findsOneWidget);
      expect(spaceRow(setup.agents), findsOneWidget);
      expect(spaceRow(setup.human), findsNothing);
      expect(await tester.runAsync(() => mgr.revoke(agent.id)), isTrue);
      await tester.pump();
      expect(action('agent-copy-token').onPress, isNull);
      expect(action('agent-copy-mcp').onPress, isNull);
      expect(spaceRow(setup.mixed), findsNothing);
      expect(find.byKey(const ValueKey('agent-remove')), findsOneWidget);
    });

    testWidgets('space mode pills label restricted spaces and omit the default mixed label', (tester) async {
      await pumpScreen(tester, await loadSheet(tester), const Column(children: [
        SpaceAgentModePill(mode: SpaceAgentMode.human),
        SpaceAgentModePill(mode: SpaceAgentMode.agents, compact: true),
        SpaceAgentModePill(mode: SpaceAgentMode.mixed),
      ]), AppState());
      expect(find.text('Human only'), findsOneWidget);
      expect(find.text('Agents only'), findsOneWidget);
      expect(find.text('Mixed'), findsNothing);
    });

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
      wireAgentRoomPolicies(room, circles: circles);
      final agentRoom = HangoutRoom(channel: agentsChannel, route: bus.routeFor(agentKeys.id), name: 'Claude Code (via Sara)', signer: KeysSigner(agentKeys), store: MemoryHangoutStore(), bare: true);
      wireAgentRoomPolicies(agentRoom, circles: circles);
      await tester.runAsync(() async {
        await room.open();
        await agentRoom.open();
        final msgId = NetCrypto.hex(NetCrypto.randomBytes(8));
        final msgAt = agentRoom.nextMessageTime();
        final bound = await AgentAttribution(delegation: del).bind(
          signer: KeysSigner(agentKeys),
          chatRoom: agentsChannel.chatRoom,
          messageId: msgId,
          at: msgAt,
        );
        final sent = await agentRoom.sendWith(id: msgId, at: msgAt, text: 'Schema migration done', agent: bound);
        expect(sent, isTrue);
        final until = DateTime.now().add(const Duration(seconds: 3));
        while ((room.messages.isEmpty || room.loadingHistory) && DateTime.now().isBefore(until)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      });
      expect(room.messages.length, 1, reason: 'observer room should receive the message-bound delegated agent message');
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
