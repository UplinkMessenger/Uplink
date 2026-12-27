import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/claude/claude_dm.dart';
import 'package:ghost_messaging/friends/buddies.dart' show Buddy;
import 'package:ghost_messaging/stardust/pay_to_dm.dart';
import 'package:ghost_messaging/stardust/stardust_bridge_api.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/packet.dart';

import '../../test/support/wallet_harness.dart' show MemoryVault;

({PayToDm pay, Future<void> Function() close}) prices(StardustBridgeApi api) {
  final seat = AppCore();
  final wallet = Wallet(seat: seat, vault: MemoryVault(), words: () async => null, write: (_, _) async => false);
  final stardust = StardustV2(wallet: wallet, api: api);
  return (
    pay: PayToDm(stardust: stardust),
    close: () async {
      stardust.dispose();
      await seat.end();
    },
  );
}

// The local relay is the only available route. Only kept task updates are sent.
class TaskPort implements ClaudeDmPort {
  TaskPort(this.deliver);
  final Future<bool> Function(Envelope) deliver;
  String kept = '';

  @override
  String read() => kept;
  @override
  void write(String json) => kept = json;
  @override
  int now() => DateTime.now().millisecondsSinceEpoch;
  @override
  Future<bool> send(String packetKind, Map<String, Object?> body, core.TaskWay way) {
    if (way != core.TaskWay.kept) throw StateError('Expected a kept task update');
    return deliver(Envelope(kind: packetKind, body: body));
  }
}

int? heldAmount(PayToDm pay, Buddy b) => pay.paidFor(b)?.count;
