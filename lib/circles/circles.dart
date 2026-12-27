/// The circles of this device: what the core says of them, for the screens, and what a person does with them, for the
/// core (native/core/src/circles).
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:ghost_relay/automod/automod.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/packet.dart';

import '../agents/agents.dart' show AgentAttribution, AgentsManager, SpaceAgentMode;
import '../analytics/analytics.dart';
import '../app/app_seen.dart';
import '../app_core.dart';
import '../app_state.dart';
import '../friends/buddies.dart';
import '../friends/groups.dart';
import '../invites/invite_relay.dart' show InviteRelayError;
import '../invites/link_relay.dart';
import '../me/me.dart';
import '../net/hub_carrier.dart';
import '../net/move_statement.dart';
import '../net/net.dart';
import '../net/switchboard.dart';
import '../sms.dart';
import '../voice/channels.dart';
import '../voice/hangout.dart' show HangoutRoom;
import '../voice/voice.dart';
import 'blend.dart';
import 'circle.dart';
import 'circle_keys.dart';
import 'invite_word.dart';
import 'paid_circle.dart';
import 'sms_space.dart' show smsTexterOf;
import 'welcome.dart';

export 'blend.dart';
export 'circle.dart';
export 'circle_keys.dart';
export 'slow_mode.dart';
export 'welcome.dart';

part 'access.dart';
part 'blends.dart';
part 'circle_relays.dart';
part 'circles_host.dart';

/// Someone came into a circle while this device was there to hear it.
@immutable
class CircleJoin {
  const CircleJoin(this.circle, this.id, this.name);
  final Circle circle;
  final String id;
  final String name;

  String get line => '${name.isNotEmpty ? name : 'Someone new'} joined ${circle.name}';
}

/// An invite that waits for an answer.
@immutable
class CircleInvite {
  const CircleInvite(this.circle, this.from, this.at, {this.later = false, this.link = false, this.fresh = false});

  final Circle circle;

  /// Who sent it; empty for a link alone.
  final String from;
  final DateTime at;

  /// Put aside for another time.
  final bool later;
  final bool link;

  /// It came in this run of the app, and nobody has seen it yet.
  final bool fresh;

  String get seed => circle.seed;

  /// How many spaces it has, where the invite said.
  int? get spaceCount => circle.manifest.isSigned || circle.spaces.isNotEmpty ? circle.spaces.length : null;
}

typedef CircleAdminAsk = core.CircleAdminAsk;

/// [words] as the name of a circle, a space or a heading: at most 100 characters.
String? capName(String? words) {
  final w = words?.trim();
  if (w == null || w.length <= 100) return w;
  return w.substring(0, 100).trim();
}

/// What is known of a circle beside its record.
class _About {
  /// Everyone who was ever heard of there, with the name they last went by, and whether that is all of them.
  final people = <String, String>{};
  bool gathered = false;

  /// Who is in its room now, but this device.
  final here = <String>{};
  List<CircleSystemNote> notes = const [];
  Map<String, core.CircleRelay> relays = const {};
}

class Circles extends ChangeNotifier {
  Circles._();
  static final Circles instance = Circles._();

  /// Circles of a test's own: [signer]'s, on [route], kept in [app], with the [keys] others had kept ([keptKeys]).
  @visibleForTesting
  factory Circles.forTest({NetSigner? signer, VoiceRoute? route, AppState? app, String keys = '', String? name, AppCore? seat}) {
    final circles = Circles._()
      ..signerOverride = signer
      .._name = name
      .._app = app
      .._keysText = keys
      .._seat = seat;
    circles
      .._ask((_) async {})
      .._rooms.route = route;
    return circles;
  }

  AppState? _app;
  late final _rooms = _Rooms(this);
  late final CircleBlends blends = CircleBlends._(this);
  late final CircleRelays relays = CircleRelays._(this);
  late final paid = PaidAccess(() {
    _core;
    return _seat!;
  })..addListener(notifyListeners);
  late final CircleKeys keys = CircleKeys(this);

  /// Whose they are.
  NetSigner? get signer => signerOverride ?? Voice.instance.signer;
  @visibleForTesting
  NetSigner? signerOverride;
  String? _name;

  // The core.

  AppCore? _seat;
  AppCore get callSeat => _seat ??= AppCore();

  /// The core that they run in from here on, where a test has it do something else too.
  @visibleForTesting
  set seat(AppCore seat) {
    _leaveSeat();
    _seat = seat;
  }

  core.CorePart? _part;
  StreamSubscription<core.CirclesShown>? _shown;

  /// The person the core was last told of, by their id and name.
  (String?, String)? _told;

  /// The texts it keeps between two runs of the app, each as it is with nothing in it: those that the whole app is told
  /// of, and the rest.
  static const _loud = {
    'circles': '[]', 'circles_gone': '[]', 'circles_was': '{}', 'circles_joined_at': '{}', 'circles_joined': '{}', 'circles_announce': '[]', //
    'circles_moves_done': '[]', 'circles_admin_asks': '[]', 'circles_owner_moves': '{}', 'circle_invites': '[]',
  };
  static const emptyTexts = {
    ..._loud, 'circles_left_at': '{}', 'circles_seen': '{}', 'circles_last_join': '{}', 'circles_joins': '{}', 'circles_system': '{}', //
    'circle_relays': '{}', 'circles_blends': '{}',
  };
  final _kept = <String, String>{};
  bool _cleared = false;

  /// The core, told of all that it is to know before it is asked anything.
  AppCore get seat {
    final seat = _seat ??= AppCore();
    if (_part == null) _begin(seat);
    _signIn(seat.running);
    return seat;
  }

  core.Core get _core => seat.running;

  void _begin(AppCore seat) {
    seat.circles = this;
    final kept = {for (final name in emptyTexts.keys) name: _cleared ? '' : _app?.choice(name, '') ?? _kept[name] ?? ''};
    _cleared = false;
    if (_given) kept['circles'] = jsonEncode([for (final c in _all) c.toJson()]);
    _given = false;
    seat.running.add(
      _part = core.CorePart(
        kept: kept,
        keep: _keep,
        begin: (it) {
          for (final work in _doing.keys.toList()) {
            _done(work, core.CircleDid.refused, '');
          }
          _told = null;
          _signIn(it);
          unawaited(it.circlesBegin(keys: _keysText, device: _device, quantum: CircleKeys.postQuantum).catchError(_missed));
          unawaited(it.circlePagesBegin().catchError(_missed));
          _lastCompany = null;
          _company();
        },
      ),
    );
    paid.begin(seat, _app);
    if (_shown == null) {
      _shown = seat.running.circles().listen(_take);
      _members = seat.running.circleMembers().listen(_people);
      _blends = seat.running.blendsShown().listen(blends._take);
      AppSeen.now.addListener(_seen);
      _outside.addListener(_company);
    }
  }

  void _signIn(core.Core it) {
    final me = signer, name = _name ?? Voice.instance.myName;
    if (_told == (me?.id, name)) return;
    _told = (me?.id, name);
    unawaited(it.circlesSignIn(me?.publicKey, name).catchError(_missed));
  }

  void _keep(String name, String value) {
    if (!_keeps) return;
    final app = _app;
    if (app == null) {
      _kept[name] = value;
    } else {
      _loud.containsKey(name) ? app.set(name, value) : app.keep(name, value);
    }
  }

  /// The core failed: it has begun again by itself.
  static void _missed(Object _) {}

  void _ask(Future<void> Function(core.Core) turn) => unawaited(turn(_core).catchError(_missed));

  /// What was asked of the core and is not done yet.
  final _doing = <int, Completer<({core.CircleDid did, String said})>>{};
  int _works = 0;

  Future<({core.CircleDid did, String said})> _do(Future<void> Function(core.Core, int) turn) {
    final it = _core, work = ++_works, done = _doing[work] = Completer();
    unawaited(turn(it, work).catchError((_) => _done(work, core.CircleDid.refused, '')));
    return done.future;
  }

  void _done(int work, core.CircleDid did, String said) => _doing.remove(work)?.complete((did: did, said: said));

  /// Whether a change is so now, also where it was before.
  Future<bool> _change(Future<void> Function(core.Core, int) turn) async => (await _do(turn)).did != core.CircleDid.refused;

  /// Is done once the core has done all that it was asked so far.
  @visibleForTesting
  Future<void> get settled => running.settled;
  @visibleForTesting
  core.Core get running => _core;

  void _take(core.CirclesShown it) {
    if (_given) return;
    final me = _told?.$1 ?? '', had = {for (final c in _all) c.seed: c};
    var tell = it.order != null || it.invites != null || it.asks != null || it.same != null || it.left != null;
    var record = it.order != null, relayed = false, opened = false;
    for (final c in it.circles) {
      final about = _about[c.seed] ??= _About();
      for (final (:id, :name) in c.people) {
        tell |= name == null;
        name == null ? about.people.remove(id) : about.people[id] = bareName(name);
      }
      if (c.here case final here?) {
        about.here
          ..clear()
          ..addAll(here);
      }
      for (final (:id, :here) in c.moved) {
        here ? about.here.add(id) : about.here.remove(id);
      }
      if (c.notes case final notes?) {
        about.notes = List.unmodifiable([for (final note in notes) CircleSystemNote.of(note)]);
        tell = true;
      }
      if (c.relays case final all?) {
        about.relays = {for (final relay in all) relay.relay: relay};
        relayed = true;
      }
      if (c.line == null && c.record == null && c.pictures == null) continue;
      final was = had[c.seed], now = had[c.seed] = was?.withShown(c, me) ?? Circle.shown(c, me);
      about.gathered |= now.line.gathered;
      opened |= now.line.open && !(was?.line.open ?? false);
      record |= c.record != null || c.pictures != null;
      tell |= was == null || _tells(was.line, now.line);
    }
    _all = [for (final seed in it.order ?? [for (final c in _all) c.seed]) ?had[seed]];
    if (it.order case final order?) {
      _about.removeWhere((seed, _) => !order.contains(seed));
      _rows.removeWhere((seed, _) => !order.contains(seed));
      _orders.removeWhere((seed, _) => !order.contains(seed));
    }
    if (it.invites case final all?) {
      invites = [
        for (final i in all) CircleInvite(Circle.shown(i.circle, me), i.from, DateTime.fromMillisecondsSinceEpoch(i.at), later: i.later, link: i.byLink, fresh: i.fresh),
      ];
    }
    if (it.asks case final asks?) adminAsks = asks;
    if (it.same case final same?) moved = {for (final (:old, :now) in same) old: now};
    if (it.left case final all?) {
      _gone = {for (final c in all) if (c.gone) c.seed};
      left = {for (final c in all) if (c.at > 0) c.seed: c.at};
    }
    if (!_ready.isCompleted) _ready.complete();
    if (record) _changed();
    if (relayed) relays._shown();
    if (opened) relays.ready.value++;
    if (tell || record || relayed) notifyListeners();
  }

  StreamSubscription<List<core.CircleMembers>>? _members;
  StreamSubscription<core.BlendView>? _blends;
  final _orders = <String, List<String>>{};
  final _rows = <String, Map<String, core.CircleMember>>{};

  /// Both the drawer and settings can read the same turn.
  Iterable<core.CircleMember> membersOf(Circle c) sync* {
    final rows = _rows[c.seed];
    if (rows == null) return;
    for (final id in _orders[c.seed] ?? const <String>[]) {
      if (rows[id] case final row?) yield row;
    }
  }

  void _people(List<core.CircleMembers> changes) {
    if (_given) return;
    var names = false;
    for (final change in changes) {
      final rows = _rows[change.seed] ??= {};
      if (change.order case final order?) {
        final listed = order.toSet();
        rows.removeWhere((id, _) => !listed.contains(id));
        _orders[change.seed] = order;
        names = true;
      }
      for (final row in change.changed) {
        rows[row.id] = row;
      }
    }
    if (names) _company();
    if (changes.isNotEmpty) notifyListeners();
  }

  late final _outside = Listenable.merge([Voice.instance.shape, Me.instance, Buddies.instance, Groups.instance]);
  String? _lastCompany;

  /// Calls, contact names and this device's cosmetics can change independently of chat.
  void _company() {
    final seat = _seat;
    if (seat == null || _part == null || _given) return;
    final voice = Voice.instance, session = voice.session;
    final spaces = <core.CircleCompany>[];
    for (final c in _all) {
      for (final s in c.channels) {
        if (!s.hasVoice) continue;
        final joined = session != null && session.channel.room == s.room;
        spaces.add((space: s.seed, joined: joined, voices: joined ? session.members.keys.toList() : voice.inChannel(s).toList()));
      }
    }
    final ids = {for (final rows in _rows.values) ...rows.keys};
    final names = <core.CircleAuthor>[for (final id in ids) (id: id, name: voice.nameOf(id))];
    final me = signer?.id ?? voice.me ?? '', status = Me.instance.status, plate = Me.instance.cosmetics.nameplate;
    final said = jsonEncode([me, status, plate, for (final s in spaces) [s.space, s.joined, s.voices], for (final n in names) [n.id, n.name]]);
    if (said == _lastCompany) return;
    _lastCompany = said;
    unawaited(seat.running.circleCompany(spaces: spaces, names: names, status: status, plate: plate, me: me).catchError(_missed));
  }

  void _tell() => notifyListeners();

  /// Whether what is new of a circle on this device is anything that is seen.
  static bool _tells(core.CircleLine was, core.CircleLine now) =>
      was.owner != now.owner ||
      was.loading != now.loading ||
      was.joined != now.joined ||
      was.mayRenew != now.mayRenew ||
      was.renewing != now.renewing ||
      !listEquals(was.claims, now.claims) ||
      !listEquals(was.out, now.out);

  /// The spaces of the circles, or which circles there are, may be others now.
  void _changed() {
    if (_app != null && !Voice.separateKey) unawaited(Net.instance.want('circles', all.isNotEmpty));
    Voice.instance.setCircled([for (final c in all) ...c.channels]);
    _company();
  }

  /// The app begins with them. A list that was kept is here once this is done.
  Future<void> start(AppState app) async {
    if (_app != null) return;
    _app = app;
    _starting = true;
    CircleKeys.app = keys;
    HangoutRoom.moved = () => moved;
    try {
      _keysText = await Sms.instance.secretRead(CircleKeys.secretsName) ?? '';
    } catch (_) {
      // Nothing is sealed without them, and nothing written over them.
      _keysText = null;
    }
    _writesKeys = true;
    _device = HubCarrier.device.isEmpty ? _device : HubCarrier.device;
    _leaveSeat();
    _seat = AppCore.of(app);
    Net.instance.listen(blends._received);
    Voice.instance.addListener(_follow);
    _follow();
    _ask((_) async {});
    await _ready.future;
    _starting = false;
    if (all.isEmpty) notifyListeners();
  }

  /// Nothing of them is kept from here on, but, where [late], what was heard a moment ago: another account is put in the
  /// place of this one, or the app ends.
  Future<void> stop({bool late = true}) async {
    if (late) await writeLate();
    _keeps = false;
  }

  bool _keeps = true;

  void _leaveSeat() {
    AppSeen.now.removeListener(_seen);
    _outside.removeListener(_company);
    unawaited(_members?.cancel());
    unawaited(_blends?.cancel());
    _members = null;
    _blends = null;
    _orders.clear();
    _rows.clear();
    _lastCompany = null;
    unawaited(_shown?.cancel());
    _shown = null;
    if (_part case final part?) _seat?.running.remove(part);
    _part = null;
    paid.leave();
    if (_seat case final seat? when _app == null || seat != AppCore.of(_app!)) unawaited(seat.running.end().catchError(_missed));
    _seat = null;
  }

  void _seen() {
    if (!AppSeen.now.value) unawaited(writeLate());
  }

  /// Keeps at once what was heard a moment ago.
  Future<void> writeLate() => _core.circlesKeep(null).catchError(_missed);

  /// The route to the relay changed, and with it, it may be, the account that signs.
  void _follow() {
    final route = Voice.instance.route;
    if (identical(route, _rooms.route)) return;
    _rooms.route = route;
    _core;
    if (route != null) unawaited(Voice.instance.carryOver());
  }

  // The keys. They are kept beside the account's own, in the system's key store.

  String? _keysText = '';
  String _device = NetCrypto.hex(NetCrypto.randomBytes(16));
  bool _writesKeys = false;
  Future<void>? _writing;

  @visibleForTesting
  String get keptKeys => _keysText ?? '';

  void _keepKeys(String text) {
    _keysText = text;
    if (_writesKeys) _writing ??= _writeKeys();
  }

  /// Those that change together are written together, and those that change meanwhile after them.
  Future<void> _writeKeys() async {
    await null;
    for (String? written; written != _keysText;) {
      written = _keysText;
      try {
        await Sms.instance.secretKeep(CircleKeys.secretsName, written!);
      } catch (_) {}
    }
    _writing = null;
  }

  Future<void> forgetKeys() async {
    await _core.circlesForgetKeys();
    await _writing;
  }

  void quantum(bool on) {
    if (_part != null) _ask((it) => it.circlesQuantum(on));
  }

  void askKey(String circle) => _ask((it) => it.circleAskKey(circle, false));
  void noteSaid(String circle) => _ask((it) => it.circleSaid(circle));

  /// Asks for a circle's newest key again, as the person has just bought their way in.
  void askKeyAgain(Circle c) => _ask((it) => it.circleAskKey(c.seed, true));

  /// Whether the person may have the circle's key changed, and whether it is being changed.
  bool mayRenewKey(Circle c) => bySeed(c.seed)?.line.mayRenew ?? false;
  bool renewingKey(Circle c) => bySeed(c.seed)?.line.renewing ?? false;

  Future<bool> renewKeyNow(Circle c) => _change((it, work) => it.circleNewKey(work, c.seed));

  // Which there are.

  List<Circle> get all => _all;
  List<Circle> _all = [];

  /// Puts circles made by hand in the place of those there are: the core takes them over before it is asked anything.
  @visibleForTesting
  set all(List<Circle> circles) {
    _all = circles;
    _given = true;
    if (_part case final part?) _seat?.running.remove(part);
    _part = null;
    paid.leave();
  }

  bool _given = false;
  final _about = <String, _About>{};
  final _ready = Completer<void>();
  bool _starting = false;

  bool get started => _app != null;

  /// The circles that were left, not to come back by what another device has; and when the person left each.
  Set<String> _gone = {};
  bool removed(String seed) => _gone.contains(seed);
  Map<String, int> left = {};

  /// Whether none is shown because none was read yet.
  bool get loadingList => all.isEmpty && (_starting || _initialReads > 0);
  int _initialReads = 0;

  Future<void> readInitialList(Future<void> Function() read) async {
    if (all.isNotEmpty) return read();
    if (++_initialReads == 1) notifyListeners();
    try {
      await read();
    } finally {
      if (--_initialReads == 0) notifyListeners();
    }
  }

  Circle? bySeed(String seed) => all.where((c) => c.seed == seed).firstOrNull;
  Circle? circleOf(VoiceChannel space) => space.circle == null ? null : bySeed(space.circle!);
  Circle _now(Circle c) => bySeed(c.seed) ?? c;

  List<CircleRelay> relaysOf(Circle circle) => relays.liveOf(circle);

  /// When the person last came into it.
  int joinedAt(String seed) => bySeed(seed)?.line.joined ?? 0;

  /// Whether more of its first records is to come, and so nothing in it is to be shown as missing.
  bool loadingSpaces(Circle c) => c.awaitingManifest || (bySeed(c.seed)?.line.loading ?? false);

  Future<bool> resyncManifest(Circle c) async => (await _do((it, work) => it.circleAgain(work, c.seed))).did == core.CircleDid.done;

  // Their spaces.

  int unread(Circle c) => c.channels.fold(0, (n, s) => n + Voice.instance.unreadIn(s));

  void markRead(Circle c) {
    for (final s in c.channels) {
      Voice.instance.markRead(s);
    }
  }

  core.CircleActivity _activity(Circle c) {
    final voice = Voice.instance;
    return core.circleActivity([
      for (final s in c.channels)
        (voice: s.hasVoice, mentions: voice.mentionsIn(s), live: voice.live(s), people: voice.inChannel(s).toList()),
    ]);
  }

  int mentions(Circle c) => _activity(c).mentions;
  List<String> inVoice(Circle c) => _activity(c).voices;
  List<VoiceChannel> liveSpaces(Circle c) => [for (final i in _activity(c).live) c.channels[i]];

  CircleSpace? _spaceOf(VoiceChannel space) => circleOf(space)?.space(space.seed);

  /// The space a newcomer lands in, where the circle has one.
  VoiceChannel? landingOf(Circle c) => switch (c.space(c.manifest.welcomeSpace ?? '')) {
    final space? => c.channelOf(space),
    _ => null,
  };

  /// How long a person waits between two messages there; whoever manages the spaces doesn't.
  int slowModeFor(VoiceChannel space) => allows(space, CirclePerm.spaces) ? 0 : _spaceOf(space)?.slow ?? 0;

  bool isReadOnly(VoiceChannel space) => !space.blend && (_spaceOf(space)?.readOnly ?? false);
  bool isAdminsOnly(VoiceChannel space) => !space.blend && (_spaceOf(space)?.adminsOnly ?? false);
  SpaceAgentMode agentModeOf(VoiceChannel space) => space.blend ? SpaceAgentMode.mixed : _spaceOf(space)?.agentMode ?? SpaceAgentMode.mixed;

  /// A read-only space's room on the relay, and what joins the call of one that is for admins alone.
  ReadOnlyRoom? readOnlyRoomFor(VoiceChannel space) => switch (_spaceOf(space)?.said.chat) {
    (:final room, :final join) when !space.blend => ReadOnlyRoom(room, join),
    _ => null,
  };
  Map<String, Object?>? adminsOnlyJoinFor(VoiceChannel space) => switch (_spaceOf(space)?.said.call) {
    (room: _, :final join) when space.adminsOnlyBy != null => jsonDecode(join) as Map<String, Object?>,
    _ => null,
  };

  bool webMay(Circle c, CircleSpace space) => space.webMay;

  /// The space that [seed] was, where it goes by a fresh one since it was opened to the web.
  CircleSpace? spaceNow(Circle c, String seed) {
    final s = c.space(seed), next = _reseeded[seed];
    return s == null && next != null ? spaceNow(c, next) : s;
  }

  final Map<String, String> _reseeded = {};

  AutomodRules automodOf(Circle c) => switch (_now(c).manifest.automod) {
    final rules? => _automods[rules] ??= AutomodRules.fromJson(rules),
    _ => AutomodRules.defaults,
  };
  static final _automods = Expando<AutomodRules>();

  bool? pluginOnIn(VoiceChannel space, String id) => circleOf(space)?.manifest.pluginOn(id);

  // The people in them.

  /// The ids that people had before, each with the one they have now: another map each time one more is known.
  Map<String, String> moved = {};

  /// The id that the person who once had [id] has now.
  String sameAs(String id) => moved[id] ?? id;

  Map<String, String> seenIn(Circle c) => UnmodifiableMapView(_about[c.seed]?.people ?? const {});
  String? seenNameIn(Circle c, String id) => _about[c.seed]?.people[id];

  /// Whether some of its people may be missing, for what is said in its spaces is still coming.
  bool gatheringPeople(Circle c) {
    if (_about[c.seed]?.gathered ?? false) return false;
    final voice = Voice.instance;
    return c.channels.any((ch) => voice.heldHangout(ch)?.receivingHistory ?? voice.loadingHistory(ch));
  }

  bool loadingPeople(Circle c) => loadingSpaces(c) || gatheringPeople(c);

  /// People who were heard of in a circle's spaces: they are shown at once, and the core remembers them.
  void noteSeen(Circle c, Map<String, String> people) {
    final about = _about[c.seed] ??= _About(), all = !loadingPeople(c);
    final news = [
      for (final MapEntry(key: id, value: said) in people.entries)
        if (bareName(said) case final name when id.isNotEmpty && (name.isEmpty ? !about.people.containsKey(id) : name != about.people[id])) (id: id, name: name),
    ];
    if (news.isEmpty && (about.gathered || !all)) return;
    about.gathered |= all;
    for (final (:id, :name) in news) {
      about.people[id] = name;
    }
    _ask((it) => it.circlePeople(seed: c.seed, people: news, all: all));
  }

  void forgetSeen(Circle c, Iterable<String> ids) {
    final people = _about[c.seed]?.people;
    final gone = [for (final id in ids) if (people?.containsKey(id) ?? false) id];
    if (gone.isNotEmpty) _ask((it) => it.circleForgetPeople(c.seed, gone));
  }

  /// Those in its room now, but this device; and how many there are with it.
  Set<String> presentIn(Circle c) => bySeed(c.seed)?.line.open ?? false ? {...?_about[c.seed]?.here} : const {};
  int onlineIn(Circle c) => bySeed(c.seed)?.line.open ?? false ? (_about[c.seed]?.here.length ?? 0) + 1 : 0;

  /// Whether someone was put out of a circle, for good or until they come in again.
  bool isOut(Circle c, String id) {
    final out = _now(c).line.out;
    return out.contains(id) || out.contains(sameAs(id));
  }

  /// Whether they were put out for good of the circle that a space is in.
  bool putOutOf(VoiceChannel space, String id) => circleOf(space)?.manifest.removed.contains(id) ?? false;

  /// What happened in it, and who came since this device did.
  List<CircleSystemNote> systemNotesIn(Circle c) => _about[c.seed]?.notes ?? const [];
  List<CircleSystemNote> greetingsIn(Circle c) {
    final since = bySeed(c.seed)?.line.since ?? 0;
    return [for (final n in systemNotesIn(c)) if (n.kind == SystemNoteKind.joined && n.at > since) n];
  }

  /// How long someone counts as new.
  static const joinNews = Duration(days: 3);

  Stream<CircleJoin> get joined => _joined.stream;
  final _joined = StreamController<CircleJoin>.broadcast();

  // What the person may do.

  bool canEdit(Circle c) => c.manifest.canSign(signer?.id ?? '');

  Set<CirclePerm> myPerms(Circle c) => _now(c).manifest.permsOf(signer?.id ?? '');
  bool can(Circle c, CirclePerm p) => myPerms(c).contains(p);

  bool allows(VoiceChannel space, CirclePerm p) {
    final c = circleOf(space), id = signer?.id;
    return c == null || id == null || c.manifest.permsIn(id, space.seed).contains(p);
  }

  bool mayManageRole(Circle c, String role) => _now(c).manifest.mayManageRole(signer?.id ?? '', role);

  /// Whether the automod leaves this person's words alone: the owner's, and those of whoever may change the circle.
  bool moderates(Circle c) {
    final id = signer?.id ?? '', list = _now(c).manifest;
    return id.isNotEmpty && (id == list.ownerId || list.permsOf(id).contains(CirclePerm.circle));
  }

  bool canSetAgentMode(Circle c, String seed, SpaceAgentMode mode) {
    final current = _now(c), space = current.space(seed);
    if (space == null) return false;
    return core.circleAgentChoice(
      kind: _kindOf(space.kind), blend: space.isBlend, may: can(current, CirclePerm.spaces),
      writers: core.SpaceWriters.values[mode.index], system: current.manifest.systemSpace == seed, sms: smsTexterOf(space) != null,
    );
  }

  /// Whether what [id] said in a space is to be shown: they may write there, and an agent that writes for someone may too.
  bool mayPostIn(
    VoiceChannel space,
    String id, {
    AgentAttribution? agent,
    int? messageAt,
    String? chatRoom,
    String? messageId,
    bool isHistory = false,
    bool isCircleAssistant = false,
  }) {
    final c = circleOf(space), s = c?.space(space.seed);
    if (c == null || s == null || space.blend) return true;
    return core.circlePost(
      record: c.manifest.said, circle: c.seed, space: space.seed, id: id, same: sameAs(id), assistant: isCircleAssistant,
      proof: agent == null ? null : jsonEncode(agent.toJson()), principal: agent == null ? '' : sameAs(agent.principalId),
      out: agent != null && (isOut(c, id) || isOut(c, agent.principalId)),
      revoked: agent != null && AgentsManager.instance.isRevoked(id, principalId: agent.principalId, at: isHistory ? messageAt : null),
      history: isHistory, at: messageAt, room: chatRoom ?? space.chatRoom, message: messageId, now: DateTime.now().millisecondsSinceEpoch,
    );
  }

  // Circles that cost something.

  core.PassGate _gate(CircleManifest m, String id, {VoiceChannel? channel, bool balances = false}) {
    final ids = {id, sameAs(id)}.toList();
    final pay = m.pay, space = channel == null ? null : _spaceOf(channel);
    return core.passGate(
      record: m.said,
      ids: ids,
      until: [
        if (balances && pay != null && pay.sellsAccess)
          for (final it in ids) paid.until(pay, it),
      ],
      now: paid.now,
      space: space != null,
      blend: channel?.blend ?? false,
      readOnly: space?.readOnly ?? false,
    );
  }

  bool paidExempt(CircleManifest m, String id) => _gate(m, id).exempt;
  bool paidMay(CircleManifest m, String id) => _gate(m, id, balances: true).reads;
  CirclePay? billsIn(VoiceChannel space, String id) {
    final m = circleOf(space)?.manifest;
    return m != null && _gate(m, id, channel: space).bills ? m.pay : null;
  }

  void wirePaidPosts(HangoutRoom room) {
    String post(String id) => core.passPostId(room.channel.chatRoom, id);
    room.stamp = (id) => billsIn(room.channel, room.me) == null ? const {} : paid.stamp(circleOf(room.channel)!.seed, post(id));
    room.pays = (m) async => billsIn(room.channel, m.from) == null || await paid.pays(circleOf(room.channel)!.seed, m.from, post(m.id), m.paid);
  }

  Future<bool> setPay(Circle c, CirclePay? pay) => _change((it, work) => it.circlePay(work: work, seed: c.seed, terms: pay?.text));
  Future<bool> setComped(Circle c, String id, {bool off = false}) => _change((it, work) => it.circleComped(work: work, seed: c.seed, id: id, on: !off));

  // What the person does with a circle. Each says whether it is so now.

  Future<Circle?> make({required String name, String? hue, String icon = 'users', String? picture, List<CircleSpace>? spaces, Map<String, Object?> extra = const {}}) async {
    if (signer == null) return null;
    Analytics.instance.capture(UsageEvent.circleCreated, {'spaces': spaces?.length ?? 0});
    final made = await _do(
      (it, work) => it.circleMake(work, (name: name, hue: hue, icon: icon, picture: picture, spaces: spaces == null ? null : [for (final s in spaces) _newSpace(s)], rest: jsonEncode(extra))),
    );
    return bySeed(made.said);
  }

  static core.SpaceKind _kindOf(SpaceKind kind) => core.SpaceKind.values.byName(kind.name);
  static core.NewCircleSpace _newSpace(CircleSpace s) => (seed: s.seed, name: s.name, kind: _kindOf(s.kind), grouping: s.section, rest: jsonEncode(s.extra));

  Future<bool> edit(Circle c, {String? name, String? hue, String? icon, String? picture, Map<String, Object?>? pictureFile, bool clearPicture = false, String? banner, Map<String, Object?>? bannerFile, bool clearBanner = false}) {
    core.CirclePicture? look(String? small, Map<String, Object?>? file, bool clear) =>
        clear ? (small: null, file: null) : (small == null ? null : (small: small, file: file == null ? null : jsonEncode(file)));
    final next = (name: name, hue: hue, icon: icon, picture: look(picture, pictureFile, clearPicture), banner: look(banner, bannerFile, clearBanner));
    return _change((it, work) => it.circleLook(work: work, seed: c.seed, look: next));
  }

  InviteWords? _words;

  /// Has the circle found by [word], or by none. Throws what is to be told where it can't be.
  Future<void> setInviteWord(Circle c, String? word, {InviteWords? words}) async {
    _words = words ?? _words;
    final done = await _do((it, work) => it.circleWord(work: work, seed: c.seed, word: word, relay: LinkRelay.here?.call()));
    if (done.did != core.CircleDid.refused) return;
    if (done.said.isNotEmpty) throw InviteRelayError(done.said);
    throw StateError(can(c, CirclePerm.circle) ? 'The circle couldn\'t be changed.' : 'Your role in ${c.name} can\'t change it.');
  }

  /// Asks the relay to go on holding the words of the person's circles.
  Future<void> renewInviteWords({InviteWords? words}) {
    _words = words ?? _words;
    return _core.circleWordsAgain(LinkRelay.here?.call());
  }

  /// The circle's link that [word] stands for, or null where no circle has it. An [InviteRelayError] says why the relay
  /// couldn't be asked.
  Future<String?> linkOfWord(String word, {InviteWords? words}) async {
    _words = words ?? _words;
    final found = await _do((it, work) => it.circleWordFind(work, word));
    if (found.did == core.CircleDid.refused) throw InviteRelayError(found.said);
    return found.said.isEmpty ? null : found.said;
  }

  Future<bool> setAutomod(Circle c, AutomodRules rules) => _change((it, work) => it.circleAutomod(work: work, seed: c.seed, rules: jsonEncode(rules.toJson())));
  Future<bool> setWelcome(Circle c, {required String text, required String? space}) =>
      _change((it, work) => it.circleWelcome(work: work, seed: c.seed, text: text, space: space));
  Future<bool> setGreetSpace(Circle c, String? space) => _change((it, work) => it.circleGreetSpace(work: work, seed: c.seed, space: space));
  Future<bool> setSystemSpace(Circle c, String? space) => _change((it, work) => it.circleSystemSpace(work: work, seed: c.seed, space: space));
  Future<bool> setPlugin(Circle c, String id, {required bool on, Map<String, Object?> choices = const {}}) =>
      _change((it, work) => it.circlePlugin(work: work, seed: c.seed, id: id, on: on, choices: jsonEncode(choices)));

  // Its spaces.

  Future<CircleSpace?> addSpace(Circle c, String name, {SpaceKind kind = SpaceKind.voice, String? section, Map<String, Object?> extra = const {}}) async {
    final (:did, :said) = await _do(
      (it, work) => it.circleAddSpace(work: work, seed: c.seed, space: (seed: null, name: name, kind: _kindOf(kind), grouping: section, rest: jsonEncode(extra))),
    );
    if (did == core.CircleDid.refused) return null;
    Analytics.instance.capture(UsageEvent.spaceCreated, {'kind': kind.name});
    return bySeed(c.seed)?.space(said);
  }

  Future<bool> updateSpace(Circle c, String space, {String? name, SpaceKind? kind, String? section, bool clearSection = false}) => _change(
    (it, work) => it.circleEditSpace(work: work, seed: c.seed, space: space, name: name, kind: kind == null ? null : _kindOf(kind), grouping: clearSection ? '' : section),
  );
  Future<bool> setSlowMode(Circle c, String space, int seconds) => _change((it, work) => it.circleSlowMode(work: work, seed: c.seed, space: space, seconds: seconds));
  Future<bool> setReadOnly(Circle c, String space, bool on) => _change((it, work) => it.circleReadOnly(work: work, seed: c.seed, space: space, on: on));
  Future<bool> setAdminsOnly(Circle c, String space, bool on) => _change((it, work) => it.circleAdminsOnly(work: work, seed: c.seed, space: space, on: on));

  Future<bool> setAgentMode(Circle c, String space, SpaceAgentMode mode) async =>
      canSetAgentMode(c, space, mode) && await _change((it, work) => it.circleWriters(work: work, seed: c.seed, space: space, who: core.SpaceWriters.values[mode.index]));

  Future<bool> setWeb(Circle c, String space, bool on) async {
    final (:did, :said) = await _do((it, work) => it.circleWeb(work: work, seed: c.seed, space: space, on: on));
    if (said.isNotEmpty && said != space) _reseeded[space] = said;
    return did != core.CircleDid.refused;
  }

  Future<bool> removeSpace(Circle c, String space) => _change((it, work) => it.circleRemoveSpace(work: work, seed: c.seed, space: space));
  Future<bool> moveSpace(Circle c, String space, int to) => _change((it, work) => it.circleMoveSpace(work: work, seed: c.seed, space: space, to: to));
  Future<bool> placeSpace(Circle c, String space, String? grouping, {String? before}) =>
      _change((it, work) => it.circlePlaceSpace(work: work, seed: c.seed, space: space, grouping: grouping, before: before));

  Future<bool> addGrouping(Circle c, String name) => _change((it, work) => it.circleAddGrouping(work: work, seed: c.seed, name: name));
  Future<bool> renameGrouping(Circle c, String from, String to) => _change((it, work) => it.circleRenameGrouping(work: work, seed: c.seed, from: from, to: to));
  Future<bool> removeGrouping(Circle c, String name) => _change((it, work) => it.circleRemoveGrouping(work: work, seed: c.seed, name: name));
  Future<bool> moveGrouping(Circle c, String name, int to) => _change((it, work) => it.circleMoveGrouping(work: work, seed: c.seed, name: name, to: to));

  // Its roles and its people.

  Future<bool> saveRole(Circle c, CircleRole role) =>
      _change((it, work) => it.circleSaveRole(work: work, seed: c.seed, role: (id: role.id, name: role.name, hue: role.hue, rights: CirclePerm.bitsOf(role.perms))));
  Future<bool> deleteRole(Circle c, String role) => _change((it, work) => it.circleDeleteRole(work: work, seed: c.seed, role: role));
  Future<bool> moveRole(Circle c, String role, int to) => _change((it, work) => it.circleMoveRole(work: work, seed: c.seed, role: role, to: to));
  Future<bool> setRolesOf(Circle c, String id, List<String> roles) => _change((it, work) => it.circleRolesOf(work: work, seed: c.seed, id: id, roles: roles));
  Future<bool> setEveryone(Circle c, Set<CirclePerm> perms) => _change((it, work) => it.circleEveryone(work: work, seed: c.seed, rights: CirclePerm.bitsOf(perms)));

  Future<bool> setOverride(Circle c, String space, String role, CirclePerm perm, PermOverride state) => _change(
    (it, work) => it.circleExcept(
      work: work,
      seed: c.seed,
      space: space,
      role: role,
      right: core.CircleRight.values[perm.index],
      state: state == PermOverride.inherit ? null : state == PermOverride.allow,
    ),
  );
  Future<bool> clearOverrides(Circle c, String space, String role) => _change((it, work) => it.circleClearExceptions(work: work, seed: c.seed, space: space, role: role));

  Future<bool> grantAdmin(Circle c, String id, {bool on = true}) => _change((it, work) => it.circleAdmin(work: work, seed: c.seed, id: id, on: on));

  Future<bool> _member(Circle c, String id, core.MemberStep step) => _change((it, work) => it.circleMember(work: work, seed: c.seed, id: id, step: step));
  Future<bool> kickMember(Circle c, String id) => _member(c, id, core.MemberStep.kick);
  Future<bool> removeMember(Circle c, String id, {bool back = false}) => _member(c, id, back ? core.MemberStep.letBack : core.MemberStep.ban);

  /// Admins who go on under another key: the owner says whether they are admins again.
  List<CircleAdminAsk> adminAsks = const [];
  List<CircleAdminAsk> adminAsksIn(Circle c) => [for (final a in adminAsks) if (a.seed == c.seed) a];

  Future<bool> giveAdminRole(CircleAdminAsk a) => _adminAgain(a, true);
  Future<void> dismissAdminAsk(CircleAdminAsk a) => _adminAgain(a, false);
  Future<bool> _adminAgain(CircleAdminAsk a, bool yes) => _change((it, work) => it.circleAdminAgain(work: work, seed: a.seed, old: a.old, now: a.now, yes: yes));

  // Coming into one, and leaving it.

  /// Those that wait; the newest that nobody has seen yet; and the one to a circle.
  List<CircleInvite> invites = const [];
  CircleInvite? get invite => invites.where((i) => i.fresh && !i.later).firstOrNull;
  CircleInvite? inviteFor(String seed) => invites.where((i) => i.seed == seed).firstOrNull;

  /// The link to a circle in [text].
  static String? linkIn(String? text) => text == null ? null : core.circleLinkIn(text);

  Future<Circle?> joinLink(String link) async {
    final seed = await _core.circleJoin(link);
    if (seed == null) return null;
    Analytics.instance.capture(UsageEvent.circleJoined, {'via': 'link'});
    return bySeed(seed);
  }

  /// The circle of a link where the person is in it, or the invite that it is to them now. [from]: who sent it.
  Future<({Circle? held, CircleInvite? invite})?> offerLink(String link, {String from = ''}) async {
    final seed = await _core.circleOffer(link, from);
    if (seed == null) return null;
    final held = bySeed(seed);
    return (held: held, invite: held == null ? inviteFor(seed) : null);
  }

  Future<bool> _answer(String? seed, core.InviteAnswer answer) async {
    final to = seed ?? invite?.seed;
    return to != null && await _core.circleAnswer(to, answer);
  }

  Future<Circle?> acceptInvite([String? seed]) async {
    final to = seed ?? invite?.seed;
    if (!await _answer(to, core.InviteAnswer.accept)) return null;
    Analytics.instance.capture(UsageEvent.circleJoined, {'via': 'invite'});
    return bySeed(to!);
  }

  Future<void> laterInvite([String? seed]) => _answer(seed, core.InviteAnswer.later);
  Future<void> dismissInvite([String? seed]) => _answer(seed, core.InviteAnswer.dismiss);
  Future<void> seenInvite(String seed) async {
    if (inviteFor(seed)?.fresh ?? false) await _answer(seed, core.InviteAnswer.seen);
  }

  Future<bool> picture(Circle c, {required bool banner, required String small, String? lighter, Map<String, Object?>? file}) =>
      _change((it, work) => it.circlePicture(work: work, seed: c.seed, banner: banner, small: small, lighter: lighter, file: file == null ? null : jsonEncode(file)));

  Future<bool> delete(Circle c) => _change((it, work) => it.circleDelete(work: work, seed: c.seed, record: c.manifest.said));

  Future<void> leave(Circle c) async {
    Analytics.instance.capture(UsageEvent.circleLeft);
    await _core.circleLeave(c.seed);
  }

  /// The circle the person was just put out of, by its name.
  final ValueNotifier<String?> removedFrom = ValueNotifier(null);

  /// Sends friends an invite each: those it did not reach.
  Future<List<Buddy>> share(Circle c, List<Buddy> friends) async {
    final me = Me.instance, invite = await _core.circleInvite(c.seed, me.shownName.isEmpty ? 'Someone' : me.shownName);
    if (invite == null) return friends;
    final missed = <Buddy>[];
    for (final f in friends) {
      final peer = Net.instance.byId(f.id);
      try {
        if (peer == null || !(await Net.instance.send(peer, Envelope(kind: 'voice', body: jsonDecode(invite) as Map<String, Object?>))).sent) missed.add(f);
      } catch (_) {
        missed.add(f);
      }
    }
    return missed;
  }

  // The account's other devices.

  /// How many of these, as the account has them, are new here.
  Future<int> fromAccount(List<Object?> circles) => _core.circlesShared(jsonEncode(circles));

  Future<Map<String, Object?>> forDesk() async => jsonDecode(await _core.circlesForPair()) as Map<String, Object?>;
  Future<Object?> answerDesk(Map<String, Object?> what) async => jsonDecode(await _core.circlesPairSays(jsonEncode(what)));
  Future<void> fromPhone(Map<String, dynamic> got) => _core.circlesPairHas(jsonEncode(got));

  // Accounts that go on under another key.

  /// The account that this one goes on from, while it signs that it does.
  NetSigner? _old;
  NetSigner? _signerOf(String id) => [signer, _old].nonNulls.where((it) => it.id == id).firstOrNull;

  Future<Set<String>> _goOn(NetSigner old, String? statement, Set<String> done) async {
    _old = old;
    final gone = await _do((it, work) => it.circlesGoOn(work: work, old: old.publicKey, statement: statement, done: [...done]));
    if (identical(_old, old)) _old = null;
    return {for (final seed in gone.said.split(' ')) if (seed.isNotEmpty) seed};
  }

  /// Has each circle know that [old] is this account now. Whether every one does.
  Future<bool> carryOver(NetSigner old) async => (await _goOn(old, null, const {})).length >= all.length;

  /// Tells each circle but those in [done] that the account started over, and adds where it was told.
  Future<({int told, int of})> sayMoved(NetSigner old, MoveStatement mv, Set<String> done) async {
    final circles = [for (final c in all) c.seed];
    if (signer?.id != mv.n) return (told: 0, of: circles.length);
    done.addAll(await _goOn(old, jsonEncode(mv.toJson()), done));
    return (told: circles.where(done.contains).length, of: circles.length);
  }

  /// The keys of all who say they are its owner, where more than one does; and the person's word for one of them.
  List<String> ownerClaims(String seed) => bySeed(seed)?.line.claims ?? const [];
  Future<bool> chooseOwner(String seed, String key) => _core.circleChooseOwner(seed, key);

  /// As before anything was in them.
  @visibleForTesting
  Future<void> clear() async {
    _leaveSeat();
    _rooms
      ..route = null
      .._open.clear();
    for (final work in _doing.keys.toList()) {
      _done(work, core.CircleDid.refused, '');
    }
    _kept.clear();
    _cleared = true;
    _keysText = '';
    _all = [];
    _given = _starting = false;
    _keeps = true;
    _about.clear();
    moved = {};
    _gone = {};
    left = {};
    invites = const [];
    adminAsks = const [];
    _reseeded.clear();
    _words = null;
    _old = null;
    blends._clear();
    relays._shown();
    Voice.instance.setCircled(const []);
    notifyListeners();
  }
}
