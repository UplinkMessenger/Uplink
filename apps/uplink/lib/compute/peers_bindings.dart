part of 'native_compute_io.dart';

@Native<Int32 Function(Pointer<Uint8>, Size)>(symbol: 'uplink_peer_batch_v1')
external int _peerKeys(Pointer<Uint8> packet, int size);

/// 33-byte compressed public keys go in. Each result is a 32-byte route
/// key, or null for a peer that failed public key validation.
List<Uint8List?>? nativePeerKeys(Uint8List scalar, List<Uint8List> peers) {
  if (!useNativeCompute || scalar.length != 32 || peers.isEmpty || peers.length > 512 || peers.any((p) => p.length != 33)) return null;
  return using((arena) {
    final size = 32 + 33 * peers.length;
    final buffer = arena<Uint8>(size);
    final bytes = buffer.asTypedList(size);
    try {
      bytes.setAll(0, scalar);
      for (var i = 0; i < peers.length; i++) {
        bytes.setAll(32 + 33 * i, peers[i]);
      }
      if (_peerKeys(buffer, size) != 1) throw StateError('Could not prepare peer keys');
      return [
        for (var pos = 32; pos < size; pos += 33)
          if (bytes[pos] == 1) bytes.sublist(pos + 1, pos + 33) else null,
      ];
    } finally {
      bytes.fillRange(0, size, 0);
    }
  });
}
