import 'dart:math' as math;

import 'package:flutter/services.dart' show HapticFeedback, TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../voice/hangout.dart';
import '../common/common.dart';
import '../circles/live_chat_card.dart';
import '../../l10n/words.dart';
import '../motion/motion.dart';
import '../people/standing.dart';

// Polls in a space's chat (lib/voice/polls.dart): the card a poll
// is shown as, and the page one is asked from.

/// A poll in the chat: its question, each answer with how many chose it on a bar of its share, a mark on what you
/// chose, and how many voted. A press on an answer votes for it (and on yours again takes it back); where more than
/// one may be chosen each is ticked or not on its own.
class PollCard extends StatelessWidget {
  const PollCard({super.key, required this.room, required this.message, required this.maxWidth});
  final HangoutRoom room;
  final HangoutMessage message;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final spec = message.poll!;
    if (room.channel.circle != null && !room.channel.blend && spec.gatheringAt(message.at) != null) {
      return GatheringBubble(room: room, message: message, maxWidth: maxWidth);
    }
    return ListenableBuilder(
      listenable: room,
      builder: (context, _) {
        final tally = room.tally(message);
        // A feed's commenters vote too (HangoutRoom.vote).
        final may = room.mayComment;
        final ink = t.color('app-ink');
        final soft = t.color('app-ink-3');
        void press(int i) {
          final mine = tally.mine;
          final next = spec.multi ? (mine.contains(i) ? [for (final c in mine) if (c != i) c] : [...mine, i]) : (mine.contains(i) ? <int>[] : [i]);
          HapticFeedback.selectionClick();
          room.vote(message, next);
        }

        return Container(
          key: ValueKey('poll-${message.id}'),
          constraints: BoxConstraints(maxWidth: math.min(maxWidth, t.lenOf('24rem'))),
          padding: EdgeInsets.all(t.space(3)),
          decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg')), border: Border.all(color: t.color('app-rule'))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              AppIcon(LucideMore.chartColumn, size: 14, color: soft),
              SizedBox(width: t.space(1) + 2),
              Text(spec.multi ? 'Poll · choose any' : 'Poll · choose one', style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: soft)),
            ]),
            SizedBox(height: t.space(2)),
            Text(message.text, style: pageText(t, t.fontSize('md'), weight: 'semibold', color: ink, height: 1.3)),
            SizedBox(height: t.space(3)),
            if (spec.shown)
              _Ballot(room: room, message: message, tally: tally, onPress: may ? press : null)
            else
              for (final (i, option) in spec.options.indexed) ...[
              _Answer(
                key: ValueKey('poll-${message.id}-option-$i'),
                words: option,
                count: tally.counts[i],
                share: tally.share(i),
                chosen: tally.mine.contains(i),
                multi: spec.multi,
                onPress: may ? () => press(i) : null,
              ),
              if (i < spec.options.length - 1) SizedBox(height: t.space(2)),
            ],
            SizedBox(height: t.space(3)),
            RollText(
              tally.voters == 0 ? 'No votes yet' : '${tally.voters} ${tally.voters == 1 ? 'vote' : 'votes'}',
              key: ValueKey('poll-${message.id}-voters'),
              style: pageText(t, t.fontSize('xs'), color: soft),
            ),
            // Said before you answer, and not after.
            if (spec.shown && may)
              Unfold(from: Alignment.topCenter, child: tally.mine.isNotEmpty ? null : Padding(
                padding: EdgeInsets.only(top: t.space(1)),
                child: Tr('Everyone here sees who chose what.', style: pageText(t, t.fontSize('xs'), color: soft)),
              )),
          ]),
        );
      },
    );
  }
}

/// The answers of a poll whose bars are the people in it: each stands in the line of what they chose, which has their
/// colours, and one who thinks again goes across to another. The answer most of them stand in is the bright one.
class _Ballot extends StatefulWidget {
  const _Ballot({required this.room, required this.message, required this.tally, this.onPress});
  final HangoutRoom room;
  final HangoutMessage message;
  final PollTally tally;
  final ValueChanged<int>? onPress;

  @override
  State<_Ballot> createState() => _BallotState();
}

class _BallotState extends State<_Ballot> with SingleTickerProviderStateMixin {
  static const face = 28.0;
  late final _clock = AnimationController(vsync: this, duration: const Duration(milliseconds: Pace.large))
    ..addStatusListener((s) {
      if (s.isCompleted) setState(() => _across = const []);
    });
  final _here = GlobalKey();
  final _keys = <(int, String), GlobalKey>{};

  /// Who is on the way to another answer, and from where.
  List<({String who, int to, Offset from})> _across = const [];

  GlobalKey _keyOf(int answer, String who) => _keys[(answer, who)] ??= GlobalKey();

  Offset? _placeOf(int answer, String who) {
    final box = _keys[(answer, who)]?.currentContext?.findRenderObject(), here = _here.currentContext?.findRenderObject();
    return box is RenderBox && here is RenderBox && box.hasSize && box.attached ? box.localToGlobal(Offset.zero, ancestor: here) : null;
  }

  @override
  void didUpdateWidget(_Ballot old) {
    super.didUpdateWidget(old);
    if (old.message.id != widget.message.id || identical(old.tally, widget.tally) || Pace.still(context)) return;
    final was = old.tally.people, now = widget.tally.people, moved = <({String who, int to, Offset from})>[];
    if (was.length != now.length) return;
    for (var to = 0; to < now.length && moved.length < 6; to++) {
      for (final who in now[to]) {
        if (was[to].contains(who)) continue;
        final left = [for (var i = 0; i < was.length; i++) if (was[i].contains(who) && !now[i].contains(who)) i].firstOrNull;
        final from = left == null ? null : _placeOf(left, who);
        if (from != null && !moved.any((m) => m.who == who)) moved.add((who: who, to: to, from: from));
      }
    }
    _keys.removeWhere((k, _) => k.$1 >= now.length || !now[k.$1].contains(k.$2));
    if (moved.isEmpty) return;
    _across = moved;
    _clock.forward(from: 0);
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, spec = widget.message.poll!, tally = widget.tally, ground = t.color('app-paper-2'), ink = t.color('app-ink');
    final lead = tally.counts.fold(0, math.max);
    return LayoutBuilder(builder: (context, box) {
      const pad = 4.0;
      final fit = standingIn(box.maxWidth - pad * 2, face);
      return Stack(key: _here, clipBehavior: Clip.none, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          for (final (i, option) in spec.options.indexed) ...[
            Semantics(
              button: widget.onPress != null,
              selected: tally.mine.contains(i),
              label: '$option, ${tally.counts[i]} ${tally.counts[i] == 1 ? 'vote' : 'votes'}',
              excludeSemantics: true,
              child: GlacierPressable(
                key: ValueKey('poll-${widget.message.id}-option-$i'),
                onPressed: widget.onPress == null ? null : () => widget.onPress!(i),
                builder: (context, state) => Padding(
                  padding: EdgeInsets.symmetric(vertical: t.space(1) + 2),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Padding(padding: const EdgeInsets.symmetric(horizontal: pad), child: Row(children: [
                      _Mark(chosen: tally.mine.contains(i), multi: spec.multi),
                      SizedBox(width: t.space(2)),
                      Expanded(child: Text(option, style: pageText(t, t.fontSize('sm'), weight: tally.counts[i] == lead && lead > 0 ? 'semibold' : 'medium', color: tally.counts[i] == lead ? ink : t.color('app-ink-2')))),
                      SizedBox(width: t.space(2)),
                      RollText('${tally.counts[i]}', align: TextAlign.end, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: tally.counts[i] == lead && lead > 0 ? ink : t.color('app-ink-3'))),
                    ])),
                    Unfold(from: Alignment.topCenter, child: tally.counts[i] == 0 ? null : Padding(
                      padding: EdgeInsets.only(top: t.space(1) + 2),
                      child: _line(t, i, fit, pad, ground, lead),
                    )),
                  ]),
                ),
              ),
            ),
          ],
        ]),
        if (_across.isNotEmpty)
          Positioned.fill(child: IgnorePointer(child: ExcludeSemantics(child: Flow(
            clipBehavior: Clip.none,
            delegate: _Across(_clock, [for (final m in _across) (m.from, () => _placeOf(m.to, m.who))], rtl: Directionality.of(context) == TextDirection.rtl),
            children: [for (final m in _across) StandingFace(key: ValueKey(m.who), room: widget.room, id: m.who, size: face, ring: ground)],
          )))),
      ]);
    });
  }

  /// The line of answer [i], as long as the people in it; where there are more than fit, as long as its share of them.
  Widget _line(Tokens t, int i, int fit, double pad, Color ground, int lead) {
    final people = widget.tally.people[i], leads = people.length == lead;
    final most = lead <= fit ? fit : math.max(1, (fit * people.length / lead).ceil());
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(face),
        child: AnimatedSize(
          duration: Pace.time(context, Pace.medium), curve: Pace.arrive, alignment: AlignmentDirectional.centerStart,
          child: ColoredBox(
            color: t.color('app-paper-3').withValues(alpha: .7),
            child: Padding(
              padding: EdgeInsets.all(pad),
              child: Standing(
                room: widget.room, ids: people, face: face, ring: ground, most: most, lit: leads ? .42 : .2,
                keyOf: (id) => _keyOf(i, id),
                away: (id) => _across.any((m) => m.who == id && m.to == i),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Carries each of the faces from where it was to where it is wanted, wherever the answers have moved to meanwhile.
class _Across extends FlowDelegate {
  _Across(this.clock, this.ways, {required this.rtl}) : super(repaint: clock);
  final Animation<double> clock;
  final List<(Offset, Offset? Function())> ways;
  final bool rtl;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) => constraints.loosen();

  @override
  void paintChildren(FlowPaintingContext context) {
    final v = Curves.easeInOutCubic.transform(clock.value);
    for (final (i, (from, to)) in ways.indexed) {
      final end = to() ?? from;
      // A little out of the straight way, as someone goes round and not through.
      final at = Offset.lerp(from, end, v)! + Offset(math.sin(v * math.pi) * (rtl ? -14 : 14), 0);
      context.paintChild(i, transform: Matrix4.translationValues(at.dx, at.dy, 0));
    }
  }

  @override
  bool shouldRepaint(_Across old) => true;
}

/// One answer of a poll: its words and count over a bar of its [share] (0 to 1), marked where it is yours.
class _Answer extends StatelessWidget {
  const _Answer({super.key, required this.words, required this.count, required this.share, required this.chosen, required this.multi, this.onPress});
  final String words;
  final int count;
  final double share;
  final bool chosen;
  final bool multi;
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = t.color('app-accent');
    final ink = t.color('app-ink');
    final radius = BorderRadius.circular(t.radius('md'));
    return Semantics(
      button: onPress != null,
      selected: chosen,
      label: '$words, $count ${count == 1 ? 'vote' : 'votes'}',
      excludeSemantics: true,
      child: GlacierPressable(
        onPressed: onPress,
        builder: (context, state) => Container(
          constraints: BoxConstraints(minHeight: t.lenOf('2.5rem')),
          decoration: BoxDecoration(
            color: t.color('app-paper'),
            borderRadius: radius,
            border: Border.all(color: chosen ? accent : t.color('app-rule'), width: chosen ? 1.5 : 1),
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: Stack(children: [
              // Its share of the votes, as a wash from the left.
              Positioned.fill(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: share.clamp(0, 1)),
                  duration: UiMotion.of(context).time(),
                  curve: Curves.easeOutCubic,
                  builder: (context, amount, child) => FractionallySizedBox(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: amount,
                    child: child,
                  ),
                  child: ColoredBox(color: accent.withValues(alpha: chosen ? 0.22 : 0.12)),
                ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
                child: Row(children: [
                  _Mark(chosen: chosen, multi: multi),
                  SizedBox(width: t.space(2)),
                  Expanded(child: Text(words, style: pageText(t, t.fontSize('sm'), weight: chosen ? 'semibold' : 'medium', color: ink))),
                  SizedBox(width: t.space(2)),
                  RollText('${(share * 100).round()}%', align: TextAlign.end, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink-2'))),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A round mark for one answer, a square for any number; filled with a tick where chosen.
class _Mark extends StatelessWidget {
  const _Mark({required this.chosen, required this.multi});
  final bool chosen;
  final bool multi;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = t.color('app-accent');
    final ink = t.color('app-paper');
    return PickMark(
      on: chosen, side: 18, ground: accent, edge: t.color('app-ink-3'), line: 1.5, corner: multi ? 4 : null,
      tick: PickTick(on: chosen, size: 12, color: ink, child: AppIcon(Lucide.check, size: 12, color: ink)),
    );
  }
}

/// The page a poll is asked from: the question, two answers to start and more up to ten, and whether more than one may
/// be chosen. Asking it sends it into [room] and comes back to the chat.
class NewPollScreen extends StatefulWidget {
  const NewPollScreen({super.key, required this.room});
  final HangoutRoom room;

  @override
  State<NewPollScreen> createState() => _NewPollScreenState();
}

class _NewPollScreenState extends State<NewPollScreen> {
  final _question = TextEditingController();
  final _answers = [TextEditingController(), TextEditingController()];
  bool _multi = false;

  @override
  void initState() {
    super.initState();
    _question.addListener(_changed);
    for (final a in _answers) {
      a.addListener(_changed);
    }
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _question.dispose();
    for (final a in _answers) {
      a.dispose();
    }
    super.dispose();
  }

  PollSpec? get _spec => PollSpec.of([for (final a in _answers) a.text], multi: _multi, shown: true);

  bool get _ready => _question.text.trim().isNotEmpty && _spec != null;

  void _add() {
    if (_answers.length >= PollSpec.most) return;
    setState(() => _answers.add(TextEditingController()..addListener(_changed)));
  }

  void _ask() {
    final spec = _spec;
    if (!_ready || spec == null) return;
    if (!widget.room.sendPoll(_question.text, spec)) {
      toast(context, 'Couldn\'t ask the poll here.', tone: GlacierToastTone.danger);
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final gap = SizedBox(height: t.space(5));
    return GhostPage(
      title: 'New poll',
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: LayoutBuilder(builder: (context, box) {
          final side = math.max(t.space(4), (box.maxWidth - 640) / 2);
          return ListView(padding: EdgeInsetsDirectional.fromSTEB(side, t.space(2), side, t.space(8) + MediaQuery.paddingOf(context).bottom), children: [
            PaneSection(title: 'Question', children: [
              SettingRowBox(
                child: GlacierInput(
                  key: const ValueKey('poll-question'),
                  controller: _question,
                  placeholder: 'Ask something'.t,
                  ariaLabel: 'Question',
                  autoFocus: true,
                  autoCapitalize: TextCapitalization.sentences,
                  maxLength: PollSpec.questionMost,
                ),
              ),
            ]),
            gap,
            PaneSection(title: 'Answers', children: [
              for (final (i, a) in _answers.indexed)
                SettingRowBox(
                  child: GlacierInput(
                    key: ValueKey('poll-answer-$i'),
                    controller: a,
                    placeholder: 'Answer ${i + 1}',
                    ariaLabel: 'Answer ${i + 1}',
                    autoCapitalize: TextCapitalization.sentences,
                    maxLength: PollSpec.optionMost,
                  ),
                ),
              if (_answers.length < PollSpec.most)
                SettingRow(key: const ValueKey('poll-add-answer'), icon: AppIcon(Lucide.plus, size: 18), label: 'Add an answer', onPress: _add),
            ]),
            gap,
            PaneSection(children: [
              SettingRow(
                label: 'Let people choose more than one',
                control: GlacierSwitch(key: const ValueKey('poll-multi'), checked: _multi, onCheckedChange: (v) => setState(() => _multi = v), ariaLabel: 'Let people choose more than one'),
              ),
            ]),
            gap,
            PaneSection(children: [
              SettingRow(
                key: const ValueKey('poll-ask'),
                icon: AppIcon(Lucide.check, size: 18),
                label: 'Ask',
                hint: _ready ? const Tr('Everyone here can vote, and sees who chose what.') : const Tr('Write a question and at least two answers.'),
                disabled: !_ready,
                onPress: _ready ? _ask : null,
              ),
            ]),
          ]);
        }),
      ),
    );
  }
}
