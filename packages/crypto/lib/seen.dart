import 'dart:async';
import 'dart:convert';

import 'crypto.dart';
import 'forward_secrecy.dart' show FsStore;
import 'save_timer.dart';

/// What became of asking whether an envelope is new ([SeenEnvelopes.take]).
enum Seen {
  /// Not seen before, and of now: taken, and remembered.
  fresh,

  /// Seen before: a second route's copy, or a replay.
  before,

  /// Made, by its sender's clock, longer ago than is remembered: it can't be told from a replay, so it is not taken.
  tooOld,

  /// Made, by its sender's clock, further ahead than a clock may be wrong: it would outlive what is remembered of it.
  tooNew,
}

/// Which envelopes have come before, kept across restarts, so that one sent again by whoever carried it (a relay,
/// anyone on the way) is known for a second copy however long ago the first came (audit 2026-12-11, M2). Until this,
/// forward secrecy remembered the last 5,000 one-off keys while its prekeys opened packets for 38 days, and a packet
/// sealed the old way was held only against the last 2,000 names in memory, forgotten at each start.
///
/// The rule has two halves, and neither holds without the other:
///
/// - every envelope taken is remembered for 40 days after it came;
/// - what could still be opened after that is not taken at all. A forward-secret packet can't be: the prekey it was
///   sealed to is deleted after 38 days. A packet sealed the old way opens for ever, so its envelope is held to its
///   date: made (by its sender's clock, [Envelope.at]) more than [oldest] ago or more than [ahead] from now, it is
///   not taken.
///
/// So anything that can still be opened and came before is still remembered. [oldest] is the relay's longest hold
/// (30 days) and a day: what a relay kept for a closed phone still arrives in time.
///
/// Kept by the day it came, a file a day ([name]_day), and a day's is dropped whole once it is past. Each envelope is a
/// tag of 16 hex digits (the first 8 bytes of the SHA-256 of its name: who it is from and its id), some 16 bytes kept
/// for each.
///
/// The newest of today's, [mostTail] at most, are kept in a short list of their own ([tailName]): as envelopes come only
/// that is written, two seconds after, where the day's whole file was (up to 150 KB). They go into the file when the
/// short list is full or the day is over: the file first and the short list emptied after, so that an app that stops
/// between the two has them twice, never not at all.
class SeenEnvelopes {
  SeenEnvelopes({required FsStore store, DateTime Function()? now})
      : _store = store,
        _now = now ?? DateTime.now;

  final FsStore _store;
  final DateTime Function() _now;

  /// How long ago an envelope may have been made, and how far ahead of this device's clock.
  static const oldest = Duration(days: 31);
  static const ahead = Duration(days: 1);

  /// The store's name for the list of days kept, and what each day's file's name starts with.
  static const name = 'seen_env';

  /// The store's name for the envelopes today's file hasn't got yet: the day, a colon and their tags. It is no day's
  /// name, so a build from before passes over it (and doesn't know those few), and it starts as theirs do, by which a
  /// computer's store knows what changes often (lib/desktop/store.dart in the app), that build's too.
  static const tailName = '${name}_tail';
  static const mostTail = 256;

  static const _day = 24 * 60 * 60 * 1000;
  // Longer than [oldest], and longer than forward secrecy keeps a prekey (ForwardSecrecy.keepFor, 38 days).
  static const _keptDays = 40;

  /// Each day's tags: those its file has first, then as they came.
  final Map<int, Set<String>> _days = {};

  /// How many of a day's tags its file has, from the first; a day not here has no file.
  final Map<int, int> _filed = {};

  /// The list of days and the short list, as they stand in the store.
  String _index = '', _tail = '';

  bool _loaded = false;

  /// Something is to be written as soon as the list is read: an envelope taken before it was, a day that is past.
  bool _early = false;
  late final _saves = SaveTimer(() => _write(whole: false));

  bool get loaded => _loaded;

  Future<void>? _loading;

  /// Reads what is kept. Envelopes taken before this are held in memory and written with the rest after. Asked for
  /// again while it reads, it is the same reading: whoever must not go on before the list is there waits for it
  /// ([loaded]).
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    if (_loaded) return;
    final today = _now().millisecondsSinceEpoch ~/ _day;
    try {
      _index = await _store.read(name) ?? '';
      final days = _index.isEmpty ? const [] : jsonDecode(_index) as List;
      for (final d in days.whereType<int>()) {
        // A day ahead of today is kept, however far: a start with the clock set back (a wrong date typed in, a dead
        // clock battery's 1970) must not empty the days since, whose envelopes could then be handed over again once
        // the clock was right (second audit, 2026-12-12, N2). Such a day is dropped as any is, forty days after its
        // own date: one written while the clock was far ahead stays until then, a few bytes that do no harm. A clock
        // set far ahead can't be told from an app not opened for as long, and still drops what is
        // then past.
        if (today - d > _keptDays) {
          // Past: its file is emptied, and the list of days written again without it.
          await _store.write('${name}_$d', '');
          _early = true;
          continue;
        }
        final had = _tagsIn(await _store.read('${name}_$d') ?? '');
        _filed[d] = had.length;
        _days[d] = had..addAll(_days[d] ?? const {});
      }
    } catch (_) {}
    try {
      _tail = await _store.read(tailName) ?? '';
      final colon = _tail.indexOf(':'), d = colon < 0 ? null : int.tryParse(_tail.substring(0, colon));
      if (d != null && today - d <= _keptDays) {
        (_days[d] ??= {}).addAll(_tagsIn(_tail, colon + 1));
      } else if (_tail.isNotEmpty) {
        // Past, as a day's file is.
        await _store.write(tailName, '');
        _tail = '';
      }
    } catch (_) {}
    _loaded = true;
    if (_early) _saves.arm();
  }

  static Set<String> _tagsIn(String text, [int from = 0]) => {for (var i = from; i + 16 <= text.length; i += 16) text.substring(i, i + 16)};

  static String _tag(String name) => NetCrypto.hex(NetCrypto.sha256(utf8.encode(name)).sublist(0, 8));

  /// Whether the envelope named [name] (who it is from and its id) and made at [at] (ms, its sender's clock) is new;
  /// one that is, is remembered from now.
  ///
  /// [aged] false leaves its age out of it: for a forward-secret packet, whose age is already bounded by the prekey it
  /// was sealed to (kept 38 days, less than envelopes are remembered here), and whose envelope may rightly be dated long
  /// ago (a copy of an old message for a new device, something written while offline and sent at last).
  ///
  /// [slow]: that it came may be written minutes from now rather than in two seconds ([SaveTimer.later]), for what says
  /// nothing that lasts (Envelope.passing). It is remembered all the same.
  Seen take(String name, int at, {bool aged = true, bool slow = false}) {
    final now = _now().millisecondsSinceEpoch;
    final off = aged ? dated(at) : null;
    if (off != null) return off;
    final tag = _tag(name);
    for (final d in _days.values) {
      if (d.contains(tag)) return Seen.before;
    }
    _add(now ~/ _day, tag, slow: slow);
    return Seen.fresh;
  }

  /// Whether an envelope made at [at] (ms, its sender's clock) is dated outside what is taken of one sealed the old
  /// way: [Seen.tooOld] or [Seen.tooNew], null where its date is one that is taken. For asking before anything is
  /// answered, so that what will be dropped for its date is not first said to have arrived (second audit, N1).
  Seen? dated(int at) {
    final now = _now().millisecondsSinceEpoch;
    if (now - at > oldest.inMilliseconds) return Seen.tooOld;
    if (at - now > ahead.inMilliseconds) return Seen.tooNew;
    return null;
  }

  /// Remembers [name] from now, whatever its date and whether or not it was known: for what this device itself sealed
  /// in a way that reads the same in both directions, so that the same envelope handed back under the other's name is
  /// known for its own ([had]; second audit, M1).
  void note(String name) {
    final tag = _tag(name);
    if (_days.values.any((d) => d.contains(tag))) return;
    _add(_now().millisecondsSinceEpoch ~/ _day, tag);
  }

  /// Whether the envelope named [name] was taken before, without taking it.
  bool had(String name) {
    final tag = _tag(name);
    return _days.values.any((d) => d.contains(tag));
  }

  void _add(int day, String tag, {bool slow = false}) {
    (_days[day] ??= {}).add(tag);
    if (_loaded) {
      _saves.arm(slow: slow);
    } else {
      _early = true;
    }
  }

  /// Writes what is waiting to be written now: the app is put away, and may not come back.
  Future<void> save() => _saves.now();

  /// The same, and nothing after it: the routes stop, and the next ones read the list again.
  Future<void> close() => _saves.close();

  /// Writes what is waiting to be written now, each day's file whole and the short list empty, and drops the days that
  /// are past: for a test.
  Future<void> flush() => _write(whole: true);

  /// Writes what isn't in the store yet: of today the short list alone, while that has room and unless [whole].
  Future<void> _write({required bool whole}) async {
    _saves.cancel();
    if (!_loaded) return;
    final today = _now().millisecondsSinceEpoch ~/ _day;
    for (final d in _days.keys.where((d) => today - d > _keptDays).toList()) {
      _days.remove(d);
      _filed.remove(d);
      await _store.write('${name}_$d', '');
    }
    final due = _days.keys.where((d) {
      final left = _days[d]!.length - (_filed[d] ?? 0);
      return left > 0 && (whole || d != today || left > mostTail);
    }).toList();
    // A day is on the list before its file is written, and off the short list after.
    final listed = {..._filed.keys, ...due}.toList()..sort();
    final index = listed.isEmpty ? '' : jsonEncode(listed);
    if (index != _index) {
      await _store.write(name, index);
      _index = index;
    }
    for (final d in due) {
      final tags = _days[d];
      if (tags == null) continue;
      final n = tags.length;
      await _store.write('${name}_$d', tags.join());
      // What came while it was written stays on the short list. (Not where everything was forgotten meanwhile: [wipe].)
      if (identical(_days[d], tags)) _filed[d] = n;
    }
    final left = _days[today]?.skip(_filed[today] ?? 0) ?? const <String>[];
    final tail = left.isEmpty ? '' : '$today:${left.join()}';
    if (tail != _tail) {
      await _store.write(tailName, tail);
      _tail = tail;
    }
  }

  /// Forgets everything: for signing out.
  Future<void> wipe() async {
    _saves.cancel();
    // Out of memory first: a write under way would write a day's file again after it is emptied here.
    final days = _days.keys.toList();
    _days.clear();
    _filed.clear();
    for (final d in days) {
      await _store.write('${name}_$d', '');
    }
    await _store.write(name, '');
    await _store.write(tailName, '');
    _index = _tail = '';
  }
}
