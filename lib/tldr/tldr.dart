import '../chat/hidden_chats.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ai/qwen.dart';
import '../ai/summary_language.dart';
import '../ai/summary_pacer.dart';
import '../ai/summary_sync.dart';
import '../ai/tldr_cache.dart';
import '../app_state.dart';
import '../circles/circle.dart' show Circle;
import '../circles/circles.dart' show Circles;
import 'package:uplink_core/uplink_core.dart' as core;
import '../friends/buddies.dart' show Buddies;
import '../inbox/account_helper.dart';
import '../inbox/inbox.dart';
import '../ai/recap_access.dart';
import '../inbox/workspaces.dart' show InboxWorkspace, WorkspaceFeature, workspacesOf;
import '../l10n/words.dart';
import '../ai/local_ai.dart';
import '../perf/profile.dart';
import '../chat/scheduled.dart' show ScheduledMessage, Scheduling;
import '../files/file_kinds.dart' show readsHeic;
import '../files/files_store.dart' show SpaceFile;
import '../sms.dart';
import '../chat/snooze.dart';
import '../standalone/chat_notice.dart' show ChatNotice;
import '../ai/summaries.dart';
import '../voice/channels.dart' show Voice;
import '../voice/hangout.dart' show HangoutMessage, HangoutRoom;
import '../voice/voice.dart' show VoiceChannel;

part 'tldr_week.dart';

/// A personal dashboard belongs to one community. Resolve membership and mutes
/// again on every refresh. Only the room ID, never the circle seed, goes in
/// preference names.
@immutable
class TldrScope {
  TldrScope.circle(Circle circle)
      : network = null, id = circle.seed, key = 'circle:${circle.room}';

  TldrScope.workspace(InboxNetwork n, InboxWorkspace workspace)
      : assert(n.id == workspace.network), network = n, id = workspace.id, key = workspace.key;

  final InboxNetwork? network;
  final String id;
  final String key;

  bool get isCircle => network == null;
  bool get hasDms => network != null && workspacesOf(network!)?.offers(WorkspaceFeature.dms) == true;
  Circle? get circle => isCircle ? Circles.instance.bySeed(id) : null;
  InboxWorkspace? get workspace {
    final n = network;
    if (n == null || n.state != InboxState.ready) return null;
    return workspacesOf(n)?.workspaces.where((w) => w.key == key).firstOrNull;
  }

  String? get name => circle?.name ?? workspace?.name;
  late final _keys = core.recapSources(community: key, raw: '', edits: null);
  bool enabled(AppState app) => app.flag(_keys.enabled, fallback: false);
  void setEnabled(AppState app, bool on) => app.setFlag(_keys.enabled, on);

  core.RecapSources _read(AppState app, [core.RecapEdits? edits]) =>
      core.recapSources(community: key, raw: app.choice(_keys.hidden, '[]'), edits: edits);
}

/// A choice in the Sources drawer, including conversations quiet today.
typedef TldrSource = ({String id, String name, bool dm});

/// What a card of the TL;DR dashboard is of (lib/ui/tldr/tldr_dashboard.dart): a circle with all its spaces, a conversation
/// with one other person, or one with several (a group, a space of one's own, another network's group).
enum TldrKind { circle, dm, chat }

/// A line of a card: who wrote it ("You" for the person's own), its words as one line, and when.
typedef TldrLine = ({String who, String text, DateTime at, bool mine});

/// Presentation metadata kept beside the already filtered text. Navigation,
/// thumbnails and reminders can refer back to the exact room and message.
/// These objects are never serialized into the layout or sent to the model.
class TldrEvent {
  const TldrEvent(this.line, {this.id, this.space, this.tagged = false, this.assets = const [], this.replyTo, this.thread});
  final TldrLine line;
  final String? id;
  /// Message IDs are meaningful only within their original chat or space.
  final String? replyTo, thread;
  final VoiceChannel? space;
  final bool tagged;
  final List<TldrAsset> assets;

  /// Whether [o] is this message with nothing in it changed ([TldrCard.same]).
  bool same(TldrEvent o) =>
      id == o.id &&
      line == o.line &&
      replyTo == o.replyTo &&
      thread == o.thread &&
      tagged == o.tagged &&
      _sameTarget(space, o.space) &&
      _sameEach(assets, o.assets, (a, b) => a.same(b));
}

class TldrAsset {
  const TldrAsset(this.kind, this.label, {this.path, this.thumb, this.part, this.file});
  final String kind, label;
  final String? path;
  final Uint8List? thumb;
  final int? part;

  /// A space's file itself, which may be on this device already: [thumb] is its small picture.
  final SpaceFile? file;

  /// Whether there is anything of it here to draw.
  bool get shows => thumb != null || part != null || (path?.isNotEmpty ?? false);
  bool same(TldrAsset o) => kind == o.kind && label == o.label && path == o.path && identical(thumb, o.thumb) && part == o.part && file?.id == o.file?.id;
}

/// All there is of a chat's row and of a space, to hold one against another. A card opens it, so a field that either is
/// given one day belongs here too.
Object _rowOf(InboxChat c) =>
    (c.network, c.id, c.title, c.date, c.snippet, c.unread, c.group, c.avatar, c.lastFromMe, c.pinned, c.service, c.stranger, c.cold, c.flag, c.muted, c.listed, c.channel, c.canSend, c.adminsWrite);
Object _spaceOf(VoiceChannel v) => (v.seed, v.name, v.group, v.mine, v.owner, v.kind, v.circle, v.blend, v.adminsOnlyBy, v.web);

/// Whether two cards open the same one, with nothing in it changed.
bool _sameTarget(Object? a, Object? b) => identical(a, b) || switch ((a, b)) {
  (final Conversation a, final Conversation b) => a.same(b),
  (final InboxChat a, final InboxChat b) => _rowOf(a) == _rowOf(b),
  (final VoiceChannel a, final VoiceChannel b) => _spaceOf(a) == _spaceOf(b),
  _ => false,
};

bool _sameEach<T>(List<T> a, List<T> b, bool Function(T a, T b) same) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i]) && !same(a[i], b[i])) return false;
  }
  return true;
}

/// One card of the dashboard: a conversation, or a circle, with what was said in it in the last day, or what is still
/// unread in it where that is older.
@immutable
class TldrCard {
  const TldrCard({
    required this.key,
    required this.kind,
    required this.title,
    required this.lines,
    required this.count,
    required this.last,
    required this.opens,
    this.where,
    this.unread = 0,
    this.mentioned = false,
    this.mention,
    this.events = const [],
    this.people = const [],
    this.network,
    this.message,
    this.circle,
    List<TldrLine>? replyLines,
  }) : replyLines = replyLines ?? lines;

  /// What it is known by from one reading to the next: `text:<thread>`, `net:<network>:<chat>`, `space:<seed>` or
  /// `circle:<seed>`.
  final String key;
  final InboxMessage? message;
  final TldrKind kind;
  final String title;

  /// Where it is, said beside its kind: the network a chat is on, the spaces of a circle that were written in.
  final String? where;

  /// Its messages with words to show, the oldest first: the day's, or the unread ones where those are older.
  final List<TldrLine> lines;
  final List<TldrEvent> events;
  Iterable<TldrEvent> get messages => events.isEmpty ? lines.map(TldrEvent.new) : events;

  static final _targets = Expando<core.RecapCardIds>();
  core.RecapCardIds get _ids {
    final target = opens;
    return _targets[this] ??= core.recapCardIds((
      key: key, circle: circle?.room, room: target is VoiceChannel ? target.room : null,
      seed: target is VoiceChannel ? target.seed : null, chat: target is InboxChat ? target.id : null,
      provider: target is InboxChat ? target.network : null, network: network?.id, text: target is Conversation,
      last: replyLines.lastOrNull?.at.millisecondsSinceEpoch, count: replyLines.length,
    ));
  }

  /// Public room IDs only. Never put the private circle or space seed in settings.
  String get sourceId => _ids.source;
  String get networkId => _ids.network;

  /// The spotlight quotes and suggests replies only for the space it will open.
  /// A circle's summary covers all of its active spaces.
  final List<TldrLine> replyLines;

  String get replyKey => _ids.reply;

  /// How many messages came in the day (or are unread), pictures and files among them.
  final int count;

  /// How many of the others' messages are unread.
  final int unread;

  /// Something unread in it mentions the person (a space's, a circle's "@").
  final bool mentioned;

  /// The actual unread mention where available. Some linked networks only
  /// provide a count, and the newest line can be on another topic entirely.
  final TldrLine? mention;

  /// When its newest message came.
  final DateTime last;

  /// What pressing it opens: a [Conversation], an [InboxChat] (on [network]), or a space ([VoiceChannel]): a circle's
  /// card opens its space with something unread, or else the one written in last.
  final Object opens;

  /// The faces it is drawn with: the conversation's people.
  final List<Person> people;

  /// The network an [InboxChat] is on.
  final InboxNetwork? network;

  /// The circle a circle's card is of.
  final Circle? circle;

  /// Whether [o] is this card with nothing in it changed, nor in what it opens: every field above. What is read again
  /// is held against what is shown, so a field left out here would be one the dashboard never hears change:
  /// test/tldr/perf_audit6_tldr2_test.dart reads the fields from this file.
  bool same(TldrCard o) =>
      key == o.key &&
      kind == o.kind &&
      title == o.title &&
      where == o.where &&
      count == o.count &&
      unread == o.unread &&
      mentioned == o.mentioned &&
      mention == o.mention &&
      last == o.last &&
      identical(message, o.message) &&
      identical(network, o.network) &&
      identical(circle, o.circle) &&
      _sameTarget(opens, o.opens) &&
      listEquals(lines, o.lines) &&
      listEquals(replyLines, o.replyLines) &&
      _sameEach(events, o.events, (a, b) => a.same(b)) &&
      _sameEach(people, o.people, (a, b) => a.same(b));

  /// Unread: missed (nothing muted has a card). The dashboard puts these first, each lit.
  bool get missed => unread > 0;

  /// Who else wrote in it, the newest first, each once.
  List<String> get writers => core.recapWriters([for (final l in lines) (who: l.who, mine: l.mine, text: '')]);

  /// Its lines as the device's model reads a conversation (lib/ai/local_ai.dart): `<name>: <words>`, a line each, the
  /// oldest first, the newest [most] of them; never more than [Summaries.most].
  String transcript({int? most}) {
    final shown = lines.skip(core.recapTail(count: lines.length, most: most ?? Summaries.most, summary: true));
    return core.recapTranscript([for (final l in shown) (who: l.who, mine: l.mine, text: l.text)]);
  }

  static final _replies = core.recapLocalSettings().replies;

  /// Its newest lines as the device's model reads them for replies (lib/ai/local_ai.dart), the oldest first.
  List<AiLine> aiLines({int? most}) {
    final shown = replyLines.skip(core.recapTail(count: replyLines.length, most: most ?? _replies, summary: false));
    return [for (final l in shown) (mine: l.mine, who: l.who, text: l.text, at: l.at.millisecondsSinceEpoch)];
  }

  core.RecapCard inCore({String? summary, bool details = true}) {
    final chat = opens;
    return (
      source: sourceId, network: networkId, kind: kind.name, title: title, place: where ?? '',
      known: chat is! InboxChat || !chat.stranger, pinned: switch (chat) {
        Conversation() => chat.pinned, InboxChat() => network?.isPinned(chat) ?? chat.pinned, _ => false,
      },
      photo: chat is Conversation && people.length == 1 ? people.first.photo : null,
      at: last.millisecondsSinceEpoch, snippet: chat is InboxChat ? chat.snippet : '', unread: unread,
      mentioned: mentioned, count: count, opens: key, summary: summary,
      lines: [if (details) for (final e in messages) (
        id: e.id, at: e.line.at.millisecondsSinceEpoch, mine: e.line.mine, who: e.line.who, text: e.line.text,
        bare: e.assets.isNotEmpty && e.assets.any((it) => it.label == e.line.text),
        tagged: e.tagged || e.line == mention, reply: e.replyTo, thread: e.thread,
        files: [for (final asset in e.assets) (kind: asset.kind, name: asset.label, drawn: asset.shows)],
        room: e.space?.room, space: e.space?.name ?? '',
      )],
    );
  }

  static List<TldrCard> order(Iterable<TldrCard> cards, {Iterable<String> sources = const [], DateTime? now}) {
    final indexed = {for (final c in cards) c.key: c};
    final keys = core.recapDay(rows: [for (final c in indexed.values) c.inCore(details: false)],
        sources: sources.toList(), now: (now ?? DateTime.now()).millisecondsSinceEpoch);
    return [for (final key in keys) indexed[key]!];
  }
}

/// The last day of messages, read into the TL;DR dashboard's cards.
///
/// - Texts and friends' conversations are read from the list's own store ([Sms]): those whose newest message is in
///   the day, and the unread ones the list's first lot brings however old they are (android Store.conversationsPage's
///   `UNREAD_TOO`). Each one's messages are read once, and again when it changes ([Sms.changes]).
/// - Other networks' chats, spaces and circles are what this device already holds of them. Nothing is fetched for the
///   dashboard. Previewing a card leaves it unread. Only opening a thread or choosing a read action changes that.
/// - Archived, blocked and snoozed conversations are left out, and so are chats the spam filter or the Human check
///   hold back ([InboxNetwork.shownChats]) and networks' own accounts and bots (sign-in codes).
/// - Muted ones are left out whole, with no card, no count and no sentence (GMFB-173, Matt, 2026-12-12: "The summary bot
///   summarizes muted discord servers it should ignore ignored messages"): a conversation muted here, and a chat muted
///   on its network, with its channel, category or whole Discord server. One that mentions the person is too. A mute
///   put on or ended while the dashboard is shown takes the card away or brings it back.
/// - What blocked people wrote in a group, a space or a circle is left out of its card.
/// - Each card is summed up in a sentence by the device's own model where it has one ([LocalAi]: nothing leaves the
///   device), one at a time and the missed first, unless the person turned summaries off (Settings › Messages ›
///   Summaries, [Summaries.chosen]). Without one, a card shows its newest lines.
class TldrDay extends ChangeNotifier {
  TldrDay({required this.app, this.scope, this.cacheOnly = false, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  /// Null for Home, which combines sources and rolls each circle into one card.
  final TldrScope? scope;

  /// The person's choices: whether summaries are wanted.
  final AppState app;
  final DateTime Function() _clock;
  DateTime get now => _clock();
  // Shorter widget windows can expire before the daily cards do.
  bool clockSensitive = false;

  static final _limits = core.recapLimits();
  static final span = Duration(milliseconds: _limits.day);
  static final mostTexts = _limits.chats;
  static final mostMessages = _limits.messages;
  static final most = _limits.cards;
  static final settle = Duration(milliseconds: _limits.settle);
  static final every = Duration(milliseconds: _limits.tick);

  /// The cards, the missed first ([TldrCard.order]); empty until something is found.
  List<TldrCard> get cards => _cards;
  List<TldrCard> _cards = const [];

  /// The conversations of texts are still being read for the first time.
  late final _access = core.recapDayAccess(scope != null, scope?.isCircle == true);
  bool get reading => _access.home && !_textsRead;
  bool _textsRead = false;

  // Index by the same target used for scheduled messages. Persist only
  // exclusions, so newly joined conversations are included by default.
  Map<String, TldrSource> _sources = {};
  Iterable<TldrSource> get sources => _sources.values;
  late Set<String> _hidden = scope?._read(app).ids.toSet() ?? {};
  bool shown(TldrSource source) => !_hidden.contains(source.id);
  bool includes(ScheduledMessage message) {
    final source = _sources[message.conversation];
    return core.recapIncludeSchedule(_access.home, source == null ? null : shown(source));
  }

  void setSources(Map<String, bool> changes) {
    final community = scope;
    if (_gone || community == null) return;
    final update = community._read(app, (
      known: [for (final s in sources) s.id],
      previous: _hidden.toList(),
      choices: [for (final e in changes.entries) (id: e.key, shown: e.value)],
    ));
    if (!update.changed) return;
    _hidden = update.ids.toSet();
    app.keep(update.hidden, update.raw);
    _count(force: true);
  }

  /// [c]'s sentence by the device's model, for its messages as they stand; null where there is none (yet).
  // A refresh can edit a line without changing the date or line count.
  // A recount can create a new card around the same immutable lines.
  // Reuse the transcript digest until those lines or the language change.
  static final _inputs = Expando<({String language, String digest})>();
  static String _input(TldrCard c) {
    final cached = _inputs[c.lines];
    final language = SummaryLanguage.code;
    if (cached != null && cached.language == language) return cached.digest;
    final digest = SummarySync.key(SummaryKind.tldr, c.transcript());
    _inputs[c.lines] = (language: language, digest: digest);
    return digest;
  }

  String? _desktopAnswer(TldrCard c) => SummarySync.instance.hasReceived && _worthSumming(c)
      ? SummarySync.instance.byKey(SummaryKind.tldr, _input(c)) : null;

  String? summaryOf(TldrCard c) {
    if (!Summaries.chosen(app)) return null;
    // The first draw commonly has no local answers. Avoid hashing a
    // transcript just to look in an empty map, but still try synced replies.
    return _desktopAnswer(c) ?? (_summaries.isEmpty ? null : _summaries[_summaryKey(c)]);
  }

  /// Up to three replies the device's model suggests for [c] where someone else wrote last; null where there are none
  /// (yet).
  List<String>? repliesOf(TldrCard c) => _replies[_replyKey(c)];

  final _focusedReplies = <Object, String>{};

  /// The spotlight and visible rows in Needs a reply share the same queue.
  /// Each row withdraws its request when it leaves the viewport.
  void focusReplies(TldrCard? card, {Object? owner}) {
    final source = owner ?? this;
    final next = card == null ? null : _replyKey(card);
    final action = core.recapFocus(
      gone: _gone, lastMine: card?.replyLines.lastOrNull?.mine,
      same: _focusedReplies[source] == next, cached: _replies.containsKey(next),
    );
    switch (action) {
      case core.RecapFocus.remove:
        _focusedReplies.remove(source);
      case core.RecapFocus.keep:
        return;
      case core.RecapFocus.remember:
      case core.RecapFocus.request:
        _focusedReplies[source] = next!;
        if (action == core.RecapFocus.request) {
          // Selection can change again before the widget finishes building.
          scheduleMicrotask(() {
            if (!_gone && _focusedReplies[source] == next) unawaited(_sum());
          });
        }
    }
  }

  /// How far the device's model has got through the cards it sums up, while it is making one's sentence; null at any
  /// other time: no model, nothing to sum up, only replies being made, all done or failed. TL;DR's card draws it.
  ({int done, int of})? get thinking {
    if (_making == null) return null;
    final p = _progress;
    return p.thinking ? (done: p.done, of: p.total) : null;
  }

  bool get thought => _progress.finished;

  core.RecapProgress get _progress => core.recapProgress(
    cards: _cards.map((c) {
      final summary = _summaryKey(c);
      final reply = _replyKey(c);
      final local = _summaries.containsKey(summary);
      return (
        worth: _worthSumming(c), local: local, desktop: !local && _desktopAnswer(c) != null,
        focused: _focusedReplies.containsValue(reply), replied: _replies.containsKey(reply),
        refresh: _refresh.contains(summary),
      );
    }).toList(),
    model: _model == true, making: _making != null,
  );

  // A draft or a pin can outlive the daily recap. Keep only the destination
  // for those chats, without adding anything to the brief or AI input.
  final _savedThreads = <int, Conversation>{};
  List<TldrCard>? _destinations;
  List<TldrCard> get conversations {
    final list = _destinations ??= _destinationsForWidgets().toList(growable: false);
    final drawn = _drawn;
    if (!identical(drawn, list)) {
      if (drawn != null && !_sameEach(drawn, list, (a, b) => a.same(b))) _apart = true;
      _drawn = list;
    }
    return list;
  }

  // What a conversation read again is held against ([_stands]): the last of those lists that was drawn since the
  // dashboard was told, whether another drawn before it said something else, and the day the times on it were of.
  List<TldrCard>? _drawn;
  bool _apart = false;
  (int, int, int)? _on;
  (int, int, int) get _today {
    final now = _clock();
    return (now.year, now.month, now.day);
  }

  /// Something was made or learnt that the dashboard has not been told of.
  bool _news = false;

  @override
  void notifyListeners() {
    _news = _apart = false;
    _drawn = null;
    _on = _today;
    super.notifyListeners();
  }

  Iterable<TldrCard> _destinationsForWidgets() sync* {
    yield* cards;
    final keys = cards.map((c) => c.key).toList();
    final linked = _access.networks
        ? _netCards(_clock().subtract(span), destinations: true).toList()
        : const <TldrCard>[];
    final rooms = _access.spaces
        ? _roomSources(scope?.circle?.channels ?? Voice.instance.channels, scope?.id, seen: keys.toSet()).toList()
        : const <VoiceChannel>[];
    final circles = _access.home ? Circles.instance.all : const <Circle>[];
    final saved = _access.home ? _savedThreads.values.where((c) => !HiddenChats.instance.hidesText(c.id)).toList() : const <Conversation>[];
    final plan = core.recapDestinations((
      home: _access.home,
      cards: keys,
      linked: [for (final c in linked) c.key],
      spaces: [for (final v in rooms) 'space:${v.seed}'],
      circles: [for (final c in circles) (key: 'circle:${c.seed}', rooms: c.channels.map(RecapAccess.spaceState).toList())],
      texts: [for (final c in saved) (key: 'text:${c.id}', state: RecapAccess.textState(c))],
    ));
    for (final i in plan.linked) {
      yield linked[i];
    }
    for (final i in plan.spaces) {
      final v = rooms[i];
      yield TldrCard(
        key: 'space:${v.seed}',
        kind: TldrKind.chat,
        title: v.name,
        lines: const [],
        count: 0,
        last: DateTime.fromMillisecondsSinceEpoch(0),
        opens: v,
        people: [Person(address: 'space:${v.seed}', name: v.name)],
      );
    }
    for (final choice in plan.circles) {
      final circle = circles[choice.circle];
      final target = circle.channels[choice.room];
      yield TldrCard(
        key: 'circle:${circle.seed}',
        kind: TldrKind.circle,
        title: circle.name,
        lines: const [],
        count: 0,
        last: DateTime.fromMillisecondsSinceEpoch(0),
        opens: target,
        circle: circle,
      );
    }
    for (final i in plan.texts) {
      final c = saved[i];
      yield TldrCard(
        key: 'text:${c.id}',
        kind: c.group ? TldrKind.chat : TldrKind.dm,
        title: c.title,
        lines: const [],
        count: 0,
        last: c.date,
        opens: c,
        people: c.people,
      );
    }
  }

  final Map<int, TldrCard> _texts = {};

  // What the last counts made of each space, by its seed, and of each chat of another network. A count comes after a
  // word from any room or any network and is of all of them, so each part is made again only where something it was
  // made from is another.
  final _spaces = <String, _Made<_Said>>{};
  final _chats = <(InboxNetwork, String), _ChatCards>{};

  /// Goes up with each count, and says which of those the count that is on has come by.
  int _counted = 0;

  /// The ids of those blocked, gathered once for a count: [Buddies.isBlocked] walks the friends, and every message
  /// asks. The same set for as long as it says the same.
  Set<String> _blockedIds = const {};
  final Map<String, String?> _summaries = {};
  final Map<String, List<String>?> _replies = {};
  final Set<int> _changed = {};
  StreamSubscription<int>? _changes, _reads;
  Listenable? _inbox;
  Buddies? _buddies;
  String _blocked = '';
  Timer? _soonTimer, _tick;
  core.RecapClock? _pending;
  Future<void> _textWork = Future.value();
  String? _sign;
  bool? _model;
  int _generation = 0;
  bool _summing = false;
  final _refresh = <String>{};

  /// A deliberate retry must also bypass LocalAi's per-transcript cache.
  void resummarize() => _reset(core.RecapModelChange.retry);

  /// The card whose sentence the device's model is making right now; null while it isn't making one.
  String? _making;
  bool _started = false;
  bool _gone = false;

  /// A launcher refresh can reuse existing summaries without starting an AI job.
  final bool cacheOnly;
  String? cachedSummary(TldrCard card) => Summaries.chosen(app)
      ? summaryOf(card) ?? TldrCache(app, card.key, _input(card)).read()
      : null;

  /// Reads the day, and keeps it up to date until [dispose].
  void start() {
    if (_started) return;
    _started = true;
    HiddenChats.instance.addListener(_visibilityChanged);
    if (_access.home) {
      _changes = Sms.instance.changes.stream.listen(_textChanged);
      // Opening a thread can change its read state without changing any messages.
      _reads = Sms.instance.reads.stream.listen(_textChanged);
    }
    if (_access.spaces) {
      Voice.instance.addListener(_soon);
      Circles.instance.addListener(_soon);
      Snoozed.instance.addListener(_soon);
      _buddies = Buddies.instance..addListener(_friendsChanged);
      _blocked = _blockedNow();
    }
    if (_access.networks) {
      _inbox = (scope?.network ?? Inbox.instance.changes)..addListener(_soon);
    }
    _tick = Timer.periodic(every, (_) {
      // Whatever a network learned without a word is on its cards within the minute.
      for (final c in _chats.values) {
        c.told = true;
      }
      _count(force: clockSensitive);
    });
    Qwen.instance.selection.addListener(_modelChanged);
    Qwen.instance.summaryChanges.addListener(_summaryChanged);
    SummarySync.instance.addListener(_syncChanged);
    _count();
    if (_access.home) _queue(_readTexts);
  }

  void _visibilityChanged() {
    final hidden = HiddenChats.instance;
    _texts.removeWhere((thread, _) => hidden.hidesText(thread));
    _savedThreads.removeWhere((thread, _) => hidden.hidesText(thread));
    _count(force: true, reread: true);
    if (_access.home) _queue(_readTexts);
  }

  @override
  void dispose() {
    HiddenChats.instance.removeListener(_visibilityChanged);
    _gone = true;
    _changes?.cancel();
    _reads?.cancel();
    if (_started) {
      Qwen.instance.selection.removeListener(_modelChanged);
      Qwen.instance.summaryChanges.removeListener(_summaryChanged);
      SummarySync.instance.removeListener(_syncChanged);
      if (_access.spaces) {
        Voice.instance.removeListener(_soon);
        Circles.instance.removeListener(_soon);
        Snoozed.instance.removeListener(_soon);
      }
    }
    _inbox?.removeListener(_soon);
    _buddies?.removeListener(_friendsChanged);
    for (final c in _chats.values) {
      c.close();
    }
    _cancelRecount();
    _tick?.cancel();
    super.dispose();
  }

  /// Mark just the requested cards, including every space represented by a circle.
  /// One unavailable network must not prevent the other conversations being read.
  Future<bool> markRead(Iterable<TldrCard> cards) async {
    var success = true;
    core.RecapReadStamp stamp(TldrCard c) => (key: c.key, unread: c.missed, at: c.last.microsecondsSinceEpoch);
    final chosen = cards.toList(growable: false);
    final live = core.recapMark(_cards.map(stamp).toList(), [
      for (final c in chosen) (
        stamp: stamp(c), text: c.opens is Conversation, chat: c.opens is InboxChat, space: c.opens is VoiceChannel,
        helper: c.network is AccountHelper, thread: c.message?.thread != null, circle: c.circle != null,
      ),
    ]);
    for (final task in live) {
      final card = chosen[task.index];
      try {
        switch (task.receipt) {
          case core.RecapReceipt.text:
            final id = (card.opens as Conversation).id;
            await Sms.instance.markRead(id);
            _changed.add(id);
          case core.RecapReceipt.thread:
            final message = card.message!;
            await (card.network as AccountHelper).readThread((card.opens as InboxChat).id, message.thread!, message.id);
          case core.RecapReceipt.chat:
            await card.network!.markRead((card.opens as InboxChat).id);
          case core.RecapReceipt.space:
            Voice.instance.markRead(card.opens as VoiceChannel);
          case core.RecapReceipt.circle:
            Circles.instance.markRead(card.circle!);
        }
      } catch (_) {
        success = false;
      }
    }
    if (_changed.isNotEmpty) await _queue(_readChanged);
    _count();
    return success;
  }

  /// [work] after whatever reading of texts is under way: one at a time, in the order asked.
  Future<void> _queue(Future<void> Function() work) {
    return _textWork = _textWork.then((_) async {
      if (!_gone) await work();
    }).catchError((Object _) {});
  }

  // A network without per-chat notifications touches every visible source.
  void _soon() => _touch([if (_cards.isEmpty) 'all', for (final c in _cards) c.sourceId]);

  void _touch(List<String> changed, [int? deadline]) {
    if (_gone) return;
    final now = deadline ?? _clock().millisecondsSinceEpoch;
    final plan = core.recapWake(previous: _pending, changed: changed, now: now, texts: _changed.isNotEmpty);
    final next = plan.clock;
    _soonTimer?.cancel();
    _pending = next;
    if (next.wake case final at?) {
      _soonTimer = Timer(Duration(milliseconds: at - now), () => _touch([], at));
    }
    switch (plan.task) {
      case core.RecapDue.wait:
        return;
      case core.RecapDue.read:
        unawaited(_queue(_readChanged));
      case core.RecapDue.count:
        _count();
    }
  }

  void _cancelRecount() {
    _soonTimer?.cancel();
    _soonTimer = null;
    _pending = null;
  }

  String _blockedNow() => [for (final b in _buddies?.blocked ?? const []) b.id].join(',');

  /// Someone blocked, or unblocked: what they wrote goes from every card, or comes back. Nothing else of a friend
  /// changes a card.
  void _friendsChanged() {
    final now = _blockedNow();
    if (_gone || now == _blocked) return;
    _blocked = now;
    _soon();
    if (_access.home) _queue(_readTexts);
  }

  /// A conversation of texts changed (a negative one: any): it is read again once the run of changes has settled.
  void _textChanged(int thread) {
    if (_gone) return;
    _changed.add(thread);
    _touch(['text:$thread']);
  }

  static core.RecapPhonePage _phonePage(ConversationPage page, DateTime from, List<int> seen, int offset,
      {int lot = 0, int wanted = 0, bool weekly = false}) =>
      core.recapPhonePage((weekly: weekly, from: from.microsecondsSinceEpoch, lot: lot, offset: offset, next: page.next,
        floor: page.floor?.microsecondsSinceEpoch, seen: seen, wanted: wanted, rows: [
          for (final c in page.items) (
            id: c.id, at: c.date.microsecondsSinceEpoch, pinned: c.pinned, visible: _visible(c), unread: c.unread,
          ),
        ]));

  /// The conversations of texts in the day: the newest first, a lot at a time until a lot reaches back past the day.
  Future<void> _readTexts() async {
    final from = _clock().subtract(span);
    final want = <Conversation>[];
    final saved = <int, Conversation>{};
    var seen = <int>[];
    try {
      var offset = 0;
      for (var lot = 0;; lot++) {
        final page = await Sms.instance.conversationsPage(limit: mostTexts, offset: offset, pinned: lot == 0);
        if (_gone) return;
        final plan = _phonePage(page, from, seen, offset, lot: lot, wanted: want.length);
        seen = plan.seen;
        for (final i in plan.saved) {
          final c = page.items[i];
          saved[c.id] = c;
        }
        want.addAll(plan.read.map((i) => page.items[i]));
        if (plan.next == null) break;
        offset = plan.next!;
      }
    } catch (_) {
      // No store to read (a computer whose phone is out of reach): the other cards stand alone.
    }
    final keep = <int>{};
    for (final c in want) {
      final card = await _textCard(c, from);
      if (_gone) return;
      if (card != null) {
        _texts[c.id] = card;
        keep.add(c.id);
      }
    }
    _texts.removeWhere((id, _) => !keep.contains(id));
    _savedThreads..clear()..addAll(saved);
    // The first reading ends the bones, whatever it found.
    final first = !_textsRead;
    _textsRead = true;
    _count(force: first, reread: true);
  }

  /// The conversations said to have changed, each read again by itself; many at once, or any, and all are.
  Future<void> _readChanged() async {
    final ids = {..._changed};
    _changed.clear();
    if (ids.isEmpty) return;
    if (core.recapReload(ids.toList())) return _readTexts();
    final from = _clock().subtract(span);
    for (final id in ids) {
      Conversation? c;
      try {
        c = await Sms.instance.conversation(id);
      } catch (_) {
        c = null;
      }
      if (_gone) return;
      final plan = core.recapTextChange(
        state: c == null ? null : RecapAccess.textState(c), unread: c?.unread ?? false,
        at: c?.date.microsecondsSinceEpoch ?? 0, from: from.microsecondsSinceEpoch,
      );
      if (plan.keep) {
        _savedThreads[id] = c!;
      } else {
        _savedThreads.remove(id);
      }
      final card = plan.read ? await _textCard(c!, from) : null;
      if (_gone) return;
      if (card == null) {
        _texts.remove(id);
      } else {
        _texts[id] = card;
      }
    }
    _count(reread: true);
  }

  static bool _visible(Conversation c) => RecapAccess.text(c);

  /// [c]'s card: its messages of the day, or its unread ones where none came in the day; null where it has none.
  Future<TldrCard?> _textCard(Conversation c, DateTime from) async {
    final List<Message> recent;
    try {
      recent = await Sms.instance.messages(c.id, limit: mostMessages);
    } catch (_) {
      return null;
    }
    final rows = recent.reversed.toList(growable: false);
    final plan = core.recapSelect((network: 'text', source: 'text:${c.id}', title: c.title,
      at: c.date.microsecondsSinceEpoch, unread: c.unread ? 1 : 0, mentions: 0, snippet: c.snippet.trim().isNotEmpty,
      since: from.microsecondsSinceEpoch, rows: [
        for (final m in rows) (
          at: m.date.microsecondsSinceEpoch, mine: m.outgoing, unread: !m.read, tagged: false,
          blocked: !m.outgoing && Buddies.instance.isBlockedAddress(m.address), event: m.notice != null, thread: null,
          empty: m.body.trim().isEmpty && m.missing == null && m.attachments.isEmpty,
        ),
      ])).firstOrNull;
    if (plan == null) return null;
    final day = plan.rows.map((i) => rows[i]).toList(growable: false);
    final events = [
      for (final row in _phoneLines(c, day))
        TldrEvent(
          row.line, id: row.source.key,
          assets: [
            for (final (i, asset) in row.assets.indexed)
              TldrAsset(asset.kind, row.source.attachments[i].name ?? '',
                part: asset.part ? row.source.attachments[i].id : null),
          ],
        ),
    ];
    final lines = events.map((e) => e.line).toList();
    if (plan.snippet) {
      lines.add((who: c.group ? '' : c.title, text: core.recapPlain(ChatNotice.words(c.snippet)), at: c.date, mine: false));
    }
    if (lines.isEmpty) return null;
    return TldrCard(
      key: plan.key,
      events: events,
      kind: c.group ? TldrKind.chat : TldrKind.dm,
      title: c.title,
      lines: lines,
      count: plan.count,
      unread: plan.unread,
      last: DateTime.fromMicrosecondsSinceEpoch(plan.last, isUtc: c.date.isUtc),
      opens: c,
      people: c.people,
    );
  }

  /// Filter before reading messages or applying the card limit. A Discord
  /// account's DMs have no server, even when the same people are members.
  Iterable<TldrCard> _netCards(DateTime from, {bool destinations = false}) sync* {
    final community = scope;
    final network = community?.network;
    final available = community?.workspace?.mutedNow == false;
    for (final n in network != null ? [network] : Inbox.instance.ready) {
      final ws = workspacesOf(n);
      final chats = n.shownChats.toList(growable: false);
      final plan = core.recapCandidates((
        community: community != null, available: available, dms: community?.hasDms ?? false,
        destinations: destinations, since: from.microsecondsSinceEpoch,
      ), [
        for (final c in chats) (
          state: RecapAccess.linkedState(n, c), at: c.date.microsecondsSinceEpoch, unread: c.unread > 0,
          same: community == null || ws?.workspaceOf(c.id)?.key == community.key, group: c.group,
          kind: community == null ? '' : ws?.kindOf(c.id)?.name ?? '', hidden: _hidden.contains(c.id),
        ),
      ]);
      for (final row in plan) {
        final c = chats[row.index], direct = row.direct;
        if (row.list) _sources['inbox:${n.id}:${c.id}'] = (id: c.id, name: c.title, dm: direct);
        if (!row.read) continue;
        if (destinations) {
          yield TldrCard(
            key: 'net:${n.id}:${c.id}',
            kind: direct ? TldrKind.dm : TldrKind.chat,
            title: c.title,
            lines: const [],
            count: 0,
            last: c.date,
            opens: c,
            network: n,
            where: n.name,
            people: [Person(address: '${c.network}:${c.id}', name: c.title, photo: c.avatar)],
          );
          continue;
        }
        yield* _chatCards(n, c, from, direct: direct, mentions: ws?.channelOf(c.id)?.mentions ?? 0);
      }
    }
  }

  /// [_netCards] for a count.
  List<TldrCard> _linkedCards(DateTime from) {
    final cards = _netCards(from).toList();
    // A chat read just now can bring a name for someone who wrote in one gone past before it: that one is read again.
    return _chats.values.any((c) => c.asked == _counted && c.told) ? _netCards(from).toList() : cards;
  }

  /// [c]'s cards: those last made of it for as long as they stand ([_ChatCards]).
  List<TldrCard> _chatCards(InboxNetwork n, InboxChat c, DateTime from, {required bool direct, required int mentions}) {
    final kept = _chats[(n, c.id)] ??= _ChatCards(n.changesFor(c.id));
    kept.asked = _counted;
    // All that its cards take from elsewhere than its messages.
    final of = (
      _rowOf(c), n.name, workspacesOf(n)?.workspaceOf(c.id)?.me, direct, mentions, Words.instance.language, //
      n.localList('blocked'), n.localList('deleted_msg_${c.id}'),
    );
    final had = kept.made, stands = had != null && had.stands(of, from);
    if (stands && !kept.told) return had.what;
    kept
      ..told = false
      ..read = _counted;
    final messages = n.shownMessages(c.id);
    if (stands && messages.length == kept.count && listEquals(messages, kept.messages)) return had.what;
    final plan = core.recapDependencies(
      rows: [for (final m in messages) (
        at: m.date.microsecondsSinceEpoch, mine: m.mine, sender: m.senderId, name: m.sender,
        mentions: [for (final mention in m.mentions) mention.user],
      )],
      from: from.microsecondsSinceEpoch, previous: kept.people,
      stable: messages.isNotEmpty && identical(messages.first, kept.messages.firstOrNull),
    );
    if (plan.changes.isNotEmpty) {
      final earlier = [for (final MapEntry(:key, :value) in _chats.entries) if (key.$1 == n && value.read != _counted) value];
      final affected = core.recapDependents(plan.changes, [for (final chat in earlier) (names: chat.people)]);
      for (final index in affected) {
        earlier[index].told = true;
      }
    }
    final until = plan.until == null ? null : DateTime.fromMicrosecondsSinceEpoch(plan.until!);
    kept
      ..people = plan.names
      // The same objects again where the network keeps them. Where it makes them anew at each asking none would ever be
      // the same, and no more than the first is held on to.
      ..messages = messages.take(plan.retain).toList()
      ..count = messages.length
      ..made = _Made(_conversations(n, c, messages, from, direct: direct, mentions: mentions).toList(), of: of, since: from, until: until);
    return kept.made!.what;
  }

  Iterable<TldrCard> _conversations(InboxNetwork n, InboxChat c, List<InboxMessage> messages, DateTime from, {required bool direct, required int mentions}) sync* {
    debugChats++;
    final plans = core.recapSelect((network: n.id, source: 'net:${n.id}:${c.id}', title: c.title,
      at: c.date.microsecondsSinceEpoch, unread: c.unread, mentions: mentions, snippet: c.snippet.trim().isNotEmpty,
      since: from.microsecondsSinceEpoch, rows: [
        for (final m in messages) (
          at: m.date.microsecondsSinceEpoch, mine: m.mine, unread: m.unreadReply, tagged: m.mentioned,
          blocked: !m.mine && m.senderId.isNotEmpty && n.isBlocked(m.senderId), event: m.event, thread: m.thread,
          empty: m.text.trim().isEmpty && m.media.isEmpty,
        ),
      ]));
    for (final plan in plans) {
      if (_netCard(n, c, messages, plan, direct) case final card?) yield card;
    }
  }

  static Iterable<({InboxMessage source, TldrLine line, core.RecapCredit credit})> _linkedLines(
    InboxChat c, List<InboxMessage> messages, {String? me, bool weekly = false}
  ) sync* {
    final credits = core.recapCredits(
      weekly: weekly, group: c.group, me: me,
      rows: [
        for (final m in messages) (
          mine: m.mine, named: m.sender.isNotEmpty, mentioned: m.mentioned,
          mentions: [if (me != null) for (final tag in m.mentions) tag.user],
          media: [if (!weekly) for (final f in m.media) (kind: f.kind, thumb: f.thumbPath != null)],
        ),
      ],
    );
    for (final (i, credit) in credits.indexed) {
      final m = messages[i];
      final text = _netWords(m);
      if (text.isEmpty) continue;
      final who = switch (credit.byline) {
        core.RecapByline.you => 'You'.t,
        core.RecapByline.sender => m.sender,
        core.RecapByline.address => m.senderId,
        core.RecapByline.title => c.title,
        core.RecapByline.blank => '',
      };
      yield (source: m, line: (who: who, text: text, at: m.date, mine: m.mine), credit: credit);
    }
  }

  static TldrAsset _preview(InboxMedia f, core.RecapIllustration asset) =>
      TldrAsset(asset.kind, f.name ?? '', path: switch (asset.image) {
        core.RecapImage.thumb => f.thumbPath,
        core.RecapImage.original => f.path,
        core.RecapImage.none => null,
      });

  TldrCard? _netCard(InboxNetwork n, InboxChat c, List<InboxMessage> messages, core.RecapSelection plan, bool direct) {
    final day = plan.rows.map((i) => messages[i]).toList(growable: false);
    final me = workspacesOf(n)?.workspaceOf(c.id)?.me;
    final events = [
      for (final row in _linkedLines(c, day, me: me))
        TldrEvent(
          row.line, id: row.source.id, replyTo: row.source.replyTo, thread: row.source.thread,
          tagged: row.credit.tagged,
          assets: [for (final (i, asset) in row.credit.assets.indexed) _preview(row.source.media[i], asset)],
        ),
    ];
    final lines = events.map((e) => e.line).toList();
    // Nothing held of it yet (a network that brings a chat's messages when it is opened): its last line.
    if (plan.snippet) {
      lines.add((who: c.lastFromMe ? 'You'.t : (c.group ? '' : c.title), text: core.recapPlain(c.snippet), at: c.date, mine: c.lastFromMe));
    }
    if (lines.isEmpty) return null;
    final ping = plan.mention == null ? null : messages[plan.mention!];
    return TldrCard(
      key: plan.key,
      message: plan.newest == null ? null : messages[plan.newest!],
      mentioned: plan.mentioned,
      mention: ping == null ? null : (who: ping.sender, text: _netWords(ping), at: ping.date, mine: false),
      events: events,
      kind: direct ? TldrKind.dm : TldrKind.chat,
      title: plan.title,
      where: n.name,
      lines: lines,
      count: plan.count,
      unread: plan.unread,
      last: DateTime.fromMicrosecondsSinceEpoch(plan.last, isUtc: c.date.isUtc),
      opens: c,
      network: n,
      people: [Person(address: '${c.network}:${c.id}', name: c.title, photo: c.avatar)],
    );
  }

  /// Only the original voice objects carry the local channel handle.
  Iterable<VoiceChannel> _roomSources(Iterable<VoiceChannel> source, String? circle, {Set<String>? seen}) sync* {
    final rooms = source.toList(growable: false);
    final plan = core.recapSpaceSources(circle: circle != null, destinations: seen != null, rows: [
      for (final v in rooms) (
        hangout: v.hangout, same: v.circle == circle, archived: Voice.instance.archived(v),
        snoozed: Snoozed.instance.hides(Snoozed.space(v.room)), outside: v.blend && Circles.instance.blends.outOf(v.seed),
        hidden: _hidden.contains(v.room), known: seen?.contains('space:${v.seed}') ?? false,
      ),
    ]);
    for (final row in plan) {
      final v = rooms[row.index];
      if (row.list) _sources['space:${v.seed}'] = (id: v.room, name: v.name, dm: false);
      if (row.read) yield v;
    }
  }

  /// Home shows standalone spaces. Inside a circle each space has its own
  /// preview, reply target and read action, including a shared blend.
  List<TldrCard> _spaceCards(DateTime from) {
    final out = <TldrCard>[];
    final circle = scope?.circle;
    if (scope != null && circle == null) return out;
    for (final v in _roomSources(circle?.channels ?? Voice.instance.channels, circle?.seed)) {
      final said = _space(v, from);
      if (said.last == null || said.lines.isEmpty) continue;
      out.add(TldrCard(
        key: 'space:${v.seed}',
        kind: TldrKind.chat,
        title: v.name,
        where: circle?.name ?? 'Space'.t,
        lines: said.lines,
        events: said.events,
        count: said.count,
        unread: said.unread,
        mentioned: said.mention != null,
        mention: said.mention,
        last: said.last!,
        opens: v,
        people: [Person(address: 'space:${v.seed}', name: v.name)],
      ));
    }
    return out;
  }

  /// The cards of the circles, each with every space of it that was written in.
  List<TldrCard> _circleCards(DateTime from) {
    final out = <TldrCard>[];
    final circles = Circles.instance.all.toList();
    final events = <TldrEvent>[];
    final channels = [for (final circle in circles) circle.channels.toList(growable: false)];
    final readable = core.recapCircleRooms([
      for (final list in channels) list.map(RecapAccess.spaceState).toList(),
    ]);
    final rooms = [
      for (final (i, picks) in readable.indexed) [
        for (final v in picks.map((index) => channels[i][index]))
          if (_space(v, from) case final said when said.last != null && said.lines.isNotEmpty) (v, said),
      ],
    ];
    final groups = core.recapGroups([
      for (final list in rooms) [
        for (final (v, said) in list) (
          room: v.room, name: v.name, last: said.last!.microsecondsSinceEpoch, count: said.count,
          unread: said.unread, ping: said.mention?.at.microsecondsSinceEpoch,
          times: [for (final e in said.events) e.line.at.microsecondsSinceEpoch],
        ),
      ],
    ]);
    for (final list in rooms) {
      for (final (_, said) in list) {
        events.addAll(said.events);
      }
    }
    for (final group in groups) {
      final circle = circles[group.circle];
      final (target, said) = rooms[group.circle][group.target];
      final selected = [for (final i in group.rows) events[i]];
      out.add(TldrCard(
        key: 'circle:${circle.seed}', kind: TldrKind.circle, title: circle.name, where: group.place,
        events: selected, lines: [for (final e in selected) e.line],
        count: group.count, unread: group.unread, mentioned: said.mention != null, mention: said.mention,
        last: DateTime.fromMicrosecondsSinceEpoch(group.last), opens: target, replyLines: said.lines, circle: circle,
      ));
    }
    return out;
  }

  /// How many times a space's messages, and another network's chat's, have been gone through for a card, for a test to
  /// count.
  @visibleForTesting
  static int debugSpaces = 0, debugChats = 0;

  /// The number of events visited to compute card signatures in a test.
  @visibleForTesting
  static int debugSignatureEvents = 0;

  /// What was said in the space [v] ([_saidIn]): what was last made of it, for as long as that stands.
  _Said _space(VoiceChannel v, DateTime from) {
    final voice = Voice.instance, room = voice.heldHangout(v);
    final unread = voice.unreadIn(v, but: _blockedIds.contains);
    // The space whole, as each of its messages opens it, and all else that [_saidIn] looks at.
    final context = (_spaceOf(v), room, room?.changes, room?.me, _blockedIds, Words.instance.language);
    final of = (context, room?.messages, unread);
    final had = _spaces[v.seed];
    if (had != null && had.stands(of, from)) return (had..asked = _counted).what;
    final said = _saidIn(v, from, room, unread, context, had?.what);
    // A space with no room open is read from what is kept of it at every count.
    if (room == null) return said;
    final cache = core.recapValidity(since: from.millisecondsSinceEpoch, unread: unread, rows: [
      for (final m in room.messages) (at: m.at, mine: m.from == room.me, blocked: _blockedIds.contains(m.from), named: m.name.isNotEmpty),
    ]);
    if (cache.keep) {
      final until = cache.until;
      _spaces[v.seed] = _Made(said, of: of, since: from, until: until == null ? null : DateTime.fromMillisecondsSinceEpoch(until))..asked = _counted;
    }
    return said;
  }

  /// What was said in the space [v]: its messages of the day, or its unread ones where none came in the day.
  _Said _saidIn(VoiceChannel v, DateTime from, HangoutRoom? room, int unread, Object context, _Said? previous) {
    debugSpaces++;
    final voice = Voice.instance;
    final messages = voice.messagesIn(v);
    final me = room?.me;
    final plan = core.recapSelect((network: 'space', source: 'space:${v.room}', title: v.name,
      at: 0, unread: unread, mentions: 0, snippet: false, since: from.millisecondsSinceEpoch, rows: [
        for (final m in messages) (
          at: m.at, mine: m.from == me, blocked: _blockedIds.contains(m.from), tagged: room?.mentionsMe(m) ?? false,
          unread: false, event: false, thread: m.thread, empty: false,
        ),
      ])).firstOrNull;
    if (plan == null) return (context: context, sources: const [], lines: const [], events: const [], count: 0, unread: unread, mention: null, last: null);
    final day = [for (final i in plan.rows) messages[i]];
    // A new message usually leaves all previous messages in place. Only reuse
    // formatted events for identical immutable messages in the same context.
    // Keep deriving membership, mentions and unread counts from today's input.
    final prior = previous?.context == context ? previous : null;
    final events = [
      for (final (i, m) in day.indexed)
        if (prior != null && i < prior.sources.length && identical(m, prior.sources[i]))
          prior.events[i]
        else if (core.recapPlain(m.summary) case final words when words.isNotEmpty)
          TldrEvent(
            (
              who: m.from == me ? 'You'.t : (m.name.isNotEmpty ? m.name : voice.nameOf(m.from)),
              text: words,
              at: DateTime.fromMillisecondsSinceEpoch(m.at),
              mine: m.from == me,
            ),
            id: m.id,
            space: v,
            replyTo: m.reply?.id,
            thread: m.thread,
            tagged: room?.mentionsMe(m) ?? false,
            assets: [for (final f in m.files) TldrAsset(InboxMedia.kindOf(f.mime), f.name, thumb: f.thumb, file: f)],
          ),
    ];
    final lines = events.map((e) => e.line).toList();
    final ping = plan.mention == null ? null : messages[plan.mention!];
    final TldrLine? mention = ping == null ? null : (
      who: ping.name.isEmpty ? voice.nameOf(ping.from) : ping.name,
      text: core.recapPlain(ping.summary),
      at: DateTime.fromMillisecondsSinceEpoch(ping.at),
      mine: false,
    );
    // Empty lines are filtered above. Never reuse events by index if the
    // resulting list no longer corresponds one to one with its messages.
    return (
      context: context, sources: day.length == events.length ? day : const [],
      lines: lines, events: events, count: plan.count, unread: plan.unread, mention: mention,
      last: DateTime.fromMillisecondsSinceEpoch(plan.last),
    );
  }

  /// Whether all that is drawn of [cards], and of the [conversations], is as it was when the dashboard was last told.
  bool _stands(List<TldrCard> cards) {
    if (_on != _today || _apart || !_sameEach(cards, _cards, (a, b) => a.same(b))) return false;
    final drawn = _drawn;
    if (drawn == null) return true;
    return _sameEach(drawn, _destinations ??= _destinationsForWidgets().toList(growable: false), (a, b) => a.same(b));
  }

  /// The cards counted again from what is held; the dashboard is told only where something it shows changed. [reread]:
  /// conversations of texts were read again. A card and a favourite show more of one than the signature here holds (a
  /// face, a draft, a pin), and most of what a message is told by (sent, delivered, read) shows nowhere.
  void _count({bool force = false, bool reread = false}) {
    if (_gone) return;
    // A read, source change or periodic refresh also consumes queued updates.
    if (_changed.isEmpty) _cancelRecount();
    _destinations = null;
    final refresh = ProfileSession.begin(ProfileTask.dashboardRefresh);
    final from = _clock().subtract(span);
    final previous = _sources;
    if (scope != null) _sources = {};
    // What the last count did not come by is of a space or a chat that is gone from the day.
    _spaces.removeWhere((_, s) => s.asked != _counted);
    _chats.removeWhere((_, c) {
      if (c.asked != _counted) c.close();
      return c.asked != _counted;
    });
    _counted++;
    final blocked = core.recapBlockedIds([
      if (_access.spaces) for (final b in Buddies.instance.all) (id: b.id, state: b.state),
    ]).toSet();
    if (!setEquals(blocked, _blockedIds)) _blockedIds = blocked;
    final texts = _access.home ? [for (final e in _texts.entries) if (!HiddenChats.instance.hidesText(e.key)) e.value] : const <TldrCard>[];
    final live = core.recapLiveTexts(
      [for (final c in texts) (unread: c.missed, at: c.last.microsecondsSinceEpoch)], from.microsecondsSinceEpoch,
    );
    final cards = TldrCard.order([
      for (final i in live) texts[i],
      if (_access.networks) ..._linkedCards(from),
      if (_access.spaces) ..._spaceCards(from),
      if (_access.home) ..._circleCards(from),
    ], sources: _cards.map((c) => c.sourceId), now: now);
    final snapshot = core.recapSnapshot(
      scope: scope?.name, summaries: _summaries.keys.toList(), replies: _replies.keys.toList(),
      rows: [for (final c in cards) (
        summary: _summaryKey(c), reply: _replyKey(c), unread: c.unread, count: c.count, mentioned: c.mentioned,
        mention: c.mention?.toString(), title: c.title, events: _eventKey(c),
      )],
    );
    refresh?.end();
    final sources = mapEquals(previous, _sources);
    core.RecapRefresh refreshAction([bool? matches]) => core.recapRefresh(
      force: force, same: snapshot.signature == _sign, sources: sources, reread: reread, matches: matches,
    );
    var action = refreshAction();
    if (action == core.RecapRefresh.compare) action = refreshAction(_stands(cards));
    if (action == core.RecapRefresh.keep) return;
    if (action == core.RecapRefresh.work) {
      unawaited(_sum());
      return;
    }
    _sign = snapshot.signature;
    _cards = cards;
    _destinations = null;
    // Sentences for cards that are gone, or whose messages have changed since, are let go.
    for (final key in snapshot.forget) {
      _summaries.remove(key);
    }
    for (final key in snapshot.withdraw) {
      _replies.remove(key);
    }
    notifyListeners();
    unawaited(_sum());
  }

  /// A card's sentence is for its messages as they stood: a new one, or one read, and it is made again.
  static final _versions = Expando<({String digest, String key})>();
  static String _summaryKey(TldrCard c) {
    final input = _input(c), kept = _versions[c];
    if (kept != null && kept.digest == input) return kept.key;
    final key = core.recapSummaryVersion(key: c.key, last: c.last.millisecondsSinceEpoch, digest: input);
    _versions[c] = (digest: input, key: key);
    return key;
  }

  // A provider may fill in a reply, mention or attachment without changing
  // the summary text, last message or unread count.
  // Reuse the hash only while the immutable events themselves are reused.
  // Weak keys let discarded histories go with their cards.
  static final _eventKeys = Expando<int>();
  static int _eventKey(TldrCard c) => _eventKeys[c.events] ??= _hashEvents(c.events);

  static int _hashEvents(List<TldrEvent> events) {
    debugSignatureEvents += events.length;
    return Object.hashAll(events.map((e) => Object.hash(
      e.id, e.line, e.space?.room, e.thread, e.replyTo, e.tagged,
      e.assets.isEmpty ? 0 : Object.hashAll(e.assets.map((a) => (a.kind, a.label))),
    )));
  }

  static String _replyKey(TldrCard c) => c._ids.version;

  void _syncChanged() {
    if (_gone) return;
    if (SummarySync.instance.sending) {
      for (final c in _cards) {
        final text = _summaries[_summaryKey(c)];
        if (text != null) SummarySync.instance.publish(SummaryKind.tldr, c.transcript(), text);
      }
    }
    notifyListeners();
    unawaited(_sum());
  }

  /// Only discard results made with a model that changed.
  void _modelChanged() => _reset(core.RecapModelChange.model);
  void _summaryChanged() => _reset(core.RecapModelChange.summary);

  void _reset(core.RecapModelChange event) {
    final cards = _cards;
    final plan = core.recapReset(
      event: event, gone: _gone, chosen: !_gone && Summaries.chosen(app),
      worth: event == core.RecapModelChange.retry ? cards.map(_worthSumming).toList() : const [],
    );
    if (plan == null) return;
    if (plan.refresh case final positions?) {
      Qwen.instance.retrySummaries();
      _refresh
        ..clear()
        ..addAll(positions.map((i) => _summaryKey(cards[i])));
    }
    _generation++;
    if (plan.replies) _replies.clear();
    if (plan.summaries) {
      _summaries.clear();
      _making = null;
      _model = null;
    }
    notifyListeners();
    unawaited(_sum());
  }

  /// Summarize cards in order, missed first. Only visible reply controls
  /// get suggestions after the summary queue drains.
  Future<void> _sum() async {
    core.RecapRun run(bool busy) => core.recapRun((
      cacheOnly: cacheOnly, busy: busy, gone: _gone, chosen: !_gone && Summaries.chosen(app),
      model: _model, ready: _model == false && Qwen.instance.ready,
    ));
    var work = run(_summing);
    if (work == core.RecapRun.stop) return;
    _summing = true;
    try {
      for (;; work = run(false)) {
        if (work == core.RecapRun.stop) return;
        final generation = _generation;
        if (work == core.RecapRun.probe) {
          final status = await LocalAi.instance.status();
          if (_gone || generation != _generation) continue;
          _model = status == 'available';
          // The day may be [thought] through already.
          if (_model == true) _news = true;
        }
        if (_model == false && run(false) == core.RecapRun.stop) return;
        final next = _progress;
        final sentence = next.sentence == null ? null : _cards[next.sentence!];
        if (sentence != null) {
          final key = _summaryKey(sentence);
          final cache = TldrCache(app, sentence.key, _input(sentence));
          final saved = next.refresh ? null : cache.read();
          if (saved != null) {
            ProfileSession.cacheHit();
            _summaries[key] = saved;
            _news = true;
            SummarySync.instance.publish(SummaryKind.tldr, sentence.transcript(), saved);
            continue;
          }
          final shown = _making != null;
          _making = key;
          if (!shown) notifyListeners();
          String? said;
          bool wanted() => core.recapWantsSummary(
            gone: _gone, current: generation == _generation, chosen: !_gone && Summaries.chosen(app),
            present: !_gone && _cards.any((c) => _summaryKey(c) == key), desktop: !_gone && _desktopAnswer(sentence) != null,
          );
          try {
            said = await LocalAi.instance.summarize(sentence.transcript(), kind: SummaryKind.tldr,
                refresh: next.refresh, task: ProfileTask.dashboard, wanted: wanted);
          } catch (_) {
            said = null;
          }
          if (_gone) return;
          if (!wanted()) continue;
          _refresh.remove(key);
          _summaries[key] = said;
          cache.save(said);
          SummarySync.instance.publish(SummaryKind.tldr, sentence.transcript(), said);
          // Still [_making] while another card waits for its sentence, so the card at the top doesn't blink.
          if (_progress.sentence == null) _making = null;
          notifyListeners();
          continue;
        }
        _notMaking();
        if (next.reply == null) break;
        final reply = _cards[next.reply!];
        final key = _replyKey(reply);
        List<String>? replies;
        bool wanted() => core.recapWantsReply(
          gone: _gone, current: generation == _generation, focused: _focusedReplies.containsValue(key),
        );
        try {
          replies = await LocalAi.instance.replies(reply.aiLines(), wanted: wanted);
        } catch (_) {
          replies = null;
        }
        if (_gone) return;
        if (!wanted()) {
          // No longer asked for: nothing is awaited ([thought]).
          _news = true;
          continue;
        }
        _replies[key] = replies;
        notifyListeners();
      }
    } finally {
      _summing = false;
      _notMaking();
      if (!_gone && _news) notifyListeners();
    }
  }

  void _notMaking() {
    if (_making == null) return;
    _making = null;
    _news = true;
  }

  /// Enough to sum up, as the list has it (lib/ai/summaries.dart): a few lines, or one long one. Less is shown whole.
  static final _worth = Expando<bool>();
  static bool _worthSumming(TldrCard c) => _worth[c.lines] ??= core.recapWorth([for (final line in c.lines) line.text.length]);

  static Iterable<({Message source, TldrLine line, List<core.RecapPhoneAsset> assets})> _phoneLines(
    Conversation c, List<Message> rows,
  ) sync* {
    // An unread conversation can supply a snippet before its history arrives.
    // There are no senders or media to resolve for that card yet.
    if (rows.isEmpty) return;
    final lines = core.recapPhoneLines(
      people: [for (final p in c.people) p.address], heic: readsHeic(),
      rows: [
        for (final m in rows) (
          mine: m.outgoing, address: m.address, body: m.body.trim().isNotEmpty, missing: m.missing != null,
          parts: [for (final f in m.attachments) (mime: f.type, name: f.name)],
        ),
      ],
    );
    for (final (i, plan) in lines.indexed) {
      final m = rows[i];
      final text = switch (plan.caption) {
        core.RecapCaption.body => core.recapPlain(ChatNotice.words(m.body.trim())),
        core.RecapCaption.missing => m.missing!.t,
        core.RecapCaption.sticker => 'Sticker'.t,
        core.RecapCaption.picture => 'Picture'.t,
        core.RecapCaption.video => 'Video'.t,
        core.RecapCaption.audio => 'Audio'.t,
        core.RecapCaption.file => 'File'.t,
        core.RecapCaption.empty => '',
      };
      if (text.isEmpty) continue;
      final who = m.outgoing ? 'You'.t : plan.person == null ? m.address : c.people[plan.person!].label;
      yield (source: m, line: (who: who, text: text, at: m.date, mine: m.outgoing), assets: plan.assets);
    }
  }

  /// Another network's message's words as a line, or what it carries.
  static String _netWords(InboxMessage m) {
    final line = core.recapLinkedCaption(m.text, m.media.firstOrNull?.kind);
    return switch (line.caption) {
      core.RecapCaption.body => line.text,
      core.RecapCaption.picture => 'Picture'.t,
      core.RecapCaption.sticker => 'Sticker'.t,
      core.RecapCaption.video => 'Video'.t,
      core.RecapCaption.audio => 'Audio'.t,
      core.RecapCaption.file => 'File'.t,
      core.RecapCaption.empty || core.RecapCaption.missing => '',
    };
  }
}

/// What was said in a space, as its card has it, or its circle's.
typedef _Said = ({
  Object context, List<HangoutMessage> sources, List<TldrLine> lines, List<TldrEvent> events,
  int count, int unread, TldrLine? mention, DateTime? last,
});

/// Something made out of messages for a day that began at [since], and all else it was made from ([of], compared as
/// one). It stands while that is the same and the day has let none of the messages go: [until] is the first it will.
class _Made<T> {
  _Made(this.what, {required this.of, required this.since, this.until});
  final T what;
  final Object of;
  final DateTime since;
  final DateTime? until;

  /// The count that asked for it last ([TldrDay._counted]).
  int asked = 0;

  bool stands(Object of, DateTime from) => core.recapCachedWindow(
    same: this.of == of, from: from.microsecondsSinceEpoch, since: since.microsecondsSinceEpoch, until: until?.microsecondsSinceEpoch,
  );
}

/// The cards made of a chat of another network, and what is known of it since.
///
/// Reading a chat is the dear part of a count: a network may make every message anew at each asking. So it is read
/// again only once the network has told of it, or of no one chat ([InboxNetwork.changesFor]), which every change of a
/// chat's messages ends in; and once a minute, for the little a network learns without a word (a name, looked up for
/// a profile), which it could be that long in showing before too.
class _ChatCards {
  _ChatCards(this._changes) {
    _changes.addListener(_tell);
  }
  final Listenable _changes;
  void _tell() => told = true;
  void close() => _changes.removeListener(_tell);

  /// Whether there has been word of it since it was read.
  bool told = true;

  /// The counts that asked for it and that read it last ([TldrDay._counted]).
  int asked = 0, read = 0;
  _Made<List<TldrCard>>? made;

  /// The messages it had, and whom they were from or mention, each by the name drawn (none where only mentioned).
  List<InboxMessage> messages = const [];
  List<core.RecapHandle> people = const [];

  /// How many messages it had, of which [messages] may be only the first: a chat with nothing left but that one is
  /// not as it was.
  int count = 0;
}
