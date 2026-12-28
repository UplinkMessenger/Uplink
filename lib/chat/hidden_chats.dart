import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../app_lock/app_lock.dart';
import '../sms.dart';

/// A local inbox rule. The PIN verifier and retry counter are separate from
/// the device lock. The index never stores names, previews or the PIN itself.
class HiddenChats extends ChangeNotifier {
  HiddenChats({AppLockStore? storage, this.makeLock}) : _storage = storage ?? _ChatStore();

  static HiddenChats instance = HiddenChats();

  // Paired computers must use the local device folder, never the phone RPC.
  static Future<void> start() async {
    final store = AppLock.instance.store;
    if (store is FolderLockStore) instance = HiddenChats(storage: FolderLockStore.hiddenChats(store));
    await instance.load();
  }

  static String text(int id) => 't:$id';
  static String network(String service, String id) => 'n:$service:$id';

  final AppLockStore _storage;
  final AppLock Function(AppLockStore)? makeLock;
  Map<String, Set<String>> _groups = {};
  Set<String> _all = {};
  String? _record;
  AppLock? _lock;
  Future<void>? _writing;
  Future<AppLock>? _starting;
  int revision = 0;
  bool get configured => _record != null;
  bool _unavailable = false;
  bool get unavailable => _unavailable;
  bool get isEmpty => !_unavailable && _all.isEmpty;
  Iterable<String> get keys => _groups.keys;
  Iterable<int> textMembers(String key) sync* {
    for (final member in _groups[key] ?? const <String>{}) {
      if (member.startsWith('t:')) yield int.parse(member.substring(2));
    }
  }

  bool contains(String key) => _unavailable ? key.startsWith('t:') || key.startsWith('n:') : _all.contains(key);
  bool hidesText(int id) => !isEmpty && contains(text(id));
  bool hidesChat(String service, String id) => !isEmpty && contains(network(service, id));

  Future<void> load() async {
    try {
      final raw = await _storage.read();
      if (raw == null) {
        if (_unavailable) {
          _unavailable = false;
          _replace({});
        }
        return;
      }
      final data = jsonDecode(raw) as Map;
      final verifier = data['lock'] as String;
      if (verifier.isEmpty) throw const FormatException();
      final groups = {for (final e in (data['groups'] as Map).entries) e.key as String: (e.value as List).cast<String>().toSet()};
      _unavailable = false;
      _record = verifier;
      _replace(groups);
    } catch (_) {
      // An unreadable index cannot safely be treated as a new installation.
      // Keep Messages covered and leave the original record alone.
      _unavailable = true;
      _replace({});
    }
  }

  void _replace(Map<String, Set<String>> next) {
    _groups = next;
    _all = {...next.keys, for (final group in next.values) ...group};
    revision++;
    notifyListeners();
  }

  Future<AppLock> pin() {
    if (_unavailable) return Future.error(StateError('Hidden chat storage unavailable'));
    return _starting ??= _start();
  }

  Future<AppLock> _start() async {
    final store = _PinStore(this);
    final lock = _lock = makeLock?.call(store) ?? AppLock(store: store, platform: const _ChatPlatform());
    await lock.load();
    if (configured && !lock.isSet) throw StateError('Hidden chat PIN unavailable');
    return lock;
  }

  // Keep the lock's retry writes and user actions in order. Publish a change
  // only after the device acknowledges the complete record.
  Future<void> _save({String? verifier, void Function(Map<String, Set<String>>)? edit}) {
    final write = (_writing ?? Future<void>.value()).then((_) async {
      if (_unavailable) throw StateError('Hidden chat storage unavailable');
      final next = {..._groups};
      edit?.call(next);
      final record = verifier ?? _record;
      if (record == null || record.isEmpty) throw StateError('Set the PIN before hiding a chat');
      final value = jsonEncode({
        'lock': record,
        'groups': {for (final e in next.entries) e.key: e.value.toList()},
      });
      await _storage.write(value);
      if (await _storage.read() != value) throw StateError('Hidden chat settings were not saved');
      _record = record;
      if (edit != null) _replace(next);
    });
    _writing = write.catchError((Object _) {});
    return write;
  }

  /// A linked conversation includes its underlying chats so a service
  /// filter or an incoming deep link cannot expose one of its members.
  Future<void> hide(Map<String, Set<String>> groups) => _save(
    edit: (next) {
      for (final e in groups.entries) {
        next[e.key] = {...?next[e.key], ...e.value};
      }
    },
  );

  Future<void> restore(String key) => _save(edit: (next) => next.remove(key));

  @override
  void dispose() {
    _lock?.dispose();
    super.dispose();
  }
}

class _ChatStore extends AppLockStore {
  static const _key = 'hidden_chats_v1';
  @override
  Future<String?> read() => Sms.instance.secretRead(_key);
  @override
  Future<void> write(String value) => Sms.instance.secretKeep(_key, value);
}

class _PinStore extends AppLockStore {
  _PinStore(this.owner);
  final HiddenChats owner;
  @override
  Future<String?> read() async => owner._record;
  @override
  Future<void> write(String value) => owner._save(verifier: value);
}

/// The device lock alone controls the whole app's screenshot policy.
class _ChatPlatform extends AppLockPlatform {
  const _ChatPlatform();
  @override
  Future<void> secure(bool on) async {}
  @override
  Future<bool> canBiometric() async => false;
}
