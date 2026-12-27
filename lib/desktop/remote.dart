import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:meta/meta.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;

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
  late Future<core.PairEpoch> _texts = link.running.pairMirrorStart(_prefs['read_waiting'] ?? '{}');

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
    String? reply;
    try {
      reply = jsonEncode(await link.request('caps'));
    } on LinkDown {
      reply = null;
    } catch (_) {
      reply = 'null';
    }
    final change = core.pairCapabilityChange(_caps.toList(), reply);
    if (change == null) return;
    for (final effect in change.effects) {
      switch (effect) {
        case core.PairCapabilityEffect.assign: _caps = change.caps.toSet();
        case core.PairCapabilityEffect.refresh: ShownStore.instance.askAll();
        case core.PairCapabilityEffect.notify: Sms.instance.changes.add(-1);
      }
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
    return jsonDecode(core.pairUpdateSnapshot((
      app: link.app, installed: u?.installed?.version, phase: u?.phase.name, progress: u?.progress,
      available: u?.release?.version, error: u?.problem, source: u?.feed.host,
    ))) as Map<String, dynamic>;
  }

  // The core owns the mirror. Only active requests, disk handles and a diagnostic
  // snapshot of resident ids remain here.
  static final _defaults = core.pairDeskDefaults();
  static const residentThreads = 2 * ahead;
  final _resident = <int>{};

  @visibleForTesting
  Set<int> get residentForTest => _resident.toSet();

  void _trimMessages() => unawaited(_trim());

  Future<void> _trim({Future<core.PairEpoch>? mirror, int? release, core.PairCacheStamp? saved}) async {
    final current = mirror ?? _texts;
    final gone = await link.running.pairMirrorTrim(
      epoch: await current, release: release, saved: saved,
      pending: _reading.keys.toList(), constrained: MemoryPolicy.constrained.value,
    );
    if (identical(current, _texts)) _resident.removeAll(gone);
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
  Future<core.PairEpoch>? _fetchingAhead;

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
    final mirror = _texts;
    final next = (_reading[thread] ?? Future<void>.value()).catchError((_) {}).then((_) => _readNow(mirror, thread, limit: limit, quiet: quiet));
    _reading[thread] = next;
    return next.whenComplete(() {
      if (identical(_reading[thread], next)) _reading.remove(thread);
      _trimMessages();
    });
  }

  /// The reading itself, behind [_read]'s queue. A conversation read whole before, and long enough, is asked only
  /// for its newest [window], joined to what is kept ([merged]); otherwise for as many as are wanted.
  Future<void> _readNow(Future<core.PairEpoch> mirror, int thread, {int? limit, required bool quiet}) async {
    var job = await link.running.pairMirrorFetch(epoch: await mirror, thread: thread, limit: limit ?? 0, quiet: quiet);
    try {
      while (job != null && identical(mirror, _texts)) {
        final items = await link.request('messages', {'thread': thread, 'limit': job.read.limit}) as List;
        final next = await link.running.pairMirrorFetched(job, jsonEncode(items));
        if (next == null || !identical(mirror, _texts)) return;
        job = next.retry;
        if (job != null) continue;
        _resident.add(thread);
        if (next.record case final record?) {
          final stamp = (thread: thread, revision: next.revision);
          unawaited(cache.saveRecord(thread, record, onSaved: () => _trim(mirror: mirror, saved: stamp)));
        }
        if (next.notify) Sms.instance.changes.add(thread);
      }
    } on LinkDown {
      return;
    } on PhoneError {
      return;
    }
  }

  Future<bool> _recall(int thread, {Future<core.PairEpoch>? opening}) async {
    final mirror = opening ?? _texts;
    final epoch = await mirror;
    final hit = await link.running.pairMirrorResident(epoch: epoch, thread: thread, opening: opening != null);
    if (hit != false) return hit ?? false;
    final kept = await cache.messages(thread);
    if (kept == null) return false;
    final restored = await link.running.pairMirrorRecall(
      epoch: epoch, thread: thread, kept: (items: jsonEncode(kept.items), limit: kept.limit, ended: kept.ended),
    );
    if (!restored || !identical(mirror, _texts)) return false;
    _resident.add(thread);
    await _trim(mirror: mirror);
    return true;
  }

  Future<void> _recallList() => _listDisk ??= _recallListNow();

  Future<void> _recallListNow() async {
    final mirror = _texts;
    final kept = await cache.conversations();
    if (kept != null) await link.running.pairMirrorList(epoch: await mirror, items: jsonEncode(kept), disk: true);
  }

  void _saveListSoon() {
    final mirror = _texts;
    _listSaving?.cancel();
    _listSaving = Timer(Duration(milliseconds: pairTimers.saveList), () async {
      final record = await link.running.pairKeepList();
      if (identical(mirror, _texts) && record != null) await cache.saveRecord(null, record);
    });
  }

  /// Reads every conversation from the phone, a lot at a time, in place of the list kept. One that is gone from the
  /// phone is gone from here, with its messages. Throws [LinkDown] where the phone is away.
  Future<void> _readList({bool quiet = false}) {
    final mirror = _texts;
    return _listReading ??= _readListNow(mirror, quiet).whenComplete(() {
      if (identical(mirror, _texts)) _listReading = null;
    });
  }

  Future<void> _readListNow(Future<core.PairEpoch> mirror, bool quiet) async {
    final epoch = await mirror;
    String? reply;
    while (identical(mirror, _texts)) {
      final page = await link.running.pairMirrorPage(epoch: epoch, reply: reply, quiet: quiet);
      if (page == null || !identical(mirror, _texts)) return;
      if (page.invalid) throw const FormatException('Invalid conversation page');
      if (page.ask case final ask?) {
        reply = jsonEncode(await link.request('conversationsPage', jsonDecode(ask) as Map<String, dynamic>));
        continue;
      }
      for (final id in page.gone) {
        _dropThread(id);
      }
      if (page.save) _saveListSoon();
      if (page.notify) Sms.instance.changes.add(-1);
      unawaited(_fetchAhead());
      return;
    }
  }

  void _heard(Map c) {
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
    final mirror = _texts;
    try {
      final c = await link.request('conversation', {'thread': thread});
      final event = await link.running.pairMirrorChanged(epoch: await mirror, thread: thread, row: c is Map ? jsonEncode(c) : null);
      if (!identical(mirror, _texts)) return;
      switch (event) {
        case core.PairRowEvent.gone: _dropThread(thread);
        case core.PairRowEvent.read: DeskNotices.instance?.read(thread);
        case core.PairRowEvent.notify: _heard(c as Map);
        case core.PairRowEvent.all:
        case core.PairRowEvent.silent: break;
        case null: return;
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
    final mirror = _texts;
    if (identical(_fetchingAhead, mirror)) return;
    _fetchingAhead = mirror;
    try {
      for (final thread in await link.running.pairAhead()) {
        if (!link.online || !identical(mirror, _texts)) return;
        await _recall(thread);
        if (!identical(mirror, _texts)) return;
        await _read(thread);
      }
    } finally {
      if (identical(_fetchingAhead, mirror)) _fetchingAhead = null;
    }
  }

  /// The phone says a conversation changed (or, with -1, that something did): what is new is read behind the
  /// screens, and then they are told, and read what is kept.
  Future<void> _changedOnPhone(int thread) async {
    final target = await link.running.pairRefreshTarget(thread);
    if (target == null) {
      try {
        await _readList(quiet: true);
      } on LinkDown {
        // Away again already: what is kept stands.
      } catch (_) {}
    } else {
      final resident = await _recall(target);
      await Future.wait([
        _readOne(target),
        if (resident) _read(target, quiet: true),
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
  void _forgetKept({bool forget = false}) {
    _texts = _texts.then((_) => link.running.pairMirrorClear(forget));
    _listReading = null;
    _resident.clear();
    _listDisk = Future.value();
    _listSaving?.cancel();
  }

  int _waiting = 0;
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
    _prefs.putIfAbsent('enter_sends', () => _defaults.enterSends);
    _events = link.events.stream.listen((e) {
      if (core.pairChangedThread(e.name, jsonEncode(e.args['thread'])) case final thread?) unawaited(_changedOnPhone(thread));
    });
    if (link.online) unawaited(_askCaps());
    if (!deferMirror) await _texts;
    _connected = link.connected.stream.listen((_) async {
      final mirror = _texts;
      for (final step in core.pairReconnect()) {
        switch (step) {
          case core.PairReconnect.capabilities:
            await _askCaps();
          case core.PairReconnect.sends:
          case core.PairReconnect.reads:
            await _flush(step, (await mirror).phone);
          case core.PairReconnect.invalidate:
            await link.running.pairStale(null);
          case core.PairReconnect.notify:
            Sms.instance.changes.add(-1);
        }
      }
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
    _forgetKept(forget: true);
    unawaited(cache.clear());
    _prefs.remove('read_waiting');
    _waiting = 0;
    _videos.clear();
  }

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => (await _call(method, (arguments as Map?)?.cast<String, dynamic>() ?? const {})) as T?;

  /// Google Messages on this computer (lib/desktop/gm_web.dart), where it is paired: its conversations are folded
  /// into the list, and what is asked of one of them is answered by it, not the phone.
  Future<dynamic> _call(String method, Map<String, dynamic> a) async {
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
    final plan = core.pairProviderPlan(
      method: method, thread: thread, archived: a['archived'] == true,
      limit: method == 'messages' ? (a['limit'] as num?)?.toInt() : null,
      facts: (
        paired: gm.paired, inactive: gm.inactive, owns: thread != null && gm.owns(thread),
        part: method == 'part' && gm.ownsPart((a['id'] as num).toInt()), direct: direct != null,
        group: gm.conversations[conv]?['group'] == true, cached: cached,
        files: a['attachments'] is List && (a['attachments'] as List).isNotEmpty, selected: a['conv'] as String?,
        offset: (a['offset'] as num?)?.toInt() ?? 0, local: a['localOnly'] == true,
      ),
    );
    if (plan.dismiss case final id?) DeskNotices.instance?.read(id);
    switch (plan.route) {
      case core.GmRoute.phone:
        return _phoneCall(method, a);
      case core.GmRoute.phonePictures:
        return _sendPictures(a);
      case core.GmRoute.groupFiles:
        throw const PhoneError('Send group attachments from your phone.');
      case core.GmRoute.desktopGroup:
        return gm.sendGroup(thread!, a['conv'] as String, a['body'] as String);
      case core.GmRoute.phoneGroup:
        return _went(await link.request(method, _submission(method, _name(), a)) as Map);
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
        final page = await _orNone(() async => (((await _phoneCall(method, {...a, 'limit': plan.limit})) as Map)['items'] as List));
        return {'items': gm.fold(page, archived: plan.archived), 'next': null};
      case core.GmRoute.row:
        final c = gm.conversations[conv];
        return c == null ? null : gm.row(c);
      case core.GmRoute.messages:
        return gm.messages(thread!, limit: plan.limit);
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
        final plan = core.pairListPlan(
          index: await link.running.pairIndex(), method: method, localOnly: a['localOnly'] == true,
          online: link.online, archived: a['archived'] == true, offset: (a['offset'] as num?)?.toInt(),
        );
        try {
          switch (plan.fetch) {
            case core.PairListFetch.page:
              final mirror = _texts;
              final page = await link.request(method, a) as Map;
              await link.running.pairMirrorList(epoch: await mirror, items: jsonEncode(page['items'] as List), disk: false);
              if (identical(mirror, _texts)) unawaited(_readList(quiet: true).catchError((_) {}));
              return page;
            case core.PairListFetch.all:
              await _readList(quiet: true);
            case core.PairListFetch.refresh:
              unawaited(_readList().catchError((_) {}));
            case core.PairListFetch.cache:
              break;
          }
        } on LinkDown {
          if (!plan.loaded) rethrow;
        }
        final rows = jsonDecode(await link.running.pairVisible(plan.archived, plan.offset)) as List;
        return plan.paged ? {'items': rows, 'next': null} : rows;
      case 'conversation' || 'archivedCount' || 'people':
        await _recallList();
        final mirror = _texts;
        final epoch = await mirror;
        final lookup = await link.running.pairLookup(
          method: method, thread: (a['thread'] as num?)?.toInt(), local: a['localOnly'] == true,
        );
        if (lookup.answer case final answer?) return jsonDecode(answer);
        try {
          final response = await link.request(method, lookup.noArgs ? null : a);
          if (lookup.remember && response is Map) {
            await link.running.pairMirrorList(epoch: epoch, items: jsonEncode([response]), disk: false);
            if (identical(mirror, _texts)) _saveListSoon();
          }
          return response;
        } on LinkDown {
          return jsonDecode(lookup.offline);
        }
      case 'messages':
        final thread = (a['thread'] as num).toInt();
        final mirror = _texts;
        try {
          await _recall(thread, opening: mirror);
          if (!identical(mirror, _texts)) return const [];
          final plan = await link.running.pairOpenRead(
            thread: thread, limit: (a['limit'] as num?)?.toInt(), local: a['localOnly'] == true, online: link.online,
          );
          if (plan.waitFor case final limit?) {
            await _read(thread, limit: limit, quiet: true);
          } else if (plan.refresh) {
            unawaited(_read(thread));
          }
          return jsonDecode(await link.running.pairMessages(thread, plan.localLimit)) as List;
        } finally {
          unawaited(_trim(mirror: mirror, release: thread));
        }
      case 'send':
        return _send(a);

      // --- what the message field has: the Mac chooses, records and holds; the phone sends. What is sent is
      // handed over in pieces first ([_handOver]).
      case 'pickImages':
        return MacPlatform.pickPictures();
      // A Telegram chat's + and a file it was sent (lib/ui/inbox/inbox_ui.dart): chosen and opened on the computer itself,
      // which runs its own Telegram.
      // Any file, not only pictures: the Mac's Open panel for every kind (lib/files/file_platform.dart), which a Files
      // space chooses with too.
      case 'pickFiles':
        return FilePlatform.pickPaths(most: _defaults.files);
      case 'openFile':
        // Never a program, whoever asks (FilePlatform.open).
        await FilePlatform.open('${a['path']}', '${a['name'] ?? a['path']}');
        return null;
      case 'sendSticker':
        final sticker = a['picture'] as Uint8List;
        final request = _submission('sendSticker', _name(), a, upload: await _handOver(sticker));
        final sent = await link.request('sendSticker', request) as Map;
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
        final request = _submission('sendVoice', _name(), a, upload: await _handOver(sound));
        final sent = await link.request('sendVoice', request) as Map;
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
      case 'markRead':
        final thread = (a['thread'] as num).toInt();
        await _texts;
        final mark = await link.running.pairMirrorMark(thread);
        if (mark.changed) _saveListSoon();
        await _initial(method, {'thread': thread}, mark: mark);
        if (mark.changed) Sms.instance.changes.add(-1);
        return null;
      case 'contact':
      case 'e2e':
        return _initial(method, a);
      case 'photo':
        // A picture chosen on this Mac for a message not yet sent (its path, where the phone's is an address of
        // Android's): drawn from where it is. With `head`, no more than that many of its first bytes (Sms.partToDraw).
        final path = '${a['uri']}';
        if (core.pairLocalPhoto(path, null)) {
          try {
            final file = File(path);
            if (!core.pairLocalPhoto(path, await file.length())) return null;
            final head = (a['head'] as num?)?.toInt();
            return head == null ? await file.readAsBytes() : Uint8List.fromList(await file.openRead(0, head).expand((b) => b).toList());
          } catch (_) {
            return null;
          }
        }
        try {
          final data = await _initial(method, a);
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
      case 'draft':
        return _initial(method, a, draft: (a['thread'] as num).toInt());
      case 'setDraft':
        final thread = (a['thread'] as num).toInt();
        await _texts;
        await link.running.pairDraft(thread, '${a['text'] ?? ''}');
        await _initial(method, a);
        return null;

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
      // The app's own updates (updates.dart), told to the phone's screens in the phone's words, so the banner and
      // the Settings a phone has are the ones a computer has.
      case 'update':
        return updateState();
      case 'updateCheck' || 'updateInstall' || 'updatePage' || 'updateBackground':
        final u = _updates;
        if (u == null) return null;
        final now = DateTime.now();
        switch (core.pairUpdateTask(
          method: method, phase: u.phase.name, install: a['install'] == true, elapsedMicros: now.difference(_looked).inMicroseconds,
        )) {
          case core.PairUpdateTask.skip: return null;
          case core.PairUpdateTask.restart: await u.restart();
          case core.PairUpdateTask.check:
            _looked = now;
            unawaited(u.check());
        }
        return null;
      case 'setOpenThread':
        await _texts;
        await link.running.pairMirrorFocus((a['thread'] as num?)?.toInt());
        _trimMessages();
        return null;
      default:
        if (core.pairDesktopAnswer(method) case final answer?) return jsonDecode(answer);
        final service = core.pairPhoneCall(method: method, caps: _caps.toList(), args: jsonEncode(a));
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
        final args = service.args == null ? null : jsonDecode(service.args!) as Map<String, dynamic>;
        try {
          final reply = await link.request(service.method, args, Duration(seconds: service.timeout));
          if (service.refresh) _reread();
          return service.answer ? reply : null;
        } on LinkDown {
          if (service.offline case final answer?) return jsonDecode(answer);
          rethrow;
        } catch (_) {
          if (service.failed case final answer?) return jsonDecode(answer);
          rethrow;
        }
    }
  }

  void _saveReadWaiting(String? record) {
    if (record == null || !core.pairSaveReads(_prefs['read_waiting'], record)) return;
    _prefs['read_waiting'] = record;
    unawaited(store.savePrefs(_prefs).catchError((_) {}));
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
    while (true) {
      final slot = core.pairPartSlot(active: _partsGoing, queued: _partsWaiting.length, release: false);
      _partsGoing = slot.active;
      if (!slot.wait) break;
      final turn = Completer<void>();
      _partsWaiting.add(turn);
      await turn.future;
    }
    try {
      final whole = BytesBuilder(copy: false);
      // Establish the length first. Use at most two outstanding reads
      // per file and assemble by requested offset, never completion order.
      Future<core.PairPiece?> readAt(int offset) async {
        for (var attempt = 0;; attempt++) {
          final ask = core.pairPartRead(attempt, readsHeic());
          if (ask == null) return null;
          try {
            final got = await link.request('part', {'id': id, 'offset': offset, if (ask.jpeg) 'jpeg': true}, Duration(seconds: ask.timeout));
            if (got is! Map) return null;
            final piece = await core.pairPartBytes((got['total'] as num).toInt(), got['data'] as String);
            if (piece != null) return piece;
          } catch (error) {
            if (!core.pairPartAgain(attempt, error is LinkDown)) return null;
          }
        }
      }

      var plan = core.pairDownload();
      while (plan.offsets.isNotEmpty) {
        if (plan.window) _partsGoing++;
        final List<core.PairPiece?> parts;
        try {
          parts = await Future.wait(plan.offsets.map(readAt));
        } finally {
          if (plan.window) _releasePart();
        }
        final next = core.pairReceived(
          previous: plan, parts: [for (final p in parts.nonNulls) (total: p.total, length: p.bytes.length)],
          window: _caps.contains('putWindow'), active: _partsGoing, queued: _partsWaiting.isNotEmpty,
        );
        if (next == null) return null;
        for (final part in parts.nonNulls) {
          whole.add(part.bytes);
        }
        plan = next;
      }
      return whole.takeBytes();
    } catch (_) {
      return null;
    } finally {
      _releasePart();
    }
  }

  void _releasePart() {
    final slot = core.pairPartSlot(active: _partsGoing, queued: _partsWaiting.length, release: true);
    _partsGoing = slot.active;
    if (slot.wake case final index?) _partsWaiting.removeAt(index).complete();
  }

  /// Maximum outstanding piece requests across all pictures.
  int _partsGoing = 0;
  final List<Completer<void>> _partsWaiting = [];

  /// A name for something sent, so the phone sends it once however many times it is asked.
  String _name() => core.pairTransferId(false);

  /// Hands [bytes] over under one upload ID. A phone advertising putWindow
  /// can process two pieces at a time after accepting the first.
  Future<String> _handOver(Uint8List bytes) async {
    final id = core.pairTransferId(true);
    core.PairBatch? previous;
    var answers = <String>[];
    while (true) {
      final plan = core.pairUploadPlan(total: bytes.length, window: _caps.contains('putWindow'), previous: previous, replies: answers);
      switch (plan.issue) {
        case core.PairUploadIssue.empty: throw const PhoneError('There is nothing in that to send');
        case core.PairUploadIssue.large: throw PhoneError('That is too large to send (${mostBytes ~/ (1024 * 1024)} MB at most)');
        case core.PairUploadIssue.incomplete: throw const PhoneError('The phone did not receive the whole file');
        case null: break;
      }
      final batch = plan.batch;
      if (batch == null) return id;
      answers = await Future.wait(batch.ranges.map((range) async {
        final request = await core.pairUploadArgs(
          upload: id, offset: range.start, total: bytes.length, window: batch.window,
          bytes: Uint8List.sublistView(bytes, range.start, range.end),
        );
        return jsonEncode(await link.request('put', jsonDecode(request) as Map<String, dynamic>));
      }));
      previous = batch;
    }
  }

  static int get mostBytes => _defaults.uploadBytes;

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

  Map<String, dynamic> _submission(String method, String key, Map<String, dynamic> a, {String? upload, List<core.PairSentFile> files = const []}) {
    // A group send already has its wire fields. Other sends can also
    // contain local bytes or file paths that must stay on the computer.
    final fields = jsonEncode(method == 'sendGmGroup' ? a : {
      'addresses': a['addresses'], 'body': a['body'], 'thread': a['thread'], 'name': a['name'],
    });
    final request = core.pairSubmission(method: method, key: key, fields: fields, upload: upload, files: files);
    return jsonDecode(request!) as Map<String, dynamic>;
  }

  /// Pictures chosen on the Mac ([a]'s `attachments` are their paths), handed to the phone and sent as it sends its
  /// own: made to fit the carrier there, with the words beside them.
  Future<int> _sendPictures(Map<String, dynamic> a) async {
    final files = <core.PairSentFile>[];
    for (final path in (a['attachments'] as List)) {
      final picture = core.pairPictureFile('$path');
      final name = picture.name, type = picture.mime;
      if (type == null) throw PhoneError('$name isn\'t a picture. Only pictures can be sent from here for now.');
      final Uint8List bytes;
      try {
        bytes = await File('$path').readAsBytes();
      } catch (_) {
        throw PhoneError('$name couldn\'t be read.');
      }
      files.add((upload: await _handOver(bytes), name: name, mime: type));
    }
    final sent = await link.request('sendPictures', _submission('sendPictures', _name(), a, files: files)) as Map;
    return _went(sent);
  }

  /// Sends a text through the phone; answers the conversation it went into. With the phone away it is kept among
  /// those waiting, where the conversation is one already known.
  Future<int> _send(Map<String, dynamic> a) async {
    final response = await _initial('send', _submission('send', _name(), a), send: _texts) as Map;
    return (response['thread'] as num).toInt();
  }

  /// The original call and a replay have different failure semantics.
  /// The host keeps transport errors intact when the core requests propagation.
  Future<dynamic> _initial(String method, Map<String, dynamic> args, {core.PairReadTicket? mark, int? draft, Future<core.PairEpoch>? send}) async {
    try {
      final response = await link.request(method, args);
      if (mark != null) _saveReadWaiting(await link.running.pairMirrorSettle(mark, true));
      return response;
    } catch (error) {
      final plan = core.pairInitialError(method, error is LinkDown);
      switch (plan.action) {
        case core.PairInitialAction.propagate:
          if (mark != null) _saveReadWaiting(await link.running.pairMirrorRefused(mark));
          rethrow;
        case core.PairInitialAction.keepRead:
          _saveReadWaiting(await link.running.pairMirrorSettle(mark!, false));
          return null;
        case core.PairInitialAction.localDraft:
          await _texts;
          return link.running.pairDraft(draft!, null);
        case core.PairInitialAction.address:
          return {'address': args['address'], 'state': ?plan.state};
        case core.PairInitialAction.empty:
          return null;
        case core.PairInitialAction.queue:
          final queued = await link.running.pairMirrorQueue(
            phone: (await send!).phone,
            key: args['key'] as String, addresses: (args['addresses'] as List).cast<String>(), body: args['body'] as String,
          );
          if (queued == null) throw const LinkDown("Your phone isn't reachable, and this would start a new conversation. Try again when it is back.");
          _waiting = queued.waiting;
          Sms.instance.changes.add(queued.thread);
          return {'thread': queued.thread};
      }
    }
  }

  /// The core owns the replay cursor, including the conversation probe
  /// before a read receipt. Only the active phone can advance its cursor.
  Future<void> _flush(core.PairReconnect phase, int phone) async {
    var job = await link.running.pairReplayBegin(phase, phone);
    while (job != null) {
      var status = core.PairReplayStatus.accepted;
      String? row;
      try {
        final reply = await link.request(job.method, jsonDecode(job.args) as Map<String, dynamic>);
        if (job.inspect && reply is Map) row = jsonEncode(reply);
      } catch (error) {
        final failure = core.pairReplayError(phase: phase, offline: error is LinkDown, refused: error is PhoneError);
        if (failure == null) {
          await link.running.pairReplayAbort(job.token);
          rethrow;
        }
        status = failure;
      }
      final next = await link.running.pairReplayNext(token: job.token, status: status, row: row);
      if (next == null) return;
      _waiting = next.waiting;
      if (next.changed case final thread?) Sms.instance.changes.add(thread);
      _saveReadWaiting(next.save);
      job = next.next;
    }
  }
}
