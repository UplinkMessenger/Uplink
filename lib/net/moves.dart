import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';
import 'package:uplink_crypto/crypto.dart';

import '../app_core.dart';
import 'move_statement.dart';

export 'package:uplink_core/uplink_core.dart' show MoveTook;

/// Who started over with new keys, as far as this device has heard (native/core/src/net/moves.rs;
/// docs/security/compromise-recovery.md, section 2). The first move heard for an account stands for good, and one to another
/// account makes it contested: neither is taken for it until the person picks one ([choose]).
///
/// What follows (friends folded, circles' bans, this device's own identity moved) is for those who listen.
class Moves extends ChangeNotifier {
  Moves({DateTime Function()? now}) : _now = now;

  /// The one the app uses; a test makes its own.
  static Moves instance = Moves();

  final DateTime Function()? _now;
  AppCore? _has;
  final _all = <String, StartedOver>{};

  /// The core they are in: the device's, or one of its own where no app runs here (a test).
  Core get _core {
    if (_has == null) follow(AppCore(now: _now));
    return _has!.running;
  }

  /// Shows those of [core], which begins with what was [kept] of them; a change is given to [keep]. Only the first time.
  void follow(AppCore core, {bool started = false, String kept = '', void Function(String json)? keep}) {
    if (_has != null) return;
    _has = core;
    if (!started) core.running.add(CorePart(kept: {keptAs: kept}, keep: (_, json) => keep?.call(json), begin: (core) => unawaited(core.movesBegin())));
    core.running.moved().listen((now) {
      if (now.whole) _all.clear();
      for (final it in now.moved) {
        _all[it.old] = it;
      }
      if (now.whole && _all.isEmpty) return;
      notifyListeners();
    });
  }

  /// What they are kept under.
  static const keptAs = 'net_moves';

  /// Takes [json], a move statement heard from anywhere (the relay, a friend's `moved` envelope, a circle room): one that
  /// was checked before ([MoveStatement]) is not held to the clock again. [forOld] holds it to one old identity, where
  /// whoever passed it on said whose it is.
  Future<MoveTook> take(Object? json, {String? forOld}) async => (await _core.movesHeard(said: [_said(json)], old: forOld, checked: json is MoveStatement)).single;

  /// Takes several that were heard together, none of them checked before: all are known before anyone hears of one.
  Future<List<MoveTook>> takeAll(Iterable<Object?> all) => _core.movesHeard(said: [...all.map(_said)], checked: false);
  static String _said(Object? json) => json is MoveStatement ? json.it.json : jsonEncode(json);

  /// The first move taken for [old], or null where it hasn't moved here.
  MoveStatement? of(String old) => claims(old).firstOrNull;

  /// When this device took [old]'s first move, and when another was last claimed for it; null where none was.
  DateTime? heardAt(String old) => _time(_all[old]?.heardAt);
  DateTime? contestedAt(String old) => _time(_all[old]?.contestedAt);
  static DateTime? _time(int? at) => at == null || at == 0 ? null : DateTime.fromMillisecondsSinceEpoch(at);

  /// Every account that moved.
  Iterable<String> get olds => _all.keys;

  /// Whether [id] has moved here: it is no one now, whatever it signs.
  bool retired(String id) => _all.containsKey(id);

  /// Whether [old] has two or more new ids claimed and its person hasn't picked one.
  bool contested(String old) => retired(old) && _all[old]!.next == null;

  /// Every move claimed for [old]: the first, then the others in the order heard.
  List<MoveStatement> claims(String old) => [for (final it in _all[old]?.claims ?? const <MoveIs>[]) MoveStatement(it)];

  /// Who [id] is now: itself where it hasn't moved, else the end of its chain of moves. Null where the chain stops at a
  /// contested id, or never ends.
  String? current(String id) => retired(id) ? _all[id]!.now : id;

  /// The key [current] ends at, in hex, where [id] has moved and the chain ends; null otherwise.
  String? currentKey(String id) => switch (_all[id]?.key) {
        final key? => NetCrypto.hex(key),
        null => null,
      };

  /// How many old ids are remembered of one friend (Buddy.was).
  static const maxHops = 8;

  /// This device's person, having compared a safety number, says [newId] is the one [old] really moved to. False where no
  /// such move was heard. The other claimant is for the friends layer to block.
  Future<bool> choose(String old, String newId) => _core.moveChosen(old, newId);
}
