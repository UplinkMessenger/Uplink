import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/packet.dart';

/// A forward-secret packet of [clear] for [readers] alone, as whoever holds the [key] of the two could make one.
Uint8List secretPacket({required String from, required String to, required Uint8List key, required List<int> clear, required List<core.Reader> readers, bool bound = false, bool passed = false}) =>
    Packet.wrap(from: from, sealed: true, fs: true, passed: passed, payload: core.packetSeal(from: NetCrypto.unhex(from), to: NetCrypto.unhex(to), pair: key, clear: Uint8List.fromList(clear), readers: readers, bound: bound)!);

/// A device that nobody here is.
core.Reader someDevice() => (device: NetCrypto.randomBytes(16), prekey: NetCrypto.randomBytes(4), key: NetKeys.generate().public, kem: null);

/// A packet that offers a prekey of [device]'s beside a word of no consequence, with [also] in the offer.
Uint8List offerPacket({required String from, required Uint8List key, required String device, required int made, Map<String, Object?> also = const {}}) {
  final offer = {'d': device, 'p': NetCrypto.hex(NetCrypto.randomBytes(4)), 'k': base64Encode(NetKeys.generate().public), 'm': made, ...also};
  final said = jsonDecode(utf8.decode(Envelope(kind: 'x', ack: false, at: made).encode())) as Map;
  return Packet.wrap(from: from, sealed: true, payload: NetCrypto.seal(key, utf8.encode(jsonEncode({...said, 'f': offer}))));
}

/// A prekey in what a device keeps of its own (Switchboard.secretsName).
class KeptPrekey {
  KeptPrekey._(this.device, Map<String, dynamic> kept)
      : id = kept['i'] as String,
        made = kept['m'] as int,
        _own = NetCrypto.unhex(kept['s'] as String),
        _seed = kept['q'] == null ? null : NetCrypto.unhex(kept['q'] as String);
  final String device, id;
  final int made;
  final Uint8List _own;
  final Uint8List? _seed;

  /// All that [device] keeps, the oldest first.
  static List<KeptPrekey> all(String device, String? kept) => [for (final it in jsonDecode(kept ?? '[]') as List) KeptPrekey._(device, it as Map<String, dynamic>)];

  static KeptPrekey newest(String device, String? kept) => all(device, kept).reduce((a, b) => b.made > a.made ? b : a);

  /// What another seals to; with [pq] its ML-KEM key too.
  core.Reader reader({bool pq = false}) => (device: NetCrypto.unhex(device), prekey: NetCrypto.unhex(id), key: NetKeys.fromScalar(_own).public, kem: pq ? core.kemPublic(_seed!) : null);

  /// What a packet's payload says, for whoever has this prekey and the [key] of the two.
  Uint8List? open(Uint8List payload, {required String from, required String to, required Uint8List key}) =>
      core.packetOpen(from: NetCrypto.unhex(from), to: NetCrypto.unhex(to), pair: key, packet: payload, device: NetCrypto.unhex(device), own: _own, seed: _seed);
}

/// The devices whose keys were kept (`fs_peers`), by the account they are of.
Map<String, Set<String>> keptDevices(String? kept) => {
      if (kept != null && kept.isNotEmpty)
        for (final MapEntry(key: who, value: devices) in (jsonDecode(kept) as Map<String, dynamic>).entries) who: {...(devices as Map<String, dynamic>).keys},
    };

/// The devices a packet is sealed for.
List<String> devicesOf(Uint8List packet) => [for (final it in core.packetOutside(Packet.parse(packet)!.payload)?.entries ?? const <core.Entry>[]) NetCrypto.hex(it.device)];
