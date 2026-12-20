import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'private_file.dart';

/// Uplink Relay's choices, as RelayHost reads and writes them (synchronously), kept in `choices.json` in its own folder;
/// and its secrets in `secrets.json` beside them.
///
/// The secrets file holds only the relay's pass phrase, written through [PrivateFileWriter] so the directory (`0700`)
/// and file (`0600`) permissions are enforced and verified on POSIX before secret bytes are persisted. It moves to the
/// Keychain and its kin with the release build, where a build signed for this Mac alone no longer loses its Keychain
/// items at each rebuild (as Uplink's DeskStore does).
class RelayPrefs {
  RelayPrefs._(this._dir, this._choices, this._secrets, this._writer);

  final Directory _dir;
  final Map<String, String> _choices;
  final Map<String, String>? _secrets;
  final PrivateFileWriter _writer;

  Object? _lastError;

  /// The last write error seen by fire-and-forget [write] calls, if any.
  Object? get lastError => _lastError;

  static Future<RelayPrefs> open(Directory dir, {PrivateFileWriter writer = const PrivateFileWriter()}) async =>
      RelayPrefs._(dir, await _load(_at(dir, 'choices.json')) ?? {}, await _load(_at(dir, 'secrets.json')), writer);

  static File _at(Directory dir, String name) => File('${dir.path}${Platform.pathSeparator}$name');

  static Future<Map<String, String>?> _load(File f) async {
    try {
      if (await FileSystemEntity.isLink(f.path)) return null;
      return Map<String, String>.from(jsonDecode(await f.readAsString()) as Map);
    } on PathNotFoundException {
      return {};
    } catch (_) {
      return null;
    }
  }

  String read(String key) => _choices[key] ?? '';

  /// Whether [key] was ever written.
  bool has(String key) => _choices.containsKey(key);

  void write(String key, String value) {
    if (_choices[key] == value) return;
    _choices[key] = value;
    unawaited(
      _save('choices.json', _choices).then((_) => _lastError = null, onError: (Object e) => _lastError = e),
    );
  }

  /// Handover must be retriable even when a previous write failed.
  Future<void> commitChoices(Map<String, String> choices) => _enqueue(() async {
        final next = {..._choices, ...choices};
        await _writer.writePrivateFile(_at(_dir, 'choices.json'), jsonEncode(next));
        _choices.addAll(choices);
      });

  Map<String, String> get _available => _secrets ?? (throw const PrivateFileException('Restore secrets.json and its permissions, then restart Uplink Relay.'));

  Future<String?> secretRead(String name) async => _available[name];

  /// Persists [value] under [name] in `secrets.json` with verified private permissions.
  ///
  /// Mutations are serialized and committed in memory only after the disk write succeeds, so concurrent calls cannot
  /// leak an uncommitted or failed secret into a subsequent write or roll back a later successful update.
  Future<void> secretKeep(String name, String value) => _enqueue(() async {
        final next = Map<String, String>.from(_available);
        if (value.isEmpty) {
          next.remove(name);
        } else {
          next[name] = value;
        }
        await _writer.writePrivateFile(_at(_dir, 'secrets.json'), jsonEncode(next));
        if (value.isEmpty) {
          _available.remove(name);
        } else {
          _available[name] = value;
        }
      });

  Future<void> _last = Future.value();

  Future<void> _enqueue(Future<void> Function() action) {
    final op = _last.then((_) => action());
    _last = op.catchError((Object _) {});
    return op;
  }

  /// Written whole beside it with verified private permissions and moved into place, one write after another.
  Future<void> _save(String name, Map<String, String> value) {
    final text = jsonEncode(value);
    return _enqueue(() => _writer.writePrivateFile(_at(_dir, name), text));
  }

  /// Every write so far done: before the program ends.
  Future<void> flush() => _last;
}
