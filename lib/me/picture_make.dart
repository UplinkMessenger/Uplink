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

/// Decode at the requested dimensions, then frame against the actual codec
/// output. The platform can round or ignore requested sizes.
typedef _Frame = core.PictureFraming Function(int width, int height);

_Frame _frame(core.PictureFit fit, ui.Rect? crop, {double shape = 1, int across = 0}) {
  final area = crop == null ? null : (left: crop.left, top: crop.top, width: crop.width, height: crop.height);
  return (width, height) => core.pictureFraming(width: width, height: height, crop: area, fit: fit, shape: shape, across: across);
}

ui.Rect _rect(core.PictureArea area) => ui.Rect.fromLTWH(area.left, area.top, area.width, area.height);

Future<ui.Image> _opened(Uint8List bytes, _Frame frame) async {
  if (opensWhole) {
    final whole = await _firstFrame(await ui.instantiateImageCodec(bytes));
    final plan = frame(whole.width, whole.height);
    if (plan.whole) return whole;
    try {
      final from = ui.Rect.fromLTWH(0, 0, whole.width.toDouble(), whole.height.toDouble());
      // Medium: from the picture's smaller copies of itself, so a large photo's fine detail doesn't turn to specks.
      return await _render(whole, from, plan.decodeWidth, plan.decodeHeight, quality: ui.FilterQuality.medium);
    } finally {
      whole.dispose();
    }
  }
  // Decoded near the size wanted (a phone's photo is 12 million pixels or more), by the platform.
  return _withDescriptor(bytes, (desc) async {
    final plan = frame(desc.width, desc.height);
    final codec = await desc.instantiateCodec(targetWidth: plan.decodeWidth, targetHeight: plan.decodeHeight);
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
  // Orientation, the first frame and HEIC decoding belong to the engine. At most 640x640 pixels go on
  // to the core, even of a phone's photo.
  ui.Image? image;
  try {
    final frame = _frame(core.PictureFit.square, crop);
    image = await _opened(bytes, frame);
    final plan = frame(image.width, image.height);
    final side = plan.side;
    final rgba = await _pixels(image, _rect(plan.area), side, side);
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

/// [bytes] (any picture Flutter decodes) as a profile's banner picture (GMFB-34): a band [ProfilePictures.bannerShape]
/// wide to one high, as base64 JPEG, at the largest of a few widths and qualities that fits [most] characters
/// ([ProfilePictures.bannerMost] where none is given; less where the profile's packet has less room). Null where it
/// can't be read or none fits.
///
/// [crop] is the band of it to keep, as shares of its width and height (lib/ui/people/picture_crop.dart, with its wide
/// window); the middle band where none is given.
Future<String?> bannerPictureOf(Uint8List bytes, {ui.Rect? crop, int? most}) async {
  final layout = core.profileLayout();
  ui.Image? image;
  try {
    final frame = _frame(core.PictureFit.banner, crop);
    image = await _opened(bytes, frame);
    final from = _rect(frame(image.width, image.height).area);
    if (from.isEmpty) return null;
    final budget = core.profileBannerBytes(most);
    for (final (:width, :height) in core.profileBannerAttempts()) {
      final rgba = await _pixels(image, from, width, height);
      if (rgba == null) continue;
      final jpg = await core.jpegWithin(rgba: Uint8List.sublistView(rgba), width: width, height: height, qualities: layout.bannerQualities, most: budget);
      if (jpg != null) return base64Encode(jpg);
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
      final whole = await _firstFrame(await ui.instantiateImageCodec(bytes));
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
    final frame = _frame(core.PictureFit.manifest, crop, shape: shape, across: widths.first);
    image = await _opened(bytes, frame);
    final from = _rect(frame(image.width, image.height).area);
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
    final frame = _frame(core.PictureFit.cut, crop, shape: shape, across: mostAcross);
    image = await _opened(bytes, frame);
    final from = _rect(frame(image.width, image.height).area);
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
  if (!core.pictureMotionFits(bytes.length, codec.frameCount)) return null;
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
        final fit = _frame(core.PictureFit.cut, crop, shape: shape, across: mostAcross);
        from = _rect(fit(image.width, image.height).area);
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
            frameDuration: core.pictureFrameDuration(frame.duration.inMilliseconds),
          ),
        );
        if (!core.pictureMotionFits(encoder.output!.length, codec.frameCount)) return null;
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
