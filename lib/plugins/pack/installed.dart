/// The packs on this device: those installed from the Marketplace, each checked again against its approval at every
/// load, and those loaded in Settings › Developer, unreviewed and on only while developer mode is. The disk is what is
/// installed; the app's choices hold only small indexes of it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/aside.dart';
import 'package:uplink_plugin_sdk/plugin_reviews.dart';

import '../../analytics/analytics.dart';
import '../../app_core.dart';
import '../../app_state.dart';
import '../../desktop/profile.dart' show DeskProfile;
import '../../market/team_uplink.dart';
import '../../platform_info.dart';
import '../../sms.dart';
import '../plugin.dart';
import '../registry.dart';
import 'format.dart';
import 'pack_plugin.dart';
import 'review.dart';

part 'packs_host.dart';

/// This device's plugins folder when none is given: on Android the app's own files, on a computer or an iPhone the
/// folder lib/desktop/main.dart keeps everything else in (GHOST_DESK_DIR's where set). Under flutter test, a fresh
/// folder in the system's temp, never the installed app's.
Directory pluginsRoot() {
  if (PlatformInfo.environment.containsKey('FLUTTER_TEST')) return Directory.systemTemp.createTempSync('ghost-plugins-');
  if (PlatformInfo.isAndroid) return Directory('${Directory.systemTemp.parent.path}/files/plugins');
  return DeskProfile.current.subdirNative('plugins');
}

/// Where a pack in development came from, so it can be loaded again.
class DevSource {
  const DevSource(this.kind, {this.url, this.path, this.name});
  final String kind; // 'file', 'paste', 'link', 'api'
  final String? url; // a link's address
  final String? path; // a computer's file; Android's picked copies are not kept
  final String? name; // the file's name, for the row

  static const kinds = ['file', 'paste', 'link', 'api'];

  static bool get _desktop => PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux;
  core.DevelopmentSource get _source => (kind: kind, url: url, path: path, name: name);
  core.DevelopmentRead get _reload => core.pluginReload(_source, _desktop);
  bool get reloadable => _reload.address != null;

  String get _text => core.pluginSourceWrite(_source);
  Map<String, Object?> toJson() => jsonDecode(_text) as Map<String, Object?>;

  factory DevSource.fromJson(Map j) => _read(jsonEncode(j)) ?? (throw const FormatException("Not a plugin's source"));

  static DevSource _from(core.DevelopmentSource s) => DevSource(s.kind, url: s.url, path: s.path, name: s.name);

  static DevSource? _read(String raw) {
    final s = core.pluginSourceRead(raw);
    return s == null ? null : _from(s);
  }
}

/// Something a pack in development threw, or was refused, while it ran.
class DevError {
  const DevError(this.at, this.line);
  final DateTime at;
  final String line; // cut to 300
}

/// A pack installed from the Marketplace, as it stands on this device: running, or why not.
class InstalledPack {
  const InstalledPack({
    required this.id,
    required this.version,
    required this.sha256,
    required this.installedAt,
    this.approval,
    this.pack,
    this.plugin,
    this.running = false,
    this.revoked,
    this.problem,
    this.listing = const {},
    String? developer,
  }) : _developer = developer;
  final String id, version, sha256;
  final DateTime installedAt;
  final PackApproval? approval;
  final PluginPack? pack; // null where it could not be read or parsed
  final PackPlugin? plugin; // whenever it parsed, in the registry or not
  final bool running; // in the registry now
  final PackRevocation? revoked;
  final String? problem; // null, or: bad_approval, untrusted_key, invalid, needs_newer_app, revoked, io, id_taken, too_many_packs, paused
  final Map<String, Object?> listing; // listing.json

  /// Who made it: its pack's developer, else as listing.json kept it at install or its file says where it no longer
  /// parses here; null where nothing here says. An update by anyone else, or by someone unknown, is refused
  /// (developer_changed) and offered as a new plugin instead (review, 2026-11-20).
  String? get developer {
    final listed = listing['developer'];
    return core.pluginDeveloper(parsed: pack?.developer, installed: _developer, listed: listed is String ? listed : null);
  }
  final String? _developer;
}

/// A pack loaded in Settings › Developer, as it stands on this device.
class DevPack {
  const DevPack({
    required this.id,
    required this.source,
    required this.loadedAt,
    this.sha256,
    this.pack,
    this.plugin,
    this.issues = const [],
    this.errors = const [],
    this.agreed,
    this.problem,
    this.needsConsent = false,
    bool running = false,
  }) : _running = running;
  final String id;
  final DevSource source;
  final DateTime loadedAt;
  final String? sha256;
  final PluginPack? pack; // null when the copy on disk does not parse
  final PackPlugin? plugin; // the copy that is running, which may be an older one (below)
  final List<PackIssue> issues; // of the newest copy
  final List<DevError> errors; // newest first, at most 20: what it threw or was refused while running
  final List<String>? agreed; // the packReaches and packAdds lines agreed to (D.5), null until it was first switched on
  final String? problem; // null, or: invalid, new_copy_invalid, id_installed, dev_mode_off, paused, too_many_packs, needs_consent
  final bool _running;

  /// [plugin] is in the registry now.
  bool get running => plugin != null && _running;

  final bool needsConsent;

  DevPack _with({bool? running, List<DevError>? errors}) => DevPack(
    id: id, source: source, loadedAt: loadedAt, sha256: sha256, pack: pack, plugin: plugin,
    issues: issues, agreed: agreed, problem: problem, needsConsent: needsConsent,
    running: running ?? _running, errors: errors ?? this.errors,
  );

  /// What the person agrees to for [pack], a line each as text: its privacy card's lines, then what it adds, as they
  /// read on [here] (this device where null; the review screen asks for a phone's, where a pack does the most).
  static List<String> consentLines(PluginPack pack, {String? here}) => core.pluginDisclosed(
    [for (final r in packReaches(pack, here: here)) (label: r.label, hint: r.hint)],
    packAdds(pack, here: here),
  );
}

/// What installing, loading or removing a pack came to.
class PackOutcome {
  const PackOutcome.ok(GhostPlugin this.plugin, {this.issues = const [], this.needsConsent = false}) : ok = true, code = null, message = '';
  const PackOutcome.failed(String this.code, this.message, {this.issues = const []}) : ok = false, plugin = null, needsConsent = false;
  final bool ok;
  final String? code;
  final String message; // plain words for a toast or a row's hint
  final List<PackIssue> issues;
  final GhostPlugin? plugin;
  final bool needsConsent; // loaded, but left off until the person agrees to what it can do now (D.5, D.7)
}

/// Something for the shell to toast (D.1).
class PackNotice {
  const PackNotice(this.kind, this.packId, this.words);
  final String kind; // 'withdrawn', 'paused', 'api_loaded'; MarketState's own are 'submission' (D.11)
  final String packId;
  final String words; // what the toast says (D.5, A.10.9, B.14)
}

/// The one place packs are installed, loaded and removed on this device: reads the plugins folder at [load], puts
/// what checks out into the registry, and tells its listeners of every change.
class InstalledPlugins extends ChangeNotifier {
  /// Nothing is read or written here: [load] reads the folder, and a test puts its own here (a temp [root], its own
  /// [reviewKeys]) without touching the installed app's.
  InstalledPlugins({
    Directory? root,
    TeamRoster? team,
    PluginRegistry? registry,
    List<String>? reviewKeys,
    bool? storeAllowed,
    bool? devAllowed,
    HttpClient Function()? http,
    Future<bool> Function(String url)? openLink,
    DateTime Function()? now,
  }) : team = team ?? TeamRoster(),
       _root = root,
       _registry = registry,
       _reviewKeys = reviewKeys,
       _storeAllowed = storeAllowed,
       _devAllowed = devAllowed,
       _http = http,
       _openLink = openLink,
       _now = now ?? DateTime.now;

  static InstalledPlugins instance = InstalledPlugins(); // no I/O in the constructor; a test puts its own here and the old one back in tearDown

  /// Whether folders are scanned off the thread that draws.
  @visibleForTesting
  static bool verifyInIsolate = !PlatformInfo.environment.containsKey('FLUTTER_TEST');

  /// The withdrawals and retirements this build carries (review_keys.dart), as [load] merges them: a test gives its
  /// own, since this build's are empty.
  @visibleForTesting
  static (List<Map<String, Object?>>, List<Map<String, Object?>>) shipped = (shippedRevocations, shippedRetirements);

  Directory? _root;
  final PluginRegistry? _registry;
  final List<String>? _reviewKeys;
  final bool? _storeAllowed;
  final bool? _devAllowed;
  final HttpClient Function()? _http;
  final Future<bool> Function(String url)? _openLink;
  final DateTime Function() _now;
  final _notices = StreamController<PackNotice>.broadcast();

  /// The plugins folder: the one given, else this device's ([pluginsRoot]), worked out when first asked.
  Directory get root => _root ??= pluginsRoot();

  // The registry given, else the app's own, read when used: lib/desktop/main.dart and the tests put theirs in place
  // after this is made.
  PluginRegistry get _reg => _registry ?? PluginRegistry.instance;

  /// The review keys whose approvals install: the ones given (a test's), else this build's.
  List<String> get reviewKeys => _reviewKeys ?? marketReviewKeys;

  // Keep P-256 encryption recipients for abuse reports separate from wallets.
  final TeamRoster team;
  List<String> get trustedReviewers => core.pluginReviewers(reviewKeys, team.admins);

  // Reopening a running registry replays the roster used for those copies.
  // New installs and marketplace requests still use the live roster.
  List<String>? _checkedTeam;

  void _teamChanged() {
    final roster = team.current;
    if (_gone || roster == null) return;
    _checkedTeam = roster;
    unawaited(_serial(() async {
      if (!_gone && identical(roster, _checkedTeam)) await running.packsWithdraw(null, roster);
    }));
  }

  /// Pinned keys retired by a verified PackRetirement.
  Set<String> get retiredKeys => _retired;

  late final _available = core.pluginAvailability(
    ios: PlatformInfo.isIOS, appStore: packAppStoreBuild, browser: PlatformInfo.isWeb,
    store: _storeAllowed, drafts: _devAllowed,
  );

  /// No store packs at all on an iPhone, whose App Store reads a storefront of other developers' features against its
  /// rules.
  bool get storeAllowed => _available.store;

  /// No plugins in development in an App Store build.
  bool get devAllowed => _available.drafts;

  /// What the shell toasts: a pack withdrawn, paused, or loaded from the API.
  Stream<PackNotice> get notices => _notices.stream;

  AppState? _app;
  String _appVersion = '';
  var _loaded = false;
  Future<void>? _loading;
  var _devOn = false;
  var _gone = false;

  final _store = <String, InstalledPack>{}; // by pack id, in install order
  final _dev = <String, DevPack>{}; // by pack id, in load order
  final _revocations = <(String, String), PackRevocation>{};
  Set<String> _retired = const {}; // by key

  bool get loaded => _loaded;

  List<InstalledPack>? _storeView;
  List<DevPack>? _devView;

  /// In install order.
  List<InstalledPack> get store => _storeView ??= List.unmodifiable(_store.values);

  /// In load order.
  List<DevPack> get dev => _devView ??= List.unmodifiable(_dev.values);

  InstalledPack? storeOf(String packId) => _store[packId];
  DevPack? devOf(String packId) => _dev[packId];

  List<PackRevocation> get revocations => List.unmodifiable(_revocations.values);

  /// Whether the package [sha256] of the plugin [plugin] (a pack id) was withdrawn. A withdrawal counts only for the
  /// plugin it names: the reviewer signs it over a plugin and a package, and one signed over another plugin's hash (a
  /// relay broken into could hand the review screen one) must not switch off a plugin it never named (review,
  /// 2026-11-20).
  bool isRevoked(String plugin, String sha256) => _revocations.containsKey((plugin, sha256));
  PackRevocation? _revocationOf(String plugin, String sha256) => _revocations[(plugin, sha256)];

  // The registry load listens to: the app's own may be another by the time this goes (a test puts its own in place).
  PluginRegistry? _listened;

  @override
  void dispose() {
    _gone = true;
    team.removeListener(_teamChanged);
    _app?.removeListener(_onApp);
    _listened?.removeErrorListener(_heard);
    if (_seat case final seat?) {
      unawaited(_shown?.cancel());
      seat.running.remove(_part);
      if (identical(seat.packs, this)) seat.packs = null;
      if (_ownCore) unawaited(seat.end());
    }
    unawaited(_notices.close());
    super.dispose();
  }

  // --- telling ----------------------------------------------------------------------------------------------------

  var _pending = false;
  void _later() {
    _storeView = null;
    _devView = null;
    if (_pending) return;
    _pending = true;
    scheduleMicrotask(() {
      _pending = false;
      if (!_gone) notifyListeners();
    });
  }

  AppCore? _seat;
  late final core.CorePart _part;
  bool _ownCore = false;
  core.Core get running => _seat!.running;
  StreamSubscription<core.PacksShown>? _shown;

  void Function()? _refresh;
  void followMarket(void Function()? refresh) {
    _refresh = refresh;
    if (_seat != null && !_gone) unawaited(running.marketFollow(refresh != null));
  }

  @visibleForTesting
  int signaturesChecked = 0;
  Set<String> updates = const {}, changedDevelopers = const {};

  void _put(String key, String value) {
    final app = _app;
    if (app != null && app.choice(key, '') != value) app.set(key, value);
  }

  void _deleteFolder(String folder) => _delete('${root.path}/$folder');

  void _save(String path, Uint8List bytes) {
    try {
      _write('${root.path}/$path', bytes);
    } catch (_) {
      Sms.instance.devLog('plugin', 'Plugin file could not be saved');
    }
  }

  void _tell(String what, String id) {
    final kind = core.packHostNotice(what);
    if (kind == null) return;
    final name = _store[id]?.pack?.name ?? _dev[id]?.pack?.name ?? _store[id]?.listing['name'] ?? id;
    final notice = switch (kind) {
      'withdrawn' => PackNotice(kind, id, '$name was withdrawn from the Marketplace and is off.'),
      'paused' => PackNotice(kind, id, '$name was paused: it was slowing the app down. Turn it back on from its page in Settings › Plugins.'),
      'api_loaded' => PackNotice(kind, id, '$name was loaded from the API'),
      _ => null,
    };
    if (notice != null && !_notices.isClosed) _notices.add(notice);
  }

  // The list classifies and sorts everything again: a paused pack's tags go, an unpaused one's come back.
  void _bumpTuned() {
    final app = _app;
    if (app != null) app.set(PluginRegistry.tunedKey, core.pluginTuned(app.choice(PluginRegistry.tunedKey, '')));
  }

  /// Written to `<file>.tmp` and renamed into place, so a file is the old one or the new one, never half of one.
  static void _write(String path, List<int> bytes) {
    final file = File(path);
    file.parent.createSync(recursive: true);
    final tmp = File('$path.tmp');
    tmp.writeAsBytesSync(bytes, flush: true);
    tmp.renameSync(path);
  }

  static String _readText(String path) {
    try {
      return File(path).readAsStringSync();
    } catch (_) {
      return 'null';
    }
  }

  /// Removes the folder at [path] and everything in it; a failure is let go.
  static void _delete(String path) {
    try {
      final d = Directory(path);
      if (d.existsSync()) d.deleteSync(recursive: true);
    } catch (_) {}
  }

  static String _nameOf(FileSystemEntity e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last;

  // --- one thing at a time ----------------------------------------------------------------------------------------

  Future<void> _queue = Future<void>.value();

  /// Installs, loads and removals one after another, after [load]: two at once would each count the caps without the
  /// other.
  Future<T> _serial<T>(Future<T> Function() work) {
    final next = _queue.then((_) => work());
    _queue = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  static const _notLoaded = PackOutcome.failed('not_loaded', 'Plugins haven\'t been read on this device yet. Try again in a moment.');

  // --- loading ----------------------------------------------------------------------------------------------------

  /// Reads the folder, once however often it is called, and puts what checks out into the registry. Returns when that
  /// is done or after [within], whichever comes first, so a slow disk never holds up the app's start.
  Future<void> load(AppState app, {required String appVersion, Duration? within}) async {
    final plan = core.packHostLoad(_loading != null, within?.inMicroseconds);
    if (plan.start) {
      _loading = _serial(() => _load(app, appVersion));
      // Right behind it: before any Add, Remove or withdrawal asked for from here on.
      _dueChecked = _serial(_checkDue);
    }
    final done = Completer<void>();
    void end([Object? _]) {
      if (!done.isCompleted) done.complete();
    }

    unawaited(_loading!.then(end, onError: end));

    final timer = Timer(Duration(microseconds: plan.waitUs), end);
    await done.future;
    timer.cancel();
  }

  Future<void> _load(AppState app, String appVersion) async {
    _app = app;
    _appVersion = appVersion;
    final prepared = _prepared;
    _prepared = null;
    final scan = await (prepared != null && prepared.version == appVersion ? prepared.scan : _readFolder(appVersion));
    for (var i = 0; i < scan.plan.refresh; i++) {
      await team.refresh();
    }
    if (scan.plan.later) _due = scan.plan.withdrawn;
    if (_gone) return;
    _checkedTeam = team.current;
    team.addListener(_teamChanged);
    _ownCore = PlatformInfo.environment.containsKey('FLUTTER_TEST');
    final seat = _seat = _ownCore ? AppCore(now: _now) : AppCore.of(app);
    seat.packs = this;
    _devOn = app.flag('dev_mode', fallback: false);
    _listened = _reg..addErrorListener(_heard);
    app.addListener(_onApp);
    _shown = running.packsShown().listen(_show);
    _scanAtStart = scan;
    running.add(_part = core.CorePart(kept: {'plugins_paused': app.choice('plugins_paused', '')}, keep: _put, begin: _begin));
    await _began;
    _loaded = true;
    _later();
  }

  ({String version, Future<_Folder> scan})? _prepared;
  _Folder? _scanAtStart;
  late Future<void> _began;
  final _copies = <(String, String), Uint8List>{};
  final _sources = <String, PackParse>{};

  /// Start after Tunnel.useForApp so the first roster lookup uses the app's connection settings.
  void prepare(String appVersion) {
    if (!core.packHostPreload(allowed: storeAllowed, loading: _loading != null, prepared: _prepared != null)) return;
    final scan = _readFolder(appVersion);
    _prepared = (version: appVersion, scan: scan);
    scan.then((folder) {
      if (core.packHostRoster(_loading != null, folder.plan.ask)) team.ask();
    }).ignore();
  }

  Future<_Folder> _readFolder(String appVersion) {
    final path = root.path, store = storeAllowed, drafts = devAllowed, given = shipped;
    _Folder scan() => _scan(path, appVersion, store, drafts, given);
    return verifyInIsolate ? runAside(scan) : Future.value(scan());
  }

  static _Folder _scan(String path, String appVersion, bool store, bool drafts, (List<Map<String, Object?>>, List<Map<String, Object?>>) given) {
    final files = core.packHostFiles(store, drafts);
    List<Directory>? folders(String path) {
      try {
        final directory = Directory(path);
        if (!directory.existsSync()) return const [];
        return directory.listSync(followLinks: false).whereType<Directory>().toList();
      } catch (_) {
        return null;
      }
    }

    List<Directory> selected(List<Directory>? dirs, {bool versions = false}) {
      if (dirs == null || dirs.isEmpty) return const [];
      final indices = core.packHostFolders(dirs.map(_nameOf).toList(), versions);
      return [for (final i in indices) dirs[i]];
    }

    Uint8List? read(String path) {
      final File file;
      final int length;
      try {
        file = File('$path/${files.package}');
        length = file.lengthSync();
      } catch (_) {
        return null;
      }
      if (core.packHostOversize(length) case final rejected?) return Uint8List(rejected);
      try {
        return file.readAsBytesSync();
      } catch (_) {
        return null;
      }
    }

    final copies = <core.PackCopy>[];
    final storeFolders = files.store == null ? const <Directory>[] : folders('$path/${files.store}');
    for (final pack in selected(storeFolders)) {
      for (final version in selected(folders(pack.path), versions: true)) {
        final dir = version.path;
        copies.add((
          id: _nameOf(pack),
          version: _nameOf(version),
          package: read(dir),
          approval: _readText('$dir/${files.approval}'),
          listing: _readText('$dir/${files.listing}'),
          changed: _modified(dir).millisecondsSinceEpoch,
        ));
      }
    }
    // Keep package bytes on this side unless the approval needs a roster.
    // Stop at the first usable candidate, as a single lookup serves them all.
    final candidates = core.pluginRosterCandidates([for (final copy in copies) copy.approval]);
    return (
      copies: copies,
      plan: core.pluginFolder(
        saved: _readText('$path/${files.revoked}'),
        shipped: jsonEncode({'revoked': given.$1, 'retired': given.$2}),
        copies: copies.isNotEmpty,
        signed: candidates.any((i) => core.pluginRosterCopy(appVersion, copies[i])),
        kept: storeFolders?.isNotEmpty,
      ),
      unverified: _readText('$path/${files.unverified}'),
      sources: [
        if (files.drafts case final folder?)
          for (final dir in selected(folders('$path/$folder')))
            if (read(dir.path) case final bytes?)
              (
                id: _nameOf(dir),
                package: bytes,
                source: _readText('${dir.path}/${files.source}'),
                changed: _modified(dir.path).millisecondsSinceEpoch,
                shown: null,
              ),
      ],
    );
  }

  void _begin(core.Core engine) {
    final scan = _scanAtStart ?? _scan(root.path, _appVersion, storeAllowed, devAllowed, shipped);
    _scanAtStart = null;
    _copies.clear();
    _sources.clear();
    for (final copy in scan.copies) {
      if (copy.package case final bytes?) _copies[(copy.id, copy.version)] = bytes;
    }
    final sources = <core.PackSource>[];
    for (final source in scan.sources) {
      final parsed = _sources[source.id] = parsePack(source.package, appVersion: _appVersion);
      sources.add((
        id: source.id,
        package: source.package,
        source: source.source,
        changed: source.changed,
        shown: parsed.pack == null ? null : DevPack.consentLines(parsed.pack!),
      ));
    }
    _began = engine.packsBegin((
      app: _appVersion,
      phone: packHere() == 'phone',
      store: storeAllowed,
      drafts: devAllowed,
      services: _available.services,
      developer: _devOn,
      keys: reviewKeys,
      team: _checkedTeam,
      revoked: scan.plan.withdrawn,
      unverified: scan.unverified,
      floor: _app!.choice('plugins_floor', ''),
      paused: _app!.choice('plugins_paused', ''),
      copies: scan.copies,
      sources: sources,
    ));
    if (_refresh != null) unawaited(engine.marketFollow(true));
  }

  String? _due;
  Future<void>? _dueChecked;
  Future<void>? get withdrawalsDue => _due == null ? null : _dueChecked;
  Future<void> _checkDue() async {
    if (_due case final due?) {
      try {
        await team.refresh();
        if (!_gone) await running.packsWithdraw(due, team.current);
      } finally {
        _due = null;
      }
    }
  }

  void _show(core.PacksShown view) {
    if (_gone) return;
    if (view.reset) _revocations.clear();
    for (final text in view.revoked) {
      final rev = PackRevocation.fromJson(jsonDecode(text) as Map);
      _revocations[(rev.plugin, rev.sha256)] = rev;
    }
    signaturesChecked = view.signatures;
    updates = Set.unmodifiable(view.updates);
    changedDevelopers = Set.unmodifiable(view.changed);
    _retired = Set.unmodifiable(view.retired);
    final oldStore = store, oldDrafts = dev;
    final mounted = core.packHostMounts([for (final s in oldStore) s.running], [for (final d in oldDrafts) d.running]);
    final had = <String, PackPlugin>{
      for (final i in mounted.store) oldStore[i].id: oldStore[i].plugin!,
      for (final i in mounted.drafts) oldDrafts[i].id: oldDrafts[i].plugin!,
    };
    ({bool active, String? problem}) register(String id, PackPlugin? plugin, bool requested, String? problem, {bool? development}) {
      final previous = had[id];
      final plan = core.pluginMount(
        requested: requested, development: development, present: plugin != null,
        previous: previous == null ? null : identical(previous, plugin), problem: problem,
      );
      if (plan.step != core.PluginMountStep.skip) had.remove(id);
      final active = switch (plan.step) {
        core.PluginMountStep.skip => false,
        core.PluginMountStep.keep => true,
        core.PluginMountStep.install => _reg.install(plugin!) == null,
        core.PluginMountStep.replace => _reg.replace(plugin!) == null,
      };
      return (active: active, problem: active ? problem : plan.failed);
    }

    final stored = <String, InstalledPack>{};
    for (final item in view.store) {
      final old = _store[item.id];
      final approval = item.approval == null ? null : PackApproval.fromJson(jsonDecode(item.approval!) as Map);
      final step = core.pluginStoreCopy(
        hash: item.sha256, previous: old?.sha256, held: old?.plugin?.paused, paused: item.paused, readable: item.readable,
      );
      // The core accepted exactly this package during packsBegin or packWant.
      // Construct the SDK view without a second manifest and icon check.
      final pack = switch (step) {
        core.PluginCopyStep.open => switch (_copies[(item.id, item.version)]) {
          final bytes? => displayCheckedPack(bytes),
          null => null,
        },
        core.PluginCopyStep.redraw => old?.plugin?.pack,
        _ => null,
      };
      final plugin = pack != null
          ? _storePlugin(pack, approval, paused: item.paused, effects: item.effects)
          : step == core.PluginCopyStep.keep ? old?.plugin : null;
      final mount = register(item.id, plugin, item.running, item.problem);
      stored[item.id] = InstalledPack(
        id: item.id,
        version: item.version,
        sha256: item.sha256,
        installedAt: _at(item.since),
        approval: approval,
        pack: plugin?.pack,
        plugin: plugin,
        running: mount.active,
        revoked: _revocationOf(item.id, item.sha256),
        problem: mount.problem,
        listing: Map.unmodifiable(jsonDecode(item.listing) as Map),
        developer: item.developer,
      );
    }
    final drafts = <String, DevPack>{};
    for (final item in view.drafts) {
      final parsed = _sources[item.id];
      final source = DevSource._from(core.packHostSource(item.source));
      final old = _dev[item.id];
      final pack = item.sha256 == null ? null : parsed?.pack;
      final step = core.pluginDraftCopy(
        runs: item.runs != null, valid: pack != null, same: identical(old?.plugin?.pack, pack),
        held: old?.plugin?.paused, paused: item.paused,
      );
      final plugin = switch (step) {
        core.PluginCopyStep.open => _devPlugin(pack!, paused: item.paused),
        core.PluginCopyStep.keep => old?.plugin,
        _ => null,
      };
      final mount = register(item.id, plugin, item.running, item.problem, development: _devOn);
      final grant = core.packHostDraft(mounted: plugin != null, running: mount.active, valid: pack != null, effects: item.effects);
      plugin?.effectsGranted = grant.effects;
      drafts[item.id] = DevPack(
        id: item.id, source: source, loadedAt: _at(item.since), pack: pack, plugin: plugin,
        sha256: item.sha256, issues: parsed?.issues ?? const [], errors: old?.errors ?? const [],
        agreed: item.agreed == null ? null : List.unmodifiable(item.agreed!), needsConsent: item.consent,
        running: grant.running, problem: mount.problem,
      );
    }
    for (final plugin in had.values) {
      _reg.uninstall(plugin.id);
    }
    _store
      ..clear()
      ..addAll(stored);
    _dev
      ..clear()
      ..addAll(drafts);
    if (view.reset) _copies.clear();
    _later();
  }

  static DateTime _at(int ms) => DateTime.fromMillisecondsSinceEpoch(core.packHostDate(ms));
  static DateTime _modified(String path) {
    try {
      return Directory(path).statSync().modified;
    } catch (_) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  PackPlugin _storePlugin(PluginPack pack, PackApproval? approval, {required bool paused, required bool effects}) => PackPlugin(
    pack,
    source: PluginSource.reviewed,
    approval: approval,
    onError: (p, e) => _reg.failed(p, e),
    onTrouble: _trouble,
    openLink: _openLink,
    now: _now,
    paused: paused,
  )..effectsGranted = effects;

  PackPlugin _devPlugin(PluginPack pack, {required bool paused}) =>
      PackPlugin(pack, source: PluginSource.dev, onError: (p, e) => _reg.failed(p, e), onTrouble: _trouble, openLink: _openLink, now: _now, paused: paused);

  void _onApp() {
    if (_gone) return;
    final on = _app!.flag('dev_mode', fallback: false);
    final drafts = dev;
    final stop = core.packHostChange(allowed: devAllowed, on: on, previous: _devOn, running: [for (final d in drafts) d.running]);
    if (stop == null) return;
    _devOn = on;
    for (final i in stop) {
      final draft = drafts[i];
      _reg.uninstall(draft.plugin!.id);
      _dev[draft.id] = draft._with(running: false);
      _devView = null;
    }
    unawaited(running.packDevelop(on));
  }

  void _heard(GhostPlugin plugin, Object error) {
    if (plugin is! PackPlugin) return;
    final d = _dev[plugin.pack.id];
    if (!core.packHostDiagnostic(plugin.source.name, identical(d?.plugin, plugin))) return;
    if (!_diagnostic(d!, '$error')) return;
    _later();
  }

  bool _diagnostic(DevPack d, String line, {bool forced = false}) {
    final at = _now();
    final next = core.pluginDiagnostics(
      recent: [for (final item in d.errors) (at: item.at.microsecondsSinceEpoch, line: item.line)],
      at: at.microsecondsSinceEpoch, line: line, forced: forced,
    );
    if (next == null) return false;
    _dev[d.id] = d._with(errors: List.unmodifiable(next.map((item) => DevError(DateTime.fromMicrosecondsSinceEpoch(item.at, isUtc: at.isUtc), item.line))));
    _devView = null;
    return true;
  }

  void _trouble(PackPlugin plugin, String what) {
    if (_gone) return;
    final id = plugin.pack.id;
    final draft = _dev[id];
    final plan = core.pluginPause(what: what, stored: plugin == _store[id]?.plugin, draft: plugin == draft?.plugin, haveDraft: draft != null);
    if (!plan.pause) return;
    if (plan.record) _diagnostic(draft!, 'Paused: it was slowing the app down', forced: true);
    unawaited(running.packPause(id, true));
  }

  void unpause(String packId) {
    final plugin = _store[packId]?.plugin ?? _dev[packId]?.plugin;
    if (plugin == null) return;
    plugin.unpause();
    unawaited(running.packPause(packId, false));
  }

  PackOutcome _refused(String code, PackParse parsed, {bool dev = false}) {
    final here = packHere(), name = parsed.pack?.name ?? '';
    final errors = parsed.errors.toList();
    final message = switch (code) {
      'not_here' => dev ? "Plugins in development aren't in this version of Uplink." : "Plugins from other developers aren't on iPhone.",
      'dev_mode_off' => 'Turn on developer mode first: tap Settings › About › Version twelve times.',
      'too_large' => 'It\'s more than ${PackLimits.packageBytes} bytes: a plugin is at most that.',
      'sha_mismatch' => "This copy isn't the one that was reviewed.",
      'revoked' => 'It was withdrawn from the Marketplace.',
      'needs_newer_app' => 'It needs a newer Uplink.',
      'unsupported' => 'This version of Uplink cannot connect to an image provider.',
      'not_canonical' => "This copy isn't written as the Marketplace writes a plugin.",
      'bad_approval' => "Its review doesn't check out.",
      'untrusted_key' => "This version of Uplink can't check its review. An update may fix it.",
      'id_installed' =>
        dev
            ? '$name is installed from the Marketplace. Remove it in Settings › Plugins first, or give your copy another id.'
            : 'Your development copy of $name is loaded. Remove it in Settings › Developer first.',
      'not_newer' => 'A newer version of $name was on this $here already.',
      'changed' => 'Your installed plugins changed. Review this plugin again.',
      'developer_changed' => '$name is now by someone else. Remove it first, then add theirs.',
      'needs_consent' => 'Review the requested plugin permissions on this device first.',
      'too_many_packs' => 'This $here has ${PackLimits.packs} plugins from other developers already: remove one first.',
      'too_many_phrases' => 'The plugins from other developers here look for as many words as they may already: remove one first.',
      'io' => "It couldn't be saved on this $here.",
      'id_taken' => 'Another plugin here already has its name in the app (${parsed.pack?.registryId}).',
      _ when dev && errors.isNotEmpty => "${errors.length} ${errors.length == 1 ? 'problem' : 'problems'}: ${errors.first.message}",
      _ => "This version of Uplink can't run it.",
    };
    return PackOutcome.failed(code, message, issues: parsed.issues);
  }

  Future<void> _restorePauses() => running.changed(_part, 'plugins_paused', _app!.choice('plugins_paused', ''));

  Future<PackOutcome> installReviewed(
    Uint8List bytes,
    PackApproval approval, {
    Map<String, Object?> listing = const {},
    bool on = true,
    String? approvedEffects,
    InstalledPack? replacing,
  }) => _serial(() async {
    if (!core.packHostReady(_loaded, _gone)) return _notLoaded;
    final review = core.pluginReview(
      version: approval.v, revoked: isRevoked(approval.plugin, approval.sha256), plugin: approval.plugin, replacing: replacing?.id,
    );
    if (review.refresh) await team.refresh(force: true);
    if (review.changed) return _refused('changed', const PackParse());
    await running.settled;
    if (_gone) return _notLoaded;
    await _restorePauses();
    if (_gone) return _notLoaded;
    final reviewers = team.current;
    final listed = listing['listedAt'];
    final plan = await running.packWant((
      package: bytes,
      approval: jsonEncode(approval.toJson()),
      listedAt: listed is int ? listed : null,
      on: on,
      agreed: approvedEffects,
      replaces: replacing?.sha256,
      floor: _app!.choice('plugins_floor', ''),
    ), reviewers);
    PackOutcome failed(String code) => _refused(code, parsePack(bytes, appVersion: _appVersion));
    if (plan.problem case final code?) return failed(code);
    var written = false;
    try {
      for (final file in plan.files) {
        _write('${root.path}/${file.path}', file.bytes);
      }
      _copies[(approval.plugin, approval.version)] = plan.files.first.bytes;
      written = true;
    } catch (_) {
      // A host can interrupt a write without throwing a FileSystemException.
      // Acknowledge the failed write so the next install can start.
      if (plan.undo case final folder?) _deleteFolder(folder);
    }
    final String? why;
    try {
      why = await running.packWritten(written);
    } finally {
      _copies.remove((approval.plugin, approval.version));
    }
    final item = _store[approval.plugin];
    final receipt = core.pluginReceipt(draft: false, problem: why, running: item?.running ?? false, written: written);
    if (receipt.rollback && plan.undo != null) _deleteFolder(plan.undo!);
    if (receipt.problem case final code?) return failed(code);
    if (review.cache && identical(reviewers, team.current)) _checkedTeam = reviewers;
    if (replacing != null) Analytics.instance.capture(UsageEvent.pluginRemoved, {'plugin': replacing.id});
    return PackOutcome.ok(item!.plugin!);
  });

  Future<PackOutcome> removeStore(String packId, {bool forget = false}) => _serial(() async {
    if (!core.packHostReady(_loaded, _gone)) return _notLoaded;
    final pack = _store[packId];
    if (pack == null || !await running.packRemove(packId, forget)) return const PackOutcome.failed('not_found', "It isn't on this device.");
    Analytics.instance.capture(UsageEvent.pluginRemoved, {'plugin': packId});
    return PackOutcome.ok(pack.plugin ?? _Gone(packId, '${pack.listing['name'] ?? packId}'));
  });
  Future<PackOutcome> loadDev(List<int> bytes, DevSource source, {bool on = false}) => _serial(() => _loadDevNow(bytes, source, on: on));

  /// Why nothing in development may be loaded now; null where it may.
  PackOutcome? _devRefused() {
    final app = _app;
    final problem = core.packHostDevelopment(
      attached: app != null, gone: _gone, allowed: devAllowed, on: app?.flag('dev_mode', fallback: false) ?? false,
    );
    if (problem == 'not_loaded') return _notLoaded;
    return problem == null ? null : _refused(problem, const PackParse(), dev: true);
  }

  Future<PackOutcome> _loadDevNow(List<int> bytes, DevSource source, {required bool on}) async {
    if (_devRefused() case final refused?) return refused;
    final package = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    final parsed = parsePack(package, appVersion: _appVersion);
    final pack = parsed.pack;
    final candidate = pack == null ? core.pluginDraftCandidate(package, null) : null;
    final id = pack?.id ?? candidate?.id;
    if (id == null) return _refused(candidate!.problem!, parsed, dev: true);
    // A previous feed must see the copy it describes until this turn replaces it.
    await running.settled;
    if (_devRefused() case final refused?) return refused;
    await _restorePauses();
    if (_devRefused() case final refused?) return refused;
    final before = _sources[id];
    _sources[id] = parsed;
    final why = await running.packLoad(package: package, source: source._text, on: on, shown: pack == null ? null : DevPack.consentLines(pack));
    final draft = _dev[id];
    final receipt = core.pluginReceipt(draft: true, problem: why, running: draft?.running ?? false, written: false);
    if (receipt.rollback) {
      if (before == null) {
        _sources.remove(id);
      } else {
        _sources[id] = before;
      }
    }
    if (receipt.problem case final code?) return _refused(code, parsed, dev: true);
    return PackOutcome.ok(draft!.plugin!, issues: draft.issues, needsConsent: draft.needsConsent);
  }

  Future<PackOutcome> loadDevFromLink(Uri url, {bool on = false}) async {
    final refused = _devRefused();
    if (refused != null) return refused;
    if (!_linkAllowed(url)) return const PackOutcome.failed('bad_link', 'Use http://127.0.0.1 with adb reverse, or https.');
    final got = await _fetch(url);
    if (got.$2 != null) return got.$2!;
    return loadDev(got.$1!, DevSource('link', url: '$url'), on: on);
  }

  /// https to anywhere; plain http only to this device itself: 127.0.0.1 on a phone (Android's network security
  /// config allows cleartext there alone, for adb reverse), and localhost or [::1] too on a computer.
  static bool _linkAllowed(Uri url) => core.pluginDownloadAllowed(scheme: url.scheme, host: url.host, desktop: DevSource._desktop);

  Future<(Uint8List?, PackOutcome?)> _fetch(Uri url) async {
    final plan = core.pluginDownload();
    final client = _http?.call() ?? HttpClient();
    client.connectionTimeout = Duration(seconds: plan.connect);
    try {
      return await _get(client, url, plan.most).timeout(Duration(seconds: plan.wait));
    } on TimeoutException {
      return (null, const PackOutcome.failed('fetch_failed', 'It took too long to answer.'));
    } catch (e) {
      return (null, PackOutcome.failed('fetch_failed', 'It couldn\'t be fetched: ${'$e'.split('\n').first}'));
    } finally {
      client.close(force: true);
    }
  }

  /// Redirects are followed by hand, three at most, and the reading stops once there is more than a package may be.
  Future<(Uint8List?, PackOutcome?)> _get(HttpClient client, Uri url, int most) async {
    var at = url;
    for (var hops = 0; ; hops++) {
      final request = await client.getUrl(at);
      request.followRedirects = false;
      final response = await request.close();
      final location = response.isRedirect ? response.headers.value(HttpHeaders.locationHeader) : null;
      final step = core.pluginDownloadStep(status: response.statusCode, redirect: response.isRedirect, location: location != null, hops: hops);
      if (step != 'read') {
        await response.drain<void>();
        if (step == 'stop') return (null, const PackOutcome.failed('fetch_failed', 'It sent the app on too many times.'));
        if (step != 'follow') return (null, PackOutcome.failed('fetch_failed', 'It answered ${response.statusCode}, not 200.'));
        at = at.resolve(location!);
        if (!_linkAllowed(at)) return (null, const PackOutcome.failed('bad_link', 'Use http://127.0.0.1 with adb reverse, or https.'));
        continue;
      }
      final out = BytesBuilder(copy: false);
      await for (final chunk in response) {
        out.add(chunk);
        if (out.length > most) {
          return (null, const PackOutcome.failed('too_large', 'It\'s more than ${PackLimits.packageBytes} bytes: a plugin is at most that.'));
        }
      }
      return (out.takeBytes(), null);
    }
  }

  /// Loads [packId] again from where it came, its link or its file on a computer. Refused where the new copy names
  /// another id.
  Future<PackOutcome> reloadDev(String packId) async {
    final d = _dev[packId];
    if (d == null) return const PackOutcome.failed('not_found', 'It isn\'t loaded on this device.');
    final source = d.source;
    final Uint8List bytes;
    final read = source._reload;
    if (read.action == 'link') {
      final url = Uri.tryParse(read.address!);
      if (url == null || !_linkAllowed(url)) return const PackOutcome.failed('bad_link', 'Use http://127.0.0.1 with adb reverse, or https.');
      final refused = _devRefused();
      if (refused != null) return refused;
      final got = await _fetch(url);
      if (got.$2 != null) return got.$2!;
      bytes = got.$1!;
    } else if (read.action == 'file') {
      try {
        bytes = File(read.address!).readAsBytesSync();
      } catch (e) {
        return PackOutcome.failed('fetch_failed', 'The file couldn\'t be read: ${'$e'.split('\n').first}');
      }
    } else {
      return const PackOutcome.failed('not_reloadable', 'There\'s nothing to load it from again: load the new copy as you did this one.');
    }
    final candidate = core.pluginDraftCandidate(bytes, packId);
    if (candidate.problem case final code?) {
      return PackOutcome.failed(code, "The copy's id is now ${candidate.id}: load it as a new plugin.");
    }
    return loadDev(bytes, source);
  }

  Future<PackOutcome> removeDev(String packId) => _serial(() async {
    if (!core.packHostReady(_loaded, _gone)) return _notLoaded;
    final d = _dev[packId];
    if (d == null || !await running.packDrop(packId)) return const PackOutcome.failed('not_found', "It isn't loaded on this device.");
    _sources.remove(packId);
    return PackOutcome.ok(d.plugin ?? _Gone(packId, packId));
  });

  Future<PackOutcome> agreeDev(String packId, {PluginPack? expected}) => _serial(() async {
    if (!core.packHostReady(_loaded, _gone)) return _notLoaded;
    final d = _dev[packId];
    final problem = core.pluginConsentProblem(
      present: d != null, mounted: d?.plugin != null, digest: d?.sha256 != null,
      expected: expected == null ? null : identical(expected, d?.pack),
    );
    if (problem == 'not_found') return const PackOutcome.failed('not_found', "It isn't loaded on this device.");
    if (problem == 'invalid') return const PackOutcome.failed('invalid', 'Its newest copy has problems: fix them and load it again.');
    if (problem != null || await running.packAgree(packId, d!.sha256!) != null) {
      return const PackOutcome.failed('changed', 'The plugin changed. Review it again.');
    }
    return PackOutcome.ok(d.plugin!);
  });

  bool mayTurnOnDev(String packId) {
    final d = devOf(packId);
    return core.pluginDeveloperGrant(d?.pack != null, d?.needsConsent ?? false);
  }

  static Future<String> _encodeWithdrawals(Object json) => runAside(() => jsonEncode(json));

  Future<int> takeRevocations(Object? json) async {
    if (json is! Map || _gone) return 0;
    final list = verifyInIsolate ? await _encodeWithdrawals(json) : jsonEncode(json);
    if (core.pluginWithdrawalsNeedTeam(list)) {
      if (withdrawalsDue case final due?) await due;
      await team.refresh();
    }
    return _serial(() => core.packHostReady(_loaded, _gone) ? running.packsWithdraw(list, team.current) : Future.value(0));
  }
}

typedef _Folder = ({List<core.PackCopy> copies, List<core.PackSource> sources, core.PluginFolder plan, String unverified});

/// What an outcome names where the pack it was about could not be read: its id and name, and nothing else.
class _Gone extends GhostPlugin {
  const _Gone(this.packId, this.name);
  final String packId;
  @override
  String get id => registryIdOf(packId);
  @override
  final String name;
  @override
  String get description => '';
  @override
  bool get onByDefault => false;
}
