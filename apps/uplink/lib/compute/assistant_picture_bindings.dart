part of 'native_compute_io.dart';

@Native<Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size)>(symbol: 'uplink_assistant_picture_v1')
external int _assistantPicture(Pointer<Uint8> source, int length, Pointer<Uint8> output, int capacity);

/// Called by the existing attachment worker. Preserve the original object
/// when it already fits. Unsupported codecs stay on the compatibility path.
Uint8List? nativeAssistantPicture(Uint8List bytes, int capacity) {
  if (!useNativeCompute || bytes.isEmpty || bytes.length > thumbnailSourceLimit || capacity != 1100 * 1024) return null;
  return using((arena) {
    final source = arena<Uint8>(bytes.length);
    source.asTypedList(bytes.length).setAll(0, bytes);
    final output = arena<Uint8>(capacity);
    final n = _assistantPicture(source, bytes.length, output, capacity);
    if (n == -1 && bytes.length <= capacity) return bytes;
    return n <= 0 || n > capacity ? null : Uint8List.fromList(output.asTypedList(n));
  });
}
