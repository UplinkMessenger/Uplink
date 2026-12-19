import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import 'boned.dart';
import 'interaction_motion.dart';
import '../ai/qwen.dart';
import '../ai/summary_sync.dart';
import '../app_state.dart';
import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../backgrounds.dart' show lookCorner;
import '../composer_handoff.dart';
import '../inbox/inbox.dart' show InboxChat;
import '../kit/graphite.dart';
import '../kit/semantic_colors.dart';
import '../kit/settings_type.dart';
import '../l10n/words.dart';
import '../sms.dart' show Conversation, Person;
import '../summaries.dart';
import '../tldr.dart';
import '../voice/voice.dart' show VoiceChannel;
import 'circles/circle_face.dart' show spaceKindIcon;
import 'circles/circle_screen.dart' show CircleRowFace;
import 'common.dart' show MenuTarget, showChoices, Choice, Avatar, IconTap, UnreadBadge, listWhen, messageWhen, toast;
import 'inbox_ui.dart' show inboxMark, openInboxChat;
import 'shell.dart' show AppShell;
import 'followed_topics.dart';

part 'tldr_week_view.dart';

/// The idle conversation pane shows TL;DR until the person switches back to the logo.
const tldrChoice = 'tldr_dashboard';

bool tldrChosen(AppState app) => app.flag(tldrChoice);

/// The pane while nothing is open in it: the dashboard where it is turned on, else [nothing], the logo and its words.
class TldrPane extends StatelessWidget {
  const TldrPane({super.key, required this.nothing});
  final Widget nothing;

  @override
  Widget build(BuildContext context) {
    final app = AppState.maybeOf(context);
    return app != null && tldrChosen(app) ? const TldrDashboard(key: ValueKey('tldr-dashboard')) : nothing;
  }
}

/// "Enable TL;DR Dashboard", under the logo's words and at the dashboard's top. [ink]: its words' colour where the
/// page has its own (Dial-Up's window ink).
class TldrSwitch extends StatelessWidget {
  const TldrSwitch({super.key, this.ink, this.compact = false});
  final bool compact;
  final Color? ink;

  @override
  Widget build(BuildContext context) {
    final app = AppState.maybeOf(context);
    if (app == null) return const SizedBox.shrink();
    final t = context.tokens;
    return GlacierSwitch(
      key: const ValueKey('tldr-switch'),
      checked: tldrChosen(app),
      onCheckedChange: (on) => app.setFlag(tldrChoice, on),
      size: compact ? GlacierSwitchSize.sm : GlacierSwitchSize.md,
      ariaLabel: 'Enable TL;DR Dashboard'.t,
      label: compact ? null : Tr('Enable TL;DR Dashboard', style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink ?? t.color('app-ink-2'))),
    );
  }
}

/// The dashboard itself: the day read ([TldrDay]) while it is shown, and let go with it.
class TldrDashboard extends StatefulWidget {
  const TldrDashboard({super.key, this.clock});

  /// Now, for a test; the device's clock where null.
  final DateTime Function()? clock;

  @override
  State<TldrDashboard> createState() => _TldrDashboardState();
}

class _TldrDashboardState extends State<TldrDashboard> {
  TldrDay? _day;
  TldrWeek? _week;

  // Keep the scan with the dashboard. Closing its inspector leaves the day's
  // filters, selection, drafts and scroll position in place.
  Future<void> _showWeek() async {
    final initial = _week == null;
    final week = _week ??= TldrWeek(AppState.of(context), clock: widget.clock);
    if (initial || (!week.running && week.until.isBefore((widget.clock ?? DateTime.now)().subtract(const Duration(days: 1))))) {
      unawaited(week.scan());
    }
    final card = await showGeneralDialog<TldrCard>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close'.t,
      barrierColor: context.tokens.sheetScrim,
      transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
      pageBuilder: (dialog, _, _) {
        final t = dialog.tokens;
        final size = MediaQuery.sizeOf(dialog);
        return SafeArea(minimum: EdgeInsets.all(size.width < 600 ? 8 : 32), child: Center(
          child: Container(
            key: const ValueKey('week-inspector'),
            clipBehavior: Clip.antiAlias,
            constraints: BoxConstraints(maxWidth: 1080, maxHeight: math.min(780, size.height * .91)),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16), border: Border.all(color: t.color('app-rule')), color: t.color('glacier-bg'),
            ),
            child: _WeekView(week: week, back: () => Navigator.of(dialog).pop(), open: (card) => Navigator.of(dialog).pop(card)),
          ),
        ));
      },
    );
    if (mounted && card != null) openTldrCard(context, card);
  }

  TldrKind? _source;
  bool _unreadOnly = false;
  bool _marking = false;
  ({String key, bool missed})? _picked;
  final _spotlight = GlobalKey();
  final _drafts = <String, String>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _day ??= TldrDay(app: AppState.of(context), clock: widget.clock)..start();
    if (Qwen.deviceRunsIt) unawaited(Qwen.instance.look());
  }

  @override
  void dispose() {
    _day?.dispose();
    _week?.dispose();
    super.dispose();
  }

  void _pick(TldrCard card, {bool reveal = false}) {
    setState(() => _picked = (key: card.key, missed: card.missed));
    if (reveal) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _spotlight.currentContext;
        if (target == null) return;
        Scrollable.ensureVisible(target,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
            duration: MediaQuery.disableAnimationsOf(target) ? Duration.zero : const Duration(milliseconds: 220),
            curve: Curves.easeOut);
      });
    }
  }

  Future<void> _mark(List<TldrCard> cards, TldrCard? selected, List<TldrCard> unread) async {
    if (_marking) return;
    final picked = _picked;
    final source = _source;
    setState(() => _marking = true);
    final ok = await _day!.markRead(cards);
    if (!mounted) return;
    setState(() {
      _marking = false;
      if (_source != source || _picked != picked || !cards.contains(selected)) return;
      if (ok && cards.length == 1 && unread.length > 1) {
        final next = unread[(unread.indexOf(cards.single) + 1) % unread.length];
        _picked = (key: next.key, missed: true);
      } else {
        _picked = null;
      }
    });
    if (!ok) toast(context, 'Couldn’t mark all selected conversations as read.'.t, tone: GlacierToastTone.danger);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final day = _day!;
    return ColoredBox(
      color: t.color('glacier-bg'),
      child: LayoutBuilder(builder: (context, box) {
        final pad = (box.maxWidth * .032).clamp(16.0, 32.0);
        // The safe area must change immediately. Only the optional
        // progress card should move the list as summaries start and finish.
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: MediaQuery.paddingOf(context).top),
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180),
            alignment: Alignment.topCenter,
            curve: Curves.easeOut,
            child: TldrAiBar(day: day, pad: pad),
          ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: SingleChildScrollView(
                key: const ValueKey('tldr-scroll'),
                padding: EdgeInsets.fromLTRB(pad, 20, pad, pad + MediaQuery.paddingOf(context).bottom),
                child: Center(child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1200),
                  child: ListenableBuilder(
                    // The pane stays mounted behind a conversation. Keep its
                    // draft and scroll position, then read the latest cards on return.
                    listenable: TickerMode.valuesOf(context).enabled ? day : Listenable.merge(const []),
                    builder: (context, _) {
                      final loading = day.reading && day.cards.isEmpty;
                      final cards = loading ? [for (var i = 0; i < 6; i++) _standIn(i)] : day.cards;
                      final body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        _Metrics(cards: cards, source: _source, onChanged: (value) => setState(() {
                          _source = value;
                          _picked = null;
                        })),
                        const SizedBox(height: 16),
                        if (cards.isEmpty)
                          const _Empty()
                        else
                          _panels(context, cards, box.maxHeight),
                        if (day.reading && !loading)
                          Tr('Reading the last day…', key: const ValueKey('tldr-reading'), style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                      ]);
                      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        _Head(cards: day.cards, loading: loading, week: _showWeek,
                          retry: day.thought && day.cards.isNotEmpty && Summaries.chosen(day.app) ? day.resummarize : null),
                        const FollowedTopicStrip(),
                        const SizedBox(height: 16),
                        if (loading)
                          Boned(key: const ValueKey('tldr-reading'), label: 'Reading the last day…', child: body)
                        else
                          body,
                      ]);
                    },
                  ),
                )),
              ),
            ),
          ),
        ]);
      }),
    );
  }

  Widget _panels(BuildContext context, List<TldrCard> cards, double height) {
    final day = _day!;
    final t = context.tokens;
    final scope = cards.where((c) => _source == null || c.kind == _source).toList();
    final unread = scope.where((c) => c.missed).toList();
    final visible = _unreadOnly ? unread : scope;
    // A preview stays on the same conversation when arrivals or summaries reorder the list.
    final selected = visible.where((c) => c.key == _picked?.key && c.missed == _picked?.missed).firstOrNull ?? unread.firstOrNull;
    final queue = selected?.missed == false ? scope.where((c) => !c.missed).toList() : unread;
    void mark(List<TldrCard> items) => unawaited(_mark(items, selected, unread));
    void browse() => setState(() {
      _unreadOnly = false;
      if (_source != null) {
        _source = null;
        _picked = null;
      } else if (scope.isNotEmpty) {
        _picked = (key: scope.first.key, missed: scope.first.missed);
      }
    });

    final deck = _Deck(
      key: _spotlight,
      selected: selected,
      queue: queue,
      onPick: _pick,
      onBrowse: browse,
      filtered: _source != null,
      feature: selected == null ? null : _Feature(
        key: ValueKey('tldr-spotlight-${selected.key}'),
        card: selected,
        summary: day.summaryOf(selected),
        replies: day.repliesOf(selected),
        onMark: _marking ? null : () => mark([selected]),
        draft: _drafts[selected.replyKey],
        onDraft: (value) {
          setState(() {
            if (value == null) {
              _drafts.remove(selected.replyKey);
            } else {
              _picked = (key: selected.key, missed: selected.missed);
              _drafts[selected.replyKey] = value;
            }
          });
        },
      ),
    );
    return LayoutBuilder(builder: (context, box) {
      final split = box.maxWidth >= 670;
      Widget row(TldrCard c, int index) => TldrCardView(
            key: ValueKey(c.key),
            card: c,
            index: index,
            selected: c == selected,
            summary: day.summaryOf(c),
            draft: _drafts[c.replyKey],
            onPick: () => _pick(c, reveal: true),
            onContinue: () {
              openTldrCard(context, c, write: _drafts[c.replyKey]?.trim());
              setState(() => _drafts.remove(c.replyKey));
            },
            onMark: _marking ? null : () => mark([c]),
          );
      Widget group(String label, Iterable<TldrCard> cards) => Semantics(
        container: true, explicitChildNodes: true, label: label,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, card) in cards.indexed) row(card, i)]),
      );
      final list = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (unread.isNotEmpty) group('Missed'.t, unread),
        if (visible.length > unread.length) group('Also in the last 24 hours'.t, visible.skip(unread.length)),
        if (visible.isEmpty)
          Padding(
            padding: EdgeInsets.all(t.space(5)),
            child: Center(child: Tr('Nothing missed', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')))),
          ),
      ]);
      final inbox = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Filters(
          all: scope.length, unread: unread.length, unreadOnly: _unreadOnly,
          onChanged: (value) => setState(() {
            _unreadOnly = value;
            if (value && selected?.missed == false) _picked = null;
          }),
          onMark: _marking ? null : () => mark(unread),
        ),
        SizedBox(height: t.space(3)),
        if (split)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: math.max(440, height - 260)),
            child: SingleChildScrollView(primary: false, key: ValueKey('tldr-inbox-$_source-$_unreadOnly'), child: list),
          )
        else
          list,
        if (visible.isNotEmpty)
          Padding(
            padding: EdgeInsetsDirectional.only(start: t.space(3), top: t.space(3)),
            child: Row(children: [
              AppIcon(Lucide.shieldCheck, size: 14, wash: false, color: t.color('app-ink-3')),
              SizedBox(width: t.space(1)),
              Flexible(child: Text(!visible.any((c) => day.summaryOf(c) != null) ? 'Showing the latest messages'.t
                  : SummarySync.instance.sending || SummarySync.instance.hasReceived ? 'Summaries from your devices'.t : 'Summaries stay on this device'.t,
                  style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))),
            ]),
          ),
      ]);
      final gap = (box.maxWidth * .032).clamp(18.0, 34.0);
      if (!split) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [deck, SizedBox(height: gap), inbox]);
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 48, child: deck),
        SizedBox(width: gap),
        Expanded(flex: 52, child: inbox),
      ]);
    });
  }
}

Color _accent(Tokens t, TldrKind kind) => switch (kind) {
  TldrKind.circle => t.graphite ? t.unreadBlue : t.isDark ? const Color(0xff90acff) : t.unread,
  TldrKind.dm => t.isDark ? const Color(0xff70d9bc) : const Color(0xff087765),
  TldrKind.chat => t.isDark ? const Color(0xffffb36e) : const Color(0xffab500b),
};

// A connected account may supply a count for messages it has not downloaded yet.
int _total(List<TldrCard> cards) => cards.fold(0, (n, c) => n + math.max(c.count, c.unread));
int _missed(List<TldrCard> cards) => cards.fold(0, (n, c) => n + c.unread);
String _messages(int n) => n == 1 ? '1 message'.t : '{n} messages'.tf({'n': n});

class _Head extends StatelessWidget {
  const _Head({required this.cards, required this.loading, required this.week, this.retry});
  final VoidCallback week;
  final VoidCallback? retry;
  final List<TldrCard> cards;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final title = Semantics(header: true, child: Text('TL;DR', style: pageText(t, t.lenOf('1.875rem'), weight: 'bold', tracking: -1.4, color: t.color('app-ink'), height: 1.15)));
    final style = pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'));
    final details = Text.rich(TextSpan(style: style, children: [
      TextSpan(text: 'The last 24 hours'.t),
      if (!loading) ...[
        TextSpan(text: '  ·  ${_messages(_total(cards))}  ·  '),
        TextSpan(text: '{n} missed'.tf({'n': _missed(cards)}), style: style.copyWith(color: _accent(t, TldrKind.circle), fontWeight: FontWeight.w600)),
      ],
    ]));
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 770;
      final actions = Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        _Action(key: const ValueKey('tldr-week'), icon: Lucide.brain, words: 'View summary progress'.t,
          color: _accent(t, TldrKind.circle), onPressed: week),
        if (retry != null) _Action(key: const ValueKey('tldr-retry'), icon: Lucide.refreshCw, words: 'Resummarize'.t,
          iconOnly: true, onPressed: retry),
      ]);
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          title,
          SizedBox(width: t.space(3)),
          if (wide) ...[Expanded(child: details), actions, SizedBox(width: t.space(2))] else const Spacer(),
          if (box.maxWidth >= 260) ...[
            ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * .28), child: Tr('Dashboard', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.color('app-ink-2')))),
            SizedBox(width: t.space(2)),
          ],
          const TldrSwitch(compact: true),
        ]),
        if (!wide) ...[SizedBox(height: t.space(2)), details, actions],
      ]);
    });
  }
}

class _Metrics extends StatelessWidget {
  const _Metrics({required this.cards, required this.source, required this.onChanged});
  final List<TldrCard> cards;
  final TldrKind? source;
  final ValueChanged<TldrKind?> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final rule = BorderSide(color: t.color('app-rule'));
    return LayoutBuilder(builder: (context, box) {
      final compact = box.maxWidth < 540;
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(border: Border(top: rule, bottom: rule)),
        child: Row(children: [
          for (final kind in TldrKind.values) ...[
            if (kind != TldrKind.circle) Container(height: 38, width: 1, color: rule.color),
            Expanded(child: _Metric(
              kind: kind,
              cards: [for (final c in cards) if (c.kind == kind) c],
              compact: compact,
              active: source == kind,
              onPressed: () => onChanged(source == kind ? null : kind),
            )),
          ],
        ]),
      );
    });
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.kind, required this.cards, required this.compact, required this.active, required this.onPressed});
  final TldrKind kind;
  final List<TldrCard> cards;
  final bool compact, active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final (icon, name) = switch (kind) {
      TldrKind.circle => (Lucide.circleDot, 'Circles'.t),
      TldrKind.dm => (Lucide.userRound, 'DMs'.t),
      TldrKind.chat => (Lucide.users, 'Chats'.t),
    };
    final accent = _accent(t, kind);
    final missed = _missed(cards), count = _total(cards);
    final said = '{n} missed'.tf({'n': missed});
    final ring = CustomPaint(
      painter: _Ring(accent, t.color('app-ink').withValues(alpha: .12), count == 0 ? 0 : missed / count),
      child: SizedBox.square(dimension: compact ? 34 : 42, child: Center(child: AppIcon(icon, size: 18, color: accent, wash: false))),
    ).controlMotion(context, ControlEffect.metrics, value: (active, missed, count), order: kind.index, onInsert: true);
    final label = Column(crossAxisAlignment: compact ? CrossAxisAlignment.center : CrossAxisAlignment.start, children: [
      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm') + 1, weight: 'semibold', color: t.color('app-ink'))),
      SizedBox(height: t.space(1)),
      Text.rich(TextSpan(children: [
        TextSpan(text: said, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: accent)),
        TextSpan(text: ' ${'of {n}'.tf({'n': count})}'),
      ]), textAlign: compact ? TextAlign.center : TextAlign.start, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
    ]);
    return GlacierPressable(
      key: ValueKey('tldr-tile-${kind.name}'),
      onPressed: onPressed,
      toggled: active,
      semanticLabel: '$name, $said, ${_messages(count)}',
      builder: (context, state) => Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 2 : t.space(4), vertical: t.space(2)),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(lookCorner(t, '0.75rem')),
          color: active ? accent.withValues(alpha: .12) : state.hovered || state.pressed ? t.color('app-paper-2') : null,
          border: state.focused ? Border.all(color: accent) : null,
        ),
        child: ExcludeSemantics(child: compact
            ? Column(children: [ring, SizedBox(height: t.space(1)), label])
            : Row(children: [
                ring,
                SizedBox(width: t.space(3)),
                Expanded(child: label),
                if (active) AppIcon(Lucide.x, size: 14, color: accent, wash: false),
              ])),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  const _Ring(this.color, this.track, this.fraction);
  final Color color, track;
  final double fraction;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.stroke..strokeWidth = 3..color = track;
    final rect = (Offset.zero & size).deflate(1.5);
    canvas.drawOval(rect, paint);
    canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * fraction, false, paint..color = color);
  }

  @override
  bool shouldRepaint(_Ring old) => color != old.color || track != old.track || fraction != old.fraction;
}

/// The spotlight and its navigation are independent of the read state of the inbox.
class _Deck extends StatelessWidget {
  const _Deck({super.key, required this.selected, required this.queue, required this.onPick, required this.feature, required this.filtered, required this.onBrowse});
  final TldrCard? selected;
  final List<TldrCard> queue;
  final ValueChanged<TldrCard> onPick;
  final Widget? feature;
  final bool filtered;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final card = selected;
    final index = card == null ? -1 : queue.indexOf(card);
    final multiple = queue.length > 1;
    final blue = _accent(t, TldrKind.circle);
    final muted = t.color('app-ink-3');
    final corner = BorderRadius.circular(lookCorner(t, '1.2rem'));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: Row(children: [
          Expanded(child: Semantics(header: true, child: Text(card?.missed == false ? 'Already read'.t : 'Reply queue'.t,
              style: pageText(t, t.lenOf('1.1875rem'), weight: 'semibold', tracking: -.5, color: t.color('app-ink'))))),
          if (card != null) ...[
            if (queue.length <= 5)
              for (final c in queue)
                Container(width: 14, height: 4, margin: const EdgeInsetsDirectional.only(end: 4),
                    decoration: BoxDecoration(color: c == card ? blue : t.controlRule, borderRadius: BorderRadius.circular(4))),
            SizedBox(width: t.space(2)),
            Text('{n} of {total}'.tf({'n': index + 1, 'total': queue.length}), style: pageText(t, t.fontSize('xs'), color: muted)),
          ],
        ]),
      ),
      SizedBox(height: t.space(3)),
      Stack(clipBehavior: Clip.none, children: [
        if (multiple)
          for (final i in [2, 1])
            PositionedDirectional(
              bottom: -6.0 * i, start: 14.0 * i, end: 14.0 * i, height: 54,
              child: DecoratedBox(decoration: BoxDecoration(
                color: t.color(i == 1 ? 'app-paper-3' : 'app-paper-2'),
                border: Border.all(color: t.color('app-rule')),
                borderRadius: corner,
              )),
            ),
        (feature ?? _CaughtUpCard(filtered: filtered, onBrowse: onBrowse)).controlMotion(context, ControlEffect.deck, value: card?.key ?? '', onInsert: card != null),
      ]),
      if (multiple)
        Padding(
          padding: EdgeInsets.only(top: t.space(6)),
          child: _Navigation(queue: queue, index: index, onPick: onPick),
        )
      else if (filtered && card != null)
        Center(child: _Action(icon: Lucide.x, words: 'Show all sources'.t, onPressed: onBrowse)),
    ]);
  }
}

class _CaughtUpCard extends StatelessWidget {
  const _CaughtUpCard({required this.filtered, required this.onBrowse});
  final bool filtered;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final mint = _accent(t, TldrKind.dm);
    return Container(
      key: const ValueKey('tldr-caught-up'),
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: t.space(5), vertical: t.space(8)),
      decoration: BoxDecoration(
        color: t.color('app-paper-2'),
        border: Border.all(color: t.color('app-rule')),
        borderRadius: BorderRadius.circular(lookCorner(t, '1.2rem')),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 48, height: 48,
          decoration: BoxDecoration(shape: BoxShape.circle, color: mint.withValues(alpha: .11)),
          alignment: Alignment.center,
          child: AppIcon(Lucide.checkCheck, size: 26, wash: false, color: mint),
        ),
        SizedBox(height: t.space(4)),
        Tr('You’re all caught up', textAlign: TextAlign.center,
            style: pageText(t, t.lenOf('1.25rem'), weight: 'semibold', tracking: -.5, color: t.color('app-ink'))),
        SizedBox(height: t.space(4)),
        _Pill(
          words: filtered ? 'Show all sources'.t : 'Browse read threads'.t,
          ink: t.color('app-ink-2'), primary: false, onPressed: onBrowse,
        ),
      ]),
    );
  }
}

/// Keep the current avatar in view even with a full day of conversations.
class _Navigation extends StatelessWidget {
  const _Navigation({required this.queue, required this.index, required this.onPick});
  final List<TldrCard> queue;
  final int index;
  final ValueChanged<TldrCard> onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final accent = _accent(t, TldrKind.circle);
    return LayoutBuilder(builder: (context, box) {
      final labels = box.maxWidth >= 380 && MediaQuery.textScalerOf(context).scale(12) <= 14;
      final count = ((box.maxWidth - (labels ? 180 : 90)) ~/ 46).clamp(1, math.min(5, queue.length)).toInt();
      final start = (index - count ~/ 2).clamp(0, queue.length - count);
      Widget step(int delta) => _Action(
        key: ValueKey(delta < 0 ? 'tldr-previous' : 'tldr-next'),
        words: delta < 0 ? 'Previous'.t : 'Next'.t,
        icon: (delta < 0) != rtl ? Lucide.chevronLeft : Lucide.chevronRight,
        iconLast: delta > 0,
        iconOnly: !labels,
        onPressed: () => onPick(queue[(index + delta) % queue.length]),
      );
      return Row(children: [
        step(-1),
        Expanded(child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final card in queue.skip(start).take(count))
            GlacierPressable(
              semanticLabel: card.title,
              selected: queue[index] == card,
              onPressed: () => onPick(card),
              builder: (context, state) => Container(
                width: 42, height: 42, margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(width: 2, color: queue[index] == card || state.focused ? accent : state.hovered ? t.color('app-ink-4') : const Color(0x00000000)),
                ),
                child: ExcludeSemantics(child: Stack(alignment: Alignment.center, children: [
                  _Face(card: card, size: 31),
                  if (card.missed && queue[index] != card)
                    PositionedDirectional(bottom: 0, end: 0, child: Container(width: 9, height: 9, decoration: BoxDecoration(
                        shape: BoxShape.circle, color: accent, border: Border.all(color: t.color('glacier-bg'))))),
                ])),
              ),
            ),
        ])))),
        step(1),
      ]);
    });
  }
}

const _white = Color(0xffffffff);
const _night = Color(0xff0b1321);

/// The panorama is local artwork. Keep the quote legible while the image decodes.
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.kind, required this.child});
  final TldrKind kind;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final sky = kind == TldrKind.circle;
    final radius = BorderRadius.circular(lookCorner(t, '1.2rem'));
    return LayoutBuilder(builder: (context, box) {
      final side = (box.maxWidth * .056).clamp(16.0, 25.0);
      return Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: radius,
          color: sky ? _night : t.color('app-paper-2'),
          border: sky ? null : Border.all(color: t.color('app-rule')),
          gradient: sky ? null : RadialGradient(
            center: Alignment.topCenter, radius: 1,
            colors: [Color.alphaBlend(_accent(t, kind).withValues(alpha: .14), t.color('app-paper-2')), t.color('app-paper-2')],
          ),
          boxShadow: [BoxShadow(color: const Color(0x1408182e), blurRadius: 14, offset: const Offset(0, 5))],
        ),
        child: Stack(children: [
          if (sky) ...[
            Positioned.fill(
              child: FractionallySizedBox(
                heightFactor: .81, alignment: Alignment.topCenter,
                child: Image.asset('assets/art/profile-panorama.webp', fit: BoxFit.cover, alignment: const Alignment(.52, -1), cacheWidth: 960,
                    excludeFromSemantics: true, errorBuilder: (_, _, _) => const SizedBox.shrink()),
              ),
            ),
            const Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
              begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Color(0x80030815), Color(0x00030815), Color(0x77050f1f), Color(0xee091220), _night],
              stops: [0, .18, .34, .57, .81],
            )))),
          ],
          Container(
            width: double.infinity,
            constraints: BoxConstraints(minHeight: box.maxWidth.clamp(370.0, 432.0)),
            // What is in the card stands in by [side]. The buttons at its foot reach out past that by their padding,
            // so the room for it is left to [_Feature].
            padding: EdgeInsets.fromLTRB(side - _Action.pad(t), 18, side - _Action.pad(t), 10),
            child: child,
          ),
        ]),
      );
    });
  }
}

String _line(TldrLine line) => line.who.isEmpty ? line.text : '${line.who}: ${line.text}';

void _cardMenu(BuildContext context, TldrCard card, VoidCallback? mark, VoidCallback? resume) {
  showChoices(context, choices: [
    Choice('Open thread', Lucide.messageSquare, () => openTldrCard(context, card)),
    if (resume != null) Choice('Continue draft', Lucide.penLine, resume),
    if (card.missed && mark != null) Choice('Mark as read', Lucide.checkCheck, mark),
  ]);
}

class _Feature extends StatelessWidget {
  const _Feature({super.key, required this.card, required this.summary, required this.replies, required this.onMark, required this.draft, required this.onDraft});
  final TldrCard card;
  final String? summary, draft;
  final List<String>? replies;
  final VoidCallback? onMark;
  final ValueChanged<String?> onDraft;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = card;
    final sky = c.kind == TldrKind.circle;
    final ink = sky ? _white : t.color('app-ink');
    final secondary = sky ? const Color(0xffe2e7f2) : t.color('app-ink-2');
    final accent = _accent(t, c.kind);
    final lines = c.replyLines;
    final newest = lines.last;
    final detail = summary ?? (lines.length > 1 ? _line(lines[lines.length - 2]) : null);
    final target = c.opens;
    final source = sky && target is VoiceChannel ? '#${target.name}' : c.where;
    final author = [?source, if (c.kind != TldrKind.dm || newest.mine) newest.who].where((s) => s.isNotEmpty).join(' · ');
    final status = c.mentioned ? '@  ${'Mentioned you'.t}' : c.missed ? '{n} unread'.tf({'n': c.unread}) : 'Read'.t;
    final align = sky ? TextAlign.start : TextAlign.center;
    final choices = replies ?? const [];
    final inset = EdgeInsets.symmetric(horizontal: _Action.pad(t));
    void open() {
      final words = draft?.trim();
      openTldrCard(context, c, write: words == null || words.isEmpty ? null : words);
      if (draft != null) onDraft(null);
    }

    return MenuTarget(open: () => _cardMenu(context, c, onMark, draft?.trim().isNotEmpty == true ? open : null), child: _Backdrop(
      kind: c.kind,
      child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: inset, child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Flexible(child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: sky ? const Color(0xc70d172a) : t.color('glacier-bg'),
              border: Border.all(color: ink.withValues(alpha: .12)),
              borderRadius: BorderRadius.circular(t.radius('full')),
            ),
            child: Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: sky ? ink : accent)),
          )),
          Text(listWhen(newest.at), style: pageText(t, t.fontSize('xs'), color: secondary, weight: 'medium')),
        ])),
        if (sky) const SizedBox(height: 70),
        Padding(
          padding: inset.copyWith(top: sky ? 0 : 16),
          child: Column(crossAxisAlignment: sky ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
            if (!sky) ...[_Face(card: c, size: 62), SizedBox(height: t.space(3))],
            Row(mainAxisAlignment: sky ? MainAxisAlignment.start : MainAxisAlignment.center, children: [
              if (sky) ...[_Face(card: c, size: 28), SizedBox(width: t.space(2))],
              Flexible(child: Text.rich(TextSpan(children: [
                TextSpan(text: ownWords(c.title), style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
                if (author.isNotEmpty) TextSpan(text: '  ${ownWords(author)}', style: pageText(t, t.fontSize('xs'), color: secondary)),
              ]), maxLines: 1, overflow: TextOverflow.ellipsis)),
            ]),
            SizedBox(height: t.space(2)),
            Text('“${ownWords(newest.text)}”', textAlign: align, maxLines: 3, overflow: TextOverflow.ellipsis,
                style: pageText(t, t.lenOf('1.625rem'), weight: 'semibold', color: ink, height: 1.18, tracking: -.85)),
            if (detail != null) ...[
              SizedBox(height: t.space(2)),
              if (summary != null)
                Text(['AI summary'.t, _messages(math.min(c.lines.length, Summaries.most)),
                  if (c.lines.length > Summaries.most) 'most recent'.t].join(' · '),
                  textAlign: align, style: pageText(t, t.fontSize('xs'), color: secondary, weight: 'semibold')),
              Text(ownWords(detail), textAlign: align, maxLines: summary == null ? 3 : 6, overflow: TextOverflow.ellipsis,
                  style: pageText(t, t.fontSize('sm'), color: secondary, height: 1.4)),
            ],
          ]),
        ),
        Padding(
          padding: inset.copyWith(top: t.space(4), bottom: t.space(4)),
          child: draft != null
              ? _Draft(key: ValueKey(c.replyKey), words: draft!, onChanged: onDraft, onContinue: open, ink: ink)
              : Wrap(
                  key: ValueKey('tldr-replies-${c.key}'),
                  alignment: sky ? WrapAlignment.start : WrapAlignment.center,
                  spacing: 6, runSpacing: 6,
                  children: [
                    if (choices.isEmpty) _Pill(words: 'Write a reply'.t, ink: ink, primary: true, onPressed: () => onDraft('')),
                    for (final (i, words) in choices.indexed)
                      _Pill(words: words, ink: ink, primary: i == 0, label: 'Reply: {words}'.tf({'words': words}), onPressed: () => onDraft(words)),
                  ],
                ),
        ),
        // The buttons' grounds reach past the line above them; their mark and their words stand level with its ends.
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(height: 1, margin: inset.copyWith(bottom: 6), color: ink.withValues(alpha: .22)),
          Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
            _Action(key: const ValueKey('tldr-open'), icon: Lucide.messageSquare, words: 'Open thread'.t, color: secondary, onPressed: open),
            if (c.missed)
              _Action(key: const ValueKey('tldr-mark'), icon: Lucide.checkCheck, words: 'Mark read'.t, color: secondary, onPressed: onMark)
            else
              Padding(padding: inset, child: AppIcon(Lucide.checkCheck, size: 18, color: secondary, wash: false)),
          ]),
        ]),
      ]),
    ));
  }
}

/// Draft here, then review and send through the conversation's own composer.
class _Draft extends StatelessWidget {
  const _Draft({super.key, required this.words, required this.onChanged, required this.onContinue, required this.ink});
  final String words;
  final ValueChanged<String?> onChanged;
  final VoidCallback onContinue;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Row(children: [
      Expanded(child: GlacierInput(
        key: const ValueKey('tldr-draft'),
        defaultValue: words, autoFocus: true,
        placeholder: 'Write a reply'.t, ariaLabel: 'Write a reply'.t,
        onChange: onChanged,
        onSubmitted: (value) { if (value.trim().isNotEmpty) onContinue(); },
      )),
      IconTap(icon: Lucide.x, size: 17, box: 36, color: ink, label: 'Discard draft', onPressed: () => onChanged(null)),
      IconTap(key: const ValueKey('tldr-continue'), icon: rtl ? Lucide.arrowLeft : Lucide.arrowRight, size: 18, box: 36, color: ink,
          label: 'Continue in thread', onPressed: words.trim().isEmpty ? null : onContinue),
    ]);
  }
}

class _Filters extends StatelessWidget {
  const _Filters({required this.all, required this.unread, required this.unreadOnly, required this.onChanged, required this.onMark});
  final int all, unread;
  final bool unreadOnly;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onMark;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        GlacierSegmentedControl(
          size: GlacierSegmentedSize.sm,
          value: unreadOnly ? 'unread' : 'all',
          onValueChange: (value) => onChanged(value == 'unread'),
          options: [
            GlacierSegmentedOption(value: 'all', label: Text('${'All threads'.t}  $all', maxLines: 1, overflow: TextOverflow.ellipsis)),
            GlacierSegmentedOption(value: 'unread', label: Text.rich(TextSpan(children: [
              TextSpan(text: '${'Unread'.t}  '),
              TextSpan(text: '$unread', style: TextStyle(color: _accent(t, TldrKind.circle))),
            ]), maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ),
        if (unread > 0) _Action(key: const ValueKey('tldr-mark-all'), icon: Lucide.checkCheck, words: 'Mark all read'.t, onPressed: onMark),
      ],
    );
  }
}

/// A compact thread preview. Selecting the row changes the spotlight without opening the thread.
class TldrCardView extends StatelessWidget {
  const TldrCardView({super.key, required this.card, required this.selected, required this.onPick, required this.onMark, this.summary, this.draft, this.onContinue, this.index = 0});
  final VoidCallback? onContinue;
  final int index;
  final TldrCard card;
  final String? summary, draft;
  final bool selected;
  final VoidCallback onPick;
  final VoidCallback? onMark;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = card;
    final accent = _accent(t, TldrKind.circle);
    final badge = c.mentioned ? _accent(t, TldrKind.chat) : accent;
    final muted = t.color('app-ink-3');
    final newest = c.replyLines.last;
    final preview = draft?.isNotEmpty == true ? "${'Draft'.t} · $draft" : summary ?? (newest.mine || c.kind != TldrKind.dm ? _line(newest) : newest.text);
    final kind = switch (c.kind) {
      TldrKind.circle => 'Circle'.t,
      TldrKind.dm => 'DM'.t,
      TldrKind.chat => 'Chat'.t,
    };
    final label = [
      c.title, kind, ?c.where, _messages(c.count),
      if (c.mentioned) 'Mentioned you'.t,
      if (c.missed) '{n} unread'.tf({'n': c.unread}),
      preview,
    ].join(', ');
    final radius = BorderRadius.circular(lookCorner(t, '0.75rem'));
    return _CardHover(builder: (hovered) => Container(
      margin: const EdgeInsets.only(bottom: 2),
      decoration: BoxDecoration(color: selected ? accent.withValues(alpha: .10) : null, borderRadius: radius),
      // The mark at the row's end stands inside the pressable, so the wash of a hover or a press reaches as far as the
      // selected one does.
      child: GlacierPressable(
        key: ValueKey('tldr-card-${c.key}'),
        onPressed: onPick, selected: selected, semanticLabel: label,
        onLongPress: () => _cardMenu(context, c, onMark, draft?.trim().isNotEmpty == true ? onContinue : null),
        builder: (context, state) => Builder(builder: (context) => Container(
          // The ring is the row's own: not while the focus is on the button in it.
          foregroundDecoration: state.focused && Focus.of(context).hasPrimaryFocus ? BoxDecoration(border: Border.all(color: accent), borderRadius: radius) : null,
          decoration: BoxDecoration(color: hovered || state.pressed ? t.color('app-ink').withValues(alpha: .05) : null, borderRadius: radius),
          padding: EdgeInsetsDirectional.only(start: t.space(3)),
          child: Row(children: [
            Expanded(child: ExcludeSemantics(child: Row(children: [
              _Face(card: c, size: 35),
              SizedBox(width: t.space(3)),
              Expanded(child: Container(
                constraints: const BoxConstraints(minHeight: 74),
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: selected ? null : BoxDecoration(border: Border(bottom: BorderSide(color: t.color('app-rule')))),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Row(children: [
                      Flexible(child: Text(ownWords(c.title), maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: pageText(t, t.fontSize('sm') + 1, weight: c.missed ? 'semibold' : 'medium', tracking: -.25, color: selected ? accent : t.color('app-ink')))),
                      if (c.missed) ...[
                        SizedBox(width: t.space(2)),
                        UnreadBadge(key: ValueKey('tldr-unread-${c.key}'), count: c.unread, mentioned: c.mentioned, compact: true,
                            color: badge.withValues(alpha: .12), ink: badge),
                      ],
                    ])),
                    SizedBox(width: t.space(2)),
                    Text(listWhen(c.last), style: pageText(t, t.fontSize('xs'), color: muted)),
                  ]),
                  SizedBox(height: t.space(1)),
                  Text(ownWords(preview), key: summary != null ? ValueKey('tldr-summary-${c.key}') : null,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: c.missed ? t.color('app-ink-2') : muted)),
                ]),
              )),
            ]))),
            SizedBox(width: t.space(2)),
            if (c.missed)
              IconTap(key: ValueKey('tldr-mark-${c.key}'), icon: Lucide.circleCheck, label: 'Mark as read'.t, size: 17, color: muted, onPressed: onMark)
            else
              SizedBox.square(
                dimension: t.lenOf('2.75rem'),
                child: Center(
                  child: AppIcon(Lucide.checkCheck, size: 17, wash: false, color: _accent(t, TldrKind.dm))
                      .controlMotion(context, ControlEffect.markRead, value: c.key, order: index, onInsert: index < 2),
                ),
              ),
          ]),
        )),
      ),
    ));
  }
}

// The nested mark-read button handles its own presses. Keep the entire card
// highlighted when the pointer crosses from the conversation to that button.
class _CardHover extends StatefulWidget {
  const _CardHover({required this.builder});
  final Widget Function(bool) builder;

  @override
  State<_CardHover> createState()=>_CardHoverState();
}

class _CardHoverState extends State<_CardHover> {
  bool hovered=false;
  @override
  Widget build(BuildContext context)=>MouseRegion(
    onEnter:(_)=>setState(()=>hovered=true),
    onExit:(_)=>setState(()=>hovered=false),
    child:widget.builder(hovered),
  );
}

class _Action extends StatelessWidget {
  const _Action({super.key, required this.icon, required this.words, required this.onPressed, this.color, this.iconOnly = false, this.iconLast = false});
  final LucideIcon icon;
  final String words;
  final VoidCallback? onPressed;
  final Color? color;
  final bool iconOnly, iconLast;

  /// From either end of the button's ground to the mark or the words beside it, as in a context menu's rows.
  static double pad(Tokens t) => t.space(2);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = color ?? t.color('app-ink-2');
    if (iconOnly) return IconTap(icon: icon, box: 40, label: words, color: ink, onPressed: onPressed);
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: words,
      builder: (context, state) {
        final glyph = AppIcon(icon, size: 16, color: ink, wash: false);
        return Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: EdgeInsets.symmetric(horizontal: pad(t)),
          decoration: BoxDecoration(
            color: state.hovered || state.pressed || state.focused ? ink.withValues(alpha: .10) : null,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (!iconLast) glyph,
            Flexible(child: Padding(
              padding: EdgeInsetsDirectional.only(start: iconLast ? 0 : 5, end: iconLast ? 5 : 0),
              child: Text(words, style: pageText(t, t.fontSize('xs'), weight: 'medium', color: ink)),
            )),
            if (iconLast) glyph,
          ]),
        );
      },
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.words, required this.ink, required this.primary, required this.onPressed, this.label});
  final String words;
  final String? label;
  final Color ink;
  final bool primary;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label ?? words,
      builder: (context, state) {
        final hover = state.hovered || state.pressed || state.focused;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: ink.withValues(alpha: primary ? (hover ? .85 : 1) : (hover ? .15 : .07)),
            border: Border.all(color: hover ? ink : ink.withValues(alpha: .22)),
            borderRadius: BorderRadius.circular(t.radius('full')),
          ),
          child: Text(ownWords(words), maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'medium',
              color: primary ? (ink.computeLuminance() > .5 ? _night : _white) : ink)),
        );
      },
    );
  }
}


/// Nothing in the day.
class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: t.space(8)),
      child: Column(children: [
        AppIcon(Lucide.checkCheck, size: 28, strokeWidth: 2, wash: false, color: t.color('app-ink-3')),
        SizedBox(height: t.space(3)),
        Text('Nothing in the last 24 hours'.t, textAlign: TextAlign.center, style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink-2'))),
        ...[
          SizedBox(height: t.space(1)),
          Tr('What your circles, DMs and chats say will be summed up here.', textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
        ],
      ]),
    );
  }
}

/// A card's face: the circle's, the space's with its kind's mark, the chat's with its network's, the people's.
class _Face extends StatelessWidget {
  const _Face({required this.card, required this.size});
  final TldrCard card;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final circle = card.circle;
    if (circle != null) return CircleRowFace(circle: circle, size: size);
    final network = card.network;
    final opens = card.opens;
    final Widget? badge = network != null
        ? inboxMark(network, size: 14, badge: true)
        : opens is VoiceChannel
            ? AppIcon(spaceKindIcon(opens.kind), size: 11, strokeWidth: 2.4, wash: false, color: t.color('app-ink-2'))
            : null;
    return SizedBox.square(dimension: size, child: Avatar(people: card.people, size: size, badge: badge, badgeRing: t.color('app-paper-2')));
  }
}

/// Opens what [c] is of, where it is read: the conversation, the chat on its network, or the space (a circle's in its
/// circle).
void openTldrCard(BuildContext context, TldrCard c, {String? write}) {
  final shell = AppShell.maybeOf(context);
  if (write != null && c.message==null) ComposerHandoff.put(c.replyKey, write);
  switch (c.opens) {
    case final Conversation conversation:
      shell?.openThread(conversation.id, conversation.people);
    case final InboxChat chat:
      final network = c.network;
      if (network == null) return;
      openInboxChat(context, network, chat,message:c.message?.id,root:c.message?.thread,response:write);
    case final VoiceChannel space:
      shell?.openSpace(space);
  }
}

/// The card over the dashboard while the device's model is summing up the cards (Matt, 2026-12-09: "show the AI's
/// progress for summarizing on a small slim topbar on TL;DR"; Matt, 2026-12-10: "Only show the summarizing bar when the
/// messages are actually being summarized … while it's summarizing show it in a card at the top with an animation like
/// claude's ultracode"). It says how far the model has got, Summarizing on this device, 3 of 12 ([TldrDay.thinking]),
/// with a hairline filled as far, a light sweeping along its rim and over its words in the reading direction, and its
/// sparkle breathing; all still where the system asks for less motion.
///
/// Only while a sentence is being made: not while the model is idle, makes replies, is fetched (Settings › Messages has
/// the model, its Download and its progress), or where the person turned summaries off.
///
/// [top]: the phone's status bar over it (MediaQuery's padding at the top). The card stands under it on the page's own
/// ground, so there is no split under it; with nothing to say, an empty space as tall, so what is under it starts below
/// it too. [pad]: the page's margin at its sides.
class TldrAiBar extends StatelessWidget {
  const TldrAiBar({super.key, required this.day, this.top = 0, this.pad = 16});
  final TldrDay day;
  final double top;
  final double pad;

  @override
  Widget build(BuildContext context) {
    final app = AppState.maybeOf(context);
    if (!TickerMode.valuesOf(context).enabled) return SizedBox(height: top);
    final q = Qwen.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([day, q]),
      builder: (context, _) {
        final thinking = day.thinking;
        if (app == null || !Summaries.chosen(app) || thinking == null) return SizedBox(height: top);
        final t = context.tokens;
        return Padding(
          padding: EdgeInsetsDirectional.fromSTEB(pad, top + t.space(3), pad, 0),
          child: TldrSummingCard(
            key: const ValueKey('tldr-ai-thinking'),
            words: thinking.done == 0 && q.summaryReady
                ? 'Starting the on-device model…'.t
                : 'Summarizing on this device · {done} of {of}'.tf({
                    'done': thinking.done + 1 > thinking.of ? thinking.of : thinking.done + 1,
                    'of': thinking.of,
                  }),
            share: thinking.of == 0 ? 0 : thinking.done / thinking.of,
          ),
        );
      },
    );
  }
}

/// The summarizing card itself: [words] beside a breathing brain icon, a hairline filled to [share], and a light
/// sweeping along its rim and over its words. One controller drives it all; the rim is painted and the icon moved
/// without building anything again, and only the words' shade is drawn anew each frame.
class TldrSummingCard extends StatefulWidget {
  const TldrSummingCard({super.key, required this.words, required this.share});
  final String words;
  final double share;

  /// How long the light takes to cross the card once.
  static const sweep = Duration(milliseconds: 2400);

  @override
  State<TldrSummingCard> createState() => _TldrSummingCardState();
}

class _TldrSummingCardState extends State<TldrSummingCard> with SingleTickerProviderStateMixin {
  late final AnimationController _run = AnimationController(vsync: this, duration: TldrSummingCard.sweep);

  /// The sparkle's breath, twice a sweep: 0 at rest, 1 at its fullest.
  late final Animation<double> _breath = _run.drive(_Breath());

  /// Still where the system asks for less motion: the light stands at the card's middle, the sparkle at rest.
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context) || context.tokens.reducedMotion;
    if (_still) {
      _run
        ..stop()
        ..value = 0.5;
    } else if (!_run.isAnimating) {
      _run.repeat();
    }
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color('app-ink');
    final soft = t.color('app-ink-2');
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final corner = lookCorner(t, '0.9rem');
    final words = Text(
      widget.words,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: const Color(0xFFFFFFFF)),
    );
    return RepaintBoundary(
      child: CustomPaint(
        foregroundPainter: _Rim(run: _run, ink: ink, rule: t.color('app-rule'), corner: corner, rtl: rtl),
        child: Container(
          decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(corner)),
          padding: EdgeInsets.fromLTRB(t.space(3) + 2, t.space(3), t.space(3) + 2, t.space(3) - 2),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              FadeTransition(
                opacity: _breath.drive(Tween(begin: 0.55, end: 1.0)),
                child: ScaleTransition(
                  scale: _breath.drive(Tween(begin: 0.86, end: 1.08)),
                  child: AppIcon(Lucide.brain, size: 15, strokeWidth: 2.2, wash: false, color: ink),
                ),
              ),
              SizedBox(width: t.space(2)),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  label: widget.words,
                  child: ExcludeSemantics(
                    // The light over the words: the ink, brighter where the light is (the page's paper mixed in).
                    child: AnimatedBuilder(
                      animation: _run,
                      child: words,
                      builder: (context, child) => ShaderMask(
                        blendMode: BlendMode.srcIn,
                        shaderCallback: (box) => _light(box, _run.value, rtl, [soft, ink, t.color('app-ink-4'), ink, soft]),
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
            ]),
            SizedBox(height: t.space(2) + 2),
            // The hairline: the share done, in the page's ink, eased as it moves.
            ClipRRect(
              borderRadius: BorderRadius.circular(t.radius('full')),
              child: SizedBox(
                height: 2,
                child: ColoredBox(
                  color: t.color('app-rule'),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: widget.share.clamp(0.0, 1.0)),
                      duration: const Duration(milliseconds: 300),
                      builder: (context, v, _) => FractionallySizedBox(
                        widthFactor: v,
                        heightFactor: 1,
                        child: ColoredBox(color: ink),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// A band of [colors] across [box], at [at] of its way from the reading start to the end (a little before and after,
/// so it comes in and goes out whole).
Shader _light(Rect box, double at, bool rtl, List<Color> colors) {
  final band = box.width * 0.45 + 1;
  final x = -band + (box.width + 2 * band) * at;
  final from = rtl ? box.right - x : box.left + x;
  final to = rtl ? from - band : from + band;
  return LinearGradient(
    colors: [colors.first, ...colors, colors.last],
    stops: const [0, 0, 0.3, 0.5, 0.7, 1, 1],
  ).createShader(Rect.fromPoints(Offset(from < to ? from : to, box.top), Offset(from < to ? to : from, box.bottom)));
}

/// 0 at rest to 1 at its fullest and back, twice a sweep.
class _Breath extends Animatable<double> {
  @override
  double transform(double t) => 0.5 - 0.5 * math.cos(t * 4 * math.pi);
}

/// The card's rim: a hairline in the page's rule, and over it the light, a brighter band in the ink crossing it.
class _Rim extends CustomPainter {
  _Rim({required this.run, required this.ink, required this.rule, required this.corner, required this.rtl}) : super(repaint: run);
  final Animation<double> run;
  final Color ink, rule;
  final double corner;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius((Offset.zero & size).deflate(0.5), Radius.circular(corner));
    canvas.drawRRect(r, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = rule);
    final faint = ink.withValues(alpha: 0);
    canvas.drawRRect(
      r.deflate(0.25),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..shader = _light(Offset.zero & size, run.value, rtl, [faint, ink.withValues(alpha: 0.35), ink, ink.withValues(alpha: 0.35), faint]),
    );
  }

  @override
  bool shouldRepaint(_Rim old) => old.ink != ink || old.rule != rule || old.corner != corner || old.rtl != rtl || old.run != run;
}

/// A conversation that isn't anyone's, for the cards drawn in bones while the day is read: its own number of lines, and
/// its words as long as the others' are.
TldrCard _standIn(int i) => TldrCard(
      key: 'reading-$i',
      kind: TldrKind.dm,
      title: boneWords(12, i),
      lines: [for (var l = 0; l < 3; l++) (who: boneWords(6, i + l), text: boneWords(30, i * 3 + l), at: DateTime(2026, 1, 1, 9, 41), mine: false)],
      count: 12,
      unread: i < 4 ? 2 : 0,
      last: DateTime(2026, 1, 1, 9, 41),
      opens: i,
      people: [Person(address: '', name: boneWords(8, i))],
    );
