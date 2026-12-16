// Written by tool/release-helpers.mjs: the helpers a computer fetches, each held to its SHA-256. Do not edit by hand.
//
// A key is `<platform>/<name>` (lib/inbox/helper_store.dart, HelperStore.here): 'mac-arm64/signal'. Empty until the
// helpers are first published apart from the app: with no pin for a helper, the app looks for it beside itself, as it
// always did.
import 'helper_store.dart' show HelperPin;

const Map<String, HelperPin> helperPins = {
  'linux-x64/discord': HelperPin(file: 'discord-sidecar', version: '4ee533c1ae2a', sha256: 'ffec25d7970ad073936284456e7dc89c26649847bdb3342b5c99dab16aff5b83', bytes: 19054754),
  'linux-x64/gm': HelperPin(file: 'gmsidecar', version: '90c0e520a570', sha256: 'd815997a5a9c0d1ad9fd007a8caf4b22b16551c2904834c60530aa73ed630182', bytes: 9490594),
  'linux-x64/instagram': HelperPin(file: 'instagram-sidecar', version: 'd9fb6c885f2a', sha256: 'e038ff3411f25cb27db05e2daee73d3fbe9dd64c8c5f29148fa7b11ded3b79c8', bytes: 16470178),
  'linux-x64/messenger': HelperPin(file: 'messenger-sidecar', version: '2f20452c0b74', sha256: '755f2f3a99e20202cfc45bb047e25ecb100576ddbe1e07d983d8fb6bf88e0fb5', bytes: 26419362),
  'linux-x64/slack': HelperPin(file: 'slack-sidecar', version: '5803ed210f80', sha256: '4ee16bbb3eafa8c7b95c4e69a7cd8b3a0ceea4be3f61138e5ced002a3ecd9dc2', bytes: 8052898),
  'linux-x64/twitter': HelperPin(file: 'twitter-sidecar', version: '442891082eb3', sha256: '3b527af6acc195a471b0e06bcf102e20cfb99254e3ca3a392df39d50bc1bb2a3', bytes: 14397602),
  'mac-arm64/discord': HelperPin(file: 'discord-sidecar', version: '4ee533c1ae2a', sha256: '94b8229dffa6087647e6f2a4f322f643fb0575fc7e3c59f2dd490d1db35234e5', bytes: 18134720),
  'mac-arm64/gm': HelperPin(file: 'gmsidecar', version: '90c0e520a570', sha256: '2d299a5fe916c4ca13f998d831e938fdab48b57b8b8d6e556640ad5f10549c6f', bytes: 9063152),
  'mac-arm64/instagram': HelperPin(file: 'instagram-sidecar', version: 'd9fb6c885f2a', sha256: 'e364b39455142e1ebe3f8ab1926f20d4846583e3ecd084a25a2dff1556ff42ca', bytes: 15876464),
  'mac-arm64/matrix': HelperPin(file: 'matrix-sidecar', version: '6d8c78617137', sha256: 'de5a88ec77dc96dc3e37f9afb7fe714d8a14217ac36aee41500cc024d18f2a45', bytes: 12465664),
  'mac-arm64/messenger': HelperPin(file: 'messenger-sidecar', version: '2f20452c0b74', sha256: '157e6ddd0b55362bb564fea6373f19c08b0b507ce917df1aad2b6997e31b80ce', bytes: 25621952),
  'mac-arm64/signal': HelperPin(file: 'signal-sidecar', version: '066b7ec70c3d', sha256: '56b78688dd4cd09457de4b34fc57f9e38d090ac6f1ad048b003ecc53a9acf601', bytes: 50758352),
  'mac-arm64/slack': HelperPin(file: 'slack-sidecar', version: '5803ed210f80', sha256: 'ab3ee3db43da2c1b1a17197f939d4e7f427f7fb5e8b26774fcbec08a03644c5e', bytes: 7626560),
  'mac-arm64/tdjson': HelperPin(file: 'libtdjson.dylib', version: 'e0afeefdfa05', sha256: '2f804a5169613bbe1025194a76ea06a58d88f82ac25ff6f96cc27262d07928f3', bytes: 29223440),
  'mac-arm64/twitter': HelperPin(file: 'twitter-sidecar', version: '442891082eb3', sha256: '624f4304085c8cafd7fc58725336f87445340c7894d474dda4ba7638124d00c1', bytes: 13622128),
  'mac-arm64/whatsapp': HelperPin(file: 'whatsapp-sidecar', version: '7184c3d19cdc', sha256: 'defbfff4add944634e297abcd9901d6e5df2ba3ddad997b3ffefc7332fcb79e1', bytes: 15300864),
  'mac-x64/gm': HelperPin(file: 'gmsidecar', version: '90c0e520a570', sha256: '8c31c6a8ad220fe0dfd56bf529ba73ce79b6ef3da010524bef64869a04125a33', bytes: 9785296),
  'windows-x64/discord': HelperPin(file: 'discord-sidecar.exe', version: '4ee533c1ae2a', sha256: '4d399fb05e4fb28e520395c28f2535dd95eb3eb0f20a8daa01972dc0bec40908', bytes: 19461936),
  'windows-x64/gm': HelperPin(file: 'gmsidecar.exe', version: '90c0e520a570', sha256: 'a4a97599ffa9ae74e02753fe7d892ae0b2840b26cfbdf3d5591b00ff66df73a7', bytes: 9820464),
  'windows-x64/instagram': HelperPin(file: 'instagram-sidecar.exe', version: 'd9fb6c885f2a', sha256: '5d8250aabbdf99ee392fbadf11c5682c1b162769aff49a8b2d44237c426077ff', bytes: 16834864),
  'windows-x64/messenger': HelperPin(file: 'messenger-sidecar.exe', version: '2f20452c0b74', sha256: '241be634b8343f3b8033ba747a26c6ad74168d5606ceeb3d739438fcf750a970', bytes: 26765616),
  'windows-x64/slack': HelperPin(file: 'slack-sidecar.exe', version: '5803ed210f80', sha256: '0f5e2f734326804c59e447183b3a09581d6b7a24eac6c68b80be805c2feee033', bytes: 8375600),
  'windows-x64/twitter': HelperPin(file: 'twitter-sidecar.exe', version: '442891082eb3', sha256: 'de726a8740218301ad2aff75f554183368d35c9b8aab51aa81fbe0f51ec8487f', bytes: 14761776),
};
