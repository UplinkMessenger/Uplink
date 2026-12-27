part of 'tldr_dashboard.dart';

/// The day as a front page: its largest story over its own picture, and the next ones in columns under it
/// (lib/tldr/front_page.dart says which). Any size, from a corner of the board to all of it.
class _FrontPage extends StatefulWidget {
  const _FrontPage({required this.cards, required this.day, required this.options, required this.still});
  final List<TldrCard> cards;
  final TldrDay day;
  final TldrOptions options;

  /// Being arranged: it stands as it is.
  final bool still;

  @override
  State<_FrontPage> createState() => _FrontPageState();
}

class _FrontPageState extends State<_FrontPage> with SingleTickerProviderStateMixin {
  late final _in = AnimationController(vsync: this);
  String? _lead;

  /// The day is still being read, and the one that comes in first is not what leads it: the page waits for the rest,
  /// but not for long.
  Timer? _wait;
  bool _waited = false;

  /// The page opening: the picture from its side, then the words, then what is under them.
  void _open() {
    final time = Pace.time(context, 1500);
    if (widget.still || time == Duration.zero) {
      _in.value = 1;
    } else {
      _in
        ..duration = time
        ..forward(from: 0);
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (Boned.within(context)) return const Bone(height: double.infinity);
    final stories = frontPage(widget.cards, widget.day.summaryOf, widget.day.now, lead: _lead);
    if (stories.isEmpty) return _Panel(id: TldrWidget.frontPage, child: _Quiet(icon: TldrWidget.frontPage.icon, words: 'No matching messages'.t));
    final lead = stories.first;
    if (core.panelStoryDelay(widget.day.reading, _waited) case final delay?) {
      _wait ??= Timer(Duration(milliseconds: delay), () => setState(() => _waited = true));
    } else if (_lead != lead.card.key) {
      // The first there is, or another that leads now: the page opens on it.
      _lead = lead.card.key;
      _open();
    }
    final text = MediaQuery.textScalerOf(context);
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth, tall = box.maxHeight, pad = wide < 420 ? 16.0 : 24.0, across = wide - pad * 2, foot = pad * .7;
      const gap = 26.0;
      final rest = stories.skip(1).toList();
      // The next stories stand in columns where there is the width for them, and in a list under a tall narrow page.
      final row = text.scale(108), one = text.scale(70);
      final columns = tall >= row + 200 && across >= 460 ? math.min(math.min(4, rest.length), ((across + gap) / (text.scale(200) + gap)).floor()) : 0;
      final listed = columns > 0 || tall < one + 280 ? 0 : math.min(math.min(4, rest.length), ((tall - 280) / one).floor());
      final under = columns > 0 ? row + foot : listed > 0 ? listed * one + foot : 0.0;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(height: tall - under, child: _FrontLead(
          key: ValueKey('tldr-front-lead-${lead.card.key}'), story: lead, day: widget.day, options: widget.options, opened: _in, pad: pad, wide: wide, tall: tall - under,
        )),
        if (columns > 0)
          SizedBox(height: row, child: Padding(padding: EdgeInsets.symmetric(horizontal: pad), child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, s) in rest.take(columns).indexed) ...[
              if (i > 0) const SizedBox(width: gap),
              Expanded(child: _FrontStory(key: ValueKey('tldr-front-${s.card.key}'), story: s, opened: _in, from: .4 + i * .06)),
            ],
          ])))
        else
          for (final (i, s) in rest.take(listed).indexed)
            Padding(padding: EdgeInsets.symmetric(horizontal: pad), child: SizedBox(height: one, child: _FrontStory(key: ValueKey('tldr-front-${s.card.key}'), story: s, opened: _in, from: .4 + i * .06, short: true))),
      ]);
    });
  }
}

/// [child] coming up into its place in its own part of the page's opening, [from] to a little after.
class _FrontRise extends StatelessWidget {
  const _FrontRise({required this.opened, required this.from, required this.child});
  final Animation<double> opened;
  final double from;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: opened, child: child, builder: (context, child) {
    final v = Pace.arrive.transform(((opened.value - from) / .4).clamp(0.0, 1.0));
    return Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 12 * (1 - v)), child: child));
  });
}

/// The lead: the picture lost in the page under the words, the day over them, and whose story it is.
class _FrontLead extends StatelessWidget {
  const _FrontLead({super.key, required this.story, required this.day, required this.options, required this.opened, required this.pad, required this.wide, required this.tall});
  final FrontStory story;
  final TldrDay day;
  final TldrOptions options;
  final Animation<double> opened;
  final double pad, wide, tall;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, text = MediaQuery.textScalerOf(context), ink = t.color('app-ink');
    final ground = options.tone == WidgetTone.auto ? t.color('app-paper-2') : Color.alphaBlend(options.ink(t).withValues(alpha: .075), t.color('app-paper-2'));
    final narrow = wide < 560, across = wide - pad * 2;
    final small = pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'));
    final body = pageText(t, t.fontSize('md'), height: 1.45, color: t.color('app-ink-2'));
    // What there is room for over and under the headline, the headline first.
    final dated = tall >= text.scale(150), told = story.line.isNotEmpty && tall >= text.scale(250);
    final said = text.scale(t.fontSize('md') * 1.45 * 2 + 12), foot = text.scale(26) + 14;
    final room = tall - pad * 2 - foot - (dated ? text.scale(24) : 0) - (told ? said : 0);
    final measure = narrow ? across : across * .8;
    final (size, lines) = _headline(context, story.headline, measure, math.max(text.scale(24), narrow ? math.min(room, tall * .5) : room));
    final heading = _style(t, size, ink);
    return GlacierPressable(
      onPressed: () => openTldrCard(context, story.card),
      semanticLabel: [story.headline, if (told) story.line, story.card.title].join('. '),
      excludeSemantics: true,
      builder: (context, state) => Stack(fit: StackFit.expand, children: [
        PositionedDirectional(end: 0, top: 0, bottom: 0, start: narrow ? 0 : wide * .26, child: _FrontPicture(story: story, opened: opened, narrow: narrow, wide: narrow ? wide : wide * .74)),
        // The page itself, up under the words: they read the same whatever the picture is.
        DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter,
          colors: [ground.withValues(alpha: narrow ? .96 : .82), ground.withValues(alpha: narrow ? .8 : .5), ground.withValues(alpha: 0)], stops: const [0, .42, .86]))),
        Padding(padding: EdgeInsets.all(pad), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (dated)
            _FrontRise(opened: opened, from: .05, child: Row(children: [
              if (options.tone != WidgetTone.auto) ...[Container(width: 14, height: 3, color: options.ink(t)), const SizedBox(width: 8)],
              Flexible(child: Text(options.title.isEmpty ? longDay(day.now) : options.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: small.copyWith(color: ink, fontWeight: FontWeight.w600))),
            ])),
          const Spacer(),
          for (final (i, words) in lines.indexed)
            ClipRect(child: AnimatedBuilder(
              animation: opened,
              child: Text(words, maxLines: 1, softWrap: false, overflow: i == lines.length - 1 ? TextOverflow.ellipsis : TextOverflow.visible, style: heading),
              builder: (context, child) => FractionalTranslation(translation: Offset(0, 1.05 * (1 - Pace.arrive.transform(((opened.value - .12 - i * .07) / .44).clamp(0.0, 1.0)))), child: child),
            )),
          if (told) ...[
            const SizedBox(height: 12),
            _FrontRise(opened: opened, from: .36, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: narrow ? across : across * .56), child: Text(story.line, maxLines: 2, overflow: TextOverflow.ellipsis, style: body))),
          ],
          const SizedBox(height: 14),
          _FrontRise(opened: opened, from: .44, child: SizedBox(height: text.scale(26), child: _FrontBy(story: story, size: 24, style: small))),
        ])),
      ]),
    );
  }

  static TextStyle _style(Tokens t, double size, Color ink) => pageText(t, size, weight: 'bold', tracking: -size * .028, height: 1.1, color: ink);

  /// The largest [words] can be in three lines of [wide] and no more than [tall], and those lines.
  static (double, List<String>) _headline(BuildContext context, String words, double wide, double tall) {
    final t = context.tokens, text = MediaQuery.textScalerOf(context), way = Directionality.of(context);
    const sizes = [60.0, 52.0, 46.0, 40.0, 35.0, 31.0, 27.0, 24.0, 21.0, 18.0];
    // The last size always produces a headline, truncating if necessary.
    for (var index = 0; ; index++) {
      final size = sizes[index], smallest = index == sizes.length - 1;
      if (!smallest && size > wide * .1 && size > 24) continue;
      final painter = TextPainter(text: TextSpan(text: words, style: _style(t, size, t.color('app-ink'))), textDirection: way, textScaler: text)..layout(maxWidth: wide);
      final lines = painter.computeLineMetrics().length, fits = lines <= 3 && painter.height <= tall && painter.minIntrinsicWidth <= wide;
      if (!fits && !smallest) {
        painter.dispose();
        continue;
      }
      if (fits && lines > 1) {
        // Its lines as even as they go, so that no word is left alone in the last.
        var least = wide / lines, most = wide;
        for (var i = 0; i < 6; i++) {
          final half = (least + most) / 2;
          painter.layout(maxWidth: half);
          painter.computeLineMetrics().length > lines || painter.minIntrinsicWidth > half ? least = half : most = half;
        }
        painter.layout(maxWidth: most);
      }
      // At its smallest it is cut short: as many lines as there is room for.
      final most = fits ? lines : math.max(1, math.min(3, (tall / painter.preferredLineHeight).floor()));
      final out = <String>[];
      var at = 0;
      while (at < words.length && out.length < most) {
        final line = painter.getLineBoundary(TextPosition(offset: at));
        final end = out.length == most - 1 || line.end <= at ? words.length : line.end;
        out.add(words.substring(at, end).trim());
        at = end;
      }
      painter.dispose();
      return (size, out);
    }
  }
}

/// Whose story it is: the faces, who said it where the headline is their words, and when.
class _FrontBy extends StatelessWidget {
  const _FrontBy({required this.story, required this.size, required this.style});
  final FrontStory story;
  final double size;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final c = story.card, who = story.by?.who ?? '';
    return Row(children: [
      _Face(card: c, size: size),
      SizedBox(width: size * .4),
      Flexible(child: Text([if (who.isNotEmpty && who != c.title) who, c.title].join('  ·  '), maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
      Text('  ·  ${listWhen(story.by?.at ?? c.last)}', maxLines: 1, style: style),
    ]);
  }
}

/// One of the next stories: under a rule of its own, or in a line or two in a list ([short]).
class _FrontStory extends StatelessWidget {
  const _FrontStory({super.key, required this.story, required this.opened, required this.from, this.short = false});
  final FrontStory story;
  final Animation<double> opened;
  final double from;
  final bool short;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, ink = t.color('app-ink');
    final by = _FrontBy(story: story, size: 18, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')));
    return GlacierPressable(
      onPressed: () => openTldrCard(context, story.card),
      semanticLabel: '${story.headline}. ${story.card.title}',
      excludeSemantics: true,
      builder: (context, state) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AnimatedBuilder(animation: opened, builder: (context, _) => Align(alignment: AlignmentDirectional.centerStart, child: FractionallySizedBox(
          widthFactor: Pace.arrive.transform(((opened.value - from) / .45).clamp(0.0, 1.0)),
          child: Container(height: 1, color: ink.withValues(alpha: short ? .14 : .3)),
        ))),
        SizedBox(height: short ? 8 : 12),
        Expanded(child: _FrontRise(opened: opened, from: from + .1, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Flexible(child: LayoutBuilder(builder: (context, box) {
            final style = pageText(t, short ? t.fontSize('md') : 17, weight: 'semibold', tracking: -.25, height: 1.24, color: ink);
            final line = MediaQuery.textScalerOf(context).scale(style.fontSize!) * 1.24;
            return Text(story.headline, maxLines: math.max(1, math.min(short ? 1 : 3, (box.maxHeight / line).floor())), overflow: TextOverflow.ellipsis, style: style);
          })),
          SizedBox(height: short ? 4 : 8),
          by,
        ]))),
      ]),
    );
  }
}

/// The lead's picture: the newest photo in it, or where there is none the light of the people in it
/// (lib/ui/people/person_light.dart). It opens from its side, and is lost in the page toward the words.
class _FrontPicture extends StatefulWidget {
  const _FrontPicture({required this.story, required this.opened, required this.narrow, required this.wide});
  final FrontStory story;
  final Animation<double> opened;
  final bool narrow;
  final double wide;

  @override
  State<_FrontPicture> createState() => _FrontPictureState();
}

class _FrontPictureState extends State<_FrontPicture> {
  Future<Uint8List?>? _part;

  @override
  void didUpdateWidget(_FrontPicture old) {
    super.didUpdateWidget(old);
    if (old.story.picture?.part != widget.story.picture?.part) _part = null;
  }

  /// The light of whoever it is with, where nobody sent a picture.
  Widget _light(BuildContext context) {
    final c = widget.story.card;
    Widget lit(BuildContext context, PersonLight light) => light.wash == null ? const SizedBox.expand() : Opacity(opacity: .72, child: RawImage(image: light.wash, fit: BoxFit.cover, width: double.infinity, height: double.infinity, filterQuality: FilterQuality.medium));
    if (isDialup(context)) return const SizedBox.expand();
    if (c.circle case final circle?) return LitBy(picture: circle.banner ?? circle.picture, builder: lit);
    final who = c.people.firstOrNull;
    return who == null ? const SizedBox.expand() : LitByPerson(person: who, builder: lit);
  }

  Widget _image(BuildContext context, ImageProvider source, {bool soft = false}) {
    final across = (widget.wide * MediaQuery.devicePixelRatioOf(context)).round().clamp(320, 1600);
    final image = Image(
      image: soft ? source : fittedPicture(source, across), fit: BoxFit.cover, alignment: const Alignment(0, -.2), filterQuality: FilterQuality.medium, gaplessPlayback: true,
      width: double.infinity, height: double.infinity, errorBuilder: (context, _, _) => _light(context),
      frameBuilder: (context, child, frame, now) => now ? child : Stack(fit: StackFit.expand, children: [
        _light(context),
        AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: Pace.time(context, Pace.large), child: child),
      ]),
    );
    // Only its small picture is here: too few dots to be put up this large sharp, so it is a colour of the day.
    return soft ? ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: 7, sigmaY: 7, tileMode: TileMode.clamp), child: image) : image;
  }

  Widget _picture(BuildContext context) {
    final a = widget.story.picture;
    if (a == null) return _light(context);
    if (a.file case final f?) {
      final here = FilesStore.instance.cachedSeen(f);
      if (localPictureSource(here) case final source?) return _image(context, source);
    }
    if (a.path case final path? when path.isNotEmpty) return _image(context, FileImage(File(path)));
    if (a.part case final id?) {
      return FutureBuilder<Uint8List?>(
        key: ValueKey(id),
        future: _part ??= Sms.instance.part(id),
        builder: (context, snap) => snap.data == null || snap.data!.isEmpty ? _light(context) : _image(context, MemoryImage(snap.data!)),
      );
    }
    return a.thumb == null ? _light(context) : _image(context, MemoryImage(a.thumb!), soft: true);
  }

  @override
  Widget build(BuildContext context) {
    final back = Directionality.of(context) == TextDirection.rtl;
    return RepaintBoundary(child: AnimatedBuilder(
      animation: widget.opened,
      child: Builder(builder: _picture),
      builder: (context, child) {
        final open = Curves.easeOutQuart.transform((widget.opened.value / .62).clamp(0.0, 1.0));
        final grown = ClipRect(child: Transform.scale(scale: 1.08 - .08 * open, child: child));
        if (widget.narrow) return Opacity(opacity: open, child: grown);
        return ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (r) {
            double at(double x) => back ? r.width * (1 - x) : r.width * x;
            return ui.Gradient.linear(Offset(at(1 - open), 0), Offset(at(1.72 - open), 0), const [Color(0x00000000), Color(0xff000000)]);
          },
          child: grown,
        );
      },
    ));
  }
}
