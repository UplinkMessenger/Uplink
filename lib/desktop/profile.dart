import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:io' show Directory, File, FileSystemEntity, FileSystemEntityType, FileSystemException, pid;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../platform_info.dart';

/// Thrown when an explicitly requested desktop profile path (via `GHOST_DESK_DIR` or a launch `folder`)
/// cannot be created, listed, or written. Startup stops rather than falling back to the default profile.
class DeskProfileUnavailable implements Exception {
  const DeskProfileUnavailable(this.path, this.reason);

  final String path;
  final String reason;

  @override
  String toString() => 'DeskProfileUnavailable($path): $reason';
}

/// Resolved data, cache, and state locations for a desktop profile.
///
/// Without an explicit override (`GHOST_DESK_DIR` or launch `folder`), this preserves the existing platform
/// default directories, including `$HOME/Library/Caches/Ghost Messaging` on macOS.
/// With an explicit override, data, cache (including macOS cache), task logs, and sync state are isolated
/// under the selected profile directory.
class DeskProfile {
  const DeskProfile({
    required this.dataDir,
    required this.cacheDir,
    required this.stateDir,
    this.isolated = false,
  });

  /// Environment variable selecting an explicit desktop profile folder.
  static const envKey = 'GHOST_DESK_DIR';

  /// Root directory for profile data (`pairing.json`, `prefs.json`, `standalone/`, `space-files/`, helpers).
  final Directory dataDir;

  /// Root directory for profile caches (`space-files/` downloads and isolated kept caches).
  final Directory cacheDir;

  /// Root directory for profile state (`folder-sync/`, `<assistant>-tasks/`).
  final Directory stateDir;

  /// Whether this profile came from an explicit override rather than the platform default installation.
  final bool isolated;

  /// Whether an ad-hoc Mac build uses the local profile without Keychain.
  static bool localMac = false;

  static DeskProfile? _active;
  static int _probeSeq = 0;

  /// The profile resolved at desktop startup, or null before launch initialization.
  static DeskProfile? get active => _active;

  /// Records the active desktop profile for the current process.
  static void activate(DeskProfile? profile) {
    _active = profile;
  }

  /// Resets the active profile and local-Mac state for tests.
  @visibleForTesting
  static void reset() {
    _active = null;
    localMac = false;
  }

  /// The active desktop profile, falling back to environment/default resolution when desktop startup has not run.
  static DeskProfile get current => _active ?? fromEnvironment();

  /// Platform default desktop profile directory (without `GHOST_DESK_DIR`).
  static Directory defaultDir({
    Map<String, String>? env,
    bool? isMacOS,
    bool? isWindows,
    bool? isIOS,
    bool? localMac,
    bool review = const bool.fromEnvironment('UPLINK_REVIEW'),
    String? systemTempPath,
    String? systemTempParentPath,
  }) {
    final environment = env ?? PlatformInfo.environment;
    final macOS = isMacOS ?? PlatformInfo.isMacOS;
    final windows = isWindows ?? PlatformInfo.isWindows;
    final ios = isIOS ?? PlatformInfo.isIOS;
    final useLocalMac = localMac ?? DeskProfile.localMac;
    return Directory(core.deskPaths(mac: macOS, windows: windows, review: review, local: useLocalMac,
        roots: (
          appData: environment['APPDATA'], home: environment['HOME'],
          fallback: ios ? (systemTempParentPath ?? Directory.systemTemp.parent.path) : (systemTempPath ?? Directory.systemTemp.path),
        )).data);
  }

  static String? defaultMacCachePath({Map<String, String>? env, bool? isMacOS}) {
    final environment = env ?? PlatformInfo.environment;
    final macOS = isMacOS ?? PlatformInfo.isMacOS;
    return core.deskMacCache(macOS, environment['HOME']);
  }

  /// Resolves a profile from an optional explicit [folder] (null or empty uses platform defaults).
  static DeskProfile resolve({
    String? folder,
    Map<String, String>? env,
    bool? isMacOS,
    bool? isWindows,
    bool? isIOS,
    bool? localMac,
    bool review = const bool.fromEnvironment('UPLINK_REVIEW'),
    String? systemTempPath,
    String? systemTempParentPath,
  }) {
    final environment = env ?? PlatformInfo.environment;
    final paths = core.deskPaths(folder: folder, mac: isMacOS ?? PlatformInfo.isMacOS, windows: isWindows ?? PlatformInfo.isWindows,
        review: review, local: localMac ?? DeskProfile.localMac,
        roots: (
          appData: environment['APPDATA'], home: environment['HOME'],
          fallback: (isIOS ?? PlatformInfo.isIOS) ? (systemTempParentPath ?? Directory.systemTemp.parent.path) : (systemTempPath ?? Directory.systemTemp.path),
        ));
    final data = Directory(paths.data);
    return DeskProfile(dataDir: data, cacheDir: Directory(paths.cache), stateDir: data, isolated: paths.isolated);
  }

  /// Resolves a profile using `GHOST_DESK_DIR` from [env] when present and non-empty.
  static DeskProfile fromEnvironment({
    Map<String, String>? env,
    bool? isMacOS,
    bool? isWindows,
    bool? isIOS,
    bool? localMac,
    bool review = const bool.fromEnvironment('UPLINK_REVIEW'),
    String? systemTempPath,
    String? systemTempParentPath,
  }) {
    final environment = env ?? PlatformInfo.environment;
    return resolve(
      folder: environment[envKey],
      env: environment,
      isMacOS: isMacOS,
      isWindows: isWindows,
      isIOS: isIOS,
      localMac: localMac,
      review: review,
      systemTempPath: systemTempPath,
      systemTempParentPath: systemTempParentPath,
    );
  }

  Directory get filesDataDir => Directory('${dataDir.path}/space-files');
  Directory get filesCacheDir => Directory('${cacheDir.path}/space-files');
  Directory get folderSyncDir => Directory('${stateDir.path}${PlatformInfo.pathSeparator}folder-sync');
  Directory taskLogsDir(String assistantName) => Directory('${stateDir.path}/$assistantName-tasks');
  Directory get keptCacheDir => Directory('${cacheDir.path}${PlatformInfo.pathSeparator}kept');
  Directory subdir(String name) => Directory('${dataDir.path}/$name');
  Directory subdirNative(String name) => Directory('${dataDir.path}${PlatformInfo.pathSeparator}$name');

  /// Directories FolderSync must never sync: this profile's own directories plus the platform default
  /// installation and macOS cache directories.
  List<String> protectedFolders({
    Map<String, String>? env,
    bool? isMacOS,
    bool? isWindows,
    bool? isIOS,
    bool? localMac,
    bool review = const bool.fromEnvironment('UPLINK_REVIEW'),
    String? systemTempPath,
    String? systemTempParentPath,
  }) {
    final defaultData = defaultDir(
      env: env,
      isMacOS: isMacOS,
      isWindows: isWindows,
      isIOS: isIOS,
      localMac: localMac,
      review: review,
      systemTempPath: systemTempPath,
      systemTempParentPath: systemTempParentPath,
    );
    final macCache = defaultMacCachePath(env: env, isMacOS: isMacOS);
    return core.deskProtected(
      data: dataDir.path, cache: cacheDir.path, state: stateDir.path,
      folderSync: folderSyncDir.path, defaultData: defaultData.path, macCache: macCache,
    );
  }

  static bool _directory(FileSystemEntityType type, {bool after = false}) => core.deskDirectory(
    after: after, missing: type == FileSystemEntityType.notFound, directory: type == FileSystemEntityType.directory,
  );

  /// Verifies that this profile's root directory can be created, listed, and written to.
  /// Throws [DeskProfileUnavailable] if the path is blank, not a directory, or inaccessible.
  Future<void> ensureAccessible() async {
    final path = dataDir.path;
    if (core.deskProfileBlank(path)) {
      throw DeskProfileUnavailable(path, 'Profile path must not be blank.');
    }
    try {
      final plan = core.deskProfileProbe(
        root: path, state: stateDir.path, separator: PlatformInfo.pathSeparator, process: pid,
      );
      for (final check in plan.checks) {
        switch (check) {
          case core.DeskProfileAction.check:
            if (!_directory(await FileSystemEntity.type(path))) {
              throw DeskProfileUnavailable(path, 'Path exists and is not a directory.');
            }
          case core.DeskProfileAction.create:
            await dataDir.create(recursive: true);
          case core.DeskProfileAction.verify:
            if (!_directory(await FileSystemEntity.type(path), after: true)) {
              throw DeskProfileUnavailable(path, 'Path is not a directory.');
            }
          case core.DeskProfileAction.list:
            await dataDir.list(followLinks: false).take(1).drain<void>();
          case core.DeskProfileAction.probe:
            // Reserve a number only once preceding checks pass. Never
            // delete a file whose exclusive creation failed.
            final probe = File('${plan.prefix}${_probeSeq++}');
            await probe.create(exclusive: true);
            await probe.delete();
          case core.DeskProfileAction.cache:
            if (!_directory(await FileSystemEntity.type(cacheDir.path))) {
              throw DeskProfileUnavailable(cacheDir.path, 'Cache path exists and is not a directory.');
            }
          case core.DeskProfileAction.state:
            if (!_directory(await FileSystemEntity.type(stateDir.path))) {
              throw DeskProfileUnavailable(stateDir.path, 'State path exists and is not a directory.');
            }
        }
      }
    } on DeskProfileUnavailable {
      rethrow;
    } on FileSystemException catch (e) {
      final detail = e.osError?.message;
      throw DeskProfileUnavailable(path, detail != null && detail.isNotEmpty ? detail : e.message);
    } on ArgumentError catch (e) {
      throw DeskProfileUnavailable(path, '${e.message ?? e}');
    }
  }
}
