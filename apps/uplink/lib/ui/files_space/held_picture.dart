import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/widgets.dart';

import '../../files/file_sink.dart' show HeldFiles;

/// A picture held in the tab of a browser (HeldFiles, lib/files/file_sink.dart), known to the image cache by its
/// address and read as it is decoded.
///
/// As a [MemoryImage] of the bytes read out beforehand, the cache kept the whole file as the key of each decoded
/// picture, which it does not count; and as every reading is a list of its own, the same picture was decoded and its
/// file kept once more each time it was shown.
class HeldPicture extends ImageProvider<String> {
  const HeldPicture(this.url);
  final String url;

  @override
  Future<String> obtainKey(ImageConfiguration configuration) => SynchronousFuture('held-picture:$url');

  @override
  ImageStreamCompleter loadImage(String key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(key, decode), scale: 1);

  Future<ui.Codec> _load(String key, ImageDecoderCallback decode) async {
    try {
      final bytes = await HeldFiles.bytes(url);
      if (bytes == null) throw StateError('The picture is no longer in the tab');
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      // Not kept as one still coming, or it would never be tried again.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is HeldPicture && other.url == url;

  @override
  int get hashCode => url.hashCode;
}
