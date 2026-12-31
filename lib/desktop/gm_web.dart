import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../gm/connection.dart';
import '../inbox/account_helper.dart' show AccountHelper;
import '../inbox/helper_start.dart';
import '../inbox/helper_store.dart';
import '../platform_info.dart';
import '../sms.dart' show gmGroupUnavailable;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// Google Messages on this computer, the way messages.google.com reaches it.
///
/// Paired once by a QR code scanned in Google Messages on the phone, the computer has the person's Google Messages
/// conversations whole: RCS and texts, history, pictures and reactions. It is done by the sidecar (native/bridges/gmessages,
/// a separate program under the AGPL, built on mautrix-gmessages' libgm), which this starts and talks to over its
/// standard input and output, one JSON object a line. Nothing of it is linked into Uplink.
///
/// Its conversations are folded into what the desktop shows (lib/desktop/remote.dart): each under a thread number
/// of its own below [threadBase], and a conversation the phone also has (the same people) is shown once, from here.
class GmWeb extends ChangeNotifier implements GoogleMessagesConnection {
  GmWeb._();
  static final instance = GmWeb._();

  /// Where its conversations' thread numbers start, downwards: far from the phone's and from the bridge's.
  static const threadBase = -2000000000;

  /// The sidecar while it runs, and what has been asked of it and not answered yet, by the id each ask went under.
  Process? _process;
  final _waiting = <int, Completer<Object?>>{};
  var _next = 1;

  /// Where the sidecar keeps its session, and where the sidecar itself is; null where this copy has none.
  Directory? _dir;
  String? _binary;

  /// [_binary] was fetched (lib/inbox/helper_store.dart), so it is checked against its pin before every start; one
  /// beside the app came with it.
  bool _fetched = false;

  /// The start after a stop, and how many stops there have been since it last said it was ready.
  Timer? _restart;
  var _restarts = 0;
  static final _timeouts = core.gmTimeouts();

  /// Counts the stops for good ([stop]), so a start overtaken by one runs nothing.
  var _run = 0;
  // Requests may finish after a different Google account takes over.
  Object _session = Object();

  void _forgetSession() {
    _session = Object();
    conversations.clear();
    _thread.clear();
    _conv.clear();
    _part.clear();
  }

  /// The sidecar is on this computer (built with the app), or this build can fetch it for this computer
  /// (lib/inbox/helper_store.dart); without it there is nothing to pair.
  @override
  bool get available => _binary != null || HelperStore.instance.offers('gm');

  /// Paired with the phone's Google Messages, and connected to it now, as the sidecar last said.
  @override
  bool paired = false;
  @override
  bool connected = false;

  /// Another web session has Google Messages for now (the phone's own connection, android GmWeb.kt, which takes it
  /// back whenever it is taken): this computer then shows what the phone has, through the phone.
  bool inactive = false;

  /// The phone's number as Google Messages says it, once connected.
  String phone = '';

  /// While pairing: the QR code to show, a fresh one every half minute; null otherwise.
  String? qr;

  /// While pairing by Google account: the emoji to tap in Google Messages on the phone.
  String? emoji;

  /// Why pairing or the session ended, where it did.
  String? problem;

  /// Google Messages' conversations as last read, by its own id.
  final conversations = <String, Map<String, dynamic>>{};


  /// The thread number each of its conversations is shown under, and back ([threadOf], [convOf]).
  final _thread = <String, int>{};
  final _conv = <int, String>{};

  /// A message's or a picture's number for the screens (which number them), and back.
  final _part = <int, core.GmMediaHandle>{};

  /// Told the thread that changed (-1 for the list): the desktop's own Sms.changes is fed from it.
  final changed = StreamController<int>.broadcast();

  /// Finds the sidecar: beside the app (Contents/Helpers on a Mac, the app's folder on Windows); in a build of one's
  /// own, also where `GHOST_GMSIDECAR` says and in the checkout's build folder (lib/inbox/helper_start.dart).
  static String? find(Map<String, String> env) {
    return helperPlace('gmsidecar', env: 'GHOST_GMSIDECAR', environment: env);
  }

  /// Starts the sidecar with its session kept in [dir]; nothing where it is not on this computer.
  Future<void> start(Directory dir, {Map<String, String>? env}) async {
    final run = _run;
    _binary = find(env ?? PlatformInfo.environment);
    _dir = Directory('${dir.path}${PlatformInfo.pathSeparator}gmessages');
    // Not beside the app: fetched, but only for a computer that paired before (its session is here). Anyone else's is
    // fetched when they start pairing ([_ready]), so nothing is downloaded for someone who never does.
    final saved = _binary == null && await _dir!.exists() && !await _dir!.list().isEmpty;
    if (run != _run) return;
    await _prepare(saved: saved, requested: false);
  }

  /// The sidecar running, fetched first where this computer has none yet: asked for as pairing starts.
  Future<void> _ready() async {
    if (standIn != null || _process != null) return;
    await _prepare(saved: false, requested: true);
  }

  Future<void> _prepare({required bool saved, required bool requested}) async {
    final plan = core.gmSidecar(binary: _binary != null, fetched: _fetched, saved: saved, requested: requested);
    _fetched = plan.fetched;
    if (plan.spawn) await _spawn();
  }

  /// Runs the sidecar and listens to what it writes, a line at a time. Where it cannot be run, [problem] says so.
  Future<void> _spawn() => _spawning ??= _spawnOne().whenComplete(() => _spawning = null);

  /// A start under way: pairing asked for while the sidecar is being started again waits for that one.
  Future<void>? _spawning;

  Future<void> _spawnOne() async {
    final dir = _dir;
    if (dir == null || _process != null) return;
    final run = _run;
    // Looked for again at each start, the one after a stop as well: a file changed meanwhile is not run.
    if (_fetched) {
      final found = await HelperStore.instance.locate('gm', beside: const []);
      if (run != _run) return;
      _binary = found;
    }
    final binary = _binary;
    if (binary == null) {
      problem = HelperStore.instance.error('gm') ?? problem;
      notifyListeners();
      // It ran before: tried again, as after a stop.
      _later(missing: run);
      return;
    }
    try {
      final key = await HelperSeal.keyFor('gmessages', dir.path);
      if (run != _run) return;
      final p = await HelperSeal.start(binary, dir.path, key: key);
      if (run != _run) {
        p.kill();
        return;
      }
      _process = p;
      p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
        if (_process == p) _heard(line);
      });
      p.stderr.transform(utf8.decoder).listen((_) {});
      unawaited(p.exitCode.then((code) => _ended(p, code)));
    } catch (e) {
      if (run != _run) return;
      problem = 'The Google Messages helper could not start ($e)';
      notifyListeners();
    }
  }

  /// The sidecar stopped: whatever was waiting on it fails, and it is started again after a wait.
  void _ended(Process p, int code) {
    if (_process != p) return;
    _process = null;
    connected = false;
    for (final w in _waiting.values) {
      if (!w.isCompleted) w.completeError(StateError('The Google Messages helper stopped'));
    }
    _waiting.clear();
    notifyListeners();
    _later();
  }

  core.GmReadPlan _plan({int count = 50, int polls = 0}) => core.gmReadPlan(
      phone: false, requested: count, restarts: _restarts, polls: polls, paired: paired, connected: connected);

  /// Started again, more slowly each time it stops: a minute apart at most.
  void _later({int? missing}) {
    final retry = core.gmRetry(restarts: _restarts, missing: missing != null, current: missing == _run);
    if (retry == null) return;
    _restart?.cancel();
    _restarts = retry.restarts;
    _restart = Timer(Duration(milliseconds: retry.delay), _spawn);
  }

  /// Stops the sidecar for good: its input is closed, and it is killed where it has not gone in three seconds.
  Future<void> stop() async {
    _run++;
    _session = Object();
    _restart?.cancel();
    final p = _process;
    _process = null;
    if (p != null) {
      await p.stdin.close();
      await p.exitCode.timeout(Duration(seconds: _timeouts.stop), onTimeout: () {
        p.kill();
        return -1;
      });
    }
  }

  /// Stands in for the sidecar in a test: asked what it would be asked.
  @visibleForTesting
  Future<Map<String, dynamic>> Function(String op, Map<String, Object?> args)? standIn;

  /// As if this copy carried the helper, for a picture of the Settings page.
  @visibleForTesting
  set carried(bool yes) => _binary = yes ? 'gmsidecar' : null;

  /// What a test's own folder is for pictures brought down.
  @visibleForTesting
  set folder(Directory dir) => _dir = dir;

  /// Asks the sidecar [op]; its answer, or the error it gave.
  Future<Map<String, dynamic>> ask(String op, [Map<String, Object?> args = const {}]) async {
    final stand = standIn;
    if (stand != null) return stand(op, args);
    final p = _process;
    if (p == null) throw StateError(available ? 'The Google Messages helper is not running' : 'This copy has no Google Messages helper');
    final id = _next++;
    final line = core.gmRequest(id: id, op: op, args: jsonEncode(args));
    if (line == null) throw StateError('Google Messages request unavailable');
    final done = _waiting[id] = Completer<Object?>();
    p.stdin.writeln(line);
    final answer = await done.future.timeout(Duration(seconds: _timeouts.ask), onTimeout: () {
      _waiting.remove(id);
      throw TimeoutException('Google Messages did not answer');
    });
    return (answer as Map?)?.cast<String, dynamic>() ?? const {};
  }

  /// One line from the sidecar: with an `id`, the answer to an ask; with an `ev`, something that happened.
  void _heard(String line) {
    final result = core.gmDesktopLine(line, (
      restarts: _restarts, paired: paired, connected: connected, inactive: inactive, qr: qr, emoji: emoji, problem: problem,
    ));
    if (result == null) return;
    if (result.id case final id?) {
      final w = _waiting.remove(id);
      if (w == null) return;
      if (result.error case final error?) {
        w.completeError(GmWebError(error));
      } else {
        w.complete(jsonDecode(result.answer!));
      }
      return;
    }
    final next = result.session;
    _restarts = next.restarts;
    qr = next.qr;
    emoji = next.emoji;
    problem = next.problem;
    paired = next.paired;
    connected = next.connected;
    inactive = next.inactive;
    if (result.clear) _forgetSession();
    if (result.conversation case final id?) {
      conversations[id] = jsonDecode(result.data!) as Map<String, dynamic>;
    } else if (result.message case final conv?) {
      changed.add(threadOf(conv));
    } else {
      notifyListeners();
    }
    if (result.changed) changed.add(-1);
    if (result.refresh) unawaited(refresh());
    if (result.watch) unawaited(_watch());
  }

  Future<void> _watch() async {
    final session = _session;
    for (var i = 0; ; i++) {
      final delay = _plan(polls: i).watchMs;
      if (delay == 0) return;
      await Future<void>.delayed(Duration(milliseconds: delay));
      if (_session != session) return;
      await refresh();
    }
  }

  /// How it stands, and its conversations, read again.
  Future<void> refresh() async {
    try {
      final session = _session;
      final answer = await ask('status');
      if (session != _session) return;
      final status = core.gmDesktopStatus(jsonEncode(answer), paired);
      if (status == null) return;
      if (status.forget) {
        _forgetSession();
        changed.add(-1);
      }
      paired = status.paired;
      connected = status.connected;
      phone = status.phone;
      notifyListeners();
      final count = status.refresh;
      if (count == null) return;
      final list = await ask('conversations', {'count': count});
      if (session != _session) return;
      conversations.clear();
      final rows = core.gmDesktopChats(jsonEncode(list));
      if (rows == null) return;
      conversations.addAll((jsonDecode(rows) as Map).cast<String, Map<String, dynamic>>());
      changed.add(-1);
      notifyListeners();
    } catch (_) {}
  }

  /// Starts pairing by QR code: the code comes as [qr], then "paired" or why not.
  Future<void> pair() => _pair(null);

  Future<void> _pair(Map<String, String>? cookies, {String? verification}) async {
    final request = core.gmPairing(cookies != null);
    problem = null;
    if (request.clearEmoji) emoji = null;
    notifyListeners();
    await _ready();
    // Keep the one-time result separate from cookies, which can sync.
    await ask(verification == null ? request.op : 'pair_google_verified', {'cookies': ?cookies, 'verification': ?verification});
  }

  /// Pairs by Google account. The helper displays an emoji challenge on the phone.
  Future<String?> pairGoogle(Map<String, String> cookies) async {
    try {
      await _pair(cookies);
      return null;
    } catch (e) {
      return '$e';
    }
  }

  /// The interactive Mac check must still be approved on the phone.
  Future<String?> pairGoogleVerified(Map<String, String> cookies, String verification) async {
    if (verification.isEmpty) return 'Google verification did not finish.';
    try {
      await _pair(cookies, verification: verification);
      return null;
    } catch (_) {
      return 'Uplink couldn’t start pairing after the Google security check. Please try again.';
    }
  }

  Future<void> unpair() async {
    // The Google cookies the account keeps for its devices go with it (lib/inbox/curl_sync.dart).
    AccountHelper.onUnshare?.call('gmessages');
    await ask('unpair');
    paired = false;
    connected = false;
    _forgetSession();
    notifyListeners();
    changed.add(-1);
  }

  // --- folded into the desktop's conversations (remote.dart) -------------------------------------------------------

  /// The thread number a conversation of Google Messages' is shown under: [threadBase] less a number made from
  /// its id, so it is the same on every run.
  int threadOf(String conv) => _thread.putIfAbsent(conv, () {
        final t = core.gmNumber(kind: core.GmNumber.desktop, id: conv, kept: null);
        _conv[t] = conv;
        return t;
      });

  /// Whether a thread number is one of these, and not the phone's.
  bool owns(int thread) => core.gmDesktopOwns(thread, _conv.containsKey(thread));

  String? convOf(int thread) => _conv[thread];

  /// A business that writes by RCS, by what both writings of it share (android RcsBusiness.key): the id Google Messages
  /// gives where a person's number would be ("acme_bank_4x7k2m9q_agent@rbm.goog"), and the stand-in the phone's own
  /// database keeps it under, that id in base32 at bot.rcs.google.com. Null for anyone else. The phone's row of a
  /// business chat has the stand-in and Google Messages' own has the id: they are one conversation, and were two.
  static String? businessKey(String address) => core.gmBusiness(address).key;

  static String peopleKey(Iterable<String> addresses) => core.gmPeopleKey(addresses.toList());

  String keyOf(Map<String,dynamic> c) => core.gmConversationKey(jsonEncode(c))!;

  Map<String,dynamic> row(Map<String,dynamic> c) {
    threadOf('${c['id']}');
    return jsonDecode(core.gmRow(jsonEncode(c))!) as Map<String,dynamic>;
  }

  List<dynamic> fold(List<dynamic> phone, {bool archived = false}) {
    final bindings = core.gmDesktopBindings(
      paired: paired, present: conversations.isNotEmpty,
      missing: [for (final id in conversations.keys) if (!_thread.containsKey(id)) id],
    );
    if (bindings == null) return phone;
    // Retain the phone's original objects, even if two rows share a thread
    // number. The core needs only their positions and the fields it compares.
    final list = core.gmFold(
      phone: jsonEncode([
        for (final (index, row) in phone.cast<Map>().indexed)
          {'source': index, 'date': row['date'], 'group': row['group'], 'people': row['people']},
      ]),
      conversations: jsonEncode(conversations.values.toList()),
      archived: archived,
    );
    if (list == null) return phone;
    for (final binding in bindings) {
      _thread[binding.conversation] = binding.thread;
      _conv[binding.thread] = binding.conversation;
    }
    return [
      for (final row in (jsonDecode(list) as List).cast<Map>())
        if (row['source'] case final int index) phone[index] else row,
    ];
  }

  /// The media handles belong to the helper process and never enter the visible rows.
  Future<List<Map<String,dynamic>>> messages(int thread, {int limit = 50}) async {
    final conv = _conv[thread];
    if (conv == null) return const [];
    final session = _session;
    final result = await ask('messages', {'conv': conv, 'count': _plan(count: limit).messages});
    if (session != _session) return const [];
    final rendered = core.gmDesktopRows(jsonEncode(conversations[conv] ?? const {}), jsonEncode(result));
    if (rendered == null) return const [];
    for (final handle in rendered.handles) {
      _part[handle.id] = handle;
    }
    return (jsonDecode(rendered.rows) as List).cast<Map<String,dynamic>>();
  }

  static bool downloading(String status) => core.gmDownloading(status);
  static String? notDownloaded(String status) => core.gmNotDownloaded(status);

  /// Whether a picture's number is one given out here, for a picture of Google Messages'.
  bool ownsPart(int id) => _part.containsKey(id);

  /// A picture's bytes, brought down once and kept beside the session.
  Future<Uint8List?> part(int id) async {
    final p = _part[id];
    final dir = _dir;
    if (p == null || dir == null) return null;
    final cache = Directory('${dir.path}${PlatformInfo.pathSeparator}media')..createSync(recursive: true);
    final file = File('${cache.path}${PlatformInfo.pathSeparator}${p.cache}');
    if (!file.existsSync()) {
      try {
        await ask('media', {'media': p.media, 'key': p.key, 'path': file.path});
      } catch (_) {
        return null;
      }
    }
    return file.readAsBytes();
  }

  /// Only direct chats can be selected by address. Multiple groups may have exactly the same members.
  String? convFor(List<String> addresses) => core.gmDirect(
      addresses, jsonEncode(conversations.values.toList()));

  Future<int> sendGroup(int thread, String selected, String body) async {
    final id = core.gmDesktopSendGroup(
      thread: thread, selected: selected, current: convOf(thread),
      chats: [for (final c in conversations.entries)
        (key: c.key, id: c.value['id'] is String ? c.value['id'] as String : null, group: c.value['group'] == true)],
      paired: paired, connected: connected, inactive: inactive,
    );
    if (id == null) throw StateError(gmGroupUnavailable);
    return send(id, body);
  }

  /// Sends words into one of Google Messages' conversations; answers the thread it is shown under.
  Future<int> send(String conv, String body) async {
    await ask('send', {'conv': conv, 'text': body});
    final t = threadOf(conv);
    changed.add(t);
    return t;
  }

  /// Marks [thread] read in Google Messages, as far as its newest message.
  Future<void> markRead(int thread) async {
    final conv = _conv[thread];
    if (conv == null) return;
    try {
      final session = _session;
      final newest = await ask('messages', {'conv': conv, 'count': 1});
      if (session != _session) return;
      final message = core.gmReadTo(jsonEncode(newest));
      if (message == null) return;
      await ask('read', {'conv': conv, 'msg': message});
      if (session != _session) return;
      conversations[conv]?['unread'] = false;
      changed.add(-1);
    } catch (_) {}
  }
}

/// The sidecar answered an ask with an error: its words.
class GmWebError implements Exception {
  const GmWebError(this.message);
  final String message;

  @override
  String toString() => message;
}
