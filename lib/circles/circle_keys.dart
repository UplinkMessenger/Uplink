import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import 'circles.dart';

/// The keys of the circles as the core holds them, for what a circle's spaces seal and open at once (docs/security/
/// forward-secrecy.md). A circle's key is changed when someone is put out of it, so what is sealed under the newest opens
/// for nobody who has only the circle's link or a key from before.
class CircleKeys {
  CircleKeys(this._circles);
  final Circles _circles;
  AppCore get callSeat => _circles.callSeat;

  AppCore get seat => _circles.seat;

  /// The app's own, there once the circles are.
  static CircleKeys? app;

  /// Whether keys handed to this device are to be safe from a quantum computer too (Settings › Security).
  static bool get postQuantum => _postQuantum;
  static bool _postQuantum = true;
  static set postQuantum(bool on) {
    if (on == _postQuantum) return;
    _postQuantum = on;
    app?._circles.quantum(on);
  }

  /// What the key store has them under.
  static const secretsName = 'circle_keys';

  /// What time it is. A test gives its own.
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  static const _purposes = {'space': core.CirclePurpose.space, 'files': core.CirclePurpose.files, 'web member': core.CirclePurpose.webMember, 'call': core.CirclePurpose.call};

  /// What a circle without a key of its own seals with: nothing beside what its link gives.
  static final _none = Uint8List(13);
  Uint8List _of(String circle) => _circles.bySeed(circle)?.line.keys ?? _none;

  /// The number of a circle's newest key, 0 before its first, and whether this device lacks that one.
  int known(String circle) => _circles.bySeed(circle)?.line.key ?? 0;
  bool lacking(String circle) => _circles.bySeed(circle)?.line.lacking ?? false;

  /// [clear] sealed under the circle's newest key, from the space's own [base]; null while this device lacks that key.
  Uint8List? seal(String circle, List<int> base, String purpose, List<int> clear) =>
      core.circleSeal(keys: _of(circle), base: _bytes(base), purpose: _purposes[purpose]!, clear: _bytes(clear));

  /// What [sealed] says: nothing where its key is [unknown] here; [stale] where that is over by now.
  ({Uint8List? clear, bool unknown, bool stale}) open(String circle, List<int> base, String purpose, List<int> sealed) {
    final it = _open(circle, base, purpose, [_bytes(sealed)]).single;
    return (clear: it.clear, unknown: it.unknown, stale: it.stale);
  }

  /// What each of [sealed] says, a page of them at once.
  List<Uint8List?> openAll(String circle, List<int> base, String purpose, List<Uint8List> sealed) => [for (final it in _open(circle, base, purpose, sealed)) it.clear];

  List<core.CircleOpened> _open(String circle, List<int> base, String purpose, List<Uint8List> sealed) => core.circleOpen(
    keys: _of(circle),
    base: _bytes(base),
    purpose: _purposes[purpose]!,
    sealed: sealed,
    now: clock().millisecondsSinceEpoch,
  );

  static Uint8List _bytes(List<int> it) => it is Uint8List ? it : Uint8List.fromList(it);

  /// Asks the circle for the key this device lacks.
  void missing(String circle) => _circles.askKey(circle);

  /// Something was said in one of the circle's spaces.
  void noteSaid(String circle) => _circles.noteSaid(circle);

  /// The circles a key came for: what waited for it goes on.
  Stream<String> get taken => _taken.stream;
  final _taken = StreamController<String>.broadcast();
  void came(String circle) => _taken.add(circle);

  /// Forgets them all, and has this device be handed new ones.
  Future<void> wipe() => _circles.forgetKeys();
}
