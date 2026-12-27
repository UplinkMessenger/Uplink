// The pages of the topics a person follows, and the "Follow this topic" choice in a message's menu.
// What is kept of them is in lib/topics/followed_topics.dart, a file of the same name.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../circles/circles.dart' show Circles;
import '../../topics/topics.dart';
import '../../friends/buddies.dart';
import '../../inbox/inbox.dart';
import '../../inbox/merged_chats.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../sms.dart';
import '../../chat/snooze.dart';
import '../../voice/channels.dart' show Voice;
import '../../voice/hangout.dart' show HangoutMessage;
import '../../voice/recorder.dart' show CallRecorder, Recording;
import '../../voice/scribe.dart' show CallScribe, SaidLine;
import '../../voice/voice.dart' show VoiceChannel;
import '../common/boned.dart';
import '../common/common.dart';
import '../common/skeleton.dart' show Skeleton;
import '../calls/hangout_screen.dart' show HangoutScreen;
import '../calls/recording_float.dart' show showRecordingPlayback;
import '../inbox/inbox_ui.dart' show InboxChatScreen;
import 'thread.dart' show ThreadScreen;

Choice? followTextChoice(BuildContext context, int thread, Message? message) {
  if (message == null || !TopicSource.eligibleText(message) || FollowedTopics.owner == null) return null;
  final store = FollowedTopics(AppState.of(context));
  return Choice('Follow this topic', Lucide.bookmark, () async {
    final source = await FollowedTopics.readText(thread, message.key);
    if (!context.mounted || !store.active) return;
    // Message IDs and timestamps survive edits. Follow only the revision
    // that was visible when the user opened the message menu.
    if (source == null || !core.screenTopicAttach(
      at: source.ref.at, shown: message.date.millisecondsSinceEpoch,
      current: TopicSource.text(source.conversation!, message)?.ref.version, expected: source.ref.version,
    )) {
      toast(context, 'This message is unavailable for topics.');
      return;
    }
    openFollowedTopics(context, store: store, attach: source.ref);
  });
}

Choice? followInboxChoice(BuildContext context, InboxNetwork network, String chat, InboxMessage? message) {
  if (message == null || FollowedTopics.owner == null) return null;
  if (network is MergedChats) {
    final key = MergedChats.split(message.id);
    if (key == null) return null;
    final members = network.membersOf(chat);
    final memberIndex = core.threadIndex([for (final m in members) m.address], key.$1);
    if (memberIndex == null) return null;
    final member = members[memberIndex];
    final n = member.network;
    if (n == null) {
      return followTextChoice(context, member.text!.id, network.originalText(key.$1, key.$2));
    }
    final messages = n.shownMessages(member.chatId);
    final index = core.threadIndex([for (final m in messages) m.id], key.$2);
    final original = index == null ? null : messages[index];
    return followInboxChoice(context, n, member.chatId, original);
  }
  final source = TopicSource.linked(network, chat, message);
  return _choice(context, source);
}

Choice? followSpaceChoice(BuildContext context, VoiceChannel c, HangoutMessage? m) =>
    m == null || FollowedTopics.owner == null ? null : _choice(context, TopicSource.inSpace(c, m));

void followMoment(BuildContext context, Recording recording, SaidLine line) {
  final source = TopicSource.moment(recording, line);
  if (source == null || FollowedTopics.owner == null) {
    toast(context, 'This recording is unavailable for topics.');
    return;
  }
  openFollowedTopics(context, attach: source.ref);
}

Choice? _choice(BuildContext context, TopicSource? source) {
  if (source == null) return null;
  final store = FollowedTopics(AppState.of(context));
  return Choice('Follow this topic', Lucide.bookmark, () {
    if (context.mounted && store.active) openFollowedTopics(context, store: store, attach: source.ref);
  });
}

void openFollowedTopics(BuildContext context, {FollowedTopics? store, TopicRef? attach, String? name}) {
  final topics = store ?? FollowedTopics(AppState.of(context));
  push<void>(context, (_) => name == null ? _Topics(topics, attach) : _Timeline(topics, name));
}

class _Action extends StatelessWidget {
  const _Action(this.label, this.press, {this.selected = false, this.icon, this.detail});
  final String label;
  final VoidCallback press;
  final bool selected;
  final LucideIcon? icon;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlacierPressable(
      semanticLabel: label,
      onPressed: press,
      builder: (context, state) => Container(
        constraints: const BoxConstraints(minHeight: 42),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: t.color(selected || state.focused ? 'app-accent' : 'app-rule')),
          color: selected
              ? t.color('app-accent').withValues(alpha: .10)
              : t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[AppIcon(icon!, size: 16, color: t.color('app-accent')), const SizedBox(width: 8)],
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: pageText(t, t.fontSize('sm'), weight: 'semibold'),
                  ),
                  if (detail != null) _Note(detail!),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.words);
  final String words;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Text(words, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.45));
  }
}

List<core.DashboardBadge> _badges(TopicSuggestions suggestions, Iterable<FollowedTopic> topics, {bool strip = false}) =>
    core.dashboardTopics([
      for (final topic in topics) (
        name: topic.name, suggest: topic.suggest, changes: suggestions.changesFor(topic.name), suggestions: suggestions.forTopic(topic.name).length,
      ),
    ], strip);

String? _label(core.DashboardBadge badge) => switch (badge.label) {
  'paused' => 'Suggestions paused'.t,
  'changes' => badge.count == 1 ? '1 possible change'.t : '{n} possible changes'.tf({'n': badge.count}),
  'suggestions' => badge.count == 1 ? '1 suggestion'.t : '{n} suggestions'.tf({'n': badge.count}),
  _ => null,
};

String? _status(TopicSuggestions suggestions, FollowedTopic topic) => _label(_badges(suggestions, [topic]).single);

/// Only names and review counts belong on the dashboard. Quotes stay in the topic.
class FollowedTopicStrip extends StatelessWidget {
  const FollowedTopicStrip({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context);
    final suggestions = TopicSuggestions.of(app);
    return ListenableBuilder(
      listenable: suggestions,
      builder: (context, _) {
        final store = FollowedTopics(app);
        final topics = store.all;
        if (topics.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _Action('Followed topics'.t, () => openFollowedTopics(context), icon: Lucide.bookmark),
              for (final topic in _badges(suggestions, topics, strip: true))
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 235),
                  child: _Action(
                    topic.name,
                    () => openFollowedTopics(context, store: store, name: topic.name),
                    detail: _label(topic),
                    selected: topic.selected,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Topics extends StatefulWidget {
  const _Topics(this.store, this.attach);
  final FollowedTopics store;
  final TopicRef? attach;
  @override
  State<_Topics> createState() => _TopicsState();
}

class _TopicsState extends State<_Topics> {
  late final _suggestions = TopicSuggestions.of(widget.store.app);
  late final _updates = Listenable.merge([widget.store.app, FollowedTopics.accounts, _suggestions]);
  String _name = '';
  bool _saving = false;

  Future<void> _choose(String name) async {
    if (_saving || !widget.store.active) return;
    final ref = widget.attach;
    if (ref == null) {
      openFollowedTopics(context, store: widget.store, name: name);
      return;
    }
    if (core.screenTopicWords(name) == null) {
      toast(context, 'Give your topic a name.');
      return;
    }
    _saving = true;
    final added = await widget.store.attach(name, ref);
    _saving = false;
    if (!mounted) return;
    if (!added) {
      toast(context, 'The source changed or is unavailable. Open it again to follow.');
      return;
    }
    toast(context, 'Saved in Followed topics');
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _updates,
    builder: (context, _) {
      final topics = widget.store.all;
      final saving = widget.attach != null;
      return GhostPage(
        title: saving ? 'Follow this topic' : 'Followed topics',
        body: !widget.store.active
            ? const _Unavailable()
            : _Body([
                _Note(
                  'Uplink looks for related messages and possible changes in recent chats and saved call transcripts on this device. You can pause suggestions for each topic.'
                      .t,
                ),
                if (saving) ...[
                  GlacierInput(
                    placeholder: 'Friday’s show'.t,
                    ariaLabel: 'Topic name'.t,
                    maxLength: 80,
                    onChange: (v) => _name = v,
                    onSubmitted: _choose,
                  ),
                  _Action('Save topic'.t, () => _choose(_name), icon: Lucide.plus),
                ],
                if (!saving && topics.isEmpty) _Note('Open a message menu or a Chat Map section and choose “Follow this topic”.'.t),
                if (saving && topics.isNotEmpty) _Note('Or add to a topic'.t),
                for (final topic in topics)
                  _Action(
                    topic.name,
                    () => _choose(topic.name),
                    icon: saving ? Lucide.plus : Lucide.bookmark,
                    detail:
                        _status(_suggestions, topic) ??
                        (topic.refs.length == 1 ? '1 source'.t : '{n} sources'.tf({'n': topic.refs.length})),
                  ),
              ]),
      );
    },
  );
}

class _Unavailable extends StatelessWidget {
  const _Unavailable();
  @override
  Widget build(BuildContext context) => const Center(child: Tr('This topic is unavailable.'));
}

class _Body extends StatelessWidget {
  const _Body(this.children, {this.controller});
  final List<Widget> children;
  final ScrollController? controller;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    controller: controller,
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 48),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final widget in children) Padding(padding: const EdgeInsets.only(bottom: 12), child: widget)],
        ),
      ),
    ),
  );
}

/// The ground a message or a call's line stands on.
class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;

  /// [count] of them while they are read, as a message is drawn.
  static Widget bones(BuildContext context, int count) {
    final t = context.tokens;
    return Skeleton(
      label: 'Checking sources…',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          for (var i = 0; i < count; i++)
            Boned.part(
              child: _Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(boneWords(20, i), style: pageText(t, t.fontSize('md'), weight: 'semibold')),
                    _Note(boneWords(16, i + 2)),
                    const SizedBox(height: 8),
                    Text(boneWords(48, i + 4), style: pageText(t, t.fontSize('md'), height: 1.4)),
                    const SizedBox(height: 10),
                    _Action('Open original'.t, () {}, icon: Lucide.arrowUp),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.color('app-paper-2'),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: t.color('app-rule')),
      ),
      child: child,
    );
  }
}

class _Timeline extends StatefulWidget {
  const _Timeline(this.store, this.name);
  final FollowedTopics store;
  final String name;
  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> {
  final _picked = <String>{};
  final _scroll = ScrollController();
  late final _suggestions = TopicSuggestions.of(widget.store.app);
  List<TopicHit> _hits = [];
  String? _review;
  late final _updates = Listenable.merge([
    FollowedTopics.accounts,
    widget.store.app,
    Buddies.instance,
    Snoozed.instance,
    _suggestions,
    // Confirming a suggestion can introduce another network while this
    // page (or its draft) is still open.
    ...Inbox.instance.networks.where((n) => n is! MergedChats),
    Voice.instance,
    Circles.instance,
    CallRecorder.instance,
    CallScribe.instance,
  ]);
  late final StreamSubscription<int> _texts;
  Map<String, TopicSource?>? _rows;
  _DraftGuard? _draftGuard;
  int _generation = 0;
  bool _initial = true;

  @override
  void initState() {
    super.initState();
    _updates.addListener(_refresh);
    _texts = Sms.instance.changes.stream.listen((thread) {
      final current = _rows;
      if (current != null && core.topicTextChanged(
        thread: thread, providers: [for (final s in current.values) s?.ref.provider], chats: [for (final s in current.values) s?.ref.chat],
      )) {
        _refresh();
      }
    });
    _refresh();
  }

  @override
  void dispose() {
    _updates.removeListener(_refresh);
    _texts.cancel();
    _scroll.dispose();
    super.dispose();
  }

  FollowedTopic? get _topic => widget.store.named(widget.name);

  Future<void> _refresh() async {
    final ticket = ++_generation;
    final topic = _topic;
    if (topic == null) {
      _draftGuard?.value = false;
      if (mounted) setState(() => _rows = null);
      return;
    }
    final hits = topic.suggest ? _suggestions.forTopic(topic.name) : const <TopicHit>[];
    final rows = await widget.store.resolveAll([...topic.refs, for (final h in hits) h.ref]);
    if (!mounted || !widget.store.active || _generation != ticket) return;
    _draftGuard?.check(topic, rows);
    setState(() {
      _rows = rows;
      final view = core.topicRefreshSelection(
        initial: _initial, refs: [for (final r in topic.refs) r.id],
        available: [for (final e in rows.entries) if (e.value != null) e.key], picked: _picked.toList(),
        hits: [for (final h in hits) (
          current: rows[h.ref.id]?.ref.version, version: h.ref.version, before: h.before?.version, held: rows[h.before?.id]?.ref.version,
        )],
      );
      _hits = [for (final i in view.hits) hits[i]];
      _picked..clear()..addAll(view.picked);
      _initial = false;
    });
  }

  void _select(String id) => setState(() {
    final picked = core.topicToggleSelection(_picked.toList(), id);
    _picked..clear()..addAll(picked);
    if (_picked.length == 2 && _scroll.hasClients) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    }
  });

  Future<void> _open(TopicRef ref) async {
    final source = await widget.store.resolve(ref);
    if (!mounted) return;
    if (source == null || source.ref.version != ref.version) {
      _refresh();
      toast(context, 'The source changed or is unavailable.');
      return;
    }
    _openChat(context, widget.store, source);
  }

  void _remove([TopicRef? ref]) {
    showChoices(
      context,
      title: ref == null ? 'Stop following this topic?' : 'Remove this source?',
      choices: [
        Choice('Remove', Lucide.trash2, () {
          if (!mounted) return;
          widget.store.remove(widget.name, ref);
          if (_topic == null) Navigator.of(context).pop();
        }, danger: true),
      ],
    );
  }

  Widget _pause(FollowedTopic topic) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: _Action(
      topic.suggest ? 'Pause suggestions'.t : 'Resume suggestions'.t,
      () => widget.store.suggestions(widget.name, !topic.suggest),
      detail: _status(_suggestions, topic),
    ),
  );

  Widget _quote(TopicSource s, {String? heading, bool edited = false, bool select = false, bool suggested = false}) {
    final t = context.tokens;
    final at = messageWhen(DateTime.fromMillisecondsSinceEpoch(s.ref.at));
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (heading != null)
            Text(
              heading,
              style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-accent')),
            ),
          Text(s.destination, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
          _Note([if (s.author.isNotEmpty && s.author != s.title) s.author, at, if (edited) 'Edited since saved'.t].join(' · ')),
          const SizedBox(height: 8),
          Text(s.words, style: pageText(t, t.fontSize('md'), height: 1.4)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _Action('Open original'.t, () => _open(s.ref), icon: Lucide.arrowUp),
              if (select)
                _Action(
                  _picked.contains(s.ref.id) ? 'Selected'.t : 'Compare'.t,
                  () => _select(s.ref.id),
                  selected: _picked.contains(s.ref.id),
                ),
              if (edited)
                _Action('Mark edit reviewed'.t, () async {
                  final ok = await widget.store.reviewEdit(widget.name, s.ref);
                  if (!mounted) return;
                  if (!ok) toast(context, 'The source changed or is unavailable.');
                  _refresh();
                }),
              if (suggested) ...[
                _Action('Add to timeline'.t, () async {
                  final ok = await widget.store.attach(widget.name, s.ref, suggestion: true);
                  if (!mounted) return;
                  if (!ok) toast(context, 'The source changed or is unavailable.');
                  _refresh();
                }, icon: Lucide.plus),
                _Action('Dismiss'.t, () => widget.store.dismiss(widget.name, s.ref)),
              ] else
                IconTap(label: 'Remove source', icon: Lucide.trash2, onPressed: () => _remove(s.ref)),
            ],
          ),
        ],
      ),
    );
  }

  List<core.TopicChoice> _choices(List<TopicSource> sources) => [
    for (final s in sources) (id: s.ref.id, version: s.ref.version, at: s.ref.at, draft: s.canDraft),
  ];

  Widget _comparison(
    FollowedTopic topic,
    TopicSource a,
    TopicSource b,
    bool confirmed,
    List<TopicSource> sources, {
    bool suggestion = false,
  }) {
    final plan = core.topicDraftRoutes(
      versions: [for (final ref in topic.refs) ref.version], sources: _choices(sources),
      first: a.ref.version, second: b.ref.version, at: b.ref.at, suggestion: suggestion,
    );
    final first = _quote(a, heading: 'Earlier'.t, edited: plan.changedFirst);
    final second = _quote(b, heading: 'Later'.t, edited: plan.changedSecond, suggested: suggestion);
    final destinations = [for (final i in plan.destinations) sources[i]];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) => box.maxWidth >= 540
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: first),
                    const SizedBox(width: 10),
                    Expanded(child: second),
                  ],
                )
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [first, const SizedBox(height: 8), second]),
        ),
        const SizedBox(height: 10),
        if (confirmed) ...[
          _Note(
            destinations.isEmpty
                ? 'Change confirmed. Add an earlier direct message you sent to draft an update.'.t
                : destinations.length == 1 && destinations.single == a
                ? 'Change confirmed. You sent the earlier message to {who} on {where}.'.tf({'who': a.title, 'where': a.via})
                : 'Change confirmed. Choose who to update.'.t,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final d in destinations)
                _Action(
                  'Draft update'.t,
                  () => _draft(a, b, d),
                  icon: Lucide.pencil,
                  selected: true,
                  detail: 'To {who} on {where}'.tf({'who': d.title, 'where': d.via}),
                ),
              _Action('Undo confirmation'.t, () => widget.store.undoChange(widget.name)),
            ],
          ),
        ] else if (a.ref.at < b.ref.at) ...[
          _Note('Does the later message correct the earlier one? Leave proposals unconfirmed.'.t),
          const SizedBox(height: 10),
          _Action(
            'Confirm change'.t,
            () async {
              final ok = await widget.store.confirm(widget.name, a.ref, b.ref, suggestion: suggestion);
              if (!mounted) return;
              if (!ok) toast(context, 'Review the sources again before confirming.');
              _refresh();
            },
            icon: Lucide.check,
            selected: true,
          ),
        ] else
          _Note('The sources have the same timestamp. Choose an earlier message.'.t),
      ],
    );
  }

  Future<void> _draft(TopicSource a, TopicSource b, TopicSource recipient) async {
    final change = (earlier: a.ref.version, later: b.ref.version);
    final guard = _draftGuard = _DraftGuard(change, recipient.ref);
    await push<void>(context, (_) => _Review(store: widget.store, name: widget.name, guard: guard, recipient: recipient));
    _draftGuard = null;
    guard.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final topic = _topic;
    final rows = _rows;
    final sources = [for (final ref in topic?.refs ?? <TopicRef>[]) ?rows?[ref.id]];
    final change = topic?.change;
    final plan = core.topicComparison((
      count: topic?.refs.length ?? 0, sources: _choices(sources), picked: _picked.toList(),
      earlier: change?.earlier, later: change?.later, reviewing: _review,
      hits: [for (final h in _hits) (version: h.ref.version, change: h.before != null, flagged: h.flag != null)],
    ));
    final a = plan.earlier == null ? null : sources[plan.earlier!];
    final b = plan.later == null ? null : sources[plan.later!];
    final pair = [for (final i in plan.pair) sources[i]];
    final confirmed = a != null && b != null;
    final changes = [for (final i in plan.alternatives) _hits[i]];
    final review = plan.review == null ? null : _hits[plan.review!];
    final compact = plan.compact;
    return GhostPage(
      title: widget.name,
      actions: [
        IconTap(
          icon: Lucide.refreshCw,
          label: 'Refresh sources',
          onPressed: () {
            _suggestions.refresh();
            _refresh();
          },
        ),
        IconTap(icon: Lucide.trash2, label: 'Stop following', onPressed: _remove),
      ],
      body: topic == null
          ? const _Unavailable()
          : rows == null
          ? _Body([_pause(topic), _Card.bones(context, topic.refs.length.clamp(1, 4))])
          : _Body([
              _pause(topic),
              if (review != null) ...[
                Text(
                  'Possible change · {kind}'.tf({'kind': review.flag!}),
                  style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-accent')),
                ),
                _comparison(topic, rows[review.before!.id]!, rows[review.ref.id]!, false, sources, suggestion: true),
                if (confirmed) _Action('Back to confirmed change'.t, () => setState(() => _review = null)),
              ] else if (confirmed)
                _comparison(topic, a, b, true, sources)
              else ...[
                if (change != null) _Note('A source changed or is unavailable. Review the change again before drafting.'.t),
                if (pair.length == 2)
                  _comparison(topic, pair.first, pair.last, false, sources)
                else
                  _Note(
                    sources.length < 2
                        ? (topic.suggest
                              ? 'Possible changes will appear here for review.'.t
                              : 'Follow another message to compare details.'.t)
                        : 'Select two messages to compare. Start with a message you sent to draft an update.'.t,
                  ),
              ],
              for (final h in changes)
                _Action(
                  'Possible change · {kind}'.tf({'kind': h.flag!}),
                  () {
                    setState(() => _review = h.ref.version);
                    _scroll.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
                  },
                  detail: rows[h.ref.id]!.destination,
                  selected: true,
                ),
              if (!compact) ...[
                Text('Timeline'.t, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
                for (final ref in topic.refs)
                  if (rows[ref.id] case final s?)
                    _quote(s, edited: s.ref.revision != ref.revision, select: plan.selectable)
                  else
                    _Action('Source unavailable'.t, () => _remove(ref), icon: Lucide.trash2, detail: 'Tap to remove this reference.'.t),
              ],
              if (plan.related.isNotEmpty) ...[
                Text('Related messages and calls'.t, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
                for (final i in plan.related) _quote(rows[_hits[i].ref.id]!, suggested: true),
              ],
            ], controller: _scroll),
    );
  }
}

/// A lost source closes both review and composer, even if the destination
/// itself is still available. A new review is needed after access returns.
class _DraftGuard extends ValueNotifier<bool> {
  _DraftGuard(this.change, this.recipient) : super(true);
  final TopicChange change;
  final TopicRef recipient;

  void check(FollowedTopic topic, Map<String, TopicSource?> rows) {
    value = core.topicReviewLive(
      open: value, same: topic.change == change, earlier: change.earlier, later: change.later, recipient: recipient.version,
      available: [for (final s in rows.values) s?.ref.version], allowed: rows[recipient.id]?.canDraft == true,
    );
  }
}

/// A blank field is the only source of outgoing words. No interpolation of
/// message text, reply headers, contact names, links or the private label.
class _Review extends StatefulWidget {
  const _Review({required this.store, required this.name, required this.guard, required this.recipient});
  final FollowedTopics store;
  final String name;
  final _DraftGuard guard;
  final TopicSource recipient;
  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  String _words = '';
  bool _busy = false;

  Future<void> _prepare() async {
    if (_busy) return;
    final words = core.screenTopicWords(_words);
    if (words == null) {
      toast(context, 'Write the corrected details first.');
      return;
    }
    _busy = true;
    final recipient = await widget.store.destination(widget.name, widget.guard.change, to: widget.recipient.ref);
    _busy = false;
    if (!mounted) return;
    final guard = widget.guard.value;
    final unchanged = words == core.screenTopicWords(_words);
    final allowed = core.screenTopicTarget(
      guard: guard, unchanged: unchanged,
      sameDestination: recipient?.destination == widget.recipient.destination,
      sameNetwork: recipient?.network == widget.recipient.network,
    );
    if (recipient == null || !allowed) {
      if (guard && unchanged) toast(context, 'Review the topic again. The destination or a source changed.');
      return;
    }
    await _openChat(
      context,
      widget.store,
      recipient,
      draft: words,
      guard: widget.guard,
      valid: () async =>
          widget.guard.value &&
          (await widget.store.destination(widget.name, widget.guard.change, to: recipient.ref))?.ref.version == recipient.ref.version,
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final recipient = widget.recipient;
    return ListenableBuilder(
      listenable: Listenable.merge([FollowedTopics.accounts, recipient.network, widget.guard]),
      builder: (context, _) {
        final n = recipient.network;
        final live = _sourceLive(recipient, n, revision: true);
        return GhostPage(
          title: 'Draft update',
          body: !widget.store.active || !live || !widget.guard.value
              ? const _Unavailable()
              : _Body([
                  Text(recipient.destination, style: pageText(context.tokens, context.tokens.fontSize('lg'), weight: 'semibold')),
                  _Note('From {account}'.tf({'account': recipient.fromAccount})),
                  GlacierInput(
                    placeholder: 'Write just the corrected details'.t,
                    ariaLabel: 'Corrected details'.t,
                    maxLength: core.screenTopicWordLimit(),
                    onChange: (s) => setState(() => _words = s),
                  ),
                  _Note('Only your words will appear in the composer. You can review them there before sending.'.t),
                  if (core.screenTopicWords(_words) case final words?) Text(words, style: pageText(context.tokens, context.tokens.fontSize('md'))),
                  _Action('Open draft for {to}'.tf({'to': recipient.destination}), _prepare, icon: Lucide.pencil, selected: true),
                ]),
        );
      },
    );
  }
}

/// Re-read only candidate messages for the selected provider ID. A draft
/// requires the same revision. A page may still show an edit of the source.
bool _sourceLive(TopicSource source, InboxNetwork? network, {required bool revision}) {
  final ref = source.ref;
  final ready = revision || network?.state == InboxState.ready;
  final messages = ready ? network?.shownMessages(ref.chat) ?? const <InboxMessage>[] : const <InboxMessage>[];
  final positions = core.screenTopicPositions([for (final m in messages) m.id], ref.message);
  final current = <String?>[];
  if (network != null) {
    for (final i in positions) {
      final row = TopicSource.linked(network, ref.chat, messages[i])?.ref;
      current.add(revision ? row?.version : row?.id);
    }
  }
  return core.screenTopicLive(linked: network != null, ready: ready, current: current, expected: revision ? ref.version : ref.id);
}

Future<void> _openChat(
  BuildContext context,
  FollowedTopics store,
  TopicSource source, {
  String? draft,
  _DraftGuard? guard,
  Future<bool> Function()? valid,
}) async {
  final n = source.network;
  final c = source.conversation;
  final id = source.ref.message;
  if (source.recording case final recording?) {
    return showRecordingPlayback(context, recording, start: source.line!.start);
  }
  if (source.space case final channel?) {
    return push<void>(context, (_) => HangoutScreen(channel: channel, showMessage: id));
  }
  final page = c != null
      ? ThreadScreen(thread: c.id, people: c.people, showMessage: id, draft: draft, validateDraft: valid)
      : InboxChatScreen(network: n!, chatId: source.ref.chat, showMessage: id, draft: draft, validateDraft: valid);
  // Open the real provider, never the merged chat or a global one-shot
  // handoff. Account switches must also invalidate a composer left open.
  await push<void>(
    context,
    (_) => ListenableBuilder(
      listenable: Listenable.merge([FollowedTopics.accounts, n, guard]),
      builder: (context, _) {
        if (guard?.value != false && store.active && _sourceLive(source, n, revision: false)) {
          return page;
        }
        return const GhostPage(title: 'Followed topic', body: _Unavailable());
      },
    ),
  );
}
