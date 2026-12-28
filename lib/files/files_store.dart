import '../app/app_seen.dart';
import '../app_core.dart';
import 'video_frame.dart';
import '../circles/circles.dart' show Circles, CirclePerm;
import '../circles/circle_keys.dart' show CircleKeys;
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../platform_info.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../app/change_signal.dart';
import '../desktop/profile.dart' show DeskProfile;
import '../inbox/kept_writer.dart';
import '../me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/file_seal.dart';
import '../net/hub_carrier.dart' show NetSigner, RoomEvent;
import '../net/net.dart' show Net;
import '../net/p2p/node.dart' show P2pStream;
import '../net/p2p/p2p.dart' show DirectFileLinks, DirectNode;
import '../net/official_relays.dart' show sharedHubHere;
import '../voice/channels.dart';
import '../voice/roles.dart';
import 'chat_uploads.dart' show ChatUploads, OutgoingFile;
import '../voice/voice.dart';
import 'file_digest.dart';
import 'file_cache_manager.dart';
import 'drive.dart';
import 'file_kinds.dart';
import 'file_sink.dart';
import 'file_source.dart';
import 'file_stream.dart';
import 'files_api.dart';
import 'files_http.dart';
import 'files_model.dart';
import 'kept_log.dart';
import 'received_file.dart' show markFromInternet;
import '../analytics/analytics.dart';

export 'file_digest.dart' show shaOfFile;
export 'file_kinds.dart';
export 'file_stream.dart' show FileStream, StreamedMedia;
export 'files_api.dart' show FilesError, FilesInfo, FilesPart;
export 'files_model.dart';
export 'file_source.dart' show FileSource, BytesSource;
export 'file_sink.dart' show HeldFiles;

part 'uploads_host.dart';
part 'downloads_host.dart';
part 'direct_files.dart';

/// A Files space's files on this device: the list each space's log makes, files going up and coming down with their
/// progress, and what is kept between runs.
///
/// - **The list** is the space's log on the relay (services/relay/lib/files.dart), read from where this device last got to and
///   kept on disk, so the list shows at once and offline. Each entry is opened with the space's files key and read
///   under the space's roles ([RosterRules]): every device reads the same log under the same roster and gets the same
///   list. Someone without the right to rename or remove a file has their entry skipped everywhere.
/// - **Live.** When a device adds to the log it says `{"t": "files", "seq": n}` in the space's chat room, sealed with
///   the space's key; everyone with the space open reads the log again. An older build ignores the word. A device that
///   was away catches up from its last number on opening, and an open space looks again every [poll] besides.
/// - **Going up** ([upload]): one file at a time, sealed in chunks (packages/crypto/lib/file_seal.dart) a few megabytes a request.
///   The queue is kept on disk, so a file half sent when the app closes picks up where the relay says it got to.
///   On a phone the picked file is first copied into the app's own folder ([FilePlatform.keep]), since Android's
///   permission to read what was picked ends with the app. Once it is all there it is added to the log, and a line is
///   said in the space's chat ("Maya added report.pdf (2.1 MB)") so older builds see something.
/// - **Coming down** ([fetch]): opened chunk by chunk into a file of its own as it comes, so a download cut short goes on
///   from the last whole chunk, then checked against the SHA-256 its description gives.
class FilesStore extends ChangeNotifier implements ChatUploads {
  static final _delays = core.filesWriterDelays();
  FilesStore._({
    required Uri? Function() base,
    required NetSigner? Function() signer,
    required String? Function() me,
    required Directory Function() data,
    required Directory Function() cache,
    required VoiceRoute? Function() route,
    required FilesRules Function(VoiceChannel c) rules,
    required Roster? Function(VoiceChannel c) roster,
    required String Function() myName,
    required DirectNode? Function() direct,
    void Function(VoiceChannel c, String words)? announce,
    this.thumbnails = true,
    int? piece,
    Duration? poll,
    bool? browser,
    FilesHttp Function()? http,
  })  : browser = browser ?? kIsWeb,
        _piece = piece,
        _poll = poll,
        _http = http ?? defaultFilesHttp,
        _base = base,
        _signer = signer,
        _me = me,
        _data = data,
        _cache = cache,
        _route = route,
        _rules = rules,
        _roster = roster,
        _myName = myName,
        _direct = direct,
        _announce = announce;

  /// The app's: the relay the spaces' rooms are on, this install's hub key, the space's roster.
  static FilesStore instance = FilesStore._live();

  /// Where the app's Files are on the route [r]: the box's from any of Uplink's relays, or the page's own relay in a
  /// browser ([sharedHubHere]); null off the hub.
  static Uri? baseOn(VoiceRoute? r) => r is HubVoiceRoute ? FilesApi.baseFor(sharedHubHere(r.hub.url)) : null;

  /// A live store bound to an explicit desktop [profile] resolved at startup.
  factory FilesStore.forProfile(DeskProfile profile) => FilesStore._live(profile);

  factory FilesStore._live([DeskProfile? profile]) => FilesStore._(
        base: () => baseOn(Voice.instance.route),
        signer: () => Voice.instance.signer,
        me: () => Voice.instance.me,
        data: () => Directory('${_appDir(profile).path}/space-files'),
        cache: () => Directory('${_cacheDir(profile).path}/space-files'),
        route: () => Voice.instance.route,
        rules: (c) {
          final room = Voice.instance.hangoutFor(c);
          return room == null ? OwnerRules(_ownerId(c)) : RosterRules(room.roster);
        },
        roster: (c) => Voice.instance.hangoutFor(c)?.roster,
        myName: _myNameOf,
        direct: () => Net.instance.p2p,
        announce: (c, words) {
          final room = Voice.instance.hangoutFor(c);
          if (room != null && room.opened && room.can(Perm.chat)) room.send(words);
        },
      );

  /// For a test: a store on [base] (a relay of the test's own), signing with [signer], keeping things in [data].
  @visibleForTesting
  factory FilesStore.forTest({
    required Uri? base,
    required NetSigner signer,
    bool Function()? signerReady,
    required Directory data,
    Directory? cache,
    VoiceRoute? route,
    FilesRules Function(VoiceChannel c)? rules,
    Roster? Function(VoiceChannel c)? roster,
    String name = 'Tester',
    DirectNode? direct,
    int? piece,
    Duration? poll,
    void Function(VoiceChannel c, String words)? announce,
    bool browser = false,
    FilesHttp Function()? http,
  }) =>
      FilesStore._(
        base: () => base,
        signer: () => (signerReady?.call() ?? true) ? signer : null,
        me: () => signer.id,
        data: () => data,
        cache: () => cache ?? Directory('${data.path}/cache'),
        route: () => route,
        rules: rules ?? (c) => roster?.call(c) == null ? OwnerRules(_ownerId(c)) : RosterRules(roster!(c)!),
        roster: roster ?? (_) => null,
        myName: () => name,
        direct: () => direct,
        announce: announce,
        thumbnails: false,
        piece: piece,
        poll: poll,
        browser: browser,
        http: http,
      );

  final Uri? Function() _base;
  final NetSigner? Function() _signer;
  final String? Function() _me;
  final Directory Function() _data;
  final Directory Function() _cache;
  final VoiceRoute? Function() _route;
  final FilesRules Function(VoiceChannel c) _rules;
  final Roster? Function(VoiceChannel c) _roster;
  final String Function() _myName;
  final DirectNode? Function() _direct;
  late final _offers = _DirectOffers(this);

  /// Paired devices are the default. Proved friends and named space
  /// members also need the file key and explicit per-file opt-in.
  bool get canShareDirect => _offers.node != null;
  bool canKeepDirect(VoiceChannel c, SpaceFile f) => _offers.mayOffer(c, f);
  bool canKeepForMembers(VoiceChannel c, SpaceFile f) =>
      _offers.mayOffer(c, f) && _offers.node!.files.mayMeet &&
      (_offers.members(c).isNotEmpty && _offers.meetingRoute != null || _offers.members(c, friends: true).isNotEmpty);
  bool canFetchFromMembers(VoiceChannel c, SpaceFile f) =>
      canKeepForMembers(c, f) && downloading(f) == null && cachedSeen(f) == null;
  bool sharingDirect(VoiceChannel c, SpaceFile f) => _offers.sharing(c, f);
  bool sharingWithMembers(VoiceChannel c, SpaceFile f) => _offers.sharing(c, f, members: true);

  Future<void> keepDirect(VoiceChannel c, SpaceFile f, {
    Duration? forHowLong,
    int? bytesPerSecond,
    bool includeMembers = false,
  }) => _offers.keep(c, f, forHowLong, bytesPerSecond, includeMembers);

  void stopDirect(VoiceChannel c, SpaceFile f) => _offers.stop(c, f);
  final void Function(VoiceChannel c, String words)? _announce;

  /// A page in a browser (docs/network/open-network.md, part 6): the same lists, rules, sealing and queue, with the bytes
  /// coming from the file a person picked ([uploadSources]) and going into the tab ([HeldFiles]), and nothing kept: no
  /// list, queue or file on disk (a page has none), so a space's list is read from the relay as it opens and an upload
  /// stops with the tab. A test of the browser's way sets it on a computer.
  final bool browser;

  /// How requests to the relay go (lib/files/files_http.dart).
  final FilesHttp Function() _http;

  /// What came down in a browser, by file id: the address each is held under in the tab ([HeldFiles]).
  final Map<String, String> _held = {};

  /// Small pictures of pictures added (dart:ui): off in a test without an engine.
  final bool thumbnails;

  /// How many chunks go up in one request (16 of 256 KB: 4 MB, under the relay's 8 MB a request).
  final int? _piece;
  late final int piece = _piece ?? filesPace.piece;

  /// How often an open space reads its log again, besides when it is told the log has grown.
  final Duration? _poll;
  late final Duration poll = _poll ?? Duration(milliseconds: core.filesPollMillis());

  /// What signs this device's writes to [c], and the id they go under: the install's hub key, but for an account's
  /// drive (lib/files/drive.dart, GMFB-37), which every device of the account writes to with the one key the drive's
  /// seed makes, so the relay knows them all as the drive's owner.
  NetSigner? _signerOf(VoiceChannel c) => Drive.signerOf(c) ?? _signer();

  /// The circle keys a circle's Files space's log is sealed under (D10): the app's own unless a test gives its own.
  CircleKeys? get circleKeys => _circleKeys ?? CircleKeys.app;
  set circleKeys(CircleKeys? k) => _circleKeys = k;
  CircleKeys? _circleKeys;

  // Handles for spaces, transfers and downloads all belong to this one core.
  // Tests can lend the store their own circles or let it own a private core.
  AppCore? _seat, _alone;
  core.Core get folderCore => _fileSeat.running;
  AppCore get _fileSeat => _seat ??= _circleKeys?.seat ?? (_alone = AppCore());

  String? _meOf(VoiceChannel c) => Drive.signerOf(c)?.id ?? _me();

  /// [c]'s rules: its roster's, but for an account's drive, which has no room and no roster: every device of the
  /// account is its owner.
  FilesRules _rulesOf(VoiceChannel c) {
    final drive = Drive.signerOf(c);
    return drive == null ? _rules(c) : OwnerRules(drive.id);
  }

  /// The hub id of [c]'s owner, from the owner's public key; null for a space with no owner (one from before roles).
  static String? _ownerId(VoiceChannel c) => c.owner.isEmpty ? null : NetCrypto.idOf(NetCrypto.unhex(c.owner));

  /// [c]'s roster as this device holds it, where it is signed and believed for [c]'s owner; null for a roster no one has
  /// signed yet (a space's first) or none at all.
  Roster? _trusted(VoiceChannel c) {
    // A drive has no room, so no roster (and asking for one would make a room for it).
    if (Drive.isDrive(c)) return null;
    final r = _roster(c);
    return r != null && core.filesTrusted(jsonEncode(r.toJson()), c.owner) ? r : null;
  }

  /// Whether roster [r] (signed and believed for its owner) may follow [last] (the newest believed from the log) when
  /// this device holds [mine].
  ///
  /// An admin's grant has no revision and can't be taken back (lib/voice/roles.dart), so an admin the owner later
  /// demoted can still sign a roster that checks out, naming themselves admin again at any revision. So the owner's
  /// word stands at any revision, and an admin's only
  /// where they are an admin in the roster before it, one revision on: in [last] or [mine] for a roster newer than
  /// this device holds; in [mine] (still an admin today, or the very roster held) for one no newer, since this device
  /// knows better than a roster at that revision someone puts in the log.
  @visibleForTesting
  static bool chained(Roster r, Roster? last, Roster? mine) {
    return core.filesFollows(roster: jsonEncode(r.toJson()), last: last == null ? null : jsonEncode(last.toJson()), held: mine == null ? null : jsonEncode(mine.toJson()));
  }

  /// What this person is called beside a file they add: the name a hangout room has for them, else the profile's.
  static String _myNameOf() {
    final v = Voice.instance;
    final channels = v.channels;
    var search = core.filesAuthorSearch(count: channels.length);
    while (search.next != null) {
      final index = search.next!;
      final room = v.hangoutFor(channels[index]);
      search = core.filesAuthorSearch(count: channels.length, last: index, name: room?.name);
    }
    return search.name ?? Me.instance.shownName;
  }

  /// Where the app keeps what must last (the lists, the upload queue): its files folder on Android, the active
  /// desktop profile's data folder elsewhere.
  static Directory _appDir([DeskProfile? profile]) {
    if (PlatformInfo.isAndroid) return Directory('${Directory.systemTemp.parent.path}/files');
    return (profile ?? DeskProfile.current).dataDir;
  }

  /// Where files that came down are kept, since they can be brought down again: the app's cache folder on Android,
  /// and the active desktop profile's cache folder elsewhere (preserving `$HOME/Library/Caches/Ghost Messaging` on
  /// macOS when no profile override is active).
  static Directory _cacheDir([DeskProfile? profile]) {
    if (PlatformInfo.isAndroid) return Directory.systemTemp;
    return (profile ?? DeskProfile.current).cacheDir;
  }

  final Map<String, FilesSpace> _spaces = {};

  /// Files going up and coming down, oldest first.
  final List<Transfer> transfers = [];
  bool _started = false;

  late final diskCache = FileCacheManager(
    data: _data,
    cache: _cache,
    browser: browser,
    changed: notifyListeners,
    busy: _cacheInUse,
  );

  bool _cacheInUse(String id) => _offers.keeps(id) || core.filesCacheBusy(
    id: id, downloading: _downloads.containsKey(id), streaming: _streams.containsKey(id),
    transfers: [
      for (final t in transfers) (up: t.up, state: core.UploadState.values[t.state.index], blob: t.blob, path: t.path),
    ],
  );

  /// The space [c]'s files as this device has them.
  FilesSpace of(VoiceChannel c) => _spaces.putIfAbsent(c.seed, () => FilesSpace._(c, this).._load());

  /// How many files [c] holds, where its list is already held on this device (opened or read once); null where not.
  /// Reads nothing from disk, so a circle's list can show it on every rebuild.
  int? heldCount(VoiceChannel c) => _count(c).count;

  /// A missing count alone can also mean this space hasn't been opened.
  bool loadingCount(VoiceChannel c) => _count(c).loading;

  core.FilesCount _count(VoiceChannel c) {
    final s = _spaces[c.seed];
    return core.filesCount(ready: s?.ready ?? false, loading: s?.loading ?? false, count: s?.files.length ?? 0);
  }

  /// For a picture or a test: [files] as [c]'s, with no relay.
  @visibleForTesting
  void put(VoiceChannel c, List<SpaceFile> files, {Set<String> folders = const {}, FilesInfo? info}) {
    final s = of(c);
    var seq = 0;
    s._log = [
      for (final f in files) LoggedOp(seq: ++seq, by: f.by, at: f.at, op: FileOp.add(f)),
      for (final d in folders) LoggedOp(seq: ++seq, by: f0(files)?.by ?? '', at: 0, op: FileOp.folder(d)),
    ];
    s.seq = seq;
    s.info = info;
    s._reread();
    s._kept = true;
    notifyListeners();
  }

  static SpaceFile? f0(List<SpaceFile> files) => files.firstOrNull;

  /// For a test of a browser's page: [f] as come down already, held in the tab under [url] (HeldFiles).
  @visibleForTesting
  void putHeld(SpaceFile f, String url) {
    _held[f.id] = url;
    notifyListeners();
  }

  /// For a picture or a test: a transfer shown as it would be.
  @visibleForTesting
  void putTransfer(Transfer t) {
    transfers.add(t);
    notifyListeners();
  }

  /// For a test: everything forgotten. [wipe] begins with it, so once it has answered no list of this store's is on its
  /// way to the disk: one that waited to be written is let go ([FilesSpace._dispose]), and one being written (another
  /// isolate has it: lib/inbox/kept_writer.dart) has landed.
  @visibleForTesting
  Future<void> clear() async {
    _offers.clear();
    _notifySoon?.cancel();
    _notifySoon = null;
    final stopped = diskCache.stop();
    if (_started && identical(this, instance)) Voice.instance.removeListener(_voiceChanged);
    Circles.instance.removeListener(_circlesStarted);
    final gone = _spaces.values.toList();
    for (final s in gone) {
      s._dispose();
    }
    _spaces.clear();
    final alone = _alone;
    _alone = null;
    _seat = null;
    final uploads = _uploads;
    _uploads = null;
    final closing = <Future<void>>[];
    for (final t in transfers) {
      if (t._download case final host?) closing.add(host.stop());
      t._cancel = true;
    }
    transfers.clear();
    _started = false;
    notifyListeners();
    await Future.wait(closing);
    await uploads?.end();
    if (alone != null) await alone.end();
    await Future.wait([stopped, for (final s in gone) s._settled]);
  }

  /// Everything of the Files spaces this device keeps deleted (lib/account/account.dart: signed out with everything
  /// deleted, or removed from the account): what was going up stopped, the spaces' lists and the queue, and every
  /// file brought down.
  Future<void> wipe() async {
    await clear();
    if (browser) {
      for (final url in _held.values) {
        HeldFiles.release(url);
      }
      _held.clear();
      return;
    }
    for (final dir in [_data(), _cache()]) {
      try {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      } catch (_) {}
    }
    _seen.clear();
  }

  // The drives of accounts this device left during this run, by seed ([leaveDrives]).
  final Set<String> _left = {};
  int _leaving = 0;

  /// Whether [c] is the drive of an account this device left (removed from another device, or signed out) since the
  /// app started: whoever still holds the channel, a page left open or an upload, gets nothing more of it. A drive is
  /// its seed, so nothing can be taken back from a channel already handed out; it is refused where it is used. An
  /// account signed in to here again holds its drive again ([_relayChanged]).
  bool left(VoiceChannel c) => _left.contains(c.seed);

  // Only queue.json is read on a restart. The sibling is an interrupted write.
  static void _discardQueueWrite(File file) {
    try {
      final tmp = File('${file.path}.tmp');
      if (FileSystemEntity.typeSync(tmp.path, followLinks: false) == FileSystemEntityType.file) tmp.deleteSync();
    } on FileSystemException {
      // A later write or wipe can clear it.
    }
  }

  static Future<void> _writeQueue(File file, String text) async {
    _discardQueueWrite(file);
    final tmp = await File('${file.path}.tmp').create(exclusive: true);
    try {
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(file.path);
    } catch (_) {
      _discardQueueWrite(file);
      rethrow;
    }
  }

  /// This device is out of its account (Account._forgetHere: removed from another device, or signed out): the
  /// account's drive is let go of at once. What was going up to it or coming down from it stops, and is taken off the
  /// queue kept on disk, which holds the drive's seed and would go on signing as the drive after a restart; its list is
  /// no longer read or listened for; and for the rest of this run nothing is asked of the relay as that drive, by a
  /// page left open on it either ([left]). A blob half sent is left for the relay to sweep: asking for it to be
  /// deleted would be one more thing done as the account. The files brought down stay unless the device is wiped
  /// ([wipe]). (The audit of 2026-12-12: none of this was done, so a device taken off went on listing My files and
  /// sending what waited.)
  Future<void> leaveDrives() async {
    _offers.clear();
    _leaving++;
    core.FileDriveSeen seen(VoiceChannel c) => (seed: c.seed, drive: Drive.isDrive(c));
    final exit = core.filesExit([for (final s in _spaces.values) seen(s.channel)], [for (final t in transfers) seen(t.space)]);
    final drives = exit.seeds;
    _left.addAll(drives);
    final stopped = [for (final i in exit.stop) transfers[i]];
    final closing = <Future<void>>[];
    for (final t in stopped) {
      if (t._download case final host?) closing.add(host.stop(discard: true));
      t._cancel = true;
      transfers.remove(t);
      if (t.up) {
        final waiting = t._chatDone;
        if (waiting != null && !waiting.isCompleted) {
          waiting.future.ignore();
          waiting.completeError(FilesError(-1, 'Stopped.'));
        }
      } else {
        final done = t._done;
        if (done != null && !done.isCompleted) {
          done.future.ignore();
          done.completeError(FilesError(-1, 'Stopped.'));
        }
        _downloads.remove(t.file?.id);
      }
    }
    final gone = <FilesSpace>[];
    for (final seed in drives) {
      final s = _spaces.remove(seed);
      if (s == null) continue;
      s._dispose();
      gone.add(s);
      _apis.remove(FileSeal.filesRoom(seed))?.closeIdle();
    }
    notifyListeners();
    // The queue on disk: as it is now where it was read this run, and otherwise with every drive's uploads taken out
    // (no account is signed in, so none of them is anyone's here).
    switch (core.filesExitQueue(active: _uploads != null, transfers: stopped.isNotEmpty, browser: browser)) {
      case core.FileExitQueue.leave:
        await _uploads?.leave(drives);
      case core.FileExitQueue.skip:
        break;
      case core.FileExitQueue.scrub:
        try {
          final f = File('${_data().path}/queue.json');
          _discardQueueWrite(f);
          if (f.existsSync()) {
            final kept = core.uploadsWithoutDrives(await f.readAsString());
            if (kept != null) {
              _left.addAll(kept.left);
              await _writeQueue(f, kept.text);
            }
          }
        } catch (_) {}
    }
    if (!browser) await _uploads?._discardInterruptedWrite();
    await Future.wait([...closing, for (final s in gone) s._settled]);
  }

  /// Picks up what was going up when the app last closed.
  Future<void> start({AppCore? seat}) async {
    if (_started) return;
    _seat ??= seat;
    if (seat != null && seat.circles == null) Circles.instance.addListener(_circlesStarted);
    _started = true;
    final leaving = _leaving;
    try {
      // A browser keeps no queue: what it was sending stopped with the tab.
      final f = browser ? null : File('${_data().path}/queue.json');
      if (f != null && f.existsSync()) {
        final restored = <Transfer>[];
        try {
          for (final j in core.uploadsRead(await f.readAsString())) {
            if (Transfer._fromRecord(j) case final transfer?) restored.add(transfer);
          }
        } finally {
          // A damaged channel cannot undo the preceding valid records.
          final order = core.filesRestoreOrder(
            [for (final t in transfers) t.id],
            [for (final t in restored) t.id],
          );
          transfers.addAll(order.map((i) => restored[i]));
        }
      }
    } catch (_) {}
    // Out of the account while the queue was being read ([leaveDrives] found none of it here yet): what waited for its
    // drive is not picked up.
    if (leaving != _leaving) await leaveDrives();
    if (transfers.isNotEmpty) {
      _pump();
      notifyListeners();
    }
    // The relay coming (or a computer's own hub connecting): what waited for it goes on.
    if (!_started) return;
    if (identical(this, instance)) Voice.instance.addListener(_voiceChanged);
    await diskCache.start();
  }

  void _circlesStarted() {
    if (!_started || _seat?.circles == null) return;
    Circles.instance.removeListener(_circlesStarted);
    final spaces = _spaces.values.toList();
    final work = core.filesCirclesReady([
      for (final s in spaces) (deferred: s._deferred, circle: s.channel.circle != null, waiting: s._watch?.waiting == true),
    ]);
    for (final item in work) {
      final space = spaces[item.index].._connect();
      if (item.refresh) unawaited(space._catchUp(null));
    }
    _uploads?.back();
  }

  /// Voice changed (the relay came, a roster moved): open spaces listen and read again, and uploads that waited for
  /// the relay go back on the queue.
  void _voiceChanged() {
    _offers.authorityChanged();
    if (_base() == null) return;
    unawaited(_relayChanged());
    final spaces = _spaces.values.toList();
    final wakeups = core.filesWakeups([
      for (final s in spaces) (watch: s._watch, offline: s.error?.offline ?? false),
    ], DateTime.now().microsecondsSinceEpoch);
    for (final work in wakeups) {
      final s = spaces[work.index];
      s._listen();
      if (work.refresh) unawaited(s.refresh());
    }
    if (_queueWork.waiting) _uploads?.back();
  }

  /// Voice owns the channels and signers. The core remembers which versions
  /// have been seen and when to touch the account's drive again.
  Future<void> _relayChanged() async {
    final v = Voice.instance;
    final me = _me();
    final channels = <VoiceChannel>[];
    final rosters = <core.FileRosterSeen>[];
    if (me != null) {
      for (final c in v.channels) {
        if (c.kind != SpaceKind.files) continue;
        final r = v.heldHangout(c)?.roster;
        if (r == null || r.sig == null) continue;
        channels.add(c);
        rosters.add((seed: c.seed, version: r.version, manage: r.canManage(me)));
      }
    }
    final leaving = _leaving, seat = _fileSeat;
    final work = await seat.running.filesRelayWork(leaving, rosters);
    if (!_started || seat != _seat || leaving != _leaving) return;
    for (final index in work.push) {
      unawaited(pushRoster(channels[index]));
    }
    if (!work.drive) return;
    final c = await Drive.mine();
    if (!_started || seat != _seat || leaving != _leaving) return;
    if (c != null) _left.remove(c.seed);
    if (c == null || await touch(c)) {
      if (_started && seat == _seat && leaving == _leaving) await seat.running.filesDriveKept(leaving);
    }
  }

  Timer? _notifySoon;

  /// Told of everything the store's own listeners are but how far a transfer has got ([_moved]: up to eight times a
  /// second for as long as one goes): for a page that draws much besides.
  Listenable get changes => _changes;
  final _changes = ChangeSignal();

  /// Something else changed and nobody was told: what the relay says of a space, its list begun again, or an upload's id
  /// there ([unfinished] goes by it). The next [_moved] tells [changes] of it too.
  bool _untold = false;

  @override
  void notifyListeners() {
    _offers.prune();
    _seen.clear();
    _untold = false;
    super.notifyListeners();
    _changes.say();
  }

  void _changed() => notifyListeners();

  /// Told at most every 120 ms while a transfer moves.
  void _moved() {
    _notifySoon ??= Timer(Duration(milliseconds: _delays.progress), () {
      _notifySoon = null;
      _showProgress();
    });
  }

  void _showProgress() {
    if (_untold) return notifyListeners();
    // Only how far it has got: every file is where it was ([cachedSeen]).
    super.notifyListeners();
  }

  final Map<String, FilesApi> _apis = {};

  /// The relay's files API for [c]: one kept per space, made again when the relay or the signing key changes. Null
  /// with no relay or key yet.
  FilesApi? _api(VoiceChannel c) {
    // The drive of an account this device left: nothing more is asked of the relay as it.
    if (left(c)) return null;
    final base = _base();
    final signer = _signerOf(c);
    if (base == null || signer == null) return null;
    final room = FileSeal.filesRoom(c.seed);
    final had = _apis[room];
    if (had != null && had.base == base && identical(had.signer, signer)) return had;
    // The one it replaces lets its connections go, rather than keeping them open for as long as the app runs.
    had?.closeIdle();
    return _apis[room] = FilesApi(base: base, space: room, token: FileSeal.filesToken(c.seed), signer: signer, http: _http());
  }

  /// What a deal room's link to [c]'s files is made and kept with (lib/files/deal_link.dart): the relay's files
  /// address, the space's name and token there, and this install's key. Null with no relay or key yet.
  ({Uri base, String space, String token, NetSigner signer})? dealAccess(VoiceChannel c) {
    final api = _api(c);
    return api == null ? null : (base: api.base, space: api.space, token: api.token, signer: api.signer);
  }

  /// Opens [c] while something shows it: its list read and kept current. [close] when done.
  Future<void> open(VoiceChannel c) async {
    final s = of(c);
    s._observe(core.FileWatchEvent.open);
    s._listen();
    // Not with the app put away: nobody is looking at the list, and it is read again as the app comes back.
    s._poller ??= PacedTimer(poll, null, () => unawaited(s.refresh()));
    await s.refresh();
  }

  /// Ends one [open] of [c]: when the last one goes, the polling and the listening stop.
  void close(VoiceChannel c) {
    final s = _spaces[c.seed];
    if (s == null) return;
    if (s._observe(core.FileWatchEvent.close).release) {
      s._poller?.cancel();
      s._poller = null;
      s._sub?.cancel();
      s._sub = null;
    }
  }

  /// Looks at [c] on the relay and no more, where it is there: the relay lets a space go that nobody has opened for
  /// ninety days (services/relay/lib/files.dart), and an account's drive is opened only when its owner thinks of it (GMFB-37).
  /// True where the relay answered for it.
  Future<bool> touch(VoiceChannel c) async {
    try {
      final api = _api(c);
      if (api == null) return false;
      await api.info();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Capture the uploader before showing a picker or copying a shared file.
  /// A later account cannot take over a selection made by this one.
  bool Function() uploadPermission(VoiceChannel c) {
    final owner = _meOf(c);
    return () => core.filesUploadCurrent(left: left(c), owner: owner, me: _meOf(c)) && canUpload(c);
  }

  /// Whether this device may add files to [c].
  bool canUpload(VoiceChannel c) {
    final me = _meOf(c);
    // In a circle, as its roles say too (lib/circles: CirclePerm.files).
    final circle = Circles.instance.allows(c, CirclePerm.files);
    return core.filesUploadAllowed(circle, circle && me != null ? _rulesOf(c).mayAdd(me) : null);
  }

  /// Whether this device may rename, move or remove [f].
  bool canChange(VoiceChannel c, SpaceFile f) {
    final me = _meOf(c);
    return core.filesEdit(me, me == null ? null : _rulesOf(c).mayChange(me, f));
  }

  /// Whether this device may make, move and remove folders in [c].
  bool canFolder(VoiceChannel c) {
    final me = _meOf(c);
    return core.filesEdit(me, me == null ? null : _rulesOf(c).mayAdd(me));
  }

  // --- the log -----------------------------------------------------------------------------------------------------

  /// Have the core check the change as a whole, then write its entries in order.
  Future<bool> _write(VoiceChannel c, core.FileCommand command, String target, [String? value]) async {
    final api = _api(c);
    final s = of(c);
    if (api == null) {
      s.error = FilesError.issue(core.FileIssue.missing);
      notifyListeners();
      return false;
    }
    try {
      final running = await s._ready();
      final changes = await running.filesPlan(space: s._handle, command: command, target: target, value: value);
      for (final change in changes) {
        final removed = s.files[change.removed];
        await s._append(change.entry);
        if (removed != null) _forgetCached(removed);
      }
      return changes.isNotEmpty;
    } on FilesError catch (e) {
      s.error = e;
      notifyListeners();
      return false;
    }
  }

  /// Tells the relay and [c]'s log of the roster this device holds, where it is newer than what they have.
  @visibleForTesting
  Future<void> pushRoster(VoiceChannel c) async {
    final api = _api(c);
    final roster = _trusted(c);
    if (api == null || roster == null) return;
    final s = of(c);
    try {
      await s.refresh();
      if (s.error != null) return;
      if (core.filesNotice(roster.version, s._list.rosterVersion)) {
        await s._append(null);
      }
    } on FilesError catch (_) {
      // Tried again on the next write or opening.
    }
  }

  /// Tells everyone with [c] open that its log has [seq] now.
  void _ping(VoiceChannel c, int seq) {
    try {
      final clear = core.filesPing(seq, Drive.isDrive(c));
      if (clear != null) _route()?.send(c.chatRoom, NetCrypto.seal(c.key, clear));
    } catch (_) {}
  }

  Future<bool> rename(VoiceChannel c, SpaceFile f, String name) => _write(c, core.FileCommand.rename, f.id, name);
  Future<bool> move(VoiceChannel c, SpaceFile f, String? folder) => _write(c, core.FileCommand.move, f.id, folder);
  Future<bool> newFolder(VoiceChannel c, String name, {String? parent}) => _write(c, core.FileCommand.newFolder, name, parent);

  /// The reason to show before offering to move a folder.
  String? whyNotMoveFolder(VoiceChannel c, String from, String? to) {
    final s = of(c), rules = _rulesOf(c), me = _meOf(c);
    final why = core.folderDenial(
      folders: s.folders.toList(),
      files: [for (final file in s.files.values) if (file.folder case final folder?) (folder: folder, by: file.by)],
      id: rules.ownerId, roster: rules.encoded, me: me, from: from, to: to,
    );
    return switch (why) {
      core.FileDenial.role => "Your role here can't change folders.",
      core.FileDenial.gone => "That folder isn't here any more.",
      core.FileDenial.inside => "A folder can't go inside itself.",
      core.FileDenial.taken => "There's already a folder called ${SpaceFile.folderName(to!)} there.",
      core.FileDenial.deep => 'Folders go at most ${SpaceFile.maxDepth} deep.',
      core.FileDenial.others => "Some of the files in it are someone else's, and only they or someone who manages files can move them.",
      core.FileDenial.nothing || null => null,
    };
  }

  Future<bool> moveFolder(VoiceChannel c, String from, String? to) => _write(c, core.FileCommand.moveFolder, from, to);
  Future<bool> renameFolder(VoiceChannel c, String path, String name) => _write(c, core.FileCommand.renameFolder, path, name);

  Future<bool> removeFolder(VoiceChannel c, String path, {bool deleteFiles = false}) =>
      _write(c, deleteFiles ? core.FileCommand.deleteFolder : core.FileCommand.removeFolder, path);

  Future<bool> delete(VoiceChannel c, SpaceFile f) => _write(c, core.FileCommand.delete, f.id);

  // --- unfinished uploads ------------------------------------------------------------------------------------------

  /// Uploads to [c] the relay holds part of that nothing on this device is sending or can pick up: another device's,
  /// one this device's queue lost (a file sent from a space's chat is never kept on the queue), or one from before an
  /// app was reinstalled. Each
  /// holds its room until it is removed or the relay lets it go, a day after its last piece. One this device's queue
  /// still has shows as its transfer instead, which goes on by itself or with Try again.
  List<FilesPart> unfinished(VoiceChannel c) {
    final parts = of(c).info?.parts ?? const <FilesPart>[];
    final indexes = core.filesSpaceParts(
      seed: c.seed, parts: [for (final p in parts) p.id],
      rows: [for (final t in transfers) (seed: t.space.seed, blob: t.blob)],
    );
    return [for (final i in indexes) parts[i]];
  }

  /// Whether this device may let [p] go, under the same rule as a completed file.
  bool canRemoveUnfinished(VoiceChannel c, FilesPart p) {
    final me = _meOf(c), rules = _rulesOf(c);
    return core.filesPermits(id: rules.ownerId, roster: rules.encoded, by: me, adder: p.by);
  }

  /// Who started [p], as the space's list names them ("you" for this install), or null where it doesn't.
  String? unfinishedBy(VoiceChannel c, FilesPart p) {
    final me = _meOf(c);
    // The person's own upload needs no list read.
    if (core.filesUploader(by: p.by, me: me, authors: const []).mine) return 'you';
    return core.filesUploader(
      by: p.by, me: me, authors: [for (final f in of(c).files.values) (id: f.by, name: f.byName)],
    ).name;
  }

  /// Lets [p] go on the relay, freeing its room, as [delete] does a file's blob (the roster shown where it isn't this
  /// device's or the owner's). Whether the relay let it go.
  Future<bool> removeUnfinished(VoiceChannel c, FilesPart p) async {
    if (!canRemoveUnfinished(c, p)) return false;
    final api = _api(c);
    if (api == null) return false;
    final me = _meOf(c);
    final prove = core.filesNeedsProof(me: me, by: p.by, owner: _ownerId(c));
    final roster = prove ? _trusted(c) : null;
    final request = core.filesReleasePart(p.id, roster == null ? null : jsonEncode(roster.toJson()));
    try {
      if (!core.filesPartGone((await api.request(request)).status)) return false;
    } on FilesError catch (e) {
      if (!core.filesPartGone(e.status)) return false;
    } catch (_) {
      return false;
    }
    await of(c).refresh();
    notifyListeners();
    return true;
  }

  // --- going up ------------------------------------------------------------------------------------------------------

  /// Adds files at [paths] (on this device) to [c], in [folder]. [owned] marks copies the app made (a phone's picks),
  /// which go once they are up.
  void upload(VoiceChannel c, List<String> paths, {String? folder, bool owned = false, bool synced = false}) {
    // The drive of an account this device left: nothing is queued for it, on disk either.
    if (left(c)) return;
    if (!synced) Analytics.instance.capture(UsageEvent.fileShared, {'chat': 'files', 'count': paths.length});
    for (final p in paths) {
      final f = File(p);
      if (!f.existsSync()) continue;
      final upload = core.filesUploadName(path: p, windows: PlatformInfo.isWindows, browser: false, folder: folder);
      transfers.add(Transfer._up(
        space: c,
        path: p,
        name: upload.name,
        size: f.lengthSync(),
        mime: upload.mime,
        folder: upload.folder,
        owned: owned,
      ));
    }
    notifyListeners();
    _pump();
  }

  /// Adds files that are no paths on this device to [c], in [folder]: in a browser, those a person picked or dropped
  /// on the page (lib/files/browser_files.dart). They go up as any upload does, read a piece at a time.
  void uploadSources(VoiceChannel c, List<FileSource> sources, {String? folder}) {
    Analytics.instance.capture(UsageEvent.fileShared, {'chat': 'files', 'count': sources.length});
    for (final src in sources) {
      final upload = core.filesUploadName(path: src.name, windows: false, browser: true, folder: folder);
      transfers.add(Transfer._source(
        space: c,
        source: src,
        name: upload.name,
        size: src.size,
        mime: upload.mime,
        folder: upload.folder,
      ));
    }
    notifyListeners();
    _pump();
  }

  /// The SHA-256 of what [t] sends, said in hundredths as it reads ([told]): its file's path on another isolate, or its
  /// [FileSource] a piece at a time.
  Future<String> _shaOf(Transfer t, void Function(int read)? told) {
    final src = t.source;
    if (src != null) return shaOfSource(src, told: told);
    return shaOfFile(t.path!, told: told);
  }

  core.FileQueueWork get _queueWork => core.filesQueueWork([
    for (final t in transfers)
      (up: t.up, cancelled: t._cancel, state: core.UploadState.values[t.state.index], registered: t._handle != null),
  ]);

  UploadQueue? _uploads;

  void _pump() {
    if (_uploads case final queue?) {
      queue._add();
    } else {
      _uploads = UploadQueue(this, _fileSeat);
    }
  }

  /// Puts the uploaded file where a download of [f] would lie ([cachedPath]): the app's own copy is moved there,
  /// someone's own file is copied where it is 64 MB or less.
  Future<void> _keepLocal(Transfer t, SpaceFile f) async {
    // A browser's upload is no file on this device: it comes down again if it is opened here.
    if (t.path == null) return;
    try {
      final at = File(cachedPath(f));
      await at.parent.create(recursive: true);
      switch (core.filesRetain(t.owned, t.size)) {
        case core.FileRetention.move:
          await File(t.path!).rename(at.path);
        case core.FileRetention.copy:
          await File(t.path!).copy(at.path);
        case core.FileRetention.skip:
          break;
      }
      diskCache.added();
    } catch (_) {}
  }

  /// Stops [t]: an upload's blob is let go on the relay; a download's part is deleted.
  Future<void> cancel(Transfer t) async {
    t._cancel = true;
    transfers.remove(t);
    notifyListeners();
    if (t.up) {
      final waiting = t._chatDone;
      if (waiting != null && !waiting.isCompleted) {
        waiting.future.ignore();
        waiting.completeError(FilesError(-1, 'Stopped.'));
      }
      await _uploads?.cancel(t);
    } else if (t._download case final host?) {
      await host.stop(discard: true);
    } else {
      final f = t.file;
      // A browser's part is in memory, let go as its download sees it was stopped.
      if (f != null && !browser) _deleteQuietly(_partPath(f));
      t._done?.completeError(FilesError(-1, 'Stopped.'));
      _downloads.remove(t.file?.id);
    }
  }

  /// Tries [t] again where it failed.
  void retry(Transfer t) {
    if (!t.up) return;
    t.state = TransferState.queued;
    t.error = null;
    t.tries = 0;
    notifyListeners();
    _uploads?.retry(t);
  }

  // --- a space's chat --------------------------------------------------------------------------------------------------

  /// [f] up for a message in [c]'s chat: sealed and kept on the relay as a Files space's file is, under the
  /// chat space's own seed (FileSeal.filesRoom), by the same queue ([upload]'s), and in no list. The relay asks only for the space's
  /// token and a signature by the uploader's hub key (services/relay/lib/files.dart): who may send a file is whoever may write
  /// in the chat, which each device judges by the roster, as it does the message itself.
  @override
  Future<SpaceFile> uploadForChat(VoiceChannel c, OutgoingFile f, {required String byName, required int thumbMost, required void Function() moved, FileSource? source}) {
    final had = f.handle;
    final action = core.filesChatAction(had is Transfer && had._chatFile != null, had is Transfer && transfers.contains(had));
    if (action == core.FileChatAction.reuse) return Future.value((had as Transfer)._chatFile!);
    final done = Completer<SpaceFile>();
    final Transfer t;
    if (action == core.FileChatAction.retry) {
      // Asked again after it stopped: it goes on from where the relay says it got to.
      t = (had as Transfer)
        ..state = TransferState.queued
        ..error = null
        ..tries = 0;
    } else {
      t = (source == null
          ? Transfer._up(space: c, path: f.path, name: f.name, size: f.size, mime: f.mime, owned: f.owned)
          : Transfer._source(space: c, source: source, name: f.name, size: source.size, mime: f.mime))
        ..chat = true
        ..chatName = byName;
      transfers.add(t);
      f.handle = t;
    }
    t.thumbMost = thumbMost;
    t._chatDone = done;
    // What was last told of it: the store tells of every other transfer's steps too.
    core.FileChatProgress? told;
    void watch({bool failed = false}) {
      final update = core.filesChatUpdate(previous: told, row: t._view, size: t.size, failed: failed);
      final now = told = update.value;
      f.progress = now.progress;
      f.waiting = now.waiting;
      f.retryable = now.retryable;
      if (update.notify) moved();
    }

    addListener(watch);
    done.future.then((_) {
      f.progress = 1;
      f.waiting = null;
    }, onError: (_) => watch(failed: true)).whenComplete(() => removeListener(watch));
    notifyListeners();
    if (t._handle == null) {
      _pump();
    } else {
      _uploads?.retry(t);
    }
    return done.future;
  }

  @override
  void drop(OutgoingFile f) {
    final t = f.handle;
    if (t is Transfer) unawaited(cancel(t));
  }

  // --- coming down ---------------------------------------------------------------------------------------------------

  core.FileCachePaths _paths(SpaceFile f) => core.filesCachePaths(root: _cache().path, id: f.id, name: f.name);

  /// Where [f] is kept on this device once it has come down: a folder of its own, under its own name.
  String cachedPath(SpaceFile f) => _paths(f).whole;

  String _partPath(SpaceFile f) => _paths(f).part;

  /// Where each file a row or tile asked after was found ([cachedSeen]), by its id, with the name it was looked for
  /// under; null where it isn't here. Kept until the store next tells of a change.
  final Map<String, (String, String?)> _seen = {};

  /// [cached] for what is drawn: a row or tile asks at each build, on the thread that draws, and the disk is slow to
  /// ask. Looked for once, and again after the store next tells of a change (a download ended, an upload's own copy
  /// was kept, the list was read again as it is every [poll]), but not for how far a transfer has got. Whatever opens,
  /// saves or sends the file asks [cached].
  String? cachedSeen(SpaceFile f) {
    if (browser) return cached(f);
    final seen = _seen[f.id];
    if (seen != null && seen.$1 == f.name) return seen.$2;
    final path = cached(f);
    _seen[f.id] = (f.name, path);
    return path;
  }

  /// [f]'s file on this device, where it has come down already.
  String? cached(SpaceFile f) {
    if (browser) return _held[f.id];
    final path = _look(f);
    // What rows and tiles go by is put right by any later look.
    if (_seen[f.id]?.$1 == f.name) _seen[f.id] = (f.name, path);
    return path;
  }

  String? _look(SpaceFile f) {
    final paths = _paths(f);
    final p = paths.whole;
    final exact = File(p).existsSync();
    final dir = Directory(paths.directory);
    final entries = !exact && dir.existsSync() ? dir.listSync() : const <FileSystemEntity>[];
    final copy = core.filesStoredCopy(exact, [for (final e in entries) e is File]);
    if (copy.keep) return p;
    final index = copy.rename;
    if (index == null) return null;
    final other = entries[index] as File;
    try {
      return other.renameSync(p).path;
    } catch (_) {
      return other.path;
    }
  }

  /// Deletes all this device keeps of [f]: the file that came down, a part of one, and what a stream kept of it.
  void _forgetCached(SpaceFile f) {
    _offers.forget(f.id);
    if (browser) {
      final url = _held.remove(f.id);
      if (url != null) HeldFiles.release(url);
      return;
    }
    final paths = _paths(f);
    try {
      final dir = Directory(paths.directory);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
    _seen.remove(f.id);
    _deleteQuietly(paths.part);
    _deleteQuietly(paths.data);
    _deleteQuietly(paths.index);
  }

  /// Downloads under way, by file id, so a second [fetch] of a file waits on the first.
  final Map<String, Transfer> _downloads = {};

  /// Files being played as they come down, by id: one [FileStream] each, however many hold it.
  final Map<String, FileStream> _streams = {};

  /// [f] served to the app's player as it comes down, a few chunks at a time, rather than brought down whole first.
  /// [FileStream.close] it when done; once all of it has come it is the ordinary download ([cached]).
  FileStream stream(VoiceChannel c, SpaceFile f) {
    // A page has no server to play from: there a video comes down whole and plays from the tab ([fetch]).
    if (browser) throw UnsupportedError('A browser plays a file once it has come down.');
    final had = _streams[f.id];
    if (had != null && !had.closed) {
      had.hold();
      return had;
    }
    late final FileStream s;
    s = FileStream(
      seat: _fileSeat,
      file: f,
      cacheDir: _cache(),
      assembledPath: cachedPath(f),
      read: (start, end) async {
        final api = _api(c);
        if (api == null) throw FilesError.issue(core.FileIssue.missing);
        return api.read(f.id, start: start, end: end);
      },
      trimPartials: diskCache.trimStreams,
      onWhole: (_) => notifyListeners(),
      onClosed: () {
        if (identical(_streams[f.id], s)) {
          _streams.remove(f.id);
          diskCache.added();
        }
      },
    );
    _streams[f.id] = s;
    return s;
  }

  /// The download of [f] under way, if one is.
  Transfer? downloading(SpaceFile f) => _downloads[f.id];

  /// [f] on this device: there already, or brought down (its progress in [transfers]). Its path.
  Future<String> fetch(VoiceChannel c, SpaceFile f) => _fetch(c, f, false);

  /// Permit a file-only room introduction for this one download. The normal
  /// fetch path never discloses the device's location to a non-friend.
  Future<String> fetchFromMembers(VoiceChannel c, SpaceFile f) => _fetch(c, f, true);

  Future<String> _fetch(VoiceChannel c, SpaceFile f, bool includeMembers) {
    final have = cached(f), going = _downloads[f.id];
    core.FilesFetchPath route(FileStream? player) => core.filesFetchPath(
      cached: have != null, pending: going != null, playing: player != null, closed: player?.closed ?? false,
    );
    final source = route(null);
    if (source == core.FilesFetchPath.local) return Future.value(have!);
    if (source == core.FilesFetchPath.join) return going!._done!.future;
    final t = Transfer._down(space: c, file: f);
    _downloads[f.id] = t;
    transfers.add(t);
    notifyListeners();
    // A listener can start or close a player when the progress row appears.
    final streaming = _streams[f.id];
    if (streaming != null && route(streaming) == core.FilesFetchPath.player) {
      // Being played as it comes: the rest is brought into the same chunks, not down a second time beside them.
      streaming.hold();
      t.state = TransferState.running;
      unawaited(streaming.whole((done, _) {
        t.done = done;
        _moved();
      }).then((path) {
        t.state = TransferState.done;
        _endDownload(t, path: path);
      }, onError: (Object e) => _endDownload(t, error: e is FilesError ? e : FilesError(0, '$e'))).whenComplete(streaming.close));
      return t._done!.future;
    }
    final api = _api(c);
    final links = _offers.readFrom(c, f, includeMembers);
    if (api == null && links == null) {
      _endDownload(t, error: FilesError.issue(core.FileIssue.missing));
    } else {
      t._download = DownloadHost(this, _fileSeat, t, api, links, includeMembers);
    }
    return t._done!.future;
  }

  /// Takes a download off the lists and tells whoever waits on [fetch]: [path] where it came, else [error].
  void _endDownload(Transfer t, {String? path, FilesError? error}) {
    if (_downloads[t.file?.id] == t) _downloads.remove(t.file?.id);
    transfers.remove(t);
    notifyListeners();
    final done = t._done!;
    if (done.isCompleted) return;
    if (path != null) {
      done.complete(path);
      diskCache.added();
    } else {
      // Nobody may be waiting: the error is still taken, so it is not one nobody handled.
      done.future.ignore();
      done.completeError(error ?? FilesError.issue(core.FileIssue.stopped));
    }
  }

  static void _deleteQuietly(String path) {
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// Videos' small pictures being made while they go up, by their upload.


  /// A small PNG of the picture or video at [path] ([kind] says which), no more than 160 across and 18 KB: what the list
  /// and grid show of it. A video's is a frame from its first minute.
  static Future<core.SmallPicture?> thumbnailOfFile(String path, FileKind kind, {int most = SpaceFile.maxThumb}) async {
    final route = core.filesThumbRoute(kind: kind.index, most: most);
    if (route == core.FileThumbRoute.skip) return null;
    try {
      if (route == core.FileThumbRoute.frame) {
        final frame = await videoFrame(path);
        return frame == null ? null : await thumbnailOf(frame, most: most);
      }
      final small = await core.fileThumbnail(path, most);
      return small.codec ? await codecThumbnail(await File(path).readAsBytes(), most) : small.made;
    } catch (_) {
      return null;
    }
  }

  /// A small PNG of the encoded picture [bytes], no more than 160 across and [most] bytes (18 KB).
  static Future<core.SmallPicture?> thumbnailOf(Uint8List bytes, {int most = SpaceFile.maxThumb}) async {
    if (core.filesThumbRoute(kind: FileKind.image.index, bytes: bytes.length, most: most) == core.FileThumbRoute.skip) return null;
    try {
      final small = await core.thumbnail(bytes, most);
      return small.codec ? await codecThumbnail(bytes, most) : small.made;
    } catch (_) {
      // A file goes up as well without one.
      return null;
    }
  }

  /// By the device's own codec: what the core leaves to it, such as a HEIC.
  @visibleForTesting
  static Future<core.SmallPicture?> codecThumbnail(Uint8List bytes, int most) async {
    try {
      final full = await ui.ImmutableBuffer.fromUint8List(bytes);
      final desc = await ui.ImageDescriptor.encoded(full);
      final w = desc.width, h = desc.height;
      desc.dispose();
      full.dispose();
      // Smaller still for a space's chat, whose message carries several in one packet ([most] below 18 KB).
      for (final target in core.filesThumbSizes(width: w, height: h, most: most)) {
        final codec = await ui.instantiateImageCodec(bytes, targetWidth: target.width, targetHeight: target.height);
        final frame = await codec.getNextFrame();
        final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
        frame.image.dispose();
        codec.dispose();
        if (data == null) return null;
        final png = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        if (png.length <= most) return (png: Uint8List.fromList(png), width: w, height: h);
      }
    } catch (_) {}
    return null;
  }
}

/// One space's files on this device.
class FilesSpace {
  FilesSpace._(this.channel, this._store);
  final VoiceChannel channel;
  final FilesStore _store;

  /// The log's last number this device has read.
  int seq = 0;
  List<LoggedOp> _log = const [];
  FilesList _list = FilesList.empty();

  /// What the relay last said of the space: how much it holds and may.
  FilesInfo? info;

  /// Why the list could not be read just now; it shows what was kept.
  FilesError? error;
  bool loading = false;

  /// Whether a list was ever had (from disk or the relay): an empty space and one not read yet look different.
  bool _kept = false;
  bool get ready => _kept;

  /// The poller and chat subscription are host handles. The core tracks visibility and retry timing.
  core.FileWatch? _watch;
  core.FileWatch _observe(core.FileWatchEvent event) =>
      _watch = core.filesWatch(previous: _watch, event: event, now: DateTime.now().microsecondsSinceEpoch);


  PacedTimer? _poller;
  StreamSubscription<Object?>? _sub;

  /// The reading under way, so two [refresh]es at once are one.
  Future<void>? _refreshing;

  /// The last entry read when this device first heard the relay say it takes `?after=` (FilesInfo.cas): a signed entry
  /// after it out of its place was moved by the relay (FilesList.read). Kept.
  int? _strictAfter;

  Map<String, SpaceFile> get files => _list.files;

  /// The log as this device holds it, each entry with how far it is believed.
  @visibleForTesting
  List<LoggedOp> get log => _log;
  Set<String> get folders => {..._list.folders};

  /// The folders right inside [parent] (null for the top), in order of their names; the files right in [folder]; and
  /// what is anywhere inside [path] (FilesList).
  List<String> subfolders(String? parent) => _list.subfolders(parent);
  Iterable<SpaceFile> filesIn(String? folder) => _list.filesIn(folder);
  Iterable<SpaceFile> filesUnder(String path) => _list.filesUnder(path);
  Iterable<String> foldersUnder(String path) => _list.foldersUnder(path);
  int get bytes => _list.bytes;
  (int, int) countsUnder(String path) => _list.countsUnder(path);
  bool hasFolder(String path) => _list.folders.contains(path);
  bool get hasFolders => _list.folders.isNotEmpty;

  /// Where this space's log, its last number and the relay's last word are kept between runs.
  File get _file => File('${_store._data().path}/spaces/${FileSeal.filesRoom(channel.seed)}.json');

  core.FileStamp? _stamp;

  void _load() {
    if (_store.browser) return;
    try {
      final rules = _store._rulesOf(channel);
      final saved = KeptLog.read(_file, FileSeal.filesRoom(channel.seed), channel.owner, rules);
      if (saved == null) return;
      _stamp = saved.stamp;
      _kept = true;
      _take(saved.view);
      _replayed = _revision(rules);
    } on FileSystemException {
      // The relay still has the log.
    } on FormatException {
      // An unreadable whole is replaced when the relay answers.
    }
  }

  String _held({bool restored = false}) => core.filesSnapshot(
    entries: restored ? const [] : [for (final entry in _log) entry.inCore],
    strict: _strictAfter,
    info: info?.encoded,
  )!;

  /// The core gives either the whole or the lines to append. The host can write several at once.
  late final KeptWriter _writer = KeptWriter(
    file: () => _file,
    snapshot: () => _keptLog.take(_held, _file.path),
    put: KeptLog.put,
    done: (data, written) {
      if (_keptLog.done(data, written)) _save();
    },
    wait: Duration(milliseconds: FilesStore._delays.quiet),
    most: Duration(milliseconds: FilesStore._delays.limit),
  );

  final _keptLog = KeptLog();

  /// Has the log written soon ([_writer]). Not once the store has let this space go ([_dispose]).
  void _save() {
    if (!_store.browser && !_gone) _writer.save();
  }

  /// Writes the log now (a test that reads the file after).
  @visibleForTesting
  void flushKept() {
    if (!_store.browser) _writer.flush();
  }

  /// Whether the log waits to be written (a test of a store that is let go).
  @visibleForTesting
  bool get keptWaiting => !_store.browser && _writer.waiting;

  Object? _replayed;

  Object _revision(FilesRules rules) => (_log, _strictAfter, channel.owner, rules.ownerId, rules.encoded);

  void _reread() {
    final rules = _store._rulesOf(channel);
    final revision = _revision(rules);
    if (_replayed == revision) return;
    _lastPage = null;
    _list = FilesList.read(_log, rules, owner: channel.owner, strictAfter: _strictAfter);
    _replayed = revision;
  }

  /// A read-only copy for the intervals before the signer or the live book is available.
  core.FilesHeld get _offline {
    final rules = _store._rulesOf(channel);
    return (
      entries: [for (final entry in _log) entry.inCore],
      owner: channel.owner,
      id: rules.ownerId,
      roster: rules.encoded,
      strict: _strictAfter,
      me: _store._meOf(channel) ?? '',
      own: Drive.isDrive(channel),
    );
  }

  Object get pageRevision => (_revision(_store._rulesOf(channel)), _store._meOf(channel), _deferred);

  // Keep only the most recent projection of the local log. Opening a
  // folder again need not send the log across the boundary and replay it.
  // A live book is always authoritative, even before its next notification.
  ({Object key, core.FilesPage page})? _lastPage;

  Future<core.FilesPage?> page(core.FilesLook look) {
    if (_seat != null && !_deferred && !_gone) return _livePage(look);
    if (_gone || look.calendar.isNotEmpty) return core.filesOfflinePage(_offline, look);
    final revision = pageRevision;
    final key = (revision, Drive.isDrive(channel), look.folder, look.kind, look.words, look.view, look.sort, look.allowed, look.transfers);
    final last = _lastPage;
    if (last != null && last.key == key) return SynchronousFuture(last.page);
    return core.filesOfflinePage(_offline, look).then((page) {
      if (!_gone && page != null && pageRevision == revision) _lastPage = (key: key, page: page);
      return page;
    });
  }

  Future<core.FilesPage?> _livePage(core.FilesLook look) async {
    try {
      final page = await (await _ready()).filesPage(_handle, look);
      if (page != null) return page;
    } on FilesError {
      // The kept log still has a page.
    }
    return core.filesOfflinePage(_offline, look);
  }

  Future<core.FilesMenu?> menu(String target, {required bool folder, required core.FilesDevice device}) async {
    if (_seat != null && !_deferred && !_gone) {
      try {
        return await (await _ready()).filesMenu(space: _handle, target: target, isFolder: folder, device: device);
      } on FilesError {
        // A file on disk can still be opened.
      }
    }
    return core.filesOfflineMenu(held: _offline, target: target, isFolder: folder, device: device);
  }

  AppCore? _seat;
  int _handle = 0, _next = 0;
  core.CorePart? _part;
  StreamSubscription<core.FileChanges>? _feed;
  final _pending = <int, Completer<FilesError?>>{};
  String? _shownRoster;
  late Future<bool> _begun;
  bool _deferred = false;


  String? _roster() => _store._rulesOf(channel).encoded;

  void _begin(core.Core running) {
    _stopTasks();
    final signer = _store._signerOf(channel);
    final start = core.filesBeginSpace(
      blend: channel.blend, circle: channel.circle, signer: signer != null,
      circles: _seat?.circles != null, kept: _kept, count: _log.length,
    );
    final group = start.group;
    if (start.defer || signer == null) {
      _deferred = true;
      _begun = Future.value(false);
      return;
    }
    _deferred = false;
    final circle = group == null ? null : _seat?.circles?.bySeed(group);
    final roomHash = circle == null ? null : NetCrypto.hex(NetCrypto.sha256(utf8.encode(circle.room)));
    _shownRoster = _roster();
    _shownInfo = info?.encoded;
    _staging = [];
    // Queue every part before the first read, upload or edit for this space.
    // The final turn checks that all entries arrived in order.
    var restored = 0;
    if (start.window != 0) {
      // Only a window of encoded operations lives here. The core takes as many as fit this turn.
      final batch = <String>[];
      while (restored < _log.length) {
        final page = _log.skip(restored + batch.length).take(start.window - batch.length);
        batch.addAll(core.filesLogLines([for (final op in page) op.inCore])!);
        final count = core.filesRestoreCount([for (final op in batch) op.length]);
        running.filesRestore(space: _handle, seed: channel.seed, from: restored, entries: batch.sublist(0, count)).ignore();
        batch.removeRange(0, count);
        restored += count;
      }
    }
    final held = _kept ? _held(restored: restored > 0) : '';
    _begun = running.filesBegin(space: _handle, room: (
      seed: channel.seed, owner: channel.owner, key: signer.publicKey,
      own: Drive.isDrive(channel), roster: _shownRoster, circle: group, roomHash: roomHash,
    ), held: held, restored: restored, stamp: _stamp);
    _stamp = null;
  }

  void _stopTasks() {
    for (final waiting in _pending.values) {
      waiting.complete(FilesError.issue(core.FileIssue.stopped));
    }
    _pending.clear();
  }

  void _connect() {
    if (_seat == null) {
      final seat = _seat = _store._fileSeat;
      _handle = seat.takeFiles(this);
      seat.running.add(_part = core.CorePart(begin: _begin));
      _feed = seat.running.filesShown(_handle).listen(_take);
    } else if (_deferred && !_gone) {
      _begin(_seat!.running);
    }
  }

  Future<core.Core> _ready() async {
    if (_gone || _store._signerOf(channel) == null) throw FilesError.issue(core.FileIssue.missing);
    _connect();
    if (_deferred) {
      _observe(core.FileWatchEvent.keys);
      throw FilesError.issue(core.FileIssue.keys);
    }
    final running = _seat!.running;
    if (!await _begun || _gone) throw FilesError.issue(core.FileIssue.stopped);
    final roster = _roster();
    if (roster != _shownRoster) {
      _shownRoster = roster;
      await running.filesRoster(space: _handle, owner: channel.owner, roster: roster);
    }
    if (_gone) throw FilesError.issue(core.FileIssue.stopped);
    return running;
  }

  Future<void> _task(Future<Object?> Function(core.Core, int) turn) async {
    final running = await _ready();
    if (_gone) throw FilesError.issue(core.FileIssue.stopped);
    final task = ++_next, waiting = _pending[task] = Completer<FilesError?>();
    try {
      if (await turn(running, task) == false) throw FilesError.issue(core.FileIssue.incomplete);
      final failure = await waiting.future;
      if (failure != null) throw failure;
    } finally {
      _pending.remove(task);
    }
  }

  String? _shownInfo;
  List<LoggedOp> _staging = [];

  void _take(core.FileChanges it) {
    if (_gone) return;
    final patch = core.filesDelta(
      part: it.part, staged: _staging.length, more: it.more,
      entries: it.entries.length, after: it.after, seq: seq,
    );
    if (patch == null) throw StateError('Incomplete files log.');
    if (patch.reset) _staging = [];
    switch (patch.apply) {
      case core.FileDelta.stage:
        _staging.addAll(it.entries.map(LoggedOp.fromCore));
        return;
      case core.FileDelta.finish:
        _staging.addAll(it.entries.map(LoggedOp.fromCore));
        _store._untold = true;
        _log = _staging;
        _staging = [];
      case core.FileDelta.splice:
        _store._untold = true;
        _log = [..._log.take(it.after), ...it.entries.map(LoggedOp.fromCore)];
      case core.FileDelta.same:
        break;
    }
    seq = _log.length;
    _strictAfter = it.strict;
    if (it.info case final text?) {
      if (_shownInfo != text) {
        _shownInfo = text;
        info = FilesInfo.fromCore(core.filesReadInfo(text));
        _store._untold = true;
      }
    }
    _lastPage = null;
    _list = _list.changed(it, _log);
    _waitKey(it.locked);
    if (it.keep case final write?) {
      _kept = true;
      if (!_store.browser) _keptLog.add(write);
      _save();
    }
  }

  Future<core.FileAnswer> request(core.FileRequest request, {UploadBody? piece}) async {
    final api = _store._api(channel);
    if (_gone || api == null) throw const core.CoreRefusal('Stopped.');
    return api.request(request, piece: piece);
  }

  Future<Uint8List> sign(Uint8List words) {
    final signer = _store._signerOf(channel);
    if (_gone || signer == null || _store.left(channel)) throw const core.CoreRefusal('Stopped.');
    return signer.sign(words);
  }

  void done(int task, core.FileFailure? failure) {
    final waiting = _pending.remove(task);
    if (waiting == null) return;
    final reason = failure == null ? null : core.filesFailure(failure.status, failure.message);
    waiting.complete(reason == null ? null : FilesError.fromCore(reason));
  }

  void tell(int seq) => _store._ping(channel, seq);
  void locked() => _waitKey(true);

  Future<void> _append(String? op) async {
    await _task((running, task) => running.filesWrite(space: _handle, task: task, entry: op));
    _store._changed();
  }

  Future<void> refresh() => _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _catchUp(int? target) async {
    final pending = _refreshing;
    if (pending != null) await pending;
    if (!_gone && core.filesNotice(target, seq)) await refresh();
  }

  Future<void> _refresh() async {
    if (_store._api(channel) == null) {
      final failure = core.filesOffline(_kept);
      error = failure == null ? null : FilesError.fromCore(failure);
      _observe(core.FileWatchEvent.missing);
      _reread();
      _store._changed();
      return;
    }
    loading = true;
    _observe(core.FileWatchEvent.reading);
    _store._changed();
    try {
      await _task((running, task) => running.filesRead(_handle, task));
      error = null;
      _kept = true;
    } on FilesError catch (e) {
      error = e;
    } finally {
      loading = false;
      _store._changed();
    }
  }

  bool get waitingForKey => _keySub != null;
  StreamSubscription<String>? _keySub;

  void _waitKey(bool waiting) {
    final circle = channel.circle, k = _store.circleKeys;
    if (!waiting || circle == null || k == null) {
      _keySub?.cancel();
      _keySub = null;
      return;
    }
    k.missing(circle);
    _keySub ??= k.taken.where((s) => s == circle).listen((_) {
      if (!_gone) unawaited(_catchUp(null));
    });
  }

  /// Listens in the space's chat room for others saying the log has grown.
  void _listen() {
    if (_sub != null) return;
    final route = _store._route();
    if (route == null) return;
    _sub = route.packets.where((p) => p.room == channel.chatRoom).listen((p) {
      final clear = NetCrypto.open(channel.key, p.bytes);
      if (clear == null) return;
      final ping = core.filesHeard(clear);
      if (ping != null) unawaited(_catchUp(ping.seq));
    });
  }

  /// The store has let this space go ([FilesStore.clear]).
  bool _gone = false;

  /// Let go: no more polling or listening, and nothing more written. A log that waited to be written is not, and a
  /// reading still under way has none written as it ends ([_save]). Whoever lets the store go may delete its folder
  /// next ([FilesStore.wipe]: signed out with everything deleted), and the log was written back into it a moment after.
  void _dispose() {
    _gone = true;
    _staging = [];
    _stopTasks();
    _feed?.cancel();
    if (_seat case final seat?) {
      seat.running.remove(_part!);
      seat.releaseFiles(_handle);
      seat.running.filesEnd(_handle).ignore();
    }
    _poller?.cancel();
    _sub?.cancel();
    _keySub?.cancel();
    if (!_store.browser) _writer.cancel();
  }

  /// Once a log that was being written as this was let go has landed.
  Future<void> get _settled => _store.browser ? Future<void>.value() : _writer.settled;
}

/// Where a transfer stands. `waiting` is an upload that is tried again by itself (no relay, or the relay failing);
/// `failed` stays until the person tries again.
enum TransferState { queued, running, waiting, failed, done }

/// A file going up or coming down: how far it has got.
class Transfer {
  Transfer._up({required this.space, required String this.path, required this.name, required this.size, required this.mime, this.folder, this.owned = false})
      : up = true,
        file = null,
        source = null,
        id = core.filesTransferKey(seed: space.seed, item: path, at: DateTime.now().microsecondsSinceEpoch);

  /// An upload of a file that is no path here ([FilesStore.uploadSources]): a browser's.
  Transfer._source({required this.space, required FileSource this.source, required this.name, required this.size, required this.mime, this.folder})
      : up = true,
        file = null,
        path = null,
        owned = false,
        id = core.filesTransferKey(seed: space.seed, item: source.name, at: DateTime.now().microsecondsSinceEpoch);

  Transfer._down({required this.space, required SpaceFile this.file})
      : up = false,
        path = null,
        source = null,
        name = file.name,
        size = file.size,
        mime = file.mime,
        folder = file.folder,
        owned = false,
        id = core.filesTransferKey(seed: space.seed, item: file.id),
        _done = Completer<String>();

  /// For a picture or a test: one shown part way.
  @visibleForTesting
  Transfer.shown({required this.space, required this.name, required this.size, this.done = 0, this.up = true, this.state = TransferState.running, this.error, this.retryable = true})
      : path = null,
        source = null,
        file = null,
        mime = FileKind.mimeOf(name),
        folder = null,
        owned = false,
        id = core.filesTransferKey(seed: space.seed, item: name);

  /// Which transfer this is, for a list's key.
  final String id;

  /// Going up (true) or coming down. An upload has a [path], a download a [file].
  final bool up;
  final VoiceChannel space;
  final String? path;

  /// What an upload of no path reads from ([Transfer._source]).
  final FileSource? source;
  final SpaceFile? file;
  final String name;
  final int size;
  final String mime;
  final String? folder;

  /// The file at [path] is a copy the app made (a phone's pick): deleted or moved into the cache once it is up.
  final bool owned;

  /// Bytes of the file gone up or come down so far.
  int done = 0;
  TransferState state = TransferState.queued;

  /// Why it stopped, or what it is waiting for.
  String? error;

  /// What it is doing before it moves (hashing a big file).
  String? status;
  int tries = 0;

  // An upload's sealing, kept so it picks up where it was.
  String? sha;
  Uint8List? fileKey;
  Uint8List? prefix;
  String? blob;
  Uint8List? thumb;
  int width = 0, height = 0;

  /// When the file was last changed as it was sealed: a file changed since is not sent on.
  int? modified;

  /// A file for a message in a space's chat ([FilesStore.upload]): kept off the queue on disk and out of the Files
  /// screen, and written in no list. Its small picture no more than [thumbMost] bytes, the name it goes under, what
  /// waits for it, and what it came to.
  bool chat = false;
  int thumbMost = SpaceFile.maxThumb;
  String? chatName;
  Completer<SpaceFile>? _chatDone;
  SpaceFile? _chatFile;

  /// Stopped by the person ([FilesStore.cancel]): whatever is running for it gives up at its next step.
  bool _cancel = false;

  int? _handle;

  /// A download's path once it has come, for whoever waits on [FilesStore.fetch].
  Completer<String>? _done;
  DownloadHost? _download;

  double get progress => core.filesProgress(done: done, size: size, state: core.UploadState.values[state.index]);

  /// Whether trying again could mend a failure: not for a file over the limit or a space without the room for it.
  bool retryable = true;

  /// Stopped for [why], until the person tries again.
  void _fail(String why, {bool retryable = true}) {
    state = TransferState.failed;
    status = null;
    error = why;
    this.retryable = retryable;
  }

  String? _other;

  core.UploadView get _view => (
    handle: _handle ?? 0, state: core.UploadState.values[state.index], retryable: retryable,
    error: error, done: done, tries: tries, blob: blob,
  );

  core.UploadRecord _record() => (
    channel: core.uploadChannel(space.wire),
    path: path, name: name, size: size, mime: mime, folder: folder, owned: owned,
    sha: sha, key: fileKey, prefix: prefix, blob: blob, modified: modified,
    thumb: thumb, width: width, height: height, error: core.filesSavedError(core.UploadState.values[state.index], error),
    retryable: retryable, other: _other,
  );

  static Transfer? _fromRecord(core.UploadRecord record) {
    final channel = core.uploadRoom(record.channel);
    if (channel == null || record.path == null) return null;
    final c = VoiceChannel.of(channel);
    final t = Transfer._up(space: c, path: record.path!, name: record.name, size: record.size, mime: record.mime, folder: record.folder, owned: record.owned)
      ..sha = record.sha
      ..fileKey = record.key
      ..prefix = record.prefix
      ..blob = record.blob
      ..modified = record.modified
      ..thumb = record.thumb
      ..width = record.width
      ..height = record.height
      .._other = record.other;
    if (record.error case final why?) t._fail(why, retryable: record.retryable);
    return t;
  }
}
