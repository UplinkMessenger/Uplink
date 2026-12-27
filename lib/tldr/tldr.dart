import 'dart:async';
import 'dart:convert';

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
import '../inbox/workspaces.dart' show InboxWorkspace, WorkspaceChatKind, WorkspaceFeature, workspacesOf;
import '../l10n/words.dart';
import '../ai/local_ai.dart';
import '../chat/message_format.dart';
import '../perf/profile.dart';
import '../chat/scheduled.dart' show ScheduledMessage, Scheduling;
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
  bool enabled(AppState app) => app.flag('tldr_dashboard:$key', fallback: false);
  void setEnabled(AppState app, bool on) => app.setFlag('tldr_dashboard:$key', on);

  String get _hiddenKey => 'tldr_hidden_v1:$key';
  Set<String> _hidden(AppState app) {
    try {
      final saved = jsonDecode(app.choice(_hiddenKey, '[]'));
      if (saved is List) return saved.whereType<String>().toSet();
    } on FormatException {
      // A damaged preference falls back to all eligible conversations.
    }
    return {};
  }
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
    (c.network, c.id, c.title, c.date, c.snippet, c.unread, c.group, c.avatar, c.lastFromMe, c.pinned, c.service, c.stranger, c.cold, c.flag, c.muted);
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

  /// Public room IDs only. Never put the private circle or space seed in settings.
  String get sourceId => circle != null ? 'circle:${circle!.room}' : switch (opens) {
    final VoiceChannel space => Snoozed.space(space.room),
    final InboxChat chat => 'inbox:${chat.network}:${chat.id}',
    _ => key,
  };
  String get networkId => network?.id ?? (opens is Conversation ? 'text' : 'uplink');

  /// The spotlight quotes and suggests replies only for the space it will open.
  /// A circle's summary covers all of its active spaces.
  final List<TldrLine> replyLines;

  String get replyKey => switch (opens) {
    final VoiceChannel space => 'space:${space.seed}',
    _ => key,
  };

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
  List<String> get writers {
    final out = <String>[];
    for (final l in lines.reversed) {
      if (!l.mine && l.who.isNotEmpty && !out.contains(l.who)) out.add(l.who);
    }
    return out;
  }

  /// Its lines as the device's model reads a conversation (lib/ai/local_ai.dart): `<name>: <words>`, a line each, the
  /// oldest first, the newest [most] of them; never more than [Summaries.most].
  String transcript({int most = Summaries.most}) {
    if (most > Summaries.most) most = Summaries.most;
    final shown = lines.length > most ? lines.sublist(lines.length - most) : lines;
    return core.recapTranscript([for (final l in shown) (who: l.who, mine: l.mine, text: l.text)]);
  }

  /// Its newest lines as the device's model reads them for replies (lib/ai/local_ai.dart), the oldest first.
  List<AiLine> aiLines({int most = 12}) {
    final shown = replyLines.length > most ? replyLines.sublist(replyLines.length - most) : replyLines;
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

  /// How far back the dashboard reads.
  static const span = Duration(hours: 24);

  /// The most conversations of texts read, the newest first, and the most messages read of each.
  static const mostTexts = 40;
  static const mostMessages = 80;

  /// The most unread lines a card shows where they are older than the day.
  static const mostUnread = 20;

  /// The most cards shown, the missed first.
  static const most = 60;

  /// A run of changes is waited out this long before the cards are counted again.
  static const settle = Duration(milliseconds: 600);

  /// A busy room must still advance the visible queue while messages keep arriving.


  /// How often the day moves on by itself, so what grows older than it goes.
  static const every = Duration(minutes: 1);

  /// The cards, the missed first ([TldrCard.order]); empty until something is found.
  List<TldrCard> get cards => _cards;
  List<TldrCard> _cards = const [];

  /// The conversations of texts are still being read for the first time.
  bool get reading => scope == null && !_textsRead;
  bool _textsRead = false;

  // Index by the same target used for scheduled messages. Persist only
  // exclusions, so newly joined conversations are included by default.
  Map<String, TldrSource> _sources = {};
  Iterable<TldrSource> get sources => _sources.values;
  late Set<String> _hidden = scope?._hidden(app) ?? {};
  bool shown(TldrSource source) => !_hidden.contains(source.id);
  bool includes(ScheduledMessage message) {
    final source = _sources[message.conversation];
    return scope == null || (source != null && shown(source));
  }

  void setSources(Map<String, bool> changes) {
    final community = scope;
    if (_gone || community == null) return;
    // Keep exclusions for temporarily muted or unavailable sources.
    var raw = jsonEncode(_hidden.toList());
    for (final s in sources) {
      final selected = changes[s.id];
      if (selected != null) raw = core.recapHide(raw: raw, chat: s.id, hide: !selected);
    }
    final next = (jsonDecode(raw) as List).cast<String>().toSet();
    if (setEquals(next, _hidden)) return;
    _hidden = next;
    app.keep(community._hiddenKey, raw);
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

  String? summaryOf(TldrCard c) => Summaries.chosen(app) ? _desktopAnswer(c) ?? _summaries[_summaryKey(c)] : null;

  /// Up to three replies the device's model suggests for [c] where someone else wrote last; null where there are none
  /// (yet).
  List<String>? repliesOf(TldrCard c) => _replies[_replyKey(c)];

  final _focusedReplies = <Object, String>{};

  /// The spotlight and visible rows in Needs a reply share the same queue.
  /// Each row withdraws its request when it leaves the viewport.
  void focusReplies(TldrCard? card, {Object? owner}) {
    final source = owner ?? this;
    if (_gone || card == null || !_wantsReplies(card)) {
      _focusedReplies.remove(source);
      return;
    }
    final next = _replyKey(card);
    if (_focusedReplies[source] == next) return;
    _focusedReplies[source] = next;
    if (!_replies.containsKey(next)) {
      // A card can become selected during build.
      scheduleMicrotask(() {
        if (!_gone && _focusedReplies[source] == next) unawaited(_sum());
      });
    }
  }

  /// How far the device's model has got through the cards it sums up, while it is making one's sentence; null at any
  /// other time: no model, nothing to sum up, only replies being made, all done or failed. TL;DR's card draws it.
  ({int done, int of})? get thinking {
    if (_making == null || _model != true) return null;
    var work = 0, done = 0;
    for (final c in _cards) {
      if (!_worthSumming(c)) continue;
      work++;
      if (_summaries.containsKey(_summaryKey(c)) || _desktopAnswer(c) != null) done++;
    }
    return done >= work ? null : (done: done, of: work);
  }

  /// The device's model has gone through every card there was something to do for.
  bool get thought => _model == true && _cards.every((c) => !_needsSentence(c) && !_needsReplies(c));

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
    final seen = cards.map((c) => c.key).toSet();
    final from = _clock().subtract(span);
    if (scope?.isCircle != true) {
      for (final c in _netCards(from, destinations: true)) {
        if (seen.add(c.key)) yield c;
      }
    }
    if (scope?.network == null) {
      for (final v in scope?.circle?.channels ?? Voice.instance.channels) {
        if (!v.hangout ||
            v.circle != scope?.id ||
            Voice.instance.archived(v) ||
            Snoozed.instance.hides(Snoozed.space(v.room)) ||
            v.blend && Circles.instance.blends.outOf(v.seed) ||
            !shown((id: v.room, name: v.name, dm: false)) ||
            !seen.add('space:${v.seed}')) {
          continue;
        }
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
    }
    if (scope != null) return;
    for (final circle in Circles.instance.all) {
      if (!seen.add('circle:${circle.seed}')) continue;
      final target = circle.channels.where(_allowedSpace).firstOrNull;
      if (target == null) continue;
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
    for (final c in _savedThreads.values) {
      if (seen.contains('text:${c.id}') || !_visible(c)) continue;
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
  void resummarize() {
    if (_gone || !Summaries.chosen(app)) return;
    Qwen.instance.retrySummaries();
    _refresh
      ..clear()
      ..addAll(_cards.where(_worthSumming).map(_summaryKey));
    _summaryChanged();
  }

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
    if (scope == null) {
      _changes = Sms.instance.changes.stream.listen(_textChanged);
      // Opening a thread can change its read state without changing any messages.
      _reads = Sms.instance.reads.stream.listen(_textChanged);
    }
    if (scope?.network == null) {
      Voice.instance.addListener(_soon);
      Circles.instance.addListener(_soon);
      Snoozed.instance.addListener(_soon);
      _buddies = Buddies.instance..addListener(_friendsChanged);
      _blocked = _blockedNow();
    }
    if (scope?.isCircle != true) {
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
    if (scope == null) _queue(_readTexts);
  }

  @override
  void dispose() {
    _gone = true;
    _changes?.cancel();
    _reads?.cancel();
    if (_started) {
      Qwen.instance.selection.removeListener(_modelChanged);
      Qwen.instance.summaryChanges.removeListener(_summaryChanged);
      SummarySync.instance.removeListener(_syncChanged);
      if (scope?.network == null) {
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
    for (final card in cards) {
      if (!card.missed || !_cards.any((c) => c.key == card.key && c.missed && c.last == card.last)) continue;
      try {
        switch (card.opens) {
          case final Conversation conversation:
            await Sms.instance.markRead(conversation.id);
            _changed.add(conversation.id);
          case final InboxChat chat:
            final network = card.network!;
            final message = card.message;
            if (network is AccountHelper && message?.thread != null) {
              await network.readThread(chat.id, message!.thread!, message.id);
            } else {
              await network.markRead(chat.id);
            }
          case final VoiceChannel space:
            final circle = card.circle;
            if (circle == null) {
              Voice.instance.markRead(space);
            } else {
              Circles.instance.markRead(circle);
            }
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
    final next = core.recapClock(previous: _pending, changed: changed, now: now);
    _soonTimer?.cancel();
    _pending = next;
    if (next.wake case final at?) {
      _soonTimer = Timer(Duration(milliseconds: at - now), () => _touch([], at));
    }
    if (next.due.isEmpty) return;
    if (_changed.isNotEmpty) {
      unawaited(_queue(_readChanged));
    } else {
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
    if (scope == null) _queue(_readTexts);
  }

  /// A conversation of texts changed (a negative one: any): it is read again once the run of changes has settled.
  void _textChanged(int thread) {
    if (_gone) return;
    _changed.add(thread);
    _touch(['text:$thread']);
  }

  /// The conversations of texts in the day: the newest first, a lot at a time until a lot reaches back past the day.
  Future<void> _readTexts() async {
    final from = _clock().subtract(span);
    final want = <Conversation>[];
    final saved = <int, Conversation>{};
    final seen = <int>{};
    try {
      var offset = 0;
      for (var lot = 0; lot < 8 && want.length < mostTexts; lot++) {
        // The first lot brings the pinned and the newest unread too, however old.
        final page = await Sms.instance.conversationsPage(limit: 40, offset: offset, pinned: lot == 0);
        if (_gone) return;
        for (final c in page.items) {
          if (!seen.add(c.id)) continue;
          if (_visible(c)) saved[c.id] = c;
          if (_wanted(c, from)) want.add(c);
        }
        // Everything newer than the lot's floor is in hand; where it gives none, its oldest row in order says.
        final unpinned = [for (final c in page.items) if (!c.pinned) c.date];
        final floor = page.floor ?? (unpinned.isEmpty ? null : unpinned.reduce((a, b) => a.isBefore(b) ? a : b));
        final next = page.next;
        if (next == null || floor == null || floor.isBefore(from)) break;
        offset = next;
      }
    } catch (_) {
      // No store to read (a computer whose phone is out of reach): the other cards stand alone.
    }
    final keep = <int>{};
    for (final c in want.take(mostTexts)) {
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
    if (ids.any((id) => id < 0) || ids.length > 12) return _readTexts();
    final from = _clock().subtract(span);
    for (final id in ids) {
      Conversation? c;
      try {
        c = await Sms.instance.conversation(id);
      } catch (_) {
        c = null;
      }
      if (_gone) return;
      if (c != null && _visible(c)) {
        _savedThreads[id] = c;
      } else {
        _savedThreads.remove(id);
      }
      final card = c == null || !_wanted(c, from) ? null : await _textCard(c, from);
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

  /// Whether [c] has a card: something in the day, or something missed however old, and not put away.
  static bool _wanted(Conversation c, DateTime from) =>
      _visible(c) && (c.unread || !c.date.isBefore(from));

  /// [c]'s card: its messages of the day, or its unread ones where none came in the day; null where it has none.
  Future<TldrCard?> _textCard(Conversation c, DateTime from) async {
    final List<Message> recent;
    try {
      recent = await Sms.instance.messages(c.id, limit: mostMessages);
    } catch (_) {
      return null;
    }
    // Newest first, as the store gives them; a key or a message that can't be opened is no one's words.
    final words = [for (final m in recent) if (m.notice == null) m];
    final shown = [for (final m in words) if (m.outgoing || !Buddies.instance.isBlockedAddress(m.address)) m];
    // Nothing said but by someone blocked: nor is the list's line of it.
    if (words.isNotEmpty && shown.isEmpty) return null;
    // What is unread: those the store says are, or else everything since the person last wrote.
    final run = <Message>[];
    if (c.unread) {
      for (final m in shown) {
        if (m.outgoing) break;
        run.add(m);
      }
    }
    var unread = c.unread ? shown.where((m) => !m.outgoing && !m.read).length : 0;
    // Where the store marks some unread and none of them is shown, they are all from someone blocked.
    if (c.unread && unread == 0 && !words.any((m) => !m.outgoing && !m.read)) unread = run.isEmpty ? 1 : run.length;
    var day = [for (final m in shown) if (!m.date.isBefore(from)) m];
    if (day.isEmpty && unread > 0) day = run.take(mostUnread).toList();
    String who(Message m) => m.outgoing ? 'You'.t : _nameIn(m.address, c.people);
    final events = [
      for (final m in day.reversed)
        if (_words(m) case final words when words.isNotEmpty)
          TldrEvent(
            (who: who(m), text: words, at: m.date, mine: m.outgoing),
            id: m.key,
            assets: [
              for (final f in m.attachments)
                TldrAsset(
                  f.isImage
                      ? 'photo'
                      : f.isVideo
                      ? 'video'
                      : 'file',
                  f.name ?? '',
                  part: f.isImage ? f.id : null,
                ),
            ],
          ),
    ];
    final lines = events.map((e) => e.line).toList();
    if (lines.isEmpty && unread > 0 && c.snippet.trim().isNotEmpty) {
      lines.add((who: c.group ? '' : c.title, text: _line(MessageFormat.plain(ChatNotice.words(c.snippet))), at: c.date, mine: false));
    }
    if (lines.isEmpty) return null;
    return TldrCard(
      key: 'text:${c.id}',
      events: events,
      kind: c.group ? TldrKind.chat : TldrKind.dm,
      title: c.title,
      lines: lines,
      count: day.isEmpty ? unread : day.length,
      unread: unread,
      last: day.isEmpty ? c.date : day.first.date,
      opens: c,
      people: c.people,
    );
  }

  /// Filter before reading messages or applying the card limit. A Discord
  /// account's DMs have no server, even when the same people are members.
  Iterable<TldrCard> _netCards(DateTime from, {bool destinations = false}) sync* {
    final community = scope;
    final network = community?.network;
    if (community != null && community.workspace?.mutedNow != false) return;
    for (final n in network != null ? [network] : Inbox.instance.ready) {
      final workspaces = workspacesOf(n);
      for (final c in n.shownChats) {
        if (!RecapAccess.linked(n, c)) continue;
        final recent = c.unread > 0 || !c.date.isBefore(from);
        if (community == null && !recent && !destinations) continue;
        if (community != null && workspaces?.workspaceOf(c.id)?.key != community.key) continue;
        final channel = workspaces?.channelOf(c.id);

        var direct = !c.group;
        if (community != null) {
          if (channel != null && (!channel.member || channel.archived)) continue;
          final kind = workspaces?.kindOf(c.id);
          direct = kind == WorkspaceChatKind.dm || kind == WorkspaceChatKind.group;
          if (!community.hasDms && direct) continue;
          final source = (id: c.id, name: c.title, dm: direct);
          if (!destinations) _sources['inbox:${n.id}:${c.id}'] = source;
          if (!shown(source) || !recent && !destinations) continue;
        }
        if (destinations) {
          if (channel != null && (!channel.member || channel.archived)) continue;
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
        yield* _chatCards(n, c, from, direct: direct, mentions: channel?.mentions ?? 0);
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
    DateTime? until;
    final people = <String, String?>{};
    for (final m in messages) {
      if (!m.date.isBefore(from) && (until == null || m.date.isBefore(until))) until = m.date;
      for (final mention in m.mentions) {
        people.putIfAbsent(mention.user, () => null);
      }
      if (!m.mine && m.senderId.isNotEmpty) people[m.senderId] = m.sender;
    }
    // A name that came with a message here is its writer's in every chat of the network, which tells only of this one.
    late final earlier = [for (final MapEntry(:key, :value) in _chats.entries) if (key.$1 == n && value.read != _counted) value];
    for (final MapEntry(key: who, value: name) in people.entries) {
      if (name == null || kept.people[who] == name) continue;
      for (final other in earlier) {
        if (other.people.containsKey(who) && other.people[who] != name) other.told = true;
      }
    }
    kept
      ..people = people
      // The same objects again where the network keeps them. Where it makes them anew at each asking none would ever be
      // the same, and no more than the first is held on to.
      ..messages = messages.isNotEmpty && identical(messages.first, kept.messages.firstOrNull) ? List.of(messages) : messages.take(1).toList()
      ..count = messages.length
      ..made = _Made(_conversations(n, c, messages, from, direct: direct, mentions: mentions).toList(), of: of, since: from, until: until);
    return kept.made!.what;
  }

  Iterable<TldrCard> _conversations(InboxNetwork n, InboxChat c, List<InboxMessage> messages, DateTime from, {required bool direct, required int mentions}) sync* {
    debugChats++;
    final all = [
      for (final m in messages)
        if (!m.event) m,
    ];
    final replies = <String, List<InboxMessage>>{};
    final timeline = <InboxMessage>[];
    for (final m in all) {
      if (n.id == 'slack' && m.thread != null) {
        (replies[m.thread!] ??= []).add(m);
      } else {
        timeline.add(m);
      }
    }
    final unread = all.where((m) => m.unreadReply).length;
    final pending = (c.unread - unread).clamp(0, c.unread);
    // Slack's channel total already includes the replies we display separately.
    final replyMentions = all.where((m) => m.unreadReply && m.mentioned).length;
    final channel = _netCard(n, c, from, timeline, pending, direct: direct, mentioned: mentions > replyMentions);
    if (channel != null) yield channel;
    for (final thread in replies.values) {
      final count = thread.where((m) => m.unreadReply).length;
      if (count == 0 && thread.last.date.isBefore(from)) continue;
      if (_netCard(n, c, from, thread, count, direct: direct, root: thread.first.thread) case final card?) yield card;
    }
  }

  TldrCard? _netCard(InboxNetwork n, InboxChat c, DateTime from, List<InboxMessage> all, int pending,
      {required bool direct, bool mentioned = false, String? root}) {
    // What someone blocked wrote in a group is no one's words, nor unread.
    bool blocked(InboxMessage m) => !m.mine && m.senderId.isNotEmpty && n.isBlocked(m.senderId);
    final held = [for (final m in all) if (!blocked(m)) m];
    final unread = held.length == all.length ? pending : pending - all.reversed.where((m) => !m.mine).take(pending).where(blocked).length;
    var day = [for (final m in held) if (!m.date.isBefore(from)) m];
    if (day.isEmpty && unread > 0) {
      final theirs = [
        for (final m in held)
          if (!m.mine) m,
      ];
      final most = unread < mostUnread ? unread : mostUnread;
      day = theirs.length > most ? theirs.sublist(theirs.length - most) : theirs;
    }
    final me = workspacesOf(n)?.workspaceOf(c.id)?.me;
    final events = [
      for (final m in day)
        if (_netWords(m) case final words when words.isNotEmpty)
          TldrEvent(
            (who: m.mine ? 'You'.t : (m.sender.isNotEmpty ? m.sender : (c.group ? '' : c.title)), text: words, at: m.date, mine: m.mine),
            id: m.id,
            replyTo: m.replyTo,
            thread: m.thread,
            tagged: m.mentioned || me != null && me.isNotEmpty && m.mentions.any((mention) => mention.user == me),
            assets: [
              for (final f in m.media)
                TldrAsset(
                  f.kind == 'sticker' ? 'photo' : f.kind,
                  f.name ?? '',
                  path: f.thumbPath ?? (f.kind == 'photo' || f.kind == 'sticker' ? f.path : null),
                ),
            ],
          ),
    ];
    final lines = events.map((e) => e.line).toList();
    // Nothing held of it yet (a network that brings a chat's messages when it is opened): its last line.
    if (root == null && lines.isEmpty && held.length == all.length && c.snippet.trim().isNotEmpty) {
      lines.add((who: c.lastFromMe ? 'You'.t : (c.group ? '' : c.title), text: _line(MessageFormat.plain(c.snippet)), at: c.date, mine: c.lastFromMe));
    }
    if (lines.isEmpty) return null;
    final ping = held.reversed.where((m) => !m.mine).take(unread).where((m) => m.mentioned).firstOrNull;
    return TldrCard(
      key: 'net:${n.id}:${c.id}${root == null ? '' : ':thread:$root'}',
      message: n.id == 'slack' || n.id == 'discord' ? day.where((m) => !m.mine).lastOrNull ?? day.lastOrNull : null,
      mentioned: unread > 0 && (mentioned || ping != null),
      mention: ping == null ? null : (who: ping.sender, text: _netWords(ping), at: ping.date, mine: false),
      events: events,
      kind: direct ? TldrKind.dm : TldrKind.chat,
      title: root == null ? c.title : 'Thread · ${c.title}',
      where: n.name,
      lines: lines,
      count: day.isNotEmpty ? day.length : (unread > 0 ? unread : 1),
      unread: unread,
      last: root == null ? c.date : held.last.date,
      opens: c,
      network: n,
      people: [Person(address: '${c.network}:${c.id}', name: c.title, photo: c.avatar)],
    );
  }

  /// Home shows standalone spaces. Inside a circle each space has its own
  /// preview, reply target and read action, including a shared blend.
  List<TldrCard> _spaceCards(DateTime from) {
    final voice = Voice.instance;
    final out = <TldrCard>[];
    final circle = scope?.circle;
    if (scope != null && circle == null) return out;
    for (final v in circle?.channels ?? voice.channels) {
      if (!v.hangout || v.circle != circle?.seed || voice.archived(v)) continue;
      final room = v.room;
      if (Snoozed.instance.hides(Snoozed.space(room))) continue;
      if (circle != null) {
        if (v.blend && Circles.instance.blends.outOf(v.seed)) continue;
        final source = (id: room, name: v.name, dm: false);
        _sources['space:${v.seed}'] = source;
        if (!shown(source)) continue;
      }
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

  static bool _allowedSpace(VoiceChannel s) => RecapAccess.space(s);

  /// The cards of the circles, each with every space of it that was written in.
  List<TldrCard> _circleCards(DateTime from) {
    final out = <TldrCard>[];
    // A space two circles share (a blend) is counted in the first only.
    final seen = <String>{};
    for (final circle in Circles.instance.all) {
      final lines = <TldrLine>[];
      final events = <TldrEvent>[];
      final bySpace = <String, List<TldrLine>>{};
      final spoke = <String>[];
      var count = 0, unread = 0;
      TldrLine? mention;
      VoiceChannel? mentionSpace;
      DateTime? last, lastUnread;
      VoiceChannel? newest, newestUnread;
      for (final s in circle.channels) {
        if (!_allowedSpace(s) || !seen.add(s.seed)) continue;
        final said = _space(s, from);
        if (said.last == null || said.lines.isEmpty) continue;
        spoke.add('#${s.name}');
        lines.addAll(said.lines);
        events.addAll(said.events);
        bySpace[s.seed] = said.lines;
        count += said.count;
        unread += said.unread;
        final ping = said.mention;
        if (ping != null && (mention == null || ping.at.isAfter(mention.at))) {
          mention = ping;
          mentionSpace = s;
        }
        if (last == null || said.last!.isAfter(last)) (last, newest) = (said.last, s);
        if (said.unread > 0 && (lastUnread == null || said.last!.isAfter(lastUnread))) (lastUnread, newestUnread) = (said.last, s);
      }
      if (last == null || lines.isEmpty) continue;
      lines.sort((a, b) => a.at.compareTo(b.at));
      final target = mentionSpace ?? newestUnread ?? newest!;
      out.add(TldrCard(
        key: 'circle:${circle.seed}',
        events: events..sort((a,b) => a.line.at.compareTo(b.line.at)),
        kind: TldrKind.circle,
        title: circle.name,
        where: spoke.join(', '),
        lines: lines,
        count: count,
        unread: unread,
        mentioned: mention != null,
        mention: mention,
        last: last,
        opens: target,
        replyLines: bySpace[target.seed],
        circle: circle,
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
    final since = from.millisecondsSinceEpoch;
    int? until;
    var theirs = unread, named = true;
    for (final m in room.messages.reversed) {
      if (m.at >= since && (until == null || m.at < until)) until = m.at;
      if (m.from == room.me || _blockedIds.contains(m.from)) continue;
      if ((theirs-- > 0 || m.at >= since) && m.name.isEmpty) named = false;
    }
    // Someone who says no name is called what this device knows them by ([Voice.nameOf]), and nothing here is told
    // when that is another.
    if (named) {
      _spaces[v.seed] = _Made(said, of: of, since: from, until: until == null ? null : DateTime.fromMillisecondsSinceEpoch(until))..asked = _counted;
    }
    return said;
  }

  /// What was said in the space [v]: its messages of the day, or its unread ones where none came in the day.
  _Said _saidIn(VoiceChannel v, DateTime from, HangoutRoom? room, int unread, Object context, _Said? previous) {
    debugSpaces++;
    final voice = Voice.instance;
    final messages = voice.messagesIn(v);
    final all = _blockedIds.isEmpty ? messages : [for (final m in messages) if (!_blockedIds.contains(m.from)) m];
    final me = room?.me;
    final since = from.millisecondsSinceEpoch;
    var day = all.every((m) => m.at >= since) ? all : [for (final m in all) if (m.at >= since) m];
    if (day.isEmpty && unread > 0) {
      final theirs = [for (final m in all) if (m.from != me) m];
      final most = unread < mostUnread ? unread : mostUnread;
      day = theirs.length > most ? theirs.sublist(theirs.length - most) : theirs;
    }
    if (day.isEmpty) return (context: context, sources: const [], lines: const [], events: const [], count: 0, unread: unread, mention: null, last: null);
    // A new message usually leaves all previous messages in place. Only reuse
    // formatted events for identical immutable messages in the same context.
    // Keep deriving membership, mentions and unread counts from today's input.
    final prior = previous?.context == context ? previous : null;
    final events = [
      for (final (i, m) in day.indexed)
        if (prior != null && i < prior.sources.length && identical(m, prior.sources[i]))
          prior.events[i]
        else if (_line(MessageFormat.plain(m.summary)) case final words when words.isNotEmpty)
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
    final newest = day.map((m) => m.at).reduce((a, b) => a > b ? a : b);
    // Use the same filtered unread tail as unreadIn, even if a newer line
    // arrived after the mention or the mention predates today's summary.
    final ping = room == null || unread == 0 ? null
        : all.reversed.where((m) => m.from != me).take(unread).where(room.mentionsMe).firstOrNull;
    final TldrLine? mention = ping == null ? null : (
      who: ping.name.isEmpty ? voice.nameOf(ping.from) : ping.name,
      text: _line(MessageFormat.plain(ping.summary)),
      at: DateTime.fromMillisecondsSinceEpoch(ping.at),
      mine: false,
    );
    // Empty lines are filtered above. Never reuse events by index if the
    // resulting list no longer corresponds one to one with its messages.
    return (
      context: context, sources: day.length == events.length ? day : const [],
      lines: lines, events: events, count: day.length, unread: unread, mention: mention,
      last: DateTime.fromMillisecondsSinceEpoch(newest),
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
    final seen = <String>{};
    final blocked = {
      if (scope?.network == null)
        for (final b in Buddies.instance.all)
          if (seen.add(b.id) && b.state == 'blocked') b.id,
    };
    if (!setEquals(blocked, _blockedIds)) _blockedIds = blocked;
    final cards = TldrCard.order([
      if (scope == null)
        for (final c in _texts.values)
          if (c.missed || !c.last.isBefore(from)) c,
      if (scope?.isCircle != true) ..._linkedCards(from),
      if (scope?.network == null) ..._spaceCards(from),
      if (scope == null) ..._circleCards(from),
    ], sources: _cards.map((c) => c.sourceId), now: now);
    final sign = [
      ?scope?.name,
      for (final c in cards)
        '${_summaryKey(c)}|${_replyKey(c)}|${c.unread}|${c.count}|${c.mentioned}|${c.mention}|${c.title}|${_eventKey(c)}',
    ].join('\n');
    refresh?.end();
    if (!force && sign == _sign && mapEquals(previous, _sources)) {
      if (!reread) return;
      if (_stands(cards)) {
        // What waits for its sentence is looked at all the same.
        unawaited(_sum());
        return;
      }
    }
    _sign = sign;
    _cards = cards;
    _destinations = null;
    // Sentences for cards that are gone, or whose messages have changed since, are let go.
    final keys = {for (final c in cards) _summaryKey(c)};
    _summaries.removeWhere((k, _) => !keys.contains(k));
    final replyKeys = {for (final c in cards) _replyKey(c)};
    _replies.removeWhere((k, _) => !replyKeys.contains(k));
    notifyListeners();
    unawaited(_sum());
  }

  /// A card's sentence is for its messages as they stood: a new one, or one read, and it is made again.
  static String _summaryKey(TldrCard c) => '${c.key}@${c.last.millisecondsSinceEpoch}@${_input(c)}';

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

  static String _replyKey(TldrCard c) => '${c.replyKey}@${c.replyLines.lastOrNull?.at.millisecondsSinceEpoch}@${c.replyLines.length}';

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
  void _modelChanged() {
    _generation++;
    _replies.clear();
    notifyListeners();
    unawaited(_sum());
  }

  void _summaryChanged() {
    _generation++;
    _summaries.clear();
    _making = null;
    _model = null;
    notifyListeners();
    unawaited(_sum());
  }

  /// Summarize cards in order, missed first. Only visible reply controls
  /// get suggestions after the summary queue drains.
  Future<void> _sum() async {
    if (cacheOnly || _summing || _gone || !Summaries.chosen(app)) return;
    // Focusing a new message schedules reply work after the frame. When
    // neither model is available, there is no progress change to publish.
    if (_model == false && !Qwen.instance.ready) return;
    _summing = true;
    try {
      while (!_gone && Summaries.chosen(app)) {
        final generation = _generation;
        if (_model == null) {
          final status = await LocalAi.instance.status();
          if (_gone || generation != _generation) continue;
          _model = status == 'available';
          // The day may be [thought] through already.
          if (_model == true) _news = true;
        }
        if (_model != true && !Qwen.instance.ready) return;
        final sentence = _model == true ? _cards.where(_needsSentence).firstOrNull : null;
        if (sentence != null) {
          final key = _summaryKey(sentence);
          final cache = TldrCache(app, sentence.key, _input(sentence));
          final saved = _refresh.contains(key) ? null : cache.read();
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
          bool wanted() => !_gone && generation == _generation && Summaries.chosen(app) &&
              _cards.any((c) => _summaryKey(c) == key) && _desktopAnswer(sentence) == null;
          try {
            said = await LocalAi.instance.summarize(sentence.transcript(), kind: SummaryKind.tldr,
                refresh: _refresh.contains(key), task: ProfileTask.dashboard, wanted: wanted);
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
          if (!_cards.any(_needsSentence)) _making = null;
          notifyListeners();
          continue;
        }
        _notMaking();
        final reply = _cards.where(_needsReplies).firstOrNull;
        if (reply == null) break;
        final key = _replyKey(reply);
        List<String>? replies;
        bool wanted() => !_gone && generation == _generation && _focusedReplies.containsValue(key);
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

  /// [c] is worth a sentence and has none for its messages as they stand.
  bool _needsSentence(TldrCard c) => _worthSumming(c) && !_summaries.containsKey(_summaryKey(c)) && _desktopAnswer(c) == null;

  /// [c] wants replies and has none for its messages as they stand.
  bool _needsReplies(TldrCard c) => _focusedReplies.isNotEmpty && _focusedReplies.containsValue(_replyKey(c)) && !_replies.containsKey(_replyKey(c));

  /// Replies are suggested where someone else wrote last, in a conversation the person can write in from the card.
  static bool _wantsReplies(TldrCard c) => c.replyLines.isNotEmpty && !c.replyLines.last.mine;

  /// Enough to sum up, as the list has it (lib/ai/summaries.dart): a few lines, or one long one. Less is shown whole.
  static bool _worthSumming(TldrCard c) => c.lines.length >= Summaries.fewest || c.lines.any((l) => l.text.length >= Summaries.long);

  /// [address]'s name among [people]; the one person's where there is one, else the address itself.
  static String _nameIn(String address, List<Person> people) {
    for (final p in people) {
      if (p.address == address) return p.label;
    }
    return people.length == 1 ? people.first.label : address;
  }

  /// [m]'s words as a line, as its notification says them; a picture, a video, a sound or a file by its kind.
  static String _words(Message m) {
    final body = m.body.trim();
    if (body.isNotEmpty) return _line(MessageFormat.plain(ChatNotice.words(body)));
    if (m.missing != null) return m.missing!.t;
    for (final a in m.attachments) {
      if (a.isSticker) return 'Sticker'.t;
      if (a.isImage) return 'Picture'.t;
      if (a.isVideo) return 'Video'.t;
      if (a.isAudio) return 'Audio'.t;
      return 'File'.t;
    }
    return '';
  }

  /// Another network's message's words as a line, or what it carries.
  static String _netWords(InboxMessage m) {
    final text = m.text.trim();
    if (text.isNotEmpty) return _line(MessageFormat.plain(text));
    for (final f in m.media) {
      return switch (f.kind) {
        'photo' => 'Picture'.t,
        'sticker' => 'Sticker'.t,
        'video' => 'Video'.t,
        'audio' => 'Audio'.t,
        _ => 'File'.t,
      };
    }
    return '';
  }

  /// [s] on one line.
  static String _line(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();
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

  bool stands(Object of, DateTime from) => this.of == of && !from.isBefore(since) && (until == null || !until!.isBefore(from));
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
  Map<String, String?> people = const {};

  /// How many messages it had, of which [messages] may be only the first: a chat with nothing left but that one is
  /// not as it was.
  int count = 0;
}
