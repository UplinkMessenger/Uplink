import 'package:ghost_messaging/net/official_relays.dart';

/// Match opposite halves of the configured fleet. An odd fleet reuses one
/// partner rather than silently dropping the last relay.
List<(OfficialRelay, OfficialRelay)> relayPairs(String codes) {
  final only = codes.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toSet();
  final unknown = only.difference(officialRelays.map((r) => r.code).toSet());
  if (unknown.isNotEmpty) throw ArgumentError('Unknown relay codes: ${unknown.join(', ')}');
  final selected = officialRelays.where((r) => only.isEmpty || only.contains(r.code)).toList();
  if (selected.length < 2) throw ArgumentError('Select at least two different relays for A/B');
  final half = (selected.length + 1) ~/ 2;
  return [for (var i = 0; i < half; i++) (selected[i], selected[(i + half) % selected.length])];
}
