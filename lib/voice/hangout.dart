import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:ghost_relay/automod/automod.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../agents/agents.dart' show AgentAttribution, AgentRevocation, AgentsManager;
import '../analytics/analytics.dart';
import '../app/change_signal.dart';
import '../app_core.dart';
import '../chat/mentions.dart';
import '../chat/typing.dart';
import '../circles/blend.dart' show BlendKeys, BlendTag;
import '../circles/circle_keys.dart';
import '../circles/welcome.dart' show ReadOnlyRoom;
import '../files/chat_uploads.dart';
import '../files/files_model.dart';
import '../games/game_activity.dart';
import '../me/cosmetics.dart';
import '../me/me.dart' show Me;
import '../me/pictures.dart';
import '../net/hub_carrier.dart';
import '../platform_info.dart';
import '../plugins/progress/inbox.dart';
import '../plugins/progress/mailbox.dart';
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
    final at = core.spaceKeepOld(begun: _isBegun, keeps: store.keeps, previous: _keptOld,
        now: DateTime.now().microsecondsSinceEpoch, after: after.inMicroseconds);
    if (at == null) return;
    _keptOld = at;
    await store.giveOld(channel.chatRoom).catchError((_) {
      _keptOld = null;
    });
  }

  int? _keptOld = DateTime.utc(0).microsecondsSinceEpoch;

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

  core.RoomSpace get _space => core.spaceRoomData(channel: channel.wire, room: channel.chatRoom, web: channel.web);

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
    final plan = core.spaceRetune(changed: to != _readOnly, opened: opened, old: hubRoom,
        next: to?.room ?? channel.chatRoom, anchor: to != null && route is ReadOnlyRoute);
    if (plan == core.SpaceRetune.same) return;
    _readOnly = to;
    if (plan == core.SpaceRetune.remember) return;
    if (plan == core.SpaceRetune.reopen) {
      await close();
      await open();
    } else if (plan == core.SpaceRetune.anchor) {
      (route as ReadOnlyRoute).anchor(to!.room, to.grantsJson);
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
    if (!bare && !kIsWeb && channel.circle != null && !channel.blend &&
        !channel.webOpen && channel.kind == SpaceKind.text && route is HubVoiceRoute) {
      _hosted ??= debugInboxFactory?.call(_keys, _hostedCard) ?? HostedInbox(_keys, _hostedCard);
      unawaited(_hosted!.start());
    }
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
    _hosted?.close();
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
      if (core.spaceCircleClaim(channel.circle, channel.blend) case final claim?) {
        to.hub.circleClaims[at] = claim;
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
    final plan = core.spaceDispatch((
      direct: to != null && by is OneRoute && (by as OneRoute).takesOne,
      reactions: by is ReactionRoute && (by as ReactionRoute).takesReactions,
      way: way, hub: by is HubVoiceRoute, confirms: by is HubVoiceRoute && by.hub.confirmsRoom(at),
    ));
    switch (plan.route) {
      case core.SpaceRoute.direct:
        (by as OneRoute).sendTo(at, to!, sealed);
      case core.SpaceRoute.reaction:
        (by as ReactionRoute).sendReaction(at, sealed);
      case core.SpaceRoute.passing:
        by.send(at, sealed);
      case core.SpaceRoute.kept:
        (by as HubVoiceRoute).sendKept(at, sealed);
      case core.SpaceRoute.confirm:
        if (!await (by as HubVoiceRoute).hub.keepRoom(at, sealed, within: Duration(milliseconds: plan.withinMs))) return core.RoomSent.away;
    }
    return core.RoomSent.gone;
  }

  Future<Uint8List> sign(String by, Uint8List words) {
    final who = [signer, _former].nonNulls.firstWhere((it) => it.id == by, orElse: () => throw const core.CoreRefusal('Nobody here signs with that key'));
    return who.sign(words).timeout(Duration(milliseconds: core.spaceSignLimit()));
  }

  /// What came and the core was not told of yet, in lots of a few hundred at the most.
  final _heard = <core.RoomPacket>[];
  bool _isHearing = false;
  HostedInbox? _hosted;
  @visibleForTesting
  HostedInbox Function(SpaceKeys, void Function(String, Map<String, dynamic>))? debugInboxFactory;

  void _hostedCard(String agent, Map<String, dynamic> card) {
    if (!opened || _isOver || _here.containsKey(card['id'])) return;
    _heard.add((from: agent, said: jsonEncode(card), key: core.RoomKey.space, reaction: false, member: false));
    unawaited(_hear());
  }

  /// Bootstrap just the public-card mailbox over the ordinary encrypted
  /// Space route. Require durable relay acceptance before enabling the job.
  Future<bool> announceMailbox(Uint8List clear) async {
    final by = route;
    if (_hosted == null || !opened || by is! HubVoiceRoute || hubRoom != channel.chatRoom) {
      return false;
    }
    // Opening can return cached history before the relay has confirmed retention.
    for (var attempt = 0; attempt < 50 && opened && (!reached || !by.hub.confirmsRoom(hubRoom)); attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!opened || !reached || route != by || !by.hub.confirmsRoom(hubRoom)) return false;
    final sealed = _keys.seal(core.RoomKey.space, clear);
    if (sealed == null || !await by.hub.keepRoom(hubRoom, sealed, within: const Duration(seconds: 10))) return false;
    return _hosted!.receive(clear, sealed);
  }

  void _came(String from, Uint8List bytes, {bool reaction = false}) {
    final it = _keys.open(bytes);
    if (it.isMissing) return _keepLocked(from, bytes, reaction);
    if (it.words == null) return;
    if (it.words!.isNotEmpty && it.words![0] == 117 && it.words!.length <= 2048 &&
        utf8.decode(it.words!, allowMalformed: true).startsWith(BotMailbox.prefix)) {
      _hosted?.receive(it.words!, bytes);
      return;
    }
    final read = core.spaceOpened(it.words!, it.key);
    if (read == null) return;
    final member = read.proof == null ? false : _keys.proves(read.proof, read.id, from);
    if (member == null) return _keepLocked(from, bytes, reaction);
    _heard.add((from: from, said: read.said, key: it.key, reaction: reaction, member: member));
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
    final lot = _heard.sublist(0, core.spaceQueue(_heard.length, _locked.length).take);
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

  void _keepLocked(String from, Uint8List bytes, bool reaction) {
    _locked.add((from: from, bytes: bytes, reaction: reaction));
    final plan = core.spaceQueue(_heard.length, _locked.length);
    _locked.removeRange(0, plan.discard);
    _askForKey();
    if (plan.first) notifyListeners();
  }

  void _tellLocked() {
    if (_isBegun) _core.roomLocked(_number, _keys.isMissing).ignore();
  }

  void _keyCame() {
    if (_keys.isMissing) return;
    unawaited(_hosted?.restore());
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
    // Querying settled consumes the event. Keep it until the route is ready.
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

  // A room replaces its list on each change. The channel list asks for the same layout while drawing.
  static final _layouts = Expando<({int length, core.SpaceLayout view})>();
  static core.SpaceLayout layout(List<HangoutMessage> messages) {
    final held = _layouts[messages];
    if (held != null && held.length == messages.length) return held.view;
    final view = core.spaceLayout([
      for (final m in messages) (at: m.at, thread: m.thread, gathering: m.poll?.gathering != null),
    ]);
    _layouts[messages] = (length: messages.length, view: view);
    return view;
  }

  /// The chat with its threads, oldest first. Another list each time any of it changes.
  List<HangoutMessage> get messages => _messages;
  List<HangoutMessage> _messages = const [];
  final _here = <String, HangoutMessage>{};

  /// The current visible message, including thread replies, or null if it
  /// was deleted or never reached this room. This index backs [messages].
  HangoutMessage? messageById(String? id) => _here[id];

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
  final _drawn = <String, core.RoomPerson>{};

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

    final plan = core.spaceNotifications(old: had, now: _state, delta: (
      first: isFirst, state: news.state != null, roles: news.roles != null, people: people.rows.isNotEmpty,
      drawn: people.redraw.isNotEmpty, heard: people.heard, all: messages.all, messages: messages.any,
      said: news.said.isNotEmpty, fresh: messages.fresh.isNotEmpty, activity: news.activity,
      circle: channel.circle != null, blend: channel.blend, webOpen: channel.webOpen,
    ));
    switch (plan.refresh) {
      case core.SpaceRefresh.all:
        notifyListeners();
      case core.SpaceRefresh.shape:
        _tell(shape: true);
      case core.SpaceRefresh.messages:
        _tellOf([for (final it in news.said) it.message], gone: messages.gone);
      case core.SpaceRefresh.none:
        break;
    }
    if (messages.own) _ownSaid.say();
    if (plan.noteSaid) circleKeys?.noteSaid(channel.circle!);
    if (plan.fresh) onFresh?.call(messages.fresh);
    if (plan.roster) onRoster?.call(roster);
    if (plan.enter) _isIn();
    if (plan.opened) onOpened?.call();
  }

  core.SpacePeople _takePeople(core.RoomShows news) {
    if (news.roles case final now?) _stranger = now.stranger;
    final plan = core.spacePeople(
      previous: news.roles != null ? _people.values.toList() : [for (final it in news.people) ?_people[it.id]],
      incoming: news.people, stranger: _stranger, drawn: [for (final it in news.people) ?_drawn[it.id]], whole: news.roles != null,
    );
    for (final all in [_people, present, usernames, worn, blendTags, _drawn]) {
      plan.remove.forEach(all.remove);
    }
    for (final i in plan.rows) {
      final it = news.people[i], id = it.id;
      _people[id] = it;
      it.here ? present[id] = HangoutPerson.of(it) : present.remove(id);
      _set(usernames, id, it.username);
      _set(worn, id, it.worn == null ? null : HangoutPerson.wornIn(it.worn));
      _set(blendTags, id, tagOf(it.circle));
    }
    for (final i in plan.redraw) {
      final it = news.people[i];
      _drawn[it.id] = it;
    }
    return plan;
  }

  static void _set<T>(Map<String, T> all, String id, T? now) => now == null ? all.remove(id) : all[id] = now;

  core.SpaceFeedRow _row(HangoutMessage it) => (id: it.id, author: it.from, at: it.at, written: _written[it.from] ?? 0);

  List<T> _ordered<T>(List<T> items, HangoutMessage Function(T) message) =>
      [for (final i in core.spaceFeedOrder([for (final item in items) _row(message(item))])) items[i]];

  ({bool any, bool all, bool gone, bool own, List<HangoutMessage> fresh}) _takeMessages(core.RoomShows news) {
    if (!news.whole && news.messages.isEmpty && news.gone.isEmpty) return (any: false, all: false, gone: false, own: false, fresh: const []);
    final incoming = news.messages.map(HangoutMessage.of).toList();
    final ids = news.whole ? _here.keys : {...news.gone, for (final it in incoming) it.id};
    final patch = core.spaceFeed((
      whole: news.whole,
      incoming: [
        for (final (i, it) in news.messages.indexed) (row: _row(incoming[i]), held: it.held, elsewhere: it.heldElsewhere),
      ],
      gone: news.gone,
      previous: [for (final id in ids) if (_here[id] case final message?) _row(message)],
      last: _messages.isEmpty ? null : _row(_messages.last),
      held: _held.keys.toList(), elsewhere: heldOwn.toList(), me: me, now: DateTime.now().millisecondsSinceEpoch,
    ));
    final kept = patch.held.toSet();
    _held.removeWhere((id, _) => !kept.contains(id));
    heldOwn
      ..clear()
      ..addAll(patch.elsewhere);
    for (final (i, it) in incoming.indexed) {
      if (news.messages[i].held) {
        _held[it.id] = HeldMessage(it, _rules, reviewable: news.messages[i].reviewable);
      } else {
        _here[it.id] = it;
      }
    }
    for (final id in patch.remove) {
      _here.remove(id);
      _said.remove(id);
      _changesOf.remove(id);
    }
    for (final it in patch.write) {
      _set(_written, it.author, it.count == 0 ? null : it.count);
    }
    _messages = _here.values.toList();
    if (patch.sort) {
      _messages = _ordered(_messages, (it) => it);
      _here
        ..clear()
        ..addEntries(_messages.map((it) => MapEntry(it.id, it)));
    }
    _timeline = null;
    _gatherings = null;
    _threads = null;
    if (patch.remove.isNotEmpty) _keptOld = null;
    return (
      any: true, all: patch.all, gone: patch.remove.isNotEmpty, own: patch.own,
      fresh: [for (final i in patch.fresh) incoming[i]],
    );
  }

  // --- who is told of what -------------------------------------------------------------------------------------------

  /// Everything the room says but its words: who is here and what they say of themselves, the roles, the description,
  /// the pin, what the automod holds, the keys. Not a message, a reaction or a file on its way, of which a busy space has
  /// several a second; but told too where a message changes who is known to write here. Whatever draws the words listens to
  /// the room itself, which tells both.
  Listenable get shape => _shape;
  final _shape = ChangeSignal();

  /// Told where a message of this person's own came or went: slow mode's wait goes by the newest of them.
  Listenable get ownSaid => _ownSaid;
  final _ownSaid = ChangeSignal();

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

  /// Told of a blend's own words heard here, with who said them.
  void Function(String from, Map<String, dynamic> said)? onBlend;

  // --- how it is ------------------------------------------------------------------------------------------------------

  /// Whether this device is in the room on the relay now. Until it is, a chat with nothing in it is not known to be empty.
  bool get reached => opened && _state.reached;

  /// Whether its messages are still coming in, with none shown yet.
  bool get receivingHistory => _history.receiving;
  bool get loadingHistory {
    final plan = _history;
    return plan.checkKey ? _keys.isMissing : plan.loading;
  }
  bool get historyUnavailable => _history.unavailable;
  // Header, chat and read tracking ask for the same plan. Key it by the
  // complete set of flags (at most 128 combinations). The live key check
  // above stays outside the cache as keys can arrive independently.
  static final _historyPlans = <core.SpaceHistoryInput, core.SpaceHistoryPlan>{};
  core.SpaceHistoryPlan get _history {
    final input = (
      opened: opened, out: _state.out != null, outside: outOfBlend, dropped: _state.dropped,
      receiving: _state.receiving, empty: messages.isEmpty, waiting: _state.waiting,
    );
    return _historyPlans[input] ??= core.spaceHistory(input);
  }

  /// Why someone with the right to put this device out of the space, where they did.
  String? get putOut => switch (_state.out) {
    core.RoomOut.banned => 'You were banned from this space.',
    core.RoomOut.removed => 'You were removed from this space.',
    null => null,
  };

  bool can(Perm perm) => roster.can(me, perm);

  /// Whether this device may write here at all, and whether it may comment: write in a thread, under a post, as a feed's
  /// members do where only its leaders post. Files and stickers are part of writing.
  bool get mayWrite => _writes(_state.writes);
  bool get mayComment => _writes(_state.comments);

  // Multiple controls in every visible row share these three flags.
  static final _writeRules = <(bool, bool, bool), bool>{};
  bool _writes(bool granted) {
    final out = _state.out != null, outside = outOfBlend;
    return _writeRules[(granted, out, outside)] ??= core.spaceWrites(granted: granted, out: out, outside: outside);
  }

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
  String? get musicInCall => core.spaceDj([for (final p in present.values) p.inVoice ? p.music : null]);

  // --- the chat -------------------------------------------------------------------------------------------------------

  /// The chat itself: every message but those in a thread.
  List<HangoutMessage> get timeline => _timeline ??= List.unmodifiable([for (final i in layout(messages).main) messages[i]]);
  List<HangoutMessage>? _timeline;

  /// The messages in [root]'s thread, oldest first.
  List<HangoutMessage> threadOf(String root) => [
    for (final thread in layout(messages).threads)
      if (thread.root == root)
        for (final i in thread.rows) messages[i],
  ];

  Map<String, ({int count, HangoutMessage last})> get threads => _threads ??= Map.unmodifiable({
    for (final it in layout(messages).threads) it.root: (count: it.rows.length, last: messages[it.rows.last]),
  });
  Map<String, ({int count, HangoutMessage last})>? _threads;

  /// The polls that may still call people together, the newest first.
  List<HangoutMessage> gatheringPolls(int now) {
    final held = _gatherings;
    if (held != null && (held.window.since == null || now >= held.window.since!) &&
        (held.window.until == null || now < held.window.until!)) {
      return held.items;
    }
    final rows = layout(messages).gatherings;
    final window = core.spaceRecentPolls(now, [for (final i in rows) messages[i].at]);
    final items = [for (final i in rows.take(window.count)) messages[i]];
    _gatherings = (window: window, items: items);
    return items;
  }
  ({core.SpacePollWindow window, List<HangoutMessage> items})? _gatherings;

  /// Whether [message] is from someone in the circle: always, but in a space open to websites, where it may be a page's.
  bool fromCircle(HangoutMessage message) => message.member;

  /// Whether [message] is the circle's alone, in a space open to websites: not for a page, nor what is said from it.
  bool circleOnly(HangoutMessage message) => message.inside;

  /// Has what answers the message [id] here stay the circle's, for a connection of its own that may not have heard how it
  /// came.
  Future<void> keepForCircle(String id) => _turn((core) => core.roomKeepInside(_number, id));

  /// Whether [message] mentions the person on this device: this install, or another of theirs.
  bool mentionsMe(HangoutMessage message) => mentionsIn([message]) != 0;

  int mentionsIn(List<HangoutMessage> rows) {
    core.SpaceMentionTarget person(String id) => (id: id, mine: _people[id]?.me ?? false);
    return core.spaceMentionsMe(me, [
      for (final m in rows) (author: person(m.from), names: [for (final it in m.mentions) person(it.id)]),
    ]);
  }

  /// [message]'s reactions as drawn, this person's (on any of their devices) marked.
  List<ReactionTally> reactionsOn(HangoutMessage message) => _said[message.id]?.reactions ?? const [];

  /// [poll]'s answers counted, each person once across their devices.
  PollTally tally(HangoutMessage poll) => _tally(poll, _said[poll.id]?.votes ?? const []);

  String get pollPerson => _state.person;
  List<core.RoomVote> votesOn(HangoutMessage poll) => _said[poll.id]?.votes ?? const [];

  /// Only current participants' timely votes count.
  PollTally gatheringTally(HangoutMessage poll, int now, bool Function(String) eligible) {
    final votes = votesOn(poll);
    if (votes.isEmpty) return _tally(poll, votes);
    final timely = core.spaceVotingTimes(times: [for (final vote in votes) vote.at],
        at: poll.at, now: now, until: poll.poll!.gathering!.until);
    return _tally(poll, [for (final i in timely) if (eligible(votes[i].voter)) votes[i]]);
  }

  PollTally _tally(HangoutMessage poll, List<core.RoomVote> votes) => PollTally.of(core.pollTally(poll: poll.poll!.asked, votes: votes, me: me, person: _state.person));

  /// The tips said to have been made on the message [id], by whom: counted only once the relay says each was paid.
  List<TipSaid> tipsSaidOn(String id) => [for (final it in _said[id]?.tips ?? const <core.RoomTip>[]) TipSaid(id: it.id, by: it.by, n: it.amount)];

  /// What [message]'s tip badge shows: the tips said on it the relay says were paid, by those who said them, to its writer.
  TipTally tipsOn(HangoutMessage message, {TipBook? book}) => (book ?? TipBook.instance).tally(tipsSaidOn(message.id), author: message.from, hashOf: (_) => tipHashInSpace(channel.chatRoom, message.id), same: samePerson);

  /// Whether [message] may be tipped by this person: someone else's, here where they may react.
  bool mayTip(HangoutMessage message) => actionsFor(message).tip;
  bool canEdit(HangoutMessage message) => actionsFor(message).edit;
  bool canDelete(HangoutMessage message) => actionsFor(message).delete;
  bool _has(String id) => _here.containsKey(id);

  // Boolean combinations only, never a message, author or room. Re-read
  // every flag before reusing the core's answer, including at menu open.
  static final _actionRules = <core.SpaceActionInput, core.SpaceActions>{};
  core.SpaceActions actionsFor(HangoutMessage message) {
    final flags = (
      react: mayReact, own: samePerson(message.from, me), out: outOfBlend, here: _has(message.id),
      editable: message.editable, writable: mayWriteIn(message.thread), local: message.from == me,
      delegated: message.agent != null && samePerson(message.agent!.principalId, me),
      manages: _person(message.from)?.deletable ?? false,
    );
    return _actionRules[flags] ??= core.spaceActions(flags);
  }

  // --- what waits for a moderator ------------------------------------------------------------------------------------

  final _held = <String, HeldMessage>{};
  bool get hasHeld => _held.isNotEmpty;

  /// The held, oldest first, and those of them this device may let through or take away.
  List<HeldMessage> get heldMessages => _ordered(_held.values.toList(), (it) => it.message);
  List<HeldMessage> get reviewable => [for (final it in heldMessages) if (it.reviewable) it];
  bool get mayReview => _state.reviews;

  /// This device's own messages the automod held as they were sent: shown here marked, until let through.
  final heldOwn = <String>{};

  /// Why the automod would block [words] this device writes; null where they go.
  core.Verdict? automodRefuses(String words) => core.spaceBlockedWords(words: words, rules: _rules, moderates: _state.moderates);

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
  Future<void> signal(Map<String, Object?> what, {bool keep = false}) => _signal(jsonEncode(what), keep: keep);

  Future<void> _signal(String packet, {bool keep = false}) => _turn((core) => core.roomTell(room: _number, packet: packet, keep: keep));

  void sayTyping(bool on) => unawaited(_signal(core.spaceTyping(on)));

  /// This room's chat, as lib/chat/typing.dart keys it.
  String get typingChat => Typing.roomChat(hubRoom);

  /// Has members stop accepting messages from an agent whose person took their word for it back.
  void sendAgentRevocation(AgentRevocation revocation) {
    if (!revocation.verify()) return;
    if (core.spaceRevoke(null, jsonEncode(revocation.toJson())) case final packet?) unawaited(_signal(packet, keep: true));
  }

  /// When a message written now is said to be: after the last that is here, where that came in the same moment.
  int nextMessageTime() => core.spaceMessageTime(DateTime.now().millisecondsSinceEpoch, messages.lastOrNull?.at ?? 0);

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
    final parts = core.spaceDraftParts((
      text: text, files: files.length, sticker: sticker, voice: voice, cards: cards.isNotEmpty,
      poll: poll != null, shown: poll?.shown ?? false, writable: mayWriteIn(thread), agent: agent != null,
    ));
    if (parts == null) return false;
    id ??= core.spaceMessageId();
    String? encoded(Object? it) => it == null ? null : jsonEncode(it);
    final draft = core.spaceDraft(parts, (
      id: id, at: at,
      name: encoded(byName ?? (agent == null ? null : AgentAttribution.fallbackDisplayName(agent.agentName, agent.principalName))),
      files: [for (final file in files.take(parts.files)) jsonEncode(file)],
      sticker: sticker, shape: parts.voice ? encoded(shape?.said) : null,
      mentions: mentions.isEmpty ? null : jsonEncode(Mention.trimmed(mentions, text)),
      poll: encoded(poll), note: parts.more ? null : encoded(note),
      reply: encoded(reply), thread: thread, cards: parts.cards ? jsonEncode(cards) : null,
      agent: encoded(agent), proof: _keys.proof(id, me),
    ));
    if (draft == null) return false;
    var sending = draft;
    if (stamp case final stamp? when facts().paid) {
      // A receipt counts as spent once it is made, so none is for what would not be said.
      if (!await _does((core) => core.roomMaySay(_number, draft))) return false;
      final paid = await stamp(id);
      if (paid == null) return false;
      final paidDraft = core.spacePaidDraft(draft, jsonEncode(paid));
      if (paidDraft == null) return false;
      sending = paidDraft;
    }
    final went = await _does((core) => core.roomSay(_number, sending));
    if (went && _facts.paid) tellFacts();
    return went;
  }

  /// Asks [question] with [poll]'s answers; false where this device may not write here or it is not a poll.
  Future<bool> sendPoll(String question, PollSpec poll, {bool countMeIn = false}) async {
    final asked = core.spacePollQuestion(
      question: question, poll: poll.asked, attending: countMeIn, comment: mayComment, now: DateTime.now().millisecondsSinceEpoch,
    );
    if (asked == null) return false;
    final id = core.spaceMessageId();
    if (!await sendWith(id: id, text: asked.text, poll: poll)) return false;
    if (asked.firstVote case final choices?) await _vote(id, choices);
    return true;
  }

  /// Votes for [choices] (answers' indexes) in [poll]; none takes this person's vote back. False where it can't be.
  Future<bool> vote(HangoutMessage poll, List<int> choices) => _vote(poll.id, choices);
  Future<bool> _vote(String poll, List<int> choices) => _does((core) => core.roomVote(room: _number, poll: poll, choices: choices));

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

  core.SpaceMusic _presence = (inVoice: false, song: '', camera: false, screen: false);

  void sayMe({bool? inVoice}) => _broadcast(voice: inVoice);
  void sayMusic(String song) => _broadcast(song: song);
  void sayPicture({required bool camera, required bool screen}) => _broadcast(camera: camera, screen: screen);

  void _broadcast({String? song, bool? camera, bool? screen, bool? voice}) {
    final now = core.spaceMusic(was: _presence, song: song, camera: camera, screen: screen, voice: voice);
    if (now == null) return;
    _presence = now;
    if (_isBegun) _core.roomWho(_number, _who).ignore();
  }

  core.RoomWho get _who {
    final me = bare ? null : Me.instance, game = bare ? null : GamePresence.instance.forSpaces;
    return (
      name: name,
      username: username,
      inCall: _presence.inVoice,
      music: _presence.song,
      camera: _presence.camera,
      screen: _presence.screen,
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
    final request = core.spacePhotoRequest(id, present[id]?.pictureHash);
    if (request.clear) return null;
    final kept = ProfilePictures.instance.of(id, hash: request.hash);
    final packet = request.packet;
    if (kept != null || packet == null) return kept;
    final asked = _askedPictures[id] ??= Completer<String?>();
    unawaited(_signal(packet));
    try {
      return await asked.future.timeout(Duration(milliseconds: request.waitMs));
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

  Future<List<bool>> admits(List<core.RoomMessage> messages, {required bool past}) {
    final check = mayPostMessage;
    final allowed = check == null
        ? core.spacePostDefaults(ids: [for (final it in messages) it.from], open: _facts.open, exceptions: _facts.but)
        : null;
    Future<bool> admit(int i, HangoutMessage message) async {
      final may = check?.call(message, isHistory: past) ?? allowed![i];
      try {
        return may && (await pays?.call(message) ?? true);
      } catch (_) {
        return false;
      }
    }
    return Future.wait([for (final (i, it) in messages.indexed) admit(i, HangoutMessage.of(it))]);
  }

  /// Something somebody said is for another part of the app.
  void passed(String from, String packet) {
    if (_isOver) return;
    final plan = core.spaceSignal(from, packet);
    if (plan == null) return;
    switch (plan.kind) {
      case core.SpaceSignal.typing:
        Typing.instance.heard(typingChat, from, on: plan.typing);
      case core.SpaceSignal.askPicture:
        final reply = core.spacePhotoReply(to: from, small: bare ? '' : Me.instance.picture, sharp: Me.instance.pictureSharp);
        if (reply != null) unawaited(_signal(reply));
      case core.SpaceSignal.picture:
        ProfilePictures.instance.keep(from, plan.picture, markOf: plan.small);
        if (_askedPictures[from] case final asked? when !asked.isCompleted) asked.complete(ProfilePictures.instance.of(from));
      case core.SpaceSignal.sms:
        onSignal?.call(from, jsonDecode(packet) as Map<String, dynamic>);
      case core.SpaceSignal.sync:
        unawaited(AgentsManager.instance.told().then((revoked) {
          if (_isOver) return;
          final reply = core.spaceRevoke(from, jsonEncode([for (final it in revoked) it.toJson()]));
          if (reply != null) unawaited(_signal(reply));
        }));
      case core.SpaceSignal.revoked:
        final accepted = [
          for (final item in plan.revoked)
            AgentRevocation(agentId: item.agent, principalId: item.person, principalKey: item.key, at: item.at, sig: item.signature),
        ];
        unawaited(Future.wait(accepted.map(AgentsManager.instance.hearRevocation)).then((news) {
          if (!_isOver && news.contains(true)) notifyListeners();
        }));
      case core.SpaceSignal.blend:
        onBlend?.call(from, jsonDecode(packet) as Map<String, dynamic>);
    }
  }

  // --- files on their way up -----------------------------------------------------------------------------------------

  /// Messages with files on their way up: shown under the rest until they are sent.
  final List<OutgoingMessage> outgoing = [];

  /// Sends [picked] (files on this device) up, sealed, with [text], and the message once they are all there; null where
  /// this device may not write here or nothing could be read. [voice]: the one file is a voice message. [thread]: the
  /// message whose thread it goes in ([sendWith]).
  OutgoingMessage? sendFiles(List<({String path, bool owned})> picked, ChatUploads uploads, {String text = '', bool voice = false, VoiceShape? shape, List<Mention> mentions = const [], SpaceReply? reply, String? thread}) {
    final choices = core.spaceFilePicks(writable: mayWriteIn(thread), paths: [for (final p in picked) p.path], separator: PlatformInfo.pathSeparator);
    final files = <OutgoingFile>[];
    for (final (i, choice) in choices.indexed) {
      final p = picked[i];
      try {
        files.add(OutgoingFile(path: p.path, name: choice.name, mime: choice.mime, size: File(p.path).lengthSync(), owned: p.owned));
      } catch (_) {
        continue;
      }
    }
    final draft = core.spaceOutgoing(count: files.length, voice: voice, text: text);
    if (draft == null) return null;
    final o = OutgoingMessage(
      id: draft.id, text: draft.text, files: files, at: DateTime.now().millisecondsSinceEpoch, voice: draft.voice,
      shape: shape, mentions: Mention.trimmed(mentions, text), reply: reply, thread: thread,
    );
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
    for (final i in _uploads(o).pending) {
      uploads.drop(o.files[i]);
    }
    _tell();
  }

  core.SpaceUploads _uploads(OutgoingMessage o) => core.spaceUploads(outgoing.contains(o), [for (final f in o.files) f.file != null]);

  /// Sends up each of [o]'s files not yet up, all at once, then the message itself once every one is there. A file
  /// that fails keeps its error for [retry]; nothing is sent where [o] was discarded meanwhile.
  Future<void> _push(OutgoingMessage o, ChatUploads uploads) async {
    final plan = _uploads(o);
    Future<void> send(OutgoingFile f) async {
      try {
        f.file = await uploads.uploadForChat(channel, f, byName: name, thumbMost: plan.thumbnail, moved: o.moved);
        f.error = null;
        f.waiting = null;
      } catch (e) {
        f.error = e.toString().isEmpty ? "It didn't go up." : e.toString();
      }
      if (outgoing.contains(o)) _tell();
    }

    await Future.wait([for (final i in plan.pending) send(o.files[i])]);
    if (!_uploads(o).send) return;
    if (await sendWith(id: o.id, text: o.text, files: [for (final f in o.files) f.file!], voice: o.voice, shape: o.shape, mentions: o.mentions, reply: o.reply, thread: o.thread)) {
      outgoing.remove(o);
    } else {
      o.error = putOut ?? 'Your role can\'t send messages here.';
    }
    _tell();
  }
}
