part of 'native_compute_io.dart';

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
      final size = _thumbnail(input, length, output, capacity);
      if (size == -1) return platformThumbnail;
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
