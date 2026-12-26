import 'dart:async';
import 'dart:convert';
import 'dart:math' show max;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';
import 'package:uplink_crypto/signer.dart';
import 'package:uplink_routes/carrier.dart';

import '../app_core.dart';
import '../relay_host/address.dart';
import 'hub_link.dart';
import 'tunnel/tunnel.dart' show Tunnel;

// NetSigner and KeysSigner are in uplink_crypto (signer.dart), where a plugin's review signature reaches them too.
export 'package:uplink_crypto/signer.dart';

/// What a relay says of itself as the app reaches it: its own name and key, the address it is known by where it claims one, the
/// relay it stays linked to where it has no address of its own, and whether it talks to other relays.
class HubRelay {
  const HubRelay({required this.id, required this.key, this.url, this.via, this.fed = false});
  static HubRelay? of(RelayIs? it) => it == null ? null : HubRelay(id: it.id, key: base64Encode(it.key), url: it.url, via: it.via, fed: it.talks);

  /// The relay's name (NetCrypto.idOf its key) and its public key in base64.
  final String id;
  final String key;

  /// Its hub's address as other relays know it; null where it claims none.
  final String? url;

  /// The public relay it stays linked to, for one with no address of its own (hosted from an app).
  final String? via;

  /// Whether it passes packets to other relays and asks them who someone is.
  final bool fed;
}

/// Something that happened in a room: who is in it on joining, then who came and went.
class RoomEvent {
  const RoomEvent(this.room, {this.members, this.came, this.went, this.closed = false, this.replaced = false, this.putOut = false});
  final String room;

  /// Who is in the room, said on joining it; or who came; or who went. One of them at a time.
  final List<String>? members;
  final String? came;
  final String? went;

  /// The route was lost: nobody in the room can be reached by it until it is joined again.
  final bool closed;

  /// With [closed]: the route was not lost but taken, by another connection of this same device (the hub's 4409: a
  /// second window of the app). A call is left for it, not mended (VoiceSession).
  final bool replaced;

  /// Put out of the room by the relay: an admins-only room whose admin list no longer names this install. It is not
  /// joined again.
  final bool putOut;
}

/// The route through a server's hub (services/relay/lib/hub.dart): this install dials out to it and is found there by its
/// name. It works between any two networks. A packet for someone who is not connected is kept by the hub and handed over
/// when they next are. The hub sees names and sizes, never contents. It also keeps rooms ([join]), which a voice room and a
/// group are made on.
///
/// What is said on the connection, and when it is dialled again, is the app's core's to know (native/core/src/relays/link.rs).
/// This holds the sockets for it, and shows what it says.
class HubCarrier implements Carrier, QuietSender {
  /// [core] is the device's, which a switchboard on the same one sends by at once; a route without gets one of its own.
  /// [kept] is what [keep] was last given under each name that begins with one of [places]: how far each room was taken in.
  /// Without it nothing is kept. [retry] is the wait before the next dial, for a test.
  HubCarrier({required this.url, required this.signer, Duration? retry, HubDial? dial, DateTime Function()? now, AppCore? core, Map<String, String>? kept, void Function(String name, String value)? keep})
      : _retry = retry,
        _dial = dial ?? dialHub,
        _now = now ?? DateTime.now,
        _alone = core == null,
        core = core ?? AppCore(now: now),
        _kept = kept {
    link = _host._add(this);
    _core.add(_part = CorePart(kept: kept ?? const {}, under: kept == null ? const [] : places, keep: keep ?? (_, _) {}, begin: _begin));
  }

  /// How the names begin that a room's place is kept under.
  static const places = ['hub_room_at|', 'own_room_at|'];

  /// The core this is a link of, and the number it has there.
  final AppCore core;
  final bool _alone;
  LinkHost get _host => core;
  late final int link;

  Core get _core => _host.running;
  final Map<String, String>? _kept;
  late final CorePart _part;

  /// Begins the link, also again after the core failed.
  void _begin(Core core) {
    _letGo();
    final retry = _retry;
    unawaited(core.linkMake((
      link: link,
      url: url,
      id: signer.id,
      key: signer.publicKey,
      device: device,
      keeps: _kept != null,
      pace: retry == null ? null : (retry: retry.inMilliseconds, nudge: nudgeWait.inMilliseconds, mark: markWait.inMilliseconds),
    )));
    if (_awayNow) unawaited(core.linkAway(link, true));
    unawaited(core.linkMode(link, LinkMode.values.byName(_mode)));
    if (_push != null) unawaited(core.linkPush(link, jsonEncode(_push)));
    if (_watched.isNotEmpty) unawaited(core.linkWatch(link, [..._watched]));
    _joins.keys.forEach(_sayJoin);
    _looked.forEach((room, token) => unawaited(core.linkLook(link: link, room: room, token: token)));
    if (_wanted) unawaited(core.linkStart(link));
  }

  /// Forgets the connections there are, and tells whoever waits for something on them.
  void _letGo() {
    _host._letGo(this);
    for (final room in _joins.keys) {
      _roomGone(room);
    }
    looking.clear();
    if (here.value.isNotEmpty || away.value.isNotEmpty || busy.value.isNotEmpty) {
      here.value = away.value = busy.value = const {};
      presence.value++;
    }
  }

  /// Ends it, for one that won't be started again.
  Future<void> dispose() async {
    _wanted = false;
    _core.remove(_part);
    _joins.clear();
    try {
      await (_alone ? _core.end() : _core.linkDrop(link));
    } finally {
      _letGo();
      _host._carriers.remove(link);
      state.value = CarrierState.off;
    }
  }

  /// Which of its identity's devices this install is, said as it signs in (Net.start sets it): a phone and its computer
  /// can be here at once under one identity, each handed what is sent to it. Empty, another connection that says none takes
  /// this one's place.
  static String device = '';

  /// The hub's address: `wss://satellite.im/hub`.
  final String url;
  final NetSigner signer;
  final Duration? _retry;

  /// How the hub is reached (hub_link.dart): a WebSocket to [url] where nothing else was given.
  final HubDial _dial;
  final DateTime Function() _now;

  /// How long a connection held through a long time away has to answer before it is made again, and how long the mark that
  /// ends a room's packets is waited for, where [_retry] is given.
  @visibleForTesting
  static Duration nudgeWait = const Duration(seconds: 3), markWait = const Duration(seconds: 2);

  @override
  String get id => 'hub';
  @override
  String get name => 'Relay server';
  @override
  String get about => 'Through a server on the internet. Works between any two networks; the server sees who talks to whom, never what is said.';

  /// The longest packet the hub's route carries in one piece (the hub itself takes 64 KiB, with its own header). The
  /// direct route holds to the same (p2p/p2p_carrier.dart), so a packet made for one fits the other.
  static const maxPacket = packetMost;

  @override
  CarrierTraits get traits => const CarrierTraits(maxPacket: maxPacket);

  // How it stands, as the core last said.

  @override
  final ValueNotifier<CarrierState> state = ValueNotifier(CarrierState.off);
  @override
  String? problem;

  /// What the relay said of itself at the last sign-in; null from a relay from before.
  HubRelay? relay;

  /// Whether the relay runs in someone's app (lib/relay_host): whoever runs it sees which installs talk and when, and it is
  /// up only while their app is.
  bool hosted = false;

  /// Whether the relay asks for a pass phrase.
  bool asksPass = false;

  /// Why the relay refused this app's pass phrase, where it did: `needed` (none given), `wrong`, or `busy` (too many wrong
  /// ones lately). It is not dialled again by itself until one is given ([passAgain]); after `busy`, once the relay lets it.
  String? passRefused;

  /// Whether the relay takes reactions as a packet of their own ([sendReaction]), keeps admins-only rooms, and hands a packet
  /// to one in a room alone ([sendRoomTo]).
  bool takesReactions = false, takesAdminsOnly = false, takesRoomOne = false;

  /// When the connection now up signed in, and when anything last came on it, in milliseconds; 0 before the first. The
  /// relay's frames come in order, so whatever it wrote before the one at [heardAt] has been taken in.
  int signedInAt = 0, heardAt = 0;

  /// When the relay last started, by this device's clock: what it kept for someone before then went with the restart. 0
  /// where it didn't say.
  int relayStartedAt = 0;

  /// Where this connection's rooms are: a rooms' relay's hub address, this relay's own, or null where it said nothing.
  String? roomsAt;

  /// The relay's TURN server for calls, with a username and password good for a day, as it handed it out with the last room
  /// joined: an RTCIceServer entry. Null where the hub has none.
  Map<String, Object>? callRelay;
  String? _ice;

  /// The link helpers the hub named: what the direct route's node is given (lib/net/p2p). Set anew at every sign-in, so
  /// whoever listens is told each time the hub has said; a lost connection leaves them, since that is when they are needed.
  ValueListenable<List<String>> get helpers => _helpers;
  final ValueNotifier<List<String>> _helpers = ValueNotifier(const []);

  void _is(LinkNow now) {
    final up = now.phase == LinkPhase.up;
    relay = HubRelay.of(now.relay);
    hosted = now.hosted;
    asksPass = now.asksPass;
    takesReactions = now.takesReactions;
    takesAdminsOnly = now.takesAdminsOnly;
    takesRoomOne = now.takesToOne;
    relayStartedAt = now.startedAt;
    roomsAt = now.rooms == '' ? url : now.rooms;
    if (now.ice case final ice? when ice != _ice) callRelay = (jsonDecode(_ice = ice) as Map).cast();
    passRefused = switch (now.trouble) {
      LinkTrouble.passNeeded => 'needed',
      LinkTrouble.passWrong => 'wrong',
      LinkTrouble.passBusy => 'busy',
      _ => null,
    };
    problem = switch (now.trouble) {
      null => null,
      LinkTrouble.unreached => 'The relay server could not be reached',
      LinkTrouble.lost => 'The connection to the relay server was lost',
      LinkTrouble.wrongRelay => wrongRelayWords,
      LinkTrouble.refused => 'The relay server refused this app: ${now.said ?? 'no reason given'}',
      LinkTrouble.passNeeded || LinkTrouble.passWrong || LinkTrouble.passBusy => now.said ?? 'This relay asks for a pass phrase.',
      LinkTrouble.startedOver => 'This account started over with new keys on another device.',
    };
    if (now.onion case final onion?) Tunnel.instance.learnOnion(Uri.tryParse(url)?.host ?? '', onion);
    if (!up) looking.clear();
    if (up && state.value != CarrierState.up) {
      signedInAt = now.signedInAt;
      heardAt = max(heardAt, signedInAt);
      // Before the route is up: whoever acts on that has the helpers this hub names.
      _helpers.value = List.unmodifiable(now.helpers);
    }
    state.value = switch (now.phase) {
      LinkPhase.off => CarrierState.off,
      LinkPhase.connecting => CarrierState.connecting,
      LinkPhase.up => CarrierState.up,
      LinkPhase.down => CarrierState.down,
    };
  }

  // The connection.

  bool _wanted = false;

  /// The number of the last connection that was dialled: the one in use, where any is.
  int _last = 0;

  @override
  Future<void> start() {
    _wanted = true;
    return _core.linkStart(link);
  }

  @override
  Future<void> stop() {
    _wanted = false;
    return _core.linkStop(link);
  }

  /// The app has come back to the screen: a connection that is down is tried now, and one held while it was [away] for long
  /// is asked whether it is there, since the phone may have let it die without saying so.
  void nudge({Duration away = Duration.zero}) => unawaited(_core.linkNudge(link, away.inMilliseconds));

  /// The connection is made again at once, wherever the route stood: the way out changed (lib/net/tunnel/tunnel.dart), or it
  /// was found not to answer.
  Future<void> redial() => _core.linkDialAgain(link);

  /// The pass phrase for this relay, where the person gave one (the routes keep it: lib/net/net.dart). Nothing of it is said
  /// but a proof made for the one connection.
  String? Function()? pass;

  /// A pass phrase was given (or changed) for this relay: tried at once, wherever the route stood.
  void passAgain() {
    final waits = state.value == CarrierState.down && passRefused != null;
    _sayPass();
    if (!waits) unawaited(redial());
  }

  void _sayPass() => unawaited(_core.linkPass(link, pass?.call() ?? ''));

  /// Whether the relay answers on the connection held now, and within that time. False where no connection is signed in. A
  /// connection the phone let die reads open for up to a minute more, and what is written to it meanwhile goes nowhere.
  ///
  /// [rooms]: whoever keeps this connection's rooms is asked instead, by the way the rooms' packets go. Its answer says it
  /// has taken everything this connection said of rooms before the asking.
  Future<bool> alive({Duration within = const Duration(seconds: 5), bool rooms = false}) =>
      _host._ask(this, (number) => _core.linkAsk(link: link, number: number, within: within.inMilliseconds, rooms: rooms));

  Future<HubLink> _dialled(int line) {
    _last = line;
    if (pass != null) _sayPass();
    return _dial(url);
  }

  /// Something came on the connection [line] at [at], and the core has it.
  void _heardOn(int line, int at) {
    if (line == _last && state.value == CarrierState.up) heardAt = max(heardAt, at);
  }

  // Packets for one name.

  final _arrived = StreamController<Arrived>.broadcast();

  /// What came for this account. Not where a switchboard on the same core takes it in, but for what is given to [adopt].
  @override
  Stream<Arrived> get arrived => _arrived.stream;

  /// Takes a packet as come by this route, with the device that sent it where the relay vouched for one.
  void adopt(String from, Uint8List bytes, {String? device}) => _arrived.add(Arrived(id, bytes, from: from, device: device));

  /// A hub reaches anyone: someone who is not connected to it is kept for.
  @override
  bool reaches(Peer peer) => state.value == CarrierState.up;

  /// Hands [packet] to the hub for [peer]: passed on where they are connected, held for them where they aren't. Fails where
  /// the hub refuses it or says nothing.
  @override
  Future<Handed> send(Peer peer, Uint8List packet) => _send(peer, packet, quiet: false);

  /// The same, marked as nothing to read where the relay knows the mark: it wakes no app that is closed.
  @override
  Future<Handed> sendQuiet(Peer peer, Uint8List packet) => _send(peer, packet, quiet: true);

  Future<Handed> _send(Peer peer, Uint8List packet, {required bool quiet}) =>
      _host._send(this, (number) => _core.linkSend(link: link, number: number, to: peer.id, packet: packet, quiet: quiet));

  final Set<String> _crossed = {};

  /// Whether the last packet sent to [id] was passed by this relay to another relay (or is kept for one): false where it was
  /// only kept here, as for someone who lives here.
  bool passedOn(String id) => _crossed.contains(id);

  /// The names whose last packet waits on this relay for their relay to be reached.
  final Set<String> waitingFor = {};

  /// Why the relay refused the last packet to each name it refused, in words to show; gone once one is taken.
  final Map<String, String> refusedWhy = {};

  // Names.

  final _handles = StreamController<Map<String, dynamic>>.broadcast();

  /// What the server's keeper of handles says to this install (services/relay/lib/handles.dart). lib/me/me.dart listens.
  Stream<Map<String, dynamic>> get handles => _handles.stream;

  /// Says something to the keeper of handles; false where the route is not up.
  bool sayHandles(Map<String, Object?> what) {
    final up = state.value == CarrierState.up;
    if (up) unawaited(_core.linkTell(link, jsonEncode(what)));
    return up;
  }

  // Who is there.

  final Set<String> _watched = {};

  /// Asks to be told when these names come and go ([here]).
  void watch(Iterable<String> ids) {
    final fresh = ids.where(_watched.add).toList();
    if (fresh.isNotEmpty) unawaited(_core.linkWatch(link, fresh));
  }

  /// Whether this install asked to be told when [id] comes and goes: only then does [here] say anything of them.
  bool watching(String id) => _watched.contains(id);

  /// The names, of those asked about, that are connected to the hub now; of those, the ones with the app put away; and the
  /// ones who chose Busy.
  final ValueNotifier<Set<String>> here = ValueNotifier(const {}), away = ValueNotifier(const {}), busy = ValueNotifier(const {});

  /// When each of those asked about was last using the app, where the hub knows.
  final Map<String, DateTime> seen = {};

  /// Goes up whenever [here], [away], [busy] or [seen] changes: the one thing a face's presence listens to.
  final ValueNotifier<int> presence = ValueNotifier(0);

  void _people(List<LinkPerson> all) {
    final nowHere = {...here.value}, nowAway = {...away.value}, nowBusy = {...busy.value};
    var changed = false;
    void has(Set<String> of, String id, bool on) => changed |= on ? of.add(id) : of.remove(id);
    for (final it in all) {
      has(nowHere, it.id, it.here);
      has(nowAway, it.id, it.away);
      has(nowBusy, it.id, it.busy);
      if (it.seen > 0 && seen[it.id]?.millisecondsSinceEpoch != it.seen) {
        seen[it.id] = DateTime.fromMillisecondsSinceEpoch(it.seen);
        changed = true;
      }
      it.crossed ? _crossed.add(it.id) : _crossed.remove(it.id);
      it.waiting ? waitingFor.add(it.id) : waitingFor.remove(it.id);
      if (it.refused case final why?) {
        refusedWhy[it.id] = notSentWords(why);
      } else {
        refusedWhy.remove(it.id);
      }
    }
    if (!changed) return;
    here.value = nowHere;
    away.value = nowAway;
    busy.value = nowBusy;
    presence.value++;
  }

  bool _awayNow = false;

  /// This app put away (true) or in use (false), told to the hub so friends watching see it.
  bool get awayNow => _awayNow;
  set awayNow(bool value) {
    if (value == _awayNow) return;
    unawaited(_core.linkAway(link, _awayNow = value));
  }

  /// How this person chose to be shown: 'online', 'away', 'busy' or 'invisible'.
  String get mode => _mode;
  String _mode = 'online';
  set mode(String value) {
    final mode = LinkMode.values.asNameMap()[value] ?? LinkMode.online;
    if (mode.name == _mode) return;
    _mode = mode.name;
    unawaited(_core.linkMode(link, mode));
  }

  Map<String, Object?>? _push;

  /// How the hub may wake this app when something is held for it and it is closed: an iPhone's Apple push token
  /// (`{'apns': hex, 'sandbox': bool}`; services/relay/lib/pushes.dart). Null tells it to forget.
  Map<String, Object?>? get push => _push;
  set push(Map<String, Object?>? value) {
    if (value == null && _push == null) return;
    _push = value;
    unawaited(_core.linkPush(link, value == null ? null : jsonEncode(value)));
  }

  // Rooms.

  final _rooms = StreamController<RoomEvent>.broadcast();
  final _roomPackets = StreamController<RoomPacket>.broadcast(), _roomReactions = StreamController<RoomPacket>.broadcast();

  /// Who came and went in the rooms this install is in.
  Stream<RoomEvent> get roomEvents => _rooms.stream;

  /// What the others in a room sent to it, and their reactions apart.
  Stream<RoomPacket> get roomPackets => _roomPackets.stream;
  Stream<RoomPacket> get roomReactions => _roomReactions.stream;

  /// The rooms this install is in, with what each was joined with.
  final Map<String, ({String token, Map<String, Object?>? ro, Future<void> Function()? own})> _joins = {};

  /// Joins without an answer yet, and the rooms of which the relay says whether a packet is kept.
  final Map<String, Completer<List<String>>> _joining = {};
  final Set<String> _answering = {};

  /// Where what a room hands over is written down in batches, this waits for it: only then is the room's place kept.
  Future<void> Function(String room)? flushReplay;

  /// The same of one room alone. Where there is one, the room may hand over once more what it lost.
  final localReplay = <String, Future<void> Function()>{};

  /// The circle a room is one of, by a name that says nothing.
  final circleClaims = <String, String>{};

  /// Joins a room, giving who is in it. It is joined again by itself after the route is lost and comes back. Asked before
  /// the relay is connected, it is joined as soon as it is, and this answers then.
  ///
  /// The relay hands over what the room kept since this device last took all of it in. [own]: the room is the account's own,
  /// whose place is this device's alone (lib/net/own_room.dart), and what waits until what came is taken in.
  ///
  /// [ro]: a circle's read-only space's room, bound to its owner's key (lib/circles/welcome.dart).
  Future<List<String>> join(String room, String token, {Map<String, Object?>? ro, Future<void> Function()? own}) {
    _joins[room] = (token: token, ro: ro, own: own);
    final done = _joining[room] ??= Completer<List<String>>();
    _sayJoin(room);
    return done.future;
  }

  void _sayJoin(String room) {
    final it = _joins[room]!, ro = it.ro;
    unawaited(_core.linkJoin(link, (
      room: room,
      token: it.token,
      ro: ro == null ? null : jsonEncode(ro),
      circle: circleClaims[room],
      recover: localReplay.containsKey(room),
      own: it.own != null,
    )));
  }

  /// Whether [room] is one this route is in, or joins as soon as it signs in: not one left, refused or put out of.
  bool joins(String room) => _joins.containsKey(room);

  /// Whether the relay says of a packet for [room] that it is kept ([keepRoom]).
  bool confirmsRoom(String room) => _answering.contains(room);

  /// Leaves [room]; it is not joined again on reconnecting.
  void leave(String room) {
    _joins.remove(room);
    _answering.remove(room);
    circleClaims.remove(room);
    localReplay.remove(room);
    _notJoined(room, 'not in that room');
    unawaited(_core.linkLeave(link, room));
  }

  void _notJoined(String room, String why) => _joining.remove(room)?.completeError(CarrierError(why));

  void _roomGone(String room, {bool replaced = false}) {
    _answering.remove(room);
    _notJoined(room, 'the connection was lost');
    _rooms.add(RoomEvent(room, closed: true, replaced: replaced));
  }

  void _news(String room, RoomNews news) {
    if (!news.stays) _joins.remove(room);
    switch (news.what) {
      case RoomWord.joined:
        news.answers ? _answering.add(room) : _answering.remove(room);
        _joining.remove(room)?.complete(news.who);
        _rooms.add(RoomEvent(room, members: news.who));
      case RoomWord.refused:
        _notJoined(room, switch (news.why) {
          RoomNo.full => 'that room is full',
          RoomNo.adminsOnly => 'only the circle\'s admins can join this call',
          _ => 'the room would not let this app in',
        });
      case RoomWord.unanswered:
        _notJoined(room, 'the relay server did not answer');
      case RoomWord.came:
        _rooms.add(RoomEvent(room, came: news.who.first));
      case RoomWord.went:
        _rooms.add(RoomEvent(room, went: news.who.first));
      case RoomWord.caughtUp:
        unawaited(_caughtUp(room, news.tag));
      case RoomWord.out:
        _rooms.add(RoomEvent(room, putOut: true));
      case RoomWord.gone || RoomWord.replaced:
        _roomGone(room, replaced: news.what == RoomWord.replaced);
    }
  }

  /// All that [room] kept has come. Its place moves on once that is written down; else the next join asks for it again.
  Future<void> _caughtUp(String room, int tag) async {
    // Whoever listens to the room's packets has them first.
    await Future<void>.delayed(Duration.zero);
    try {
      if (_joins[room]?.own case final taken?) {
        await taken();
      } else {
        await localReplay[room]?.call();
        await flushReplay?.call(room);
      }
    } catch (_) {
      return;
    }
    await _core.linkRoomKept(link: link, room: room, tag: tag);
  }

  /// Forgets how far [room] was taken in: its next join is handed all it keeps (a space whose messages this device no longer
  /// holds).
  void forgetJoinedAt(String room) => unawaited(_core.linkRoomAfresh(link, room));

  /// Tells the relay a read-only room's newer admin list ([grants]: `gv`, `g`, `gs`), kept for the next join too.
  void anchorRoom(String room, Map<String, Object?> grants) {
    final it = _joins[room], ro = it?.ro;
    if (it == null || ro == null) return;
    _joins[room] = (token: it.token, ro: {...ro, ...grants}, own: it.own);
    unawaited(_core.linkAnchor(link: link, room: room, grants: jsonEncode(grants)));
  }

  /// Sends a packet to everyone else in a room this install is in. [keep]: the hub keeps it too, sealed as it is, for whoever
  /// joins the room later.
  void sendRoom(String room, Uint8List packet, {bool keep = false}) => _toRoom(room, packet, keep ? RoomHow.kept : RoomHow.now);

  /// Sends a packet to [to] alone of those in a room, handed to them as anything said in the room is.
  void sendRoomTo(String room, String to, Uint8List packet) => _toRoom(room, packet, RoomHow.toOne, to: to);

  /// Sends a reaction to a room, kept for whoever comes later.
  void sendReaction(String room, Uint8List packet) => _toRoom(room, packet, RoomHow.reaction);

  void _toRoom(String room, Uint8List packet, RoomHow how, {String? to}) {
    if (state.value != CarrierState.up || !joins(room)) throw CarrierError('not in that room');
    unawaited(_core.linkRoomSend(link: link, room: room, packet: packet, how: how, to: to));
  }

  /// Sends a packet for a room to keep, and says whether it does, as far as the relay says so [within] that time.
  Future<bool> keepRoom(String room, Uint8List packet, {required Duration within}) =>
      _host._ask(this, (number) => _core.linkRoomKeep(link: link, number: number, room: room, packet: packet, within: within.inMilliseconds));

  final Map<String, String> _looked = {};
  final _looks = StreamController<({String room, List<String> members})>.broadcast();

  /// Who is in each room this install looks at ([look]), as the hub last said.
  final Map<String, List<String>> looking = {};

  /// Who is in a room looked at, each time that changes.
  Stream<({String room, List<String> members})> get looks => _looks.stream;

  /// Asks to be told who is in [room] without joining it: a voice channel's list. Asked again by itself after the route is
  /// lost and comes back. [token] is the room's own: a wrong one is told nothing.
  void look(String room, String token) {
    _looked[room] = token;
    unawaited(_core.linkLook(link: link, room: room, token: token));
  }

  /// Stops being told who is in [room].
  void unlook(String room) {
    looking.remove(room);
    if (_looked.remove(room) != null) unawaited(_core.linkUnlook(link, room));
  }
}

/// A packet in a room, with who sent it.
typedef RoomPacket = ({String room, String from, Uint8List bytes});

/// Why something did not go, in words to show.
String notSentWords(NotSent why) => switch (why) {
  NotSent.noRoute => 'no route reaches them now',
  NotSent.startedOver => 'they started over with new keys',
  NotSent.ownStartedOver => 'this account started over with new keys on another device',
  NotSent.noKey => 'no key is held for them, and it was to be sealed',
  NotSent.notConnected => 'not connected to the relay server',
  NotSent.silent => 'the relay server did not answer',
  NotSent.lost => 'the connection was lost',
  NotSent.full => 'their relay, or yours, is holding too much for them already',
  NotSent.far => 'their relay can\'t be reached from yours',
  NotSent.refused => 'their relay would not take it',
  NotSent.noHome => 'your relay didn\'t know where you live yet; it has been told, and it goes again',
  NotSent.busy => 'you have sent a lot to other relays just now; it goes again in a while',
  NotSent.notTaken || NotSent.failed => 'the relay server would not take it',
  NotSent.notThere => 'not in that room',
  NotSent.noOwnRoom => 'not in the account\'s own room',
  NotSent.notKept => 'the room did not confirm storage',
};

/// A connection to a relay, by its link and the number the core dialled it under.
class _Line {
  _Line(this._host, this._link, this._number, this._ws) {
    _reading = _ws.said.listen(_hears, onDone: _ended, onError: (_) => _ended(), cancelOnError: true);
  }

  final LinkHost _host;
  final int _link, _number;
  HubCarrier? get _hub => _host._carriers[_link];
  final HubLink _ws;
  StreamSubscription<Object>? _reading;

  /// What came while the core was at what came before, and when the last of it did. It is told at once after that.
  List<LinkHeard> _heard = [];
  int _heardAt = 0;
  bool _telling = false, _over = false;

  /// The most that is told in one, so that a turn stays short; and the most that waits before no more is read.
  static const _most = 64, _full = 512;

  void _hears(Object said) {
    if (_over) return;
    _heardAt = (_hub?._now() ?? DateTime.now()).millisecondsSinceEpoch;
    _heard.add(said is String ? (words: true, what: utf8.encode(said)) : (words: false, what: Uint8List.fromList(said as List<int>)));
    if (_heard.length == _full) _reading?.pause();
    if (!_telling) unawaited(_tell());
  }

  Future<void> _tell() async {
    _telling = true;
    try {
      while (_heard.isNotEmpty) {
        final all = _heard.take(_most).toList(), at = _heardAt;
        _heard = _heard.sublist(all.length);
        if (_reading case final it? when it.isPaused) it.resume();
        final last = _heard.isEmpty;
        await _host.running.linkHeard(link: _link, line: _number, all: all);
        if (last) _hub?._heardOn(_number, at);
      }
    } finally {
      _telling = false;
    }
  }

  /// The core has all that came before it hears that the connection is gone.
  void _ended() {
    if (_over) return;
    _over = true;
    _host._lines.remove((_link, _number));
    final rest = _heard, ws = _ws;
    _heard = [];
    if (rest.isNotEmpty) unawaited(_host.running.linkHeard(link: _link, line: _number, all: rest));
    unawaited(_host.running.linkClosed(link: _link, line: _number, code: ws is HubLinkEnd ? (ws as HubLinkEnd).closeCode : null));
  }

  void say(Object what) => _ws.say(what);

  /// Lets it go. What still comes on it is taken until it ends.
  void close() => unawaited(_ws.close().catchError((_) {}));

  void forget() {
    _over = true;
    _heard = [];
    if (_reading case final it? when it.isPaused) it.resume();
    close();
  }
}

/// What the app's core asks and says of its links to relays (native/core/src/net/links.rs), for the carrier of each; and the
/// connections of those that it makes by itself: to a relay the account moves to, or that is only asked something.
mixin LinkHost implements Host {
  Core get running;

  final _carriers = <int, HubCarrier>{};
  int _made = 0;

  int get _next {
    if (_made == 0) {
      // Those of the core that was before this one end here.
      running.add(CorePart(begin: (_) {
        _forget((link) => !_carriers.containsKey(link));
        _visits.keys.toList().forEach((link) => relayMet(link, _unmet));
      }));
      // Who is there comes first: whoever hears that a route is down finds nobody there.
      running.linkPeople().listen((all) {
        final by = <int, List<LinkPerson>>{};
        for (final one in all) {
          (by[one.link] ??= []).add(one);
        }
        by.forEach((link, all) => _carriers[link]?._people(all));
      });
      running.links().listen((all) {
        for (final it in all) {
          _carriers[it.link]?._is(it);
        }
      });
    }
    return ++_made;
  }

  int _add(HubCarrier it) {
    final link = _next;
    _carriers[link] = it;
    return link;
  }

  /// The connections there are, and those that are being made, by their link and the number they were dialled under.
  final _lines = <(int, int), _Line>{};
  final _dialling = <(int, int)>{};

  /// How a relay is reached that no carrier is of, and who signs in at the one the account moves to.
  HubDial dialElsewhere = dialHub;
  NetSigner? signer;

  /// Why something could not be signed, the last time it couldn't.
  String? unsigned;

  void _forget(bool Function(int link) which) {
    _dialling.removeWhere((at) => which(at.$1));
    for (final at in _lines.keys.where((at) => which(at.$1)).toList()) {
      _lines.remove(at)!.forget();
    }
  }

  // Relays that are asked what they are.

  final _visits = <int, ({HubDial? dial, Completer<RelayMet> met})>{};
  static const RelayMet _unmet = (took: 0, why: RelayWhy.closed, said: null, relay: null, place: null, hosted: false, asksPass: false);

  /// Asks the relay at [url] what it is, with that long to be reached and then to answer. [dial]: another way there.
  Future<RelayMet> visit(String url, Duration within, {HubDial? dial}) {
    final link = _next, it = _visits[link] = (dial: dial, met: Completer<RelayMet>());
    unawaited(running.relayVisit(link: link, address: url, within: within.inMilliseconds));
    return it.met.future;
  }

  @override
  void relayMet(int link, RelayMet how) => _visits.remove(link)?.met.complete(how);
  @override
  Future<int> linkGiven(String url, int within) async => dialGiven(url, Duration(milliseconds: within)).inMilliseconds;

  // What is asked over them.

  /// What was asked under a number, by which carrier.
  final _sent = <int, (HubCarrier, Completer<Handed>)>{}, _asked = <int, (HubCarrier, Completer<bool>)>{};
  int _number = 0;

  Future<Handed> _send(HubCarrier by, Future<void> Function(int number) ask) => _wait(_sent, by, ask);
  Future<bool> _ask(HubCarrier by, Future<void> Function(int number) ask) => _wait(_asked, by, ask);

  Future<T> _wait<T>(Map<int, (HubCarrier, Completer<T>)> all, HubCarrier by, Future<void> Function(int number) ask) {
    final number = _number = (_number + 1) & 0xffffffff, done = Completer<T>();
    all[number] = (by, done);
    unawaited(ask(number));
    return done.future;
  }

  /// Nothing comes any more of what this carrier waits for, nor on its connections.
  void _letGo(HubCarrier it) {
    _forget((link) => link == it.link);
    _sent.removeWhere((_, asked) {
      if (asked.$1 == it) asked.$2.completeError(CarrierError(notSentWords(NotSent.lost)));
      return asked.$1 == it;
    });
    _asked.removeWhere((_, asked) {
      if (asked.$1 == it) asked.$2.complete(false);
      return asked.$1 == it;
    });
  }

  @override
  void linkDial({required int link, required int line, required String url}) => unawaited(_dial(link, line, url));

  Future<void> _dial(int link, int line, String url) async {
    final at = (link, line);
    _dialling.add(at);
    final HubLink ws;
    try {
      ws = await (_carriers[link]?._dialled(line) ?? (_visits[link]?.dial ?? dialElsewhere)(url));
    } catch (why) {
      if (_dialling.remove(at)) unawaited(running.linkFailed(link: link, line: line, why: why is TimeoutException ? '' : dialProblem(why)));
      return;
    }
    if (!_dialling.remove(at)) return unawaited(ws.close().catchError((_) {}));
    _lines[at] = _Line(this, link, line, ws);
    unawaited(running.linkOpened(link: link, line: line, node: ws is HoppedHubLink ? ws.targetNode : null));
  }

  @override
  void linkSay({required int link, required int line, required String words}) => _lines[(link, line)]?.say(words);
  @override
  void linkSayBytes({required int link, required int line, required Uint8List bytes}) => _lines[(link, line)]?.say(bytes);
  @override
  void linkClose(int link, int line) {
    if (!_dialling.remove((link, line))) _lines[(link, line)]?.close();
  }

  @override
  Future<Uint8List> linkSign(int link, Uint8List message) async {
    try {
      return await (_carriers[link]?.signer ?? signer!).sign(message);
    } catch (why) {
      throw CarrierError(unsigned = '$why');
    }
  }

  @override
  void linkPacket({required int link, required String from, String? device, required Uint8List packet}) => _carriers[link]?.adopt(from, packet, device: device);
  @override
  void linkSent(int number, LinkSent how) {
    final done = _sent.remove(number)?.$2;
    if (how.why case final why?) {
      done?.completeError(CarrierError(notSentWords(why)));
    } else {
      done?.complete(how.here ? Handed.passed : Handed.held);
    }
  }

  @override
  void linkYes(int number, bool yes) => _asked.remove(number)?.$2.complete(yes);
  @override
  void linkNames(int link, String said) => _carriers[link]?._handles.add(jsonDecode(said) as Map<String, dynamic>);
  @override
  void linkRoomNews({required int link, required String room, required RoomNews news}) => _carriers[link]?._news(room, news);
  @override
  void linkRoomPacket({required int link, required String room, required String from, required bool reaction, required Uint8List packet}) {
    final it = _carriers[link];
    (reaction ? it?._roomReactions : it?._roomPackets)?.add((room: room, from: from, bytes: packet));
  }

  @override
  void linkLooked({required int link, required String room, required List<String> members}) {
    final it = _carriers[link];
    if (it == null || !it._looked.containsKey(room)) return;
    it.looking[room] = members;
    it._looks.add((room: room, members: members));
  }
}
