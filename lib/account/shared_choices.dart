/// What a person arranged or chose in the app, the same on every device of the account: the rail's order and folders,
/// the groups of spaces, and the other lists that say how their things are kept (each a [SharedPart];
/// lib/account/shared_parts.dart has the app's).
///
/// The core keeps them the same (native/core/src/account/shared.rs): it finds what changed here, joins it with the account's
/// records at the relay, and says what is to be another here. It has some of the parts itself: the rail, friends, circles,
/// the conversations' marks and whether vouches are shown. The others are read and written here as it asks.
///
/// **What is never here.** Message text, plain sign-ins or keys, and what belongs to one device: its microphone, its window
/// sizes, which folder is open, a lock.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import '../app_state.dart';
import '../me/me.dart';
import '../plugins/portable_sync.dart' show PortableTopic;
import 'own_things.dart';
import 'records_host.dart';

/// One thing the account's devices keep the same, as lines: a name in it, and a value that can be written as JSON. What
/// becomes of two values of a line is the core's to say, by the part's name (native/core/src/account/parts.rs).
abstract class SharedPart {
  const SharedPart();

  /// Its name in the record. Never changed once released: another device looks for it.
  String get id;

  /// Whether it can be read now: false until its store is loaded, or a list not read yet would look like one emptied.
  bool get ready => true;

  /// Whether what this device kept of it could not be read. What is missing then was taken away by nobody: the account's
  /// is put back.
  bool get damaged => false;

  /// The lines as they are on this device.
  Map<String, Object?> read();

  /// A read and its damage flag belong to the same snapshot.
  core.PartSnapshot get snapshot => (lines: jsonEncode(read()), damaged: damaged);

  /// Takes the account's lines, all of them, onto this device. A null value is a line taken away. What this device
  /// can't use (a circle it isn't in) is left out quietly: that is no change of the person's.
  FutureOr<void> apply(Map<String, Object?> lines);

  /// The names it can have, where they are a set list that a later version may add to; null where any name can come.
  Iterable<String>? get covers => null;

  /// What the names begin with of the choices it reads that are kept without a word to the app's listeners
  /// ([AppState.keep]), to look again as one is.
  Iterable<String> get keptUnder => const [];
}

/// The records the account's devices share, as they are on this one.
class SharedChoices implements RecordParts {
  SharedChoices(this._app, this.parts, {AppCore? seat}) : _seat = seat ?? AppCore.of(_app);

  /// The app's own, once started ([startApp]).
  static SharedChoices? _running;

  /// Starts the app's: [parts] by the record they are kept in, and [told] what says that something in them changed.
  static void startApp(AppState app, Map<PortableTopic, List<SharedPart>> parts, {List<Listenable> told = const []}) {
    if (_running != null) return;
    final it = _running = SharedChoices(app, parts)..start();
    Me.instance
      ..onSharedChoices = it.soon
      ..readShared = (() async => !core.partNeedsRead(it.account) || await it.sync() == null)
      ..onListsKey = it.touched;
    final quiet = {
      for (final list in parts.values)
        for (final part in list) ...part.keptUnder,
    }.toList();
    AppState.kept = (key) {
      if (core.partWatched(key, quiet)) it.touched();
    };
    for (final t in told) {
      t.addListener(it.touched);
    }
  }

  /// The app is about to start again as [Account.finish] has put another account here: nothing more is looked at or sent
  /// until it has. Friends and circles in memory are still those of whoever was here before, beside the address of the
  /// account just signed in to, and would be given to it. (An iPhone goes on running until the person opens it again.)
  static Future<void> rest() async {
    if (_running case final it?) {
      Me.instance.readShared = () async => false;
      await it.stop();
    }
  }

  @visibleForTesting
  static void stopApp() {
    Me.instance
      ..onSharedChoices = null
      ..readShared = null
      ..onListsKey = null;
    AppState.kept = null;
    unawaited(_running?.stop());
    _running = null;
  }

  final AppState _app;
  final Map<PortableTopic, List<SharedPart>> parts;
  final AppCore _seat;
  late final _part = core.CorePart(begin: (core) => core.recordsBegin([for (final record in parts.keys) record.index]).ignore());
  bool _stopped = false;

  void start() {
    _seat
      ..records = this
      ..running.add(_part);
    _app.addListener(touched);
  }

  Future<void> stop() async {
    _stopped = true;
    _app.removeListener(touched);
    _seat.running.remove(_part);
    await _seat.running.recordsEnd().catchError((Object _) {});
  }

  /// Something may have changed here: looked at a moment later. Called by the choices themselves, and by a store that
  /// tells its own listeners ([AppState.keep]).
  void touched() {
    if (!_stopped) _seat.running.recordsTouched().ignore();
  }

  /// The records may have changed: read now.
  void soon() {
    if (!_stopped) _seat.running.recordsSoon().ignore();
  }

  /// Reads them now, joins them with what is here, and writes back what is newer here. Why that did not go, if it didn't.
  Future<core.KeptNot?> sync() async {
    try {
      await _seat.forAccount((core, work) => core.recordsRead(work));
      return null;
    } on KeptFault catch (e) {
      return e.not;
    }
  }

  // --- what the core asks

  @override
  String get account => _app.choice('acct_address', '');
  @override
  String get after => _app.choice(OwnThings.afterKey, '');

  @override
  List<core.RecordPart> read(int slot) => [for (final part in _of(slot)) _read(part)];
  List<SharedPart> _of(int slot) => parts[PortableTopic.values[slot]] ?? const [];

  static core.RecordPart _read(SharedPart part) {
    core.RecordPart it(core.PartSnapshot? snapshot) =>
        (id: part.id, ready: snapshot != null, damaged: snapshot?.damaged ?? false, covers: [...?part.covers], lines: snapshot?.lines ?? '{}', others: const []);
    try {
      if (part.ready) return it(part.snapshot);
    } catch (e) {
      debugPrint('Shared choices: ${part.id} could not be read: ${e.runtimeType}');
    }
    return it(null);
  }

  @override
  FutureOr<void> put(int slot, Map<String, Map<String, Object?>> lines) {
    final writes = <Future<void>>[];
    for (final part in _of(slot)) {
      final next = lines[part.id];
      if (next == null) continue;
      try {
        if (part.apply(next) case final Future<void> write) writes.add(write);
      } catch (e) {
        debugPrint('Shared choices: ${part.id} could not be taken in: ${e.runtimeType}');
      }
    }
    if (writes.isNotEmpty) return Future.wait(writes).then<void>((_) {});
  }
}

/// A choice of the app's ([AppState]) that is one word or a short text: [keys], each a line of its own, where [allowed]
/// says which values are taken from another device.
class SharedValues extends SharedPart {
  const SharedValues(this.id, this._app, this.keys, {this.after, this.keptUnder = const []});
  @override
  final String id;
  final AppState _app;

  /// Each key, and what a value from another device must be. One of this device's own that isn't (a picture in this
  /// phone's files) is neither given to the others nor changed by them.
  final Map<String, bool Function(String value)> keys;

  /// Told once something was taken from another device, for a store that read its choices once.
  final VoidCallback? after;
  @override
  final Iterable<String> keptUnder;

  @override
  Iterable<String> get covers => keys.keys;

  @override
  Map<String, Object?> read() {
    final missing = core.partMissing(const []);
    return _custom(_app, {for (final k in keys.keys) k: _app.choice(k, missing)}, const [], (k, v) => keys[k]?.call(v) ?? false, read: true);
  }

  @override
  void apply(Map<String, Object?> lines) {
    final writes = _custom(_app, lines, const [], (k, v) => keys[k]?.call(v) ?? false);
    for (final e in writes.entries) {
      _app.set(e.key, e.value);
    }
    if (writes.isNotEmpty) after?.call();
  }
}

/// The validator belongs to the caller. The core checks the old value too before replacing the caller's store.
Map<String, String> _custom(AppState app, Map<String, Object?> values, List<String> prefixes, bool Function(String, String) valid, {bool read = false}) {
  final missing = core.partMissing(prefixes);
  core.PartCandidate candidate(String key, String value) {
    final own = app.choice(key, missing);
    return (key: key, value: value, valid: valid(key, value), own: own, ownValid: valid(key, own));
  }

  final lines = core.partCandidates(
    candidates: [
      for (final e in values.entries)
        if (e.value case final String v) candidate(e.key, v),
    ],
    prefixes: prefixes,
    read: read,
  );
  return (jsonDecode(lines) as Map).cast();
}

/// A list of names, each a line of its own: two devices that each added one end with both.
class SharedNames extends SharedPart {
  const SharedNames(this.id, {required this.names, required this.put, this.isReady, this.isDamaged, this.keptUnder = const []});
  @override
  final String id;
  final Iterable<String> Function() names;

  /// Puts [name] in the list on this device, or takes it out.
  final void Function(String name, bool on) put;
  final bool Function()? isReady, isDamaged;
  @override
  final Iterable<String> keptUnder;

  @override
  bool get ready => isReady?.call() ?? true;
  @override
  bool get damaged => isDamaged?.call() ?? false;

  @override
  Map<String, Object?> read() => jsonDecode(core.partLines('names', jsonEncode(names().toList()))) as Map<String, Object?>;

  @override
  void apply(Map<String, Object?> lines) {
    final changes = core.partTake(part: 'names', incoming: jsonEncode(lines), local: jsonEncode(names().toList()));
    (jsonDecode(changes) as Map).cast<String, bool>().forEach(put);
  }
}

/// The choices whose names begin with one of [prefixes] and end with what they are of: the order of a server's channels,
/// by the server.
class SharedPrefixed extends SharedPart {
  const SharedPrefixed(this.id, this._app, this.prefixes, {required this.allowed, this.after});
  @override
  final String id;
  final AppState _app;
  final Set<String> prefixes;
  final bool Function(String key, String value) allowed;

  /// Told with what was taken from another device.
  final void Function(String key)? after;

  @override
  Map<String, Object?> read() => _custom(_app, {for (final p in prefixes) ..._app.withPrefix(p)}, prefixes.toList(), allowed, read: true);

  @override
  void apply(Map<String, Object?> lines) {
    final writes = _custom(_app, lines, prefixes.toList(), allowed);
    for (final e in writes.entries) {
      _app.set(e.key, e.value);
      after?.call(e.key);
    }
  }
}
