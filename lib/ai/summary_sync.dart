/// Completed summaries travel in batches through the account's own room.
/// No chat identifiers, transcript or model prompts are part of the payload.
library;

import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/packet.dart';

import '../app_core.dart';
import '../app_state.dart';
import '../l10n/words.dart';
import '../net/net.dart';
import '../net/own_room.dart';
import '../net/switchboard.dart' show Received;
import '../perf/profile.dart';
import '../platform_info.dart';
import '../sms.dart';
import 'qwen.dart';
import 'summary_language.dart';
import 'summary_pacer.dart';
import 'summary_prompt.dart';

class SummarySync extends ChangeNotifier {
  SummarySync({required this.desktop, required String? Function() account, required Future<bool> Function(Envelope) send, this.host})
    : _account = account,
      _send = send;

  @visibleForTesting
  static SummarySync? debugInstance;
  static SummarySync get instance => debugInstance ?? _instance;
  static final _instance = SummarySync(
    desktop: PlatformInfo.isMacOS || PlatformInfo.isLinux || PlatformInfo.isWindows,
    account: () => Sms.ownNetwork && Net.instance.own != null ? Net.instance.id : null,
    // Room delivery allows an offline phone to catch up without filling
    // the normal message mailbox or waking the phone for each summary.
    send: (packet) async => (await Net.instance.sendMine(packet, room: 'kept', relay: false)).sent,
  );
  static const sendKey = 'send_phone_summaries', receiveKey = 'use_desktop_summaries';
  static String key(SummaryKind kind, String lines) {
    final code = SummaryLanguage.code;
    final input = (code, kind, lines);
    if (_keys.remove(input) case final hit?) {
      _keys[input] = hit;
      return hit;
    }
    debugKeys++;
    final plan = core.recapDigest(kind: kind.name, text: lines, code: code, previous: _keysIn, count: _keys.length);
    if (plan.reset) _keys.clear();
    _keysIn = code;
    for (var i = 0; i < plan.drop; i++) {
      _keys.remove(_keys.keys.first);
    }
    _keys[input] = plan.name;
    return plan.name;
  }

  // The inputs lately hashed, the last asked for at the end. The dashboard and the map ask for the same ones again at
  // every change, and most say what they said. Room for more than a dashboard's cards and a chat's sections together:
  // with less, going through them in turn would let go of each just before it is asked for.
  static final _keys = <(String, SummaryKind, String), String>{};
  static String? _keysIn;

  /// How many inputs have been hashed ([key]), for a test to count.
  @visibleForTesting
  static int debugKeys = 0;

  static final _kind = SummaryKind.settings.batch;
  static final desktopGrace = Duration(milliseconds: core.recapLimits().grace);
  final bool desktop;
  late final _preferences = core.recapPreferences(desktop);
  final AppCore? host;

  /// A barrier for the current account's reads, writes and feed notifications.
  Future<void> get settled async => await _seat?.running.settled;
  final String? Function() _account;
  final Future<bool> Function(Envelope) _send;
  AppState? _app;

  /// The app whose account database backs this feed, if it has been started.
  AppState? get boundApp => _app;

  AppCore? _seat;
  bool _own = false;
  core.CorePart? _part;
  StreamSubscription<core.RecapRows>? _feed;
  String? _owner;
  core.RecapConfig? _config;
  core.RecapMailbox? _mailbox;
  int _session = 0;
  static int _next = 0;
  int? _active;
  Future<bool>? _sending;
  final _rows = <String, core.RecapRow>{};
  final _requests = <int, _Waiting>{};
  SummaryPacer? pacer;
  SummaryPacer get _pace => pacer ?? SummaryPacer.instance;

  bool get _current => _owner == _account();
  bool get _sameModel => _config?.model == (Qwen.instance.summaryModel?.name ?? 'system');
  bool get sending => _current && _mailbox?.sending == true;
  bool get receiving => _current && _mailbox?.receiving == true;
  bool _received = false, _maps = false;
  bool get hasReceived => receiving && _received;
  bool get hasMap => receiving && _maps;

  void start(AppState app) {
    if (identical(_app, app)) return;
    stop();
    _app = app;
    SummaryLanguage.bind(app);
    final names = [
      for (final prefix in _preferences.retired)
        for (final entry in app.withPrefix(prefix).entries)
          if (entry.value.isNotEmpty) entry.key,
    ];
    for (final key in core.recapOldKeys(names)) {
      app.keep(key, '');
    }
    app.addListener(_refresh);
    Net.instance.addListener(_refresh);
    Net.instance.listen(heard);
    SummaryLanguage.changes.addListener(_refresh);
    Qwen.instance.summaryChanges.addListener(_refresh);
    _refresh();
  }

  void stop() {
    _app?.removeListener(_refresh);
    Net.instance.removeListener(_refresh);
    Net.instance.unlisten(heard);
    SummaryLanguage.changes.removeListener(_refresh);
    Qwen.instance.summaryChanges.removeListener(_refresh);
    _detach();
    _app = null;
  }

  void _detach() {
    final seat = _seat;
    if (seat == null) return;
    if (identical(seat.recaps, this)) {
      seat.recaps = null;
      unawaited(seat.running.recapClose(_session).catchError((_) {}));
    }
    if (_part case final part?) seat.running.remove(part);
    _part = null;
    unawaited(_feed?.cancel());
    _feed = null;
    if (_own) unawaited(seat.end());
    if (_requests.isNotEmpty || _active != null) _pace.show(null, 0, false);
    _seat = null;
    _owner = null;
    _config = null;
    _mailbox = null;
    _rows.clear();
    _received = _maps = false;
    _cancel();
  }

  void _cancel() {
    _active = null;
    for (final request in _requests.values) {
      if (!request.result.isCompleted) request.result.complete(null);
    }
    _requests.clear();
    Qwen.instance.cancelUnwanted();
  }

  void reset() {
    if (_seat == null) return;
    _detach();
    if (_app != null) _refresh();
  }

  void visibilityChanged() {
    if (_seat != null) _refresh();
  }

  void _refresh() {
    final app = _app, owner = _account();
    final code = SummaryLanguage.code;
    final (:config, :connection, :mailbox) = core.recapSetup((
      old: _owner, owner: owner, attached: _seat != null, desktop: desktop, prior: _config,
      summaries: app?.flag(_preferences.summaries),
      maps: app?.flag(_preferences.maps),
      shared: app?.flag(_preferences.share, fallback: _preferences.defaultShare),
      rests: _pace.paced(), front: _pace.mayRunAutomatic,
      code: code, language: Words.languages[code], model: Qwen.instance.summaryModel?.name,
    ));
    if (connection == core.RecapConnection.same) return;
    if (connection == core.RecapConnection.choose) {
      _mailbox = mailbox;
      _config = config;
      final outbox = mailbox.outbox;
      if (mailbox.forget && outbox != null && app?.choice(outbox, '') != '') app?.keep(outbox, '');
      unawaited(_seat!.running.recapChoose(_session, config));
      return;
    }
    _detach();
    _owner = owner;
    _mailbox = mailbox;
    _config = config;
    _own = host == null && (app == null || !identical(this, _instance));
    final seat = _seat = host ?? (_own ? AppCore(now: () => clock.now()) : AppCore.of(app!));
    seat.recaps = this;
    final old = mailbox.inbox ?? mailbox.outbox;
    seat.running.add(_part = core.CorePart(begin: (running) {
      _cancel();
      final session = _session = ++_next;
      final prior = old == null ? '' : app?.choice(old, '') ?? '';
      unawaited(running.recapOpen(session: session, owner: owner ?? '', desktop: desktop, config: _config!, inbox: prior).then((remaining) {
        // Only replace the exact payload that was imported. A newer session
        // or a concurrent opt-out may already have changed this entry.
        if (session == _session && _current && old != null && remaining != prior && app?.choice(old, '') == prior) {
          app?.keep(old, remaining);
        }
      }).catchError((_) {}));
    }));
    _feed = seat.running.recapRows().listen((update) {
      if (update.session != _session || !_current) return;
      if (update.reset) _rows.clear();
      for (final name in update.removed) {
        _rows.remove(name);
      }
      for (final row in update.rows) {
        _rows[row.name] = row;
      }
      _received = update.received;
      _maps = update.maps;
      final task = update.busy ? _requests.values.firstOrNull?.task : null;
      _pace.show(task, update.queued, _active != null, waiting: update.waiting);
      if (update.notify) notifyListeners();
    });
  }

  /// The unread list can use either source. Keep the text on this side and
  /// supply the core only the facts it needs to decide whether to display it.
  ({core.RecapUnreadPlan plan, String? answer}) unread(String? id, core.RecapUnreadInput input) {
    final row = id == null ? null : _rows[id];
    final plan = core.recapUnreadView(
      input: input, digest: id != null,
      cache: row == null ? null : (
        current: _current, model: _sameModel, receiving: _mailbox?.receiving == true,
        kind: row.kind, received: row.received, answered: row.answer != null,
      ),
    );
    return (plan: plan, answer: plan.display ? row?.answer : null);
  }

  String? _answer(SummaryKind kind, String id, {required bool remote}) {
    final row = _rows[id];
    if (row == null) return null;
    final visible = core.recapVisible((
      current: _current, model: _sameModel, receiving: _mailbox?.receiving == true, remote: remote,
      received: row.received, kind: row.kind, expected: kind.name,
    ));
    return visible ? row.answer : null;
  }

  String? byKey(SummaryKind kind, String id) => _answer(kind, id, remote: true);

  String? lookup(SummaryKind kind, String lines) => byKey(kind, key(kind, lines));

  String? cached(SummaryKind kind, String name) => _answer(kind, name, remote: false);

  void save(SummaryKind kind, String name, String? text) {
    if (text == null || text.isEmpty) return;
    _refresh();
    unawaited(_seat!.running.recapSave(session: _session, kind: kind.name, name: name, answer: text));
  }

  void publish(SummaryKind kind, String lines, String? text) {
    if (sending && lines.isNotEmpty) save(kind, key(kind, lines), text);
  }

  Future<void> flush() async {
    if (!sending) return;
    await _seat!.running.recapFlush(_session);
    await _sending;
    await _seat?.running.settled;
  }

  Future<bool> send(int session, String body) async {
    if (session != _session || !sending) return false;
    final packet = Envelope(kind: _kind, body: jsonDecode(body) as Map<String, Object?>, ack: false);
    // The transport may throw before or after returning its future. Both
    // mean the batch is still pending, including when flush awaits it.
    return await (_sending = Future.sync(() => _send(packet)).catchError((_) => false));
  }

  void heard(Received packet) {
    final action = core.recapIncoming(
      kind: packet.envelope.kind, hello: OwnRoom.helloKind, sealed: packet.sealed, sender: packet.peer.id, account: _account(),
    );
    if (action == core.RecapIncoming.ignore) return;
    _refresh();
    final body = action == core.RecapIncoming.batch ? jsonEncode(packet.envelope.body) : null;
    unawaited(_seat!.running.recapHeard(session: _session, from: packet.peer.id, body: body));
  }

  Future<String?> ask(String text, SummaryKind kind, ProfileTask task, Future<String?> Function(core.RecapJob, bool Function()) generate,
      {bool refresh = false, bool Function()? wanted}) async {
    if (wanted?.call() == false) return null;
    _refresh();
    final id = ++_next, session = _session;
    final language = kind.outputCode;
    // A change of producer invalidates the answer, but the original ticket
    // still has to be settled so callers can advance to the new producer.
    bool current() => _sameModel && kind.outputCode == language && (wanted?.call() ?? true);
    final request = _Waiting(key(kind, text), task, generate, current);
    _requests[id] = request;
    try {
      final admission = await _seat!.running.recapWant((session: session, id: id, kind: kind.name, text: text, why: task.name, refresh: refresh));
      if (admission == null) return null;
      if (admission.hit) ProfileSession.cacheHit();
      if (admission.waiting && !request.result.isCompleted) request.wait = ProfileSession.begin(ProfileTask.desktopWait);
      final answer = await request.result.future;
      request.endWait(empty: answer == null);
      return current() ? answer : null;
    } finally {
      request.endWait(empty: true);
      _requests.remove(id);
    }
  }

  void finish(int session, int id, String? answer) {
    if (session != _session) return;
    final request = _requests.remove(id);
    if (request != null) request.result.complete(answer);
  }

  void interrupt(int session, int ticket) {
    if (session != _session || ticket != _active) return;
    _active = null;
    Qwen.instance.cancelUnwanted();
  }

  Future<void> generate(core.RecapJob job) async {
    if (job.session != _session || _seat == null) return;
    final running = _seat!.running;
    bool current() => job.session == _session && _current && _seat != null;
    final asking = _requests.entries.where((e) => e.value.name == job.name).toList();
    core.RecapDispatch waiters() => core.recapDispatch(
      live: [for (final item in asking) item.value.live], pressed: job.pressed, pending: _requests.length,
    );
    final plan = waiters();
    for (final index in plan.cancelled) {
      final entry = asking[index];
      finish(job.session, entry.key, null);
      await running.recapCancel(job.session, entry.key);
    }
    if (!current()) return;
    // A different widget may have closed while cancellation was in flight.
    final turn = plan.cancelled.isEmpty ? plan : waiters();
    final selected = turn.selected;
    if (selected == null) return;
    final request = asking[selected].value;
    for (final item in asking) {
      item.value.endWait(empty: true);
    }
    final delay = turn.poll ? _pace.cpuDelay?.call() : null;
    if (delay != null) {
      _pace.show(request.task, turn.waiting, false, waiting: true);
      await running.recapAnswer(session: job.session, ticket: job.ticket, delay: delay.inMilliseconds);
      return;
    }
    _active = job.ticket;
    bool wanted() => current() && _active == job.ticket && asking.any((e) => e.value.live);
    _pace.show(request.task, turn.queued, true);
    final span = ProfileSession.begin(request.task);
    ProfileSession.summaryChanged(request.task);
    String? answer;
    try {
      answer = await request.run(job, wanted);
    } catch (_) {
      answer = null;
    } finally {
      ProfileSession.summaryChanged(null);
      span?.end(empty: answer == null);
    }
    if (_active != job.ticket || !current()) return;
    final keep = wanted();
    _active = null;
    await running.recapAnswer(session: job.session, ticket: job.ticket, answer: keep ? answer : null);
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

class _Waiting {
  _Waiting(this.name, this.task, this.run, this.wanted);
  final String name;
  final ProfileTask task;
  final Future<String?> Function(core.RecapJob, bool Function()) run;
  final bool Function()? wanted;
  final result = Completer<String?>();
  ProfileSpan? wait;
  void endWait({required bool empty}) {
    wait?.end(empty: empty);
    wait = null;
  }
  bool get live => !result.isCompleted && (wanted?.call() ?? true);
}
