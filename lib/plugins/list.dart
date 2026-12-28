/// What the list of conversations (lib/ui/chat/conversations.dart) keeps of the plugins, so that the screen has a few
/// lines of them and no more: the conversations' tags (tag_store.dart), which section each is in, the chips, a
/// section's rows, what fills the list's slots, and the rules run on a message that has just come.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import '../art/app_icon.dart';
import '../sms.dart';
import '../ui/common/common.dart';
import '../ui/dialup/bevel.dart' show isBevelChrome;
import 'plugin.dart';
import 'registry.dart';
import 'tag_store.dart';
import 'ui.dart';

export 'plugin.dart' show ListPlace;
export 'ui.dart' show PluginRow;

/// What the plugins' side does to the phone's messages: asked of Android in the app, counted in a test.
abstract interface class PluginEffects {
  Future<void> markRead(int thread);
  Future<void> mute(int thread, bool muted);
  Future<void> deleteThread(int thread);

  /// Takes away the notification Android has shown for [thread], and nothing else: a plugin from another developer's
  /// mute, one text at a time, never the conversation's lasting one (lib/plugins/pack).
  Future<void> cancelNotification(int thread);

  /// Whether a text that came into [thread] and is still unread has a sign-in code in it: one under newer words, which
  /// the list's row doesn't show, is still in Android's one notification for the conversation.
  Future<bool> codeWaiting(int thread);

  /// The words of every text that came into [thread] and is still unread, newest first; null where there may be more
  /// than were read. Marking a conversation read marks all of them read, and its one notification lists them all, so a
  /// plugin from another developer marks read or silences only where each is one it would itself (review, 2026-11-20:
  /// a receipt marked a bank's fraud alert under it read).
  Future<List<String>?> unreadIncoming(int thread);
}

/// The app's own effects: each asked of the phone through [Sms].
class SmsEffects implements PluginEffects {
  const SmsEffects();

  /// Android's notification for a conversation lists its newest unread texts (Notifier.kt, eight at most): these are
  /// read newest first, which is more than it can hold.
  Future<core.PluginUnreadView> _unread(int thread) async {
    final newest = await Sms.instance.messages(thread, limit: core.pluginUnreadLimit());
    return core.pluginUnread([for (final m in newest) (outgoing: m.outgoing, read: m.read, body: m.body)]);
  }

  @override
  Future<bool> codeWaiting(int thread) async => (await _unread(thread)).waiting;

  @override
  Future<List<String>?> unreadIncoming(int thread) async => (await _unread(thread)).words;

  @override
  Future<void> markRead(int thread) => Sms.instance.markRead(thread);

  @override
  Future<void> mute(int thread, bool muted) => Sms.instance.threadFlag('muted', thread, muted);

  @override
  Future<void> deleteThread(int thread) => Sms.instance.deleteThreads([thread]);

  @override
  Future<void> cancelNotification(int thread) => Sms.instance.cancelNotification(thread);
}

/// The conversations that are not archived, by section: which section each one is in, the sections that have any
/// (in the order they are asked), how many each has, and which have something unread.
@immutable
class Sorted {
  const Sorted(this.at, this.sections, this.counts, this.unread, {this.others = 0, this.unreadCounts = const {}, this.views = const {}});
  final Map<String, Map<int, PluginSection>> views;
  static const none = Sorted({}, [], {}, {});

  final Map<int, PluginSection> at;
  final List<PluginSection> sections;
  final Map<String, int> counts;
  final Set<String> unread;

  /// How many unread conversations each section has: what its tab counts.
  final Map<String, int> unreadCounts;

  /// How many conversations no section has: personal texts and everything else the filter's kinds leave alone.
  final int others;

  /// Whether [section] is one to show: it has a conversation, or its tab is there always.
  bool has(String? section) {
    final check = core.hostTabCheck(section: section, counted: counts.containsKey(section), tabs: [for (final s in sections) s.id]);
    return core.hostListHas(check.present, [for (final i in check.inspect) sections[i].section.alwaysNow]);
  }
}

/// The list's side of the plugins, one for the list's screen: it keeps each conversation's tags ([TagStore]), sorts
/// the conversations into sections, and does what the plugins' incoming rules ask as texts come.
class ListPlugins {
  ListPlugins({required this.changed, required this.open, required this.refresh, PluginRegistry? registry, this.effects = const SmsEffects()}) : registry = registry ?? PluginRegistry.instance {
    tags = TagStore(this.registry, onTagged: _arrived)..addListener(changed);
    this.registry.onError ??= logPluginError;
  }

  /// TagSet worked out between frames have changed which section some conversation is in: the list is drawn again.
  final VoidCallback changed;

  /// Opens a conversation of the list by its number.
  final void Function(int thread) open;

  /// Reads the list again: something was marked as read or muted.
  final Future<void> Function() refresh;
  final PluginRegistry registry;
  final PluginEffects effects;
  late final TagStore tags;

  PluginStore? _store;
  bool _gone = false;

  /// The person's choices, given each time the list is built.
  void bind(AppState app) {
    if (registry.isEmpty) return;
    final store = AppStore(app);
    _store = store;
    tags.bind(store);
  }

  /// Conversations that have just been read, the newest first, before they are drawn.
  void take(Iterable<Conversation> fresh) {
    // A computer can't ask its phone whether it may read its contacts: a name on any conversation from it says so
    // (SmsFacts.contactsReadable). Until then a plugin from another developer sees nothing here.
    SmsFacts.heardContacts(fresh);
    if (!registry.isEmpty) tags.take(fresh);
  }

  /// The unread conversations with a sign-in code waiting under newer words, as the phone said when they came
  /// ([PluginEffects.codeWaiting]): a code, then "Never share this code" a moment later, whose one notification still
  /// holds the code. A plugin from another developer neither sorts nor draws them, nor marks them read nor takes that
  /// notification away, until they are read (review, 2026-11-20).
  final _codes = <int, core.PluginCode>{};
  int _codeVersion = 0;

  core.PluginRowState _row(Conversation c, {bool? archived}) {
    final code = _codes[c.id];
    return (archived: archived ?? c.archived, unread: c.unread, waiting: code?.waiting ?? false, protected: code?.protected ?? false);
  }

  MessageFacts _judged(Conversation c, MessageFacts facts) {
    if (!_codes.containsKey(c.id)) return facts;
    // A row already on screen may have been archived since the last sort.
    final row = core.pluginSortRows([_row(c, archived: false)]).single;
    return row.protect ? facts.withCodeWaiting() : facts;
  }

  void dispose() {
    _gone = true;
    tags.dispose();
  }

  // --- which section each conversation is in ------------------------------------------------------------------------

  List<Conversation>? _sortedOf;
  core.PluginSortStamp? _sortedStamp;
  Sorted _sorted = Sorted.none;

  /// Each chat on another network sorted with the texts (Signal's, Telegram's), by its key (`network:chat`): the
  /// section it is in, null for none.
  Map<String, PluginSection?> _chatAt = const {};
  final _chatTags = <String, (String, TagSet)>{};

  /// What each chat on another network said of itself when last sorted, by its number ([chatThread]): so "Move to
  /// Spam" and "Not spam" file a chat as they file a conversation of texts.
  final _chatFacts = <int, MessageFacts>{};

  /// A number for a chat on another network as the plugins know a conversation: never one of Android's (which are
  /// above nothing) nor the bridge's own (just below).
  static int chatThread(String key) => core.pluginChatThread(key);

  /// Sorts [all] into sections, and [chats] (Signal's and Telegram's, each its key, what it says of itself, whether it
  /// is unread) with them. Worked out again only when the list, the chats, some conversation's
  /// tags or a plugin's choices have changed.
  Sorted sort(List<Conversation>? all, {
    List<({String key, MessageFacts facts})> chats = const [],
    Map<String, bool> networkSpam = const {},
  }) {
    final store = _store;
    if (store == null || all == null) {
      _chatAt = const {};
      _chatFacts.clear();
      _sortedOf = null;
      _sortedStamp = null;
      return _sorted = Sorted.none;
    }
    final sections = registry.sections(store);
    final filters = core.hostListMatches([for (final s in sections) s.section.filter], true);
    final chatsSeen = core.hostChatStamp([for (final i in filters) shown(sections[i])], [
      for (final c in chats) (
        key: c.key, words: c.facts.text.hashCode, unread: c.facts.unread, contact: c.facts.contact,
        outgoing: c.facts.outgoing, spam: networkSpam[c.key],
      ),
    ]);
    final stamp = (tags: tags.version, choices: store.stamp, chats: chatsSeen, codes: _codeVersion);
    final plan = core.pluginSortPlan(
      previous: identical(all, _sortedOf) ? _sortedStamp : null,
      current: stamp, builtin: [for (final s in sections) s.plugin.source == PluginSource.builtIn],
      muted: store.read(mutedKey) != null,
    );
    if (plan.reuse) return _sorted;
    _sortedOf = all;
    _sortedStamp = stamp;
    if (!plan.classify) {
      _chatAt = const {};
      _chatFacts.clear();
      return _sorted = Sorted.none;
    }
    final views = <String, Map<int, PluginSection>>{};
    final tabs = [for (final i in plan.tabs) sections[i]];
    final columns = sections.map(_column).toList();
    final extra = core.hostListExtra(tabs.isNotEmpty, columns).toSet();
    final at = <int, PluginSection>{};
    final texts = <core.PluginTally>[];
    final listed = <core.PluginThread>[];
    for (final row in core.pluginSortRows(all.map(_row).toList())) {
      final c = all[row.index];
      final facts = tags.facts(c.id);
      final also = <String>[];
      PluginSection? s;
      if (facts != null) {
        if (row.clear) _code(facts, 'read');
        final judged = row.protect ? facts.withCodeWaiting() : facts;
        s = registry.sectionOf(judged, tags.of(c.id), store, among: sections);
        listed.add((thread: c.id, section: s?.id));
        if (s != null) {
          at[c.id] = s;
          if (extra.contains(s.id)) {
            for (final view in registry.additionalViews(judged, tags.of(c.id), store, s, tabs)) {
              (views[view.id] ??= {})[c.id] = view;
              also.add(view.id);
            }
          }
        }
      }
      texts.add((section: s?.id, unread: c.unread, flagged: null, also: also));
    }
    _settle(listed);
    final linked = <core.PluginTally>[];
    final switches = registry.switches(store);
    final marks = core.pluginLinkedMarks(switches, [
      for (final c in chats) (key: c.key, text: c.facts.text, previous: _chatTags[c.key]?.$1),
    ]);
    _chatFacts.clear();
    for (final (i, c) in chats.indexed) {
      _chatFacts[c.facts.thread] = c.facts;
      final mark = marks[i];
      final tagged = mark == null ? _chatTags[c.key]!.$2 : registry.classify(c.facts, store);
      if (mark != null) _chatTags[c.key] = (mark, tagged);
      // Provider warnings and a user's Not spam choice affect the filter,
      // its unread count and navigation together, even without any SMS.
      final s = registry.sectionOf(c.facts, tagged, store, among: sections);
      linked.add((section: s?.id, unread: c.facts.unread, flagged: networkSpam[c.key], also: const <String>[]));
    }
    final byId = {for (final s in sections) s.id: s};
    final tally = core.pluginTally(columns: columns, texts: texts, chats: linked);
    _chatAt = {for (final (i, chat) in chats.indexed) chat.key: byId[tally.chats[i]]};
    final totals = core.hostListCounts(tally.sections);
    final unread = {for (final i in totals.unread) tally.sections[i].id: tally.sections[i].unread};
    return _sorted = Sorted(
      at, [for (final s in tally.sections) byId[s.id]!],
      {for (final i in totals.counts) tally.sections[i].id: tally.sections[i].count},
      unread.keys.toSet(), others: tally.others, unreadCounts: unread, views: views,
    );
  }

  PluginSection? sectionOfText(int id) => _sorted.at[id];

  /// The section a chat on another network was sorted into ([sort]); null for none.
  PluginSection? sectionOfChat(String key) => _chatAt[key];

  core.PluginColumn _column(PluginSection s) => (
    id: s.id, filter: s.section.filter, shown: s.section.filter ? shown(s) : _filter(s).tabShown,
    hidden: s.section.hidden, always: s.section.alwaysNow,
  );

  bool _visible(String key, String? section, bool searching, bool others) {
    final column = _chatAt[key];
    return core.pluginVisible(column: column == null ? null : _column(column), selected: section, searching: searching, others: others);
  }

  bool hidesChat(String key, {required bool searching}) => !_visible(key, null, searching, true);

  static const hiddenView = '*hidden';

  // Section metadata is immutable and queried for each classified row.
  static final _filters = Expando<core.PluginFilterChoice>();
  static core.PluginFilterChoice _filter(PluginSection kind) => _filters[kind.section] ??= core.pluginFilter(
    id: kind.id, hidden: kind.section.hidden, leaves: kind.section.leavesMain,
  );
  static final _others = core.pluginFilter(id: null, hidden: false, leaves: false);

  /// The filter: which kinds Messages shows. Set by the list from the person's choices ([kindShown]).
  bool Function(PluginSection kind) shown = (k) => _filter(k).fallback;

  /// Whether the person shows [kind] in Messages: their choice, else the kind's own default.
  static bool kindShown(AppState app, PluginSection kind) {
    final filter = _filter(kind);
    return app.flag(filter.key, fallback: filter.fallback);
  }

  /// Whether Messages shows the conversations no kind has (personal texts and the rest): the filter's "Personal &
  /// other" row.
  bool Function() othersShown = () => _others.fallback;

  /// The person's choice for [othersShown]: shown until they untick it.
  static bool othersShownFor(AppState app) => app.flag(othersKey, fallback: _others.fallback);
  static String get othersKey => _others.key;

  int get othersCount => _sorted.others;

  // Picking the rows, drawing the tabs and showing the hidden count can
  // ask the same question in one build. Compare the actual inputs, since
  // switches can change without a new sort and plugins can be reordered.
  ({List<core.PluginColumn> columns, List<int> counts, int others, bool showOthers, core.PluginListControls result})? _lastControls;

  core.PluginListControls _controls(List<PluginSection> sections) {
    final columns = sections.map(_column).toList();
    final counts = [for (final s in sections) countOf(s.id)];
    final others = _sorted.others, showOthers = othersShown();
    final last = _lastControls;
    if (last != null && last.others == others && last.showOthers == showOthers &&
        listEquals(last.columns, columns) && listEquals(last.counts, counts)) {
      return last.result;
    }
    final result = core.pluginListControls(columns: columns, counts: counts, others: others, showOthers: showOthers);
    _lastControls = (columns: columns, counts: counts, others: others, showOthers: showOthers, result: result);
    return result;
  }

  List<Conversation> pick(List<Conversation> all, String? section, {required bool searching}) {
    if (_sorted.at.isEmpty) {
      final plain = core.pluginUnclassified(kinds.isNotEmpty, section);
      if (plain != null) return plain ? all : const [];
    }
    final indices = core.pluginPick(
      columns: _sorted.sections.map(_column).toList(),
      rows: [for (final c in all) (thread: c.id, section: _sorted.at[c.id]?.id)],
      also: _sorted.views[section]?.keys.toList() ?? const [], selected: section, searching: searching, others: othersShown(),
    );
    return [for (final i in indices) all[i]];
  }

  List<PluginSection> get kinds {
    final store = _store;
    if (store == null) return const [];
    final all = registry.sections(store);
    return [for (final i in _controls(all).kinds) all[i]];
  }

  int countOf(String kind) => _sorted.counts[kind] ?? 0;

  /// The conversations of [all] that are not archived, by what they were sorted as: each section that has any, then
  /// those no section has (Personal & other). For the header's buttons (the Cleaner).
  List<ListGroup> groups(List<Conversation> all) {
    final sections = {for (final s in _sorted.sections) s.id: s};
    final groups = core.pluginActiveGroups(sections.keys.toList(), [
      for (final c in all) (thread: c.id, section: _sorted.at[c.id]?.id, archived: c.archived),
    ]);
    return [
      for (final g in groups)
        if (sections[g.id] case final s?)
          ListGroup(id: g.id, label: s.section.label, icon: s.section.icon, threads: g.threads)
        else
          ListGroup(id: ListGroup.othersId, label: 'Personal & other', icon: LucideMore.messageCircle, threads: g.threads),
    ];
  }

  Map<String, int> get counts => _sorted.counts;
  Set<String> get unreadSections => _sorted.unread;

  /// How many conversations the filter is hiding from Messages now.
  int get hiddenCount => _controls(_sorted.sections).hidden;

  SectionTabs? tabs(String? chosen, ValueChanged<String?> onPick, {ValueChanged<String?>? onMenu, Map<String, Widget> marks = const {}, List<({String id, LucideIcon icon, String label, int count})> extra = const []}) {
    // The kinds are the filter's, not tabs.
    final s = _sorted;
    // A tab that is there always (Codes) is there from the first frame, before the list has been sorted: it came a
    // moment after, between Messages and Circles, and the toggle changed shape as the app opened.
    final store = _store;
    final all = store == null ? s.sections : registry.sections(store);
    final tabs = [for (final i in _controls(all).tabs) all[i]];
    if (tabs.isEmpty && extra.isEmpty) return null;
    return SectionTabs(sections: tabs, counts: s.unreadCounts, unread: s.unread, chosen: chosen, onPick: onPick, onMenu: onMenu, extra: extra, marks: marks);
  }

  /// What a tab is called: "Messages" for the main list, else its section's own name.
  String tabName(String? section) {
    if (section == hiddenView) return 'Hidden';
    final i = core.hostListIndex([for (final s in _sorted.sections) s.id], section);
    return i == null ? 'Messages' : _sorted.sections[i].section.label;
  }

  ConversationPlace _place(Conversation c) => ConversationPlace(SmsFacts.conversation(c), tags.of(c.id), section: _sorted.at[c.id]?.id);

  /// How [c]'s section draws it, with the host its actions are run with; null where it is drawn as the main list
  /// draws it.
  (RowLook, PluginHost)? look(BuildContext context, Conversation c, {String? section}) {
    final store = _store;
    final s = _sorted.views[section]?[c.id] ?? _sorted.at[c.id];
    if (store == null || s == null) return null;
    final look = registry.look(s, _judged(c, SmsFacts.conversation(c)), tags.of(c.id), store);
    return look == null ? null : (look, _Host(this, s.plugin, context));
  }

  /// The plugin [id]'s host, to run its actions with from a row that is not a conversation of texts (a Telegram chat
  /// in Codes); null where it is not on.
  PluginHost? hostFor(BuildContext context, String id) {
    final store = _store;
    if (store == null) return null;
    final plugins = registry.plugins;
    final i = core.hostListIndex([for (final p in plugins) p.id], id);
    if (i == null) return null;
    final plugin = plugins[i];
    if (!registry.isOn(plugin, store)) return null;
    return _Host(this, plugin, context);
  }

  /// The lines the plugins add to the menu a conversation's long press brings up.
  List<Choice> menu(BuildContext context, Conversation c) {
    final store = _store;
    if (store == null) return const [];
    return [
      for (final b in registry.actions(Slots.conversationMenu, _place(c), store))
        Choice(b.action.label, b.action.icon, () => runPluginAction(registry, b.plugin, b.action, _Host(this, b.plugin, context)), danger: b.action.danger),
    ];
  }

  /// The buttons the plugins add to the list's header.
  List<Widget> header(BuildContext context, ListPlace place) {
    final store = _store;
    if (store == null) return const [];
    return [
      for (final b in registry.actions(Slots.listHeader, place, store))
        IconTap(
          icon: b.action.icon,
          label: b.action.label,
          size: b.action.quiet ? 17 : 20,
          // Quiet in the page's faint ink, except on Dial-Up's title bar, where that grey read 2.5:1 on navy and
          // looked disabled: there the bar's own ink, which the button reads inside the band.
          color: b.action.quiet && !isBevelChrome(context.tokens) ? context.tokens.color('app-ink-4') : null,
          onPressed: () => runPluginAction(registry, b.plugin, b.action, _Host(this, b.plugin, context)),
        ),
    ];
  }

  /// The plugins' actions for the list's header as (icon, label, press), for the rows under the search: the cleaner's
  /// Clean up among them.
  List<({LucideIcon icon, String label, VoidCallback press})> headerActions(BuildContext context, ListPlace place) {
    final store = _store;
    if (store == null) return const [];
    return [
      for (final b in registry.actions(Slots.listHeader, place, store)) (icon: b.action.icon, label: b.action.label, press: () => b.action.run(_Host(this, b.plugin, context))),
    ];
  }

  /// What the plugins put between the search field and the list.
  List<Widget> above(BuildContext context, ListPlace place) {
    final store = _store;
    return store == null ? const [] : registry.widgets(Slots.aboveList, context, place, store);
  }

  // --- a message that has just come ---------------------------------------------------------------------------------

  /// The conversations a plugin's rule has muted, kept in one choice as `thread:plugin:section`: a mute a plugin
  /// asked for lasts while the plugin is on and the conversation is in the section it was muted in.
  static const mutedKey = 'plugins_muted';

  Future<void> _queue = Future<void>.value();

  // Classification can deliver thousands of rows at once. These routes depend
  // on three flags only, so reuse the answer even when the registry changes.
  static final _routes = <(bool, bool, bool), core.PluginDelivery>{};
  static core.PluginDelivery _delivery(bool remote, {bool unread = false, bool muted = false}) =>
      _routes[(remote, unread, muted)] ??= core.pluginDelivery(remote: remote, unread: unread, muted: muted);

  /// A conversation has been classified. Where it is unread, its newest message has just come (or came while the app
  /// was closed): the plugins' rules are asked what to do with it. On a computer the phone runs them; it is still asked
  /// whether a code waits there before a plugin from another developer sorts the conversation (review, 2026-11-20: a
  /// computer sorted a code's conversation into a pack's tab by the words that came after it, the phone not).
  void _arrived(MessageFacts facts, TagSet tags) {
    final store = _store;
    final remote = Sms.remote;
    final route = _delivery(remote, unread: facts.unread);
    if (!route.consider || store == null) return;
    final asked = route.ask ? registry.incoming(facts, tags, store) : const <BoundIncoming>[];
    // Where a plugin from another developer would sort it or act on it, the phone is asked first whether a code waits
    // unread under these words, which they never show it.
    final section = registry.sectionOf(facts, tags, store);
    final arrival = core.pluginArrival(
      external: [for (final b in asked) b.plugin.source != PluginSource.builtIn],
      section: section != null && section.plugin.source != PluginSource.builtIn,
      remote: remote,
    );
    if (!arrival.inspect && !arrival.apply) return;
    if (arrival.inspect) _code(facts, 'queued');
    _queue = _queue.then((_) async {
      if (_gone) return;
      if (arrival.inspect && _code(facts, 'begin')) {
        bool? result;
        try {
          result = await effects.codeWaiting(facts.thread);
        } catch (_) {
          // The core treats no answer as a possible unread code.
        }
        _code(facts, 'answer', result);
      }
      if (arrival.apply) await _apply(facts, tags, asked, store);
    }).catchError((_) {});
  }

  bool _code(MessageFacts facts, String event, [bool? result]) {
    final next = core.pluginCode(
      state: _codes[facts.thread], event: event,
      mark: (at: facts.date?.millisecondsSinceEpoch ?? 0, text: facts.text), result: result,
    );
    _codes[facts.thread] = next.state;
    if (next.changed) _codeVersion++;
    if (next.notify && !_gone) changed();
    return next.inspect;
  }

  /// Does what the incoming rules [asked] of a text that just came: marks read, mutes, moves. A plugin from another
  /// developer is held to more than a built-in is, as said at each step.
  Future<void> _apply(MessageFacts facts, TagSet tags, List<BoundIncoming> asked, PluginStore store) async {
    if (_gone) return;
    core.PluginIncomingTask? task;
    List<String>? unread;
    for (final b in asked) {
      final action = b.action;
      var attempts = const <core.PluginRequested>[];
      while (true) {
        final next = task = core.pluginIncomingTask(
          previous: task, count: unread?.length, attempts: attempts,
          effect: (
            action: _action(action), builtin: b.plugin.source == PluginSource.builtIn,
            waiting: _codes[facts.thread]?.waiting ?? false, already: facts.muted,
            raw: store.read(mutedKey) ?? '', thread: facts.thread,
          ),
        );
        switch (next.step) {
          case core.PluginIncomingOp.fetch:
            try {
              unread = await effects.unreadIncoming(facts.thread);
            } catch (_) {
              unread = null;
            }
            if (_gone) return;
            continue;
          case core.PluginIncomingOp.check:
            final each = facts.withText(unread![next.index]);
            final actions = registry.incoming(each, registry.classify(each, store), store);
            attempts = [
              for (final x in actions) (same: identical(x.plugin, b.plugin), action: _action(x.action)),
            ];
            continue;
          case core.PluginIncomingOp.read:
            await effects.markRead(facts.thread);
          case core.PluginIncomingOp.cancel:
            await effects.cancelNotification(facts.thread);
          case core.PluginIncomingOp.mute:
            await effects.mute(facts.thread, true);
            final section = registry.sectionOf(facts, tags, store)?.id ?? Filing.main;
            store.write(mutedKey, core.pluginMuted(store.read(mutedKey) ?? '', (thread: facts.thread, plugin: b.plugin.id, section: section)));
          case core.PluginIncomingOp.move:
            if (action case MoveToSection(:final section)) registry.move(facts, tags, section, store);
          case core.PluginIncomingOp.skip:
            break;
        }
        break;
      }
    }
    if (task?.refresh == true && !_gone) await refresh();
  }

  static String _action(IncomingAction action) => action is MarkRead ? 'read' : action is MuteNotification ? 'mute' : 'move';

  /// The conversations a plugin muted, each with the plugin's id and the section it was in then; kept in one choice
  /// as `thread:plugin:section`, commas between.
  void _settle(List<core.PluginThread> listed) {
    final store = _store;
    if (store == null) return;
    final raw = store.read(mutedKey);
    if (!_delivery(Sms.remote, muted: raw?.isNotEmpty ?? false).settle) return;
    final plugins = registry.plugins;
    final enabled = core.hostListMatches([for (final p in plugins) registry.isOn(p, store)], true);
    final undo = core.pluginToUnmute(
      raw: raw!, listed: listed,
      enabled: [for (final i in enabled) plugins[i].id],
    );
    if (undo.isEmpty) return;
    _queue = _queue.then((_) async {
      if (_gone) return;
      store.write(mutedKey, core.pluginUnmuted(store.read(mutedKey) ?? '', undo));
      for (final m in undo) {
        await effects.mute(m.thread, false);
      }
      if (!_gone) await refresh();
    }).catchError((_) {});
  }
}

/// The list's side of the contract, for one plugin's action.
class _Host implements PluginHost {
  _Host(this.list, this.plugin, this.context);
  final ListPlugins list;
  final GhostPlugin plugin;
  final BuildContext context;

  @override
  PluginPrefs get prefs => list.registry.prefsOf(plugin, list._store!);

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
  void open(int thread) => list.open(thread);

  @override
  Future<void> markRead(int thread) async {
    await list.effects.markRead(thread);
    if (!list._gone) await list.refresh();
  }

  @override
  void move(int thread, String? section) {
    final facts = list.tags.facts(thread);
    final chat = list._chatFacts[thread];
    switch (core.hostListMove(facts != null, chat != null)) {
      case core.HostListMove.text:
        list.registry.move(facts!, list.tags.of(thread), section, list._store!);
      case core.HostListMove.linked:
        final key = core.pluginChatKey(list._chatAt.keys.toList(), thread);
        final tags = list._chatTags[key]?.$2 ?? TagSet.none;
        list.registry.move(chat!, tags, section, list._store!);
      case core.HostListMove.none:
        return;
    }
  }

  /// The list has nothing being written.
  @override
  void write(String text) {}

  @override
  void present(WidgetBuilder page) {
    if (!context.mounted) return;
    showPanel<void>(context, page, dismissible: false);
  }

  @override
  Future<void> deleteThread(int thread) => list.effects.deleteThread(thread);

  @override
  Future<void> reload() async {
    if (!list._gone) await list.refresh();
  }
}
