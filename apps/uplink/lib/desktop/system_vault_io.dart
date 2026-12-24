import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart';

import 'package:uplink_crypto/aside.dart';
import '../platform_info.dart';

/// Secrets kept by the computer itself where it isn't a Mac (system_vault.dart): on Windows sealed with DPAPI for this
/// person on this computer, in files of the app's own under %LOCALAPPDATA% (not the roaming profile); on Linux in the
/// Secret Service, where one is running. Each answers quietly (null, false) where it can't, as the Keychain's calls do.
class SystemVault {
  SystemVault._();

  static Future<bool>? _usable;

  @visibleForTesting
  static Future<bool> Function()? usableForTest;

  @visibleForTesting
  static Future<String?> Function(String account)? readForTest;

  @visibleForTesting
  static Future<bool> Function(String account, String value)? writeForTest;

  @visibleForTesting
  static Future<bool> Function(String account)? deleteForTest;

  @visibleForTesting
  static void resetForTest() {
    _usable = null;
    usableForTest = null;
    readForTest = null;
    writeForTest = null;
    deleteForTest = null;
  }

  /// Whether this computer has one that works: always on Windows; on Linux where libsecret is installed and a Secret
  /// Service answers. Asked once a run.
  static Future<bool> usable() {
    final override = usableForTest;
    if (override != null) return override();
    if (readForTest != null || writeForTest != null || deleteForTest != null) return Future.value(true);
    return _usable ??= _check();
  }

  static Future<bool> _check() async {
    if (PlatformInfo.isWindows) return _Windows.works();
    if (PlatformInfo.isLinux) return _run(() => _Linux.works(), false);
    return false;
  }

  /// The secret kept for [account]; null where there is none, or it can't be read.
  static Future<String?> read(String account) async {
    if (!await usable()) return null;
    final override = readForTest;
    if (override != null) return override(account);
    if (PlatformInfo.isWindows) return _Windows.read(account);
    return _run(() => _Linux.read(account), null);
  }

  /// [value] kept for [account]; false where it couldn't be.
  static Future<bool> write(String account, String value) async {
    if (!await usable()) return false;
    final override = writeForTest;
    if (override != null) return override(account, value);
    if (PlatformInfo.isWindows) return _Windows.write(account, value);
    return _run(() => _Linux.write(account, value), false);
  }

  /// What is kept for [account] deleted; false where nothing could be.
  static Future<bool> delete(String account) async {
    if (!await usable()) return false;
    final override = deleteForTest;
    if (override != null) return override(account);
    if (PlatformInfo.isWindows) return _Windows.delete(account);
    return _run(() => _Linux.delete(account), false);
  }

  /// [job] in an isolate of its own: the Secret Service is asked over D-Bus, and may ask the person to unlock their
  /// keyring first, which would hold the app's own thread for as long as that takes.
  static Future<T> _run<T>(T Function() job, T otherwise) async {
    try {
      return await runAside(job).timeout(const Duration(minutes: 2));
    } catch (_) {
      return otherwise;
    }
  }
}

// --- Windows: DPAPI -------------------------------------------------------------------------------------------------

final class _Blob extends Struct {
  @Uint32()
  external int cbData;
  external Pointer<Uint8> pbData;
}

typedef _CryptC = Int32 Function(Pointer<_Blob>, Pointer<Utf16>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _CryptD = int Function(Pointer<_Blob>, Pointer<Utf16>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);
typedef _UnprotectC = Int32 Function(Pointer<_Blob>, Pointer<Pointer<Utf16>>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _UnprotectD = int Function(Pointer<_Blob>, Pointer<Pointer<Utf16>>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);
typedef _LocalFreeC = Pointer<Void> Function(Pointer<Void>);

class _Windows {
  /// Never shows a dialog (CRYPTPROTECT_UI_FORBIDDEN).
  static const _quiet = 0x1;

  /// Mixed into every seal, so a blob of another program's can't be opened as one of these.
  static final _entropy = utf8.encode('Uplink system vault v1');

  static DynamicLibrary? _crypt, _kernel;

  static Directory get _dir {
    final local = PlatformInfo.environment['LOCALAPPDATA'] ?? PlatformInfo.environment['APPDATA'] ?? Directory.systemTemp.path;
    return Directory('$local\\Uplink\\vault');
  }

  /// One file an account: its name in hex, so any name is a file's.
  static File _file(String account) => File('${_dir.path}\\${utf8.encode(account).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}.dpapi');

  static bool works() {
    try {
      _crypt ??= DynamicLibrary.open('crypt32.dll');
      _kernel ??= DynamicLibrary.open('kernel32.dll');
      final sealed = _seal(utf8.encode('check'));
      return sealed != null && utf8.decode(_open(sealed) ?? const []) == 'check';
    } catch (_) {
      return false;
    }
  }

  static Uint8List? _seal(List<int> clear) => _call(clear, protect: true);
  static Uint8List? _open(List<int> sealed) => _call(sealed, protect: false);

  static Uint8List? _call(List<int> bytes, {required bool protect}) {
    final crypt = _crypt!, kernel = _kernel!;
    final free = kernel.lookupFunction<_LocalFreeC, _LocalFreeC>('LocalFree');
    final input = calloc<_Blob>(), extra = calloc<_Blob>(), output = calloc<_Blob>();
    final data = calloc<Uint8>(bytes.isEmpty ? 1 : bytes.length), salt = calloc<Uint8>(_entropy.length);
    try {
      data.asTypedList(bytes.length).setAll(0, bytes);
      salt.asTypedList(_entropy.length).setAll(0, _entropy);
      input.ref
        ..cbData = bytes.length
        ..pbData = data;
      extra.ref
        ..cbData = _entropy.length
        ..pbData = salt;
      final ok = protect
          ? crypt.lookupFunction<_CryptC, _CryptD>('CryptProtectData')(input, nullptr, extra, nullptr, nullptr, _quiet, output)
          : crypt.lookupFunction<_UnprotectC, _UnprotectD>('CryptUnprotectData')(input, nullptr, extra, nullptr, nullptr, _quiet, output);
      if (ok == 0 || output.ref.pbData == nullptr) return null;
      final out = Uint8List.fromList(output.ref.pbData.asTypedList(output.ref.cbData));
      // What DPAPI handed back is cleared before it is let go: on opening, it is the secret.
      output.ref.pbData.asTypedList(output.ref.cbData).fillRange(0, output.ref.cbData, 0);
      free(output.ref.pbData.cast());
      return out;
    } finally {
      data.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
      calloc.free(data);
      calloc.free(salt);
      calloc.free(input);
      calloc.free(extra);
      calloc.free(output);
    }
  }

  static String? read(String account) {
    try {
      final f = _file(account);
      if (!f.existsSync()) return null;
      final clear = _open(f.readAsBytesSync());
      return clear == null ? null : utf8.decode(clear);
    } catch (_) {
      return null;
    }
  }

  static bool write(String account, String value) {
    try {
      final sealed = _seal(utf8.encode(value));
      if (sealed == null) return false;
      _dir.createSync(recursive: true);
      final f = _file(account), temp = File('${f.path}.new');
      temp.writeAsBytesSync(sealed, flush: true);
      temp.renameSync(f.path);
      return read(account) == value;
    } catch (_) {
      return false;
    }
  }

  static bool delete(String account) {
    try {
      final f = _file(account);
      if (f.existsSync()) f.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }
}

// --- Linux: the Secret Service, through libsecret -------------------------------------------------------------------

final class _SchemaAttribute extends Struct {
  external Pointer<Utf8> name;
  @Int32()
  external int type;
}

/// libsecret's SecretSchema: a name, flags, 32 attributes, and room kept for later.
final class _Schema extends Struct {
  external Pointer<Utf8> name;
  @Int32()
  external int flags;
  @Array(32)
  external Array<_SchemaAttribute> attributes;
  @Int32()
  external int reserved;
  external Pointer<Void> reserved1;
  external Pointer<Void> reserved2;
  external Pointer<Void> reserved3;
  external Pointer<Void> reserved4;
  external Pointer<Void> reserved5;
  external Pointer<Void> reserved6;
  external Pointer<Void> reserved7;
}

typedef _HashNewC = Pointer<Void> Function(Pointer<Void>, Pointer<Void>);
typedef _HashInsertC = Int32 Function(Pointer<Void>, Pointer<Void>, Pointer<Void>);
typedef _HashInsertD = int Function(Pointer<Void>, Pointer<Void>, Pointer<Void>);
typedef _UnrefC = Void Function(Pointer<Void>);
typedef _UnrefD = void Function(Pointer<Void>);
typedef _StoreC = Int32 Function(Pointer<_Schema>, Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Void>, Pointer<Pointer<Void>>);
typedef _StoreD = int Function(Pointer<_Schema>, Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Void>, Pointer<Pointer<Void>>);
typedef _LookupC = Pointer<Utf8> Function(Pointer<_Schema>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>);
typedef _ClearC = Int32 Function(Pointer<_Schema>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>);
typedef _ClearD = int Function(Pointer<_Schema>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>);
typedef _FreeC = Void Function(Pointer<Utf8>);
typedef _FreeD = void Function(Pointer<Utf8>);

class _Linux {
  /// What every item is kept under: the app's schema, and the account's name in it.
  static const _schemaName = 'im.satellite.uplink.Secret', _key = 'account';

  static DynamicLibrary _secret() => DynamicLibrary.open('libsecret-1.so.0');
  static DynamicLibrary _glib() => DynamicLibrary.open('libglib-2.0.so.0');

  /// Whether a Secret Service answers: a lookup of an item there is none of, with no error.
  static bool works() {
    try {
      return _ask('uplink-vault-check', (secret, schema, table, err) {
        final found = secret.lookupFunction<_LookupC, _LookupC>('secret_password_lookupv_sync')(schema, table, nullptr, err);
        if (found != nullptr) secret.lookupFunction<_FreeC, _FreeD>('secret_password_free')(found);
        return err.value == nullptr;
      }, false);
    } catch (_) {
      return false;
    }
  }

  static String? read(String account) => _ask(account, (secret, schema, table, err) {
        final found = secret.lookupFunction<_LookupC, _LookupC>('secret_password_lookupv_sync')(schema, table, nullptr, err);
        if (found == nullptr || err.value != nullptr) return null;
        final text = found.toDartString();
        secret.lookupFunction<_FreeC, _FreeD>('secret_password_free')(found);
        return text;
      }, null);

  static bool write(String account, String value) {
    final ok = _ask(account, (secret, schema, table, err) {
      final label = 'Uplink: $account'.toNativeUtf8(), password = value.toNativeUtf8();
      try {
        final stored = secret.lookupFunction<_StoreC, _StoreD>('secret_password_storev_sync')(schema, table, nullptr, label, password, nullptr, err);
        return stored != 0 && err.value == nullptr;
      } finally {
        password.cast<Uint8>().asTypedList(utf8.encode(value).length).fillRange(0, utf8.encode(value).length, 0);
        calloc.free(label);
        calloc.free(password);
      }
    }, false);
    return ok && read(account) == value;
  }

  static bool delete(String account) => _ask(account, (secret, schema, table, err) {
        secret.lookupFunction<_ClearC, _ClearD>('secret_password_clearv_sync')(schema, table, nullptr, err);
        return err.value == nullptr;
      }, false);

  /// [job] with the app's schema and a table naming [account], everything let go after; [otherwise] where it throws.
  static T _ask<T>(String account, T Function(DynamicLibrary secret, Pointer<_Schema> schema, Pointer<Void> table, Pointer<Pointer<Void>> err) job, T otherwise) {
    final secret = _secret(), glib = _glib();
    final schema = calloc<_Schema>(), err = calloc<Pointer<Void>>();
    final name = _schemaName.toNativeUtf8(), key = _key.toNativeUtf8(), value = account.toNativeUtf8();
    Pointer<Void> table = nullptr;
    try {
      schema.ref
        ..name = name
        ..flags = 0;
      schema.ref.attributes[0]
        ..name = key
        ..type = 0;
      table = glib.lookupFunction<_HashNewC, _HashNewC>('g_hash_table_new')(glib.lookup<Void>('g_str_hash'), glib.lookup<Void>('g_str_equal'));
      glib.lookupFunction<_HashInsertC, _HashInsertD>('g_hash_table_insert')(table, key.cast(), value.cast());
      return job(secret, schema, table, err);
    } catch (_) {
      return otherwise;
    } finally {
      if (err.value != nullptr) glib.lookupFunction<_UnrefC, _UnrefD>('g_error_free')(err.value);
      if (table != nullptr) glib.lookupFunction<_UnrefC, _UnrefD>('g_hash_table_unref')(table);
      calloc.free(name);
      calloc.free(key);
      calloc.free(value);
      calloc.free(schema);
      calloc.free(err);
    }
  }
}
