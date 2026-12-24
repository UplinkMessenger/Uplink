import 'dart:convert';
import 'dart:io';

import '../desktop/platform.dart';
import 'package:uplink_crypto/crypto.dart';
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
  int _slot = 1;
  bool _fresh = false;
  File _file(int n) => File('${root.path}/$_name.$n');

  @override
  Future<Json> load(String account) async {
    if (!vaultId(account) ||
        PlatformInfo.isWeb ||
        _held != null ||
        !_open.add(account)) {
      denied();
    }
    _held = account;
    _name = 'vault1-$account';
    await root.create(recursive: true);
    final lock = await File(
      '${root.path}/$_name.lock',
    ).open(mode: FileMode.append);
    _lock = lock;
    await lock.lock(FileLock.exclusive);
    final record = await readKey(_name);
    _fresh = record == null;
    if (record == null) {
      if (await _file(0).exists() || await _file(1).exists()) denied();
      _slot = 1;
      return Vault.empty();
    }
    final pair = record.split('.');
    if (pair.length != 2 || !['0', '1'].contains(pair.first)) denied();
    _slot = int.parse(pair.first);
    final key = base64Decode(pair.last);
    try {
      if (key.length != 32 || await _file(_slot).length() > 8 * 1024 * 1024) {
        denied();
      }
      return openJson(
        NetCrypto.derive(key, _name),
        await _file(_slot).readAsBytes(),
      );
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<void> commit(Json document) async {
    if (_lock == null) denied();
    final next = 1 - _slot;
    final key = NetCrypto.randomBytes(32);
    try {
      final box = sealJson(NetCrypto.derive(key, _name), document);
      if (box.length > 8 * 1024 * 1024) denied();
      final record = '$next.${base64Encode(key)}';
      final temp = File('${_file(next).path}.${newVaultId()}');
      await temp.writeAsBytes(box, flush: true);
      await temp.rename(_file(next).path);
      try {
        await writeKey(_name, record);
      } catch (_) {
        // A rejected first save must not turn an empty vault into a vault
        // with a missing record. Under the exclusive lock, remove only the
        // file created by this attempt, and only after confirming absence.
        // Keep both slots on subsequent saves or an ambiguous read.
        if (_fresh && await readKey(_name) == null) {
          await _file(next).delete();
        }
        rethrow;
      }
      // A successful write followed by an unreadable receipt is ambiguous.
      // Do not remove the data, even for the first save.
      if (await readKey(_name) != record) denied();
      _fresh = false;
      _slot = next;
    } finally {
      key.fillRange(0, key.length, 0);
    }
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
