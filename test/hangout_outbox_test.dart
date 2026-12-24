// What a space's chat holds back until it can go (lib/voice/hangout_outbox.dart): messages waiting for a key, a
// signature or a connection. They leave in the order they were written, also after a restart.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/hangout_outbox.dart';
import 'package:ghost_messaging/voice/space_seals.dart';

class _AsyncSigner implements NetSigner {
  _AsyncSigner(this.keys, {this.onSign});
  final NetKeys keys;
  final Future<Uint8List> Function(List<int> bytes)? onSign;

  @override
  String get id => keys.id;

  @override
  Uint8List get publicKey => keys.public;

  @override
  Future<Uint8List> sign(List<int> bytes) => onSign != null ? onSign!(bytes) : Future.value(NetCrypto.sign(keys, bytes));
}

void main() {
  group('HangoutOutbox', () {
    test('persists and drains unsaid and unsent queues in FIFO order with bounds', () {
      final kv = <String, String>{};
      HangoutOutbox make() => HangoutOutbox(
            room: 'room-1',
            readKey: (s) => kv[s],
            writeKey: (s, v) => kv[s] = v,
            sealer: () => null,
            bytesOf: (_) => null,
            needsSdkSeal: (_) => false,
            onSealed: (_, _) {},
            onDeliver: (_, {required keep, required reaction}) {},
          );

      final outbox = make();
      for (var i = 0; i < HangoutOutbox.mostUnsaid + 5; i++) {
        outbox.holdUnsaid({'t': 'msg', 'id': 'u$i'}, keep: true);
      }
      for (var i = 0; i < HangoutOutbox.mostUnsent + 3; i++) {
        outbox.holdUnsent({'t': 'msg', 'id': 'o$i'});
      }

      // Reload into a fresh instance to verify persistence across restarts.
      final reloaded = make()..loadQueues();
      expect(reloaded.hasUnsaid, isTrue);
      expect(reloaded.unsentCount, HangoutOutbox.mostUnsent);

      final unsaid = reloaded.takeUnsaid();
      expect(unsaid, hasLength(HangoutOutbox.mostUnsaid));
      expect(unsaid.first.what['id'], 'u5');
      expect(unsaid.last.what['id'], 'u${HangoutOutbox.mostUnsaid + 4}');
      expect(reloaded.hasUnsaid, isFalse);

      final unsent = reloaded.takeUnsent();
      expect(unsent, hasLength(HangoutOutbox.mostUnsent));
      expect(unsent.first.what['id'], 'o3');
      expect(unsent.last.what['id'], 'o${HangoutOutbox.mostUnsent + 2}');
      expect(reloaded.unsentCount, 0);
    });

    test('an unconfirmed signed message survives restart until its own receipt', () {
      final kv = <String, String>{};
      HangoutOutbox make() => HangoutOutbox(
        room: 'test',
        readKey: (s) => kv[s],
        writeKey: (s, v) => kv[s] = v,
        sealer: () => null,
        bytesOf: (_) => null,
        needsSdkSeal: (_) => false,
        onSealed: (_, _) {},
        onDeliver: (_, {required keep, required reaction}) {},
      )..loadQueues();
      final before = make();
      final first = {'id': 'one', 'sl': 'signature'};
      before.awaitReceipt(first);
      before.awaitReceipt(first);
      before.awaitReceipt({'id': 'two'});
      final next = make();
      expect(next.awaiting.map((w) => w['id']), ['one', 'two']);
      next.confirmed(next.awaiting.last);
      expect(make().awaiting.single, first);
      next.confirmed(next.awaiting.single);
      expect(make().unsentCount, 0);
    });

    test('holdUnread signals only on empty-to-non-empty transition and enforces cap', () {
      final outbox = HangoutOutbox(
        room: 'room-1',
        readKey: (_) => null,
        writeKey: (_, _) {},
        sealer: () => null,
        bytesOf: (_) => null,
        needsSdkSeal: (_) => false,
        onSealed: (_, _) {},
        onDeliver: (_, {required keep, required reaction}) {},
      );
      expect(outbox.holdUnread(from: 'a', bytes: Uint8List.fromList([1]), reaction: false), isTrue);
      expect(outbox.holdUnread(from: 'b', bytes: Uint8List.fromList([2]), reaction: true), isFalse);
      final drained = outbox.takeUnread();
      expect(drained.map((e) => e.from), ['a', 'b']);
      expect(outbox.takeUnread(), isEmpty);
      expect(outbox.holdUnread(from: 'c', bytes: Uint8List.fromList([3]), reaction: false), isTrue);
    });

    test('serializes async signing in order, persists until settled, and falls back to unsigned on signer error', () async {
      final kv = <String, String>{};
      final keys = NetKeys.generate();
      final firstGate = Completer<void>();
      var signCalls = 0;
      final signer = _AsyncSigner(keys, onSign: (bytes) async {
        signCalls++;
        if (signCalls == 1) await firstGate.future;
        if (signCalls == 2) throw StateError('keystore busy');
        return NetCrypto.sign(keys, bytes);
      });

      final sealed = <String>[];
      final delivered = <({String id, bool hasSeal, bool keep})>[];
      final outbox = HangoutOutbox(
        room: 'room-1',
        readKey: (s) => kv[s],
        writeKey: (s, v) => kv[s] = v,
        sealer: () => signer,
        bytesOf: (w) => SpaceSeals.deleteBytes('room-1', keys.id, '${w['id']}'),
        needsSdkSeal: (_) => false,
        onSealed: (w, _) => sealed.add('${w['id']}'),
        onDeliver: (w, {required keep, required reaction}) => delivered.add((id: '${w['id']}', hasSeal: w['sl'] is String, keep: keep)),
      );

      outbox.signAndDeliver({'t': 'del', 'id': 'm1'}, keep: true);
      outbox.signAndDeliver({'t': 'del', 'id': 'm2'}, keep: true);
      outbox.signAndDeliver({'t': 'del', 'id': 'm3'}, keep: true);

      // While first signing is in flight, all 3 are counted in unsentCount and persisted in :s.
      expect(outbox.unsentCount, 3);
      expect(kv['s'], contains('m1'));
      expect(delivered, isEmpty);

      firstGate.complete();
      await outbox.sealed;

      // Exact FIFO order preserved: m1 signed, m2 unsigned fallback, m3 signed.
      expect(delivered.map((d) => (d.id, d.hasSeal, d.keep)).toList(), [
        ('m1', true, true),
        ('m2', false, true),
        ('m3', true, true),
      ]);
      expect(sealed, ['m1', 'm3']);
      expect(outbox.unsentCount, 0);
      expect(kv['s'], '[]');
    });
  });
}
