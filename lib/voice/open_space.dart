import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import 'channels.dart';
import 'voice.dart';

/// An open space: a call you walk around in.
///
/// It is an ordinary call ([VoiceSession]) with three things on top, all held here and none of them the relay's:
/// - **Places.** Everyone stands somewhere on one floor ([OpenWorld]) and says where as they move (`os`: x, y, which way
///   they face, whether they are walking). Someone who says nothing (a build from before, a guest in a browser, the
///   Discord bridge) stands in the middle, so they are still found and heard.
/// - **Hearing.** How loud each person is played on this device goes by how far they stand from it ([OpenWorld.gain]):
///   whole when near, fading to nothing far off. It is one more gain on their sound ([PlacedMedia]), under each person's
///   own volume, so nothing about the call itself changes and nobody is cut off: walking back brings them back.
/// - **Groups.** Named circles on the floor ([SpaceGroup]: a game, a chat, a film). Whoever stands in one hears the
///   others in it whole, wherever in it they stand, and those outside it faintly; from outside, a group is a murmur. A
///   group's circle grows with how many are in it ([OpenWorld.radiusFor]). Anyone in the space may make, name, move or
///   take away a group; the newest word about each wins, and what is known of a space's groups is kept on the device and
///   said again on coming in, so they are there for whoever comes back to an empty room.
///
/// **The figure.** Today each person is drawn as their profile picture with the call's ripple round it
/// (lib/ui/spaces/open_space_view.dart). What is said about a place already carries which way they face and whether they are
/// walking, and the view draws people through one builder ([OpenFigure] is what it is handed), so a character in the
/// picture's place is a new builder and, for its cosmetics, one more field (`f`) beside these: nothing here changes.
class OpenWorld {
  OpenWorld._();

  /// The floor, in its own units (a face is about 56 across).
  static const double width = 2400, height = 1600;

  /// Where someone stands who has said nothing of their place.
  static const Offset2 middle = Offset2(width / 2, height / 2);

  /// Heard whole within [near] of this device; not at all beyond [far].
  static const double near = 170, far = 760;

  /// How much of someone's sound gets through a group's edge (one of the two in a group the other is not in).
  static const double throughEdge = 0.3;

  /// A group's circle with nobody in it, and how much it grows for each person in it (by the square root, as the floor
  /// each takes), up to [radiusMost].
  static const double radiusEmpty = 130, radiusEach = 38, radiusMost = 420;

  /// How fast someone walks, in units a second.
  static const double speed = 300;

  /// The most groups one space holds, and the longest name one has.
  static const int mostGroups = 24, longestName = 32;

  /// A group's radius with [people] in it.
  static double radiusFor(int people) => core.floorRadius(people);

  /// How much of someone's sound is played, 0 to 1, [distance] away: whole in one's own group ([together]) wherever in
  /// it they stand; otherwise whole when near and falling away smoothly to nothing, and fainter still through a group's
  /// edge ([edge]).
  static double gain(double distance, {bool together = false, bool edge = false}) =>
      core.floorGain(distance: distance, together: together, edge: edge);

  static double clampX(double x) => x.clamp(0.0, width);
  static double clampY(double y) => y.clamp(0.0, height);
}

/// A point on the floor (dart:ui's Offset, without the UI: this file is used with no screen).
@immutable
class Offset2 {
  const Offset2(this.x, this.y);
  core.FloorPoint get wire => (x: x, y: y);
  factory Offset2.fromCore(core.FloorPoint it) => Offset2(it.x, it.y);
  final double x, y;
  double to(Offset2 o) => math.sqrt((x - o.x) * (x - o.x) + (y - o.y) * (y - o.y));
  @override
  bool operator ==(Object other) => other is Offset2 && other.x == x && other.y == y;
  @override
  int get hashCode => Object.hash(x, y);
  @override
  String toString() => '(${x.round()}, ${y.round()})';
}

/// Where someone stands, as they last said.
@immutable
class Place {
  const Place(this.at, {this.facing = 0, this.walking = false, this.said = true});
  final Offset2 at;

  /// Which way they face, in radians (0 to the right, a quarter turn down the screen): for a character, later.
  final double facing;
  final bool walking;

  /// False for the middle, given to someone who has said nothing.
  final bool said;

  factory Place.fromCore(core.FloorPlace it) => Place(Offset2.fromCore(it.at), facing: it.facing, walking: it.walking);
  core.FloorPlace get wire => (at: at.wire, facing: facing, walking: walking);

  static const Place unsaid = Place(OpenWorld.middle, said: false);
}

/// A group on the floor: its name, its middle, its colour (one of the app's hues), and when it was last changed. One
/// taken away is kept for a while as [gone], so a device that was away doesn't bring it back.
@immutable
class SpaceGroup {
  const SpaceGroup({required this.id, required this.name, required this.at, this.hue = 'purple', required this.changed, this.gone = false});
  final String id;
  final String name;
  final Offset2 at;
  final String hue;
  final int changed;
  final bool gone;

  static const hues = ['purple', 'green', 'blue', 'amber', 'rose', 'cyan', 'orange', 'mint'];

  SpaceGroup copyWith({String? name, Offset2? at, int? changed, bool? gone}) => SpaceGroup(id: id, name: name ?? this.name, at: at ?? this.at, hue: hue, changed: changed ?? this.changed, gone: gone ?? this.gone);

  Map<String, Object?> toJson() => jsonDecode(core.spaceFloorGroup(wire)) as Map<String, dynamic>;

  core.FloorGroup get wire => (id: id, name: name, at: at.wire, hue: hue, changed: changed, gone: gone);

  factory SpaceGroup.fromCore(core.FloorGroup it) => SpaceGroup(
      id: it.id, name: it.name, at: Offset2.fromCore(it.at), hue: it.hue, changed: it.changed, gone: it.gone);

  static SpaceGroup? fromJson(Object? j) {
    final item = core.floorGroup(_encoded(j));
    return item == null ? null : SpaceGroup.fromCore(item);
  }
}

String _encoded(Object? value) {
  try {
    return jsonEncode(value);
  } on JsonUnsupportedObjectError {
    return '';
  }
}

/// Where a space's groups are kept between calls: the app's choices in the app, a map in a test.
abstract class OpenStore {
  String? read(String key);
  void write(String key, String value);
}

/// [OpenStore] over the app's choices.
class AppOpenStore implements OpenStore {
  AppOpenStore(this.app);
  final AppState app;
  @override
  String? read(String key) {
    final v = app.choice(key, '');
    return v.isEmpty ? null : v;
  }

  @override
  void write(String key, String value) => app.keep(key, value);
}

/// One open space's floor while this device is in its call: everyone's place, the groups, and how loud each is played.
/// Told of changes as any ChangeNotifier is; the view draws from it every frame.
class OpenSpace extends ChangeNotifier {
  OpenSpace(this.session, {this.store, PlacedMedia? media, DateTime Function()? now, math.Random? random})
      : _media = media ?? (session.media is PlacedMedia ? session.media as PlacedMedia : null),
        _now = now ?? DateTime.now {
    final r = random ?? math.Random();
    // In near the middle, a little apart from whoever else comes in.
    _motion = core.spaceArrive(r.nextDouble(), r.nextDouble());
    _readKept();
    session.onPlace = _heard;
    session.addListener(_sessionChanged);
    _known = session.members.keys.toList();
    _beat = Timer.periodic(beatEvery, (_) => _sayPlace());
    _settle();
    // Said once in: where this device stands and the groups it knows of.
    scheduleMicrotask(() {
      if (_disposed) return;
      _sayPlace();
      _sayGroups();
    });
  }

  final VoiceSession session;
  final OpenStore? store;
  final PlacedMedia? _media;
  final DateTime Function() _now;

  /// A place is said again this often while standing still, for whoever missed it, and at most this often while
  /// walking.
  static const beatEvery = Duration(seconds: 3), whileWalking = Duration(milliseconds: 100);

  /// A group taken away is remembered this long, so a device that was away doesn't bring it back.
  static const goneKept = Duration(days: 14);

  late core.SpaceMotion _motion;
  final Map<String, Place> _places = {};
  final Map<String, SpaceGroup> _groups = {};
  List<String> _known = [];
  Timer? _beat, _walk;
  bool _disposed = false;

  /// Let go of (the call was left): what still draws it for a frame draws nothing.
  bool get gone => _disposed;

  /// This device's id on the floor, as the view names it.
  static const meId = 'me';

  /// Where this device stands.
  Place get me => Place.fromCore(_motion.me);

  /// Where [id] stands ([meId] for this device): the middle for someone who has said nothing.
  Place placeOf(String id) => id == meId ? me : (_places[id] ?? Place.unsaid);

  /// Everyone on the floor: this device, then the call's members.
  List<String> get people => [meId, ...session.members.keys];

  /// The groups there are, oldest first.
  List<SpaceGroup> get groups => [for (final id in _radius.keys) _groups[id]!];
  List<core.FloorGroup> get _knownGroups => [for (final g in _groups.values) g.wire];

  // --- who is in which group, worked out whenever anything moves ([_settle]) ---------------------------------------------

  final Map<String, String> _in = {};
  final Map<String, double> _radius = {};

  /// The group [id] stands in, if any ([meId] for this device).
  String? groupOf(String id) => _in[id];

  /// How many stand in [group], and its circle's radius now.
  final _counts = <String, int>{};
  int countIn(String group) => _counts[group] ?? 0;
  double radiusOf(String group) => _radius[group] ?? OpenWorld.radiusEmpty;

  /// Works out who stands in which group and how big each circle is, then how loud everyone is played. A circle grows
  /// with those in it, and growing can take in someone standing just outside, so it is counted until it settles;
  /// someone inside two circles is in the one whose middle is nearer.
  final _hearing = <String, double>{};

  void _settle() {
    final mix = core.spaceFloorMix(groups: _knownGroups,
        guests: [for (final id in people) (id: id, at: placeOf(id).at.wire)], previous: _gains);
    final room = mix.room;
    _in.clear();
    _hearing.clear();
    for (final guest in room.guests) {
      if (guest.group case final group?) _in[guest.id] = group;
      _hearing[guest.id] = guest.gain;
    }
    _radius
      ..clear()
      ..addEntries(room.groups.map((g) => MapEntry(g.id, g.radius)));
    _counts
      ..clear()
      ..addEntries([for (final (i, g) in room.groups.indexed) MapEntry(g.id, mix.counts[i])]);
    _gains = mix.levels;
    for (final level in mix.apply) {
      _media?.setPlaceGain(level.id, level.gain);
    }
  }

  List<core.SpaceFloorLevel> _gains = [];

  /// How much of [id]'s sound is played here, 0 to 1.
  double gainOf(String id) {
    if (_hearing[id] case final gain?) return gain;
    final mine = _in[meId], theirs = _in[id];
    return OpenWorld.gain(me.at.to(placeOf(id).at), together: mine != null && mine == theirs, edge: mine != theirs);
  }

  bool get walking => _motion.tickMs != null;

  /// Walks the way ([dx], [dy]) points until told otherwise.
  void head(double dx, double dy) => _move(core.SpaceStep.head, point: (x: dx, y: dy));

  void walkTo(Offset2 to) => _move(core.SpaceStep.walk, point: to.wire);

  @visibleForTesting
  void step([double? seconds]) => _move(core.SpaceStep.tick, seconds: seconds);

  void _sayPlace() => _move(core.SpaceStep.beat);

  void _move(core.SpaceStep event, {core.FloorPoint? point, double? seconds}) {
    if (_disposed) return;
    final plan = core.spaceStep(motion: _motion, event: event, point: point, seconds: seconds,
        now: _now().microsecondsSinceEpoch, joined: session.joined);
    _motion = plan.motion;
    if (_motion.tickMs case final ms?) {
      _walk ??= Timer.periodic(Duration(milliseconds: ms), (_) => step());
    } else {
      _walk?.cancel();
      _walk = null;
    }
    if (plan.settle) _settle();
    if (plan.packet case final packet?) session.sayPlace(jsonDecode(packet) as Map<String, dynamic>);
    if (plan.notify) notifyListeners();
  }

  void _sayGroups([SpaceGroup? change]) {
    if (_disposed || !session.joined || _groups.isEmpty) return;
    final packet = core.spaceFloorGroups(change == null ? _knownGroups : [change.wire], true);
    session.sayPlace(jsonDecode(packet) as Map<String, dynamic>);
  }

  void _heard(String from, Map<String, dynamic> m) {
    if (_disposed) return;
    final news = core.spaceFloorHeard(_encoded(m), _places[from]?.wire);
    if (news == null) return;
    if (news.place case final place?) _places[from] = Place.fromCore(place);
    if (news.groups case final raw?) {
      final groups = core.floorGroups(known: _knownGroups, raw: raw, restoring: false, now: _now().millisecondsSinceEpoch);
      if (groups == null) return;
      _replace(groups);
      _keep();
    }
    _settle();
    notifyListeners();
  }

  void _replace(List<core.FloorGroup> groups) {
    _groups
      ..clear()
      ..addEntries(groups.map((g) => MapEntry(g.id, SpaceGroup.fromCore(g))));
  }

  /// Someone came or went: places said again for a newcomer, and hearing worked out for who is here now. A floor made
  /// before its call is in (Voice.join) says nothing until then: those already there are newcomers to it as it joins.
  void _sessionChanged() {
    if (_disposed) return;
    final now = session.members.keys.toList();
    final change = core.spaceVisitors(_known, now);
    _known = now;
    final came = change.arrived, went = change.left;
    for (final id in went) {
      _places.remove(id);
    }
    if (came) {
      _sayPlace();
      _sayGroups();
    }
    if (came || went.isNotEmpty) {
      _settle();
      notifyListeners();
    }
  }

  // --- groups ------------------------------------------------------------------------------------------------------------

  SpaceGroup? addGroup(String name) => _edit(core.SpaceGroupEdit.add, name: name);
  void renameGroup(String id, String name) => _edit(core.SpaceGroupEdit.rename, id: id, name: name);
  void moveGroupHere(String id) => _edit(core.SpaceGroupEdit.move, id: id);
  void removeGroup(String id) => _edit(core.SpaceGroupEdit.remove, id: id);

  SpaceGroup? _edit(core.SpaceGroupEdit action, {String? id, String name = ''}) {
    if (_disposed) return null;
    final next = core.spaceFloorEdit(action: action, old: _groups[id]?.wire, count: _radius.length,
        at: _motion.me.at, name: name, now: _now().millisecondsSinceEpoch);
    if (next == null) return null;
    final g = SpaceGroup.fromCore(next);
    _groups[g.id] = g;
    _keep();
    _settle();
    _sayGroups(g);
    notifyListeners();
    return g;
  }

  String get _key => 'open_${session.channel.room}_groups';

  void _readKept() {
    final kept = store?.read(_key);
    if (kept == null) return;
    final groups = core.floorGroups(known: const [], raw: kept, restoring: true, now: _now().millisecondsSinceEpoch);
    if (groups != null) _replace(groups);
  }

  void _keep() => store?.write(_key, core.spaceFloorGroups(_knownGroups, false));

  @override
  void dispose() {
    _disposed = true;
    _beat?.cancel();
    _walk?.cancel();
    session.removeListener(_sessionChanged);
    if (identical(session.onPlace, _heard)) session.onPlace = null;
    // Everyone is played as anyone is again, in whatever call comes next.
    for (final level in _gains) {
      _media?.setPlaceGain(level.id, 1);
    }
    _gains = [];
    super.dispose();
  }
}

/// The open space this device is in the call of, if it is in one: made as the call is begun, before the relay has
/// answered, and let go of as it is left (Voice.join and leave call [follow]), so the floor is on the screen from the
/// first moment rather than once the call is in.
class OpenSpaces extends ChangeNotifier {
  OpenSpaces._();
  static final OpenSpaces instance = OpenSpaces._();

  /// The app's choices, where a space's groups are kept (set as the app starts: Voice.start).
  AppState? app;

  OpenSpace? _current;

  /// The floor of the call this device is in, where that call is an open space's.
  OpenSpace? get current => _current;

  /// Whether [s] is an open space's call. Every surface that draws a call asks this, not whether a floor is followed
  /// yet ([of]): the floor is drawn in place of the call's people, and neither the call's page (lib/ui/space_designs) nor a list of
  /// people is drawn in its place.
  static bool isCall(VoiceSession? s) => s != null && s.channel.kind == SpaceKind.open;

  /// The floor of [session], where it is the one followed.
  OpenSpace? of(VoiceSession? session) => session != null && identical(_current?.session, session) ? _current : null;

  /// Follows the call [Voice] is in.
  void follow() => followSession(Voice.instance.session);

  /// Follows [s] (null: no call): a floor for it where its space is an open one, and the one before let go of.
  void followSession(VoiceSession? s) {
    if (identical(s, _current?.session)) return;
    _current?.dispose();
    final a = app;
    _current = s != null && s.channel.kind == SpaceKind.open ? OpenSpace(s, store: a == null ? null : AppOpenStore(a)) : null;
    notifyListeners();
  }
}

/// What the view hands whatever draws a person ([OpenSpace]'s own words say why): enough for a picture today and a
/// character tomorrow.
@immutable
class OpenFigure {
  const OpenFigure({required this.id, required this.name, required this.me, required this.size, required this.level, required this.muted, required this.facing, required this.walking, required this.heard});
  final String id;
  final String name;
  final bool me;

  /// How big to draw them, in the screen's units.
  final double size;

  /// How loud they are right now, 0 to 1 (the ripple), and whether their microphone is off.
  final double level;
  final bool muted;

  /// Which way they face, in radians, and whether they are walking.
  final double facing;
  final bool walking;

  /// How much of them this device hears, 0 to 1.
  final double heard;
}
