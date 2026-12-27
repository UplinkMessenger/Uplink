/// A PNG decoded in Rust, for the reviewer's screen (SPEC D.10): every submission's screenshots are a stranger's
/// bytes, and the device that reviews them holds the review key and the admin session, so they never reach the
/// platform's image codecs there. Only the plainest PNGs are drawn (8 bits a channel, not interlaced, the five colour
/// types), the inflated data is bounded before it is held, and anything else is "Can't show this picture here".
library;

import 'dart:async';
import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../plugins/pack/pack.dart' show pngInfo;

/// [bytes] as an image, decoded here rather than by the platform; null where it isn't a PNG [pngProblem] passes with
/// sides of 1 to [most], or it is one this decoder leaves alone (16-bit, interlaced) or its data doesn't hold.
Future<ui.Image?> decodePngInDart(Uint8List bytes, {int most = 2400}) async {
  final rgba = pngPixelsInDart(bytes, most: most);
  if (rgba == null) return null;
  final info = pngInfo(bytes)!;
  final done = Completer<ui.Image?>();
  try {
    ui.decodeImageFromPixels(rgba, info.width, info.height, ui.PixelFormat.rgba8888, done.complete);
  } catch (_) {
    return null;
  }
  return done.future;
}

/// The RGBA pixels of [bytes], or null: [decodePngInDart]'s work, without the image (a test reads it).
Uint8List? pngPixelsInDart(Uint8List bytes, {int most = 2400}) =>
    most < 1 ? null : core.marketPixels(bytes, most);
