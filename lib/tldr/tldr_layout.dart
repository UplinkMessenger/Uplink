import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;

/// Stable names in the saved preference. Counts, message IDs and drafts never
/// enter the layout. Heights are in grid rows, widths in twelfths of the pane.
enum TldrWidget {
  brief,
  mentions,
  unread,
  dms,
  upcoming,
  circles,
  chats,
  missed,
  recent,
  needsReply,
  live,
  favorites,
  trending,
  media,
  followUps,
  activity,
  drafts,
  decisions,
  feed,
  handoffs,
  buriedMentions,
  linkEchoes,
  planChanges,
  seatingChart,
  replyBranches,
  callRewind,
  topicTides,
  contextZoom,
  frontPage,
  walletBalances,
  walletActions;

  bool get walletTile => this == walletBalances || this == walletActions;

  static final _sizes = {for (final size in core.recapSizes()) size.name: size};
  int get width => _sizes[name]!.width;
  int get height => _sizes[name]!.height;
  int get minimum => _sizes[name]!.minimum;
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

  String get _encoded => core.recapTileData((
    title: title, hours: hours, density: density.name, tone: tone.name, sources: sources.toList(), networks: networks.toList(),
    people: people, keywords: keywords, exclude: exclude, media: media,
  ));

  Map<String, Object> toJson() => (jsonDecode(_encoded) as Map).cast<String, Object>();

  factory TldrOptions.fromJson(Map<String, dynamic> map) => TldrOptions._read(core.recapTileOptions(jsonEncode(map)));

  factory TldrOptions._read(core.RecapTileOptions o) => TldrOptions(
    title: o.title, hours: o.hours, density: WidgetDensity.values.byName(o.density), tone: WidgetTone.values.byName(o.tone),
    networks: Set.unmodifiable(o.networks), sources: Set.unmodifiable(o.sources),
    people: o.people, keywords: o.keywords, exclude: o.exclude, media: o.media,
  );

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
  static final _defaults = core.recapGridDefaults();
  static final preference = _defaults.preference;
  static final columns = _defaults.columns;
  static final maxHeight = _defaults.tallest;
  static final maxFeeds = _defaults.feeds;
  static const daily = TldrLayout._();
  static final community = TldrLayout._read(_usual('community'));
  static final _default = TldrLayout._read(_usual('daily'));
  static core.RecapGrid _usual(String action) =>
      core.recapGrid(layout: '', action: action, key: '', x: 0, y: 0, minimum: _defaults.narrowest, options: '')!;

  const TldrLayout._([this._grid, this._slots]);
  final core.RecapGrid? _grid;
  final List<TldrSlot>? _slots;

  List<TldrSlot> get slots => _slots ?? _default._slots!;
  bool has(TldrWidget id) => slots.any((s) => s.id == id);
  int get rows => (_grid ?? _default._grid!).rows;
  String encode() => (_grid ?? _default._grid!).raw;

  static TldrLayout _read(core.RecapGrid grid) => TldrLayout._(grid, List.unmodifiable([
    for (final s in grid.slots) TldrSlot(id: TldrWidget.values.byName(s.name), x: s.x, y: s.y, w: s.width, h: s.height,
        instance: s.instance, options: TldrOptions._read(s.options)),
  ]));

  static TldrLayout decode(String raw, {TldrLayout fallback = daily}) {
    final page = core.recapGrid(layout: raw, action: '', key: '', x: 0, y: 0, minimum: _defaults.narrowest, options: '');
    return page == null ? fallback : _read(page);
  }

  TldrLayout _edit(String action, String key, {int x = 0, int y = 0, int? minimum, String options = ''}) {
    final before = encode();
    final after = core.recapGrid(layout: before, action: action, key: key, x: x, y: y, minimum: minimum ?? _defaults.narrowest, options: options);
    return after == null || after.raw == before ? this : _read(after);
  }

  bool canAdd(TldrWidget id) => core.recapTakes(encode(), id.name);
  TldrLayout add(TldrWidget id, {bool another = false}) => _edit(another ? 'add' : 'once', id.name);
  TldrLayout configure(String key, TldrOptions options) => _edit('configure', key, options: options._encoded);
  TldrLayout removeSlot(String key) => _edit('remove', key);
  TldrLayout move(TldrSlot slot, int dx, int dy, {bool stacked = false}) =>
      _edit(stacked ? 'reorder' : 'move', slot.key, x: dx, y: dy);
  TldrLayout resize(TldrSlot slot, int dw, int dh, {int? minimumWidth}) =>
      _edit('resize', slot.key, x: dw, y: dh, minimum: minimumWidth);
}
