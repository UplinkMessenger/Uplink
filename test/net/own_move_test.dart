import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_relay/accounts.dart';
import 'package:ghost_relay/handles.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/hub_link.dart';
import 'package:ghost_messaging/net/move_statement.dart';
import 'package:ghost_messaging/net/moves.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/net/switchboard.dart';

import '../account/account_flow_test.dart' show Device, FakeTexts;

/// What the relay says of moves, and this device's own identity moved from another device (docs/security/compromise-recovery.md,
/// sections 4 and 7; stage 1, the read side: the relay says these once stage 2 is deployed).
void main() {
  late KeysSigner me, next, friend, friendNext;
  late AppCore core;
  setUp(() {
    me = KeysSigner(NetKeys.generate());
    next = KeysSigner(NetKeys.generate());
    friend = KeysSigner(NetKeys.generate());
    friendNext = KeysSigner(NetKeys.generate());
    core = AppCore();
    Moves.instance = Moves()..follow(core);
  });
  tearDown(() => Moves.instance = Moves());

  Future<void> startUntilRefused(HubCarrier hub) async {
    addTearDown(hub.stop);
    final down = Completer<void>();
    void changed() {
      if (hub.state.value == CarrierState.down && !down.isCompleted) down.complete();
    }
    hub.state.addListener(changed);
    try {
      await hub.start();
      await down.future;
    } finally {
      hub.state.removeListener(changed);
    }
  }

  test('a relay that refuses this identity as moved: the move is taken, and the hub isn\'t dialled again', () async {
    final move = (await MoveStatement.make(me, next)).toJson();
    var dialled = 0;
    final hub = HubCarrier(
      core: core,
      url: 'wss://relay.test/hub',
      signer: me,
      retry: const Duration(milliseconds: 10),
      dial: (_) async {
        dialled++;
        return _Link([
          {'hello': 'ab' * 32},
          {'ok': false, 'err': 'moved', 'move': move},
        ]);
      },
    );
    await startUntilRefused(hub);
    // Observe several retry intervals after the refusal, however long sign-in took.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(Moves.instance.retired(me.id), isTrue);
    expect(Moves.instance.current(me.id), next.id);
    expect(hub.state.value, CarrierState.down);
    expect(hub.problem, contains('started over with new keys'));
    expect(dialled, 1, reason: 'every try would be refused the same');
  });

  test('a refusal that says moved with someone else\'s move is an ordinary refusal: nothing is taken', () async {
    final theirs = (await MoveStatement.make(friend, friendNext)).toJson();
    final hub = HubCarrier(
      core: core,
      url: 'wss://relay.test/hub',
      signer: me,
      retry: const Duration(seconds: 30),
      dial: (_) async => _Link([
        {'hello': 'ab' * 32},
        {'ok': false, 'err': 'moved', 'move': theirs},
      ]),
    );
    await startUntilRefused(hub);
    expect(Moves.instance.retired(friend.id), isFalse);
    expect(hub.problem, contains('refused'));
  });

  test('a friend\'s move said by the relay as this device writes to them is taken, and why it didn\'t go is said', () async {
    final move = (await MoveStatement.make(friend, friendNext)).toJson();
    final hub = HubCarrier(
      core: core,
      url: 'wss://relay.test/hub',
      signer: me,
      dial: (_) async => _Link([
        {'hello': 'ab' * 32},
        {'ok': true},
      ], onPacket: {'moved': friend.id, 'move': move}),
    );
    addTearDown(hub.stop);
    final up = Completer<void>();
    hub.state.addListener(() {
      if (hub.state.value == CarrierState.up && !up.isCompleted) up.complete();
    });
    final changed = Completer<void>();
    void moved() {
      if (!changed.isCompleted) changed.complete();
    }
    Moves.instance.addListener(moved);
    try {
      await hub.start();
      await up.future;
      unawaited(hub.send(Peer(id: friend.id), Uint8List(40)).then((_) {}, onError: (_) {}));
      await changed.future;
      await pumpEventQueue();
    } finally {
      Moves.instance.removeListener(moved);
    }
    expect(Moves.instance.current(friend.id), friendNext.id);
    expect(hub.refusedWhy[friend.id], 'they started over with new keys');
  });

  test('a device of an account that moved to new keys keeps everything: the relay says moved, and the move is taken', () async {
    final handles = Handles(texts: FakeTexts())..load();
    final accounts = Accounts(handles: handles);
    final phone = _MovedDevice(accounts, handles);
    await phone.claim('maya');
    final draft = phone.account.draft();
    await phone.account.create(draft, 'correct horse battery');
    expect(phone.account.signedIn, isTrue);
    // The account moved from another device: its list is gone, so this one isn't on it (stage 2's acct-hello).
    phone.moved = {'a': draft.address, 'to': 'ab' * 20, 'day': '2026-12-06', 'move': (await MoveStatement.make(KeysSigner(phone.keys), next)).toJson()};
    await phone.account.check();
    expect(phone.account.signedIn, isTrue, reason: 'very likely the person\'s own device, with history worth keeping');
    expect(phone.secrets, isNotEmpty);
    expect(phone.account.removedHere, isFalse);
    expect(Moves.instance.current(phone.keys.id), next.id);
  });

  test('once this identity has moved, nothing is sent from it; nor to an id that moved', () async {
    final board = Switchboard(core: core, me: me.id, peers: _NoPeers());
    final to = Peer(id: friend.id, key: friend.publicKey);
    await Moves.instance.take(await MoveStatement.make(friend, friendNext));
    expect((await board.send(to, Envelope(kind: 'm'))).tried, ['they started over with new keys']);
    await Moves.instance.take(await MoveStatement.make(me, next));
    final other = KeysSigner(NetKeys.generate());
    expect((await board.send(Peer(id: other.id, key: other.publicKey), Envelope(kind: 'm'))).tried, ['this account started over with new keys on another device']);
  });
}

class _Link implements HubLink {
  _Link(List<Map<String, Object?>> said, {this.onPacket}) {
    scheduleMicrotask(() async {
      for (final m in said) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        if (!_said.isClosed) _said.add(jsonEncode(m));
      }
    });
  }
  /// What the relay says as a packet for someone comes.
  final Map<String, Object?>? onPacket;
  final _said = StreamController<Object>();
  @override
  Stream<Object> get said => _said.stream;
  @override
  void say(Object message) {
    if (message is List<int> && onPacket != null) _said.add(jsonEncode(onPacket));
  }
  @override
  Future<void> close() async {
    if (!_said.isClosed) await _said.close();
  }
}

class _NoPeers implements PeerBook {
  @override
  Peer? byId(String id) => null;
  @override
  Iterable<Peer> get people => const [];
}

/// A device whose relay says its account moved, as stage 2's relay answers acct-hello for the old account.
class _MovedDevice extends Device {
  _MovedDevice(super.relayAccounts, super.handles);
  Map<String, Object?>? moved;
  @override
  Future<Map<String, dynamic>> ask(Map<String, Object?> what) async {
    if (moved != null && what['dir'] == 'acct-hello') return {'dir': 'acct-hello', 'a': what['a'], 'known': false, 'account': true, 'moved': moved};
    return super.ask(what);
  }
}
