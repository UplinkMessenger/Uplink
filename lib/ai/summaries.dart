import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'qwen.dart';
import 'summary_language.dart';
import 'summary_pacer.dart';
import 'summary_sync.dart';
import '../app/app_seen.dart';
import '../app_state.dart';
import '../platform_info.dart';
import '../friends/buddies.dart' show Buddies;
import 'local_ai.dart';
import '../perf/profile.dart';
import '../sms.dart';

/// Adapts the unread rows on screen to the account's transcript-based summaries.
class Summaries extends ChangeNotifier {
  Summaries._();
  static final Summaries instance = Summaries._();

  /// Where the phone's model stands: "available", "downloading", "downloadable", "unavailable", or "unknown" until
  /// asked.
  String status = 'unknown';

  AppState? _app;
  bool _heard = false;
  SummarySync? _sync;

  final _inputs = <int, ({int at, String? key})>{};
  final _reading = <int, Conversation>{};

  /// The fewest unread texts in a row that are summed up, and the length of one text alone that is.
  static final fewest = _settings.fewest;
  static final long = _settings.long;

  /// The most messages of a chat a summary reads, its newest: older ones are never sent to be summed up, here, on
  /// TL;DR or by Summarize.
  static final most = _settings.most;
  static final _settings = core.recapLocalSettings();

  /// The person's choice, on unless they turned it off.
  static bool chosen(AppState app) => app.flag('summaries', fallback: true);

  /// [c] is never summed up unasked, in the list or on TL;DR: muted, or with someone blocked (GMFB-173, Matt,
  /// 2026-12-12: "it should ignore ignored messages"). Summarize pressed in the conversation itself still works.
  static bool ignored(Conversation c) => core.recapIgnore(
    muted: c.muted, blocked: c.blocked, people: [if (c.people.length == 1) Buddies.instance.isBlockedAddress(c.people.first.address)],
  );

  /// Check the local model on startup and prepare Android's model if needed.
  Future<void> start(AppState app) async {
    if (_app != app) {
      _inputs.clear();
      _reading.clear();
    }
    _app = app;
    SummaryLanguage.bind(app);
    SummaryPacer.instance.paced = () => app.flag(SummaryPacer.key, fallback: true);
    final sync = SummarySync.instance;
    if (!identical(_sync, sync)) {
      _sync?.removeListener(notifyListeners);
      _sync = sync..addListener(notifyListeners);
    }
    sync.start(app);
    if (!_heard) {
      _heard = true;
      if (PlatformInfo.isAndroid || PlatformInfo.isIOS) {
        AppSeen.front.addListener(() {
          if (AppSeen.front.value) notifyListeners();
        });
      }
      Qwen.instance.summaryChanges.addListener(() {
        _inputs.clear();
        _reading.clear();
        status = Qwen.instance.summaryReady ? 'available' : 'unknown';
        notifyListeners();
        if (!Qwen.instance.summaryReady) unawaited(start(_app!));
      });
    }
    // The phone's model, or a Mac's or an iPhone's own (lib/ai/local_ai.dart).
    core.RecapAvailability availability(String state) => core.recapAvailability(
      status: state, enabled: chosen(app), remote: Sms.remote, ready: Qwen.instance.summaryReady,
    );
    final next = availability(await LocalAi.instance.status());
    status = next.prepare ? availability(await Sms.instance.summaryPrepare()).status : next.status;
    notifyListeners();
  }

  /// The summary of [c]'s unread texts as they stand, or null: none yet, none worth making, none to be had, or [c] is
  /// muted or with someone blocked ([ignored]), though one was made before.
  String? of(Conversation c) {
    final app = _app;
    if (app == null || !_inputs.containsKey(c.id)) return null;
    return _plan(c, app).answer;
  }

  ({core.RecapUnreadPlan plan, String? answer}) _plan(Conversation c, AppState app) {
    final input = _inputs[c.id];
    final key = input?.key;
    final sync = SummarySync.instance;
    final saved = key == null ? null : sync.byKey(SummaryKind.conversation, key) ?? sync.cached(SummaryKind.conversation, key);
    final plan = core.recapUnreadPlan((
      unread: c.unread, ignored: ignored(c), enabled: chosen(app), front: SummaryPacer.instance.mayRunAutomatic,
      newest: c.date.millisecondsSinceEpoch, held: input?.at, reading: _reading[c.id]?.date == c.date,
      digest: key != null, saved: saved != null, available: status == 'available',
    ));
    return (plan: plan, answer: plan.display ? saved : null);
  }

  /// Map summaries are on by default. Both the general switch and the
  /// map-specific switch can turn them off.
  bool get topicsChosen => _app != null && chosen(_app!) && mapChosen(_app!);

  static bool mapChosen(AppState app) => app.flag('chat_map_summaries', fallback: true);

  /// Read each visible conversation once per version. The core owns retry,
  /// pacing, desktop wait and keeping answers across launches.
  void want(Conversation c) {
    final app = _app;
    if (app == null || !_plan(c, app).plan.read) return;
    _reading[c.id] = c;
    unawaited(_work(c, app, c.date.millisecondsSinceEpoch));
  }

  Future<void> _work(Conversation c, AppState app, int at) async {
    bool current() => identical(_reading[c.id], c) && _app == app && !ignored(c) && chosen(app);
    try {
      final read = await _read(c);
      if (read == null || !current()) return;
      final lines = read.lines;
      final digest = lines == null ? null : SummarySync.key(SummaryKind.conversation, lines);
      _inputs[c.id] = (at: at, key: digest);
      if (lines == null) return;
      final plan = _plan(c, app).plan;
      if (plan.display) {
        notifyListeners();
      } else if (plan.generate) {
        await LocalAi.instance.summarize(lines, task: ProfileTask.unread, wanted: current);
      }
    } finally {
      if (identical(_reading[c.id], c)) _reading.remove(c.id);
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
  static String? conversationFor(List<Message> recent, List<Person> people) => core.recapUnread(
    [for (final m in recent) (who: m.address, mine: m.outgoing, text: m.body)],
    [for (final p in people) (address: p.address, name: p.name ?? '')],
  );
}
