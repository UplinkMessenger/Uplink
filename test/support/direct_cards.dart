import 'dart:convert';

import 'package:ghost_messaging/net/p2p/card.dart';
import 'package:ghost_messaging/net/p2p/p2p.dart';

/// Inspect the device cards persisted by Direct on each side of the
/// integration test, including devices with no open link.
extension DirectCards on DirectNode {
  List<DeviceCard> devicesOf(String account) {
    final raw = keptForTest[P2p.cardsName];
    if (raw == null || raw.isEmpty) return const [];
    final rows = (jsonDecode(raw) as Map)[account] as List? ?? const [];
    final now = DateTime.now().millisecondsSinceEpoch;
    return [for (final row in rows) ?DeviceCard.fromJson((row as Map)['c'], now: now)];
  }
}
