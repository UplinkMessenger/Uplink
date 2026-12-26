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
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/hub_link.dart';
import 'package:ghost_messaging/net/own_room.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/net/switchboard.dart';

import 'hub_pair.dart';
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

/// One install: its key, its relay, and everything of the app's that stands on them.
class RelayApp implements PeerBook, BuddiesPort, BuddiesAcross {
  /// [keys] and [kept] (its choices) are another run's of the same install where given: the app opened again. [now] is
  /// its clock, where a test moves it itself. [device] is which of its account's devices it is, where a test holds several
  /// of one account.
  RelayApp(this.net, this.name, MemoryHub relay, {NetKeys? keys, Map<String, String>? kept, Duration busyAgain = const Duration(seconds: 3), DateTime Function()? now, this.device})
      : keys = keys ?? NetKeys.generate(),
        time = GoingClock(now ?? DateTime.now) {
    if (kept != null) choices.addAll(kept);
    signer = KeysSigner(this.keys);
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
    _use(relay);
  }

  final RelayNet net;
  final String name;
  final NetKeys keys;

  /// The one core of the install, which its routes, its switchboard, its homes and its friends are parts of.
  late final core = time.core();

  /// Its name among its account's devices, said in each hello it signs in with in place of the one name the whole app
  /// has (HubCarrier.device); null says that one, as ever.
  final String? device;

  /// The connection to its relay made last; and, where a test cuts one or drops what the relay says on it, told each as
  /// it is made, before anything is said on it.
  HubPair? pair;
  void Function(HubPair pair)? onDial;
  late final KeysSigner signer;
  @override
  late final Homes homes;
  late final Buddies buddies;

  final GoingClock time;

  /// Whom it told where it lives, each time it did.
  final toldHome = <String>[];
  late HubCarrier hub;
  Switchboard? board;
  late MemoryHub relay;

  /// The app's choices, and the friends list as the phone keeps it.
  final Map<String, String> choices = {};
  String list = '[]';

  /// What friends wrote, and what was answered as having arrived.
  final List<({String from, String text})> texts = [];
  final List<String> acked = [];

  /// What its relay said to it of where accounts live, and what it told its relay.
  final List<Map<String, dynamic>> homesSaid = [], homesTold = [];

  /// The packets its relay handed it, as they came.
  final List<List<int>> packetsSaid = [];
  final _in = StreamController<({String from, Envelope envelope})>.broadcast();
  final _hellos = StreamController<({String from, Envelope envelope})>.broadcast();
  final List<StreamSubscription<Object?>> _subs = [];

  String get id => keys.id;

  void _use(MemoryHub to) {
    relay = to;
    // The app says one device for the whole process; here several are in one.
    final said = HubCarrier.device;
    HubCarrier.device = device ?? said;
    hub = HubCarrier(url: to.url, signer: signer, retry: const Duration(milliseconds: 20), dial: (url) => _dial(to, url), core: core, kept: {...choices}, keep: remember);
    HubCarrier.device = said;
    homes.attach(hub);
    final b = board = Switchboard(me: id, peers: this, carriers: [hub], core: core, kept: {...choices}, keep: remember);
    _subs.add(b.received.listen((r) {
      if (r.envelope.kind == 'text') texts.add((from: r.peer.id, text: '${r.envelope.body['t']}'));
      _in.add((from: r.peer.id, envelope: r.envelope));
    }));
    _subs.add(b.strangers.listen((s) => _hellos.add((from: s.from, envelope: s.envelope))));
    _subs.add(b.acked.listen(acked.add));
    used();
  }

  /// Dials [to], as the route does each time it connects.
  Future<HubLink> _dial(MemoryHub to, String url) async {
    final link = await to.dial(url);
    // (Where its relay was started again, the hub that answers there now holds the connection.)
    var at = to;
    while (at.redirect != null) {
      at = at.redirect!;
    }
    final made = pair = at.pairs.lastWhere((p) => identical(p.link, link));
    void Function(Object) homes(List<Map<String, dynamic>> all) => (said) {
          if (said is! String) return;
          final it = jsonDecode(said);
          if (it is Map<String, dynamic> && const {'home', 'home?'}.contains(it['dir'])) all.add(it);
        };
    made
      ..toApp = ((said) => said is List<int> ? packetsSaid.add([...said]) : homes(homesSaid)(said))
      ..toHub = homes(homesTold);
    onDial?.call(made);
    return link;
  }

  /// The route and the switchboard have been made, or made again for another relay ([moveTo]): what a kind of install
  /// has beside them is made here.
  @protected
  void used() {}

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
    await hub.stop();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await board?.dispose();
    await hub.dispose();
    await between?.call();
    _use(to);
    await hub.start();
    await until(() => hub.state.value == CarrierState.up, '$name never signed in to the new relay');
    hub.sayHandles({'dir': 'claim', 'name': name});
  }

  /// It hears where [who] lives, as they tell their friends.
  void hearsHome(RelayApp who) => _in.add((from: who.id, envelope: Envelope(kind: 'home', body: {'rec': who.homes.mine!.toJson()})));

  /// Another device of its account says that it lives by [record].
  void ownHome(HomeRecord record) => _in.add((from: id, envelope: Envelope(kind: 'home-mine', body: {'rec': record.toJson()})));

  /// Writes [words] to the friend [to], sealed, by the relay.
  Future<Delivery> write(RelayApp to, String words) => board!.send(byId(to.id)!, Envelope(kind: 'text', body: {'t': words}), only: const {'hub'});

  Future<void> stop() async {
    buddies.dispose();
    homes.dispose();
    for (final s in _subs) {
      await s.cancel();
    }
    await hub.stop();
    await board?.dispose();
    await hub.dispose();
    await core.running.end();
  }

  // --- the people the routes reach: friends, with the key the phone makes for each pair (android Buddies.kt) ---------
  @override
  Peer? byId(String id) {
    final b = buddies.byId(id);
    if (b == null || !const {'yes', 'asked', 'invited'}.contains(b.state)) return null;
    final pair = NetCrypto.conversationKey(keys, base64Decode(b.key));
    return pair == null ? null : Peer(id: id, key: NetCrypto.netKey(pair), address: '@${b.username}');
  }

  @override
  Iterable<Peer> get people => [for (final b in buddies.all) ?byId(b.id)];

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
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async {
    if (envelope.kind == 'home') toldHome.add(id);
    return (await board!.send(byId(id) ?? Peer(id: id), envelope, sealed: sealed, only: const {'hub'})).sent;
  }

  @override
  Stream<({String from, Envelope envelope})> get received => _in.stream;
  @override
  Stream<({String from, Envelope envelope})> get greetings => _hellos.stream;

  @override
  Listenable get homesChanged => homes;
  @override
  bool passedOn(String id) => hub.passedOn(id);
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

/// How long the account's own room is given, for a device that says it is here as it comes in, as the app does; and for one
/// that says so only where a test has it ([OwnDevice.sayHere]).
const OwnPace saysHere = (kept: 600, join: 5000, hello: 7 * 24 * 3600 * 1000, again: 60000), saysNothing = (kept: 600, join: 5000, hello: 1 << 50, again: 1 << 50);

/// One device of an account that has several: an install that also reaches the account's own name, with the key the
/// account's devices share ([mine], Me.mineKey), as lib/net/net.dart's list of people does; and is in the account's own
/// room (lib/net/own_room.dart), made as lib/net/net.dart makes it.
class OwnDevice extends RelayApp {
  OwnDevice(super.net, super.name, super.relay, {super.keys, super.kept, super.now, required this.mine, required String super.device, this.pace = saysHere});
  final Uint8List mine;
  final OwnPace pace;

  /// The account's own room, on the relay it is on now.
  OwnRoom get own => _own!;
  OwnRoom? _own;

  /// What the account's other devices sent its own name: the words of each copy of a message, and everything as the
  /// switchboard handed it over (the route it came by, the device that sent it).
  final List<String> heard = [];
  final List<Received> came = [];
  StreamSubscription<Received>? _came;

  /// How many of the packets its relay handed it were put in the account's room by the device with this name.
  int handed(String device) {
    final head = [1, device.length, ...utf8.encode(device)];
    bool from(List<int> packet) => Iterable<int>.generate(packet.length - head.length).any((i) => listEquals(packet.sublist(i, i + head.length), head));
    return packetsSaid.where((it) => it.length > head.length && from(it)).length;
  }

  /// The account's own devices, as one peer.
  Peer get self => Peer(id: id, key: mine);

  @override
  Peer? byId(String id) => id == this.id ? self : super.byId(id);

  @override
  void used() {
    _own?.dispose();
    _own = OwnRoom(hub: hub, key: mine, device: device, pace: pace);
    unawaited(_came?.cancel());
    _came = board!.received.listen((r) {
      if (r.peer.id != id) return;
      came.add(r);
      if (r.envelope.kind == 'mine') heard.add('${r.envelope.body['t']}');
    });
  }

  /// Signs in and comes into the account's own room; and has said that it is here, where it does.
  Future<void> open() async {
    await start();
    await until(() => own.joined, '$name\'s $device never came into the account\'s own room: ${hub.problem}');
    if (pace.hello != saysNothing.hello) await until(() => choices.keys.any((name) => name.startsWith('own_hello|$device|')), '$name\'s $device never said it is here');
  }

  /// Says it is here to the account's other devices, kept in the room for those that are away (OwnRoom.helloKind): by
  /// the room alone; by the relay as well where [relay].
  Future<Delivery> sayHere({bool relay = false}) => toOwn(Envelope(kind: OwnRoom.helloKind, body: {'d': device}, ack: false), room: 'kept', relay: relay);

  /// A copy of a message, to the account's own name: by the relay, and by the account's own room as [room] says
  /// (`'kept'`, `'live'`, or not at all for null).
  Future<Delivery> copy(String words, {String? room = 'kept', String? id}) => toOwn(Envelope(id: id, kind: 'mine', body: {'a': '@ben', 't': words, 'i': words, 'at': 1, 'o': true}), room: room);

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

  @override
  Future<void> stop() async {
    await _came?.cancel();
    _own?.dispose();
    await super.stop();
  }
}
