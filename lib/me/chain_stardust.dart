/// What the relay says of this account's Stardust where the chain alone says who has what
/// (native/core/src/money/stardust/relay.rs).
library;

import 'package:uplink_core/uplink_core.dart' show OnChain;

typedef ChainStardust = OnChain;

extension ChainStardustHeld on ChainStardust {
  /// What was earned and is held for a time, and when the first of it comes.
  int get heldN => held.fold(0, (all, it) => all + it.count);
  DateTime? get heldUntil => held.isEmpty ? null : DateTime.fromMillisecondsSinceEpoch(held.map((it) => it.until).reduce((a, b) => a < b ? a : b));
}
