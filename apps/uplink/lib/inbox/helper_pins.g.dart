// Written by tool/release/release-helpers.mjs: the helpers a computer fetches, each held to its SHA-256. Do not edit by hand.
//
// A key is `<platform>/<name>` (lib/inbox/helper_store.dart, HelperStore.here): 'mac-arm64/signal'. Empty until the
// helpers are first published apart from the app: with no pin for a helper, the app looks for it beside itself, as it
// always did.
import 'helper_store.dart' show HelperPin;

const Map<String, HelperPin> helperPins = {
  'linux-x64/discord': HelperPin(file: 'discord-sidecar', version: '01c760a3c467', sha256: '24f4bbecbf03cff1d55fdf49943a00ed95a13fa6b9ea04a10cdd1efeed119e02', bytes: 23584930),
  'linux-x64/gm': HelperPin(file: 'gmsidecar', version: '7ba3900d35eb', sha256: '1fe5d18cb42e3950c147af94408e483e45373f6dff9038a896f13b828cb120f4', bytes: 9490594),
  'linux-x64/instagram': HelperPin(file: 'instagram-sidecar', version: '6601769b7034', sha256: '19f1e30c1f1439592001138cb478c836b2e16fb15a6d25bb207c867db3573ff2', bytes: 17236130),
  'linux-x64/messenger': HelperPin(file: 'messenger-sidecar', version: 'a9c35efb0ff7', sha256: 'a9e4f7b24ea81518c86e0d5b517c3fc0b9b3bcbb23a8f8224155f834a3b05417', bytes: 27447458),
  'linux-x64/slack': HelperPin(file: 'slack-sidecar', version: '44a3b9ab546a', sha256: '74afa93192b4cd2a00404e5cfef859fbd8111eef97b2f5713d44100f2119bb2d', bytes: 8118434),
  'linux-x64/twitter': HelperPin(file: 'twitter-sidecar', version: '4ada57cdbb60', sha256: 'd85297ba54b98aac50b20378919bcd12288396cc343484ae272c7f9d2992fdb6', bytes: 14913698),
  'mac-arm64/discord': HelperPin(file: 'discord-sidecar', version: '01c760a3c467', sha256: 'aad374ee6f1edf41817d66e0c83f616106d9a794809b04b1739a518d9d1b9e9f', bytes: 22612720),
  'mac-arm64/gm': HelperPin(file: 'gmsidecar', version: '7ba3900d35eb', sha256: '3cfabd7fbc1f52b4fe17861c112125b56ab226aacd170874d6465af1364d6df0', bytes: 9063152),
  'mac-arm64/instagram': HelperPin(file: 'instagram-sidecar', version: '6601769b7034', sha256: '684994ba076e2eb9c6e93afeafcda11fc3e537eeb8daad3061bea8245c9ddab2', bytes: 16607696),
  'mac-arm64/matrix': HelperPin(file: 'matrix-sidecar', version: '29eb0171e061', sha256: 'a39e300d35a1240d93beb09c6bd6ea97988bd48c8e1d198ba7271fe32a8e68e7', bytes: 12482768),
  'mac-arm64/messenger': HelperPin(file: 'messenger-sidecar', version: 'a9c35efb0ff7', sha256: 'c8ee199c4146310e81ba3713f69e0f3109f37a8701ed8086c11af4074afea2cb', bytes: 26585392),
  'mac-arm64/signal': HelperPin(file: 'signal-sidecar', version: 'd9325ba1a452', sha256: '98421b5f01645feb21d5a5757888ff16174d0cd5023696179090fb2fbfd23423', bytes: 50807648),
  'mac-arm64/slack': HelperPin(file: 'slack-sidecar', version: '44a3b9ab546a', sha256: '68d113aae513126d9a0903d6649c366dfabb986da6cd06f69aa9ab8a434eadcd', bytes: 7676592),
  'mac-arm64/tdjson': HelperPin(file: 'libtdjson.dylib', version: 'e72ba7831f64', sha256: '6f42adf678ab0cb2904d5b3dea0eb4702a3a244db5c1d4fbc976c90e11b44cd0', bytes: 29223440),
  'mac-arm64/twitter': HelperPin(file: 'twitter-sidecar', version: '4ada57cdbb60', sha256: '4b568225328c37dfff738bf426c51ee06a0ff9ff9fc9a3fc4fdf1669a7b0553c', bytes: 14128576),
  'mac-arm64/whatsapp': HelperPin(file: 'whatsapp-sidecar', version: '6381cf8f1871', sha256: '544844f96abeba95bdeb0ee88fa7ab5b0ce94eb8ba6b4c88d5ea3811f062a16f', bytes: 15300880),
  'mac-x64/discord': HelperPin(file: 'discord-sidecar', version: '01c760a3c467', sha256: '59cb541963317637b7d616c170456d65964ae26242f88960039bf2d2045bb527', bytes: 24471120),
  'mac-x64/gm': HelperPin(file: 'gmsidecar', version: '7ba3900d35eb', sha256: '9f6087c8a00b34e82ea01d64370925d9c7be8eb0c6555b3aa65974cdad497e97', bytes: 9785296),
  'mac-x64/slack': HelperPin(file: 'slack-sidecar', version: '44a3b9ab546a', sha256: '6ce7dd44b0e7368afb3bac43efc59ff384919cbb919a6ca764bcfd04ad78f1cb', bytes: 8378224),
  'windows-x64/discord': HelperPin(file: 'discord-sidecar.exe', version: '01c760a3c467', sha256: '8f25a47663e04c7a5c9aa7e5a56243e985011b762c4f67b93767ae53a6b325be', bytes: 24168752),
  'windows-x64/gm': HelperPin(file: 'gmsidecar.exe', version: '7ba3900d35eb', sha256: '7b756d0dcb9a62de48d19656882d352b86b3ce36df3f4bca4f76432864aee523', bytes: 9820464),
  'windows-x64/instagram': HelperPin(file: 'instagram-sidecar.exe', version: '6601769b7034', sha256: '3def429908d5c97b6ea17005f30be904ab987bb81c3094c1d5d601f6193c582e', bytes: 17617200),
  'windows-x64/messenger': HelperPin(file: 'messenger-sidecar.exe', version: 'a9c35efb0ff7', sha256: '98ec4b7c4e81a397844058ee23df9bb18c4b43811b9790aac9851121ab4925f9', bytes: 27817264),
  'windows-x64/slack': HelperPin(file: 'slack-sidecar.exe', version: '44a3b9ab546a', sha256: '9223dbef5b9e46330786f67f38f6bb4c3571d54fc8d731099005c08d5512dd2b', bytes: 8440624),
  'windows-x64/twitter': HelperPin(file: 'twitter-sidecar.exe', version: '4ada57cdbb60', sha256: '270a820a828a7d1c9464c67594696f5fc2e9a8b799f2ca70b4c8547eda1de4ab', bytes: 15300912),
};
