import 'dart:typed_data';
import 'dart:io';

import '../desktop/platform.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../platform_info.dart';
import '../plugins/pack/installed.dart';
import '../sms.dart';
import 'vault.dart';

/// Write the new generation first, then commit its slot and fresh encryption
/// key together in the device secret store. Never fall back to an old slot.
class DeviceStore implements VaultStore {
  DeviceStore({Directory? root, this.readKey = _read, this.writeKey = _write})
    : root =
          root ??
          Directory('${InstalledPlugins.instance.root.parent.path}/vault');
  final Directory root;
  final Future<String?> Function(String) readKey;
  final Future<void> Function(String, String) writeKey;
  static Future<String?> _read(String name) => PlatformInfo.isAndroid
      ? Sms.instance.secretRead(name)
      : MacPlatform.keyRead(name, strict: true);
  static Future<void> _write(String name, String value) async {
    if (PlatformInfo.isAndroid) {
      await Sms.instance.secretKeep(name, value);
    } else if (!await MacPlatform.keyWrite(name, value)) {
      denied();
    }
  }

  static final _open = <String>{};
  String? _held;
  RandomAccessFile? _lock;
  late String _name;
  File _file(int n) => File('${root.path}/$_name.$n');

  @override
  Future<VaultKept> load(String account) async {
    if (!vaultId(account) ||
        PlatformInfo.isWeb ||
        _held != null ||
        !_open.add(account)) {
      denied();
    }
    _held = account;
    _name = core.vaultName(account)!;
    await root.create(recursive: true);
    final lock = await File(
      '${root.path}/$_name.lock',
    ).open(mode: FileMode.append);
    _lock = lock;
    await lock.lock(FileLock.exclusive);
    final record = await readKey(_name);
    if (record == null) {
      final exists = await _file(0).exists() || await _file(1).exists();
      return (record: null, file: exists ? Uint8List(0) : null);
    }
    final file = _file(core.vaultSlot(record) ?? denied());
    if (await file.length() > core.vaultMost()) denied();
    return (record: record, file: await file.readAsBytes());
  }

  @override
  Future<void> commit(int slot, Uint8List sealed, String record) async {
    if (_lock == null) denied();
    final file = _file(slot);
    final temp = File('${file.path}.${newVaultId()}');
    try {
      await temp.writeAsBytes(sealed, flush: true);
      await temp.rename(file.path);
      await writeKey(_name, record);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  @override
  Future<String?> read() => readKey(_name);

  @override
  Future<void> delete(int slot) async {
    final file = _file(slot);
    if (await file.exists()) await file.delete();
  }

  @override
  Future<void> close() async {
    try {
      await _lock?.close();
    } finally {
      _lock = null;
      if (_held != null) _open.remove(_held);
      _held = null;
    }
  }
}
