/// The helper programs and libraries of the other networks, fetched when a network is first switched on rather than
/// carried in every copy of the app. The nine bridge helpers were 164 MB of a 523 MB Mac app.
///
/// - **What is believed** is the file's SHA-256 and size, pinned in this build (lib/inbox/helper_pins.g.dart, written
///   by tool/release/release-helpers.mjs), as the on-device model's is (lib/ai/qwen.dart). Where the file comes from is never
///   believed: a server that answers with anything else is answered with a refusal, and nothing of it is run.
/// - **Where it is kept** is the app's own folder on the computer (`helpers/<name>/<sha256>/`), so an update of the app
///   leaves it in place, and a helper that did not change between two releases is not fetched again.
/// - **Computers and Android.** An Android phone fetches them too, into the app, with nothing installed beside it. Its pins are those of the helpers
///   built with the release ([androidPins], tool/release/release.mjs), and it runs them through the system's linker
///   ([helperCommand], lib/inbox/helper_start.dart). An iPhone runs none, and a browser has no files: [here] is null
///   on both, and nothing is offered.
/// - Release adapters must have a pin. Local development builds can use a sibling binary.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' show helperAndroid, HelperTask, HelperFault, Turns, HelperLocal, helperLocal, helperPick, helperDevice, helperPermissions, helperFetchProgress, helperRetire;

import '../app_core.dart';
import '../ai/qwen.dart' show fetchFileInto;
import '../desktop/profile.dart' show DeskProfile;
import '../files/file_digest.dart';
import '../platform_info.dart';
import '../site.dart' show backendUrl;
import 'helper_pins.g.dart';

/// One helper as this build asks for it: the file's name, the version of its source it was built from, and what the
/// file must be.
class HelperPin {
  const HelperPin({required this.file, required this.version, required this.sha256, required this.bytes, this.bundledPath});

  /// Read-only package file. Its expected digest and size are compiled into the app.
  final String? bundledPath;

  /// The file's name as it is kept and run: 'signal-sidecar', 'whatsapp-sidecar.exe', 'libtdjson.dylib'.
  final String file;

  /// The helper's own version (its source's commit), shown with its licence and where its source is.
  final String version;

  /// The file's SHA-256, 64 hex digits in lower case, and its size in bytes.
  final String sha256;
  final int bytes;
}

/// Until a Linux helper is published separately, the package carries that build's copy and its papers.
/// The manifest comes from the compiler, never from a file beside the executable.
Map<String, HelperPin> linuxBundlePins(String manifest, Directory bundle) {
  if (manifest.isEmpty) return const {};
  final pins = <String, HelperPin>{};
  for (final entry in jsonDecode(manifest) as List) {
    if (entry case {'name': final String name, 'version': final String version, 'sha256': final String sha, 'bytes': final int bytes}) {
      if (!const {'signal', 'whatsapp', 'matrix'}.contains(name) || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha) || bytes <= 0) continue;
      final file = '$name-sidecar';
      pins['linux-x64/$name'] = HelperPin(
        file: file, version: version, sha256: sha, bytes: bytes, bundledPath: '${bundle.path}/data/helpers/$name/$sha/$file',
      );
    }
  }
  return pins;
}

Map<String, HelperPin> _devicePins() {
  if (PlatformInfo.isAndroid) return androidPins();
  const bundled = String.fromEnvironment('UPLINK_LINUX_HELPERS');
  if (!PlatformInfo.isLinux || bundled.isEmpty) return helperPins;
  return {...linuxBundlePins(bundled, File(PlatformInfo.resolvedExecutable).parent), ...helperPins};
}

/// The helpers built with this Android release, as tool/release/release.mjs names them to the build:
/// `<name>:<file>:<version>:<sha256>:<bytes>`, one after another with commas. Anything else in it is left out.
Map<String, HelperPin> androidPins([String words = const String.fromEnvironment('UPLINK_ANDROID_HELPERS')]) {
  return {
    for (final it in helperAndroid(words))
      'android-arm64/${it.name}': HelperPin(file: it.pin.file, version: it.pin.version, sha256: it.pin.sha, bytes: it.pin.bytes),
  };
}

/// Fetches [url] into [path]`.part`, going on from what an earlier try left ([fetchFileInto]'s shape): a test gives
/// its own.
typedef HelperFetch = Future<void> Function(String url, String path, {int? most, required void Function(int got, int? whole) got, required bool Function() stop});

class HelperStore extends ChangeNotifier {
  /// Nothing is read or fetched here: a test gives its own [pins], [root], [platform] and [fetch].
  HelperStore({Map<String, HelperPin>? pins, Directory? root, String? platform, String? base, HelperFetch? fetch})
      : _pins = pins ?? _devicePins(),
        _root = root,
        _platform = platform,
        _base = base ?? '$backendUrl/helpers',
        _fetch = fetch ?? fetchFileInto;

  static HelperStore instance = HelperStore();

  final Map<String, HelperPin> _pins;
  final Directory? _root;
  final String? _platform;
  final String _base;
  final HelperFetch _fetch;

  /// Fetches under way by helper, the part of each in hand (0 to 1), and why the last try of one failed.
  final _cancelled = <String>{};
  final _going = <String, Future<String?>>{};
  final _part = <String, double>{};
  final _errors = <String, String>{};

  /// What kind of device this is, as a pin's key names it; null on an iPhone or in a browser, where nothing is fetched.
  static final String? here = helperDevice(PlatformInfo.operatingSystem, PlatformInfo.runtimeVersion).platform;

  String? get _here => _platform ?? here;

  /// The helpers' folder: the one given, else `helpers` in the app's own folder on this computer; on Android, in the
  /// part of the app's storage its backups leave out.
  Directory get root => _root ?? (PlatformInfo.isAndroid
      ? Directory('${Directory.systemTemp.parent.path}/no_backup/helpers')
      : DeskProfile.current.subdirNative('helpers'));

  /// What this build asks [name] to be on this computer, or null where it names none.
  HelperPin? pin(String name) {
    final at = _here;
    return at == null ? null : _pins['$at/$name'];
  }

  /// This build can fetch [name] for this computer.
  bool offers(String name) => pin(name) != null;

  /// Where [name]'s file is kept once fetched, whether or not it is there.
  String? _pathOf(String name) {
    final p = pin(name);
    if (p == null) return null;
    if (p.bundledPath != null) return p.bundledPath;
    final s = PlatformInfo.pathSeparator;
    return '${root.path}$s$name$s${p.sha256}$s${p.file}';
  }

  /// [name]'s file where it is here whole, by its size (its SHA-256 is checked before every start: [ensure]).
  HelperLocal _local(String name, String? path) {
    if (path == null) return helperLocal(null, null);
    final file = File(path);
    return helperLocal(pin(name)?.bytes, file.existsSync() ? file.lengthSync() : null);
  }

  String? kept(String name) {
    final path = _pathOf(name);
    return _local(name, path).kept ? path : null;
  }

  /// [name] is offered and not here yet: switching its network on fetches it first.
  bool wanting(String name) => _local(name, _pathOf(name)).wanting;

  /// The part of [name] in hand while it is being fetched, 0 to 1; null where it is not.
  double? progress(String name) => _going.containsKey(name) ? (_part[name] ?? 0) : null;

  /// Why the last try at [name] failed, until the next one starts.
  String? error(String name) => _errors[name];

  /// [name]'s file, fetched first where it is not here: its path once it is here and is the file this build pins, or
  /// null where this build names none for this computer, the fetch failed ([error] says why), or what came was not
  /// the file. Asked before every start of a helper, as each is read whole against its pin each time. Asked again
  /// while a fetch is under way, it waits for that one.
  Future<String?> ensure(String name) {
    if (_cancelled.contains(name)) return Future.value();
    return _going[name] ??= Future.microtask(() => _ensure(name)).whenComplete(() {
        _going.remove(name);
        _part.remove(name);
        notifyListeners();
      });
  }

  void cancel(String name) {
    if (_going.containsKey(name)) _cancelled.add(name);
  }

  Future<String?> _ensure(String name) async {
    if (_cancelled.contains(name)) return null;
    final p = pin(name), path = _pathOf(name);
    if (p == null || path == null) return null;
    _errors.remove(name);
    // Installed packages may belong to root. Never chmod, replace or delete a bundled file.
    if (p.bundledPath != null) {
      try {
        if (await File(path).length() == p.bytes && await shaOfFile(path) == p.sha256) {
          return _cancelled.contains(name) ? null : path;
        }
      } on FileSystemException {
        // Missing and unreadable files both require the package to be restored.
      }
      _errors[name] = 'The installed helper is missing or damaged. Reinstall Uplink.';
      return null;
    }
    return AppCore.use((device) async {
      final core = device.running;
      var active = false;
      try {
        final file = File(path), part = File('$path.part');
        var work = await core.helperWant(
          name: name, pin: (file: p.file, version: p.version, bytes: p.bytes, sha: p.sha256),
          size: await file.exists() ? await file.length() : null,
        );
        active = work.steps.isNotEmpty;
        while (!_cancelled.contains(name)) {
          var advanced = false;
          for (final step in work.steps) {
            if (_cancelled.contains(name)) return null;
            var size = 0, sha = '';
            switch (step.task) {
              case HelperTask.fetch:
                _part[name] = 0;
                notifyListeners();
                var told = DateTime.fromMillisecondsSinceEpoch(0);
                await _fetch('$_base/${step.place}', path, most: step.bytes, stop: () => _cancelled.contains(name), got: (got, _) {
                  final now = DateTime.now();
                  final progress = helperFetchProgress(got: got, bytes: step.bytes, elapsed: now.difference(told).inMicroseconds);
                  _part[name] = progress.part;
                  if (progress.tell) {
                    told = now;
                    notifyListeners();
                  }
                });
              case HelperTask.check:
              case HelperTask.checkPart:
                final target = step.task == HelperTask.check ? file : part;
                size = await target.length();
                if (helperLocal(step.bytes, size).kept) sha = await shaOfFile(target.path);
              case HelperTask.place:
                await _mayRun(part.path);
                await part.rename(path);
              case HelperTask.drop:
                await file.delete();
                continue;
              case HelperTask.dropPart:
                await part.delete();
                continue;
              case HelperTask.dropOthers:
                unawaited(_prune(name, keep: p.sha256));
                continue;
              case HelperTask.clear:
                return null;
            }
            advanced = true;
            work = await core.helperDid(name: name, task: step.task, size: size, sha: sha);
          }
          if (advanced) continue;
          if (work.ready != null) {
            await _mayRun(path);
            return _cancelled.contains(name) ? null : path;
          }
          if (work.fault == HelperFault.wrongFile) throw const FormatException('What came was not the file this version of Uplink asks for');
          throw const FileSystemException();
        }
        return null;
      } catch (e) {
        if (!_cancelled.contains(name)) {
          _errors[name] = e is FormatException ? e.message : "Couldn't download it. Check the connection and try again.";
        }
        return null;
      } finally {
        if (active) await core.helperCancel(name);
      }
    });
  }

  /// Lets the file at [path] be run, where it can't be yet. Windows asks nothing of a file for that.
  static Future<void> _mayRun(String path) async {
    final permissions = helperPermissions(PlatformInfo.operatingSystem, (await FileStat.stat(path)).mode);
    if (permissions == null) return;
    final r = await Process.run(permissions.command, [permissions.mode, path]);
    if (r.exitCode != 0) throw FileSystemException('Could not be made to run', path);
  }

  /// Deletes the copies of [name] this build no longer asks for: an update's new helper leaves the old one behind.
  Future<void> _prune(String name, {required String keep}) async {
    try {
      final dir = Directory('${root.path}${PlatformInfo.pathSeparator}$name');
      await for (final e in dir.list()) {
        if (e is Directory && helperRetire(e.path, keep)) await e.delete(recursive: true);
      }
    } catch (_) {}
  }

  /// Deletes [name]'s file from this computer: its network was switched off, and nothing else runs it.
  Future<void> forget(String name) async {
    _cancelled.add(name);
    await _going[name];
    _errors.remove(name);
    try {
      final dir = Directory('${root.path}${PlatformInfo.pathSeparator}$name');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {} finally {
      _cancelled.remove(name);
    }
    notifyListeners();
  }

  /// Where the helper [name] is on this computer: the first of [beside] that is there (beside the app; in a build of
  /// one's own also where the environment says and the checkout's: helperPlace, lib/inbox/helper_start.dart), else the fetched one, fetched now where [fetch] allows and this build offers it.
  /// Null where it is nowhere and cannot be fetched.
  Future<String?> locate(String name, {required List<String> beside, bool fetch = true}) async {
    if (_cancelled.contains(name)) return null;
    final local = beside.where((path) => path.isNotEmpty && File(path).existsSync()).firstOrNull;
    final plan = helperPick(name: name, release: kReleaseMode, beside: local, offered: offers(name), fetch: fetch, kept: !fetch && kept(name) != null);
    return switch (plan.place) {
      .beside => plan.binary,
      .pin => await ensure(name),
      .none => null,
    };
  }
}

