import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_crypto/stores.dart';
import 'package:uplink_routes/carrier.dart';

import '../app_core.dart';
import 'hub_carrier.dart';

/// What became of something sent.
class Delivery {
  const Delivery(this.id, {this.via, this.handed, this.acked = false, this.tried = const []});
  final String id;

  /// The route that took it; null when none could.
  final String? via;
  final Handed? handed;

  /// The other install said it has it.
  final bool acked;

  /// Each route tried, in order, and what it said where it failed.
  final List<String> tried;

  bool get sent => via != null;

  @override
  String toString() => sent ? 'Delivery($id via $via${acked ? ', acked' : handed == Handed.held ? ', held' : ''})' : 'Delivery($id not sent: ${tried.join('; ')})';
}

/// Something that came, opened and told apart from its copies.
class Received {
  const Received(this.peer, this.envelope, this.via, {this.sealed = true, this.arrived});
  final Peer peer;
  final Envelope envelope;

  /// The route that brought it first.
  final String via;

  /// Whether it came sealed with the pair's key; nothing unsealed is passed on from someone a key is held for.
  final bool sealed;

  /// Which of this account's own devices sent it, where the hub vouches for that ([Arrived.device]).
  String? get device => arrived?.device;

  /// The way it came, without the packet: what is said back goes by the same link of the route's, where it holds links of
  /// its own ([Switchboard.send]'s `answering`). Null where it was not made by a switchboard.
  final Arrived? arrived;
}

/// The route that last carried something to someone, and the one that last brought something from them, each with when
/// (Settings › Routes, "Which route each conversation is on"). Null where nothing has gone, or come, that is
/// known of: this run, or the week before it as the app kept it (lib/net/routes_kept.dart).
@immutable
class RouteUse {
  const RouteUse({this.sentBy, this.sentAt, this.cameBy, this.cameAt});
  final String? sentBy, cameBy;
  final DateTime? sentAt, cameAt;

  /// When anything last went or came.
  DateTime get last => [?sentAt, ?cameAt].reduce((a, b) => a.isAfter(b) ? a : b);
}

/// Whoever keeps a ledger of what went to whom and what came from whom (lib/net/ledger.dart), as the switchboard tells
/// it: what a route took and what the route said of it, what came and by which route, what was answered, and that
/// something came from someone that could not be opened here. Only what was sealed for someone a key is held for; the
/// envelope is the ledger's to look at, and keeps no words of it.
abstract class SendLog {
  /// A route took [envelope] for [peer] and said [handed]: passed on, or kept for them.
  void sent(Peer peer, Envelope envelope, {required String via, required Handed handed});

  /// [envelope] came from [peer] by [via], the first copy of it.
  void came(Peer peer, Envelope envelope, {required String via});

  /// [peer] said they have what went as [id].
  void answered(Peer peer, String id);

  /// A packet from [peer] came by [via] that this device could not open (sealed for another device of this account).
  void unopened(Peer peer, {required String via});
}

/// Who the routes can reach: the app's list of the installs it has exchanged keys with, each by the name of its key.
/// Never by an address, which the list may hold for someone it isn't theirs.
abstract class PeerBook {
  /// Someone by their install's name.
  Peer? byId(String id);

  Iterable<Peer> get people;
}

/// Sends to people by the routes there are, and makes one stream of what all of them bring.
///
/// Which route takes something, how it is sealed, what is waited for and what goes again is the app's core's to know
/// (native/core/src/net/board.rs). This has the routes that are no relay's carry for it, and shows what it says.
class Switchboard {
  /// [core] is the device's; where it is not given it is that of the relay's route, on which the core sends by itself.
  ///
  /// [kept] is what [keep] was last given under each name that begins with one of [names]. [secrets] is where this device's
  /// own keys are: until they are read ([unlock]) everything is sealed with the key of the pair alone. [device] is this
  /// device's name among the account's, and [replaced] the one whose place it took, and when.
  Switchboard({
    required this.me,
    required this.peers,
    List<Carrier> carriers = const [],
    List<String>? order,
    DateTime Function()? now,
    Timer Function(Duration after, void Function() then)? timer,
    AppCore? core,
    String? device,
    ({String device, int at})? replaced,
    FsStore? secrets,
    Map<String, String> kept = const {},
    void Function(String name, String value)? keep,
  })  : _alone = core == null && !carriers.any((it) => it is HubCarrier),
        core = core ?? carriers.whereType<HubCarrier>().firstOrNull?.core ?? AppCore(now: now, timer: timer),
        _order = order ?? ['hub', 'p2p', 'lan', 'sms'],
        _device = device ?? NetCrypto.hex(NetCrypto.randomBytes(16)),
        _replaced = replaced,
        _store = secrets {
    // A core has one: the one before it is over.
    if (_host._board case final was?) _core.remove(was._part);
    _host._board = this;
    _core.add(_part = CorePart(kept: kept, under: names, keep: keep ?? (_, _) {}, begin: _begin));
    _usedSub = _core.routesUsed().listen(_nowUsed);
    _devicesSub = _core.netDevices().listen((all) => devices.value = all);
    carriers.forEach(add);
  }

  /// How the names begin that it keeps things under, with the app's choices.
  static final names = netNames();

  /// Where the device's own keys are in the system's store.
  static const secretsName = 'fs_prekeys';

  /// A route that carries at most this much at a time gets nothing but the envelope itself: a data text.
  static const smallRoute = 512;

  final AppCore core;
  final bool _alone;
  BoardHost get _host => core;
  Core get _core => _host.running;
  late final CorePart _part;
  final String _device;
  final ({String device, int at})? _replaced;

  /// This install's name.
  final String me;
  final PeerBook peers;

  /// Told what went and came ([SendLog]): the ledger the relay is checked by (lib/net/ledger.dart); none where null.
  SendLog? log;

  /// Tells the core all it can't have kept, also after it failed.
  void _begin(Core core) {
    _host._noneSent(this);
    unawaited(core.netBegin(me: me, device: _device, replaced: _replaced?.device, replacedAt: _replaced?.at ?? 0));
    if (_secrets case final had?) unawaited(core.netUnlock(had));
    unawaited(core.netPostQuantum(_postQuantum));
    _told.clear();
    know();
    _carriers.values.forEach(_sayRoute);
    _sayRoutes();
    if (_used.isNotEmpty) unawaited(seedUsed(_used));
  }

  // Whom it knows.

  final Map<String, Uint8List> _told = {};

  /// The people in [peers], or a key of theirs, may have changed.
  void know() {
    final now = {for (final p in [...peers.people, ?peers.byId(me)]) p.id: ?p.key};
    final changed = <NetKey>[
      for (final MapEntry(key: who, value: key) in now.entries)
        if (!listEquals(_told[who], key)) (who: who, key: key),
      for (final who in _told.keys)
        if (!now.containsKey(who)) (who: who, key: null),
    ];
    _told
      ..clear()
      ..addAll(now);
    if (changed.isNotEmpty) unawaited(_core.netKeys(false, changed));
  }

  /// The account's other devices that something is sealed for, which offer a key in what they send each other.
  final devices = ValueNotifier<List<NetDevice>>(const []);
  late final StreamSubscription<List<NetDevice>> _devicesSub;

  /// Told as one of someone's devices offers a key: [replaces] is the device it took the place of, and [unnamedOld] says
  /// that one of theirs which can't say its name was heard lately.
  void Function(String who, String device, {String? replaces, required bool unnamedOld})? onDevice;

  /// Told as a device that offers no key, and can't say its name, is heard from.
  void Function(String who)? onUnnamedOld;

  // This device's own keys.

  final FsStore? _store;
  String? _secrets;

  /// Whether they are still to be read.
  bool get locked => _store != null && _secrets == null;

  /// Reads them; false where the system's store can't be read now.
  Future<bool> unlock() async {
    if (!locked) return true;
    try {
      final read = await _store!.read(secretsName) ?? '';
      if (locked) unawaited(_core.netUnlock(_secrets = read));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The last writing of them.
  Future<bool> _writing = Future.value(true);

  Future<bool> _keepSecret(String name, String value) => _writing = () async {
        try {
          await _store!.write(name, value);
          _secrets = value;
          return true;
        } catch (_) {
          return false;
        }
      }();

  /// Whether this device is set to use post-quantum packets.
  bool get postQuantum => _postQuantum;
  bool _postQuantum = false;
  set postQuantum(bool on) {
    if (on != _postQuantum) unawaited(_core.netPostQuantum(_postQuantum = on));
  }

  /// Keeps now what would be kept in a while: the app is put away.
  Future<void> save() => _core.netSave();

  /// Forgets all it keeps: signing out.
  Future<void> forget() async {
    await _core.netForget();
    await _writing;
  }

  // The routes.

  /// The routes' names in the order they are tried. A route not named comes after those that are.
  List<String> get order => _order;
  List<String> _order;
  set order(List<String> value) {
    _order = value;
    _sayRoutes();
  }

  /// The routes the person has switched off.
  late final Set<String> off = _Off(_sayRoutes);

  void _sayRoutes() => unawaited(_core.routesAre(_order, [...off]));

  final Map<String, Carrier> _carriers = {};
  final Map<String, void Function()> _undo = {};

  /// Told whenever a route is added, taken out, or changes state: Settings draws from it.
  final changed = ValueNotifier<int>(0);

  /// The routes, in the order they are tried: what Settings lists, switches off and counts. Not one that carries only
  /// what is sent by its name ([CarrierTraits.named]), which is none of the person's routes; [carrier] finds it.
  List<Carrier> get carriers => [
        for (final c in _inOrder)
          if (!c.traits.named) c,
      ];

  /// Every route held, in the order they are tried: those that carry only what is sent by their name too.
  List<Carrier> get _inOrder {
    final list = _carriers.values.toList();
    int at(Carrier c) {
      final i = order.indexOf(c.id);
      return i < 0 ? order.length : i;
    }

    list.sort((a, b) => at(a).compareTo(at(b)));
    return list;
  }

  Carrier? carrier(String id) => _carriers[id];

  /// Whether [c] is a link of the same core, which sends by it without asking.
  bool _ownLink(Carrier c) => c is HubCarrier && identical(c.core, core);

  /// The most that waits to be opened of what one route of live links (the direct route) brought; what comes beyond is
  /// dropped. What other people's devices send straight never holds the relay's arrivals up behind more than that.
  static const mostWaiting = 128;

  /// Puts a route in, in place of any of the same name.
  void add(Carrier c) {
    remove(c.id);
    _carriers[c.id] = c;
    void stands() {
      _sayRoute(c);
      _bump();
    }

    var waiting = 0;
    final sub = c.arrived.listen((a) {
      if (c is LiveLinks && waiting >= mostWaiting) return;
      waiting++;
      unawaited(_core.routeCame((route: c.id, from: a.from, device: a.device, address: a.address, line: _numberOf(a.line), packet: a.bytes)).whenComplete(() => waiting--));
    });
    c.state.addListener(stands);
    _undo[c.id] = () {
      c.state.removeListener(stands);
      unawaited(sub.cancel());
    };
    stands();
  }

  void _sayRoute(Carrier c) {
    final t = c.traits;
    unawaited(_core.routeIs((
      id: c.id,
      link: _ownLink(c) ? (c as HubCarrier).link : null,
      up: c.state.value == CarrierState.up,
      maxPacket: t.maxPacket,
      maxParts: t.maxParts,
      metered: t.metered,
      live: t.live,
      answerWithin: t.ackWait.inMilliseconds,
      links: c is LiveLinks,
      wakes: t.wakes,
      named: t.named,
    )));
  }

  /// Takes a route out. It is not stopped: whoever made it does that.
  void remove(String id) {
    if (_carriers.remove(id) == null) return;
    _undo.remove(id)!();
    unawaited(_core.routeGone(id));
    _bump();
  }

  void _bump() => changed.value++;

  /// Starts every route not switched off; none is waited for.
  Future<void> start() async {
    for (final c in carriers) {
      if (!off.contains(c.id)) unawaited(c.start().catchError((_) {}));
    }
  }

  Future<void> stop() async {
    for (final c in _carriers.values) {
      await c.stop().catchError((_) {});
    }
  }

  /// Switches a route on or off, starting or stopping it.
  Future<void> setOn(String id, bool on) async {
    final c = _carriers[id];
    if (on) {
      off.remove(id);
      await c?.start().catchError((_) {});
    } else {
      off.add(id);
      await c?.stop().catchError((_) {});
    }
    _bump();
  }

  /// The routes something could go to [peer] by now, in order. One that carries only what is sent by its name
  /// ([CarrierTraits.named]) is among them where [only] names it, and never otherwise.
  List<Carrier> routes(Peer peer, {bool metered = false, Set<String>? only}) => [
        for (final c in _inOrder)
          if (!off.contains(c.id) && (only == null ? !c.traits.named : only.contains(c.id)) && c.state.value == CarrierState.up && (metered || !c.traits.metered) && c.reaches(peer)) c,
      ];

  // The links of a route that holds some, by the numbers the core knows them under.

  final Map<Object, int> _lines = {};
  int _line = 0;

  /// No more than this many are told apart; the one longest quiet is forgotten first.
  static const _mostLines = 256;

  int _numberOf(Object? line) {
    if (line == null) return 0;
    final number = _lines.remove(line) ?? ++_line;
    if (_lines.length >= _mostLines) _lines.remove(_lines.keys.first);
    return _lines[line] = number;
  }

  Object? _lineOf(int number) => _lines.entries.where((it) => it.value == number).firstOrNull?.key;

  // Sending.

  /// Those something is being sent to: whoever sends may know more of them than [peers] does.
  final _given = <Peer>[];

  /// Someone as [by] reaches them, or as they are known.
  Peer _peer(String id, [Carrier? by]) {
    final known = [..._given.where((it) => it.id == id), ?peers.byId(id), Peer(id: id)];
    return known.firstWhere((it) => by?.reaches(it) ?? true, orElse: () => known.first);
  }

  /// Sends [envelope] to [peer] by the first route that will take it.
  ///
  /// [metered] lets it go by a route that may cost money. [urgent] tries the routes after one that only kept it.
  /// [sealed] false sends it in the clear (a greeting to someone no key is held for). [only] keeps it to those
  /// routes. [answering] is what this answers: it goes by the route that came by, and on a route of live links by the
  /// link it came on. [linksOnly]: a route of live links carries it only by a link open now, as after a route that kept
  /// it: nothing is dialled or started for it.
  Future<Delivery> send(Peer peer, Envelope envelope, {bool metered = false, bool urgent = false, bool sealed = true, Set<String>? only, Arrived? answering, bool linksOnly = false}) async {
    _given.add(peer);
    final sent = await _goes(
        envelope,
        (number) => _core.netSend((
              number: number,
              to: peer.id,
              key: peer.key,
              envelope: envelope.encode(),
              sealed: sealed,
              metered: metered,
              urgent: urgent,
              only: only?.toList(),
              linksOnly: linksOnly,
              quiet: envelope.nobodyWrote,
              answers: answering?.carrier,
              line: _numberOf(answering?.line),
            )));
    _given.remove(peer);
    return sent;
  }

  /// Sends [envelope] to the account's other devices, which share [key]: by the relay, which hands it to those on it or
  /// keeps it for one that is away; and by the account's own room as [room] says, for those on other relays (OwnRoom). With
  /// [relay] false by the room alone; with [hubOnly] by no route of this device's own.
  Future<Delivery> sendToOwn(Envelope envelope, {required Uint8List? key, bool hubOnly = false, OwnHow? room, bool relay = true}) =>
      _goes(envelope, (number) => _core.ownSend((number: number, key: key ?? Uint8List(0), envelope: envelope.encode(), relayOnly: hubOnly, room: room, roomOnly: !relay)));

  /// Has the core send [envelope] under a number, and waits for what became of it.
  Future<Delivery> _goes(Envelope envelope, Future<void> Function(int number) send) async {
    if (!identical(_host._board, this)) return Delivery(envelope.id, tried: [notSentWords(NotSent.noRoute)]);
    final gone = Completer<NetWent>();
    unawaited(send(_host._sends(this, gone)));
    final sent = await gone.future;
    return Delivery(envelope.id, via: sent.via, handed: sent.via == null ? null : _handed(sent.held), acked: sent.acked, tried: [for (final it in sent.tried) _words(it)]);
  }

  static Handed _handed(bool held) => held ? Handed.held : Handed.passed;

  static String _words(NetTry it) => switch (it.why) {
        null => it.route,
        final why when it.route.isEmpty => notSentWords(why),
        NotSent.failed => '${it.route}: ${it.said}',
        final why => '${it.route}: ${notSentWords(why)}',
      };

  /// Sends [envelope] to [peer] by every route that would take it now and costs nothing, each on its own (the same
  /// envelope, so the other end takes it once): what must reach them though one route may be the one at fault, the
  /// name watch's word that the relay gave their username to another account (native/core/src/people/name_watch.rs). A route of live
  /// links (the direct route) only by a link open now: nothing is dialled or started for it. What
  /// became of it by each.
  Future<List<Delivery>> sendEveryWay(Peer peer, Envelope envelope) async => [
        for (final c in routes(peer))
          if (c.traits.maxPacket > smallRoute && (c is! LiveLinks || (c as LiveLinks).linked(peer))) await send(peer, envelope, only: {c.id}, linksOnly: true),
      ];

  /// Sends [envelope] to [peer] on [line], a link of the route [via] (one [Received.arrived] came on): by that link
  /// while it is open, else by another open to them, and never by a dial or another route. What the ledger's comparing
  /// says, and what it sends again, goes so (lib/net/ledger.dart).
  Future<Delivery> sendOn(Peer peer, Envelope envelope, {required String via, required Object? line}) => send(peer, envelope, answering: Arrived(via, Uint8List(0), line: line));

  /// What went to [peerId] as [id] and has had no answer, while it may still be sent again: where the other end says it
  /// never came. Not a call that has stopped ringing or been called off.
  Future<Envelope?> held(String peerId, String id) async {
    final said = await _core.netUnanswered(peerId, id);
    return said == null ? null : Envelope.decode(said);
  }

  /// [peerId]'s device says it has what went as [id], though its answer never came here (the ledger's comparing,
  /// lib/net/ledger.dart): taken as that answer.
  void answeredBy(String peerId, String id) => unawaited(_core.netHas(peerId, id));

  /// Lets go of everything kept to send [peerId] again: they are no one to this device now (the account's own other
  /// devices, once this one is out of the account).
  void letGoOf(String peerId) => unawaited(_core.netLetGo(peerId));

  // What the core asks of the routes that are not its own.

  List<RouteTo> _reaching(String who) => [
        for (final c in _carriers.values)
          if (!_ownLink(c))
            if (_peer(who, c) case final peer when c.reaches(peer)) (id: c.id, linked: c is LiveLinks && (c as LiveLinks).linked(peer)),
      ];

  Future<RouteTook> _carry(String route, String to, Uint8List packet, RouteBy by, int line) async {
    final c = _carriers[route], peer = _peer(to, c);
    if (c == null || by == RouteBy.linked && !(c as LiveLinks).linked(peer)) return (how: RouteHow.notLinked, why: '');
    try {
      final handed = await switch (by) {
        RouteBy.quiet when c is QuietSender => (c as QuietSender).sendQuiet(peer, packet),
        RouteBy.any || RouteBy.quiet => c.send(peer, packet),
        RouteBy.linked => (c as LiveLinks).sendLinked(peer, packet),
        RouteBy.line => (c as LiveLinks).sendOn(peer, _lineOf(line), packet),
      };
      return (how: handed == Handed.held ? RouteHow.held : RouteHow.passed, why: '');
    } catch (why) {
      return (how: RouteHow.failed, why: '$why');
    }
  }

  // What came, and what became of what went.

  final _received = StreamController<Received>.broadcast();
  final _strangers = StreamController<({String from, Envelope envelope, String via, String? address})>.broadcast();
  final _acks = StreamController<String>.broadcast();

  /// What came, from people a key is held for.
  Stream<Received> get received => _received.stream;

  /// What came in the clear from a name no key is held for, or from one that is by a route that vouches who sent it: a
  /// greeting, which the app decides what to do with.
  Stream<({String from, Envelope envelope, String via, String? address})> get strangers => _strangers.stream;

  /// The name of each thing sent as the other install says it has it, however late.
  Stream<String> get acked => _acks.stream;

  void _came(NetCame it) {
    final peer = peers.byId(it.from), envelope = Envelope.decode(it.envelope);
    if (peer == null || envelope == null) return;
    _logged((log) => log.came(peer, envelope, via: it.route));
    _received.add(Received(peer, envelope, it.route, arrived: Arrived(it.route, Uint8List(0), from: it.from, device: it.device, address: it.address, line: _lineOf(it.line))));
  }

  void _greeting(NetCame it) {
    if (Envelope.decode(it.envelope) case final envelope?) _strangers.add((from: it.from, envelope: envelope, via: it.route, address: it.address));
  }

  void _answered(String who, String id) {
    _acks.add(id);
    _logged((log) => log.answered(_peer(who), id));
  }

  /// Tells the ledger something; whatever goes wrong there stays there.
  void _logged(void Function(SendLog log) tell) {
    try {
      if (log case final log?) tell(log);
    } catch (_) {}
  }

  // Which route each person is on.

  /// Which route last carried something to each person, and which brought something from them ([RouteUse]), by their
  /// install's name: what this switchboard saw, and what the app kept from the run before ([seedUsed]). Never told
  /// anyone; the app keeps it on the device, out of any backup (lib/net/routes_kept.dart). No more than [mostUsed] people,
  /// the longest quiet first.
  Map<String, RouteUse> get used => UnmodifiableMapView(_used);
  final Map<String, RouteUse> _used = {};
  static const mostUsed = 200;
  late final StreamSubscription<RoutesUsed> _usedSub;

  /// Goes up whenever [used] changes: Settings › Routes draws from it.
  final usedChanged = ValueNotifier<int>(0);

  void _nowUsed(RoutesUsed now) {
    if (now.whole) {
      if (_used.isEmpty && now.used.isEmpty) return;
      _used.clear();
    }
    DateTime? at(int ms) => ms == 0 ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    String? by(String route) => route.isEmpty ? null : route;
    for (final it in now.used) {
      _used.remove(it.who);
      _used[it.who] = RouteUse(sentBy: by(it.sentBy), sentAt: at(it.sentAt), cameBy: by(it.cameBy), cameAt: at(it.cameAt));
    }
    while (_used.length > mostUsed) {
      _used.remove(_used.keys.first);
    }
    usedChanged.value++;
  }

  /// Takes what was kept of [used] from the run before ([kept], the longest quiet first): each person's routes as they
  /// were, behind whatever this run has already seen of anyone, and never in place of it.
  Future<void> seedUsed(Map<String, RouteUse> kept) => _core.routesUsedBefore([
        for (final MapEntry(key: who, value: it) in kept.entries)
          (who: who, sentBy: it.sentBy ?? '', sentAt: it.sentAt?.millisecondsSinceEpoch ?? 0, cameBy: it.cameBy ?? '', cameAt: it.cameAt?.millisecondsSinceEpoch ?? 0),
      ]);

  /// Forgets which route anyone was on: signing out.
  Future<void> clearUsed() => _core.routesUsedForget();

  /// Ends it. The routes are not stopped: whoever made them does that. What is on its way is said not to have gone.
  Future<void> dispose() async {
    _carriers.keys.toList().forEach(remove);
    unawaited(_core.netKeys(true, const []));
    _core.remove(_part);
    await _usedSub.cancel();
    await _devicesSub.cancel();
    if (_alone) await _core.end();
    if (identical(_host._board, this)) _host._board = null;
    _host._noneSent(this);
    await _received.close();
    await _strangers.close();
    await _acks.close();
    changed.dispose();
  }
}

/// The routes switched off, telling of each change.
class _Off extends SetBase<String> {
  _Off(this._changed);
  final void Function() _changed;
  final _all = <String>{};

  @override
  bool add(String value) => _tell(_all.add(value));
  @override
  bool remove(Object? value) => _tell(_all.remove(value));
  bool _tell(bool changed) {
    if (changed) _changed();
    return changed;
  }

  @override
  bool contains(Object? element) => _all.contains(element);
  @override
  String? lookup(Object? element) => _all.lookup(element);
  @override
  Iterator<String> get iterator => _all.iterator;
  @override
  int get length => _all.length;
  @override
  Set<String> toSet() => {..._all};
}

/// What the app's core asks and says of the switchboard (native/core/src/net/board.rs), for the one there is on it.
mixin BoardHost implements Host {
  Core get running;

  Switchboard? _board;

  final _sending = <int, (Switchboard, Completer<NetWent>)>{};
  int _sent = 0;

  int _sends(Switchboard by, Completer<NetWent> done) {
    _sending[_sent = (_sent + 1) & 0xffffffff] = (by, done);
    return _sent;
  }

  /// Nothing comes any more of what [by] was sending.
  void _noneSent(Switchboard by) => _sending.removeWhere((_, it) {
        if (it.$1 == by) it.$2.complete((via: null, held: false, acked: false, tried: const [(route: '', why: NotSent.lost, said: '')]));
        return it.$1 == by;
      });

  @override
  Future<List<RouteTo>> routeReaches(String who) async => _board?._reaching(who) ?? const [];
  @override
  Future<RouteTook> routeSend({required String route, required String to, required Uint8List packet, required RouteBy by, required int line}) async =>
      await _board?._carry(route, to, packet, by, line) ?? (how: RouteHow.notLinked, why: '');
  @override
  Future<bool> keepSecret(String name, String value) async => await _board?._keepSecret(name, value) ?? false;
  @override
  void netSent(int number, NetWent how) => _sending.remove(number)?.$2.complete(how);
  @override
  void netHanded({required String to, required String id, required String kind, required String route, required bool held}) =>
      _board?._logged((log) => log.sent(_board!._peer(to), Envelope(id: id, kind: kind), via: route, handed: Switchboard._handed(held)));
  @override
  void netAnswered(String who, String id) => _board?._answered(who, id);
  @override
  void netCame(NetCame it) => _board?._came(it);
  @override
  void netGreeting(NetCame it) => _board?._greeting(it);
  @override
  void netUnopened(String from, String route) => _board?._logged((log) => log.unopened(_board!._peer(from), via: route));
  @override
  void netDevice({required String who, required String device, String? replaces, required bool unnamedOld}) =>
      _board?.onDevice?.call(who, device, replaces: replaces, unnamedOld: unnamedOld);
  @override
  void netOldDevice(String who) => _board?.onUnnamedOld?.call(who);
}
