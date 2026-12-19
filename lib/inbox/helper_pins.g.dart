// Written by tool/release-helpers.mjs: the helpers a computer fetches, each held to its SHA-256. Do not edit by hand.
//
// A key is `<platform>/<name>` (lib/inbox/helper_store.dart, HelperStore.here): 'mac-arm64/signal'. Empty until the
// helpers are first published apart from the app: with no pin for a helper, the app looks for it beside itself, as it
// always did.
import 'helper_store.dart' show HelperPin;

const Map<String, HelperPin> helperPins = {
  'linux-x64/discord': HelperPin(file: 'discord-sidecar', version: 'dbf590cbdcde', sha256: '1130aeb84733089096a7af49803c7edb56a70f20fd1cb69bcb242a44ee91c139', bytes: 19108002),
  'linux-x64/gm': HelperPin(file: 'gmsidecar', version: '90c0e520a570', sha256: 'd815997a5a9c0d1ad9fd007a8caf4b22b16551c2904834c60530aa73ed630182', bytes: 9490594),
  'linux-x64/instagram': HelperPin(file: 'instagram-sidecar', version: '68202947b0fb', sha256: 'b70297d5ea83c7133999957cfabb388ff6d329ea2a3ab4684fc8eb549ad74936', bytes: 16486562),
  'linux-x64/messenger': HelperPin(file: 'messenger-sidecar', version: '60dfb0ecd40c', sha256: '57c87a0915f1fde5f5584c5240f96afb070a9cca9582bd755aba8560f64f0055', bytes: 26427554),
  'linux-x64/slack': HelperPin(file: 'slack-sidecar', version: 'b82835b830e4', sha256: '62dd0243e0fe50beadda554c257f7809d2d9dde485d82bea7fd1e09b078d925b', bytes: 8102050),
  'linux-x64/twitter': HelperPin(file: 'twitter-sidecar', version: 'd76b2e14a5d8', sha256: '318fda821ac6f8839d9ee277af03ac6e14fe2068397b53ba570dd685fc15e120', bytes: 14409890),
  'mac-arm64/discord': HelperPin(file: 'discord-sidecar', version: 'dbf590cbdcde', sha256: 'd24609b8d4b9446ec7f3cc3a7be5241f35ad20f367b792ebe68c64b1c97194c5', bytes: 18186368),
  'mac-arm64/gm': HelperPin(file: 'gmsidecar', version: '90c0e520a570', sha256: '2d299a5fe916c4ca13f998d831e938fdab48b57b8b8d6e556640ad5f10549c6f', bytes: 9063152),
  'mac-arm64/instagram': HelperPin(file: 'instagram-sidecar', version: '68202947b0fb', sha256: 'aa39dabedc3da46c36874f84a4c34ca96897995a999801cbb1f924da577eba84', bytes: 15893856),
  'mac-arm64/matrix': HelperPin(file: 'matrix-sidecar', version: 'c13ccee2d09e', sha256: '8e0336b721a7e922b63cc7fc647d7074a9014cab27f85c852d29d07767b7c308', bytes: 12482768),
  'mac-arm64/messenger': HelperPin(file: 'messenger-sidecar', version: '60dfb0ecd40c', sha256: '1c5a612da17e5c436f7c5201a984952b286881780f5a496500a6c1665b384c09', bytes: 25622368),
  'mac-arm64/signal': HelperPin(file: 'signal-sidecar', version: 'c676b5ffe612', sha256: '174173095e326cd8e6c0890ed0b540f0fbbd7895353694fe8a02b79cff4a0b87', bytes: 50791232),
  'mac-arm64/slack': HelperPin(file: 'slack-sidecar', version: 'b82835b830e4', sha256: '92ec6140a285c5ebed7de030ad25f880519d891315fd24a6cbc9c7adbcf8fc11', bytes: 7659936),
  'mac-arm64/tdjson': HelperPin(file: 'libtdjson.dylib', version: 'e0afeefdfa05', sha256: '2f804a5169613bbe1025194a76ea06a58d88f82ac25ff6f96cc27262d07928f3', bytes: 29223440),
  'mac-arm64/twitter': HelperPin(file: 'twitter-sidecar', version: 'd76b2e14a5d8', sha256: '8022fab2c72eb1feae03c09035d00ca933012b4c0ac3894c90f9a3a0dea88011', bytes: 13655616),
  'mac-arm64/whatsapp': HelperPin(file: 'whatsapp-sidecar', version: '85c39a14021c', sha256: '164731e4558388d224b538c193882c92256ca4a4eaf011b99cee51a64fbe0185', bytes: 15300880),
  'mac-x64/discord': HelperPin(file: 'discord-sidecar', version: 'dbf590cbdcde', sha256: 'f65809cc64d31edde2face1838f576ceb2766ae2eb52b415fd6ff9bad8150bde', bytes: 19725872),
  'mac-x64/gm': HelperPin(file: 'gmsidecar', version: '90c0e520a570', sha256: '8c31c6a8ad220fe0dfd56bf529ba73ce79b6ef3da010524bef64869a04125a33', bytes: 9785296),
  'mac-x64/slack': HelperPin(file: 'slack-sidecar', version: 'b82835b830e4', sha256: '77dff4691003594ffe5330bbf3dd670b2b5f7508ec30ff05789a8fac66d2a888', bytes: 8357344),
  'windows-x64/discord': HelperPin(file: 'discord-sidecar.exe', version: 'dbf590cbdcde', sha256: '341cd56e20ac365b172a17ef17cbf61e0eaca6def605fc57e3966b0c29985465', bytes: 19514672),
  'windows-x64/gm': HelperPin(file: 'gmsidecar.exe', version: '90c0e520a570', sha256: 'a4a97599ffa9ae74e02753fe7d892ae0b2840b26cfbdf3d5591b00ff66df73a7', bytes: 9820464),
  'windows-x64/instagram': HelperPin(file: 'instagram-sidecar.exe', version: '68202947b0fb', sha256: '3932e89aaf60975bf46451881110e4e926b071a9354e0fd646dc5de0e3b5d0f1', bytes: 16851248),
  'windows-x64/messenger': HelperPin(file: 'messenger-sidecar.exe', version: '60dfb0ecd40c', sha256: '46f1ac8c250c285b8cda296e9d4d480536919c489676317df1aa09965122411d', bytes: 26774832),
  'windows-x64/slack': HelperPin(file: 'slack-sidecar.exe', version: 'b82835b830e4', sha256: 'ce25846f51673d42f9d24b9ec320c7f048bdeb7d75918b6ff8b6527264557e1a', bytes: 8421680),
  'windows-x64/twitter': HelperPin(file: 'twitter-sidecar.exe', version: 'd76b2e14a5d8', sha256: '80305b3503c62cb2f64be212232d149c7ff2cf7a064ecd6ca536089f3f87260f', bytes: 14774576),
};
