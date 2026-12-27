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
import 'package:uplink_crypto/crypto.dart';
import '../voice/voice.dart';
import 'circle.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// At most this many circles share one blend, the host among them.
const blendCirclesMax = 8;

/// The id a guest circle has in its blend: a few bytes of the hash of the secret the host made for it.
String blendIdOf(String secret) => core.blendIdentity(secret);

/// The place of the host circle in a blend's tags and moderators.
const blendHostId = 'h';

/// How long an invite nobody took up stays good: after it, the
/// host takes it back and makes a new key, since whoever holds the invite could read the blend with it.
const blendInviteLasts = Duration(days: 7);

bool _isHex(Object? s, int length) => s is String && s.length == length && RegExp(r'^[0-9a-f]+$').hasMatch(s);

List<String> _ids(Object? j) => [for (final x in (j is List ? j : const [])) if (x is String && x.length <= 64) x];

/// A guest circle in the host's record of a blend ([BlendHost]): the secret made for it when it was invited, and what it
/// has said of itself since accepting (its name, colour, owner's key and who moderates it). [joined] is 0 until then.
@immutable
class BlendCircle {
  const BlendCircle({required this.secret, this.name = '', this.hue = 'indigo', this.owner = '', this.joined = 0, this.mods = const [], this.made = 0, this.to = ''});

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
  bool get pending => joined == 0;

  /// Whether nobody took the invite up in [blendInviteLasts], at [now] (ms).
  bool lapsed(int now) => core.blendInviteAge(made: made, joined: joined, now: now).lapsed;

  /// The days left before it lapses, at [now], to the nearest: 7 as it is made, 0 on its last half day.
  int daysLeft(int now) => core.blendInviteAge(made: made, joined: joined, now: now).left;

  Map<String, Object> toJson() =>
      {'x': secret, if (name.isNotEmpty) 'n': name, 'h': hue, if (owner.isNotEmpty) 'o': owner, if (joined > 0) 'j': joined, if (mods.isNotEmpty) 'm': mods, if (made > 0) 't': made, if (to.isNotEmpty) 'to': to};

  static BlendCircle? fromJson(Object? j) {
    if (j is! Map || !_isHex(j['x'], 64)) return null;
    final name = j['n'] is String ? (j['n'] as String).trim() : '';
    return BlendCircle(
      secret: j['x'] as String,
      name: name.length > 100 ? name.substring(0, 100) : name,
      hue: j['h'] is String && circleHues.contains(j['h']) ? j['h'] as String : 'indigo',
      owner: j['o'] is String && RegExp(r'^0[23][0-9a-f]{64}$').hasMatch(j['o'] as String) ? j['o'] as String : '',
      joined: j['j'] is int ? j['j'] as int : 0,
      mods: _ids(j['m']).take(40).toList(),
      made: j['t'] is int ? j['t'] as int : 0,
      to: j['to'] is String ? ((j['to'] as String).trim().length > 60 ? (j['to'] as String).trim().substring(0, 60) : (j['to'] as String).trim()) : '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BlendCircle && other.secret == secret && other.name == name && other.hue == hue && other.owner == owner && other.joined == joined && listEquals(other.mods, mods) && other.made == made && other.to == to;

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

  /// Those that have accepted.
  List<BlendCircle> get joined => [for (final c in circles) if (!c.pending) c];

  /// The invites nobody has taken up yet.
  List<BlendCircle> get waiting => [for (final c in circles) if (c.pending) c];

  /// How many more circles may be invited.
  int get room => (blendCirclesMax - 1 - circles.length).clamp(0, blendCirclesMax);

  /// Whether another circle may be invited: every invite, taken up or not, counts, with the host.
  bool get roomForMore => circles.length + 1 < blendCirclesMax;

  BlendCircle? byId(String id) => circles.where((c) => c.id == id).firstOrNull;

  Map<String, Object> toJson() => {'e': epoch, 'k': key, 'c': [for (final c in circles) c.toJson()]};

  static BlendHost? fromJson(Object? j) {
    if (j is! Map || j['e'] is! int || (j['e'] as int) < 1 || !_isHex(j['k'], 64)) return null;
    final seen = <String>{};
    BlendCircle? first(Object? row) {
      final c = BlendCircle.fromJson(row);
      return c != null && seen.add(c.secret) ? c : null;
    }
    return BlendHost(
      epoch: j['e'] as int,
      key: j['k'] as String,
      circles: [for (final c in (j['c'] is List ? j['c'] as List : const []).take(blendCirclesMax - 1)) ?first(c)],
    );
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

  Map<String, Object> toJson() => {'x': secret, 'ho': hostOwner, 'hn': hostName, 'hh': hostHue};

  static BlendGuest? fromJson(Object? j) {
    if (j is! Map || !_isHex(j['x'], 64) || j['ho'] is! String || !RegExp(r'^0[23][0-9a-f]{64}$').hasMatch(j['ho'] as String)) return null;
    final name = j['hn'] is String && (j['hn'] as String).trim().isNotEmpty ? (j['hn'] as String).trim() : 'Circle';
    return BlendGuest(
      secret: j['x'] as String,
      hostOwner: j['ho'] as String,
      hostName: name.length > 100 ? name.substring(0, 100) : name,
      hostHue: j['hh'] is String && circleHues.contains(j['hh']) ? j['hh'] as String : 'indigo',
    );
  }

  @override
  bool operator ==(Object other) => other is BlendGuest && other.secret == secret && other.hostOwner == hostOwner && other.hostName == hostName && other.hostHue == hostHue;

  @override
  int get hashCode => Object.hash(secret, hostOwner, hostName, hostHue);
}

/// A space's part in a blend, as its circle's manifest says.
extension SpaceBlend on CircleSpace {
  /// The host's record, where this circle hosts the blend.
  BlendHost? get blendHost => BlendHost.fromJson(extra['bl']);

  /// The guest's record, where this circle is a guest in it.
  BlendGuest? get blendGuest => blendHost == null ? BlendGuest.fromJson(extra['bg']) : null;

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
  const BlendInvite({required this.seed, required this.secret, required this.hostOwner, required this.hostName, required this.hostHue, required this.name, required this.kind, this.made = 0});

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

  String get link => core.blendLinkMake((
    seed: seed, secret: secret, owner: hostOwner, hostName: hostName, hostHue: hostHue,
    name: name, kind: core.SpaceKind.values.byName(kind.name), made: made,
  ), LinkRelay.here?.call());

  /// What goes with the link by a text or the share sheet.
  String get words => '$hostName invites your circle into $name, a blend on Uplink: $link';

  static bool isIn(String? text) => text != null && parse(text) != null;
  static String? linkIn(String? text) => text == null ? null : core.blendLinkIn(text);

  static BlendInvite? parse(String text) {
    final it = core.blendLinkRead(text);
    if (it == null) return null;
    return BlendInvite(
      seed: it.seed, secret: it.secret, hostOwner: it.owner, hostName: it.hostName, hostHue: it.hostHue,
      name: it.name, kind: SpaceKind.values.byName(it.kind.name), made: it.made,
    );
  }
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

  BlendOffer copyWith({bool? later, bool? fresh}) => BlendOffer(link: link, invite: invite, from: from, at: at, later: later ?? this.later, fresh: fresh ?? this.fresh);

  Map<String, Object?> toJson() => {'l': link, 'f': from, 'at': at.millisecondsSinceEpoch, if (later) 'lt': 1};

  static BlendOffer? fromJson(Object? j) {
    if (j is! Map || j['l'] is! String) return null;
    final inv = BlendInvite.parse(j['l'] as String);
    if (inv == null) return null;
    return BlendOffer(link: j['l'] as String, invite: inv, from: j['f'] is String ? j['f'] as String : '', at: DateTime.fromMillisecondsSinceEpoch(j['at'] is int ? j['at'] as int : 0), later: j['lt'] == 1);
  }
}

/// The circle someone speaks from in a blend: its place ([blendHostId] or a guest's id), and its name and colour as
/// they said. On a message (`cb`) and in a greeting.
@immutable
class BlendTag {
  const BlendTag({required this.id, required this.name, this.hue = 'indigo'});
  final String id;
  final String name;
  final String hue;

  Map<String, Object> toJson() => {'i': id, 'n': name, 'h': hue};

  static BlendTag? fromJson(Object? j) {
    if (j is! Map || j['i'] is! String || (j['i'] as String).length > 16 || j['n'] is! String) return null;
    final name = (j['n'] as String).trim();
    if (name.isEmpty) return null;
    return BlendTag(id: j['i'] as String, name: name.length > 40 ? name.substring(0, 40) : name, hue: j['h'] is String && circleHues.contains(j['h']) ? j['h'] as String : 'indigo');
  }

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

  Map<String, Object> toJson() => {'i': id, 'n': name, 'h': hue, if (mods.isNotEmpty) 'm': mods, if (joined > 0) 'j': joined};

  static BlendMember? fromJson(Object? j) {
    final t = BlendTag.fromJson(j);
    if (t == null) return null;
    final at = (j as Map)['j'];
    return BlendMember(id: t.id, name: t.name, hue: t.hue, mods: _ids(j['m']).take(40).toList(), joined: at is int && at > 0 ? at : 0);
  }
}

/// The blend's list, said in its room by a host admin's device: the circles in it (the host first), who moderates each,
/// the key's number, and the key sealed for each circle under its secret. Signed by the host's owner, or an admin with
/// the owner's grant (`g`), so a guest's device believes it on the host owner's key alone.
@immutable
class BlendRoster {
  const BlendRoster({required this.seed, required this.epoch, required this.at, required this.members, required this.boxes, required this.raw, this.by, this.byKey, this.grant, this.sig, this.version = 0});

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

  BlendMember? member(String id) => members.where((m) => m.id == id).firstOrNull;
  BlendMember get host => members.first;

  Map<String, Object?> toJson() => {'b': raw, 'by': by, 'k': byKey, 'g': ?grant, 's': sig};

  static BlendRoster? fromJson(Object? j) {
    if (j is! Map || j['b'] is! String || (j['b'] as String).length > 30000) return null;
    for (final f in ['by', 'k', 'g', 's']) {
      if (j[f] != null && j[f] is! String) return null;
    }
    final Object? b;
    try {
      b = jsonDecode(j['b'] as String);
    } catch (_) {
      return null;
    }
    if (b is! Map || !_isHex(b['s'], 64) || b['e'] is! int || (b['e'] as int) < 1 || b['at'] is! int || b['c'] is! List) return null;
    final members = [for (final m in (b['c'] as List).take(blendCirclesMax)) ?BlendMember.fromJson(m)];
    if (members.isEmpty || members.first.id != blendHostId) return null;
    final x = b['x'] is Map ? b['x'] as Map : const {};
    return BlendRoster(
      seed: b['s'] as String,
      epoch: b['e'] as int,
      at: b['at'] as int,
      members: members,
      boxes: {for (final e in x.entries) if (e.value is String) '${e.key}': e.value as String},
      raw: j['b'] as String,
      by: j['by'] as String?,
      byKey: j['k'] as String?,
      grant: j['g'] as String?,
      sig: j['s'] as String?,
      version: b['v'] is int && (b['v'] as int) > 0 ? b['v'] as int : 0,
    );
  }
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

  final Map<String, Map<int, Uint8List>> _keys = {};
  final Map<String, int> _newestAt = {};

  /// How long after a new key came something under the one before is still taken: what was on its way.
  static const grace = Duration(minutes: 2);

  int Function() clock = () => DateTime.now().millisecondsSinceEpoch;

  /// Told when a key is taken that wasn't held, to keep them.
  void Function()? onChange;

  final _taken = StreamController<String>.broadcast();

  /// The seed of each blend a key came for.
  Stream<String> get taken => _taken.stream;

  void Function(String seed)? onSettled;

  /// The newest epoch held for [seed]; 0 for none.
  int newest(String seed) {
    final k = _keys[seed];
    if (k == null || k.isEmpty) return 0;
    return k.keys.reduce((a, b) => a > b ? a : b);
  }

  /// Whether a key is held for [seed].
  bool has(String seed) => newest(seed) > 0;

  /// The keys of this space alone, and when its newest came.
  ({List<int> epochs, List<Uint8List> keys, int newestAt}) forCall(String seed) {
    final keys = _keys[seed];
    return (epochs: [...?keys?.keys], keys: [...?keys?.values], newestAt: _newestAt[seed] ?? 0);
  }

  /// The key of [epoch] for [seed], where held.
  Uint8List? keyOf(String seed, int epoch) => _keys[seed]?[epoch];

  /// The blends whose key for an epoch was replaced by the one the host's record names ([take] with `settle`), until
  /// their chat has said again what this device said under the one it had ([settled]). Kept with the keys, so a
  /// restart before the chat opens loses nothing.
  final Set<String> _settled = {};

  /// Whether [seed]'s key was replaced since its chat last said again what this device said under the old one; asking
  /// clears it (HangoutRoom does, once in its room).
  bool settled(String seed) {
    if (!_settled.remove(seed)) return false;
    onSettled?.call(seed);
    onChange?.call();
    return true;
  }

  /// Told of each blend whose key was replaced ([take] with `settle`).
  final _replaced = StreamController<String>.broadcast();
  Stream<String> get replaced => _replaced.stream;

  /// Takes [key] as [seed]'s for [epoch]; true where it was new. A key for an epoch already held is replaced only where
  /// [settle] says the key comes from the host's own record (its circle's manifest, or a list the host signed): two of
  /// the host's devices making a new key at once each held their own under the same epoch, the circle's record kept one
  /// of them, and the other device sealed under the one it had for good, heard by nobody.
  bool take(String seed, int epoch, List<int> key, {bool settle = false}) {
    if (epoch < 1 || key.length != 32) return false;
    final held = _keys.putIfAbsent(seed, () => {});
    final had = held[epoch];
    if (had != null) {
      if (!settle || _same(had, key)) return false;
      held[epoch] = Uint8List.fromList(key);
      _settled.add(seed);
      onChange?.call();
      _replaced.add(seed);
      _taken.add(seed);
      return true;
    }
    final wasNewest = newest(seed);
    held[epoch] = Uint8List.fromList(key);
    // Older ones beyond a few are let go: what was said under them was said again under the newest.
    while (held.length > 6) {
      held.remove(held.keys.reduce((a, b) => a < b ? a : b));
    }
    if (epoch > wasNewest) _newestAt[seed] = clock();
    onChange?.call();
    _taken.add(seed);
    return true;
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var d = 0;
    for (var i = 0; i < a.length; i++) {
      d |= a[i] ^ b[i];
    }
    return d == 0;
  }

  /// Forgets [seed]'s keys (the space left, or no longer a blend).
  void forget(String seed) {
    final had = _keys.remove(seed) != null;
    if (_settled.remove(seed) || had) onChange?.call();
    _newestAt.remove(seed);
  }

  /// The room and player both need to see the new keys before their listeners run.
  void show(Object? data, Map<String, int> learned) {
    final latest = BlendKeys()..load(data);
    final changed = <String>{};
    final replaced = <String>{};
    for (final entry in latest._keys.entries) {
      final seed = entry.key;
      _newestAt[seed] = learned[seed] ?? 0;
      for (final e in entry.value.entries) {
        final old = _keys[seed]?[e.key];
        if (old == null || !_same(old, e.value)) {
          changed.add(seed);
          if (old != null) replaced.add(seed);
        }
      }
    }
    _keys..clear()..addAll(latest._keys);
    _newestAt.removeWhere((seed, _) => !_keys.containsKey(seed));
    _settled..clear()..addAll(latest._settled);
    replaced.forEach(_replaced.add);
    changed.forEach(_taken.add);
  }

  static const _purposes = {'space': core.CirclePurpose.space, 'files': core.CirclePurpose.files, 'web member': core.CirclePurpose.webMember, 'call': core.CirclePurpose.call};
  static Uint8List _bytes(List<int> it) => it is Uint8List ? it : Uint8List.fromList(it);

  String _of(String seed) => jsonEncode({seed: {for (final e in _keys[seed]?.entries ?? const <MapEntry<int, Uint8List>>[]) '${e.key}': NetCrypto.hex(e.value)}});

  Uint8List? seal(String seed, List<int> base, String purpose, List<int> clear) =>
      core.blendSeal(keys: _of(seed), seed: seed, base: _bytes(base), purpose: _purposes[purpose]!, clear: _bytes(clear));

  ({Uint8List? clear, bool unknown, bool stale, bool plain}) open(String seed, List<int> base, String purpose, List<int> bytes) =>
      core.blendOpen(keys: _of(seed), seed: seed, base: _bytes(base), purpose: _purposes[purpose]!, sealed: _bytes(bytes), now: clock(), newestAt: _newestAt[seed] ?? 0);

  /// Whether what is sealed under [epoch] of [seed] is too old to take: older than the newest, past the grace.
  bool stale(String seed, int epoch) {
    final n = newest(seed);
    if (epoch >= n) return false;
    return clock() - (_newestAt[seed] ?? 0) > grace.inMilliseconds;
  }

  Map<String, Object> toJson() => {
        for (final e in _keys.entries)
          if (e.value.isNotEmpty) e.key: {for (final k in e.value.entries) '${k.key}': NetCrypto.hex(k.value)},
        // Not a seed, so a build from before passes over it.
        if (_settled.isNotEmpty) 'settled': [..._settled],
      };

  /// Takes back what [toJson] wrote; what can't be read is passed over. Nothing is told.
  void load(Object? j) {
    if (j is! Map) return;
    final settled = j['settled'];
    if (settled is List) _settled.addAll(settled.whereType<String>().where((x) => _isHex(x, 64)));
    for (final e in j.entries) {
      if (e.value is! Map || !_isHex(e.key, 64)) continue;
      final held = _keys.putIfAbsent('${e.key}', () => {});
      for (final k in (e.value as Map).entries) {
        final epoch = int.tryParse('${k.key}');
        if (epoch != null && epoch > 0 && _isHex(k.value, 64)) held[epoch] = NetCrypto.unhex(k.value as String);
      }
    }
  }

  /// Everything forgotten (signing out, and tests).
  void clear() {
    _keys.clear();
    _newestAt.clear();
    _settled.clear();
  }
}
