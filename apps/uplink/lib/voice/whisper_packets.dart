import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_crypto/signer.dart';

import 'package:uplink_crypto/crypto.dart';

/// The call's room key is shared by everyone. Use the install identity to
/// authenticate a fresh public key for this join, then the app's directed
/// envelope for every control and audio packet. Even another device with
/// the same account lacks the selected call's ephemeral private key.
class WhisperKeys {
  WhisperKeys(this.room, this.signer);

  final String room;
  final NetSigner signer;
  final _mine = NetKeys.generate();
  final _cards = <String, String>{};
  final _pairs = <String, Uint8List>{};

  List<int> _signed(Uint8List key) => [...utf8.encode('uplink whisper v1|$room|'), ...key];

  Future<String> card() async => base64Encode([...signer.publicKey, ..._mine.public, ...await signer.sign(_signed(_mine.public))]);

  bool update(String id, Object? value) {
    final card = value is String && value.length == 176 ? value : null;
    if (_cards[id] == card) return false;
    _pairs.remove(id);
    if (card == null) {
      _cards.remove(id);
    } else {
      _cards[id] = card;
    }
    return true;
  }

  // Verify only the people exchanging whispers, even in a large room.
  Uint8List? _key(String id) {
    if (_pairs.containsKey(id)) return _pairs[id];
    final card = _cards[id];
    if (card == null) return null;
    final bytes = base64Decode(card);
    if (bytes.length != 130) return null;
    final identity = bytes.sublist(0, 33), key = bytes.sublist(33, 66);
    if (NetCrypto.idOf(identity) != id || !NetCrypto.verifyOnce(identity, _signed(key), bytes.sublist(66))) return null;
    final secret = NetCrypto.conversationKey(_mine, key);
    if (secret == null) return null;
    return _pairs[id] = NetCrypto.derive(secret, 'whisper v1|$room');
  }

  String? seal(String to, WhisperKind kind, int hold, int seq, Uint8List? pcm) {
    final key = _key(to);
    if (key == null) return null;
    final header = ByteData(9)
      ..setUint8(0, kind.index)
      ..setUint32(1, hold)
      ..setUint32(5, seq);
    return base64Encode(NetCrypto.sealFrom(key, [...header.buffer.asUint8List(), ...?pcm], from: signer.id, to: to));
  }

  WhisperPacket? open(String from, Object? body) {
    if (body is! String || body.length > 5200) return null;
    final key = _key(from);
    if (key == null) return null;
    final bytes = NetCrypto.openFrom(key, base64Decode(body), from: from, to: signer.id);
    if (bytes == null || bytes.length < 9 || bytes.first >= WhisperKind.values.length) return null;
    final header = ByteData.sublistView(bytes);
    final kind = WhisperKind.values[bytes.first];
    // The nine-byte header ends at an odd address. Keep PCM aligned
    // for sinks that consume an Int16 view.
    final pcm = bytes.sublist(9);
    if (kind == WhisperKind.audio ? pcm.isEmpty || pcm.length > 3840 || pcm.length % 320 != 0 : pcm.isNotEmpty) return null;
    return (kind: kind, hold: header.getUint32(1), seq: header.getUint32(5), pcm: pcm);
  }
}

// Wire order, append only. End stops our outgoing hold, reject stops theirs.
enum WhisperKind { request, ready, audio, ack, end, reject }

typedef WhisperPacket = ({WhisperKind kind, int hold, int seq, Uint8List pcm});
