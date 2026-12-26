import '../app/app_seen.dart';
import '../app_core.dart';
import 'video_frame.dart';
import '../circles/circles.dart' show Circles, CirclePerm;
import '../circles/circle_keys.dart' show CircleKeys;
import '../l10n/words.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../platform_info.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../desktop/profile.dart' show DeskProfile;
import '../inbox/kept_writer.dart';
import '../me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/file_seal.dart';
import '../net/hub_carrier.dart' show NetSigner;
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
import 'local_thumbs.dart' show LocalThumbs;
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
    void Function(VoiceChannel c, String words)? announce,
    this.thumbnails = true,
    this.piece = 16,
    this.poll = const Duration(seconds: 45),
    bool? browser,
    FilesHttp Function()? http,
  })  : browser = browser ?? kIsWeb,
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
    required Directory data,
    Directory? cache,
    VoiceRoute? route,
    FilesRules Function(VoiceChannel c)? rules,
    Roster? Function(VoiceChannel c)? roster,
    String name = 'Tester',
    int piece = 16,
    Duration poll = const Duration(seconds: 45),
    void Function(VoiceChannel c, String words)? announce,
    bool browser = false,
    FilesHttp Function()? http,
  }) =>
      FilesStore._(
        base: () => base,
        signer: () => signer,
        me: () => signer.id,
        data: () => data,
        cache: () => cache ?? Directory('${data.path}/cache'),
        route: () => route,
        rules: rules ?? (c) => roster?.call(c) == null ? OwnerRules(_ownerId(c)) : RosterRules(roster!(c)!),
        roster: roster ?? (_) => null,
        myName: () => name,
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
  final int piece;

  /// How often an open space reads its log again, besides when it is told the log has grown.
  final Duration poll;

  /// What signs this device's writes to [c], and the id they go under: the install's hub key, but for an account's
  /// drive (lib/files/drive.dart, GMFB-37), which every device of the account writes to with the one key the drive's
  /// seed makes, so the relay knows them all as the drive's owner.
  NetSigner? _signerOf(VoiceChannel c) => Drive.signerOf(c) ?? _signer();

  /// The circle keys a circle's Files space's log is sealed under (D10): the app's own unless a test gives its own.
  CircleKeys? get circleKeys => _circleKeys ?? CircleKeys.app;
  set circleKeys(CircleKeys? k) => _circleKeys = k;
  CircleKeys? _circleKeys;

  AppCore? _alone;
  AppCore get _fileSeat => circleKeys?.seat ?? (_alone ??= AppCore());

  String? _meOf(VoiceChannel c) => Drive.signerOf(c)?.id ?? _me();

  /// [c]'s rules: its roster's, but for an account's drive, which has no room and no roster: every device of the
  /// account is its owner.
  FilesRules _rulesOf(VoiceChannel c) {
    final drive = Drive.signerOf(c);
    return drive == null ? _rules(c) : OwnerRules(drive.id);
  }

  /// The hub id of [c]'s owner, from the owner's public key; null for a space with no owner (one from before roles).
  static String? _ownerId(VoiceChannel c) => c.owner.isEmpty ? null : NetCrypto.idOf(NetCrypto.unhex(c.owner));

  /// Whether a roster checked out for an owner: each is a few signatures to check, and the same rosters come round on
  /// every reading of a log. Known by what its signature covers and the signature itself, never the signature alone:
  /// keyed by the signature's text, a member could
  /// put a changed roster in the log under the real one's signature and have it believed from here unchecked.
  static final Map<String, bool> _believed = {};
  static const _believedMost = 4096;

  /// Only a signature written the one way the app writes it (64 bytes as 128 lower-case hex): NetCrypto.unhex takes
  /// capitals and drops an odd last letter, so one signature could be written many ways, each a roster to check again.
  static final _sigHex = RegExp(r'^[0-9a-f]{128}$');

  static bool _trustedFor(Roster r, String owner) {
    final sig = r.sig;
    if (sig == null || owner.isEmpty || !_sigHex.hasMatch(sig)) return false;
    final key = '$owner:${NetCrypto.hex(NetCrypto.sha256(r.signed))}:$sig';
    final had = _believed.remove(key);
    if (had != null) return _believed[key] = had;
    // The oldest goes, one at a time: emptied all at once, a log of many rosters would have each checked again.
    while (_believed.length >= _believedMost) {
      _believed.remove(_believed.keys.first);
    }
    return _believed[key] = core.filesTrusted(jsonEncode(r.toJson()), owner);
  }

  /// [c]'s roster as this device holds it, where it is signed and believed for [c]'s owner; null for a roster no one has
  /// signed yet (a space's first) or none at all.
  Roster? _trusted(VoiceChannel c) {
    // A drive has no room, so no roster (and asking for one would make a room for it).
    if (Drive.isDrive(c)) return null;
    final r = _roster(c);
    return r != null && _trustedFor(r, c.owner) ? r : null;
  }

  /// What a roster carried in [c]'s log says, where it is believed for [c]'s owner after [previous] (FilesList.read).
  BelievedRoster? _logged(VoiceChannel c, Object? j, BelievedRoster? previous) {
    final r = Roster.fromJson(j);
    if (r == null || !_trustedFor(r, c.owner)) return null;
    final last = previous?.held;
    if (!chained(r, last is Roster ? last : null, _trusted(c))) return null;
    return (version: r.version, rules: RosterRules(r), held: r);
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

  /// [r] as the relay checks it (services/relay/lib/files_roster.dart): the bytes its author signed, and the signature. Sent only
  /// with the delete of someone else's file that needs it.
  static Map<String, Object?> _proof(Roster r) => {'r': base64Encode(r.signed), 's': r.sig};

  /// What this person is called beside a file they add: the name a hangout room has for them, else the profile's.
  static String _myNameOf() {
    final v = Voice.instance;
    // What this device's hangout rooms are told it is called.
    for (final c in v.channels) {
      final room = v.hangoutFor(c);
      if (room != null && room.name.isNotEmpty) return room.name;
    }
    final me = Me.instance;
    return me.shownName;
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

  bool _cacheInUse(String id) {
    if (_downloads.containsKey(id) || _streams.containsKey(id)) return true;
    // An upload may be a re-share of a previous download. Keep its source
    // available even if it is waiting to resume after a failed connection.
    return transfers.any((t) => t.up && t.state != TransferState.done &&
        (t.blob == id || t.path?.replaceAll('\\', '/').contains('/$id/') == true));
  }

  /// The space [c]'s files as this device has them.
  FilesSpace of(VoiceChannel c) => _spaces.putIfAbsent(c.seed, () => FilesSpace._(c, this).._load());

  /// How many files [c] holds, where its list is already held on this device (opened or read once); null where not.
  /// Reads nothing from disk, so a circle's list can show it on every rebuild.
  int? heldCount(VoiceChannel c) {
    final s = _spaces[c.seed];
    return s == null || !s.ready ? null : s.files.length;
  }

  /// A missing count alone can also mean this space hasn't been opened.
  bool loadingCount(VoiceChannel c) {
    final s = _spaces[c.seed];
    return s != null && s.loading && !s.ready;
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
    final stopped = diskCache.stop();
    if (_started && identical(this, instance)) Voice.instance.removeListener(_voiceChanged);
    final gone = _spaces.values.toList();
    for (final s in gone) {
      s._dispose();
    }
    _spaces.clear();
    final alone = _alone;
    _alone = null;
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
  /// account signed in to here again holds its drive again ([_keepDrive]).
  bool left(VoiceChannel c) => _left.contains(c.seed);

  /// This device is out of its account (Account._forgetHere: removed from another device, or signed out): the
  /// account's drive is let go of at once. What was going up to it or coming down from it stops, and is taken off the
  /// queue kept on disk, which holds the drive's seed and would go on signing as the drive after a restart; its list is
  /// no longer read or listened for; and for the rest of this run nothing is asked of the relay as that drive, by a
  /// page left open on it either ([left]). A blob half sent is left for the relay to sweep: asking for it to be
  /// deleted would be one more thing done as the account. The files brought down stay unless the device is wiped
  /// ([wipe]). (The audit of 2026-12-12: none of this was done, so a device taken off went on listing My files and
  /// sending what waited.)
  Future<void> leaveDrives() async {
    _leaving++;
    final drives = {
      for (final s in _spaces.values) if (Drive.isDrive(s.channel)) s.channel.seed,
      for (final t in transfers) if (Drive.isDrive(t.space)) t.space.seed,
    };
    for (final seed in drives) {
      _left.add(seed);
    }
    final stopped = [for (final t in transfers) if (drives.contains(t.space.seed)) t];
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
    _driveKept = false;
    _driveTried = DateTime.fromMillisecondsSinceEpoch(0);
    notifyListeners();
    // The queue on disk: as it is now where it was read this run, and otherwise with every drive's uploads taken out
    // (no account is signed in, so none of them is anyone's here).
    if (_uploads != null) {
      if (stopped.isNotEmpty) await _uploads?.leave(drives);
    } else if (!browser) {
      try {
        final f = File('${_data().path}/queue.json');
        if (f.existsSync()) {
          final was = jsonDecode(await f.readAsString()) as List;
          final kept = [
            for (final j in was)
              if (Transfer._fromJson(j) case final t? when !Drive.isDrive(t.space)) j,
          ];
          if (kept.length != was.length) {
            for (final j in was) {
              final t = Transfer._fromJson(j);
              if (t != null && Drive.isDrive(t.space)) _left.add(t.space.seed);
            }
            final tmp = File('${f.path}.tmp');
            await tmp.writeAsString(jsonEncode(kept));
            await tmp.rename(f.path);
          }
        }
      } catch (_) {}
    }
    await Future.wait([...closing, for (final s in gone) s._settled]);
  }

  /// Picks up what was going up when the app last closed.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    final leaving = _leaving;
    try {
      // A browser keeps no queue: what it was sending stopped with the tab.
      final f = browser ? null : File('${_data().path}/queue.json');
      if (f != null && f.existsSync()) {
        for (final j in (jsonDecode(await f.readAsString()) as List)) {
          final t = Transfer._fromJson(j);
          if (t != null && !transfers.any((x) => x.id == t.id)) transfers.add(t);
        }
      }
    } catch (_) {}
    // Out of the account while the queue was being read ([leaveDrives] found none of it here yet): what waited for its
    // drive is not picked up.
    if (leaving != _leaving) await leaveDrives();
    if (transfers.isNotEmpty) {
      notifyListeners();
      _pump();
    }
    // The relay coming (or a computer's own hub connecting): what waited for it goes on.
    if (!_started) return;
    if (identical(this, instance)) Voice.instance.addListener(_voiceChanged);
    await diskCache.start();
  }

  /// Voice changed (the relay came, a roster moved): open spaces listen and read again, and uploads that waited for
  /// the relay go back on the queue.
  void _voiceChanged() {
    if (_base() == null) return;
    _rosterMoved();
    _keepDrive();
    for (final s in _spaces.values.where((s) => s._holds > 0)) {
      s._listen();
      // Voice says something changed many times a minute: an unreachable relay is asked again at most every ten seconds.
      final due = DateTime.now().difference(s._tried) > const Duration(seconds: 10);
      if (s._waiting || (due && s.error != null && s.error!.offline)) unawaited(s.refresh());
    }
    if (transfers.any((t) => t.up && t.state == TransferState.waiting)) _uploads?.back();
  }

  /// When the account's drive was last looked at this run ([_keepDrive]), and whether that is done with for the run.
  DateTime _driveTried = DateTime.fromMillisecondsSinceEpoch(0);
  bool _driveKept = false;

  /// Looks at the account's drive on the relay once a run, as the relay comes ([touch]): the relay lets a space go that
  /// nobody has opened for ninety days, and nobody else will open this one (GMFB-37). Done with for the run once the
  /// relay has answered for it, or where no account is signed in to here; a relay out of reach, or a drive never made,
  /// is asked again in ten minutes at the soonest.
  void _keepDrive() {
    if (_driveKept || DateTime.now().difference(_driveTried) < const Duration(minutes: 10)) return;
    _driveTried = DateTime.now();
    unawaited(() async {
      final leaving = _leaving;
      final c = await Drive.mine();
      // An account signed in to here holds its drive, whatever was left before (not one left while this was read).
      if (c != null && leaving == _leaving) _left.remove(c.seed);
      if (c == null || await touch(c)) _driveKept = true;
    }());
  }

  Timer? _notifySoon;

  /// Told of everything the store's own listeners are but how far a transfer has got ([_moved]: up to eight times a
  /// second for as long as one goes): for a page that draws much besides.
  Listenable get changes => _changes;
  final _Changes _changes = _Changes();

  /// Something else changed and nobody was told: what the relay says of a space, its list begun again, or an upload's id
  /// there ([unfinished] goes by it). The next [_moved] tells [changes] of it too.
  bool _untold = false;

  @override
  void notifyListeners() {
    _seen.clear();
    _untold = false;
    super.notifyListeners();
    _changes.tell();
  }

  void _changed() => notifyListeners();

  /// Told at most every 120 ms while a transfer moves.
  void _moved() {
    _notifySoon ??= Timer(const Duration(milliseconds: 120), () {
      _notifySoon = null;
      if (_untold) return notifyListeners();
      // Only how far it has got: every file is where it was ([cachedSeen]).
      super.notifyListeners();
    });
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
    s._holds++;
    s._listen();
    // Not with the app put away: nobody is looking at the list, and it is read again as the app comes back.
    s._poller ??= PacedTimer(poll, null, () => unawaited(s.refresh()));
    await s.refresh();
  }

  /// Ends one [open] of [c]: when the last one goes, the polling and the listening stop.
  void close(VoiceChannel c) {
    final s = _spaces[c.seed];
    if (s == null || s._holds == 0) return;
    if (--s._holds == 0) {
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
    return () => !left(c) && owner == _meOf(c) && canUpload(c);
  }

  /// Whether this device may add files to [c].
  bool canUpload(VoiceChannel c) {
    final me = _meOf(c);
    // In a circle, as its roles say too (lib/circles: CirclePerm.files).
    if (!Circles.instance.allows(c, CirclePerm.files)) return false;
    return me == null || _rulesOf(c).mayAdd(me);
  }

  /// Whether this device may rename, move or remove [f].
  bool canChange(VoiceChannel c, SpaceFile f) {
    final me = _meOf(c);
    return me != null && _rulesOf(c).mayChange(me, f);
  }

  /// Whether this device may make, move and remove folders in [c].
  bool canFolder(VoiceChannel c) {
    final me = _meOf(c);
    return me != null && _rulesOf(c).mayFolder(me);
  }

  // --- the log -----------------------------------------------------------------------------------------------------

  /// Adds [op] to [c]'s log, reads the list again and tells the others. False, with the space's error set, where it
  /// couldn't.
  Future<bool> _write(VoiceChannel c, Map<String, Object?> op) async {
    final api = _api(c);
    final s = of(c);
    if (api == null) {
      s.error = FilesError(0, 'Not connected to the relay yet.');
      notifyListeners();
      return false;
    }
    try {
      await s._append(op);
      return true;
    } on FilesError catch (e) {
      s.error = e;
      notifyListeners();
      return false;
    }
  }

  /// The roster revision each Files space was last looked at under ([_rosterMoved]), by seed.
  final Map<String, int> _rosterSeen = {};

  /// A Files space's roster changed on this device while the app runs, where this device signs rosters (the owner's or
  /// an admin's): the relay and the log hear of it now, not when someone next opens or writes to the space. Until
  /// then a demoted or banned moderator's device
  /// could sign under the roster from before, and its deletes would be judged by that roster for good.
  void _rosterMoved() {
    final v = Voice.instance;
    final me = _me();
    if (me == null || _base() == null) return;
    for (final c in v.channels) {
      if (c.kind != SpaceKind.files) continue;
      // Only a room already made: a roster changes through its room, and none is made here for every space.
      final r = v.heldHangout(c)?.roster;
      if (r == null || r.sig == null) continue;
      final seen = _rosterSeen[c.seed];
      _rosterSeen[c.seed] = math.max(r.version, seen ?? -1);
      // The first look this run only notes it: what a space held at launch reaches the relay when it is opened.
      if (seen == null || r.version <= seen) continue;
      if (!r.canManage(me)) continue;
      unawaited(pushRoster(c));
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
      if (roster.version > s._list.rosterVersion) {
        await s._append(null);
      }
    } on FilesError catch (_) {
      // Tried again on the next write or opening.
    }
  }

  /// Tells everyone with [c] open that its log has [seq] now.
  void _ping(VoiceChannel c, int seq) {
    // A drive has no chat room to say it in: the account's other devices read its list as they open it, and every
    // [poll] while it shows.
    if (Drive.isDrive(c)) return;
    try {
      _route()?.send(c.chatRoom, NetCrypto.seal(c.key, utf8.encode(jsonEncode({'t': 'files', 'seq': seq}))));
    } catch (_) {}
  }

  /// Renames [f] for everyone. False where the name is empty or the same, or this device may not change the file.
  Future<bool> rename(VoiceChannel c, SpaceFile f, String name) async {
    final n = SpaceFile.cleanName(name);
    if (n.isEmpty || n == f.name || !canChange(c, f)) return false;
    return _write(c, FileOp.rename(f.id, n));
  }

  /// Moves [f] into [folder] (null for the top) for everyone.
  Future<bool> move(VoiceChannel c, SpaceFile f, String? folder) async {
    final d = SpaceFile.cleanFolder(folder);
    if (d == f.folder || !canChange(c, f)) return false;
    return _write(c, FileOp.move(f.id, d));
  }

  /// Makes the folder [name] in [parent] (null for the top), empty. No deeper than [SpaceFile.maxDepth], and not one
  /// there already.
  Future<bool> newFolder(VoiceChannel c, String name, {String? parent}) async {
    final top = SpaceFile.cleanFolder(parent);
    final d = SpaceFile.joinFolder(top, name);
    if (d == null || of(c).folders.contains(d)) return false;
    if (SpaceFile.folderNames(top).length + SpaceFile.folderNames(SpaceFile.cleanFolder(name)).length > SpaceFile.maxDepth) return false;
    return _write(c, FileOp.folder(d));
  }

  /// Why the folder [from] can't be moved to [to] (null: emptied into the folder it is in), in words; null where it can.
  /// Every device reads a `mvdir` the same way and lets it through only whole (FilesList.read), so what it would refuse
  /// is refused here first, in words.
  String? whyNotMoveFolder(VoiceChannel c, String from, String? to) {
    final s = of(c);
    if (!canFolder(c)) return 'Your role here can\'t change folders.';
    if (!s.folders.contains(from)) return 'That folder isn\'t here any more.';
    if (to != null && SpaceFile.inFolder(to, from)) return 'A folder can\'t go inside itself.';
    if (to != null && s.folders.contains(to)) return 'There\'s already a folder called ${SpaceFile.folderName(to)} there.';
    final base = SpaceFile.folderNames(to ?? SpaceFile.folderParent(from)).length;
    final from0 = SpaceFile.folderNames(from).length;
    final deepest = [from, ...s._list.foldersUnder(from)].fold(0, (n, p) => math.max(n, SpaceFile.folderNames(p).length - from0));
    if (base + deepest > SpaceFile.maxDepth) return 'Folders go at most ${SpaceFile.maxDepth} deep.';
    if (s._list.filesUnder(from).any((f) => !canChange(c, f))) return 'Some of the files in it are someone else\'s, and only they or someone who manages files can move them.';
    return null;
  }

  /// Moves the folder [from], with all it holds, to [to] (a path; null empties it into the folder it is in). A rename is
  /// a move to another name in the same folder ([renameFolder]).
  Future<bool> moveFolder(VoiceChannel c, String from, String? to) async {
    final d = to == null ? null : SpaceFile.cleanFolder(to);
    if ((to != null && d == null) || d == from || whyNotMoveFolder(c, from, d) != null) return false;
    return _write(c, FileOp.moveFolder(from, d));
  }

  /// Renames the folder at [path] to [name] (one name, no slash), leaving it in the folder it is in.
  Future<bool> renameFolder(VoiceChannel c, String path, String name) async {
    final n = SpaceFile.cleanFolder(name);
    if (n == null || n.contains('/')) return false;
    return moveFolder(c, path, SpaceFile.joinFolder(SpaceFile.folderParent(path), n));
  }

  /// Lets the folder at [path] go. One that holds nothing simply goes; what one holds is either moved up into the
  /// folder it is in ([deleteFiles] false: its files and folders go up a level, kept) or deleted, file by file, for
  /// everyone ([deleteFiles] true) before it goes.
  Future<bool> removeFolder(VoiceChannel c, String path, {bool deleteFiles = false}) async {
    final s = of(c);
    final inside = s._list.filesUnder(path).toList();
    final subs = s._list.foldersUnder(path).toList();
    if (inside.isEmpty && subs.isEmpty) return _write(c, FileOp.unfolder(path));
    if (!deleteFiles) return moveFolder(c, path, null);
    if (inside.any((f) => !canChange(c, f))) return false;
    for (final f in inside) {
      if (!await delete(c, of(c).files[f.id] ?? f)) return false;
    }
    return _write(c, FileOp.unfolder(path));
  }

  /// Removes [f] from the list, and its sealed blob from the relay: whoever added it and the space's owner by who they
  /// are; someone with Manage files above the uploader by showing the relay the space's roster, which it checks the
  /// way every device does (services/relay/lib/files_roster.dart). Before, a moderator's delete only took the file off the
  /// list, and the blob stayed until the space went
  /// unused. A relay from before rosters still keeps the blob then (it says no, and that is no matter here).
  Future<bool> delete(VoiceChannel c, SpaceFile f) async {
    if (!canChange(c, f)) return false;
    final ok = await _write(c, FileOp.delete(f.id));
    if (!ok) return false;
    _forgetCached(f);
    return true;
  }

  // --- unfinished uploads ------------------------------------------------------------------------------------------

  /// Uploads to [c] the relay holds part of that nothing on this device is sending or can pick up: another device's,
  /// one this device's queue lost (a file sent from a space's chat is never kept on the queue), or one from before an
  /// app was reinstalled. Each
  /// holds its room until it is removed or the relay lets it go, a day after its last piece. One this device's queue
  /// still has shows as its transfer instead, which goes on by itself or with Try again.
  List<FilesPart> unfinished(VoiceChannel c) {
    final held = {for (final t in transfers) if (t.blob != null && t.space.seed == c.seed) t.blob};
    return [for (final p in of(c).info?.parts ?? const <FilesPart>[]) if (!held.contains(p.id)) p];
  }

  /// [p] as a file in the list would be, for the space's rules (who may remove it).
  SpaceFile _asFile(FilesPart p) => SpaceFile(id: p.id, name: '', size: p.size, mime: '', sha: '', key: Uint8List(32), prefix: Uint8List(8), by: p.by, byName: '', at: p.at.millisecondsSinceEpoch);

  /// Whether this device may let [p] go: whoever started it, the space's owner, or someone whose role may remove it.
  bool canRemoveUnfinished(VoiceChannel c, FilesPart p) => canChange(c, _asFile(p));

  /// Who started [p], as the space's list names them ("you" for this install), or null where it doesn't.
  String? unfinishedBy(VoiceChannel c, FilesPart p) {
    if (p.by == _meOf(c)) return 'you';
    for (final f in of(c).files.values) {
      if (f.by == p.by && f.byName.isNotEmpty) return f.byName;
    }
    return null;
  }

  /// Lets [p] go on the relay, freeing its room, as [delete] does a file's blob (the roster shown where it isn't this
  /// device's or the owner's). Whether the relay let it go.
  Future<bool> removeUnfinished(VoiceChannel c, FilesPart p) async {
    if (!canRemoveUnfinished(c, p)) return false;
    final api = _api(c);
    if (api == null) return false;
    final me = _meOf(c);
    final roster = me == p.by || me == _ownerId(c) ? null : _trusted(c);
    try {
      await api.deleteBlob(p.id, roster: roster == null ? null : _proof(roster));
    } on FilesError catch (e) {
      // Already gone (finished elsewhere, or let go by the relay meanwhile): what was wanted.
      if (e.status != HttpStatus.notFound) return false;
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
      final name = SpaceFile.cleanName(p.split(PlatformInfo.pathSeparator).last.split('/').last);
      transfers.add(Transfer._up(
        space: c,
        path: p,
        name: name.isEmpty ? 'File' : name,
        size: f.lengthSync(),
        mime: FileKind.mimeOf(name),
        folder: SpaceFile.cleanFolder(folder),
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
      final name = SpaceFile.cleanName(src.name.split('/').last.split(r'\\').last);
      final shown = name.isEmpty ? 'File' : name;
      transfers.add(Transfer._source(
        space: c,
        source: src,
        name: shown,
        size: src.size,
        mime: FileKind.mimeOf(shown),
        folder: SpaceFile.cleanFolder(folder),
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
      if (t.owned) {
        await File(t.path!).rename(at.path);
      } else if (t.size <= 64 << 20) {
        await File(t.path!).copy(at.path);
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
    if (had is Transfer && had._chatFile != null) return Future.value(had._chatFile);
    final done = Completer<SpaceFile>();
    final Transfer t;
    if (had is Transfer && transfers.contains(had)) {
      // Asked again after it stopped: it goes on from where the relay says it got to.
      t = had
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
    (double, String?, bool)? told;
    void watch({bool failed = false}) {
      f.progress = t.progress;
      f.waiting = t.state == TransferState.waiting ? (t.error ?? 'Waiting for the relay') : null;
      f.retryable = t.retryable;
      final now = (f.progress, f.waiting, f.retryable);
      if (now == told && !failed) return;
      told = now;
      moved();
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

  /// Where [f] is kept on this device once it has come down: a folder of its own, under its own name.
  String cachedPath(SpaceFile f) => '${_cache().path}/${f.id}/${f.name.replaceAll(_unsafe, '_')}';
  static final _unsafe = RegExp(r'[/\\:]');

  /// Where [f] is written while it comes down ([_runDownload]).
  String _partPath(SpaceFile f) => '${_cache().path}/${f.id}.part';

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
    final p = cachedPath(f);
    if (File(p).existsSync()) return p;
    // Renamed since it came down: the one there under its old name.
    final dir = Directory('${_cache().path}/${f.id}');
    if (!dir.existsSync()) return null;
    final other = dir.listSync().whereType<File>().firstOrNull;
    if (other == null) return null;
    try {
      return other.renameSync(p).path;
    } catch (_) {
      return other.path;
    }
  }

  /// Deletes all this device keeps of [f]: the file that came down, a part of one, and what a stream kept of it.
  void _forgetCached(SpaceFile f) {
    if (browser) {
      final url = _held.remove(f.id);
      if (url != null) HeldFiles.release(url);
      return;
    }
    try {
      final dir = Directory('${_cache().path}/${f.id}');
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
    _seen.remove(f.id);
    _deleteQuietly(_partPath(f));
    _deleteQuietly('${_cache().path}/${f.id}.stream');
    _deleteQuietly('${_cache().path}/${f.id}.chunks');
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
      file: f,
      cacheDir: _cache(),
      assembledPath: cachedPath(f),
      read: (start, end) async {
        final api = _api(c);
        if (api == null) throw FilesError(0, 'Not connected to the relay yet.');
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
  Future<String> fetch(VoiceChannel c, SpaceFile f) {
    final have = cached(f);
    if (have != null) return Future.value(have);
    final going = _downloads[f.id];
    if (going != null) return going._done!.future;
    final t = Transfer._down(space: c, file: f);
    _downloads[f.id] = t;
    transfers.add(t);
    notifyListeners();
    final streaming = _streams[f.id];
    if (streaming != null && !streaming.closed) {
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
    if (api == null) {
      _endDownload(t, error: FilesError(0, 'Not connected to the relay yet.'));
    } else {
      t._download = DownloadHost(this, _fileSeat, t, api);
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
      done.completeError(error ?? FilesError(0, 'Stopped.'));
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
    if (most <= 0) return null;
    try {
      if (kind == FileKind.video) {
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
    if (most <= 0 || bytes.length > LocalThumbs.largest) return null;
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
      for (final side in [160, 120, 88, 64, if (most < SpaceFile.maxThumb) ...[48, 32]]) {
        final codec = await ui.instantiateImageCodec(bytes, targetWidth: w >= h ? side : null, targetHeight: h > w ? side : null);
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

// The heavy work on an isolate of its own, from functions at the top so that what crosses is the one argument and
// nothing of the store around it (a closure made inside a method carries that method's whole context with it).

/// How many lots a download reads and opens at once: as uploads seal, two in a call and four at most otherwise, and
/// never more than the cores spare. Two at least, so reading goes on while a lot is opened.
@visibleForTesting
int downloadWays() => core.fileReaders(Voice.instance.session != null, PlatformInfo.numberOfProcessors);

/// What the roster of a space's chat room says of its files (lib/voice/roles.dart): adding needs Add files; renaming,
/// moving and removing someone else's needs Manage files and a higher role, or being the owner. A space from before
/// roles (no owner) lets everyone add and change their own.
class RosterRules implements FilesRules {
  const RosterRules(this.roster);
  final Roster roster;

  @override
  bool mayAdd(String by) => core.filesPermits(roster: jsonEncode(roster.toJson()), by: by);

  @override
  bool mayChange(String by, SpaceFile file) => core.filesPermits(roster: jsonEncode(roster.toJson()), by: by, adder: file.by);

  @override
  bool mayFolder(String by) => mayAdd(by);
}

/// What [FilesStore.changes] tells through.
class _Changes extends ChangeNotifier {
  void tell() => notifyListeners();
}

/// One space's files on this device.
class FilesSpace {
  FilesSpace._(this.channel, this._store);
  final VoiceChannel channel;
  final FilesStore _store;

  /// The log's last number this device has read.
  int seq = 0;
  List<LoggedOp> _log = const [];
  FilesList _list = FilesList.read(const [], const OwnerRules(null));

  /// What the relay last said of the space: how much it holds and may.
  FilesInfo? info;

  /// Why the list could not be read just now; it shows what was kept.
  FilesError? error;
  bool loading = false;

  /// Whether a list was ever had (from disk or the relay): an empty space and one not read yet look different.
  bool _kept = false;
  bool get ready => _kept;

  /// How many [FilesStore.open]s hold this space: the poller and the chat room's listener run while any does.
  int _holds = 0;
  PacedTimer? _poller;
  StreamSubscription<Object?>? _sub;

  /// The reading under way, so two [refresh]es at once are one.
  Future<void>? _refreshing;

  /// Read while there was no relay to read from: read again as soon as there is.
  bool _waiting = false;

  /// The last entry read when this device first heard the relay say it takes `?after=` (FilesInfo.cas): a signed entry
  /// after it out of its place was moved by the relay (FilesList.read). Kept.
  int? _strictAfter;

  /// When the relay was last asked for the log ([_refresh]).
  DateTime _tried = DateTime.fromMillisecondsSinceEpoch(0);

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

  void _load() {
    // A browser keeps no list: it is read from the relay as the space opens.
    if (_store.browser) return;
    try {
      final j = _keptLog.read(_file);
      if (j == null) return;
      final room = FileSeal.filesRoom(channel.seed);
      // What was kept was checked as it came (and says how far it is believed), but for what 0.9.2 kept unchecked.
      _log = [
        for (final e in (j['log'] as List? ?? const [])) ?switch (LoggedOp.fromJson(e)) { final o? when o.trust == OpTrust.unchecked => o.checked(room), final o => o },
      ];
      // Older clients could persist a cursor beyond a missing page.
      var prefix = 0;
      while (prefix < _log.length && _log[prefix].seq == prefix + 1) {
        prefix++;
      }
      if (prefix < _log.length) _log = _log.take(prefix).toList();
      _keptLog.loaded(_log);
      seq = prefix;
      _strictAfter = (j['sa'] as num?)?.toInt();
      if (j['info'] is Map) info = FilesInfo.from((j['info'] as Map).cast<String, dynamic>());
      _kept = true;
      _reread();
    } catch (_) {}
  }

  /// The log is kept by another isolate, soon after it changes (lib/inbox/kept_writer.dart): the whole of it, which
  /// only grows, was made JSON and written on the thread that draws at each refresh and each packet
  /// (docs/reports/performance-audit.md, finding 4). Of a long one, what came since the last time alone ([KeptLog]).
  late final KeptWriter _writer = KeptWriter(
    file: () => _file,
    snapshot: () => _keptLog.next(_log, seq: seq, strict: _strictAfter, info: info?.toJson()),
    put: KeptLog.put,
    done: (data, written) {
      if (_keptLog.done(data, written)) _save();
    },
    wait: const Duration(milliseconds: 300),
    most: const Duration(seconds: 2),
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

  /// Applies each signed entry under the roster it was written under when
  /// known, and the remaining entries under the current roster.
  void _reread() {
    final rules = _store._rulesOf(channel);
    final trusted = _store._trusted(channel);
    // Custom rules may be mutable. Include changes to built-in rules
    // even when the revision number did not change.
    final inputs = switch (rules) {
      OwnerRules() => (rules.ownerId, null),
      RosterRules() => (null, jsonEncode(rules.roster.toJson())),
      _ => null,
    };
    final revision = (_log, _strictAfter, channel.owner, inputs, trusted?.sig);
    if (inputs != null && _replayed == revision) return;
    _list = FilesList.read(_log, rules, rosters: (j, previous) => _store._logged(channel, j, previous),
        rulesVersion: trusted?.version ?? 0, strictAfter: _strictAfter);
    _replayed = revision;
  }

  AppCore? _seat;
  int _handle = 0, _next = 0;
  core.CorePart? _part;
  StreamSubscription<core.FileChanges>? _feed;
  final _pending = <int, Completer<FilesError?>>{};
  String? _shownRoster;
  late Future<bool> _begun;


  String? _roster() {
    final rules = _store._rulesOf(channel);
    return rules is RosterRules ? jsonEncode(rules.roster.toJson()) : null;
  }

  void _begin(core.Core running) {
    _stopTasks();
    final signer = _store._signerOf(channel);
    if (signer == null) {
      _begun = Future.value(false);
      return;
    }
    final group = channel.blend ? null : channel.circle;
    final circle = group == null ? null : Circles.instance.bySeed(group);
    final roomHash = circle == null ? null : NetCrypto.hex(NetCrypto.sha256(utf8.encode(circle.room)));
    _shownRoster = _roster();
    _begun = running.filesBegin(space: _handle, room: (
      seed: channel.seed, owner: channel.owner, key: signer.publicKey,
      own: Drive.isDrive(channel), roster: _shownRoster, circle: group, roomHash: roomHash,
    ), held: _kept ? jsonEncode({'log': [for (final entry in _log) entry.toJson()], 'sa': ?_strictAfter, 'info': ?info?.toJson()}) : '');
  }

  void _stopTasks() {
    for (final waiting in _pending.values) {
      waiting.complete(FilesError(0, 'Stopped.'));
    }
    _pending.clear();
  }

  void _connect() {
    if (_seat == null) {
      final seat = _seat = _store._fileSeat;
      _handle = seat.takeFiles(this);
      seat.running.add(_part = core.CorePart(begin: _begin));
      _feed = seat.running.filesShown(_handle).listen(_take);
    }
  }

  Future<void> _task(Future<Object?> Function(core.Core, int) turn) async {
    if (_gone || _store._signerOf(channel) == null) throw FilesError(0, 'Not connected to the relay yet.');
    _connect();
    final running = _seat!.running;
    if (!await _begun || _gone) throw FilesError(0, 'Stopped.');
    final roster = _roster();
    if (roster != _shownRoster) {
      _shownRoster = roster;
      await running.filesRoster(space: _handle, owner: channel.owner, roster: roster);
    }
    if (_gone) throw FilesError(0, 'Stopped.');
    final task = ++_next, waiting = _pending[task] = Completer<FilesError?>();
    try {
      if (await turn(running, task) == false) throw FilesError(0, 'Incomplete files log.');
      final failure = await waiting.future;
      if (failure != null) throw failure;
    } finally {
      _pending.remove(task);
    }
  }

  void _take(core.FileChanges it) {
    if (_gone) return;
    // The first feed echoes what was loaded from disk synchronously.
    if (it.after == 0 && _log.isNotEmpty && it.entries.length == _log.length && !it.keep) return;
    if (it.entries.isNotEmpty || it.after != seq) {
      _log = [..._log.take(it.after), for (final text in it.entries) ?LoggedOp.fromJson(jsonDecode(text))];
    }
    seq = _log.length;
    _strictAfter = it.strict;
    if (it.info case final text?) info = FilesInfo.from(jsonDecode(text) as Map<String, dynamic>);
    _list = _list.changed(it, _log);
    _waitKey(it.locked);
    if (it.keep) {
      _kept = true;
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
    final status = failure?.status ?? 0;
    final message = failure?.message ?? '';
    waiting.complete(failure == null ? null : FilesError(status, message.isNotEmpty ? message : status == 0 ? 'Not connected to the relay yet.' : 'The files server said $status.'));
  }

  void tell(int seq) => _store._ping(channel, seq);
  void locked() => _waitKey(true);

  Future<void> _append(Map<String, Object?>? op) async {
    await _task((running, task) => running.filesWrite(space: _handle, task: task, entry: op == null ? null : jsonEncode(op)));
    _store._changed();
  }

  Future<void> refresh() => _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _catchUp(int? target) async {
    final pending = _refreshing;
    if (pending != null) await pending;
    if (!_gone && (target == null || target > seq)) await refresh();
  }

  Future<void> _refresh() async {
    _tried = DateTime.now();
    if (_store._api(channel) == null) {
      error = _kept ? null : FilesError(0, 'Not connected to the relay yet.');
      _waiting = true;
      _reread();
      _store._changed();
      return;
    }
    loading = true;
    _waiting = false;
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
      try {
        final m = jsonDecode(utf8.decode(clear)) as Map;
        if (m['t'] == 'files') unawaited(_catchUp(m['seq'] is int ? m['seq'] as int : null));
      } catch (_) {}
    });
  }

  /// The store has let this space go ([FilesStore.clear]).
  bool _gone = false;

  /// Let go: no more polling or listening, and nothing more written. A log that waited to be written is not, and a
  /// reading still under way has none written as it ends ([_save]). Whoever lets the store go may delete its folder
  /// next ([FilesStore.wipe]: signed out with everything deleted), and the log was written back into it a moment after.
  void _dispose() {
    _gone = true;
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
        id = '${space.seed}:${DateTime.now().microsecondsSinceEpoch}:$path';

  /// An upload of a file that is no path here ([FilesStore.uploadSources]): a browser's.
  Transfer._source({required this.space, required FileSource this.source, required this.name, required this.size, required this.mime, this.folder})
      : up = true,
        file = null,
        path = null,
        owned = false,
        id = '${space.seed}:${DateTime.now().microsecondsSinceEpoch}:${source.name}';

  Transfer._down({required this.space, required SpaceFile this.file})
      : up = false,
        path = null,
        source = null,
        name = file.name,
        size = file.size,
        mime = file.mime,
        folder = file.folder,
        owned = false,
        id = '${space.seed}:${file.id}',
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
        id = '${space.seed}:$name';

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

  double get progress => size <= 0 ? (state == TransferState.done ? 1 : 0) : (done / size).clamp(0.0, 1.0);

  /// Put aside to be tried again by itself; each try counted lengthens the next wait ([FilesStore._pump]).
  void _wait(String why) {
    state = TransferState.waiting;
    status = null;
    error = why;
    tries++;
  }

  /// Whether trying again could mend a failure: not for a file over the limit or a space without the room for it.
  bool retryable = true;

  /// Stopped for [why], until the person tries again.
  void _fail(String why, {bool retryable = true}) {
    state = TransferState.failed;
    status = null;
    error = why;
    this.retryable = retryable;
  }

  /// As kept in queue.json: the space, the file's path, and its sealing so far (hash, key, nonce prefix, blob), so it
  /// goes on under the same key where it was.
  Map<String, Object?> _toJson() => {
        'c': {...space.toJson(), 'k': space.kind.wire, if (space.circle != null) 'ci': space.circle},
        'p': path,
        'n': name,
        'z': size,
        'm': mime,
        if (folder != null) 'd': folder,
        if (owned) 'own': 1,
        if (sha != null) 'h': sha,
        if (fileKey != null) 'k': base64Encode(fileKey!),
        if (prefix != null) 'x': base64Encode(prefix!),
        if (blob != null) 'b': blob,
        if (modified != null) 'mt': modified,
        if (thumb != null) 'th': base64Encode(thumb!),
        if (width > 0) 'w': width,
        if (height > 0) 'ht': height,
        if (state == TransferState.failed) 'err': error,
        if (state == TransferState.failed && !retryable) 'nr': 1,
      };

  static Transfer? _fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      final cj = j['c'] as Map;
      final base = VoiceChannel.fromJson(cj);
      if (base == null) return null;
      final c = VoiceChannel(seed: base.seed, name: base.name, owner: base.owner, kind: SpaceKind.files, circle: cj['ci'] as String?);
      final t = Transfer._up(space: c, path: j['p'] as String, name: j['n'] as String, size: (j['z'] as num).toInt(), mime: j['m'] as String, folder: j['d'] as String?, owned: j['own'] == 1);
      t.sha = j['h'] as String?;
      if (j['k'] is String) t.fileKey = base64Decode(j['k'] as String);
      if (j['x'] is String) t.prefix = base64Decode(j['x'] as String);
      t.blob = j['b'] as String?;
      t.modified = (j['mt'] as num?)?.toInt();
      if (j['th'] is String) t.thumb = base64Decode(j['th'] as String);
      t.width = (j['w'] as num?)?.toInt() ?? 0;
      t.height = (j['ht'] as num?)?.toInt() ?? 0;
      if (j['err'] is String) t._fail(j['err'] as String, retryable: j['nr'] != 1);
      return t;
    } catch (_) {
      return null;
    }
  }
}
