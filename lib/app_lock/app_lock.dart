import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:uplink_crypto/account_crypto.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../app_core.dart';
import '../app_state.dart';
import '../desktop/platform.dart' show KeychainUnavailable, MacPlatform;
import '../desktop/private_files.dart';
import '../platform_info.dart';
import '../sms.dart';
import '../standalone/standalone.dart' show StandaloneCalls;
import 'security_key.dart';

mixin LockHost implements core.Host {
  AppLock? deviceLock;

  @override
  void lockWrite(String text, bool change) => deviceLock?._write(text, change);
}

/// The gate reads the lock's watch synchronously. Only the system prompts and the store live here.
class AppLock extends ChangeNotifier {
  AppLock({
    AppLockStore? store,
    AppLockPlatform? platform,
    SecurityKeyPlatform? keyPlatform,
    DateTime Function()? now,
    this.memoryKiB,
    this.passes,
    this.timers = true,
    bool? desktop,
  }) : store = store ?? const SecretLockStore(),
       platform = platform ?? const AppLockPlatform(),
       keyPlatform = keyPlatform ?? const SecurityKeyPlatform(),
       _now = now ?? AppCore.clock,
       desktop = desktop ?? (!kIsWeb && (PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux));

  static AppLock instance = AppLock();
  static const statePref = 'app_lock_hide';

  static Future<void> start(AppState app, {Directory? folder, bool keychain = true, bool tell = true}) async {
    if (folder != null) instance = AppLock(store: FolderLockStore(folder, keychain: keychain));
    final lock = instance;
    if (tell && !kIsWeb && PlatformInfo.isAndroid) lock.sayTo = (state) => app.keep(statePref, state);
    lock._device = AppCore.beforeStart(app);
    await lock.load();
    if (core.lockSuperseded(set: lock.isSet, standalone: Sms.standalone, note: app.choice(StandaloneCalls.noteKey, ''))) await lock.remove();
  }

  final AppLockStore store;
  final AppLockPlatform platform;
  final SecurityKeyPlatform keyPlatform;
  final DateTime Function() _now;
  final bool timers, desktop;

  /// A test substitutes a quick hash on both sides of the same in-memory store.
  @visibleForTesting
  final int? memoryKiB, passes;

  AppCore? _device;
  late final _app = _device ?? AppCore(now: _now, timer: timers ? null : (duration, callback) => Timer(duration, callback)..cancel());
  core.Core get _core => _app.running;
  core.LockState? _state;
  core.CorePart? _part;
  StreamSubscription<core.LockState>? _watch;
  int _generation = 0;
  bool _loading = false;
  bool loaded = false;
  bool get isSet => _state?.isSet ?? false;
  core.LockDisplay _view(core.LockState? state) => core.lockDisplay(state: state, loading: _loading, loaded: loaded);
  late core.LockDisplay _display = _view(_state);
  bool get locked => _display.locked;
  int get after => _display.after;
  bool get biometric => _state?.biometric ?? false;
  bool canBiometric = false, canKey = false;
  String? keyError;
  bool get hasCode => _state?.hasCode ?? false;
  List<LockKey> get keys => _state?.keys ?? const [];
  bool get hasSecond => _display.hasSecond;
  bool get second => _state?.second ?? false;
  int get fails => _state?.fails ?? 0;
  Duration get wait => Duration(
    milliseconds: core.lockWait(fails: fails, until: _state?.until ?? 0, now: _now().millisecondsSinceEpoch),
  );
  static Duration waitAfter(int fails) => Duration(
    milliseconds: core.lockWait(fails: fails, until: 0x10000000000, now: 0),
  );
  void Function(String state)? sayTo;
  String _said = '';

  void _show(core.LockState state) {
    final display = _view(state);
    if (!display.accept) return;
    _display = display;
    _state = state;
    if (_said != state.said) sayTo?.call(_said = state.said);
    notifyListeners();
  }

  Future<void> _writing = Future.value();
  Future<void> _change = Future.value();
  void _write(String text, bool change) {
    final write = _writing.then((_) async {
      var went = false;
      try {
        await store.write(text);
        went = true;
      } finally {
        if (change) await _core.lockChanged(went);
      }
    });
    if (change) _change = write;
    _writing = write.catchError((Object _) {});
  }

  Future<T> _kept<T>(Future<T> action) async {
    final before = _change;
    final result = await action;
    await _writing;
    if (before != _change) await _change;
    return result;
  }

  Future<void> load() async {
    if (_part == null) {
      _app.deviceLock = this;
      _core.add(
        _part = core.CorePart(
          begin: (_) {
            if (loaded) unawaited(_reload());
          },
        ),
      );
      _watch = _core.lockState().listen(_show);
    }
    await _reload();
  }

  @override
  void dispose() {
    if (_part case final part?) {
      _generation++;
      _core.remove(part);
      unawaited(_watch?.cancel());
      if (_app.deviceLock == this) _app.deviceLock = null;
      if (_device == null) unawaited(_app.end());
    }
    super.dispose();
  }

  Future<void> _reload() async {
    final generation = ++_generation;
    _loading = true;
    _display = _view(_state);
    if (loaded) notifyListeners();
    await _writing;
    String? kept;
    try {
      kept = await store.read();
    } on KeychainUnavailable {
      rethrow;
    } catch (_) {}
    if (generation != _generation) return;
    _loading = false;
    await _core.lockBegin(kept);
    if (generation != _generation) return;
    loaded = true;
    _display = _view(_state);
    if (_display.askFinger) await askCanBiometric();
    if (_display.askKey) await askCanKey();
    if (isSet) unawaited(platform.secure(true));
    notifyListeners();
  }

  Future<bool> _pin(String pin, {bool set = false, bool opens = false}) async {
    if (!core.lockPinNeeded(isSet, set)) return true;
    final generation = _generation;
    final task = await _core.lockPin(pin: pin, set: set, opens: opens);
    if (task == null) {
      await _writing;
      return false;
    }
    var hash = Uint8List(0);
    try {
      var memory = task.memory, times = task.passes;
      assert(() {
        memory = memoryKiB ?? memory;
        times = passes ?? times;
        return true;
      }());
      hash = await AccountCrypto.passwordKey(pin, task.salt, memoryKiB: memory, passes: times);
    } catch (_) {}
    try {
      return generation == _generation && await _kept(_core.lockStretched(task.number, hash));
    } finally {
      hash.fillRange(0, hash.length, 0);
    }
  }

  Future<void> setPin(String pin) async {
    if (!core.lockValid(pin)) throw ArgumentError('A PIN is 4 to 8 digits.');
    if (!loaded) await load();
    if (!await _pin(pin, set: true)) throw StateError('Could not set PIN');
    unawaited(platform.secure(true));
  }

  Future<bool> check(String pin) => _pin(pin);
  Future<bool> unlockWith(String pin) => _pin(pin, opens: true);
  Future<bool> unlockWithCode(String typed) => _kept(_core.lockCode(typed));
  String newCodeSecret() => core.lockSecret();

  Future<bool> turnOnCode(String secret, String typed) async {
    if (!isSet) throw StateError('A second step needs a PIN set first.');
    return _kept(_core.lockUseCode(secret, typed));
  }

  Future<void> turnOffCode() async {
    await _kept(_core.lockUseCode(null, ''));
  }

  Future<bool> _ask(String reason, {required bool unlock}) async {
    final generation = _generation;
    if (!await _core.lockFinger(unlock)) return false;
    var given = false;
    try {
      given = await platform.askBiometric(reason);
    } catch (_) {}
    return generation == _generation && await _core.lockFingerGiven(unlock, given);
  }

  Future<bool> askBiometric(String reason) => _ask(reason, unlock: false);
  Future<bool> unlockWithBiometric() async => canBiometric && await _ask('Unlock Uplink', unlock: true);

  Future<bool> _key({String? name, String user = 'Uplink'}) async {
    final generation = _generation;
    final prompt = await _core.lockKey(name != null);
    if (prompt == null) return false;
    keyError = null;
    Map<String, Object?>? got;
    try {
      got = name == null
          ? await keyPlatform.ask(challenge: prompt.challenge, ids: [for (final k in keys) k.id])
          : await keyPlatform.make(userId: prompt.user, userName: user, challenge: prompt.challenge);
    } catch (_) {}
    if (generation != _generation) return false;
    final answer = await _kept(_core.lockKeyGiven(name, got == null ? null : jsonEncode(got)));
    if (answer == '') return true;
    keyError = answer;
    notifyListeners();
    return false;
  }

  Future<bool> unlockWithKey() => _key();
  Future<LockKey?> addKey(String name, {String userName = 'Uplink'}) async {
    if (!isSet) throw StateError('A second step needs a PIN set first.');
    if (!await _key(name: name, user: userName)) return null;
    if (!canKey) await askCanKey();
    return keys.lastOrNull;
  }

  Future<void> renameKey(String id, String name) => _kept(_core.lockNameKey(id, name));
  Future<void> removeKey(String id) => _kept(_core.lockNameKey(id, null));
  Future<void> setAfter(int seconds) => _kept(_core.lockAfter(seconds));
  Future<void> setBiometric(bool on) => _kept(_core.lockBiometric(on));

  Future<void> remove() async {
    await _kept(_core.lockRemove());
    unawaited(platform.secure(false));
  }

  Future<void> lockNow() => _core.lockNow();
  Future<void> away({bool behind = false}) => _core.lockLeave(behind);
  Future<void> checkAway() => _core.lockTick();
  Future<void> back() => _core.lockBack();

  /// Asks the device whether it has a fingerprint or a face to ask for.
  Future<bool> askCanBiometric() async {
    try {
      canBiometric = await platform.canBiometric();
    } catch (_) {
      canBiometric = false;
    }
    return canBiometric;
  }

  /// Asks the device whether it can talk to a security key.
  Future<bool> askCanKey() async {
    try {
      canKey = await keyPlatform.can();
    } catch (_) {
      canKey = false;
    }
    return canKey;
  }

  /// [wait] in words, for the lock screen's line: "30 seconds", "1 minute", "14 minutes".
  static String waitWords(Duration wait) {
    final (:minutes, :count) = core.lockDelay(wait.inMilliseconds);
    if (minutes) return '$count ${count == 1 ? 'minute' : 'minutes'}';
    return '$count ${count == 1 ? 'second' : 'seconds'}';
  }
}

typedef LockKey = core.LockKey;

/// Where the lock's record is kept. [write] with nothing forgets it.
abstract class AppLockStore {
  Future<String?> read();
  Future<void> write(String value);

  /// The folder to delete to start again where the app has no way of its own to (a computer paired with a phone);
  /// null where there is none to name.
  String? get folder => null;
}

/// With the device's other secrets (Sms.secretKeep): Android's vault, sealed under a Keystore key.
class SecretLockStore implements AppLockStore {
  const SecretLockStore();
  static const name = 'app_lock';

  @override
  Future<String?> read() => Sms.instance.secretRead(name);
  @override
  Future<void> write(String value) => Sms.instance.secretKeep(name, value);
  @override
  String? get folder => null;
}

/// On a computer and an iPhone: the Keychain where it takes the record ([keychain]; a Mac's release build, an
/// iPhone), with a file in the app's folder that says a lock is set, and the record in that file itself everywhere
/// else (Windows, Linux, a build signed for this Mac alone), as the app's other keys are kept (lib/desktop/store.dart).
///
/// The file is what makes the lock stand: with the app's folder deleted (the app removed from an iPhone; the way to
/// start again on a paired computer) a record left behind in the Keychain locks nothing.
class FolderLockStore implements AppLockStore {
  FolderLockStore(this.dir, {this.keychain = true}) : _account = 'app-lock';
  FolderLockStore.hiddenChats(FolderLockStore lock)
      : dir = lock.dir, keychain = lock.keychain, _account = _hiddenAccount;
  final Directory dir;
  final bool keychain;

  static const _hiddenAccount = 'hidden-chats-v1';
  final String _account;

  File get _file => File('${dir.path}${PlatformInfo.pathSeparator}$_account.json');

  @override
  String? get folder => dir.path;

  @override
  Future<String?> read() async {
    if (!_file.existsSync()) return null;
    final source = core.lockFileRead(_file.readAsStringSync(), keychain);
    final value = source.keychain ? await MacPlatform.keyRead(_account) : source.file;
    if (value == null && _account == _hiddenAccount) {
      throw StateError('Hidden chat record unavailable');
    }
    return value;
  }

  @override
  Future<void> write(String value) async {
    var work = core.lockFileWrite(value: value, keychain: keychain);
    if (work.delete) {
      if (work.keychain) await MacPlatform.keyDelete(_account);
      if (_file.existsSync()) _file.deleteSync();
      return;
    }
    dir.createSync(recursive: true);
    if (work.keychain) {
      work = core.lockFileWrite(value: value, keychain: keychain, saved: await MacPlatform.keyWrite(_account, value));
    }
    PrivateFiles.writeSync(_file, work.file!);
  }
}

/// What the lock asks of the device itself: a fingerprint or a face (Android's BiometricPrompt, AppLock.kt; Touch ID
/// and Face ID through LocalAuthentication, DeskChannels.swift; Windows Hello on Windows, its face, fingerprint or its
/// own PIN, windows/runner), and on Android that the app switcher and screenshots show nothing of the app while a PIN
/// is set. Linux has none of these: the PIN alone, and the second step where one is set ([SecurityKeyPlatform]).
class AppLockPlatform {
  const AppLockPlatform();

  static const _phone = MethodChannel('ghost_messaging/sms');
  static const _system = MethodChannel('ghost_desktop/system');

  MethodChannel? get _channel => kIsWeb
      ? null
      : PlatformInfo.isAndroid
      ? _phone
      : (PlatformInfo.isMacOS || PlatformInfo.isIOS || PlatformInfo.isWindows)
      ? _system
      : null;

  Future<bool> canBiometric() async {
    try {
      return await _channel?.invokeMethod<bool>('lockBioCan') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> askBiometric(String reason) async {
    try {
      return await _channel?.invokeMethod<bool>('lockBioAsk', {'reason': reason}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Android's FLAG_SECURE on the app's window, [on] while a PIN is set.
  Future<void> secure(bool on) async {
    if (kIsWeb || !PlatformInfo.isAndroid) return;
    try {
      await _phone.invokeMethod<void>('lockSecure', {'on': on});
    } catch (_) {}
  }
}
