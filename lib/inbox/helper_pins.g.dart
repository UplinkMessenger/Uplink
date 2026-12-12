// Written by tool/release-helpers.mjs: the helpers a computer fetches, each held to its SHA-256. Do not edit by hand.
//
// A key is `<platform>/<name>` (lib/inbox/helper_store.dart, HelperStore.here): 'mac-arm64/signal'. Empty until the
// helpers are first published apart from the app: with no pin for a helper, the app looks for it beside itself, as it
// always did.
import 'helper_store.dart' show HelperPin;

const Map<String, HelperPin> helperPins = {
  'mac-arm64/discord': HelperPin(file: 'discord-sidecar', version: 'd30b0f2b7356', sha256: '90e65556bbafabb5126c9b1dca207429b8389540ab53d04259d30ae0787d930c', bytes: 12556880),
  'mac-arm64/gm': HelperPin(file: 'gmsidecar', version: 'd30b0f2b7356', sha256: '2d299a5fe916c4ca13f998d831e938fdab48b57b8b8d6e556640ad5f10549c6f', bytes: 9063152),
  'mac-arm64/instagram': HelperPin(file: 'instagram-sidecar', version: 'd30b0f2b7356', sha256: 'e364b39455142e1ebe3f8ab1926f20d4846583e3ecd084a25a2dff1556ff42ca', bytes: 15876464),
  'mac-arm64/matrix': HelperPin(file: 'matrix-sidecar', version: 'd30b0f2b7356', sha256: 'de5a88ec77dc96dc3e37f9afb7fe714d8a14217ac36aee41500cc024d18f2a45', bytes: 12465664),
  'mac-arm64/messenger': HelperPin(file: 'messenger-sidecar', version: 'd30b0f2b7356', sha256: '157e6ddd0b55362bb564fea6373f19c08b0b507ce917df1aad2b6997e31b80ce', bytes: 25621952),
  'mac-arm64/signal': HelperPin(file: 'signal-sidecar', version: 'd30b0f2b7356', sha256: '56b78688dd4cd09457de4b34fc57f9e38d090ac6f1ad048b003ecc53a9acf601', bytes: 50758352),
  'mac-arm64/slack': HelperPin(file: 'slack-sidecar', version: 'd30b0f2b7356', sha256: '3da423654d9250cad97e0111f6e3cfb0256cc426602fd9c2ac08ea8b7bc0cd88', bytes: 7593360),
  'mac-arm64/tdjson': HelperPin(file: 'libtdjson.dylib', version: '672537d968c4', sha256: '2f804a5169613bbe1025194a76ea06a58d88f82ac25ff6f96cc27262d07928f3', bytes: 29223440),
  'mac-arm64/twitter': HelperPin(file: 'twitter-sidecar', version: 'd30b0f2b7356', sha256: '624f4304085c8cafd7fc58725336f87445340c7894d474dda4ba7638124d00c1', bytes: 13622128),
  'mac-arm64/whatsapp': HelperPin(file: 'whatsapp-sidecar', version: 'd30b0f2b7356', sha256: 'defbfff4add944634e297abcd9901d6e5df2ba3ddad997b3ffefc7332fcb79e1', bytes: 15300864),
  'mac-x64/gm': HelperPin(file: 'gmsidecar', version: 'd30b0f2b7356', sha256: '8c31c6a8ad220fe0dfd56bf529ba73ce79b6ef3da010524bef64869a04125a33', bytes: 9785296),
  'windows-x64/discord': HelperPin(file: 'discord-sidecar.exe', version: '672537d968c4', sha256: '3a2a1233affce086b0960a5c07b100aff13226321b0514c181e7d94d85a2dd7b', bytes: 13432112),
  'windows-x64/gm': HelperPin(file: 'gmsidecar.exe', version: '862fe71897d2', sha256: 'fcac2124935f2b899b404dc3280f196bda35b90d3232d76ec4a76b85a69fc9dc', bytes: 9525040),
  'windows-x64/instagram': HelperPin(file: 'instagram-sidecar.exe', version: '672537d968c4', sha256: 'a11d496f4e2aa9fa50643a44402b7717cbc1fd091aecd8b3feb839532f3f1f15', bytes: 16777008),
  'windows-x64/messenger': HelperPin(file: 'messenger-sidecar.exe', version: '672537d968c4', sha256: '969d12260a0d506434a3bbd3565dbd63cf9060f271792ca52bb5a4909460f895', bytes: 26669872),
  'windows-x64/slack': HelperPin(file: 'slack-sidecar.exe', version: '672537d968c4', sha256: '6b754aa14a5901a352e791b9d2dcff6cd2575ed199974926a2e54a0aa9c74dfc', bytes: 8281392),
  'windows-x64/twitter': HelperPin(file: 'twitter-sidecar.exe', version: '672537d968c4', sha256: '972a18cc3b3cca736b5d15721684c4ec8d271479c177e23688c38d19297a9c79', bytes: 14699824),
};
