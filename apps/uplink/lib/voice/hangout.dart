import '../me/cosmetics.dart';
import 'dart:async';
import '../games/game_activity.dart';
import '../names.dart';
import 'dart:convert';
import 'dart:io';
import '../platform_info.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../files/file_kinds.dart';
import '../files/files_model.dart';
import '../chat/mentions.dart';
import 'package:uplink_crypto/crypto.dart';
import '../net/hub_carrier.dart';
import 'channels.dart' show AppHangoutStore;
import '../circles/welcome.dart' show ReadOnlyRoom;
import '../circles/blend.dart' show BlendKeys, BlendTag;
import '../circles/circle_keys.dart';
import 'roles.dart';
import 'web_roster.dart';
import 'voice.dart';
import 'voice_shape.dart';
import '../me/me.dart' show Me;
import '../me/pictures.dart';
import 'message_card.dart';
import 'package:uplink_plugin_sdk/plugin_note.dart';
import 'space_reactions.dart';
import 'space_history.dart';
import 'space_seals.dart';
import 'polls.dart';
import 'space_votes.dart';
import 'hangout_outbox.dart';
import 'initial_replay.dart';
import 'space_moderation.dart';
import '../agents/agents.dart' show AgentAttribution, AgentRevocation, AgentsManager;
import '../analytics/analytics.dart';
import '../app_seen.dart';
import '../chat/typing.dart';
import '../automod/automod.dart';
import '../automod/automod_signed.dart';
import '../stardust/tips.dart';

export 'package:uplink_plugin_sdk/plugin_note.dart';
export 'space_reactions.dart';
export 'polls.dart';
export 'space_votes.dart';

/// A hangout's chat, and its roles kept and enforced.
///
/// **Its room.** Beside the call's room each hangout has a chat room on the hub (VoiceChannel.chatRoom), sealed with
/// the same key, which anyone looking at the hangout is in, in the call or not. Everything here goes through it:
/// messages, deletions, the roster (lib/voice/roles.dart) and what moderators do.
///
/// **History.** Each device keeps the last [keep] messages it saw ([HangoutStore]); coming in, it asks for what it
/// missed and the one there with the lowest id answers, so one copy comes back, not one from each. The roster comes
/// the same way, from anyone whose is newer and checks out. The hub keeps too, sealed, what a latecomer must have (a
/// message, an edit, a deletion, a vote, the roster, the description: [_say] with keep), for one whose app was closed.
///
/// **Enforcement.** Each device does what the roster says of what it hears: a message from someone who may not write
/// is not shown, a deletion by someone who may not delete is ignored, someone muted for everyone is silenced on every
/// device ([onRoster]: lib/voice/channels.dart), someone banned is not answered at all, and a device told to leave by
/// someone above it with the right to remove people leaves.
class HangoutRoom extends ChangeNotifier {
  /// Someone not heard here at all besides the banned: put out of the circle this space is in (Voice sets it).
  bool Function(String id)? shut;

  /// Who may post here, where not everyone may: a circle's read-only space lets its owner and admins alone
  /// (lib/circles/welcome.dart). Null: everyone the roster lets. What anyone else says is dropped.
  bool Function(String id)? mayPost;

  /// Message-level posting policy (lib/agents/agents.dart): checked for both
  /// live messages (`isHistory: false`) and history entries (`isHistory: true`)
  /// so delegated agent attribution and `human` / `mixed` / `agents` space modes
  /// are enforced uniformly.
  bool Function(HangoutMessage m, {bool isHistory})? mayPostMessage;

  /// In a paid circle where posts cost (lib/circles/paid_circle.dart): this device's post with its receipt, signed as it
  /// goes; null where its balance doesn't hold one more, and it doesn't go. Null: posts go as they are.
  HangoutMessage? Function(HangoutMessage m)? stamp;

  /// Whether this device's balance holds one more post here (shown as not writable where not). Null: it does.
  bool Function()? mayPay;

  /// Whether a post heard pays its way (its receipt checked against the chain): one that doesn't isn't shown. Null:
  /// every post does.
  Future<bool> Function(HangoutMessage m)? pays;

  /// A read-only space's room on the relay, bound to its circle owner's key, where the hub itself refuses anyone but the
  /// owner and admins ([setReadOnly]); null for the space's ordinary room.
  ReadOnlyRoom? get readOnly => _readOnly;
  ReadOnlyRoom? _readOnly;

  /// The room on the relay this chat is in: its read-only one, else the space's own. Messages are kept on the device
  /// under the space's own either way, so a space made read-only keeps what was said in it.
  String get hubRoom => _readOnly?.room ?? channel.chatRoom;

  /// The room [open] joined, left by [close].
  String? _inRoom;

  /// Makes this a read-only space's chat ([ro]), or an ordinary one again (null): into the other room where it is open;
  /// the relay told of a new admin list where only that changed.
  Future<void> setReadOnly(ReadOnlyRoom? ro) async {
    if (ro == _readOnly) return;
    final moved = (ro?.room ?? channel.chatRoom) != hubRoom;
    _readOnly = ro;
    if (!opened) return;
    if (moved) {
      await close();
      await open();
    } else if (ro != null && route is ReadOnlyRoute) {
      (route as ReadOnlyRoute).anchor(ro.room, ro.grantsJson);
    }
    notifyListeners();
  }

  /// Speaks for nobody's profile: its greeting carries [name] alone, and it hands out no picture (Claude's own room,
  /// lib/circles/claude_voice.dart), never the device owner's.
  final bool bare;

  HangoutRoom({required this.channel, required VoiceRoute route, required this.name, this.username, this.signer, HangoutStore? store, this.bare = false})
      : _route = route,
        store = store ?? MemoryHangoutStore() {
    _outbox = HangoutOutbox(
      room: channel.chatRoom,
      readKey: _readRoomKey,
      writeKey: _writeRoomKey,
      sealer: () => _sealer,
      bytesOf: _bytesOf,
      needsSdkSeal: _sdkToo,
      onSealed: _sealedOwn,
      onDeliver: (what, {required keep, required reaction}) => reaction ? _sendReaction(what, signed: true) : _say(what, keep: keep, signed: true),
    );
    _moderation = SpaceModeration(
      room: channel.chatRoom,
      readPart: _automodPart,
      writePart: _keepAutomodPart,
    );
    roster = this.store.roster(channel.chatRoom) ?? Roster.first(channel.owner, kind: channel.kind);
    // A kept roster for another owner is not this space's: start from the first.
    if (roster.owner != channel.owner) roster = Roster.first(channel.owner, kind: channel.kind);
    messages = this.store.messages(channel.chatRoom);
    _aboutWords = _readAbout();
    _pinWords = _readPin();
    _loadAutomod();
    _loadVotes();
    _loadReactions();
    _loadTips();
    _outbox.loadQueues();
    _loadUsernames();
    _loadWorn();
    _loadTombs();
    _outbox.loadSigning();
    if (channel.web != null) _insideIds;
  }

  late final HangoutOutbox _outbox;
  late final SpaceModeration _moderation;

  String? _readRoomKey(String suffix) {
    final st = store;
    return st is HangoutVotesStore ? (st as HangoutVotesStore).votesOf('${channel.chatRoom}:$suffix') : null;
  }

  void _writeRoomKey(String suffix, String value) {
    final st = store;
    if (st is HangoutVotesStore) (st as HangoutVotesStore).keepVotes('${channel.chatRoom}:$suffix', value);
  }

  /// What writes this space's reactions, votes and deletions, each kept whole, where they changed in this turn: once as
  /// it ends, before anything else can happen, and not at each. Their seals are checked up to [SpaceSeals.batch] at a
  /// time and answered in one go, and each answer had all of them made into JSON and written again
  /// (test/perf_audit6_history_test.dart). What else is kept of a space comes in packets that are each a turn of
  /// their own, and is written with each.
  final Set<void Function()> _journals = {};

  void _keepSoon(void Function() write) {
    if (_journals.isEmpty) scheduleMicrotask(_flushJournals);
    _journals.add(write);
  }

  void _flushJournals() {
    final due = _journals.toList();
    _journals.clear();
    for (final write in due) {
      write();
    }
  }

  /// The most messages a device keeps of one space's chat: a month of it, as the relay keeps (relay/lib/hub.dart
  /// roomKeepFor, roomKeepFrames), where it keeps them in files (lib/voice/space_history.dart); the newest 300 where
  /// they go in the app's choices (a browser), as every device kept before.
  static int get keep => SpaceHistory.instance.on ? keepMost : keepFew;
  static const keepMost = 5000, keepFew = 300;

  /// How long a device keeps a space's messages where it keeps a month: past it, all but the newest [keepFew] go.
  static const keepFor = Duration(days: 30);

  /// The most a device asks by ([_askSync]'s ids, which go in one packet of the relay's 64 KB) and hands over to one
  /// that asks what it missed.
  static const askMost = 2000, answerMost = 1000;

  /// [all], sorted oldest first, as a device keeps them: at most [keep]; where it keeps a month, none older than
  /// [keepFor] beyond the newest [keepFew], so a quiet space still shows its last words.
  @visibleForTesting
  static List<HangoutMessage> kept(List<HangoutMessage> all, {DateTime? now}) {
    var out = all.length > keep ? all.sublist(all.length - keep) : all;
    if (keep > keepFew && out.length > keepFew) {
      final cutoff = (now ?? DateTime.now()).subtract(keepFor).millisecondsSinceEpoch;
      final firstFew = out.length - keepFew;
      var from = 0;
      while (from < firstFew && out[from].at < cutoff) {
        from++;
      }
      if (from > 0) out = out.sublist(from);
    }
    return out;
  }

  /// The space: replaced, same seed, when the circle it is in changes its kind ([updateChannel]).
  VoiceChannel channel;

  /// The way to the relay: replaced when the app moves to another relay ([useRoute]).
  VoiceRoute get route => _route;
  VoiceRoute _route;
  final HangoutStore store;

  /// What this install signs rosters with; null where it can't (it then changes nothing).
  final NetSigner? signer;

  /// The circle keys a circle's space is sealed with (GMFB-26, lib/circles/circle_keys.dart): the app's own unless a
  /// test gives its own. A space of no circle, or none here, is sealed with its seed's key alone, as before.
  /// A message was said here (sent, or heard as it came): a circle's key is made anew on its schedule only where
  /// something has been said under it (CircleKeys.noteSaid, CircleKeys.renews).
  void _noteSaid() {
    final circle = channel.circle;
    if (circle != null && !channel.blend && !channel.webOpen) circleKeys?.noteSaid(circle);
  }

  CircleKeys? get circleKeys => _circleKeys ?? CircleKeys.app;
  set circleKeys(CircleKeys? k) => _circleKeys = k;
  CircleKeys? _circleKeys;

  /// [clear] sealed for this space: under the circle's newest key held, for a circle's space. Null where a newer key
  /// of the circle is known than this device holds: never sealed under an older one, which someone put out may hold
  /// (GMFB-26 review, finding 3); the caller keeps it until the key comes.
  ///
  /// In a space open to websites ([VoiceChannel.web]), only what is said for everyone goes under the space's own key;
  /// [inside] is for the circle alone ([_inside]), under a key no page holds.
  Uint8List? _seal(List<int> clear, {bool inside = false}) {
    // A blend's chat: under the blend's key alone (lib/circles/blend.dart); null until it is here.
    if (channel.blend) return blendKeys.seal(channel.seed, channel.key, 'space', clear);
    final circle = channel.circle, k = circleKeys;
    if (circle != null && channel.web != null) {
      if (!inside) return NetCrypto.seal(channel.key, clear);
      return k == null ? NetCrypto.seal(_insideKey(circle), clear) : k.seal(circle, _insideKey(circle), 'space', clear);
    }
    return circle == null || k == null ? NetCrypto.seal(channel.key, clear) : k.seal(circle, channel.key, 'space', clear);
  }

  // --- open to websites ([VoiceChannel.webOpen])
  //
  // A page with the SDK's chat holds the space's link: its seed, never the circle's, and no circle key. What people
  // write there goes under the space's own key, as in a standalone space; the seed was made as the space was opened, so
  // the relay holds nothing older under it. All else is the circle's, sealed so a page can't open it: who each member is
  // (every member's device is in the room, whether they ever write or not: pictures, statuses, games, typing), and
  // whatever came under a circle's key, as an app from before this says everything, which is never said to a page.
  // Closed again ([VoiceChannel.web] 0), everything is the circle's, since the link is still about.
  //
  // Whoever the link reaches is a stranger with a name of their own choosing, and as many ids as they like. What the
  // circle lets everyone in it do (its files, asking its Claude, which the owner pays for) is for those who show with
  // each message that they hold the circle's key ([_proof]).

  /// The key [circle]'s own words go under in a space open to websites: from the circle's seed and the space's key
  /// together, so a circle that has no key of its own yet isn't read by a page either.
  Uint8List _insideKey(String circle) => _insideKeys['$circle|${channel.seed}'] ??= NetCrypto.hkdf(salt: NetCrypto.unhex(circle), ikm: channel.key, info: utf8.encode('ghost-circle web space v1|inside'));
  final Map<String, Uint8List> _insideKeys = {};

  /// Whether the packet [_open] last opened was the circle's own, in a space open to websites.
  bool _wasInside = false;

  /// Who has spoken here as one of the circle (a packet only a member could seal): they answer each other.
  final Set<String> _insiders = {};

  /// While a page's question is answered: what is said goes as it was asked, under the space's own key.
  bool _answeringWeb = false;

  /// What a space open to websites says to pages as well; its description, its pin and putting someone out are the
  /// circle's own, and not taken from a page ([_heard]).
  static const _webWords = {'msg', 'edit', 'del', 'vote', 'react', 'roster', 'automod', 'amok'};

  /// The ids of messages here that are the circle's alone: come or said under a circle's key. Kept (`:i`), so that no
  /// restart has one handed to a page.
  late final Set<String> _insideIds = _loadInside();

  /// What was kept; or, the first time this device sees the space open, all it holds. An opened space starts with
  /// nothing (Circles.setWeb), so whatever is here is from before: a list marked by hand, over the space's old seed.
  Set<String> _loadInside() {
    final st = store;
    final had = {for (final m in messages) m.id};
    if (st is! HangoutVotesStore) return had;
    final votes = st as HangoutVotesStore;
    try {
      if (votes.votesOf('${channel.chatRoom}:i') case final kept?) return {for (final x in jsonDecode(kept) as List) '$x'};
    } catch (_) {}
    votes.keepVotes('${channel.chatRoom}:i', jsonEncode([...had]));
    return had;
  }

  void _keepInside(Iterable<String> ids) {
    final more = [for (final id in ids) if (!_insideIds.contains(id)) id];
    if (more.isEmpty) return;
    _insideIds.addAll(more);
    while (_insideIds.length > keep * 2) {
      _insideIds.remove(_insideIds.first);
    }
    final st = store;
    if (st is HangoutVotesStore) (st as HangoutVotesStore).keepVotes('${channel.chatRoom}:i', jsonEncode([..._insideIds]));
  }

  /// Whether [what] is for the circle alone, in a space that is or was open to websites: all of it once closed; while
  /// open, all but what is written there, and what says how the space is run. What answers one of the circle's own
  /// messages carries its words or names it, so it stays inside as well.
  bool _circlesOwn(Map<String, Object?> what) {
    if (channel.web == null || channel.circle == null) return false;
    if (!channel.webOpen || !_webWords.contains(what['t'])) return true;
    final reply = what['rp'], approval = what['t'] == 'amok' ? what['a'] : null;
    return {what['id'], what['p'], what['th'], if (reply is Map) reply['id'], if (approval is Map) approval['m']}.any(_insideIds.contains);
  }

  bool _inside(Map<String, Object?> what) {
    final own = !_answeringWeb && _circlesOwn(what);
    if (own && what['t'] == 'msg') _keepInside(['${what['id']}']);
    return own;
  }

  /// What shows the message [id] of this device's comes from someone in the circle (`im`): its id and writer, sealed
  /// under the circle's newest key. No page has one, nor anyone put out, who keeps the circle's seed and may come back
  /// by the space's link under another id. Null outside a space open to websites, or without the key.
  String? _proof(String id) {
    final circle = channel.circle, k = circleKeys;
    if (circle == null || !channel.webOpen) return null;
    final what = utf8.encode('$id|$me'), base = _insideKey(circle);
    final sealed = k == null ? NetCrypto.seal(base, what) : k.seal(circle, base, 'web member', what);
    return sealed == null ? null : base64Encode(sealed);
  }

  /// Whether [im] is the [_proof] of [from]'s message [id], under the circle's key now or the one before for the moments
  /// after a change ([CircleKeys.stale]); [unknown] where this device has not got that key yet.
  ({bool good, bool unknown}) _proves(Object? im, String id, String from) {
    final circle = channel.circle, k = circleKeys;
    if (circle == null || im is! String || im.length > 600) return (good: false, unknown: false);
    try {
      final b = base64Decode(im), base = _insideKey(circle);
      final o = k == null ? (clear: NetCrypto.open(base, b), unknown: false, stale: false) : k.open(circle, base, 'web member', b);
      final clear = o.clear;
      return (good: clear != null && !o.stale && utf8.decode(clear) == '$id|$from', unknown: clear == null && o.unknown);
    } catch (_) {
      return (good: false, unknown: false);
    }
  }

  /// The ids of messages here whose writer showed they are in the circle ([_proves]), as they came or as another of the
  /// circle handed them on. Kept (`:p`): the key they showed it with changes.
  late final Set<String> _proved = {
    for (final x in _votesKept('p') ?? const []) '$x',
  };

  List? _votesKept(String part) {
    final st = store;
    try {
      if (st is HangoutVotesStore) return jsonDecode((st as HangoutVotesStore).votesOf('${channel.chatRoom}:$part') ?? 'null') as List?;
    } catch (_) {}
    return null;
  }

  void _keepProved(Iterable<String> ids) {
    final more = [for (final id in ids) if (!_proved.contains(id)) id];
    if (more.isEmpty) return;
    _proved.addAll(more);
    while (_proved.length > keep * 2) {
      _proved.remove(_proved.first);
    }
    final st = store;
    if (st is HangoutVotesStore) (st as HangoutVotesStore).keepVotes('${channel.chatRoom}:p', jsonEncode([..._proved]));
  }

  /// Whether [m] is from someone in the circle: always, but in a space open to websites, where it may be a page's.
  bool fromCircle(HangoutMessage m) => channel.web == null || m.from == me || _proved.contains(m.id) || _insideIds.contains(m.id);

  /// Whether [m] is the circle's alone, in a space open to websites: not for a page, nor what is said from it.
  bool circleOnly(HangoutMessage m) => channel.web != null && _insideIds.contains(m.id);

  /// Has what answers the message [id] here stay the circle's, for a connection of its own that may not have heard how
  /// it came (Claude's: lib/circles/claude_voice.dart).
  void keepForCircle(String id) {
    if (channel.web != null) _keepInside([id]);
  }

  /// Whether this device's person has written here where pages read it: only then are they named to one.
  bool get _spokeOnWeb => channel.webOpen && messages.any((m) => samePerson(m.from, me) && !_insideIds.contains(m.id));

  /// Says who this is to the pages here, once their person has written: the name their messages carry, and no more.
  void _hiWeb({String? to}) {
    if (!opened || !_spokeOnWeb) return;
    _answeringWeb = true;
    try {
      _say({'t': 'hi', 'n': name, 'a': false}, to: to);
    } finally {
      _answeringWeb = false;
    }
  }

  /// The roster pages go by here (lib/voice/web_roster.dart), and when this device last said it.
  WebRoster? _webRoster;
  int _webSaidAt = 0;
  bool _webLoaded = false, _mirroring = false, _mirrorAgain = false;

  @visibleForTesting
  WebRoster? get webRoster => _webRoster;

  /// How long before it and the automod's rules are said again: well inside the month the relay keeps.
  static const webAgainEvery = Duration(days: 20);

  void _loadWebRoster() {
    if (_webLoaded) return;
    _webLoaded = true;
    final st = store;
    if (st is! HangoutVotesStore) return;
    try {
      final j = jsonDecode((st as HangoutVotesStore).votesOf('${channel.chatRoom}:w') ?? '{}') as Map;
      _webRoster = WebRoster.read(j['r'], owner: channel.owner, room: channel.chatRoom);
      _webSaidAt = j['at'] is int ? j['at'] as int : 0;
    } catch (_) {}
  }

  void _takeWebRoster(WebRoster r, {bool said = false}) {
    _webRoster = r;
    if (said) _webSaidAt = DateTime.now().millisecondsSinceEpoch;
    final st = store;
    if (st is HangoutVotesStore) (st as HangoutVotesStore).keepVotes('${channel.chatRoom}:w', jsonEncode({'r': r.json, 'at': _webSaidAt}));
  }

  void _heardWebRoster(Object? j) {
    _loadWebRoster();
    final r = WebRoster.read(j, owner: channel.owner, room: channel.chatRoom);
    if (r != null && r.replaces(_webRoster, owner: channel.owner)) _takeWebRoster(r);
  }

  /// What the circle says of this space, said in it in the words a page checks (lib/voice/web_roster.dart): who runs it,
  /// whoever it put out, and its automod's [rules]. By the owner's device; a ban by the admin whose list this is
  /// ([changedBy]) too, so it holds on pages with no owner about. Only where something changed, or once in
  /// [webAgainEvery], so the relay always has it for who comes.
  Future<void> mirrorToWeb({required Set<String> admins, required Set<String> moderators, required Set<String> removed, required AutomodRules rules, String changedBy = ''}) async {
    final s = signer;
    if (!channel.webOpen || s == null || !_in) return;
    // An id that isn't one would have a page refuse the whole roster, and every ban with it.
    Set<String> ids(Set<String> from) => {for (final id in from) if (WebRoster.isId(id)) id};
    admins = ids(admins);
    moderators = ids(moderators);
    removed = ids(removed);
    if (_mirroring) {
      _mirrorAgain = true;
      return;
    }
    _mirroring = true;
    _loadWebRoster();
    try {
      final held = _webRoster, owns = roster.isOwner(me);
      final old = DateTime.now().millisecondsSinceEpoch - _webSaidAt > webAgainEvery.inMilliseconds;
      WebRoster? next;
      if (owns && !(held?.says(admins: admins, moderators: moderators, removed: removed) ?? false)) {
        next = await WebRoster.byOwner(s, owner: channel.owner, room: channel.chatRoom, held: held, admins: admins, moderators: moderators, removed: removed, roles: Role.defaultsFor(channel.kind));
      } else if (!owns && changedBy == me && held != null && !(removed.length == held.banned.length && removed.containsAll(held.banned))) {
        next = await held.withBans(s, removed);
      } else if (old && held != null && (owns || held.manages(me))) {
        next = held;
      }
      if (!channel.webOpen || !_in) return;
      if (next != null) {
        _takeWebRoster(next, said: true);
        _say({'t': 'roster', 'r': next.json}, keep: true);
      }
      if (!owns) return;
      final am = _moderation.ownAutomod;
      if (jsonEncode((am?.rules ?? AutomodRules.defaults).toJson()) != jsonEncode(rules.toJson())) {
        await _publishAutomod(rules);
      } else if (old && am != null) {
        _say({'t': 'automod', 'a': am.toJson()}, keep: true);
      }
    } finally {
      _mirroring = false;
      if (_mirrorAgain) {
        _mirrorAgain = false;
        onMirror?.call();
      }
    }
  }

  /// Asks for [mirrorToWeb] again: what it was to say changed while it was saying it.
  void Function()? onMirror;

  /// Whether [by] may take [target]'s message away for being one of the circle's own moderators, in a space open to
  /// websites, where anyone may write.
  bool _webMod(String by, String target) => channel.webOpen && (moderates?.call(by) ?? false) && !(moderates?.call(target) ?? false) && !roster.isOwner(target);

  /// The blend keys a blend's chat is sealed under (lib/circles/blend.dart): the app's own unless a test gives its own.
  BlendKeys get blendKeys => _blendKeys ?? BlendKeys.app;
  set blendKeys(BlendKeys k) => _blendKeys = k;
  BlendKeys? _blendKeys;

  /// Whether the packet [_open] last opened came sealed with the seed's key alone, in a blend: only the blend's own
  /// words are taken so ([blendWords]), since a circle taken out of the blend still holds the seed.
  bool _plain = false;

  /// What a blend says sealed with the seed's key alone: its list, a circle saying it came or went, and asking for the
  /// list (lib/circles/blends.dart). Each is checked by its signature or its circle's secret, not by the seal.
  static const blendWords = {'blend', 'blend?', 'blend-hi', 'blend-bye'};

  /// Told each time this device is in the room: opened, or back after the relay dropped.
  void Function()? onOpened;

  /// Told of the blend's own words heard here ([blendWords]), with who said them.
  void Function(String from, Map<String, dynamic> said)? onBlend;

  /// Told when something here waits for the blend's key, or came under one this device lacks: the list is asked for.
  void Function()? onBlendKeyMissing;

  /// The circle this device speaks from in a blend, for its messages and greeting; null where it is none.
  BlendTag? Function()? blendTag;

  /// Whether [by] may moderate [target] in a blend, beyond what the roster says: the host circle's moderators anyone,
  /// a guest circle's its own people (lib/circles/blends.dart). [tag] is the circle [target] speaks from, as said.
  bool Function(String by, String target, BlendTag? tag)? mayModerate;

  /// Whether this device's circle was taken out of the blend, or the blend ended (lib/circles/blends.dart outOf).
  bool Function()? blendOut;

  /// Whether this is a blend this device's circle is no longer in: it holds the keys of before, under which whatever it
  /// said would look sent here and reach nobody (those still in take nothing under an old key), so nothing is said, and
  /// the screen says the circle is out.
  bool get outOfBlend => channel.blend && (blendOut?.call() ?? false);

  /// The circle each person here speaks from in a blend, as their messages and greetings say, by id.
  final Map<String, BlendTag> blendTags = {};

  bool _blendMod(String by, String target) => channel.blend && (mayModerate?.call(by, target, blendTags[target]) ?? false);

  /// Says [what] to the room sealed with the seed's key alone: a blend's own words ([blendWords]), which a device
  /// without the blend's key has to read.
  void sayPlain(Map<String, Object?> what, {bool keep = false}) {
    if (!opened) return;
    try {
      final sealed = NetCrypto.seal(channel.key, utf8.encode(jsonEncode(what)));
      final r = route;
      if (keep && r is HubVoiceRoute) {
        r.sendKept(_inRoom ?? hubRoom, sealed);
      } else {
        r.send(_inRoom ?? hubRoom, sealed);
      }
    } catch (_) {}
  }

  /// [bytes] opened for this space: under an epoch of the circle's key, or the seed's key. One under a key this device
  /// lacks is kept, opened again when the key comes, and the key asked for (finding 4).
  Uint8List? _open(Uint8List bytes, String from, {bool reaction = false}) {
    _plain = false;
    _wasInside = false;
    if (channel.blend) {
      final o = blendKeys.open(channel.seed, channel.key, 'space', bytes);
      if (o.stale) return null;
      if (o.clear == null && o.unknown) {
        final first = _outbox.holdUnread(from: from, bytes: bytes, reaction: reaction);
        onBlendKeyMissing?.call();
        // The screen says it waits ([waitingForKey]).
        if (first) notifyListeners();
      }
      _plain = o.plain;
      return o.clear;
    }
    final circle = channel.circle, k = circleKeys;
    final web = circle != null && channel.web != null;
    if (web) {
      // Under the space's own key: a page's words, or what was written for them; nothing once it is closed.
      final said = NetCrypto.open(channel.key, bytes);
      if (said != null) return channel.webOpen ? said : null;
      final own = k == null ? NetCrypto.open(_insideKey(circle), bytes) : null;
      if (own != null) {
        _wasInside = true;
        _insiders.add(from);
        return own;
      }
    }
    if (circle == null || k == null) return NetCrypto.open(channel.key, bytes);
    var o = k.open(circle, channel.key, 'space', bytes);
    // The circle's own words there; what opened above is an app's from before this, which seals all it says so.
    if (web && o.clear == null) o = k.open(circle, _insideKey(circle), 'space', bytes);
    if (web && o.clear != null && !o.stale) {
      _wasInside = true;
      _insiders.add(from);
    }
    // Under a key older than the circle's newest, past the moments after the change: it may be from someone put out,
    // who holds the seed and every key before (GMFB-26). What members said before is answered again under the newest
    // key when this device asks for what it missed.
    if (o.stale) return null;
    if (o.clear == null && o.unknown) {
      final first = _outbox.holdUnread(from: from, bytes: bytes, reaction: reaction);
      k.missing(circle);
      if (first) notifyListeners();
    }
    return o.clear;
  }

  /// The most kept to be said while waiting for a key: past it the oldest goes.
  static const mostUnsaid = HangoutOutbox.mostUnsaid;

  /// The most kept to go while disconnected: past it the oldest goes.
  static const mostUnsent = HangoutOutbox.mostUnsent;

  void _notSent(Map<String, Object?> what, {bool reaction = false}) => _outbox.holdUnsent(what, reaction: reaction);

  Timer? _retryKept;
  int _sendFailures = 0;
  final _sendingKept = Set<Map<String, Object?>>.identity();

  Future<void> _sendConfirmed(HubCarrier hub, String room, Map<String, Object?> what, Uint8List sealed) async {
    if (!_sendingKept.add(what)) return;
    var ok = false;
    try {
      ok = await hub.keepRoom(room, sealed, within: const Duration(seconds: 10));
    } catch (_) {
      // The outbox will retry when the room is reachable.
    } finally {
      _sendingKept.remove(what);
    }
    if (_closedForPay) return;
    if (ok) {
      _outbox.confirmed(what);
      _sendFailures = 0;
    } else if (_retryKept == null && opened && reached) {
      final wait = 3 << math.min(6, _sendFailures++);
      _retryKept = Timer(Duration(seconds: wait + math.Random().nextInt(wait)), () {
        _retryKept = null;
        if (opened && reached) _sendUnsent();
      });
    }
  }

  void _sendUnsent() {
    for (final what in _outbox.awaiting) {
      if (!_sendingKept.contains(what)) _say(what, keep: true, signed: true, retry: true);
    }
    for (final w in _outbox.takeUnsent()) {
      w.reaction ? _sendReaction(w.what) : _say(w.what, keep: true);
    }
  }

  /// How many of what was said here wait to go, for a test: those being signed first among them, since
  /// what is said while the relay can't be reached is found so only once it is signed and tried (the live suite's
  /// "written by Sam offline", counted the moment it was written).
  @visibleForTesting
  int get unsent => _outbox.unsentCount;

  /// Queues [what] until the circle's key comes.
  void _wait(Map<String, Object?> what, {bool keep = false, bool reaction = false}) {
    _outbox.holdUnsaid(what, keep: keep, reaction: reaction);
    final circle = channel.circle;
    if (channel.blend) {
      onBlendKeyMissing?.call();
    } else if (circle != null) {
      circleKeys?.missing(circle);
    }
    notifyListeners();
  }

  /// Whether what is said here waits for the circle's new key: the screen says so.
  bool get waitingForKey => !outOfBlend && (_outbox.hasUnsaid || (channel.blend ? !blendKeys.has(channel.seed) : (channel.circle != null && !channel.webOpen && (circleKeys?.lacking(channel.circle!) ?? false))));

  /// The circle's key came: what waited is said, and what couldn't be read is read.
  void _keyCame() {
    final circle = channel.circle, k = circleKeys;
    // With no circle keys (switched off, or a space of no circle), what a build with them on left waiting goes now,
    // under the seed's key, rather than wait for a key that never comes (third review, item 4).
    if (channel.blend ? !blendKeys.has(channel.seed) : (circle != null && k != null && k.lacking(circle))) return;
    for (final w in _outbox.takeUnsaid()) {
      w.reaction ? _sendReaction(w.what) : _say(w.what, keep: w.keep);
    }
    if (opened && reached && _outbox.awaiting.isNotEmpty) _sendUnsent();
    for (final u in _outbox.takeUnread()) {
      u.reaction ? _heardReaction(u.from, u.bytes) : _heard(u.from, u.bytes);
    }
    notifyListeners();
  }
  /// Everything the room says but its words: who is here and what they say of themselves, the roles, the description,
  /// the pin, what the automod holds, the keys. Not a message, an edit, a deletion, a vote, a reaction or a file on its
  /// way, of which a busy space has several a second; but told too where a message changes who is known to write here.
  /// For what draws the people or the rules and no message (the members, the composer); whatever draws the words listens
  /// to the room itself, which tells both (docs/performance-audit-2.md, finding 2).
  Listenable get shape => _shape;
  final _RoomShape _shape = _RoomShape();

  /// Told where a message of this person's own came or went, from whichever of their devices: slow mode's wait goes by
  /// the newest of them (lib/ui/hangout_screen.dart), and nothing else of [shape] does.
  Listenable get ownSaid => _ownSaid;
  final _RoomShape _ownSaid = _RoomShape();

  /// How many times the room has told what any message in it may be drawn with (the roles, the rules, what someone goes by
  /// or wears): what is the same for a chat's rows while this is, but for the messages that are new or other than they
  /// were, and those [changesOf] counts (lib/ui/hangout_screen.dart).
  int get changes => _changes;
  int _changes = 0;

  /// What a reaction to the message [id], a vote in it or a tip on it moves on: what is that message's own news, which
  /// every other row is the same for.
  int changesOf(String id) => _changesOf[id] ?? 0;
  final Map<String, int> _changesOf = {};
  int _touched = 0;

  @override
  void notifyListeners() {
    _changes++;
    super.notifyListeners();
    _shape.say();
  }

  /// The words changed and nothing else ([shape] isn't told). [came]: nothing that stays as it was is drawn otherwise
  /// ([changes]): a message came, or is a new one in its place (an edit, its seal), or one goes up or is up. [on]: what
  /// changed stands on these messages alone ([changesOf]).
  void _said({bool came = false, Iterable<String> on = const []}) {
    if (on.isNotEmpty) {
      for (final id in on) {
        _changesOf[id] = ++_touched;
      }
      // No more of them than there can be messages here, and those long gone: every row is drawn once instead.
      if (_changesOf.length > keep * 2) {
        _changesOf.clear();
        _changes++;
      }
    } else if (!came) {
      _changes++;
    }
    super.notifyListeners();
  }

  /// Who is here changed, and nothing a message is drawn with ([changes]).
  void _peopleSaid() {
    super.notifyListeners();
    _shape.say();
  }

  String name;
  String? username;

  late Roster roster;
  late List<HangoutMessage> _messages;
  List<HangoutMessage> get messages => _messages;
  set messages(List<HangoutMessage> value) {
    _messages = value;
    _timeline = null;
    _gatheringPolls = null;
    _threads = null;
    _indexed = false;
  }

  List<HangoutMessage>? _timeline;
  List<HangoutMessage>? _gatheringPolls;
  bool _indexed = false;
  bool _ordered = false;
  Map<String, ({int count, HangoutMessage last})>? _threads;
  final _messageIds = <String>{};
  final _senderCounts = <String, int>{};

  static int _compareMessages(HangoutMessage a, HangoutMessage b) =>
      a.at != b.at ? a.at.compareTo(b.at) : a.id.compareTo(b.id);

  void _countMessage(HangoutMessage m) {
    _messageIds.add(m.id);
    _senderCounts[m.from] = (_senderCounts[m.from] ?? 0) + 1;
  }

  void _indexMessages() {
    if (_indexed) return;
    _messageIds.clear();
    _senderCounts.clear();
    messages.forEach(_countMessage);
    _ordered = true;
    for (var i = 1; i < messages.length; i++) {
      if (_compareMessages(messages[i - 1], messages[i]) > 0) {
        _ordered = false;
        break;
      }
    }
    _indexed = true;
  }

  /// Who is in the chat room now, with what they said of themselves.
  final Map<String, HangoutPerson> present = {};

  /// The username each install here has said it goes by, kept after it leaves: one person's phone and paired computer
  /// are two installs here under one username.
  final Map<String, String> usernames = {};

  /// The most usernames kept of one space, the newest heard last.
  static const usernamesKept = 500;

  /// Takes [username] as what [from] goes by, and keeps it for the next visit: a card opened on someone who is not in
  /// the space just now knew no username, so it offered no friend request. Kept with the polls' votes, under a key of
  /// its own.
  void _heardUsername(String from, String username) {
    if (usernames[from] == username) return;
    usernames.remove(from);
    usernames[from] = username;
    while (usernames.length > usernamesKept) {
      usernames.remove(usernames.keys.first);
    }
    final s = store;
    if (s is HangoutVotesStore) (s as HangoutVotesStore).keepVotes('${channel.chatRoom}:n', jsonEncode(usernames));
  }

  void _loadUsernames() {
    final s = store;
    if (s is! HangoutVotesStore) return;
    try {
      final kept = jsonDecode((s as HangoutVotesStore).votesOf('${channel.chatRoom}:n') ?? '{}');
      if (kept is Map) usernames.addAll({for (final e in kept.entries) if (e.value is String && (e.value as String).isNotEmpty) '${e.key}': e.value as String});
    } catch (_) {}
  }

  /// What each install here last said its profile wears, kept after it leaves. Their
  /// decorations were drawn only from the greeting of someone in the space just now, so whoever had left, or was in
  /// another of the circle's spaces, showed none: their nameplate over their lines, the frame round their face, their
  /// card. Kept with the usernames, under a key of its own; nothing kept for someone who wears nothing.
  final Map<String, Cosmetics> worn = {};

  /// What [id] wears, as far as this space knows: their last greeting heard here, now or before. [worn] has each
  /// greeting as it comes, so it goes first: someone the relay says came is present before their greeting is heard,
  /// wearing nothing yet.
  Cosmetics wornBy(String id) => worn[id] ?? present[id]?.cosmetics ?? Cosmetics.none;

  void _heardWorn(String from, Cosmetics c) {
    final was = worn[from];
    if (was == c || (was == null && c.isEmpty)) return;
    worn.remove(from);
    if (!c.isEmpty) worn[from] = c;
    while (worn.length > usernamesKept) {
      worn.remove(worn.keys.first);
    }
    final s = store;
    if (s is HangoutVotesStore) (s as HangoutVotesStore).keepVotes('${channel.chatRoom}:cx', jsonEncode({for (final e in worn.entries) e.key: e.value.toJson()}));
  }

  void _loadWorn() {
    final s = store;
    if (s is! HangoutVotesStore) return;
    try {
      final kept = jsonDecode((s as HangoutVotesStore).votesOf('${channel.chatRoom}:cx') ?? '{}');
      if (kept is! Map) return;
      for (final e in kept.entries) {
        final c = Cosmetics.fromJson(e.value);
        if (c != null && !c.isEmpty) worn['${e.key}'] = c;
      }
    } catch (_) {}
  }

  /// Whether [m] mentions the person on this device: this install, or another install of theirs (their phone, their
  /// computer), known by saying the same username as this one does.
  bool mentionsMe(HangoutMessage m) {
    if (m.mentions.isEmpty || m.from == me) return false;
    final mine = username;
    // Written by another install of this person's: not a mention to be told of.
    if (mine != null && mine.isNotEmpty && usernames[m.from] == mine) return false;
    return m.mentions.any((x) => x.id == me || (mine != null && mine.isNotEmpty && usernames[x.id] == mine));
  }

  /// Set when someone with the right to told this device to leave, or it was banned: why.
  String? putOut;
  bool opened = false;

  // A join can finish after this room has moved to a different route.
  int _opening = 0;
  bool _historyReady = false;
  InitialReplay? _firstHistory;

  /// Only the first uncached history. Reconnecting, deleting the last
  /// message and reopening an empty chat must not cover it up again.
  bool get receivingHistory => opened && !_dropped && putOut == null && !outOfBlend && !_historyReady;
  bool get loadingHistory => receivingHistory ||
      (opened && !_dropped && putOut == null && messages.isEmpty && waitingForKey);

  bool get historyUnavailable => opened && _dropped && messages.isEmpty;

  InitialReplay _beginHistory() {
    _historyReady = false;
    return _firstHistory = InitialReplay(() {
      _historyReady = true;
      _firstHistory = null;
      // The member list also depends on who wrote in the first batch.
      notifyListeners();
    });
  }

  void _joinedForHistory() {
    if (!_historyReady && _firstHistory == null) _beginHistory().start();
  }

  final _processing = <Future<void>>{};
  bool _failedReplay = false;

  Future<void> _persistHistory() async {
    while (_processing.isNotEmpty) {
      await Future.wait(_processing.toList());
    }
    if (_failedReplay) throw StateError('Incomplete history');
    _flushJournals();
    await SpaceHistory.instance.checkpoint(channel.chatRoom);
  }

  void _duringReplay(Future<void> task) {
    final processing = _firstHistory?.track(task) ?? task;
    _processing.add(processing);
    unawaited(processing.catchError((Object _) {
      _failedReplay = true;
    }).whenComplete(() => _processing.remove(processing)));
  }

  /// What is here is shown, whatever is still to come; true where it was waited for until now ([receivingHistory]).
  bool _showHistory() {
    final waited = receivingHistory;
    _firstHistory?.cancel();
    _firstHistory = null;
    _historyReady = true;
    return waited;
  }

  Future<List<String>> _joinChat(String at) {
    final ro = _readOnly;
    final r = route;
    if (r is HubVoiceRoute) {
      r.hub.localReplay[at] = _persistHistory;
      final seed = channel.circle;
      if (seed != null && !channel.blend && RegExp(r'^[0-9a-f]{64}$').hasMatch(seed)) {
        final parent = NetCrypto.hex(NetCrypto.derive(NetCrypto.unhex(seed), 'circle room').sublist(0, 16));
        r.hub.circleClaims[at] = NetCrypto.hex(NetCrypto.sha256(utf8.encode(parent)));
      }
    }
    if (ro != null && r is ReadOnlyRoute) return (r as ReadOnlyRoute).joinReadOnly(at, channel.chatToken, ro.join);
    return r.join(at, channel.chatToken);
  }

  /// Developer refresh. Clear derived caches and the relay cursor, keeping
  /// the durable record for deduplication, local sends and older history.
  /// Repeating a join doesn't leave the room or interrupt a call.
  Future<bool> resyncHistory() async {
    if (!reached || !opened || loadingHistory || putOut != null || outOfBlend) return false;
    _timeline = null;
    _threads = null;
    _indexed = false;
    final at = hubRoom;
    final replay = _beginHistory();
    notifyListeners();
    return replay.refresh(() async {
      if (route is HubVoiceRoute) (route as HubVoiceRoute).askAllKept(at);
      await _joinChat(at);
      if (_firstHistory == replay) _askSync();
    });
  }

  /// Told when the roster changes, to do what it says in the call (who is heard, who is seen).
  void Function(Roster roster)? onRoster;

  /// Told of the messages the chat takes in that it did not have, sent here or heard (a mention's notification:
  /// lib/voice/mention_alerts.dart).
  void Function(List<HangoutMessage> fresh)? onFresh;

  /// Told of the words between an SMS space's texting phone and its members' phones, each a map whose `t` is `sms?`
  /// or `sms#` (lib/circles/sms_space.dart): said to one device alone, never kept, ignored by an older build.
  void Function(String from, Map<String, dynamic> said)? onSignal;

  /// Says [what] to the chat room, for [onSignal]'s words: with `to`, to that one person's devices alone.
  void signal(Map<String, Object?> what) => _say(what);

  /// Tells the room this device is typing ([on]) or stopped (lib/chat/typing.dart): passed on by the relay, never kept,
  /// passed over by a build from before it.
  void sayTyping(bool on) => _say({'t': 'typing', 'on': on});

  /// This room's chat, as lib/chat/typing.dart keys it.
  String get typingChat => Typing.roomChat(hubRoom);

  final List<StreamSubscription<Object?>> _subs = [];

  String get me => route.me;

  /// Whether this device's person may do [p] here, by the roster.
  bool can(Perm p) => roster.can(me, p);

  /// Joins the chat room on the hub, says who this is, and asks those here for what was missed (messages since the
  /// newest held, a newer roster, a newer description). Does nothing where already open.
  Future<void> open() async {
    if (opened) return;
    opened = true;
    final opening = ++_opening;
    _dropped = false;
    if (messages.isNotEmpty) _historyReady = true;
    putOut = roster.banned.contains(me) ? 'You were banned from this space.' : null;
    final at = _inRoom = hubRoom;
    final circle = channel.circle, keys = circleKeys;
    if (circle != null && keys != null) _subs.add(keys.taken.where((s) => s == circle).listen((_) => _keyCame()));
    _subs.add(blendKeys.taken.where((s) => s == channel.seed).listen((_) => _keyCame()));
    if (channel.blend) _subs.add(blendKeys.replaced.where((s) => s == channel.seed).listen((_) => _keySettled()));
    _subs.add(route.packets.where((p) => p.room == at).listen((p) => _heard(p.from, p.bytes)));
    _subs.add(route.events.where((e) => e.room == at).listen(_event));
    // Reactions as packets of their own (relay/lib/hub.dart toRoomReaction): nothing else is taken from one.
    if (route is ReactionRoute) _subs.add((route as ReactionRoute).reactionPackets.where((p) => p.room == at).listen((p) => _heardReaction(p.from, p.bytes)));
    // Holding nothing of it (new here, or its file gone): handed all the relay keeps of it, not only what came since this
    // device last joined.
    if (messages.isEmpty && route is HubVoiceRoute) (route as HubVoiceRoute).askAllKept(at);
    final List<String> there;
    try {
      there = await _joinChat(at);
    } catch (_) {
      // Not in yet (the relay server slow to answer): in as soon as it is, when [_event] hears who is here.
      if (!opened || opening != _opening) return;
      _dropped = true;
      notifyListeners();
      return;
    }
    if (!opened || opening != _opening) return;
    _dropped = false;
    _in = true;
    _joinedForHistory();
    for (final id in there) {
      present[id] = present[id] ?? HangoutPerson(id, heard: false);
    }
    onOpened?.call();
    _hi(ask: true);
    _askSync();
    // What waited from before a restart goes now, where the key is here, and what the relay couldn't take before.
    if (_outbox.hasUnsaid) _keyCame();
    _sendUnsent();
    if (channel.blend) _keySettled();
    notifyListeners();
  }

  /// The most of this device's own messages said again once a blend's key is settled ([_keySettled]), newest first.
  static const resaidMost = 100;

  /// A blend's key replaced by the one the host's record names (BlendKeys.take's settle): what this device said under
  /// the one it had reached nobody, and what the others said under the right one never opened here. Its own messages of
  /// the relay's month go again (taken once each by their id), and what was missed is asked for.
  void _keySettled() {
    if (!_in || !blendKeys.settled(channel.seed)) return;
    final since = DateTime.now().subtract(const Duration(days: 30)).millisecondsSinceEpoch;
    final mine = [for (final m in messages) if (m.from == me && m.at >= since) m];
    for (final m in mine.length > resaidMost ? mine.sublist(mine.length - resaidMost) : mine) {
      // Its seals with it where they hold whole; none where its edit came unsigned (a seal that can't be checked would
      // have it dropped).
      _say({'t': 'msg', ...(m.handable ? m : m.copyWith(unsealed: true)).toJson()}, keep: true);
    }
    _askSync();
  }

  /// The app moved to another relay (Channels' route followed it): this chat on the new one, in its room there where it
  /// was open. Before, a chat
  /// made before the move kept the route over the relay left behind, whose connection had stopped, so after moving
  /// relays (by hand, or the fastest relay chosen 8 s after start) nothing was sent from it or heard in it until the
  /// app was started again, while circles, which follow the route, showed everyone come.
  Future<void> useRoute(VoiceRoute r) async {
    if (identical(r, _route)) return;
    final was = opened;
    if (was) await close();
    _route = r;
    if (was) await open();
  }

  /// Leaves the chat room. What is held (messages, roster) stays, for the list and the next [open].
  Future<void> close() async {
    // Another room over the same store reads them as it is made.
    _flushJournals();
    if (!opened) return;
    // The answers begun are said to the end while this device is still in the room.
    _nextAnswer?.cancel();
    _nextAnswer = null;
    for (final a in [..._answering]) {
      while (_mayGoOn(a) && _sayMore(a)) {}
    }
    _answering.clear();
    opened = false;
    _retryKept?.cancel();
    _retryKept = null;
    _firstHistory?.cancel();
    _firstHistory = null;
    _in = false;
    route.leave(_inRoom ?? hubRoom);
    _inRoom = null;
    // Taken out first: an open() while these are cancelled starts a list of its own.
    final subs = [..._subs];
    _subs.clear();
    for (final s in subs) {
      await s.cancel();
    }
    present.clear();
    if (!_closedForPay) notifyListeners();
  }

  /// Said again when this device goes in or out of the call, or its name changes.
  void sayMe({bool? inVoice}) {
    if (inVoice != null) _inVoice = inVoice;
    _hi();
  }

  /// This device is in the space's call now: said in its 'hi' (`a`).
  bool _inVoice = false;

  /// The song this device plays to the space's call as its DJ (lib/voice/spotify.dart), said in its 'hi' (`mp`) so the
  /// circle's list shows it to whoever is not in the call; '' for none. Said again only as it changes.
  String _music = '';
  void sayMusic(String song) {
    final cut = String.fromCharCodes(song.runes.take(HangoutPerson.musicMost));
    if (cut == _music) return;
    _music = cut;
    _hi();
  }

  /// What this device shows the space's call, said in its 'hi' (`pv`: 'c' its camera, 's' its screen) while it is in
  /// the call, so the circle's list marks it for whoever is not in the call (GMFB-66: "show what users are streaming
  /// and or sharing video"); '' for neither. Said again only as it changes. A build from before reads no `pv`.
  String _picture = '';
  void sayPicture({required bool camera, required bool screen}) {
    final now = screen ? 's' : (camera ? 'c' : '');
    if (now == _picture) return;
    _picture = now;
    _hi();
  }

  /// The song someone in the call plays to it, as they last said; null for none.
  String? get musicInCall {
    for (final p in present.values) {
      if (p.inVoice && p.music.isNotEmpty) return p.music;
    }
    return null;
  }

  /// Says who this is. [ask]: on coming in, those here answer with theirs. The relay tells the room someone came only
  /// with their first device, so a person's second device (one identity on a phone and its computer) was greeted by
  /// nobody and saw those here without their names until they spoke.
  void _hi({bool ask = false, String? to}) {
    // One that speaks for nobody's profile (Claude's own, lib/circles/claude_voice.dart): its name alone, never the
    // picture, look, status or game of whoever's device it runs on.
    if (bare) return _say({'t': 'hi', 'n': name, if (username != null) 'u': username, 'a': false, if (ask) 'q': true, if (channel.blend) 'cb': ?blendTag?.call()?.toJson()}, to: to);
    final me = Me.instance;
    _say({'t': 'hi', 'n': name, if (username != null) 'u': username, 'a': _inVoice, if (_inVoice && _music.isNotEmpty) 'mp': _music, if (_inVoice && _picture.isNotEmpty) 'pv': _picture, if (ask) 'q': true, if (me.status.isNotEmpty) 'st': me.status, if (me.picture.isNotEmpty) 'ph': ProfilePictures.ownHashOf(me.picture), if (GamePresence.instance.forSpaces != null) 'ga': GamePresence.instance.forSpaces!.toJson(), if (!me.cosmetics.isEmpty) 'cx': me.cosmetics.toJson(), if (channel.blend) 'cb': ?blendTag?.call()?.toJson()}, to: to);
  }

  /// Pictures asked for and not yet answered, by whose: one asking at a time for each person.
  final Map<String, Completer<String?>> _askedPictures = {};

  /// [id]'s profile picture: the one kept here where it is theirs now, else asked of them (`pic?`, answered `pic` by
  /// the person alone); null where they have none, or no answer comes within a few seconds.
  Future<String?> pictureOf(String id) async {
    final hash = present[id]?.pictureHash ?? '';
    // Here and saying no picture: none, whatever was kept from before (they took theirs away).
    if (present.containsKey(id) && hash.isEmpty) return null;
    final kept = ProfilePictures.instance.of(id, hash: hash.isEmpty ? null : hash);
    if (kept != null || hash.isEmpty) return kept;
    final asked = _askedPictures[id] ??= Completer<String?>();
    _say({'t': 'pic?', 'to': id});
    try {
      return await asked.future.timeout(const Duration(seconds: 6));
    } on TimeoutException {
      return null;
    } finally {
      _askedPictures.remove(id);
    }
  }

  /// When each newcomer was last greeted ([_greet]): once, whether they came with their first device or said hi asking.
  final Map<String, DateTime> _greeted = {};

  /// Says who this is for the newcomer [id], once in ten seconds for each.
  void _greet(String id) {
    final at = _greeted[id];
    if (at != null && DateTime.now().difference(at) < const Duration(seconds: 10)) return;
    _greeted[id] = DateTime.now();
    // To the newcomer alone where the relay can: said to the whole room by everyone in it, each coming in cost the
    // room's size squared in packets, which kept rooms to 64 (relay/lib/hub.dart maxRoom).
    _hi(to: id);
    _hiWeb(to: id);
  }

  // --- chat --------------------------------------------------------------------------------------------------------

  /// Writes [text] to the hangout; false where this device may not.
  bool send(String text, {List<Mention> mentions = const [], SpaceReply? reply, String? thread}) => sendWith(text: text, mentions: mentions, reply: reply, thread: thread);

  /// The chat itself: every message but those in a thread (GMFB-36).
  List<HangoutMessage> get timeline {
    return _timeline ??= List.unmodifiable(messages.where((m) => m.thread == null));
  }

  /// The messages in [root]'s thread, oldest first.
  List<HangoutMessage> threadOf(String root) => [for (final m in messages) if (m.thread == root) m];

  /// How many are in each thread, by the message it hangs from, and the newest of each: for the line under it.
  Map<String, ({int count, HangoutMessage last})> get threads {
    if (_threads != null) return _threads!;
    final out = <String, ({int count, HangoutMessage last})>{};
    for (final m in messages) {
      final root = m.thread;
      if (root == null) continue;
      final had = out[root];
      out[root] = (count: (had?.count ?? 0) + 1, last: m);
    }
    return _threads = Map.unmodifiable(out);
  }

  /// Whether this device may write here at all: the roster's Send messages, and not put out. Files and stickers are
  /// part of writing: whoever may write may send them (in a circle its roles say more:
  /// lib/ui/space_chat_files.dart spaceMayAttach).
  bool get mayWrite => can(Perm.chat) && _mayAtAll;

  /// Whether this device may comment here: write in a thread, under a post, as a feed's members do where only its
  /// leaders post (Perm.comment, which Send messages covers).
  bool get mayComment => can(Perm.comment) && _mayAtAll;

  /// Whether this device may write in [thread], or in the chat itself where it is null.
  bool mayWriteIn(String? thread) => thread == null ? mayWrite : mayComment;

  /// Not put out, still in the blend, and let post and paid up where a circle says who may.
  bool get _mayAtAll => putOut == null && !outOfBlend && (mayPost?.call(me) ?? true) && (mayPay?.call() ?? true);

  /// Whether [id] may post here (the roster aside): everyone but where [mayPost] says otherwise.
  bool _posts(String id) => mayPost?.call(id) ?? true;

  /// Whether [m] may be posted here, taking delegated [AgentAttribution] and
  /// space agent mode into account when [mayPostMessage] is wired.
  bool _postsMessage(HangoutMessage m, {bool isHistory = false}) => mayPostMessage != null ? mayPostMessage!(m, isHistory: isHistory) : _posts(m.from);

  /// Next monotonic message timestamp for this room (used when pre-binding an
  /// [AgentAttribution] before calling [sendWith]).
  int nextMessageTime() => _messageTime();

  @visibleForTesting
  int Function()? debugMessageClock;

  // Same-millisecond replies must follow the message already displayed.
  // Allow short bursts, but never inherit a remote clock far in the future.
  int _messageTime() {
    final now = debugMessageClock?.call() ?? DateTime.now().millisecondsSinceEpoch;
    final last = messages.lastOrNull?.at;
    return last != null && last >= now && last - now < 1000 ? last + 1 : now;
  }

  /// Writes [text], with [files] that are up already or a [sticker], to the hangout; false where this device may not or
  /// there is nothing to send. [id]: the one an [OutgoingMessage] was shown under.
  /// [mentions]: who is meant by an "@Name" in [text], counted in [text] as given (lib/chat/mentions.dart).
  /// [note]: a plugin's, for it to draw as a card over [text] (packages/uplink_plugin_sdk/lib/plugin_note.dart); only with words alone.
  /// [reply]: the message this answers (GMFB-13), shown over it as a quote.
  /// [thread]: the message whose thread this goes in (GMFB-36); it quotes that message where nothing else is answered.
  /// [byName]: the name it is written under, where not this device's own (Claude's answers: lib/circles/claude.dart).
  /// [agent]: signed delegation attribution when writing as a delegated agent (lib/agents/agent.dart).
  bool sendWith({String text = '', List<SpaceFile> files = const [], String? sticker, bool voice = false, VoiceShape? shape, String? id, int? at, List<Mention> mentions = const [], PluginChatNote? note, SpaceReply? reply, String? thread, String? byName, AgentAttribution? agent, List<MessageCard> cards = const []}) {
    var words = text.trim();
    if (sticker != null && !HangoutMessage.stickerPattern.hasMatch(sticker)) return false;
    final extra = files.isNotEmpty || sticker != null || cards.isNotEmpty;
    if ((words.isEmpty && !extra) || (agent == null && !mayWriteIn(thread))) return false;
    if (agent != null && (putOut != null || outOfBlend || !can(Perm.toWrite(thread)))) return false;
    final most = extra && cards.isEmpty ? HangoutMessage.mostWordsWith : 4000;
    if (words.length > most) words = words.substring(0, most);
    var m = fitted(HangoutMessage(
      id: id ?? NetCrypto.hex(NetCrypto.randomBytes(8)),
      from: me,
      name: byName ?? (agent != null ? AgentAttribution.fallbackDisplayName(agent.agentName, agent.principalName) : name),
      text: words,
      at: at ?? _messageTime(),
      files: sticker != null ? const [] : files.take(HangoutMessage.mostFiles).toList(),
      sticker: sticker,
      voice: voice && files.length == 1 && sticker == null,
      shape: voice && files.length == 1 && sticker == null ? shape : null,
      // Counted in the words as sent: trimmed, and cut short where too long (a mention past the cut goes).
      mentions: Mention.checked(Mention.trimmed(mentions, text), words),
      note: extra ? null : note,
      reply: reply ?? (thread == null ? null : _quoteOf(thread)),
      thread: thread,
      circle: channel.blend ? blendTag?.call() : null,
      cards: sticker == null && files.isEmpty ? cards : const [],
      agent: agent,
    ));
    // As every other device will read it, and this one after a restart: what its seal covers is what they make of it.
    m = HangoutMessage.fromJson(m.toJson(), me) ?? m;
    if (agent != null && !_postsMessage(m, isHistory: false)) return false;
    // What the automod would block isn't sent at all (the composer asks [automodRefuses] first, to say why); what it
    // would hold goes, shown here marked, and waits for a moderator everywhere else.
    final verdict = _ownVerdict(automodTextOf(m));
    if (verdict?.action == AutomodAction.block) return false;
    if (stamp != null) {
      final stamped = stamp!(m);
      if (stamped == null) return false;
      m = stamped;
    }
    if (verdict != null) _heldMine(m.id);
    _add([m], shown: _showHistory());
    _sayMessage(m);
    _noteSaid();
    return true;
  }

  /// Says [m], this device's own, to the room (kept by the hub for whoever is away), signed where this device can sign
  /// as itself (lib/voice/space_seals.dart): the seal goes with it, and is kept with this device's copy so that it can
  /// be handed on with the rest of the history.
  void _sayMessage(HangoutMessage m) {
    _say({'t': 'msg', ...m.toJson(), 'im': ?_proof(m.id)}, keep: true);
    // The first since the space was opened to websites: its writer is named to the pages here ([_hiWeb]).
    if (channel.webOpen && !_namedOnWeb) {
      _namedOnWeb = true;
      _hiWeb();
    }
  }

  bool _namedOnWeb = false;

  /// [m] as [change] makes it, where it is held, and saved.
  void _changeMessage(String id, HangoutMessage Function(HangoutMessage x) change) {
    final changed = <HangoutMessage>[];
    var edited = false;
    final next = <HangoutMessage>[];
    for (final x in messages) {
      final y = x.id == id ? change(x) : x;
      if (!identical(x, y)) {
        changed.add(y);
        edited = edited || x.edited != y.edited;
      }
      next.add(y);
    }
    if (changed.isEmpty) return;
    messages = next;
    _keepMessages(changed: changed, now: edited);
    if (!_closedForPay) _said(came: true);
  }

  /// Saves [messages], of which [changed] are new or other than they were and those in [gone] no longer held: that
  /// alone is written, where the store can. [now], where words were taken back: they are not to stay on the disk.
  void _keepMessages({Iterable<HangoutMessage> changed = const [], Iterable<String> gone = const [], bool now = false}) {
    final st = store;
    st is HangoutChangesStore
        ? (st as HangoutChangesStore).keepChanges(channel.chatRoom, messages, changed: changed, gone: gone, now: now)
        : st.keepMessages(channel.chatRoom, messages);
  }

  /// Who signs what this device says here: [signer], where its key is this device's own name in the room ([me]); null
  /// where it isn't (it says then what it says unsigned, as an app from before did).
  NetSigner? get _sealer {
    final s = signer;
    if (s == null) return null;
    if (!identical(_sealerKey, s.publicKey)) {
      _sealerKey = s.publicKey;
      _sealerId = NetCrypto.idOf(s.publicKey);
    }
    return _sealerId == me ? s : null;
  }

  Uint8List? _sealerKey;
  String? _sealerId;

  /// The most kept to be signed: past it the oldest goes unsigned at once.
  static const mostSigning = HangoutOutbox.mostSigning;

  /// The longest one signature is waited for.
  static const signingMost = HangoutOutbox.signingMost;

  /// What this device signs as it goes: its own messages, edits, deletions, votes and reactions (lib/voice/space_seals.dart).
  static const signedKinds = HangoutOutbox.signedKinds;

  /// Whether [what], sealed, goes with the SDK's signature too ([SpaceSeals.sdkPacket]): a deletion, which the SDK's
  /// chat takes of what was written with it only where it is signed its way (a site's chat went on showing what a
  /// moderator here had taken away: the live suite, 2026-12-12); and in a space open to websites, what is written and
  /// edited, so that a page shows it as its writer's own.
  bool _sdkToo(Map<String, Object?> what) => what['sl'] != null && (what['t'] == 'del' || (channel.webOpen && (what['t'] == 'msg' || what['t'] == 'edit')));

  /// What this device signs for [what], one of its own frames, by its kind (lib/voice/space_seals.dart), as whoever
  /// gets it will read it: a message's words as HangoutMessage.fromJson reads them, an edit's as `edit` is heard.
  Uint8List? _bytesOf(Map<String, Object?> what) {
    final room = channel.chatRoom, id = what['id'], at = what['at'];
    switch (what['t']) {
      case 'msg':
        final m = HangoutMessage.fromJson(what.cast<String, dynamic>(), me);
        if (m == null || m.edited != null) return null;
        return SpaceSeals.messageBytes(room, me, what, SpaceSeals.wordsHash(m.text, m.mentions));
      case 'edit':
        final x = what['x'], ed = what['ed'];
        if (id is! String || x is! String || ed is! int) return null;
        final words = x.trim();
        return SpaceSeals.editBytes(room, me, id, ed, SpaceSeals.wordsHash(words, Mention.checked(Mention.listFromJson(what['mn'], x), words)));
      case 'del':
        return id is String ? SpaceSeals.deleteBytes(room, me, id) : null;
      case 'vote':
        final p = what['p'], c = what['c'];
        if (p is! String || c is! List || at is! int) return null;
        return SpaceSeals.voteBytes(room, me, p, at, [for (final x in c.take(PollSpec.most)) if (x is int) x]);
      case 'react':
        final e = what['e'];
        if (id is! String || e is! String || at is! int) return null;
        return SpaceSeals.reactionBytes(room, me, id, e, what['on'] == true, at);
    }
    return null;
  }

  /// [seal], this device's own over [what], kept with what it signs, so that it can be handed on with the history: a
  /// message's (with the hash of its words as signed, where it was edited before the seal came), an edit's, a
  /// deletion's ([_tombs]), a vote's, a reaction's.
  void _sealedOwn(Map<String, Object?> what, String seal) {
    final id = what['id'], at = what['at'];
    switch (what['t']) {
      case 'msg':
        if (id is! String) return;
        _changeMessage(id, (x) {
          if (x.from != me || x.seal != null) return x;
          if (x.edited == null) return x.copyWith(seal: seal);
          final first = HangoutMessage.fromJson(what.cast<String, dynamic>(), me);
          return first == null ? x : x.copyWith(seal: seal, sealedWords: SpaceSeals.packHash(SpaceSeals.wordsHash(first.text, first.mentions)));
        });
      case 'edit':
        final ed = what['ed'];
        if (id is String) _changeMessage(id, (x) => x.edited == ed && x.editSeal == null && x.seal != null ? x.copyWith(editSeal: seal) : x);
      case 'del':
        if (id is String) _keepTomb(id, me, seal);
      case 'vote':
        final p = what['p'];
        if (p is String && at is int && _votes.sealOn(p, me, at, seal)) _keepVotes();
      case 'react':
        final e = what['e'];
        if (id is String && e is String && at is int) {
          reactions.sealOn(id, me, e, at, seal);
          _keepReactions();
        }
    }
  }

  /// Done when everything this device has signed so far is said: for a test.
  @visibleForTesting
  Future<void> get sealed => _outbox.sealed;

  /// The quote of the message [id], where it is held here.
  SpaceReply? _quoteOf(String id) {
    final m = messages.where((x) => x.id == id).firstOrNull;
    return m == null ? null : SpaceReply.of(m);
  }

  // --- polls (lib/voice/polls.dart, lib/voice/space_votes.dart)

  /// Each poll's votes and author seals, owned by [SpaceVotes].
  final SpaceVotes _votes = SpaceVotes();

  /// The most polls whose votes are kept, newest first ([_keepVotes]): older polls' votes go.
  static const pollsKept = SpaceVotes.pollsKept;

  /// Cache candidates with the message list. Typing, reactions and other
  /// rooms' activity shouldn't rescan hours of chat for a gathering.
  List<HangoutMessage> gatheringPolls(int now) => _gatheringPolls ??= [
    for (final m in messages.reversed.takeWhile((m) => m.at > now - PollSpec.maxWait.inMilliseconds))
      if (m.thread == null && m.poll?.gatheringAt(m.at) != null) m,
  ];

  /// Asks [question] with [poll]'s answers; false where this device may not write here or it is not a poll.
  bool sendPoll(String question, PollSpec poll, {bool countMeIn = false}) {
    var q = question.trim();
    if (q.isEmpty || poll.options.length < PollSpec.least || !mayWrite) return false;
    if (countMeIn && (!mayComment || poll.gatheringAt(DateTime.now().millisecondsSinceEpoch) == null)) return false;
    if (q.length > PollSpec.questionMost) q = q.substring(0, PollSpec.questionMost);
    var m = HangoutMessage(id: NetCrypto.hex(NetCrypto.randomBytes(8)), from: me, name: name, text: q, at: _messageTime(), poll: poll, circle: channel.blend ? blendTag?.call() : null);
    m = HangoutMessage.fromJson(m.toJson(), me) ?? m;
    final verdict = _ownVerdict(automodTextOf(m));
    if (verdict?.action == AutomodAction.block) return false;
    if (verdict != null) _heldMine(m.id);
    if (stamp != null) {
      final stamped = stamp!(m);
      if (stamped == null) return false;
      m = stamped;
    }
    _add([m], shown: _showHistory());
    _sayMessage(m);
    _noteSaid();
    if (countMeIn) vote(m, const [0]);
    return true;
  }

  /// Votes for [choices] (answers' indexes) in [poll]; none takes this person's vote back. False where it can't be.
  bool vote(HangoutMessage poll, List<int> choices) {
    final spec = poll.poll;
    // Whoever may comment, a feed's members too, as a vote is heard (_heardVote).
    if (spec == null || !mayComment) return false;
    final gathering = spec.gatheringAt(poll.at);
    final at = _votes.nextLocalTime(poll.id, me, DateTime.now().millisecondsSinceEpoch);
    if (gathering != null && at >= gathering.until) return false;
    final chosen = PollVote.valid(spec, choices);
    final v = PollVote(chosen, at);
    if (!_votes.take(poll.id, me, v).changed) return false;
    _say({'t': 'vote', 'p': poll.id, 'c': chosen, 'at': v.at}, keep: true);
    _keepVotes();
    _said(on: [poll.id]);
    return true;
  }

  /// [poll]'s answers counted, each person once (by their username, where they said it, across their devices).
  PollTally tally(HangoutMessage poll) => _votes.tally(poll.id, poll.poll!, personOf: _personOf, me: me);

  /// Only current participants' timely votes count. Reuse the poll's account
  /// identity so a second device can withdraw the first device's vote.
  PollTally gatheringTally(HangoutMessage poll, int now, bool Function(String) eligible) {
    final spec = poll.poll!;
    final until = spec.gatheringAt(poll.at)!.until;
    return tallyPoll(spec, {
      for (final e in _votes.votesFor(poll.id))
        if (e.value.at >= poll.at && e.value.at <= now && e.value.at < until && eligible(e.key)) e.key: e.value,
    }, personOf: (id) => _personOf(sameAs(id)), me: me);
  }

  /// What a vote by [id] is counted under: their username where they said one (`u:` and it, lowercase), so one
  /// person's devices count once; else the id itself.
  String _personOf(String id) {
    final u = id == me ? Me.instance.username : usernames[id];
    return u == null || u.isEmpty ? id : 'u:${u.toLowerCase()}';
  }

  // --- reactions (space_reactions.dart)

  /// Who put which emoji on which message here.
  final reactions = SpaceReactions();

  /// Whether this device may react here: whoever may be in the chat, in a read-only space too (only posting is held
  /// back there), and a feed's commenters; not someone put out.
  bool get mayReact => putOut == null && roster.can(me, Perm.comment);

  /// [m]'s reactions as drawn, this person's (on any of their devices) marked.
  List<ReactionTally> reactionsOn(HangoutMessage m) => reactions.of(m.id, me, same: samePerson);

  /// Puts [emoji] on [m], or takes it off where this person has it there; false where this device may not react.
  bool react(HangoutMessage m, String emoji) {
    if (!mayReact || !messages.any((x) => x.id == m.id)) return false;
    final on = !reactionsOn(m).any((r) => r.emoji == emoji && r.mine);
    final at = DateTime.now().millisecondsSinceEpoch;
    if (!reactions.take(m.id, me, emoji, on: on, at: at)) return false;
    Analytics.instance.capture(UsageEvent.reactionAdded, {'chat': 'space', 'on': on});
    final what = {'t': 'react', 'id': m.id, 'e': emoji, 'on': on, 'at': at};
    _sendReaction(what);
    _keepReactions();
    _said(on: [m.id]);
    return true;
  }

  /// Sends a reaction: as one where the relay takes them, else as a kept packet; waits for the circle's key where it
  /// lacks it, as a reaction still (B10).
  void _sendReaction(Map<String, Object?> what, {bool signed = false}) {
    if (outOfBlend) return;
    final r = route;
    if (opened && r is ReactionRoute && (r as ReactionRoute).takesReactions) {
      final sealed = _seal(utf8.encode(jsonEncode(what)), inside: _inside(what));
      if (sealed == null) return _wait(what, reaction: true);
      // Signed as it goes: what waited for the key waited as it was said.
      if (!signed && _outbox.needsSigning(what)) return _outbox.signAndDeliver(what, reaction: true);
      try {
        (r as ReactionRoute).sendReaction(_inRoom ?? hubRoom, sealed);
      } catch (_) {
        _notSent(what, reaction: true);
      }
    } else {
      // A relay from before keeps it as any kept packet (and in a read-only room refuses it from a reader).
      _say(what, keep: true, signed: signed);
    }
  }

  /// A packet that came as a reaction: taken only as one.
  void _heardReaction(String from, Uint8List bytes) {
    final clear = _open(bytes, from, reaction: true);
    if (clear == null || _plain) return;
    try {
      final m = (jsonDecode(utf8.decode(clear)) as Map).cast<String, dynamic>();
      if (m['t'] == 'react') _takeReaction(from, m);
    } catch (_) {}
  }

  /// A 'react' said by [from]: taken where it is well formed and they may be in the chat (not banned, not put out of
  /// the circle). Signed, only once its seal is found to be theirs ([_checkThen]); a seal that isn't, never.
  void _takeReaction(String from, Map<String, dynamic> m) {
    final id = m['id'], e = m['e'], at = m['at'], seal = m['sl'];
    if (id is! String || e is! String || at is! int || !_mayReact(from)) return;
    final on = m['on'] == true;
    void take() {
      if (!_mayReact(from)) return;
      if (reactions.take(id, from, e, on: on, at: at, seal: seal is String ? seal : null)) {
        _keepReactions();
        _said(on: [id]);
      } else if (seal != null) {
        _keepReactions();
      }
    }

    if (seal == null) return take();
    // Held already as it says (the relay hands its kept packets over again at each coming): nothing to check.
    if (reactions.holds(id, from, e, at, sealed: true)) return;
    final job = _reactionJob(from, id, e, on, at, seal);
    if (job != null) _checkThen([job], take);
  }

  /// Whether [id] may react here: not banned, not put out of the circle, and their role lets them comment.
  bool _mayReact(String id) => !roster.banned.contains(id) && !(shut?.call(id) ?? false) && roster.can(id, Perm.comment);

  /// What checking [who]'s [seal] on a reaction asks; null where it can't be theirs.
  SealJob? _reactionJob(String who, String message, String emoji, bool on, int at, Object? seal) {
    try {
      return SpaceSeals.job(seal, who, SpaceSeals.reactionBytes(channel.chatRoom, who, message, emoji, on, at));
    } catch (_) {
      return null;
    }
  }

  // --- tips (GMFB-161; lib/stardust/tips.dart) ---------------------------------------------------------------------

  final Map<String, List<TipSaid>> _tipsSaid = {};

  /// The tips said to have been made on the message [id], by whom: counted only once the relay says each was paid
  /// ([tipsOn]).
  List<TipSaid> tipsSaidOn(String id) => _tipsSaid[id] ?? const [];

  /// What [m]'s tip badge shows: the tips said on it the relay says were paid, by those who said them, to its writer.
  TipTally tipsOn(HangoutMessage m, {TipBook? book}) => (book ?? TipBook.instance).tally(tipsSaidOn(m.id), author: m.from, hashOf: (_) => tipHashInSpace(channel.chatRoom, m.id), same: samePerson);

  /// Whether [m] may be tipped by this person: someone else's, here where they may react.
  bool mayTip(HangoutMessage m) => mayReact && !samePerson(m.from, me) && !outOfBlend && messages.any((x) => x.id == m.id);

  /// Tells the chat of a tip of [n] on [m], once paid, under [tip]: kept by the relay as any packet, so who comes later
  /// hears it too.
  void saidTip(HangoutMessage m, int n, String tip) {
    if (!_takeTip(me, m.id, tip, n)) return;
    _say({'t': 'tip', 'id': m.id, 'tip': tip, 'n': n, 'at': DateTime.now().millisecondsSinceEpoch}, keep: true);
    _said(on: [m.id]);
  }

  /// A tip said by [from] on the message [id]: taken where it is well formed and new.
  bool _takeTip(String from, Object? id, Object? tip, Object? n) {
    if (id is! String || tip is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(tip) || n is! int || n < 1 || n > 1000000) return false;
    final list = _tipsSaid.putIfAbsent(id, () => []);
    if (list.any((t) => t.id == tip)) return false;
    list.add(TipSaid(id: tip, by: from, n: n));
    _keepTips();
    return true;
  }

  void _keepTips() {
    final s = store;
    if (s is HangoutVotesStore) {
      (s as HangoutVotesStore).keepVotes('${channel.chatRoom}:t', jsonEncode({for (final e in _tipsSaid.entries) e.key: [for (final t in e.value) {'id': t.id, 'by': t.by, 'n': t.n}]}));
    }
  }

  void _loadTips() {
    final s = store;
    if (s is! HangoutVotesStore) return;
    try {
      final j = jsonDecode((s as HangoutVotesStore).votesOf('${channel.chatRoom}:t') ?? '{}');
      if (j is! Map) return;
      j.forEach((id, list) {
        for (final t in list is List ? list : const []) {
          if (t is Map) _takeTipQuietly(id, t['by'], t['id'], t['n']);
        }
      });
    } catch (_) {}
  }

  void _takeTipQuietly(Object? id, Object? by, Object? tip, Object? n) {
    if (id is! String || by is! String || tip is! String || n is! int) return;
    final list = _tipsSaid.putIfAbsent(id, () => []);
    if (!list.any((t) => t.id == tip)) list.add(TipSaid(id: tip, by: by, n: n));
  }

  void _keepReactions() => _keepSoon(_writeReactions);

  void _writeReactions() {
    final s = store;
    // Kept with the polls' votes, under a key of their own; their seals under another (`:rs`).
    if (s is HangoutVotesStore) {
      (s as HangoutVotesStore).keepVotes('${channel.chatRoom}:r', jsonEncode(reactions.toJson()));
      (s as HangoutVotesStore).keepVotes('${channel.chatRoom}:rs', jsonEncode(reactions.sealsJson()));
    }
  }

  void _loadReactions() {
    final s = store;
    if (s is! HangoutVotesStore) return;
    try {
      Object? seals;
      try {
        seals = jsonDecode((s as HangoutVotesStore).votesOf('${channel.chatRoom}:rs') ?? '{}');
      } catch (_) {}
      reactions.takeAll(jsonDecode((s as HangoutVotesStore).votesOf('${channel.chatRoom}:r') ?? '{}'), seals: seals);
    } catch (_) {}
  }

  /// One vote said by [from] ('vote'), taken where they may write here, under a post at least. Signed, only once its
  /// seal is found to be theirs; a seal that isn't, never.
  void _heardVote(String from, Map<String, dynamic> m) {
    final poll = m['p'], c = m['c'], at = m['at'], seal = m['sl'];
    if (poll is! String || c is! List || at is! int || !roster.can(from, Perm.comment)) return;
    final vote = PollVote([for (final x in c.take(PollSpec.most)) if (x is int) x], at);
    void take() {
      if (!roster.can(from, Perm.comment)) return;
      final took = _votes.take(poll, from, vote, seal: seal is String ? seal : null);
      if (took.dirty) _keepVotes();
      if (took.changed) _said(on: [poll]);
    }

    if (seal == null) return take();
    // Held already, or a newer one: nothing to check.
    if (_votes.holds(poll, from, at, sealed: true)) return;
    final job = _voteJob(from, poll, vote, seal);
    if (job != null) _checkThen([job], take);
  }

  /// What checking [voter]'s [seal] on [vote] in [poll] asks; null where it can't be theirs.
  SealJob? _voteJob(String voter, String poll, PollVote vote, Object? seal) {
    try {
      return SpaceSeals.job(seal, voter, SpaceSeals.voteBytes(channel.chatRoom, voter, poll, vote.at, vote.choices));
    } catch (_) {
      return null;
    }
  }

  /// Many polls' votes at once, as a device hands them over with its history ([_votesOf]), each with the checks of one
  /// heard: those of [from]'s own person as they come, as ever; anyone else's only signed (`vs` beside them, [seals]),
  /// once the seal is found to be the voter's. One
  /// unsigned with someone else's name on it would be [from]'s to make up.
  void _heardVotes(String from, Object? all, Object? seals) {
    var dirty = false;
    final any = <String>{};
    final checks = <({String poll, String who, PollVote vote, String seal, SealJob job})>[];
    for (final v in SpaceVotes.said(all, seals)) {
      if (!_mayVote(v.voter)) continue;
      if (_votes.holds(v.poll, v.voter, v.vote.at, sealed: v.seal != null)) continue;
      if (v.seal == null) {
        if (samePerson(v.voter, from)) {
          final took = _votes.take(v.poll, v.voter, v.vote);
          if (took.changed) any.add(v.poll);
          dirty = took.dirty || dirty;
        }
        continue;
      }
      final job = _voteJob(v.voter, v.poll, v.vote, v.seal);
      if (job != null) checks.add((poll: v.poll, who: v.voter, vote: v.vote, seal: v.seal!, job: job));
    }
    if (dirty) _keepVotes();
    if (any.isNotEmpty) _said(on: any);
    if (checks.isEmpty) return;
    unawaited(SpaceSeals.check([for (final c in checks) c.job]).then((ok) {
      if (_closedForPay) return;
      var dirty = false;
      final any = <String>{};
      for (var i = 0; i < checks.length; i++) {
        final c = checks[i];
        if (ok[i] && _mayVote(c.who)) {
          final took = _votes.take(c.poll, c.who, c.vote, seal: c.seal);
          if (took.changed) any.add(c.poll);
          dirty = took.dirty || dirty;
        }
      }
      if (dirty) _keepVotes();
      if (any.isNotEmpty) _said(on: any);
    }));
  }

  /// Whether [id]'s vote is taken here: as a live one is, by their role and the space's own say.
  bool _mayVote(String id) => roster.can(id, Perm.comment) && !roster.banned.contains(id) && !(shut?.call(id) ?? false) && _posts(id);

  /// The votes of the polls among [of], as a `votes` answer carries them: this device's own person's, and anyone
  /// else's that came signed, whose seals go beside them ([_voteSealsOf]); an unsigned vote of someone else's would be
  /// passed over by whoever got it.
  Map<String, Object> _votesOf(Iterable<HangoutMessage> of) =>
      _votes.toJsonFor([for (final m in of) if (m.poll != null) m.id], (voter, seal) => samePerson(voter, me) || seal != null);

  /// The seals of [votes] ([_votesOf]'s), in its shape.
  Map<String, Object> _voteSealsOf(Map<String, Object> votes) => _votes.sealsJson(votes);

  /// Saves the votes, where the store keeps them: those of at most [pollsKept] polls.
  void _keepVotes() => _keepSoon(_writeVotes);

  void _writeVotes() {
    final s = store;
    if (s is! HangoutVotesStore) return;
    final here = {for (final m in messages) if (m.poll != null) m.id};
    final encoded = _votes.encodeForStorage(activePolls: here);
    (s as HangoutVotesStore).keepVotes(channel.chatRoom, encoded.votesJson);
    // Their seals under a key of their own (`:vs`), as they go beside them in a `votes` answer.
    (s as HangoutVotesStore).keepVotes('${channel.chatRoom}:vs', encoded.sealsJson);
  }

  void _loadVotes() {
    final s = store;
    if (s is! HangoutVotesStore) return;
    final vs = s as HangoutVotesStore;
    _votes.loadFromStorage(votesJson: vs.votesOf(channel.chatRoom), sealsJson: vs.votesOf('${channel.chatRoom}:vs'));
  }

  /// The most of a message's sealed words that go in one of the hub's packets (60 KB), with room for the sealing.
  static const wireMost = 52 * 1024;

  /// [messages] as they go in a `hist` answer, in lots that each go in one packet: each made as it is come to.
  static Iterable<List<Map<String, Object>>> histLots(Iterable<HangoutMessage> messages) sync* {
    var lot = <Map<String, Object>>[];
    var bytes = 0;
    for (final x in messages) {
      final j = x.toJson()..['f'] = x.from;
      final n = utf8.encode(jsonEncode(j)).length + 1;
      if (lot.isNotEmpty && bytes + n > wireMost - 128) {
        yield lot;
        lot = [];
        bytes = 0;
      }
      lot.add(j);
      bytes += n;
    }
    if (lot.isNotEmpty) yield lot;
  }

  /// [m], its files' small pictures let go of, the biggest first, until it goes in one packet ([wireMost]).
  static HangoutMessage fitted(HangoutMessage m) {
    int size(HangoutMessage x) => utf8.encode(jsonEncode({'t': 'msg', ...x.toJson()})).length;
    var files = m.files;
    while (size(m.copyWith(files: files)) > wireMost) {
      final withThumb = [for (final f in files) if (f.thumb != null) f];
      if (withThumb.isEmpty) break;
      final biggest = withThumb.reduce((a, b) => a.thumb!.length >= b.thumb!.length ? a : b);
      files = [for (final f in files) f == biggest ? f.withoutThumb() : f];
    }
    return m.copyWith(files: files);
  }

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
    var words = text.trim();
    if (words.length > HangoutMessage.mostWordsWith) words = words.substring(0, HangoutMessage.mostWordsWith);
    final o = OutgoingMessage(id: NetCrypto.hex(NetCrypto.randomBytes(8)), text: words, files: files, at: DateTime.now().millisecondsSinceEpoch, voice: voice && files.length == 1, shape: shape, mentions: Mention.trimmed(mentions, text), reply: reply, thread: thread);
    outgoing.add(o);
    _said(came: true);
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
    _said(came: true);
    unawaited(_push(o, uploads));
  }

  /// [o] not sent after all: its files stopped and let go of.
  void discard(OutgoingMessage o, ChatUploads uploads) {
    if (!outgoing.remove(o)) return;
    for (final f in o.files) {
      if (f.file == null) uploads.drop(f);
    }
    _said(came: true);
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
            if (outgoing.contains(o)) _said(came: true);
          }(),
    ]);
    if (!outgoing.contains(o) || o.files.any((f) => f.file == null)) return;
    if (sendWith(id: o.id, text: o.text, files: [for (final f in o.files) f.file!], voice: o.voice, shape: o.shape, mentions: o.mentions, reply: o.reply, thread: o.thread)) {
      outgoing.remove(o);
    } else {
      o.error = putOut ?? 'Your role can\'t send messages here.';
    }
    _said(came: true);
  }

  /// Who [id] is now, where one person had more than one id (a paired computer's key of its own before it took on the
  /// phone's identity: Circles.sameAs). Set by lib/circles/circles.dart; itself otherwise.
  static String Function(String id) sameAs = (id) => id;

  /// Whether [a] and [b] are one person's: the same id, or ids carried over to the same identity.
  static bool samePerson(String a, String b) => a == b || sameAs(a) == sameAs(b);

  /// Whether this device may edit [m]: its writer's, on any of their devices (one identity on every device), and only
  /// words, never a poll, a sticker or a plugin's note. Nobody else, whatever their role.
  bool canEdit(HangoutMessage m) => m.editable && samePerson(m.from, me) && mayWriteIn(m.thread);

  /// [m]'s words made [text] (with who its "@Name"s in it mean), on every device in the room and kept for whoever is
  /// away; false where this device may not, or nothing changed.
  bool edit(HangoutMessage m, String text, {List<Mention> mentions = const []}) {
    if (!canEdit(m)) return false;
    var words = text.trim();
    if (words.isEmpty && m.files.isEmpty) return false;
    final most = m.files.isNotEmpty ? HangoutMessage.mostWordsWith : 4000;
    if (words.length > most) words = words.substring(0, most);
    if (words == m.text) return false;
    // Changed into what the automod would block: not changed (the composer asks [automodRefuses] first, to say why).
    // Into what it would hold: changed, and held everywhere else until a moderator lets it through.
    final verdict = _ownVerdict(automodTextOf(m.copyWith(text: words)));
    if (verdict?.action == AutomodAction.block) return false;
    if (verdict != null) _heldMine(m.id);
    // Always later than the message and its last edit, whatever this device's clock says: the newest edit wins.
    final at = math.max(DateTime.now().millisecondsSinceEpoch, (m.edited ?? m.at) + 1);
    final checked = Mention.checked(Mention.trimmed(mentions, text), words);
    _applyEdit(m.id, words, checked, at);
    _say({'t': 'edit', 'id': m.id, 'x': words, if (checked.isNotEmpty) 'mn': [for (final x in checked) x.toJson()], 'ed': at}, keep: true);
    return true;
  }

  /// Edits heard before the message they change, by its id, at most [_pendingEditsKept]: applied as it comes. With the
  /// edit's seal, where it came signed and was found to be its editor's.
  final Map<String, ({String from, String text, List<Mention> mentions, int at, String? seal})> _pendingEdits = {};
  static const _pendingEditsKept = 200;

  /// Deletions heard before the message they take away, by its id, and who said them, at most [_pendingEditsKept]: the
  /// message is passed over as it comes, where whoever said it may delete it (found in the third review of relays that
  /// talk, 2026-11-23: a relay hands a room's kept messages over a piece at a time, and a deletion said live meanwhile
  /// could come first, and was passed over, the message then shown). With its seal, where it came signed.
  final Map<String, ({String by, String? seal})> _pendingDeletes = {};

  /// Whether [m] was deleted before it came, by someone who may: the deletion is used up by it.
  bool _deletedEarly(HangoutMessage m) {
    final d = _pendingDeletes[m.id];
    if (d == null || !_mayDelete(d.by, m)) return false;
    _pendingDeletes.remove(m.id);
    _taken(m, d.by, d.seal);
    return true;
  }

  /// Messages taken away here, by id, with their writers: one that comes again later is passed over. Since writers sign
  /// their messages, a device that hadn't had the deletion yet hands the message on in its history, and the relay hands
  /// its kept copy over again at each coming (hangout_early_delete_test's message, handed over by the owner's device
  /// before Ann took it back, then come again from the relay, was shown again). The newest [goneKept]; those of the
  /// deletions kept ([_tombs]) across a restart.
  final Map<String, String> _gone = {};
  static const goneKept = 2000;

  /// [m] taken away here by [by], with their [seal] on it where it came signed: not to be taken again ([_gone]).
  void _taken(HangoutMessage m, String by, String? seal) {
    _gone
      ..remove(m.id)
      ..[m.id] = m.from;
    while (_gone.length > goneKept) {
      _gone.remove(_gone.keys.first);
    }
    _keepTomb(m.id, by, seal);
  }

  /// Whether [by] may delete [m]: its writer, the owner, someone above its writer with Manage messages, or in a blend
  /// whoever moderates its writer's circle.
  /// Whether [by] may delete [m]: their own, their delegated agent's, or anyone's with Manage messages.
  bool _mayDelete(String by, HangoutMessage m) => _mayDeleteOf(by, m.from, m.circle) || _isPrincipalOf(by, m);

  /// Broadcasts a signed [AgentRevocation] so room members stop accepting
  /// messages from the revoked agent immediately.
  void sendAgentRevocation(AgentRevocation revocation) {
    if (!opened || !revocation.verify()) return;
    _say({'t': 'agrev', 'r': revocation.toJson()}, keep: true);
  }

  /// Whether [by] is the verified human principal who delegated [m]'s agent.
  bool _isPrincipalOf(String by, HangoutMessage m) =>
      m.agent != null &&
      samePerson(m.agent!.principalId, by) &&
      m.agent!.verifiedFor(
        m.from,
        circleSeed: channel.circle ?? '',
        spaceSeed: channel.seed,
        at: m.at,
        chatRoom: channel.chatRoom,
        messageId: m.id,
        checkTime: false,
      );
  bool _mayDeleteOf(String by, String writer, BlendTag? circle) =>
      writer == by || roster.isOwner(by) || (roster.can(by, Perm.manageMessages) && roster.outranks(by, writer)) || (channel.blend && (mayModerate?.call(by, writer, circle ?? blendTags[writer]) ?? false));

  /// [id]'s words made [text] at [at], where that is newer than what it has, with [editSeal], its editor's seal over
  /// them, where it came signed. The words the message's own seal covers are kept as their hash ([sealedWords] where
  /// the edited message came with it), so the seal still holds with the edit's beside it.
  void _applyEdit(String id, String text, List<Mention> mentions, int at, {String? editSeal, String? sealedWords}) {
    _changeMessage(id, (x) => at > (x.edited ?? 0) ? x.withEdit(text, mentions, at, sealedWords: _firstWords(x, sealedWords), editSeal: editSeal) : x);
  }

  /// The hash of the words [x]'s own seal covers, as kept once it is edited: what it had, what came with an edited copy
  /// ([given]), or its words now where it was never edited. Null where it has no seal, or that is lost.
  static String? _firstWords(HangoutMessage x, [String? given]) {
    if (x.seal == null) return null;
    return x.sealedWords ?? given ?? (x.edited == null ? SpaceSeals.packHash(SpaceSeals.wordsHash(x.text, x.mentions)) : null);
  }

  /// Whether this device may delete [m]: its own, its delegated agent's, or anyone's with Manage messages.
  bool canDelete(HangoutMessage m) => m.from == me || _isPrincipalOf(me, m) || (can(Perm.manageMessages) && roster.outranks(me, m.from)) || roster.isOwner(me) || _webMod(me, m.from) || (channel.blend && (mayModerate?.call(me, m.from, m.circle ?? blendTags[m.from]) ?? false));

  /// Deletes [m] here and for everyone (kept by the hub for whoever is away), where this device may; signed, so that a
  /// device catching up after the relay's month is past takes it away too ([_tombs]).
  void delete(HangoutMessage m) {
    if (!canDelete(m)) return;
    _drop(m.id);
    _taken(m, me, null);
    _say({'t': 'del', 'id': m.id}, keep: true);
  }

  /// Deletions this device has made or taken, the newest [tombsKept]: a device catching up is handed the signed ones of
  /// what it says it holds (`dels`), so that a message deleted while it was away goes from it too, whoever answers.
  /// Kept with the votes (`:d`). One that came
  /// unsigned (from a build before) has no [seal] and is handed to nobody, but is kept as the rest are, so that the
  /// message isn't taken again after a restart from a device that never heard it was gone.
  /// Each with the writer of the message it took away, where known (`of`, this device's own: not handed on).
  final List<({String id, String by, String? seal, String? of})> _tombs = [];
  static const tombsKept = 500;

  /// Whether a signed deletion of [id] is held: nothing to check in one that comes again.
  bool _tombed(String id) => _tombs.any((t) => t.id == id && t.seal != null);

  void _keepTomb(String id, String by, String? seal) {
    if (seal == null && _tombed(id)) return;
    _tombs
      ..removeWhere((t) => t.id == id)
      ..add((id: id, by: by, seal: seal, of: _gone[id]));
    while (_tombs.length > tombsKept) {
      _tombs.removeAt(0);
    }
    _keepSoon(_writeTombs);
  }

  void _writeTombs() {
    final st = store;
    if (st is HangoutVotesStore) (st as HangoutVotesStore).keepVotes('${channel.chatRoom}:d', jsonEncode([for (final t in _tombs) {'id': t.id, 'by': t.by, 'sl': ?t.seal, 'of': ?t.of}]));
  }

  void _loadTombs() {
    final st = store;
    if (st is! HangoutVotesStore) return;
    try {
      for (final t in jsonDecode((st as HangoutVotesStore).votesOf('${channel.chatRoom}:d') ?? '[]') as List) {
        if (t is! Map || t['id'] is! String || t['by'] is! String) continue;
        final of = t['of'] is String ? t['of'] as String : null;
        _tombs.add((id: t['id'] as String, by: t['by'] as String, seal: t['sl'] is String ? t['sl'] as String : null, of: of));
        if (of != null) _gone[t['id'] as String] = of;
      }
    } catch (_) {}
    // One read back all the same goes again, from the disk too: handed its deletion again, this device has that taken
    // already ([_tombed]). It was stopped before the file was written without the message, a moment after the deletion
    // was kept; or with the message in the file's tail, and a build from before, which knows no tail
    // (lib/voice/space_history_io.dart), was handed both again and left the file as it was before them.
    final back = _gone.isEmpty ? const <String>{} : {for (final m in messages) if (_gone[m.id] == m.from) m.id};
    if (back.isEmpty) return;
    messages = [for (final m in messages) if (!back.contains(m.id)) m];
    _keepMessages(gone: back, now: true);
  }

  /// A deletion of [id] said by [by]: the message taken away where they may, held for it where it hasn't come. One the
  /// automod holds goes by its writer's word, or by anyone's who may let it through: it was shown to nobody else anyway.
  void _heardDelete(String by, String id, String? seal) {
    final held = _moderation.heldMessage(id);
    final msg = held ?? messages.where((x) => x.id == id).firstOrNull;
    if (msg == null) {
      // Taken away already (the relay hands its kept packets over at each coming): nothing to hold it for. Come signed
      // now where it had come unsigned, it is kept so, to be handed on.
      if (_gone[id] case final writer?) {
        if (seal != null && _mayDeleteOf(by, writer, null)) _keepTomb(id, by, seal);
        return;
      }
      // Before the message it takes away: held for it.
      if (_pendingDeletes.length < _pendingEditsKept) _pendingDeletes[id] = (by: by, seal: seal);
      return;
    }
    if (!(held == null ? _mayDelete(by, msg) : samePerson(msg.from, by) || _letsThrough(by, msg))) return;
    held == null ? _drop(id) : _unhold(id);
    _taken(msg, by, seal);
  }

  /// What checking [by]'s [seal] on deleting [id] asks; null where it can't be theirs.
  SealJob? _deleteJob(String by, String id, Object? seal) {
    try {
      return SpaceSeals.job(seal, by, SpaceSeals.deleteBytes(channel.chatRoom, by, id));
    } catch (_) {
      return null;
    }
  }

  /// An edit of [id] said by [from], with its [seal] where it came signed, and in a history the hash of the words the
  /// message's own seal covers ([sealedWords]): applied where it is the message's writer's (on any of their devices) and
  /// later than what is here, held for the message where that hasn't come. Changed into what the automod holds, the
  /// message is out of sight until a moderator lets it through; a held one is let through where it is fine now.
  void _heardEdit(String from, String id, String words, List<Mention> mentions, int at, String? seal, {String? sealedWords}) {
    final held = _moderation.heldMessage(id);
    final msg = held ?? messages.where((x) => x.id == id).firstOrNull;
    if (msg == null) {
      // The newest of one person's: two signed ones are each checked before they come here, in whichever order.
      final had = _pendingEdits[id];
      if (had != null && had.at >= at && samePerson(had.from, from)) return;
      if (had != null || _pendingEdits.length < _pendingEditsKept) _pendingEdits[id] = (from: from, text: words, mentions: mentions, at: at, seal: seal);
      return;
    }
    if (!msg.editable || !samePerson(msg.from, from) || at <= (msg.edited ?? 0)) return;
    if (!_postsMessage(msg, isHistory: false)) return;
    final now = msg.withEdit(words, mentions, at, sealedWords: _firstWords(msg, sealedWords), editSeal: seal);
    if (held != null) return _reheld(now);
    final v = _verdict(now);
    if (v == null) {
      _applyEdit(id, words, mentions, at, editSeal: seal, sealedWords: sealedWords);
    } else {
      _drop(id);
      _hold(now, v);
    }
  }

  /// What checking [editor]'s [seal] on making [id]'s words [words] at [at] asks; null where it can't be theirs.
  SealJob? _editJob(String editor, String id, int at, String words, List<Mention> mentions, Object? seal) {
    try {
      return SpaceSeals.job(seal, editor, SpaceSeals.editBytes(channel.chatRoom, editor, id, at, SpaceSeals.wordsHash(words, mentions)));
    } catch (_) {
      return null;
    }
  }

  /// What checking a message's seals asks ([raw] as it came, [x] as read from it): its writer's over it, and where it
  /// was edited its editor's over its words now, the editor one person with its writer. Null where they can't be: no
  /// seal, a seal that isn't its writer's, an edit without one.
  List<SealJob>? _messageJobs(Map<String, dynamic> raw, HangoutMessage x) {
    try {
      final edited = x.edited;
      final words = edited == null ? SpaceSeals.wordsHash(x.text, x.mentions) : SpaceSeals.unpackHash(raw['sh']);
      if (words == null) return null;
      final first = SpaceSeals.job(raw['sl'], x.from, SpaceSeals.messageBytes(channel.chatRoom, x.from, raw.cast<String, Object?>(), words));
      if (first == null) return null;
      if (edited == null) return [first];
      final editor = SpaceSeals.signer(raw['se']);
      if (editor == null || !samePerson(editor, x.from)) return null;
      final edit = SpaceSeals.job(raw['se'], editor, SpaceSeals.editBytes(channel.chatRoom, editor, x.id, edited, SpaceSeals.wordsHash(x.text, x.mentions)));
      return edit == null ? null : [first, edit];
    } catch (_) {
      return null;
    }
  }

  /// Messages whose seal was found not to be their writer's, as `id|writer`: taken out, and not taken again this run.
  final Set<String> _refused = {};

  /// [msg], taken on the relay's word or its own writer's, has its seals checked after: taken out where they don't hold
  /// (Matt, 2026-12-11: a seal there that isn't its writer's means the message is dropped). Checked after rather than
  /// before so that a room's month handed over at once shows as it comes, and is checked a few lots at a time.
  void _vouch(HangoutMessage msg, List<SealJob> jobs) {
    unawaited(SpaceSeals.all(jobs).then((ok) {
      if (ok || _closedForPay) return;
      _refused.add('${msg.id}|${msg.from}');
      if (messages.any((x) => x.id == msg.id && x.from == msg.from)) _drop(msg.id);
      if (_moderation.heldMessage(msg.id)?.from == msg.from) _unhold(msg.id);
    }));
  }

  /// Does [then] once every one of [jobs] holds; never where any doesn't. The relay is told how far this device has read
  /// only after ([_persistHistory]): a deletion or an edit that was still being checked as the app was stopped was never
  /// handed over again, and the message stayed as it was.
  void _checkThen(List<SealJob> jobs, void Function() then) {
    final checked = SpaceSeals.all(jobs);
    _processing.add(checked);
    unawaited(checked.then((ok) {
      if (ok && !_closedForPay) then();
    }).whenComplete(() => _processing.remove(checked)));
  }

  /// [m] with the edit that came before it, if one did (the hub hands over what it kept in its own order).
  HangoutMessage _withPendingEdit(HangoutMessage m) {
    final e = _pendingEdits.remove(m.id);
    return e != null && m.editable && samePerson(m.from, e.from) && e.at > (m.edited ?? 0) && _postsMessage(m, isHistory: false)
        ? m.withEdit(e.text, e.mentions, e.at, sealedWords: _firstWords(m), editSeal: e.seal)
        : m;
  }

  /// Takes in messages sent here or heard: those not held are added in order of time, the newest [keep] are kept and
  /// saved, and [onFresh] is told of the new ones. [shown]: with them the chat stops waiting for its history
  /// ([_showHistory]), which [shape] tells.
  void _add(Iterable<HangoutMessage> fresh, {bool shown = false}) {
    _indexMessages();
    final batch = <String>{};
    var more = [for (final m in fresh) if (!_messageIds.contains(m.id) && batch.add(m.id) && !_refused.contains('${m.id}|${m.from}') && _gone[m.id] != m.from) m];
    if (_pendingDeletes.isNotEmpty) more = [for (final m in more) if (!_deletedEarly(m)) m];
    if (more.isEmpty) return;
    if (_pendingEdits.isNotEmpty) more = [for (final m in more) _withPendingEdit(m)];
    // By when they were written, and two written in the same millisecond by id: each device kept those in the order it
    // happened to hear them, so the writer saw its own first and everyone else the other's (hangout_test's chat case
    // caught the two devices disagreeing).
    final changedPeople = shown || more.any((m) => !_senderCounts.containsKey(m.from));
    final all = [...messages, ...more];
    // A normal append is already in order. Only late or unordered
    // arrivals pay for a sort, using the same tie-breaker on every device.
    for (var i = !_ordered || messages.isEmpty ? 1 : messages.length; i < all.length; i++) {
      if (_compareMessages(all[i - 1], all[i]) > 0) {
        all.sort(_compareMessages);
        break;
      }
    }
    _ordered = true;
    messages = kept(all);
    more.forEach(_countMessage);
    final past = <String>[];
    for (var i = 0; i < all.length - messages.length; i++) {
      final m = all[i];
      past.add(m.id);
      _messageIds.remove(m.id);
      final left = _senderCounts[m.from]! - 1;
      if (left == 0) {
        _senderCounts.remove(m.from);
      } else {
        _senderCounts[m.from] = left;
      }
    }
    _indexed = true;
    _keepMessages(changed: more, gone: past);
    _firstHistory?.received();
    changedPeople ? notifyListeners() : _said(came: true);
    if (more.any((m) => m.from == me)) _ownSaid.say();
    onFresh?.call(more);
  }

  /// Takes the message with [id] out of what is held, and saves.
  void _drop(String id) {
    final gone = messages.where((m) => m.id == id).firstOrNull;
    if (gone == null) return;
    messages = [for (final m in messages) if (m.id != id) m];
    _keepMessages(gone: [id], now: true);
    // The last of what someone wrote here: they are no longer among who has ([shape]).
    !messages.any((m) => m.from == gone.from) ? notifyListeners() : _said();
    if (gone.from == me) _ownSaid.say();
  }

  // --- the automod (lib/automod/; the SDK's automod/README.md) -------------------------------------------------------
  //
  // Every reader's device looks
  // at each message as it comes, since the relay can't read them: what it holds or blocks is kept out of the chat, in
  // [held], for the space's moderators to let through ([approve]) or take away ([delete]). A writer's own messages, the
  // owner's and moderators' are never looked at. Names unfit to show are shown as a stand-in ([automodStandIn]).

  /// The rules where a circle says them (its signed list, `am`: Circles.automodOf), set by Channels for a circle's
  /// space; null outside a circle, where the space's own signed rules say ([setAutomod]).
  AutomodRules Function()? circleAutomod;

  /// Whether [id] moderates this space by what its circle says (its owner, or whoever may change the circle), set by
  /// Channels for a circle's space: they review what the automod holds there, and are never held themselves.
  bool Function(String id)? moderates;

  /// The rules in force: the circle's, else the space's own, else the default's.
  AutomodRules get automod => _moderation.rules(circleAutomod?.call());

  @visibleForTesting
  SpaceAutomod? get ownAutomod => _moderation.ownAutomod;

  /// Whether any message is currently held for review in this space.
  bool get hasHeld => _moderation.hasHeld;

  /// The held, oldest first: for the review list. Told of every change, as the room is.
  List<HeldMessage> get heldMessages => _moderation.heldMessages;

  /// Those this device may review, as [heldMessages]; none where it may review none.
  List<HeldMessage> get reviewable => !_moderation.hasHeld ? const [] : [for (final h in heldMessages) if (_letsThrough(me, h.message)) h];

  /// This device's own messages the automod held as they were sent: shown here marked, until let through.
  Set<String> get heldOwn => _moderation.heldOwn;

  /// The most messages whose approvals are kept of one space, signers kept of one message, and approvals handed on in
  /// one packet (each about 360 bytes as said, a hundred well under the relay's most).
  static const approvalsKept = SpaceModeration.approvalsKept, signersMost = SpaceModeration.signersMost, approvalsAtOnce = SpaceModeration.approvalsAtOnce;

  /// The most held messages kept of one space, the newest kept.
  static const heldKept = SpaceModeration.heldKept;

  /// Whether [id] is a moderator here: the owner, whoever may manage messages, a circle's moderators.
  bool _moderator(String id) => roster.isOwner(id) || roster.can(id, Perm.manageMessages) || (moderates?.call(id) ?? false);

  /// Whether this device may review what the automod holds here.
  bool get mayReview => _moderator(me) || (channel.blend && _moderation.heldValues.any((h) => _letsThrough(me, h.message)));

  /// Whether [by] may let [m] through, or take it away while held: whoever could delete it ([canDelete]'s rule), and a
  /// circle's moderators.
  bool _letsThrough(String by, HangoutMessage m) =>
      roster.isOwner(by) ||
      (roster.can(by, Perm.manageMessages) && roster.outranks(by, m.from)) ||
      (moderates?.call(by) ?? false) ||
      (channel.blend && (mayModerate?.call(by, m.from, m.circle ?? blendTags[m.from]) ?? false));

  /// What the automod would do with words this device writes: null where they go as they are (or it doesn't look at
  /// this device's: a moderator's).
  AutomodVerdict? _ownVerdict(String words) => _moderation.ownVerdict(words, isModerator: _moderator(me), activeRules: automod);

  /// Why [words] can't be sent here, where the automod would block them; null where they may go. The composer asks
  /// first, to say so and keep the words to change.
  AutomodVerdict? automodRefuses(String words) {
    final v = _ownVerdict(words);
    return v?.action == AutomodAction.block ? v : null;
  }

  /// Why [m] is held or blocked; null where it is shown: this person's own, a moderator's, let through, or fine.
  AutomodVerdict? _verdict(HangoutMessage m) => _moderation.verdictFor(m, exempt: samePerson(m.from, me) || _moderator(m.from), activeRules: automod, canApprove: _letsThrough);

  /// [name] as this device shows [id]'s: a stand-in where the automod finds it unfit to show.
  String _shownName(String id, String name) => _moderation.shownName(id, name, exempt: samePerson(id, me) || _moderator(id), activeRules: automod);

  /// [m] as this device shows it: a stand-in for a name unfit to show, and nothing unfit beside the words.
  HangoutMessage _fit(HangoutMessage m) => _moderation.fitMessage(
        m,
        exempt: samePerson(m.from, me) || _moderator(m.from),
        activeRules: automod,
        findQuoted: (id) => messages.where((x) => x.id == id).firstOrNull,
      );

  /// Messages heard or handed on: each shown, or held for review. Looked at as it stands once the edit heard before it
  /// is on it, and again where what is here already comes edited later (its writer's history).
  void _admit(Iterable<HangoutMessage> fresh) {
    // A relay can deliver thousands of single-message packets. Reuse the
    // same index as _add instead of copying the whole history per packet.
    _indexMessages();
    final shown = <HangoutMessage>[];
    for (final m in fresh) {
      if (_refused.contains('${m.id}|${m.from}') || _gone[m.id] == m.from) continue;
      if (_messageIds.contains(m.id) || _moderation.isHeld(m.id)) {
        if (m.edited case final at?) _heardEdit(m.from, m.id, m.text, m.mentions, at, m.editSeal, sealedWords: m.sealedWords);
        continue;
      }
      final now = _fit(_withPendingEdit(m));
      final v = _verdict(now);
      if (v == null) {
        shown.add(now);
      } else if (!_deletedEarly(now)) {
        _hold(now, v);
      }
    }
    if (shown.isNotEmpty) _add(shown);
  }

  void _hold(HangoutMessage m, AutomodVerdict v) {
    _moderation.hold(m, v);
    notifyListeners();
  }

  /// [m], held, as it is now: let through where it is fine now, else held as it reads.
  void _reheld(HangoutMessage m) {
    final v = _verdict(m);
    if (v == null) return _release(m.id, edited: m);
    _moderation.updateHeld(m, v);
    notifyListeners();
  }

  void _unhold(String id) {
    if (_moderation.removeHeld(id) == null) return;
    notifyListeners();
  }

  /// Shows a held message: let through, or [edited] into what is fine.
  void _release(String id, {HangoutMessage? edited}) {
    final h = _moderation.removeHeld(id);
    if (h == null) return;
    _add([edited ?? h.message]);
    notifyListeners();
  }

  void _heldMine(String id) => _moderation.markOwnHeld(id);

  /// Lets [h] through, for everyone, signed; false where this device may not (or can't sign).
  Future<bool> approve(HeldMessage h) async {
    final s = signer;
    if (s == null || !_letsThrough(me, h.message)) return false;
    final a = await AutomodApproval.sign(channel.chatRoom, h.message.id, h.message.edited ?? 0, automodTextOf(h.message), me, s.publicKey, s.sign);
    _takeApproval(a);
    _say({'t': 'amok', 'a': a.toJson()}, keep: true);
    return true;
  }

  /// Takes [h] away, for everyone; false where this device may not.
  bool dismiss(HeldMessage h) {
    if (!_letsThrough(me, h.message)) return false;
    _unhold(h.message.id);
    _taken(h.message, me, null);
    _say({'t': 'del', 'id': h.message.id}, keep: true);
    return true;
  }

  HangoutMessage? _existingForApproval(String id) {
    final held = _moderation.heldMessage(id);
    if (held != null) return held;
    _indexMessages();
    if (!_messageIds.contains(id)) return null;
    return messages.where((x) => x.id == id).firstOrNull;
  }

  void _takeApproval(AutomodApproval a, {HangoutMessage? existing, bool save = true}) {
    final m = existing ?? _existingForApproval(a.id);
    final res = _moderation.takeApproval(a, existing: m, canApprove: _letsThrough, verdictOf: _verdict, save: save);
    if (res.releaseHeld) _release(a.id);
    if (res.ownCleared) notifyListeners();
  }

  /// Sets the space's own rules, for everyone in it; false where this device may not (only the owner and admins), or
  /// the space is a circle's, whose say goes there instead (Circles.setAutomod).
  Future<bool> setAutomod(AutomodRules rules) async {
    final s = signer;
    if (s == null || !canManage || circleAutomod != null) return false;
    return _publishAutomod(rules);
  }

  Future<bool> _publishAutomod(AutomodRules rules) async {
    final s = signer;
    if (s == null) return false;
    final next = await _moderation.publishRules(rules, roster: roster, me: me, signer: s);
    if (next == null) return false;
    automodChanged();
    _say({'t': 'automod', 'a': next.toJson()}, keep: true);
    return true;
  }

  void _heardAutomod(Object? j) {
    if (_moderation.heardRules(j, roster: roster)) automodChanged();
  }

  /// The rules in force may have changed (the space's own, or its circle's list): what is held is looked at again, and
  /// what they let through now is shown.
  void automodChanged() {
    assert(++rulesLookedAt > 0);
    if (!_moderation.markRulesChanged(automod)) return;
    for (final h in [..._moderation.heldValues]) {
      _reheld(h.message);
    }
    notifyListeners();
  }

  /// How many times any room's rules were looked at again, for a test to count (test/perf_audit6_circles2_test.dart).
  @visibleForTesting
  static int rulesLookedAt = 0;

  // Kept under keys of their own beside the description's (`hangout_<room>_am<part>`): the rules (`r`), what is held
  // (`h`) and the approvals (`a`), so a review list and what was let through outlast a restart.
  static String _automodKey(String room, String part) => 'hangout_${room}_am$part';

  void _keepAutomodPart(String part, String words) {
    final s = store;
    if (s is HangoutAutomodStore) {
      (s as HangoutAutomodStore).keepAutomod(channel.chatRoom, part, words);
    } else if (s is AppHangoutStore) {
      s.app.keep(_automodKey(channel.chatRoom, part), words);
    }
  }

  String? _automodPart(String part) {
    final s = store;
    if (s is HangoutAutomodStore) return (s as HangoutAutomodStore).automodOf(channel.chatRoom, part);
    if (s is AppHangoutStore) return s.app.choice(_automodKey(channel.chatRoom, part), '');
    return null;
  }

  void _loadAutomod() => _moderation.load(
        roster: roster,
        existingMessageIds: {for (final m in messages) m.id},
        circleRules: circleAutomod?.call(),
        verdictOf: _verdict,
      );

  // --- roles and moderation -------------------------------------------------------------------------------------

  /// Whether this device may change the roster: the owner or an admin, with a key to sign it with.
  bool get canManage => roster.canManage(me) && signer != null;

  /// Gives [id] [roleId]. Making an admin is the owner's alone: it carries the owner's signature that they are one.
  Future<bool> setRole(String id, String roleId) async {
    if (!canManage || !roster.outranks(me, id)) return false;
    final role = roster.roleById(roleId);
    if (role == null) return false;
    final grants = {...roster.adminGrants};
    if (roleId == Role.admin) {
      if (!roster.isOwner(me)) return false;
      grants[id] = NetCrypto.hex(await signer!.sign(Roster.grantMessage(roster.owner, id)));
    } else {
      grants.remove(id);
      // An admin gives out only roles below their own.
      if (!roster.isOwner(me) && role.rank >= roster.roleOf(me).rank) return false;
    }
    final assigned = {...roster.assigned, id: roleId};
    return _publish(roster.next(assigned: assigned, adminGrants: grants));
  }

  /// Makes [id] an admin, signed by [owner] where that is this space's owner: a paired computer giving what it made
  /// under a key of its own to the identity it speaks as now (Voice.carryOver). True where nothing is left to do.
  Future<bool> grantAdminAs(NetSigner owner, String id) async {
    if (!roster.isOwner(owner.id) || roster.canManage(id)) return true;
    // Not in the room yet: said now it would go nowhere (the relay drops a room's packet from outside it), so not done.
    if (!opened || _dropped) return false;
    final grants = {...roster.adminGrants, id: NetCrypto.hex(await owner.sign(Roster.grantMessage(roster.owner, id)))};
    final next = roster.next(assigned: {...roster.assigned, id: Role.admin}, adminGrants: grants);
    final signed = await next.signedBy(owner.id, owner.publicKey, owner.sign);
    if (!signed.trustedFor(channel.owner)) return false;
    _take(signed);
    _say({'t': 'roster', 'r': signed.toJson()}, keep: true);
    return true;
  }

  /// Whether this device may mute [id] for everyone and unmute them: its role has Mute others, and is above theirs
  /// (so never oneself: someone muted can't lift it).
  bool canMuteForAll(String id) => (can(Perm.muteOthers) && roster.outranks(me, id)) || _blendMod(me, id);

  /// Mutes [id] for everyone, or lets them speak again.
  Future<bool> muteForAll(String id, bool on) async {
    if (!canMuteForAll(id)) return false;
    // A mute stands in the roster when an admin makes it; a moderator's is said to the room and held while they are.
    if (canManage) {
      // A moderator's mute still held is lifted by whoever is above them too (GMFB-49): an admin's switch only wrote
      // the roster, which never named them, so it stayed on and they stayed silent. Said as a moderator says it.
      if (!on && heldMutes.contains(id)) {
        _say({'t': 'mute', 'who': id, 'on': false});
        _applyMute(id, false);
        if (!roster.muted.contains(id)) return true;
      }
      final muted = {...roster.muted};
      on ? muted.add(id) : muted.remove(id);
      return _publish(roster.next(muted: muted));
    }
    // Said to everyone (not to them alone): every device holds it.
    _say({'t': 'mute', 'who': id, 'on': on});
    _applyMute(id, on);
    return true;
  }

  /// Moderators' mutes, held on each device while it is in the hangout.
  Set<String> get heldMutes => _moderation.heldMutes;

  /// Holds or lifts a moderator's mute of [id], and has the call do it ([onRoster]).
  void _applyMute(String id, bool on) {
    _moderation.setHeldMute(id, on);
    onRoster?.call(roster);
    notifyListeners();
  }

  /// Whether [id] may be heard: the roster, and any mute a moderator said.
  bool heard(String id) => roster.can(id, Perm.speak) && !heldMutes.contains(id);

  /// Whether [id] is muted for everyone (GMFB-49): by an admin in the roster, or by a moderator while they are here.
  /// Apart from muting oneself, and from a role that may not speak.
  bool mutedForAll(String id) => roster.muted.contains(id) || heldMutes.contains(id);

  /// Why this device may not unmute, for its mute button to say (GMFB-49); null where it may.
  String? get micLockedWhy {
    if (heard(me)) return null;
    if (mutedForAll(me)) return 'A moderator muted you for everyone. Only a moderator can unmute you.';
    if (listens(me)) return 'You\'re listening. Raise your hand to ask to speak.';
    return 'Your role can\'t speak in this space.';
  }

  /// Tells the newcomer [to] of the moderators' mutes held here (GMFB-49): they were said once, to whoever was there
  /// then, so someone who came later heard a muted person whose app let them talk. Said by each device that could
  /// have made the mute itself, since the newcomer believes it from no one else.
  void _tellMutes(String to) {
    if (!can(Perm.muteOthers)) return;
    for (final id in heldMutes) {
      if (roster.outranks(me, id)) _say({'t': 'mute', 'to': to, 'who': id, 'on': true});
    }
  }

  /// Puts [id] out of the hangout now; they can come back.
  bool remove(String id) {
    if (!(can(Perm.removeMembers) && roster.outranks(me, id)) && !_blendMod(me, id)) return false;
    _say({'t': 'kick', 'to': id});
    present.remove(id);
    notifyListeners();
    return true;
  }

  /// Bans [id]: kept out for good (in the roster), and put out now.
  Future<bool> ban(String id, {bool on = true}) async {
    if (!can(Perm.ban) || !roster.outranks(me, id) || !canManage) return false;
    final banned = {...roster.banned};
    on ? banned.add(id) : banned.remove(id);
    final ok = await _publish(roster.next(banned: banned));
    if (ok && on) {
      _say({'t': 'kick', 'to': id});
      present.remove(id);
    }
    return ok;
  }

  /// [c], the same space with its kind (or name) changed by its circle: kept here so what the space may do follows it.
  /// Made a Files space, members may add files and moderators and admins manage them, as a new Files space's roles
  /// have; made another kind, the Files permissions go. A roster no one has signed yet is the kind's first roster; a
  /// signed one is changed and signed here where this install may manage it (else by whoever may, as they see it).
  void updateChannel(VoiceChannel c) {
    if (c.seed != channel.seed) return;
    final was = channel.kind, web = channel.web;
    channel = c;
    if (c.web != null) _insideIds;
    // Closed to websites: who is here and what was missed are asked again, as the circle's.
    if (c.web != web && _in) {
      _hi(ask: true);
      _askSync();
    }
    if (c.kind != was) {
      if (roster.version == 0 && roster.sig == null) {
        _take(Roster.first(c.owner, kind: c.kind));
      } else if (canManage) {
        final defaults = {for (final r in Role.defaultsFor(c.kind)) r.id: r};
        final roles = [
          for (final r in roster.ranked)
            r.copyWith(perms: c.kind == SpaceKind.files ? {...r.perms, ...?defaults[r.id]?.perms.intersection(Perm.files)} : r.perms.difference(Perm.files)),
        ];
        unawaited(_publish(roster.next(roles: roles)));
      }
    }
    notifyListeners();
  }

  /// Changes what [role] may do, or its name or rank; or adds it where it is new. Admin keeps every permission.
  Future<bool> saveRole(Role role) async {
    if (!canManage) return false;
    // Only what a space of this kind has: a voice or texting space's roles never name a Files permission (Perm.files).
    // Comment left out where Send messages covers it (Perm.tidy), as the roles a space starts with have it.
    final fixed = role.id == Role.admin
        ? role.copyWith(perms: Perm.tidy(Perm.of(channel.kind)), rank: 30)
        : role.copyWith(perms: Perm.tidy(role.perms.intersection(Perm.of(channel.kind))), rank: role.rank.clamp(1, 29));
    final roles = [for (final r in roster.ranked) r.id == role.id ? fixed : r];
    if (!roles.any((r) => r.id == role.id)) roles.add(fixed);
    return _publish(roster.next(roles: roles));
  }

  /// Takes away a role (not admin, not the one newcomers get); whoever had it goes back to the newcomers' role.
  Future<bool> deleteRole(String roleId) async {
    if (!canManage || roleId == Role.admin || roleId == roster.newcomer) return false;
    final roles = [for (final r in roster.ranked) if (r.id != roleId) r];
    final assigned = {for (final e in roster.assigned.entries) if (e.value != roleId) e.key: e.value};
    return _publish(roster.next(roles: roles, assigned: assigned));
  }

  // --- a stage (GMFB-29, from the Uplink gap review: "A stage/stream mode: some people speak, many listen, with a
  // listener count") ---------------------------------------------------------------------------------------------

  /// Whether the space is a stage: whoever comes in listens, and speaks only once someone who manages it lets them.
  bool get stage => roster.newcomer == Role.listener;

  /// Makes the space a stage, or an ordinary space again. On: a Listener role (chat, no voice or video) is what
  /// newcomers get, and whoever has no other role listens. Off: everyone who was listening is a member again.
  Future<bool> setStage(bool on) async {
    if (!canManage || on == stage) return false;
    final roles = roster.roleById(Role.listener) == null ? [...roster.ranked, Role.listenerRole] : roster.ranked;
    if (on) return _publish(roster.next(roles: roles, newcomer: Role.listener));
    final assigned = {for (final e in roster.assigned.entries) if (e.value != Role.listener) e.key: e.value};
    return _publish(roster.next(roles: roles, newcomer: Role.member, assigned: assigned));
  }

  /// Whether [id] listens on this stage rather than speaks: may neither speak nor show video.
  bool listens(String id) => stage && !roster.can(id, Perm.speak) && !roster.can(id, Perm.video);

  /// Brings [id] up to speak (a member) or back to the audience (a listener), as someone who manages the stage.
  Future<bool> setSpeaker(String id, bool on) => setRole(id, on ? Role.member : Role.listener);

  /// The role people have until given another.
  Future<bool> setNewcomer(String roleId) async {
    if (!canManage || roleId == Role.admin || roster.roleById(roleId) == null) return false;
    return _publish(roster.next(newcomer: roleId));
  }

  /// Signs [next] as this device, takes it, and says it to the room (kept by the hub for whoever is away). False where
  /// there is no key to sign with or the signed roster would not be believed.
  Future<bool> _publish(Roster next) async {
    final s = signer;
    if (s == null) return false;
    // A space open to websites has the circle's roles, and for pages a roster of another form ([mirrorToWeb]).
    if (channel.web != null) return false;
    final signed = await next.signedBy(me, s.publicKey, s.sign);
    if (!signed.trustedFor(channel.owner)) return false;
    _take(signed);
    _say({'t': 'roster', 'r': signed.toJson()}, keep: true);
    return true;
  }

  /// Makes [r] the roster in force (the caller has checked it): saved, the description checked against it again, and
  /// the call told.
  void _take(Roster r) {
    // The kept description and pin are judged by the roster they were kept under, before there is another.
    _aboutKept;
    _pinKept;
    roster = r;
    store.keepRoster(channel.chatRoom, r);
    // A description by someone this roster no longer makes owner or admin goes from under the name: it stayed there
    // on every device after its writer was demoted. It waits, in case they are made one again.
    final shown = _about;
    if (shown != null && !shown.trustedFor(channel.chatRoom, r)) {
      _about = null;
      if (shown.version > (_waitingAbout?.version ?? 0)) _waitingAbout = shown;
    }
    // An about signed by an admin can come before the roster that makes them one: tried again now.
    final waiting = _waitingAbout;
    if (waiting != null && waiting.trustedFor(channel.chatRoom, r)) {
      _waitingAbout = null;
      _takeAbout(waiting);
    }
    // The pin the same way (GMFB-134).
    final pinned = _pin;
    if (pinned != null && !pinned.trustedFor(channel.chatRoom, r)) {
      _pin = null;
      if (pinned.version > (_waitingPin?.version ?? 0)) _waitingPin = pinned;
    }
    final waitingPin = _waitingPin;
    if (waitingPin != null && waitingPin.trustedFor(channel.chatRoom, r)) {
      _waitingPin = null;
      _takePin(waitingPin);
    }
    // The automod's rules the same way; and a new roster may make a held message's writer a moderator.
    _moderation.reconcileRoster(r);
    automodChanged();
    if (r.banned.contains(me)) {
      putOut = 'You were banned from this space.';
    }
    onRoster?.call(r);
    notifyListeners();
  }

  // --- the description ---------------------------------------------------------------------------------------------

  /// What the space is for, as its owner or an admin wrote it, shown under its name in the header.
  /// Null where no one has written one, or it was cleared.
  String? get about => (_about?.text ?? '').isEmpty ? null : _about!.text;

  /// The description in force, signed; an empty one is a cleared one, kept for its version.
  late SpaceAbout? _about = _aboutKept.trusted;

  /// The newest about heard that the roster doesn't yet trust (its admin's roster not here yet).
  late SpaceAbout? _waitingAbout = _aboutKept.waiting;

  /// Writes [text] as the space's description, for everyone in it; false where this install may not (only the owner
  /// and admins, as with the roster).
  Future<bool> setAbout(String text) async {
    final s = signer;
    if (s == null || !canManage) return false;
    final words = text.trim();
    final next = await SpaceAbout.sign(channel.chatRoom, words.length > SpaceAbout.most ? words.substring(0, SpaceAbout.most) : words, (_about?.version ?? 0) + 1, me, s.publicKey, s.sign);
    if (!next.trustedFor(channel.chatRoom, roster)) return false;
    _takeAbout(next);
    _say({'t': 'about', 'a': next.toJson()}, keep: true);
    return true;
  }

  /// A description heard: taken where it is newer than the one in force and the roster trusts its writer; held back
  /// where the roster doesn't yet.
  void _heardAbout(Object? j) {
    final a = SpaceAbout.fromJson(j);
    if (a == null) return;
    // Two admins writing the same version at once: the one whose signature sorts last, on every device alike, rather
    // than whichever each heard first.
    final cur = _about;
    if (cur == null ? a.version <= 0 : (a.version < cur.version || (a.version == cur.version && a.sig.compareTo(cur.sig) <= 0))) return;
    if (a.trustedFor(channel.chatRoom, roster)) {
      _takeAbout(a);
    } else if (a.version > (_waitingAbout?.version ?? 0)) {
      _waitingAbout = a;
    }
  }

  /// Makes [a] the description in force, and saves it.
  void _takeAbout(SpaceAbout a) {
    _about = a;
    if (_waitingAbout != null && _waitingAbout!.version <= a.version) _waitingAbout = null;
    _keepAbout(a);
    notifyListeners();
  }

  /// The about is kept beside the roster, but not in it: an older build rebuilds a roster's signed bytes from the
  /// fields it knows, so a new field there would have 0.9.2 refuse every roster. The app's store has no slot for it,
  /// so it goes under a key of its own in the same choices (`hangout_<room>_about`), which keep any key.
  static String _aboutKey(String room) => 'hangout_${room}_about';

  void _keepAbout(SpaceAbout a) {
    final s = store, words = jsonEncode(a.toJson());
    if (s is HangoutAboutStore) {
      (s as HangoutAboutStore).keepAbout(channel.chatRoom, words);
    } else if (s is AppHangoutStore) {
      s.app.keep(_aboutKey(channel.chatRoom), words);
    }
  }

  /// The description as it was kept when the room was made, and what it comes to: in force where the kept roster trusts
  /// it, waiting where not. Checked when it is first asked for, at the latest before another roster is taken ([_take]):
  /// every space's room is made in the one turn that joins them, and this and the pin are a signature each
  /// (test/perf_audit6_start2_test.dart).
  late final _aboutKept = _judged(_aboutWords, SpaceAbout.fromJson, (a) => a.trustedFor(channel.chatRoom, roster));
  late final String? _aboutWords;

  String? _readAbout() {
    final s = store;
    if (s is HangoutAboutStore) return (s as HangoutAboutStore).aboutOf(channel.chatRoom);
    return s is AppHangoutStore ? s.app.choice(_aboutKey(channel.chatRoom), '') : null;
  }

  static ({T? trusted, T? waiting}) _judged<T extends Object>(String? words, T? Function(Object? json) made, bool Function(T it) trusted) {
    try {
      final it = words == null || words.isEmpty ? null : made(jsonDecode(words));
      if (it != null) return trusted(it) ? (trusted: it, waiting: null) : (trusted: null, waiting: it);
    } catch (_) {}
    return (trusted: null, waiting: null);
  }

  // --- the pin -------------------------------------------------------------------------------------------------------

  /// The one message the owner or an admin pinned over the space's messages, so it stays in sight (GMFB-134). Its id;
  /// null where none is pinned, or it was unpinned.
  String? get pinned => (_pin?.id ?? '').isEmpty ? null : _pin!.id;

  /// The pin in force, signed; an empty one is an unpinning, kept for its version.
  late SpacePin? _pin = _pinKept.trusted;
  late SpacePin? _waitingPin = _pinKept.waiting;

  /// Pins the message [id] for everyone in the space, in place of any pinned before; '' unpins. False where this
  /// install may not (only the owner and admins, as with the description).
  Future<bool> setPin(String id) async {
    final s = signer;
    if (s == null || !canManage || id.length > SpacePin.most) return false;
    final next = await SpacePin.sign(channel.chatRoom, id, (_pin?.version ?? 0) + 1, me, s.publicKey, s.sign);
    if (!next.trustedFor(channel.chatRoom, roster)) return false;
    _takePin(next);
    _say({'t': 'pin', 'p': next.toJson()}, keep: true);
    return true;
  }

  /// A pin heard: as a description is ([_heardAbout]).
  void _heardPin(Object? j) {
    final p = SpacePin.fromJson(j);
    if (p == null) return;
    final cur = _pin;
    if (cur == null ? p.version <= 0 : (p.version < cur.version || (p.version == cur.version && p.sig.compareTo(cur.sig) <= 0))) return;
    if (p.trustedFor(channel.chatRoom, roster)) {
      _takePin(p);
    } else if (p.version > (_waitingPin?.version ?? 0)) {
      _waitingPin = p;
    }
  }

  void _takePin(SpacePin p) {
    _pin = p;
    if (_waitingPin != null && _waitingPin!.version <= p.version) _waitingPin = null;
    final s = store, words = jsonEncode(p.toJson());
    if (s is HangoutPinStore) {
      (s as HangoutPinStore).keepPin(channel.chatRoom, words);
    } else if (s is AppHangoutStore) {
      s.app.keep(_pinKey(channel.chatRoom), words);
    }
    notifyListeners();
  }

  /// Kept as the description is, under a key of its own (`hangout_<room>_pin`).
  static String _pinKey(String room) => 'hangout_${room}_pin';

  /// The kept pin, as the description is ([_aboutKept]).
  late final _pinKept = _judged(_pinWords, SpacePin.fromJson, (p) => p.trustedFor(channel.chatRoom, roster));
  late final String? _pinWords;

  String? _readPin() {
    final s = store;
    if (s is HangoutPinStore) return (s as HangoutPinStore).pinOf(channel.chatRoom);
    return s is AppHangoutStore ? s.app.choice(_pinKey(channel.chatRoom), '') : null;
  }

  // --- the room ------------------------------------------------------------------------------------------------------

  /// The relay dropped this device out of the room ([RoomEvent.closed]); it puts it back in on reconnecting.
  bool _dropped = false;

  /// Whether this device is in the room on the relay server now: asked for, answered, and not dropped since. Until it
  /// is, a chat with nothing in it is not known to be empty (lib/ui/hangout_screen.dart draws it in bones).
  bool get reached => _in && !_dropped;
  bool _in = false;

  /// What the hub says of the room: this device dropped out of it or back in it, or someone came or went.
  void _event(RoomEvent e) {
    if (e.members != null) _failedReplay = false;
    if (e.closed) {
      _dropped = true;
      _firstHistory?.cancel();
      _firstHistory = null;
      if (messages.isNotEmpty) _historyReady = true;
      present.clear();
    } else if (e.members != null && _dropped) {
      // Back in after the relay dropped and came back, or in at last after an answer that came late: who is here now,
      // and what was said meanwhile.
      _dropped = false;
      _in = true;
      _joinedForHistory();
      present.clear();
      for (final id in e.members!) {
        present[id] = HangoutPerson(id, heard: false);
      }
      onOpened?.call();
      _hi(ask: true);
      _askSync();
      _sendUnsent();
      if (channel.blend) _keySettled();
    } else if (e.came != null) {
      present[e.came!] = HangoutPerson(e.came!, heard: false);
      // Who is here and what they call themselves, for the newcomer.
      _greet(e.came!);
      _tellMutes(e.came!);
      return _peopleSaid();
    } else if (e.went != null) {
      present.remove(e.went);
      _moderation.clearHeldMute(e.went!);
      return _peopleSaid();
    }
    notifyListeners();
  }

  /// What each here last said of themselves, kept after they leave, the newest heard last and no more than
  /// [usernamesKept]: whether a greeting says anything of them that a message is drawn with, by what was last known
  /// (someone the relay says came has said nothing yet).
  final Map<String, HangoutPerson> _lastHi = {};

  /// [now] greeted the room, in place of [was]; [drew]: what the messages were drawn with of them before.
  void _tellGreeting(HangoutPerson? was, HangoutPerson now, (String?, Cosmetics, BlendTag?) drew) {
    final last = _lastHi.remove(now.id);
    _lastHi[now.id] = now;
    if (_lastHi.length > usernamesKept) _lastHi.remove(_lastHi.keys.first);
    if (last == null || last.name != now.name || last.pictureHash != now.pictureHash || drew != _drawnOf(now.id)) return notifyListeners();
    // The same again in every word (what they play is said every five minutes, everything at each reconnection): kept as
    // the newest, and no news to anyone.
    if (was == null || !was.heard || !was.saysAs(now)) _peopleSaid();
  }

  /// What the messages here are drawn with of [id] besides their name and their picture.
  (String?, Cosmetics, BlendTag?) _drawnOf(String id) => (usernames[id], wornBy(id), blendTags[id]);

  /// Says [what] to everyone in the chat room. [keep]: the hub keeps it for whoever comes in later (a message, a
  /// deletion, the roster, the description), so a phone that was closed when it was said still has it.
  /// [to]: one in the room, who alone is handed it where the relay can do that ([OneRoute]); never kept. [words]: [what]
  /// as it is sealed, where that is made already.
  void _say(Map<String, Object?> what, {bool keep = false, String? to, bool signed = false, bool retry = false, List<int>? words}) {
    if (outOfBlend) return;
    if (!opened) {
      // Kept for everyone: it goes when the room is next joined ([_unsent]). Anything else is of the moment.
      if (keep) _notSent(what);
      return;
    }
    try {
      final sealed = _seal(words ?? utf8.encode(jsonEncode(what)), inside: _inside(what));
      if (sealed == null) {
        if (!retry) _wait(what, keep: keep);
        return;
      }
      // This device's own words signed as they go: what waited for the relay or the key waited as it was said, and is
      // signed now.
      if (!signed && to == null && _outbox.needsSigning(what)) return _outbox.signAndDeliver(what, keep: keep);
      final r = route;
      if (to != null && !keep && r is OneRoute && (r as OneRoute).takesOne) {
        (r as OneRoute).sendTo(_inRoom ?? hubRoom, to, sealed);
      } else if (keep && r is HubVoiceRoute) {
        final room = _inRoom ?? hubRoom;
        if (!reached) {
          if (!retry) _notSent(what);
        } else if (r.hub.confirmsRoom(room)) {
          _outbox.awaitReceipt(what);
          unawaited(_sendConfirmed(r.hub, room, what, sealed));
        } else if (!retry) {
          r.sendKept(room, sealed);
        }
      } else if (!retry) {
        r.send(_inRoom ?? hubRoom, sealed);
      }
    } catch (_) {
      if (keep && !retry) _notSent(what);
    }
  }

  /// How many held messages a history lot's entries have been compared with, for a test to count
  /// (test/perf_audit6_circlechat_test.dart).
  @visibleForTesting
  static int historyLookups = 0;

  /// The messages held here under [ids], by id, the first where two are held under one: one pass over all that is held,
  /// for as many as are asked after.
  Map<String, HangoutMessage> _heldOf(Set<Object?> ids) {
    final found = <String, HangoutMessage>{};
    for (final h in messages) {
      historyLookups++;
      if (ids.contains(h.id)) found[h.id] ??= h;
    }
    return found;
  }

  /// A device's history ('hist'), handed over by [from]. Its own person's entries are taken on its word, as ever: an
  /// entry carries nobody's word but theirs. Anyone else's only signed whole, once the seals are found to be its writer's
  /// (and its edit's, its writer's too): one with someone else's name on it and no seal would be [from]'s to make up (the
  /// forgery a live test found, 0aed7901), and everyone else's came only as the relay kept it, a month at most and none
  /// of it sealed under a circle key since changed.
  /// Each only where its writer may write it here, as their message would be ('msg'); in a read-only space, only what
  /// its owner and admins wrote. Where its writer's own seal doesn't hold, it is not taken, nor kept where it was.
  void _heardHistory(String from, Object? entries) {
    if (entries is! List) return;
    _firstHistory?.received();
    final now = <HangoutMessage>[], vouched = <(HangoutMessage, List<SealJob>)>[];
    final checks = <(HangoutMessage, List<SealJob>)>[];
    // The copies held here of what the lot has, once an entry asks for its own. (Nothing held changes before the last
    // of them is read: what is new is taken in after.)
    late final heldHere = _heldOf({for (final j in entries.take(answerMost)) if (j is Map) j['id']});
    for (final j in entries.take(answerMost)) {
      if (j is! Map || j['f'] is! String) continue;
      final raw = j.cast<String, dynamic>();
      final x = HangoutMessage.fromJson(raw, raw['f'] as String);
      if (x == null || !roster.can(x.from, Perm.toWrite(x.thread)) || roster.banned.contains(x.from) || (shut?.call(x.from) ?? false) || !_postsMessage(x, isHistory: true)) continue;
      // Refused before, or taken away here: nothing to check.
      if (_refused.contains('${x.id}|${x.from}') || _gone[x.id] == x.from) continue;
      final held = _moderation.heldMessage(x.id) ?? heldHere[x.id];
      // Held already, and not edited since as this has it: nothing to take, nor check.
      if (held != null && !((x.edited ?? 0) > (held.edited ?? 0))) continue;
      final own = samePerson(x.from, from);
      final signed = raw['sl'] != null;
      final jobs = signed ? _messageJobs(raw, x) : null;
      if (signed && jobs == null) continue;
      if (own && !signed) {
        now.add(x);
      } else if (!signed) {
        continue;
      } else if (own && held == null) {
        // Its own, signed: shown as it comes, the seal checked after, as a live one's.
        now.add(x);
        vouched.add((x, jobs!));
      } else {
        checks.add((x, jobs!));
      }
    }
    void take(List<HangoutMessage> got) {
      final check = pays;
      if (check == null) return _admit(got);
      // In a paid circle, each as its receipt checks out, whoever passed it on.
      _duringReplay(Future.wait([for (final x in got) check(x).then((ok) => ok ? x : null, onError: (_) => null)]).then((ok) {
        if (!_closedForPay) _admit([for (final x in ok) ?x]);
      }));
    }

    if (now.isNotEmpty) take(now);
    for (final (x, jobs) in vouched) {
      _vouch(x, jobs);
    }
    if (checks.isEmpty) return;
    _duringReplay(SpaceSeals.check([for (final (_, jobs) in checks) ...jobs]).then((ok) {
      if (_closedForPay) return;
      final got = <HangoutMessage>[];
      var i = 0;
      for (final (x, jobs) in checks) {
        final good = ok.sublist(i, i + jobs.length).every((y) => y);
        i += jobs.length;
        // Its writer's checks again, as they are now: a ban said meanwhile holds.
        if (good && roster.can(x.from, Perm.toWrite(x.thread)) && !roster.banned.contains(x.from) && !(shut?.call(x.from) ?? false) && _postsMessage(x, isHistory: true)) got.add(x);
      }
      if (got.isNotEmpty) take(got);
    }));
  }

  /// Reactions handed over with a device's history ('reacts', [seals] beside them as `rs`), each with the checks of one
  /// heard ([_takeReaction]): [from]'s own person's as they come, as ever; anyone else's only signed, once the seal is
  /// found to be theirs.
  void _heardReactions(String from, Object? all, Object? seals) {
    final any = <String>{};
    final checks = <({String message, String person, String emoji, bool on, int at, String seal, SealJob job})>[];
    for (final r in SpaceReactions.said(all, seals)) {
      if (!_mayReact(r.person) || reactions.holds(r.message, r.person, r.emoji, r.at, sealed: r.seal != null)) continue;
      if (r.seal == null) {
        if (samePerson(r.person, from) && reactions.take(r.message, r.person, r.emoji, on: r.on, at: r.at)) any.add(r.message);
        continue;
      }
      final job = _reactionJob(r.person, r.message, r.emoji, r.on, r.at, r.seal);
      if (job != null) checks.add((message: r.message, person: r.person, emoji: r.emoji, on: r.on, at: r.at, seal: r.seal!, job: job));
    }
    if (any.isNotEmpty) {
      _keepReactions();
      _said(on: any);
    }
    if (checks.isEmpty) return;
    unawaited(SpaceSeals.check([for (final c in checks) c.job]).then((ok) {
      if (_closedForPay) return;
      final any = <String>{};
      for (var i = 0; i < checks.length; i++) {
        final c = checks[i];
        if (ok[i] && _mayReact(c.person) && reactions.take(c.message, c.person, c.emoji, on: c.on, at: c.at, seal: c.seal)) any.add(c.message);
      }
      _keepReactions();
      if (any.isNotEmpty) _said(on: any);
    }));
  }

  /// Signed deletions handed over with a device's history ('dels'): each taken once its seal is found to be its
  /// sayer's, where they may delete the message (its writer, or someone whose role lets them), as a live one is.
  void _heardDeletes(Object? all) {
    if (all is! List) return;
    final checks = <({String id, String by, String seal, SealJob job})>[];
    for (final d in all.take(tombsKept)) {
      if (d is! Map || d['id'] is! String || d['by'] is! String || d['sl'] is! String) continue;
      final id = d['id'] as String, by = d['by'] as String;
      if (roster.banned.contains(by) || (shut?.call(by) ?? false) || _tombed(id)) continue;
      final job = _deleteJob(by, id, d['sl']);
      if (job != null) checks.add((id: id, by: by, seal: d['sl'] as String, job: job));
    }
    if (checks.isEmpty) return;
    unawaited(SpaceSeals.check([for (final c in checks) c.job]).then((ok) {
      if (_closedForPay) return;
      for (var i = 0; i < checks.length; i++) {
        if (ok[i]) _heardDelete(checks[i].by, checks[i].id, checks[i].seal);
      }
    }));
  }

  /// [all] (a `votes` or `reacts` answer's: by poll or message, then by person) in as many as go in a packet each
  /// ([wireMost]), with the seals that go beside them: a poll with hundreds of voters, each vote with its seal, is more
  /// than one packet holds. Each is made as it is come to.
  static Iterable<Map<String, Object>> _lots(Map<String, Object> all) sync* {
    var lot = <String, Map<String, Object?>>{};
    var bytes = 0;
    for (final e in all.entries) {
      final people = e.value;
      if (people is! Map) continue;
      for (final p in people.entries) {
        // Its own size, and a seal's (140 bytes) for each it says, beside it.
        final n = utf8.encode(jsonEncode({'${p.key}': p.value})).length + 48 + 150 * (p.value is Map ? (p.value as Map).length : 1);
        if (lot.isNotEmpty && bytes + n > wireMost - 512) {
          yield lot;
          lot = {};
          bytes = 0;
        }
        (lot[e.key] ??= {})['${p.key}'] = p.value;
        bytes += n;
      }
    }
    if (lot.isNotEmpty) yield lot;
  }

  /// Those of [seals] (a `vs` or `rs`: by poll or message, then by person) that go beside [lot]. Taken with the words
  /// they are on: whoever says another thing before their lot goes has no new seal put beside the old word.
  static Map<String, Object> _sealsBeside(Map<String, Object> lot, Map<String, Object> seals) => {
        for (final e in lot.entries)
          if (seals[e.key] case final Map of) e.key: {for (final p in of.entries) if ((e.value as Map).containsKey(p.key)) p.key: p.value},
      };

  /// Asks the one here who answers for what this device lacks: everything newer than its newest message (as a build from
  /// before reads it), and, for a build that reads them, the ids it holds from its oldest on, so a message missed
  /// between two it has is sent too. Asked by its newest alone, a gap stayed for good once anything newer came, its own
  /// message just sent included.
  void _askSync() {
    _say({
      't': 'sync?',
      'since': messages.isEmpty ? 0 : messages.last.at,
      // From the start where it holds less than it keeps (a new computer): all that the answerer has that it lacks.
      if (messages.isNotEmpty) 'from': messages.length < keepFew ? 0 : _asking.first.at,
      if (messages.isNotEmpty) 'have': [for (final m in _asking) syncMark(m.id)],
      'v': roster.version,
      'av': _about?.version ?? 0,
      'pv': _pin?.version ?? 0,
      'amv': _moderation.ownAutomod?.version ?? 0,
      'ame': _moderation.ownAutomod?.epoch ?? 0,
    });
  }

  /// The newest [askMost] of what is held: what a catching up says it has.
  List<HangoutMessage> get _asking {
    final all = !_moderation.hasHeld ? messages : ([...messages, for (final h in _moderation.heldValues) h.message]..sort((a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.id.compareTo(b.id)));
    return all.length > askMost ? all.sublist(all.length - askMost) : all;
  }

  /// A message's id as a catching up asks by it: its first 12 characters, enough to tell [keep] of them apart.
  static String syncMark(String id) => id.length > 12 ? id.substring(0, 12) : id;

  /// What [asker] lacks of what is held here, by what it asked ([_askSync]): the messages from its oldest on that it
  /// hasn't, where it said which it has; else those newer than its newest.
  @visibleForTesting
  static List<HangoutMessage> missedBy(List<HangoutMessage> held, Map<String, dynamic> ask) {
    final since = ask['since'] is int ? ask['since'] as int : 0;
    final have = ask['have'];
    if (have is! List) return [for (final x in held) if (x.at > since) x];
    final from = ask['from'] is int ? ask['from'] as int : 0;
    final marks = {for (final h in have) '$h'};
    return [for (final x in held) if ((x.at >= from || x.at > since) && !marks.contains(syncMark(x.id))) x];
  }

  /// Whether this device is the one to answer [asker]: the lowest id of those here besides them.
  bool _answers(String asker) {
    // In a read-only space the relay passes what a reader asks to those who may post alone: one of them answers.
    // In a space open to websites, one of the circle answers, whoever asks: they alone have all of it, and a page's
    // visitor who says nothing, or one put out, keeps nobody from what they missed.
    final ids = [me, ...present.keys.where((id) => id != asker && _posts(id) && (channel.circle == null || channel.web == null || _insiders.contains(id)))]..sort();
    return ids.first == me;
  }

  /// A packet from the chat room: opened with the space's key (anything that doesn't open is dropped) and acted on by
  /// its kind `t`. Every right is checked here against the roster, since the hub checks none.
  void _heard(String from, Uint8List bytes) {
    final clear = _open(bytes, from);
    if (clear == null) return;
    final plain = _plain;
    Map<String, dynamic> m;
    try {
      m = (jsonDecode(utf8.decode(clear)) as Map).cast<String, dynamic>();
    } catch (_) {
      return;
    }
    // In a blend, what came sealed with the seed's key alone is only ever the blend's own words; and those are only
    // ever taken so, never under the blend's key (where a guest's member could pass off their own).
    if (channel.blend && plain != blendWords.contains(m['t'])) return;
    final to = m['to'];
    if (to != null && to != me) {
      // Others told to leave are gone from here too.
      if (m['t'] == 'kick' && ((roster.can(from, Perm.removeMembers) && roster.outranks(from, '$to')) || _blendMod(from, '$to'))) {
        present.remove('$to');
        notifyListeners();
      }
      return;
    }
    // Someone banned is not heard at all.
    if (roster.banned.contains(from) || (shut?.call(from) ?? false)) return;
    var member = false;
    if (channel.webOpen && !_wasInside) {
      // Who runs the space is the circle's to say, and never by a page's word.
      if (const {'about', 'pin', 'kick', 'mute'}.contains(m['t'])) return;
      // A username is a claim nobody here has checked, and files are the circle's to share.
      if (m['t'] == 'hi') m.removeWhere((k, _) => !const {'t', 'to', 'n', 'q'}.contains(k));
      if (m['t'] == 'hist' && m['m'] is List) m['m'] = [for (final x in m['m'] as List) if (x is Map && x['a'] == null && x['st'] == null) x];
      // Someone in the circle shows it with each message ([_proof]): one whose key isn't here yet waits for it.
      if (m['t'] == 'msg' && m['im'] != null) {
        final p = _proves(m['im'], '${m['id']}', from);
        if (p.unknown) {
          _outbox.holdUnread(from: from, bytes: bytes, reaction: false);
          return circleKeys?.missing(channel.circle!);
        }
        member = p.good;
      }
      // Signed as the SDK signs: read once it is found to be its writer's.
      if (m['sg'] != null && m['sl'] == null) {
        final job = SpaceSeals.sdkJob(utf8.decode(clear), m, room: channel.chatRoom, from: from);
        if (job != null) _checkThen([job], () => _act(from, m, inside: false, member: member));
        return;
      }
    }
    _act(from, m, inside: _wasInside, member: member);
  }

  /// Acts on [m], said by [from]; [inside]: under a circle's key, in a space open to websites; [member]: where pages read
  /// it, with what shows its writer is in the circle.
  void _act(String from, Map<String, dynamic> m, {required bool inside, required bool member}) {
    _wasInside = inside;
    switch (m['t']) {
      case 'typing':
        // Another device of this identity typing is this person, not someone else.
        if (from == me) return;
        Typing.instance.heard(typingChat, from, on: m['on'] == true);
      case 'hi':
        // Another device of this identity is this person, not someone else here (counted with "here" otherwise).
        if (from == me) return;
        // What one of the circle says of themselves to pages is less than they told the circle ([_hiWeb]).
        if (channel.web != null && !_wasInside && _insiders.contains(from)) return;
        final was = present[from], drew = _drawnOf(from);
        present[from] = HangoutPerson(from,
            name: _shownName(from, bareName('${m['n'] ?? ''}')),
            username: m['u'] is String ? m['u'] as String : null,
            inVoice: m['a'] == true,
            guest: m['g'] == true,
            // The song they play to the call as its DJ: a guest is never one.
            music: m['mp'] is String && m['a'] == true && m['g'] != true ? String.fromCharCodes((m['mp'] as String).runes.take(HangoutPerson.musicMost)) : '',
            // What they show the call (GMFB-66): only while they are in it.
            camera: m['a'] == true && m['pv'] == 'c',
            screen: m['a'] == true && m['pv'] == 's',
            status: m['st'] is String ? String.fromCharCodes((m['st'] as String).runes.take(Me.statusMost)) : '',
            pictureHash: m['ph'] is String ? m['ph'] as String : '',
            // What they are playing, as their greeting says now (lib/games/game_activity.dart): none said, none.
            game: GameActivity.fromJson(m['ga']),
            // What their profile wears (lib/me/cosmetics.dart): ids alone, drawn from the art this build has.
            cosmetics: Cosmetics.fromJson(m['cx']) ?? Cosmetics.none,
            circle: channel.blend ? BlendTag.fromJson(m['cb']) : null);
        final tag = channel.blend ? BlendTag.fromJson(m['cb']) : null;
        if (tag != null) blendTags[from] = tag;
        if (m['u'] is String && (m['u'] as String).isNotEmpty) _heardUsername(from, m['u'] as String);
        _heardWorn(from, present[from]!.cosmetics);
        _tellGreeting(was, present[from]!, drew);
        // Come in asking who is here (a person's second device, whom the relay announces to nobody): told, once.
        if (m['q'] == true) _greet(from);
      case 'pic?':
        // Someone looking at this person's profile (it came to them alone: `to` above).
        // `p` the small one, for builds from before 0.10.4; `pp` the sharp one shown, for the rest.
        final mine = bare ? '' : Me.instance.picture, sharp = Me.instance.pictureSharp;
        if (mine.isNotEmpty) _say({'t': 'pic', 'to': from, 'p': mine, if (sharp != mine) 'pp': sharp});
      case 'pic':
        final p = m['p'], pp = m['pp'];
        if (p is String) {
          ProfilePictures.instance.keep(from, pp is String && pp.isNotEmpty ? pp : p, markOf: p);
          final asked = _askedPictures[from];
          if (asked != null && !asked.isCompleted) asked.complete(ProfilePictures.instance.of(from));
        }
      case 'sms?' || 'sms#':
        onSignal?.call(from, m);
      case 'msg':
        // Their words are here: they are not typing them any more.
        _firstHistory?.received();
        if (from != me) Typing.instance.heard(typingChat, from, on: false);
        final msg = HangoutMessage.fromJson(m, from);
        if (msg != null && channel.web != null) {
          if (inside) _keepInside([msg.id]);
          if (inside || member) {
            _keepProved([msg.id]);
          } else if (msg.files.isNotEmpty || msg.sticker != null) {
            // A page's visitor writes words; whatever else comes as one of theirs is no page's of ours.
            return;
          }
        }
        // A message in a thread takes Comment, which a feed's members have, and one in the chat Send messages.
        if (msg != null && roster.can(from, Perm.toWrite(msg.thread)) && _postsMessage(msg, isHistory: false)) {
          // Taken on the relay's word who sent it, as ever (an app from before signs nothing); signed, its seal checked
          // after, and the message taken out where it isn't its writer's. One that can't be is never taken.
          final jobs = m['sl'] == null ? null : _messageJobs(m, msg);
          if (m['sl'] != null && jobs == null) return;
          if (msg.circle != null) blendTags[from] = msg.circle!;
          void take() {
            _indexMessages();
            final fresh = !_moderation.isHeld(msg.id) && !_messageIds.contains(msg.id);
            _admit([msg]);
            _noteSaid();
            if (jobs != null && fresh) _vouch(msg, jobs);
          }

          final check = pays;
          if (check == null) {
            take();
          } else {
            // In a paid circle: shown once its receipt checks out (lib/circles/paid_circle.dart).
            _duringReplay(check(msg).then((ok) {
              if (!ok || _closedForPay) return;
              take();
            }, onError: (_) {}));
          }
        }
      case 'vote':
        if (_posts(from)) _heardVote(from, m);
      case 'votes':
        _heardVotes(from, m['v'], m['vs']);
      case 'react':
        _takeReaction(from, m);
      case 'tip':
        // A tip said on a message (GMFB-161): its badge counts it only once the relay says it was paid by them.
        if (_mayReact(from) && _takeTip(from, m['id'], m['tip'], m['n'])) _said(on: ['${m['id']}']);
      case 'reacts':
        _heardReactions(from, m['r'], m['rs']);
      case 'edit':
        // Only its writer's own word, from any of their devices: an edit from anyone else is no edit. Signed, only
        // once its seal is found to be theirs. Message-level posting policy (including delegated agents) is checked in
        // `_heardEdit` / `_withPendingEdit` once the target message is resolved.
        final id = '${m['id']}', text = m['x'], at = m['ed'], seal = m['sl'];
        if (text is! String || at is! int) return;
        final words = text.trim();
        final mentions = Mention.checked(Mention.listFromJson(m['mn'], text), words);
        if (seal == null) return _heardEdit(from, id, words, mentions, at, null);
        // Held already as edited then or later (the relay hands its kept packets over again): nothing to check.
        final held = _moderation.heldMessage(id) ?? messages.where((x) => x.id == id).firstOrNull;
        if (held != null && (held.edited ?? 0) >= at) return;
        final job = _editJob(from, id, at, words, mentions, seal);
        if (job != null) _checkThen([job], () => _heardEdit(from, id, words, mentions, at, seal as String));
      case 'del':
        // Signed, only once its seal is found to be theirs, and then kept to be handed on ([_tombs]).
        final id = '${m['id']}', seal = m['sl'];
        if (seal == null) return _heardDelete(from, id, null);
        // Taken already: nothing to check.
        if (_tombed(id)) return;
        final job = _deleteJob(from, id, seal);
        if (job != null) _checkThen([job], () => _heardDelete(from, id, seal as String));
      case 'dels':
        _heardDeletes(m['d']);
      case 'sync?':
        // A page asking, in a space open to websites: answered so it can read it, with nothing from before it was.
        _answeringWeb = channel.webOpen && channel.circle != null && !_wasInside;
        try {
          _answerSync(from, m);
        } finally {
          _answeringWeb = false;
        }
      case 'automod':
        _heardAutomod(m['a']);
      case 'agrev':
        final rev = AgentRevocation.fromJson(m['r']);
        if (rev != null && rev.principalId == from && AgentsManager.instance.hearRevocation(rev)) {
          notifyListeners();
        }
      case 'agrevs':
        if (m['r'] is List) {
          var changed = false;
          for (final item in (m['r'] as List).take(100)) {
            final rev = AgentRevocation.fromJson(item);
            if (rev != null && AgentsManager.instance.hearRevocation(rev)) changed = true;
          }
          if (changed) notifyListeners();
        }
      case 'amok':
        final a = AutomodApproval.fromJson(m['a']);
        if (a != null && a.by == from) {
          final existing = _existingForApproval(a.id);
          if (_moderation.wantsApproval(a, existing: existing, canApprove: _letsThrough, canPreempt: _moderator(a.by)) && a.signedIn(channel.chatRoom)) {
            _takeApproval(a, existing: existing);
          }
        }
      case 'amoks':
        if (m['a'] is List) {
          var ownCleared = false;
          try {
            for (final j in (m['a'] as List).take(approvalsKept)) {
              final a = AutomodApproval.fromJson(j);
              if (a == null) continue;
              final existing = _existingForApproval(a.id);
              if (!_moderation.wantsApproval(a, existing: existing, canApprove: _letsThrough, canPreempt: _moderator(a.by))) continue;
              if (a.signedIn(channel.chatRoom)) {
                final res = _moderation.takeApproval(a, existing: existing, canApprove: _letsThrough, verdictOf: _verdict, save: false);
                if (res.releaseHeld) _release(a.id);
                if (res.ownCleared) ownCleared = true;
              }
            }
          } finally {
            _moderation.saveApprovals();
          }
          if (ownCleared) notifyListeners();
        }
      case 'hist':
        // Handed on as the circle's: all of it is, but what the one handing it on heard where pages did (`pu`). An app
        // from before says none of that, so none of what it hands on goes to a page from here.
        if (inside && channel.web != null && m['m'] is List) {
          _indexMessages();
          _keepInside([for (final x in m['m'] as List) if (x is Map && x['pu'] != 1 && !_messageIds.contains(x['id'])) '${x['id']}']);
        }
        if (inside && channel.web != null && m['m'] is List) _keepProved([for (final x in m['m'] as List) if (x is Map && x['mb'] == 1) '${x['id']}']);
        _heardHistory(from, m['m']);
      case 'roster':
        // In a space open to websites, what pages go by; the app has the circle's own list.
        if (channel.web != null) return _heardWebRoster(m['r']);
        final r = Roster.fromJson(m['r']);
        if (r != null && r.version > roster.version && r.trustedFor(channel.owner)) _take(r);
      case 'about':
        _heardAbout(m['a']);
      case 'pin':
        _heardPin(m['p']);
      case 'mute':
        if ((roster.can(from, Perm.muteOthers) && roster.outranks(from, '${m['who']}')) || _blendMod(from, '${m['who']}')) _applyMute('${m['who']}', m['on'] == true);
      case 'kick':
        if ((roster.can(from, Perm.removeMembers) && roster.outranks(from, me)) || (channel.blend && (mayModerate?.call(from, me, blendTag?.call()) ?? false))) {
          putOut = roster.banned.contains(me) ? 'You were banned from this space.' : 'You were removed from this space.';
          onRoster?.call(roster);
          notifyListeners();
        }
      case 'blend' || 'blend?' || 'blend-hi' || 'blend-bye':
        if (channel.blend) onBlend?.call(from, m);
    }
  }

  /// How much of an answer is said in the turn it is asked for ([_answerSync]), in bytes: all of most answers.
  static const _answerAtOnce = 16 * 1024;

  /// The answers there is more to say of, the one that has waited longest first, and what says more of it.
  final List<_Answer> _answering = [];
  Timer? _nextAnswer;

  /// Hands [from] what they lack of what is held here, by what they asked ('sync?'): them alone, where the relay can
  /// ([OneRoute]). A little of it goes at once; the rest of a longer one a packet a turn. A busy space's is dozens of
  /// packets, each to be made, sealed and sent, and until all of them were nothing was drawn or heard here.
  void _answerSync(String from, Map<String, dynamic> m) {
    final a = (to: from, web: _answeringWeb, packets: _answerTo(from, m, web: _answeringWeb).iterator);
    if (!_sayMore(a, _answerAtOnce)) return;
    _answering.add(a);
    _nextAnswer ??= Timer(Duration.zero, _sayNext);
  }

  /// A packet more of the answer that has waited longest.
  void _sayNext() {
    _nextAnswer = null;
    final a = _answering.removeAt(0);
    if (_mayGoOn(a) && _sayMore(a)) _answering.add(a);
    if (_answering.isNotEmpty) _nextAnswer = Timer(Duration.zero, _sayNext);
  }

  /// Whether the rest of [a] is still to be said: not once this device has fallen out of the room, nor to someone banned
  /// or put out of the circle since they asked, nor to a page once the space is closed to websites.
  bool _mayGoOn(_Answer a) => !_dropped && (!a.web || channel.webOpen) && !roster.banned.contains(a.to) && !(shut?.call(a.to) ?? false);

  /// Whether this is a browser's page that nobody is looking at: it is given a turn a second, and after some minutes
  /// one a minute, so whoever came in would wait that long for each packet; and nothing is drawn there to hold up.
  static bool get _pageAway {
    if (!(pageForTest ?? PlatformInfo.isWeb)) return false;
    AppSeen.follow();
    return !AppSeen.now.value;
  }

  /// For a test: whether this is a browser's page.
  @visibleForTesting
  static bool? pageForTest;

  /// Says more of [a]: a packet, and more while they are under [most] bytes in all; all there is in a page nobody is
  /// looking at ([_pageAway]). False once there is no more, or where the next can't be made: that ends this answer, not
  /// those waiting behind it, nor [close], which says the rest.
  bool _sayMore(_Answer a, [int most = 0]) {
    final all = _pageAway;
    _answeringWeb = a.web;
    try {
      var said = 0;
      do {
        if (!a.packets.moveNext()) return false;
        final what = a.packets.current, words = utf8.encode(jsonEncode(what));
        _say(what, to: a.to, words: words);
        said += words.length;
      } while (all || said < most);
      return true;
    } catch (_) {
      return false;
    } finally {
      _answeringWeb = false;
    }
  }

  /// What [from] lacks of what is held here, by what they asked ([m]), in the packets it goes in; [web]: only what a
  /// page may read. Which messages those are is settled as they ask, and each packet made as it is come to.
  Iterable<Map<String, Object?>> _answerTo(String from, Map<String, dynamic> m, {required bool web}) sync* {
    final held = messages, answers = _answers(from);
    final told = web ? [for (final x in held) if (!_circlesOwn({'t': 'msg', ...x.toJson()})) x] : held;
    if (web) {
      _loadWebRoster();
      final r = _webRoster, e = m['e'] is int ? m['e'] as int : 0, v = m['v'] is int ? m['v'] as int : 0;
      if (r != null && (r.epoch > e || (r.epoch == e && r.version > v))) yield {'t': 'roster', 'to': from, 'r': r.json};
    }
    if (answers) {
      final marked = channel.webOpen && !web;
      final members = marked ? {for (final x in told) if (fromCircle(x)) x.id} : const <String>{};
      // What can be handed on: this device's own person's, as ever, and anyone else's that came signed whole. Anyone
      // else's unsigned would be passed over by
      // whoever got it (and by 0.13.61, which takes only the answerer's own).
      final missed = [for (final x in missedBy(told, m)) if (samePerson(x.from, me)) (x.handable ? x : x.copyWith(unsealed: true)) else if (x.handable) x];
      // In as many packets as it takes: one packet holds 60 KB, and a message with files carries their small
      // pictures, so what was missed all in one could be too big to go at all.
      // The newest it can keep, where it lacks more; then those of them changed since they asked.
      for (var next = missed.length > answerMost ? missed.sublist(missed.length - answerMost) : missed; next.isNotEmpty;) {
        final changed = <HangoutMessage>[];
        for (final lot in histLots(next)) {
          final still = identical(messages, held) ? lot : _stillSo(lot, changed);
          if (still.isEmpty) continue;
          yield {'t': 'hist', 'to': from, 'm': marked ? [for (final x in still) _insideIds.contains(x['id']) ? x : {...x, 'pu': 1, if (members.contains(x['id'])) 'mb': 1}] : still};
        }
        next = changed;
      }
      // Every vote in the polls it has, after them, with their seals beside them (`vs`): an older build has no case
      // for `votes` and passes over it.
      final votes = _votesOf(told), voteSeals = _voteSealsOf(votes);
      for (final lot in _lots(votes)) {
        yield {'t': 'votes', 'to': from, 'v': lot, 'vs': _sealsBeside(lot, voteSeals)};
      }
      // And the reactions on what it has, the same way (`rs`): an older build has no case for `reacts`.
      final ids = {for (final x in told) x.id};
      final reacted = reactions.toJson(ids, (person, seal) => samePerson(person, me) || seal != null), reactionSeals = reactions.sealsJson(reacted);
      for (final lot in _lots(reacted)) {
        yield {'t': 'reacts', 'to': from, 'r': lot, 'rs': _sealsBeside(lot, reactionSeals)};
      }
      // And the signed deletions of what it says it holds, so that what was taken away while it was gone goes
      // (an older build has no case for `dels`).
      final have = m['have'];
      if (have is List && _tombs.isNotEmpty) {
        final marks = {for (final h in have) '$h'};
        final dels = [for (final t in _tombs) if (t.seal case final seal? when marks.contains(syncMark(t.id)) && !(web && _insideIds.contains(t.id))) {'id': t.id, 'by': t.by, 'sl': seal}];
        for (var i = 0; i < dels.length; i += 200) {
          yield {'t': 'dels', 'to': from, 'd': dels.sublist(i, math.min(i + 200, dels.length))};
        }
      }
      if (!web) {
        final revs = AgentsManager.instance.revocations;
        if (revs.isNotEmpty) {
          yield {'t': 'agrevs', 'to': from, 'r': [for (final rev in revs.take(100)) rev.toJson()]};
        }
      }
    }
    // Its description, its pin and its own roster are the circle's: none of them to a page.
    if (!web) yield* _answerCard(from, m);
    // The automod's: its rules where newer, and every approval held (each signed by its moderator, whoever passes it on),
    // for the messages the relay hands a newcomer. An older build has no case for either and passes over them.
    final am = _moderation.ownAutomod;
    final ame = m['ame'] is int ? m['ame'] as int : 0, amv = m['amv'] is int ? m['amv'] as int : 0;
    if (am != null && (am.epoch > ame || (am.epoch == ame && am.version > amv))) yield {'t': 'automod', 'to': from, 'a': am.toJson()};
    if (answers && _moderation.hasApprovals) {
      // To a page, those of what it is handed alone: an approval names its message, and holds a hash of its words.
      final ids = web ? {for (final x in told) x.id} : null;
      for (final batch in _moderation.approvalSyncBatches(onlyMessageIds: ids)) {
        yield {'t': 'amoks', 'to': from, 'a': batch};
      }
    }
  }

  /// What of [lot], made of what was held as someone asked ([_answerTo]), still goes as it was made: not what was taken
  /// away, or found to be a forgery, since. What was changed since is left for [changed], as it is now: the change was
  /// said in the room, but a page passes over one to a message it hasn't got yet (the app keeps it: [_pendingEdits]),
  /// and would show the words from before.
  List<Map<String, Object>> _stillSo(List<Map<String, Object>> lot, List<HangoutMessage> changed) {
    final now = _heldOf({for (final x in lot) x['id']}), still = <Map<String, Object>>[];
    for (final x in lot) {
      if (_gone[x['id']] == x['f'] || _refused.contains('${x['id']}|${x['f']}')) continue;
      final m = now[x['id']];
      // As it was, where the change can't be handed on: someone else's that came unsigned, or this device's own still to
      // be signed, which is said after this.
      final own = m != null && samePerson(m.from, me) && (m.seal == null || m.editSeal != null);
      if (m == null || m.from != x['f'] || m.edited == x['ed'] || !(m.handable || own)) {
        still.add(x);
      } else {
        changed.add(m.handable ? m : m.copyWith(unsealed: true));
      }
    }
    return still;
  }

  /// The space's roster, description and pin, where [from] has older ones.
  Iterable<Map<String, Object?>> _answerCard(String from, Map<String, dynamic> m) sync* {
    // The roster comes from everyone who has a newer one, not the one answerer: it is small, and checked by its
    // signature whoever sends it.
    if (roster.sig != null && (m['v'] is! int || roster.version > (m['v'] as int))) yield {'t': 'roster', 'to': from, 'r': roster.toJson()};
    // The description the same way, after the roster that trusts its writer. An older build's sync? has no `av`
    // and gets it anyway; it has no case for `about` and passes over it (this switch has no default).
    final a = _about;
    if (a != null && (m['av'] is! int || a.version > (m['av'] as int))) yield {'t': 'about', 'to': from, 'a': a.toJson()};
    // And the pin (GMFB-134): an older build has no case for `pin` and passes over it.
    final p = _pin;
    if (p != null && (m['pv'] is! int || p.version > (m['pv'] as int))) yield {'t': 'pin', 'to': from, 'p': p.toJson()};
  }

  /// Gone: a post whose receipt is still being checked is not added after.
  bool _closedForPay = false;

  @override
  void dispose() {
    _closedForPay = true;
    _outbox.dispose();
    unawaited(close());
    super.dispose();
  }
}

/// What someone who came in is still to be told ([HangoutRoom._answerSync]): whom, whether they are a website's page,
/// and what is left of it.
typedef _Answer = ({String to, bool web, Iterator<Map<String, Object?>> packets});

/// Someone in a hangout's chat room, as they said they are.
@immutable
class HangoutPerson {
  const HangoutPerson(this.id, {this.name = '', this.username, this.inVoice = false, this.guest = false, this.music = '', this.camera = false, this.screen = false, this.status = '', this.pictureHash = '', this.game, this.cosmetics = Cosmetics.none, this.circle, this.heard = true});
  final String id;

  /// Whether this is what they said: false between the relay's word that they came and their greeting, when nothing is
  /// known of them but that they are here.
  final bool heard;

  /// The circle they speak from in a blend, as their greeting said (lib/circles/blend.dart); null elsewhere.
  final BlendTag? circle;
  final String name;
  final String? username;

  /// How they are now, and a mark of their picture (ProfilePictures.hashOf), as their greeting said; '' for none. The
  /// picture itself is asked of them when someone looks at their profile ([HangoutRoom.pictureOf]).
  final String status;
  final String pictureHash;

  /// What they said they are playing, when they last greeted the room; null for nothing.
  final GameActivity? game;

  /// What their profile wears, as their greeting said.
  final Cosmetics cosmetics;
  final bool inVoice;
  final bool guest;

  /// The song they play to the space's call (lib/voice/spotify.dart), in words; '' for none.
  final String music;

  /// In the space's call with their camera on, or sharing their screen there (`pv` in their greeting, GMFB-66): for the
  /// lists of who is in a call as seen from outside it. Never both: a shared screen is sent in the camera's place.
  final bool camera, screen;
  static const musicMost = 120;

  /// Whether [other] says the same of itself in every word.
  bool saysAs(HangoutPerson other) => _words == other._words;
  Object get _words => (id, heard, name, username, inVoice, guest, music, camera, screen, status, pictureHash, game, cosmetics, circle);
}

/// One message in a hangout's chat: words, and since 2026-11-18 files, a sticker or a voice message with them.
///
/// **On the wire** `{id, x, at, n}`, and with something besides words `w` (the words), `a` (the files, each a
/// [SpaceFile]'s description less who and when, which the message says), `st` (a sticker's name, `love-03`: the
/// sticker is in every app already, so nothing goes up) and `vo` (the one file is a voice message) with `wf` ([VoiceShape], how loud it is as it goes). A build from before
/// reads only `x`, so there it is a line saying what came ([fallback]: "📎 photo.jpg", "Sticker"), the words under it.
///
/// Since 2026-11-19 `mn`, who its words mention ([Mention]: `[start, length, id]` each, counted in the words): a build
/// from before reads the "@Name" in the words as words, and so does anyone where a mention does not check out.
///
/// **The files** are sealed and kept on the relay under the space's own seed, as a Files space's are
/// (lib/files/files_store.dart, [ChatUploads]), but never written in its list: only the message knows of them.
@immutable
class HangoutMessage {
  const HangoutMessage({required this.id, required this.from, required this.name, required this.text, required this.at, this.files = const [], this.sticker, this.voice = false, this.shape, this.mentions = const [], this.poll, this.note, this.edited, this.reply, this.thread, this.circle, this.paid, this.cards = const [], this.agent, this.seal, this.sealedWords, this.editSeal});
  final String id;

  /// Its writer's seal on it (`sl`, lib/voice/space_seals.dart: their key and signature, in base64), so that any device
  /// can hand it on in a history answer and whoever gets it can tell it is theirs. Null where it came unsigned (an
  /// app from before it), which is shown here and
  /// handed on by nobody but its writer. A build from before reads none of it.
  final String? seal;

  /// Where it was edited after it was sealed: the hash of the words [seal] covers (`sh`, SpaceSeals.wordsHash), and the
  /// seal of its newest edit over the words it has now (`se`). Null where never edited, or the edit came unsigned.
  final String? sealedWords, editSeal;

  /// Whether it can be handed on to someone who checks: sealed, and where edited, its edit sealed too.
  bool get handable => seal != null && (edited == null || (editSeal != null && sealedWords != null));

  /// In a blend, the circle its writer wrote from (`cb`, lib/circles/blend.dart): drawn as a tag beside their name. A
  /// build from before reads none.
  final BlendTag? circle;

  /// Who wrote it (their id on the hub, as the hub said), and the name they wrote it under.
  final String from;
  final String name;

  /// The words: all of it for a message of words, any that went with files or a sticker otherwise (often none).
  final String text;

  /// When, in milliseconds since 1970, by the writer's clock.
  final int at;

  /// Pictures, videos, GIFs and any other files with it, at most [mostFiles]; who added them is [from].
  final List<SpaceFile> files;

  /// A sticker the app carries, by its name (stickerName in lib/stickers.dart).
  final String? sticker;

  /// Its one file is a voice message, recorded in the chat.
  final bool voice;

  /// How loud that voice message is from start to end, as the microphone heard it (`wf`, since 2026-12-22): what it is
  /// drawn as. Not in its seal: whoever hands it on could only draw it wrong. A build from before reads none of it.
  final VoiceShape? shape;

  /// Who its words mention, by where each "@Name" is in [text]; only ones that check out against it (Mention.checked).
  final List<Mention> mentions;

  /// A poll, whose question is [text] (lib/voice/polls.dart); null for any other message.
  final PollSpec? poll;

  /// What a plugin is saying, for it to draw as a card (packages/uplink_plugin_sdk/lib/plugin_note.dart); [text] is the same in words, which
  /// is what a build without the plugin shows. Since 2026-11-19 (`pn`).
  final PluginChatNote? note;

  /// When its writer last changed its words (ms), or null where never (`ed`).
  final int? edited;

  /// The message it answers, as it was when answered (`rp`; GMFB-13, @jerbo: "Please add a reply feature for messages
  /// sent in group chats so I can specifically call out an individual"): a build from before shows the words alone.
  final SpaceReply? reply;

  /// The message whose thread this is in, by its id (`th`; GMFB-36, from the Uplink gap review: threads were promised
  /// in Uplink #1434): shown in that thread's panel, not in the chat. It quotes that message too ([reply]), so a build
  /// from before shows it in the chat as a reply to it.
  final String? thread;

  /// In a paid circle where posts cost, its receipt (`pr`, lib/circles/paid_circle.dart SpendReceipt): what its writer's
  /// wallet signed for it. Readers show it only where it pays its way (HangoutRoom.pays). A build from before keeps it as
  /// it came, and shows the post.
  final Map<String, Object?>? paid;

  /// Cards under its words, put there by an app built on Uplink with the SDK (`em`, lib/voice/message_card.dart): a
  /// trade, an order. Never with files, a sticker or a poll. A build from before shows a line for each, from `x`.
  final List<MessageCard> cards;

  /// Signed delegation attribution (`ag`, lib/agents/agent.dart) when written by
  /// a delegated agent on behalf of a human principal. Older builds ignore it
  /// and display the fallback `n` ("Agent (via Human)").
  final AgentAttribution? agent;

  /// Whether it may be edited at all: words, or files with words; not a poll, a sticker or a plugin's note.
  bool get editable => poll == null && sticker == null && note == null && !voice;

  /// Whether it mentions [id].
  bool mentionsOf(String id) => Mention.names(mentions, id);

  /// The most files one message carries, and the most words beside them (the message, its small pictures and its words
  /// twice over, in [fallback] and `w`, must go in one of the hub's packets).
  static const mostFiles = 10;
  static const mostWordsWith = 2000;

  /// A sticker's name as it travels: its pack and its number.
  static final stickerPattern = RegExp(r'^[a-z]{1,24}-[0-9a-z_]{1,24}$');

  /// Something besides words.
  bool get extras => files.isNotEmpty || sticker != null || poll != null || cards.isNotEmpty;

  /// What came, in a line: what a build from before shows, and a preview where there are no words.
  String get what {
    if (sticker != null) return 'Sticker';
    if (poll != null) return '📊 Poll';
    if (voice) return '🎤 Voice message';
    if (files.isEmpty) return cards.isEmpty ? '' : cards.first.head;
    final names = [for (final f in files) f.name];
    if (names.length <= 3) return '📎 ${names.join(', ')}';
    return '📎 ${names.take(2).join(', ')} and ${names.length - 2} more';
  }

  /// `x` for a build from before attachments: what came, and the words under it.
  /// With cards, a line for each and then the words, as the SDK writes it (MessageCard.fallback).
  String get fallback => !extras ? text : (cards.isNotEmpty ? MessageCard.fallback(text, cards) : (text.isEmpty ? what : '$what\n$text'));

  /// The message in a line, for a list's preview: its words, or what came.
  /// Record call's line without its emoji (GMFB-43): the chat draws an icon there, and a preview is words alone.
  String get summary => !extras ? (PluginChatNote.recordingLine(text)?.words ?? text) : (text.isEmpty ? what : '$what · $text');

  /// The same message with its files, or its words, mentions and time of editing, changed; or its seals (a changed
  /// message keeps those it had unless given others: whoever changes what they cover says so).
  HangoutMessage copyWith({List<SpaceFile>? files, String? text, List<Mention>? mentions, int? edited, String? seal, String? sealedWords, String? editSeal, bool unsealed = false}) => HangoutMessage(
        id: id,
        from: from,
        name: name,
        text: text ?? this.text,
        at: at,
        files: files ?? this.files,
        sticker: sticker,
        voice: voice,
        shape: shape,
        mentions: mentions ?? this.mentions,
        poll: poll,
        note: note,
        edited: edited ?? this.edited,
        reply: reply,
        thread: thread,
        circle: circle,
        paid: paid,
        cards: cards,
        agent: agent,
        seal: unsealed ? null : (seal ?? this.seal),
        sealedWords: unsealed ? null : (sealedWords ?? this.sealedWords),
        editSeal: unsealed ? null : (editSeal ?? this.editSeal),
      );

  /// The same message with its words made [text] (with [mentions]) at [at]: [sealedWords] the hash of the words its own
  /// seal covers, and [editSeal] the edit's own seal, or none where it came unsigned.
  HangoutMessage withEdit(String text, List<Mention> mentions, int at, {String? sealedWords, String? editSeal}) => HangoutMessage(
        id: id,
        from: from,
        name: name,
        text: text,
        at: this.at,
        files: files,
        sticker: sticker,
        voice: voice,
        shape: shape,
        mentions: mentions,
        poll: poll,
        note: note,
        edited: at,
        reply: reply,
        thread: thread,
        circle: circle,
        paid: paid,
        cards: cards,
        agent: agent,
        seal: seal,
        sealedWords: seal == null ? null : sealedWords,
        editSeal: editSeal,
      );

  /// The same message as it is fit to show: under another name, with another quote, with no plugin's card
  /// (HangoutRoom, where the automod finds its own unfit). Without its seals: they cover the name, the quote and the
  /// card it came with, so this copy couldn't be told from a forgery by whoever it was handed on to.
  HangoutMessage fit({required String name, required SpaceReply? reply, required PluginChatNote? note}) => HangoutMessage(
        id: id,
        from: from,
        name: name,
        text: text,
        at: at,
        files: files,
        sticker: sticker,
        voice: voice,
        shape: shape,
        mentions: mentions,
        poll: poll,
        note: note,
        edited: edited,
        reply: reply,
        thread: thread,
        circle: circle,
        paid: paid,
        cards: cards,
        agent: agent,
      );

  /// The same message with its receipt ([paid]).
  HangoutMessage withPaid(Map<String, Object?> receipt) => HangoutMessage(
        id: id,
        from: from,
        name: name,
        text: text,
        at: at,
        files: files,
        sticker: sticker,
        voice: voice,
        shape: shape,
        mentions: mentions,
        poll: poll,
        note: note,
        edited: edited,
        reply: reply,
        thread: thread,
        circle: circle,
        paid: receipt,
        cards: cards,
        agent: agent,
      );

  /// As said in the room (the class comment has the fields). Who wrote it is not in it: the hub says who sent it.
  Map<String, Object> toJson() => {
        'id': id,
        'x': fallback,
        'at': at,
        'n': name,
        if (extras) 'w': text,
        // Who added each file and when are the message's own, so they are not said again for every one.
        if (files.isNotEmpty) 'a': [for (final f in files) f.toJson()..remove('u')..remove('at')],
        'st': ?sticker,
        if (voice && files.isNotEmpty) 'vo': 1,
        if (voice && files.isNotEmpty) 'wf': ?shape?.said,
        if (mentions.isNotEmpty) 'mn': [for (final m in mentions) m.toJson()],
        if (poll != null) 'pl': poll!.toJson(),
        if (poll?.shown ?? false) 'pw': 1,
        if (note != null) 'pn': note!.toJson(),
        'ed': ?edited,
        if (reply != null) 'rp': reply!.toJson(),
        'th': ?thread,
        if (circle != null) 'cb': circle!.toJson(),
        if (paid != null) 'pr': {for (final e in paid!.entries) if (e.value != null) e.key: e.value!},
        if (cards.isNotEmpty) 'em': [for (final c in cards) c.toJson()],
        if (agent != null) 'ag': agent!.toJson(),
        'sl': ?seal,
        'sh': ?sealedWords,
        'se': ?editSeal,
      };

  /// From what [from] said: its id, words and time; null where it is not a message. A message whose files and sticker
  /// can't be read is shown as a build from before shows it, by its `x`.
  static HangoutMessage? fromJson(Map<String, dynamic> j, String from) {
    assert(++parsed > 0);
    if (j['id'] is! String || j['x'] is! String || j['at'] is! int) return null;
    final at = j['at'] as int;
    final name = j['n'] is String ? bareName(j['n'] as String) : '';
    final files = <SpaceFile>[
      if (j['a'] is List)
        for (final a in (j['a'] as List).take(mostFiles))
          if (a is Map) ?SpaceFile.fromJson({...a, 'u': name}, by: from, at: at),
    ];
    final st = j['st'];
    final sticker = st is String && stickerPattern.hasMatch(st) ? st : null;
    // A poll is its question and answers alone: no files or sticker with it.
    final poll = sticker == null && files.isEmpty ? PollSpec.fromJson(j['pl'], shown: j['pw'] == 1) : null;
    // An app's cards (lib/voice/message_card.dart) go with words alone: a message may be cards and no words.
    final cards = sticker == null && files.isEmpty && poll == null ? MessageCard.listFromJson(j['em']) : const <MessageCard>[];
    final extras = files.isNotEmpty || sticker != null || poll != null || cards.isNotEmpty;
    final raw = extras ? (j['w'] is String ? j['w'] as String : '') : j['x'] as String;
    final text = raw.trim();
    if (text.isEmpty && (!extras || poll != null)) return null;
    final most = poll != null ? PollSpec.questionMost : (extras && cards.isEmpty ? mostWordsWith : 4000);
    final kept = text.length > most ? text.substring(0, most) : text;
    // Counted in the words as they came, then in the words as kept: trimmed and cut short, a mention past the cut goes.
    final lead = raw.length - raw.trimLeft().length;
    final mentions = Mention.listFromJson(j['mn'], raw).map((m) => m.moved(-lead)).toList();
    return HangoutMessage(
      id: j['id'] as String,
      from: from,
      name: name,
      text: kept,
      at: at,
      files: sticker != null ? const [] : files,
      sticker: sticker,
      voice: j['vo'] == 1 && files.length == 1 && sticker == null,
      shape: j['vo'] == 1 && files.length == 1 && sticker == null ? VoiceShape.read(j['wf']) : null,
      mentions: Mention.checked(mentions, kept),
      poll: poll,
      // A plugin's note is words with a card over them: never with files, a sticker or a poll.
      note: extras ? null : PluginChatNote.fromJson(j['pn']),
      edited: j['ed'] is int ? j['ed'] as int : null,
      reply: SpaceReply.fromJson(j['rp']),
      thread: j['th'] is String && (j['th'] as String).isNotEmpty && (j['th'] as String).length <= 64 && j['th'] != j['id'] ? j['th'] as String : null,
      circle: BlendTag.fromJson(j['cb']),
      paid: j['pr'] is Map && (j['pr'] as Map).length <= 4 ? (j['pr'] as Map).map((k, v) => MapEntry('$k', v)) : null,
      cards: cards,
      agent: AgentAttribution.fromJson(j['ag']),
      // As they came, to be checked where it matters (HangoutRoom): a seal that isn't one is not one of its writer's.
      seal: _sealField(j['sl'], 200),
      sealedWords: _sealField(j['sh'], 64),
      editSeal: _sealField(j['se'], 200),
    );
  }

  static String? _sealField(Object? v, int most) => v is String && v.isNotEmpty && v.length <= most ? v : null;

  /// As kept on the device and handed over in a history: [toJson] with who wrote it (`f`).
  Map<String, Object> toStored() {
    assert(++storedMade > 0);
    return {...toJson(), 'f': from};
  }

  /// How many times [toStored] was asked for on this isolate, and [fromJson], for a test that counts them.
  @visibleForTesting
  static int storedMade = 0, parsed = 0;
}

/// A file on its way up for a message in a space's chat ([OutgoingMessage]): where it is here, and how far it has got.
class OutgoingFile {
  OutgoingFile({required this.path, required this.name, required this.size, required this.mime, this.owned = false});

  /// Where it is on this device; [owned]: a copy the app made (a phone's pick, a recording), let go once it is up.
  final String path;
  final bool owned;
  final String name;
  final int size;
  final String mime;

  /// From 0 to 1, as it goes up.
  double progress = 0;

  /// What it waits for (the relay, out of reach), while it waits: it goes on by itself.
  String? waiting;

  /// Why it stopped, where it did; and whether a try again could mend that.
  String? error;
  bool retryable = true;

  /// Once it is all there: what the message carries of it.
  SpaceFile? file;

  /// What [ChatUploads] keeps of it between tries.
  Object? handle;

  FileKind get kind => FileKind.of(name, mime);
}

/// A message with files, shown in the chat while they go up: sent once all of them are there, kept
/// with a try again where one fails. Only on this device, and only while the app is open. It tells of each step they
/// take, to the row that shows them (lib/ui/space_chat_files.dart SpaceOutgoing): the room, which tells everyone, says
/// only that one starts, is up, stopped or is let go of. Never disposed of: it goes with the last row that holds it.
class OutgoingMessage extends ChangeNotifier {
  OutgoingMessage({required this.id, required this.text, required this.files, required this.at, this.voice = false, this.shape, this.mentions = const [], this.reply, this.thread});
  final String id;

  /// The message whose thread it goes in (GMFB-36), or null for one of the space's own: shown in that thread while it
  /// is on its way, not in the chat.
  final String? thread;

  /// The message it answers, where it does (GMFB-13).
  final SpaceReply? reply;
  final String text;

  /// Who [text] mentions, counted in [text].
  final List<Mention> mentions;
  final List<OutgoingFile> files;
  final int at;
  final bool voice;

  /// How loud it is from start to end, where it is a voice message.
  final VoiceShape? shape;

  /// Why it wasn't sent, where all its files went up and the message itself was refused.
  String? error;

  /// A file of it got further, or waits, or goes on.
  void moved() => notifyListeners();

  /// Whether it stopped (the message refused, or any file), and whether trying again could mend it.
  bool get failed => error != null || files.any((f) => f.error != null);
  bool get retryable => error == null && files.every((f) => f.error == null || f.retryable);

  /// How far all of it has got, by size.
  double get progress {
    final total = files.fold<int>(0, (n, f) => n + f.size);
    if (total <= 0) return files.every((f) => f.file != null) ? 1 : 0;
    return files.fold<double>(0, (n, f) => n + (f.file != null ? 1 : f.progress) * f.size) / total;
  }
}

/// What sends a chat's files up, sealed, into the space's own storage on the relay (FilesStore in the app; a test's
/// own in a test).
abstract class ChatUploads {
  /// [f] up into [c]'s storage: its description once it is all there, with a small picture of no more than
  /// [thumbMost] bytes where it is a picture or a video. [moved] is told as it goes; it fails with why where it stops,
  /// and asked again for the same [f], goes on from where it got to.
  Future<SpaceFile> uploadForChat(VoiceChannel c, OutgoingFile f, {required String byName, required int thumbMost, required void Function() moved});

  /// Stops [f] and lets go of what of it is on the relay.
  void drop(OutgoingFile f);
}

/// A space's description: its words, numbered and signed by the owner or an admin, as the roster is but apart from it
/// ([HangoutRoom.about]). On the wire, in the space's chat room: `{t: about, a: {d, v, by, k, s}}`.
@immutable
class SpaceAbout {
  const SpaceAbout({required this.text, required this.version, required this.by, required this.byKey, required this.sig});

  /// Up to this many characters.
  static const most = 300;

  final String text;
  final int version;

  /// Who signed it: their id on the hub, their public key (hex), their signature (hex) over [signedBytes].
  final String by;
  final String byKey;
  final String sig;

  /// The bytes signed: domain-separated, and naming the space's chat room so an about can't be carried to another.
  static List<int> signedBytes(String room, String text, int version, String by, String byKey) =>
      utf8.encode('ghost-hangout about|${jsonEncode({'c': room, 'd': text, 'v': version, 'by': by, 'k': byKey})}');

  /// A description signed with [sign], by the holder of [publicKey] whose id is [by].
  static Future<SpaceAbout> sign(String room, String text, int version, String by, Uint8List publicKey, Future<Uint8List> Function(List<int>) sign) async {
    final key = NetCrypto.hex(publicKey);
    final s = await sign(signedBytes(room, text, version, by, key));
    return SpaceAbout(text: text, version: version, by: by, byKey: key, sig: NetCrypto.hex(s));
  }

  Map<String, Object> toJson() => {'d': text, 'v': version, 'by': by, 'k': byKey, 's': sig};

  /// From its JSON; null where a field is missing, the words are over [most], or the version is below 1. Not yet
  /// checked: see [trustedFor].
  static SpaceAbout? fromJson(Object? j) {
    if (j is! Map || j['d'] is! String || j['v'] is! int || j['by'] is! String || j['k'] is! String || j['s'] is! String) return null;
    if ((j['d'] as String).length > most || (j['v'] as int) < 1) return null;
    return SpaceAbout(text: j['d'] as String, version: j['v'] as int, by: j['by'] as String, byKey: j['k'] as String, sig: j['s'] as String);
  }

  /// Whether to believe it in the space whose chat room is [room], by [roster]: signed by the key it names, and that
  /// key the owner's or an admin's the owner made (Roster.canManage, which checks the owner's grant).
  bool trustedFor(String room, Roster roster) {
    if (!roster.hasOwner) return false;
    try {
      final k = NetCrypto.unhex(byKey);
      if (NetCrypto.idOf(k) != by) return false;
      // Remembered, as the pin's: asked again at every roster taken.
      if (!NetCrypto.verifyOnce(k, signedBytes(room, text, version, by, byKey), NetCrypto.unhex(sig))) return false;
    } catch (_) {
      return false;
    }
    return roster.canManage(by);
  }
}

/// The message pinned over a space's messages (GMFB-134; [HangoutRoom.pinned]): its id ('' for none), numbered and
/// signed by the owner or an admin, as a description is ([SpaceAbout]). On the wire: `{t: pin, p: {m, v, by, k, s}}`.
@immutable
class SpacePin {
  const SpacePin({required this.id, required this.version, required this.by, required this.byKey, required this.sig});

  /// A message's id is no longer than this.
  static const most = 64;

  final String id;
  final int version;
  final String by;
  final String byKey;
  final String sig;

  static List<int> signedBytes(String room, String id, int version, String by, String byKey) =>
      utf8.encode('ghost-hangout pin|${jsonEncode({'c': room, 'm': id, 'v': version, 'by': by, 'k': byKey})}');

  static Future<SpacePin> sign(String room, String id, int version, String by, Uint8List publicKey, Future<Uint8List> Function(List<int>) sign) async {
    final key = NetCrypto.hex(publicKey);
    final s = await sign(signedBytes(room, id, version, by, key));
    return SpacePin(id: id, version: version, by: by, byKey: key, sig: NetCrypto.hex(s));
  }

  Map<String, Object> toJson() => {'m': id, 'v': version, 'by': by, 'k': byKey, 's': sig};

  static SpacePin? fromJson(Object? j) {
    if (j is! Map || j['m'] is! String || j['v'] is! int || j['by'] is! String || j['k'] is! String || j['s'] is! String) return null;
    if ((j['m'] as String).length > most || (j['v'] as int) < 1) return null;
    return SpacePin(id: j['m'] as String, version: j['v'] as int, by: j['by'] as String, byKey: j['k'] as String, sig: j['s'] as String);
  }

  /// Signed by the key it names, and that key the owner's or an admin's ([Roster.canManage]).
  bool trustedFor(String room, Roster roster) {
    if (!roster.hasOwner) return false;
    try {
      final k = NetCrypto.unhex(byKey);
      if (NetCrypto.idOf(k) != by) return false;
      if (!NetCrypto.verifyOnce(k, signedBytes(room, id, version, by, byKey), NetCrypto.unhex(sig))) return false;
    } catch (_) {
      return false;
    }
    return roster.canManage(by);
  }
}

/// A store that keeps a space's pin too ([SpacePin] as JSON).
abstract class HangoutPinStore {
  String? pinOf(String room);
  void keepPin(String room, String pin);
}

/// A message the automod held or blocked ([HangoutRoom.heldMessages]), and why.
@immutable
class HeldMessage {
  const HeldMessage(this.message, this.verdict);
  final HangoutMessage message;
  final AutomodVerdict verdict;
}

/// What the automod reads of [m], and what an approval of it covers ([AutomodApproval.words]): its words, a poll's
/// answers, its files' names, then each card's title (its kind where it has none, which is what is shown), words,
/// footer, facts and buttons; the empty ones left out, each on a line of its own. The SDK reads the same, in this order
/// (its automod/README.md), or an approval made in one would not count in the other.
String automodTextOf(HangoutMessage m) => [
      m.text,
      ...?m.poll?.options,
      for (final f in m.files) f.name,
      for (final c in m.cards) ...[
        c.head,
        c.description,
        c.footer,
        for (final f in c.fields) f.name.isEmpty ? f.value : '${f.name} ${f.value}',
        for (final a in c.actions) a.label,
      ],
    ].where((s) => s.isNotEmpty).join('\n');

/// A store that keeps a space's automod too: its rules, what is held, and the approvals (each as JSON, by [part]).
abstract class HangoutAutomodStore {
  String? automodOf(String room, String part);
  void keepAutomod(String room, String part, String words);
}

/// A store that keeps a space's polls' votes too (JSON: poll's id, then voter's id, to [PollVote.toJson]).
abstract class HangoutVotesStore {
  String? votesOf(String room);
  void keepVotes(String room, String votes);
}

/// A store that keeps a space's description too ([SpaceAbout] as JSON). The app's store ([AppHangoutStore]) does it
/// under a key of its own instead, until it takes this on.
abstract class HangoutAboutStore {
  String? aboutOf(String room);
  void keepAbout(String room, String about);
}

/// Where a device keeps a hangout's chat and roster between visits.
abstract class HangoutStore {
  List<HangoutMessage> messages(String room);
  void keepMessages(String room, List<HangoutMessage> messages);
  Roster? roster(String room);
  void keepRoster(String room, Roster roster);
}

/// A store that can keep what changed of a space's messages without all the others being written again: [messages] is
/// all of them, as [HangoutStore.keepMessages] is given, [changed] those new or other than they were, [gone] the ids
/// of those no longer held. [now], where words were taken back: what was kept of them goes at once.
abstract class HangoutChangesStore {
  void keepChanges(String room, List<HangoutMessage> messages, {Iterable<HangoutMessage> changed, Iterable<String> gone, bool now});
}

/// A store that keeps everything in memory only: what a room has where it is given none, and what tests use.
class MemoryHangoutStore implements HangoutStore, HangoutAboutStore, HangoutVotesStore, HangoutPinStore, HangoutAutomodStore {
  final Map<String, String> _automod = {};
  @override
  String? automodOf(String room, String part) => _automod['$room/$part'];
  @override
  void keepAutomod(String room, String part, String words) => _automod['$room/$part'] = words;
  final Map<String, String> _pins = {};
  @override
  String? pinOf(String room) => _pins[room];
  @override
  void keepPin(String room, String pin) => _pins[room] = pin;
  final Map<String, String> _votes = {};
  @override
  String? votesOf(String room) => _votes[room];
  @override
  void keepVotes(String room, String votes) => _votes[room] = votes;
  final Map<String, List<HangoutMessage>> _messages = {};
  final Map<String, Roster> _rosters = {};
  final Map<String, String> _abouts = {};
  @override
  String? aboutOf(String room) => _abouts[room];
  @override
  void keepAbout(String room, String about) => _abouts[room] = about;
  @override
  List<HangoutMessage> messages(String room) => _messages[room] ?? const [];
  @override
  void keepMessages(String room, List<HangoutMessage> messages) => _messages[room] = messages;
  @override
  Roster? roster(String room) => _rosters[room];
  @override
  void keepRoster(String room, Roster roster) => _rosters[room] = roster;
}


/// The message a space's message answers (GMFB-13), as it was when answered: its id, who wrote it and the start of its
/// words, so the quote shows even where the message itself has gone or was never loaded here.
@immutable
class SpaceReply {
  const SpaceReply({required this.id, required this.from, required this.name, required this.text});
  final String id;
  final String from;
  final String name;

  /// At most [most] characters of its words (or what it was, where it had none: "Sticker", "Photo").
  final String text;

  /// The longest the quoted words are kept; longer ones end in an ellipsis.
  static const most = 140;

  /// The quote of [m].
  factory SpaceReply.of(HangoutMessage m) {
    final words = m.summary.replaceAll(RegExp(r'\s+'), ' ').trim();
    return SpaceReply(id: m.id, from: m.from, name: m.name, text: words.length > most ? '${words.substring(0, most - 1)}…' : words);
  }

  Map<String, Object> toJson() => {'id': id, 'f': from, 'n': name, 'x': text};

  static SpaceReply? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['x'] is! String) return null;
    final text = (j['x'] as String).trim();
    final id = j['id'] as String;
    if (id.isEmpty || id.length > 64) return null;
    return SpaceReply(
      id: id,
      from: j['f'] is String ? j['f'] as String : '',
      name: j['n'] is String ? bareName(j['n'] as String) : '',
      text: text.length > most ? '${text.substring(0, most - 1)}…' : text,
    );
  }
}

/// [HangoutRoom.shape]'s teller, and [HangoutRoom.ownSaid]'s.
class _RoomShape extends ChangeNotifier {
  void say() => notifyListeners();
}
