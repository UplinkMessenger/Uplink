// Written by tool/release-helpers.mjs: the helpers a computer fetches, each held to its SHA-256. Do not edit by hand.
//
// A key is `<platform>/<name>` (lib/inbox/helper_store.dart, HelperStore.here): 'mac-arm64/signal'. Empty until the
// helpers are first published apart from the app: with no pin for a helper, the app looks for it beside itself, as it
// always did.
import 'helper_store.dart' show HelperPin;

const Map<String, HelperPin> helperPins = {
  'mac-arm64/discord': HelperPin(file: 'discord-sidecar', version: '672537d968c4', sha256: '74769e85ea06b3157ad87b7d23a0bd792f97569d45a0a1f46d158ce4e0edd32d', bytes: 12473904),
  'mac-arm64/gm': HelperPin(file: 'gmsidecar', version: '862fe71897d2', sha256: '2310743e1911256d43882be12d5777d8329f7804b4de2dfcf1ccdb084c10fb75', bytes: 8777040),
  'mac-arm64/instagram': HelperPin(file: 'instagram-sidecar', version: '672537d968c4', sha256: 'bfcc1eb43166a9ffe1eced69f82bef958371f8b9e875bc93d7fd801f2b65a9e6', bytes: 15825872),
  'mac-arm64/matrix': HelperPin(file: 'matrix-sidecar', version: '672537d968c4', sha256: '8be9ba52f70f6bc4e7c96304ada91c39b561a7e3a6c0fb52ef0d16c9201ec3b3', bytes: 12365632),
  'mac-arm64/messenger': HelperPin(file: 'messenger-sidecar', version: '672537d968c4', sha256: '397bdce839e75bd754c4ba095ba6ef2eb89361c522272ba8e9911eac2edd4352', bytes: 25489088),
  'mac-arm64/signal': HelperPin(file: 'signal-sidecar', version: '672537d968c4', sha256: 'aba10948b775a17319a70757829c40ffe47b67c9b876ff8741a24dde872ab3f8', bytes: 50708960),
  'mac-arm64/slack': HelperPin(file: 'slack-sidecar', version: '672537d968c4', sha256: 'eca32a98806e8201472f7471e74cee7dba177096c563f31a0fa2d26c5caf24c4', bytes: 7509904),
  'mac-arm64/tdjson': HelperPin(file: 'libtdjson.dylib', version: '672537d968c4', sha256: '2f804a5169613bbe1025194a76ea06a58d88f82ac25ff6f96cc27262d07928f3', bytes: 29223440),
  'mac-arm64/twitter': HelperPin(file: 'twitter-sidecar', version: '672537d968c4', sha256: '96e690ea52105b270d4489f4b7d57fc402ee27e8f8f1cefdacb8e1e4fde46beb', bytes: 13572016),
  'mac-arm64/whatsapp': HelperPin(file: 'whatsapp-sidecar', version: '672537d968c4', sha256: '5a3c527601feb1c69ad9546498db719c64b1e584bf7647933fc39bbc20af0c9b', bytes: 15185696),
  'mac-x64/gm': HelperPin(file: 'gmsidecar', version: '862fe71897d2', sha256: 'ac4e30169b2ae70b197df4c885feea9d85c2c796aea0c429d1034f002b58e1d6', bytes: 9464464),
  'windows-x64/discord': HelperPin(file: 'discord-sidecar.exe', version: '672537d968c4', sha256: '3a2a1233affce086b0960a5c07b100aff13226321b0514c181e7d94d85a2dd7b', bytes: 13432112),
  'windows-x64/gm': HelperPin(file: 'gmsidecar.exe', version: '862fe71897d2', sha256: 'fcac2124935f2b899b404dc3280f196bda35b90d3232d76ec4a76b85a69fc9dc', bytes: 9525040),
  'windows-x64/instagram': HelperPin(file: 'instagram-sidecar.exe', version: '672537d968c4', sha256: 'a11d496f4e2aa9fa50643a44402b7717cbc1fd091aecd8b3feb839532f3f1f15', bytes: 16777008),
  'windows-x64/messenger': HelperPin(file: 'messenger-sidecar.exe', version: '672537d968c4', sha256: '969d12260a0d506434a3bbd3565dbd63cf9060f271792ca52bb5a4909460f895', bytes: 26669872),
  'windows-x64/slack': HelperPin(file: 'slack-sidecar.exe', version: '672537d968c4', sha256: '6b754aa14a5901a352e791b9d2dcff6cd2575ed199974926a2e54a0aa9c74dfc', bytes: 8281392),
  'windows-x64/twitter': HelperPin(file: 'twitter-sidecar.exe', version: '672537d968c4', sha256: '972a18cc3b3cca736b5d15721684c4ec8d271479c177e23688c38d19297a9c79', bytes: 14699824),
};
