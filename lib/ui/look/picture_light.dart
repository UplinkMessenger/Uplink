/// The light of a photo opened large: its own colours, soft, on the dark round it.
///
/// It is made from a few dots of the picture and blurred once, so what is laid down behind the photo is a small image
/// that costs nothing to keep there. It moves and grows with the photo, since it lies on the same sheet.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../sms.dart' show Sms;
import '../dialup/bevel.dart' show isBevelChrome;
import '../motion/motion.dart';
import '../people/person_light.dart' show PersonLight;

class PictureLight extends StatefulWidget {
  const PictureLight({super.key, this.bytes, this.path});

  /// The picture itself, or the file it is in.
  final Uint8List? bytes;
  final String? path;

  /// The longer side of what it is made from, and how far the light goes past the picture, in the same dots.
  static const side = 96.0, past = 56.0;

  /// A light for a picture of this shape, or null for one that can't be read here.
  @visibleForTesting
  static Future<ui.Image?> make({Uint8List? bytes, String? path}) async {
    ui.Image? dots;
    ui.Picture? drawn;
    try {
      final ui.ImmutableBuffer buffer;
      if (bytes != null) {
        buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      } else if (path != null && !Sms.browser) {
        buffer = await ui.ImmutableBuffer.fromUint8List(await File(path).readAsBytes());
      } else {
        return null;
      }
      var wide = 1, tall = 1;
      // instantiateImageCodecWithSize takes ownership of the buffer.
      final codec = await ui.instantiateImageCodecWithSize(buffer, getTargetSize: (w, h) {
        // Twelve dots along its longer side: enough for the sky to be blue at the top and the lamps warm at the foot.
        final k = 12 / math.max(w, h);
        (wide, tall) = (w, h);
        return ui.TargetImageSize(width: math.max(1, (w * k).round()), height: math.max(1, (h * k).round()));
      });
      try {
        dots = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
      final k = side / math.max(wide, tall), size = Size(math.max(6, wide * k), math.max(6, tall * k));
      final all = Offset.zero & Size(size.width + past * 2, size.height + past * 2);
      final recorder = ui.PictureRecorder();
      Canvas(recorder, all).drawImageRect(dots, Offset.zero & Size(dots.width * 1.0, dots.height * 1.0), (Offset.zero & size).translate(past, past).inflate(5), Paint()
        ..filterQuality = FilterQuality.medium
        ..colorFilter = PersonLight.rich(1.45)
        ..imageFilter = ui.ImageFilter.blur(sigmaX: 17, sigmaY: 17, tileMode: TileMode.decal));
      drawn = recorder.endRecording();
      return await drawn.toImage(all.width.round(), all.height.round());
    } catch (_) {
      // One that can't be read here is shown without a light.
      return null;
    } finally {
      dots?.dispose();
      drawn?.dispose();
    }
  }

  @override
  State<PictureLight> createState() => _PictureLightState();
}

class _PictureLightState extends State<PictureLight> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
  ui.Image? _light;

  @override
  void initState() {
    super.initState();
    unawaited(_make());
  }

  Future<void> _make() async {
    final light = await PictureLight.make(bytes: widget.bytes, path: widget.path);
    if (!mounted || light == null) {
      light?.dispose();
      return;
    }
    setState(() => _light = light);
    Pace.still(context) ? _clock.value = 1 : unawaited(_clock.forward());
  }

  @override
  void dispose() {
    _clock.dispose();
    _light?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = _light;
    // A look drawn in bevels and one grey has no light of its own to give.
    if (light == null || isBevelChrome(context.tokens)) return const SizedBox.shrink();
    return IgnorePointer(child: RepaintBoundary(child: CustomPaint(key: const ValueKey('picture-light'), painter: _LightPainter(light, _clock), child: const SizedBox.expand())));
  }
}

class _LightPainter extends CustomPainter {
  _LightPainter(this.light, this.clock) : super(repaint: clock);
  final ui.Image light;
  final Animation<double> clock;

  /// As strong as it gets: seen at a glance beside the photo, and never brighter than it.
  static const strength = .82;

  @override
  void paint(Canvas canvas, Size size) {
    final v = Curves.easeOutCubic.transform(clock.value);
    if (v == 0 || size.isEmpty) return;
    const past = PictureLight.past;
    final k = size.width / (light.width - past * 2), tall = size.height / (light.height - past * 2);
    // It comes out from behind the photo.
    final out = past * (.35 + .65 * v);
    final from = Rect.fromLTWH(0, 0, light.width * 1.0, light.height * 1.0);
    canvas.drawImageRect(light, from, Rect.fromLTRB(-out * k, -out * tall, size.width + out * k, size.height + out * tall), Paint()
      ..filterQuality = FilterQuality.high
      ..color = Color.fromRGBO(0, 0, 0, strength * v));
  }

  @override
  bool shouldRepaint(_LightPainter old) => old.light != light || old.clock != clock;
}
