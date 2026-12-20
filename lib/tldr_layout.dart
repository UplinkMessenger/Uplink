import 'dart:convert';
import 'dart:math' as math;

/// Stable names in the saved preference. Counts, message IDs and drafts never
/// enter the layout. Heights are in grid rows, widths in twelfths of the pane.
enum TldrWidget {
  brief(7, 6, 5),
  mentions(5, 6, 4),
  unread(4, 5, 4),
  dms(4, 5, 3),
  upcoming(4, 5, 3),
  circles(4, 5, 3),
  chats(4, 5, 3),
  missed(5, 6, 3),
  recent(5, 6, 3);

  const TldrWidget(this.width, this.height, this.minimum);
  final int width, height, minimum;
}

typedef TldrSlot = ({TldrWidget id, int x, int y, int w, int h});

extension SlotBounds on TldrSlot {
  int get end => x + w;
  int get bottom => y + h;
  TldrSlot at(int column, int row) => (id: id, x: column, y: row, w: w, h: h);
  TldrSlot sized(int width, int height) => (id: id, x: x, y: y, w: width, h: height);
  bool overlaps(TldrSlot other) => x < other.end && end > other.x && y < other.bottom && bottom > other.y;
}

/// The same layout backs wide and stacked views. Drag previews are always
/// computed from the start of the gesture, never from a previous preview.
class TldrLayout {
  static const preference = 'tldr_layout_v1';
  static const columns = 12;
  static const maxHeight = 12;
  static const daily = TldrLayout._([
    (id: TldrWidget.brief, x: 0, y: 0, w: 7, h: 6),
    (id: TldrWidget.mentions, x: 7, y: 0, w: 5, h: 6),
    (id: TldrWidget.unread, x: 0, y: 6, w: 4, h: 5),
    (id: TldrWidget.dms, x: 4, y: 6, w: 4, h: 5),
    (id: TldrWidget.upcoming, x: 8, y: 6, w: 4, h: 5),
  ]);

  /// Servers and circles have no community DMs. Keep the same grid with
  /// recent conversations in that slot instead.
  static final community = TldrLayout._(List.unmodifiable([
    for (final s in daily.slots)
      if (s.id == TldrWidget.dms) (id: TldrWidget.recent, x: s.x, y: s.y, w: s.w, h: s.h) else s,
  ]));

  const TldrLayout._(this.slots);
  final List<TldrSlot> slots;

  bool has(TldrWidget id) => slots.any((s) => s.id == id);
  int get rows => _bottom(slots);
  static int _bottom(List<TldrSlot> slots) => slots.fold(0, (n, s) => math.max(n, s.bottom));
  static int _order(TldrSlot a, TldrSlot b) => a.y == b.y ? a.x.compareTo(b.x) : a.y.compareTo(b.y);

  // Collapse completely empty rows, e.g. after removing the last widget on a shelf.
  static TldrLayout _arrange(List<TldrSlot> list) {
    list.sort(_order);
    var end = 0, gap = 0;
    for (var i = 0; i < list.length; i++) {
      final s = list[i];
      gap += math.max(0, s.y - end);
      end = math.max(end, s.bottom);
      list[i] = s.at(s.x, s.y - gap);
    }
    return TldrLayout._(List.unmodifiable(list));
  }

  String encode() => jsonEncode([for (final s in slots) [s.id.name, s.x, s.y, s.w, s.h]]);

  static TldrLayout decode(String raw, {TldrLayout fallback = daily}) {
    if (raw.isEmpty) return fallback;
    try {
      final data = jsonDecode(raw);
      if (data is! List || data.length > TldrWidget.values.length) return fallback;
      final items = <TldrSlot>[];
      for (final entry in data) {
        if (entry case [String name, int x, int y, int w, int h]) {
          final id = TldrWidget.values.asNameMap()[name];
          if (id == null || x < 0 || x >= columns || y < 0 || y > maxHeight * data.length ||
              w < 3 || w > columns - x || h < id.minimum || h > maxHeight) {
            return fallback;
          }
          final s = (id: id, x: x, y: y, w: w, h: h);
          if (items.any((b) => b.id == id || b.overlaps(s))) return fallback;
          items.add(s);
        } else {
          return fallback;
        }
      }
      return _arrange(items);
    } on FormatException {
      return fallback;
    }
  }

  TldrLayout remove(TldrWidget id) => _arrange(slots.where((s) => s.id != id).toList());

  TldrLayout add(TldrWidget id) {
    if (has(id)) return this;
    final slot = (id: id, x: 0, y: 0, w: id.width, h: id.height);
    return _arrange([...slots, _fit(slots, slot)]);
  }

  /// First open position for an addition. Displaced widgets prefer nearby
  /// holes (including the space just vacated) over extending the board.
  static TldrSlot _fit(List<TldrSlot> placed, TldrSlot slot, {TldrSlot? near}) {
    final last = _bottom(placed);
    var best = slot.at(0, last);
    var cost = double.infinity;
    for (var y = 0; y <= last; y++) {
      for (var x = 0; x <= columns - slot.w; x++) {
        final trial = slot.at(x, y);
        if (placed.any(trial.overlaps)) continue;
        if (near == null) return trial;
        final score = (x - near.x).abs() + 2 * (y - near.y).abs() + 3 * math.max(0, trial.bottom - last);
        if (score < cost) {
          best = trial;
          cost = score.toDouble();
        }
      }
    }
    return best;
  }

  TldrLayout move(TldrSlot slot, int dx, int dy, {bool stacked = false}) {
    if (stacked) {
      if (dy == 0) return this;
      final index = slots.indexOf(slot);
      final dest = (index + dy).clamp(0, slots.length - 1);
      if (index == dest) return this;
      final next = slots.toList()..removeAt(index)..insert(dest, slot);
      // Preserve widths and the new reading order on returning to a wide pane.
      final packed = <TldrSlot>[];
      var x = 0, y = 0;
      for (final s in next) {
        if (x + s.w > columns) {
          x = 0;
          y = _bottom(packed);
        }
        packed.add(s.at(x, y));
        x += s.w;
      }
      return _arrange(packed);
    }
    return _place(slot, slot.at((slot.x + dx).clamp(0, columns - slot.w), (slot.y + dy).clamp(0, rows)), moving: true);
  }

  TldrLayout resize(TldrSlot slot, int dw, int dh, {int minimumWidth = 3}) {
    final width = (slot.w + dw).clamp(minimumWidth, columns);
    final height = (slot.h + dh).clamp(slot.id.minimum, maxHeight);
    final next = slot.sized(width, height).at(math.min(slot.x, columns - width), slot.y);
    return _place(slot, next, moving: false, minimumWidth: minimumWidth);
  }

  TldrLayout _place(TldrSlot old, TldrSlot next, {required bool moving, int minimumWidth = 3}) {
    if (old == next) return this;
    final rest = slots.where((s) => s.id != old.id);
    final bumped = rest.where(next.overlaps).toList();
    final placed = [next, ...rest.where((s) => !next.overlaps(s))];
    for (final s in bumped) {
      final swap = s.at(old.x, old.y);
      if (moving && bumped.length == 1 && swap.end <= columns && !placed.any(swap.overlaps)) {
        placed.add(swap);
        continue;
      }
      if (!moving && old.y == s.y && old.h == s.h && next.w > old.w) {
        final smaller = s.x > old.x
            ? s.at(next.end, s.y).sized(s.end - next.end, s.h)
            : s.sized(next.x - s.x, s.h);
        if (smaller.w >= minimumWidth) {
          placed.add(smaller);
          continue;
        }
      }
      placed.add(_fit(placed, s, near: moving ? old : s));
    }
    return _arrange(placed);
  }
}
