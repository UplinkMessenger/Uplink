import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../analytics/analytics.dart';
import '../app_core.dart';
import '../platform_info.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:uplink_core/uplink_core.dart' as core;
import '../net/required_version.dart';
import '../net/tunnel/tunnel.dart' show directClient;
import 'linux_voice.dart' show findProgram;
import '../files/file_digest.dart';
import 'update_chunks.dart';
import 'update_download.dart';
import 'update_keys.dart';
import '../site.dart';

export 'update_chunks.dart' show ChunkMapRef;
export 'update_download.dart' show UpdateProblem;

/// The Mac app's own updates, so a copy that is installed is never installed again by hand.
///
/// - **What it reads** is `https://satellite.im/mac.json`, which tool/release/release-mac.mjs puts beside the phone app's
///   `apk.json`: `{ version, versionCode, sha256, bytes, url }`, the url being the zip of the app beside it. A newer
///   one is one whose `versionCode` (the app's `CFBundleVersion`) is above this app's.
/// - **What it does** is download that zip into the app's own cache and hand it to the Mac's half
///   (macos/Runner/UpdatesChannel.swift), which holds it to the size and SHA-256 the description gives, unpacks it
///   beside the running app, and checks what came out is this app, newer, and signed by this app's own team. That
///   last check is what makes an update believed: nothing the server or the network says can stand in for Matt's
///   Developer ID.
/// - **When it is in place** the app says so ([MacUpdatePhase.ready]): Restart to update swaps it in and opens it,
///   and so does quitting the app, so the next launch is the new version either way.
/// - **Straight to the box**, never through Tor or a hop ([directClient]): Matt chose speed for updates (2026-12-06), the
///   files being believed only for what they are, never for where they came from.
/// - **Looked for** as the app opens and every hour after (every six until 2026-12-07, when a least version let on
///   came: lib/net/required_version.dart), and from Settings when asked.
///
/// Windows and Linux have no Developer ID to ask of what came down, so there the description itself must be signed with
/// one of [updateKeys], over the file's SHA-256 and size ([UpdateSignature]); one that isn't is never brought down, and
/// the copy says to download it from the site instead (the Stage 1 security baseline, 2026-12-01: "the client trusts a
/// co-hosted artifact and hash").
///
/// `GHOST_DESK_UPDATES` names another address to read (a local server, to walk an update through: the Mac's half
/// believes only what this app's team signed, and Windows and Linux only what [updateKeys] signed, wherever it came
/// from), and `off` looks nowhere. With
/// `GHOST_DESK_UPDATE_RESTART=now` the app restarts into an update as soon as one is in place, so the whole of it
/// can be walked through with no hand on the app (docs/app/desktop.md, "Updating itself").

/// Where an installed Mac app reads of a newer one.
const macFeed = '$backendUrl/mac.json';

/// Where an installed Windows app reads of a newer one: tool/release/release-windows.mjs's description of the installer
/// beside it.
const windowsFeed = '$backendUrl/windows.json';

/// The build number a Windows build was made with (`--dart-define=GHOST_BUILD=…` in
/// .github/workflows/messaging-windows.yml); 0 for a build made any other way, which never updates itself.
const windowsBuild = int.fromEnvironment('GHOST_BUILD');

/// Where an installed Linux app reads of a newer one: tool/release/release-linux.mjs's linux.json (GMFB-32, from the Uplink gap
/// review: "Linux auto-update"). It describes the .deb at its top and the folder's .tar.gz under `tar`; which one this
/// copy takes is [LinuxUpdateHost.part]'s to say. The workflow builds with the same `GHOST_BUILD` as Windows'.
const linuxFeed = '$backendUrl/linux.json';

/// A release, as its description gives it.
class MacRelease {
  const MacRelease({required this.version, required this.build, required this.sha256, required this.bytes, required this.url, this.signature, this.minVersion, this.chunks});
  final String version;

  /// The oldest version still let on (lib/net/required_version.dart), where the description names one: unsigned, as
  /// it only ever asks for the release this same description offers.
  final String? minVersion;

  /// The app's `CFBundleVersion`: what newer is asked of.
  final int build;

  /// What the download must be to be taken: its SHA-256, in lower-case hex, and its size.
  final String sha256;
  final int bytes;
  final Uri url;

  /// The release key's signature over this file ([UpdateSignature]), 64 bytes in hex; null where the description
  /// carries none (mac.json, whose zip the Mac's half checks for Matt's Developer ID instead).
  final String? signature;

  /// Optional content-defined chunk map for incremental download ([downloadIncrementalUpdate]).
  final ChunkMapRef? chunks;

  /// The least and the most a zip of this app could be: a description outside them is not one.
  static const smallest = 1 << 20;
  static const largest = 500 << 20;

  /// Reads a description read from [feed]; null where it is not one: a field missing or of the wrong kind, a size
  /// no app is, or a zip somewhere other than beside the description. With [part] the file is the one described under
  /// that key (linux.json's `tar`: `{url, bytes, sha256}`), the version still the description's own.
  ///
  /// With [own] (a Mac's kind of processor, 'arm64' or 'x64'), the release is the one described whole under that key
  /// where the description has one (mac.json's `arm64`: `{version, versionCode, sha256, bytes, url}`), and the one at
  /// its top otherwise. The Mac app is two downloads since 2026-12-11, one for Apple silicon
  /// and one for Intel; the top of mac.json stays the last release that ran on both, which a copy from before the two
  /// takes first, and which then takes its own.
  static MacRelease? parse(String text, Uri feed, {String? part, String? own}) {
    final release = core.updateDescription(text: text, own: own, part: part, android: false);
    if (release == null) return null;
    final file = release.file;
    final resolved = updateUrl(feed, file.url);
    if (resolved == null) return null;
    return MacRelease(
      version: release.version,
      build: release.build,
      sha256: file.sha256,
      bytes: file.bytes,
      url: resolved,
      signature: release.signature,
      minVersion: release.minimum,
      chunks: ChunkMapRef.fromCore(release.chunks, feed),
    );
  }

  core.UpdateRelease get _item => (
        version: version,
        build: build,
        minimum: minVersion,
        file: (url: url.toString(), bytes: bytes, sha256: sha256),
        signature: signature,
        chunks: chunks?.item,
      );
}

/// The release key's signature on a Windows or Linux update (the Stage 1 security baseline, 2026-12-01: Windows and
/// Linux took whatever installer matched a SHA-256 the same server gave beside it, so whoever could change the server's
/// files could have every copy install their program, the .deb's as root). tool/release/release-windows.mjs and
/// tool/release/release-linux.mjs sign each file's [statement] on the Mac that publishes them, with a key that never leaves it
/// (`node tool/release/update-key.mjs`), and the app holds the key's public half ([updateKeys]): what the server says is
/// believed only as far as that key vouches for it.
class UpdateSignature {
  /// Which file of a release each is: Windows' installer, Linux's .deb, and Linux's .tar.gz. Signed with it, so one
  /// can't be passed off as another.
  static const windows = 'windows', linuxDeb = 'linux-deb', linuxTar = 'linux-tar';

  /// What is signed for [release] as the file [what]: its version and build, and the SHA-256 and size the download is
  /// held to, a line each (tool/lib/update_sign.mjs makes the same bytes). A build above this copy's is all that is
  /// taken, so an older release signed in its day is never put back.
  static List<int> statement(String what, MacRelease release) => core.updateStatement(what, release._item);

  /// Whether [release] carries a signature on [what] by one of [keys].
  static bool holds(String what, MacRelease release, {List<String> keys = updateKeys}) =>
      core.updateTrusted(kind: what, item: release._item, keys: keys);
}

/// The app as it is installed (UpdatesChannel.swift `installed`).
class InstalledMac {
  const InstalledMac({required this.version, required this.build, required this.dir, this.updated = false});
  final String version;
  final int build;

  /// Where a download is kept for the Mac's half to unpack.
  final String dir;

  /// This launch is the first of a version the app put in place itself.
  final bool updated;
}

/// The Mac's half (macos/Runner/UpdatesChannel.swift), or a test's own.
abstract class UpdateHost {
  /// The installed app, or null where there is no Mac half: then nothing is looked for.
  Future<InstalledMac?> installed();

  /// Hands over the downloaded zip: `ready` once it is unpacked and checked beside the app, `manual: <why>` where
  /// this copy cannot replace itself, or a reason it was refused.
  Future<String> install(String path, {required String sha256, required int bytes});

  /// Swaps the version in place for the running one and opens it: `restarting`, or why not.
  Future<String> restart();
}

/// The Mac's half, asked over its method channel. Where there is none (a test, another platform) nothing is
/// installed, so nothing is looked for.
class ChannelUpdateHost implements UpdateHost {
  const ChannelUpdateHost();
  static const _channel = MethodChannel('ghost_desktop/updates');

  @override
  Future<InstalledMac?> installed() async {
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('installed');
      if (m == null) return null;
      return InstalledMac(
        version: (m['version'] as String?) ?? '',
        build: (m['versionCode'] as num?)?.toInt() ?? 0,
        dir: (m['dir'] as String?) ?? '',
        updated: m['updated'] == true,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<String> install(String path, {required String sha256, required int bytes}) async {
    try {
      return await _channel.invokeMethod<String>('install', {'path': path, 'sha256': sha256, 'bytes': bytes}) ?? 'no answer';
    } on MissingPluginException {
      return 'no installer';
    }
  }

  @override
  Future<String> restart() async {
    await AppCore.beforeExit();
    try {
      return await _channel.invokeMethod<String>('restart') ?? 'no answer';
    } on MissingPluginException {
      return 'no installer';
    }
  }
}

/// Where the app's own update stands.
enum MacUpdatePhase {
  /// Nothing newer, as far as is known.
  idle,
  checking,
  downloading,

  /// The new version is in place beside this one: a restart, or a quit, swaps it in.
  ready,
  restarting,

  /// There is a newer one and this copy cannot replace itself ([MacUpdates.problem] says why).
  manual,

  /// Looking, downloading or putting it in place did not work ([MacUpdates.problem]); it is tried again later.
  failed,
}

/// Looks for a newer Mac app, brings it down and has it put in place (the header).
class MacUpdates extends ChangeNotifier {
  MacUpdates({Uri? feed, UpdateHost? host, HttpClient Function()? client, Duration? every, this.restartWhenReady = false, this.part, this.own, this.keys = updateKeys, RequiredVersion? floor})
      : every = every ?? Duration(milliseconds: _defaults.every),
        feed = feed ?? Uri.parse(macFeed),
        floor = floor ?? RequiredVersion.instance,
        _host = host ?? const ChannelUpdateHost(),
        _client = client ?? directClient;

  /// As it would stand with [installed] and a newer [release] at [phase]: for a picture of what the app says of it.
  @visibleForTesting
  MacUpdates.standing({required InstalledMac installed, required MacUpdatePhase phase, MacRelease? release, String? problem, UpdateHost? host})
      : feed = Uri.parse(macFeed),
        every = const Duration(hours: 6),
        restartWhenReady = false,
        part = null,
        own = null,
        keys = updateKeys,
        floor = RequiredVersion(),
        _host = host ?? const ChannelUpdateHost(),
        _client = directClient {
    _installed = installed;
    _phase = phase;
    _release = release;
    _problem = problem;
    _checked = DateTime.now();
    _standing = true;
  }

  /// Made to stand as it is, for a picture: it looks nowhere.
  bool _standing = false;

  /// The updater for this run of the app: where `GHOST_DESK_UPDATES` says to look, or nowhere for `off`.
  /// On Windows it reads [windowsFeed] and runs the installer it brings ([WindowsUpdateHost]); on Linux [linuxFeed],
  /// the folder swapped in or the .deb's command given ([LinuxUpdateHost]). [linuxHost] stands in for a test.
  static MacUpdates? fromEnvironment(Map<String, String> env, {bool windows = false, bool linux = false, LinuxUpdateHost? linuxHost}) {
    // A design build stays local even when opened from Finder without a shell
    // environment. Never let a runtime feed override the build's opt-out.
    final setting = env['GHOST_DESK_UPDATES'] ?? '';
    final given = Uri.tryParse(setting.trim());
    final config = core.updateDesktopConfig((
      build: const String.fromEnvironment('GHOST_DESK_UPDATES'), setting: setting,
      scheme: given?.hasScheme ?? false, host: given?.host ?? '', restart: env['GHOST_DESK_UPDATE_RESTART'] ?? '',
      windows: windows, linux: linux, runtime: PlatformInfo.runtimeVersion,
      windowsFeed: windowsFeed, linuxFeed: linuxFeed, macFeed: macFeed,
    ));
    if (config == null) return null;
    final lin = linux ? (linuxHost ?? LinuxUpdateHost(env: env)) : null;
    return MacUpdates(
      feed: Uri.parse(config.feed),
      host: windows ? WindowsUpdateHost(env: env) : lin,
      restartWhenReady: config.restart,
      part: lin?.part,
      // A Mac takes the release made for its own processor, where the description has one.
      own: config.own,
    );
  }

  /// Where the newest release's description is read from, and how often it is read again.
  final Uri feed;

  /// Which file of the description this copy takes, where it describes more than one (linux.json's `tar`); null for
  /// the one at its top.
  final String? part;

  /// This Mac's kind of processor as mac.json names a release for it ('arm64' or 'x64': [MacRelease.parse]); null on
  /// Windows and Linux, and where the top of the description is the one to take.
  final String? own;

  /// What the Dart runtime says it was built for: Apple silicon, or Intel (an Intel copy under Rosetta stays Intel's).
  static String get macKind => core.updateMacKind(PlatformInfo.runtimeVersion);

  /// The release keys a Windows or Linux update must be signed with ([updateKeys]; a test gives its own).
  final List<String> keys;

  /// What the release's signature must name for this copy to take it ([UpdateSignature]): Windows' installer, or
  /// Linux's .deb or archive. Null on a Mac, whose half believes only what this app's team signed, whatever the
  /// description says.
  static final _defaults = core.updateDesktopTarget('mac');
  static final _connect = Duration(milliseconds: _defaults.connect);
  static final _timeout = Duration(milliseconds: _defaults.timeout);
  late final _target = core.updateDesktopTarget(switch (_host) {
    WindowsUpdateHost() => 'windows',
    LinuxUpdateHost(:final kind) => kind.name,
    _ => 'mac',
  });

  /// The command that installs the update this copy brought down and can't put in place itself (a .deb, which
  /// needs root), for Settings to offer to copy; null otherwise.
  String? get installCommand => _phase == MacUpdatePhase.manual && _host is LinuxUpdateHost ? _host.command : null;

  /// Whether putting the update in place will have the computer ask for an administrator's password (Linux from the
  /// .deb, installed through polkit: [LinuxUpdateHost.asksPassword]), for Settings to say so on the button.
  bool get asksPassword => _phase == MacUpdatePhase.ready && _host is LinuxUpdateHost && _host.asksPassword;
  final Duration every;

  /// Restart into an update as soon as it is in place, with nobody asked (`GHOST_DESK_UPDATE_RESTART=now`).
  final bool restartWhenReady;

  /// Told the feed's least version at every look (lib/net/required_version.dart).
  final RequiredVersion floor;
  final UpdateHost _host;
  final HttpClient Function() _client;
  Timer? _timer;

  /// A look is under way: another asked for meanwhile does nothing.
  bool _busy = false;

  InstalledMac? get installed => _installed;
  InstalledMac? _installed;
  MacUpdatePhase get phase => _phase;
  MacUpdatePhase _phase = MacUpdatePhase.idle;

  /// The newer version found, once one is.
  MacRelease? get release => _release;
  MacRelease? _release;

  /// How much of the download is here, 0 to 1.
  double get progress => _progress;
  double _progress = 0;

  /// Why it did not work, or why this copy cannot replace itself.
  String? get problem => _problem;
  String? _problem;

  /// When the release's description was last read.
  DateTime? get checked => _checked;
  DateTime? _checked;

  /// Asks the Mac what is installed, looks once, and goes on looking.
  Future<void> start() => _begin(wait: false);

  Future<void> startChecking() => _begin(wait: true);

  Future<void> _begin({required bool wait}) async {
    _installed = await _host.installed();
    if (_installed == null) return;
    notifyListeners();
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => check());
    final first = check();
    if (wait) await first;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  core.DeskTransition _report(core.DeskSignal signal, {String answer = '', MacRelease? item, bool minimumOnly = false}) =>
      core.updateDesktopStep((
        signal: signal, state: _status, kind: _target.signature, item: item?._item,
        keys: signal == core.DeskSignal.offer ? keys : const <String>[], answer: answer, minimumOnly: minimumOnly,
      ));

  void _show(core.DeskTransition step, [MacRelease? item]) {
    switch (step.selection) {
      case core.DeskSelection.clear: _release = null;
      case core.DeskSelection.select: _release = item;
      case core.DeskSelection.keep: break;
    }
    if (step.resetProgress) _progress = 0;
    if (step.phase case final phase?) {
      _phase = MacUpdatePhase.values.byName(phase);
      _problem = step.problem;
      notifyListeners();
    }
    if (step.action == core.UpdateAction.restart) unawaited(restart());
  }

  core.UpdateStatus get _status => (
        phase: _phase.name,
        installed: _installed?.build ?? -1,
        busy: _busy,
        stopped: _standing,
        required: floor.behind,
        restart: restartWhenReady,
        password: _host is LinuxUpdateHost && _host.asksPassword,
      );

  /// Looks for a newer version and carries out the action chosen after reading the feed.
  Future<void> check() async {
    final start = _report(core.DeskSignal.check);
    final here = _installed;
    if (start.action == core.UpdateAction.wait || here == null) return;
    final minimumOnly = start.action == core.UpdateAction.readMinimum;
    _busy = true;
    try {
      _show(start);
      final found = await _read();
      if (!minimumOnly) _checked = DateTime.now();
      floor.heard(found?.minVersion, offers: found?.version);
      final offer = _report(core.DeskSignal.offer, item: found, minimumOnly: minimumOnly,
        answer: "Its release isn't signed with Uplink's key, so download it from ${feed.host}.");
      _show(offer, found);
      if (offer.action != core.UpdateAction.download) return;
      final item = found!;
      final zip = await _fetch(item, here);
      final answer = await _host.install(zip.path, sha256: item.sha256, bytes: item.bytes);
      final installed = _report(core.DeskSignal.installed, answer: answer);
      if (installed.prune) _cacheFiles(Directory(here.dir), zip.path, prune: true);
      _show(installed);
    } catch (e) {
      final words = e is UpdateProblem ? e.words : 'The update could not be reached ($e)';
      _show(_report(core.DeskSignal.failed, minimumOnly: minimumOnly, answer: words));
    } finally {
      _busy = false;
    }
  }

  /// Restart to update: the version in place is swapped in and opened.
  Future<void> restart() async {
    final step = _report(core.DeskSignal.restart);
    if (step.action == core.UpdateAction.wait) return;
    _show(step);
    Analytics.instance.capture(UsageEvent.updateRestarted);
    _show(_report(core.DeskSignal.restarted, answer: await _host.restart()));
  }

  /// The release's description; null where nothing has been published there (the server has no such file).
  Future<MacRelease?> _read() async {
    final client = _client()..connectionTimeout = _connect;
    try {
      // Read afresh each time: a description an hour old would hide a release.
      final request = await client.getUrl(feed.replace(queryParameters: {...feed.queryParameters, 't': '${DateTime.now().millisecondsSinceEpoch}'})).timeout(_timeout);
      final response = await request.close().timeout(_timeout);
      final action = core.updateDesktopFeed(response.statusCode, 0);
      if (action != core.DeskFeed.read) {
        await response.drain<void>();
        if (action == core.DeskFeed.absent) return null;
        throw UpdateProblem('${feed.host} answered ${response.statusCode}');
      }
      final bytes = <int>[];
      await for (final chunk in response.timeout(_timeout)) {
        bytes.addAll(chunk);
        if (core.updateDesktopFeed(response.statusCode, bytes.length) == core.DeskFeed.tooLong) throw const UpdateProblem('The release\'s description is too long to be one');
      }
      final found = MacRelease.parse(utf8.decode(bytes, allowMalformed: true), feed, part: part, own: own);
      if (found == null) throw const UpdateProblem('The release\'s description could not be read');
      return found;
    } finally {
      client.close(force: true);
    }
  }

  /// Brings the release archive into the app's update folder, reusing matching chunks from any prior
  /// cached package when a chunk map is published and automatically falling back to a full download.
  /// Keeps at most the latest downloaded package on disk after a successful transfer.
  Future<File> _fetch(MacRelease release, InstalledMac here) async {
    final dir = Directory(here.dir);
    dir.createSync(recursive: true);
    // Named as published, with the build before the extension: ghost-messaging-mac-500.zip, …-setup-36.exe.
    final name = core.updateDesktopName(release.url.pathSegments.lastOrNull ?? '', release.build);
    final file = File('${dir.path}${PlatformInfo.pathSeparator}$name');
    final part = File('${file.path}.part');
    final baseFiles = _cacheFiles(dir, file.path, prune: false);
    final found = file.existsSync() ? file.lengthSync() : null;
    final chunks = release.chunks;
    core.DeskFilePlan transfer({String? digest, bool? assembled, bool noRanges = false}) => core.updateDesktopFile((
      found: found, bytes: release.bytes, digest: digest, expected: release.sha256, chunks: chunks != null,
      bases: baseFiles.isNotEmpty, assembled: assembled, noRanges: noRanges,
    ));
    var plan = transfer();
    if (plan.step == core.DeskTransfer.verify) plan = transfer(digest: await shaOfFile(file.path));
    if (plan.step == core.DeskTransfer.cached) {
      _progress = 1;
      notifyListeners();
      return file;
    }

    var said = 0.0;
    void reportProgress(int got) {
      final next = core.updateDesktopProgress(got: got, bytes: release.bytes, said: said);
      _progress = next.fraction;
      if (next.announce) {
        said = _progress;
        notifyListeners();
      }
    }

    if (plan.step == core.DeskTransfer.incremental) {
      final incClient = _client()..connectionTimeout = _connect;
      try {
        final outcome = await downloadIncrementalUpdate(
          client: incClient,
          artifactUrl: release.url,
          bytes: release.bytes,
          sha256: release.sha256,
          chunks: chunks!,
          baseFiles: baseFiles,
          outFile: part,
          onProgress: reportProgress,
        );
        plan = transfer(assembled: outcome.usedIncremental, noRanges: outcome.retryWithoutRanges);
      } catch (_) {
        plan = transfer(assembled: false);
      } finally {
        incClient.close(force: true);
      }
      if (plan.discard) {
        try {
          if (part.existsSync()) part.deleteSync();
        } catch (_) {}
        _progress = 0;
        said = 0.0;
      }
    }

    if (plan.fetch) {
      final client = _client()..connectionTimeout = _connect;
      try {
        await downloadUpdate(
          client: client,
          allowRanges: plan.ranges,
          url: release.url,
          bytes: release.bytes,
          file: part,
          onProgress: reportProgress,
        );
      } catch (_) {
        try {
          if (part.existsSync()) part.deleteSync();
        } catch (_) {}
        rethrow;
      } finally {
        client.close(force: true);
      }
    }

    try {
      if (file.existsSync()) file.deleteSync();
      part.renameSync(file.path);
    } catch (_) {
      try {
        if (part.existsSync()) part.deleteSync();
      } catch (_) {}
      rethrow;
    }
    _progress = 1;
    notifyListeners();
    return file;
  }

  static List<File> _cacheFiles(Directory dir, String keep, {required bool prune}) {
    final List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } on FileSystemException {
      if (prune) return const [];
      rethrow;
    }
    core.DeskEntry inspect(FileSystemEntity entry) {
      int? bytes, modified;
      if (!prune && entry is File) {
        try {
          final stat = entry.statSync();
          bytes = stat.size;
          modified = stat.modified.microsecondsSinceEpoch;
        } on FileSystemException {
          // A cache entry may disappear between enumeration and inspection.
        }
      }
      return (path: entry.path, file: entry is File, bytes: bytes, modified: modified);
    }
    final plan = core.updateDesktopCache(entries: entries.map(inspect).toList(), keep: keep, prune: prune);
    for (final i in plan.discard) {
      try {
        entries[i].deleteSync(recursive: true);
      } on FileSystemException {
        // Stale files can remain until the next cleanup.
      }
    }
    return [for (final i in plan.bases) entries[i] as File];
  }
}

Future<String?> _verifyPackage(String path, int bytes, String expected, String name) async {
  final file = File(path);
  final size = file.existsSync() ? file.lengthSync() : null;
  core.DeskPackage check([String? digest]) => core.updateDesktopPackage(size: size, bytes: bytes, expected: expected, digest: digest);
  var result = check();
  if (result == core.DeskPackage.hash) result = check(await shaOfFile(file.path));
  if (result == core.DeskPackage.accepted) return null;
  if (result == core.DeskPackage.discard) {
    try {
      file.deleteSync();
    } on FileSystemException {
      // Reject this download even when the OS cannot remove it.
    }
    return 'The $name is not the one the release describes';
  }
  return 'The $name is not the size the release says';
}

/// The Windows installer is held to the size and SHA-256 its description gives, and Restart to
/// update runs it silently with /RELAUNCH (windows/installer.iss reopens the app then) and quits this copy.
///
/// What makes it believed is the release key's signature on that description ([UpdateSignature], checked by
/// [MacUpdates] before anything is brought down): the server's word alone, or the network's, is not enough.
///
/// Only a copy the installer put in place updates itself: one in the person's Programs folder, built with a build
/// number ([windowsBuild]). Any other (a build run from its folder) is never looked for.
class WindowsUpdateHost implements UpdateHost {
  WindowsUpdateHost({Map<String, String>? env, String? exe, int? build, String? version, this.launch = _launch, this.quit = _quit})
      : _env = env ?? PlatformInfo.environment,
        _exe = exe ?? PlatformInfo.resolvedExecutable,
        _build = build ?? windowsBuild,
        _version = version ?? const String.fromEnvironment('GHOST_VERSION');

  /// The environment, this app's own path, and the build and version it was made with: given by a test, else real.
  final Map<String, String> _env;
  final String _exe;
  final int _build;
  final String _version;

  /// Starts the installer at the path, detached; and ends this app.
  final Future<void> Function(String path) launch;
  final void Function() quit;

  /// The installer downloaded and checked, waiting for [restart] to run it.
  String? _installer;

  static Future<void> _launch(String path) async {
    await Process.start(path, core.updateWindowsArgs(), mode: ProcessStartMode.detached);
  }

  static void _quit() => exit(0);

  /// Where the installer puts the app: `%LOCALAPPDATA%\Programs\Ghost Messaging` (the folder keeps the name the app
  /// had until 2026-11-27: an install is found there, windows/installer.iss).
  @override
  Future<InstalledMac?> installed() async {
    final dir = core.updateWindowsDir(root: _env['LOCALAPPDATA'] ?? '', exe: _exe, build: _build);
    return dir == null ? null : InstalledMac(version: _version, build: _build, dir: dir);
  }

  @override
  Future<String> install(String path, {required String sha256, required int bytes}) async {
    final error = await _verifyPackage(path, bytes, sha256, 'installer');
    if (error != null) return error;
    _installer = path;
    return 'ready';
  }

  @override
  Future<String> restart() async {
    final path = _installer;
    if (path == null || !File(path).existsSync()) return 'The installer is gone; it is fetched again later';
    await AppCore.beforeExit();
    try {
      await launch(path);
    } catch (e) {
      return 'The installer would not start ($e)';
    }
    quit();
    return 'restarting';
  }
}

/// How this Linux copy was put on the computer, which decides how it updates (GMFB-32).
enum LinuxInstall {
  /// From the .deb: the app's folder is /opt/ghost-messaging, root's. The new .deb is brought down and checked, and
  /// installed with the desktop's own password prompt (polkit's pkexec); where there is none, or the password isn't
  /// given, the person is given the one command that installs it.
  deb,

  /// From the .tar.gz, unpacked where the person chose: the folder is theirs, so the new one is unpacked beside it
  /// and swapped in on Restart to update.
  folder,

  /// The .tar.gz unpacked somewhere this person can't write: the new one is pointed to, not put in place.
  readOnly,
}

/// Linux's half, in Dart alone (GMFB-32, from the Uplink gap review: "Linux auto-update"). What makes a package
/// believed is as on Windows: the release key's signature on its description ([UpdateSignature]), whose size and
/// SHA-256 it must then match.
///
/// - **A folder** ([LinuxInstall.folder], the .tar.gz): the archive is unpacked beside the app's folder
///   (`.ghost-messaging-update`), checked to hold the app, and on Restart to update the running folder is moved aside
///   (`<folder>.old`, removed at the next start), the new one moved into its place and started, and this copy quits.
/// - **The .deb** ([LinuxInstall.deb]): brought down into `~/.cache/ghost-messaging/updates` and checked. Installing a
///   package is root's, so on Restart to update the desktop is asked to: `pkexec apt-get install -y <path>`
///   ([installAsRoot]), polkit's own window asking for the password, never this app; then the new copy is started and
///   this one quits, as on the Mac and Windows. Where there is no pkexec, the password isn't given or apt refuses, the
///   person is given `sudo apt install <path>` ([command]) to run in a terminal, as before there was this.
///
/// Only a copy made with a build number ([windowsBuild], the same `GHOST_BUILD` define) looks for updates: one run from
/// a build folder never does.
class LinuxUpdateHost implements UpdateHost {
  LinuxUpdateHost({Map<String, String>? env, String? exe, int? build, String? version, LinuxInstall? install, this.launch = _launch, this.quit = _quit, this.unpack = _unpack, String? Function()? pkexec, this.asRoot = _asRoot})
      : _findPkexec = pkexec,
        _env = env ?? PlatformInfo.environment,
        _exe = exe ?? PlatformInfo.resolvedExecutable,
        _build = build ?? windowsBuild,
        _version = version ?? const String.fromEnvironment('GHOST_VERSION') {
    kind = install ?? _kindOf(_exe);
  }

  // The environment, where the program runs from, and this copy's build number and version: a test gives its own.
  final Map<String, String> _env;
  final String _exe;
  final int _build;
  final String _version;

  /// How this copy was installed (from where it runs, unless a test says).
  late final LinuxInstall kind;

  /// Starts the app at the path, detached.
  final Future<void> Function(String exe) launch;

  /// Ends this copy, once the new one has been started.
  final void Function() quit;

  /// Unpacks the .tar.gz at [archive] into [into]: null, or why it couldn't.
  final Future<String?> Function(String archive, String into) unpack;

  /// Where the .deb installs the app.
  static const debFolder = '/opt/ghost-messaging';

  /// The folder the archive holds the app in (the workflow's `--transform 's,^bundle,ghost-messaging,'`), and its
  /// program.
  static const archiveFolder = 'ghost-messaging';
  static const program = 'ghost-messaging';

  /// The file of linux.json this copy takes: the folder's archive, or the .deb at the top.
  late final String? part = core.updateDesktopTarget(kind.name).part;

  core.DeskStagePlan _stage({bool tool = false}) => core.updateLinuxStage(
    kind: kind.name, folder: _folder, parent: File(_folder).parent.path, tool: tool,
  );

  /// For the .deb, once it is here and checked: the command that installs it.
  String? command;

  /// Runs [command] (pkexec and what it is to run as root) and answers how it ended: 0 for done, 126 where the
  /// password window was put away, 127 where nobody could be asked.
  final Future<int> Function(List<String> command) asRoot;

  /// Where polkit's pkexec is, which asks for an administrator's password in a window of the desktop's own; null
  /// where it isn't installed. Looked for along PATH once (a test says).
  late final String? pkexec = _findPkexec != null ? _findPkexec() : findProgram('pkexec', env: _env);
  final String? Function()? _findPkexec;

  /// The .deb waiting to be installed with a password, and the SHA-256 it was checked to have.
  String? _deb, _debSha;

  /// Whether Restart to update will have the desktop ask for a password: a .deb is here and pkexec is.
  bool get asksPassword => kind == LinuxInstall.deb && _deb != null;

  /// What installs the .deb at [deb] as root through [pkexec]: apt, by its whole path (pkexec gives what it runs a
  /// bare PATH), told yes to its one question.
  static List<String> installAsRoot(String pkexec, String deb) => core.updateInstallArgs(pkexec, deb);

  static Future<int> _asRoot(List<String> command) async => (await Process.run(command.first, command.sublist(1))).exitCode;

  /// The new app's folder, unpacked and checked, waiting for Restart to update.
  String? _staged;

  /// The folder this copy runs from.
  String get _folder => File(_exe).parent.path;

  /// How the copy at [exe] was installed: the .deb's where it runs from [debFolder]; else a folder, the person's own
  /// where a file can be made beside it.
  static LinuxInstall _kindOf(String exe) {
    if (core.updateLinuxLayout(exe, null) == core.DeskLayout.deb) return LinuxInstall.deb;
    final folder = File(exe).parent;
    try {
      // Writable here and beside it: a file made and removed in the folder that holds the app's.
      final probe = File('${folder.parent.path}/.ghost-messaging-write-test-$pid');
      probe.writeAsStringSync('');
      probe.deleteSync();
      return LinuxInstall.values.byName(core.updateLinuxLayout(exe, true).name);
    } catch (_) {
      return LinuxInstall.values.byName(core.updateLinuxLayout(exe, false).name);
    }
  }

  static Future<void> _launch(String exe) async {
    // Said to be the app opening itself again (GHOST_DESK_AGAIN, desk.dart startedAgain): this copy is still open as
    // the new one starts, which would otherwise only show this one's window and go (GMFB-47, linux/runner/main.cc).
    await Process.start(exe, const [], environment: const {'GHOST_DESK_AGAIN': '1'}, mode: ProcessStartMode.detached, workingDirectory: File(exe).parent.path);
  }

  static void _quit() => exit(0);

  static Future<String?> _unpack(String archive, String into) async {
    final r = await Process.run('tar', ['-xzf', archive, '-C', into]);
    return r.exitCode == 0 ? null : 'The update could not be unpacked (${'${r.stderr}'.trim()})';
  }

  /// `sudo apt install` for a .deb at [path], quoted for a shell.
  static String aptCommand(String path) => core.updateAptCommand(path);

  @override
  Future<InstalledMac?> installed() async {
    final dir = core.updateLinuxDir(cache: _env['XDG_CACHE_HOME'] ?? '', home: _env['HOME'] ?? Directory.systemTemp.path, build: _build);
    if (dir == null) return null;
    // What the last swap moved aside: this copy runs from the new folder now.
    final plan = _stage();
    if (plan.cleanup) {
      try {
        final old = Directory(plan.aside);
        if (old.existsSync()) old.deleteSync(recursive: true);
      } catch (_) {}
    }
    return InstalledMac(version: _version, build: _build, dir: dir);
  }

  @override
  Future<String> install(String path, {required String sha256, required int bytes}) async {
    final error = await _verifyPackage(path, bytes, sha256, 'download');
    if (error != null) return error;
    final plan = _stage(tool: kind == LinuxInstall.deb && pkexec != null);
    switch (plan.action) {
      case core.DeskStage.ready:
        command = aptCommand(path);
        _deb = path;
        _debSha = sha256.toLowerCase();
        return 'ready';
      case core.DeskStage.manual:
        command = aptCommand(path);
        return 'manual: It came from the .deb, which only an administrator can replace. To install it, run $command in a terminal, then open Uplink again.';
      case core.DeskStage.readOnly:
        return 'manual: Its folder ($_folder) isn\'t yours to change. Download the new one from uplinkmessenger.com and unpack it where you can write.';
      case core.DeskStage.unpack:
        final stage = Directory(plan.stage);
        try {
          if (stage.existsSync()) stage.deleteSync(recursive: true);
          stage.createSync(recursive: true);
        } catch (e) {
          return 'There is no room beside the app to unpack the update ($e)';
        }
        final why = await unpack(path, stage.path);
        if (why != null) return why;
        if (!File(plan.executable).existsSync()) {
          try {
            stage.deleteSync(recursive: true);
          } catch (_) {}
          return 'The update does not hold Uplink';
        }
        // Keep the verified archive in the update cache so the next release can reuse its unchanged chunks.
        _staged = plan.app;
        return 'ready';
    }
  }

  @override
  Future<String> restart() async {
    if (kind == LinuxInstall.deb) return _installDeb();
    final staged = _staged;
    if (staged == null || !Directory(staged).existsSync()) return 'The update is gone; it is fetched again later';
    final here = _folder;
    final plan = _stage();
    final aside = plan.aside;
    try {
      if (Directory(aside).existsSync()) Directory(aside).deleteSync(recursive: true);
      Directory(here).renameSync(aside);
    } catch (e) {
      return 'The app\'s folder could not be moved aside ($e)';
    }
    try {
      Directory(staged).renameSync(here);
    } catch (e) {
      // Put back as it was: the copy running now goes on from its own folder.
      try {
        Directory(aside).renameSync(here);
      } catch (_) {}
      return 'The new version could not be put in place ($e)';
    }
    try {
      Directory(File(staged).parent.path).deleteSync(recursive: true);
    } catch (_) {}
    _staged = null;
    await AppCore.beforeExit();
    try {
      await launch(plan.launch);
    } catch (e) {
      return 'The new version is in place but would not start ($e). Open Uplink again.';
    }
    quit();
    return 'restarting';
  }

  /// The .deb's Restart to update: installed as root through pkexec, whose window asks for the password, then the new
  /// copy started and this one ended. `manual: …` with the command to run in a terminal where that didn't happen.
  Future<String> _installDeb() async {
    final deb = _deb, tool = pkexec;
    final exists = deb != null && tool != null && File(deb).existsSync();
    core.DeskElevation check([String? digest]) => core.updateDebElevation(
      tool: tool != null, exists: exists, expected: _debSha, digest: digest,
    );
    var action = check();
    if (action == core.DeskElevation.missing) return 'The update is gone; it is fetched again later';
    // Recheck before elevation even if the same package was accepted earlier.
    if (action == core.DeskElevation.hash) action = check(await shaOfFile(deb!));
    if (action != core.DeskElevation.install) {
      _deb = null;
      return 'The download is not the one the release describes';
    }
    int code;
    try {
      code = await asRoot(installAsRoot(tool!, deb!));
    } catch (_) {
      code = -1;
    }
    final result = core.updateDebResult(code);
    if (result != core.DeskDeb.launch) {
      _deb = null;
      final why = result == core.DeskDeb.cancelled ? 'The password wasn\'t given, so it isn\'t installed yet.' : 'It couldn\'t be installed from here.';
      return 'manual: $why To install it, run $command in a terminal, then open Uplink again.';
    }
    _deb = null;
    await AppCore.beforeExit();
    try {
      await launch(_stage().launch);
    } catch (e) {
      return 'The new version is installed but would not start ($e). Open Uplink again.';
    }
    quit();
    return 'restarting';
  }
}
