import 'package:ghost_relay/automod/automod.dart' show AutomodRules;
import '../automod/automod_ai.dart' show AutomodAssistant;
import '../account/standings.dart';
import 'space_history.dart';
import '../circles/circles.dart' show Circles, CirclePerm;
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../app/app_seen.dart';
import '../app_state.dart';
import '../friends/buddies.dart';
import '../friends/friends.dart' show Friends;
import '../friends/groups.dart';
import '../inbox/discord_voice.dart' show DiscordVoiceRoute, isDiscordVoice;
import '../me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import '../net/hub_carrier.dart';
import '../net/net.dart';
import 'package:uplink_crypto/packet.dart';
import '../net/relay_choice.dart' show tidyRelayAddress;
import '../net/switchboard.dart';
import '../sms.dart';
import '../app/keys.dart';
import '../app/sounds.dart';
import '../circles/circles.dart';
import '../circles/claude.dart' show ClaudeHost;
import '../circles/sms_space.dart';
import '../circles/gathering_alerts.dart';
import '../desktop/desk_stamp.dart';
import 'captions.dart';
import 'friend_calls.dart';
import 'remote_call.dart';
import 'hangout.dart';
import 'mention_alerts.dart';
import 'roles.dart';
import 'leveler.dart';
import 'live_changer.dart';
import 'screen_sound.dart';
import '../plugins/pack/call_media.dart';
import 'soundboard.dart';
import 'spotify.dart';
import 'watch_together.dart';
import 'package:uplink_voice/rtc.dart';
import 'open_space.dart';
import 'voice.dart';
import 'package:uplink_voice/voice_settings.dart';
import 'whisper_audio.dart';
import '../agents/agent_voice.dart' show wireAgentRoomPolicies;
import '../analytics/analytics.dart';

/// Someone calling a group: its channel, and who. Or, with [invite], a friend who invited this phone into a space.
@immutable
class VoiceRing {
  const VoiceRing(this.channel, this.from, this.at, {this.invite = false, this.offer = false, String? call, this.video = false, this.caller}) : callId = call;
  final VoiceChannel channel;
  final String from;
  final DateTime at;

  /// A friend calling this device alone (lib/voice/friend_calls.dart, GMFB-28): the call's id, whether it is a video
  /// call, and the caller's install name.
  final String? callId;
  final bool video;
  final String? caller;

  /// Not a call but an invite: a friend gave this phone [channel] (Voice.share), to join now or later.
  final bool invite;

  /// An invite that waited on the relay for this phone's number ([Voice.offers]): not among the spaces until Join is
  /// pressed, since anyone who knows a number can leave one.
  final bool offer;

  Map<String, Object> toJson() => {'c': channel.toJson(), 'f': from, 'at': at.millisecondsSinceEpoch};

  /// A kept offer read back ([Voice.offers]); always an invite and an offer.
  static VoiceRing? offerFromJson(Object? j) {
    if (j is! Map || j['f'] is! String || j['at'] is! int) return null;
    final c = VoiceChannel.fromJson(j['c']);
    return c == null ? null : VoiceRing(c, j['f'] as String, DateTime.fromMillisecondsSinceEpoch(j['at'] as int), invite: true, offer: true);
  }
}

/// The voice channels this device can see and the one it is in (lib/voice/voice.dart says what a channel is).
///
/// - **A group's channel** is always there for its members, open to hop in and out of.
/// - **Channels you make** have a name and are shared with friends you choose (by username, lib/friends/buddies.dart):
///   each is sent the seed, sealed, as an envelope of kind `voice` (`channel`).
/// - **Calling the group** sends each member a `voice` envelope (`ring`): their app says the group is calling, and
///   Join puts them in the channel.
///
/// Who is in each is shown without joining (the hub's `look`). On a phone the channels ride its own connection to the
/// hub; a computer, which speaks through its phone, connects with a key of its own for the voice alone.
class Voice extends ChangeNotifier {
  Voice._();
  static final Voice instance = Voice._();

  /// Everything Voice says but a room's own news (a message, a reaction, someone typing, who is here): the calls, the
  /// session, the channels and the route. For what shows or follows a call and reads nothing a room holds: a busy
  /// space says something of itself many times a second, and all of Voice's listeners were told each time, the call's
  /// cards and the circles' wiring among them (docs/reports/performance-audit-2.md, finding 2). Whatever shows a room's words
  /// or people listens to the room, or to Voice itself, which says both as it always has.
  Listenable get shape => _shape;
  final _Said _shape = _Said();

  /// [shape], and each room's own (HangoutRoom.shape): who is in the spaces and what they say of themselves, and not a
  /// word of what is written in them or that it was read. For what lists people.
  Listenable get people => _people;
  final _Said _people = _Said();

  /// Text changes and read marks, without presence and typing updates.
  Listenable get messageChanges => _messageChanges;
  final _Said _messageChanges = _Said();

  @override
  void notifyListeners() {
    super.notifyListeners();
    _shape.say();
    _people.say();
  }

  /// A room said something of itself, or was read: Voice's own listeners hear of it, [shape]'s do not.
  void _roomSaid() => super.notifyListeners();

  StreamSubscription<void>? _leaveCall;

  AppState? _app;

  /// The person's choices, once the app has started Voice: for what a call's plugins read.
  AppState? get app => _app;
  /// A paired computer's own connection to the hub, while it speaks under a key of its own ([separateKey]).
  HubCarrier? _ownHub;
  VoiceRoute? _route;
  final List<StreamSubscription<Object?>> _subs = [];

  /// Who is in each call room, by room, as the hub last said ([inChannel]).
  final Map<String, List<String>> _in = {};

  /// The channel this device is in, while it is.
  VoiceSession? session;
  RtcMedia? media;

  /// The call that went from this device to another of the person's, until it is brought back or put away (GMFB-50).
  late final MovedAway movedAway = MovedAway(bring: join);

  /// Someone calling a group, or a friend's invite into a space, until it is answered or put away.
  VoiceRing? ringing;

  /// Channels made here or shared by friends.
  List<VoiceChannel> own = [];

  /// The spaces of every circle this device is in (lib/circles/circles.dart sets them as its circles change): their
  /// chat rooms are held for previews and unread counts as a space of one's own is, but they are listed in their
  /// circle, not in Messages, and the phone and computer keep them in step as circles, not one by one.
  List<VoiceChannel> circled = [];

  /// Sets [circled] and looks again at what is held.
  void setCircled(List<VoiceChannel> spaces) {
    final before = circled.map((c) => '${c.seed}${c.kind.wire}${c.name}${c.blend}').join();
    circled = spaces;
    if (spaces.map((c) => '${c.seed}${c.kind.wire}${c.name}${c.blend}').join() != before) _look();
    // A space made read-only or opened again, or its circle's admins changed: its chat follows (into the room bound to
    // the owner's key, or out of it; lib/circles/welcome.dart).
    for (final c in spaces) {
      final held = _made(c.seed);
      if (held != null) unawaited(held.setReadOnly(Circles.instance.readOnlyRoomFor(c)));
    }
    // The spaces are all joined now, or there are none: what was read ahead for it is let go (AppHangoutStore.readAhead).
    // Where the relay isn't there yet, once it is ([_listenAll]).
    _circledSaid = true;
    if (_route != null || channels.isEmpty) SpaceHistory.instance.dropAhead();
  }

  /// Whether the circles have said their spaces since the app started ([setCircled]).
  bool _circledSaid = false;

  /// What this device's spaces stand on, once the relay is connected: the circles' rooms go through it too.
  VoiceRoute? get route => _route;

  /// The seeds of channels removed on this device or its phone or computer, kept so that neither gives one back to
  /// the other. The newest [_goneKept].
  final List<String> _gone = [];
  static const _goneKept = 300;

  /// When each was removed, for the account's other devices (lib/account/standings.dart); and when each of [own] was
  /// made or taken here (`voice_came`), 0 for one from before that was kept.
  final Standings standings = Standings('voice_left_at');
  final Map<String, int> _cameAt = {};
  int cameAt(String seed) => _cameAt[seed] ?? 0;

  /// Whether what was kept has been read ([start]).
  bool get started => _app != null;

  void _came(String seed, {int? at}) {
    _cameAt[seed] = at ?? standings.after(seed);
    _cameAt.removeWhere((s, _) => s != seed && !own.any((c) => c.seed == s));
    _app?.keep('voice_came', jsonEncode(_cameAt));
  }

  /// What another device of the account did (lib/account/shared_parts.dart): the spaces of its own it removed and when
  /// ([left]), and those it has with when they came ([held]).
  Future<void> takeStandings({Map<String, int> left = const {}, List<({VoiceChannel space, int at})> held = const []}) async {
    var changed = false;
    for (final e in left.entries) {
      final had = own.any((c) => c.seed == e.key);
      if (had && cameAt(e.key) > e.value) continue;
      if (!standings.leftSince(e.key, e.value)) _markGone(e.key, at: e.value);
      if (!had) continue;
      if (session?.channel.seed == e.key) await leave();
      final c = own.where((c) => c.seed == e.key).firstOrNull;
      if (c != null) _route?.unlook(c.room);
      own = [for (final o in own) if (o.seed != e.key) o];
      changed = true;
    }
    for (final (:space, :at) in held) {
      if (standings.leftSince(space.seed, at)) continue;
      _unmarkGone(space.seed);
      final had = own.any((c) => c.seed == space.seed);
      if (!had) own = [...own, space];
      if (at > cameAt(space.seed)) _came(space.seed, at: at);
      changed = changed || !had;
    }
    if (!changed) return;
    await _keep();
    notifyListeners();
  }

  /// Whether the space with [seed] was removed here (or on this device's phone or computer).
  bool removed(String seed) => _gone.contains(seed);

  /// Spaces offered by invites that waited on the relay for this phone's number (lib/invites/pending_invites.dart),
  /// newest last, kept (`voice_offers`) until Join or a month. A friend's share puts a space among [own] at once, as
  /// it comes from a friend; one of these could be from anyone who knows the number, so nothing of it is joined,
  /// named or held until the person presses Join on its ring ([acceptOffer]).
  List<VoiceRing> offers = [];

  /// How long an offer waits, as the relay keeps its copy.
  static const offerLife = Duration(days: 30);

  /// Offers put off with Not now while the app has been open: raised again the next time it opens.
  final Set<String> _putOff = {};

  /// Keeps [c] as an offer from [from] and raises its ring where nothing else is ringing. True once it is held here,
  /// so the relay's copy can go: offered, or already among the spaces, or removed here.
  bool offerSpace(VoiceChannel c, String from) {
    if (own.any((o) => o.seed == c.seed) || circled.any((o) => o.seed == c.seed) || removed(c.seed)) return true;
    offers = [for (final o in offers) if (o.channel.seed != c.seed) o, VoiceRing(c, from, DateTime.now(), invite: true, offer: true)];
    _keepOffers();
    _putOff.remove(c.seed);
    _raiseOffer();
    return true;
  }

  void _keepOffers() => _app?.set('voice_offers', jsonEncode([for (final o in offers) o.toJson()]));

  /// The next offer not put off, on the ring, where nothing rings and its call is not the one this device is in.
  void _raiseOffer() {
    if (ringing != null) return;
    final next = offers.where((o) => !_putOff.contains(o.channel.seed) && session?.channel.room != o.channel.room && !own.any((c) => c.seed == o.channel.seed)).firstOrNull;
    if (next == null) return;
    ringing = next;
    notifyListeners();
  }

  /// Join on an offer's ring: the space goes among the spaces as a friend's share does, then its call is joined where
  /// it has one.
  Future<void> acceptOffer(VoiceRing r) async {
    final c = r.channel;
    offers = [for (final o in offers) if (o.channel.seed != c.seed) o];
    _keepOffers();
    if (identical(ringing, r)) ringing = null;
    // Pressed Join after it was removed: wanted again.
    _unmarkGone(c.seed);
    if (!own.any((o) => o.seed == c.seed)) {
      own = [...own, c];
      _came(c.seed);
      await _keep();
    }
    notifyListeners();
    // Its call is joined with it, where calls are (not in a browser yet: Sms.callsHere); its chat is there either way.
    if (c.hasVoice && Sms.callsHere) await join(c);
    _raiseOffer();
  }

  /// Notes [seed] as removed, newest last, and saves the list.
  void _markGone(String seed, {int? at, bool mine = true}) {
    standings.left(seed, at: at, came: cameAt(seed), mine: mine);
    _gone.remove(seed);
    _gone.add(seed);
    if (_gone.length > _goneKept) _gone.removeRange(0, _gone.length - _goneKept);
    _app?.set('voice_gone', jsonEncode(_gone));
  }

  void _unmarkGone(String seed) {
    if (_gone.remove(seed)) _app?.set('voice_gone', jsonEncode(_gone));
  }

  /// The seeds of spaces archived: out of Messages, in Archive with the archived conversations, on every device of the
  /// account (lib/account/shared_parts.dart).
  final Set<String> _archived = {};

  bool archived(VoiceChannel c) => _archived.contains(c.seed);
  Set<String> get archivedSeeds => Set.unmodifiable(_archived);
  Set<String> get silencedIds => Set.unmodifiable(_silenced);

  /// Archives [c], or brings it back to Messages.
  void archive(VoiceChannel c, bool on) => archiveSeed(c.seed, on);
  void archiveSeed(String seed, bool on) {
    if (on ? !_archived.add(seed) : !_archived.remove(seed)) return;
    _app?.set('voice_archived', jsonEncode([..._archived]));
    notifyListeners();
  }

  /// How loud each person is played here, and who is silenced here, by their id: kept, and applied in every call with
  /// them.
  final Map<String, double> _volumes = {};
  final Set<String> _silenced = {};

  double volumeOf(String id) => _volumes[id] ?? 1.0;
  bool silenced(String id) => _silenced.contains(id);

  /// Sets how loud [id] is played here, 0 to 2 (1 as they send it): kept, and used at once in a call there is.
  void setVolume(String id, double v) {
    _volumes[id] = v.clamp(0.0, 2.0);
    media?.setPeerVolume(id, _volumes[id]!);
    session?.whispers.check();
    _keepPeople();
    // Only the person's own page draws a loudness, and it hears Voice itself.
    _roomSaid();
  }

  /// Silences [id] for this person alone, on every device of the account (lib/account/shared_parts.dart), or hears them
  /// again. How loud they are is each device's own.
  void setSilenced(String id, bool on) {
    if (on ? !_silenced.add(id) : !_silenced.remove(id)) return;
    media?.setPeerMuted(id, on);
    // And what the hangout's roster says on top (someone muted for everyone stays silent).
    _enforce();
    _keepPeople();
    notifyListeners();
  }

  /// Kept without telling the whole app (AppState.keep): nothing reads these from the choices but [start], and
  /// whatever draws a loudness or a mute hears Voice. A volume slider dragged built every screen again at each step of
  /// it (the sixth performance audit, shell2).
  void _keepPeople() => _app?.keep('voice_people', jsonEncode({'v': _volumes, 'm': _silenced.toList()}));

  /// When each channel (by room) last had someone in it, as this device saw: what the list sorts channels by among
  /// conversations.
  final Map<String, int> _seen = {};

  /// Someone is in [c] now (this device among them).
  bool live(VoiceChannel c) => inChannel(c).isNotEmpty || session?.channel.room == c.room;

  /// When [c] last had anyone in it: now while it does; null where never seen.
  DateTime? lastActive(VoiceChannel c) {
    if (live(c)) return DateTime.now();
    final at = _seen[c.room];
    return at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);
  }

  /// Notes that [room] has someone in it now.
  void _saw(String room) {
    _seen[room] = DateTime.now().millisecondsSinceEpoch;
    _app?.keep('voice_seen', jsonEncode(_seen));
  }

  /// Which of them could not be read as the app started ([start]), so that what is missing was taken away by nobody.
  final Set<String> unread = {};

  /// Loads what was kept in [app]'s choices (spaces, read marks, removals, offers, volumes) and begins following the
  /// relay, the groups and incoming `voice` envelopes. Only the first call loads anything.
  Future<void> start(AppState app) async {
    // The call notification's Leave (android CallService.kt).
    _leaveCall ??= Sms.instance.leaveCall.stream.listen((_) => unawaited(leave()));
    if (_app != null) return;
    _app = app;
    OpenSpaces.instance.app = app;
    AutomodAssistant.instance.start(choice: app.choice, set: app.set);
    // How a call here stands, said to this account's other devices, and theirs heard (GMFB-67).
    RemoteCall.instance.watch();
    // Each by itself: one that can't be read says nothing of the others.
    unread.clear();
    void read(String key, String none, void Function(Object? kept) take) {
      try {
        take(jsonDecode(app.choice(key, none)));
      } catch (_) {
        unread.add(key);
      }
    }

    read('voice_channels', '[]', (j) => own = [for (final c in j as List) ?VoiceChannel.fromJson(c)]);
    read('voice_seen', '{}', (j) => _seen.addAll({for (final e in (j as Map).entries) if (e.value is int) '${e.key}': e.value as int}));
    read('voice_read', '{}', (j) => _readAt.addAll({for (final e in (j as Map).entries) if (e.value is num) '${e.key}': (e.value as num).toInt()}));
    read('voice_gone', '[]', (j) => _gone.addAll((j as List).whereType<String>()));
    standings.load(app, _gone);
    read('voice_came', '{}', (j) => _cameAt.addAll((j as Map).map((k, v) => MapEntry('$k', v is int ? v : 0))));
    read('voice_archived', '[]', (j) => _archived.addAll((j as List).whereType<String>()));
    final cutoff = DateTime.now().subtract(offerLife);
    read('voice_offers', '[]', (j) => offers = [for (final o in j as List) ?VoiceRing.offerFromJson(o)].where((o) => o.at.isAfter(cutoff) && !own.any((c) => c.seed == o.channel.seed)).toList());
    read('voice_people', '{}', (j) {
      _silenced.addAll((((j as Map)['m'] as List?) ?? const []).whereType<String>());
      _volumes.addAll({for (final e in ((j['v'] as Map?) ?? const {}).entries) if (e.value is num) '${e.key}': (e.value as num).toDouble()});
    });
    // The relay its phone last said it uses, on a computer paired with one.
    if (Sms.paired) _phoneHub = hubFromPhone(app.choice(phoneHubName, ''));
    Net.instance.addListener(_follow);
    // A computer paired with a phone asks it for its spaces now and, while its window can be seen, every 8 seconds.
    if (Sms.paired) askPhone();
    Groups.instance.addListener(_look);
    Net.instance.listen(_received);
    _follow();
    _raiseOffer();
  }

  /// Every channel: each group's, then those made or shared; on a computer, the phone's too.
  List<VoiceChannel> get channels {
    final out = <VoiceChannel>[
      for (final g in Groups.instance.all)
        if (!g.gone) VoiceChannel.ofGroup(g.id, g.name),
      ..._phone,
      ...own,
      ...circled,
    ];
    final seen = <String>{};
    return [for (final c in out) if (seen.add(c.seed)) c];
  }

  // --- the phone and its computer, in step

  /// On a computer: the phone's channels (its groups' and its own), as it last said, and its name and username, which
  /// the computer goes by in a call.
  List<VoiceChannel> _phone = [];
  String? _deskName, _deskUsername;
  Timer? _sync;

  /// On the phone: what a paired computer asks (android DartAsk "voice"): every channel, the name to go by, and a
  /// channel the computer made, to keep here too.
  Future<Object?> answerDesk(Map<String, Object?> what) async {
    switch (what['op']) {
      case 'add':
        final c = VoiceChannel.fromJson({'s': what['s'], 'n': what['n'], 'o': what['o'], 'k': what['k']});
        // One removed here is not given back by a computer that had not heard yet.
        if (c != null && removed(c.seed)) return {'ok': false, 'gone': true};
        if (c != null && !own.any((o) => o.seed == c.seed)) {
          own = [...own, c.copyWith(mine: true)];
          _came(c.seed);
          await _keep();
        }
        return {'ok': true};
      case 'forget':
        if (what['s'] is String) _markGone(what['s'] as String);
        if (session != null && session!.channel.seed == what['s']) await leave();
        own = [for (final o in own) if (o.seed != what['s']) o];
        await _keep();
        return {'ok': true};
      case 'circle' || 'circle-join' || 'circle-forget':
        // A circle the computer made or changed, or left (lib/circles/circles.dart).
        return Circles.instance.answerDesk(what);
      default:
        final me = Me.instance;
        // In a word where the computer has all of this already ([stampedFor]): it asks every eight seconds while its
        // window can be seen.
        return stampedFor(what['have'], {
          // A circle's spaces go with their circle ('circles'), not one by one.
          'channels': [
            for (final c in channels)
              if (c.circle == null) {'s': c.seed, 'n': c.name, if (c.group != null) 'g': c.group, if (c.mine) 'm': 1, if (c.owner.isNotEmpty) 'o': c.owner, if (c.kind != SpaceKind.voice) 'k': c.kind.wire},
          ],
          ...Circles.instance.forDesk(),
          // What was removed, here or from a computer, for every computer to take away too.
          'gone': _gone,
          'name': me.shownName,
          if (me.username != null) 'u': me.username,
          // The relay this phone uses, where it is not Uplink's own: its computer's own connection for spaces
          // goes to the same one (GMFB-25; [takePhoneHub]). Never one hosted from an app, which only this phone's
          // routes can dial.
          if (!Net.instance.onDefaultHub && Net.instance.hubUrl.startsWith('ws')) 'hub': Net.instance.hubUrl,
        });
    }
  }

  /// On a computer: the phone's list as it last came whole, when, and the mark the phone gave it ([stampedFor]), said
  /// back so that an unchanged list comes as a word. Null: from a phone that gives no marks, asked in full each time.
  ({String stamp, Map<String, dynamic> list, DateTime at})? _phoneSaid;
  DateTime? _phoneTaken;

  /// The phone's list is taken in at least this often whatever the mark says: that is also what hands the phone a
  /// channel made here that it never heard of, and tells it again of one removed here while it was away. Where the
  /// phone says nothing changed it is the list held already: it was sent whole for this, every circle's picture with it.
  static const deskFullEvery = Duration(minutes: 2);

  /// And sent whole this often: the mark is short, so another list could one day have the same.
  static const deskWholeEvery = Duration(hours: 1);

  /// What [syncNow] reads the time from: the device's clock, or a test's.
  @visibleForTesting
  DateTime Function() deskClock = DateTime.now;

  /// Whether the last asking failed; and how many turns have gone by without one since ([_turn]).
  bool _askFailed = false;
  int _turnsMissed = 0;

  /// While an answer is taken in that came after turns gone by: the first of them. What was said since in a space the
  /// answer is the first to tell of is news here ([_listenAll]), as if the phone had been asked then; read up to now, it
  /// would never be notified, and be read on the phone too as that next caught up (Friends.readKind).
  DateTime? _newsFrom;

  /// On a computer: asks the phone for its channels now, and from here on every eight seconds where that is due ([_turn]).
  @visibleForTesting
  void askPhone() {
    unawaited(Circles.instance.readInitialList(syncNow));
    stopAsking();
    _sync = Timer.periodic(const Duration(seconds: 8), (_) => _turn());
    AppSeen.follow();
    AppSeen.now.addListener(_windowSeen);
  }

  /// Ends what [askPhone] began.
  @visibleForTesting
  void stopAsking() {
    _sync?.cancel();
    AppSeen.now.removeListener(_windowSeen);
  }

  /// Asks the phone where that is due. With the window hidden, one that answered is let be for [deskFullEvery]: each
  /// asking wakes its radio, nearly always to say that nothing changed, and they came every eight seconds all day. Not in
  /// a call, which is left here once its space is removed on the phone.
  void _turn() {
    final taken = _phoneTaken;
    // abs: a clock set back since is not waited for.
    final due = AppSeen.now.value || session != null || _askFailed || taken == null || deskClock().difference(taken).abs() >= deskFullEvery;
    if (due) unawaited(syncNow(missed: _turnsMissed));
    _turnsMissed = due ? 0 : _turnsMissed + 1;
  }

  /// The window is seen again: asked at once where a turn was missed, as if none had been.
  void _windowSeen() {
    if (_turnsMissed > 0) _turn();
  }

  /// On a computer: asks the phone for its channels now, [missed] turns having gone by without that.
  Future<void> syncNow({int missed = 0}) async {
    if (!Sms.paired) return;
    try {
      final now = deskClock();
      final said = _phoneSaid;
      var got = await Sms.instance.voiceSync({'op': 'list', if (said != null && now.difference(said.at) < deskWholeEvery) 'have': said.stamp});
      _askFailed = false;
      if (missed > 0) _newsFrom = now.subtract(Duration(seconds: 8 * missed));
      if (got['same'] == 1) {
        // Nothing has changed on the phone since the list this computer has (unless another came meanwhile).
        if (said == null || said.stamp != _phoneSaid?.stamp || now.difference(_phoneTaken!) < deskFullEvery) return;
        got = said.list;
      } else {
        _phoneSaid = got['stamp'] is String ? (stamp: got['stamp'] as String, list: got, at: now) : null;
      }
      _phoneTaken = now;
      // Removed on the phone: removed here too, and never handed back to it.
      final phoneGone = (got['gone'] as List? ?? const []).whereType<String>().toSet();
      var dropped = false;
      for (final s in phoneGone) {
        if (!removed(s)) _markGone(s, mine: false);
        if (own.any((o) => o.seed == s)) {
          own = [for (final o in own) if (o.seed != s) o];
          dropped = true;
          if (session?.channel.seed == s) unawaited(leave());
        }
      }
      if (dropped) _app?.set('voice_channels', jsonEncode([for (final c in own) c.toJson()]));
      final list = <VoiceChannel>[];
      for (final j in (got['channels'] as List? ?? const [])) {
        if (j is! Map || j['s'] is! String || j['n'] is! String || (j['s'] as String).length != 64) continue;
        // Removed here while the phone was away: it is told again, and not shown meanwhile.
        if (removed(j['s'] as String)) {
          unawaited(Sms.instance.voiceSync({'op': 'forget', 's': j['s']}).catchError((_) => <String, dynamic>{}));
          continue;
        }
        final c = VoiceChannel.fromJson(j);
        if (c == null) continue;
        list.add(VoiceChannel(seed: c.seed, name: c.name, group: j['g'] as String?, mine: c.mine, owner: c.owner, kind: c.kind));
      }
      final name = got['name'] is String ? got['name'] as String : null;
      final changed = dropped || list.map((c) => '${c.seed}${c.name}${c.kind.wire}').join() != _phone.map((c) => '${c.seed}${c.name}${c.kind.wire}').join() || name != _deskName;
      _phone = list;
      _deskName = name;
      _deskUsername = got['u'] as String?;
      takePhoneHub(got['hub']);
      // Channels made here that the phone does not have yet go to it.
      for (final c in own) {
        if (!list.any((p) => p.seed == c.seed) && !removed(c.seed)) unawaited(Sms.instance.voiceSync(_deskAdd(c)).catchError((_) => <String, dynamic>{}));
      }
      // And the phone's circles, each kept at its newest list of spaces (lib/circles/circles.dart).
      Circles.instance.fromPhone(got);
      if (changed) _look();
    } catch (_) {
      // The phone is away or older: the computer keeps what it last heard, and asks again at the next turn.
      _askFailed = true;
    } finally {
      _newsFrom = null;
    }
  }

  /// On a computer paired with a phone: the relay the phone said it uses ([hubFromPhone]), where it is not Uplink's
  /// own; null for ours. Kept with the choices, so the next start dials it before the phone has answered.
  String? _phoneHub;
  static const phoneHubName = 'voice_phone_hub';

  /// The relay this computer's own connection for spaces goes to while it speaks under a key of its own
  /// ([separateKey]): the phone's, as it last said, else Uplink's.
  @visibleForTesting
  String get pairedHubUrl => _phoneHub ?? Net.defaultHub;

  /// What a phone's answer names as its relay, as a hub's address this computer can dial; null where it names none, or
  /// what it says is no such address (then Uplink's is used, as it always was). Uplink's own under a name it had
  /// before (a phone from before 2026-12-05 says satellite.im) is Uplink's.
  static String? hubFromPhone(Object? said) {
    if (said is! String || said.length > 300) return null;
    final url = tidyRelayAddress(said);
    return url == null || url.isEmpty || url == Net.defaultHub || Net.isFormerDefaultHub(url) || !url.startsWith('ws') ? null : url;
  }

  /// The phone said which relay it uses ([said], its answer's `hub`): a computer's spaces were on Uplink's
  /// relay whatever relay its phone used, so the two were in different rooms under the same names (GMFB-25). Where it
  /// is another than this computer's own connection is to, that connection is closed and one made to the phone's.
  void takePhoneHub(Object? said) {
    final url = hubFromPhone(said);
    if (url == _phoneHub) return;
    _phoneHub = url;
    _app?.set(phoneHubName, url ?? '');
    final had = _ownHub;
    if (had == null || had.url == pairedHubUrl) return;
    _ownHub = null;
    unawaited(had.stop());
    _follow();
  }

  /// What the phone is told of a space made on a computer.
  static Map<String, Object?> _deskAdd(VoiceChannel c) => {'op': 'add', 's': c.seed, 'n': c.name, if (c.owner.isNotEmpty) 'o': c.owner, if (c.kind != SpaceKind.voice) 'k': c.kind.wire};

  /// Who is in [channel] now, as the hub says.
  List<String> inChannel(VoiceChannel channel) {
    // Look subscriptions survive a reconnect, but the old occupants don't.
    final route = _route;
    if (route is HubVoiceRoute) return route.hub.looking[channel.room] ?? const [];
    return _in[channel.room] ?? const [];
  }

  /// The id this device is in channels as.
  String? get me => _route?.me;

  /// Whether this device's spaces and circles stand on a key of its own rather than on the identity its friends and its
  /// Uplink account know it by: only on a computer paired with a phone that has not yet taken on the phone's identity
  /// (lib/desktop/own_calls.dart), which has no other to speak as until the handover. Everywhere else, a paired
  /// computer that has taken it on or signed in to an account included, they are that identity's:
  /// every paired computer used to be in each circle and space as someone new, under a key made for it alone
  /// (`voice_key`), and never their owner.
  static bool get separateKey => Sms.followsPhone;

  /// What this install signs with on the hub: its hangouts' rosters, and the key it owns hangouts by. The install's
  /// identity (the phone's, a computer's that took it on, an account's); a paired computer's key of its own only while
  /// it has none ([separateKey]).
  NetSigner? get signer {
    final r = _route;
    if (r is HubVoiceRoute) return r.hub.signer;
    if (separateKey && _app != null) return (_ownHub ??= _macHub()).signer;
    return Net.instance.hub?.signer;
  }

  /// The public key (hex) this install owns spaces and circles by.
  String? get ownerKey {
    final s = signer;
    return s == null ? null : NetCrypto.hex(s.publicKey);
  }

  /// A name for [id]: a friend's, a group member's, or what they said in the call.
  String nameOf(String id) {
    if (id == me) return 'You';
    final said = bareName(session?.members[id]?.name ?? '');
    if (said.isNotEmpty) return said;
    final b = Buddies.instance.byId(id);
    if (b != null) return b.shown;
    for (final g in Groups.instance.all) {
      final m = g.member(id);
      if (m != null) return bareName(m.label);
    }
    return 'Someone';
  }

  /// Takes up the hub there is now (the install's, or a paired computer's own): a route over it, and who is in each
  /// channel followed. Does nothing while the hub is the one already in use.
  void _follow() {
    final HubCarrier? hub;
    if (separateKey) {
      // Dialled only once there is a channel to see.
      if (channels.isEmpty && _ownHub == null) return;
      hub = _ownHub ??= _macHub();
      unawaited(hub.start());
    } else {
      hub = Net.instance.hub;
    }
    if (hub == null || (_route is HubVoiceRoute && identical((_route as HubVoiceRoute).hub, hub))) return;
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    final route = _route = HubVoiceRoute(hub);
    // Every chat made already, on the new relay too: kept for as long as the app runs ([hangoutFor]), each held the
    // route it was made with, over a relay left behind.
    for (final room in [..._hangouts.values, ..._left.values]) {
      unawaited(room.useRoute(route));
    }
    _subs.add(route.looks.listen((l) => lookAnswered(l.room, l.members, signedInAt: route.hub.signedInAt)));
    _look();
  }

  /// Who is in [room]'s call now, as the hub says, which this device signed in to at [signedInAt]. That a call is
  /// empty as it was is no news: as it signs in the hub answers for every space there is, and most are. But the first
  /// answer since is told whatever it says, to those who wait for the relay to be back (FilesStore).
  @visibleForTesting
  void lookAnswered(String room, List<String> members, {int signedInAt = 0}) {
    final was = _in[room], first = _looksSince != signedInAt;
    _in[room] = members;
    _looksSince = signedInAt;
    movedAway.looked(room, members);
    if (members.isNotEmpty) _saw(room);
    if (first || members.isNotEmpty || (was?.isNotEmpty ?? false)) notifyListeners();
  }

  /// When this device had signed in to the hub as it last answered who is in a call.
  int _looksSince = -1;

  /// A paired computer's key of its own for the hub while it has no identity to speak as ([separateKey]), kept with its
  /// choices (and kept after, for [carryOver]).
  HubCarrier _macHub() {
    final app = _app!;
    var scalar = app.choice('voice_key', '');
    final NetKeys keys;
    if (scalar.length == 64) {
      keys = NetKeys.fromScalar(NetCrypto.unhex(scalar));
    } else {
      keys = NetKeys.generate();
      app.set('voice_key', NetCrypto.hex(keys.scalar));
    }
    // On the relay its phone uses (GMFB-25), which is Uplink's unless the phone said another.
    return HubCarrier(url: pairedHubUrl, signer: KeysSigner(keys));
  }

  /// [carryOver] is running: a second asking meanwhile does nothing.
  bool _carrying = false;

  /// What this install was under another key is this identity's. Two such keys: a paired computer's own (`voice_key`,
  /// from when it spoke under a key of its own:
  /// [separateKey]), and the identity an install had before signing in to an account (`was_key`, kept beside the words by
  /// Account.finish). A circle or space made under one is owned by it, and every circle it was in lists it as someone
  /// else. So, once for each, that key makes this identity an admin of what it owns, signed as their owner, and says in
  /// every circle's room that its id is this identity's. The keys are kept for nothing else. Asked each time the circles'
  /// rooms are joined (Circles._follow).
  Future<void> carryOver() async {
    final app = _app;
    final now = signer;
    if (app == null || now == null || separateKey || _carrying) return;
    _carrying = true;
    try {
      final olds = <String>[if (Sms.paired) app.choice('voice_key', ''), (await Sms.instance.secretRead(wasKey)) ?? ''];
      // Each time the rooms are joined, not once: the hub keeps a room's notes a week at most, and someone coming in
      // later learns the old id is this identity's only from a note said again. What was given already is not again.
      for (final scalar in olds) {
        if (scalar.length != 64) continue;
        final old = KeysSigner(NetKeys.fromScalar(NetCrypto.unhex(scalar)));
        if (old.id != now.id) await _carry(old, now.id);
      }
    } catch (_) {
      // Asked again the next time the rooms are joined.
    } finally {
      _carrying = false;
    }
  }

  /// Where Account.finish keeps the identity an install had before it signed in ([carryOver]).
  static const wasKey = 'was_key';

  /// [carryOver] for one old key; true once it is done everywhere.
  Future<bool> _carry(NetSigner old, String now) async {
    // Each circle, and its members told the old id is this identity's (lib/circles/circles.dart).
    var done = await Circles.instance.carryOver(old, now);
    // And each space of its own (not a circle's) made under it: its chat held while its roster is signed and said.
    final oldKey = NetCrypto.hex(old.publicKey);
    for (final c in [...own]) {
      if (c.circle != null || c.owner != oldKey) continue;
      final room = await hold(c);
      if (room == null) {
        done = false;
        continue;
      }
      try {
        if (!await room.grantAdminAs(old, now)) done = false;
      } finally {
        await release(c);
      }
    }
    return done;
  }

  /// The channels changed: asks the hub who is in each one with a call, and holds each space's chat ([_listenAll]).
  void _look() {
    if (separateKey && _ownHub == null && channels.isNotEmpty) return _follow();
    final route = _route;
    if (route == null) return;
    // The install's own hub dialled for the channels too while there are any (a key of its own dials its own, above).
    if (!separateKey) unawaited(Net.instance.want('voice', channels.isNotEmpty));
    // Only a space with a call is looked at: a texting or Files space has no call room to ask about.
    for (final c in channels) {
      if (c.hasVoice) route.look(c.room, c.token);
    }
    _listenAll();
    // Spaces' read marks, from and for this account's other devices (Friends.readKind).
    Friends.spaceRead = readUpTo;
    Friends.spaceMarks = () => readMarks;
    notifyListeners();
  }

  // --- every space's chat, listened to while the app runs ---

  /// The spaces whose chat rooms this device stays in for the list: held once each ([hold]).
  final Set<String> _listening = {};

  /// When this device last read each space's chat, by its seed (ms): what its unread count counts from.
  final Map<String, int> _readAt = {};

  /// Holds the chat of every space there is and lets go of those that are gone.
  void _listenAll() {
    if (_route == null) return;
    final want = {for (final c in channels) if (c.hangout) c.seed: c};
    for (final seed in [..._listening]) {
      if (want.containsKey(seed)) continue;
      _listening.remove(seed);
      final room = _hangouts[seed];
      if (room == null) continue;
      _letGo.add(seed);
      unawaited(release(room.channel));
    }
    for (final c in want.values) {
      // A circle's space made another kind (or renamed): its room, held already, follows, so its roles and its
      // call match what it now is (HangoutRoom.updateChannel).
      final held = _made(c.seed);
      if (held != null && (held.channel.kind != c.kind || held.channel.name != c.name || held.channel.blend != c.blend || held.channel.owner != c.owner || held.channel.web != c.web)) held.updateChannel(c);
      if (!_listening.add(c.seed)) continue;
      _letGo.remove(c.seed);
      // A space first listened to starts read: what was said in it before is not news.
      if (!_readAt.containsKey(c.seed)) {
        _readAt[c.seed] = _newestAt(c) ?? (_newsFrom ?? DateTime.now()).millisecondsSinceEpoch;
        _app?.keep('voice_read', jsonEncode(_readAt));
      }
      unawaited(hold(c).catchError((_) => null));
    }
    // All are joined. The circles' are among them where they were said before the relay was there: a computer that took
    // on its phone's identity starts its circles beside its routes (lib/desktop/main.dart).
    if (_circledSaid) SpaceHistory.instance.dropAhead();
  }

  /// The newest message in [c]'s chat this device has; null where none (or a group's channel, whose chat is its texts).
  /// A thread's replies are left out (GMFB-102): they are in their thread, listed apart.
  HangoutMessage? lastMessage(VoiceChannel c) {
    final messages = _messagesOf(c);
    for (var i = messages.length - 1; i >= 0; i--) {
      if (messages[i].thread == null) return messages[i];
    }
    return null;
  }

  /// [c]'s messages as this device holds them, the oldest first, its threads' replies among them: what the TL;DR
  /// dashboard reads a day of (lib/tldr/tldr.dart) without making a room for a space that has none open.
  List<HangoutMessage> messagesIn(VoiceChannel c) => _messagesOf(c);

  /// When the newest message in [c]'s chat came, a reply in one of its threads among them: what [unreadIn] counts, so
  /// what reading the space reads up to. Read up to [lastMessage], which leaves the threads' replies out (GMFB-102), a
  /// reply newer than the chat's own newest message stayed unread for good, and on every device, the mark they were
  /// told being the same.
  int? _newestAt(VoiceChannel c) {
    int? at;
    for (final m in _messagesOf(c)) {
      if (at == null || m.at > at) at = m.at;
    }
    return at;
  }

  /// [c]'s messages as held here: its room's while it is open, else as kept.
  List<HangoutMessage> _messagesOf(VoiceChannel c) {
    if (!c.hangout) return const [];
    final room = _hangouts[c.seed];
    if (room != null) return room.messages;
    final app = _app;
    return app == null ? const [] : AppHangoutStore(app).messages(c.chatRoom);
  }

  /// [c]'s threads (GMFB-102, tintin: "it should only display the main message"; listed under the space as Discord
  /// lists a channel's): each by the message it hangs from, with how many replies it has and when the newest came,
  /// newest first. A thread whose first message isn't held here is left out, having nothing to be named by.
  List<SpaceThreadEntry> threadsIn(VoiceChannel c) {
    final messages = _messagesOf(c);
    if (_hangouts[c.seed] == null) return _findThreads(messages);
    final kept = _threads[messages];
    if (kept != null && kept.length == messages.length) return kept.threads;
    final threads = List<SpaceThreadEntry>.unmodifiable(_findThreads(messages));
    _threads[messages] = (length: messages.length, threads: threads);
    return threads;
  }

  /// The threads found in each room's messages, by the list of them it holds: it makes a new list for every change. A
  /// circle's list asks for every space's at each word said anywhere, and went through all their messages for it.
  static final _threads = Expando<({int length, List<SpaceThreadEntry> threads})>();

  static List<SpaceThreadEntry> _findThreads(List<HangoutMessage> messages) {
    threadMessagesVisited += messages.length;
    final byId = {for (final m in messages) m.id: m};
    final out = <String, SpaceThreadEntry>{};
    for (final m in messages) {
      final root = m.thread == null ? null : byId[m.thread];
      if (root == null) continue;
      final had = out[root.id];
      out[root.id] = SpaceThreadEntry(root: root, count: (had?.count ?? 0) + 1, lastAt: m.at > (had?.lastAt ?? 0) ? m.at : had!.lastAt);
    }
    return out.values.toList()..sort((a, b) => b.lastAt.compareTo(a.lastAt));
  }

  /// How many messages [threadsIn] went through (test/ui/circles/perf_audit6_circleside_test.dart).
  @visibleForTesting
  static int threadMessagesVisited = 0;

  /// How many messages [unreadIn] and [mentionsIn] went through (test/circles/perf_audit6_circles3_test.dart).
  @visibleForTesting
  static int unreadMessagesVisited = 0;

  /// How many of [c]'s messages from others came after this device last read it; those from someone [but] names are
  /// not counted.
  int unreadIn(VoiceChannel c, {bool Function(String from)? but}) {
    final room = _hangouts[c.seed];
    if (room == null) return 0;
    return but == null ? _unreadOf(c, room).count : _since(c, room).where((m) => m.from != room.me && !but(m.from)).length;
  }

  /// [room]'s unread messages from others, counted once for each list of its messages (it makes a new one for every
  /// change), read mark and [HangoutRoom.me]: every circle's ring, every folder and the Mac's dock icon ask at each word
  /// said anywhere, and went through all that is unread for it.
  _Unread _unreadOf(VoiceChannel c, HangoutRoom room) {
    final all = room.messages, since = _readAt[c.seed] ?? 0, me = room.me;
    // Not kept: one empty list may be several rooms'.
    if (all.isEmpty) return (length: 0, since: since, me: me, count: 0, naming: const []);
    final kept = _unread[all];
    if (kept != null && kept.length == all.length && kept.since == since && kept.me == me) return kept;
    var count = 0;
    final naming = <HangoutMessage>[];
    for (final m in _since(c, room)) {
      if (m.from == me) continue;
      count++;
      if (m.mentions.isNotEmpty) naming.add(m);
    }
    return _unread[all] = (length: all.length, since: since, me: me, count: count, naming: naming);
  }

  static final _unread = Expando<_Unread>();

  /// [room]'s messages since this device last read it, the newest first: from the end of what it holds (oldest first)
  /// back to the first already read, and not the month behind it.
  Iterable<HangoutMessage> _since(VoiceChannel c, HangoutRoom room) sync* {
    final since = _readAt[c.seed] ?? 0, all = room.messages;
    for (var i = all.length - 1; i >= 0 && all[i].at > since; i--) {
      assert(++unreadMessagesVisited > 0);
      yield all[i];
    }
  }

  /// How many of [c]'s unread messages ([unreadIn]) mention this device: what an "@" on its unread mark counts.
  int mentionsIn(VoiceChannel c, {bool Function(String from)? but}) {
    final room = _hangouts[c.seed];
    if (room == null) return 0;
    // Asked of those that mention anyone each time: the usernames it hangs on are learned as they are said.
    if (but == null) return _unreadOf(c, room).naming.where(room.mentionsMe).length;
    return _since(c, room).where((m) => m.from != room.me && room.mentionsMe(m) && !but(m.from)).length;
  }

  /// [c]'s chat is read to its newest message, its threads' replies with it ([_newestAt]), and this account's other
  /// devices are told (Friends.readKind): a space read on the phone was unread on the computer until it was opened
  /// there too.
  void markRead(VoiceChannel c) {
    final at = _newestAt(c) ?? DateTime.now().millisecondsSinceEpoch;
    if ((_readAt[c.seed] ?? 0) >= at) return;
    _readAt[c.seed] = at;
    _app?.keep('voice_read', jsonEncode(_readAt));
    MentionAlerts.instance?.read(c);
    Friends.ifStarted?.noteRead('s:${c.seed}', at);
    // What is read is news of a room, as what is said in it is: an open space is read again at every message, and
    // [shape]'s listeners (the call's cards, the circles' wiring) have nothing to do with it.
    _messageChanges.say();
    _roomSaid();
  }

  /// Another device of the account has read the space with [seed] up to [at]: the mark here moves forward to it,
  /// never back. True where it moved. Only for a space this device holds.
  bool readUpTo(String seed, int at) {
    final c = channels.where((c) => c.seed == seed).firstOrNull;
    if (c == null || (_readAt[seed] ?? 0) >= at) return false;
    _readAt[seed] = at;
    _app?.keep('voice_read', jsonEncode(_readAt));
    // A mention it notified here is read with it, where nothing newer is unread.
    if (unreadIn(c) == 0) MentionAlerts.instance?.read(c);
    // News of a room, as being read here is ([markRead]).
    _messageChanges.say();
    _roomSaid();
    return true;
  }

  /// Every space's read mark, by its seed: for a device of the account catching up.
  Map<String, int> get readMarks => Map.unmodifiable(_readAt);

  /// Saves [own] and looks again at what is held.
  Future<void> _keep() async {
    _app?.set('voice_channels', jsonEncode([for (final c in own) c.toJson()]));
    _look();
  }

  /// Makes a channel of this phone's, named [name], for chat and voice, texting or files ([kind]).
  Future<VoiceChannel> make(String name, {SpaceKind kind = SpaceKind.voice}) async {
    // This install owns it: its key is in the hangout, so everyone with the link knows whose roles to believe.
    final c = VoiceChannel.make(name.trim().isEmpty ? (kind == SpaceKind.voice ? 'Voice' : kind.label) : name.trim(), owner: ownerKey ?? '', kind: kind);
    own = [...own, c];
    _came(c.seed);
    await _keep();
    // Made on a computer: the phone keeps it too.
    if (Sms.paired) unawaited(Sms.instance.voiceSync(_deskAdd(c)).catchError((_) => <String, dynamic>{}));
    return c;
  }

  /// Removes [c] from this device (leaving its call first) and tells a paired phone to remove it too; marked gone so
  /// neither hands it back.
  Future<void> forget(VoiceChannel c) async {
    if (session?.channel.room == c.room) await leave();
    _markGone(c.seed);
    own = [for (final o in own) if (o.seed != c.seed) o];
    _phone = [for (final o in _phone) if (o.seed != c.seed) o];
    if (Sms.paired) unawaited(Sms.instance.voiceSync({'op': 'forget', 's': c.seed}).catchError((_) => <String, dynamic>{}));
    _route?.unlook(c.room);
    await _keep();
  }

  /// Gives [c] to [friends]: they can see who is in it and hop in, and their app says who invited them (`by`, this
  /// phone's name). Gives back those it could not reach (no way to them now, or the send failed). A group's channel is
  /// its members' alone: given to no one.
  Future<List<Buddy>> share(VoiceChannel c, List<Buddy> friends) async {
    if (c.group != null) return friends;
    final by = _myName.isNotEmpty ? _myName : 'Someone';
    final missed = <Buddy>[];
    for (final f in friends) {
      final peer = Net.instance.byId(f.id);
      if (peer == null) {
        missed.add(f);
        continue;
      }
      try {
        final d = await Net.instance.send(peer, Envelope(kind: 'voice', body: {'t': 'channel', 's': c.seed, 'n': c.name, if (c.owner.isNotEmpty) 'o': c.owner, if (c.kind != SpaceKind.voice) 'k': c.kind.wire, 'by': by}));
        if (!d.sent) missed.add(f);
      } catch (_) {
        missed.add(f);
      }
    }
    return missed;
  }

  /// Rings everyone in [group]: their apps say the group is calling.
  Future<int> ring(Group group) async {
    var told = 0;
    final name = Me.instance.shownName.isEmpty ? 'Someone' : Me.instance.shownName;
    for (final m in group.others) {
      final peer = Net.instance.byId(m.id);
      if (peer == null) continue;
      final d = await Net.instance.send(peer, Envelope(kind: 'voice', body: {'t': 'ring', 'g': group.id, 'n': name}), urgent: true);
      if (d.sent) told++;
    }
    // Ringing out until someone comes in (VoiceSession: someone joining stops it), the call is left, or half a minute.
    Analytics.instance.capture(told > 0 ? UsageEvent.callStarted : UsageEvent.callRingFailed, {'kind': 'group', 'size': group.others.length + 1});
    if (told > 0) {
      Sounds.instance.loop(UiSound.ringOut);
      _ringOutEnds?.cancel();
      _ringOutEnds = Timer(_ringTime, () => Sounds.instance.stopLoop(UiSound.ringOut));
    }
    return told;
  }

  Timer? _ringOutEnds, _ringInEnds, _ringClears;

  /// How long a group's call rings, here or out.
  static const _ringTime = Duration(seconds: 30);

  /// Ringing here while [ringing] is, half a minute at most.
  void _ringIn(bool on) {
    _ringInEnds?.cancel();
    if (!on) return Sounds.instance.stopLoop(UiSound.ringIn);
    Sounds.instance.loop(UiSound.ringIn);
    _ringInEnds = Timer(_ringTime, () => Sounds.instance.stopLoop(UiSound.ringIn));
  }

  /// A `voice` envelope from someone: a space a friend shared (`channel`), or a group calling (`ring`).
  void _received(Received r) {
    if (r.envelope.kind != 'voice') return;
    final b = r.envelope.body;
    switch (b['t']) {
      case 'channel':
        // Only from a friend.
        if (Buddies.instance.byId(r.peer.id)?.state != 'yes') return;
        final c = VoiceChannel.fromJson({'s': b['s'], 'n': b['n'], 'o': b['o'], 'k': b['k']});
        if (c == null) return;
        // Said on screen, Join and Not now, unless already in its call or a group is calling.
        // The name this phone keeps for the friend first: the sender's own word for itself after.
        final ring = ringing;
        if (session?.channel.room != c.room && (ring == null || ring.invite || DateTime.now().difference(ring.at) >= _ringTime)) {
          ringing = VoiceRing(c, Buddies.instance.byId(r.peer.id)?.shown ?? '${b['by'] ?? nameOf(r.peer.id)}', DateTime.now(), invite: true);
          notifyListeners();
        }
        if (own.any((o) => o.seed == c.seed)) return;
        // Shared again by a friend, after it was removed: wanted again.
        _unmarkGone(c.seed);
        own = [...own, c];
        _came(c.seed);
        unawaited(_keep());
      case 'rcs' || 'rcc' || 'rcq':
        // A call on another of this account's devices, worked from here, or this one's worked from there (GMFB-67;
        // lib/voice/remote_call.dart).
        RemoteCall.instance.received(b, mine: r.peer.id == Net.instance.id, at: r.envelope.at);
      case 'call' || 'cancel' || 'decline' || 'answered':
        // Calling one friend (lib/voice/friend_calls.dart, GMFB-28). Not rung where a call can't be answered: a page
        // in a browser, which has no calls yet (Sms.callsHere); the account's other devices ring as they did.
        if (!Sms.callsHere) return;
        FriendCalls.instance.received(r, mine: r.peer.id == Net.instance.id);
      case 'ring':
        if (!Sms.callsHere) return;
        final g = Groups.instance.all.where((g) => g.id == b['g'] && !g.gone).firstOrNull;
        if (g == null || g.member(r.peer.id) == null) return;
        final ring = ringing = VoiceRing(VoiceChannel.ofGroup(g.id, g.name), '${b['n'] ?? nameOf(r.peer.id)}', DateTime.now());
        // Not while already in that call.
        if (session?.channel.room != ring.channel.room) _ringIn(true);
        // Put away when unanswered for as long as it rings.
        _ringClears?.cancel();
        _ringClears = Timer(_ringTime, () {
          if (identical(ringing, ring)) dismissRing();
        });
        notifyListeners();
    }
  }

  /// A friend's call ringing here ([FriendCalls]) for [time] at most; [onUnanswered] where it rang out.
  void ringFor(VoiceRing ring, Duration time, {required void Function() onUnanswered}) {
    ringing = ring;
    if (session?.channel.room != ring.channel.room) _ringIn(true);
    _ringClears?.cancel();
    _ringClears = Timer(time, () {
      if (!identical(ringing, ring)) return;
      clearRing(ring);
      onUnanswered();
    });
    unawaited(Sms.instance.ringIncoming(ring.from, video: ring.video).catchError((_) {}));
    notifyListeners();
  }

  /// [ring] put away without an answer from here (called off, answered on another device).
  void clearRing(VoiceRing ring) {
    if (!identical(ringing, ring)) return;
    _ringClears?.cancel();
    ringing = null;
    _ringIn(false);
    unawaited(Sms.instance.ringEnded().catchError((_) {}));
    _raiseOffer();
    notifyListeners();
  }

  void dismissRing() {
    _ringClears?.cancel();
    // An offer put off is kept, and raised again when the app next opens; the next one waiting comes up now.
    final r = ringing;
    if (r != null && r.offer) _putOff.add(r.channel.seed);
    // A friend's call: Decline, and the caller is told (GMFB-28).
    if (r != null && r.callId != null) {
      FriendCalls.instance.decline(r);
      unawaited(Sms.instance.ringEnded().catchError((_) {}));
    }
    ringing = null;
    _ringIn(false);
    _raiseOffer();
    notifyListeners();
  }

  // --- hangouts: chat and roles (lib/voice/hangout.dart, lib/voice/roles.dart) -----------------------------------

  /// Each space's chat and roles, by its seed, once made ([hangoutFor]).
  final Map<String, HangoutRoom> _hangouts = {};

  /// How many holders each space's chat room has ([hold], [release]): it closes when the last lets go.
  final Map<String, int> _holds = {};

  /// The spaces this device is no longer in (their circle left, or taken away), by seed: the chat room of each is set
  /// aside ([_left]) once its last holder has let go ([release]).
  final Set<String> _letGo = {};

  /// Those rooms, closed, by seed: no longer among the ones looked at at each change ([_hangouts]), and back there as
  /// they were if this device joins the space again ([_made]). What was under way in one as it was left (a file going
  /// up, words waiting for the relay, a post being checked) ends in it: a second room over the same store wouldn't have
  /// it, and each of the two would write over what the other kept.
  final Map<String, HangoutRoom> _left = {};

  /// The chat room the space with [seed] has, back from where it was set aside; null where none is made yet.
  HangoutRoom? _made(String seed) {
    final left = _left.remove(seed);
    if (left != null) _hangouts.putIfAbsent(seed, () => left);
    return _hangouts[seed];
  }

  /// Says who this device is again in every space's chat it holds: its game began or ended (lib/games/game_activity.dart).
  void sayMeEverywhere() {
    for (final room in _hangouts.values) {
      room.sayMe();
    }
  }

  /// [c]'s chat and roles where they are made already; null where not (nothing is made).
  HangoutRoom? heldHangout(VoiceChannel c) => _hangouts[c.seed];

  /// A preview can be read from disk even before the route exists.
  bool loadingHistory(VoiceChannel c) =>
      _hangouts[c.seed]?.loadingHistory ?? (_route == null && _app != null && c.hangout && _messagesOf(c).isEmpty);

  /// [c]'s chat and roles: made on first need, kept for as long as the app runs (its messages and roster are kept
  /// with the device's choices between runs). Null for a group's channel, or before the relay is connected.
  HangoutRoom? hangoutFor(VoiceChannel c) {
    if (!c.hangout) return null;
    final have = _made(c.seed);
    if (have != null) {
      // A blend more than one circle of this device's is in: its room is held as the circle it speaks from has it (the
      // one whose list it was last opened from, or chosen beside the composer; CircleBlends.channelAs), whichever
      // circle's list asks for the room. Before, whichever asked last decided, so a list drawn behind could change the
      // circle a message was tagged with.
      if (c.blend && c.circle != null) {
        final as = Circles.instance.blends.channelAs(c);
        if (have.channel.circle != as.circle) have.updateChannel(as);
      }
      return have;
    }
    final route = _route;
    if (route == null) return null;
    if (c.blend && c.circle != null) c = Circles.instance.blends.channelAs(c);
    final room = HangoutRoom(
      channel: c,
      route: route,
      name: _myName,
      username: _deskName == null ? Me.instance.username : _deskUsername,
      signer: signer,
      store: _app == null ? null : AppHangoutStore(_app!),
    );
    room.onRoster = (_) => _enforce();
    // In a circle's space, whoever the circle put out is not heard (Circles.removeMember).
    room.shut = (id) => Circles.instance.putOutOf(c, id);
    // Only whoever the circle's roles let write in this space is heard; in a read-only space, only its owner and admins,
    // and its room is the one bound to the owner's key, where the relay holds everyone else to it too
    // (lib/circles/welcome.dart). Delegated agents & human/mixed/agents modes share the exact same policy helper.
    wireAgentRoomPolicies(room);
    // The automod (lib/automod/): in a circle's space, the circle's rules and its moderators; outside one, the space's
    // own signed rules. A circle's list changing may change its rules: what is held is looked at again.
    if (c.circle != null) {
      room.circleAutomod = () {
        final circle = Circles.instance.circleOf(room.channel);
        return circle == null ? AutomodRules.defaults : Circles.instance.automodOf(circle);
      };
      room.moderates = (id) => Circles.instance.moderatesIn(room.channel, id);
      if (!_hearsCircles) {
        _hearsCircles = true;
        Circles.instance.addListener(_circlesChanged);
      }
    }
    // A moderator's model, where they chose one: a second look at what is held (lib/automod/automod_ai.dart).
    AutomodAssistant.instance.watch(room);
    // In a paid circle where posts cost: each post's receipt, signed as it goes and checked as it comes
    // (lib/circles/paid_circle.dart).
    Circles.instance.wirePaidPosts(room);
    // A blend's words, key, tag and moderators (lib/circles/blends.dart).
    Circles.instance.blends.wire(room);
    room.onOpened = () {
      Circles.instance.blends.opened(room);
      _mirrorToWeb(room);
    };
    room.onMirror = () => _mirrorToWeb(room);
    unawaited(room.setReadOnly(Circles.instance.readOnlyRoomFor(c)));
    // Someone mentioning this device: its notification (lib/voice/mention_alerts.dart).
    room.onFresh = (fresh) {
      MentionAlerts.instance?.heard(room, fresh, readAt: _readAt[c.seed] ?? 0, nameOf: nameOf);
      // An SMS space this phone texts for: what is written there goes out by text (lib/circles/sms_space.dart).
      SmsSpaces.instance.heard(room, fresh);
      // A question to Claude, where this device answers for the circle (lib/circles/claude.dart).
      ClaudeHost.instance.heard(room, fresh);
      ClaudeHost.codex.heard(room, fresh);
    };
    // An SMS space's phone asking members' phones for their numbers, and their answers (lib/circles/sms_space.dart).
    room.onSignal = (from, said) => SmsSpaces.instance.signal(room, from, said);
    room.addListener(() => SmsSpaces.instance.roomChanged(room));
    if (c.circle != null && !c.blend) {
      final invitations = GatheringAlerts();
      room.addListener(() {
        final app = _app, alerts = MentionAlerts.instance;
        if (app != null && alerts != null) invitations.changed(room, app, alerts);
      });
    }
    // The room and its open chat still receive every update. The global
    // lists only need the two edges of the initial loading state. In
    // particular, a new author in one room shouldn't rebuild the roster
    // and rescan the threads in every other room during replay.
    var tellingHistory = false;
    var messages = room.messages;
    var length = messages.length;
    room.addListener(() {
      final loading = room.receivingHistory;
      if (!loading && (!identical(messages, room.messages) || length != room.messages.length)) {
        messages = room.messages;
        length = messages.length;
        _messageChanges.say();
      }
      if (!loading || !tellingHistory) _roomSaid();
      tellingHistory = loading;
    });
    room.shape.addListener(() {
      if (!room.receivingHistory) _people.say();
    });
    return _hangouts[c.seed] = room;
  }

  /// Whether [_circlesChanged] is told of the circles' changes: from the first of their spaces on.
  bool _hearsCircles = false;

  /// A circle's list may have changed: in each space of a circle its rules are looked at again and, where the space is
  /// open to websites, its bans and rules said there too, in the signed words a page reads.
  void _circlesChanged() {
    for (final room in [..._hangouts.values]) {
      if (room.circleAutomod == null) continue;
      room.automodChanged();
      _mirrorToWeb(room);
    }
  }

  void _mirrorToWeb(HangoutRoom room) {
    if (!room.channel.webOpen) return;
    final m = Circles.instance.circleOf(room.channel)?.manifest;
    if (m == null) return;
    final admins = {for (final id in m.adminGrants.keys) if (m.granted(id) && !m.removed.contains(id)) id};
    unawaited(room.mirrorToWeb(
      admins: {for (final id in admins) if (m.permsOf(id).contains(CirclePerm.circle)) id},
      moderators: {for (final id in admins) if (!m.permsOf(id).contains(CirclePerm.circle)) id},
      removed: m.removed,
      changedBy: m.by ?? '',
      rules: AutomodRules.fromJson(m.extra['am']),
    ));
  }

  /// The hangout open in the conversation's place (the pane) while not in its call: VoiceScreen shows it.
  VoiceChannel? viewing;

  void view(VoiceChannel? c) {
    viewing = c;
    notifyListeners();
  }

  /// For a picture or a test: [room] as its hangout's, with no relay.
  @visibleForTesting
  void putHangout(HangoutRoom room) => _hangouts[room.channel.seed] = room;

  @visibleForTesting
  void clearHangouts() {
    _hangouts.clear();
    _left.clear();
  }

  /// For a test: the way to the relay that joining asks ([join]), as if connected; null for none.
  @visibleForTesting
  set testRoute(VoiceRoute? route) => _route = route;

  /// For a test: the person's choices, where a device chosen is kept ([useInput]), without the rest of [start].
  @visibleForTesting
  set testApp(AppState? app) => _app = app;

  /// For a picture or a test: who the relay says is in [room], as a look would ([members] empty clears it).
  @visibleForTesting
  void putLook(String room, List<String> members) {
    members.isEmpty ? _in.remove(room) : _in[room] = members;
    movedAway.looked(room, members);
    notifyListeners();
  }

  /// For a test: what this device has read, forgotten.
  @visibleForTesting
  void clearRead() => _readAt.clear();

  /// Opens [c]'s chat room while something shows it (its page, or the call): [release] when done.
  Future<HangoutRoom?> hold(VoiceChannel c) async {
    final room = hangoutFor(c);
    if (room == null) return null;
    _holds[c.seed] = (_holds[c.seed] ?? 0) + 1;
    room.name = _myName;
    await room.open();
    return room;
  }

  /// Lets go of one [hold] on [c]'s chat room; the room closes with the last.
  Future<void> release(VoiceChannel c) async {
    final n = (_holds[c.seed] ?? 1) - 1;
    if (n > 0) {
      _holds[c.seed] = n;
      return;
    }
    _holds.remove(c.seed);
    final room = _hangouts[c.seed];
    await room?.close();
    // The room of a space this device is no longer in is set aside, unless it is back in it or still in its call.
    if (room == null || _holds.containsKey(c.seed) || session?.channel.seed == c.seed || !identical(_hangouts[c.seed], room) || !_letGo.remove(c.seed)) return;
    _hangouts.remove(c.seed);
    _left[c.seed] = room;
  }

  String get _myName => _deskName != null ? bareName(_deskName!) : Me.instance.shownName;

  /// The name this device goes by in spaces and circles.
  String get myName => _myName;

  /// Does in the call what the hangout's roster says: who is heard (not muted for everyone, allowed to speak, not
  /// silenced here), whether this device may speak or show video, and leaving when put out.
  void _enforce() {
    final s = session, m = media;
    if (s == null || m == null) return;
    final room = s.channel.hangout ? _hangouts[s.channel.seed] : null;
    for (final id in s.members.keys) {
      m.setPeerMuted(id, _silenced.contains(id) || (room != null && !room.heard(id)));
    }
    s.whispers.check();
    if (room == null) return;
    if (room.putOut != null) {
      unawaited(leave());
      return;
    }
    s.locked = !room.heard(room.me);
    if (s.locked && !s.muted) s.setMuted(true);
    // Brought up to speak on a stage: the hand goes down. And the connections the stage now wants (GMFB-29).
    if (!s.locked && s.hand) s.raiseHand(false);
    s.relink();
    s.videoLocked = !room.can(Perm.video);
    if (s.videoLocked && s.video) unawaited(s.setVideo(false));
    if (s.videoLocked && s.screen) unawaited(s.setScreen(false));
  }

  /// Hops into [c], leaving any other first. [via] is the route of a call that does not go through the relay (a
  /// Discord voice channel's, through its helper: lib/inbox/discord_voice.dart); the relay's otherwise.
  Future<void> join(VoiceChannel c, {bool video = false, VoiceRoute? via}) async {
    if (session?.channel.room == c.room || joining?.room == c.room) return;
    final kind = FriendCalls.isCall(c) ? 'friend' : c.group == null ? 'space' : 'group';
    final attempt = {'video': video, 'kind': kind};
    Analytics.instance.capture(UsageEvent.callJoinAttempted, attempt);
    // Each way in that is refused is counted, with why: call_joined is said only once none was.
    Never no(String reason, String why) {
      Analytics.instance.capture(UsageEvent.callFailed, {...attempt, 'reason': reason});
      throw StateError(why);
    }

    // Not in a browser yet (Sms.callsHere): the screens there offer no way in, and this holds whatever they miss.
    if (!Sms.callsHere) no('browser', 'Calls aren\'t in the browser yet.');
    // A Discord channel has no Uplink room. A generic join or reconnect
    // must never fall through to the hub with its synthetic channel ID.
    if (isDiscordVoice(c) && (via is! DiscordVoiceRoute || via.channel.room != c.room)) {
      no('discord_route', 'Join this channel from its Discord server in Uplink.');
    }
    final route = via ?? _route;
    if (route == null) no('no_relay', 'The relay server isn\'t connected.');
    // A texting or Files space has no call (SpaceKind).
    if (!c.hasVoice) no('no_voice', '${c.name} is a ${c.kind.label.toLowerCase()} space, with no voice.');
    // In a circle, as its roles say (lib/circles: CirclePerm.voice).
    if (!Circles.instance.allows(c, CirclePerm.voice)) {
      no('role', Circles.instance.isAdminsOnly(c) ? 'Only the circle\'s admins can join ${c.name}.' : 'Your role in this circle can\'t talk in voice spaces.');
    }
    // A blend this device's circle was taken out of: its call is sealed under a key it no longer has, so it would
    // come in to silence (lib/circles/blends.dart outOf).
    if (c.blend && Circles.instance.blends.outOf(c.seed)) no('blend', 'Your circle is no longer in this blend.');
    // Said at once, before anything is waited for: leaving another call, opening the chat's room and starting the
    // microphone each take a moment (seconds on a Mac), and the press showed nothing until they were done.
    joining = c;
    notifyListeners();
    try {
      await _join(c, route, video: video, own: via != null);
      final joined = session;
      if (joined == null || !joined.joined || joined.channel.room != c.room) {
        Analytics.instance.capture(UsageEvent.callFailed, {...attempt, 'reason': 'cancelled'});
        return;
      }
      Analytics.instance.capture(UsageEvent.callJoined, {'kind': kind, 'video': joined.video});
      _reportedSession = joined;
      final rtc = media;
      if (rtc is RtcMedia) {
        void connected() {
          if (!identical(session, joined) || !rtc.links.value.keys.any((id) => rtc.linkUp(id) == true)) return;
          rtc.links.removeListener(connected);
          Analytics.instance.capture(UsageEvent.callPeerConnected, {'kind': kind, 'video': joined.video});
        }
        rtc.links.addListener(connected);
        connected();
      }
    } catch (error) {
      Analytics.instance.capture(UsageEvent.callFailed, {...attempt, 'reason': error is TimeoutException ? 'timeout' : 'connection_or_media'});
      rethrow;
    } finally {
      if (identical(joining, c)) {
        joining = null;
        notifyListeners();
      }
    }
  }

  /// The call being come into, from the press until it is joined or has failed ([join]): what the screens say
  /// "Connecting…" for (lib/voice/call_wait.dart).
  VoiceChannel? joining;
  VoiceSession? _reportedSession;

  Future<void> _join(VoiceChannel c, VoiceRoute route, {required bool video, bool own = false}) async {
    // Straight from another call into this one: no disconnected and connected, but the user moved sound as this one
    // is come into (lib/app/sounds.dart).
    final moving = session?.joined ?? false;
    if (moving) session!.quietLeave = true;
    await leave();
    // In a call here again, this one or another: the note that one moved away has had its answer (GMFB-50).
    movedAway.dismiss();
    if (ringing?.channel.room == c.room) {
      // A friend's call answered here: this account's other devices stop ringing (GMFB-28).
      final r = ringing!;
      if (r.callId != null) {
        FriendCalls.instance.answered(r);
        unawaited(Sms.instance.ringEnded().catchError((_) {}));
      }
      ringing = null;
      _ringIn(false);
    }
    final settings = _app == null ? const VoiceSettings() : VoiceSettings.of(_app!);
    // The relay's TURN server, as the hub handed it out with the last room joined: a call falls back on it where the
    // two devices can't reach each other directly (services/relay/lib/turn.dart).
    // A Mac lets go of a microphone muted a while (RtcMedia.micLetGoAfter), except under push to talk.
    final m = media = RtcMedia(
      settings: settings,
      relay: route is HubVoiceRoute ? () => route.hub.callRelay : null,
      // Releasing the headset while receiving an aside would prevent an
      // immediate reply from proving the capture hook is still running.
      keepsMicMuted: () => Keys.instance.pushToTalk || (session?.whispers.blocked ?? false),
    );
    // Sharing the screen on the phone: the call's service takes on the media projection kind between the person
    // agreeing and the capture starting, as Android 14 asks (android CallService.kt; GMFB-27).
    m.screenService = (sharing) => Sms.instance.callStarted(c.name, video: session?.video ?? false, screen: sharing);
    for (final e in _volumes.entries) {
      m.setPeerVolume(e.key, e.value);
    }
    for (final id in _silenced) {
      m.setPeerMuted(id, true);
    }
    final name = _deskName != null ? bareName(_deskName!) : Me.instance.shownName;
    final s = session = VoiceSession(channel: c, route: route, media: m, name: name, username: _deskName == null ? Me.instance.username : _deskUsername, kbps: settings.sendKbps, stereo: settings.sendStereo, adminsOnly: Circles.instance.adminsOnlyJoinFor(c),
        whisperSigner: route is HubVoiceRoute ? route.hub.signer : null,
        whisperAudio: NativeWhisperAudio.supported ? NativeWhisperAudio(() => m.settings.output) : null,
        whisperVolume: (id) => silenced(id) || !(hangoutFor(c)?.heard(id) ?? true) ? 0 : volumeOf(id) * m.settings.outputVolume / 100,
        // Straight only to a friend's install while Direct is on; to anyone else through the relay alone (GMFB-123).
        // A call on a route of its own ([join]'s via) connects on this computer alone (its helper), never by a relay.
        directWith: own ? (_) => true : (id) => Net.instance.callDirectWith(id, isFriend: (id) => Friends.instance.isFriend(Friends.instance.addressOf(id) ?? '')));
    m.links.addListener(s.whispers.check);
    if (route is SessionRoute) (route as SessionRoute).attach(s);
    // Put out by the relay: no longer one of the circle's admins.
    s.onPutOut = () {
      if (identical(session, s)) unawaited(leave());
    };
    if (moving) s.joinSound = UiSound.userMoved;
    // Taken over by another device of this identity coming into the call (VoiceSession.join): this one leaves it, as
    // Leave does, and says so until the person answers (GMFB-50: "a "would you like to reconnect" notification could
    // be nice"). It never comes back by itself: only Bring it back here does that.
    s.onMovedAway = () async {
      if (!identical(session, s)) return;
      await leave();
      movedAway.moved(c);
    };
    // An open space's floor is followed from here, before the chat is held and the relay has answered: the floor is
    // on the screen at once, saying it is connecting, and not the normal call until the relay answers.
    OpenSpaces.instance.follow();
    // And the call itself is on the screen at once, saying what it is waiting for, where it used to show only once
    // the chat's room had been opened (which waits for the relay server).
    notifyListeners();
    // A hangout's chat and roles while in its call: whoever is banned is not answered, and the roster is done.
    final room = await hold(c);
    // Left while its room was being opened (Leave pressed on "Connecting…"): nothing more of it is started. Leaving
    // has let go of the room already.
    if (!identical(session, s)) return;
    if (room != null) {
      if (room.putOut != null) {
        session = null;
        media = null;
        OpenSpaces.instance.follow();
        await release(c);
        throw StateError(room.putOut!);
      }
      s.refuse = (id) => room.roster.banned.contains(id) || Circles.instance.putOutOf(c, id);
      // On a stage two listeners make no connection (GMFB-29).
      s.listens = (id) => room.listens(id == s.route.me ? room.me : id);
      room.sayMe(inVoice: true);
    }
    _saw(c.room);
    s.addListener(notifyListeners);
    s.addListener(_enforce);
    // Its camera or its screen shown to the call is said in the space's room too (GMFB-66).
    s.addListener(_sayPicture);
    // A friend this device is calling came in: it stops ringing out (GMFB-28).
    if (FriendCalls.isCall(c)) s.addListener(() => s.members.isNotEmpty ? FriendCalls.instance.joined(c) : null);
    notifyListeners();
    try {
      final withVideo = video && (room == null || room.can(Perm.video));
      // On the phone the call goes on with the screen locked: its service holds the microphone and keeps the phone
      // awake until the call ends (android CallService.kt).
      await Sms.instance.callStarted(c.name, video: withVideo);
      // Left meanwhile: the call's service was told it ended after it was told it began, so it has stopped.
      if (!identical(session, s)) return;
      await s.join(withVideo: withVideo);
      // Left while it was coming in: the call has undone what it had started (VoiceSession.join).
      if (!identical(session, s)) return;
      // Push to talk (lib/app/keys.dart): in with the microphone off, on only while its key is held.
      if (Keys.instance.pushToTalk) s.setMuted(true, quiet: true);
      _enforce();
      // The call's captions follow it: this device writes out its own voice while anyone wants them (captions.dart).
      CallCaptions.instance.follow();
      // And what the call watches together (watch_together.dart).
      WatchTogether.instance.follow();
      CallMediaRuntime.follow(s, _app);
      // And its soundboard (soundboard.dart).
      Soundboard.instance.follow();
      // And the music played to it (spotify.dart).
      SpotifyMusic.instance.follow();
      // And the sound of a screen shared in it (screen_sound.dart).
      ScreenSound.instance.follow();
      SpotifyMusic.instance.removeListener(_sayMusic); // Once, however often a call is come into.
      SpotifyMusic.instance.addListener(_sayMusic);
      _sayMusic();
      // And the auto leveler (leveler.dart).
      AutoLeveler.instance.follow();
      // And the voice changer, live, where it is on (live_changer.dart).
      unawaited(LiveChanger.instance.follow());
    } catch (e) {
      // Its own failing, not that of a call left meanwhile (and another perhaps come into since, which stays).
      if (identical(session, s)) await leave();
      rethrow;
    }
  }

  /// The settings as they stand (Settings › Voice), and a device chosen: kept, and used in the call there is.
  VoiceSettings get settings => _app == null ? const VoiceSettings() : VoiceSettings.of(_app!);

  /// Settings › Voice and video changed: what can change in a call there is changes now (RtcMedia.applyLive).
  Future<void> settingsChanged() async {
    final m = media;
    if (m is RtcMedia) await m.applyLive(settings);
  }

  // The microphone and the speaker chosen in Settings: kept with the system's name for them (to find one again whose
  // id has changed), and switched to at once in a call there is. An empty id is the system's own.
  Future<void> useInput(String deviceId, {String name = ''}) async {
    _app?.set('voice_input', deviceId);
    _app?.set('voice_input_name', deviceId.isEmpty ? '' : name);
    await media?.setInput(deviceId, name: name);
    notifyListeners();
  }

  Future<void> useOutput(String deviceId, {String name = ''}) async {
    _app?.set('voice_output', deviceId);
    _app?.set('voice_output_name', deviceId.isEmpty ? '' : name);
    await media?.setOutput(deviceId, name: name);
    notifyListeners();
  }

  /// The camera, kept and switched to as the microphone is (GMFB-68). One that will not open leaves the call as it was.
  Future<void> useCamera(String deviceId, {String name = ''}) async {
    _app?.set('voice_camera', deviceId);
    _app?.set('voice_camera_name', deviceId.isEmpty ? '' : name);
    try {
      await media?.setCamera(deviceId, name: name);
    } catch (e) {
      debugPrint('voice: camera $deviceId not opened: $e');
    }
    notifyListeners();
  }

  /// Says in the space's room what this device plays to its call as the DJ, or that it plays nothing (spotify.dart): for
  /// the circle's list of whoever is not in the call.
  void _sayMusic() {
    final s = session, m = SpotifyMusic.instance;
    if (s == null) return;
    _hangouts[s.channel.seed]?.sayMusic(m.mine ? m.state?.now?.song.shown ?? '' : '');
  }

  /// Says in the space's room that this device has its camera on in the call, or shares its screen there, as that
  /// changes: for the mark beside it in the circle's list of whoever is not in the call (GMFB-66).
  void _sayPicture() {
    final s = session;
    if (s == null) return;
    _hangouts[s.channel.seed]?.sayPicture(camera: s.video && !s.screen, screen: s.screen);
  }

  /// What [id] ('me' for this device) shows [c]'s call: their camera, or their screen (GMFB-66: "show what users are
  /// streaming and or sharing video"). As the call itself says where this device is in it; from outside it, as their
  /// greeting in the space's room says (HangoutPerson.camera), which a build from before never does.
  ({bool camera, bool screen}) pictureOf(VoiceChannel c, String id) {
    final s = session;
    if (s != null && s.channel.room == c.room) {
      if (id == 'me') return (camera: s.video && !s.screen, screen: s.screen);
      final m = s.members[id];
      return (camera: m != null && m.video && !m.screen, screen: m?.screen ?? false);
    }
    final p = _hangouts[c.seed]?.present[id];
    return (camera: p?.camera ?? false, screen: p?.screen ?? false);
  }

  /// Leaves the call this device is in, if any: ends the phone's call service, the captions and watching together,
  /// and lets go of the hangout's chat held for the call.
  Future<void> leave() async {
    final s = session;
    if (s != null && identical(_reportedSession, s)) {
      _reportedSession = null;
      final since = s.since;
      Analytics.instance.capture(UsageEvent.callLeft, {if (since != null) 'seconds': DateTime.now().difference(since).inSeconds, 'screen': s.screen, 'video': s.video});
    }
    if (s != null) media?.links.removeListener(s.whispers.check);
    s?.whispers.interrupt();
    session = null;
    CallMediaRuntime.follow(null, null);
    CallCaptions.instance.follow();
    WatchTogether.instance.follow();
    Soundboard.instance.follow();
    SpotifyMusic.instance.removeListener(_sayMusic);
    SpotifyMusic.instance.follow();
    ScreenSound.instance.follow();
    if (s != null) _hangouts[s.channel.seed]?.sayMusic('');
    OpenSpaces.instance.follow();
    Sounds.instance.stopLoop(UiSound.ringOut);
    media = null;
    AutoLeveler.instance.follow();
    unawaited(LiveChanger.instance.follow());
    if (s != null) unawaited(Sms.instance.callEnded());
    // A call to a friend not answered yet is called off (GMFB-28).
    if (s != null) FriendCalls.instance.left(s.channel);
    if (s == null) {
      // Nothing to leave here; a call still being closed ([_leaving]) is waited for, so that the next is not come into
      // while the last still holds the microphone.
      try {
        await _leaving;
      } catch (_) {}
      notifyListeners();
      return;
    }
    s.removeListener(notifyListeners);
    s.removeListener(_enforce);
    s.removeListener(_sayPicture);
    // Out of the call on the screen at once. Closing its connections and letting go of the microphone takes seconds
    // on a Mac (Apple's audio engine), and until that was done the call stood there as if Leave had not been pressed.
    final room = _hangouts[s.channel.seed];
    room?.sayPicture(camera: false, screen: false);
    room?.sayMe(inVoice: false);
    notifyListeners();
    final before = _leaving;
    final closing = _leaving = () async {
      try {
        await before;
      } catch (_) {}
      await s.leave();
      final r = s.route;
      if (r is SessionRoute) (r as SessionRoute).detach();
      if (room != null) await release(s.channel);
    }();
    try {
      await closing;
    } finally {
      if (identical(_leaving, closing)) _leaving = null;
    }
    notifyListeners();
  }

  /// The last call left, while it is still being closed ([leave]).
  Future<void>? _leaving;
}

/// A call this device was in until another of the person's devices came into it, and when it went (GMFB-50).
class MovedCall {
  const MovedCall(this.channel, this.at);
  final VoiceChannel channel;
  final DateTime at;
}

/// The note that a call moved from this device to another of the person's (GMFB-50, Kevin: "If you are on your pc
/// talking in a call and switch to your phone a "would you like to reconnect" notification could be nice. Maybe a
/// sticky toast notification?"). It holds the call from [moved] until the person brings it back ([bringBack]) or puts
/// the note away ([dismiss]), and lets go of it by itself when the call is over ([looked]: nobody left in its room)
/// or after [keep], when the offer is stale. The screens only draw what it holds (lib/ui/calls/call_moved_note.dart).
class MovedAway extends ValueNotifier<MovedCall?> {
  MovedAway({required this.bring, this.keep = const Duration(minutes: 10)}) : super(null);

  /// Joins the call again from this device, which moves it back here (Voice.join).
  final Future<void> Function(VoiceChannel channel) bring;

  /// How long the note stays when nobody answers it.
  final Duration keep;
  Timer? _ends;

  /// The call in [channel] was taken over by another of this person's devices just now.
  void moved(VoiceChannel channel) {
    _ends?.cancel();
    value = MovedCall(channel, DateTime.now());
    _ends = Timer(keep, dismiss);
  }

  /// Puts the note away: it is not shown again for this move.
  void dismiss() {
    _ends?.cancel();
    _ends = null;
    value = null;
  }

  /// Who the relay says is in [room] now: with nobody left the call is over, and there is nothing to bring back.
  void looked(String room, List<String> members) {
    if (members.isEmpty && value?.channel.room == room) dismiss();
  }

  /// Bring it back here: the note goes, and this device joins the call again. Whatever stops the join is thrown.
  Future<void> bringBack() async {
    final c = value?.channel;
    if (c == null) return;
    dismiss();
    await bring(c);
  }
}

/// A hangout's chat and roster kept with the device's choices (`hangout_<room>_m`, `hangout_<room>_r`).
class AppHangoutStore implements HangoutStore, HangoutChangesStore, HangoutVotesStore {
  AppHangoutStore(this.app);
  final AppState app;

  @override
  String? votesOf(String room) => app.choice('hangout_${room}_v', '');

  // HangoutRoom tells its own listeners. Writing the replay journal (names,
  // cosmetics, reactions, polls and receipts) must not redraw every screen.
  @override
  void keepVotes(String room, String votes) => app.keep('hangout_${room}_v', votes);

  /// A space's messages: from its file where this device keeps them in files (lib/voice/space_history.dart), else from
  /// the choices, as before. Read from the choices once files are kept, they are moved into the file and the choice
  /// emptied, so what was held there is not lost and not read again.
  @override
  List<HangoutMessage> messages(String room) {
    final files = SpaceHistory.instance;
    final key = 'hangout_${room}_m';
    if (files.on) {
      final ahead = files.ahead<HangoutMessage>(room);
      if (ahead != null) return ahead;
      final kept = files.rows(room);
      if (kept != null) return _read(kept);
      final old = app.choice(key, '');
      if (old.isEmpty || old == '[]') return const [];
      files.write(room, old);
      app.keep(key, '');
      return _parse(old);
    }
    return _parse(app.choice(key, '[]'));
  }

  /// Has every space's messages read and made aside as the app starts (SpaceHistory.readAhead), for when the relay
  /// comes up and joins them all.
  static Future<void> readAhead() => SpaceHistory.instance.readAhead(_read);

  static List<HangoutMessage> _parse(String json) {
    try {
      return _read(jsonDecode(json) as List);
    } catch (_) {
      return const [];
    }
  }

  static List<HangoutMessage> _read(List<Object?> rows) {
    try {
      return [for (final j in rows) if (j is Map && j['f'] is String) ?HangoutMessage.fromJson(j.cast<String, dynamic>(), j['f'] as String)];
    } catch (_) {
      return const [];
    }
  }

  @override
  void keepMessages(String room, List<HangoutMessage> messages) => _keep(room, messages, null);

  @override
  void keepChanges(String room, List<HangoutMessage> messages, {Iterable<HangoutMessage> changed = const [], Iterable<String> gone = const [], bool now = false}) =>
      _keep(room, messages, {for (final m in changed) m.id: m.toStored, for (final id in gone) id: null}, now: now);

  void _keep(String room, List<HangoutMessage> messages, Map<String, Object Function()?>? changes, {bool now = false}) {
    final files = SpaceHistory.instance;
    if (!files.on) return app.keep('hangout_${room}_m', jsonEncode([for (final m in messages) m.toStored()]));
    // Made into JSON when the file is written, a moment after the last change, not at each message: the list as it
    // stands now, whatever becomes of the room's own.
    final make = _maker(List.of(messages, growable: false));
    changes == null ? files.writeLater(room, make, rows: messages.length) : files.writeChanges(room, changes, make, rows: messages.length, now: now);
    if (app.choice('hangout_${room}_m', '').isNotEmpty) app.keep('hangout_${room}_m', '');
  }

  /// What makes [held] into JSON, with nothing else about it: many are made aside (SpaceHistory.asideRows).
  static String Function() _maker(List<HangoutMessage> held) => () => jsonEncode([for (final m in held) m.toStored()]);

  @override
  Roster? roster(String room) {
    try {
      return Roster.fromJson(jsonDecode(app.choice('hangout_${room}_r', '')));
    } catch (_) {
      return null;
    }
  }

  @override
  void keepRoster(String room, Roster roster) => app.keep('hangout_${room}_r', jsonEncode(roster.toJson()));
}

/// A space's thread as its circle's list names it (GMFB-102): the message it hangs from, its replies, the newest's time.
@immutable
class SpaceThreadEntry {
  const SpaceThreadEntry({required this.root, required this.count, required this.lastAt});
  final HangoutMessage root;
  final int count;
  final int lastAt;

  String get id => root.id;
}

/// What of a space's messages, [length] of them read up to [since] by [me], is unread and from others: how many, and
/// those that mention anyone ([Voice.unreadIn], [Voice.mentionsIn]).
typedef _Unread = ({int length, int since, String me, int count, List<HangoutMessage> naming});

/// [Voice.shape]'s teller, and [Voice.people]'s.
class _Said extends ChangeNotifier {
  void say() => notifyListeners();
}
