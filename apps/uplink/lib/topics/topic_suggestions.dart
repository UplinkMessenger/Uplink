import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding, WidgetsBindingObserver, AppLifecycleState;

import '../app_state.dart';
import '../circles/circles.dart' show Circles;
import '../friends/buddies.dart';
import '../inbox/inbox.dart';
import '../inbox/merged_chats.dart';
import '../sms.dart';
import '../chat/snooze.dart';
import '../summaries.dart';
import '../voice/channels.dart' show Voice;
import '../voice/recorder.dart' show CallRecorder;
import '../voice/scribe.dart' show CallScribe;
import 'followed_topics.dart';

/// The index only retains references. The timeline checks them again to
/// show the actual quotes, and confirmation checks both revisions again.
typedef TopicHit = ({TopicRef ref, TopicRef? before, String? flag, int score});

final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);
const _noise = {
  'the',
  'this',
  'that',
  'those',
  'with',
  'and',
  'but',
  'our',
  'you',
  'your',
  'they',
  'them',
  'from',
  'for',
  'are',
  'was',
  'were',
  'will',
  'can',
  'what',
  'where',
  'when',
  'how',
  'any',
  'here',
  'there',
  'now',
  'let',
  'just',
  'have',
  'has',
  'had',
  'not',
  'all',
  'its',
  'about',
  'could',
  'would',
  'new',
  'old',
  'meet',
  'see',
  'got',
  'get',
  'out',
  'into',
  'still',
  'time',
  'today',
  'tomorrow',
  'please',
  'thanks',
  'sure',
  'instead',
  'moved',
  'changed',
  'updated',
  'tonight',
  'everyone',
  'load',
  'more',
  'back',
  'later',
  'also',
  'only',
  'yes',
  'okay',
  'really',
  'going',
  'should',
};
final _digits = RegExp(r'^\d+(?:am|pm)?$');
final _clock = RegExp(
  r'\b(?:(0?[1-9]|1[0-2])(?::([0-5]\d))?\s*([ap])\.?m\.?\b|([01]?\d|2[0-3]):([0-5]\d)\b|(?:at|to|by|now|until)\s+([0-9]|1[0-2])\b(?!:|\s*[ap]\.?m))',
  caseSensitive: false,
);
final _date = RegExp(
  r'\b(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|\d{1,4}[-/]\d{1,2}[-/]\d{1,4}|(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\s+\d{1,2})\b',
);
final _location = RegExp(
  r'\b(?:(north|south|east|west|front|back|rear|main|side|upper|lower)\s+(gate|entrance|door|lobby|hall|stage|exit|lot)|(?:room|gate|platform|terminal|table|floor|stage|hall|building)\s+(?:[a-z]?\d+[a-z]?|[a-z]))\b',
);
final _tentative = RegExp(
  r'[?？]|\b(?:maybe|might|could|would|suggest|suggestion|possibly|propose|proposal|if|tentative|thinking|perhaps|what about|how about|not sure)\b',
);
final _correction = RegExp(
  r'\b(?:moved|rescheduled|postponed|cancelled|canceled|delayed|changed|instead|correction|scratch that|new time|new location|no longer|pushed back)\b',
);
final _negated = RegExp(r"\b(?:not|never|isn['’]t|wasn['’]t|hasn['’]t|unchanged|same as)\b");

Set<String> _terms(String s) => {
  for (final match in _word.allMatches(s.toLowerCase()))
    if (match[0]!.length >= 3 && !_noise.contains(match[0]) && !_digits.hasMatch(match[0]!)) match[0]!,
};

/// A bare "at 7" may mean 07:00 or 19:00. Do not call either a change.
typedef _Time = ({int hour, int minute, bool ambiguous});
_Time? _time(String words) {
  final hits = _clock.allMatches(words);
  if (hits.isEmpty) return null;
  final m = hits.last;
  final h = int.parse(m[1] ?? m[4] ?? m[6]!);
  final hour = m[3] == null ? h : h % 12 + (m[3] == 'p' ? 12 : 0);
  return (hour: hour, minute: int.parse(m[2] ?? m[5] ?? '0'), ambiguous: m[6] != null);
}

class _Details {
  _Details(String text) : words = text.toLowerCase();
  final String words;
  late final terms = _terms(words);
  late final time = _time(words);
  late final date = _date.allMatches(words).lastOrNull?[0];
  late final place = _location.allMatches(words).lastOrNull?[0];
  late final tentative = _tentative.hasMatch(words);
  late final correction = _correction.hasMatch(words) && !_negated.hasMatch(words);

  String? changedFrom(_Details before) {
    if (tentative || _negated.hasMatch(words)) return null;
    final a = before.time, b = time;
    final timeChanged =
        a != null && b != null && (a.minute != b.minute || (a.ambiguous || b.ambiguous ? a.hour % 12 != b.hour % 12 : a.hour != b.hour));
    final placeChanged = place != null && before.place != null && place != before.place;
    if (timeChanged && placeChanged) return 'Time and place';
    if (timeChanged) return 'Time';
    if (placeChanged) return 'Place';
    if (date != null && before.date != null && date != before.date) return 'Date';
    if (correction && before.words != words && !(before.correction && (time != null || place != null))) return 'Plan';
    return null;
  }
}

class _Profile {
  _Profile(this.topic, List<TopicSource> sources)
    : title = _terms(topic.name),
      ids = topic.refs.map((r) => r.id).toSet(),
      examples = [for (final s in sources.reversed) (ref: s.ref, details: _Details(s.words))];

  final FollowedTopic topic;
  final Set<String> title, ids;
  final List<({TopicRef ref, _Details details})> examples;
  final hits = <TopicHit>[];

  void consider(TopicSource source, _Details next) {
    final ref = source.ref;
    if (ids.contains(ref.id) || topic.dismissed.contains(ref.version)) return;
    if (examples.any((e) => e.ref.at == ref.at && e.details.words == next.words)) return;
    final named = title.intersection(next.terms);
    final exact =
        title.isNotEmpty &&
        named.length == title.length &&
        (title.length > 1 || (title.single.length >= 4 && !_date.hasMatch(title.single)));
    final confirmed = examples.where((v) => v.ref.version == topic.change?.later).firstOrNull;
    var score = 0;
    TopicRef? before;
    String? flag;
    bool compared = false;
    for (final sample in examples) {
      final old = sample.details;
      final common = old.terms.intersection(next.terms);
      final sameChat = sample.ref.provider == ref.provider && sample.ref.chat == ref.chat;
      final sameLandmark =
          next.place != null &&
          old.place != null &&
          next.place!.split(' ').last == old.place!.split(' ').last &&
          next.time != null &&
          old.time != null;
      // Times alone and a shared day alone are especially noisy across chats.
      final strong = common.any((s) => s.length >= 5 && !_date.hasMatch(s));
      final matches =
          exact ||
          common.union(named).length >= 2 ||
          (strong && (sameChat || next.correction)) ||
          sameLandmark ||
          (sameChat && next.correction && (next.time != null && old.time != null || next.place != null && old.place != null));
      if (!matches) continue;
      final weight = named.length * 3 + common.length * 2 + (sameChat ? 1 : 0) + (sameLandmark ? 2 : 0);
      if (weight >= score) score = weight;
      // A late arrival can be context. Never let it supersede the confirmed
      // correction, or use a question as an established fact.
      final baseline = confirmed ?? sample;
      if (!compared && !baseline.details.tentative) {
        compared = true;
        if (ref.at <= baseline.ref.at) continue;
        flag = next.changedFrom(baseline.details);
        if (flag != null) before = baseline.ref;
      }
    }
    if (score == 0) return;
    hits.add((ref: ref, before: before, flag: flag, score: score));
    if (hits.length > TopicSuggestions.limit * 2) _trim(hits);
  }
}

void _trim(List<TopicHit> hits) {
  hits.sort((a, b) {
    if ((a.flag == null) != (b.flag == null)) return a.flag != null ? -1 : 1;
    if (a.ref.at != b.ref.at) return b.ref.at.compareTo(a.ref.at);
    return b.score.compareTo(a.score);
  });
  if (hits.length > TopicSuggestions.limit) hits.length = TopicSuggestions.limit;
}

/// Owned by the app's topic surfaces. They share a single scan. Listen only
/// while mounted and keep no index on disk. A linked network never receives a
/// search query, a history request or a read receipt from this code.
class TopicSuggestions extends ChangeNotifier with WidgetsBindingObserver {
  TopicSuggestions(this.app);
  static final _instances = Expando<TopicSuggestions>();
  static TopicSuggestions of(AppState app) => _instances[app] ??= TopicSuggestions(app);

  static const limit = 12;
  static const recent = 100;

  /// How many looks were begun and how many messages' words they went through, in debug builds alone: a test counts by
  /// them (test/perf_audit6_topics_test.dart).
  @visibleForTesting
  static int debugLooks = 0, debugRead = 0;

  /// Whether a look is going on or about to begin, for a test to wait for its end.
  @visibleForTesting
  bool get debugLooking => _busy || _timer != null;
  final AppState app;
  final _results = <String, Map<String, List<TopicHit>>>{};
  final _threads = <int>{};
  final _edits = <String, int>{};
  final _dirty = <String>{};
  int _clients = 0;
  late final _accounts = FollowedTopics.accounts;
  final _listeners = <Listenable, VoidCallback>{};
  StreamSubscription<int>? _texts;
  Timer? _timer;
  int _epoch = 0;
  bool _busy = false;
  String? _owner;
  String _snapshot = '';
  String _seeds = '';
  bool _foreground = true;

  List<TopicHit> forTopic(String name) {
    if (!_foreground || _owner == null || FollowedTopics.owner != _owner) return const [];
    final hits = [for (final group in _results.values) ...?group[name]];
    _trim(hits);
    return hits;
  }

  int changesFor(String name) {
    if (!_foreground || _owner == null || FollowedTopics.owner != _owner) return 0;
    return (_edits[name] ?? 0) + forTopic(name).where((h) => h.flag != null).length;
  }

  int get changeCount => FollowedTopics(app).all.fold<int>(0, (sum, t) => sum + changesFor(t.name));

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    attach();
  }

  /// The shell and all open topic surfaces share one foreground subscription.
  void attach() {
    if (++_clients != 1) return;
    WidgetsBinding.instance.addObserver(this);
    _foreground = (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) == AppLifecycleState.resumed;
    app.addListener(_settings);
    _accounts.addListener(_settings);
    _settings();
  }

  void _listen(Listenable l, VoidCallback fn) {
    _listeners[l] = fn;
    l.addListener(fn);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    detach();
  }

  void detach() {
    if (--_clients != 0) return;
    WidgetsBinding.instance.removeObserver(this);
    app.removeListener(_settings);
    _accounts.removeListener(_settings);
    _reset();
    _owner = null;
    _snapshot = '';
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _settings();
  }

  void _reset() {
    ++_epoch;
    _timer?.cancel();
    _timer = null;
    _seeds = '';
    _threads.clear();
    _edits.clear();
    _results.clear();
    _dirty.clear();
    _texts?.cancel();
    _texts = null;
    for (final e in _listeners.entries) {
      e.key.removeListener(e.value);
    }
    _listeners.clear();
  }

  void _settings() {
    final store = FollowedTopics(app);
    final owner = _foreground ? FollowedTopics.owner : null;
    final snapshot = owner == null ? '' : store.snapshot;
    if (_owner == owner && snapshot == _snapshot) return;
    _owner = owner;
    _snapshot = snapshot;
    _reset();
    scheduleMicrotask(() {
      if (hasListeners) notifyListeners();
    });
    if (owner == null || !store.all.any((t) => t.suggest)) return;
    _texts = Sms.instance.changes.stream.listen((thread) {
      if (thread == -1) {
        _invalidate('text');
      } else {
        _threads.add(thread);
        _schedule();
      }
    });
    for (final network in Inbox.instance.networks) {
      if (network is! MergedChats) _listen(network, () => _invalidate(network.id));
    }
    _listen(Voice.instance, () => _invalidate('space'));
    _listen(Circles.instance, refresh);
    _listen(CallRecorder.instance, () => _invalidate('call'));
    _listen(CallScribe.instance, () => _invalidate('call'));
    _listen(Buddies.instance, refresh);
    _listen(Snoozed.instance, refresh);
    _schedule();
  }

  void refresh() => _invalidate('*');

  void _invalidate(String group) {
    if (_texts == null) return;
    if (group == '*') {
      _results.clear();
    } else {
      _results.remove(group);
    }
    _dirty.add(group);
    _schedule();
  }

  void _schedule() {
    if (_busy || _timer != null || _texts == null) return;
    _timer = Timer(const Duration(milliseconds: 220), () {
      _timer = null;
      unawaited(_scan());
    });
  }

  bool _current(int epoch) => epoch == _epoch && _texts != null && _clients != 0;

  Future<void> _scan() async {
    final epoch = _epoch;
    if (!_current(epoch)) return;
    _busy = true;
    assert(++debugLooks > 0);
    final groups = {..._dirty};
    _dirty.clear();
    final threads = {..._threads};
    _threads.clear();
    try {
      final store = FollowedTopics(app);
      final topics = store.all.where((t) => t.suggest).toList();
      final refs = {
        for (final t in topics)
          for (final r in t.refs) r.id: r,
      };
      final rows = await store.resolveAll(refs.values.toList());
      if (!_current(epoch) || !store.active) return;
      for (final t in topics) {
        _edits[t.name] = t.refs.where((r) => rows[r.id] != null && rows[r.id]!.ref.version != r.version).length;
      }
      final seeds = rows.values.map((s) => s?.ref.version ?? '-').join(',');
      if (_seeds != seeds || (groups.isEmpty && threads.isEmpty)) {
        _seeds = seeds;
        _results.clear();
        groups.add('*');
      }
      final sources = <String, List<TopicSource>>{
        for (final t in topics) t.name: [for (final ref in t.refs) ?rows[ref.id]],
      };
      final active = topics.where((t) => sources[t.name]!.isNotEmpty).toList();
      if (active.isEmpty) return;
      // On a new text, only revisit the affected conversations. A changed
      // seed or a general invalidation still requires a full scan.
      final partial = threads.isNotEmpty && !groups.contains('*') && !groups.contains('text');
      if (partial) groups.add('text');
      final partitions = <String, Stream<TopicSource> Function()>{
        for (final n in Inbox.instance.ready)
          if (n is! MergedChats) n.id: () => _linked(n, epoch),
        'space': () => _spaces(epoch),
        'call': () => _calls(epoch),
        'text': () => partial ? _updatedThreads(threads, epoch) : _messages(epoch),
      };
      for (final part in partitions.entries) {
        if (!_current(epoch) || !store.active) return;
        if (!groups.contains('*') && !groups.contains(part.key)) continue;
        final profiles = [for (final t in active) _Profile(t, sources[t.name]!)];
        try {
          await for (final source in part.value()) {
            if (!_current(epoch)) return;
            assert(++debugRead > 0);
            final next = _Details(source.words);
            for (final profile in profiles) {
              profile.consider(source, next);
            }
          }
        } catch (_) {
          // One unavailable provider must not prevent the others from working.
          continue;
        }
        if (!_current(epoch) || !store.active) return;
        if (!_dirty.contains(part.key) && !_dirty.contains('*')) {
          for (final p in profiles) {
            if (part.key == 'text' && partial) {
              final held = _results['text']?[p.topic.name] ?? const <TopicHit>[];
              p.hits.addAll(held.where((h) => !threads.contains(int.tryParse(h.ref.chat))));
            }
            _trim(p.hits);
          }
          _results[part.key] = {for (final p in profiles) p.topic.name: p.hits};
        }
      }
    } finally {
      _busy = false;
      if (_current(epoch)) notifyListeners();
      if (_dirty.isNotEmpty || _threads.isNotEmpty || epoch != _epoch) _schedule();
    }
  }

  Stream<TopicSource> _linked(InboxNetwork n, int epoch) async* {
    final budget = Stopwatch()..start();
    for (final c in n.shownChats) {
      if (!_current(epoch) || n.state != InboxState.ready) return;
      if (c.muted || c.service || n.isBlocked(c.id)) continue;
      for (final m in n.shownMessages(c.id).reversed.take(recent)) {
        final s = TopicSource.linked(n, c.id, m, visible: c);
        if (s != null) yield s;
        if (budget.elapsedMilliseconds >= 6) {
          await Future<void>.delayed(Duration.zero);
          if (!_current(epoch)) return;
          budget.reset();
        }
      }
    }
  }

  Stream<TopicSource> _spaces(int epoch) async* {
    for (final c in Voice.instance.channels) {
      if (!_current(epoch)) return;
      if (!c.hangout) continue;
      final seen = <String>{};
      final blocked = {
        for (final b in Buddies.instance.all)
          if (seen.add(b.id) && b.state == 'blocked') b.id,
      };
      for (final m in Voice.instance.messagesIn(c).reversed.take(recent)) {
        final s = TopicSource.inSpace(c, m, blocked: blocked);
        if (s != null) yield s;
      }
      await Future<void>.delayed(Duration.zero);
    }
  }

  Stream<TopicSource> _calls(int epoch) async* {
    for (final recording in CallRecorder.instance.kept) {
      if (!_current(epoch)) return;
      final read = TopicSource.transcriptReader(recording);
      if (read == null) continue;
      final transcript = CallScribe.instance.of(recording);
      if (transcript == null) continue;
      for (final (i, line) in transcript.lines.indexed) {
        if (!_current(epoch)) return;
        final s = read(line);
        if (s != null) yield s;
        if (i % 50 == 49) await Future<void>.delayed(Duration.zero);
      }
    }
  }

  Stream<TopicSource> _updatedThreads(Set<int> threads, int epoch) async* {
    for (final id in threads) {
      if (!_current(epoch)) return;
      try {
        final c = await Sms.instance.conversation(id, localOnly: true);
        if (c != null) yield* _thread(c, epoch);
      } catch (_) {
        // The conversation may have been removed.
      }
    }
  }

  Stream<TopicSource> _thread(Conversation c, int epoch) async* {
    if (c.archived || Summaries.ignored(c) || Snoozed.instance.hides(Snoozed.text(c.id))) return;
    final messages = await Sms.instance.messages(c.id, limit: recent, localOnly: true);
    if (!_current(epoch)) return;
    for (final m in messages.take(recent)) {
      final s = TopicSource.text(c, m);
      if (s != null) yield s;
    }
    await Future<void>.delayed(Duration.zero);
  }

  Stream<TopicSource> _messages(int epoch) async* {
    final seen = <int>{};
    var offset = 0;
    while (_current(epoch)) {
      final page = await Sms.instance.conversationsPage(limit: 100, offset: offset, localOnly: true);
      for (final c in page.items) {
        if (!_current(epoch)) return;
        if (!seen.add(c.id)) continue;
        try {
          yield* _thread(c, epoch);
        } catch (_) {
          continue;
        }
      }
      final next = page.next;
      if (next == null || next <= offset) break;
      offset = next;
    }
  }
}
