/// What the relay says of this account's Stardust where the chain alone says who has what
/// (native/core/src/money/stardust/relay.rs).
library;

import 'package:uplink_core/uplink_core.dart' show OnChain;

typedef ChainStardust = OnChain;

extension ChainStardustHeld on ChainStardust {
  /// What was earned and is held for a time, and when the first of it comes.
  DateTime? get heldUntil => switch (firstMint) {
    final at? => DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
    null => null,
  };
}
