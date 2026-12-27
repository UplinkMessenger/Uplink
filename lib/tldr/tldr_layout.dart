import 'dart:convert';
import 'dart:math' as math;

import 'package:uplink_core/uplink_core.dart' as core;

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

  const TldrLayout._(this.slots, [this._raw]);
  final List<TldrSlot> slots;

  bool has(TldrWidget id) => slots.any((s) => s.id == id);
  int get rows => _bottom(slots);
  static int _bottom(List<TldrSlot> slots) => slots.fold(0, (n, s) => math.max(n, s.bottom));
  static const maxFeeds = 12;
  final String? _raw;

  String encode() => _raw ?? jsonEncode([
    for (final s in slots) [s.key, s.x, s.y, s.w, s.h, if (s.options.toJson().isNotEmpty) s.options],
  ]);

  static TldrLayout _read(String raw) {
    final entries = jsonDecode(raw) as List;
    return TldrLayout._(List.unmodifiable([
      for (final entry in entries)
        if (entry case [String name, int x, int y, int w, int h, ...final extra])
          TldrSlot(id: TldrWidget.values.byName(name.split('-').first), x: x, y: y, w: w, h: h,
            instance: name.contains('-') ? int.parse(name.split('-').last) : 0,
            options: extra.isEmpty ? const TldrOptions() : TldrOptions.fromJson(extra.first)),
    ]), raw);
  }

  static TldrLayout decode(String raw, {TldrLayout fallback = daily}) {
    final page = core.recapLayout(layout: raw, action: '', key: '', x: 0, y: 0, minimum: 3, options: '');
    return page == null ? fallback : _read(page);
  }

  TldrLayout _edit(String action, String key, {int x = 0, int y = 0, int minimum = 3, String options = ''}) {
    final before = encode();
    final after = core.recapLayout(layout: before, action: action, key: key, x: x, y: y, minimum: minimum, options: options);
    return after == null || after == before ? this : _read(after);
  }

  bool canAdd(TldrWidget id) => core.recapTakes(encode(), id.name);
  TldrLayout add(TldrWidget id, {bool another = false}) => !another && has(id) ? this : _edit('add', id.name);
  TldrLayout configure(String key, TldrOptions options) => _edit('configure', key, options: jsonEncode(options));
  TldrLayout removeSlot(String key) => _edit('remove', key);
  TldrLayout move(TldrSlot slot, int dx, int dy, {bool stacked = false}) =>
      _edit(stacked ? 'reorder' : 'move', slot.key, x: dx, y: dy);
  TldrLayout resize(TldrSlot slot, int dw, int dh, {int minimumWidth = 3}) =>
      _edit('resize', slot.key, x: dw, y: dh, minimum: minimumWidth);
}
