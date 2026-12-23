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
  recent(5, 6, 3),
  needsReply(5, 6, 3),
  live(4, 5, 3),
  favorites(4, 5, 3),
  trending(4, 5, 3),
  media(5, 5, 3),
  followUps(5, 6, 3),
  activity(6, 5, 3),
  drafts(4, 5, 3),
  decisions(5, 6, 3),
  feed(5, 6, 3),
  handoffs(6, 5, 4),
  buriedMentions(6, 5, 4),
  linkEchoes(6, 5, 4),
  planChanges(6, 5, 4),
  seatingChart(6, 5, 4),
  replyBranches(6, 5, 4),
  callRewind(6, 5, 4),
  topicTides(6, 5, 4),
  contextZoom(6, 5, 4),
  frontPage(12, 8, 4);

  const TldrWidget(this.width, this.height, this.minimum);
  final int width, height, minimum;
}

enum WidgetDensity { regular, compact, spacious }

enum WidgetTone { auto, blue, mint, amber }

/// Settings belong to the layout draft so a single undo or cancel can restore
/// the controls, filters and geometry together. Source IDs never contain keys
/// for private rooms. Filters are applied only to conversations visible here.
class TldrOptions {
  const TldrOptions({
    this.title = '',
    this.hours = 0,
    this.density = WidgetDensity.regular,
    this.tone = WidgetTone.auto,
    this.sources = const {},
    this.networks = const {},
    this.people = '',
    this.keywords = '',
    this.exclude = '',
    this.media = '',
  });

  final String title, people, keywords, exclude, media;
  final int hours;
  final WidgetDensity density;
  final WidgetTone tone;
  final Set<String> sources, networks;

  Map<String, Object> toJson() => {
    if (title.isNotEmpty) 'title': title,
    if (hours > 0) 'hours': hours,
    if (tone != WidgetTone.auto) 'tone': tone.name,
    if (density != WidgetDensity.regular) 'density': density.name,
    if (sources.isNotEmpty) 'sources': sources.toList()..sort(),
    if (networks.isNotEmpty) 'networks': networks.toList()..sort(),
    if (people.isNotEmpty) 'people': people,
    if (keywords.isNotEmpty) 'keywords': keywords,
    if (exclude.isNotEmpty) 'exclude': exclude,
    if (media.isNotEmpty) 'media': media,
  };

  factory TldrOptions.fromJson(Map<String, dynamic> map) {
    String field(String k) => map[k] is String ? (map[k] as String).trim() : '';
    Set<String> ids(String k) => map[k] is List ? Set.unmodifiable((map[k] as List).whereType<String>()) : const {};
    return TldrOptions(
      title: field('title'),
      hours: switch (map['hours']) {
        1 => 1,
        6 => 6,
        24 => 24,
        _ => 0,
      },
      density: WidgetDensity.values.asNameMap()[map['density']] ?? WidgetDensity.regular,
      tone: WidgetTone.values.asNameMap()[map['tone']] ?? WidgetTone.auto,
      networks: ids('networks'),
      sources: ids('sources'),
      people: field('people'),
      keywords: field('keywords'),
      exclude: field('exclude'),
      media: const {'photo', 'video', 'file', 'link'}.contains(map['media']) ? field('media') : '',
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TldrOptions &&
          title == other.title &&
          hours == other.hours &&
          density == other.density &&
          tone == other.tone &&
          people == other.people &&
          keywords == other.keywords &&
          exclude == other.exclude &&
          media == other.media &&
          networks.length == other.networks.length &&
          networks.containsAll(other.networks) &&
          sources.length == other.sources.length &&
          sources.containsAll(other.sources);
  @override
  int get hashCode => Object.hash(
    title,
    hours,
    density,
    tone,
    people,
    keywords,
    exclude,
    media,
    Object.hashAllUnordered(networks),
    Object.hashAllUnordered(sources),
  );
}

class TldrSlot {
  const TldrSlot({
    required this.id,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    this.instance = 0,
    this.options = const TldrOptions(),
  });
  final TldrWidget id;
  final int x, y, w, h, instance;
  final TldrOptions options;
  String get key => instance == 0 ? id.name : '${id.name}-$instance';
  int get end => x + w;
  int get bottom => y + h;
  TldrSlot at(int column, int row) => TldrSlot(id: id, x: column, y: row, w: w, h: h, instance: instance, options: options);
  TldrSlot sized(int width, int height) => TldrSlot(id: id, x: x, y: y, w: width, h: height, instance: instance, options: options);
  TldrSlot configured(TldrOptions next) => TldrSlot(id: id, x: x, y: y, w: w, h: h, instance: instance, options: next);
  bool overlaps(TldrSlot other) => x < other.end && end > other.x && y < other.bottom && bottom > other.y;
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TldrSlot && key == other.key && x == other.x && y == other.y && w == other.w && h == other.h && options == other.options;
  @override
  int get hashCode => Object.hash(key, x, y, w, h, options);
}

/// The same layout backs wide and stacked views. Drag previews are always
/// computed from the start of the gesture, never from a previous preview.
class TldrLayout {
  static const preference = 'tldr_layout_v1';
  static const columns = 12;
  static const maxHeight = 12;
  static const daily = TldrLayout._([
    TldrSlot(id: TldrWidget.brief, x: 0, y: 0, w: 7, h: 6),
    TldrSlot(id: TldrWidget.mentions, x: 7, y: 0, w: 5, h: 6),
    TldrSlot(id: TldrWidget.unread, x: 0, y: 6, w: 4, h: 5),
    TldrSlot(id: TldrWidget.dms, x: 4, y: 6, w: 4, h: 5),
    TldrSlot(id: TldrWidget.upcoming, x: 8, y: 6, w: 4, h: 5),
  ]);

  /// Servers and circles have no community DMs. Keep the same grid with
  /// recent conversations in that slot instead.
  static final community = TldrLayout._(
    List.unmodifiable([
      for (final s in daily.slots)
        if (s.id == TldrWidget.dms) TldrSlot(id: TldrWidget.recent, x: s.x, y: s.y, w: s.w, h: s.h) else s,
    ]),
  );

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

  // Original five-field entries still round-trip without a migration.
  String encode() => jsonEncode([
    for (final s in slots) [s.key, s.x, s.y, s.w, s.h, if (s.options.toJson().isNotEmpty) s.options],
  ]);

  TldrLayout configure(String key, TldrOptions options) => TldrLayout._(
    List.unmodifiable([
      for (final s in slots)
        if (s.key == key) s.configured(options) else s,
    ]),
  );

  TldrLayout removeSlot(String key) => _arrange(slots.where((s) => s.key != key).toList());
  static const maxFeeds = 12;
  bool canAdd(TldrWidget id) => id == TldrWidget.feed ? slots.where((s) => s.id == id).length < maxFeeds : !has(id);

  static TldrLayout decode(String raw, {TldrLayout fallback = daily}) {
    if (raw.isEmpty) return fallback;
    try {
      final data = jsonDecode(raw);
      if (data is! List || data.length > TldrWidget.values.length + maxFeeds - 1) return fallback;
      final items = <TldrSlot>[];
      for (final entry in data) {
        if (entry case [String name, int x, int y, int w, int h, ...final extra]) {
          if (extra.length > 1 || extra.isNotEmpty && extra.first is! Map<String, dynamic>) return fallback;
          final options = extra.isEmpty ? const TldrOptions() : TldrOptions.fromJson(extra.first);
          final feed = name.startsWith('feed-');
          final instance = feed ? int.tryParse(name.substring(5)) ?? -1 : 0;
          if (feed && (instance < 1 || instance >= maxFeeds || name != 'feed-$instance')) return fallback;
          final id = feed ? TldrWidget.feed : TldrWidget.values.asNameMap()[name];
          if (id == null ||
              x < 0 ||
              x >= columns ||
              y < 0 ||
              y > maxHeight * data.length ||
              w < 3 ||
              w > columns - x ||
              h < id.minimum ||
              h > maxHeight) {
            return fallback;
          }
          final s = TldrSlot(id: id, x: x, y: y, w: w, h: h, instance: instance, options: options);
          if (items.any((b) => b.key == name || b.overlaps(s))) return fallback;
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

  TldrLayout add(TldrWidget id, {bool another = false}) {
    if (!canAdd(id) || !another && has(id)) return this;
    var instance = 0;
    while (slots.any((s) => s.id == id && s.instance == instance)) {
      instance++;
    }
    final slot = TldrSlot(id: id, x: 0, y: 0, w: id.width, h: id.height, instance: instance);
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
      final next = slots.toList()
        ..removeAt(index)
        ..insert(dest, slot);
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
    final rest = slots.where((s) => s.key != old.key);
    final bumped = rest.where(next.overlaps).toList();
    final placed = [next, ...rest.where((s) => !next.overlaps(s))];
    for (final s in bumped) {
      final swap = s.at(old.x, old.y);
      if (moving && bumped.length == 1 && swap.end <= columns && !placed.any(swap.overlaps)) {
        placed.add(swap);
        continue;
      }
      if (!moving && old.y == s.y && old.h == s.h && next.w > old.w) {
        final smaller = s.x > old.x ? s.at(next.end, s.y).sized(s.end - next.end, s.h) : s.sized(next.x - s.x, s.h);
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
