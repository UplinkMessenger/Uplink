import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/hub_link.dart';
import 'package:ghost_messaging/net/own_room.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:uplink_core/uplink_core.dart' show Logged, OwnHow, OwnPace;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_routes/carrier.dart';

import 'hub_pair.dart';

/// Something a device sent: to whom, by which way, and opened. [room] is how the account's own room was to have it, and null
/// for what went by the relay, or as a text. [quiet]: the relay wakes no app for it.
typedef Went = ({String to, Envelope envelope, bool sealed, bool quiet, OwnHow? room, bool text});

/// What becomes of something on its way.
enum Fate {
  /// It arrives, or the relay keeps it for one that is away.
  goes,

  /// The relay says that it handed it on, and nothing arrives: the connection there had died without closing.
  lost,

  /// The relay doesn't take it ([Device.refusal]).
  refused,

  /// The relay says that it keeps it for one that is away, until the test has it handed over ([Device.letOn]).
  kept,

  /// The same, and it says that it waits there for their relay, which can't be reached now.
  waits,

  /// It waits on the way until the test lets it go on ([Device.letOn]).
  late,
}

/// How long the account's own room is given, for a device that says it is here as it comes in, as the app does; and for one
/// that says so only where a test has it.
const OwnPace saysHere = (kept: 600, join: 5000, hello: 7 * 24 * 3600 * 1000, again: 60000), saysNothing = (kept: 600, join: 5000, hello: 1 << 50, again: 1 << 50);

/// One device in a network that is all in memory: a core of its own with the app's own switchboard on it, over the app's own
/// connection to a relay ([MemoryHub]), which does with it what the relays do. What it sends is sealed as the app seals it,
/// and can be looked into ([went]), lost, refused or held up on the way ([fate]).
class Device implements PeerBook {
  Device(this.relay, {NetKeys? keys, AppCore Function()? core, this.device = '', this.mine, this.pace, this.retry = const Duration(milliseconds: 20), Map<String, String> kept = const {}, this.textsTo})
    : keys = keys ?? NetKeys.generate(),
      _makesCore = core ?? AppCore.new {
    choices.addAll(kept);
  }

  final NetKeys keys;
  late final signer = KeysSigner(keys);
  String get id => keys.id;

  /// The one core of the device, which its connection, its switchboard and its friends are parts of; another as it starts
  /// again.
  late AppCore core = _makesCore();
  final AppCore Function() _makesCore;

  /// Its name among its account's devices, and the key they share, where the account has several; and how long their own room
  /// on the relay is given, where it goes into that.
  final String device;
  final Uint8List? mine;
  final OwnPace? pace;
  final Duration retry;

  /// Whose phone has a number, where texts go from this one too.
  final Device? Function(String number)? textsTo;

  /// What it keeps, from one run to the next.
  final Map<String, String> choices = {};

  MemoryHub relay;
  late HubCarrier hub;
  Switchboard? board;

  OwnRoom? own;

  /// Its connection made last; and told of each as it is made, before anything is said on it.
  HubPair? pair;
  void Function(HubPair pair)? onDial;

  // Whom it knows.

  final Map<String, Peer> _known = {};

  /// Holds a key for whoever has [theirs], at [address].
  void knows(NetKeys theirs, {String? address}) {
    _known[theirs.id] = Peer(id: theirs.id, key: keyWith(theirs), address: address);
    board?.know();
  }

  void forgets(String id) {
    _known.remove(id);
    board?.know();
  }

  /// The key it shares with whoever has [theirs]; with its own account's other devices, that of the account.
  Uint8List keyWith(NetKeys theirs) => theirs.id == id ? mine! : keyFor(theirs.public);
  Uint8List keyFor(List<int> public) => _shared[base64Encode(public)] ??= NetCrypto.netKey(NetCrypto.conversationKey(keys, public)!);
  final Map<String, Uint8List> _shared = {};

  @override
  Peer? byId(String id) => id == this.id && mine != null ? Peer(id: id, key: mine) : _known[id];
  @override
  Iterable<Peer> get people => _known.values;

  // Its connection.

  /// Has it on [to] from now on, not connected yet.
  void use(MemoryHub to) {
    relay = to;
    // The app says one device for the whole process; here several are in one.
    final said = HubCarrier.device;
    if (device.isNotEmpty) HubCarrier.device = device;
    hub = HubCarrier(url: to.url, signer: signer, retry: retry, dial: (url) => _dial(to, url), core: core, kept: {...choices}, keep: _keep);
    HubCarrier.device = said;
    board = Switchboard(me: id, peers: this, carriers: [hub, if (textsTo != null) Texts(this)], core: core, kept: {...choices}, keep: _keep);
    board!.log = _answers;
    if (pace case final pace?) own = OwnRoom(hub: hub, key: mine!, device: device, pace: pace);
  }

  void _keep(String name, String value) => choices[name] = value;

  bool get isUp => hub.state.value == CarrierState.up;

  /// Connects it, and is done once it is up.
  Future<void> connect() async {
    final up = Completer<void>();
    void look() => isUp && !up.isCompleted ? up.complete() : null;
    hub.state.addListener(look);
    look();
    unawaited(hub.start());
    await up.future;
    hub.state.removeListener(look);
  }

  /// Starts again, with a new core and nothing but what it kept.
  void restart() {
    final before = core;
    unawaited(leave().then((_) => before.running.end()));
    core = _makesCore();
    use(relay);
  }

  Future<HubLink> _dial(MemoryHub to, String url) async {
    final link = await to.dial(url);
    // Where its relay was started again, the hub that answers there now holds the connection.
    var at = to;
    while (at.redirect != null) {
      at = at.redirect!;
    }
    final made = pair = at.pairs.lastWhere((it) => identical(it.link, link));
    made.dropToHub = (said) => _stops(made, said);
    dialled(made);
    onDial?.call(made);
    return link;
  }

  /// A connection was made, and nothing has been said on it yet.
  @protected
  void dialled(HubPair pair) {}

  /// Ends its part in the network; not its core.
  Future<void> leave() async {
    final (hub, board) = (this.hub, this.board);
    own?.dispose();
    await hub.stop();
    await board?.dispose();
    await hub.dispose();
  }

  // What goes.

  /// All that it sent but its answers, whatever became of it, the oldest first; and whether the relay took it.
  final List<Went> went = [];
  bool wasTaken(Went it) => !_refused.contains(it.envelope);
  final _refused = <Envelope>{};

  @protected
  void goes(Went it) => went.add(it);

  /// What becomes of each thing it sends.
  Fate Function(Went it) fate = (_) => Fate.goes;

  /// Why the relay takes nothing of what it refuses, in its own word (native/core/src/relays/wire.rs).
  String refusal = 'full';

  final List<({Went it, Object said})> _late = [];

  /// What the relay keeps or holds up now.
  Iterable<Went> get onTheWay => _late.map((it) => it.it);

  /// Lets what was held for [to] go on, the oldest first, or the newest where [backwards].
  /// A friend can come back while the account's second device is still away.
  void letOn({bool backwards = false, String? to}) {
    final due = _late.where((it) => to == null || it.it.to == to).toList();
    loseKept(to: to);
    for (final it in backwards ? due.reversed : due) {
      pair!.pass(it.said);
    }
  }

  /// Discards what the relay had kept for [to], or everything it kept if no name was given.
  void loseKept({String? to}) => _late.removeWhere((it) => to == null || it.it.to == to);

  /// Looks at what it says to the relay, and whether that stops here.
  bool _stops(HubPair pair, Object said) {
    if (said is! List<int>) return false;
    final it = _read(Uint8List.fromList(said));
    if (it == null) return false;
    final number = it.room == null ? ByteData.sublistView(Uint8List.fromList(said), 1).getUint32(0) : null;
    final fate = this.fate(it);
    if (it.envelope.kind != 'ack') goes(it);
    if (fate == Fate.refused) _refused.add(it.envelope);
    switch (fate) {
      case Fate.goes:
        return false;
      case Fate.late:
        _late.add((it: it, said: said));
      case Fate.kept || Fate.waits:
        _late.add((it: it, said: said));
        if (number != null) pair.answer(jsonEncode({'ack': number, if (fate == Fate.waits) 'waiting': true}));
      case Fate.lost:
        if (number != null) pair.answer(jsonEncode({'ack': number, 'here': true}));
      case Fate.refused:
        if (number != null) pair.answer(jsonEncode({'nak': number, 'err': refusal}));
    }
    return true;
  }

  /// What a frame to the relay carries (native/core/src/relays/wire.rs), where that is an envelope: `[1 or 8][number][to]
  /// [packet]` to a name, and `[2 or 3][room][1][length][device][packet]` to the account's own room. For a room that
  /// confirms keeping it, `[11][room][number]` comes before that same device header.
  Went? _read(Uint8List frame) {
    switch (frame[0]) {
      case 1 || 8:
        return opened(NetCrypto.hex(frame.sublist(5, 21)), frame.sublist(21), quiet: frame[0] == 8);
      case 2 || 3 || 11 when NetCrypto.hex(frame.sublist(1, 17)) == own?.room:
        final header = frame[0] == 11 ? 21 : 17;
        return opened(id, frame.sublist(header + 2 + frame[header + 1]), room: frame[0] == 2 ? OwnHow.live : OwnHow.kept);
      default:
        return null;
    }
  }

  /// A packet of its own to [to], opened; null where it is not sealed with the key of the two alone.
  Went? opened(String to, Uint8List packet, {bool quiet = false, OwnHow? room, bool text = false}) {
    final it = Packet.parse(packet), key = byId(to)?.key;
    final clear = it == null || it.fs ? null : (it.sealed ? (key == null ? null : NetCrypto.open(key, it.payload)) : it.payload);
    final envelope = clear == null ? null : Envelope.decode(clear);
    return envelope == null ? null : (to: to, envelope: envelope, sealed: it!.sealed, quiet: quiet, room: room, text: text);
  }

  /// What it sent of a kind.
  Iterable<Envelope> sentOf(String kind) => went.where((it) => it.envelope.kind == kind).map((it) => it.envelope);

  /// What it told its account's other devices, each once though it goes by the relay and by their room; and what of that
  /// the room was to keep for those that are away.
  List<Envelope> get told => {for (final it in went) if (it.to == id) it.envelope.id: it.envelope}.values.toList();
  Iterable<String> get toKeep => went.where((it) => it.room == OwnHow.kept).map((it) => it.envelope.id);

  /// What those it was sent to said that they have, by its name.
  List<String> get acked => _answers.ids;
  final _answers = Answers();

  // What comes.

  /// Hands it an envelope as if whoever has [by] had sent it, whatever they would send themselves; [device] is which of the
  /// account's own the relay says it was.
  void given(NetKeys by, Envelope envelope, {bool sealed = true, String? device}) {
    final said = envelope.encode();
    hub.adopt(by.id, Packet.wrap(from: by.id, sealed: sealed, payload: sealed ? NetCrypto.seal(keyWith(by), said) : said), device: device);
  }
}

/// The names of what others said that they have, of all that went by a switchboard.
class Answers implements SendLog {
  final ids = <String>[];
  @override
  void logged(Logged what, {required String who, required String id, required String route}) => what == Logged.answered ? ids.add(id) : null;
}

/// Texts from [of] to the numbers its people are known at: always taken, and paid for.
class Texts implements Carrier {
  Texts(this.of);
  final Device of;

  @override
  String get id => 'sms';
  @override
  String get name => 'Texts';
  @override
  String get about => '';
  @override
  String? get problem => null;
  @override
  CarrierTraits get traits => const CarrierTraits(maxPacket: packetMost, metered: true, live: false);
  @override
  final ValueNotifier<CarrierState> state = ValueNotifier(CarrierState.up);
  final _arrived = StreamController<Arrived>.broadcast();
  @override
  Stream<Arrived> get arrived => _arrived.stream;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  bool reaches(Peer peer) => peer.address != null;

  @override
  Future<Handed> send(Peer peer, Uint8List packet) async {
    if (of.opened(peer.id, packet, text: true) case final it?) of.goes(it);
    if (of.textsTo!(peer.address!)?.board?.carrier('sms') case final Texts there?) there._arrived.add(Arrived('sms', packet));
    return Handed.passed;
  }
}
