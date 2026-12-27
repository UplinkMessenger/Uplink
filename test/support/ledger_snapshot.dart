import 'package:flutter_test/flutter_test.dart' show addTearDown;
import 'package:ghost_messaging/net/ledger.dart' show CoreLedger;

import 'release/ledger.dart' show Ledger;

/// Read what Rust actually wrote with the previous version's file reader.
Future<Ledger> ledgerSnapshot(CoreLedger current, String me, String friend) async {
  await current.flush();
  final saved = Ledger(store: current.store, me: me, device: current.device, isFriend: (id) => id == friend);
  addTearDown(saved.dispose);
  await saved.load();
  return saved;
}
