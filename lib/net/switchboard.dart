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

/// This route is registered and reached in the core. The adapter links it to the device.
abstract interface class CoreCarrier {}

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
  const Received(this.peer, this.envelope, this.via, {this.sealed = true, this.arrived, this.notice});
  final NetworkNotice? notice;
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

/// Whoever keeps a ledger of what went to whom and what came from whom (lib/net/ledger.dart), as the core tells it.
abstract class SendLog {
  /// A route took what is named [id] for [who], or kept it for them; it came from them by [route]; they say they have it; or
  /// something of theirs came that could not be opened here, which has no name.
  void logged(Logged what, {required String who, required String id, required String route});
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
        _order = order ?? defaults.order.toList(),
        _device = device ?? NetCrypto.hex(NetCrypto.randomBytes(16)),
        _replaced = replaced,
        _store = secrets {
    // A core has one: the one before it is over.
    if (_host._board case final was?) {
      _core.remove(was._part);
      _host._noneSent(was);
    }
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
  static final defaults = boardDefaults();
  static final smallRoute = defaults.small;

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
  SendLog? get log => _log;
  SendLog? _log;
  set log(SendLog? log) {
    _log = log;
    unawaited(_core.netLog(log != null));
  }

  /// Tells the core all it can't have kept, also after it failed.
  void _begin(Core core) {
    _host._noneSent(this);
    unawaited(core.netBegin(me: me, device: _device, replaced: _replaced?.device, replacedAt: _replaced?.at ?? 0));
    if (_secrets case final had?) unawaited(core.netUnlock(had));
    unawaited(core.netPostQuantum(_postQuantum));
    if (_log != null) unawaited(core.netLog(true));
    know();
    _carriers.values.forEach(_sayRoute);
    _sayRoutes();
    if (_used.isNotEmpty) unawaited(seedUsed(_used));
  }

  // Whom it knows.

  /// Refresh the complete address book. The core compares it with the keys it already has.
  void know() {
    unawaited(_core.netBook([for (final p in [...peers.people, ?peers.byId(me)]) (who: p.id, key: p.key)]));
  }

  /// The account's other devices that something is sealed for, which offer a key in what they send each other.
  final devices = ValueNotifier<List<NetDevice>>(const []);
  late final StreamSubscription<List<NetDevice>> _devicesSub;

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
          if (name == 'fs_prekeys') _secrets = value;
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
  late final _disabled = _Off(_sayRoutes);
  Set<String> get off => _disabled;
  void switched(NetworkSwitch plan) => _disabled.replace(plan.disabled);

  void _sayRoutes() => unawaited(_core.routesAre(_order, [...off]));

  final Map<String, Carrier> _carriers = {};
  final Map<String, void Function()> _undo = {};

  /// Told whenever a route is added, taken out, or changes state: Settings draws from it.
  final changed = ValueNotifier<int>(0);

  /// The routes, in the order they are tried: what Settings lists, switches off and counts. Not one that carries only
  /// what is sent by its name ([CarrierTraits.named]), which is none of the person's routes; [carrier] finds it.
  List<Carrier> get carriers => _candidates();

  List<Carrier> _candidates({bool starting = false, bool sending = false, bool metered = false, Set<String>? only}) {
    final list = _carriers.values.toList();
    final rows = boardCandidates(
      routes: [for (final c in list) (id: c.id, named: c.traits.named, metered: c.traits.metered, up: c.state.value == CarrierState.up)],
      order: order, off: off.toList(), starting: starting, sending: sending, metered: metered, only: only?.toList(),
    );
    return [for (final i in rows) list[i]];
  }

  /// The route with this id, if attached.
  Carrier? carrier(String id) => _carriers[id];

  /// Whether [c] is a link of the same core, which sends by it without asking.
  bool _ownLink(Carrier c) => c is HubCarrier && identical(c.core, core);

  /// The most that waits to be opened of what one route of live links (the direct route) brought; what comes beyond is
  /// dropped. What other people's devices send straight never holds the relay's arrivals up behind more than that.
  static final mostWaiting = defaults.waiting;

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
      final first = boardArrival(c is LiveLinks, waiting);
      if (first == null) return;
      waiting++;
      unawaited(_take(c, a, first).whenComplete(() => waiting--));
    });
    c.state.addListener(stands);
    _undo[c.id] = () {
      c.state.removeListener(stands);
      unawaited(sub.cancel());
    };
    stands();
  }

  /// Has the core take what [c] brought. Where the core fails, by this or by something else, it is given it again, for some
  /// eight minutes: a disk may be full.
  Future<void> _take(Carrier c, Arrived a, BoardArrival next) async {
    while (identical(_carriers[c.id], c)) {
      try {
        return await _core.routeCame((route: c.id, from: a.from, device: a.device, address: a.address, line: _numberOf(a.line), packet: a.bytes));
      } on CoreFault {
        final retry = boardRedeliver(next.attempt);
        if (retry == null) return;
        next = retry;
        await Future<void>.delayed(Duration(milliseconds: next.delay));
      }
    }
  }

  void _sayRoute(Carrier c) {
    if (c is CoreCarrier) return;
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
    for (final c in _candidates(starting: true)) {
      unawaited(c.start().catchError((_) {}));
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
    switched(networkSetRoute(id: id, on: on, disabled: off.toList()));
    await (on ? c?.start() : c?.stop())?.catchError((_) {});
    _bump();
  }

  /// The routes something could go to [peer] by now, in order. One that carries only what is sent by its name
  /// ([CarrierTraits.named]) is among them where [only] names it, and never otherwise.
  List<Carrier> routes(Peer peer, {bool metered = false, Set<String>? only}) => [
        for (final c in _candidates(sending: true, metered: metered, only: only))
          if (c.reaches(peer)) c,
      ];

  // The links of a route that holds some, by the numbers the core knows them under.

  final Map<Object, int> _lines = {};
  int _line = 0;

  int _numberOf(Object? line) {
    if (line == null) return 0;
    final plan = boardLine(number: _lines.remove(line), last: _line, held: _lines.length);
    _line = plan.last;
    if (plan.evict) _lines.remove(_lines.keys.first);
    return _lines[line] = plan.number;
  }

  Object? _lineOf(int number) => _lines.entries.where((it) => it.value == number).firstOrNull?.key;

  // Sending.

  /// Those something is being sent to: whoever sends may know more of them than [peers] does.
  final _given = <Peer>[];

  /// Someone as [by] reaches them, or as they are known.
  Peer _peer(String id, [Carrier? by]) {
    final known = [..._given.where((it) => it.id == id), ?peers.byId(id), Peer(id: id)];
    return known[boardPeer([for (final peer in known) by?.reaches(peer) ?? true])];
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
    try {
      return await _goes(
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
    } finally {
      _given.remove(peer);
    }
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
    final number = _host._sends(this, gone);
    try {
      await send(number);
    } on CoreFault {
      // A turn rejected during restart may never produce a send callback.
      _host.netSent(number, boardLost());
    } catch (_) {
      _host._sending.remove(number);
      rethrow;
    }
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
          if (c is! CoreCarrier && !_ownLink(c))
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

  /// What came from people a key is held for, of the kinds that no part of the core takes (native/core/src/net/kinds.rs).
  Stream<Received> get received => _received.stream;

  void _came(NetCame it) {
    final peer = peers.byId(it.from), envelope = Envelope.decode(it.envelope);
    if (peer == null || envelope == null) return;
    _received.add(Received(peer, envelope, it.route, notice: it.notice, arrived: Arrived(it.route, Uint8List(0), from: it.from, device: it.device, address: it.address, line: _lineOf(it.line))));
  }

  // Which route each person is on.

  /// Which route last carried something to each person, and which brought something from them ([RouteUse]), by their
  /// install's name: what this switchboard saw, and what the app kept from the run before ([seedUsed]). Never told
  /// anyone; the app keeps it on the device, out of any backup (lib/net/routes_kept.dart). No more than [mostUsed] people,
  /// the longest quiet first.
  Map<String, RouteUse> get used => UnmodifiableMapView(_used);
  final Map<String, RouteUse> _used = {};
  static final mostUsed = defaults.used;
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
    changed.dispose();
  }
}

/// The routes switched off, telling of each change.
class _Off extends SetBase<String> {
  _Off(this._changed);
  final void Function() _changed;
  final _all = <String>{};

  void replace(List<String> ids) {
    if (listEquals(ids, _all.toList())) return;
    _all..clear()..addAll(ids);
    _changed();
  }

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
    do {
      _sent = boardNextSend(_sent);
    } while (_sending.containsKey(_sent));
    _sending[_sent] = (by, done);
    return _sent;
  }

  /// Nothing comes any more of what [by] was sending.
  void _noneSent(Switchboard by) => _sending.removeWhere((_, it) {
        if (it.$1 == by) it.$2.complete(boardLost());
        return it.$1 == by;
      });

  /// Whether something can be sealed for [who], whose key the core is told now.
  bool holdsKeyOf(String who) {
    _board?.know();
    return _board?.peers.byId(who)?.key != null;
  }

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
  void netCame(NetCame it) => _board?._came(it);

  /// Whatever goes wrong with the ledger stays there.
  @override
  void netLogged({required Logged what, required String who, required String id, required String route}) {
    try {
      _board?.log?.logged(what, who: who, id: id, route: route);
    } catch (_) {}
  }
}
