/// In a browser the page may speak only to the names its policy allows (tool/release/deploy-site.mjs), so the official relays
/// are not asked from it (official_relays.dart).
library;

import 'official_relays.dart';

Future<List<({int ms, Map<String, Object?>? mesh})?>> askRelays(List<OfficialRelay> relays, {OfficialRelay? current, void Function(int, RelayAnswer?)? onAnswer}) async => [for (final _ in relays) null];
