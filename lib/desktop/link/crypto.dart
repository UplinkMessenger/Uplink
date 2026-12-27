import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

Uint8List _bytes(List<int> bytes) => bytes is Uint8List ? bytes : Uint8List.fromList(bytes);

/// Pairing and relay credentials shared by the phone and computer.
class DeskCrypto {
  static const offerTag = 'GHOSTPAIR1:';
  static const offerLink = 'ghostmsg://pair/';
  static const int hello = 1;
  static const int sealed = 2;
  static const int maxFrame = 1 << 20;

  static Uint8List hkdf(List<int> salt, List<int> ikm, String info) => NetCrypto.hkdf(salt: salt, ikm: ikm, info: utf8.encode(info));

  static String pairingId(List<int> secret) => id(secret);
  static String pairingChannel(List<int> secret) => relayChannel(secret);
  static String pairingToken(List<int> secret) => relayToken(secret);
  static String id(List<int> key) => core.pairLabel(_bytes(key), 'id')!;
  static String relayChannel(List<int> key) => core.pairLabel(_bytes(key), 'relay channel')!;
  static String relayToken(List<int> key) => core.pairLabel(_bytes(key), 'relay token')!;
  static String code(List<int> key) => core.pairLabel(_bytes(key), 'code')!;
  static String gen(List<int> key) => core.pairLabel(_bytes(key), 'gen')!;

  static Uint8List derive(List<int> key, String label) {
    if (label != 'cache') throw ArgumentError.value(label);
    return core.pairCacheKey(_bytes(key))!;
  }

  static Uint8List? pairKey(NetKeys mine, List<int> theirs, List<int> secret) =>
      core.pairShared(own: mine.scalar, peer: _bytes(theirs), secret: _bytes(secret));

  static ({Uint8List desk, Uint8List phone, Uint8List next})? sessionKeys(
    List<int> key, List<int> deskNonce, List<int> phoneNonce, NetKeys mine, List<int> theirs,
  ) {
    final keys = core.pairKeys(key: _bytes(key), own: mine.scalar, peer: _bytes(theirs), deskNonce: _bytes(deskNonce), phoneNonce: _bytes(phoneNonce));
    return keys == null ? null : (desk: keys[0], phone: keys[1], next: keys[2]);
  }

  static Uint8List sealAtRest(List<int> key, List<int> clear) => core.pairCacheRecord(key: _bytes(key), value: _bytes(clear), read: false)!;
  static Uint8List? openAtRest(List<int> key, List<int> sealed) => core.pairCacheRecord(key: _bytes(key), value: _bytes(sealed), read: true);
}

/// A single direction advances only after opening a frame. Used by peers in interoperability tests.
class DeskChannel {
  DeskChannel({required this.sendKey, required this.receiveKey});
  final Uint8List sendKey;
  final Uint8List receiveKey;
  int _sent = 0;
  int _received = 0;

  Uint8List seal(String text) => core.pairBody(key: sendKey, number: _sent++, value: utf8.encode(text), read: false)!;

  String? open(List<int> sealed) {
    final clear = core.pairBody(key: receiveKey, number: _received, value: _bytes(sealed), read: true);
    if (clear == null) return null;
    try {
      final text = utf8.decode(clear);
      _received++;
      return text;
    } on FormatException {
      return null;
    }
  }
}

class DeskOffer {
  const DeskOffer({required this.key, required this.secret, required this.name, required this.mode, required this.relay});
  final Uint8List key;
  final Uint8List secret;
  final String name;
  final String mode;
  final String relay;

  static const modes = {'both', 'local', 'relay'};

  String _encode(bool link) => core.pairWords(public: key, secret: secret, name: name, modeName: mode, relay: relay, link: link)!;
  String get text => _encode(false);
  String get link => _encode(true);

  static DeskOffer? parse(String text) {
    final encoded = core.pairPeek(text);
    if (encoded == null) return null;
    final o = jsonDecode(encoded) as Map;
    return DeskOffer(
      key: base64.decode(o['k'] as String), secret: base64.decode(o['s'] as String),
      name: o['name'] as String, mode: o['mode'] as String, relay: o['relay'] as String,
    );
  }
}
