/// Replies: replies to choose from over the composer, and reminders to follow up. Its Needs a reply tab was taken out.
///
/// - Replies to choose from: over an empty composer, under a text that waits for an answer, three short replies that
///   fit it (a thank-you, a yes-or-no question, a plan, "where are you"); a press writes one in, to send or change.
/// - Follow up: a message's menu has Remind me, an hour from now, this evening or tomorrow morning; and after a text
///   of yours that promises something ("I'll send the photos tonight") the composer offers a reminder for when it
///   said. The reminder is a notification that opens the conversation.
///
/// - Smarter replies: where the device has a small model of its own (lib/ai/local_ai.dart: Smart Reply on
///   an Android phone, Apple Intelligence's on a Mac or an iPhone), it reads the conversation's last dozen texts and
///   its three replies take the place of the ones worked out from the words, which show first and stay where it has
///   none. And where a lot came in at once (four texts or more since the person wrote, or one long one), Summarize
///   over the composer says it in a sentence, by the same model.
///
/// All of it is worked out on the device. Nothing is sent anywhere.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../ui/look/interaction_motion.dart';
import '../art/app_icon.dart';
import '../kit/settings_type.dart';
import '../ai/local_ai.dart';
import '../ai/summary_language.dart';
import '../sms.dart';
import '../ui/dialup/dialup.dart';
import '../ui/common/common.dart';
import 'actions.dart' show pluginWallTime, pluginLocalTime, whenLabel;
import 'conversation.dart' show PluginThread;

/// Whether [text] asks something of whoever reads it.
bool asksSomething(String text) => core.messageOffers(text, 0).asks;

List<String> repliesFor(String text) => switch (core.messageOffers(text, pluginWallTime(DateTime.now())).replies) {
  core.SuggestedReplies.thanks => const ['You\'re welcome!', 'Anytime 😊', 'No problem'],
  core.SuggestedReplies.how => const ['Good, you?', 'Doing well!', 'Busy but good'],
  core.SuggestedReplies.where => const ['On my way', '5 minutes away', 'Running late, sorry!'],
  core.SuggestedReplies.call => const ['Calling now', 'Can\'t talk, text me?', 'Call you soon'],
  core.SuggestedReplies.love => const ['❤️', 'Love you too', 'Miss you too'],
  core.SuggestedReplies.birthday => const ['Thank you! 🎉', 'Thanks so much!', '😊'],
  core.SuggestedReplies.sorry => const ['No worries!', 'All good', 'It\'s okay'],
  core.SuggestedReplies.yesNo => const ['Yes', 'No', 'Let me check'],
  core.SuggestedReplies.plan => const ['Sounds good!', 'Works for me', 'Can we do later?'],
  core.SuggestedReplies.question => const ['Let me check', 'Not sure', 'I\'ll get back to you'],
  core.SuggestedReplies.date => const ['Sounds good!', 'See you then', 'Perfect'],
  core.SuggestedReplies.other => const ['👍', 'Sounds good', 'Haha'],
};

/// What a lot that came in at once says, for the model to sum up: the texts since the person last wrote, where there
/// are [catchUpFewest] or more of them, or the one text where it is [catchUpLong] characters or longer, as the model
/// reads them (`<name>: <words>` a line, or the message alone); null where there is little enough to read. Only the
/// newest lines are read.
({String text, bool message, int count})? catchUpOf(List<AiLine> recent) => core.replySummary([
  for (final line in recent) (mine: line.mine, who: line.who, text: line.text),
]);

const catchUpFewest = 4;
const catchUpLong = 400;

/// When a text of the person's own promises something ("I'll send it tonight", "will call you tomorrow"), and the
/// time it said; null where it promises nothing.
({DateTime at, String label})? promiseIn(String text, DateTime now) {
  final offers = core.messageOffers(text, pluginWallTime(now));
  if (offers.remind == null) return null;
  if (offers.later) return (at: now.add(Duration(milliseconds: offers.remind! - pluginWallTime(now))), label: 'Later');
  final event = offers.event!;
  return (at: pluginLocalTime(offers.remind!), label: whenLabel(pluginLocalTime(event.at), event.allDay, now));
}

List<({String label, DateTime at})> remindTimes(DateTime now) {
  final wall = pluginWallTime(now);
  final times = core.messageReminders(wall);
  final evening = pluginLocalTime(times[1]);
  return [
    (label: 'In an hour', at: now.add(Duration(milliseconds: times.first - wall))),
    (label: now.day == evening.day ? 'This evening' : 'Tomorrow evening', at: evening),
    (label: 'Tomorrow morning', at: pluginLocalTime(times[2])),
  ];
}

class RepliesPlugin extends UplinkPlugin {
  const RepliesPlugin({this.now})
      : super(
          id: 'replies',
          name: 'Replies',
          home: FeatureHome.messages,
          shelf: PluginShelf.messages,
          onByDefault: true,
        );
  final DateTime Function()? now;

  @override
  String get description => 'Replies to choose from over the composer, smarter where the device has a small AI model of its own, and reminders to follow up.';

  @override
  LucideIcon get icon => LucideMore.reply;

  // Its card and page on the Plugins page.
  // Its tags in the Marketplace, so a search by tag finds it beside the plugins from other developers.
  @override
  List<String> get labels => const ['replies'];

  @override
  String get tagline => 'Replies to choose from, and reminders to follow up.';

  @override
  List<String> get adds => const [
        'Three short replies over the composer, under a text that waits for an answer',
        'Replies that read the conversation, and Summarize when a lot came in, by the device\'s own small AI model',
        'Remind me, in a message\'s menu',
      ];

  @override
  List<PluginReach> get reaches => const [PluginReach(Lucide.messageSquare, 'The words of the conversation on the screen', 'Worked out on this device, by its own model where it has one. Nothing is sent anywhere.')];

  DateTime _now() => (now ?? DateTime.now)();

  /// Asks the phone to remind the person at [at] to follow up in [thread], and says whether it will ([when] is the
  /// time in words).
  static Future<void> _remind(PluginHost host, int thread, String who, String words, DateTime at, String when) async {
    final ok = await Sms.instance.remind(thread: thread, title: 'Follow up${who.isEmpty ? '' : ' with $who'}', body: words, at: at);
    host.say(ok ? 'I\'ll remind you ${when.toLowerCase()}' : 'Couldn\'t set the reminder');
  }

  @override
  List<SlotFill> get slots => [
        // Over the composer: replies to choose from, or a reminder after a promise.
        Slots.aboveComposer.fill((context, place, prefs) {
          final choice = core.pluginReplyChoice((
            typed: place.text.isNotEmpty,
            incoming: place.lastIn,
            outgoing: place.lastOut != null,
            suggest: prefs.flag('suggest'),
            smart: prefs.flag('smart'),
            nudge: prefs.flag('nudge'),
            remote: Sms.remote,
          ));
          final smart = choice == core.PluginReplyChoice.smart;
          if (smart || choice == core.PluginReplyChoice.quick) {
            final last = place.lastIn!;
            final newest = place.recent.lastOrNull;
            return [
              SmartReplyChips(
                key: ValueKey('replies:${place.thread}:${newest?.at}:${last.hashCode}'),
                rules: repliesFor(last),
                recent: smart ? place.recent : const [],
                catchUp: smart ? catchUpOf(place.recent) : null,
              ),
            ];
          }
          if (choice == core.PluginReplyChoice.promise) {
            final mine = place.lastOut!;
            final promise = promiseIn(mine, _now());
            if (promise != null) return [_PromiseChip(thread: place.thread, who: place.title, words: mine, at: promise.at, label: promise.label)];
          }
          return const [];
        }),
        // A message's menu: Remind me.
        Slots.messageMenu.fill((place, prefs) => !core.pluginReminders(prefs.flag('nudge'), Sms.remote)
            ? const []
            : [
                for (final t in remindTimes(_now()))
                  PluginAction(
                    label: 'Remind me ${t.label.toLowerCase()}',
                    icon: Lucide.bell,
                    reminderAt: t.at,
                    run: (host) => _remind(host, place.facts.thread, '', place.facts.text, t.at, t.label),
                  ),
              ]),
      ];

  @override
  PluginSettingsPage? get settingsPage => PluginSettingsPage(
        hue: 'blue',
        intro: 'Keeping up with the people waiting on you.',
        summary: (prefs) => [if (prefs.flag('suggest')) prefs.flag('smart') ? 'Smart suggestions' : 'Suggestions', if (prefs.flag('nudge')) 'Reminders'].join(' · '),
      );

  @override
  List<PluginSetting> get settings => const [
        PluginSetting.toggle(key: 'suggest', label: 'Replies to choose from', hint: 'Three short replies over the composer, under a text that waits for an answer.', icon: Lucide.messageSquare),
        PluginSetting.toggle(key: 'nudge', label: 'Reminders to follow up', hint: 'Remind me in a message\'s menu, and an offer after a text of yours that promises something.', icon: Lucide.bell),
        PluginSetting.toggle(
          key: 'smart',
          label: 'Smarter replies and summaries',
          hint: 'Where this device has a small AI model of its own (Smart Reply on Android, Apple Intelligence on a Mac or an iPhone), replies that read the conversation, and Summarize when a lot came in.',
          icon: Lucide.sparkles,
        ),
        PluginSetting.note(label: 'On this device only', hint: 'Worked out on the device, by its own model where it has one. Nothing is sent anywhere.', icon: Lucide.lock),
      ];
}

/// One of the rounded chips over the composer.
Widget replyChip(BuildContext context, String label, VoidCallback? onPressed, {LucideIcon? icon, String? semantic}) {
  final t = context.tokens;
  // Under the bevelled chrome (Dial-Up, Runestone) a reply is a push button like the rest of its window's, and so is
  // drawn from a resource pack's own button where the look has one.
  if (isBevelChrome(t)) return RetroButton(onPressed: onPressed, label: label, icon: icon, semanticLabel: semantic ?? 'Reply: $label', faceHeight: 36);
  return GlacierPressable(
    onPressed: onPressed,
    semanticLabel: semantic ?? 'Reply: $label',
    builder: (context, state) => Container(
      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(1) + 3),
      decoration: BoxDecoration(
        color: t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'),
        borderRadius: BorderRadius.circular(t.radius('full')),
        border: Border.all(color: t.color('app-rule')),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[AppIcon(icon, size: 14, strokeWidth: 2.2, wash: false, color: t.color('app-ink-2')), SizedBox(width: t.space(1) + 2)],
        Text(label, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink'))),
      ]),
    ),
  );
}

/// Replies to choose from: a press writes one into the composer.
class ReplyChips extends StatelessWidget {
  const ReplyChips({super.key, required this.replies, this.lead = const []});
  final List<String> replies;

  /// What goes before the replies (Summarize).
  final List<Widget> lead;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final thread = PluginThread.of(context);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(3), t.space(2)),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final w in lead) ...[w, SizedBox(width: t.space(2))],
          for (final (i, r) in replies.indexed) ...[
            replyChip(context, r, thread == null ? null : () => thread.write(r)).controlMotion(context, ControlEffect.suggestions, value: r, order: i, onInsert: true),
            SizedBox(width: t.space(2)),
          ],
        ]),
      ),
    );
  }
}

/// The replies worked out from the words at once, and the device's model's in their place once it has them
/// ([recent] is what it reads; empty for none); with Summarize before them where a lot came in ([catchUp]) and the
/// model can sum it up, and the summary over them once pressed.
class SmartReplyChips extends StatefulWidget {
  const SmartReplyChips({super.key, required this.rules, this.recent = const [], this.catchUp});
  final List<String> rules;
  final List<AiLine> recent;
  final ({String text, bool message, int count})? catchUp;

  @override
  State<SmartReplyChips> createState() => _SmartReplyChipsState();
}

class _SmartReplyChipsState extends State<SmartReplyChips> {
  LocalAi get _ai => LocalAi.instance;
  List<String>? _smart;
  String? _status;
  bool _summing = false;
  String? _summary;
  bool _shut = false;

  core.PluginReplyStrip get _strip => core.pluginReplyStrip(
    recent: widget.recent.isNotEmpty, catchUp: widget.catchUp != null, status: _status,
    summary: _summary != null, dismissed: _shut, pending: _summing,
  );

  @override
  void initState() {
    super.initState();
    SummaryLanguage.changes.addListener(_languageChanged);
    final plan = _strip;
    if (plan.request) {
      unawaited(_ai.replies(widget.recent, wanted: () => mounted).then((r) {
        if (mounted && r != null && r.isNotEmpty) setState(() => _smart = r);
      }));
    }
    if (plan.check) {
      unawaited(_ai.status().then((s) {
        if (mounted) setState(() => _status = s);
      }));
    }
  }

  void _languageChanged() {
    if (_summary != null) setState(() => _summary = null);
  }

  @override
  void dispose() {
    SummaryLanguage.changes.removeListener(_languageChanged);
    super.dispose();
  }

  Future<void> _sum() async {
    final target = SummaryLanguage.code;
    final c = widget.catchUp;
    if (c == null || !_strip.summarize) return;
    setState(() => _summing = true);
    final said = await _ai.summarize(c.text, kind: c.message ? SummaryKind.message : SummaryKind.conversation);
    if (!mounted) return;
    setState(() {
      _summing = false;
      _summary = said;
    });
    if (said == null && target == SummaryLanguage.code) toast(context, 'Couldn\'t sum that up');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = widget.catchUp;
    final plan = _strip;
    final summary = _summary;
    final replies = _smart ?? widget.rules;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (plan.show && summary != null)
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(3), 0),
          child: Container(
            padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(1), t.space(2)),
            decoration: BoxDecoration(
              color: t.color('app-paper-2'),
              borderRadius: BorderRadius.circular(t.radius('lg')),
              border: Border.all(color: t.color('app-rule')),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(top: 2), child: AppIcon(Lucide.sparkles, size: 14, strokeWidth: 2.2, wash: false, color: t.color('app-ink-2'))),
              SizedBox(width: t.space(2)),
              Expanded(
                child: Semantics(
                  label: 'Summary',
                  child: Text(summary, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink'))),
                ),
              ),
              IconTap(icon: Lucide.x, label: 'Close the summary', size: 14, onPressed: () => setState(() => _shut = true)),
            ]),
          ),
        ),
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: ReplyChips(
          key: ValueKey(replies.join('\u0000')),
          replies: replies,
          lead: [
            if (plan.offer && c != null)
              replyChip(context, _summing ? 'Summing up…' : c.message ? 'Summarize' : 'Summarize ${c.count} messages', plan.summarize ? _sum : null, icon: Lucide.sparkles, semantic: 'Summarize what came in'),
          ],
        ),
      ),
    ]);
  }
}

/// After a text of the person's that promises something: a reminder for when it said.
class _PromiseChip extends StatelessWidget {
  const _PromiseChip({required this.thread, required this.who, required this.words, required this.at, required this.label});
  final int thread;
  final String who;
  final String words;
  final DateTime at;
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(3), t.space(2)),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: GlacierPressable(
          onPressed: () async {
            final ok = await Sms.instance.remind(thread: thread, title: 'Follow up${who.isEmpty ? '' : ' with $who'}', body: words, at: at);
            if (context.mounted) toast(context, ok ? 'I\'ll remind you' : 'Couldn\'t set the reminder');
          },
          builder: (context, state) => Container(
            padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(1) + 3),
            decoration: BoxDecoration(
              color: t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'),
              borderRadius: BorderRadius.circular(t.radius('full')),
              border: Border.all(color: t.color('app-rule')),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              AppIcon(Lucide.bell, size: 14, strokeWidth: 2.2, wash: false, color: t.color('app-ink-2')),
              SizedBox(width: t.space(1) + 2),
              Flexible(child: Text('You promised something · remind me ${label == 'Later' ? 'later' : label}', style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink')))),
            ]),
          ),
        ),
      ),
    );
  }
}
