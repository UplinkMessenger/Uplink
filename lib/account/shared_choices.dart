/// What a person arranged or chose in the app, the same on every device of the account: the rail's order and folders,
/// the groups of spaces, and the other lists that say how their things are kept (each a [SharedPart];
/// lib/account/shared_parts.dart has the app's).
///
/// **Where it is kept.** On the relay, sealed with a key only the account's devices can make, in the account's sync
/// records (Me.portableRead): how the app is arranged in one, who and what the person is with in another. A device that was away for months, or signed in today, finds it there. The
/// account's own room (lib/net/own_room.dart) reaches only devices that are in it within a month. The relay tells the
/// account's other devices when the record changes, so a change shows on them within a few seconds.
///
/// **Beside what else is in that record.** It is also where lib/plugins/portable_sync.dart keeps plugin preferences and
/// the list of networks, of those who switched that on. Its lines have names of their own, these all begin with [prefix], and
/// each of the two writes back the other's lines as it found them, as an Uplink from before this does.
///
/// **Which of two changes is kept.** Each line has a count that goes up with each change ([PortableDocument]): one made
/// by a device that knew of the other stands over it, whatever the two clocks say. Where neither knew of the other (one
/// was made with no network, or months ago on a device closed before it was sent), the later stands, by when each was
/// made; so what waits to be sent counts as one change however many times it was changed. What a device already had when
/// it first meets the record counts as nothing (0): the account's word is taken where there is one, and what the account
/// lacks is added to it. So joining two devices for the first time loses none of a list's entries.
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
import 'own_things.dart';

/// One thing the account's devices keep the same, as lines: a name in it, and a value that can be written as JSON.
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

  /// Takes the account's lines, all of them, onto this device. A null value is a line taken away. What this device
  /// can't use (a circle it isn't in) is left out quietly: that is no change of the person's.
  void apply(Map<String, Object?> lines);

  /// The names it can have, where they are a set list that a later version may add to; null where any name can come.
  Iterable<String>? get covers => null;

  /// What the names begin with of the choices it reads that are kept without a word to the app's listeners
  /// ([AppState.keep]), to look again as one is.
  Iterable<String> get keptUnder => const [];

  /// Whether its lines say who or what is in the person's life, rather than how they like the app. Where another
  /// account was signed in to here before, such lines found here are that one's: they stay here and are not given to
  /// this one.
  bool get personal => true;

  /// Whether a line that is no longer here was taken away by the person. False for a choice whose absence says only
  /// that nothing was chosen here.
  bool get removes => true;

  /// Which of two values of [name] is kept, for a part whose values say it themselves: above 0 the first, below 0 the
  /// second. Null, or 0, to go by the lines' counts.
  int? newer(String name, Object? a, Object? b) => null;

  /// Which of two values stands where two devices meet for the first time and neither was changed since: above 0
  /// [mine], below 0 [theirs]. Null where it makes no difference which.
  int? first(String name, Object? mine, Object? theirs) => null;

  /// Whether each device keeps its own value of a line until someone changes it after they met, so that nothing about
  /// the app changes by itself the day its devices begin to share.
  bool get waits => false;

  /// Whether [a] and [b] say the same of [name], so that what else is in them (a name as it is now) is no change made
  /// by the person.
  bool same(String name, Object? a, Object? b) => PortableDocument.same(a, b);
}

/// A part whose lines are what the person is in or has, each with when they came to it, and each they left with when:
/// a friend and one removed, a circle and one left. A line is never simply missing. That would say nothing of whether
/// it was taken away here or not heard of yet, and a list not read, or let go of at sign-out, must take nothing away
/// anywhere else. The newer of two words on one thing is kept, by those times, on every device and in every order.
///
/// `{"at": ms, …}` for one had, `{"gone": ms}` for one left.
abstract class SharedStanding extends SharedPart {
  const SharedStanding();

  @override
  bool get removes => false;

  /// When [value] was said, and whether it says the thing is gone; null for a value that is neither.
  static ({int at, bool gone})? standing(Object? value) => switch (value) {
        {'gone': final int at} => (at: at, gone: true),
        {'at': final int at} => (at: at, gone: false),
        _ => null,
      };

  /// How much a line weighs against another of the same moment.
  int weight(Object? value) => standing(value)?.gone == true ? 1 : 0;

  @override
  int? newer(String name, Object? a, Object? b) {
    final one = standing(a), two = standing(b);
    if (one == null || two == null) return (one == null ? 0 : 1) - (two == null ? 0 : 1);
    final by = one.at.compareTo(two.at);
    return by != 0 ? by : weight(a).compareTo(weight(b));
  }

  @override
  bool same(String name, Object? a, Object? b) => newer(name, a, b) == 0;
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
  const _MePort(this.slot);
  final int slot;
  @override
  Future<bool> ready() async => Me.instance.syncV2 && await Me.instance.curlReady();
  @override
  Future<({String revision, String epoch, Fields value})> read() => Me.instance.portableRead(slot);
  @override
  Future<void> write(String revision, Fields value) => Me.instance.portableWrite(slot, revision, value);
}

class SharedChoices {
  SharedChoices(this._app, this.parts, {PortableTopic record = PortableTopic.preferences, SharedChoicesPort? port, String? device})
      : _port = port ?? _MePort(record.index),
        _stateKey = 'shared_${record.name}',
        _given = device;

  /// The app's own, once started ([startApp]).
  static final List<SharedChoices> _running = [];

  /// Starts the app's: [parts] by the record they are kept in, and [told] what says that something in them changed.
  static void startApp(AppState app, Map<PortableTopic, List<SharedPart>> parts, {List<Listenable> told = const []}) {
    if (_running.isNotEmpty) return;
    for (final e in parts.entries) {
      _running.add(SharedChoices(app, e.value, record: e.key));
    }
    Me.instance.onSharedChoices = () {
      for (final shared in _running) {
        shared.soon();
      }
    };
    Me.instance.readShared = () async {
      if (app.choice('acct_address', '').isEmpty) return true;
      for (final shared in _running) {
        await shared.sync();
      }
      return _running.every((s) => s.problem == null);
    };
    Me.instance.onListsKey = changed;
    final quiet = {for (final list in parts.values) for (final part in list) ...part.keptUnder};
    AppState.kept = (key) {
      if (quiet.any(key.startsWith)) changed();
    };
    for (final t in told) {
      t.addListener(changed);
    }
    for (final shared in _running) {
      shared.start();
    }
  }

  /// Something the devices share may have changed here ([touched]).
  static void changed() {
    for (final shared in _running) {
      shared.touched();
    }
  }

  /// The app is about to start again as [Account.finish] has put another account here: nothing more is looked at or sent
  /// until it has. Friends and circles in memory are still those of whoever was here before, beside the address of the
  /// account just signed in to, and would be given to it. (An iPhone goes on running until the person opens it again.)
  static void rest() {
    if (_running.isEmpty) return;
    for (final shared in _running) {
      shared.dispose();
    }
    Me.instance.readShared = () async => false;
  }

  /// The account at [from] is now at [to]: the same person, who started over with new keys. What is here is theirs, and
  /// goes into the new account's record as into any met for the first time.
  static void moved(MeStore store, String from, String to) {
    for (final record in PortableTopic.values) {
      final key = 'shared_${record.name}';
      try {
        final kept = jsonDecode(store.choice(key, '{}')) as Map;
        if (kept['who'] == from) store.keep(key, jsonEncode({'who': to, if (kept['another'] == true) 'another': true}));
      } catch (_) {}
    }
  }

  @visibleForTesting
  static void stopApp() {
    Me.instance.onSharedChoices = null;
    Me.instance.readShared = null;
    Me.instance.onListsKey = null;
    AppState.kept = null;
    for (final shared in _running) {
      shared.dispose();
    }
    _running.clear();
  }

  /// What its lines' names begin with in the record.
  static const prefix = PortableDocument.own;

  /// Where this device keeps the lines as it last had them, with whose they are.
  final String _stateKey;

  /// The most the record may hold, as JSON: under what the relay takes (128 KiB once sealed and written as text).
  static const mostKept = 88000;

  /// How much of that is kept free of any thing with more lines than would fill it, so that a very long list leaves room
  /// for the rest.
  static const spare = 8000;

  /// The most one line may be, as JSON. A longer one stays on the device it was made on, so that a style sheet pasted in
  /// never keeps the rest from being shared.
  static const mostLine = 24000;

  /// How long after a change it is sent, so a run of them goes once; and how often it is read again regardless.
  static const sendAfter = Duration(seconds: 2);
  static const readEvery = Duration(minutes: 10);

  final AppState _app;
  final List<SharedPart> parts;
  final SharedChoicesPort _port;
  final String? _given;

  PortableDocument _doc = PortableDocument();

  /// The lines changed here that the record doesn't have yet.
  final Set<String> _unsent = {};

  /// The parts looked at for being [SharedPart.damaged] since the app was opened.
  final Set<String> _looked = {};

  /// How many lines were left out of the record as it is, with no room for them.
  @visibleForTesting
  int leftOut = 0;

  /// The account the lines are of, '' for none; null until looked at.
  String? _account;
  String _device = '';

  /// Whether another account was signed in to here before this one ([SharedPart.personal]).
  bool _another = false;
  Timer? _look, _later, _every;
  Future<void>? _syncing;
  bool _again = false, _applying = false, _disposed = false;
  int _failures = 0;

  /// Why the last sync did not go, for a look at it in development and in tests; null where it went.
  Object? problem;

  void start() {
    _app.addListener(touched);
    _every = Timer.periodic(readEvery, (_) => soon());
    if (_whose()) parts.forEach(_mend);
    soon();
  }

  void dispose() {
    _disposed = true;
    _app.removeListener(touched);
    _look?.cancel();
    _later?.cancel();
    _every?.cancel();
  }

  /// Whose lines these are. What is kept of them is one account's, and let go of with it: a device signed out and in
  /// again joins as one that never met the record, as its lists were emptied meanwhile, which is no doing of the
  /// person's to pass on.
  bool _whose() {
    final now = _app.choice('acct_address', '');
    if (now != _account) {
      _account = now;
      _doc = PortableDocument();
      _unsent.clear();
      _another = false;
      Map<String, Object?> kept = const {};
      try {
        kept = (jsonDecode(_app.choice(_stateKey, '{}')) as Map).cast<String, Object?>();
      } catch (_) {}
      if (now.isEmpty) {
        if (kept['doc'] != null) _app.keep(_stateKey, jsonEncode({'who': kept['who'], if (kept['another'] == true) 'another': true}));
      } else if (kept['who'] == now) {
        _another = kept['another'] == true;
        try {
          if (kept['doc'] case final String doc) _doc = PortableDocument.restore(doc);
          _unsent.addAll((kept['unsent'] as List? ?? const []).whereType<String>().where(_doc.items.containsKey));
        } catch (_) {
          _doc = PortableDocument();
        }
      } else {
        _another = kept['who'] is String || _app.choice(OwnThings.afterKey, '') == now;
      }
    }
    if (now.isNotEmpty && _device.isEmpty) {
      _device = _given ?? _app.choice('shared_device', '');
      if (_device.isEmpty) _app.keep('shared_device', _device = NetCrypto.hex(NetCrypto.randomBytes(4)));
    }
    return now.isNotEmpty;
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

  void _save() => _app.keep(_stateKey, jsonEncode({'who': _account, if (_another) 'another': true, if (_unsent.isNotEmpty) 'unsent': [..._unsent], 'doc': _doc.local()}));

  /// [part]'s lines by their names in the record, and apart from them those too long to share ([mostLine]).
  static ({Map<String, Object?> lines, Map<String, Object?> long}) _read(SharedPart part) {
    final lines = <String, Object?>{}, long = <String, Object?>{};
    for (final e in part.read().entries) {
      final name = _name(part, e.key), value = e.value;
      final size = value is String ? value.length : value is Map || value is List ? jsonEncode(value).length : 0;
      (size > mostLine ? long : lines)[name] = value;
    }
    return (lines: lines, long: long);
  }

  /// Where [part] could not be read back, what it was last seen to have is forgotten: nothing in it is missing by the
  /// person's doing, and the account's is taken as by a device new to it.
  void _mend(SharedPart part) {
    if (!part.ready || !_looked.add(part.id) || !part.damaged) return;
    final start = _start(part);
    _doc.observed.removeWhere((name, _) => name.startsWith(start));
    _save();
  }

  /// Notes that the person made [name] in [part] [value], or took it away.
  void _edit(SharedPart part, String name, Object? value) {
    final had = _doc.items[name];
    if (had != null && PortableDocument.same(had['value'], value)) return;
    _doc.edit(name, value, _device);
    final row = _doc.items[name]!;
    // Not sent yet, it is still the one change; and later than the one it follows, whatever this device's clock says.
    if (!_unsent.add(name)) row['n'] = had!['n'];
    if (value == null || part is! SharedStanding) row['at'] = max(DateTime.now().millisecondsSinceEpoch, (had?['at'] is int ? had!['at'] as int : 0) + 1);
  }

  /// Finds what the person changed since the last look and counts it. Whether there was anything.
  bool _collect() {
    var changed = false;
    for (final part in parts) {
      if (!part.ready) continue;
      _mend(part);
      final Map<String, Object?> here;
      final Map<String, Object?> long;
      try {
        (lines: here, :long) = _read(part);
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
        if (_doc.observed.containsKey(e.key) && part.same(e.key.substring(start.length), _doc.observed[e.key], e.value)) continue;
        final seed = before(e.key);
        _doc.observed[e.key] = e.value;
        if (seed && _another && part.personal) continue;
        seed ? _doc.edit(e.key, e.value, _device, seed: true) : _edit(part, e.key, e.value);
        changed = true;
      }
      final covers = [...?part.covers];
      if (met == null || !listEquals((met as List).cast<String>(), covers)) {
        _doc.observed[start] = covers;
        changed = true;
      }
      if (!part.removes) continue;
      for (final name in [..._doc.observed.keys]) {
        if (name == start || !name.startsWith(start) || here.containsKey(name) || long.containsKey(name)) continue;
        _doc.observed.remove(name);
        _edit(part, name, null);
        changed = true;
      }
    }
    if (changed) _save();
    return changed;
  }

  SharedPart? _partOf(String name) => parts.where((p) => name.startsWith(_start(p))).firstOrNull;

  /// Whether [row] is a line of the record as this version knows them. One that isn't is a later version's, left as it is.
  static bool _known(Object? row) => row is Map && row['n'] is int && (row['n'] as int) >= 0 && row['d'] is String && row.containsKey('value');

  /// Joins the account's lines with this device's.
  void _merge(Fields remote) {
    final rows = remote['items'];
    if (rows is! Map) return;
    final theirs = <String, Fields>{};
    for (final e in rows.entries) {
      final name = e.key, row = e.value;
      if (name is! String || !name.startsWith(prefix) || !_known(row)) continue;
      final next = (row as Map).cast<String, Object?>();
      final mine = _doc.items[name];
      final part = _partOf(name);
      int? which;
      if (part != null && mine != null && mine['value'] != null && next['value'] != null) {
        final line = name.substring(_start(part).length);
        which = part.newer(line, mine['value'], next['value']);
        if (which == null && mine['n'] == 0 && next['n'] == 0 && !part.same(line, mine['value'], next['value'])) which = part.first(line, mine['value'], next['value']);
      }
      if ((which == null || which == 0) && mine != null && _unsent.contains(name) && (next['n'] as int) >= (mine['n'] as int)) {
        // Changed here and elsewhere, neither knowing of the other: the later.
        if ((mine['at'], next['at']) case (final int here, final int there)) which = here.compareTo(there);
      }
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
    _unsent.removeWhere((name) => PortableDocument.same(_doc.items[name], rows[name]));
  }

  /// Puts the joined lines on this device, and notes what is here now, so that none of it counts as the person's doing.
  void _apply() {
    _applying = true;
    try {
      for (final part in parts) {
        if (!part.ready) continue;
        final start = _start(part);
        try {
          // One grown too long to share is as this device has it, not as it was when it last fitted.
          final long = _read(part).long;
          final lines = {
            for (final e in _doc.items.entries)
              if (e.key.startsWith(start) && !long.containsKey(e.key) && !(part.waits && e.value['n'] == 0 && _doc.observed.containsKey(e.key))) e.key.substring(start.length): e.value['value'],
          };
          if (lines.isNotEmpty) part.apply({...lines, for (final e in long.entries) e.key.substring(start.length): e.value});
          _doc.observed.removeWhere((name, _) => name != start && name.startsWith(start));
          _doc.observed.addAll(_read(part).lines);
        } catch (e) {
          debugPrint('Shared choices: ${part.id} could not be taken in: $e');
        }
      }
    } finally {
      _applying = false;
    }
  }

  /// When a line was taken away, left or switched off; null for one that is there.
  static int? _goneAt(Fields? row) {
    final value = row?['value'];
    if (value == null) return row?['at'] is int ? row!['at'] as int : 0;
    if (value case {'at': final int at, 'on': false}) return at;
    final standing = SharedStanding.standing(value);
    return standing?.gone == true ? standing!.at : null;
  }

  /// Lets go of the oldest taken-away lines where the record grows too big: a line is remembered as taken away only so
  /// that a device that was away doesn't put it back.
  void _makeRoom(int over) {
    final gone = [
      for (final e in _doc.items.entries)
        if (_goneAt(e.value) != null) e.key,
    ]..sort((a, b) => _goneAt(_doc.items[a])!.compareTo(_goneAt(_doc.items[b])!));
    for (final name in gone) {
      if (over <= 0) return;
      over -= _lineSize(name, _doc.items.remove(name));
    }
  }

  static int _size(Object? value) => utf8.encode(jsonEncode(value)).length;

  /// What one line takes in the record: a comma for the two braces around it alone.
  static int _lineSize(String name, Object? row) => _size({name: row}) - 1;

  /// The record [read] as it is to be written: these lines in it, and every other as it was found. Where they don't all
  /// fit, the oldest taken away are let go of; then what is in it stays, and what it doesn't have yet stays on this device,
  /// of the thing there is most of first, until there is room ([spare]). So one long list never keeps the rest from being
  /// shared, and two devices with more than fits don't take turns at it.
  Fields _record(Fields read) {
    final rows = (read['items'] as Map?)?.cast<String, Object?>() ?? const <String, Object?>{};
    final others = {for (final e in rows.entries) if (!e.key.startsWith(prefix) || !_known(e.value)) e.key: e.value};
    Fields next(Map<String, Object?> items) => {...read, 'v': 1, 'items': items};
    var items = <String, Object?>{..._doc.items, ...others};
    leftOut = 0;
    var size = _size(next(items));
    if (size <= mostKept - spare) return next(items);
    _makeRoom(size - (mostKept - spare));
    items = {..._doc.items, ...others};
    size = _size(next(items));
    if (size <= mostKept - spare) return next(items);
    final fresh = <String, int>{}, room = <SharedPart?, int>{};
    for (final name in _doc.items.keys) {
      final line = _lineSize(name, items[name]);
      room.update(_partOf(name), (had) => had + line, ifAbsent: () => line);
      if (!rows.containsKey(name)) fresh[name] = line;
    }
    final order = {for (final name in fresh.keys) name: room[_partOf(name)]!};
    for (final name in fresh.keys.toList().reversed.toList()..sort((a, b) => order[b]!.compareTo(order[a]!))) {
      if (size <= (order[name]! > spare ? mostKept - spare : mostKept)) continue;
      size -= fresh[name]!;
      items.remove(name);
      leftOut++;
    }
    for (final name in _doc.items.keys) {
      if (size <= mostKept) break;
      if (!rows.containsKey(name)) continue;
      final more = _size(items[name]) - _size(rows[name]);
      if (more <= 0) continue;
      size -= more;
      items[name] = rows[name];
      leftOut++;
    }
    return next(items);
  }

  /// Reads the record, joins it with what is here, and writes it back where this device has something newer. One at a
  /// time; asked again while one runs, it runs once more after.
  Future<void> sync() {
    if (_disposed) return Future.value();
    if (_syncing case final syncing?) {
      _again = true;
      return syncing;
    }
    return _syncing = _sync().whenComplete(() {
      _syncing = null;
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
        final next = _record(remote.value);
        if (PortableDocument.same(next['items'], remote.value['items'] ?? const {})) break;
        final sent = next['items'] as Map;
        try {
          await _port.write(remote.revision, next);
          if (still()) {
            _unsent.removeWhere((name) => identical(sent[name], _doc.items[name]));
            _save();
          }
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
  bool get personal => false;
  @override
  bool get waits => true;

  /// Nothing chosen here says nothing to the others.
  @override
  bool get removes => false;

  @override
  Map<String, Object?> read() => {
        for (final k in keys.keys)
          if (_app.choice(k, '\u0000') case final v when v != '\u0000' && keys[k]!(v)) k: v,
      };

  @override
  void apply(Map<String, Object?> lines) {
    var changed = false;
    for (final e in lines.entries) {
      final good = keys[e.key], value = e.value;
      if (good == null || value is! String || !good(value)) continue;
      final own = _app.choice(e.key, '\u0000');
      if (own == value || (own != '\u0000' && !good(own))) continue;
      _app.set(e.key, value);
      changed = true;
    }
    if (changed) after?.call();
  }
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

/// Several choices that make one thing between them, as a look does with its colours: kept and taken together, so that no
/// device ever has half of one and half of another.
class SharedSet extends SharedPart {
  const SharedSet(this.id, this._app, this.keys, {this.now, this.after});
  @override
  final String id;
  final AppState _app;

  /// Each key, and what a value from another device must be. '' is none chosen, and always taken.
  final Map<String, bool Function(String value)> keys;

  /// What [key] is now where it was never chosen, if that isn't ''.
  final String Function(String key)? now;
  final VoidCallback? after;

  static const _line = 'all';

  @override
  Iterable<String> get covers => const [_line];
  @override
  bool get personal => false;
  @override
  bool get waits => true;
  @override
  bool get removes => false;

  Map<String, String> get _all => {for (final k in keys.keys) k: _app.choice(k, now?.call(k) ?? '')};

  @override
  Map<String, Object?> read() => {
        if (keys.keys.any((k) => _app.choice(k, '').isNotEmpty)) _line: _all,
      };

  @override
  void apply(Map<String, Object?> lines) {
    final next = lines[_line];
    if (next is! Map) return;
    // All of it or none: a look from a later version, that this one can't draw, leaves this device's as it is.
    for (final e in keys.entries) {
      final value = next[e.key];
      if (value != null && (value is! String || (value.isNotEmpty && !e.value(value)))) return;
    }
    var changed = false;
    for (final k in keys.keys) {
      if (next[k] case final String value when value != _app.choice(k, now?.call(k) ?? '')) {
        _app.set(k, value);
        changed = true;
      }
    }
    if (changed) after?.call();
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
  bool get waits => true;
  @override
  bool get removes => false;

  @override
  Map<String, Object?> read() => {
        for (final prefix in prefixes)
          for (final e in _app.withPrefix(prefix).entries)
            if (allowed(e.key, e.value)) e.key: e.value,
      };

  @override
  void apply(Map<String, Object?> lines) {
    for (final e in lines.entries) {
      final value = e.value;
      if (value is! String || !prefixes.any(e.key.startsWith) || !allowed(e.key, value) || _app.choice(e.key, '') == value) continue;
      _app.set(e.key, value);
      after?.call(e.key);
    }
  }
}
