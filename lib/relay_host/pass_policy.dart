import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:io';

import '../desktop/private_file_writer.dart';
import '../platform_info.dart';

/// A non-secret requirement in the relay's shared directory survives a lost
/// credential store and moves between the app, tray and headless host.
class RelayPassPolicy {
  const RelayPassPolicy(this.dir);
  final Directory? dir;
  static const fileName = 'pass-policy.json';
  static const unavailable = 'Relay pass phrase unavailable. Restore the saved pass phrase and its file permissions, then retry.';
  File get _file => File('${dir!.path}${PlatformInfo.pathSeparator}$fileName');

  Future<bool?> _required() async {
    if (dir == null) return null;
    try {
      if (await FileSystemEntity.isLink(_file.path)) throw const FormatException();
      return core.hostingPolicy(await _file.readAsString()) ?? (throw const FormatException());
    } on PathNotFoundException {
      // Before the policy file, a log of successful pass checks was evidence
      // that this relay required a phrase.
      if (await File('${dir!.path}${PlatformInfo.pathSeparator}hub-pass.json').exists()) return true;
      return null;
    }
  }

  Future<void> _mark(bool required) async {
    if (dir == null) return;
    await const PrivateFileWriter().writePrivateFile(_file, core.hostingMark(required));
  }

  Future<String?> load(Future<String?> Function() read) async {
    try {
      final required = await _required();
      final pass = await read();
      final present = pass != null && pass.isNotEmpty;
      switch (core.hostingCredential(required, present)) {
        case core.HostPass.unavailable:
          throw StateError(unavailable);
        case core.HostPass.require:
          await _mark(true);
        case core.HostPass.clear:
          await _mark(false);
        case core.HostPass.unchanged:
          break;
      }
      return present ? pass : null;
    } catch (_) {
      throw StateError(unavailable);
    }
  }

  /// A partial write may require recovery, but never downgrades protection.
  /// Only explicit removal may clear the requirement.
  Future<void> save(String pass, Future<void> Function(String) write, Future<String?> Function() read, {bool transfer = false}) async {
    try {
      core.HostSave? step;
      var ok = true;
      while (true) {
        step = core.hostingSavePass(after: step, present: pass.isNotEmpty, transfer: transfer, ok: ok);
        switch (step) {
          case core.HostSave.inspect:
            ok = await _required() != true;
          case core.HostSave.require:
            await _mark(true);
          case core.HostSave.write:
            await write(pass);
          case core.HostSave.read:
            ok = (await read() ?? '') == pass;
          case core.HostSave.clear:
            await _mark(false);
          case core.HostSave.stop:
            throw StateError(unavailable);
          case core.HostSave.done:
            return;
        }
      }
    } catch (_) {
      throw StateError(unavailable);
    }
  }
}
