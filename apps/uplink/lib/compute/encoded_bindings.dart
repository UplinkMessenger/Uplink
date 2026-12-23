part of 'native_compute_io.dart';

@Native<Uint32 Function(Pointer<Uint8>, Size)>(symbol: 'uplink_encoded_units_v1', isLeaf: true)
external int _encodedUnits(Pointer<Uint8> data, int size);

/// Count a chunk from JsonUtf8Encoder without copying or decoding it.
/// The chunk may start or end inside a multibyte sequence.
int? nativeEncodedUnits(Uint8List bytes) {
  if (!useNativeCompute || bytes.length > 64 << 10) return null;
  try {
    return _encodedUnits(bytes.address, bytes.length);
  } catch (_) {
    return null;
  }
}
