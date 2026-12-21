// Written by tool/release/release-helpers.mjs: the helpers a computer fetches, each held to its SHA-256. Do not edit by hand.
//
// A key is `<platform>/<name>` (lib/inbox/helper_store.dart, HelperStore.here): 'mac-arm64/signal'. Empty until the
// helpers are first published apart from the app: with no pin for a helper, the app looks for it beside itself, as it
// always did.
import 'helper_store.dart' show HelperPin;

const Map<String, HelperPin> helperPins = {
  'linux-x64/discord': HelperPin(file: 'discord-sidecar', version: '5a38f49e18a3', sha256: '4e92aa30accbbeb9b372038657f083382a2a679372849e486be429acb761260a', bytes: 19116194),
  'linux-x64/gm': HelperPin(file: 'gmsidecar', version: '7ba3900d35eb', sha256: '1fe5d18cb42e3950c147af94408e483e45373f6dff9038a896f13b828cb120f4', bytes: 9490594),
  'linux-x64/instagram': HelperPin(file: 'instagram-sidecar', version: 'd7f35e3928a1', sha256: '618da80cd0c39ae6b815b790207ade979df1db41b23ce352ea1df4068f1085a3', bytes: 16486562),
  'linux-x64/messenger': HelperPin(file: 'messenger-sidecar', version: 'fe8fe386f859', sha256: '6a7917a41560ade88b9519f254081cfa81437b07f443fc8cdaeed4ff5e28b190', bytes: 26427554),
  'linux-x64/slack': HelperPin(file: 'slack-sidecar', version: '5063dd037ad8', sha256: '266146430fc15415fb78e2a6b68bb2a9a875d609bcca41136ff7a37cbe8a65cb', bytes: 8102050),
  'linux-x64/twitter': HelperPin(file: 'twitter-sidecar', version: 'fe78a6cae290', sha256: '5da2fc31722be12b2705abf2ad1759608e6bc4c69e5caafbe6cffd4a9f6b87b6', bytes: 14405794),
  'mac-arm64/discord': HelperPin(file: 'discord-sidecar', version: '5a38f49e18a3', sha256: 'f17e7016b5f526c8e829a6e236d81535d01852ee4cdca4e2452f6b25f07b3d7b', bytes: 18186480),
  'mac-arm64/gm': HelperPin(file: 'gmsidecar', version: '7ba3900d35eb', sha256: '3cfabd7fbc1f52b4fe17861c112125b56ab226aacd170874d6465af1364d6df0', bytes: 9063152),
  'mac-arm64/instagram': HelperPin(file: 'instagram-sidecar', version: 'd7f35e3928a1', sha256: 'f195345924cfa7f32a9e02921126a4851242532d4c03fb30323a2a3f45cfa327', bytes: 15893936),
  'mac-arm64/matrix': HelperPin(file: 'matrix-sidecar', version: '29eb0171e061', sha256: 'a39e300d35a1240d93beb09c6bd6ea97988bd48c8e1d198ba7271fe32a8e68e7', bytes: 12482768),
  'mac-arm64/messenger': HelperPin(file: 'messenger-sidecar', version: 'fe8fe386f859', sha256: 'aa48517ea8e5508cda4644bd1b6c574030443e83b609bc058c3edf4249f89fa7', bytes: 25622368),
  'mac-arm64/signal': HelperPin(file: 'signal-sidecar', version: 'd9325ba1a452', sha256: '98421b5f01645feb21d5a5757888ff16174d0cd5023696179090fb2fbfd23423', bytes: 50807648),
  'mac-arm64/slack': HelperPin(file: 'slack-sidecar', version: '5063dd037ad8', sha256: 'd02db1b5926f07fb98df9524416aa5be330fff33488dfa3794e4916641acec16', bytes: 7660032),
  'mac-arm64/tdjson': HelperPin(file: 'libtdjson.dylib', version: 'e72ba7831f64', sha256: '6f42adf678ab0cb2904d5b3dea0eb4702a3a244db5c1d4fbc976c90e11b44cd0', bytes: 29223440),
  'mac-arm64/twitter': HelperPin(file: 'twitter-sidecar', version: 'fe78a6cae290', sha256: '28cc79391bb31b179fcf44947a3efc3faf39c2024566bcaf8c65dfe4362b011d', bytes: 13655680),
  'mac-arm64/whatsapp': HelperPin(file: 'whatsapp-sidecar', version: '6381cf8f1871', sha256: '544844f96abeba95bdeb0ee88fa7ab5b0ce94eb8ba6b4c88d5ea3811f062a16f', bytes: 15300880),
  'mac-x64/discord': HelperPin(file: 'discord-sidecar', version: '5a38f49e18a3', sha256: '9a67ae6ee7202291a60b5761cd03c69b1d0e77b0646ce81a963cdd95cc648dd8', bytes: 19734240),
  'mac-x64/gm': HelperPin(file: 'gmsidecar', version: '7ba3900d35eb', sha256: '9f6087c8a00b34e82ea01d64370925d9c7be8eb0c6555b3aa65974cdad497e97', bytes: 9785296),
  'mac-x64/slack': HelperPin(file: 'slack-sidecar', version: '5063dd037ad8', sha256: 'af9d99603e5208401dba4589f96f81ce1f02f5bd0af6a905dd726a939e27eea2', bytes: 8361568),
  'windows-x64/discord': HelperPin(file: 'discord-sidecar.exe', version: '5a38f49e18a3', sha256: '6dea53ca04f69b93c276ca7d81e43c2a560f7146da998393729a2daa777efa9b', bytes: 19523888),
  'windows-x64/gm': HelperPin(file: 'gmsidecar.exe', version: '7ba3900d35eb', sha256: '7b756d0dcb9a62de48d19656882d352b86b3ce36df3f4bca4f76432864aee523', bytes: 9820464),
  'windows-x64/instagram': HelperPin(file: 'instagram-sidecar.exe', version: 'd7f35e3928a1', sha256: '31a01f2024356a60327b24b09e16d3c8ff3b3cccfb67c47ef2ab7928849ea088', bytes: 16856880),
  'windows-x64/messenger': HelperPin(file: 'messenger-sidecar.exe', version: 'fe8fe386f859', sha256: 'b7d43df7575bf2567e5755d6f1ebc4e2fc4c1e49abcfe12128c51a48806245d7', bytes: 26776368),
  'windows-x64/slack': HelperPin(file: 'slack-sidecar.exe', version: '5063dd037ad8', sha256: '0da3ad95ab54784568ea3e0edbb01cf029c2bd1009974ea9f1680941492dbccc', bytes: 8427312),
  'windows-x64/twitter': HelperPin(file: 'twitter-sidecar.exe', version: 'fe78a6cae290', sha256: '12963fcb3fac0bbfd8ce9d36adb1bd8521393521bd81b603b7a821ad9a5fec2b', bytes: 14780208),
};
