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
    final name = macOS && review
        ? 'Uplink Review'
        : useLocalMac
            ? 'Ghost Messaging Local'
            : 'Ghost Messaging';
    final appData = environment['APPDATA'];
    if (windows && appData != null) return Directory('$appData\\$name');
    // iOS gives a Flutter app no HOME: the container is the parent of its tmp folder.
    final home = environment['HOME'] ??
        (ios ? (systemTempParentPath ?? Directory.systemTemp.parent.path) : (systemTempPath ?? Directory.systemTemp.path));
    return Directory('$home/Library/Application Support/$name');
  }

  /// Platform default macOS cache directory, or null when not on macOS or HOME is absent.
  static String? defaultMacCachePath({Map<String, String>? env, bool? isMacOS}) {
    final environment = env ?? PlatformInfo.environment;
    final macOS = isMacOS ?? PlatformInfo.isMacOS;
    final home = environment['HOME'];
    if (macOS && home != null) return '$home/Library/Caches/Ghost Messaging';
    return null;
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
    if (folder != null && folder.isNotEmpty) {
      final dataDir = Directory(folder);
      final cacheDir = Directory('${dataDir.path}/cache');
      return DeskProfile(dataDir: dataDir, cacheDir: cacheDir, stateDir: dataDir, isolated: true);
    }
    final dataDir = defaultDir(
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
    final cacheDir = macCache != null ? Directory(macCache) : Directory('${dataDir.path}/cache');
    return DeskProfile(dataDir: dataDir, cacheDir: cacheDir, stateDir: dataDir, isolated: false);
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
    final folders = <String>{
      dataDir.path,
      cacheDir.path,
      stateDir.path,
      folderSyncDir.path,
      defaultData.path,
      ?macCache,
    };
    return folders.toList(growable: false);
  }

  /// Verifies that this profile's root directory can be created, listed, and written to.
  /// Throws [DeskProfileUnavailable] if the path is blank, not a directory, or inaccessible.
  Future<void> ensureAccessible() async {
    final path = dataDir.path;
    if (path.trim().isEmpty) {
      throw DeskProfileUnavailable(path, 'Profile path must not be blank.');
    }
    try {
      final type = await FileSystemEntity.type(path);
      if (type != FileSystemEntityType.notFound && type != FileSystemEntityType.directory) {
        throw DeskProfileUnavailable(path, 'Path exists and is not a directory.');
      }
      await dataDir.create(recursive: true);
      final afterType = await FileSystemEntity.type(path);
      if (afterType != FileSystemEntityType.directory) {
        throw DeskProfileUnavailable(path, 'Path is not a directory.');
      }
      await dataDir.list(followLinks: false).take(1).drain<void>();
      final probe = File('$path${PlatformInfo.pathSeparator}.uplink-profile-probe-$pid-${_probeSeq++}');
      // Never remove a file that already existed when the exclusive create failed.
      await probe.create(exclusive: true);
      await probe.delete();
      final cacheType = await FileSystemEntity.type(cacheDir.path);
      if (cacheType != FileSystemEntityType.notFound && cacheType != FileSystemEntityType.directory) {
        throw DeskProfileUnavailable(cacheDir.path, 'Cache path exists and is not a directory.');
      }
      if (stateDir.path != dataDir.path) {
        final stateType = await FileSystemEntity.type(stateDir.path);
        if (stateType != FileSystemEntityType.notFound && stateType != FileSystemEntityType.directory) {
          throw DeskProfileUnavailable(stateDir.path, 'State path exists and is not a directory.');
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
