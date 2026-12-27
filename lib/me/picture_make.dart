import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:image/image.dart' as img;

import 'package:uplink_core/uplink_core.dart' as core;
import '../platform_info.dart';
import 'pictures.dart';

/// Whether a picture is opened whole and made smaller after, as a browser has it: there the engine can't say how large
/// a picture is before it is opened (`ImageDescriptor.width` throws), and makes one smaller by leaving pixels out.
/// False on a phone or a computer, whose platform does both. Set by a test alone.
@visibleForTesting
bool opensWhole = PlatformInfo.isWeb;

// A bad header can fail before an image descriptor exists, and a bad frame
// can fail after its codec was allocated. Release each native handle in turn.
Future<T> _withDescriptor<T>(Uint8List bytes, Future<T> Function(ui.ImageDescriptor) read) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    return await read(descriptor);
  } finally {
    descriptor?.dispose();
    buffer.dispose();
  }
}

Future<ui.Image> _firstFrame(ui.Codec codec) async {
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

// The recording retains its source image. Release it after rasterizing each
// attempt, including when an encoder tries several dimensions for one upload.
Future<ui.Image> _render(ui.Image image, ui.Rect from, int width, int height, {ui.FilterQuality quality = ui.FilterQuality.high}) async {
  final recorder = ui.PictureRecorder();
  final to = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  ui.Canvas(recorder).drawImageRect(image, from, to, ui.Paint()..filterQuality = quality);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

Future<ByteData?> _pixels(ui.Image image, ui.Rect from, int width, int height) async {
  final rendered = await _render(image, from, width, height);
  try {
    return await rendered.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
  } finally {
    rendered.dispose();
  }
}

/// [bytes] opened at the share of its size [scaleOf] gives for it (its width and height in pixels; 1 for all of it,
/// never more). Throws where it can't be read.
Future<ui.Image> _opened(Uint8List bytes, double Function(double width, double height) scaleOf) async {
  if (opensWhole) {
    final whole = await _firstFrame(await ui.instantiateImageCodec(bytes));
    final scale = scaleOf(whole.width.toDouble(), whole.height.toDouble());
    if (scale >= 1) return whole;
    try {
      final w = (whole.width * scale).round().clamp(1, whole.width), h = (whole.height * scale).round().clamp(1, whole.height);
      final from = ui.Rect.fromLTWH(0, 0, whole.width.toDouble(), whole.height.toDouble());
      // Medium: from the picture's smaller copies of itself, so a large photo's fine detail doesn't turn to specks.
      return await _render(whole, from, w, h, quality: ui.FilterQuality.medium);
    } finally {
      whole.dispose();
    }
  }
  // Decoded near the size wanted (a phone's photo is 12 million pixels or more), by the platform.
  return _withDescriptor(bytes, (desc) async {
    final scale = scaleOf(desc.width.toDouble(), desc.height.toDouble());
    final codec = await desc.instantiateCodec(targetWidth: (desc.width * scale).round().clamp(1, desc.width), targetHeight: (desc.height * scale).round().clamp(1, desc.height));
    return _firstFrame(codec);
  });
}

/// A profile picture as this person's own is kept and sent: [sharp], the one shown (up to [ProfilePictures.sharpSide]
/// square), and [small], a stand-in that builds from before 0.10.4 take (at most [ProfilePictures.oldMost]) and whose
/// [ProfilePictures.hashOf] a space's greeting carries. Both square base64 JPEG (an older picture: PNG).
class ProfilePicture {
  const ProfilePicture({required this.sharp, required this.small, this.full = ''});
  final String sharp;
  final String small;

  /// The same picture larger (up to [ProfilePictures.fullSide] square), for this person's own screens: kept on this
  /// device and never sent. '' where the picture chosen was no larger than [sharp].
  final String full;
}

/// [bytes] (any picture Flutter decodes) as a profile picture: the middle square, as JPEG, at the largest of a few
/// sizes and qualities that fits. Null where it can't be read.
///
/// [crop] is the square of it to keep, as shares of its width and height (0 to 1 each way; lib/ui/people/picture_crop.dart);
/// the middle square where none is given.
Future<ProfilePicture?> profilePictureOf(Uint8List bytes, {ui.Rect? crop}) async {
  // How it is turned, its first frame, a HEIC and the crop's fractions are the engine's; at most 640x640 pixels go on
  // to the core, even of a phone's photo.
  ui.Image? image;
  try {
    final fullSide = core.profileLayout().fullSide;
    final square = await _openSquare(bytes, crop, fullSide);
    image = square.image;
    final side = square.from.width.round().clamp(ProfilePictures.sharpSide, fullSide);
    final rgba = await _pixels(image, square.from, side, side);
    if (rgba == null) return null;
    final made = await core.profileSizes(Uint8List.sublistView(rgba), side);
    if (made == null) return null;
    return ProfilePicture(sharp: base64Encode(made.sharp), small: base64Encode(made.small), full: base64Encode(made.full));
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
  }
}

Future<({ui.Image image, ui.Rect from})> _openSquare(Uint8List bytes, ui.Rect? crop, int largest) async {
  final image = await _opened(bytes, (width, height) {
    final whole = width < height ? width : height;
    final part = crop == null ? 1.0 : (crop.width * width < crop.height * height ? crop.width * width : crop.height * height) / whole;
    final short = whole * part.clamp(0.02, 1.0);
    return short > largest * 2 ? largest * 2 / short : 1.0;
  });
  final ui.Rect from;
  if (crop == null) {
    final side = image.width < image.height ? image.width : image.height;
    from = ui.Rect.fromLTWH((image.width - side) / 2, (image.height - side) / 2, side.toDouble(), side.toDouble());
  } else {
    // The part chosen, square, and inside the picture.
    final w = crop.width * image.width, h = crop.height * image.height;
    final side = (w < h ? w : h).clamp(1.0, (image.width < image.height ? image.width : image.height).toDouble());
    final left = (crop.left * image.width).clamp(0.0, image.width - side), top = (crop.top * image.height).clamp(0.0, image.height - side);
    from = ui.Rect.fromLTWH(left, top, side, side);
  }
  return (image: image, from: from);
}

/// [rgba] as a base64 JPEG of at most [most] characters, at the best of [qualities] that fits.
Future<String?> _packetJpeg(ByteData rgba, int width, int height, List<int> qualities, int most) async {
  final jpg = await core.jpegWithin(rgba: Uint8List.sublistView(rgba), width: width, height: height, qualities: Uint8List.fromList(qualities), most: most ~/ 4 * 3);
  return jpg == null ? null : base64Encode(jpg);
}

/// [bytes] (any picture Flutter decodes) as a profile's banner picture (GMFB-34): a band [ProfilePictures.bannerShape]
/// wide to one high, as base64 JPEG, at the largest of a few widths and qualities that fits [most] characters
/// ([ProfilePictures.bannerMost] where none is given; less where the profile's packet has less room). Null where it
/// can't be read or none fits.
///
/// [crop] is the band of it to keep, as shares of its width and height (lib/ui/people/picture_crop.dart, with its wide
/// window); the middle band where none is given.
Future<String?> bannerPictureOf(Uint8List bytes, {ui.Rect? crop, int? most}) async {
  final layout = core.profileLayout();
  final shape = layout.bannerShape, widths = layout.bannerWidths;
  ui.Image? image;
  try {
    // Opened near the size wanted, as a profile picture is ([_openSquare]).
    image = await _opened(bytes, (width, _) {
      final across = crop == null ? width : (crop.width * width).clamp(1.0, width);
      return across > widths.first * 2 ? widths.first * 2 / across : 1.0;
    });
    final iw = image.width.toDouble(), ih = image.height.toDouble();
    // The part chosen (the whole picture where none was), then the widest band of the shape inside it, about its middle.
    final part = crop == null
        ? ui.Rect.fromLTWH(0, 0, iw, ih)
        : ui.Rect.fromLTWH(crop.left * iw, crop.top * ih, crop.width * iw, crop.height * ih).intersect(ui.Rect.fromLTWH(0, 0, iw, ih));
    if (part.width < 1 || part.height < 1) return null;
    final w = part.width / part.height > shape ? part.height * shape : part.width, h = w / shape;
    final from = ui.Rect.fromLTWH(part.left + (part.width - w) / 2, part.top + (part.height - h) / 2, w, h);
    for (final width in widths) {
      final height = (width / shape).round();
      final rgba = await _pixels(image, from, width, height);
      if (rgba == null) continue;
      final b64 = await _packetJpeg(rgba, width, height, layout.bannerQualities, most ?? layout.bannerMost);
      if (b64 != null) return b64;
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
  }
}

// --- a circle's picture and banner (lib/ui/circles/circle_picture.dart) ----------------------------------------------
//
// Both were made a PNG small
// enough for the circle's manifest, and a PNG of anything with detail in it is large: a photo's banner came out 150
// pixels across and its picture 72. Each is now two things: a stand-in for the manifest, a JPEG (several times the
// pixels in the same room), and the part chosen cut at the picture's own resolution, which goes up as a file.

/// How large [bytes] is as a picture, in its own pixels; null where this device can't read it as one.
Future<ui.Size?> pictureSizeOf(Uint8List bytes) async {
  try {
    if (opensWhole) {
      final whole = await _opened(bytes, (_, _) => 1);
      final size = ui.Size(whole.width.toDouble(), whole.height.toDouble());
      whole.dispose();
      return size.isEmpty ? null : size;
    }
    return await _withDescriptor<ui.Size?>(bytes, (desc) async {
      final size = ui.Size(desc.width.toDouble(), desc.height.toDouble());
      return size.isEmpty ? null : size;
    });
  } catch (_) {
    return null;
  }
}

/// The part of a picture [w] by [h] that is kept: [crop] of it (shares of its width and height; all of it where
/// null), then the widest band [shape] wide to one high inside that, about its middle.
ui.Rect _kept(double w, double h, ui.Rect? crop, double shape) {
  final all = ui.Rect.fromLTWH(0, 0, w, h);
  final part = crop == null ? all : ui.Rect.fromLTWH(crop.left * w, crop.top * h, crop.width * w, crop.height * h).intersect(all);
  if (part.width < 1 || part.height < 1) return ui.Rect.zero;
  final bw = part.width / part.height > shape ? part.height * shape : part.width, bh = bw / shape;
  return ui.Rect.fromLTWH(part.left + (part.width - bw) / 2, part.top + (part.height - bh) / 2, bw, bh);
}

/// [bytes] decoded so that the part kept ([crop], [shape]) is about [across] pixels wide, and no larger than it is:
/// by the platform, which reads a phone's twelve million pixels at the size asked for (in a browser, whole first).
Future<ui.Image> _decodedFor(Uint8List bytes, ui.Rect? crop, double shape, double across) => _opened(bytes, (width, height) {
  final kept = _kept(width, height, crop, shape);
  return kept.width > across ? across / kept.width : 1.0;
});

/// [bytes] (any picture this device reads) as a stand-in for a circle's manifest: the part chosen, [shape] wide to one
/// high, as base64 of at most [most] characters, at the largest of [widths] (pixels across, largest first) that fits.
/// A JPEG, at the best of [qualities] that fits; a PNG where the part kept can be seen through, so a logo keeps its
/// ground. Never made larger than the part kept is. Null where it can't be read or nothing fits.
///
/// [round]: it is drawn under a round window alone (a circle's face), so only what can be seen through inside that
/// round makes it a PNG (core.pictureEncoding); what is clear outside it is black in the JPEG, where nobody sees it.
Future<String?> pictureStandIn(
  Uint8List bytes, {
  ui.Rect? crop,
  required double shape,
  required List<int> widths,
  List<int> qualities = const [84, 74, 64, 54],
  required int most,
  bool round = false,
}) async {
  ui.Image? image;
  try {
    image = await _decodedFor(bytes, crop, shape, widths.first * 2.0);
    final from = _kept(image.width.toDouble(), image.height.toDouble(), crop, shape);
    if (from.isEmpty) return null;
    for (final (:width, :height) in core.pictureAttempts(across: from.width, shape: shape, widths: widths)) {
      final made = await _render(image, from, width, height);
      try {
        final rgba = await made.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
        if (rgba == null) continue;
        final result = await core.pictureEncoding(
          rgba: Uint8List.sublistView(rgba),
          width: width,
          height: height,
          round: round,
          qualities: Uint8List.fromList(qualities),
          most: most,
        );
        if (result == null) continue;
        if (result.jpeg case final jpeg?) return base64Encode(jpeg);
        final png = await made.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) continue;
        final b64 = base64Encode(Uint8List.sublistView(png));
        if (b64.length <= most) return b64;
      } finally {
        made.dispose();
      }
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
  }
}

/// The part of a picture chosen, cut out of it at the picture's own resolution: what goes up as a circle's banner or
/// picture in full. [kind] is its file's ending: `jpg`, `png` for transparency, or the animation format.
class CutPicture {
  const CutPicture({required this.bytes, required this.kind, required this.width, required this.height});
  final Uint8List bytes;
  final String kind;
  final int width, height;
}

/// [bytes] cut to the part chosen ([crop], then the widest band [shape] wide to one high in it): every pixel the
/// picture has there, and nothing made up, so never larger than it is. A picture larger than [mostAcross] pixels
/// across the part is brought down to that (a phone's 12 million pixels as a banner 4000 across is more than any
/// screen shows). A JPEG of quality [quality]; a PNG where it can be seen through. Null where it can't be read.
Future<CutPicture?> cutPictureOf(Uint8List bytes, {ui.Rect? crop, required double shape, required int mostAcross, int quality = 90, bool animate = false}) async {
  ui.Image? image;
  try {
    if (animate) {
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        if (codec.frameCount > 1) return await _animatedCut(bytes, codec, crop, shape, mostAcross);
      } finally {
        codec.dispose();
      }
    }
    image = await _decodedFor(bytes, crop, shape, mostAcross.toDouble());
    final from = _kept(image.width.toDouble(), image.height.toDouble(), crop, shape);
    if (from.isEmpty) return null;
    final (:width, :height) = core.pictureAttempts(across: from.width, shape: shape, widths: [mostAcross]).single;
    final made = await _render(image, from, width, height);
    try {
      final rgba = await made.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      if (rgba == null) return null;
      final result = await core.pictureEncoding(rgba: Uint8List.sublistView(rgba), width: width, height: height, round: false, qualities: Uint8List.fromList([quality]));
      if (result == null) return null;
      if (result.jpeg case final jpeg?) return CutPicture(bytes: jpeg, kind: 'jpg', width: width, height: height);
      final png = await made.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) return null;
      return CutPicture(bytes: Uint8List.sublistView(png), kind: 'png', width: width, height: height);
    } finally {
      made.dispose();
    }
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
  }
}

/// Keep a banner that already fits byte-for-byte, including its frame deltas and exact timing.
/// For a crop, let the engine composite disposal/blending before cutting each frame. Only the
/// selected pixels go to the relay. Stream into the encoder so only one frame is needed at a time.
Future<CutPicture?> _animatedCut(Uint8List bytes, ui.Codec codec, ui.Rect? crop, double shape, int mostAcross) async {
  final limits = core.pictureMotionLimits();
  if (bytes.length > limits.bytes || codec.frameCount > limits.frames) return null;
  final encoder = img.PngEncoder(level: 3)
    ..start(codec.frameCount)
    ..repeat = codec.repetitionCount + 1;
  late int width, height;
  late ui.Rect from;
  for (var i = 0; i < codec.frameCount; i++) {
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      if (i == 0) {
        final w = image.width.toDouble(), h = image.height.toDouble();
        from = _kept(w, h, crop, shape);
        if (from.isEmpty) return null;
        final plan = core.pictureMotionCrop((
          first: bytes.first,
          width: image.width,
          height: image.height,
          across: from.width,
          high: from.height,
          shape: shape,
          most: mostAcross,
          frames: codec.frameCount,
        ));
        if (plan == null) return null;
        width = plan.width;
        height = plan.height;
        if (plan.reuse case final kind?) return CutPicture(bytes: bytes, kind: kind, width: width, height: height);
      }
      final cut = await _render(image, from, width, height, quality: ui.FilterQuality.medium);
      try {
        final data = await cut.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
        if (data == null) return null;
        encoder.addFrame(
          img.Image.fromBytes(
            width: width,
            height: height,
            bytes: data.buffer,
            bytesOffset: data.offsetInBytes,
            numChannels: 4,
            frameDuration: frame.duration.inMilliseconds.clamp(1, 65535),
          ),
        );
        if (encoder.output!.length > limits.bytes) return null;
      } finally {
        cut.dispose();
      }
    } finally {
      image.dispose();
    }
  }
  final result = encoder.finish();
  return result == null ? null : CutPicture(bytes: result, kind: 'apng', width: width, height: height);
}
