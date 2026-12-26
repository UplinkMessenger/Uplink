/// In a browser the page may speak only to the names its policy allows (tool/release/deploy-site.mjs), so the official relays
/// are not asked from it (official_relays.dart).
library;

import 'official_relays.dart' show RelayAnswer;

Future<void> askRelays(List<Uri> urls, {required int current, required void Function(int, RelayAnswer?) onAnswer}) async {
  for (var i = 0; i < urls.length; i++) {
    onAnswer(i, null);
  }
}
