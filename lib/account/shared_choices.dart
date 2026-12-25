/// What a person arranged or chose in the app, the same on every device of the account: the rail's order and folders,
/// the groups of spaces, and the other lists that say how their things are kept (each a [SharedPart];
/// lib/account/shared_parts.dart has the app's).
///
/// **Where it is kept.** On the relay, sealed with a key only the account's devices can make, in one of the account's
/// sync records ([slot]; Me.portableRead). A device that was away for months, or signed in today, finds it there. The
/// account's own room (lib/net/own_room.dart) reaches only devices that are in it within a month. The relay tells the
/// account's other devices when the record changes, so a change shows on them within a few seconds.
///
/// **Beside what else is in that record.** It is also where lib/plugins/portable_sync.dart keeps the plugin
/// preferences of those who switched that on. Its lines have names of their own, these all begin with [prefix], and
/// each of the two writes back the other's lines as it found them, as an Uplink from before this does.
///
/// **Which of two changes is kept.** Each line has a count that goes up with each change ([PortableDocument]), so a
/// device that was away never puts an old value over a newer one, whatever its clock says. What a device already had
/// when it first meets the record counts as nothing (0): the account's word is taken where there is one, and what the
/// account lacks is added to it. So joining two devices for the first time loses none of a list's entries.
///
/// **What is never here.** Message text, sign-ins, keys, and what belongs to one device: its microphone, its window
/// sizes, which folder is open, a lock.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:uplink_crypto/crypto.dart';

import '../app_state.dart';
import '../me/me.dart';
import '../plugins/portable_sync.dart' show Fields, PortableDocument, PortableTopic;

/// One thing the account's devices keep the same, as lines: a name in it, and a value that can be written as JSON.
abstract class SharedPart {
  const SharedPart();

  /// Its name in the record. Never changed once released: another device looks for it.
  String get id;

  /// Whether it can be read now: false until its store is loaded, or a list not read yet would look like one emptied.
  bool get ready => true;

  /// The lines as they are on this device.
  Map<String, Object?> read();

  /// Takes the account's lines, all of them, onto this device. A null value is a line taken away. What this device
  /// can't use (a circle it isn't in) is left out quietly: that is no change of the person's.
  void apply(Map<String, Object?> lines);

  /// The names it can have, where they are a set list that a later version may add to; null where any name can come.
  Iterable<String>? get covers => null;

  /// Whether a line that is no longer here was taken away by the person. False for a choice whose absence says only
  /// that nothing was chosen here.
  bool get removes => true;

  /// Which of two values of [name] is kept, for a part whose values say it themselves: above 0 the first, below 0 the
  /// second. Null to go by the lines' counts.
  int? newer(String name, Object? a, Object? b) => null;
}

/// How [SharedChoices] reaches the record. The app's is [_MePort]; a test's is its own.
abstract class SharedChoicesPort {
  /// Whether an account is signed in to here and its relay can be asked.
  Future<bool> ready();
  Future<({String revision, String epoch, Fields value})> read();

  /// Writes the record over the one read as [revision]; throws a [MeError] with the code `conflict` where another
  /// device wrote meanwhile.
  Future<void> write(String revision, Fields value);
}

class _MePort implements SharedChoicesPort {
  const _MePort();
  @override
  Future<bool> ready() async => Me.instance.syncV2 && await Me.instance.curlReady();
  @override
  Future<({String revision, String epoch, Fields value})> read() => Me.instance.portableRead(SharedChoices.slot);
  @override
  Future<void> write(String revision, Fields value) => Me.instance.portableWrite(SharedChoices.slot, revision, value);
}

class SharedChoices {
  SharedChoices(this._app, this.parts, {SharedChoicesPort port = const _MePort(), String? device}) : _port = port, _given = device;

  /// The app's own, once started ([startApp]).
  static SharedChoices? instance;

  static void startApp(AppState app, List<SharedPart> parts) {
    if (instance != null) return;
    final shared = instance = SharedChoices(app, parts);
    Me.instance.onSharedChoices = shared.soon;
    shared.start();
  }

  /// The sync record it is in, and what its lines' names begin with there.
  static final slot = PortableTopic.preferences.index;
  static const prefix = 'own:';

  /// The most the record may hold, as JSON: under what the relay takes (128 KiB once sealed and written as text).
  static const mostKept = 88000;

  /// How long after a change it is sent, so a run of them goes once; and how often it is read again regardless.
  static const sendAfter = Duration(seconds: 2);
  static const readEvery = Duration(minutes: 10);

  final AppState _app;
  final List<SharedPart> parts;
  final SharedChoicesPort _port;
  final String? _given;

  PortableDocument _doc = PortableDocument();
  String _account = '', _device = '';
  Timer? _look, _later, _every;
  Future<void>? _running;
  bool _again = false, _applying = false, _disposed = false;
  int _failures = 0;

  /// Why the last sync did not go, for a look at it in development and in tests; null where it went.
  Object? problem;

  void start() {
    _app.addListener(touched);
    _every = Timer.periodic(readEvery, (_) => soon());
    _whose();
    soon();
  }

  void dispose() {
    _disposed = true;
    _app.removeListener(touched);
    _look?.cancel();
    _later?.cancel();
    _every?.cancel();
  }

  String get _stateKey => 'shared_choices_$_account';

  /// Whose lines these are. Another account signed in to here than before: that one's own state is read, and what is
  /// on this device joins it as anything already here does.
  bool _whose() {
    final now = _app.choice('acct_address', '');
    if (now != _account) {
      _account = now;
      _doc = PortableDocument();
      if (now.isNotEmpty) {
        try {
          _doc = PortableDocument.restore(_app.choice(_stateKey, ''));
        } catch (_) {
          _doc = PortableDocument();
        }
      }
    }
    if (_account.isNotEmpty && _device.isEmpty) {
      _device = _given ?? _app.choice('shared_device', '');
      if (_device.isEmpty) _app.keep('shared_device', _device = NetCrypto.hex(NetCrypto.randomBytes(4)));
    }
    return _account.isNotEmpty;
  }

  /// Something may have changed here: looked at a moment later. Called by the choices themselves, and by a store that
  /// tells its own listeners ([AppState.keep]).
  void touched() {
    if (_applying || _disposed) return;
    _look ??= Timer(const Duration(milliseconds: 350), () {
      _look = null;
      if (_whose() && _collect()) _in(sendAfter);
    });
  }

  /// The record may have changed: read now.
  void soon() => _in(Duration.zero);

  void _in(Duration wait) {
    if (_disposed) return;
    _later?.cancel();
    _later = Timer(wait, () => unawaited(sync()));
  }

  static String _name(SharedPart part, String line) => '$prefix${part.id}:$line';
  static String _start(SharedPart part) => '$prefix${part.id}:';

  void _save() => _app.keep(_stateKey, _doc.local());

  /// Finds what the person changed since the last look and counts it. Whether there was anything.
  bool _collect() {
    var changed = false;
    for (final part in parts) {
      if (!part.ready) continue;
      final Map<String, Object?> here;
      try {
        here = {for (final e in part.read().entries) _name(part, e.key): e.value};
      } catch (e) {
        debugPrint('Shared choices: ${part.id} could not be read: $e');
        continue;
      }
      final start = _start(part);
      // Looked at for the first time on this device: what is there was put there before, by nobody can say whom or when.
      // From then on a line that turns up is the person's doing, one they had taken away and put back included.
      final met = _doc.observed[start];
      bool before(String name) => met == null || (part.covers != null && !(met as List).contains(name.substring(start.length)));
      for (final e in here.entries) {
        if (_doc.observed.containsKey(e.key) && PortableDocument.same(_doc.observed[e.key], e.value)) continue;
        _doc.edit(e.key, e.value, _device, seed: before(e.key));
        _doc.observed[e.key] = e.value;
        changed = true;
      }
      final covers = [...?part.covers];
      if (met == null || !listEquals((met as List).cast<String>(), covers)) {
        _doc.observed[start] = covers;
        changed = true;
      }
      if (!part.removes) continue;
      for (final name in [..._doc.observed.keys]) {
        if (name == start || !name.startsWith(start) || here.containsKey(name)) continue;
        _doc.observed.remove(name);
        _doc.edit(name, null, _device);
        _doc.items[name]?['at'] = DateTime.now().millisecondsSinceEpoch;
        changed = true;
      }
    }
    if (changed) _save();
    return changed;
  }

  SharedPart? _partOf(String name) => parts.where((p) => name.startsWith(_start(p))).firstOrNull;

  /// Joins the account's lines with this device's.
  void _merge(Fields remote) {
    final rows = remote['items'];
    if (rows is! Map) return;
    final theirs = <String, Fields>{};
    for (final e in rows.entries) {
      final name = e.key, row = e.value;
      if (name is! String || !name.startsWith(prefix) || row is! Map || row['n'] is! int || (row['n'] as int) < 0 || row['d'] is! String || !row.containsKey('value')) continue;
      final next = row.cast<String, Object?>();
      final mine = _doc.items[name];
      final which = mine == null || mine['value'] == null || next['value'] == null
          ? null
          : _partOf(name)?.newer(name.substring(_start(_partOf(name)!).length), mine['value'], next['value']);
      if (which != null && which > 0) {
        // This device's is the newer by its own word: kept, and counted past theirs so that everyone takes it.
        final n = next['n'] as int;
        if ((mine!['n'] as int) <= n) _doc.items[name] = {...mine, 'n': n + 1};
        continue;
      }
      if (which != null && which < 0) {
        _doc.items[name] = next;
        continue;
      }
      theirs[name] = next;
    }
    _doc.merge({'v': 1, 'items': theirs});
  }

  /// Puts the joined lines on this device, and notes what is here now, so that none of it counts as the person's doing.
  void _apply() {
    _applying = true;
    try {
      for (final part in parts) {
        if (!part.ready) continue;
        final start = _start(part);
        final lines = {
          for (final e in _doc.items.entries)
            if (e.key.startsWith(start)) e.key.substring(start.length): e.value['value'],
        };
        try {
          if (lines.isNotEmpty) part.apply(lines);
          _doc.observed.removeWhere((name, _) => name != start && name.startsWith(start));
          for (final e in part.read().entries) {
            _doc.observed[_name(part, e.key)] = e.value;
          }
        } catch (e) {
          debugPrint('Shared choices: ${part.id} could not be taken in: $e');
        }
      }
    } finally {
      _applying = false;
    }
  }

  /// Lets go of the oldest taken-away lines where the record grows too big: a line is remembered as taken away only so
  /// that a device that was away doesn't put it back.
  void _makeRoom(int over) {
    final gone = [
      for (final e in _doc.items.entries)
        if (e.value['value'] == null) e.key,
    ]..sort((a, b) => ((_doc.items[a]!['at'] as int?) ?? 0).compareTo((_doc.items[b]!['at'] as int?) ?? 0));
    for (final name in gone) {
      if (over <= 0) return;
      over -= utf8.encode(jsonEncode({name: _doc.items.remove(name)})).length;
    }
  }

  /// Reads the record, joins it with what is here, and writes it back where this device has something newer. One at a
  /// time; asked again while one runs, it runs once more after.
  Future<void> sync() {
    if (_disposed) return Future.value();
    if (_running case final running?) {
      _again = true;
      return running;
    }
    return _running = _sync().whenComplete(() {
      _running = null;
      if (_again) {
        _again = false;
        soon();
      }
    });
  }

  Future<void> _sync() async {
    if (!_whose()) return;
    final account = _account;
    bool still() => !_disposed && _account == account && _app.choice('acct_address', '') == account;
    try {
      if (!await _port.ready() || !still()) return;
      for (var attempt = 0; attempt < 4; attempt++) {
        final remote = await _port.read();
        if (!still()) return;
        // What the person did while it was read is theirs, not something to write over.
        _collect();
        _merge(remote.value);
        _apply();
        _save();
        final rows = (remote.value['items'] as Map?) ?? const {};
        final mine = {for (final e in rows.entries) if ('${e.key}'.startsWith(prefix)) '${e.key}': e.value};
        if (PortableDocument.same(mine, _doc.items)) break;
        final others = {for (final e in rows.entries) if (!'${e.key}'.startsWith(prefix)) '${e.key}': e.value};
        Fields next() => {...remote.value, 'v': 1, 'items': {...others, ..._doc.items}};
        var size = utf8.encode(jsonEncode(next())).length;
        if (size > mostKept) {
          _makeRoom(size - mostKept);
          size = utf8.encode(jsonEncode(next())).length;
          if (size > mostKept) throw MeError('What the account keeps is full.', code: 'quota');
        }
        try {
          await _port.write(remote.revision, next());
          if (still()) _save();
          break;
        } on MeError catch (e) {
          if (e.code != 'conflict' || attempt == 3 || !still()) rethrow;
        }
      }
      problem = null;
      _failures = 0;
    } catch (e) {
      // The relay away, a record that can't be opened, another account by now: nothing is lost here, and it is tried
      // again.
      if (!still()) return;
      problem = e;
      final wait = 4 << min(7, _failures++);
      _in(Duration(seconds: wait + Random().nextInt(wait)));
    }
  }
}

/// A choice of the app's ([AppState]) that is one word or a short text: [keys], each a line of its own, where [allowed]
/// says which values are taken from another device.
class SharedValues extends SharedPart {
  const SharedValues(this.id, this._app, this.keys, {this.after});
  @override
  final String id;
  final AppState _app;

  /// Each key, and what a value from another device must be.
  final Map<String, bool Function(String value)> keys;

  /// Told once something was taken from another device, for a store that read its choices once.
  final VoidCallback? after;

  @override
  Iterable<String> get covers => keys.keys;

  /// Nothing chosen here says nothing to the others.
  @override
  bool get removes => false;

  @override
  Map<String, Object?> read() => {
        for (final k in keys.keys)
          if (_app.choice(k, '\u0000') case final v when v != '\u0000') k: v,
      };

  @override
  void apply(Map<String, Object?> lines) {
    var changed = false;
    for (final e in lines.entries) {
      final good = keys[e.key], value = e.value;
      if (good == null || value is! String || _app.choice(e.key, '\u0000') == value || !good(value)) continue;
      _app.set(e.key, value);
      changed = true;
    }
    if (changed) after?.call();
  }
}

/// A list of names, each a line of its own: two devices that each added one end with both.
class SharedNames extends SharedPart {
  const SharedNames(this.id, {required this.names, required this.put, this.isReady});
  @override
  final String id;
  final Iterable<String> Function() names;

  /// Puts [name] in the list on this device, or takes it out.
  final void Function(String name, bool on) put;
  final bool Function()? isReady;

  @override
  bool get ready => isReady?.call() ?? true;

  @override
  Map<String, Object?> read() => {for (final n in names()) n: true};

  @override
  void apply(Map<String, Object?> lines) {
    final here = names().toSet();
    for (final e in lines.entries) {
      final on = e.value == true;
      if (on != here.contains(e.key)) put(e.key, on);
    }
  }
}
