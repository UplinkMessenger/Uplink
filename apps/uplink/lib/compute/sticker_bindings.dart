part of 'native_compute_io.dart';

@Native<Int32 Function(Pointer<Uint8>, Size, Uint32, Uint32, Pointer<Uint8>, Size)>(symbol: 'uplink_sticker_v1')
external int _sticker(Pointer<Uint8> rgba, int length, int width, int height, Pointer<Uint8> output, int capacity);

/// A null PNG means the image should be kept as-is. A null result lets
/// the caller retry in Dart if the native encoder failed.
({Uint8List? png})? nativeStickerCutout(Uint8List rgba, int width, int height) {
  if (!useNativeCompute || width < 1 || height < 1 || width > 512 || height > 512 || rgba.length != width * height * 4) return null;
  if (width < 32 || height < 32) return (png: null);
  return using((arena) {
    final source = arena<Uint8>(rgba.length);
    source.asTypedList(rgba.length).setAll(0, rgba);
    final capacity = rgba.length + 65536;
    final output = arena<Uint8>(capacity);
    final n = _sticker(source, rgba.length, width, height, output, capacity);
    if (n < 0 || n > capacity) return null;
    return (png: n == 0 ? null : Uint8List.fromList(output.asTypedList(n)));
  });
}
