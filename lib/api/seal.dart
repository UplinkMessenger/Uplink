/// The API's remote link's keys and sealing (lib/api/remote.dart): everything from one secret of 32 random bytes,
/// made on the phone and shown in Settings › API as `ghostapi1:<64 hex digits>`. From it, as tool/ghost-api.mjs works
/// it out too: the relay channel the two ends meet on and its token (so only holders get in), and the AES-256-GCM key
/// every request and answer is sealed with (so the relay passes bytes it cannot read).
library;

import 'dart:typed_data';
import 'dart:convert';
import 'package:uplink_core/uplink_core.dart' as core;

class ApiSeal {
  ApiSeal(List<int> secret) : _secret = Uint8List.fromList(secret);
  final Uint8List _secret;
  static const prefix = 'ghostapi1:';
  String get channel => core.apiChannel(_secret);
  /// The v1 interoperability fixture also records the derived key itself.
  Uint8List get key => core.hkdf(secret: _secret, salt: utf8.encode('ghost-api v1'), info: utf8.encode('seal key'), length: 32);
  String get token => core.apiRelayToken(_secret);
  static String newSecret() => core.apiNewSecret();
  static Uint8List? secretOf(String connection) => core.apiSecret(connection);
  Uint8List seal(List<int> clear) => core.apiSeal(_secret, Uint8List.fromList(clear));
  Uint8List? open(List<int> sealed) => core.apiOpen(_secret, Uint8List.fromList(sealed));
}
