import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding, WidgetsBindingObserver, AppLifecycleState;

import '../app_state.dart';
import '../circles/circles.dart' show Circles;
import '../chat/effects.dart' show sentWith;
import '../friends/buddies.dart';
import '../inbox/inbox.dart';
import '../inbox/merged_chats.dart';
import '../sms.dart';
import '../chat/snooze.dart';
import '../standalone/chat_notice.dart' show ChatNotice;
import '../ai/summaries.dart';
import '../voice/channels.dart' show Voice;
import '../voice/recorder.dart' show CallRecorder;
import '../voice/scribe.dart' show CallScribe;
import '../voice/voice.dart' show VoiceChannel;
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

/// Something said: where, when and in which words. Most of it goes with no topic, and its words alone say so. Whether it
/// may be shown at all, and what it is named by (walks of its chat, four hashes), is asked of its kind's one gate
/// ([TopicSource]) only once its words go with a topic.
class _Said {
  _Said(this.provider, this.chat, this.at, String words, this._source, [this.fits]) : details = _Details(words);
  final String provider, chat;
  final int at;
  final _Details details;
  final TopicSource? Function() _source;

  /// Told that its words go with a topic, whether or not it may be shown.
  final VoidCallback? fits;

  /// What it is named by, asked once for all topics; null where it may not be shown.
  late final TopicRef? ref = _named();
  TopicRef? _named() {
    final s = _source();
    assert(s == null || s.ref.provider == provider && s.ref.chat == chat && s.ref.at == at && s.words.toLowerCase() == details.words);
    return s?.ref;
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

  void consider(_Said said) {
    final next = said.details;
    if (examples.any((e) => e.ref.at == said.at && e.details.words == next.words)) return;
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
      final sameChat = sample.ref.provider == said.provider && sample.ref.chat == said.chat;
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
        if (said.at <= baseline.ref.at) continue;
        flag = next.changedFrom(baseline.details);
        if (flag != null) before = baseline.ref;
      }
    }
    if (score == 0) return;
    said.fits?.call();
    final ref = said.ref;
    if (ref == null || ids.contains(ref.id) || topic.dismissed.contains(ref.version)) return;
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

/// A chat, a space or a call that was gone through. Its [stamp] is another once anything in it may read otherwise; till
/// then only the messages of [fits] have words that go with a topic. Whether one may be shown is asked at every look, and
/// not kept.
typedef _Read = ({Object stamp, Set<String> fits});

/// Whether a space may be shown, and what was recorded there, as far as [Voice] alone tells of it.
Object _gate(VoiceChannel c) {
  final voice = Voice.instance, room = voice.heldHangout(c);
  return (c.circle, c.adminsOnlyBy, voice.archived(c), room?.putOut, room?.outOfBlend);
}

/// A room's messages are replaced, never changed in place. A space with no room yet is read from its file at each asking:
/// that is never known to be the same.
Object _spaceStamp(VoiceChannel c) {
  final messages = Voice.instance.heldHangout(c)?.messages;
  return messages == null ? Object() : (_gate(c), messages, messages.length);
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
  /// them (test/topics/perf_audit6_topics_test.dart).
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

  /// Groups that told of something, gone through again only where they are not as they were [_read].
  final _heard = <String>{};

  /// Each group that was gone through to its end, by chat; null for a chat that is not as it was, or gone, since. In
  /// memory alone, and gone with the owner, the topics and the words these are followed from.
  final _read = <String, Map<String, _Read?>>{};

  /// The chats the topics are followed from, by group, each with its stamp as its message was asked for: at the start of
  /// a look, which may come to the chat itself only after something there has changed.
  final _asked = <String, Map<String, Object?>>{};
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

  /// While another window is in front nothing is shown and nothing gone through, but what was found stays for as long as
  /// its owner does: the return shows it at once, and only what changed meanwhile is gone through.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final was = _foreground;
    _foreground = state == AppLifecycleState.resumed;
    _settings();
    // A phone's messages may change while the app is put away, and nobody tell of it.
    if (state == AppLifecycleState.paused) _invalidate('text');
    if (_foreground == was || _texts == null) return;
    _tell();
    if (_foreground) {
      // A computer keeps a conversation of its phone's from when it is first opened there, and nobody is told.
      if (Sms.paired || Sms.phoneTexts) _dirty.add('text');
      _groups.forEach(_told);
      if (_waiting) _schedule();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _tell() => scheduleMicrotask(() {
    if (hasListeners) notifyListeners();
  });

  void _reset() {
    ++_epoch;
    _timer?.cancel();
    _timer = null;
    _seeds = '';
    _asked.clear();
    _threads.clear();
    _edits.clear();
    _forget();
    _dirty.clear();
    _heard.clear();
    _texts?.cancel();
    _texts = null;
    for (final e in _listeners.entries) {
      e.key.removeListener(e.value);
    }
    _listeners.clear();
  }

  void _forget() {
    _results.clear();
    _read.clear();
  }

  void _settings() {
    final store = FollowedTopics(app);
    final owner = FollowedTopics.owner;
    final snapshot = owner == null ? '' : store.snapshot;
    if (_owner == owner && snapshot == _snapshot) return;
    _owner = owner;
    _snapshot = snapshot;
    _reset();
    _tell();
    if (owner == null || !store.all.any((t) => t.suggest)) return;
    _texts = Sms.instance.changes.stream.listen((thread) {
      if (thread == -1) {
        _invalidate('text');
      } else {
        _threads.add(thread);
        _schedule();
      }
    });
    _listen(Sms.instance.deletions, () => _invalidate('text'));
    for (final network in _networks) {
      _listen(network, () => _told(network.id));
    }
    _listen(Voice.instance, () => const ['space', 'call'].forEach(_told));
    _listen(CallRecorder.instance, () => _invalidate('call'));
    _listen(CallScribe.instance, () => _invalidate('call'));
    // What a network's messages ask before they are shown is none of these three.
    _listen(Circles.instance, () => const ['space', 'call'].forEach(_invalidate));
    void people() => const ['space', 'call', 'text'].forEach(_invalidate);
    _listen(Snoozed.instance, people);
    List<Object> friends() => [for (final b in Buddies.instance.all) (b.id, b.state, b.username)];
    var known = friends();
    _listen(Buddies.instance, () {
      final now = friends();
      if (listEquals(now, known)) return;
      known = now;
      people();
    });
    refresh();
  }

  Iterable<InboxNetwork> get _networks => Inbox.instance.networks.where((n) => n is! MergedChats);
  Iterable<String> get _groups => _networks.map((n) => n.id).followedBy(const ['space', 'call', 'text']);

  void refresh() => _invalidate('*');

  /// [group] is gone through again, and nothing found in it is shown until then: what its messages ask before they are
  /// shown changed, or something no stamp tells.
  void _invalidate(String group) {
    if (_texts == null) return;
    if (group == '*') {
      _forget();
    } else {
      _results.remove(group);
    }
    _dirty.add(group);
    _schedule();
  }

  /// [group] told of something. Someone typing, or a word in a muted chat, changes nothing here. Else what was found in a
  /// chat that is not as it was goes at once, and what was found in the others stays. While another window is in front
  /// nothing is made of it: at the return every group is asked this.
  void _told(String group) {
    if (_texts == null || !_foreground) return;
    // It is to be gone through already and nothing of it is shown: a network may tell of a day's messages one by one.
    if (_heard.contains(group) && !(_results[group]?.values.any((hits) => hits.isNotEmpty) ?? false)) return;
    final now = _now(group);
    // While a look goes on it is noted either way: that one may have read a chat that came since the last, and is gone.
    if (!_busy && _same(group, now)) return;
    _drop(group, now);
    _heard.add(group);
    _schedule();
  }

  /// What [group] is gone through in, each with its stamp now; null where it can not be read.
  Map<String, Object>? _now(String group) {
    try {
      switch (group) {
        case 'text':
          return const {};
        case 'call':
          final gates = {for (final c in Voice.instance.channels) c.seed: _gate(c)};
          return {for (final r in CallRecorder.instance.kept) r.id: gates[r.seed] ?? ()};
        case 'space':
          return {
            for (final c in Voice.instance.channels)
              if (c.hangout) c.chatRoom: _spaceStamp(c),
          };
      }
      final n = Inbox.instance.ready.where((n) => n.id == group).firstOrNull;
      if (n == null) return const {};
      // A list is the very same until it changes, which another device makes it do with nobody told.
      final blocked = n.localList('blocked');
      return {
        for (final c in n.shownChats)
          if (!c.muted && !c.service && !blocked.contains(c.id)) c.id: (n.stampFor(c.id), blocked, n.localList('deleted_msg_${c.id}')),
      };
    } catch (_) {
      return null;
    }
  }

  /// Whether [group] is [now] as it was when it was gone through, and when what the topics are followed from there was
  /// asked for.
  bool _same(String group, Map<String, Object>? now) {
    final read = _read[group], asked = _asked[group] ?? const <String, Object?>{};
    return read != null &&
        now != null &&
        now.length == read.length &&
        now.entries.every((e) => read[e.key]?.stamp == e.value) &&
        asked.entries.every((e) => now[e.key] == e.value);
  }

  /// Where [group] is [now] not as it was read, that is forgotten, and what was found there. Texts are not read by chat,
  /// and are no part of this.
  void _drop(String group, Map<String, Object>? now) {
    final read = _read[group];
    if (read == null) {
      _results.remove(group);
      return;
    }
    read.updateAll((chat, was) => was?.stamp == now?[chat] ? was : null);
    for (final hits in _results[group]?.values ?? const <List<TopicHit>>[]) {
      hits.removeWhere((h) => read.containsKey(h.ref.chat) && read[h.ref.chat] == null);
    }
  }

  bool get _waiting => _dirty.isNotEmpty || _heard.isNotEmpty || _threads.isNotEmpty;

  void _schedule() {
    if (_busy || _timer != null || _texts == null || !_foreground) return;
    _timer = Timer(const Duration(milliseconds: 220), () {
      _timer = null;
      unawaited(_scan());
    });
  }

  bool _current(int epoch) => epoch == _epoch && _foreground && _texts != null && _clients != 0;

  Future<void> _scan() async {
    final epoch = _epoch;
    if (!_current(epoch)) return;
    // What was told during the last look may have been gone through after it.
    final groups = {..._dirty, ..._heard.where((g) => !_same(g, _now(g)))};
    _dirty.clear();
    _heard.clear();
    final threads = {..._threads};
    _threads.clear();
    if (groups.isEmpty && threads.isEmpty) return;
    _busy = true;
    assert(++debugLooks > 0);
    try {
      final store = FollowedTopics(app);
      final topics = store.all.where((t) => t.suggest).toList();
      final refs = {
        for (final t in topics)
          for (final r in t.refs) r.id: r,
      };
      final rows = await store.resolveAll(refs.values.toList());
      if (!_current(epoch) || !store.active) return;
      // Each network and space was read in one go just before this, and nothing ran in between.
      _asked.clear();
      for (final group in {for (final r in refs.values) r.provider}) {
        final now = _now(group);
        _asked[group] = {for (final r in refs.values) if (r.provider == group) r.chat: now?[r.chat]};
      }
      for (final t in topics) {
        _edits[t.name] = t.refs.where((r) => rows[r.id] != null && rows[r.id]!.ref.version != r.version).length;
      }
      final seeds = rows.values.map((s) => s?.ref.version ?? '-').join(',');
      if (_seeds != seeds) {
        _seeds = seeds;
        _forget();
        groups.add('*');
      }
      final sources = <String, List<TopicSource>>{
        for (final t in topics) t.name: [for (final ref in t.refs) ?rows[ref.id]],
      };
      final active = topics.where((t) => sources[t.name]!.isNotEmpty).toList();
      if (active.isEmpty) {
        groups.clear();
        threads.clear();
        return;
      }
      // On a new text, only revisit the affected conversations. A changed
      // seed or a general invalidation still requires a full scan.
      final partial = threads.isNotEmpty && !groups.contains('*') && !groups.contains('text');
      final partitions = <String, Stream<_Said> Function(Map<String, _Read?> had, Map<String, _Read?> now)>{
        for (final n in _networks) n.id: (had, now) => _linked(n, epoch, had, now),
        'space': (had, now) => _spaces(epoch, had, now),
        'call': (_, now) => _calls(epoch, now),
        'text': (_, _) => partial ? _updatedThreads(threads, epoch) : _messages(epoch),
      };
      if (groups.remove('*')) groups.addAll(partitions.keys);
      for (final part in partitions.entries) {
        if (!_current(epoch) || !store.active) return;
        final some = partial && part.key == 'text';
        if (!some && !groups.contains(part.key)) continue;
        final profiles = [for (final t in active) _Profile(t, sources[t.name]!)];
        final read = <String, _Read?>{};
        try {
          await for (final said in part.value(_read[part.key] ?? const {}, read)) {
            if (!_current(epoch)) return;
            assert(++debugRead > 0);
            for (final profile in profiles) {
              profile.consider(said);
            }
          }
        } catch (_) {
          // One unavailable provider must not prevent the others from working.
          // It is asked again at its next word, or on the return.
          if (!some) _results.remove(part.key);
          _read.remove(part.key);
          groups.remove(part.key);
          continue;
        }
        if (!_current(epoch) || !store.active) return;
        groups.remove(part.key);
        if (!_dirty.contains(part.key) && !_dirty.contains('*')) {
          for (final p in profiles) {
            if (some) {
              final held = _results['text']?[p.topic.name] ?? const <TopicHit>[];
              p.hits.addAll(held.where((h) => !threads.contains(int.tryParse(h.ref.chat))));
            }
            _trim(p.hits);
          }
          _results[part.key] = {for (final p in profiles) p.topic.name: p.hits};
          if (!some) _read[part.key] = read;
          if (_heard.contains(part.key)) _drop(part.key, _now(part.key));
        }
      }
      groups.clear();
      threads.clear();
    } finally {
      _busy = false;
      if (_current(epoch)) notifyListeners();
      final more = _waiting || epoch != _epoch;
      if (epoch == _epoch) {
        // Cut short as the window was left: the rest is gone through on the return.
        _dirty.addAll(groups);
        _threads.addAll(threads);
      }
      if (more) _schedule();
    }
  }

  /// [had] is what was read before, and [now] takes each chat once it is gone through, with its stamp from before the
  /// first of them was: one that changes meanwhile is gone through again.
  Stream<_Said> _linked(InboxNetwork n, int epoch, Map<String, _Read?> had, Map<String, _Read?> now) async* {
    final budget = Stopwatch()..start();
    final stamps = _now(n.id)!;
    if (stamps.isEmpty) return;
    for (final c in n.shownChats) {
      if (!_current(epoch) || n.state != InboxState.ready) return;
      final stamp = stamps[c.id];
      if (stamp == null) continue;
      final before = had[c.id], same = before?.stamp == stamp;
      final fits = same ? before!.fits : <String>{};
      if (!same || fits.isNotEmpty) {
        for (final m in (await n.shownOnceHeld(c.id, newest: recent)).reversed.take(recent)) {
          if (!same || fits.contains(m.id)) {
            yield _Said(
              n.id,
              c.id,
              m.date.millisecondsSinceEpoch,
              m.shownText,
              () => TopicSource.linked(n, c.id, m, visible: c),
              () => fits.add(m.id),
            );
          }
          if (budget.elapsedMilliseconds >= 6) {
            await Future<void>.delayed(Duration.zero);
            if (!_current(epoch)) return;
            budget.reset();
          }
        }
      }
      now[c.id] = (stamp: stamp, fits: fits);
    }
  }

  Stream<_Said> _spaces(int epoch, Map<String, _Read?> had, Map<String, _Read?> now) async* {
    for (final c in Voice.instance.channels) {
      if (!_current(epoch)) return;
      if (!c.hangout) continue;
      final stamp = _spaceStamp(c), before = had[c.chatRoom], same = before?.stamp == stamp;
      final fits = same ? before!.fits : <String>{};
      now[c.chatRoom] = (stamp: stamp, fits: fits);
      if (same && fits.isEmpty) continue;
      final seen = <String>{};
      final blocked = {
        for (final b in Buddies.instance.all)
          if (seen.add(b.id) && b.state == 'blocked') b.id,
      };
      for (final m in Voice.instance.messagesIn(c).reversed.take(recent)) {
        if (same && !fits.contains(m.id)) continue;
        yield _Said('space', c.chatRoom, m.at, m.text, () => TopicSource.inSpace(c, m, blocked: blocked), () => fits.add(m.id));
      }
      await Future<void>.delayed(Duration.zero);
    }
  }

  Stream<_Said> _calls(int epoch, Map<String, _Read?> now) async* {
    _now('call')!.forEach((id, stamp) => now[id] = (stamp: stamp, fits: const {}));
    for (final recording in CallRecorder.instance.kept) {
      if (!_current(epoch)) return;
      final read = TopicSource.transcriptReader(recording);
      if (read == null) continue;
      final transcript = CallScribe.instance.of(recording);
      if (transcript == null) continue;
      for (final (i, line) in transcript.lines.indexed) {
        if (!_current(epoch)) return;
        yield _Said('call', recording.id, recording.at.add(line.start).millisecondsSinceEpoch, line.text, () => read(line));
        if (i % 50 == 49) await Future<void>.delayed(Duration.zero);
      }
    }
  }

  Stream<_Said> _updatedThreads(Set<int> threads, int epoch) async* {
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

  Stream<_Said> _thread(Conversation c, int epoch) async* {
    if (c.archived || Summaries.ignored(c) || Snoozed.instance.hides(Snoozed.text(c.id))) return;
    final messages = await Sms.instance.messages(c.id, limit: recent, localOnly: true);
    if (!_current(epoch)) return;
    final budget = Stopwatch()..start();
    for (final m in messages.take(recent)) {
      yield _Said('text', '${c.id}', m.date.millisecondsSinceEpoch, ChatNotice.words(sentWith(m.body).text), () => TopicSource.text(c, m));
      if (budget.elapsedMilliseconds >= 6) {
        await Future<void>.delayed(Duration.zero);
        if (!_current(epoch)) return;
        budget.reset();
      }
    }
    await Future<void>.delayed(Duration.zero);
  }

  Stream<_Said> _messages(int epoch) async* {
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
