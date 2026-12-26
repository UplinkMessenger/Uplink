import 'package:uplink_core/uplink_core.dart';

/// The address of a relay in someone's app (native/core/src/relays/address.rs; docs/network/open-network.md, sections 1 and
/// 5): `ghost-relay://<relay name>?n=<node id>&via=<the public relay it stays linked to>`. The app it runs in dials it in
/// memory, anyone else over Direct by `n`.
class GhostRelayAddress {
  const GhostRelayAddress({required this.relay, this.node, this.via});

  /// The relay's name: 32 hex digits.
  final String relay;

  /// The device it runs on, on the direct network (64 hex digits). Null where the address says none (a home record's, or one
  /// for the app it runs in).
  final String? node;

  /// The public relay it stays linked to; null where it names none.
  final String? via;

  /// What [text] names, where it is such an address; null for anything else.
  static GhostRelayAddress? parse(String text) => switch (relayHosted(text)) {
    final it? => GhostRelayAddress(relay: it.relay, node: it.node, via: it.via),
    null => null,
  };

  @override
  String toString() => relayWritten((relay: relay, node: node, via: via));
}

/// Said where a hosted relay's address named one relay and another answered.
const wrongRelayWords = 'Another relay answered there, not the one this address names.';
