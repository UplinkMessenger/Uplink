import 'dart:convert';
import 'dart:io';

import 'package:ghost_messaging/desktop/store.dart' show DeskStore;

/// Where Uplink Relay keeps things: the relay's folder, which Uplink uses too, and a folder of its own.
class RelayPlaces {
  RelayPlaces({required this.store, required this.own});

  /// The folder Uplink keeps everything in (DeskStore.defaultDir, or `GHOST_DESK_DIR` as Uplink reads it). The relay's
  /// own folder is `relay/` in it, as RelayHost.defaultFolder makes it in Uplink: one key, one folder, whichever runs it.
  final Directory store;

  /// Uplink Relay's own, beside Uplink's (`Uplink Relay`, or `UPLINK_RELAY_DIR`): its choices, its pass phrase, and the
  /// lock that keeps it to one copy. Nothing in it is Uplink's, so the two never write each other's choices.
  final Directory own;

  Directory get relay => Directory('${store.path}${Platform.pathSeparator}relay');

  factory RelayPlaces.here() {
    final env = Platform.environment;
    final desk = env['GHOST_DESK_DIR'] ?? '';
    final store = desk.isEmpty ? DeskStore.defaultDir() : Directory(desk);
    final mine = env['UPLINK_RELAY_DIR'] ?? '';
    return RelayPlaces(store: store, own: mine.isEmpty ? Directory('${store.parent.path}${Platform.pathSeparator}Uplink Relay') : Directory(mine));
  }

  /// Both folders made and closed to every other account on the computer (as Uplink closes its own) before anything is
  /// written in them: the relay's key is in one, its pass phrase in the other.
  Future<void> close() async {
    await DeskStore(store, keychain: false).closeFolder();
    await DeskStore(own, keychain: false).closeFolder();
  }
}

/// Uplink Relay's choices, as RelayHost reads and writes them (synchronously), kept in `choices.json` in its own folder;
/// and its secrets in `secrets.json` beside them.
///
/// The secrets file holds only the relay's pass phrase, in a folder closed to other accounts, where the relay's own
/// key already is in plain text (relay-key.json). It moves to the Keychain and its kin with the release build, where a
/// build signed for this Mac alone no longer loses its Keychain items at each rebuild (as Uplink's DeskStore does).
class RelayPrefs {
  RelayPrefs._(this._dir, this._choices, this._secrets);

  final Directory _dir;
  final Map<String, String> _choices;
  final Map<String, String> _secrets;

  static Future<RelayPrefs> open(Directory dir) async => RelayPrefs._(dir, await _load(_at(dir, 'choices.json')), await _load(_at(dir, 'secrets.json')));

  static File _at(Directory dir, String name) => File('${dir.path}${Platform.pathSeparator}$name');

  static Future<Map<String, String>> _load(File f) async {
    try {
      final j = jsonDecode(await f.readAsString());
      return {if (j is Map) for (final e in j.entries) if (e.key is String && e.value is String) e.key as String: e.value as String};
    } catch (_) {
      return {};
    }
  }

  String read(String key) => _choices[key] ?? '';

  void write(String key, String value) {
    if (_choices[key] == value) return;
    _choices[key] = value;
    _save('choices.json', _choices);
  }

  Future<String?> secretRead(String name) async => _secrets[name];

  Future<void> secretKeep(String name, String value) async {
    if (value.isEmpty) {
      _secrets.remove(name);
    } else {
      _secrets[name] = value;
    }
    await _save('secrets.json', _secrets);
  }

  Future<void> _last = Future.value();
  int _writes = 0;

  /// Written whole beside it and moved into place, one write after another.
  Future<void> _save(String name, Map<String, String> value) {
    final text = jsonEncode(value);
    return _last = _last.catchError((Object _) {}).then((_) async {
      await _dir.create(recursive: true);
      final f = _at(_dir, name);
      final tmp = File('${f.path}.${_writes++}.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(f.path);
    });
  }

  /// Every write so far done: before the program ends.
  Future<void> flush() => _last.catchError((Object _) {});
}
