/// What a conversation's screen asks the plugins for, ready to put in place: the buttons for its header, the buttons
/// for its composer's row, the lines for a message's menu, what goes under a message, and the facts a message's words
/// are shown by ([words]: the Translate plugin's). lib/ui/chat/thread.dart asks for each, with
/// `late final _plugins = ConversationPlugins(thread: widget.thread, people: () => _people, write: …)`.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import '../ai/local_ai.dart' show AiLine;
import '../sms.dart';
import '../ui/common/common.dart';
import '../ui/chat/link_cards.dart';
import 'actions.dart' show ActionsPlugin;
import 'list.dart' show PluginEffects, SmsEffects;
import 'plugin.dart';
import 'registry.dart';
import 'replies.dart' show RepliesPlugin, ReplyChips;

List<core.PluginPerson> _people(List<Person> people) => [
      for (final p in people) (address: p.address, name: p.name, group: p.gmGroup),
    ];

/// What a plugin's widget in a conversation can do there: write into the composer, and open another conversation.
class PluginThread extends InheritedWidget {
  const PluginThread({super.key, required this.write, this.open, required super.child});
  final void Function(String text) write;
  final void Function(int thread)? open;

  static PluginThread? of(BuildContext context) => context.getInheritedWidgetOfExactType<PluginThread>();

  @override
  bool updateShouldNotify(PluginThread old) => false;
}

/// One conversation's side of the plugins, made by its screen: what the registry gives for this conversation, as
/// widgets and menu lines.
class ConversationPlugins {
  ConversationPlugins({required this.thread, required this.people, this.write, this.open, PluginRegistry? registry, this.effects = const SmsEffects()}) : registry = registry ?? PluginRegistry.instance;

  final int thread;

  /// The conversation's other people, as the screen holds them now.
  final List<Person> Function() people;

  /// Writes into the message being written; null where the screen has no composer.
  final void Function(String text)? write;

  /// Opens another conversation by its number; null where the screen cannot.
  final void Function(int thread)? open;
  final PluginRegistry registry;
  final PluginEffects effects;

  /// The facts the header's buttons are asked with: the whole conversation's people, and its newest message's words.
  MessageFacts _conversation(Message? newest) {
    final audience = core.pluginPeople(_people(people()));
    return MessageFacts(
      thread: thread,
      senders: audience.senders,
      text: newest?.body ?? '',
      contact: audience.contact,
      group: audience.group,
      date: newest?.date,
      // Unknown with no newest message, so no outside plugin sees an empty conversation.
      outgoing: newest?.outgoing,
      encrypted: newest?.encrypted ?? false,
      contactByName: true,
    );
  }

  /// What the classifiers said of each message, by its key ('header:' and the newest's key for the header's facts),
  /// with the switches and the words they said it of: a build asks each bubble's menu and what goes under it, and
  /// without this every bubble was classified again on every build, sixteen packs' phrases each (A.10.9).
  final _tagged = <String, (String, TagSet)>{};

  /// [PluginRegistry.switches], worked out once for all that ask in one turn: every message near the screen does at
  /// each build, and it goes through every plugin there is. Let go as the turn ends, since a plugin with a switch of
  /// its own (a network signed in, a pack allowed its effects) changes it with no choice written and nobody told.
  String _switchesNow(PluginStore store) {
    final owner = store is AppStore ? store.app : store;
    final at = (choices: store.stamp, version: registry.version, contacts: SmsFacts.contactsReadable);
    final plan = core.hostSwitchPlan(previous: _switchesAt?.$2, current: at, sameStore: owner == _switchesAt?.$1);
    if (plan.release) scheduleMicrotask(() => _switchesAt = null);
    if (plan.ask) {
      _switchesAt = (owner, at);
      _switches = registry.switches(store);
    }
    return _switches;
  }

  /// What [_switches] was worked out from this turn; null where it has not been.
  (Object, core.HostSwitchStamp)? _switchesAt;
  String _switches = '';

  /// The tags of the message kept under [key], classified again only when its words or the plugins' switches change.
  TagSet _tagsOf(String key, MessageFacts facts, PluginStore store) {
    final had = _tagged[key];
    final plan = core.hostTagPlan(switches: _switchesNow(store), text: facts.text, previous: had?.$1, size: _tagged.length);
    final mark = plan.mark;
    if (mark == null) return had!.$2;
    final tags = registry.classify(facts, store);
    _tagged
      ..remove(key)
      ..[key] = (mark, tags);
    // The oldest go first.
    for (var i = 0; i < plan.evict; i++) {
      _tagged.remove(_tagged.keys.first);
    }
    return tags;
  }

  /// The plugins' buttons for the header, to go before Call. [newest] is the conversation's newest message, where
  /// there is one: its words are what the conversation is known by.
  List<Widget> header(BuildContext context, {Message? newest}) {
    final store = AppStore(AppState.of(context));
    // With no installed header actions there is no consumer for the newest
    // message's tags, section or filing. A new installation resets the slots.
    if (!registry.hasActions(Slots.conversationHeader)) return const [];
    final facts = _conversation(newest);
    final tags = _tagsOf(core.hostHeaderKey(newest?.key), facts, store);
    final place = ConversationPlace(facts, tags, section: registry.sectionOf(facts, tags, store)?.id);
    return [
      for (final b in registry.actions(Slots.conversationHeader, place, store))
        IconTap(icon: b.action.icon, label: b.action.label, onPressed: () => runPluginAction(registry, b.plugin, b.action, _Host(this, b.plugin, context, facts, tags))),
    ];
  }

  /// The plugins' buttons for the composer's row, sized as Stickers and the microphone are. [text] is what is
  /// written so far.
  List<Widget> composer(BuildContext context, {String text = ''}) {
    final t = context.tokens;
    final store = AppStore(AppState.of(context));
    if (!registry.hasActions(Slots.composer)) return const [];
    final facts = _conversation(null);
    return [
      for (final b in registry.actions(Slots.composer, ComposerPlace(thread: thread, senders: facts.senders, text: text), store))
        IconTap(icon: b.action.icon, label: b.action.label, size: 19, box: t.lenOf('2.25rem'), color: t.color('app-ink-2'), onPressed: () => runPluginAction(registry, b.plugin, b.action, _Host(this, b.plugin, context, facts, TagSet.none))),
    ];
  }

  /// What the plugins put under [m]'s bubble: a link's card, things to do with what it says.
  List<Widget> under(BuildContext context, Message m) {
    final store = AppStore(AppState.of(context));
    List<Widget> links() => linkCardsUnder(context, m.body, registry: registry, padded: false);
    if (!registry.hasWidgets(Slots.underMessage)) return links();
    final facts = SmsFacts.message(m, thread: thread, people: people());
    // Quick Actions scans the words directly. Only the shipped instance has
    // this fast path. Any other callback gets the normal, fully tagged place,
    // including one installed while the conversation was open.
    final tags = registry.hasWidgets(Slots.underMessage, except: const ActionsPlugin())
        ? _tagsOf(m.key, facts, store) : TagSet.none;
    return [
      ...links(),
      ...registry.widgets(Slots.underMessage, context, MessagePlace(facts, tags), store),
    ];
  }

  /// The facts the plugins' text rules are asked about [m] by ([TextRule]: a translation), with [text], its
  /// words as its bubble shows them (without "(sent with Slam)"). Null where its words are not anyone's to change:
  /// the person's own, one still going or drawn before the phone has it, a notice, one that could not be opened.
  MessageFacts? words(Message m, String text) {
    if (!core.pluginThreadWords(outgoing: m.outgoing, notice: m.notice != null, kind: m.kind, state: m.state, text: text)) {
      return null;
    }
    return SmsFacts.message(m, thread: thread, people: people()).withText(text);
  }

  /// Reserve the built-in suggestions' real height while reading. No plugin
  /// receives placeholder messages and no inference is started for them.
  Widget? pendingReplies(BuildContext context) {
    final store = AppStore(AppState.of(context));
    final plugins = registry.plugins;
    final index = core.hostListFirst([for (final p in plugins) p is RepliesPlugin]);
    if (index == null) return null;
    final plugin = plugins[index];
    if (!core.hostReplySlot(registry.isOn(plugin, store), registry.prefsOf(plugin, store).flag('suggest'))) return null;
    return const ReplyChips(replies: ['Yes', 'Sounds good', 'Okay']);
  }

  /// What the plugins put over the composer. [lastIn] is the newest message where it is from them (no reply yet).
  List<Widget> aboveComposer(BuildContext context, {String text = '', String? lastIn, String? lastOut, String title = '', int count = 0, Iterable<Message> newestFirst = const []}) {
    final store = AppStore(AppState.of(context));
    final all = people();
    final audience = core.pluginPeople(_people(all));
    final place = ComposerPlace(
      thread: thread,
      senders: audience.senders,
      text: text,
      lastIn: lastIn,
      lastOut: lastOut,
      title: title,
      contact: audience.contact,
      group: audience.group,
      count: count,
      recent: recentLines(newestFirst, all),
    );
    return registry.widgets(Slots.aboveComposer, context, place, store);
  }

  /// The plugins' lines for the menu a message's long press brings up.
  List<Choice> message(BuildContext context, Message m) {
    final store = AppStore(AppState.of(context));
    final facts = SmsFacts.message(m, thread: thread, people: people());
    final tags = _tagsOf(m.key, facts, store);
    return [
      for (final b in registry.actions(Slots.messageMenu, MessagePlace(facts, tags), store))
        Choice(b.action.label, b.action.icon, () => runPluginAction(registry, b.plugin, b.action, _Host(this, b.plugin, context, facts, tags)),
            danger: b.action.danger, reminderAt: b.action.reminderAt),
    ];
  }
}

/// The newest dozen of [newestFirst] that have words, oldest first, as the device's model reads them: whose each is
/// by [people]'s names.
List<AiLine> recentLines(Iterable<Message> newestFirst, List<Person> people) {
  final out = <AiLine>[];
  final source = newestFirst.iterator;
  final members = _people(people);
  var more = core.pluginReplyLimit();
  while (more > 0) {
    final messages = <core.PluginReplyMessage>[];
    while (messages.length < more && source.moveNext()) {
      final m = source.current;
      messages.add((mine: m.outgoing, notice: m.notice != null, address: m.address, body: m.body, at: m.date.millisecondsSinceEpoch));
    }
    if (messages.isEmpty) break;
    final batch = core.pluginReplyWindow(people: members, messages: messages, have: out.length);
    out.insertAll(0, batch.lines);
    more = batch.more;
  }
  return out;
}

/// A conversation's side of the contract, for one plugin's action.
class _Host implements PluginHost {
  _Host(this.owner, this.plugin, this.context, this.facts, this.tags);
  final ConversationPlugins owner;
  final GhostPlugin plugin;
  final BuildContext context;
  final MessageFacts facts;
  final TagSet tags;

  PluginStore get _store => AppStore(AppState.of(context));

  @override
  PluginPrefs get prefs => owner.registry.prefsOf(plugin, _store);

  @override
  void say(String words) {
    if (context.mounted) toast(context, words);
  }

  @override
  void copy(String text, {String? say}) {
    Clipboard.setData(ClipboardData(text: text));
    if (say != null) this.say(say);
  }

  @override
  void open(int thread) => owner.open?.call(thread);

  @override
  Future<void> markRead(int thread) => owner.effects.markRead(thread);

  /// Files this conversation; another's is the list's to file, which has its facts.
  @override
  void move(int thread, String? section) {
    if (context.mounted && core.hostThreadMove(facts.thread, thread)) owner.registry.move(facts, tags, section, _store);
  }

  @override
  void write(String text) => owner.write?.call(text);

  /// Open an SDK page from a conversation action while its route is mounted.
  @override
  void present(WidgetBuilder page) {
    if (context.mounted) push<void>(context, page);
  }

  @override
  Future<void> deleteThread(int thread) async {}

  @override
  Future<void> reload() async {}
}
