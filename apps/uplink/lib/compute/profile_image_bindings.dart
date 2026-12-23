part of 'native_compute_io.dart';

@Native<Int32 Function(Pointer<Uint8>, Size, Uint32, Pointer<Uint8>, Size)>(symbol: 'uplink_profile_image_v1')
external int _profileImage(Pointer<Uint8> source, int length, int side, Pointer<Uint8> output, int capacity);

/// Encode the oriented, square rawRgba crop once per variant on the worker.
({Uint8List sharp, Uint8List small, Uint8List full})? nativeProfileImage(Uint8List bytes, int side) {
  if (!useNativeCompute || side < 256 || side > 640 || bytes.length != side * side * 4) return null;
  const capacity = 12 + 30000 + 10500 + 210000;
  return using((arena) {
    final source = arena<Uint8>(bytes.length);
    source.asTypedList(bytes.length).setAll(0, bytes);
    final output = arena<Uint8>(capacity);
    final n = _profileImage(source, bytes.length, side, output, capacity);
    if (n <= 12 || n > capacity) return null;
    final jpg = output.asTypedList(n);
    final header = ByteData.sublistView(jpg, 0, 12);
    final sharp = header.getUint32(0, Endian.little);
    final small = header.getUint32(4, Endian.little);
    final full = header.getUint32(8, Endian.little);
    if (sharp == 0 || sharp > 30000 || small > 10500 || full > 210000 || n != 12 + sharp + small + full) return null;
    return (sharp: jpg.sublist(12, 12 + sharp), small: jpg.sublist(12 + sharp, 12 + sharp + small), full: jpg.sublist(12 + sharp + small));
  });
}
