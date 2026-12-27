import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:ghost_relay/automod/automod.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

import '../agents/agents.dart' show AgentAttribution, AgentRevocation, AgentsManager;
import '../analytics/analytics.dart';
import '../app_core.dart';
import '../chat/mentions.dart';
import '../chat/typing.dart';
import '../circles/blend.dart' show BlendKeys, BlendTag;
import '../circles/circle_keys.dart';
import '../circles/welcome.dart' show ReadOnlyRoom;
import '../files/chat_uploads.dart';
import '../files/file_kinds.dart';
import '../files/files_model.dart';
import '../games/game_activity.dart';
import '../me/cosmetics.dart';
import '../me/me.dart' show Me;
import '../me/pictures.dart';
import '../net/hub_carrier.dart';
import '../platform_info.dart';
import '../stardust/tips.dart';
import 'hangout_message.dart';
import 'hangout_store.dart';
import 'roles.dart';
import 'space_keys.dart';
import 'voice.dart';
import 'voice_shape.dart';

export 'hangout_message.dart';
export 'hangout_store.dart';

/// A space's chat on this device, with its roles and who is there: what the core keeps and decides of it
/// (native/core/src/spaces/room), as screens read it.
///
/// Beside the call's room each space has a chat room on the relay ([VoiceChannel.chatRoom]), which anyone who looks at the
/// space is in, in the call or not. The core says what is said there and makes something of what is heard. This has the
/// way to the relay, the keys and the person's signature, and asks the rest of the app.
class HangoutRoom extends ChangeNotifier {
  HangoutRoom({required VoiceChannel channel, required VoiceRoute route, required this.name, this.username, this.signer, HangoutStore? store, this.bare = false})
    : _route = route,
      _keys = SpaceKeys(channel),
      store = store ?? HangoutStore(),
      roster = Roster.first(channel.owner, kind: channel.kind) {
    _number = _seat.takeRoom(this);
    _begun = Future.microtask(_begin);
  }

  final HangoutStore store;

  /// What this install signs with; null where it can't, and changes nothing of the space's.
  final NetSigner? signer;

  /// Speaks for nobody's profile: its greeting says no more than [name], and it hands out no picture (an agent's room, never
  /// the device's owner's).
  final bool bare;
  String name;
  String? username;

  AppCore get _seat => store.seat;
  core.Core get _core => _seat.spaces;
  late final int _number;

  /// Is done once the core has told what is kept of the space, and null from then on.
  Future<void>? _begun;
  bool _isBegun = false, _isOver = false;
  StreamSubscription<core.RoomShows>? _watch;

  Future<void> _begin() async {
    if (_isOver) return;
    await store.takeOld(channel.chatRoom).catchError((_) {});
    if (_isOver) return;
    // Every room that has begun is begun with where the spaces are only opened by this.
    final core = _core;
    _isBegun = true;
    begin(core);
    _watch = core.room(_number).listen(_show, onError: (_) {});
    await core.settled;
    _begun = null;
  }

  /// Begins it in the core: again each time that is opened anew, and with all it was told.
  void begin(core.Core core) {
    if (!_isBegun) return;
    // What was asked of the core as it was before won't be answered.
    _isAway();
    _giveUp();
    core.roomBegin(room: _number, seat: (me: me, key: signer?.publicKey ?? Uint8List(0), keeps: store.keeps), space: _space, facts: _facts = facts(), who: _who).ignore();
    if (_keys.isMissing) core.roomLocked(_number, true).ignore();
    if (opened) core.roomOpen(_number).ignore();
  }

  /// Keeps the space as an earlier version of the app does, where that was not done for a while ([after]) or something is
  /// gone since.
  Future<void> keepOld(Duration after) async {
    final now = DateTime.now();
    if (!_isBegun || !store.keeps || !_isGone && now.difference(_keptOld) < after) return;
    _isGone = false;
    _keptOld = now;
    await store.giveOld(channel.chatRoom).catchError((_) => _isGone = true);
  }

  DateTime _keptOld = DateTime.utc(0);
  bool _isGone = false;

  // --- the space ------------------------------------------------------------------------------------------------------

  VoiceChannel get channel => _keys.space;

  /// Tells it that the space is of another kind now, or open to websites, or no longer.
  void updateChannel(VoiceChannel space) {
    if (space.seed != channel.seed) return;
    _keys.space = space;
    if (_isBegun) _core.roomSpace(_number, _space).ignore();
    tellFacts();
    notifyListeners();
  }

  core.RoomSpace get _space => (
    room: channel.chatRoom,
    owner: channel.owner,
    files: channel.kind == SpaceKind.files,
    blend: channel.blend,
    web: channel.web == null
        ? core.RoomWeb.never
        : channel.webOpen
        ? core.RoomWeb.open
        : core.RoomWeb.shut,
  );

  /// What the circles know of the space (space_facts.dart), asked for each time it may have changed ([tellFacts]).
  core.RoomFacts Function() facts = () => openToAll;
  core.RoomFacts _facts = openToAll;

  /// A space of no circle: whoever is in it may write.
  static const core.RoomFacts openToAll = (
    open: true,
    but: [],
    removed: [],
    admins: [],
    moderators: [],
    changedBy: '',
    automod: null,
    paid: false,
    canPay: false,
    circles: [],
    host: '',
    tag: null,
    outOfBlend: false,
  );

  void tellFacts() {
    final now = facts();
    _seat.tellNames(moved());
    if (now == _facts) return;
    _facts = now;
    if (_isBegun) _core.roomFacts(_number, now).ignore();
  }

  /// The ids people had before, each with the one they go by now, as the circles know them.
  static Map<String, String> Function() moved = () => const {};
  static String sameAs(String id) => moved()[id] ?? id;

  /// Whether [a] and [b] are one person's: the same id, or ids carried over to the same identity.
  static bool samePerson(String a, String b) => a == b || sameAs(a) == sameAs(b);

  /// Whether this is a blend this device's circle is no longer in: what it said would reach nobody.
  bool get outOfBlend => _facts.outOfBlend;

  /// The circle this device speaks from in a blend.
  BlendTag? get tag => tagOf(_facts.tag);

  // --- the way to the relay -------------------------------------------------------------------------------------------

  VoiceRoute get route => _route;
  VoiceRoute _route;
  String get me => route.me;

  /// A read-only space's room on the relay, bound to its circle owner's key, where the hub itself refuses anyone but the
  /// owner and admins; null for the space's ordinary room.
  ReadOnlyRoom? get readOnly => _readOnly;
  ReadOnlyRoom? _readOnly;

  /// The room on the relay this chat is in. What is said in it is kept under the space's own either way.
  String get hubRoom => _readOnly?.room ?? channel.chatRoom;

  /// The one it went into and by which way, until it left it.
  ({String room, VoiceRoute by})? _in;

  /// Makes this a read-only space's chat, or an ordinary one again: into the other room where it is open; the relay told of
  /// a new admin list where only that changed.
  Future<void> setReadOnly(ReadOnlyRoom? to) async {
    if (to == _readOnly) return;
    final moves = (to?.room ?? channel.chatRoom) != hubRoom;
    _readOnly = to;
    if (!opened) return;
    if (moves) {
      await close();
      await open();
    } else if (to != null && route is ReadOnlyRoute) {
      (route as ReadOnlyRoute).anchor(to.room, to.grantsJson);
    }
    notifyListeners();
  }

  /// The app moved to another relay: this chat on the new one, in its room there where it was open.
  Future<void> useRoute(VoiceRoute to) async {
    if (identical(to, _route)) return;
    final was = opened;
    if (was) await close();
    _route = to;
    if (was) await open();
  }

  bool opened = false;
  final _subs = <StreamSubscription<Object?>>[];

  /// Until this device is in the room, or it is known that it can't be now.
  Completer<void>? _opening;

  /// Goes into the chat room on the relay, says who this is, and asks for what was missed.
  Future<void> open() async {
    if (opened) return;
    opened = true;
    final at = hubRoom, opening = _opening = Completer<void>(), before = _in;
    _in = (room: at, by: route);
    // The core does not have it leave a room for one it is in again by then.
    if (before != null && before != _in) before.by.leave(before.room);
    final circle = channel.circle;
    _subs.addAll([
      if (circle != null && circleKeys != null) circleKeys!.taken.where((it) => it == circle).listen((_) => _keyCame()),
      blendKeys.taken.where((it) => it == channel.seed).listen((_) => _keyCame()),
      if (channel.blend) blendKeys.replaced.where((it) => it == channel.seed).listen((_) => _keySettled()),
      route.packets.where((it) => it.room == at).listen((it) => _came(it.from, it.bytes)),
      route.events.where((it) => it.room == at).listen(_event),
      if (route case final ReactionRoute it) it.reactionPackets.where((it) => it.room == at).listen((it) => _came(it.from, it.bytes, reaction: true)),
    ]);
    await _begun;
    if (!opened || _opening != opening) return;
    sayMe();
    tellFacts();
    _tellLocked();
    unawaited(_core.roomOpen(_number).catchError((_) => _isIn()));
    await opening.future;
  }

  void _isIn() {
    if (_opening case final opening? when !opening.isCompleted) opening.complete();
  }

  /// Leaves the chat room. What is held stays, for the list and the next [open].
  Future<void> close() async {
    if (!opened) return;
    opened = false;
    _isIn();
    final subs = [..._subs];
    _subs.clear();
    for (final it in subs) {
      unawaited(it.cancel());
    }
    _hearAll();
    _isAway();
    if (_isBegun) await _core.roomClose(_number).catchError((_) => leave());
  }

  @override
  void dispose() {
    _isOver = true;
    unawaited(_watch?.cancel());
    _giveUp();
    unawaited(_end());
    super.dispose();
  }

  /// The core has it leave the room on the relay first, and may have something to say there still.
  Future<void> _end() async {
    await close();
    if (_isBegun) await _core.roomEnd(_number).catchError((_) {});
    _seat.letRoomGo(_number);
  }

  // Of what the core asks (RoomsHost), all that goes by the relay.

  ({String room, VoiceRoute by}) get _entered => _in ?? (throw const core.CoreRefusal('The space is left'));

  Future<List<String>> join({required bool all}) {
    final (room: at, by: to) = _entered;
    if (to is HubVoiceRoute) {
      if (all) to.askAllKept(at);
      to.hub.localReplay[at] = _isAllKept;
      final circle = channel.circle;
      if (circle != null && !channel.blend && RegExp(r'^[0-9a-f]{64}$').hasMatch(circle)) {
        final parent = NetCrypto.hex(NetCrypto.derive(NetCrypto.unhex(circle), 'circle room').sublist(0, 16));
        to.hub.circleClaims[at] = NetCrypto.hex(NetCrypto.sha256(utf8.encode(parent)));
      }
    }
    return switch ((_readOnly, to)) {
      (final ro?, final ReadOnlyRoute to) => to.joinReadOnly(at, channel.chatToken, ro.join),
      _ => to.join(at, channel.chatToken),
    };
  }

  void leave() {
    if (_in case (:final room, :final by) when !opened) {
      _in = null;
      by.leave(room);
    }
  }

  Future<core.RoomSent> sendPacket(String packet, core.RoomKey key, {String? to, required core.RoomWay way}) async {
    final (room: at, :by) = _entered;
    final sealed = _keys.seal(key, utf8.encode(packet));
    if (sealed == null) {
      _askForKey();
      return core.RoomSent.locked;
    }
    if (to != null && by is OneRoute && (by as OneRoute).takesOne) {
      (by as OneRoute).sendTo(at, to, sealed);
    } else if (way == core.RoomWay.reaction && by is ReactionRoute && (by as ReactionRoute).takesReactions) {
      (by as ReactionRoute).sendReaction(at, sealed);
    } else if (way == core.RoomWay.passing || by is! HubVoiceRoute) {
      by.send(at, sealed);
    } else if (!by.hub.confirmsRoom(at)) {
      by.sendKept(at, sealed);
    } else if (!await by.hub.keepRoom(at, sealed, within: const Duration(seconds: 10))) {
      return core.RoomSent.away;
    }
    return core.RoomSent.gone;
  }

  Future<Uint8List> sign(String by, Uint8List words) {
    final who = [signer, _former].nonNulls.firstWhere((it) => it.id == by, orElse: () => throw const core.CoreRefusal('Nobody here signs with that key'));
    return who.sign(words).timeout(const Duration(seconds: 10));
  }

  /// What came and the core was not told of yet, in lots of a few hundred at the most.
  final _heard = <core.RoomPacket>[];
  static const _lot = 300;
  bool _isHearing = false;

  void _came(String from, Uint8List bytes, {bool reaction = false}) {
    final it = _keys.open(bytes);
    if (it.isMissing) return _keepLocked(from, bytes, reaction);
    if (it.words == null) return;
    final String said;
    var member = false;
    try {
      said = utf8.decode(it.words!);
      if (it.key == core.RoomKey.page && said.contains('"im"')) {
        final Map<String, dynamic> message = jsonDecode(said);
        switch (message['im'] == null ? false : _keys.proves(message['im'], '${message['id']}', from)) {
          case final shown?:
            member = shown;
          case null:
            return _keepLocked(from, bytes, reaction);
        }
      }
    } catch (_) {
      return;
    }
    _heard.add((from: from, said: said, key: it.key, reaction: reaction, member: member));
    unawaited(_hear());
  }

  /// Hears [packets] of others as it would from the relay.
  @visibleForTesting
  Future<void> debugHear(List<(String from, Map<String, Object?> packet)> packets) async {
    await _begun;
    _heard.addAll([for (final (from, it) in packets) (from: from, said: jsonEncode(it), key: core.RoomKey.space, reaction: false, member: false)]);
    while (_heard.isNotEmpty) {
      await _hearLot();
    }
  }

  /// Tells the core what came, and meanwhile more gathers.
  Future<void> _hear() async {
    if (_isHearing) return;
    _isHearing = true;
    try {
      await null;
      while (_heard.isNotEmpty) {
        await _hearLot();
      }
    } finally {
      _isHearing = false;
    }
  }

  Future<void> _hearLot() {
    tellFacts();
    final lot = _heard.sublist(0, math.min(_lot, _heard.length));
    _heard.removeRange(0, lot.length);
    return _core.roomHeard(_number, lot).catchError((_) {});
  }

  /// Tells it all that came, before something else is.
  void _hearAll() {
    while (_heard.isNotEmpty) {
      unawaited(_hearLot());
    }
  }

  void _event(RoomEvent it) {
    _hearAll();
    if (it.closed) {
      _isAway();
      _core.roomDropped(_number).ignore();
    } else if (it.members case final there?) {
      _core.roomJoined(_number, there).ignore();
    } else if (it.came case final id?) {
      _core.roomCame(_number, id).ignore();
    } else if (it.went case final id?) {
      _core.roomWent(_number, id).ignore();
    }
  }

  /// The marks the relay may go on from once all it handed over before is kept, and what waits for that.
  final _marks = <int, Completer<void>>{};
  int _mark = 0;

  /// Is done once all the relay handed over is kept, and fails where that can't be told: it is asked for again then.
  Future<void> _isAllKept() {
    _hearAll();
    final mark = ++_mark, kept = _marks[mark] = Completer<void>();
    _core.roomCaughtUp(_number, mark).ignore();
    return kept.future..ignore();
  }

  void isKept(int mark, {required bool all}) {
    final kept = _marks.remove(mark);
    all ? kept?.complete() : kept?.completeError(StateError('Not all of it is kept'));
  }

  /// This device is out of the room: the marks still waited for will not come.
  void _isAway() {
    for (final mark in [..._marks.keys]) {
      isKept(mark, all: false);
    }
  }

  // --- the keys -------------------------------------------------------------------------------------------------------

  final SpaceKeys _keys;
  CircleKeys? get circleKeys => _keys.circles;
  set circleKeys(CircleKeys? keys) => _keys.circles = keys;
  BlendKeys get blendKeys => _keys.blends;
  set blendKeys(BlendKeys keys) => _keys.blends = keys;

  /// Told when something here waits for the blend's key, or came under one this device lacks: the list is asked for.
  void Function()? onBlendKeyMissing;

  void _askForKey() => channel.blend ? onBlendKeyMissing?.call() : _keys.ask();

  /// What came under a key that is not here yet.
  final _locked = <({String from, Uint8List bytes, bool reaction})>[];
  static const _lockedMost = 200;

  void _keepLocked(String from, Uint8List bytes, bool reaction) {
    _locked.add((from: from, bytes: bytes, reaction: reaction));
    if (_locked.length > _lockedMost) _locked.removeAt(0);
    _askForKey();
    // The screen says that it waits.
    if (_locked.length == 1) notifyListeners();
  }

  void _tellLocked() {
    if (_isBegun) _core.roomLocked(_number, _keys.isMissing).ignore();
  }

  void _keyCame() {
    if (_keys.isMissing) return;
    _tellLocked();
    final waited = [..._locked];
    _locked.clear();
    for (final it in waited) {
      _came(it.from, it.bytes, reaction: it.reaction);
    }
    notifyListeners();
  }

  /// A blend's key was replaced by the one the host's record names: what this device said under the other reached nobody.
  Future<void> _keySettled() async {
    if (reached && blendKeys.settled(channel.seed)) await _core.roomSayAgain(_number);
  }

  /// Whether what is said here waits for a new key: the screen says so.
  bool get waitingForKey => !outOfBlend && (_state.waiting || _keys.isMissing);

  // --- what the core shows --------------------------------------------------------------------------------------------

  /// Until the core has told what is kept, this person is taken to be one who may write.
  core.RoomState _state = const (
    opened: false,
    reached: false,
    dropped: false,
    receiving: true,
    waiting: false,
    out: null,
    person: '',
    writes: true,
    comments: true,
    reacts: true,
    moderates: false,
    reviews: false,
    manages: false,
    stage: false,
    about: null,
    pinned: null,
  );
  final _people = <String, core.RoomPerson>{};
  core.RoomPerson? _stranger;
  final _said = <String, core.RoomSaid>{};

  core.RoomPerson? _person(String id) => _people[id] ?? _stranger;

  Roster roster;

  /// The rules in force: the circle's, else the space's own, else the default's.
  AutomodRules automod = AutomodRules.defaults;
  String _rules = '{}';

  /// The chat with its threads, oldest first. Another list each time any of it changes.
  List<HangoutMessage> get messages => _messages;
  List<HangoutMessage> _messages = const [];
  final _here = <String>{};

  /// Whether the core has told what is kept of the space.
  bool get isRead => _stranger != null;

  /// How many each person here wrote of them.
  final _written = <String, int>{};

  /// Who is in the chat room now, with what they said of themselves.
  final present = <String, HangoutPerson>{};

  /// The username each install here said it goes by, what its profile wears and, in a blend, the circle it speaks from:
  /// known after it left too.
  final usernames = <String, String>{};
  final worn = <String, Cosmetics>{};
  final blendTags = <String, BlendTag>{};
  Cosmetics wornBy(String id) => worn[id] ?? Cosmetics.none;

  /// What the messages were last drawn with of each person.
  final _drawn = <String, (String, String, String?, String?, core.RoomTag?)>{};

  void _show(core.RoomShows news) {
    final isFirst = !isRead, had = _state;
    final people = _takePeople(news);
    if (news.state case final now?) _state = now;
    if (news.roles case final now?) {
      roster = Roster.fromJson(jsonDecode(now.roster)) ?? roster;
      if (_rules != now.automod) automod = AutomodRules.fromJson(jsonDecode(_rules = now.automod));
    }
    final messages = _takeMessages(news);
    if (news.whole) _said.clear();
    for (final it in news.said) {
      _said[it.message] = it;
    }

    if (news.state != null || news.roles != null || people.drawn || messages.all) {
      notifyListeners();
    } else if (people.any) {
      _tell(shape: true);
    } else if (messages.any || news.said.isNotEmpty) {
      _tellOf([for (final it in news.said) it.message], gone: messages.gone);
    }
    if (messages.own) _ownSaid.say();
    if (!isFirst && messages.fresh.isNotEmpty) {
      final circle = channel.circle, now = DateTime.now().millisecondsSinceEpoch;
      if (circle != null && !channel.blend && !channel.webOpen && messages.fresh.any((it) => now - it.at < _justNow)) circleKeys?.noteSaid(circle);
      onFresh?.call(messages.fresh);
    }
    if (news.roles != null || people.heard || had.out != _state.out) onRoster?.call(roster);
    if (_state.opened && (_state.reached || _state.dropped)) _isIn();
    if (_state.reached && !had.reached) onOpened?.call();
  }

  static const _justNow = 60 * 60 * 1000;

  /// Whether anything of somebody is another thing now, whether messages are drawn with it, and whether it is who may be
  /// heard in the call.
  ({bool any, bool drawn, bool heard}) _takePeople(core.RoomShows news) {
    var any = false, drawn = false, heard = false;
    if (news.roles case final now?) {
      _stranger = now.stranger;
      final gone = _people.keys.toSet().difference({for (final it in news.people) it.id});
      for (final all in [_people, present, usernames, worn, blendTags, _drawn]) {
        gone.forEach(all.remove);
      }
    }
    for (final it in news.people) {
      final id = it.id, had = _people[id];
      if (had == it) continue;
      any = true;
      final before = had ?? _stranger;
      heard = heard || before?.speaks != it.speaks || before?.muted != it.muted;
      _people[id] = it;
      it.here ? present[id] = HangoutPerson.of(it) : present.remove(id);
      _set(usernames, id, it.username);
      _set(worn, id, it.worn == null ? null : HangoutPerson.wornIn(it.worn));
      _set(blendTags, id, tagOf(it.circle));
      final now = (it.name, it.picture, it.username, it.worn, it.circle);
      if (it.heard && _drawn[id] != now) {
        _drawn[id] = now;
        drawn = true;
      }
    }
    return (any: any, drawn: drawn, heard: heard);
  }

  static void _set<T>(Map<String, T> all, String id, T? now) => now == null ? all.remove(id) : all[id] = now;

  /// Whether any changed; whether that is more than words, for it changes who wrote here or what waits for a moderator;
  /// whether some are gone, or some are this person's; and those that were not here before.
  ({bool any, bool all, bool gone, bool own, List<HangoutMessage> fresh}) _takeMessages(core.RoomShows news) {
    if (!news.whole && news.messages.isEmpty && news.gone.isEmpty) return (any: false, all: false, gone: false, own: false, fresh: const []);
    final had = _held.length, changed = <String, HangoutMessage>{};
    if (news.whole) _held.clear();
    var waits = false;
    for (final it in news.messages) {
      final message = HangoutMessage.of(it);
      if (it.held) {
        _held[it.id] = HeldMessage(message, _rules, reviewable: it.reviewable);
        waits = true;
      } else {
        waits = _held.remove(it.id) != null || waits;
        changed[it.id] = message;
      }
      waits = (it.heldElsewhere ? heldOwn.add(it.id) : heldOwn.remove(it.id)) || waits;
    }
    for (final id in news.gone) {
      _held.remove(id);
      heldOwn.remove(id);
    }
    final gone = {
      ..._held.keys,
      if (!news.whole) ...news.gone else
        for (final it in _messages)
          if (!changed.containsKey(it.id)) it.id,
    };
    // The rest is as it was once all that are here of these are found.
    var left = gone.followedBy(changed.keys).where(_here.contains).length;
    final next = <HangoutMessage>[], went = <HangoutMessage>[];
    for (final (i, it) in _messages.indexed) {
      if (left == 0) {
        next.addAll(_messages.getRange(i, _messages.length));
        break;
      }
      final goes = gone.contains(it.id), now = goes ? null : changed.remove(it.id);
      if (goes || now != null) left--;
      goes ? went.add(it) : next.add(now ?? it);
    }
    final fresh = [...changed.values];
    for (final HangoutMessage(:id) in went) {
      _here.remove(id);
      _said.remove(id);
      _changesOf.remove(id);
    }
    _here.addAll(changed.keys);
    final isInOrder = next.isEmpty || fresh.isEmpty || _order(next.last, fresh.first) < 0;
    next.addAll(fresh);
    if (!isInOrder) next.sort(_order);
    _messages = next;
    _timeline = null;
    _gatherings = null;
    _threads = null;
    var authors = false;
    for (final it in fresh) {
      authors = _written.update(it.from, (n) => n + 1, ifAbsent: () => 1) == 1 || authors;
    }
    for (final it in went) {
      if (_written.update(it.from, (n) => n - 1) > 0) continue;
      _written.remove(it.from);
      authors = true;
    }
    _isGone = _isGone || went.isNotEmpty;
    return (
      any: true,
      all: news.whole || authors || waits || had != _held.length,
      gone: went.isNotEmpty,
      own: fresh.followedBy(went).any((it) => it.from == me),
      fresh: fresh,
    );
  }

  static int _order(HangoutMessage a, HangoutMessage b) => a.at != b.at ? a.at.compareTo(b.at) : a.id.compareTo(b.id);

  // --- who is told of what -------------------------------------------------------------------------------------------

  /// Everything the room says but its words: who is here and what they say of themselves, the roles, the description,
  /// the pin, what the automod holds, the keys. Not a message, a reaction or a file on its way, of which a busy space has
  /// several a second; but told too where a message changes who is known to write here. Whatever draws the words listens to
  /// the room itself, which tells both.
  Listenable get shape => _shape;
  final _shape = _Told();

  /// Told where a message of this person's own came or went: slow mode's wait goes by the newest of them.
  Listenable get ownSaid => _ownSaid;
  final _ownSaid = _Told();

  /// How many times the room has told what any message in it may be drawn with (the roles, the rules, what someone goes by
  /// or wears): what is the same for a chat's rows while this is, but for the messages that are new or other than they
  /// were, and those [changesOf] counts.
  int get changes => _changes;
  int _changes = 0;

  /// What a reaction to the message [id], a vote in it or a tip on it moves on: every other row is the same for that.
  int changesOf(String id) => _changesOf[id] ?? 0;
  final _changesOf = <String, int>{};
  int _touched = 0;

  @override
  void notifyListeners() {
    _changes++;
    _tell(shape: true);
  }

  void _tell({bool shape = false}) {
    super.notifyListeners();
    if (shape) _shape.say();
  }

  /// Words changed, or something was said [on] these messages, and nothing else.
  void _tellOf(List<String> on, {bool gone = false}) {
    if (gone) _changes++;
    for (final id in on) {
      _changesOf[id] = ++_touched;
    }
    _tell();
  }

  /// Told each time this device is in the room: opened, or back after the relay dropped.
  void Function()? onOpened;

  /// Told when the roster changes, or who may be heard, to do in the call what it says.
  void Function(Roster roster)? onRoster;

  /// Told of the messages the chat takes in that it did not have, sent here or heard.
  void Function(List<HangoutMessage> fresh)? onFresh;

  /// Told of the words between an SMS space's texting phone and its members' phones (lib/circles/sms_space.dart).
  void Function(String from, Map<String, dynamic> said)? onSignal;

  /// Told of a blend's own words heard here ([blendWords]), with who said them.
  void Function(String from, Map<String, dynamic> said)? onBlend;

  // --- how it is ------------------------------------------------------------------------------------------------------

  /// Whether this device is in the room on the relay now. Until it is, a chat with nothing in it is not known to be empty.
  bool get reached => opened && _state.reached;

  /// Whether its messages are still coming in, with none shown yet.
  bool get receivingHistory => opened && putOut == null && !outOfBlend && _state.receiving;
  bool get loadingHistory => receivingHistory || (opened && !_state.dropped && putOut == null && messages.isEmpty && waitingForKey);
  bool get historyUnavailable => opened && _state.dropped && messages.isEmpty;

  /// Why someone with the right to put this device out of the space, where they did.
  String? get putOut => switch (_state.out) {
    core.RoomOut.banned => 'You were banned from this space.',
    core.RoomOut.removed => 'You were removed from this space.',
    null => null,
  };

  bool can(Perm perm) => roster.can(me, perm);

  /// Whether this device may write here at all, and whether it may comment: write in a thread, under a post, as a feed's
  /// members do where only its leaders post. Files and stickers are part of writing.
  bool get mayWrite => _state.writes && putOut == null && !outOfBlend;
  bool get mayComment => _state.comments && putOut == null && !outOfBlend;

  /// Whether this device may write in [thread], or in the chat itself where it is null.
  bool mayWriteIn(String? thread) => thread == null ? mayWrite : mayComment;
  bool get mayReact => _state.reacts;

  String? get about => _state.about;

  /// The most characters a description may have.
  static const aboutMost = 300;

  /// The id of the message on top.
  String? get pinned => _state.pinned;

  /// Whether the space is a stage: whoever comes in listens, and speaks only once someone who manages it lets them.
  bool get stage => _state.stage;
  bool get canManage => _state.manages;

  bool canMuteForAll(String id) => _person(id)?.mutable ?? false;

  /// Whether [id] may be heard; whether they are muted for everyone, apart from muting themselves; and whether they listen
  /// on this stage rather than speak.
  bool heard(String id) => _person(id)?.speaks ?? true;
  bool mutedForAll(String id) => _person(id)?.muted ?? false;
  bool listens(String id) => _person(id)?.listens ?? false;

  /// Why this device may not unmute, for its mute button to say; null where it may.
  String? get micLockedWhy {
    if (heard(me)) return null;
    if (mutedForAll(me)) return 'A moderator muted you for everyone. Only a moderator can unmute you.';
    if (listens(me)) return 'You\'re listening. Raise your hand to ask to speak.';
    return 'Your role can\'t speak in this space.';
  }

  /// The song someone in the call plays to it, as they last said; null for none.
  String? get musicInCall => present.values.where((it) => it.inVoice && it.music.isNotEmpty).firstOrNull?.music;

  // --- the chat -------------------------------------------------------------------------------------------------------

  /// The chat itself: every message but those in a thread.
  List<HangoutMessage> get timeline => _timeline ??= List.unmodifiable(messages.where((it) => it.thread == null));
  List<HangoutMessage>? _timeline;

  /// The messages in [root]'s thread, oldest first.
  List<HangoutMessage> threadOf(String root) => [for (final it in messages) if (it.thread == root) it];

  /// How many are in each thread, by the message it hangs from, and the newest of each: for the line under it.
  Map<String, ({int count, HangoutMessage last})> get threads {
    if (_threads case final known?) return known;
    final all = <String, ({int count, HangoutMessage last})>{};
    for (final it in messages) {
      if (it.thread case final root?) all[root] = (count: (all[root]?.count ?? 0) + 1, last: it);
    }
    return _threads = Map.unmodifiable(all);
  }

  Map<String, ({int count, HangoutMessage last})>? _threads;

  /// The polls that may still call people together, the newest first.
  List<HangoutMessage> gatheringPolls(int now) => _gatherings ??= [
    for (final it in messages.reversed.takeWhile((it) => it.at > now - PollSpec.maxWait.inMilliseconds))
      if (it.thread == null && it.poll?.gathering != null) it,
  ];
  List<HangoutMessage>? _gatherings;

  /// Whether [message] is from someone in the circle: always, but in a space open to websites, where it may be a page's.
  bool fromCircle(HangoutMessage message) => message.member;

  /// Whether [message] is the circle's alone, in a space open to websites: not for a page, nor what is said from it.
  bool circleOnly(HangoutMessage message) => message.inside;

  /// Has what answers the message [id] here stay the circle's, for a connection of its own that may not have heard how it
  /// came.
  Future<void> keepForCircle(String id) => _turn((core) => core.roomKeepInside(_number, id));

  /// Whether [message] mentions the person on this device: this install, or another of theirs.
  bool mentionsMe(HangoutMessage message) {
    bool isMine(String id) => id == me || (_people[id]?.me ?? false);
    return !isMine(message.from) && message.mentions.any((it) => isMine(it.id));
  }

  /// [message]'s reactions as drawn, this person's (on any of their devices) marked.
  List<ReactionTally> reactionsOn(HangoutMessage message) => _said[message.id]?.reactions ?? const [];

  /// [poll]'s answers counted, each person once across their devices.
  PollTally tally(HangoutMessage poll) => _tally(poll, _said[poll.id]?.votes ?? const []);

  String get pollPerson => _state.person;
  List<core.RoomVote> votesOn(HangoutMessage poll) => _said[poll.id]?.votes ?? const [];

  /// Only current participants' timely votes count.
  PollTally gatheringTally(HangoutMessage poll, int now, bool Function(String) eligible) => _tally(poll, [
    for (final it in _said[poll.id]?.votes ?? const <core.RoomVote>[])
      if (it.at >= poll.at && it.at <= now && it.at < poll.poll!.gathering!.until && eligible(it.voter)) it,
  ]);

  PollTally _tally(HangoutMessage poll, List<core.RoomVote> votes) => PollTally.of(core.pollTally(poll: poll.poll!.asked, votes: votes, me: me, person: _state.person));

  /// The tips said to have been made on the message [id], by whom: counted only once the relay says each was paid.
  List<TipSaid> tipsSaidOn(String id) => [for (final it in _said[id]?.tips ?? const <core.RoomTip>[]) TipSaid(id: it.id, by: it.by, n: it.amount)];

  /// What [message]'s tip badge shows: the tips said on it the relay says were paid, by those who said them, to its writer.
  TipTally tipsOn(HangoutMessage message, {TipBook? book}) => (book ?? TipBook.instance).tally(tipsSaidOn(message.id), author: message.from, hashOf: (_) => tipHashInSpace(channel.chatRoom, message.id), same: samePerson);

  /// Whether [message] may be tipped by this person: someone else's, here where they may react.
  bool mayTip(HangoutMessage message) => mayReact && !samePerson(message.from, me) && !outOfBlend && _has(message.id);

  bool _has(String id) => _here.contains(id);

  /// Whether this device may change [message]'s words: its writer's, on any of their devices, and nobody else's.
  bool canEdit(HangoutMessage message) => message.editable && samePerson(message.from, me) && mayWriteIn(message.thread);

  /// Whether this device may delete [message]: its own, its delegated agent's, or as a moderator.
  bool canDelete(HangoutMessage message) {
    final agent = message.agent;
    return message.from == me || (agent != null && samePerson(agent.principalId, me)) || (_person(message.from)?.deletable ?? false);
  }

  // --- what waits for a moderator ------------------------------------------------------------------------------------

  final _held = <String, HeldMessage>{};
  bool get hasHeld => _held.isNotEmpty;

  /// The held, oldest first, and those of them this device may let through or take away.
  List<HeldMessage> get heldMessages => [..._held.values]..sort((a, b) => _order(a.message, b.message));
  List<HeldMessage> get reviewable => [for (final it in heldMessages) if (it.reviewable) it];
  bool get mayReview => _state.reviews;

  /// This device's own messages the automod held as they were sent: shown here marked, until let through.
  final heldOwn = <String>{};

  /// Why the automod would block [words] this device writes; null where they go.
  core.Verdict? automodRefuses(String words) {
    if (_state.moderates) return null;
    final verdict = core.roomVerdict(words, _rules);
    return verdict.action == core.Action.block ? verdict : null;
  }

  // --- what this person does -----------------------------------------------------------------------------------------

  /// Has the core do something once it has begun with the room. Null where it couldn't.
  Future<T?> _turn<T>(Future<T> Function(core.Core core) what) async {
    await _begun;
    if (_isOver) return null;
    tellFacts();
    try {
      return await what(_core);
    } on core.CoreFault {
      return null;
    }
  }

  Future<bool> _does(Future<bool> Function(core.Core core) what) async => await _turn(what) ?? false;

  final _tasks = <int, Completer<bool>>{};
  int _task = 0;

  /// Has the core do something that takes it more than a turn. Whether it was done.
  Future<bool> _through(Future<void> Function(core.Core core, int task) what) => _does((core) async {
    final task = ++_task, done = _tasks[task] = Completer<bool>();
    await what(core, task);
    return done.future;
  });

  void isDone(int task, bool went) => _tasks.remove(task)?.complete(went);

  /// What was not done by now won't be.
  void _giveUp() {
    for (final it in [..._tasks.keys]) {
      isDone(it, false);
    }
  }

  /// Says [what] for another part of the app: with `to`, to that one person's devices alone. [keep]: for those who come
  /// later too.
  Future<void> signal(Map<String, Object?> what, {bool keep = false}) => _turn((core) => core.roomTell(room: _number, packet: jsonEncode(what), keep: keep));

  /// What a blend says sealed with the seed's key alone: its list, a circle saying it came or went, and asking for the
  /// list (lib/circles/blends.dart). Each is checked by its signature or its circle's secret, not by the seal.
  static const blendWords = {'blend', 'blend?', 'blend-hi', 'blend-bye'};

  /// Tells the room this device is typing or stopped (lib/chat/typing.dart).
  void sayTyping(bool on) => unawaited(signal({'t': 'typing', 'on': on}));

  /// This room's chat, as lib/chat/typing.dart keys it.
  String get typingChat => Typing.roomChat(hubRoom);

  /// Has members stop accepting messages from an agent whose person took their word for it back.
  void sendAgentRevocation(AgentRevocation revocation) {
    if (revocation.verify()) unawaited(signal({'t': 'agrev', 'r': revocation.toJson()}, keep: true));
  }

  /// When a message written now is said to be: after the last that is here, where that came in the same moment.
  int nextMessageTime() {
    final now = DateTime.now().millisecondsSinceEpoch, last = messages.lastOrNull?.at ?? 0;
    return last >= now && last - now < 1000 ? last + 1 : now;
  }

  /// In a paid circle where posts cost: the receipt for the post with an id, or nothing in it where that one is free; null
  /// where this device's balance doesn't hold one more. Null itself where there is nothing to pay.
  FutureOr<Map<String, Object?>?> Function(String id)? stamp;

  Future<bool> send(String text, {List<Mention> mentions = const [], SpaceReply? reply, String? thread}) => sendWith(text: text, mentions: mentions, reply: reply, thread: thread);

  /// Writes [text], with [files] that are up already or a [sticker], to the space; false where this device may not or
  /// there is nothing to send. [id]: the one an [OutgoingMessage] was shown under.
  /// [mentions]: who is meant by an "@Name" in [text], counted in [text] as given (lib/chat/mentions.dart).
  /// [note]: a plugin's, for it to draw as a card over [text]; only with words alone.
  /// [reply]: the message this answers, shown over it as a quote. [thread]: the message whose thread this goes in; it
  /// quotes that message where nothing else is answered.
  /// [byName]: the name it is written under, where not this device's own.
  /// [cards]: as an app says them with the SDK (lib/voice/message_card.dart), which is how the core reads them.
  /// [agent]: signed delegation attribution when writing as a delegated agent (lib/agents/agent.dart).
  Future<bool> sendWith({String text = '', List<SpaceFile> files = const [], String? sticker, bool voice = false, VoiceShape? shape, String? id, int? at, List<Mention> mentions = const [], PluginChatNote? note, SpaceReply? reply, String? thread, String? byName, AgentAttribution? agent, List<Object?> cards = const [], PollSpec? poll}) async {
    final words = text.trim(), hasMore = files.isNotEmpty || sticker != null || cards.isNotEmpty || poll != null;
    if ((words.isEmpty && !hasMore) || (agent == null && !mayWriteIn(thread))) return false;
    id ??= NetCrypto.hex(NetCrypto.randomBytes(8));
    final alone = sticker == null && files.isEmpty, isVoice = voice && files.length == 1 && sticker == null;
    final draft = {
      'id': id,
      'x': words,
      'at': ?at,
      'n': ?byName ?? (agent == null ? null : AgentAttribution.fallbackDisplayName(agent.agentName, agent.principalName)),
      if (hasMore) 'w': words,
      if (files.isNotEmpty && sticker == null) 'a': [for (final it in files.take(HangoutMessage.mostFiles)) it.toJson()..remove('u')..remove('at')],
      'st': ?sticker,
      if (isVoice) 'vo': 1,
      if (isVoice) 'wf': ?shape?.said,
      if (mentions.isNotEmpty) 'mn': [for (final it in Mention.trimmed(mentions, text)) it.toJson()],
      'pl': ?poll?.toJson(),
      if (poll?.shown ?? false) 'pw': 1,
      if (!hasMore) 'pn': ?note?.toJson(),
      'rp': ?reply?.toJson(),
      'th': ?thread,
      if (alone && cards.isNotEmpty) 'em': cards,
      'ag': ?agent?.toJson(),
      'im': ?_keys.proof(id, me),
    };
    if (stamp case final stamp? when facts().paid) {
      // A receipt counts as spent once it is made, so none is for what would not be said.
      if (!await _does((core) => core.roomMaySay(_number, jsonEncode(draft)))) return false;
      final paid = await stamp(id);
      if (paid == null) return false;
      if (paid.isNotEmpty) draft['pr'] = paid;
    }
    final went = await _does((core) => core.roomSay(_number, jsonEncode(draft)));
    if (went && _facts.paid) tellFacts();
    return went;
  }

  /// Asks [question] with [poll]'s answers; false where this device may not write here or it is not a poll.
  Future<bool> sendPoll(String question, PollSpec poll, {bool countMeIn = false}) async {
    final asked = question.trim();
    if (asked.isEmpty || poll.options.length < PollSpec.least || (countMeIn && (!mayComment || poll.gathering == null))) return false;
    final id = NetCrypto.hex(NetCrypto.randomBytes(8));
    if (!await sendWith(id: id, text: asked.length > PollSpec.questionMost ? asked.substring(0, PollSpec.questionMost) : asked, poll: poll)) return false;
    if (countMeIn) await _vote(id, const [0]);
    return true;
  }

  /// Votes for [choices] (answers' indexes) in [poll]; none takes this person's vote back. False where it can't be.
  Future<bool> vote(HangoutMessage poll, List<int> choices) => _vote(poll.id, choices);
  Future<bool> _vote(String poll, List<int> choices) => _does((core) => core.roomVote(room: _number, poll: poll, choices: Uint8List.fromList(choices)));

  /// Puts [emoji] on [message], or takes it off where this person has it there; false where this device may not react.
  Future<bool> react(HangoutMessage message, String emoji) async {
    final on = !reactionsOn(message).any((it) => it.emoji == emoji && it.mine);
    final went = await _does((core) => core.roomReact(room: _number, id: message.id, emoji: emoji));
    if (went) Analytics.instance.capture(UsageEvent.reactionAdded, {'chat': 'space', 'on': on});
    return went;
  }

  /// Tells the chat of a tip of [n] on [message], once paid, under [tip].
  Future<void> saidTip(HangoutMessage message, int n, String tip) => _turn((core) => core.roomTip(room: _number, id: message.id, tip: tip, amount: n));

  /// [message]'s words made [text], with who its "@Name"s mean; false where this device may not, or nothing changed.
  Future<bool> edit(HangoutMessage message, String text, {List<Mention> mentions = const []}) =>
      _does((core) => core.roomEdit(room: _number, id: message.id, words: text.trim(), mentions: jsonEncode([for (final it in Mention.trimmed(mentions, text)) it.toJson()])));

  /// Deletes [message] here and for everyone, where this device may.
  Future<bool> delete(HangoutMessage message) => _does((core) => core.roomDelete(_number, message.id));

  /// Lets [held] through for everyone, or takes it away; false where this device may not.
  Future<bool> approve(HeldMessage held) => _through((core, task) => core.roomApprove(room: _number, task: task, id: held.message.id));
  Future<bool> dismiss(HeldMessage held) => delete(held.message);

  /// Sets the space's own rules; false where this device may not, or the space is a circle's, whose list has them.
  Future<bool> setAutomod(AutomodRules rules) => _through((core, task) => core.roomSetAutomod(room: _number, task: task, rules: jsonEncode(rules.toJson())));

  Future<bool> setAbout(String text) => _through((core, task) => core.roomSetAbout(room: _number, task: task, words: text));
  Future<bool> setPin(String id) => _through((core, task) => core.roomSetPin(room: _number, task: task, id: id));

  /// Gives [id] a role. Making an admin is the owner's alone.
  Future<bool> setRole(String id, String role) => _through((core, task) => core.roomSetRole(room: _number, task: task, id: id, role: role));

  /// Brings [id] up to speak on a stage, or back to the audience.
  Future<bool> setSpeaker(String id, bool on) => setRole(id, on ? Role.member : Role.listener);

  /// Changes what [role] may do, its name or its rank, or adds it; takes one away; says which people have until given
  /// another.
  Future<bool> saveRole(Role role) => _through((core, task) => core.roomSaveRole(room: _number, task: task, role: jsonEncode(role.toJson())));
  Future<bool> deleteRole(String id) => _through((core, task) => core.roomDeleteRole(room: _number, task: task, id: id));
  Future<bool> setNewcomer(String id) => _through((core, task) => core.roomSetNewcomer(room: _number, task: task, role: id));

  /// Makes the space a stage, or an ordinary space again.
  Future<bool> setStage(bool on) => _through((core, task) => core.roomSetStage(room: _number, task: task, on: on));

  /// Mutes [id] for everyone, or lets them speak again.
  Future<bool> muteForAll(String id, bool on) => _through((core, task) => core.roomMute(room: _number, task: task, id: id, on: on));

  /// Puts [id] out of the space now; they can come back.
  Future<bool> remove(String id) => _does((core) => core.roomRemove(_number, id));

  /// Bans [id]: kept out for good, and put out now.
  Future<bool> ban(String id, {bool on = true}) => _through((core, task) => core.roomBan(room: _number, task: task, id: id, on: on));

  /// Makes [id] an admin, signed by [owner] where that is this space's: a paired computer giving what it made under a key of
  /// its own to the identity it speaks as now. True where nothing is left to do.
  Future<bool> grantAdminAs(NetSigner owner, String id) {
    _former = owner;
    return _through((core, task) => core.roomGrant(room: _number, task: task, owner: owner.publicKey, id: id)).whenComplete(() => _former = null);
  }

  NetSigner? _former;

  /// Asks the relay and those who are there for everything again. Whether all of it came.
  Future<bool> resyncHistory() async => reached && !loadingHistory && await _through((core, task) => core.roomAgain(_number, task));

  // --- who this is ----------------------------------------------------------------------------------------------------

  bool _inVoice = false;
  String _music = '';
  bool _camera = false, _screen = false;

  /// Said again when this device goes in or out of the call, or its name changes.
  void sayMe({bool? inVoice}) {
    _inVoice = inVoice ?? _inVoice;
    if (_isBegun) _core.roomWho(_number, _who).ignore();
  }

  /// The song this device plays to the space's call as its DJ (lib/voice/spotify.dart); '' for none.
  void sayMusic(String song) {
    final cut = String.fromCharCodes(song.runes.take(120));
    if (cut == _music) return;
    _music = cut;
    sayMe();
  }

  /// What this device shows the space's call, for whoever is not in it.
  void sayPicture({required bool camera, required bool screen}) {
    if (camera == _camera && screen == _screen) return;
    _camera = camera;
    _screen = screen;
    sayMe();
  }

  core.RoomWho get _who {
    final me = bare ? null : Me.instance, game = bare ? null : GamePresence.instance.forSpaces;
    return (
      name: name,
      username: username,
      inCall: _inVoice,
      music: _music,
      camera: _camera,
      screen: _screen,
      status: me?.status ?? '',
      picture: me == null || me.picture.isEmpty ? '' : ProfilePictures.ownHashOf(me.picture),
      game: game == null ? null : jsonEncode(game.toJson()),
      worn: me == null || me.cosmetics.isEmpty ? null : jsonEncode(me.cosmetics.toJson()),
    );
  }

  /// Pictures asked for and not yet answered, by whose: one asking at a time for each person.
  final _askedPictures = <String, Completer<String?>>{};

  /// [id]'s profile picture: the one kept here where it is theirs now, else asked of them; null where they have none, or no
  /// answer comes within a few seconds.
  Future<String?> pictureOf(String id) async {
    final hash = present[id]?.pictureHash ?? '';
    // Here and saying no picture: none, whatever was kept from before.
    if (present.containsKey(id) && hash.isEmpty) return null;
    final kept = ProfilePictures.instance.of(id, hash: hash.isEmpty ? null : hash);
    if (kept != null || hash.isEmpty) return kept;
    final asked = _askedPictures[id] ??= Completer<String?>();
    unawaited(signal({'t': 'pic?', 'to': id}));
    try {
      return await asked.future.timeout(const Duration(seconds: 6));
    } on TimeoutException {
      return null;
    } finally {
      _askedPictures.remove(id);
    }
  }

  // --- what the core asks of the rest of the app ---------------------------------------------------------------------

  /// Whether a message may stand by the circle, where more is asked than who wrote it: an agent's word, a plugin's card
  /// ([isHistory]: written a while ago).
  bool Function(HangoutMessage message, {bool isHistory})? mayPostMessage;

  /// Whether a post pays its way (its receipt checked against the chain). Null: every post does.
  Future<bool> Function(HangoutMessage message)? pays;

  Future<List<bool>> admits(List<core.RoomMessage> messages, {required bool past}) => Future.wait([for (final it in messages) _admits(HangoutMessage.of(it), past)]);

  Future<bool> _admits(HangoutMessage message, bool past) async {
    final may = mayPostMessage?.call(message, isHistory: past) ?? _facts.but.contains(message.from) != _facts.open;
    try {
      return may && (await pays?.call(message) ?? true);
    } catch (_) {
      return false;
    }
  }

  /// Something somebody said is for another part of the app.
  void passed(String from, String packet) {
    if (_isOver) return;
    final said = (jsonDecode(packet) as Map).cast<String, dynamic>();
    switch (said['t']) {
      case 'typing':
        Typing.instance.heard(typingChat, from, on: said['on'] == true);
      case 'pic?':
        // `p` is the small one, for builds that know no other; `pp` the sharp one.
        final mine = bare ? '' : Me.instance.picture, sharp = Me.instance.pictureSharp;
        if (mine.isNotEmpty) unawaited(signal({'t': 'pic', 'to': from, 'p': mine, if (sharp != mine) 'pp': sharp}));
      case 'pic':
        final small = said['p'], sharp = said['pp'];
        if (small is! String) return;
        ProfilePictures.instance.keep(from, sharp is String && sharp.isNotEmpty ? sharp : small, markOf: small);
        if (_askedPictures[from] case final asked? when !asked.isCompleted) asked.complete(ProfilePictures.instance.of(from));
      case 'sms?' || 'sms#':
        onSignal?.call(from, said);
      case 'sync?':
        unawaited(AgentsManager.instance.told().then((revoked) {
          if (!_isOver && revoked.isNotEmpty) unawaited(signal({'t': 'agrevs', 'to': from, 'r': [for (final it in revoked) it.toJson()]}));
        }));
      case 'agrev' || 'agrevs':
        final all = said['r'] is List ? said['r'] as List : [said['r']];
        final revoked = [for (final it in all.take(100)) ?AgentRevocation.fromJson(it)];
        unawaited(Future.wait(revoked.where((it) => said['t'] == 'agrevs' || it.principalId == from).map(AgentsManager.instance.hearRevocation)).then((news) {
          if (!_isOver && news.contains(true)) notifyListeners();
        }));
      case final word when blendWords.contains(word):
        onBlend?.call(from, said);
    }
  }

  // --- files on their way up -----------------------------------------------------------------------------------------

  /// Messages with files on their way up: shown under the rest until they are sent.
  final List<OutgoingMessage> outgoing = [];

  /// Sends [picked] (files on this device) up, sealed, with [text], and the message once they are all there; null where
  /// this device may not write here or nothing could be read. [voice]: the one file is a voice message. [thread]: the
  /// message whose thread it goes in ([sendWith]).
  OutgoingMessage? sendFiles(List<({String path, bool owned})> picked, ChatUploads uploads, {String text = '', bool voice = false, VoiceShape? shape, List<Mention> mentions = const [], SpaceReply? reply, String? thread}) {
    if (!mayWriteIn(thread)) return null;
    final files = <OutgoingFile>[];
    for (final p in picked.take(HangoutMessage.mostFiles)) {
      int size;
      try {
        size = File(p.path).lengthSync();
      } catch (_) {
        continue;
      }
      final cleaned = SpaceFile.cleanName(p.path.split(PlatformInfo.pathSeparator).last.split('/').last);
      final name = cleaned.isEmpty ? 'File' : cleaned;
      files.add(OutgoingFile(path: p.path, name: name, size: size, mime: FileKind.mimeOf(name), owned: p.owned));
    }
    if (files.isEmpty) return null;
    final o = OutgoingMessage(id: NetCrypto.hex(NetCrypto.randomBytes(8)), text: text.trim(), files: files, at: DateTime.now().millisecondsSinceEpoch, voice: voice && files.length == 1, shape: shape, mentions: Mention.trimmed(mentions, text), reply: reply, thread: thread);
    outgoing.add(o);
    _tell();
    unawaited(_push(o, uploads));
    return o;
  }

  /// [o] tried again where it failed.
  void retry(OutgoingMessage o, ChatUploads uploads) {
    if (!outgoing.contains(o)) return;
    o.error = null;
    for (final f in o.files) {
      f.error = null;
    }
    _tell();
    unawaited(_push(o, uploads));
  }

  /// [o] not sent after all: its files stopped and let go of.
  void discard(OutgoingMessage o, ChatUploads uploads) {
    if (!outgoing.remove(o)) return;
    for (final f in o.files) {
      if (f.file == null) uploads.drop(f);
    }
    _tell();
  }

  /// Sends up each of [o]'s files not yet up, all at once, then the message itself once every one is there. A file
  /// that fails keeps its error for [retry]; nothing is sent where [o] was discarded meanwhile.
  Future<void> _push(OutgoingMessage o, ChatUploads uploads) async {
    // Each file's small picture its share of what a message may carry: a few pictures each get a clear one, ten a
    // smaller one each, and the message still goes in one packet ([fitted] lets go of any that would not).
    final thumbMost = math.min(SpaceFile.maxThumb, (24 * 1024) ~/ o.files.length);
    await Future.wait([
      for (final f in o.files)
        if (f.file == null)
          () async {
            try {
              f.file = await uploads.uploadForChat(channel, f, byName: name, thumbMost: thumbMost, moved: o.moved);
              f.error = null;
              f.waiting = null;
            } catch (e) {
              f.error = e.toString().isEmpty ? 'It didn\'t go up.' : e.toString();
            }
            if (outgoing.contains(o)) _tell();
          }(),
    ]);
    if (!outgoing.contains(o) || o.files.any((f) => f.file == null)) return;
    if (await sendWith(id: o.id, text: o.text, files: [for (final f in o.files) f.file!], voice: o.voice, shape: o.shape, mentions: o.mentions, reply: o.reply, thread: o.thread)) {
      outgoing.remove(o);
    } else {
      o.error = putOut ?? 'Your role can\'t send messages here.';
    }
    _tell();
  }
}

class _Told extends ChangeNotifier {
  void say() => notifyListeners();
}
