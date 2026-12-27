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
import 'package:uplink_plugin_kit/manifest.dart';
import 'package:uplink_plugin_kit/review_keys.dart';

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

  /// A link, or a file with a path on a computer.
  bool get reloadable =>
      (kind == 'link' && url != null) || (kind == 'file' && path != null && (PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux));

  Map<String, Object?> toJson() => {'kind': kind, if (url != null) 'url': url, if (path != null) 'path': path, if (name != null) 'name': name};

  /// FormatException where it isn't one of [kinds].
  factory DevSource.fromJson(Map j) {
    final kind = j['kind'];
    if (kind is! String || !kinds.contains(kind)) throw const FormatException('Not a plugin\'s source');
    String? text(String key) => j[key] is String ? j[key] as String : null;
    return DevSource(kind, url: text('url'), path: text('path'), name: text('name'));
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
  String? get developer => pack?.developer ?? _developer ?? (listing['developer'] is String ? listing['developer'] as String : null);
  final String? _developer;
}

/// A pack loaded in Settings › Developer, as it stands on this device.
class DevPack {
  const DevPack({
    required this.id,
    required this.source,
    required this.loadedAt,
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

  /// What the person agrees to for [pack], a line each as text: its privacy card's lines, then what it adds, as they
  /// read on [here] (this device where null; the review screen asks for a phone's, where a pack does the most).
  static List<String> consentLines(PluginPack pack, {String? here}) => [
    for (final r in packReaches(pack, here: here)) r.hint == null ? r.label : '${r.label}: ${r.hint}',
    ...packAdds(pack, here: here),
  ];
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
  List<String> get trustedReviewers => [...reviewKeys, ...team.admins];

  // Reopening a running registry replays the roster used for those copies.
  // New installs and marketplace requests still use the live roster.
  List<String> _checkedTeam = const [];

  /// Pinned keys retired by a verified PackRetirement.
  Set<String> get retiredKeys => _retired;

  /// No store packs at all on an iPhone, whose App Store reads a storefront of other developers' features against its
  /// rules.
  bool get storeAllowed => _storeAllowed ?? !PlatformInfo.isIOS;

  /// No plugins in development in an App Store build.
  bool get devAllowed => _devAllowed ?? !packAppStoreBuild;

  /// What the shell toasts: a pack withdrawn, paused, or loaded from the API.
  Stream<PackNotice> get notices => _notices.stream;

  AppState? _app;
  String _appVersion = '';
  var _loaded = false;
  Future<void>? _loading;
  var _devOn = false;
  var _gone = false;

  final _store = <String, _Store>{}; // by pack id, in install order
  final _dev = <String, _Dev>{}; // by pack id, in load order
  final _revocations = <String, PackRevocation>{}; // by '<plugin> <sha256>'
  Set<String> _retired = const {}; // by key

  bool get loaded => _loaded;

  List<InstalledPack>? _storeView;
  List<DevPack>? _devView;

  /// In install order.
  List<InstalledPack> get store => _storeView ??= List.unmodifiable([for (final s in _store.values) s.view]);

  /// In load order.
  List<DevPack> get dev => _devView ??= List.unmodifiable([for (final d in _dev.values) d.view]);

  InstalledPack? storeOf(String packId) => store.where((p) => p.id == packId).firstOrNull;
  DevPack? devOf(String packId) => dev.where((p) => p.id == packId).firstOrNull;

  List<PackRevocation> get revocations => List.unmodifiable(_revocations.values);

  /// Whether the package [sha256] of the plugin [plugin] (a pack id) was withdrawn. A withdrawal counts only for the
  /// plugin it names: the reviewer signs it over a plugin and a package, and one signed over another plugin's hash (a
  /// relay broken into could hand the review screen one) must not switch off a plugin it never named (review,
  /// 2026-11-20).
  bool isRevoked(String plugin, String sha256) => _revocations.containsKey('$plugin $sha256');
  PackRevocation? _revocationOf(String plugin, String sha256) => _revocations['$plugin $sha256'];

  // The registry load listens to: the app's own may be another by the time this goes (a test puts its own in place).
  PluginRegistry? _listened;

  @override
  void dispose() {
    _gone = true;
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
    } on FileSystemException {
      Sms.instance.devLog('plugin', 'Plugin file could not be saved');
    }
  }

  void _tell(String what, String id) {
    final name = _store[id]?.pack?.name ?? _dev[id]?.pack?.name ?? _store[id]?.listing['name'] ?? id;
    final notice = switch (what) {
      'withdrawn' => PackNotice(what, id, '$name was withdrawn from the Marketplace and is off.'),
      'paused' => PackNotice(what, id, '$name was paused: it was slowing the app down. Turn it back on from its page in Settings › Plugins.'),
      'loaded' => PackNotice('api_loaded', id, '$name was loaded from the API'),
      _ => null,
    };
    if (notice != null && !_notices.isClosed) _notices.add(notice);
  }

  // The list classifies and sorts everything again: a paused pack's tags go, an unpaused one's come back.
  void _bumpTuned() {
    final app = _app;
    if (app != null) app.set(PluginRegistry.tunedKey, '${(int.tryParse(app.choice(PluginRegistry.tunedKey, '')) ?? 0) + 1}');
  }

  /// Written to `<file>.tmp` and renamed into place, so a file is the old one or the new one, never half of one.
  static void _write(String path, List<int> bytes) {
    final file = File(path);
    file.parent.createSync(recursive: true);
    final tmp = File('$path.tmp');
    tmp.writeAsBytesSync(bytes, flush: true);
    tmp.renameSync(path);
  }

  /// The JSON in the file at [path]; null where there is none or it doesn't parse.
  static Object? _readJson(String path) {
    try {
      final f = File(path);
      return f.existsSync() ? jsonDecode(f.readAsStringSync()) : null;
    } catch (_) {
      return null;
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
  Future<void> load(AppState app, {required String appVersion, Duration within = const Duration(seconds: 3)}) async {
    if (_loading == null) {
      _loading = _serial(() => _load(app, appVersion));
      // Right behind it: before any Add, Remove or withdrawal asked for from here on.
      _dueChecked = _serial(_checkDue);
    }
    final done = Completer<void>();
    void end([Object? _]) {
      if (!done.isCompleted) done.complete();
    }

    unawaited(_loading!.then(end, onError: end));

    final timer = Timer(within, end);
    await done.future;
    timer.cancel();
  }

  Future<void> _load(AppState app, String appVersion) async {
    _app = app;
    _appVersion = appVersion;
    final scan = await (_prepared ?? _readFolder());
    _prepared = null;
    final wallet = scan.wallet;
    if (scan.copies.isNotEmpty) {
      if (wallet) await team.refresh();
      if (scan.signed) await team.refresh();
    } else if (wallet) {
      _due = scan.revoked;
    }
    if (_gone) return;
    _checkedTeam = List.unmodifiable(team.admins);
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

  Future<_Folder>? _prepared;
  _Folder? _scanAtStart;
  late Future<void> _began;
  final _copies = <(String, String), Uint8List>{};
  final _sources = <String, PackParse>{};

  /// Start after Tunnel.useForApp so the first roster lookup uses the app's connection settings.
  void prepare(String appVersion) {
    if (!storeAllowed || _loading != null || _prepared != null) return;
    final scan = _prepared = _readFolder();
    scan.then((folder) {
      if (_loading == null && folder.copies.isNotEmpty && (folder.signed || folder.wallet)) team.ask();
    }).ignore();
  }

  Future<_Folder> _readFolder() {
    final path = root.path, store = storeAllowed, drafts = devAllowed, given = shipped;
    _Folder scan() => _scan(path, store, drafts, given);
    return verifyInIsolate ? runAside(scan) : Future.value(scan());
  }

  static _Folder _scan(String path, bool store, bool drafts, (List<Map<String, Object?>>, List<Map<String, Object?>>) given) {
    List<Directory> folders(String path) {
      try {
        return Directory(path).listSync(followLinks: false).whereType<Directory>().toList();
      } on FileSystemException {
        return const [];
      }
    }

    Uint8List? read(String path) {
      try {
        final file = File('$path/package.ghostplugin');
        if (file.lengthSync() > PackLimits.packageBytes) return Uint8List(PackLimits.packageBytes + 1);
        return file.readAsBytesSync();
      } on FileSystemException {
        return null;
      }
    }

    final saved = _readJson('$path/revoked.json');
    List<Object?> list(String name) => saved is Map && saved[name] is List ? saved[name] as List : const [];
    final revoked = [...given.$1, ...list('revoked')];
    final copies = <core.PackCopy>[];
    var signed = false;
    if (store) {
      for (final pack in folders('$path/store')) {
        for (final version in folders(pack.path)) {
          final dir = version.path;
          final approval = _readJson('$dir/approval.json');
          if (approval is Map && approval['v'] == 2) signed = true;
          copies.add((
            id: _nameOf(pack),
            version: _nameOf(version),
            package: read(dir),
            approval: jsonEncode(approval),
            listing: jsonEncode(_readJson('$dir/listing.json')),
            changed: _modified(dir).millisecondsSinceEpoch,
          ));
        }
      }
    }
    return (
      copies: copies,
      signed: signed,
      wallet: revoked.any(_byWallet),
      revoked: {
        'revoked': revoked,
        'retired': [...given.$2, ...list('retired')],
      },
      unverified: jsonEncode(_readJson('$path/unverified.json')),
      sources: [
        if (drafts)
          for (final dir in folders('$path/dev'))
            if (read(dir.path) case final bytes?)
              (
                id: _nameOf(dir),
                package: bytes,
                source: jsonEncode(_readJson('${dir.path}/source.json')),
                changed: _modified(dir.path).millisecondsSinceEpoch,
                shown: null,
              ),
      ],
    );
  }

  void _begin(core.Core engine) {
    final scan = _scanAtStart ?? _scan(root.path, storeAllowed, devAllowed, shipped);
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
      services: !PlatformInfo.isWeb && !packAppStoreBuild,
      developer: _devOn,
      keys: reviewKeys,
      team: _checkedTeam,
      revoked: jsonEncode(scan.revoked),
      unverified: scan.unverified,
      floor: _app!.choice('plugins_floor', ''),
      paused: _app!.choice('plugins_paused', ''),
      copies: scan.copies,
      sources: sources,
    ));
    if (_refresh != null) unawaited(engine.marketFollow(true));
  }

  Map<String, Object?>? _due;
  Future<void>? _dueChecked;
  Future<void>? get withdrawalsDue => _due == null ? null : _dueChecked;
  static bool _byWallet(Object? one) => one is Map && one['v'] == 2;
  Future<void> _checkDue() async {
    if (_due case final due?) {
      try {
        await team.refresh();
        if (!_gone) await running.packsWithdraw(jsonEncode(due), team.admins);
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
      _revocations['${rev.plugin} ${rev.sha256}'] = rev;
    }
    signaturesChecked = view.signatures;
    updates = Set.unmodifiable(view.updates);
    changedDevelopers = Set.unmodifiable(view.changed);
    _retired = Set.unmodifiable(view.retired);
    final had = <String, PackPlugin>{
      for (final one in _store.values)
        if (one.running) one.id: one.plugin!,
      for (final one in _dev.values)
        if (one.running) one.id: one.plugin!,
    };
    bool register(String id, PackPlugin? plugin, bool running) {
      if (!running || plugin == null) return false;
      final previous = had.remove(id);
      if (identical(previous, plugin)) return true;
      return (previous == null ? _reg.install(plugin) : _reg.replace(plugin)) == null;
    }

    final stored = <String, _Store>{};
    for (final item in view.store) {
      final old = _store[item.id];
      final approval = item.approval == null ? null : PackApproval.fromJson(jsonDecode(item.approval!) as Map);
      var plugin = old?.sha256 == item.sha256 ? old?.plugin : null;
      if (plugin != null && plugin.paused != item.paused) plugin = _storePlugin(plugin.pack, approval, paused: item.paused);
      if (plugin == null && item.readable) {
        final bytes = _copies[(item.id, item.version)];
        final pack = bytes == null ? null : parsePack(bytes, appVersion: _appVersion).pack;
        if (pack != null) plugin = _storePlugin(pack, approval, paused: item.paused);
      }
      final active = register(item.id, plugin, item.running);
      stored[item.id] = _Store(
        id: item.id,
        version: item.version,
        sha256: item.sha256,
        installedAt: _at(item.since),
        approval: approval,
        pack: plugin?.pack,
        plugin: plugin,
        running: active,
        revoked: _revocationOf(item.id, item.sha256),
        problem: item.running && !active ? 'id_taken' : item.problem,
        listing: Map.unmodifiable(jsonDecode(item.listing) as Map),
        developer: item.developer,
      );
    }
    final drafts = <String, _Dev>{};
    for (final item in view.drafts) {
      final parsed = _sources[item.id];
      final source = _source(item.source);
      final draft = _dev[item.id] ?? _Dev(id: item.id, source: source, loadedAt: _at(item.since));
      final pack = item.sha256 == null ? null : parsed?.pack;
      if (item.runs == null) {
        draft.plugin = null;
      } else if (pack != null && (!identical(draft.plugin?.pack, pack) || draft.plugin?.paused != item.paused)) {
        draft.plugin = _devPlugin(pack, paused: item.paused);
      }
      final active = register(item.id, draft.plugin, item.running && _devOn);
      draft.plugin?.effectsGranted = pack?.effects != null && !item.consent;
      drafts[item.id] = draft
        ..source = source
        ..loadedAt = _at(item.since)
        ..pack = pack
        ..sha256 = item.sha256
        ..issues = parsed?.issues ?? const []
        ..agreed = item.agreed
        ..consent = item.consent
        ..running = active
        ..problem = item.running && !active ? 'id_installed' : item.problem;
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

  static DateTime _at(int ms) => DateTime.fromMillisecondsSinceEpoch(ms.clamp(-8640000000000000, 8640000000000000));
  static DevSource _source(String raw) {
    try {
      return DevSource.fromJson(jsonDecode(raw) as Map);
    } catch (_) {
      return const DevSource('paste');
    }
  }

  static DateTime _modified(String path) {
    try {
      return Directory(path).statSync().modified;
    } catch (_) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  PackPlugin _storePlugin(PluginPack pack, PackApproval? approval, {required bool paused}) => PackPlugin(
    pack,
    source: PluginSource.reviewed,
    approval: approval,
    onError: (p, e) => _reg.failed(p, e),
    onTrouble: _trouble,
    openLink: _openLink,
    now: _now,
    paused: paused,
  )..effectsGranted = pack.effects != null;

  PackPlugin _devPlugin(PluginPack pack, {required bool paused}) =>
      PackPlugin(pack, source: PluginSource.dev, onError: (p, e) => _reg.failed(p, e), onTrouble: _trouble, openLink: _openLink, now: _now, paused: paused);

  void _onApp() {
    final on = _app!.flag('dev_mode', fallback: false);
    if (_gone || !devAllowed || on == _devOn) return;
    _devOn = on;
    if (!on) {
      // Invalidate any pending UI action before the next turn can run.
      for (final draft in _dev.values.where((d) => d.running)) {
        _reg.uninstall(draft.plugin!.id);
        draft.running = false;
      }
    }
    unawaited(running.packDevelop(on));
  }

  void _heard(GhostPlugin plugin, Object error) {
    if (plugin is! PackPlugin || plugin.source != PluginSource.dev) return;
    final d = _dev[plugin.pack.id];
    if (d == null || !identical(d.plugin, plugin)) return;
    final line = _cut('$error', 300);
    final now = _now();
    // The same again at once is one line, and no word to the listeners: a page that rebuilds on them, and asks the
    // pack again as it builds, would otherwise be told, and rebuild, without end.
    final last = d.errors.firstOrNull;
    if (last != null && last.line == line && now.difference(last.at) < const Duration(seconds: 5)) return;
    d.heard(DevError(now, line));
    _later();
  }

  void _trouble(PackPlugin plugin, String what) {
    if (what != 'paused' || _gone) return;
    final id = plugin.pack.id;
    if (plugin != _store[id]?.plugin && plugin != _dev[id]?.plugin) return;
    _dev[id]?.heard(DevError(_now(), 'Paused: it was slowing the app down'));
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
    if (!_loaded || _gone) return _notLoaded;
    if (approval.v == 2 && !isRevoked(approval.plugin, approval.sha256)) await team.refresh(force: true);
    if (replacing != null && replacing.id != approval.plugin) return _refused('changed', const PackParse());
    await running.settled;
    if (_gone) return _notLoaded;
    await _restorePauses();
    if (_gone) return _notLoaded;
    final reviewers = team.admins;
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
    } on FileSystemException {
      if (plan.undo case final folder?) _deleteFolder(folder);
    }
    final why = await running.packWritten(written);
    _copies.remove((approval.plugin, approval.version));
    if (why != null) {
      if (written && plan.undo != null) _deleteFolder(plan.undo!);
      return failed(why);
    }
    final item = _store[approval.plugin];
    if (item == null || !item.running) return failed('id_taken');
    if (approval.v == 2) _checkedTeam = List.unmodifiable(reviewers);
    if (replacing != null) Analytics.instance.capture(UsageEvent.pluginRemoved, {'plugin': replacing.id});
    return PackOutcome.ok(item.plugin!);
  });

  Future<PackOutcome> removeStore(String packId, {bool forget = false}) => _serial(() async {
    if (!_loaded || _gone) return _notLoaded;
    final pack = _store[packId];
    if (pack == null || !await running.packRemove(packId, forget)) return const PackOutcome.failed('not_found', "It isn't on this device.");
    Analytics.instance.capture(UsageEvent.pluginRemoved, {'plugin': packId});
    return PackOutcome.ok(pack.plugin ?? _Gone(packId, '${pack.listing['name'] ?? packId}'));
  });
  Future<PackOutcome> loadDev(List<int> bytes, DevSource source, {bool on = false}) => _serial(() => _loadDevNow(bytes, source, on: on));

  /// Why nothing in development may be loaded now; null where it may.
  PackOutcome? _devRefused() {
    final app = _app;
    if (app == null || _gone) return _notLoaded;
    if (!devAllowed) return const PackOutcome.failed('not_here', 'Plugins in development aren\'t in this version of Uplink.');
    if (!app.flag('dev_mode', fallback: false)) {
      return const PackOutcome.failed('dev_mode_off', 'Turn on developer mode first: tap Settings › About › Version twelve times.');
    }
    return null;
  }

  Future<PackOutcome> _loadDevNow(List<int> bytes, DevSource source, {required bool on}) async {
    if (_devRefused() case final refused?) return refused;
    final package = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    final parsed = parsePack(package, appVersion: _appVersion);
    final pack = parsed.pack;
    final id = pack?.id ?? core.packId(package);
    if (id == null) return _refused(bytes.length > PackLimits.packageBytes ? 'too_large' : 'invalid', parsed, dev: true);
    // A previous feed must see the copy it describes until this turn replaces it.
    await running.settled;
    if (_devRefused() case final refused?) return refused;
    await _restorePauses();
    if (_devRefused() case final refused?) return refused;
    final before = _sources[id];
    _sources[id] = parsed;
    final why = await running.packLoad(package: package, source: jsonEncode(source.toJson()), on: on, shown: pack == null ? null : DevPack.consentLines(pack));
    if (why != null) {
      if (why != 'invalid') {
        if (before == null) {
          _sources.remove(id);
        } else {
          _sources[id] = before;
        }
      }
      return _refused(why, parsed, dev: true);
    }
    final draft = _dev[id];
    if (draft == null || !draft.running) return _refused('id_installed', parsed, dev: true);
    return PackOutcome.ok(draft.plugin!, issues: draft.issues, needsConsent: draft.consent);
  }

  static String? _idIn(List<int> bytes) => core.packId(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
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
  static bool _linkAllowed(Uri url) {
    if (url.scheme == 'https') return url.host.isNotEmpty;
    if (url.scheme != 'http') return false;
    if (url.host == '127.0.0.1') return true;
    return (PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux) && (url.host == 'localhost' || url.host == '::1');
  }

  /// The bytes at [url], or why there are none: ten seconds to connect, twenty for all of it.
  Future<(Uint8List?, PackOutcome?)> _fetch(Uri url) async {
    final client = _http?.call() ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      return await _get(client, url).timeout(const Duration(seconds: 20));
    } on TimeoutException {
      return (null, const PackOutcome.failed('fetch_failed', 'It took too long to answer.'));
    } catch (e) {
      return (null, PackOutcome.failed('fetch_failed', 'It couldn\'t be fetched: ${'$e'.split('\n').first}'));
    } finally {
      client.close(force: true);
    }
  }

  /// Redirects are followed by hand, three at most, and the reading stops once there is more than a package may be.
  Future<(Uint8List?, PackOutcome?)> _get(HttpClient client, Uri url) async {
    var at = url;
    for (var hops = 0; ; hops++) {
      final request = await client.getUrl(at);
      request.followRedirects = false;
      final response = await request.close();
      if (response.isRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.drain<void>();
        if (location == null || hops >= 3) return (null, const PackOutcome.failed('fetch_failed', 'It sent the app on too many times.'));
        final next = at.resolve(location);
        // Each hop is held to the same rule as the first address.
        if (!_linkAllowed(next)) return (null, const PackOutcome.failed('bad_link', 'Use http://127.0.0.1 with adb reverse, or https.'));
        at = next;
        continue;
      }
      if (response.statusCode != 200) {
        await response.drain<void>();
        return (null, PackOutcome.failed('fetch_failed', 'It answered ${response.statusCode}, not 200.'));
      }
      final out = BytesBuilder(copy: false);
      await for (final chunk in response) {
        out.add(chunk);
        if (out.length > PackLimits.packageBytes) {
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
    final List<int> bytes;
    if (source.kind == 'link' && source.url != null) {
      final url = Uri.tryParse(source.url!);
      if (url == null || !_linkAllowed(url)) return const PackOutcome.failed('bad_link', 'Use http://127.0.0.1 with adb reverse, or https.');
      final refused = _devRefused();
      if (refused != null) return refused;
      final got = await _fetch(url);
      if (got.$2 != null) return got.$2!;
      bytes = got.$1!;
    } else if (source.reloadable) {
      try {
        bytes = File(source.path!).readAsBytesSync();
      } catch (e) {
        return PackOutcome.failed('fetch_failed', 'The file couldn\'t be read: ${'$e'.split('\n').first}');
      }
    } else {
      return const PackOutcome.failed('not_reloadable', 'There\'s nothing to load it from again: load the new copy as you did this one.');
    }
    final now = _idIn(bytes);
    if (now != null && now != packId) return PackOutcome.failed('id_changed', 'The copy\'s id is now $now: load it as a new plugin.');
    return loadDev(bytes, source);
  }

  Future<PackOutcome> removeDev(String packId) => _serial(() async {
    if (!_loaded || _gone) return _notLoaded;
    final d = _dev[packId];
    if (d == null || !await running.packDrop(packId)) return const PackOutcome.failed('not_found', "It isn't loaded on this device.");
    _sources.remove(packId);
    return PackOutcome.ok(d.plugin ?? _Gone(packId, packId));
  });

  Future<PackOutcome> agreeDev(String packId, {PluginPack? expected}) => _serial(() async {
    if (!_loaded || _gone) return _notLoaded;
    final d = _dev[packId];
    if (d == null) return const PackOutcome.failed('not_found', "It isn't loaded on this device.");
    if (d.plugin == null || d.sha256 == null) return const PackOutcome.failed('invalid', 'Its newest copy has problems: fix them and load it again.');
    if (expected != null && !identical(expected, d.pack) || await running.packAgree(packId, d.sha256!) != null) {
      return const PackOutcome.failed('changed', 'The plugin changed. Review it again.');
    }
    return PackOutcome.ok(d.plugin!);
  });

  bool mayTurnOnDev(String packId) {
    final d = devOf(packId);
    return d != null && d.pack != null && !d.needsConsent;
  }

  static Future<String> _encodeWithdrawals(Object json) => runAside(() => jsonEncode(json));

  Future<int> takeRevocations(Object? json) async {
    if (json is! Map || _gone) return 0;
    final revs = json['revoked'];
    if (revs is List && revs.any(_byWallet)) {
      if (withdrawalsDue case final due?) await due;
      await team.refresh();
    }
    final list = verifyInIsolate ? await _encodeWithdrawals(json) : jsonEncode(json);
    return _serial(() => _gone || !_loaded ? Future.value(0) : running.packsWithdraw(list, team.admins));
  }
}

typedef _Folder = ({List<core.PackCopy> copies, List<core.PackSource> sources, bool wallet, bool signed, Map<String, Object?> revoked, String unverified});

/// One store pack as it stands here: what [InstalledPack] shows of it.
class _Store {
  _Store({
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
    this.developer,
  });
  final String id, version, sha256;
  final DateTime installedAt;
  final PackApproval? approval;
  final PluginPack? pack;
  final PackPlugin? plugin;
  bool running;
  PackRevocation? revoked;
  String? problem;
  final Map<String, Object?> listing;
  final String? developer;

  InstalledPack get view => InstalledPack(
    id: id,
    version: version,
    sha256: sha256,
    installedAt: installedAt,
    approval: approval,
    pack: pack,
    plugin: plugin,
    running: running,
    revoked: revoked,
    problem: problem ?? (running && (plugin?.paused ?? false) ? 'paused' : null),
    listing: listing,
    developer: developer,
  );
}

/// One pack in development as it stands here: what [DevPack] shows of it.
class _Dev {
  _Dev({required this.id, required this.source, required this.loadedAt});
  final String id;
  DevSource source;
  DateTime loadedAt;
  PluginPack? pack; // the newest copy, where it parses
  String? sha256; // the newest copy's
  PackPlugin? plugin; // the copy that runs, or would
  List<PackIssue> issues = const [];
  final errors = <DevError>[];
  List<String>? agreed;
  String? problem;
  bool running = false;

  /// Newest first, the last 20 kept.
  void heard(DevError e) {
    errors.insert(0, e);
    if (errors.length > 20) errors.removeRange(20, errors.length);
  }

  bool consent = false;
  DevPack get view => DevPack(
    id: id,
    source: source,
    loadedAt: loadedAt,
    pack: pack,
    plugin: plugin,
    issues: issues,
    errors: List.unmodifiable(errors),
    agreed: agreed == null ? null : List.unmodifiable(agreed!),
    running: running,
    problem: problem,
    needsConsent: consent,
  );
}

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

/// [s] cut to [n] UTF-16 units at most, never between the two halves of a surrogate pair.
String _cut(String s, int n) {
  if (s.length <= n) return s;
  final last = s.codeUnitAt(n - 1);
  return s.substring(0, last >= 0xD800 && last <= 0xDBFF ? n - 1 : n);
}
