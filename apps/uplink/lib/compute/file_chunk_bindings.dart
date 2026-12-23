part of 'native_compute_io.dart';

@Native<Int32 Function(Pointer<Uint8>, Size, Size, Uint32)>(symbol: 'uplink_file_chunk_v1')
external int _fileChunk(Pointer<Uint8> packet, int length, int aadLength, int seal);

/// [data] includes its trailing 16-byte tag when opening. A failed
/// authentication never exposes partial output or selects a second decoder.
Uint8List? nativeFileChunk(Uint8List key, Uint8List nonce, Uint8List aad, Uint8List data, {required bool seal}) {
  if (!useNativeCompute || key.length != 32 || nonce.length != 12 || aad.length > 1024) return null;
  const tag = 16;
  final plain = seal ? data.length : data.length - tag;
  if (plain < 0 || plain > 4 << 20) return null;
  final start = 44 + aad.length;
  final size = start + plain + tag;
  return using((arena) {
    final packet = arena<Uint8>(size);
    final bytes = packet.asTypedList(size);
    try {
      bytes
        ..setAll(0, key)
        ..setAll(32, nonce)
        ..setAll(44, aad)
        ..setAll(start, data);
      if (_fileChunk(packet, size, aad.length, seal ? 1 : 0) != 1) return null;
      return bytes.sublist(start, seal ? size : size - tag);
    } finally {
      bytes.fillRange(0, size, 0);
    }
  });
}
