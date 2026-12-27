import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/move_statement.dart';
import 'package:ghost_messaging/net/moves.dart';

/// Move statements and the rules every reader applies (native/core/src/signed/moves.rs, native/core/src/net/moves.rs;
/// docs/security/compromise-recovery.md, sections 2 and 12), as the app has them. test/vectors/move_v1.json has the signed bytes
/// and statements, good and bad with why; the core's tests and the relay's read it too.
void main() {
  KeysSigner signer(int fill) => KeysSigner(NetKeys.fromScalar(List.filled(32, fill)));

  test('the vectors: every good one checks and every bad one doesn\'t, and the core is held to the same file', () {
    final said = File('test/vectors/move_v1.json').readAsStringSync(), v = jsonDecode(said) as Map<String, dynamic>;
    expect(File('native/core/vectors/move_v1.json').readAsStringSync(), said);
    final now = DateTime.fromMillisecondsSinceEpoch(v['now'] as int, isUtc: true);
    for (final g in v['good'] as List) {
      expect(jsonEncode(MoveStatement.check(g['move'], now: now)?.toJson()), jsonEncode(g['move']), reason: g['name']);
    }
    for (final b in v['bad'] as List) {
      expect(MoveStatement.check(b['move'], now: now), isNull, reason: b['name']);
    }
  });

  test('made by the two keys, and held to one old identity where the one passing it on says whose it is', () async {
    final maya = signer(1), next = signer(2);
    final m = (await MoveStatement.make(maya, next)).toJson();
    expect(MoveStatement.check(m, forOld: maya.id)?.n, next.id);
    expect(MoveStatement.check(m, forOld: next.id), isNull);
    await expectLater(MoveStatement.make(maya, maya), throwsArgumentError);
  });

  group('the rules every reader applies', () {
    final maya = signer(3), mayaNew = signer(4), thief = signer(5), later = signer(6);
    Future<Object> move(KeysSigner old, KeysSigner next) async => (await MoveStatement.make(old, next)).toJson();

    test('first seen wins; the same again is a repeat; another new id contests and neither is taken until one is picked', () async {
      final moves = Moves();
      final hers = await move(maya, mayaNew);
      expect(await moves.take(hers), MoveTook.first);
      expect(moves.current(maya.id), mayaNew.id);
      expect(moves.currentKey(maya.id), NetCrypto.hex(mayaNew.publicKey));
      expect(await moves.take(hers), MoveTook.repeat);
      expect(await moves.take(await move(maya, mayaNew)), MoveTook.repeat, reason: 'made again, same new keys');
      expect(moves.retired(maya.id), isTrue);
      expect(moves.retired(mayaNew.id), isFalse);
      // The thief races with a move of their own.
      expect(await moves.take(await move(maya, thief)), MoveTook.contested);
      expect(moves.contested(maya.id), isTrue);
      expect(moves.current(maya.id), isNull, reason: 'nobody is taken as Maya while it is contested');
      expect(moves.claims(maya.id).map((m) => m.n), [mayaNew.id, thief.id]);
      expect(moves.of(maya.id)!.n, mayaNew.id, reason: 'the first is still the first');
      // Maya's friend compares a safety number with her and picks hers.
      expect(await moves.choose(maya.id, mayaNew.id), isTrue);
      expect(moves.contested(maya.id), isFalse);
      expect(moves.current(maya.id), mayaNew.id);
      expect(await moves.choose(maya.id, later.id), isFalse);
      expect(moves.current(maya.id), mayaNew.id);
    });

    test('a move is final: the old id can\'t be named as new, and a chain is followed up to eight moves', () async {
      final moves = Moves();
      expect(await moves.take(await move(maya, mayaNew)), MoveTook.first);
      expect(await moves.take(await move(thief, maya)), MoveTook.refused, reason: 'Maya\'s old id is no one now');
      expect(await moves.take(await move(mayaNew, later)), MoveTook.first, reason: 'copied again, moved again');
      expect(moves.current(maya.id), later.id);
      expect(moves.olds.where((it) => moves.current(it) == later.id), unorderedEquals([maya.id, mayaNew.id]));
      // Nine moves in a row: past the limit, the chain says nobody.
      final chain = [for (var i = 0; i < 10; i++) signer(0x40 + i)];
      await moves.takeAll([for (var i = 0; i < 9; i++) await move(chain[i], chain[i + 1])]);
      expect(moves.current(chain[1].id), chain[9].id, reason: 'eight moves on');
      expect(moves.current(chain[0].id), isNull, reason: 'nine');
      expect(await moves.take({'v': 1}), MoveTook.refused);
    });

    test('kept and put back, each statement checked again; what was picked is kept', () async {
      var kept = '';
      Future<Moves> restored(String from) async {
        final core = AppCore(), moves = Moves()..follow(core, kept: from);
        await core.running.settled;
        return moves;
      }

      final moves = Moves()..follow(AppCore(), keep: (json) => kept = json);
      await moves.takeAll([await move(maya, mayaNew), await move(maya, thief)]);
      await moves.choose(maya.id, thief.id);
      final again = await restored(kept);
      expect(again.claims(maya.id).map((m) => m.n), [mayaNew.id, thief.id]);
      expect(again.current(maya.id), thief.id);
      expect(again.heardAt(maya.id), isNotNull);
      // A statement changed on disk is dropped.
      final j = jsonDecode(kept) as Map;
      ((j['first'] as List).first as Map)['m']['t'] = 5;
      expect((await restored(jsonEncode(j))).retired(maya.id), isFalse);
      expect((await restored('not json')).retired(maya.id), isFalse);
    });
  });
}
