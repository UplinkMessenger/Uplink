// Written by tool/release-helpers.mjs: the helpers a computer fetches, each held to its SHA-256. Do not edit by hand.
//
// A key is `<platform>/<name>` (lib/inbox/helper_store.dart, HelperStore.here): 'mac-arm64/signal'. Empty until the
// helpers are first published apart from the app: with no pin for a helper, the app looks for it beside itself, as it
// always did.
import 'helper_store.dart' show HelperPin;

const Map<String, HelperPin> helperPins = {
  'linux-x64/discord': HelperPin(file: 'discord-sidecar', version: '2e91f83d997c', sha256: '1003d5af9308ea50520c0e2c2afa043a59288a5c2be9b7810ee7e80262e8f791', bytes: 19058850),
  'linux-x64/gm': HelperPin(file: 'gmsidecar', version: '90c0e520a570', sha256: 'd815997a5a9c0d1ad9fd007a8caf4b22b16551c2904834c60530aa73ed630182', bytes: 9490594),
  'linux-x64/instagram': HelperPin(file: 'instagram-sidecar', version: '68202947b0fb', sha256: 'b70297d5ea83c7133999957cfabb388ff6d329ea2a3ab4684fc8eb549ad74936', bytes: 16486562),
  'linux-x64/messenger': HelperPin(file: 'messenger-sidecar', version: '60dfb0ecd40c', sha256: '57c87a0915f1fde5f5584c5240f96afb070a9cca9582bd755aba8560f64f0055', bytes: 26427554),
  'linux-x64/slack': HelperPin(file: 'slack-sidecar', version: '153f173f1794', sha256: '9091e1f92d01aaa380f84a3166beb16d529a81c07f57765cbdd85f9c46adff64', bytes: 8056994),
  'linux-x64/twitter': HelperPin(file: 'twitter-sidecar', version: 'd76b2e14a5d8', sha256: '318fda821ac6f8839d9ee277af03ac6e14fe2068397b53ba570dd685fc15e120', bytes: 14409890),
  'mac-arm64/discord': HelperPin(file: 'discord-sidecar', version: '2e91f83d997c', sha256: '1685310009e485af5b230ba93aaff031676b5af032a8805c147d73a30eb10279', bytes: 18134720),
  'mac-arm64/gm': HelperPin(file: 'gmsidecar', version: '90c0e520a570', sha256: '2d299a5fe916c4ca13f998d831e938fdab48b57b8b8d6e556640ad5f10549c6f', bytes: 9063152),
  'mac-arm64/instagram': HelperPin(file: 'instagram-sidecar', version: '68202947b0fb', sha256: 'aa39dabedc3da46c36874f84a4c34ca96897995a999801cbb1f924da577eba84', bytes: 15893856),
  'mac-arm64/matrix': HelperPin(file: 'matrix-sidecar', version: 'c13ccee2d09e', sha256: '8e0336b721a7e922b63cc7fc647d7074a9014cab27f85c852d29d07767b7c308', bytes: 12482768),
  'mac-arm64/messenger': HelperPin(file: 'messenger-sidecar', version: '60dfb0ecd40c', sha256: '1c5a612da17e5c436f7c5201a984952b286881780f5a496500a6c1665b384c09', bytes: 25622368),
  'mac-arm64/signal': HelperPin(file: 'signal-sidecar', version: '2d5e0a60358a', sha256: 'ce5cdfc30fb46ae92c615bf8bb42a7addadd5be396790c9ba4157b5e9bc2f06f', bytes: 50791232),
  'mac-arm64/slack': HelperPin(file: 'slack-sidecar', version: '153f173f1794', sha256: 'd7f7ee21d9d78dec29b1d72e43f67f5e15ab4aa7cda4e0251eda3168d46bf2d0', bytes: 7626592),
  'mac-arm64/tdjson': HelperPin(file: 'libtdjson.dylib', version: 'e0afeefdfa05', sha256: '2f804a5169613bbe1025194a76ea06a58d88f82ac25ff6f96cc27262d07928f3', bytes: 29223440),
  'mac-arm64/twitter': HelperPin(file: 'twitter-sidecar', version: 'd76b2e14a5d8', sha256: '8022fab2c72eb1feae03c09035d00ca933012b4c0ac3894c90f9a3a0dea88011', bytes: 13655616),
  'mac-arm64/whatsapp': HelperPin(file: 'whatsapp-sidecar', version: 'ac8745abb567', sha256: '1fd9017a06a91dcfae27fb1a2c01932a736a428960eca714bf13f05a656cd640', bytes: 15300880),
  'mac-x64/gm': HelperPin(file: 'gmsidecar', version: '90c0e520a570', sha256: '8c31c6a8ad220fe0dfd56bf529ba73ce79b6ef3da010524bef64869a04125a33', bytes: 9785296),
  'windows-x64/discord': HelperPin(file: 'discord-sidecar.exe', version: '4ee533c1ae2a', sha256: '4d399fb05e4fb28e520395c28f2535dd95eb3eb0f20a8daa01972dc0bec40908', bytes: 19461936),
  'windows-x64/gm': HelperPin(file: 'gmsidecar.exe', version: '90c0e520a570', sha256: 'a4a97599ffa9ae74e02753fe7d892ae0b2840b26cfbdf3d5591b00ff66df73a7', bytes: 9820464),
  'windows-x64/instagram': HelperPin(file: 'instagram-sidecar.exe', version: 'd9fb6c885f2a', sha256: '5d8250aabbdf99ee392fbadf11c5682c1b162769aff49a8b2d44237c426077ff', bytes: 16834864),
  'windows-x64/messenger': HelperPin(file: 'messenger-sidecar.exe', version: '2f20452c0b74', sha256: '241be634b8343f3b8033ba747a26c6ad74168d5606ceeb3d739438fcf750a970', bytes: 26765616),
  'windows-x64/slack': HelperPin(file: 'slack-sidecar.exe', version: '5803ed210f80', sha256: '0f5e2f734326804c59e447183b3a09581d6b7a24eac6c68b80be805c2feee033', bytes: 8375600),
  'windows-x64/twitter': HelperPin(file: 'twitter-sidecar.exe', version: '442891082eb3', sha256: 'de726a8740218301ad2aff75f554183368d35c9b8aab51aa81fbe0f51ec8487f', bytes: 14761776),
};
