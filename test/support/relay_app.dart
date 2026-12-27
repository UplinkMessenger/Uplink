import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:uplink_core/uplink_core.dart' show OwnHow, OwnPace;
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/home_record.dart';
import 'package:ghost_messaging/net/homes.dart';
import 'package:ghost_messaging/net/hub_link.dart';
import 'package:ghost_messaging/net/own_room.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/net/switchboard.dart';

import 'hub_pair.dart';
import 'network.dart';
import 'relay_net.dart';
import 'still_clock.dart';

/// One install as the tests of relays that talk hold it (test/net/relays_talk_test.dart): the app's own code from the hub's
/// route up, on a relay of test/support/relay_net.dart. Only the phone's own side is stood in for: the list it keeps,
/// the app's choices, and the key it makes for each pair of friends.

/// Waits for [ok], however long the machine takes (four seconds at most), not for a length of time.
Future<void> until(bool Function() ok, String what) async {
  for (var i = 0; i < 800 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(ok(), isTrue, reason: what);
}

/// One install: a device on its relay (network.dart), with where it lives and its friends.
class RelayApp extends Device implements BuddiesPort, BuddiesAcross {
  /// [keys] and [kept] (its choices) are another run's of the same install where given: the app opened again. [now] is
  /// its clock, where a test moves it itself. [device] is which of its account's devices it is, where a test holds several
  /// of one account. With [singleDevice] there is no shared key for copies to the account’s other devices.
  RelayApp(RelayNet net, String name, MemoryHub relay, {NetKeys? keys, Map<String, String> kept = const {}, Duration busyAgain = const Duration(seconds: 3), DateTime Function()? now, String device = '', bool singleDevice = false})
    : this._(net, name, relay, time: GoingClock(now ?? DateTime.now), busyAgain: busyAgain, keys: keys, kept: kept, device: device, mine: singleDevice ? null : NetCrypto.sha256(utf8.encode(name)));

  RelayApp._(this.net, this.name, super.relay, {required this.time, Duration busyAgain = const Duration(seconds: 3), super.keys, super.kept, super.device, super.mine, super.pace}) : super(core: time.core) {
    homes = Homes(
      signer: signer,
      read: (k) => choices[k] ?? '',
      write: (k, v) => choices[k] = v,
      dial: net.appDial,
      core: core,
      pace: (busy: busyAgain.inMilliseconds, answer: 2000, arrive: 10000, leave: 4000, renew: const Duration(days: 10).inMilliseconds),
    );
    buddies = Buddies(this, seat: core);
    buddies.addListener(() => board?.know());
    use(relay);
  }

  final RelayNet net;
  final String name;
  final GoingClock time;
  late final Homes homes;
  late final Buddies buddies;

  /// The friends list as the phone keeps it.
  String list = '[]';

  /// Whom it told where it lives, each time it did.
  final toldHome = <String>[];
  @override
  void goes(Went it) {
    super.goes(it);
    if (it.envelope.kind == 'home') toldHome.add(it.to);
  }

  /// What the others in a test write, of a kind that no part of the app knows; and what came of that.
  static const words = 'words';
  final List<({String from, String text})> texts = [];

  /// What its relay said to it of where accounts live, and what it told its relay.
  final List<Map<String, dynamic>> homesSaid = [], homesTold = [];

  /// The packets its relay handed it, as they came.
  final List<List<int>> packetsSaid = [];
  StreamSubscription<Received>? _came;

  @override
  void use(MemoryHub to) {
    super.use(to);
    homes.attach(hub);
    unawaited(_came?.cancel());
    _came = board!.received.listen(came);
  }

  /// Something came that is not for a part of the core.
  @protected
  void came(Received it) {
    if (it.envelope.kind == words) texts.add((from: it.peer.id, text: '${it.envelope.body['t']}'));
  }

  @override
  void dialled(HubPair pair) {
    void Function(Object) homes(List<Map<String, dynamic>> all) => (said) {
          if (said is! String) return;
          final it = jsonDecode(said);
          if (it is Map<String, dynamic> && const {'home', 'home?'}.contains(it['dir'])) all.add(it);
        };
    pair
      ..toApp = ((said) => said is List<int> ? packetsSaid.add([...said]) : homes(homesSaid)(said))
      ..toHub = homes(homesTold);
  }

  /// Signs in to its relay and claims its username there.
  Future<void> start() async {
    await hub.start();
    await until(() => hub.state.value == CarrierState.up, '$name never signed in: ${hub.problem}');
    final claimed = hub.handles.firstWhere((m) => m['dir'] == 'claim' || m['dir'] == 'err');
    if (hub.sayHandles({'dir': 'claim', 'name': name})) {
      final m = await claimed.timeout(const Duration(seconds: 2), onTimeout: () => const {});
      claimedName = m['ok'] == true;
    }
    await homes.ensure();
    await buddies.start();
  }

  /// Whether its relay keeps usernames and gave it this one.
  bool claimedName = false;

  /// The app closed: its connection goes, as the relay sees it.
  Future<void> away() async {
    await hub.stop();
    await until(() => relay.hub.connected == 0 || !relay.pairs.any((p) => p.isOpen), '$name never left');
  }

  Future<void> back() async {
    await hub.start();
    await until(() => hub.state.value == CarrierState.up, '$name never came back');
  }

  /// Moves to another relay, as Settings › Routes does (Net.setHub): the next home record is made and given to the
  /// relay being left, then the route is made again for the new one. [between], where given, is waited for once the
  /// relay being left has been left and before the new one is signed in to: what friends do in the moments between.
  Future<void> moveTo(MemoryHub to, {Future<void> Function()? between}) async {
    await homes.moveTo(to.url);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await leave();
    try {
      await between?.call();
    } finally {
      // Give teardown a live board even if the check between the two sign-ins failed.
      use(to);
    }
    await hub.start();
    await until(() => hub.state.value == CarrierState.up, '$name never signed in to the new relay');
    hub.sayHandles({'dir': 'claim', 'name': name});
  }

  /// It hears where [who] lives, as they tell their friends.
  void hearsHome(RelayApp who) => given(who.keys, Envelope(kind: 'home', body: {'rec': who.homes.mine!.toJson()}));

  /// Another device of its account says that it lives by [record].
  void ownHome(HomeRecord record) => given(keys, Envelope(kind: 'home-mine', body: {'rec': record.toJson()}));

  /// Writes [said] to the friend [to], sealed, by the relay.
  Future<Delivery> write(RelayApp to, String said) => board!.send(byId(to.id)!, Envelope(kind: words, body: {'t': said}), only: const {'hub'});

  Future<void> stop() async {
    buddies.dispose();
    homes.dispose();
    await _came?.cancel();
    await leave();
    await core.running.end();
  }

  // --- the people the routes reach: friends, with the key the phone makes for each pair (android Buddies.kt) ---------
  @override
  Peer? byId(String id) {
    final b = buddies.byId(id);
    if (b == null) return super.byId(id);
    if (!const {'yes', 'asked', 'invited'}.contains(b.state)) return null;
    final pair = NetCrypto.conversationKey(keys, base64Decode(b.key));
    return pair == null ? null : Peer(id: id, key: NetCrypto.netKey(pair), address: '@${b.username}');
  }

  @override
  Iterable<Peer> get people => [...super.people, for (final b in buddies.all) ?byId(b.id)];

  // --- what Buddies stands on ----------------------------------------------------------------------------------------
  @override
  Future<({String id, String key})> me() async => (id: id, key: base64Encode(keys.public));
  @override
  String? get username => name;
  @override
  String get displayName => '';
  @override
  String get bio => '';

  @override
  Future<({String id, String key})?> whois(String username) async {
    final answer = hub.handles.firstWhere((m) => m['dir'] == 'whois' && m['name'] == username && !m.containsKey('at'));
    hub.sayHandles({'dir': 'whois', 'name': username});
    final m = await answer.timeout(const Duration(seconds: 2));
    return m['id'] is String ? (id: m['id'] as String, key: m['key'] as String) : null;
  }

  @override
  Future<void> keep(String json) async => list = json;
  @override
  Future<String> kept() async => list;

  @override
  bool get relayTalks => homes.relayTalks;
  @override
  String? refusedWhy(String id) => hub.refusedWhy[id];
  @override
  String recall(String key) => choices[key] ?? '';
  @override
  void remember(String key, String value) => choices[key] = value;
}

/// A connection that says which device it is as it signs in, and asks to be told which device sent what its account
/// sent its own name (the hub's `stamp`), as an app with a device name does. The app says one name for the whole
/// process (HubCarrier.device); a test that holds several devices of one account gives each connection its own.
class DeviceLink implements HubLink, HubLinkEnd {
  DeviceLink(this._link, this._device);
  final HubLink _link;
  final String _device;

  @override
  int? get closeCode => switch (_link) { final HubLinkEnd end => end.closeCode, _ => null };

  @override
  Stream<Object> get said => _link.said;

  @override
  void say(Object message) {
    if (message is String && message.contains('"sig"')) {
      final hello = jsonDecode(message) as Map<String, dynamic>;
      hello['device'] = _device;
      hello['stamp'] = true;
      return _link.say(jsonEncode(hello));
    }
    _link.say(message);
  }

  @override
  Future<void> close() => _link.close();
}

/// One device of an account that has several: an install that also reaches the account's own name, with the key the
/// account's devices share ([mine], Me.mineKey), as lib/net/net.dart's list of people does; and is in the account's own
/// room (lib/net/own_room.dart), made as lib/net/net.dart makes it.
class OwnDevice extends RelayApp {
  OwnDevice(super.net, super.name, super.relay, {super.keys, super.kept, DateTime Function()? now, required Uint8List super.mine, required super.device, OwnPace super.pace = saysHere})
    : super._(time: GoingClock(now ?? DateTime.now));

  /// What the account's other devices sent its own name: the words of each copy of a message, and everything as the
  /// switchboard handed it over (the route it came by, the device that sent it).
  final List<String> heard = [];
  final List<Received> all = [];

  /// How many of the packets its relay handed it were put in the account's room by the device with this name.
  int handed(String device) {
    final head = [1, device.length, ...utf8.encode(device)];
    bool from(List<int> packet) => Iterable<int>.generate(packet.length - head.length).any((i) => listEquals(packet.sublist(i, i + head.length), head));
    return packetsSaid.where((it) => it.length > head.length && from(it)).length;
  }

  @override
  OwnRoom get own => super.own!;

  /// The account's own devices, as one peer.
  Peer get self => Peer(id: id, key: mine);

  @override
  Peer? byId(String id) => id == this.id ? self : super.byId(id);

  @override
  void came(Received it) {
    if (it.peer.id != id) return super.came(it);
    all.add(it);
    if (it.envelope.kind == RelayApp.words) heard.add('${it.envelope.body['t']}');
  }

  /// Signs in and comes into the account's own room; and has said that it is here, where it does.
  Future<void> open() async {
    await start();
    await until(() => own.joined, '$name\'s $device never came into the account\'s own room: ${hub.problem}');
    if (pace!.hello != saysNothing.hello) await until(() => choices.keys.any((name) => name.startsWith('own_hello|$device|')), '$name\'s $device never said it is here');
  }

  /// Says it is here to the account's other devices, kept in the room for those that are away (OwnRoom.helloKind): by
  /// the room alone; by the relay as well where [relay].
  Future<Delivery> sayHere({bool relay = false}) => toOwn(Envelope(kind: OwnRoom.helloKind, body: {'d': device}, ack: false), room: 'kept', relay: relay);

  /// A copy of a message, to the account's own name: by the relay, and by the account's own room as [room] says
  /// (`'kept'`, `'live'`, or not at all for null).
  Future<Delivery> copy(String words, {String? room = 'kept', String? id}) => toOwn(Envelope(id: id, kind: RelayApp.words, body: {'t': words}), room: room);

  Future<Delivery> toOwn(Envelope envelope, {String? room, bool relay = true}) => board!.sendToOwn(envelope, key: mine, hubOnly: true, room: OwnHow.values.asNameMap()[room], relay: relay);

  /// The app closed: its own connection goes (another device of the account may be on the same relay still).
  @override
  Future<void> away() async {
    await hub.stop();
    await until(() => !(pair?.isOpen ?? false), '$name\'s $device never left');
    // The relay hears of it a moment later, and the rooms' relay from that relay.
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }

  @override
  Future<void> back() async {
    await super.back();
    await until(() => own.joined, '$name\'s $device never came back into the account\'s own room');
  }
}
