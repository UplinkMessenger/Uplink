import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../voice/hangout.dart';
import '../../voice/open_space.dart';

/// One message of an open space's chat while it hangs over the floor ([FloorBubbles]).
@immutable
class FloorBubble {
  const FloorBubble({required this.id, required this.from, required this.name, required this.text, required this.shown, this.group});
  final String id;

  /// Who said it, as the floor names them: [OpenSpace.meId] for this device, else their id in the call.
  final String from;
  final String name;
  final String text;

  /// When it came up over the floor, by this device's clock.
  final DateTime shown;

  /// The group its writer stood in as they said it: it hangs over that group's circle. Null: at the side of the view.
  final String? group;
}

/// An open space's chat as bubbles over its floor.
///
/// Each message written after the floor was opened comes up as a bubble: over the group its writer stands in, or at the
/// side of the view for someone in no group. A stack holds the newest [most]; a bubble stays [life] and fades over the
/// last [fade] of it; and each is fainter the less of its writer (or its group) is heard from where this device stands,
/// as the people are. The chat itself is the space's own ([HangoutRoom]): nothing here is kept or sent, and the whole of
/// it is still on the space's Chat tab.
class FloorBubbles extends ChangeNotifier {
  FloorBubbles(this.floor, {DateTime Function()? now}) : _now = now ?? DateTime.now;
  final OpenSpace floor;
  final DateTime Function() _now;

  /// How long a bubble stays, how long its fading out takes, and how many one stack holds.
  static final _limits = core.floorChatLimits();
  static final life = Duration(milliseconds: _limits.life), fade = Duration(milliseconds: _limits.fade);
  static int get most => _limits.most;

  /// How faint a bubble is at its faintest for distance: still there to be noticed, never gone.
  static double get faintest => _limits.faintest;

  HangoutRoom? _room;
  core.FloorChatState _state = (seen: const [], lines: const [], added: false);
  List<String> get _groups => [for (final g in floor.groups) g.id];

  Timer? _tick;

  /// Follows [room]'s chat (null: none yet). What is in it already is not shown: only what is said from now.
  void follow(HangoutRoom? room) {
    if (identical(room, _room)) return;
    _room?.removeListener(_heard);
    _room = room;
    // Another chat's bubbles go with it.
    _tick?.cancel();
    _tick = null;
    _state = (seen: [for (final m in room?.messages ?? const <HangoutMessage>[]) m.id], lines: const [], added: false);
    room?.addListener(_heard);
  }

  /// What a message with no words says in a bubble.
  static String wordsOf(HangoutMessage m) => core.floorChatWords(text: m.text, sticker: m.sticker != null, voice: m.voice, files: m.files.length);

  void _heard() {
    final room = _room;
    if (room == null) return;
    final now = _now().millisecondsSinceEpoch;
    final rows = core.pageFloorLines(
      rows: [for (final m in room.messages) (id: m.id, from: m.from)], seen: _state.seen, me: room.me, own: OpenSpace.meId,
    );
    final incoming = <core.FloorChatLine>[];
    for (final row in rows) {
      final from = row.from, m = room.messages[row.index];
      incoming.add((id: m.id, from: from, name: m.name, text: wordsOf(m), shown: now, group: floor.groupOf(from)));
    }
    if (incoming.isEmpty) return;
    _state = core.floorChatUpdate(seen: _state.seen, lines: _state.lines, incoming: incoming, groups: _groups, now: now, age: false);
    if (!_state.added) return;
    _tick ??= Timer.periodic(Duration(milliseconds: _limits.tick), (_) => _age());
    notifyListeners();
  }

  void _age() {
    _state = core.floorChatUpdate(seen: _state.seen, lines: _state.lines, incoming: const [], groups: _groups, now: _now().millisecondsSinceEpoch, age: true);
    if (_state.lines.isEmpty) {
      _tick?.cancel();
      _tick = null;
    }
    notifyListeners();
  }

  List<FloorBubble> _stack(String? id) => [
    for (final line in core.floorChatStack(lines: _state.lines, groups: _groups, over: id))
      FloorBubble(id: line.id, from: line.from, name: line.name, text: line.text, shown: DateTime.fromMillisecondsSinceEpoch(line.shown), group: line.group),
  ];

  List<FloorBubble> get side => _stack(null);
  List<FloorBubble> over(String id) => _stack(id);

  double opacityOf(FloorBubble b) {
    final groups = floor.groups;
    final index = core.pageItem([for (final g in groups) g.id], b.group);
    final g = index == null ? null : groups[index];
    return core.floorChatOpacity(
      age: _now().difference(b.shown).inMilliseconds,
      selfOrNear: b.from == OpenSpace.meId || g != null && floor.groupOf(OpenSpace.meId) == g.id,
      groupDistance: g == null ? null : floor.me.at.to(g.at) - floor.radiusOf(g.id),
      gain: floor.people.contains(b.from) ? floor.gainOf(b.from) : null,
    );
  }

  @override
  void dispose() {
    _room?.removeListener(_heard);
    _tick?.cancel();
    super.dispose();
  }
}
