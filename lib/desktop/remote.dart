import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:meta/meta.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

import '../files/file_kinds.dart' show readsHeic;
import '../files/file_platform.dart';
import '../plugins/shown_store.dart';
import '../app/sounds.dart';
import '../perf/memory_policy.dart';
import '../sms.dart';
import 'cache.dart';
import 'desk_voice.dart';
import 'gm_web.dart';
import 'link/crypto.dart';
import 'link/link.dart';
import 'link/session.dart';
import 'notices.dart';
import 'platform.dart';
import 'store.dart';
import 'updates.dart';

/// The phone's screens, on the Mac: every call they make of Android (lib/sms.dart) is answered here, by the phone
/// over the link where it is the phone's to answer, and by the Mac itself where it is the Mac's own (its theme, its
/// choices). What only the phone may do (delete, block, change encryption, send a picture) is refused in words.
///
/// **What was read is kept**: the conversations and each
/// conversation's messages, in memory and sealed on this computer's disk (cache.dart). The screens are answered from
/// what is kept, at once, the phone there or not. What is new is fetched behind them: the whole of a conversation
/// once each time the app runs (so what was deleted or changed far back is put right), and after that only its
/// newest few ([window]) each time the phone says it changed, joined to what is kept ([merged]). The screens are
/// told when what is kept has changed, and read it again. The phone is waited for only where nothing is kept, where
/// more is asked for than is kept (reading back), or after something done from here (a picture sent, a message
/// deleted), which must show what the phone made of it.
///
/// While the phone cannot be reached what is typed waits here, drawn as "Waiting for your phone", and goes when the
/// phone is back. Each text has a name the phone remembers, so one sent twice (its answer lost with the connection)
/// is sent once.
class LinkCalls implements SmsCalls, CapableCalls {
  LinkCalls(this.link, this.store);

  final PhoneLink link;
  late final Future<void> _texts = link.running.pairTexts(_prefs['read_waiting'] ?? '{}');

  final DeskStore store;

  Map<String, String> _prefs = {};
  void Function()? _stopHandover;

  /// The paired session owns its handover timer, capability listener, and
  /// retry action. Only the current watcher may exchange account changes.
  void attachHandover(void Function() stop) {
    _stopHandover?.call();
    _stopHandover = stop;
  }

  /// What the phone does for a computer beyond the first few (android DeskCalls.CAPS): asked each time it is reached,
  /// since it may have been updated since. A phone from before there were any does none of them, and the screens
  /// offer none ([Sms.can]).
  @override
  Set<String> get caps => _caps;
  Set<String> _caps = const {};

  /// Asks the phone what it does. With no connection what is known stands; a phone that does not know the question
  /// does none. Where the answer has changed, the screens are told to draw again.
  Future<void> _askCaps() async {
    Set<String> next;
    try {
      next = {for (final c in ((await link.request('caps')) as List? ?? const [])) '$c'};
    } on LinkDown {
      return;
    } catch (_) {
      next = const {};
    }
    if (next.length != _caps.length || !next.containsAll(_caps)) {
      _caps = next;
      // Bubbles drawn before the phone said it can translate were answered "unavailable": asked again now.
      ShownStore.instance.askAll();
      Sms.instance.changes.add(-1);
    }
  }

  /// The app's own updates, once the app has handed them over ([attachUpdates]); none in a test that has none.
  MacUpdates? _updates;
  DateTime _looked = DateTime.fromMillisecondsSinceEpoch(0);

  /// Hands over the app's own updates: where they stand is told to the phone's screens (`Sms.instance.updates`), in
  /// the words the phone's own updater uses, each time it moves.
  void attachUpdates(MacUpdates updates) {
    _updates = updates;
    updates.addListener(() => Sms.instance.updates.add(UpdateState.from(updateState())));
  }

  /// Where the app's own update stands, as the phone's updater says it (android/.../Updater.kt): `ready` is the new
  /// version in place beside this one, and installing it is a restart.
  Map<String, Object?> updateState() {
    final u = _updates;
    final here = u?.installed;
    if (u == null || here == null) return {'phase': 'disabled', 'current': link.app};
    return {
      'phase': switch (u.phase) {
        MacUpdatePhase.idle => 'idle',
        MacUpdatePhase.checking => 'checking',
        MacUpdatePhase.downloading => 'downloading',
        MacUpdatePhase.ready => 'ready',
        MacUpdatePhase.restarting => 'installing',
        // There is a newer one this copy cannot put in place itself.
        MacUpdatePhase.manual => 'available',
        MacUpdatePhase.failed => 'failed',
      },
      'current': here.version,
      'available': u.release?.version,
      'progress': u.phase == MacUpdatePhase.downloading ? u.progress : null,
      'error': u.problem,
      'auto': true,
      'canInstall': u.phase != MacUpdatePhase.manual,
      'source': u.feed.host,
    };
  }

  // The core owns the mirror. Only active requests, disk handles and a diagnostic
  // snapshot of resident ids remain here.
  static const residentThreads = 2 * ahead;
  final _resident = <int>{};
  final _readers = <int, int>{};
  int? _openThread;

  @visibleForTesting
  Set<int> get residentForTest => _resident.toSet();

  void _trimMessages() => unawaited(_trim());

  Future<void> _trim() async {
    final gen = _cacheGen;
    await _texts;
    if (gen != _cacheGen) return;
    final busy = <int>{?_openThread, ..._reading.keys, ..._readers.keys};
    final gone = await link.running.pairTrim(busy: busy.toList(), constrained: MemoryPolicy.constrained.value);
    if (gen == _cacheGen) _resident.removeAll(gone);
  }

  /// What is kept on this computer's disk, sealed with a key made from the pairing's (cache.dart).
  late final DeskCache cache = DeskCache(Directory('${store.dir.path}/cache'), () {
    final phone = link.phone;
    return phone == null ? null : DeskCrypto.derive(phone.key, 'cache');
  });

  /// How many of a conversation's newest messages are asked for when the phone says it changed.
  static const window = 40;

  /// How many messages a conversation asks for as it opens (lib/ui/chat/thread.dart): what is fetched ahead for the
  /// conversations at the top of the list.
  static const opening = 120;

  /// How many conversations at the top of the list have their messages fetched ahead, so they open at once.
  static const ahead = 8;

  final Map<int, Future<void>> _reading = {};
  Future<void>? _listReading;
  Future<void>? _listDisk;
  Timer? _listSaving;
  bool _fetchingAhead = false;
  int _cacheGen = 0;

  /// Whether two answers of the phone's say the same, compared structurally without serializing to JSON strings.
  /// Shared unchanged elements (such as the kept tail after [merged]) short-circuit immediately via [identical].
  @visibleForTesting
  static bool sameValue(Object? a, Object? b) => identical(a, b) || core.pairSame(jsonEncode(a), jsonEncode(b));

  static List<dynamic>? merged(List<dynamic> had, List<dynamic> recent, {int window = LinkCalls.window}) {
    final result = core.pairJoin(had: jsonEncode(had), recent: jsonEncode(recent), window: window);
    return result == null ? null : jsonDecode(result) as List;
  }

  /// Reads a conversation's messages from the phone and keeps them: whole the first time since the app opened (or
  /// where [limit] asks for more than is kept), its newest [window] after that. One reading at a time for a
  /// conversation. The screens are told when what is kept changed, unless [quiet] (the caller tells them). The
  /// phone away, what is kept stands.
  Future<void> _read(int thread, {int? limit, bool quiet = false}) {
    final next = (_reading[thread] ?? Future<void>.value()).catchError((_) {}).then((_) => _readNow(thread, limit: limit, quiet: quiet));
    _reading[thread] = next;
    return next.whenComplete(() {
      if (identical(_reading[thread], next)) _reading.remove(thread);
      _trimMessages();
    });
  }

  /// The reading itself, behind [_read]'s queue. A conversation read whole before, and long enough, is asked only
  /// for its newest [window], joined to what is kept ([merged]); otherwise for as many as are wanted.
  Future<void> _readNow(int thread, {int? limit, required bool quiet}) async {
    final gen = _cacheGen;
    await _texts;
    if (gen != _cacheGen) return;
    final plan = await link.running.pairRead(thread: thread, limit: limit ?? 0, local: false);
    if (plan.limit == 0 || gen != _cacheGen) return;

    Future<core.PairArrival?> fetch(int limit, bool window) async {
      final items = await link.request('messages', {'thread': thread, 'limit': limit}) as List;
      if (gen != _cacheGen) return null;
      return link.running.pairArrival(thread: thread, items: jsonEncode(items), want: plan.want, window: window, revision: plan.revision);
    }

    core.PairArrival? result;
    try {
      result = await fetch(plan.limit, plan.window);
      if (result?.retry == true && gen == _cacheGen) result = await fetch(plan.want, false);
    } on LinkDown {
      return;
    } on PhoneError {
      return;
    }
    if (gen != _cacheGen || result == null || result.retry) return;
    _resident.add(thread);
    final record = result.record;
    if (record == null) return;
    final revision = result.revision;
    unawaited(cache.saveRecord(thread, record, onSaved: () async {
      if (gen == _cacheGen && await link.running.pairSaved(thread, revision)) await _trim();
    }));
    if (!quiet) Sms.instance.changes.add(thread);
  }

  Future<bool> _recall(int thread) async {
    final gen = _cacheGen;
    await _texts;
    if (gen != _cacheGen) return false;
    if (await link.running.pairResident(thread)) return true;
    final kept = await cache.messages(thread);
    if (gen != _cacheGen || kept == null) return false;
    await link.running.pairRows(thread: thread, items: jsonEncode(kept.items), want: kept.limit, window: false, kept: kept.ended);
    if (gen != _cacheGen) return false;
    _resident.add(thread);
    await _trim();
    return true;
  }

  Future<void> _recallList() => _listDisk ??= _recallListNow();

  Future<void> _recallListNow() async {
    final gen = _cacheGen;
    final kept = await cache.conversations();
    await _texts;
    if (gen != _cacheGen || kept == null || (await link.running.pairIndex()).loaded) return;
    if (gen == _cacheGen) await link.running.pairList(jsonEncode(kept), true);
  }

  void _saveListSoon() {
    final gen = _cacheGen;
    _listSaving?.cancel();
    _listSaving = Timer(const Duration(milliseconds: 300), () async {
      if (gen != _cacheGen) return;
      final record = await link.running.pairKeepList();
      if (gen == _cacheGen && record != null) await cache.saveRecord(null, record);
    });
  }

  /// Reads every conversation from the phone, a lot at a time, in place of the list kept. One that is gone from the
  /// phone is gone from here, with its messages. Throws [LinkDown] where the phone is away.
  Future<void> _readList({bool quiet = false}) => _listReading ??= _readListNow(quiet: quiet).whenComplete(() => _listReading = null);

  Future<void> _readListNow({required bool quiet}) async {
    final gen = _cacheGen;
    await _texts;
    if (gen != _cacheGen) return;
    var page = await link.running.pairPage(null);
    while (page?.ask != null && gen == _cacheGen) {
      final answer = await link.request('conversationsPage', jsonDecode(page!.ask!) as Map<String, dynamic>);
      if (gen != _cacheGen) return;
      page = await link.running.pairPage(jsonEncode(answer));
    }
    if (gen != _cacheGen) return;
    if (page == null) throw const FormatException('Invalid conversation page');
    for (final id in page.gone) {
      _dropThread(id);
    }
    if (page.changed) {
      _saveListSoon();
      if (!quiet) Sms.instance.changes.add(-1);
    }
    unawaited(_fetchAhead());
  }

  Future<void> _heard(int thread, Map c) async {
    await _texts;
    final action = await link.running.pairChanged(thread, jsonEncode(c));
    if (action == 'read') DeskNotices.instance?.read(thread);
    if (action != 'notify') return;
    // And said by the Mac's own notifications, where the app is not in front (lib/desktop/notices.dart): who wrote,
    // and the conversation's newest line. Until 2026-12-07 the sound and the dock's number were all there was.
    try {
      final notices = DeskNotices.instance;
      if (notices == null) return Sounds.instance.play(UiSound.messageIn);
      notices.text(Conversation.from(c));
    } catch (_) {
      Sounds.instance.play(UiSound.messageIn);
    }
  }

  /// Reads one conversation's line in the list from the phone again, and plays the message sound where a text came
  /// in; a conversation the phone no longer has is dropped from the list here.
  Future<void> _readOne(int thread) async {
    final gen = _cacheGen;
    try {
      final c = await link.request('conversation', {'thread': thread});
      if (gen != _cacheGen) return;
      if (c is Map) {
        await _heard(thread, c);
      } else if ((await link.running.pairIndex()).loaded) {
        await link.running.pairChanged(thread, null);
        _dropThread(thread);
      }
      _saveListSoon();
    } on LinkDown {
      return;
    } on PhoneError {
      return;
    }
  }

  /// Forgets a conversation's messages, in memory and on the disk. Its line in the list is the caller's to take out.
  void _dropThread(int thread) {
    _resident.remove(thread);
    unawaited(cache.forget(thread));
  }

  /// The conversations at the top of the list have their messages read behind the screens, one after another, so
  /// each opens at once: the ones kept get what is new, the ones never opened get what a conversation opens with.
  Future<void> _fetchAhead() async {
    if (_fetchingAhead) return;
    _fetchingAhead = true;
    try {
      for (final thread in await link.running.pairAhead()) {
        if (!link.online) return;
        await _recall(thread);
        await _read(thread);
      }
    } finally {
      _fetchingAhead = false;
    }
  }

  /// The phone says a conversation changed (or, with -1, that something did): what is new is read behind the
  /// screens, and then they are told, and read what is kept.
  Future<void> _changedOnPhone(int thread) async {
    if (thread < 0) {
      await link.running.pairStale(null);
      try {
        await _readList(quiet: true);
      } on LinkDown {
        // Away again already: what is kept stands.
      } catch (_) {}
    } else {
      await link.running.pairStale(thread);
      final resident = await _recall(thread);
      await Future.wait([
        _readOne(thread),
        if (resident) _read(thread, quiet: true),
      ]);
    }
    Sms.instance.changes.add(thread);
  }

  /// Everything kept on this computer is thrown away, in memory and on the disk: the person asked. The screens read
  /// from the phone again.
  Future<void> clearKept() async {
    _forgetKept();
    await cache.clear();
    Sms.instance.changes.add(-1);
  }

  /// Empties what is held in memory. The disk counts as read, so nothing old is brought back from it.
  void _forgetKept() {
    _cacheGen++;
    unawaited(link.running.pairClearCache());
    _resident.clear();
    _listDisk = Future.value();
    _listSaving?.cancel();
  }

  int _waiting = 0;
  bool _flushing = false;
  StreamSubscription<dynamic>? _events;
  StreamSubscription<void>? _connected;

  /// How many texts are waiting for the phone.
  int get waiting => _waiting;

  /// Reads this computer's choices and starts listening to the link: the phone's "changed", and each time the
  /// phone is reached again. Called once, before anything is drawn.
  Future<void> init({bool deferMirror = false}) async {
    MemoryPolicy.constrained.addListener(_trimMessages);
    _prefs = await store.prefs();
    // On a computer Enter sends, as every desktop messenger has it; the choice can still be changed.
    _prefs.putIfAbsent('enter_sends', () => 'on');
    _events = link.events.stream.listen((e) {
      if (e.name == 'changed') unawaited(_changedOnPhone((e.args['thread'] as num?)?.toInt() ?? -1));
    });
    if (link.online) unawaited(_askCaps());
    if (!deferMirror) await _texts;
    _connected = link.connected.stream.listen((_) async {
      await _askCaps();
      await _flush();
      await _flushRead();
      // Whatever changed while the phone was away is read again: nothing kept is taken for current. The screens
      // read what is kept, and what is new comes in behind them.
      await link.running.pairStale(null);
      Sms.instance.changes.add(-1);
    });
  }

  /// Bind to the account core once the app has loaded. Standalone link
  /// clients initialize their private core when [init] is called.
  Future<void> openMirror() => _texts;

  void dispose() {
    MemoryPolicy.constrained.removeListener(_trimMessages);
    _stopHandover?.call();
    _stopHandover = null;
    _events?.cancel();
    _connected?.cancel();
    _listSaving?.cancel();
    cache.dispose();
  }

  /// The pairing is gone: nothing of the old phone's is kept.
  void forget() {
    _forgetKept();
    unawaited(cache.clear());
    unawaited(link.running.pairTexts('{}'));
    _prefs.remove('read_waiting');
    _waiting = 0;
    _videos.clear();
  }

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => (await _call(method, (arguments as Map?)?.cast<String, dynamic>() ?? const {})) as T?;

  /// Google Messages on this computer (lib/desktop/gm_web.dart), where it is paired: its conversations are folded
  /// into the list, and what is asked of one of them is answered by it, not the phone.
  Future<dynamic> _call(String method, Map<String, dynamic> a) async {
    // Read here: the Mac's own notification of the conversation goes (lib/desktop/notices.dart), whoever is told.
    if (method == 'markRead' && a['thread'] is num) DeskNotices.instance?.read((a['thread'] as num).toInt());
    final gm = GmWeb.instance;
    final thread = (a['thread'] as num?)?.toInt();
    final send = method == 'send';
    final conv = thread == null ? null : gm.convOf(thread);
    final direct = send ? gm.convFor([for (final x in (a['addresses'] as List? ?? const [])) '$x']) : null;
    String? cached;
    if (send && thread != null) {
      await _texts;
      cached = await link.running.pairCached(thread);
    }
    final route = core.gmRoute(method, (
      paired: gm.paired, inactive: gm.inactive, owns: thread != null && gm.owns(thread),
      part: method == 'part' && gm.ownsPart((a['id'] as num).toInt()), direct: direct != null,
      group: gm.conversations[conv]?['group'] == true, cached: cached,
      files: a['attachments'] is List && (a['attachments'] as List).isNotEmpty, selected: a['conv'] as String?,
      offset: (a['offset'] as num?)?.toInt() ?? 0, local: a['localOnly'] == true,
    ));
    switch (route) {
      case core.GmRoute.phone:
        return _phoneCall(method, a);
      case core.GmRoute.groupFiles:
        throw const PhoneError('Send group attachments from your phone.');
      case core.GmRoute.desktopGroup:
        return gm.sendGroup(thread!, a['conv'] as String, a['body'] as String);
      case core.GmRoute.phoneGroup:
        return _went(await link.request(method, {...a, 'key': _name()}) as Map);
      case core.GmRoute.unverified:
        throw const PhoneError(gmGroupUnavailable);
      case core.GmRoute.directFiles:
        throw const PhoneError("Pictures to Google Messages conversations can't be sent from the computer yet. Send them from your phone.");
      case core.GmRoute.direct:
        return gm.send(direct!, '${a['body'] ?? ''}');
      case core.GmRoute.listAll:
        return gm.fold(await _orNone(() async => (await _phoneCall(method, a)) as List));
      case core.GmRoute.pageEnd:
        return {'items': const [], 'next': null};
      case core.GmRoute.page:
        final page = await _orNone(() async => (((await _phoneCall(method, {...a, 'limit': 0})) as Map)['items'] as List));
        return {'items': gm.fold(page, archived: a['archived'] == true), 'next': null};
      case core.GmRoute.row:
        final c = gm.conversations[conv];
        return c == null ? null : gm.row(c);
      case core.GmRoute.messages:
        return gm.messages(thread!, limit: (a['limit'] as num?)?.toInt() ?? 50);
      case core.GmRoute.empty:
        return const [];
      case core.GmRoute.people:
        final c = gm.conversations[conv];
        return c == null ? const [] : gm.row(c)['people'];
      case core.GmRoute.read:
        await gm.markRead(thread!);
        return null;
      case core.GmRoute.part:
        return gm.part((a['id'] as num).toInt());
      case core.GmRoute.ignore:
        return null;
    }
  }

  /// The phone's answer, or nothing where it is away: Google Messages' conversations are shown either way.
  Future<List<dynamic>> _orNone(Future<List<dynamic>> Function() ask) async {
    try {
      return await ask();
    } on LinkDown {
      return const [];
    }
  }

  Future<dynamic> _phoneCall(String method, Map<String, dynamic> a) async {
    switch (method) {
      // --- the phone's -------------------------------------------------------------------------------------------------
      case 'conversations':
      case 'conversationsPage':
        await _recallList();
        final paged = method == 'conversationsPage';
        final local = paged && a['localOnly'] == true;
        final index = await link.running.pairIndex();
        if (!local && !index.whole) {
          try {
            if (paged) {
              final page = await link.request(method, a) as Map;
              await _remember(page['items'] as List);
              unawaited(_readList(quiet: true).catchError((_) {}));
              return page;
            }
            await _readList(quiet: true);
          } on LinkDown {
            if (!index.loaded) rethrow;
          }
        } else if (!local && !index.current && link.online) {
          unawaited(_readList().catchError((_) {}));
        }
        final filter = paged && !local;
        final rows = jsonDecode(await link.running.pairVisible(filter && a['archived'] == true, filter ? (a['offset'] as num?)?.toInt() ?? 0 : 0)) as List;
        return paged ? {'items': rows, 'next': null} : rows;
      case 'conversation':
        final thread = (a['thread'] as num).toInt();
        await _recallList();
        // Its line in the list is kept current by what the phone says changed (_readOne).
        final kept = await _cached(thread);
        if (kept != null || a['localOnly'] == true) return kept;
        try {
          final c = await link.request('conversation', a);
          if (c is Map) {
            await _remember([c]);
            _saveListSoon();
          }
          return c;
        } on LinkDown {
          return null;
        }
      case 'archivedCount':
        await _recallList();
        final index = await link.running.pairIndex();
        if (index.loaded) return index.archived;
        try {
          return await link.request('archivedCount');
        } on LinkDown {
          return 0;
        }
      case 'messages':
        final thread = (a['thread'] as num).toInt();
        final limit = (a['limit'] as num?)?.toInt() ?? 300;
        _readers[thread] = (_readers[thread] ?? 0) + 1;
        try {
          await _recall(thread);
          if (a['localOnly'] == true) return jsonDecode(await link.running.pairMessages(thread, limit)) as List;
          final plan = await link.running.pairRead(thread: thread, limit: limit, local: false);
          if (plan.wait) {
            await _read(thread, limit: limit, quiet: true);
          } else if (plan.limit != 0 && link.online) {
            unawaited(_read(thread));
          }
          return jsonDecode(await link.running.pairMessages(thread, null)) as List;
        } finally {
          if (_readers[thread] == 1) {
            _readers.remove(thread);
          } else {
            _readers[thread] = _readers[thread]! - 1;
          }
          _trimMessages();
        }
      case 'people':
        await _recallList();
        final people = (await _cached((a['thread'] as num).toInt()))?['people'];
        if (people != null) return people;
        try {
          return await link.request('people', a);
        } on LinkDown {
          return const [];
        }
      case 'send':
        return ((a['attachments'] as List?)?.isNotEmpty ?? false) ? _sendPictures(a) : _send(a);

      // --- what the message field has: the Mac chooses, records and holds; the phone sends. What is sent is
      // handed over in pieces first ([_handOver]).
      case 'pickImages':
        return MacPlatform.pickPictures();
      // A Telegram chat's + and a file it was sent (lib/ui/inbox/inbox_ui.dart): chosen and opened on the computer itself,
      // which runs its own Telegram.
      // Any file, not only pictures: the Mac's Open panel for every kind (lib/files/file_platform.dart), which a Files
      // space chooses with too.
      case 'pickFiles':
        return FilePlatform.pickPaths(most: 10);
      case 'openFile':
        // Never a program, whoever asks (FilePlatform.open).
        await FilePlatform.open('${a['path']}', '${a['name'] ?? a['path']}');
        return null;
      case 'sendSticker':
        final sticker = a['picture'] as Uint8List;
        final sent = (await link.request('sendSticker', {'key': _name(), 'addresses': a['addresses'], 'name': a['name'], 'upload': await _handOver(sticker)})) as Map;
        return _went(sent);
      case 'voiceStart':
        // For a text, how long one may run is the phone's carrier's to say, and the recorder stops itself there; for a
        // file (a network's chat, a space, a friend: GMFB-32) no carrier holds it and the phone isn't asked.
        final limit = a['file'] == true ? null : (await link.request('voiceLimit')) as Map;
        return DeskVoice.start(carrier: limit);
      case 'voiceLevel':
        return DeskVoice.level();
      case 'voiceCancel':
        await DeskVoice.cancel();
        return null;
      // Kept as a file here, for a network's chat or a space to send (GMFB-32), as the phone's own voiceFinish does.
      case 'voiceFinish':
        return DeskVoice.finish();
      case 'voiceSend':
        final sound = await DeskVoice.stopBytes();
        final sent = (await link.request('sendVoice', {'key': _name(), 'addresses': a['addresses'], 'name': 'voice.m4a', 'upload': await _handOver(sound)})) as Map;
        return {'thread': _went(sent), 'millis': 0};
      case 'voicePlay':
        final part = (a['part'] as num).toInt();
        final sound = await _video(part);
        if (sound == null) throw const LinkDown('Your phone isn\'t reachable, and the voice message is on it. Try again when it is back.');
        final why = await MacPlatform.voicePlay(part, sound);
        if (why != null) throw PhoneError('Couldn\'t play it: $why.');
        return null;
      case 'voicePause':
        await MacPlatform.voicePause();
        return null;
      case 'voiceStop':
        await MacPlatform.voiceHalt();
        return null;
      case 'voiceLength':
        final sound = await _video((a['part'] as num).toInt());
        return sound == null ? 0 : await MacPlatform.voiceLength(sound);

      // --- what the phone's screens do to what is kept, done through the phone (android DeskCalls) ----------------
      case 'deleteMessage' || 'editMessage' || 'setBlocked' || 'e2eOff' || 'e2eVerify' || 'e2ePlainSeen':
        await link.request(method, a);
        _reread();
        return null;
      case 'deleteThread':
        await link.request('deleteThreads', {'threads': [a['thread']]});
        _reread();
        return null;
      case 'deleteThreads' || 'resendMms' || 'e2eOffer':
        final done = await link.request(method, a);
        _reread();
        return done;
      case 'markRead':
        final thread = (a['thread'] as num).toInt();
        await _texts;
        final mark = await link.running.pairMarkHere(thread);
        if (mark.changed) _saveListSoon();
        try {
          await link.request('markRead', {'thread': thread});
          _saveReadWaiting(await link.running.pairReceipted(thread));
        } on LinkDown {
          _saveReadWaiting(mark.record);
        }
        if (mark.changed) Sms.instance.changes.add(-1);
        return null;
      case 'threadFor':
      case 'searchContacts':
        return link.request(method, a);
      case 'contact':
        try {
          return await link.request('contact', a);
        } on LinkDown {
          return {'address': a['address']};
        }
      case 'photo':
        // A picture chosen on this Mac for a message not yet sent (its path, where the phone's is an address of
        // Android's): drawn from where it is. With `head`, no more than that many of its first bytes (Sms.partToDraw).
        if ('${a['uri']}'.startsWith('/')) {
          try {
            final file = File('${a['uri']}');
            if (await file.length() > mostBytes) return null;
            final head = (a['head'] as num?)?.toInt();
            return head == null ? await file.readAsBytes() : Uint8List.fromList(await file.openRead(0, head).expand((b) => b).toList());
          } catch (_) {
            return null;
          }
        }
        try {
          final data = await link.request('photo', a);
          return data is String ? base64.decode(data) : null;
        } catch (_) {
          return null;
        }
      case 'part':
        return _part((a['id'] as num).toInt());
      // A video (lib/ui/calls/video.dart): its bytes are the phone's, brought over as a picture's are; the Mac makes the
      // picture of where it starts (macos/Runner/DeskVideo.swift), and the app's own player plays it from a file
      // (lib/ui/calls/video_screen.dart).
      case 'videoPreview':
        final id = (a['part'] as num).toInt();
        final bytes = await _video(id);
        if (bytes == null) return null;
        final preview = await MacPlatform.videoPreview(id, bytes, '${a['ending'] ?? 'mp4'}');
        // How large its file is: the Mac holds it, having fetched it.
        return preview is Map ? {...preview, 'bytes': bytes.length} : preview;
      case 'videoFile':
        final id = (a['part'] as num).toInt();
        final bytes = await _video(id);
        if (bytes == null) return null;
        return videoCopy(id, bytes, '${a['ending'] ?? 'mp4'}');
      case 'threadFlag':
      case 'threadName':
      case 'archive':
        await link.request(method, a);
        return null;
      case 'draft':
        final thread = (a['thread'] as num).toInt();
        try {
          return await link.request('draft', a);
        } on LinkDown {
          await _texts;
          return link.running.pairDraft(thread, null);
        }
      case 'setDraft':
        final thread = (a['thread'] as num).toInt();
        await _texts;
        await link.running.pairDraft(thread, '${a['text'] ?? ''}');
        try {
          await link.request('setDraft', a);
        } catch (_) {}
        return null;
      case 'e2e':
        try {
          return await link.request('e2e', a);
        } catch (_) {
          return {'address': a['address'], 'state': 'none'};
        }

      // --- the Mac's own -----------------------------------------------------------------------------------------------
      case 'openLink':
        // A link pressed in a message opens in this computer's own browser: only a web address, handed over alone
        // (MacPlatform.openLink).
        return MacPlatform.openLink('${a['url'] ?? ''}');
      case 'prefs':
        return Map<String, String>.of(_prefs);
      case 'setPref':
        final key = '${a['key']}';
        _prefs[key] = '${a['value']}';
        await store.savePrefs(_prefs, changedKey: key);
        return null;
      case 'status':
        return {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true};
      // The app's own updates (updates.dart), told to the phone's screens in the phone's words, so the banner and
      // the Settings a phone has are the ones a computer has.
      case 'update':
        return updateState();
      case 'updateCheck':
        final u = _updates;
        if (u == null) return null;
        if (a['install'] == true && u.phase == MacUpdatePhase.ready) {
          await u.restart();
        } else {
          _looked = DateTime.now();
          unawaited(u.check());
        }
        return null;
      case 'updateInstall':
        await _updates?.restart();
        return null;
      case 'updatePage' || 'updateBackground':
        // As a page opens: a look, no oftener than every five minutes (the phone's Updater.pageCheck).
        final u = _updates;
        if (u != null && DateTime.now().difference(_looked) >= const Duration(minutes: 5)) {
          _looked = DateTime.now();
          unawaited(u.check());
        }
        return null;
      case 'arriving':
        return <String, dynamic>{};
      case 'perfOn' || 'keyboardHere' || 'ghostPeers' || 'deskUnrestricted':
        return false;
      case 'deskList':
        return const [];
      case 'deskState':
        return {'phase': 'none'};
      case 'setOpenThread':
        _openThread = (a['thread'] as num?)?.toInt();
        _trimMessages();
        return null;
      case 'openRequest' || 'systemPalette' || 'e2eMine' || 'setAutoUpdate':
        return null;
      default:
        final service = core.pairService(method, _caps.toList());
        if (service == null) throw const PhoneError('That is done on the phone.');
        if (service.disabled) {
          if (service.unsupported case final answer?) return jsonDecode(answer);
          throw PhoneError(switch (method) {
            'telegram' => 'Update Uplink on your phone to sign in to Telegram through it.',
            'rcs' => 'Update Uplink on your phone to see its RCS here.',
            'voice' => 'Update Uplink on your phone to see its spaces here.',
            'handover' => 'Update Uplink on your phone to have friends on this computer.',
            'buddies' => 'Update Uplink on your phone to add friends from here.',
            'me' => 'Update Uplink on your phone to verify your number from here.',
            _ => 'That is done on the phone.',
          });
        }
        final args = service.operation == null ? (method == 'ownNumber' ? null : a) : {'what': {...a, 'op': service.operation}};
        try {
          return await link.request(service.method, args, Duration(seconds: service.timeout));
        } on LinkDown {
          if (service.offline case final answer?) return jsonDecode(answer);
          rethrow;
        } catch (_) {
          if (service.failed case final answer?) return jsonDecode(answer);
          rethrow;
        }
    }
  }

  Future<void> _remember(List<dynamic> items) async {
    final gen = _cacheGen;
    await _texts;
    if (gen == _cacheGen) await link.running.pairList(jsonEncode(items), false);
  }

  void _saveReadWaiting(String record) {
    if ((_prefs['read_waiting'] ?? '{}') == record) return;
    _prefs['read_waiting'] = record;
    unawaited(store.savePrefs(_prefs).catchError((_) {}));
  }

  Future<void> _flushRead() async {
    await _texts;
    for (final id in await link.running.pairReadDebts()) {
      try {
        final c = await link.request('conversation', {'thread': id});
        if (c is Map && await link.running.pairOweRead(id, jsonEncode(c))) await link.request('markRead', {'thread': id});
      } on LinkDown {
        break;
      } on PhoneError {
        // The phone can no longer apply this receipt.
      }
      _saveReadWaiting(await link.running.pairReceipted(id));
    }
  }

  Future<Map<String, dynamic>?> _cached(int thread) async {
    await _texts;
    final row = await link.running.pairCached(thread);
    return row == null ? null : jsonDecode(row) as Map<String, dynamic>;
  }

  /// The last few videos brought over, so the one a picture was just made of is not fetched again to be played.
  final _videos = <int, Uint8List>{};

  /// A video's bytes, from the last four held or fetched from the phone; null where they cannot be had.
  Future<Uint8List?> _video(int id) async {
    final had = _videos.remove(id);
    final bytes = had ?? await _part(id);
    if (bytes == null || bytes.isEmpty) return null;
    _videos[id] = bytes;
    for (final gone in core.pairVideoEvict(_videos.keys.toList())) {
      _videos.remove(gone);
    }
    return bytes;
  }

  /// The phone's video [bytes] as a file for the player, in the folder the Mac's DeskVideo.swift sweeps as the app
  /// opens and quits (`ghost-messaging-video/<this run's pid>`), in the account's own temporary folder (the Mac's
  /// per-user TMPDIR, Windows' %TEMP%), which no other account can read. The player removes it
  /// once its screen has gone (VideoScreen.dropFile), so nothing of a conversation stays on the computer's disk.
  static Future<String?> videoCopy(int id, Uint8List bytes, String ending, {Directory? under}) async {
    try {
      final folder = Directory('${(under ?? Directory.systemTemp).path}/ghost-messaging-video/$pid');
      await folder.create(recursive: true);
      final name = core.pairVideoCopy(id: id, time: DateTime.now().microsecondsSinceEpoch, ending: ending);
      final file = File('${folder.path}/$name');
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// A picture's or video's bytes from the phone, a piece at a time, each a frame's worth at most: two at once at
  /// most, the rest waiting their turn, since every piece asked of a
  /// phone that answers on two threads waited behind all the others and a conversation of pictures ran past the 20
  /// seconds a request is given; and a piece the link drops or is slow with is asked again twice before the picture is
  /// given up.
  Future<Uint8List?> _part(int id) async {
    while (!core.pairPartFree(_partsGoing)) {
      final turn = Completer<void>();
      _partsWaiting.add(turn);
      await turn.future;
    }
    _partsGoing++;
    try {
      final whole = BytesBuilder(copy: false);
      // Establish the length first. Use at most two outstanding reads
      // per file and assemble by requested offset, never completion order.
      Future<core.PairPiece?> readAt(int offset) async {
        for (var attempt = 0;; attempt++) {
          try {
            final got = await link.request('part', {'id': id, 'offset': offset, if (!readsHeic()) 'jpeg': true}, const Duration(seconds: 40));
            if (got is! Map) return null;
            final piece = await core.pairPartBytes((got['total'] as num).toInt(), got['data'] as String);
            if (piece != null) return piece;
          } on LinkDown {
            return null;
          } catch (_) {
            // The core bounds attempts for a failed or malformed part.
          }
          if (!core.pairPartRetry(attempt)) return null;
        }
      }

      int? total;
      var first = 0;
      var offsets = [0];
      while (offsets.isNotEmpty) {
        final window = offsets.length > 1;
        if (window) _partsGoing++;
        final List<core.PairPiece?> parts;
        try {
          parts = await Future.wait(offsets.map(readAt));
        } finally {
          if (window) _releasePart();
        }
        for (final part in parts) {
          if (part == null || !core.pairPartValid(offset: whole.length, total: total, returned: part.total, length: part.bytes.length, window: window)) return null;
          if (total == null) first = part.bytes.length;
          total = part.total;
          whole.add(part.bytes);
        }
        offsets = core.pairPartOffsets(have: whole.length, total: total!, first: first, window: _caps.contains('putWindow'), active: _partsGoing, queued: _partsWaiting.isNotEmpty);
      }
      return whole.takeBytes();
    } catch (_) {
      return null;
    } finally {
      _releasePart();
    }
  }

  void _releasePart() {
    _partsGoing--;
    if (_partsWaiting.isNotEmpty) _partsWaiting.removeAt(0).complete();
  }

  /// Maximum outstanding piece requests across all pictures.
  int _partsGoing = 0;
  final List<Completer<void>> _partsWaiting = [];

  /// A name for something sent, so the phone sends it once however many times it is asked.
  String _name() => NetCrypto.hex(NetCrypto.randomBytes(12));

  /// Hands [bytes] over under one upload ID. A phone advertising putWindow
  /// can process two pieces at a time after accepting the first.
  Future<String> _handOver(Uint8List bytes) async {
    final id = NetCrypto.hex(NetCrypto.randomBytes(8));
    var have = 0;
    while (true) {
      final batch = core.pairUploadBatch(total: bytes.length, have: have, window: _caps.contains('putWindow'));
      if (batch == null) {
        if (bytes.isEmpty) throw const PhoneError('There is nothing in that to send');
        throw PhoneError('That is too large to send (${mostBytes ~/ (1024 * 1024)} MB at most)');
      }
      if (batch.ranges.isEmpty) return id;
      final replies = await Future.wait(batch.ranges.map((range) async {
        final request = await core.pairUploadArgs(
          upload: id, offset: range.start, total: bytes.length, window: batch.window,
          bytes: Uint8List.sublistView(bytes, range.start, range.end),
        );
        return jsonEncode(await link.request('put', jsonDecode(request) as Map<String, dynamic>));
      }));
      final next = core.pairUploaded(batch, replies);
      if (next == null) throw const PhoneError('The phone did not receive the whole file');
      have = next;
    }
  }

  static const mostBytes = 12 * 1024 * 1024;

  /// Where what was sent went: read again, since it is in the conversation now.
  int _went(Map sent) {
    final thread = (sent['thread'] as num).toInt();
    // Its next reading waits for the phone: what was sent is to be seen as the phone has it.
    unawaited(link.running.pairEdited(thread));
    Sms.instance.changes.add(thread);
    return thread;
  }

  /// Something the phone keeps was changed from here: what was read is read again.
  void _reread() {
    // Nothing kept is taken for current, and each conversation's next reading waits for the phone, so what was
    // deleted or changed from here is not shown again from what is kept.
    unawaited(link.running.pairEdited(null));
    Sms.instance.changes.add(-1);
  }

  /// What a picture's file is, by its name's ending; null for what is not one the phone can make ready.
  static String? pictureType(String name) => core.pairPicture(name);

  /// Pictures chosen on the Mac ([a]'s `attachments` are their paths), handed to the phone and sent as it sends its
  /// own: made to fit the carrier there, with the words beside them.
  Future<int> _sendPictures(Map<String, dynamic> a) async {
    final files = <Map<String, String>>[];
    for (final path in (a['attachments'] as List)) {
      final name = '$path'.split('/').last;
      final type = pictureType(name);
      if (type == null) throw PhoneError('$name isn\'t a picture. Only pictures can be sent from here for now.');
      final Uint8List bytes;
      try {
        bytes = await File('$path').readAsBytes();
      } catch (_) {
        throw PhoneError('$name couldn\'t be read.');
      }
      files.add({'upload': await _handOver(bytes), 'name': name, 'type': type});
    }
    final sent = (await link.request('sendPictures', {'key': _name(), 'addresses': a['addresses'], 'body': '${a['body'] ?? ''}', 'files': files})) as Map;
    return _went(sent);
  }

  /// Sends a text through the phone; answers the conversation it went into. With the phone away it is kept among
  /// those waiting, where the conversation is one already known.
  Future<int> _send(Map<String, dynamic> a) async {
    final addresses = [for (final x in (a['addresses'] as List? ?? const [])) '$x'];
    final body = '${a['body'] ?? ''}';
    final key = _name();
    try {
      final r = (await link.request('send', {'key': key, 'addresses': addresses, 'body': body, 'thread': ?a['thread']})) as Map;
      return (r['thread'] as num).toInt();
    } on LinkDown {
      // The phone could not be reached (or went before it answered): the text waits here, under the same name, so
      // the phone sends it once however many times it is asked.
      await _texts;
      final thread = await link.running.pairQueue(key: key, addresses: addresses, body: body);
      if (thread == null) throw const LinkDown('Your phone isn\'t reachable, and this would start a new conversation. Try again when it is back.');
      _waiting = await link.running.pairWaitCount();
      Sms.instance.changes.add(thread);
      return thread;
    }
  }

  /// The phone is back: what waited goes, oldest first.
  Future<void> _flush() async {
    if (_flushing) return;
    _flushing = true;
    try {
      await _texts;
      var item = await link.running.pairFlush(null, false);
      while (item != null) {
        final send = jsonDecode(item) as Map<String, dynamic>;
        final key = send['key'] as String, thread = send['thread'] as int;
        var failed = false;
        try {
          await link.request('send', send);
        } on LinkDown {
          return;
        } on PhoneError {
          failed = true;
        }
        item = await link.running.pairFlush(key, failed);
        _waiting = await link.running.pairWaitCount();
        Sms.instance.changes.add(thread);
      }
    } finally {
      _flushing = false;
    }
  }
}
