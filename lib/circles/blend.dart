/// Blends: one space shared by several circles.
///
/// **What it is.** Any space of a circle (its *host*) can be opened to blend by whoever may manage the circle's spaces.
/// The host then invites other circles (*guests*, at most [blendCirclesMax] circles in all), each with an invite of its
/// own ([BlendInvite]: sent to a friend in the app, taken up at once by another circle of the same device, or handed
/// over as a link); an admin of the guest circle (manage spaces) takes it up, and the space is listed in the guest
/// circle too, among its own spaces, under the same seed. Everyone in any of the circles is in one chat and one call.
/// It is drawn as a blend once another circle is in it ([SpaceBlend.isBlended]).
///
/// **What each circle keeps** is in its own manifest, on the space's entry, which only its own members read:
///
/// - the host's (`bl`, [BlendHost]): the blend's key and its number (epoch), and each guest circle invited: a secret
///   of its own (32 bytes) made for it when it was invited, the name and colour it has said, who moderates it;
/// - a guest's (`bg`, [BlendGuest]): the secret the host made for it, and the host circle's owner key, name and colour.
///
/// Neither manifest is seen by the other circle: no circle's seed, list of spaces or members goes to another.
///
/// **The key.** A blend's chat and call are sealed under a key of the blend's own ([BlendKeys]), never a circle's: no
/// guest holds the host's circle key, nor the host a guest's. A host admin's device says the key in the blend's room in
/// a signed list ([BlendRoster]) where it is sealed once for each circle under that circle's secret, so a circle reads
/// only its own box. The list is signed by the host's owner or an admin the owner granted (the owner's grant goes with
/// it), so a guest believes only the host. When a guest circle leaves or is taken out, the host makes a new key (the
/// epoch goes up) and says it in boxes for the circles still in: the circle that went reads nothing said after, and
/// keeps what it saw before.
///
/// **The tag.** Each message, and each person in the call, carries the circle they came in by ([BlendTag]): its place
/// in the blend (`h` the host, or the guest's id) and its name and colour as they said. The list names the circles in
/// the blend, so a tag naming one that isn't there is drawn as its writer said it, and one that is is drawn as the list
/// names it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../invites/link_relay.dart';
import '../voice/voice.dart';
import 'circle.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// At most this many circles share one blend, the host among them.
final blendCirclesMax = core.blendLimits().circles;

/// The id a guest circle has in its blend: a few bytes of the hash of the secret the host made for it.
String blendIdOf(String secret) => core.blendIdentity(secret);

/// The place of the host circle in a blend's tags and moderators.
const blendHostId = 'h';

/// How long an invite nobody took up stays good: after it, the
/// host takes it back and makes a new key, since whoever holds the invite could read the blend with it.
final blendInviteLasts = Duration(milliseconds: core.blendLimits().invite);

Map<String, Object> _record(String text) => (jsonDecode(text) as Map).cast<String, Object>();

/// A guest circle in the host's record of a blend ([BlendHost]): the secret made for it when it was invited, and what it
/// has said of itself since accepting (its name, colour, owner's key and who moderates it). [joined] is 0 until then.
@immutable
class BlendCircle {
  const BlendCircle({
    required this.secret,
    this.name = '',
    this.hue = 'indigo',
    this.owner = '',
    this.joined = 0,
    this.mods = const [],
    this.made = 0,
    this.to = '',
  });

  final String secret;
  final String name;
  final String hue;
  final String owner;

  /// When it accepted (ms), or 0 for an invite not taken up yet.
  final int joined;

  /// Who may moderate its own people in the blend: its owner and admins, as it said.
  final List<String> mods;

  /// When the invite was made (ms).
  final int made;

  /// Who the invite went to, as the host's admin sees them: a friend's name, a circle's, or '' for a link.
  final String to;

  String get id => blendIdOf(secret);
  bool get pending => core.blendPending(joined);

  /// Whether nobody took the invite up in [blendInviteLasts], at [now] (ms).
  bool lapsed(int now) => core.blendInviteAge(made: made, joined: joined, now: now).lapsed;

  /// The days left before it lapses, at [now], to the nearest: 7 as it is made, 0 on its last half day.
  int daysLeft(int now) => core.blendInviteAge(made: made, joined: joined, now: now).left;

  core.BlendSeat get row => (secret: secret, name: name, hue: hue, owner: owner, joined: joined, mods: mods, made: made, to: to);

  BlendCircle.of(core.BlendSeat it)
    : this(secret: it.secret, name: it.name, hue: it.hue, owner: it.owner, joined: it.joined, mods: it.mods, made: it.made, to: it.to);

  Map<String, Object> toJson() => _record(core.blendSeatWrite(row));

  static BlendCircle? fromJson(Object? j) {
    final it = core.blendSeatRead(jsonEncode(j));
    return it == null ? null : BlendCircle.of(it);
  }

  @override
  bool operator ==(Object other) =>
      other is BlendCircle &&
      other.secret == secret &&
      other.name == name &&
      other.hue == hue &&
      other.owner == owner &&
      other.joined == joined &&
      listEquals(other.mods, mods) &&
      other.made == made &&
      other.to == to;

  @override
  int get hashCode => Object.hash(secret, name, hue, owner, joined, Object.hashAll(mods), made, to);
}

/// What the host circle keeps of a blend, on the space's entry in its manifest (`bl`): the key, its number, and the
/// guest circles invited ([BlendCircle]).
@immutable
class BlendHost {
  const BlendHost({required this.epoch, required this.key, this.circles = const []});

  final int epoch;

  /// 32 bytes in hex.
  final String key;
  final List<BlendCircle> circles;

  List<core.BlendSeat> get _rows => circles.map((c) => c.row).toList();
  List<BlendCircle> get joined => core.blendSeated(_rows, false).map(BlendCircle.of).toList();
  List<BlendCircle> get waiting => core.blendSeated(_rows, true).map(BlendCircle.of).toList();

  int get room => core.blendRoomLeft(circles.length);
  bool get roomForMore => core.screenBlendRoom(circles.length);

  BlendCircle? byId(String id) {
    final i = core.blendSeatAt(id, [for (final c in circles) c.secret]);
    return i == null ? null : circles[i];
  }

  Map<String, Object> toJson() => _record(core.blendHomeWrite((epoch: epoch, key: key, circles: _rows)));

  static BlendHost? fromJson(Object? j) {
    final it = core.blendHomeRead(jsonEncode(j));
    return it == null ? null : BlendHost(epoch: it.epoch, key: it.key, circles: it.circles.map(BlendCircle.of).toList());
  }

  @override
  bool operator ==(Object other) => other is BlendHost && other.epoch == epoch && other.key == key && listEquals(other.circles, circles);

  @override
  int get hashCode => Object.hash(epoch, key, Object.hashAll(circles));
}

/// What a guest circle keeps of a blend it is in, on the space's entry in its manifest (`bg`): the secret the host made
/// for it, and the host circle's owner key (whose list to believe), name and colour.
@immutable
class BlendGuest {
  const BlendGuest({required this.secret, required this.hostOwner, this.hostName = 'Circle', this.hostHue = 'indigo'});

  final String secret;
  final String hostOwner;
  final String hostName;
  final String hostHue;

  String get id => blendIdOf(secret);

  Map<String, Object> toJson() => _record(core.blendVisitorWrite((secret: secret, owner: hostOwner, name: hostName, hue: hostHue)));

  static BlendGuest? fromJson(Object? j, {Object? host}) {
    final it = core.blendVisitorRead(jsonEncode(j), jsonEncode(host));
    return it == null ? null : BlendGuest(secret: it.secret, hostOwner: it.owner, hostName: it.name, hostHue: it.hue);
  }

  @override
  bool operator ==(Object other) =>
      other is BlendGuest && other.secret == secret && other.hostOwner == hostOwner && other.hostName == hostName && other.hostHue == hostHue;

  @override
  int get hashCode => Object.hash(secret, hostOwner, hostName, hostHue);
}

/// A space's part in a blend, as its circle's manifest says.
extension SpaceBlend on CircleSpace {
  /// The host's record, where this circle hosts the blend.
  BlendHost? get blendHost => BlendHost.fromJson(extra['bl']);

  /// The guest's record, where this circle is a guest in it.
  BlendGuest? get blendGuest => BlendGuest.fromJson(extra['bg'], host: extra['bl']);

  bool get isBlend => said.blend;

  /// Whether another circle shares it yet: a guest's always, a host's once a circle has accepted. A space only opened
  /// to blend, with no other circle in it, is not drawn as one.
  bool get isBlended => said.shared;
}

/// A circle's invite into a blend, as a link another circle's admin opens (or pastes): the space's seed, the secret
/// made for that circle, the host circle's owner key, name and colour, the space's name and kind, and when it was made.
///
/// The link is `https://satellite.im/join/#b.<code>`, the code base64url of
///
///     [1: 2][32: seed][32: secret][33: the host owner's key][4: made, seconds since 1970][kind 0 hue 0 host's name 0 name]
///
/// (the words in UTF-8, a zero byte between them; the kind as its wire word, empty for a voice space). Until 0.12.63 it
/// was base64url of a JSON object (`{"s":…}`), which is still read. website/public/join/voice.js reads both, the same way.
@immutable
class BlendInvite {
  const BlendInvite({
    required this.seed,
    required this.secret,
    required this.hostOwner,
    required this.hostName,
    required this.hostHue,
    required this.name,
    required this.kind,
    this.made = 0,
  });

  final String seed;
  final String secret;
  final String hostOwner;
  final String hostName;
  final String hostHue;
  final String name;
  final SpaceKind kind;

  /// When it was made (ms since 1970, to the second); 0 where it doesn't say (one made before 0.12.64).
  final int made;

  String get id => blendIdOf(secret);

  /// Whether nobody took it up in [blendInviteLasts], at [now] (ms): the host has taken it back, or is about to.
  bool lapsed(int now) => core.blendInviteAge(made: made, joined: 0, now: now).lapsed;

  core.BlendLink get row => (
    seed: seed,
    secret: secret,
    owner: hostOwner,
    hostName: hostName,
    hostHue: hostHue,
    name: name,
    kind: core.SpaceKind.values.byName(kind.name),
    made: made,
  );

  String get link => core.blendLinkMake(row, LinkRelay.here?.call());

  /// What goes with the link by a text or the share sheet.
  String get words => '$hostName invites your circle into $name, a blend on Uplink: $link';

  static bool isIn(String? text) => text != null && parse(text) != null;
  static String? linkIn(String? text) => text == null ? null : core.blendLinkIn(text);

  static BlendInvite? parse(String text) => of(core.blendLinkRead(text));

  static BlendInvite? of(core.BlendLink? it) => it == null
      ? null
      : BlendInvite(
          seed: it.seed,
          secret: it.secret,
          hostOwner: it.owner,
          hostName: it.hostName,
          hostHue: it.hostHue,
          name: it.name,
          kind: SpaceKind.values.byName(it.kind.name),
          made: it.made,
        );
}

/// A blend's invite offered to this device and not yet answered: a friend sent it in the app (CircleBlends.sendInvite),
/// or its link was opened from outside. It waits, to be taken up by one of this device's circles or put off, until it
/// is one or the other (as a circle's invite does, CircleInvite).
@immutable
class BlendOffer {
  const BlendOffer({required this.link, required this.invite, this.from = '', required this.at, this.later = false, this.fresh = false});

  /// The invite's link, as it came (it may name the relay the blend is on).
  final String link;
  final BlendInvite invite;

  /// Who sent it, as this device knows them; empty for a link.
  final String from;
  final DateTime at;

  /// Not now was pressed: kept under Invites in the Circles tab, without the card or the banner.
  final bool later;

  /// Came since the app started, and not yet answered: the banner over everything says it. Not kept.
  final bool fresh;

  String get id => invite.id;

  BlendOffer copyWith({bool? later, bool? fresh}) =>
      BlendOffer(link: link, invite: invite, from: from, at: at, later: later ?? this.later, fresh: fresh ?? this.fresh);

  Map<String, Object?> toJson() =>
      _record(core.blendWaitingWrite((link: link, invite: invite.row, from: from, at: at.millisecondsSinceEpoch, later: later)));

  static BlendOffer? fromJson(Object? j) {
    final it = core.blendWaitingRead(jsonEncode(j));
    return it == null ? null : BlendOffer.of(it);
  }

  BlendOffer.of(core.BlendWaiting it, {bool fresh = false}) : this(
    link: it.link,
    invite: BlendInvite.of(it.invite)!,
    from: it.from,
    at: DateTime.fromMillisecondsSinceEpoch(it.at),
    later: it.later,
    fresh: fresh,
  );
}

/// The circle someone speaks from in a blend: its place ([blendHostId] or a guest's id), and its name and colour as
/// they said. On a message (`cb`) and in a greeting.
@immutable
class BlendTag {
  const BlendTag({required this.id, required this.name, this.hue = 'indigo'});
  final String id;
  final String name;
  final String hue;

  Map<String, Object> toJson() => _record(core.blendPlaceWrite((id: id, name: name, hue: hue, mods: <String>[], joined: 0)));

  static BlendTag? fromJson(Object? j) => BlendMember.fromJson(j)?.tag;

  @override
  bool operator ==(Object other) => other is BlendTag && other.id == id && other.name == name && other.hue == hue;

  @override
  int get hashCode => Object.hash(id, name, hue);
}

/// A circle in a blend's list, as the host says it: its place, name and colour, and who moderates its people.
@immutable
class BlendMember {
  const BlendMember({required this.id, required this.name, required this.hue, this.mods = const [], this.joined = 0});
  final String id;
  final String name;
  final String hue;
  final List<String> mods;

  /// When the circle came into the blend (ms), as the host noted it; 0 for the host, and where the list doesn't say (one
  /// said by a build before 0.12.64).
  final int joined;

  BlendTag get tag => BlendTag(id: id, name: name, hue: hue);

  BlendMember.of(core.BlendPlace p) : this(id: p.id, name: p.name, hue: p.hue, mods: p.mods, joined: p.joined);

  Map<String, Object> toJson() => _record(core.blendPlaceWrite((id: id, name: name, hue: hue, mods: mods, joined: joined)));

  static BlendMember? fromJson(Object? j) {
    final it = core.blendPlaceRead(jsonEncode(j));
    return it == null ? null : BlendMember.of(it);
  }
}

/// The blend's list, said in its room by a host admin's device: the circles in it (the host first), who moderates each,
/// the key's number, and the key sealed for each circle under its secret. Signed by the host's owner, or an admin with
/// the owner's grant (`g`), so a guest's device believes it on the host owner's key alone.
@immutable
class BlendRoster {
  const BlendRoster({
    required this.seed,
    required this.epoch,
    required this.at,
    required this.members,
    required this.boxes,
    required this.raw,
    this.by,
    this.byKey,
    this.grant,
    this.sig,
    this.version = 0,
  });

  final String seed;
  final int epoch;
  final int at;

  /// The version of the host circle's manifest it was made from (`v`); 0 from a build before it was said. Two devices
  /// that may sign the host (one account's two Macs, or two admins) each say the list from the manifest they hold: one
  /// that hadn't yet heard of a circle coming in said it without it, later, and the circle was noted joining and leaving
  /// over and over (GMFB-84). Ordered by this before the time, the list from the older manifest loses.
  final int version;

  /// The host first, then each guest that has accepted.
  final List<BlendMember> members;

  /// For each guest circle invited (accepted or not), by its id: the key, sealed under its secret.
  final Map<String, String> boxes;
  final String raw;
  final String? by, byKey, grant, sig;

  BlendMember? member(String id) {
    final i = core.blendRow(id, [for (final m in members) m.id]);
    return i == null ? null : members[i];
  }
  BlendMember get host => members.first;

  Map<String, Object?> toJson() => jsonDecode(core.blendRosterWrite(raw: raw, by: by, key: byKey, grant: grant, sig: sig));

  static BlendRoster? fromJson(Object? j) {
    final it = core.blendRosterRead(jsonEncode(j));
    return it == null ? null : BlendRoster.of(it);
  }

  BlendRoster.of(core.BlendListRow it) : this(
    seed: it.seed,
    epoch: it.epoch,
    at: it.at,
    members: it.members.map(BlendMember.of).toList(),
    boxes: {for (final box in it.boxes) box.id: box.sealed},
    raw: it.raw,
    by: it.by,
    byKey: it.key,
    grant: it.grant,
    sig: it.sig,
    version: it.version,
  );
}

/// The keys this device holds for each blend it is in, by the space's seed and the key's number: what a blend's chat
/// and call are sealed under (a space of no blend is sealed as before: lib/voice/hangout.dart, lib/voice/voice.dart).
///
///     [3: "GB1"][4: the epoch, big-endian][12: nonce][AES-256-GCM, 16 tag]
///
/// under a key made from the blend's key and the space's own key for the room (HKDF), apart for each purpose ('space'
/// the chat, 'call' the call) and epoch. What is sealed under an older epoch than the newest known is [stale] once a
/// moment has passed since the newest came: a circle taken out holds those keys.
class BlendKeys {
  BlendKeys();

  /// The app's own (Circles keeps them with its choices); a test may set its own.
  static BlendKeys app = BlendKeys();

  // A read-only snapshot for synchronous calls by sockets and players.
  String _text = '{}';
  Map<String, core.BlendRing> _rows = const {};

  /// How long after a new key came something under the one before is still taken: what was on its way.
  static final grace = Duration(milliseconds: core.blendLimits().grace);

  int Function() clock = () => DateTime.now().millisecondsSinceEpoch;

  /// Told when a key is taken that wasn't held, to keep them.
  void Function()? onChange;

  final _taken = StreamController<String>.broadcast();

  /// The seed of each blend a key came for.
  Stream<String> get taken => _taken.stream;

  void Function(String seed)? onSettled;

  /// The newest epoch held for [seed]; 0 for none.
  int newest(String seed) => _rows[seed]?.newest ?? 0;
  bool has(String seed) => _rows.containsKey(seed);

  ({List<int> epochs, List<Uint8List> keys, int newestAt}) forCall(String seed) {
    final row = _rows[seed];
    return (epochs: [...?row?.epochs], keys: [...?row?.keys], newestAt: row?.newestAt ?? 0);
  }

  Uint8List? keyOf(String seed, int epoch) {
    final row = _rows[seed];
    if (row == null) return null;
    final i = core.screenBlendEpoch(row.epochs, epoch);
    return i == null ? null : row.keys[i];
  }

  final _replaced = StreamController<String>.broadcast();
  Stream<String> get replaced => _replaced.stream;

  bool _edit(
    core.BlendEdit edit,
    String seed, {
    int epoch = 0,
    List<int> key = const [],
    bool settle = false,
    String? incoming,
    Map<String, int>? learned,
  }) {
    final changes = core.blendEditKeys((
      kept: _text,
      edit: edit,
      seed: seed,
      epoch: epoch,
      key: _bytes(key),
      settle: settle,
      now: clock(),
      incoming: incoming,
      learned: learned == null
          ? [for (final row in _rows.values) (seed: row.seed, at: row.newestAt)]
          : [for (final e in learned.entries) (seed: e.key, at: e.value)],
    ));
    _text = changes.text;
    _rows = {for (final row in changes.rows) row.seed: row};
    if (changes.settled) onSettled?.call(seed);
    if (changes.changed) onChange?.call();
    changes.replaced.forEach(_replaced.add);
    changes.taken.forEach(_taken.add);
    return changes.changed;
  }

  bool settled(String seed) => _edit(core.BlendEdit.settled, seed);
  bool take(String seed, int epoch, List<int> key, {bool settle = false}) => _edit(core.BlendEdit.take, seed, epoch: epoch, key: key, settle: settle);
  void forget(String seed) => _edit(core.BlendEdit.forget, seed);
  void show(Object? data, Map<String, int> learned) => showText(jsonEncode(data), learned);
  void showText(String data, Map<String, int> learned) => _edit(core.BlendEdit.show, '', incoming: data, learned: learned);

  static const _purposes = {
    'space': core.CirclePurpose.space,
    'files': core.CirclePurpose.files,
    'web member': core.CirclePurpose.webMember,
    'call': core.CirclePurpose.call,
  };
  static Uint8List _bytes(List<int> it) => it is Uint8List ? it : Uint8List.fromList(it);

  String _of(String seed) => _rows[seed]?.text ?? '{}';

  Uint8List? seal(String seed, List<int> base, String purpose, List<int> clear) =>
      core.blendSeal(keys: _of(seed), seed: seed, base: _bytes(base), purpose: _purposes[purpose]!, clear: _bytes(clear));

  ({Uint8List? clear, bool unknown, bool stale, bool plain}) open(String seed, List<int> base, String purpose, List<int> bytes) => core.blendOpen(
    keys: _of(seed),
    seed: seed,
    base: _bytes(base),
    purpose: _purposes[purpose]!,
    sealed: _bytes(bytes),
    now: clock(),
    newestAt: _rows[seed]?.newestAt ?? 0,
  );

  /// Whether what is sealed under [epoch] of [seed] is too old to take: older than the newest, past the grace.
  bool stale(String seed, int epoch) =>
      core.blendEpochStale(kept: _of(seed), seed: seed, epoch: epoch, now: clock(), newestAt: _rows[seed]?.newestAt ?? 0);

  Map<String, Object> toJson() => _record(_text);
  void load(Object? j) => _edit(core.BlendEdit.load, '', incoming: jsonEncode(j));
  void clear() {
    _rows = const {};
    _text = '{}';
  }
}
