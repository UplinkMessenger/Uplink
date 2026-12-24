// Pictures made smaller in Rust: profile pictures, stickers, file thumbnails and what is shown to Claude.
// Part of lib/compute/native_compute_io.dart. What Rust cannot do is left to Flutter or Dart.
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
    final n = ifFound(() => _assistantPicture(source, bytes.length, output, capacity));
    if (n == null) return null;
    if (n == -1 && bytes.length <= capacity) return bytes;
    return n <= 0 || n > capacity ? null : Uint8List.fromList(output.asTypedList(n));
  });
}

@Native<Int32 Function(Pointer<Uint8>, Size, Uint32, Pointer<Uint8>, Size)>(symbol: 'uplink_profile_image_v1')
external int _profileImage(Pointer<Uint8> source, int length, int side, Pointer<Uint8> output, int capacity);

/// Encode the oriented, square rawStraightRgba crop once per variant on the worker.
({Uint8List sharp, Uint8List small, Uint8List full})? nativeProfileImage(Uint8List bytes, int side) {
  if (!useNativeCompute || side < 256 || side > 640 || bytes.length != side * side * 4) return null;
  const capacity = 12 + 30000 + 10500 + 210000;
  return using((arena) {
    final source = arena<Uint8>(bytes.length);
    source.asTypedList(bytes.length).setAll(0, bytes);
    final output = arena<Uint8>(capacity);
    final n = ifFound(() => _profileImage(source, bytes.length, side, output, capacity));
    if (n == null || n <= 12 || n > capacity) return null;
    final jpg = output.asTypedList(n);
    final header = ByteData.sublistView(jpg, 0, 12);
    final sharp = header.getUint32(0, Endian.little);
    final small = header.getUint32(4, Endian.little);
    final full = header.getUint32(8, Endian.little);
    if (sharp == 0 || sharp > 30000 || small > 10500 || full > 210000 || n != 12 + sharp + small + full) return null;
    return (sharp: jpg.sublist(12, 12 + sharp), small: jpg.sublist(12 + sharp, 12 + sharp + small), full: jpg.sublist(12 + sharp + small));
  });
}

@Native<Int32 Function(Pointer<Uint8>, Size, Uint32, Uint32, Pointer<Uint8>, Size, Uint8, Pointer<Uint8>, Size)>(
  symbol: 'uplink_picture_jpeg_v1',
)
external int _pictureJpeg(
  Pointer<Uint8> rgba,
  int length,
  int width,
  int height,
  Pointer<Uint8> qualities,
  int count,
  int bounded,
  Pointer<Uint8> output,
  int capacity,
);

/// A packet's [most] is measured in base64 characters. A full cut has no
/// packet budget. Empty means no quality fits, null requests a codec fallback.
Uint8List? nativePictureJpeg(Uint8List rgba, int width, int height, List<int> qualities, {int? most}) {
  if (!useNativeCompute ||
      width < 1 ||
      width > 3840 ||
      height < 1 ||
      height > 2048 ||
      width * height > 5000000 ||
      rgba.length != width * height * 4 ||
      qualities.isEmpty ||
      qualities.length > 16) {
    return null;
  }
  if (most != null && most < 4) return Uint8List(0);
  final bound = rgba.length + 65536;
  final capacity = most == null ? bound : (most ~/ 4 * 3).clamp(1, bound);
  return using((arena) {
    final source = arena<Uint8>(rgba.length);
    source.asTypedList(rgba.length).setAll(0, rgba);
    final levels = arena<Uint8>(qualities.length);
    for (var i = 0; i < qualities.length; i++) {
      levels[i] = qualities[i].clamp(1, 100);
    }
    final output = arena<Uint8>(capacity);
    final n = ifFound(() => _pictureJpeg(source, rgba.length, width, height, levels, qualities.length, most == null ? 0 : 1, output, capacity));
    if (n == null || n < 0 || n > capacity || (n == 0 && most == null)) return null;
    return Uint8List.fromList(output.asTypedList(n));
  });
}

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
    final n = ifFound(() => _sticker(source, rgba.length, width, height, output, capacity));
    if (n == null || n < 0 || n > capacity) return null;
    return (png: n == 0 ? null : Uint8List.fromList(output.asTypedList(n)));
  });
}

@Native<Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size)>(symbol: 'uplink_thumbnail_v1')
external int _thumbnail(Pointer<Uint8> input, int length, Pointer<Uint8> output, int capacity);

/// Run on a worker. A path crosses the isolate boundary in place of the
/// entire image, and the file is read directly into the native input buffer.
ThumbnailAttempt nativeThumbnail(int most, {Uint8List? bytes, String? path}) {
  if (!useNativeCompute) return platformThumbnail;
  if (most <= 0 || (path == null) == (bytes == null)) return noThumbnail;
  final file = path == null ? null : File(path).openSync();
  try {
    final length = bytes?.length ?? file!.lengthSync();
    if (length <= 0 || length > thumbnailSourceLimit) return noThumbnail;
    final prefix = bytes ?? file!.readSync(25);
    if (largeLosslessWebP(prefix)) return platformThumbnail;
    return using<ThumbnailAttempt>((arena) {
      final input = arena<Uint8>(length);
      final target = input.asTypedList(length);
      target.setAll(0, prefix);
      if (file != null) {
        var at = prefix.length;
        while (at < length) {
          final n = file.readIntoSync(target, at);
          if (n == 0) return noThumbnail;
          at += n;
        }
      }
      // Eight bytes for the original oriented dimensions, then the PNG.
      // A 160 x 160 RGBA thumbnail cannot require more than 128 KiB.
      final capacity = 8 + most.clamp(1, 128 << 10);
      final output = arena<Uint8>(capacity);
      final size = ifFound(() => _thumbnail(input, length, output, capacity));
      if (size == null || size == -1) return platformThumbnail;
      if (size <= 8 || size > capacity) return noThumbnail;
      final data = output.asTypedList(size);
      final header = ByteData.sublistView(data, 0, 8);
      return (
        useCodec: false,
        image: (width: header.getUint32(0, Endian.little), height: header.getUint32(4, Endian.little), png: data.sublist(8)),
      );
    });
  } finally {
    file?.closeSync();
  }
}
