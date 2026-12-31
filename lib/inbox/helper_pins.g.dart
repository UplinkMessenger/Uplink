// Written by tool/release/release-helpers.mjs: the helpers a computer fetches, each held to its SHA-256. Do not edit by hand.
//
// A key is `<platform>/<name>` (lib/inbox/helper_store.dart, HelperStore.here): 'mac-arm64/signal'. Empty until the
// helpers are first published apart from the app: with no pin for a helper, the app looks for it beside itself, as it
// always did.
import 'helper_store.dart' show HelperPin;

const Map<String, HelperPin> helperPins = {
  'linux-x64/discord': HelperPin(file: 'discord-sidecar', version: '01c760a3c467', sha256: '24f4bbecbf03cff1d55fdf49943a00ed95a13fa6b9ea04a10cdd1efeed119e02', bytes: 23584930),
  'linux-x64/gm': HelperPin(file: 'gmsidecar', version: 'b2e6a6cb3882', sha256: 'c75415f8b9c8ba23288b388b4e3ba939f3bc05c0791100cf24b03deee57f5411', bytes: 9621666),
  'linux-x64/instagram': HelperPin(file: 'instagram-sidecar', version: '4edbb055bcbb', sha256: 'c3dd393708a5f04380577c21b677a279d873b079f4d46c58b8336a89269a4922', bytes: 17346722),
  'linux-x64/messenger': HelperPin(file: 'messenger-sidecar', version: '19dd81bc7530', sha256: 'b87ae5ccc858186b39490748738ba3e6f02f9919419937a335aa1c8ce3bb6b8c', bytes: 27455650),
  'linux-x64/slack': HelperPin(file: 'slack-sidecar', version: '44a3b9ab546a', sha256: '74afa93192b4cd2a00404e5cfef859fbd8111eef97b2f5713d44100f2119bb2d', bytes: 8118434),
  'linux-x64/twitter': HelperPin(file: 'twitter-sidecar', version: '4ada57cdbb60', sha256: 'd85297ba54b98aac50b20378919bcd12288396cc343484ae272c7f9d2992fdb6', bytes: 14913698),
  'mac-arm64/discord': HelperPin(file: 'discord-sidecar', version: '01c760a3c467', sha256: 'aad374ee6f1edf41817d66e0c83f616106d9a794809b04b1739a518d9d1b9e9f', bytes: 22612720),
  'mac-arm64/gm': HelperPin(file: 'gmsidecar', version: '7ba3900d35eb', sha256: '3cfabd7fbc1f52b4fe17861c112125b56ab226aacd170874d6465af1364d6df0', bytes: 9063152),
  'mac-arm64/instagram': HelperPin(file: 'instagram-sidecar', version: '4edbb055bcbb', sha256: 'a6b74a2f7d3efc30d0bb59d2fc30a9cd1729715d3f7a2d5833928238d151be5b', bytes: 16691440),
  'mac-arm64/matrix': HelperPin(file: 'matrix-sidecar', version: '4f23f153fabb', sha256: '4e528cd605b7f3e64c89562e89651c2ccea452a5e6bfb9adbcb8c504c195cc81', bytes: 12483120),
  'mac-arm64/messenger': HelperPin(file: 'messenger-sidecar', version: '19dd81bc7530', sha256: 'bd406885e9af4077b1ce83f7c90d470fe799f9ef39cfb25b6d4f8c4e1a29e525', bytes: 26602064),
  'mac-arm64/signal': HelperPin(file: 'signal-sidecar', version: '6c6123d3d159', sha256: 'c9639a9866b54a31060dcec6b791ef0294eacb6f3cec623d07794d4b83290820', bytes: 50807680),
  'mac-arm64/slack': HelperPin(file: 'slack-sidecar', version: '44a3b9ab546a', sha256: '68d113aae513126d9a0903d6649c366dfabb986da6cd06f69aa9ab8a434eadcd', bytes: 7676592),
  'mac-arm64/tdjson': HelperPin(file: 'libtdjson.dylib', version: 'e72ba7831f64', sha256: '6f42adf678ab0cb2904d5b3dea0eb4702a3a244db5c1d4fbc976c90e11b44cd0', bytes: 29223440),
  'mac-arm64/twitter': HelperPin(file: 'twitter-sidecar', version: '4ada57cdbb60', sha256: '4b568225328c37dfff738bf426c51ee06a0ff9ff9fc9a3fc4fdf1669a7b0553c', bytes: 14128576),
  'mac-arm64/whatsapp': HelperPin(file: 'whatsapp-sidecar', version: 'c4962d2ef730', sha256: '085d81385772643d6a214ed1ca0f6bd4236531143cb51bd94c01f99151aa4986', bytes: 15317296),
  'mac-x64/discord': HelperPin(file: 'discord-sidecar', version: '01c760a3c467', sha256: '59cb541963317637b7d616c170456d65964ae26242f88960039bf2d2045bb527', bytes: 24471120),
  'mac-x64/gm': HelperPin(file: 'gmsidecar', version: '7ba3900d35eb', sha256: '9f6087c8a00b34e82ea01d64370925d9c7be8eb0c6555b3aa65974cdad497e97', bytes: 9785296),
  'mac-x64/slack': HelperPin(file: 'slack-sidecar', version: '44a3b9ab546a', sha256: '6ce7dd44b0e7368afb3bac43efc59ff384919cbb919a6ca764bcfd04ad78f1cb', bytes: 8378224),
  'windows-x64/discord': HelperPin(file: 'discord-sidecar.exe', version: '01c760a3c467', sha256: '8f25a47663e04c7a5c9aa7e5a56243e985011b762c4f67b93767ae53a6b325be', bytes: 24168752),
  'windows-x64/gm': HelperPin(file: 'gmsidecar.exe', version: '7ba3900d35eb', sha256: '7b756d0dcb9a62de48d19656882d352b86b3ce36df3f4bca4f76432864aee523', bytes: 9820464),
  'windows-x64/instagram': HelperPin(file: 'instagram-sidecar.exe', version: '4edbb055bcbb', sha256: 'b87a4a068b91ff1a4da44577b3131418b830ec8bd2fc5149f5d4ef5ca558cc96', bytes: 17729840),
  'windows-x64/messenger': HelperPin(file: 'messenger-sidecar.exe', version: '19dd81bc7530', sha256: 'f57ce2c643292e44846f8349d460ebe8e623f1d4e3fe00ce9da39e25d98928e3', bytes: 27828016),
  'windows-x64/slack': HelperPin(file: 'slack-sidecar.exe', version: '44a3b9ab546a', sha256: '9223dbef5b9e46330786f67f38f6bb4c3571d54fc8d731099005c08d5512dd2b', bytes: 8440624),
  'windows-x64/twitter': HelperPin(file: 'twitter-sidecar.exe', version: '4ada57cdbb60', sha256: '270a820a828a7d1c9464c67594696f5fc2e9a8b799f2ca70b4c8547eda1de4ab', bytes: 15300912),
};
