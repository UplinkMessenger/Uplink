/// The Marketplace as this device knows it: the catalog, each listed package fetched and checked before anything of
/// it is shown, the updates waiting for the store packs on this device, the withdrawals read from Uplink's own relay,
/// and a developer's own
/// submissions, heard of without opening their page.
///
/// A listing is only ever what checked out: its package's SHA-256 is the catalog's, its approval verifies with a key
/// this build pins, it isn't withdrawn, and it parses as the plugin and version the catalog names. Everything shown of
/// it, the consent sheet included, comes from that package.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/aside.dart';

import '../analytics/analytics.dart';
import '../app_version.dart' show appVersion;
import '../net/net.dart';
import '../platform_info.dart';
import '../plugins/pack/pack.dart';
import '../sms.dart';
import 'listing_plugin.dart';
import 'market_api.dart';
import 'market_models.dart';

/// What the Marketplace's screens listen to: the catalog, the listings that checked out, the developer's own
/// submissions and drafts. It fetches and checks; installing is [InstalledPlugins]'s.
class MarketState extends ChangeNotifier {
  /// Nothing is read or written here: [start] and [refresh] do it. [installed] and [cache] are read when first used, so
  /// lib/desktop/main.dart can put its own InstalledPlugins in place at startup after this is made. [now], [verified] and
  /// [appVersion] are a test's: its clock, the signatures checked, the version its packs are read for.
  MarketState({
    MarketApi Function()? api,
    Directory? cache,
    InstalledPlugins? installed,
    DateTime Function()? now,
    void Function(int)? verified,
    String? appVersion,
  }) : _api = api,
       _cache = cache,
       _installed = installed,
       _now = now ?? DateTime.now,
       _verified = verified,
       _appVersion = appVersion;

  static MarketState instance = MarketState();

  final MarketApi Function()? _api;
  Directory? _cache;
  final InstalledPlugins? _installed;
  final DateTime Function() _now;
  final void Function(int)? _verified;
  final String? _appVersion;

  /// Build the author kit's view of checked packages away from the screen.
  @visibleForTesting
  static bool verifyInIsolate = !PlatformInfo.environment.containsKey('FLUTTER_TEST');

  /// Asked each time: the identity and the relay can change while the app runs.
  MarketApi get api => (_api ?? MarketApi.live)();
  InstalledPlugins get installed => _installed ?? InstalledPlugins.instance;
  Directory get cache => _cache ??= Directory('${installed.root.parent.path}${PlatformInfo.pathSeparator}market');
  String get _version => _appVersion ?? appVersion;

  // --- what is known ------------------------------------------------------------------------------------------------

  /// The catalog as last read (or kept from before), null until one has been.
  Catalog? catalog;

  /// The checked listings, newest change first: an approved plugin's package that checked out.
  List<ListingPlugin> get listings => List.unmodifiable(_listings);
  List<ListingPlugin> _listings = const [];
  Map<String, ListingPlugin> _byId = const {};

  /// Includes reading the catalog and unpacking verified packages, when the
  /// number of outstanding downloads can already be zero.
  bool _readingListings = false;
  bool get loadingListings => _readingListings && _listings.isEmpty && problem == null;

  /// How many packages are still being fetched or checked.
  int checking = 0;

  /// Why nothing from other developers is shown, where something is wrong: 'unreachable' (the last refresh failed and
  /// nothing is kept), 'off' (the Marketplace said so), 'untrusted' (entries exist and none verifies with this build's
  /// keys); null otherwise.
  ({String code, DateTime at})? problem;

  /// Updates and changes of developer, as of the last change to the packs or listings.
  List<({InstalledPack installed, ListingPlugin listing})> get updates => [
    for (final pack in installed.store)
      if (installed.updates.contains(pack.id))
        if (_byId[pack.id] case final listing?) (installed: pack, listing: listing),
  ];

  ListingPlugin? developerChanged(String packId) => installed.changedDevelopers.contains(packId) ? _byId[packId] : null;

  /// What a developer is told without opening My submissions (D.11's toasts), and nothing else of this state's.
  Stream<PackNotice> get notices => _notices.stream;
  final _notices = StreamController<PackNotice>.broadcast();

  /// The developer's own, as route 9 last said: My submissions' row, and the submission form's "This account can't".
  MyMarket? mine;

  /// How many submissions wait in the review queue, as the queue was last read (the Review queue row's second line).
  int? reviewWaiting;

  /// The review queue's screen read the queue: [waiting] is how many it held.
  void reviewQueueRead(int waiting) {
    reviewWaiting = waiting;
    _say();
  }

  final Set<String> _adding = {};

  /// Whether the listing [packId] is being added now: its button says so and can't be pressed again.
  bool adding(String packId) => _adding.contains(packId);

  void _say() => notifyListeners();

  // --- refreshing ---------------------------------------------------------------------------------------------------

  bool _started = false;
  DateTime? _last;
  Future<void>? _refreshing;

  /// After 8 s and then every 6 hours: the catalog, the withdrawals, the packages to check, and the developer's own
  /// where they have any open. Once; never under a test, never on an iPhone (no store packs there at all).
  Future<void> start() async {
    if (_started || PlatformInfo.environment.containsKey('FLUTTER_TEST') || !installed.storeAllowed) return;
    _started = true;
    await loadDrafts();
    installed.followMarket(() => unawaited(refresh(force: true)));
  }

  /// The Marketplace opened: what is older than 10 minutes is read again. Nothing until [start] has run.
  Future<void> opened() async {
    if (_started) await refresh();
  }

  /// Reads the catalog, the withdrawals and the packages, then the developer's own; [force] reads them however lately
  /// they were. One at a time: a second ask while one runs waits for it.
  Future<void> refresh({bool force = false}) {
    final running = _refreshing;
    if (running != null) return running;
    final last = _last;
    if (!force && last != null && _now().difference(last) < const Duration(minutes: 10)) return Future.value();
    return _refreshing = _refresh().whenComplete(() => _refreshing = null);
  }

  /// One refresh, in order: the catalog (a failure leaves the kept one standing), the withdrawals, the packages'
  /// check, then the developer's own.
  Future<void> _refresh() async {
    _last = _now();
    _readingListings = true;
    // A screen can open the store during build.
    if (loadingListings) scheduleMicrotask(_say);
    try {
      await _readListings();
    } finally {
      _readingListings = false;
      if (_listings.isEmpty) _say();
    }
    if (await _mineWanted()) await readMine();
  }

  Future<void> _readListings() async {
    final api = this.api;
    var off = false;
    // What was read before this run started, with its ETag: a 304 then costs nothing.
    catalog ??= await _keptCatalog();
    try {
      final got = await api.catalog(etag: catalog?.etag);
      if (got != null) {
        catalog = got;
        await _keepCatalog(got);
      }
      problem = null;
    } on MarketError catch (e) {
      off = e.code == 'off';
      problem = off ? (code: 'off', at: _now()) : (catalog == null ? (code: 'unreachable', at: _now()) : null);
      _log('catalog: ${e.code}');
    }
    if (off) {
      _listings = const [];
      _byId = const {};
    }
    _say();
    // The withdrawals: from where the catalog came, and from Uplink's own relay too where that is another
    // (a relay can withhold them; ours is read whatever net_hub says).
    await _takeRevoked(api);
    if (marketUrlFor(api.hubUrl).toString() != _defaultMarket) await _takeRevoked(api.at(Net.defaultHub));
    if (!off && catalog != null) await _check(api, catalog!);
  }

  static final String _defaultMarket = marketUrlFor(Net.defaultHub).toString();

  /// Reads [api]'s withdrawals and hands them to the installer, which checks each signature; a failure is only logged.
  Future<void> _takeRevoked(MarketApi api) async {
    try {
      final list = await api.revoked();
      // An empty list has nothing to take: the installer is left alone, and its revoked.json isn't written again.
      if (list != null && (list.revoked.isNotEmpty || list.retired.isNotEmpty)) await installed.takeRevocations(list.json);
    } catch (e) {
      _log('revoked: ${e is MarketError ? e.code : e}');
    }
  }

  /// Fetches and checks the catalog's packages: the newest changes first, at most 200, those already checked kept as
  /// they are. Each entry's approval is checked before anything else is done with it, since it needs the entry alone:
  /// only one whose signature holds is fetched (4 at a time), kept on disk and read, and the reading is done on an
  /// isolate of its own. A catalog of signatures that don't hold (a relay broken into could list 200 a refresh, each
  /// naming a pinned key and a package made to be slow to read) costs this device their checks and nothing more
  /// (review, 2026-11-20).
  Future<void> _check(MarketApi api, Catalog catalog) async {
    final here = installed;
    if (here.withdrawalsDue case final due?) await due;
    if (catalog.plugins.any((e) => e.approval.v == 2)) await here.team.refresh();
    if (!here.loaded || !identical(here, installed)) return;
    final known = await _verifiedKept();
    final plan = await here.running.marketLook(catalog: jsonEncode(catalog.toJson()), verified: known.toList(), team: here.team.admins);
    _verified?.call(plan.checked);
    if (plan.verified.isNotEmpty) await _keepVerified(known..addAll(plan.verified));
    for (final skip in plan.omitted) {
      _log('${skip.id} left out: ${skip.reason}');
    }
    if (plan.problem case final why?) problem = (code: why, at: _now());
    final byHash = {for (final e in catalog.plugins) e.sha256: e};
    final fetched = <(CatalogEntry, Uint8List)>[];
    checking = plan.hashes.length;
    _say();
    var next = 0;
    Future<void> worker() async {
      while (next < plan.hashes.length) {
        final hash = plan.hashes[next++];
        final entry = byHash[hash]!;
        try {
          final bytes = await _packageOf(api, entry, keep: false);
          if (await here.running.marketTake(hash, bytes) && bytes != null) {
            fetched.add((entry, bytes));
            _hold(hash, bytes);
            final file = _packageFile(hash);
            if (!await file.exists()) await _keepPackage(file, bytes);
          } else if (bytes != null) {
            _leaveOut(entry, 'listing_mismatch');
          }
        } catch (err) {
          _leaveOut(entry, 'failed');
        } finally {
          checking--;
          _say();
        }
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    if (!identical(here, installed)) return;
    final shelf = await here.running.marketListings(_version);
    final parsed = await _read(fetched, _version);
    final packs = {for (final (i, row) in fetched.indexed) row.$1.sha256: parsed[i]};
    final entries = {for (final e in catalog.plugins) (e.id, e.version, e.sha256): e};
    _listings = [
      for (final row in shelf)
        if (packs[row.sha256] case final pack?)
          if (entries[(row.id, row.version, row.sha256)] case final entry?) ListingPlugin(entry, pack, this, needsNewerApp: row.newer),
    ];
    _byId = {for (final listing in _listings.reversed) listing.pack.id: listing};
    _say();
  }

  static Future<List<PluginPack?>> _read(List<(CatalogEntry, Uint8List)> fetched, String version) {
    if (fetched.isEmpty) return Future.value(const []);
    final all = [for (final (_, bytes) in fetched) bytes];
    List<PluginPack?> each() => [for (final bytes in all) parsePack(bytes, appVersion: version, checkMinApp: false).pack];
    return verifyInIsolate ? runAside(each) : Future.value(each());
  }

  void _leaveOut(CatalogEntry e, String why) => _log('${e.id} left out: $why');

  /// A line in the Developer log under 'market'; never throws.
  void _log(String line) {
    try {
      Sms.instance.devLog('market', line);
    } catch (_) {}
  }

  // --- the packages, kept -------------------------------------------------------------------------------------------

  /// Checked packages' bytes in memory, the least lately read going first past 64 MiB: what Add hands the installer,
  /// so the bytes installed are the bytes checked.
  final Map<String, Uint8List> _held = {};
  int _heldBytes = 0;
  static const int _most = 64 * 1024 * 1024;

  /// Holds [bytes] as the newest read; a map keeps the order its keys went in, so the first key is the least lately
  /// read.
  void _hold(String sha, Uint8List bytes) {
    final had = _held.remove(sha);
    if (had != null) _heldBytes -= had.length;
    _held[sha] = bytes;
    _heldBytes += bytes.length;
    while (_heldBytes > _most && _held.length > 1) {
      final first = _held.keys.first;
      _heldBytes -= _held.remove(first)!.length;
    }
  }

  /// The bytes held for [sha], now the newest read; null where none are.
  Uint8List? _heldOf(String sha) {
    final b = _held.remove(sha);
    if (b != null) _held[sha] = b;
    return b;
  }

  File _packageFile(String sha) => File('${cache.path}${PlatformInfo.pathSeparator}packages${PlatformInfo.pathSeparator}$sha');

  /// [e]'s package: held, kept on disk, or fetched (and then kept, unless [keep] is false: the check keeps only what
  /// became a listing). Null where it couldn't be had (said in the log).
  Future<Uint8List?> _packageOf(MarketApi api, CatalogEntry e, {bool keep = true}) async {
    final held = _heldOf(e.sha256);
    if (held != null) return held;
    final file = _packageFile(e.sha256);
    try {
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        if (bytes.length <= PackLimits.packageBytes) {
          unawaited(file.setLastModified(_now()).catchError((_) {}));
          return bytes;
        }
      }
    } catch (_) {}
    try {
      final bytes = await api.package(e.sha256);
      // Only what is the catalog's is kept under its name.
      if (keep && sha256Hex(bytes) == e.sha256) await _keepPackage(file, bytes);
      return bytes;
    } on MarketError catch (err) {
      _leaveOut(e, 'fetch ${err.code}');
      return null;
    }
  }

  /// Writes a package to the cache under its SHA-256, then trims the cache; a failure is let go, since the cache only
  /// saves a fetch.
  Future<void> _keepPackage(File file, Uint8List bytes) async {
    try {
      await file.parent.create(recursive: true);
      await _write(file, bytes);
      // At most 64 MiB on disk too, the least lately read going first.
      final files = [
        for (final f in await file.parent.list().toList())
          if (f is File && !f.path.endsWith('.tmp')) f,
      ];
      var total = 0;
      final sized = <(File, int, DateTime)>[];
      for (final f in files) {
        final s = await f.stat();
        total += s.size;
        sized.add((f, s.size, s.modified));
      }
      sized.sort((a, b) => a.$3.compareTo(b.$3));
      for (final (f, size, _) in sized) {
        if (total <= _most || f.path == file.path) break;
        await f.delete();
        total -= size;
      }
    } catch (_) {}
  }

  // --- screenshots -----------------------------------------------------------------------------------------------------

  final Map<String, Uint8List> _shots = {};

  /// A listed plugin's screenshot by its SHA-256 (route 6), only where its bytes are that one, a few kept for the page
  /// that asks again; null where it can't be had.
  Future<Uint8List?> shotOf(String sha256) async {
    final had = _shots.remove(sha256);
    if (had != null) return _shots[sha256] = had;
    try {
      final bytes = await api.shot(sha256);
      if (sha256Hex(bytes) != sha256) return null;
      _shots[sha256] = bytes;
      while (_shots.length > 24) {
        _shots.remove(_shots.keys.first);
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  // --- adding and updating ------------------------------------------------------------------------------------------

  /// Adds [l]: the bytes that were checked, with its approval, switched on (the person agreed on its sheet).
  Future<PackOutcome> install(ListingPlugin l, {String? approvedEffects, InstalledPack? replacing}) {
    Analytics.instance.capture(UsageEvent.pluginAdded, {'plugin': l.id});
    return _put(l, on: true, approvedEffects: approvedEffects, replacing: replacing);
  }

  /// Puts [l] in place of the version on this device, the switch left as the person left it.
  Future<PackOutcome> update(ListingPlugin l, {String? approvedEffects}) => _put(l, on: false, approvedEffects: approvedEffects);

  /// Hands [l]'s checked bytes and its approval to the installer, one at a time for each plugin ([adding]).
  Future<PackOutcome> _put(ListingPlugin l, {required bool on, String? approvedEffects, InstalledPack? replacing}) async {
    final id = l.pack.id;
    if (_adding.contains(id)) return PackOutcome.failed('busy', '${l.name} is being added.');
    _adding.add(id);
    _say();
    try {
      final here = installed;
      final bytes = await _packageOf(api, l.entry);
      if (bytes == null || sha256Hex(bytes) != l.entry.sha256) {
        return PackOutcome.failed('fetch_failed', 'Couldn\'t fetch ${l.name}. Try again in a moment.');
      }
      if (!identical(here, installed)) return const PackOutcome.failed('changed', 'Your installed plugins changed. Review this plugin again.');
      return await here.installReviewed(
        bytes,
        l.entry.approval,
        approvedEffects: approvedEffects,
        listing: {'listedAt': l.entry.listedAt},
        on: on,
        replacing: replacing,
      );
    } catch (e) {
      return PackOutcome.failed('failed', 'Couldn\'t add ${l.name}: $e');
    } finally {
      _adding.remove(id);
      _say();
    }
  }

  // --- the developer's own --------------------------------------------------------------------------------------------

  File get _mineFile => File('${cache.path}${PlatformInfo.pathSeparator}mine.json');

  /// What mine.json last said: each submission's status by its sid, and each plugin's listing by its id.
  Future<String> _mineKept() async {
    try {
      return await _mineFile.readAsString();
    } on FileSystemException {
      return '';
    }
  }

  Future<void> _keepMine(String text) async {
    try {
      await cache.create(recursive: true);
      await _write(_mineFile, utf8.encode(text));
    } on FileSystemException {
      return;
    }
  }

  Future<bool> _mineWanted() async => core.marketWanted(await _mineKept());

  Future<void> submitted(SubmissionView s) async {
    await _keepMine(core.marketSubmitted(kept: await _mineKept(), id: s.sid, status: s.status));
  }

  Future<MyMarket?> readMine() async {
    final MyMarket got;
    try {
      got = await api.mine();
    } catch (e) {
      _log('mine: ${e is MarketError ? e.code : e}');
      return null;
    }
    await _heardMine(got, tell: true);
    return got;
  }

  /// Route 9's answer, read by My submissions itself: kept as [mine] and in mine.json as seen, with no notice, since the
  /// developer is looking at it.
  Future<void> seenMine(MyMarket got) => _heardMine(got, tell: false);

  /// Keeps [got] as [mine] and in mine.json. With [tell], a notice for each submission whose status changed since
  /// mine.json was written, and for each plugin the reviewer took off the Marketplace.
  Future<void> _heardMine(MyMarket got, {required bool tell}) async {
    mine = got;
    _say();
    final heard = core.marketHeard(tell ? await _mineKept() : '', jsonEncode(got.toJson()));
    for (final news in heard.news) {
      final words = switch (news.what) {
        'changes_requested' => '${news.name} ${news.version}: changes asked for. See Settings › Plugins › My submissions.',
        'listed' => '${news.name} ${news.version} was approved and is listed.',
        'approved' => "${news.name} ${news.version} was approved. List it from My submissions when you're ready.",
        'rejected' => "${news.name} ${news.version} wasn't accepted.",
        'unlisted' => '${news.name} was taken off the Marketplace.',
        _ => null,
      };
      if (words != null) _notices.add(PackNotice('submission', news.plugin, words));
    }
    await _keepMine(heard.kept);
    _say();
  }

  final Map<String, SubmitDraft> _drafts = {};

  /// The pack the submission form last held, in memory: the form opened again comes back to it and its draft, so
  /// leaving the Marketplace (Settings › Me, a notification's conversation) loses nothing. Null once it is sent.
  PluginPack? submitting;

  Directory _draftDir(String packId) => Directory('${cache.path}${PlatformInfo.pathSeparator}drafts${PlatformInfo.pathSeparator}$packId');

  /// The draft kept for [packId], where there is one.
  SubmitDraft? draftOf(String packId) => _drafts[packId];

  /// The writes of each pack's draft, one after another, so two saves never write the same files at once.
  final Map<String, Future<void>> _draftWrites = {};

  /// Every draft write asked for so far, done: what a test reads the disk after.
  @visibleForTesting
  Future<void> get draftsWritten => Future.wait([..._draftWrites.values]);

  /// Keeps [d] in memory at once (the form comes back to it however soon it is opened again), and, with [toDisk], on
  /// disk after any earlier save of the same draft, its new screenshots written beside it (`shot-<n>.png`). The form
  /// keeps each change in memory as it is made and writes the whole when a pack loads, its screenshots change and it
  /// goes: a screenshot is up to a megabyte, too much to write again for every letter typed.
  Future<void> saveDraft(SubmitDraft d, {bool toDisk = true}) {
    if (!packIdPattern.hasMatch(d.packId)) return Future.value();
    final kept = d.copyWith(at: _now().millisecondsSinceEpoch);
    _drafts[d.packId] = kept;
    if (!toDisk) return Future.value();
    final write = (_draftWrites[d.packId] ?? Future<void>.value()).then((_) => _writeDraft(kept));
    _draftWrites[d.packId] = write;
    return write.whenComplete(() {
      if (identical(_draftWrites[d.packId], write)) _draftWrites.remove(d.packId);
    });
  }

  /// [d] on disk: each screenshot that is new bytes as a file beside draft.json, which names the files.
  Future<void> _writeDraft(SubmitDraft d) async {
    // Sent for review (or dropped) while it waited: nothing of it is written again.
    if (_drafts[d.packId] == null) return;
    final dir = _draftDir(d.packId);
    final shots = <DraftShot>[];
    try {
      await dir.create(recursive: true);
      for (final (i, s) in d.shots.indexed) {
        if (s.keep != null || s.bytes == null) {
          shots.add(s);
          continue;
        }
        final file = File('${dir.path}${PlatformInfo.pathSeparator}shot-$i.png');
        await _write(file, s.bytes!);
        shots.add(DraftShot(bytes: s.bytes, path: file.path));
      }
      if (_drafts[d.packId] == null) return;
      await _write(File('${dir.path}${PlatformInfo.pathSeparator}draft.json'), utf8.encode(jsonEncode(d.copyWith(shots: shots).toJson())));
    } catch (_) {}
  }

  /// The version of [packId] the Marketplace holds as current, as route 9 last said (its developer's own plugin), else
  /// as the catalog lists it; null where it has none.
  String? currentVersionOf(String packId) =>
      mine?.plugins.where((p) => p.id == packId).firstOrNull?.current ?? catalog?.plugins.where((e) => e.id == packId).firstOrNull?.version;

  /// Deletes the draft for [packId]: sent for review. After any save still writing it, so none puts it back.
  Future<void> dropDraft(String packId) async {
    _drafts.remove(packId);
    if (!packIdPattern.hasMatch(packId)) return;
    try {
      await _draftWrites[packId];
    } catch (_) {}
    try {
      final dir = _draftDir(packId);
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  /// The drafts kept on disk, read into memory (their screenshots' bytes with them).
  Future<void> loadDrafts() async {
    try {
      final root = Directory('${cache.path}${PlatformInfo.pathSeparator}drafts');
      if (!await root.exists()) return;
      await for (final dir in root.list()) {
        if (dir is! Directory) continue;
        try {
          final j = jsonDecode(await File('${dir.path}${PlatformInfo.pathSeparator}draft.json').readAsString());
          if (j is! Map) continue;
          final d = SubmitDraft.fromJson(j);
          if (!packIdPattern.hasMatch(d.packId)) continue;
          final shots = <DraftShot>[
            for (final s in d.shots)
              if (s.keep != null) s else if (s.path != null && await File(s.path!).exists()) DraftShot(bytes: await File(s.path!).readAsBytes(), path: s.path),
          ];
          _drafts[d.packId] ??= d.copyWith(shots: shots);
        } catch (_) {}
      }
    } catch (_) {}
  }

  // --- the catalog and the signatures, kept ---------------------------------------------------------------------------

  File get _catalogFile => File('${cache.path}${PlatformInfo.pathSeparator}catalog.json');
  File get _verifiedFile => File('${cache.path}${PlatformInfo.pathSeparator}verified.json');

  /// The catalog as last read, with its ETag, written to and read from catalog.json: what a start shows before the
  /// relay answers, and what a 304 leaves standing.
  Future<void> _keepCatalog(Catalog c) async {
    try {
      await cache.create(recursive: true);
      await _write(_catalogFile, utf8.encode(jsonEncode({'etag': c.etag, 'catalog': c.toJson()})));
    } catch (_) {}
  }

  Future<Catalog?> _keptCatalog() async {
    try {
      final j = jsonDecode(await _catalogFile.readAsString());
      if (j is! Map || j['catalog'] is! Map) return null;
      return Catalog.fromJson(j['catalog'] as Map, etag: j['etag'] is String ? j['etag'] as String : null);
    } catch (_) {
      return null;
    }
  }

  /// The marks of the signatures that verified before, read from and written to verified.json.
  Future<Set<String>> _verifiedKept() async {
    try {
      final j = jsonDecode(await _verifiedFile.readAsString());
      if (j is Map && j['v'] == 1 && j['ok'] is List) {
        return {
          for (final s in j['ok'] as List)
            if (s is String) s,
        };
      }
    } catch (_) {}
    return {};
  }

  Future<void> _keepVerified(Set<String> marks) async {
    try {
      await cache.create(recursive: true);
      await _write(_verifiedFile, utf8.encode(jsonEncode({'v': 1, 'ok': marks.toList()})));
    } catch (_) {}
  }

  /// [file] written whole or not at all: to its .tmp, then renamed into place.
  static Future<void> _write(File file, List<int> bytes) async {
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(file.path);
  }

  @override
  void dispose() {
    if (_started) installed.followMarket(null);
    unawaited(_notices.close());
    super.dispose();
  }
}
