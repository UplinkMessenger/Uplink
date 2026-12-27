// A machine that is building something else takes its time over 290 MB of conversation.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/claude/claude_agent.dart';
import 'package:ghost_messaging/claude/claude_dm.dart';
import 'package:ghost_messaging/claude/claude_network.dart';
import 'package:ghost_messaging/claude/claude_runner.dart';
import 'package:ghost_messaging/friends/buddies.dart' show Buddies;
import 'package:ghost_messaging/me/me.dart' show Me;
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/hub_link.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/own_room.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/voice/remote_call.dart';
import 'package:ghost_messaging/voice/voice.dart' show VoiceChannel;
import 'package:ghost_relay/federation.dart';
import 'package:ghost_relay/hub.dart';

import '../support/listed_friends.dart';
import '../support/network.dart' show saysNothing;
import '../support/relay_app.dart' show DeviceLink;

/// The sixth performance audit, batch "assistants" (lib/claude, lib/voice/remote_call.dart): what a task's line of what
/// it is doing now, and a call's word that it is still on, leave at the relay and cost the account's other devices; and
/// what keeping and sending a task's whole conversation costs the isolate that draws. Each measurement prints
/// `PERF|<finding>|<what>|<number>|<unit>`, a count every time, never a time.
void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// Waits for [ok], however long the machine takes (thirty seconds at most), not for a length of time.
Future<void> _until(bool Function() ok, String what) async {
  final end = DateTime.now().add(const Duration(seconds: 30));
  while (!ok() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(ok(), isTrue, reason: what);
}

// --- assistants1: the relays, the app's own routes and the account's other device ---------------------------------------

/// A connection as the relay holds it, telling [heard] of each packet the app says on it: its kind (Hub.toPeer, to a
/// person or the account's own name; Hub.toRoom, to whoever is in a room now) and its length.
class _Tapped implements HubSocket {
  _Tapped(this._ws, this.heard, this.handed);
  final WebSocket _ws;
  final void Function(int kind, int length) heard;

  /// Told of each packet the relay hands to the app.
  final void Function() handed;

  @override
  Stream<Object?> get incoming => _ws.map((said) {
        if (said is List<int> && said.isNotEmpty) heard(said.first, said.length);
        return said;
      });
  /// Closed by the relay: Dart says a WebSocket is open until the far end answers its Close, but nothing more may be
  /// written to it from then on, as the relay's own connections have it (_WebSocketHubSocket, services/relay/lib/hub.dart).
  bool _closing = false;

  @override
  void add(Object data) {
    if (data is List<int>) handed();
    _ws.add(data);
  }

  @override
  bool get isOpen => !_closing && _ws.readyState == WebSocket.open;
  @override
  Future<void> close([int? code, String? reason]) {
    _closing = true;
    return _ws.close(code, reason);
  }
}

/// A relay on this machine, over real WebSockets, counting the packets each connection to it says.
class _Relay {
  _Relay._(this._server, this.hub, this.url);
  final HttpServer _server;
  final Hub hub;
  final String url;

  /// Each connection's packets, in the order the connections were made: how many of each kind, and their bytes.
  final said = <({Map<int, int> packets, Map<int, int> bytes})>[];

  /// How many packets the relay handed to each.
  final handed = <int>[];

  static Future<_Relay> open() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = 'ws://127.0.0.1:${server.port}/hub';
    final r = _Relay._(server, Hub(federation: Federation(config: FedConfig(mode: FedMode.open, publicHub: url))), url);
    server.listen((request) async {
      final one = (packets: <int, int>{}, bytes: <int, int>{});
      final number = r.said.length;
      r.said.add(one);
      r.handed.add(0);
      r.hub.attach(_Tapped(await WebSocketTransformer.upgrade(request), (kind, length) {
        one.packets[kind] = (one.packets[kind] ?? 0) + 1;
        one.bytes[kind] = (one.bytes[kind] ?? 0) + length;
      }, () => r.handed[number]++));
    });
    return r;
  }

  int packets(int connection, int kind) => said[connection].packets[kind] ?? 0;
  int bytes(int connection, int kind) => said[connection].bytes[kind] ?? 0;

  Future<void> close() async {
    hub.stop();
    await _server.close(force: true);
  }
}

class _Book implements PeerBook {
  _Book(this.me);
  final Peer me;
  @override
  Peer? byId(String id) => id == me.id ? me : null;
  @override
  Iterable<Peer> get people => [me];
}

/// This account's own name, by which what its other devices say is known for theirs.
class _Mine extends Buddies {
  _Mine(this.id) : super(ListedFriends());
  final String id;
  @override
  ({String id, String key}) get me => (id: id, key: '');
}

/// The account's other device: its routes, the account's own room as it is in it, and what it is told, by either.
typedef _Phone = ({Switchboard board, HubCarrier hub, OwnRoom own, List<Received> got});

/// One end of a link straight between two of the account's devices (the local network's), while it has an [other].
class _Link implements Carrier, LiveLinks {
  _Link(this.me);
  final String me;
  _Link? other;
  final _came = StreamController<Arrived>.broadcast();

  @override
  String get id => 'lan';
  @override
  String get name => 'Local network';
  @override
  String get about => '';
  @override
  CarrierTraits get traits => const CarrierTraits(maxPacket: HubCarrier.maxPacket);
  @override
  final ValueNotifier<CarrierState> state = ValueNotifier(CarrierState.up);
  @override
  String? get problem => null;
  @override
  Stream<Arrived> get arrived => _came.stream;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  bool reaches(Peer peer) => peer.id == me;
  @override
  bool linked(Peer peer) => other != null && peer.id == me;
  @override
  bool get linkedToSomeone => false;
  @override
  Future<Handed> send(Peer peer, Uint8List packet) => sendLinked(peer, packet);
  @override
  Future<Handed> sendOn(Peer peer, Object? line, Uint8List packet) => sendLinked(peer, packet);
  @override
  Future<Handed> sendLinked(Peer peer, Uint8List packet) async {
    if (!linked(peer)) throw CarrierError('no link to them is open');
    other!._came.add(Arrived(id, packet, from: me));
    return Handed.passed;
  }
}

/// A device's own call.
class _Here extends ChangeNotifier implements RemoteCallHere {
  VoiceChannel? channel;
  bool muted = false;

  @override
  ({VoiceChannel channel, bool muted, bool deafened, bool locked, int volume})? get now => channel == null ? null : (channel: channel!, muted: muted, deafened: false, locked: false, volume: 100);
  @override
  Listenable get changes => this;
  @override
  void setMuted(bool on) {
    muted = on;
    notifyListeners();
  }

  @override
  void setDeafened(bool on) {}
  @override
  void setVolume(int percent) {}
  @override
  Future<void> leave() async {
    channel = null;
    notifyListeners();
  }

  @override
  Future<void> join(VoiceChannel channel) async {}
}

/// What a call here has said to the account's other devices, and which of it as a beat, to those that are there alone.
class _Saying implements RemoteCallPort {
  final said = <({Map<String, Object?> body, bool live})>[];
  @override
  String get device => 'mac-1';
  @override
  String get deviceName => 'Mac';
  @override
  Future<void> sendMine(Envelope envelope, {bool live = false}) async => said.add((body: envelope.body, live: live));
}

/// A call here with the core's clock advanced one beat at a time. The two startup probes are held back.
class _Call {
  _Call(_Here here, {RemoteCallPort? port}) {
    seat = AppCore(now: () => _clock, timer: (after, wake) {
      if (after > const Duration(seconds: 1)) said = true;
      final due = _clock.add(after);
      return Timer(after, () {
        if (_clock.isBefore(due)) _clock = due;
        wake();
      });
    });
    call = RemoteCall(here: here, port: port, seat: seat, probe: false)..watch();
    addTearDown(seat.end);
  }

  late final AppCore seat;
  late final RemoteCall call;
  bool said = false;
  DateTime _clock = DateTime.now();

  Future<void> beat({VoidCallback? justBefore}) async {
    final next = _clock.add(const Duration(seconds: 20));
    if (justBefore != null) {
      // A notification queues a core turn. Deliver it while the beat is still in the future,
      // within the 150 ms in which the call normally groups several changes.
      _clock = next.subtract(const Duration(milliseconds: 1));
      justBefore();
      await seat.running.settled;
    }
    _clock = next;
    await seat.running.settled;
  }
}

// --- assistants2 and 3: a device that hears another's task --------------------------------------------------------------

/// The chat's port on a device, counting what it is given to keep; what it sends the [other] device hears, as JSON.
class _Kept implements ClaudeDmPort {
  static var _clock = 1764900000000;
  String kept = '';
  int writes = 0, bytes = 0;
  ClaudeDm? other;

  @override
  String read() => kept;
  @override
  void write(String json) {
    kept = json;
    writes++;
    bytes += json.length;
  }

  @override
  int now() => _clock += 1;

  /// What it was asked to send, and how.
  final sent = <({Map<String, Object?> body, bool keep, bool live})>[];
  @override
  Future<bool> send(String packetKind, Map<String, Object?> body, core.TaskWay way) async {
    sent.add((body: body, keep: way == core.TaskWay.kept, live: way == core.TaskWay.line));
    other?.heard((jsonDecode(jsonEncode(body)) as Map).cast<String, Object?>());
    return true;
  }
}

/// A chat of [messages] on the device it is heard on, about 3 KB each: at a hundred, the owner's own size.
Future<({ClaudeDm dm, _Kept port})> _chat({int messages = 100}) async {
  final port = _Kept();
  final dm = ClaudeDm(port);
  for (var i = 0; i < messages; i++) {
    await dm.heard({'m': ClaudeMessage(id: 'm$i', by: i.isEven ? ClaudeBy.me : ClaudeBy.claude, text: 'Message $i. ${'Words of a step, and what came of it. ' * 80}', at: 1764800000000 + i, root: i.isEven ? null : 'm${i - 1}').toJson()});
  }
  return (dm: dm, port: port);
}

// --- assistants4 and 5: a task's whole conversation ---------------------------------------------------------------------

/// A picture of [length] characters, as a browser's screenshot is held; each one's own.
Map<String, Object?> _picture(int i, int length) => {
      'type': 'image',
      'source': {'type': 'base64', 'media_type': 'image/png', 'data': '$i${'iVBORw0KGgoAAAANSUhEUg/+' * (length ~/ 24)}'},
    };

/// A conversation holding [pictures] of [length] characters: a request, then a step for each.
List<Map<String, Object?>> _conversation({required int pictures, required int length}) => [
      {
        'role': 'user',
        'content': [
          {'type': 'text', 'text': 'Look at each page, and say what is wrong: "naïve" \u{1F642} \\ \n'},
        ],
      },
      for (var i = 0; i < pictures; i++) ...[
        {
          'role': 'assistant',
          'content': [
            {'type': 'tool_use', 'id': 'p$i', 'name': 'str_replace_based_edit_tool', 'input': {'command': 'view', 'path': 'shot$i.png'}},
          ],
        },
        {
          'role': 'user',
          'content': [
            {'type': 'tool_result', 'tool_use_id': 'p$i', 'content': [_picture(i, length)]},
          ],
        },
      ],
    ];

/// A server on this machine in Anthropic's place, asked by the app's own HTTP ([ClaudeAgent.http]): it answers the first
/// request with a command to run and the next with its last words. What it was asked, byte for byte.
class _Anthropic {
  _Anthropic._(this._server);
  final HttpServer _server;
  final asked = <Uint8List>[];

  static Future<_Anthropic> open() async {
    final a = _Anthropic._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    a._server.listen((request) async {
      final bytes = BytesBuilder(copy: false);
      await request.forEach(bytes.add);
      a.asked.add(bytes.takeBytes());
      final first = a.asked.length == 1;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'model': 'claude-opus-5-5',
        'content': [
          if (first) {'type': 'tool_use', 'id': 'last', 'name': 'bash', 'input': {'command': 'make'}} else {'type': 'text', 'text': 'Done.'},
        ],
        'stop_reason': first ? 'tool_use' : 'end_turn',
        'usage': {'input_tokens': 10, 'output_tokens': 10},
      }));
      await request.response.close();
    });
    return a;
  }

  Future<({int status, String body})> send(String method, Uri url, Map<String, String> headers, String? body) => ClaudeAgent.http(method, Uri.parse('http://127.0.0.1:${_server.port}${url.path}'), headers, body);

  Future<void> close() => _server.close(force: true);
}

/// An agent whose commands all say "ok", each once [during] is over.
ClaudeAgent _agent(ClaudeApiSend send, {Future<void> Function()? during}) => ClaudeAgent(
      setup: const ClaudeDeskSetup(folder: '/code'),
      key: 'sk-ant-test-1',
      root: '/code',
      send: send,
      shell: FakeClaudeShell((_) async {
        await during?.call();
        return (code: 0, out: 'ok');
      }),
    );

Future<ClaudeDm> _reload(_Kept port) async {
  final dm = ClaudeDm(_Kept()..kept = port.kept);
  await dm.running.settled;
  return dm;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The app's own routes (lib/net/net.dart) against a relay on this machine, as test/net/own_room_test.dart holds them: only
  // the phone is stood in for (its key, its signing, its secret store).
  group('assistants1: lines meant for the devices that are there', () {
    late NetKeys keys;
    late Uint8List mine;
    late Map<String, String> secrets;
    final relays = <_Relay>[];
    final stops = <Future<void> Function()>[];

    setUp(() {
      // Real sockets to the relays: the test binding answers every HTTP request 400 otherwise.
      HttpOverrides.global = null;
      keys = NetKeys.generate();
      mine = NetCrypto.randomBytes(32);
      secrets = {Me.mineSecret: NetCrypto.hex(mine)};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        final a = call.arguments is Map ? call.arguments as Map : const {};
        switch (call.method) {
          case 'netIdentity':
            return {'id': keys.id, 'key': base64Encode(keys.public)};
          case 'netSign':
            return NetCrypto.sign(keys, (a['message'] as List).cast<int>());
          case 'netPeers' || 'netSmsDrain':
            return const <Object>[];
          case 'secretKeep':
            final value = '${a['value'] ?? ''}';
            value.isEmpty ? secrets.remove('${a['name']}') : secrets['${a['name']}'] = value;
            return null;
          case 'secretRead':
            return secrets['${a['name']}'];
        }
        return null;
      });
    });
    tearDown(() async {
      for (final stop in stops.reversed) {
        await stop();
      }
      stops.clear();
      await Net.instance.shutdown();
      for (final r in relays) {
        await r.close();
      }
      relays.clear();
      HubCarrier.device = '';
    });

    /// The app on a relay of its own and in its account's own room, with a task of its Claude chat running and in a call:
    /// both said to the account's other devices already.
    Future<({_Relay relay, ClaudeDm dm, String task, _Here here, _Call call})> atWork({Future<void> Function(_Relay relay)? first}) async {
      final r = await _Relay.open();
      relays.add(r);
      final app = AppState()..set('net_hub', r.url);
      await Net.instance.start(app);
      await Net.instance.want('test', true);
      await _until(() => Net.instance.own?.joined ?? false, 'the app never came into the account\'s own room: ${Net.instance.hub?.problem} ${Net.instance.error}');
      await first?.call(r);
      final dm = ClaudeDm(AppClaudeDmPort(app));
      stops.add(() async => dm.dispose());
      final task = await dm.write('Release it');
      await dm.say(dm.stateOf(task).copyWith(status: ClaudeTaskStatus.running, runner: 'Mac', doing: 'Starting'));
      final here = _Here()..channel = const VoiceChannel(seed: '7777777777777777777777777777777777777777777777777777777777777777', name: 'Friday hang');
      final call = _Call(here);
      stops.add(() async => call.call.dispose());
      await _until(() => call.said, 'the call here was never said');
      return (relay: r, dm: dm, task: task, here: here, call: call);
    }

    /// The account's other device, on [r] and in the account's own room.
    Future<_Phone> phoneOn(_Relay r) async {
      final hub = HubCarrier(url: r.url, signer: KeysSigner(keys), retry: const Duration(milliseconds: 50), dial: (u) async => DeviceLink(await dialHub(u), 'phone'));
      final board = Switchboard(me: keys.id, peers: _Book(Peer(id: keys.id, key: mine)), carriers: [hub], core: hub.core);
      final own = OwnRoom(hub: hub, key: mine, device: 'phone', pace: saysNothing);
      final got = <Received>[];
      board.received.listen(got.add);
      stops.add(() async {
        own.dispose();
        await hub.stop();
        await board.dispose();
      });
      await hub.start();
      await _until(() => own.joined, 'the phone never came into the account\'s own room: ${hub.problem}');
      return (board: board, hub: hub, own: own, got: got);
    }

    /// Says [body] from [phone] to whoever is in the account's own room now, and nobody else.
    Future<void> phoneSays(_Phone phone, String kind, Map<String, Object?> body) => phone.board.send(Peer(id: keys.id, key: mine), Envelope(kind: kind, body: body, ack: false), only: const {OwnRoom.liveId});

    var marks = 0;

    /// Once everything this device was asked to say before now has reached the relay: [live] packets for whoever is in
    /// the account's room, counted there; then one more by the relay, its answer back.
    Future<void> gone(_Relay r, {required int live}) async {
      await _until(() => r.packets(0, Hub.toRoom) >= live, 'only ${r.packets(0, Hub.toRoom)} of $live packets for the account\'s room came');
      final d = await Net.instance.sendMine(Envelope(kind: 'mark', body: {'n': ++marks}, ack: false), hubOnly: true);
      expect(d.sent, isTrue, reason: '$d');
    }

    /// Fifty lines of what the task is doing now, and ten beats of the call.
    Future<void> sixty(ClaudeDm dm, String task, _Call call) async {
      for (var i = 0; i < 50; i++) {
        await dm.say(dm.stateOf(task).copyWith(doing: 'Running step $i'), live: true);
      }
      for (var i = 0; i < 10; i++) {
        await call.beat();
      }
    }

    test('with no other device of the account there: what the relay keeps for one, and is asked to carry', () async {
      final (:relay, :dm, :task, :here, :call) = await atWork();
      await gone(relay, live: 1);
      var held = relay.hub.heldFor(keys.id);
      var room = relay.packets(0, Hub.toRoom), peer = relay.packets(0, Hub.toPeer), bytes = relay.bytes(0, Hub.toPeer);
      await sixty(dm, task, call);
      await gone(relay, live: room + 60);
      // (Less the mark.)
      final kept = relay.hub.heldFor(keys.id) - held - 1;
      perf('assistants1', 'packets the relay keeps for a device that is away, for 50 "doing" lines and 10 call beats', kept, 'packets');
      perf('assistants1', 'packets the computer seals and says to the relay for those 60, with no other device there', relay.packets(0, Hub.toRoom) - room + relay.packets(0, Hub.toPeer) - peer - 1, 'packets');
      perf('assistants1', 'bytes of those 60 left in the relay\'s mailbox, all handed to the phone as it opens', kept == 0 ? 0 : relay.bytes(0, Hub.toPeer) - bytes, 'bytes');
      // Before: all 60 kept, and 120 packets said, by the relay and by the room.
      expect(kept, 0);
      expect(relay.packets(0, Hub.toRoom) - room + relay.packets(0, Hub.toPeer) - peer - 1, 60);

      // What does change something is kept for the device that is away, as ever.
      held = relay.hub.heldFor(keys.id);
      await dm.say(dm.stateOf(task).copyWith(status: ClaudeTaskStatus.done, doing: ''));
      await _until(() => relay.hub.heldFor(keys.id) == held + 1, 'a task\'s end was not kept');
      room = relay.packets(0, Hub.toRoom);
      await here.leave();
      await gone(relay, live: room + 1);
      expect(relay.hub.heldFor(keys.id), held + 3, reason: 'the task\'s end, the call\'s end and the mark');
    });

    test('with another device there, on the relay and in the room: how many copies of each it is handed', () async {
      late final _Phone phone;
      final (:relay, :dm, :task, here: _, :call) = await atWork(first: (r) async => phone = await phoneOn(r));
      final (:board, hub: _, own: _, :got) = phone;
      int lines() => got.where((x) => x.envelope.kind == 'claude-dm-live').length;
      int beats() => got.where((x) => x.envelope.kind == 'voice' && x.envelope.body['t'] == 'rcs').length;
      await _until(() => beats() == 1 && got.any((x) => x.envelope.kind == 'claude-dm'), 'the phone never heard the call\'s first word');
      await gone(relay, live: 1);
      await _until(() => got.any((x) => x.envelope.kind == 'mark' && x.envelope.body['n'] == marks), 'the mark never came');
      final had = relay.handed[1];
      final answered = relay.packets(1, Hub.toRoom) + relay.packets(1, Hub.toPeer);
      final room = relay.packets(0, Hub.toRoom);
      await sixty(dm, task, call);
      await gone(relay, live: room + 60);
      await _until(() => lines() == 50 && beats() == 11 && got.any((x) => x.envelope.kind == 'mark' && x.envelope.body['n'] == marks), 'the phone heard ${lines()} lines and ${beats()} beats');
      // Each is passed on once, however many copies of it come, in the order they were said, as the newest wins.
      expect(got.lastWhere((x) => x.envelope.kind == 'claude-dm-live').envelope.body['s'], containsPair('d', 'Running step 49'));
      // The phone's own answers are back at the relay once its own mark is.
      final copies = relay.handed[1] - had;
      await board.send(Peer(id: keys.id, key: mine), Envelope(kind: 'mark', body: const {'n': 'phone'}, ack: false), only: const {'hub'});
      final said = relay.packets(1, Hub.toRoom) + relay.packets(1, Hub.toPeer) - answered - 1;
      perf('assistants1', 'copies another open device is handed, and opens, of 50 "doing" lines and 10 call beats', copies - 1, 'packets');
      perf('assistants1', 'answers it seals and sends back for those 60', said, 'packets');
      // Before: two copies of each, sealed apart, and an answer to every one of them.
      expect(copies - 1, 60);
      expect(said, 0);
    });

    test('a device that comes back, and asks, is told how the task and the call stand, though none of it was kept', () async {
      late final _Phone phone;
      final (:relay, :dm, :task, here: _, :call) = await atWork(first: (r) async => phone = await phoneOn(r));
      // The app's own ears for its other devices: the chat's, and the call's as lib/voice/channels.dart has them.
      Buddies.instance = _Mine(keys.id);
      stops.add(() async => Buddies.instance = null);
      AppClaudeDmPort(AppState()).listen(dm);
      void calls(Received r) {
        if (r.envelope.kind == 'voice') call.call.received(r.envelope.body, mine: r.peer.id == keys.id, at: r.envelope.at);
      }

      Net.instance.listen(calls);
      stops.add(() async => Net.instance.unlisten(calls));
      await dm.here('Mac');
      await gone(relay, live: 2);
      await _until(() => phone.got.any((x) => x.envelope.kind == 'mark'), 'the mark never came');

      await phone.hub.stop();
      await _until(() => relay.hub.connected == 1, 'the phone never went');
      final held = relay.hub.heldFor(keys.id), room = relay.packets(0, Hub.toRoom);
      await sixty(dm, task, call);
      await gone(relay, live: room + 60);
      expect(relay.hub.heldFor(keys.id), held + 1, reason: 'the mark alone');
      phone.got.clear();
      await phone.hub.start();
      await _until(() => phone.own.joined && phone.got.any((x) => x.envelope.kind == 'mark'), 'the phone never came back');
      expect([for (final x in phone.got) x.envelope.kind], everyElement(isNot(anyOf('claude-dm-live', 'voice'))));

      // As RemoteCall asks, there (the next test).
      await phoneSays(phone, 'voice', const {'t': 'rcq', 'd': 'phone'});
      Received? told(String kind) => phone.got.where((x) => x.envelope.kind == kind).firstOrNull;
      await _until(() => told('claude-dm-live') != null && told('voice') != null, 'the phone was told only ${[for (final x in phone.got) x.envelope.kind]}');
      expect(told('claude-dm-live')!.envelope.body['s'], allOf(containsPair('k', task), containsPair('s', 'running'), containsPair('d', 'Running step 49')));
      expect(told('claude-dm-live')!.via, OwnRoom.liveId);
      expect(told('voice')!.envelope.body, allOf(containsPair('t', 'rcs'), containsPair('n', isNotEmpty), containsPair('m', 0)));
    });

    test('a device that comes back into the account\'s own room asks the others there, once, where it has any', () async {
      final (:relay, dm: _, task: _, here: _, call: _) = await atWork();
      final own = Net.instance.own!;
      Future<void> awayAndBack() async {
        await Net.instance.hub!.stop();
        await _until(() => !own.joined, 'this device never left the room');
        await Net.instance.hub!.start();
        await _until(() => own.joined, 'this device never came back into it');
      }

      Future<void> mark() async => expect((await Net.instance.sendMine(Envelope(kind: 'mark', body: {'n': ++marks}, ack: false), room: 'live', relay: false)).sent, isTrue);

      // What is asked, as it is asked: beside the app's own, which goes on the wire.
      final asks = _Saying(), watching = _Call(_Here(), port: asks);
      stops.add(() async => watching.call.dispose());
      expect(own.siblings, isFalse);
      await awayAndBack();
      expect(asks.said, isEmpty, reason: 'no other device has ever been heard');

      final phone = await phoneOn(relay);
      int asked() => phone.got.where((x) => x.envelope.kind == 'voice' && x.envelope.body['t'] == 'rcq').length;
      await phoneSays(phone, 'mark', const {'n': 'phone'});
      await _until(() => own.siblings, 'the phone was never heard');
      await mark();
      await _until(() => phone.got.any((x) => x.envelope.body['n'] == marks), 'the mark never came');
      expect(asked(), 0, reason: 'heard for the first time, and nobody has come back');
      final held = relay.hub.heldFor(keys.id);
      await awayAndBack();
      await _until(() => asked() > 0, 'the phone was never asked');
      await mark();
      await _until(() => phone.got.any((x) => x.envelope.body['n'] == marks), 'the mark never came');
      expect(asked(), 1);
      expect([for (final s in asks.said) (s.body['t'], s.live)], [('rcq', true)]);
      expect(phone.got.lastWhere((x) => x.envelope.body['t'] == 'rcq').via, OwnRoom.liveId);
      expect(relay.hub.heldFor(keys.id), held, reason: 'and nothing of it is kept');
    });

    test('a device that can\'t reach a relay, linked straight to this one, hears what the task is doing by that, as ever', () async {
      final (:relay, :dm, :task, here: _, call: _) = await atWork();
      final near = _Link(keys.id), far = _Link(keys.id);
      Net.instance.board!.add(near);
      final board = Switchboard(me: keys.id, peers: _Book(Peer(id: keys.id, key: mine)), carriers: [far]);
      stops.add(board.dispose);
      final heard = <Object?>[];
      board.received.listen((r) {
        if (r.envelope.kind == 'claude-dm-live') heard.add((r.envelope.body['s'] as Map)['d']);
      });
      await gone(relay, live: 1);
      final held = relay.hub.heldFor(keys.id);
      await dm.say(dm.stateOf(task).copyWith(doing: 'Running make'), live: true);
      await gone(relay, live: 2);
      near.other = far;
      far.other = near;
      await dm.say(dm.stateOf(task).copyWith(doing: 'Running tests'), live: true);
      await _until(() => heard.isNotEmpty, 'the linked device heard nothing');
      expect(heard, ['Running tests'], reason: 'by a link that is open, and none is dialled for a line');
      await gone(relay, live: 3);
      expect(relay.hub.heldFor(keys.id), held + 2, reason: 'the two marks alone');
    });

    test('where this device is not in the account\'s own room just now, the relay carries them as ever', () async {
      final (:relay, :dm, :task, here: _, :call) = await atWork();
      await gone(relay, live: 1);
      final held = relay.hub.heldFor(keys.id);
      Net.instance.own!.dispose();
      await sixty(dm, task, call);
      await _until(() => relay.hub.heldFor(keys.id) >= held + 60, 'the relay was handed ${relay.hub.heldFor(keys.id) - held} of the 60');
      await gone(relay, live: 0);
      expect(relay.hub.heldFor(keys.id), held + 61, reason: 'each once, and the mark');
    });
  });

  group('assistants1: what is said to the devices that are there alone', () {
    test('a task\'s line of what it is doing now, and nothing else of the chat', () async {
      final (:dm, :port) = await _chat(messages: 2);
      Future<List<(String, bool, bool)>> said(Future<void> Function() during) async {
        port.sent.clear();
        await during();
        return [for (final s in port.sent) (s.body.keys.single, s.keep, s.live)];
      }

      expect(await said(() => dm.say(dm.stateOf('m0').copyWith(status: ClaudeTaskStatus.running, runner: 'Mac', doing: 'Starting'))), [('s', true, false)]);
      expect(await said(() => dm.say(dm.stateOf('m0').copyWith(doing: 'Running make'), live: true)), [('s', false, true)]);
      expect(await said(() => dm.write('Hurry', root: 'm0')), [('m', true, false)]);
      expect(await said(() => dm.archive('m0')), [('a', true, false)]);
      expect(await said(() => dm.here('Mac')), [('here', false, false)]);
      // A device that asks may have only just signed in, and not be in the room yet: all it is told goes by the relay too.
      port.sent.clear();
      await dm.heard({'ask': 1});
      await _until(() => port.sent.length >= 6, 'the device has not received the whole chat');
      // Only the task waits for its status. Replies and the archive flag are stored by id.
      expect([for (final s in port.sent) s.body.keys.single], ['here', 's', 'm', 'm', 'a', 'm']);
      expect(port.sent[1].body['s'], dm.stateOf('m0').toJson());
      expect((port.sent[4].body['a'] as Map)['k'], 'm0');
      expect((port.sent.last.body['m'] as Map)['i'], 'm0');
      expect(port.sent.any((s) => s.keep || s.live), isFalse);
      final receiver = ClaudeDm(_Kept());
      addTearDown(receiver.dispose);
      for (final packet in port.sent) {
        await receiver.heard(packet.body);
      }
      expect(receiver.messages.map((m) => m.id), dm.messages.map((m) => m.id));
      expect(receiver.stateOf('m0').toJson(), dm.stateOf('m0').toJson());
      expect(receiver.archived('m0'), isTrue);

      // One that has come back is told how the tasks at work on this computer stand, as they stand, and no others.
      await dm.heard({'s': ClaudeTaskState(task: 'm1', status: ClaudeTaskStatus.running, at: dm.stateOf('m0').at + 1, runner: 'PC', doing: 'Running tests').toJson()});
      port.writes = 0;
      expect(await said(dm.sayRunning), [('s', false, true)]);
      expect(port.sent.single.body['s'], dm.stateOf('m0').toJson());
      expect(port.writes, 0);
      await dm.say(dm.stateOf('m0').copyWith(status: ClaudeTaskStatus.done, doing: ''));
      expect(await said(dm.sayRunning), isEmpty);
      dm.dispose();
    });

    test('a call\'s beat, and nothing else of it: not its first word, a change, an answer or its end', () async {
      final here = _Here()..channel = const VoiceChannel(seed: '7777777777777777777777777777777777777777777777777777777777777777', name: 'Friday hang');
      final port = _Saying();
      final call = _Call(here, port: port);
      addTearDown(call.call.dispose);
      await _until(() => call.said, 'the call here was never said');
      expect([for (final s in port.said) (s.body['t'], s.body['m'], s.live)], [('rcs', 0, false)]);
      port.said.clear();
      await call.beat();
      await call.beat();
      // Another device has just started, and asks.
      await call.call.received({'t': 'rcq', 'd': 'phone-1'}, mine: true);
      expect([for (final s in port.said) (s.body['t'], s.body['m'], s.live)], [('rcs', 0, true), ('rcs', 0, true), ('rcs', 0, false)]);
      port.said.clear();
      // Muted, and the beat comes before that has been said: it is what says so, to every device, and the change's own
      // word a moment after has nothing to add.
      await call.beat(justBefore: () => here.setMuted(true));
      expect([for (final s in port.said) (s.body['t'], s.body['m'], s.live)], [('rcs', 1, false)]);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await call.beat();
      expect([for (final s in port.said) (s.body['t'], s.body['m'], s.live)], [('rcs', 1, false), ('rcs', 1, true)]);
      port.said.clear();
      await here.leave();
      await _until(() => port.said.isNotEmpty, 'the call\'s end was never said');
      expect([for (final s in port.said) (s.body['t'], s.body['e'], s.live)], [('rcs', 1, false)]);
    });
  });

  test('assistants1: a beat that comes behind what was said after it, by a quicker way, says nothing', () async {
    final phone = RemoteCall(port: _Saying(), here: _Here());
    addTearDown(phone.dispose);
    Future<void> hears(int at, {bool muted = false, bool over = false}) => phone.received({
          't': 'rcs',
          'd': 'mac-2',
          if (over) 'e': 1 else ...{'n': 'Mac', 'c': {'s': '7' * 64, 'n': 'Friday hang'}, 'm': muted ? 1 : 0, 'f': 0, 'o': 100},
        }, mine: true, at: at);
    await hears(1764850000000);
    await hears(1764850020000);
    expect(phone.shown?.muted, isFalse);
    // Muted a moment after a beat, and heard first.
    await hears(1764850040100, muted: true);
    await hears(1764850040000);
    expect(phone.shown?.muted, isTrue);
    await hears(1764850060000);
    expect(phone.shown?.muted, isFalse, reason: 'the next one is heard as ever');
    // Over a moment after a beat, and heard first.
    await hears(1764850080100, over: true);
    await hears(1764850080000);
    expect(phone.shown, isNull, reason: 'a call that is over is not shown again');
    await hears(1764850081000);
    expect(phone.shown, isNotNull, reason: 'joined again at once');
    // That computer's clock set back an hour: believed all the same.
    await hears(1764850100000 - 3600000, muted: true);
    expect(phone.shown?.muted, isTrue);
  });

  group('assistants2: another device\'s line of what a task is doing now, heard', () {
    test('50 lines that say nothing else new', () async {
      final (:dm, :port) = await _chat();
      var s = const ClaudeTaskState(task: 'm98', status: ClaudeTaskStatus.running, at: 1764850000000, runner: 'Mac', session: 'sess-1', cost: 0.42, doing: 'Starting', heard: 1764800000098);
      await dm.heard({'s': s.toJson()});
      var told = 0;
      dm.addListener(() => told++);
      port.writes = port.bytes = 0;
      for (var i = 0; i < 50; i++) {
        s = s.copyWith(at: s.at + 2500, doing: 'Running step $i');
        await dm.heard({'s': s.toJson()});
      }
      perf('assistants2', 'whole-chat writes for 50 "doing" lines heard from another device', port.writes, 'writes');
      perf('assistants2', 'characters of JSON made and handed to the store for those 50 lines (a chat of ${port.kept.length ~/ 1000} KB)', port.bytes, 'characters');
      perf('assistants2', 'times the screens are told, for those 50 lines', told, 'notifications');
      // Before: the whole chat written for every line.
      expect([port.writes, port.bytes], [0, 0]);
      expect(told, 50, reason: 'each line is drawn, whatever is kept');
      expect(dm.stateOf('m98').doing, 'Running step 49');
      expect(dm.stateOf('m98').at, s.at);
      // The next thing that is kept takes the newest line in with it, and a device opened again still has the task at work.
      await dm.heard({'m': ClaudeMessage(id: 'new', by: ClaudeBy.claude, text: 'Halfway.', at: s.at, root: 'm98', progress: true).toJson()});
      expect(port.writes, 1);
      final again = ClaudeDm(_Kept()..kept = port.kept);
      await again.running.settled;
      expect(again.stateOf('m98').toJson(), s.toJson());
      expect(again.stateOf('m98').status, ClaudeTaskStatus.running);
    });

    test('everything else a device says is kept as it comes, once', () async {
      final (:dm, :port) = await _chat(messages: 4);
      var s = const ClaudeTaskState(task: 'm2', status: ClaudeTaskStatus.running, at: 1764850000000, runner: 'Mac', session: 'sess-1', cost: 0.42, doing: 'Starting', heard: 1764800000002);
      var told = 0;
      dm.addListener(() => told++);
      Future<void> keeps(int writes, String what, Map<String, Object?> body) async {
        port.writes = told = 0;
        await dm.heard((jsonDecode(jsonEncode(body)) as Map).cast<String, Object?>());
        expect(port.writes, writes, reason: '$what: written');
        expect(told, 1, reason: '$what: drawn');
      }

      Future<void> state(int writes, String what, ClaudeTaskState next) async {
        await keeps(writes, what, {'s': (s = next).toJson()});
        expect(dm.stateOf(s.task).toJson(), s.toJson());
        if (writes > 0) expect((await _reload(port)).stateOf(s.task).toJson(), s.toJson(), reason: '$what: on the disk');
      }

      ClaudeTaskState later() => s.copyWith(at: s.at + 1);
      await state(1, 'a state not known before', s);
      await state(0, 'a line of what it is doing', later().copyWith(doing: 'Running make'));
      await state(0, 'the same line again, the task\'s beat', later());
      await state(1, 'what it has cost', later().copyWith(cost: 0.9));
      await state(1, 'its session', later().copyWith(session: 'sess-2'));
      await state(1, 'the words it has been handed', later().copyWith(heard: 1764800000003));
      await state(1, 'the computer it is on', later().copyWith(runner: 'iMac'));
      await state(1, 'waiting for an answer', later().copyWith(status: ClaudeTaskStatus.asking, doing: ''));
      await state(1, 'the same, said again later', later());
      await state(1, 'at work again', later().copyWith(status: ClaudeTaskStatus.running, doing: 'Starting'));
      await state(1, 'done', later().copyWith(status: ClaudeTaskStatus.done, doing: ''));
      await keeps(1, 'a message', {'m': const ClaudeMessage(id: 'n1', by: ClaudeBy.me, text: 'One more', at: 1764850000100).toJson()});
      await keeps(1, 'a task put away', {'a': {'k': 'm2', 'on': 1, 'at': 1764850000200}});
      // And what is no newer than what is here is neither written nor drawn.
      port.writes = told = 0;
      await dm.heard({'s': s.copyWith(at: s.at - 1, status: ClaudeTaskStatus.running, doing: 'Late').toJson()});
      expect([port.writes, told, dm.stateOf('m2').status], [0, 0, ClaudeTaskStatus.done]);
    });

    test('what a device is handed because it asked is kept, though it comes as lines do', () async {
      final (dm: desk, port: deskPort) = await _chat(messages: 4);
      await desk.say(desk.stateOf('m2').copyWith(status: ClaudeTaskStatus.running, runner: 'Mac', doing: 'Starting'));
      await desk.say(desk.stateOf('m2').copyWith(doing: 'Running make'), live: true);
      // A device that is new: it has nothing, asks, and is closed.
      final port = _Kept();
      final phone = ClaudeDm(port);
      deskPort.other = phone;
      port.other = desk;
      await phone.ask();
      await Future<void>.delayed(Duration.zero);
      expect((await _reload(port)).stateOf('m2').doing, 'Running make');
      expect((await _reload(port)).stateOf('m2').status, ClaudeTaskStatus.running);
    });
  });

  group('assistants3: a task on the computer, followed on the phone', () {
    test('20 lines said by the computer that runs it', () async {
      final (dm: phone, port: phonePort) = await _chat();
      final (dm: desk, port: deskPort) = await _chat();
      deskPort.other = phone;
      await desk.say(desk.stateOf('m98').copyWith(status: ClaudeTaskStatus.running, runner: 'Mac', doing: 'Starting'));
      await phone.running.settled;
      expect(phone.stateOf('m98').status, ClaudeTaskStatus.running);
      phonePort.writes = phonePort.bytes = deskPort.writes = 0;
      for (var i = 0; i < 20; i++) {
        await desk.say(desk.stateOf('m98').copyWith(doing: 'Running step $i'), live: true);
      }
      await phone.running.settled;
      perf('assistants3', 'whole-chat writes on the phone for 20 lines of the task it follows', phonePort.writes, 'writes');
      await phone.running.settled;
      perf('assistants3', 'whole-chat writes on the computer that runs it, for the same 20', deskPort.writes, 'writes');
      expect([deskPort.writes, phonePort.writes, phonePort.bytes], [0, 0, 0], reason: 'kept nowhere, on either');
      expect(phone.stateOf('m98').doing, 'Running step 19');
      phonePort.writes = 0;
      await desk.say(desk.stateOf('m98').copyWith(status: ClaudeTaskStatus.done, doing: ''));
      await phone.running.settled;
      perf('assistants3', 'whole-chat writes on the phone for the task\'s end', phonePort.writes, 'writes');
      expect(phonePort.writes, 1);
    });
  });

  group('a task\'s whole conversation', () {
    late Directory dir;
    setUp(() {
      HttpOverrides.global = null;
      dir = Directory.systemTemp.createTempSync('perf-audit6-assistants-');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    /// A turn of two requests, as the runner has it: kept in the task's own file after each answer and each step. With
    /// [apart], a step and an answer are over once what was kept before them is on the disk, as in a real run, where
    /// both take longer than that.
    Future<({_Anthropic api, List<Map<String, Object?>> messages, int sending, int keeping, int files})> turn(List<Map<String, Object?>> messages, {bool apart = false}) async {
      final api = await _Anthropic.open();
      final log = ClaudeTaskFiles(dir);
      ClaudeAgent.debugWholeHere = ClaudeTaskFiles.debugWholeHere = ClaudeTaskFiles.debugFiles = 0;
      final saves = <Future<void>>[];
      Future<void> kept() async {
        if (apart) await Future.wait(saves);
      }

      final agent = _agent((method, url, headers, body) async {
        await kept();
        return api.send(method, url, headers, body);
      }, during: kept);
      final out = await agent.work(messages, system: 'Be brief.', stopped: () => false, saved: () => saves.add(log.write('t1', messages)));
      await Future.wait(saves);
      await api.close();
      expect([out.text, out.error, api.asked.length, saves.length], ['Done.', isFalse, 2, 3]);
      expect(await log.read('t1'), messages, reason: 'the whole of it is on the disk when its writes are over');
      expect(dir.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
      return (api: api, messages: messages, sending: ClaudeAgent.debugWholeHere, keeping: ClaudeTaskFiles.debugWholeHere, files: ClaudeTaskFiles.debugFiles);
    }

    test('assistants4: a turn of two requests over a conversation with a picture of 4 MB', () async {
      final r = await turn(_conversation(pictures: 1, length: 4000000));
      perf('assistants4', 'times the whole conversation is gone through on the isolate that draws, to send it (a turn of two requests, 4 MB)', r.sending, 'passes');
      perf('assistants4', 'times it is gone through there in that turn to send it and to keep it', r.sending + r.keeping, 'passes');
      // Before: twice for each request, and twice for each of the three times it is kept.
      expect([r.sending, r.keeping], [0, 0]);
      // What was sent is the conversation as it stood at each request, in JSON's own form.
      for (final (i, bytes) in r.api.asked.indexed) {
        final body = utf8.decode(bytes);
        expect(jsonEncode(jsonDecode(body)) == body, isTrue);
        expect((jsonDecode(body) as Map)['messages'], r.messages.sublist(0, i == 0 ? 3 : 5));
      }
    });

    test('assistants4: the same turn over a small conversation', () async {
      final r = await turn(_conversation(pictures: 1, length: 50000));
      perf('assistants4', 'times a small conversation (50 KB) is gone through there to send it, in the same turn', r.sending, 'passes');
      expect(r.sending, 4, reason: 'in place, where another isolate would cost more than it saves');
    });

    test('assistants4: how long a conversation is, told by its words and pictures wherever they are', () {
      expect(ClaudeAgent.isLong(_conversation(pictures: 1, length: 50000)), isFalse);
      expect(ClaudeAgent.isLong(_conversation(pictures: 1, length: 300000)), isTrue, reason: 'a picture in a tool\'s answer');
      expect(ClaudeAgent.isLong([{'role': 'user', 'content': 'w' * 300000}]), isTrue);
      expect(ClaudeAgent.isLong([for (var i = 0; i < 100; i++) {'role': 'user', 'content': [{'type': 'text', 'text': 'w' * 3000}]}]), isTrue, reason: 'many short ones');
      expect(ClaudeAgent.isLong(const <Object?>[]), isFalse);
    });

    // The wait for an answer, with a long conversation whose request is still being made on the other isolate.
    ({String body, int status}) done() => (
          status: 200,
          body: jsonEncode({'model': 'claude-opus-5-5', 'content': [{'type': 'text', 'text': 'Done.'}], 'stop_reason': 'end_turn', 'usage': {'input_tokens': 10, 'output_tokens': 10}}),
        );

    test('assistants4: words written meanwhile are in the request, and none goes without them', () async {
      final bodies = <String>[];
      var waits = 0;
      final out = await _agent((_, _, _, body) async {
        bodies.add(body!);
        return done();
      }).work(
        _conversation(pictures: 1, length: 1000000),
        system: '',
        stopped: () => false,
        poked: () => ++waits == 1 ? Future<void>.value() : Completer<void>().future,
        heard: () async => (words: waits == 1 ? ['Only the first page'] : const <String>[], blocks: const <Map<String, Object?>>[]),
      );
      expect(out.text, 'Done.');
      expect(waits, 2);
      expect(bodies, hasLength(1), reason: 'the request let go of before it was made is never sent');
      expect(bodies.single, contains('Only the first page'));
      // A small one is made and sent at once, as ever, and its answer let go of.
      bodies.clear();
      waits = 0;
      await _agent((_, _, _, body) async {
        bodies.add(body!);
        return bodies.length == 1 ? Completer<({int status, String body})>().future : done();
      }).work(
        _conversation(pictures: 1, length: 1000),
        system: '',
        stopped: () => false,
        poked: () => ++waits == 1 ? Future<void>.value() : Completer<void>().future,
        heard: () async => (words: waits == 1 ? ['Only the first page'] : const <String>[], blocks: const <Map<String, Object?>>[]),
      );
      expect([for (final b in bodies) b.contains('Only the first page')], [false, true]);
    });

    test('assistants4: Stop meanwhile ends the turn at once, with nothing asked', () async {
      var stopped = false, sent = 0;
      final out = await _agent((_, _, _, _) async {
        sent++;
        return done();
      }).work(
        _conversation(pictures: 1, length: 4000000),
        system: '',
        stopped: () => stopped,
        poked: () => Future<void>.microtask(() => stopped = true),
      );
      expect([out.text, out.error, out.cost], ['', false, 0]);
      // Long after the request would have been made.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(sent, 0);
    });

    test('assistants5: one write of a conversation with 24 pictures of 600 KB', () async {
      final messages = _conversation(pictures: 24, length: 600000);
      final log = ClaudeTaskFiles(dir);
      ClaudeTaskFiles.debugWholeHere = ClaudeTaskFiles.debugFiles = 0;
      await log.write('t1', messages);
      perf('assistants5', 'times the whole conversation (24 pictures, 14 MB) is gone through on the isolate that draws, to keep it once', ClaudeTaskFiles.debugWholeHere, 'passes');
      // Before: twice, its JSON and its bytes.
      expect(ClaudeTaskFiles.debugWholeHere, 0);
      expect(ClaudeTaskFiles.debugFiles, 1);
      expect(listEquals(File('${dir.path}/t1.json').readAsBytesSync(), utf8.encode(jsonEncode(messages))), isTrue, reason: 'the same file, byte for byte');
    });

    test('assistants5: 20 asked for in a row', () async {
      final messages = _conversation(pictures: 24, length: 600000);
      final log = ClaudeTaskFiles(dir);
      ClaudeTaskFiles.debugWholeHere = ClaudeTaskFiles.debugFiles = 0;
      final writes = <Future<void>>[];
      for (var i = 0; i < 20; i++) {
        messages.add({'role': 'assistant', 'content': 'round $i'});
        writes.add(log.write('t1', messages));
      }
      await writes.last;
      expect((await log.read('t1'))!.last['content'], 'round 19', reason: 'the last asked for is on the disk once its own write is over');
      await Future.wait(writes);
      perf('assistants5', 'times it is gone through there for 20 writes asked for in a row', ClaudeTaskFiles.debugWholeHere, 'passes');
      perf('assistants5', 'files written for those 20', ClaudeTaskFiles.debugFiles, 'files');
      perf('assistants5', 'bytes written for those 20', ClaudeTaskFiles.debugFiles * File('${dir.path}/t1.json').lengthSync(), 'bytes');
      // Before: 40, and all 20 files.
      expect(ClaudeTaskFiles.debugWholeHere, 0);
      expect(ClaudeTaskFiles.debugFiles, 2, reason: 'the one under way, and one for all who asked meanwhile');
      expect(dir.listSync().map((f) => f.path.split('/').last), ['t1.json']);
    });

    test('assistants5: what is written is the conversation as it stood when asked, whatever is changed in it after', () async {
      final messages = _conversation(pictures: 3, length: 100000);
      final then = jsonEncode(messages);
      final log = ClaudeTaskFiles(dir);
      final first = log.write('t1', messages);
      // As ClaudeAgent.trimPictures, dropEmptyText and _addToLast change it: in the lists and maps themselves.
      final answer = (messages[2]['content'] as List).single as Map;
      (answer['content'] as List)[0] = {'type': 'text', 'text': ClaudeAgent.pictureLeftOut};
      messages.last['content'] = 'the person wrote';
      messages.add({'role': 'assistant', 'content': 'and on'});
      await first;
      expect(jsonEncode(await log.read('t1')) == then, isTrue);
      // But one asked for while another is under way is written as it stands once that is over: what is newest.
      final second = log.write('t1', messages), third = log.write('t1', messages);
      messages.add({'role': 'user', 'content': 'and on again'});
      await second;
      await third;
      expect(jsonEncode(await log.read('t1')) == jsonEncode(messages), isTrue);
    });

    test('assistants5: each task\'s writes are its own, and one that fails fails for everyone it was for, and only once', () async {
      final log = ClaudeTaskFiles(Directory('${dir.path}/tasks'));
      await Future.wait([for (var i = 0; i < 6; i++) log.write('t${i % 3}', [{'role': 'user', 'content': 'words $i'}])]);
      for (var i = 0; i < 3; i++) {
        expect((await log.read('t$i'))!.single['content'], 'words ${i + 3}');
      }
      // Its folder gone, and a file in its place: nothing can be kept there.
      log.dir.deleteSync(recursive: true);
      final blocker = File(log.dir.path)..writeAsStringSync('');
      ClaudeTaskFiles.debugWholeHere = 0;
      final failed = [for (var i = 0; i < 4; i++) log.write('t1', [{'role': 'user', 'content': 'lost $i'}])];
      await Future.wait([for (final f in failed) expectLater(f, throwsA(isA<FileSystemException>()))]);
      expect(ClaudeTaskFiles.debugWholeHere, 0, reason: 'a full disk is not a reason to do it again here');
      // And once it can, it is, though the last could not be.
      blocker.deleteSync();
      await log.write('t1', [{'role': 'user', 'content': 'found again'}]);
      expect((await log.read('t1'))!.single['content'], 'found again');
    });

    test('assistants5: the files a step really writes', () async {
      final r = await turn(_conversation(pictures: 4, length: 600000), apart: true);
      perf('assistants5', 'files written in a turn of two requests, its three moments of keeping apart, as in a real run', r.files, 'files');
      expect(r.files, 3, reason: 'one for each: what is asked for while another is under way is what is spared');
    });
  });
}
