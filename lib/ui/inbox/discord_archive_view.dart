/// A cloned circle's Discord archive in its spaces (lib/discord_clone/archive.dart): the row at the top of a space's
/// chat, "Earlier, from Discord", with how many messages it holds, and the read-only page it opens. The page draws the
/// messages as a circle's chat draws its own (FlatLine, DayTurn, FlatQuote, the reaction pills), each writer's name
/// marked with Discord's logo, a chunk at a time from the newest back. The circle's automod reads each message first,
/// as it reads those that come live, and what it would hold or block is not shown.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:ghost_relay/automod/automod.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../../discord_clone/app_side.dart';
import '../../discord_clone/archive.dart';
import '../../files/files_model.dart';
import '../../kit/picture_decode.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../me/me.dart' show networks;
import '../../sms.dart' show Person;
import '../../voice/voice.dart';
import '../common/boned.dart';
import '../common/common.dart';
import '../chat/flat_line.dart';
import '../chat/message_emoji.dart';
import '../people/me.dart' show NetworkMark;
import '../chat/merged_chat_ui.dart' show viaMark;
import '../chat/skeleton.dart';
import '../chat/thread.dart' show LinkedText;

/// The row over a space's chat where its circle has an archive with messages of this space.
class DiscordArchiveBar extends StatefulWidget {
  const DiscordArchiveBar({super.key, required this.channel, this.circles, this.reader});
  final VoiceChannel channel;

  /// A test's own; the app's where null.
  final Circles? circles;
  final ArchiveReader? reader;

  @override
  State<DiscordArchiveBar> createState() => _DiscordArchiveBarState();
}

class _DiscordArchiveBarState extends State<DiscordArchiveBar> {
  ArchiveReader? _reader;
  int? _count;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(DiscordArchiveBar old) {
    super.didUpdateWidget(old);
    if (old.channel.seed != widget.channel.seed || old.reader != widget.reader) _read();
  }

  void _read() {
    final seed = widget.channel.seed;
    final circle = widget.channel.circle == null ? null : (widget.circles ?? Circles.instance).circleOf(widget.channel);
    final r = widget.reader ?? (circle == null ? null : archiveReaderOf(circle));
    _reader = r;
    _count = r?.loaded == null ? null : r!.loaded!.spaces[seed]?.count ?? 0;
    if (r == null || r.loaded != null) return;
    void finish(int count) {
      if (mounted && _reader == r && widget.channel.seed == seed) setState(() => _count = count);
    }
    unawaited(r.index().then((ix) => finish(ix?.spaces[seed]?.count ?? 0), onError: (_) => finish(0)));
  }

  @override
  Widget build(BuildContext context) {
    final r = _reader;
    if (r == null || _count == 0) return const SizedBox.shrink();
    final t = context.tokens;
    return bonedWhile(_count == null, label: 'Loading messages…', GlacierPressable(
      key: const ValueKey('discord-archive-bar'),
      onPressed: () => push<void>(context, (_) => DiscordArchiveView(reader: r, seed: widget.channel.seed, name: widget.channel.name, rules: _rules())),
      builder: (context, state) => Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: t.color('app-rule'), width: t.len('glacier-hairline'))),
        ),
        child: insetRow(t, state, vertical: t.space(2), child: Row(children: [
          NetworkMark(networks.first, size: 16),
          SizedBox(width: t.space(2)),
          Expanded(child: Text('Earlier, from Discord'.t, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink')))),
          SizedBox(width: t.space(2)),
          Text('{n} messages'.tf({'n': _count ?? 100}), style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
          SizedBox(width: t.space(1)),
          AppIcon(Lucide.chevronRight, size: 16),
        ])),
      ),
    ));
  }

  AutomodRules _rules() {
    final circles = widget.circles ?? Circles.instance;
    final c = circles.circleOf(widget.channel);
    return c == null ? AutomodRules.defaults : circles.automodOf(c);
  }
}

/// The archive of one space, read-only.
class DiscordArchiveView extends StatefulWidget {
  const DiscordArchiveView({super.key, required this.reader, required this.seed, required this.name, this.rules = AutomodRules.defaults});
  final ArchiveReader reader;
  final String seed;
  final String name;

  /// The circle's automod: what it would hold or block is not shown.
  final AutomodRules rules;

  @override
  State<DiscordArchiveView> createState() => _DiscordArchiveViewState();
}

class _DiscordArchiveViewState extends State<DiscordArchiveView> {
  /// Newest first, matching the reverse list. Adding a page usually just
  /// appends to this list and never copies all the messages during build.
  final List<ArchivedMessage> _shown = [];
  int _pages = 0, _hidden = 0;
  bool _loading = false;
  String? _error;
  ArchiveIndex? _index;
  final Map<String, Future<Uint8List>> _bytes = {};

  @override
  void initState() {
    super.initState();
    unawaited(_more());
  }

  bool get _hasMore => core.copyArchiveMore(index: _index != null, pages: _pages, chunks: _index == null ? 0 : widget.reader.chunksOf(widget.seed));

  Future<void> _more() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _index = await widget.reader.index();
      if (!mounted) return;
      final got = await widget.reader.page(widget.seed, _pages);
      if (!mounted) return;
      final added = core.copyArchiveAdd(_shown.lastOrNull?.at, [
        for (final m in got) (at: m.at, allow: automodCheck(m.automodText, widget.rules).action == AutomodAction.allow),
      ]);
      setState(() {
        _pages++;
        _hidden += added.hidden;
        _shown.addAll(added.keep.map((i) => got[i]));
        if (added.reorder) {
          final sorted = core.copyArchiveOrder([for (final m in _shown) m.at]).map((i) => _shown[i]).toList();
          _shown..clear()..addAll(sorted);
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = e is UnsupportedError ? (e.message ?? '$e') : '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<Uint8List> _get(SpaceFile f) => _bytes[f.id] ??= widget.reader.files.get(widget.reader.store, f);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ix = _index;
    final space = ix?.spaces[widget.seed];
    final firstLoad = _loading && _pages == 0;
    final padding = EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2));
    return GhostPage(
      title: '#${widget.name}',
      subtitle: 'From Discord'.t,
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        bonedWhile(firstLoad && ix == null, Container(
          padding: EdgeInsets.all(t.space(3)),
          color: t.color('app-ink').withValues(alpha: 0.04),
          child: Row(children: [
            NetworkMark(networks.first, size: 18),
            SizedBox(width: t.space(2)),
            Expanded(
              child: Text(
                [
                  'Read-only: these came from #{channel} on {server}.'.tf({'channel': space?.channel ?? widget.name, 'server': ix?.server ?? 'Discord'}),
                  if ((space?.topic ?? '').isNotEmpty) space!.topic,
                  if (_hidden > 0) '{n} hidden by the automod'.tf({'n': _hidden}),
                ].join('\n'),
                key: const ValueKey('discord-archive-head'),
                style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')),
              ),
            ),
          ]),
        )),
        if (_error != null) Padding(padding: EdgeInsets.all(t.space(4)), child: Text(_error!, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')))),
        Expanded(
          child: firstLoad ? SkeletonChat.lines(label: 'Loading messages…', padding: padding) : ListView.builder(
            reverse: true,
            padding: padding,
            itemCount: _shown.length + 1,
            itemBuilder: (context, i) {
              if (i == _shown.length) return _top(context);
              final m = _shown[i];
              final before = i + 1 < _shown.length ? _shown[i + 1] : null;
              final at = DateTime.fromMillisecondsSinceEpoch(m.at);
              final newDay = before == null || !_sameDay(before.at, m.at);
              final first = newDay || before.from != m.from || FlatLine.apart(at, DateTime.fromMillisecondsSinceEpoch(before.at));
              final line = _line(context, m, first);
              return newDay ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [DayTurn(dayHeading(at)), line]) : line;
            },
          ),
        ),
      ]),
    );
  }

  Widget _top(BuildContext context) {
    final t = context.tokens;
    if (_loading) return const SkeletonChat.lines(label: 'Loading earlier messages…', shrink: true, most: 3);
    if (!_hasMore) {
      return Padding(
        padding: EdgeInsets.all(t.space(4)),
        child: Center(child: Text('The start of what came from Discord'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))),
      );
    }
    return Center(
      child: GlacierPressable(
        key: const ValueKey('discord-archive-more'),
        onPressed: () => unawaited(_more()),
        builder: (context, state) => Padding(
          padding: EdgeInsets.all(t.space(4)),
          child: Text('Show earlier messages'.t, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-accent'))
              .copyWith(decoration: state.focused ? TextDecoration.underline : null)),
        ),
      ),
    );
  }

  static bool _sameDay(int a, int b) {
    final x = DateTime.fromMillisecondsSinceEpoch(a), y = DateTime.fromMillisecondsSinceEpoch(b);
    return x.year == y.year && x.month == y.month && x.day == y.day;
  }

  Widget _line(BuildContext context, ArchivedMessage m, bool first) {
    final t = context.tokens;
    final who = _index?.people[m.from];
    final name = (who?.name ?? '').isNotEmpty ? who!.name : (who?.handle ?? 'Someone'.t);
    final style = pageText(t, t.fontSize('md'), color: t.color('app-ink'));
    final after = <InlineSpan>[if (m.edited != null) editedMark(style, t.color('app-ink'))];
    return FlatLine(
      key: ValueKey('discord-archive-${m.id}'),
      name: name,
      at: DateTime.fromMillisecondsSinceEpoch(m.at),
      first: first,
      face: (size) => _Face(person: who, name: name, size: size, get: _get),
      badge: (_) => viaMark(context, 'discord', label: 'From Discord'.t),
      reactions: [for (final r in m.reactions) (emoji: r.emoji, count: r.count, mine: false)],
      body: (context, maxWidth) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (m.thread != null)
          Text('In the thread {name}'.tf({'name': m.thread!}), style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
        if (m.reply != null)
          FlatQuote(
            who: m.reply!.name.isNotEmpty ? m.reply!.name : (_index?.people[m.reply!.from]?.name ?? ''),
            text: m.reply!.text,
            ink: t.color('app-ink'),
          ),
        if (m.text.isNotEmpty)
          (m.files.isEmpty ? largeMessageEmoji(context, m.text, after: after) : null) ??
              LinkedText(m.text, ink: t.color('app-ink'), style: style, after: after),
        for (final f in m.files) _file(context, f, maxWidth),
        if (m.pinned)
          Row(mainAxisSize: MainAxisSize.min, children: [
            AppIcon(Lucide.pin, size: 12),
            SizedBox(width: t.space(1)),
            Text('Pinned in Discord'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          ]),
      ]),
    );
  }

  Widget _file(BuildContext context, ArchivedFile f, double maxWidth) {
    final t = context.tokens;
    final kept = f.file;
    if (kept != null && f.picture) {
      final size = applyBoxFit(BoxFit.scaleDown,
        f.width > 0 && f.height > 0 ? Size(f.width.toDouble(), f.height.toDouble()) : const Size(200, 120),
        Size(maxWidth.clamp(0, 360), 320)).destination;
      Widget unavailable() => Center(child: Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis));
      return Padding(
        padding: EdgeInsets.only(top: t.space(1)),
        child: SizedBox.fromSize(
          size: size,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(t.radius('md')),
            child: FutureBuilder<Uint8List>(
              key: ValueKey(kept.id),
              future: _get(kept),
              builder: (context, s) => s.hasData
                  ? Image.memory(s.data!, fit: BoxFit.contain, semanticLabel: f.name, cacheWidth: fillDecodeWidth(context, size.width),
                      frameBuilder: SkeletonPicture.frame, errorBuilder: (_, _, _) => unavailable())
                  : s.hasError ? unavailable() : const SkeletonPicture(),
            ),
          ),
        ),
      );
    }
    final size = f.size > 0 ? ' · ${fileSizeWords(f.size)}' : '';
    return Padding(
      padding: EdgeInsets.only(top: t.space(1)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        AppIcon(f.picture ? Lucide.image : Lucide.file, size: 16),
        SizedBox(width: t.space(1)),
        Flexible(child: Text('${f.name}$size', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')))),
        if (kept == null) ...[SizedBox(width: t.space(1)), Text('(not brought over)'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))],
      ]),
    );
  }
}

/// A writer's face: their Discord picture where it was brought over, else their initials.
class _Face extends StatelessWidget {
  const _Face({required this.person, required this.name, required this.size, required this.get});
  final ArchivedPerson? person;
  final String name;
  final double size;
  final Future<Uint8List> Function(SpaceFile f) get;

  @override
  Widget build(BuildContext context) {
    final letters = Avatar(people: [Person(address: 'discord:${person?.id ?? name}', name: name)], size: size, presence: false);
    final f = person?.face;
    if (f == null) return letters;
    return SizedBox.square(dimension: size, child: ClipOval(child: FutureBuilder<Uint8List>(
      key: ValueKey(f.id),
      future: get(f),
      builder: (context, s) => s.hasData
          ? Image.memory(s.data!, fit: BoxFit.cover, cacheWidth: faceDecodeWidth(context, size),
              frameBuilder: SkeletonPicture.frame, errorBuilder: (_, _, _) => letters)
          : s.hasError ? letters : const SkeletonPicture(),
    )));
  }
}

/// A file's size as people read it.
String fileSizeWords(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1 << 20) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1 << 30) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
  return '${(bytes / (1 << 30)).toStringAsFixed(1)} GB';
}
