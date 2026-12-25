import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui show TargetImageSize;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

/// Pictures unpacked no larger than they are drawn, and not unpacked again for nothing
/// (docs/reports/performance-audit.md, finding 6): a face 40 points across was the whole photograph unpacked, and a picture
/// kept as base64 was a new run of bytes at every build, which the image cache takes for a new picture.

/// How wide to unpack a picture drawn [size] points across and cropped to fill a square (a face): its pixels on this
/// screen, and as many again, so a wide photograph cropped to its middle is still sharp. Never made larger than it is.
int faceDecodeWidth(BuildContext context, double size) => (size * (MediaQuery.maybeDevicePixelRatioOf(context) ?? 2) * 2).ceil().clamp(1, 4096);

/// How wide to unpack a picture that fills [width] points (a message's photograph, a banner); the screen's own width
/// where none is given (a chat's background).
int fillDecodeWidth(BuildContext context, [double? width]) {
  final w = width ?? MediaQuery.maybeSizeOf(context)?.width ?? 1280;
  return (w * (MediaQuery.maybeDevicePixelRatioOf(context) ?? 2)).ceil().clamp(1, 8192);
}

/// How tall to unpack a picture drawn whole (BoxFit.contain) and no more than [height] points high, for [fittedPicture].
/// Rounded up, and never less than a pixel a point: a picture whose size nobody gave is laid out from its pixels.
int wholeDecodeHeight(BuildContext context, double height) => (height * math.max(1, MediaQuery.maybeDevicePixelRatioOf(context) ?? 2)).ceil();

/// [picture] unpacked for a place [across] pixels wide which draws all of it, no more than [tall] of them high: by the
/// width alone, an upright photograph was unpacked to four times the pixels it is drawn with. It keeps its own shape,
/// and is never made larger than it is. Without [tall] by the width alone, for a place it is cropped to fill; and so in
/// a browser, which leaves out pixels of a picture it makes smaller, and more of them the smaller it is made.
ResizeImage fittedPicture(ImageProvider picture, int across, [int? tall]) =>
    tall == null || kIsWeb ? ResizeImage(picture, width: across) : _FittedPicture(picture, width: across, height: tall);

/// A picture unpacked by its height, as far as nobody can see that it was; never larger than by its width alone.
class _FittedPicture extends ResizeImage {
  const _FittedPicture(super.imageProvider, {required super.width, required super.height}) : super(policy: ResizeImagePolicy.fit);

  /// Known for a JPEG, by its first bytes or by its file's name.
  bool get _jpeg => switch (imageProvider) {
        MemoryImage(:final bytes) => bytes.length > 1 && bytes[0] == 0xFF && bytes[1] == 0xD8,
        FileImage(:final file) => RegExp(r'\.jpe?g$', caseSensitive: false).hasMatch(file.path),
        _ => false,
      };

  @override
  ImageStreamCompleter loadImage(ResizeImageKey key, ImageDecoderCallback decode) =>
      super.loadImage(key, (buffer, {getTargetSize}) => decode(buffer, getTargetSize: _size));

  /// What a picture [w] by [h] is unpacked to: an eighth of its size, or two, three and so on, the first that is tall
  /// enough, as it is. A JPEG is read at whichever of these is nearest to what is asked for, and then made what is asked
  /// for: from the one below, a photograph was soft. Any picture may be one, for of one from the internet nothing says
  /// here what it is.
  ///
  /// Whatever may be no JPEG is not made less than half its size: it is read whole, and each new pixel is made of the
  /// four nearest to it, so under half some are never looked at, and the words of a screenshot fray.
  ui.TargetImageSize _size(int w, int h) {
    final wide = math.min(w, width!), eighths = math.max(_jpeg ? 1 : 4, (height! * 8 / h).ceil());
    final across = (w * eighths / 8).ceil();
    return across < wide ? ui.TargetImageSize(width: across, height: (h * eighths / 8).ceil()) : ui.TargetImageSize(width: wide);
  }
}

/// The bytes a base64 picture is, the same run of bytes each time it is asked for (the newest [_most] kept): what the
/// image cache knows a picture by. Null where it is not base64.
Uint8List? pictureBytes(String base64) {
  final had = _pictures.get(base64);
  if (had != null) return had;
  final Uint8List bytes;
  try {
    bytes = base64Decode(base64);
  } catch (_) {
    return null;
  }
  _pictures.put(base64, bytes);
  return bytes;
}

const _most = 96;
final _pictures = _PictureStore(_most, 16 << 20);

/// A file's bytes, read once for as long as the file is as it was (its size and when it changed): for a picture
/// shown from its bytes on the first frame, which was read from the disk again at every build. The newest few kept.
Uint8List? fileBytes(String path) {
  try {
    final stat = File(path).statSync();
    final key = '$path|${stat.size}|${stat.modified.microsecondsSinceEpoch}';
    final had = _files.get(key);
    if (had != null) return had;
    final bytes = File(path).readAsBytesSync();
    _files.put(key, bytes);
    return bytes;
  } catch (_) {
    return null;
  }
}

final _files = _PictureStore(4, 16 << 20);

/// Keep exact bytes and cache keys while bounding the cost of large photos.
/// Large files can occupy one slot alone so a rebuild never re-reads the
/// same file every frame. A live MemoryImage owns its bytes independently.
class _PictureStore {
  _PictureStore(this.count, this.limit);
  final int count, limit;
  final _items = <String, Uint8List>{};
  int _bytes = 0;

  Uint8List? get(String key) {
    final bytes = _items.remove(key);
    if (bytes != null) _items[key] = bytes;
    return bytes;
  }

  void put(String key, Uint8List bytes) {
    _items[key] = bytes;
    _bytes += key.length + bytes.length;
    while (_items.length > count || (_bytes > limit && _items.length > 1)) {
      final first = _items.keys.first;
      _bytes -= first.length + _items.remove(first)!.length;
    }
  }

  void clear() {
    _items.clear();
    _bytes = 0;
  }
}

/// Drop only the cache's references. Existing images and painters stay valid.
void clearPictureBytes() {
  _pictures.clear();
  _files.clear();
}
