import 'dart:async';
import 'dart:collection';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'ai/qwen.dart';
import 'ai/summary_language.dart';
import 'ai/summary_pacer.dart';
import 'ai/summary_sync.dart';
import 'app_seen.dart';
import 'app_state.dart';
import 'platform_info.dart';
import 'friends/buddies.dart' show Buddies;
import 'local_ai.dart';
import 'perf/profile.dart';
import 'sms.dart';

/// Summaries of unread conversations, made by the phone's own model (Matt, 2026-11-14: "Use a local AI to summarize
/// unread message conversations like apple does"; android/.../Summaries.kt says which model, and that nothing leaves
/// the phone). A conversation with several unread texts in a row, or one long one, is summed up in a line, which the
/// list shows in place of its last words, marked as a summary; reading the conversation puts the words back.
///
/// Asked for as a row is drawn, one conversation at a time, the newest first, and kept against the conversation's
/// newest text: the same unread texts are summed up once, also across the app being closed (`summary_<thread>`), and
/// a new text makes a new summary. Off where the device has no model or the person turned it off in Settings.
class Summaries extends ChangeNotifier {
  Summaries._();
  static final Summaries instance = Summaries._();

  /// Where the phone's model stands: "available", "downloading", "downloadable", "unavailable", or "unknown" until
  /// asked.
  String status = 'unknown';

  AppState? _app;
  bool _heard = false;

  /// Each conversation's summary and the time of the newest text it was made for (milliseconds); a null text is
  /// one tried and not worth making, so it is not tried again for the same texts.
  final Map<int, ({int at, String? text, String? digest})> _made = {};
  // The desktop may use a different thread ID. Match the actual unread
  // run once per change and keep imported answers out of the local cache.
  // Retry only when the row is requested again, never from a background timer.
  final _retry = <int, ({int at, DateTime after, int seconds})>{};
  void _failed(int thread, int at) {
    ProfileSession.summaryEvent(SummaryEvent.unreadFailure);
    final previous = _retry[thread];
    final delay = previous?.at == at ? (previous!.seconds * 2).clamp(30, 300) : 30;
    _retry[thread] = (at: at, after: clock.now().add(Duration(seconds: delay)), seconds: delay);
    if (_retry.length > 256) _retry.remove(_retry.keys.first);
  }

  final _inputs = <int, ({int at, String? key})>{};

  /// The conversations waiting for a summary, and their ids, so none waits twice. One is made at a time.
  final Queue<Conversation> _queue = Queue();
  final _queued = <int, Conversation>{};
  bool _working = false;

  /// The fewest unread texts in a row that are summed up, and the length of one text alone that is.
  static const fewest = 2;
  static const long = 180;

  /// The most messages of a chat a summary reads, its newest (Matt, 2026-12-10: "don't summarize messages older than 20
  /// messages in each chat"): older ones are never sent to be summed up, here, on TL;DR or by Summarize.
  static const most = 20;

  /// The person's choice, on unless they turned it off.
  static bool chosen(AppState app) => app.flag('summaries', fallback: true);

  /// [c] is never summed up unasked, in the list or on TL;DR: muted, or with someone blocked (GMFB-173, Matt,
  /// 2026-12-12: "it should ignore ignored messages"). Summarize pressed in the conversation itself still works.
  static bool ignored(Conversation c) => c.muted || c.blocked || (c.people.length == 1 && Buddies.instance.isBlockedAddress(c.people.first.address));

  /// Check the local model on startup and prepare Android's model if needed.
  Future<void> start(AppState app) async {
    if (_app != app) {
      _inputs.clear();
      _retry.clear();
      _queue.clear();
      _queued.clear();
      _made.clear();
    }
    _app = app;
    SummaryLanguage.bind(app);
    SummaryPacer.instance.paced = () => app.flag(SummaryPacer.key, fallback: true);
    if (!_heard) {
      _heard = true;
      if (PlatformInfo.isAndroid || PlatformInfo.isIOS) {
        AppSeen.front.addListener(() {
          if (AppSeen.front.value) notifyListeners();
        });
      }
      SummarySync.instance.addListener(notifyListeners);
      Qwen.instance.summaryChanges.addListener(() {
        _made.clear();
        _inputs.clear();
        _retry.clear();
        _queue.clear();
        _queued.clear();
        status = Qwen.instance.summaryReady ? 'available' : 'unknown';
        notifyListeners();
        if (!Qwen.instance.summaryReady) unawaited(start(_app!));
      });
    }
    // The phone's model, or a Mac's or an iPhone's own (lib/local_ai.dart).
    var next = await LocalAi.instance.status();
    if (next == 'downloadable' && chosen(app) && !Sms.remote) next = await Sms.instance.summaryPrepare();
    status = Qwen.instance.summaryReady ? 'available' : next;
    notifyListeners();
  }

  /// The summary of [c]'s unread texts as they stand, or null: none yet, none worth making, none to be had, or [c] is
  /// muted or with someone blocked ([ignored]), though one was made before.
  String? of(Conversation c) {
    final app = _app;
    if (app == null || !c.unread || ignored(c) || !chosen(app)) return null;
    final at = c.date.millisecondsSinceEpoch;
    final remote = _desktop(c.id, at);
    if (remote != null) return remote;
    final made = _made[c.id] ?? _kept(app, c.id);
    return made != null && made.at == at ? made.text : null;
  }

  /// Map summaries are on by default. Both the general switch and the
  /// map-specific switch can turn them off.
  bool get topicsChosen => _app != null && chosen(_app!) && mapChosen(_app!);

  static bool mapChosen(AppState app) => app.flag('chat_map_summaries', fallback: true);

  String? _desktop(int thread, int at) {
    final input = _inputs[thread];
    if (input == null || input.at != at || input.key == null) return null;
    return SummarySync.instance.byKey(SummaryKind.conversation, input.key!);
  }

  /// Keep one answer per conversation. Only reuse it with the same model.
  /// Legacy system answers have only the timestamp and text.
  String get _prefix {
    final target = SummaryLanguage.code;
    final model = Qwen.instance.summaryModel;
    return '${target.isEmpty ? '' : '$target@'}${model == null ? '' : '${model.name}@'}';
  }

  ({int at, String? text, String? digest})? _kept(AppState app, int thread) {
    final raw = app.choice('summary_$thread', '');
    final tab = raw.indexOf('\t');
    final prefix = _prefix;
    if (tab <= prefix.length || !raw.startsWith(prefix)) return null;
    final at = int.tryParse(raw.substring(prefix.length, tab));
    if (at == null) return null;
    final entry = raw.substring(tab + 1);
    // Legacy empty entries could be failed generations. Don't make them permanent.
    if (entry.isEmpty) return null;
    final tagged = entry.length > 65 && entry[64] == '\t' &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(entry.substring(0, 64));
    ProfileSession.summaryEvent(SummaryEvent.savedUnread);
    return _made[thread] = (at: at, text: tagged ? entry.substring(65) : entry,
        digest: tagged ? entry.substring(0, 64) : null);
  }

  /// [c] is on the screen: its summary is made, in turn, where it has none for its newest text.
  void want(Conversation c) {
    final app = _app;
    if (app == null || !c.unread || ignored(c) || !chosen(app) || !SummaryPacer.instance.mayRunAutomatic) return;
    final sync = SummarySync.instance;
    final local = status == 'available';
    if (!local && !sync.hasReceived) return;
    final at = c.date.millisecondsSinceEpoch;
    final made = _made[c.id] ?? _kept(app, c.id);
    final needsInput = (sync.hasReceived || sync.sending) && _inputs[c.id]?.at != at;
    if (!needsInput && (!local || made?.at == at || _desktop(c.id, at) != null)) return;
    final retry = _retry[c.id];
    if (retry?.at == at && clock.now().isBefore(retry!.after)) return;
    if (_queued[c.id]?.date == c.date) return;
    _queued[c.id] = c;
    _queue.add(c);
    unawaited(_work());
  }

  /// Makes the summaries waiting, one after another, and keeps each; the list is told where one has words.
  Future<void> _work() async {
    if (_working) return;
    _working = true;
    try {
      while (_queue.isNotEmpty) {
        final c = _queue.removeFirst();
        bool current() => identical(_queued[c.id], c);
        if (!current()) continue;
        try {
          final app = _app;
          final prefix = _prefix;
          final at = c.date.millisecondsSinceEpoch;
          if (!SummaryPacer.instance.mayRunAutomatic) continue;
          final read = await _read(c);
          if (!current() || app == null || app != _app || prefix != _prefix || ignored(c) || !chosen(app)) continue;
          if (read == null) {
            _failed(c.id, at);
            continue;
          }
          final lines = read.lines;
          final digest = lines == null ? null : SummarySync.key(SummaryKind.conversation, lines);
          final sync = SummarySync.instance;
          // The first desktop result can arrive while this very request waits.
          if (sync.receiving || sync.sending) {
            _inputs[c.id] = (at: at, key: digest);
            if (_desktop(c.id, at) != null) {
              ProfileSession.summaryEvent(SummaryEvent.desktopMatch);
              notifyListeners();
              continue;
            }
          }
          // Reading the transcript for desktop matching is not a cache miss.
          final saved = _made[c.id] ?? _kept(app, c.id);
          if (saved != null && saved.at == at && (saved.digest == null || saved.digest == digest)) {
            if (lines != null) sync.publish(SummaryKind.conversation, lines, saved.text);
            continue;
          }
          if (saved?.at == at) {
            _made.remove(c.id);
            app.keep('summary_${c.id}', '');
            notifyListeners();
          }
          if (status != 'available') continue;
          if (lines == null) {
            ProfileSession.summaryEvent(SummaryEvent.shortInput);
            // Too little text. Skip in memory without persisting a provider failure.
            _made[c.id] = (at: at, text: null, digest: null);
            _retry.remove(c.id);
            continue;
          }
          bool wanted() => current() && app == _app && prefix == _prefix && !ignored(c) && chosen(app) && _desktop(c.id, at) == null;
          final text = await LocalAi.instance.summarize(lines, task: ProfileTask.unread, wanted: wanted);
          if (!wanted()) continue;
          if (text == null || text.trim().isEmpty) {
            _failed(c.id, at);
            continue;
          }
          _retry.remove(c.id);
          _made[c.id] = (at: at, text: text, digest: digest);
          app.keep('summary_${c.id}', '$prefix$at\t$digest\t$text');
          sync.publish(SummaryKind.conversation, lines, text);
          notifyListeners();
        } finally {
          if (current()) _queued.remove(c.id);
        }
      }
    } finally {
      _working = false;
    }
  }

  Future<({String? lines})?> _read(Conversation c) async {
    final List<Message> recent;
    try {
      recent = await Sms.instance.messages(c.id, limit: most);
    } catch (_) {
      return null;
    }
    return (lines: conversationFor(recent, c.people));
  }

  /// The unread run of [recent] (newest first, as the phone gives them: the texts since the person last wrote, among
  /// the newest [most]) as the model reads a conversation, oldest first, a line a text, `<name>: <words>`; null where there is too little
  /// to sum up (one short text), so the text itself is shown.
  static String? conversationFor(List<Message> recent, List<Person> people) {
    final run = <Message>[];
    for (final m in recent.take(most)) {
      if (m.outgoing) break;
      if (m.body.trim().isNotEmpty) run.add(m);
    }
    if (run.isEmpty) return null;
    if (run.length < fewest && run.first.body.trim().length < long) return null;
    String name(String address) {
      for (final p in people) {
        if (p.address == address && (p.name ?? '').trim().isNotEmpty) return p.name!.trim();
      }
      return people.length == 1 && (people.first.name ?? '').trim().isNotEmpty ? people.first.name!.trim() : 'Them';
    }

    return [for (final m in run.reversed) '${name(m.address)}: ${m.body.replaceAll('\n', ' ').trim()}'].join('\n');
  }
}
