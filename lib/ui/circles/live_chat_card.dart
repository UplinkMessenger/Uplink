import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../../circles/live_chat.dart';
import '../../friends/buddies.dart';
import '../../kit/graphite.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../sms.dart' show Sms;
import '../../chat/snooze.dart';
import '../../voice/channels.dart';
import '../../voice/hangout.dart';
import '../../voice/voice.dart';
import '../common/common.dart';
import '../look/ripple_avatar.dart';
import '../motion/motion.dart';
import '../shell/shell.dart';
import '../space_designs/space_design.dart' show callLevels;
import '../people/standing.dart';
import '../calls/watched.dart';
import 'circle_screen.dart' show openCircleSpace;

/// A single space at a time above Messages or the Circle list. In the
/// invite sheet of a specific space: its gathering and who to invite, also
/// after the call ends.
class LiveChats extends StatefulWidget {
  const LiveChats({super.key, this.circleSeed, this.channel});
  final String? circleSeed;
  final VoiceChannel? channel;

  @override
  State<LiveChats> createState() => _LiveChatsState();
}

class _LiveChatsState extends State<LiveChats> {
  String? _chosen;

  /// Whether nothing in [room] could make it a live chat, told without reading who may do what there: nobody in its
  /// call, nothing written lately and no gathering asked for ([LiveChat.active], [LiveChat.featured]). Nearly every
  /// space, each time anything is said anywhere.
  static bool _quiet(Voice voice, HangoutRoom room, int now) {
    final last = room.messages.lastOrNull, c = room.channel;
    return core.liveQuiet(
      now: now, last: last?.at, voice: c.hasVoice, joined: voice.session?.channel.room == c.room,
      occupied: c.hasVoice && voice.inChannel(c).isNotEmpty, gatherings: room.gatheringPolls(now).isNotEmpty,
    );
  }

  @override
  Widget build(BuildContext context) => _Watching(
    room: widget.channel == null ? null : Voice.instance.heldHangout(widget.channel!),
    builder: (context) {
      final target = widget.channel;
      final voice = Voice.instance;
      final now = DateTime.now().millisecondsSinceEpoch;
      final chats = <LiveChat>[];
      final circles = Circles.instance.all;
      final spots = core.screenLiveSpots(
        circles: [for (final c in circles) (seed: c.seed, spaces: [for (final s in c.spaces) s.seed])],
        seed: widget.circleSeed, target: target?.circle, channel: target?.seed,
      );
      for (final spot in spots) {
        final circle = circles[spot.circle];
        final room = voice.heldHangout(circle.channelOf(circle.spaces[spot.space]));
        if (room == null || room.channel.circle != circle.seed) continue;
        if (target == null && _quiet(voice, room, now)) continue;
        final chat = LiveChat.read(room, now: now);
        if (chat != null) chats.add(chat);
      }
      final selection = core.liveSelect(
        sheet: target != null, chosen: _chosen,
        cards: [
          for (final c in chats) (
            seed: c.channel.seed, latest: c.latest, voices: c.voice.length, active: c.active,
            mentioned: c.mentioned, connected: c.connected, snoozed: target == null && c.snoozed,
            ready: c.featured?.ready, mine: c.featured?.mine ?? false,
          ),
        ],
      );
      if (selection == null) return const SizedBox.shrink();
      final chat = chats[selection.current];
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: context.tokens.space(3), vertical: context.tokens.space(2)),
        child: LiveChatCard(
          key: ValueKey('live-${chat.channel.room}'),
          chat: chat,
          inSheet: target != null,
          next: switch (selection.next) {
            final i? => (index: selection.index + 1, count: selection.order.length, go: () => setState(() => _chosen = chats[i].channel.seed)),
            null => null,
          },
        ),
      );
    },
  );
}

/// Changes of room, membership and permissions, plus the passing of time
/// when nobody writes. No polling of a network or new room subscriptions.
class _Watching extends StatefulWidget {
  const _Watching({required this.builder, this.room});
  final WidgetBuilder builder;
  final HangoutRoom? room;

  @override
  State<_Watching> createState() => _WatchingState();
}

class _WatchingState extends State<_Watching> {
  Timer? _clock;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Messages remains mounted behind a Circle. Resume with a fresh read
    // when it comes back, without polling or following every hidden room.
    if (TickerMode.valuesOf(context).enabled) {
      _clock ??= Timer.periodic(Duration(milliseconds: core.screenTimers().live), (_) => setState(() {}));
    } else {
      _clock?.cancel();
      _clock = null;
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _clock == null ? kAlwaysCompleteAnimation : Listenable.merge([
      widget.room ?? Voice.instance,
      if (widget.room != null) Voice.instance.people,
      Circles.instance,
      Buddies.instance,
      Snoozed.instance,
    ]),
    builder: (context, _) => widget.builder(context),
  );
}

class LiveChatCard extends StatefulWidget {
  const LiveChatCard({super.key, required this.chat, this.inSheet = false, this.next});
  final LiveChat chat;
  final bool inSheet;
  final ({int index, int count, VoidCallback go})? next;

  @override
  State<LiveChatCard> createState() => _LiveChatCardState();
}

class _LiveChatCardState extends State<LiveChatCard> {
  late bool _inviting = widget.inSheet;
  bool _planning = false;
  int _needed = 4;
  int _minutes = 30;
  final _activity = TextEditingController();
  final _chosen = <String>{};
  String? _feedback;

  @override
  void dispose() {
    _activity.dispose();
    super.dispose();
  }

  void _open() {
    final chat = widget.chat.refresh();
    if (chat == null) return;
    final shell = AppShell.maybeOf(context);
    if (shell != null) {
      shell.openSpace(chat.channel);
    } else {
      openCircleSpace(context, chat.channel);
    }
  }

  core.LiveJoin _joinState(LiveChat chat) {
    final voice = Voice.instance, g = chat.featured;
    return core.liveJoin(
      supported: Sms.callsHere, voice: chat.channel.hasVoice, busy: voice.session != null || voice.joining != null,
      call: chat.voice.isNotEmpty, connected: chat.connected, mine: g?.mine ?? false, ready: g?.ready ?? false,
    );
  }

  Future<void> _join() async {
    final chat = widget.chat.refresh();
    final voice = Voice.instance;
    if (chat == null || !_joinState(chat).enter) return;
    try {
      await voice.join(chat.channel);
      if (mounted && voice.session?.channel.room == chat.channel.room) _open();
    } catch (error) {
      if (mounted) {
        toast(context, 'Couldn’t join ${chat.channel.name}. ${error is StateError ? error.message : error}', tone: GlacierToastTone.danger);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.chat;
    // In a busy text room only the three excerpts normally change. Keep
    // their layout, buttons and activity strip mounted. Interactive forms,
    // calls and gatherings always use the latest room and permission state.
    if (widget.inSheet || _inviting || _planning || c.voice.isNotEmpty || c.featured != null) {
      return _card(context);
    }
    final messages = c.excerpts;
    return _Excerpts(
      lines: [for (final m in messages) (name: c.name(m.from), text: _words(m), time: clock(DateTime.fromMillisecondsSinceEpoch(m.at)))],
      child: DrawnFor(
        of: [
          context.tokens, c.room, c.circle.name, c.channel.name, c.connected, c.mentioned, c.writers.length,
          c.mayInvite, if (c.mayInvite) ...c.suggestions, _feedback, widget.next?.index, widget.next?.count,
          for (final m in messages) (m.voice, m.from == c.room.me),
        ],
        builder: _card,
      ),
    );
  }

  Widget _card(BuildContext context) {
    final t = context.tokens;
    final c = widget.chat;
    final g = c.featured;
    final card = core.screenLiveCard(sheet: widget.inSheet, goal: g != null, invites: c.mayInvite, planning: _planning, inviting: _inviting);
    if (card.hidden) return const SizedBox.shrink();
    final canJoin = _joinState(c).show;
    final messages = c.excerpts;
    final planning = card.planning;
    final reviewing = card.reviewing;
    final guests = card.suggest ? c.suggestions : const <ChatGuest>[];
    return Align(
      alignment: Alignment.topCenter,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 638),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final inset = (bounds.maxWidth * .04).clamp(14.0, 25.0);
            final narrow = bounds.maxWidth < 420 || MediaQuery.textScalerOf(context).scale(14) > 18;
            final plan = _Action(
              planning ? 'Cancel'.t : 'I’m in if…'.t,
              () => setState(() {
                _planning = !planning;
                _feedback = null;
              }),
              icon: Lucide.clock,
              link: !widget.inSheet,
            );
            return _Frame(
              padding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!widget.inSheet || g != null)
                    Padding(
                      padding: EdgeInsets.fromLTRB(inset, widget.inSheet ? 18 : 10, inset, 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!widget.inSheet) ...[
                            Row(
                              children: [
                                Text('Circles'.t, style: t.liveText(14, bold: true)),
                                const SizedBox(width: 7),
                                AppIcon(Lucide.chevronRight, size: 14, color: t.mutedInk),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(c.circle.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.liveText(12, muted: true)),
                                ),
                                const SizedBox(width: 8),
                                ConstrainedBox(
                                  constraints: BoxConstraints(maxWidth: bounds.maxWidth * .39),
                                  child: _Action('Open chat'.t, _open, icon: LucideMore.messageCircle, link: true),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '#${c.channel.name}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: pageText(t, narrow ? 22 : 25, weight: 'bold', color: t.liveInk, height: 1.2, tracking: -.8),
                                  ),
                                ),
                                if (widget.next case final next?)
                                  _Action('${next.index}/${next.count}', () => widget.next?.go(), icon: Lucide.chevronRight, label: 'Next active chat'.t),
                              ],
                            ),
                            const SizedBox(height: 12),
                            _Activity(c, onJoin: canJoin ? _join : null),
                            // Keep the confirmation in reach when the phone's
                            // card switches from discovery to review.
                            if (messages.isNotEmpty && !(narrow && (reviewing || planning))) ...[
                              const SizedBox(height: 18),
                              _Timeline(chat: c, messages: messages),
                            ],
                            if (g != null) const SizedBox(height: 16),
                          ],
                          if (g != null) ...[
                            Text(g.message.text, maxLines: 3, overflow: TextOverflow.ellipsis, style: t.liveText(14, bold: true)),
                            _Headcount(c, g),
                          ],
                        ],
                      ),
                    ),
                  if (c.mayInvite)
                    Container(
                      decoration: BoxDecoration(
                        border: widget.inSheet && g == null ? null : Border(top: BorderSide(color: t.line)),
                      ),
                      padding: EdgeInsets.fromLTRB(inset, 15, inset, 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (planning) ...[
                            Row(
                              children: [
                                Expanded(child: Text('I’m in if…'.t, style: t.liveText(15, bold: true))),
                                plan,
                              ],
                            ),
                            ..._plan(t, c),
                          ] else ...[
                            _Footer(
                              title: 'Suggested invites'.t,
                              detail: reviewing
                                  ? 'Only you see these suggestions'.t
                                  : guests.isEmpty
                                  ? 'No other eligible members online'.t
                                  : '${guests.take(2).map((p) => p.name).join(', ')}${guests.length > 2 ? ' +${guests.length - 2}' : ''}',
                              narrow: narrow,
                              actions: [
                                if (g == null && (!reviewing || widget.inSheet)) plan,
                                if (!widget.inSheet && (guests.isNotEmpty || reviewing))
                                  _Action(
                                    reviewing ? 'Close'.t : 'Invite'.t,
                                    () => setState(() {
                                      _inviting = !reviewing;
                                      _chosen.clear();
                                      _feedback = null;
                                    }),
                                    icon: reviewing ? Lucide.x : Lucide.userPlus,
                                    strong: !reviewing,
                                  ),
                              ],
                            ),
                            if (reviewing) ..._suggestions(t, c),
                          ],
                          if (c.waiting && (planning || reviewing)) const _Hint('Slow mode is on. Wait before posting again.'),
                          if (_feedback != null) _Hint(_feedback!),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  List<Widget> _suggestions(Tokens t, LiveChat chat) {
    final preview = chat.preview(_chosen);
    return [
      if (chat.suggestions.isEmpty) const _Hint('No other eligible Circle members are online right now.'),
      for (final (index, p) in chat.suggestions.indexed)
        Semantics(
          selected: _chosen.contains(p.id),
          child: GlacierPressable(
            key: ValueKey('suggest-${p.id}'),
            semanticLabel: '${p.name}, ${p.reason}',
            onPressed: () => setState(() {
              _feedback = null;
              if (!_chosen.remove(p.id)) _chosen.add(p.id);
            }),
            builder: (context, state) {
              final picked = _chosen.contains(p.id);
              return Container(
                constraints: const BoxConstraints(minHeight: 48),
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: picked || state.pressed ? t.tray : null),
                child: Row(
                  children: [
                    _Badge(
                      t.tint(index),
                      Text(p.name.characters.first.toUpperCase(), style: t.liveText(13, bold: true).copyWith(color: t.tint(index))),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.liveText(14, bold: true)),
                          Text(p.reason, style: t.liveText(12, muted: true)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    AppIcon(picked ? Lucide.check : Lucide.plus, size: 18, color: picked ? t.mint : t.mutedInk),
                  ],
                ),
              );
            },
          ),
        ),
      if (preview != null) ...[
        Container(
          margin: const EdgeInsets.symmetric(vertical: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: t.tray),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(preview.text, style: t.liveText(14)),
              Row(
                children: [
                  AppIcon(Lucide.users, size: 14, color: t.mutedInk),
                  const SizedBox(width: 6),
                  Expanded(child: _Hint('Visible to everyone in #${chat.channel.name}')),
                ],
              ),
            ],
          ),
        ),
        _Action(
          'Send invite'.t,
          chat.waiting
              ? null
              : () async {
                  final ok = await chat.invite(_chosen, preview.text);
                  if (!mounted) return;
                  setState(() {
                    _feedback = ok ? 'Invite posted in #${chat.channel.name}' : 'The room changed. Review your choices again.';
                    _chosen.clear();
                  });
                },
          strong: true,
          icon: Lucide.send,
        ),
      ] else if (_chosen.isNotEmpty) ...[
        const _Hint('The guest list changed. Review your choices.'),
        _Action('Clear selection'.t, () => setState(_chosen.clear)),
      ],
    ];
  }

  List<Widget> _plan(Tokens t, LiveChat chat) => [
    const _Hint('What’s the plan?'),
    GlacierInput(
      key: const ValueKey('gather-activity'),
      controller: _activity,
      placeholder: 'Co-op tonight (optional)'.t,
      ariaLabel: 'Activity'.t,
      maxLength: 80,
    ),
    const _Hint('How many people, including you?'),
    Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: t.space(3),
      children: [
        _Action('−', _needed <= 2 ? null : () => setState(() => _needed--), label: 'Fewer people'.t),
        Text('$_needed', style: t.liveText(16, bold: true)),
        _Action('+', _needed >= PollSpec.maxGroup ? null : () => setState(() => _needed++), label: 'More people'.t),
      ],
    ),
    const _Hint('Wait up to'),
    Wrap(
      spacing: t.space(1),
      runSpacing: t.space(1),
      children: [
        for (final minutes in [15, 30, 60, 120])
          _Action(minutes < 60 ? '${minutes}m' : '${minutes ~/ 60}h', () => setState(() => _minutes = minutes), strong: minutes == _minutes),
      ],
    ),
    _Hint('Post in #${chat.channel.name}. Votes are visible. When $_needed opt in, each gets one invitation. Joining is optional.'),
    _Action(
      'Post and count me in'.t,
      chat.waiting
          ? null
          : () async {
              final ok = await chat.start(_needed, _minutes, activity: _activity.text);
              if (!mounted) return;
              if (ok) _activity.clear();
              setState(() {
                _planning = !ok;
                _feedback = ok ? 'Gathering posted' : 'Couldn’t post. Check this room and try again.';
              });
            },
      strong: true,
    ),
  ];
}

/// Never infer speech from the relay's occupancy list. Only a local call
/// supplies audio levels. Repaint this strip alone as levels change.
class _Activity extends StatelessWidget {
  const _Activity(this.chat, {this.onJoin});
  final LiveChat chat;
  final VoidCallback? onJoin;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final session = Voice.instance.session;
    final call = chat.voice.isNotEmpty;
    final people = call ? chat.voice : chat.writers;
    final names = {if (call) for (final id in people.take(3)) id: chat.name(id)};
    final count = people.length;
    final status = call
        ? '$count in voice'
        : chat.mentioned
        ? 'You were mentioned'.t
        : count > 1
        ? '$count writers in the last 5 min'
        : count == 1
        ? '1 writer in the last 5 min'.t
        : 'Gathering'.t;
    Widget strip(Map<String, double> levels) {
      final speaking = core.screenLiveSpeaker(
        active: call && chat.inCall && session != null, threshold: RippleAvatar.talking,
        people: [
          if (session != null && call)
            for (final id in people)
              (id: id, muted: id == chat.room.me ? session.muted : session.members[id]?.muted ?? false,
                level: levels[id == chat.room.me ? 'me' : id] ?? 0.0),
        ],
      );
      final detail = speaking != null
          ? '${chat.name(speaking)} speaking'
          : call
          ? '${names.values.join(', ')}${count > 3 ? ' +${count - 3}' : ''}'
          : '';
      return Row(
        children: [
          AppIcon(call ? Lucide.audioLines : LucideMore.messageCircle, size: 17, color: chat.active ? t.mint : t.mutedInk),
          const SizedBox(width: 9),
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 1,
              children: [
                Text(status, style: t.liveText(13, muted: true)),
                if (detail.isNotEmpty)
                  Text(
                    detail,
                    style: t.liveText(14, bold: true).copyWith(color: t.mint),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          if (onJoin != null) ...[const SizedBox(width: 6), _Action('Join'.t, onJoin, icon: LucideMore.headphones, strong: true)],
        ],
      );
    }

    return Container(
      padding: onJoin == null ? const EdgeInsets.symmetric(horizontal: 14, vertical: 12) : const EdgeInsetsDirectional.fromSTEB(14, 6, 6, 6),
      decoration: BoxDecoration(color: t.tray, borderRadius: BorderRadius.circular(12)),
      child: call && chat.inCall && session != null
          ? ValueListenableBuilder<Map<String, double>>(valueListenable: callLevels(session), builder: (context, levels, _) => strip(levels))
          : strip(const {}),
    );
  }
}

String _words(HangoutMessage m) => m.extras ? m.summary : '“${m.summary}”';

/// Keep names, times and text independent. A new minute shouldn't redraw
/// the card's controls, and a new message rarely changes all three times.
typedef _Line = ({String name, String text, String time});
typedef _Field = (int, String Function(_Line));

class _Excerpts extends InheritedModel<_Field> {
  const _Excerpts({required this.lines, required super.child});
  final List<_Line> lines;

  static String? read(BuildContext context, int i, String Function(_Line) field) {
    final data = InheritedModel.inheritFrom<_Excerpts>(context, aspect: (i, field));
    return data == null ? null : field(data.lines[i]);
  }

  @override
  bool updateShouldNotify(_Excerpts oldWidget) => !listEquals(lines, oldWidget.lines);

  @override
  bool updateShouldNotifyDependent(_Excerpts oldWidget, Set<_Field> dependencies) =>
      lines.length != oldWidget.lines.length || dependencies.any((key) => key.$2(lines[key.$1]) != key.$2(oldWidget.lines[key.$1]));
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.chat, required this.messages});
  final LiveChat chat;
  final List<HangoutMessage> messages;
  static String _name(_Line line) => line.name;
  static String _text(_Line line) => line.text;
  static String _time(_Line line) => line.time;

  // Each incoming message can replace all three authors and previews.
  // Let the field listener update the paragraph directly. Preserve the
  // inherited style, system scaling and accessibility weight.
  Widget _field(int index, String Function(_Line) read, String fallback, TextStyle style, int lines) {
    return Builder(builder: (context) {
      final inherited = DefaultTextStyle.of(context);
      var effective = inherited.style.merge(style);
      if (MediaQuery.boldTextOf(context)) effective = effective.merge(const TextStyle(fontWeight: FontWeight.bold));
      return RichText(
        text: TextSpan(text: _Excerpts.read(context, index, read) ?? fallback, style: effective),
        textScaler: MediaQuery.textScalerOf(context),
        textAlign: inherited.textAlign ?? TextAlign.start,
        softWrap: inherited.softWrap,
        textWidthBasis: inherited.textWidthBasis,
        textHeightBehavior: inherited.textHeightBehavior,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      children: [
        for (final (i, m) in messages.indexed)
          Stack(
            children: [
              if (i < messages.length - 1) PositionedDirectional(start: 16, top: 34, bottom: 0, width: 2, child: ColoredBox(color: t.line)),
              Padding(
                padding: EdgeInsets.only(bottom: i == messages.length - 1 ? 0 : 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Badge(
                      t.tint(i),
                      AppIcon(
                        m.voice
                            ? Lucide.audioLines
                            : m.from == chat.room.me
                            ? Lucide.send
                            : LucideMore.messageCircle,
                        size: 16,
                        color: t.tint(i),
                        wash: false,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: _field(i, _name, chat.name(m.from), t.liveText(13, bold: true), 1),
                              ),
                              const SizedBox(width: 6),
                              Builder(builder: (context) => Text(_Excerpts.read(context, i, _time) ?? clock(DateTime.fromMillisecondsSinceEpoch(m.at)), style: t.liveText(12, muted: true))),
                            ],
                          ),
                          const SizedBox(height: 3),
                          _field(i, _text, _words(m), t.liveText(14), 2),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.tint, this.child);
  final Color tint;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: 34,
    height: 34,
    alignment: Alignment.center,
    decoration: BoxDecoration(shape: BoxShape.circle, color: tint.withValues(alpha: .11)),
    child: child,
  );
}

class _Footer extends StatelessWidget {
  const _Footer({required this.title, required this.detail, required this.narrow, required this.actions});
  final String title;
  final String detail;
  final bool narrow;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: t.liveText(14, bold: true)),
        const SizedBox(height: 2),
        Text(detail, style: t.liveText(12, muted: true), maxLines: 2, overflow: TextOverflow.ellipsis),
      ],
    );
    if (actions.isEmpty) return words;
    final buttons = Wrap(alignment: WrapAlignment.spaceBetween, spacing: 10, runSpacing: 4, children: actions);
    if (narrow && actions.length > 1) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [words, const SizedBox(height: 8), buttons]);
    }
    return LayoutBuilder(
      builder: (context, bounds) => Row(
        children: [
          Expanded(child: words),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: bounds.maxWidth * (actions.length == 1 ? .44 : .6)),
            child: buttons,
          ),
        ],
      ),
    );
  }
}

/// The same opt-in and withdrawal controls inside the original chat message.
class GatheringBubble extends StatelessWidget {
  const GatheringBubble({super.key, required this.room, required this.message, required this.maxWidth});
  final HangoutRoom room;
  final HangoutMessage message;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => _Watching(
    room: room,
    builder: (context) {
      final t = context.tokens;
      final chat = LiveChat.read(room);
      final g = chat?.gathering(message);
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: math.min(maxWidth, t.lenOf('22rem'))),
        child: chat != null && g != null
            ? _Poster(chat, g, message.text)
            : _Frame(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(message.text, style: t.liveText(16, bold: true)),
                const _Hint('Gathering unavailable'),
              ])),
      );
    },
  );
}

/// A gathering as a poster: how many it takes, very large, filled from its foot with the colours of those who are in.
/// Full, there are enough.
class _Poster extends StatelessWidget {
  const _Poster(this.chat, this.g, this.words);
  final LiveChat chat;
  final GatheringState g;
  final String words;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, coming = g.ended ? const <String>[] : g.tally.people.first, needed = g.goal.needed;
    final size = needed > 9 ? 190.0 : 250.0;
    return _Frame(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(children: [
          PositionedDirectional(end: 6, top: -size * .16, child: ExcludeSemantics(child: LightsOf(
            room: chat.room, ids: coming, most: 6, ground: t.surface, plain: t.mint,
            builder: (context, lights) => TweenAnimationBuilder<double>(
              tween: Tween(end: math.min(1, coming.length / needed)),
              duration: Pace.time(context, 600),
              curve: Pace.arrive,
              builder: (_, level, child) => ShaderMask(
                blendMode: BlendMode.srcIn,
                shaderCallback: (r) {
                  // The figure stands between these two in its line.
                  final foot = r.height * .865, head = r.height * .135, faint = t.liveInk.withValues(alpha: .1);
                  final full = [if (lights.isEmpty) faint else if (lights.length == 1) lights.first, ...lights], top = level.clamp(.0001, 1.0);
                  return ui.Gradient.linear(Offset(0, foot), Offset(0, head), [...full, faint, faint], [
                    for (var i = 0; i < full.length; i++) full.length == 1 ? 0 : top * i / (full.length - 1),
                    math.min(1, top + .012), 1,
                  ]);
                },
                child: child,
              ),
              child: Text('$needed', key: const ValueKey('gathering-figure'), textScaler: TextScaler.noScaling, style: bigText(t, size, 800, t.liveInk, height: 1)),
            ),
          ))),
          Padding(
            padding: EdgeInsetsDirectional.only(top: size * .5),
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [t.surface, t.surface.withValues(alpha: .94), t.surface.withValues(alpha: 0)], stops: const [0, .62, 1])),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 54, 18, 16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                  Text(words, maxLines: 5, overflow: TextOverflow.ellipsis, style: bigText(t, 24, 700, t.liveInk, height: 1.12)),
                  _Hint(_standing(chat, g)),
                  // Those who are in, and the way in or out.
                  LayoutBuilder(builder: (context, box) {
                    final action = _comingOrNot(chat, g);
                    return Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 10, children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Standing(room: chat.room, ids: coming, face: 30, ring: t.surface, most: standingIn(box.maxWidth * .5, 30)),
                      ),
                      ?action,
                    ]);
                  }),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// How a gathering stands: "Group ready · 4/4 · 12m left".
String _standing(LiveChat chat, GatheringState g) {
  final minutes = ((g.goal.until - g.now) / 60000).ceil();
  final label = g.ended
      ? 'Ended'.t
      : !chat.connected
      ? 'Connecting…'.t
      : g.ready
      ? (g.mine ? 'Your group is ready'.t : 'Group ready'.t)
      : 'I’m in if…'.t;
  return '$label · ${g.count}/${g.goal.needed}${g.ended ? '' : ' · ${minutes}m left'}';
}

/// Its one button, while there is anything to say yes or no to.
Widget? _comingOrNot(LiveChat chat, GatheringState g) => core.liveVote(
  connected: chat.connected, ended: g.ended, mine: g.mine, reviewed: g.mine, present: true, comment: chat.room.mayComment,
) == null ? null : _Action(g.mine ? 'Withdraw'.t : 'Count me in'.t, () {
  final latest = chat.refresh();
  final state = latest?.gathering(g.message);
  if (latest == null || state == null) return;
  final ballot = core.liveVote(
    connected: latest.connected, ended: state.ended, mine: state.mine, reviewed: g.mine,
    present: core.screenPersonIndex([for (final m in latest.room.messages) m.id], g.message.id) != null, comment: latest.room.mayComment,
  );
  if (ballot != null) latest.room.vote(g.message, ballot);
});

class _Headcount extends StatelessWidget {
  const _Headcount(this.chat, this.g);
  final LiveChat chat;
  final GatheringState g;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final action = _comingOrNot(chat, g);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Hint(_standing(chat, g)),
        SizedBox(height: t.space(1)),
        Row(
          children: [
            for (var i = 0; i < g.goal.needed; i++)
              Expanded(
                child: Container(
                  height: 4,
                  margin: const EdgeInsetsDirectional.only(end: 2),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(2), color: i < g.count && !g.ended ? t.mint : t.line),
                ),
              ),
          ],
        ),
        if (action != null) ...[SizedBox(height: t.space(2)), action],
      ],
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.words);
  final String words;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.only(top: t.space(2), bottom: t.space(1)),
      child: Text(words.t, style: t.liveText(12, muted: true)),
    );
  }
}

/// Shared light and dark surfaces from the Follow this topic and Live Chat
/// concepts. Uplink's typeface and the user's text scale still apply.
extension _LiveStyle on Tokens {
  Color get surface => isDark ? const Color(0xff1b1d23) : const Color(0xffffffff);
  Color get liveInk => isDark ? const Color(0xfff4f6fb) : const Color(0xff181a21);
  Color get mutedInk => isDark ? const Color(0xffb0b5c2) : const Color(0xff555d6c);
  Color get line => isDark ? const Color(0xff363942) : const Color(0xffe1e4eb);
  Color get tray => isDark ? const Color(0xff252831) : const Color(0xfff2f4f9);
  Color get mint => isDark ? const Color(0xff7be5c5) : const Color(0xff007353);
  Color tint(int index) => switch (index % 3) {
    0 => isDark ? const Color(0xffd6b6ff) : const Color(0xff7549b2),
    1 => isDark ? const Color(0xffa6bdff) : const Color(0xff315bc5),
    _ => mint,
  };
  TextStyle liveText(double size, {bool muted = false, bool bold = false}) =>
      pageText(this, size, height: 1.4, weight: bold ? 'semibold' : 'regular', color: muted ? mutedInk : liveInk);
}

class _Frame extends StatelessWidget {
  const _Frame({required this.child, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(21),
        border: Border.all(color: t.line),
        boxShadow: [BoxShadow(blurRadius: 18, offset: const Offset(0, 5), color: Color(t.isDark ? 0x20000000 : 0x0e233359))],
      ),
      child: child,
    );
  }
}

class _Action extends StatelessWidget {
  const _Action(this.text, this.press, {this.strong = false, this.label, this.icon, this.link = false});
  final String text;
  final VoidCallback? press;
  final bool strong;
  final String? label;
  final LucideIcon? icon;
  final bool link;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final on = press != null && strong;
    final ink = on
        ? t.surface
        : press == null || link
        ? t.mutedInk
        : t.liveInk;
    return GlacierPressable(
      onPressed: press,
      semanticLabel: label ?? text,
      builder: (context, state) => Container(
        constraints: BoxConstraints(minHeight: t.touchLayout ? 44 : 36, minWidth: 36),
        padding: EdgeInsets.symmetric(horizontal: link ? 0 : 14, vertical: 7),
        decoration: BoxDecoration(
          color: on
              ? t.liveInk
              : link
              ? null
              : t.tray,
          borderRadius: BorderRadius.circular(50),
          border: !link && state.pressed ? Border.all(color: t.tint(1)) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[AppIcon(icon!, size: 15, color: ink, wash: false), const SizedBox(width: 6)],
            Flexible(
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: pageText(t, link ? 12 : 13, weight: link ? 'medium' : 'semibold', height: 1.2, color: ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
