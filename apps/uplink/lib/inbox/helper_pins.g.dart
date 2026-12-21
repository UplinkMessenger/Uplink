// Written by tool/release/release-helpers.mjs: the helpers a computer fetches, each held to its SHA-256. Do not edit by hand.
//
// A key is `<platform>/<name>` (lib/inbox/helper_store.dart, HelperStore.here): 'mac-arm64/signal'. Empty until the
// helpers are first published apart from the app: with no pin for a helper, the app looks for it beside itself, as it
// always did.
import 'helper_store.dart' show HelperPin;

const Map<String, HelperPin> helperPins = {
  'linux-x64/discord': HelperPin(file: 'discord-sidecar', version: 'ade9425976eb', sha256: 'd1e7a4166eb32abb94a8deb4803c58abccccd39149a8805c854110d2455e7af3', bytes: 19116194),
  'linux-x64/gm': HelperPin(file: 'gmsidecar', version: '441e300fdab6', sha256: 'cc4abf69f36c383f4158141a31ed9e896733fcbe9493d7ea1a56e3abaffaaa1e', bytes: 9490594),
  'linux-x64/instagram': HelperPin(file: 'instagram-sidecar', version: 'eb7a38f8a7c3', sha256: '618da80cd0c39ae6b815b790207ade979df1db41b23ce352ea1df4068f1085a3', bytes: 16486562),
  'linux-x64/messenger': HelperPin(file: 'messenger-sidecar', version: '1ec15a8eaa8b', sha256: 'e250cbbe9d5a0140722aafb16a7ce2973fa661b917867833799f126a9d928c64', bytes: 26427554),
  'linux-x64/slack': HelperPin(file: 'slack-sidecar', version: 'e8b7271e6ead', sha256: '37eecf292e569c9dd1a7cac57d2d60bbee5cbd012b6374534fd5ee278fb02e70', bytes: 8102050),
  'linux-x64/twitter': HelperPin(file: 'twitter-sidecar', version: 'd27aecf21cd7', sha256: '5da2fc31722be12b2705abf2ad1759608e6bc4c69e5caafbe6cffd4a9f6b87b6', bytes: 14405794),
  'mac-arm64/discord': HelperPin(file: 'discord-sidecar', version: 'ade9425976eb', sha256: 'd5c63f7f5101bd448fa72cdfa0a9fe8104d55f5d9b7fc79371e2a5e308f96df9', bytes: 18186480),
  'mac-arm64/gm': HelperPin(file: 'gmsidecar', version: '441e300fdab6', sha256: '91af8699085774033988249977f40fce5e1758d7fc9da4017e657a34ef2a578f', bytes: 9063152),
  'mac-arm64/instagram': HelperPin(file: 'instagram-sidecar', version: 'eb7a38f8a7c3', sha256: '5afc55e2d0972cf751fff35573d7a965787725d412d56f91cc0f0bec1e8a6bf7', bytes: 15893936),
  'mac-arm64/matrix': HelperPin(file: 'matrix-sidecar', version: '4126891fe6ba', sha256: 'f1d5574b6a1a546251f7a69636648fb79da51600fbffc76652adf90e1ea35fb4', bytes: 12482768),
  'mac-arm64/messenger': HelperPin(file: 'messenger-sidecar', version: '1ec15a8eaa8b', sha256: '6434f88c94c81b87c09980270477c253bd6f4b4a33a88cd49385cdfa0ceba04c', bytes: 25622368),
  'mac-arm64/signal': HelperPin(file: 'signal-sidecar', version: 'f8e9cd5f4cf9', sha256: 'a20153ce3f106dc0322e10700489fba541ef1a10b3ebb87dd38ce791ea211d72', bytes: 50807648),
  'mac-arm64/slack': HelperPin(file: 'slack-sidecar', version: 'e8b7271e6ead', sha256: '6ce7e8a22de3445e00b73a308ccac8a35d4c03d2ce9c97959fd3b5682e2a62ac', bytes: 7660032),
  'mac-arm64/tdjson': HelperPin(file: 'libtdjson.dylib', version: 'e0afeefdfa05', sha256: '2f804a5169613bbe1025194a76ea06a58d88f82ac25ff6f96cc27262d07928f3', bytes: 29223440),
  'mac-arm64/twitter': HelperPin(file: 'twitter-sidecar', version: 'd27aecf21cd7', sha256: 'b4ce00669ec9e96b1d8e10129f8a055b8fddcb2e9f9bb994c244d05de0fc3784', bytes: 13655680),
  'mac-arm64/whatsapp': HelperPin(file: 'whatsapp-sidecar', version: '6381cf8f1871', sha256: '544844f96abeba95bdeb0ee88fa7ab5b0ce94eb8ba6b4c88d5ea3811f062a16f', bytes: 15300880),
  'mac-x64/discord': HelperPin(file: 'discord-sidecar', version: 'ade9425976eb', sha256: '9e118f0aa68c35de3b0177ea0067088f964e6b3c6118d4ef4df881cfc08863ce', bytes: 19734240),
  'mac-x64/gm': HelperPin(file: 'gmsidecar', version: '441e300fdab6', sha256: 'c25cf889f19aef898f3c84bdb86fa67b1faf684ca56af2da3952eb4c2a5b0090', bytes: 9785296),
  'mac-x64/slack': HelperPin(file: 'slack-sidecar', version: 'e8b7271e6ead', sha256: 'c714d71bb765e2c2b3c8839cdd90e8d57b2a0e0d45b5ea06c003801d3206281b', bytes: 8361568),
  'windows-x64/discord': HelperPin(file: 'discord-sidecar.exe', version: 'ade9425976eb', sha256: '335e7b01b7392548ba6ee1fc9e4cc0132371bb28a096fe3e0c93ed7821350feb', bytes: 19523888),
  'windows-x64/gm': HelperPin(file: 'gmsidecar.exe', version: '441e300fdab6', sha256: 'e629a21213339a4ee407630a145416edec10547cdfd02a6459debcbc764d2c6c', bytes: 9820464),
  'windows-x64/instagram': HelperPin(file: 'instagram-sidecar.exe', version: 'eb7a38f8a7c3', sha256: '29a4413fbfdc7bd0c0c7340fede812f239c3cd6da5b411f8490c9496373ed6e8', bytes: 16856880),
  'windows-x64/messenger': HelperPin(file: 'messenger-sidecar.exe', version: '1ec15a8eaa8b', sha256: 'd98d584d616be497320e862e7c51add126d5e25d1e1d5cd40f5591fe44a3d78a', bytes: 26776368),
  'windows-x64/slack': HelperPin(file: 'slack-sidecar.exe', version: 'e8b7271e6ead', sha256: 'e5f007f39e01ef17dc19c05da186a300530e04db212c97bf17446e7527147964', bytes: 8427312),
  'windows-x64/twitter': HelperPin(file: 'twitter-sidecar.exe', version: 'd27aecf21cd7', sha256: '4b84dc0fe5a26c32d17a1e9c47d3c75ba50afccae6d0a3905b253dd20fa40be3', bytes: 14780208),
};
