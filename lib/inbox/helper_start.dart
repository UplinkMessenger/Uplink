import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../platform_info.dart';
import '../sms.dart';

final _device = core.helperDevice(PlatformInfo.operatingSystem, PlatformInfo.runtimeVersion);

/// Where a network's helper program is on a computer, and how it is started (the audit of the bridges, 2026-12-11).
///
/// A build people are given runs the helper that came with it and nothing else: inside the app on a Mac
/// (Contents/Helpers), beside the program on Windows and Linux. Only a build of one's own (flutter run, a test) also
/// looks where [env] says and in the checkout's build folder. A released app once looked in both, so whatever could
/// set a variable for it, or have it started in a folder of its choosing, had its own program run as Uplink's and
/// handed the person's sign-ins.
///
/// [name] is the program's without its ending: 'signal-sidecar'. Null where there is none.
String? helperPlace(
  String name, {
  required String env,
  bool released = kReleaseMode,
  Map<String, String>? environment,
  String? program,
  String? folder,
}) {
  final paths = core.helperPaths((
    name: name, os: PlatformInfo.operatingSystem, beside: File(program ?? PlatformInfo.resolvedExecutable).parent.path,
    folder: folder ?? Directory.current.path, release: released, named: (environment ?? PlatformInfo.environment)[env],
  ));
  for (final path in paths) {
    if (File(path).existsSync()) return path;
  }
  return null;
}

/// How the helper at [binary] is run with [args]. Android 10 and later refuse to run a program from an app's own folder,
/// where a fetched one is (lib/inbox/helper_store.dart), but let the system's linker load one from there and run it.
(String, List<String>) helperCommand(String binary, List<String> args, {bool? android}) {
  final plan = core.helperProgram(binary: binary, args: args, android: android ?? _device.android);
  return (plan.binary, plan.args);
}

/// Deletes the files a network brought down and the copies of those sent through it, in its folder [dir], as it is
/// signed out of. What the network holds is untouched.
Future<void> forgetHelperFiles(String dir) async {
  try {
    final files = Directory('$dir/files');
    if (await files.exists()) await files.delete(recursive: true);
  } catch (e) {
    debugPrint('$dir/files: $e');
  }
  // This also runs for an account that has no running helper. Leave the
  // current, empty chats.json for another device database to read.
  try {
    final folder = Directory(dir);
    if (!await folder.exists()) return;
    final copies = <String, File>{};
    await for (final entry in folder.list(followLinks: false)) {
      if (entry is File) copies[entry.uri.pathSegments.last] = entry;
    }
    for (final name in core.helperHistoryCopies(copies.keys.toList())) {
      try {
        await copies[name]!.delete();
      } on FileSystemException catch (e) {
        debugPrint('Helper history cleanup: $e');
      }
    }
  } on FileSystemException catch (e) {
    debugPrint('Helper folder cleanup: $e');
  }
}

/// Whether an earlier sign-out left something of the account in a network's folder [dir]. Until 0.13.64 (2026-12-12)
/// signing out of Signal or WhatsApp emptied the chats and left people's names and numbers in the same file, and until
/// 0.13.62 no network's files went.
///
/// Never where a sign-in is kept, whether or not it can be read just now (its key may only be locked away), nor where a
/// chat is: one the network itself ended keeps its chats to be read.
Future<bool> leftBehind(String dir) async {
  try {
    final kept = File('$dir/chats.json');
    final session = await Stream.fromIterable(_device.sessions).asyncMap((file) => File('$dir/$file').exists()).contains(true);
    if (session) return false;
    final head = await kept.exists() ? Uint8List.fromList(await kept.openRead(0, _device.probe).expand((b) => b).toList()) : null;
    String? body;
    bool? files;
    while (true) {
      switch (core.helperCleanup(session: session, head: head, body: body, files: files)) {
        case .keep:
          return false;
        case .clear:
          return true;
        case .read:
          body = await kept.readAsString();
        case .files:
          files = await Directory('$dir/files').exists();
      }
    }
  } catch (e) {
    debugPrint('$dir: $e');
    return false;
  }
}

/// Clears it, for a network that is switched off and so has no helper to say whether it is signed in; one switched on is
/// asked first (each network's _askWhere).
Future<void> clearLeftBehind(String dir) async {
  if (!await leftBehind(dir)) return;
  try {
    final kept = File('$dir/chats.json');
    if (await kept.exists()) await kept.delete();
  } catch (e) {
    debugPrint('$dir: $e');
  }
  await forgetHelperFiles(dir);
}

/// The key a helper seals its session file with (sidecar seal.go): made here, one for each network, kept where this
/// device keeps the account's words (the Keychain on a Mac, Android's vault; on Windows and Linux, which have no
/// keychain of Uplink's yet, a file only this person can read), and handed to the helper as the first line on its
/// standard input.
class HelperSeal {
  /// What a sealed file begins with. Twelve bytes of nonce follow it, then AES-256-GCM's output and tag, with the mark
  /// and the file's own name authenticated beside it.
  static String get mark => _device.mark;

  /// What the helper is told, in its environment: that the key comes first on its input. Never the key.
  static final environment = {_device.environment: _device.input};

  /// [network]'s key; made where there is none. Null where the device can't keep one, and where there is none while
  /// [dir] holds a session sealed with one: the keychain may only be locked, so no new key takes the old one's place,
  /// and the sign-in there is left as it is.
  static Future<Uint8List?> keyFor(String network, String dir) async {
    try {
      final name = core.helperKeys(network: network).name;
      final kept = core.helperKeys(network: network, stored: await Sms.instance.secretRead(name));
      if (kept.key case final key?) return key;
      var locked = false;
      for (final file in _device.sessions) {
        final f = File('$dir/$file');
        if (!await f.exists()) continue;
        final head = await f.openRead(0, mark.length).expand((bytes) => bytes).toList();
        if (isSealed(head)) {
          locked = true;
          break;
        }
      }
      final made = core.helperKeys(network: network, locked: locked).keep;
      if (made == null) return null;
      await Sms.instance.secretKeep(name, made);
      return core.helperKeys(network: network, stored: await Sms.instance.secretRead(name), made: made).key;
    } catch (e) {
      debugPrint('$network: no key to seal its session with: $e');
      return null;
    }
  }

  static String line(Uint8List key) => core.helperKeyLine(key);

  static bool isSealed(List<int> data) => core.helperSealed(Uint8List.fromList(data.take(mark.length).toList()));

  /// Runs the helper at [binary] with its session in [dir], handing it [key] where there is one.
  static Future<Process> start(String binary, String dir, {Uint8List? key}) async {
    final (program, args) = helperCommand(binary, ['--dir', dir]);
    final p = await Process.start(program, args, environment: key == null ? null : environment);
    if (key != null) p.stdin.writeln(line(key));
    return p;
  }
}
