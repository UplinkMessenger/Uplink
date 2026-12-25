import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;

import '../../perf/memory_policy.dart';

/// One program for each plate or cosmetic asset. Loading a decoration only
/// wakes the widgets waiting for that decoration. Each paint owns its shader.
class FxProgram extends ChangeNotifier {
  FxProgram._(String asset) {
    ui.FragmentProgram.fromAsset(asset).then((program) {
      _program = program;
      notifyListeners();
    }, onError: (Object _) {
      // Leave the static fallback in place without subscribing to the clock.
    });
  }

  static final _loaded = <String, FxProgram>{};
  static FxProgram of(String asset) => _loaded.putIfAbsent(asset, () => FxProgram._(asset));

  ui.FragmentProgram? _program;
  ui.FragmentProgram? get program => _program;
  ui.FragmentShader? shader() => _program?.fragmentShader();
}

/// The worn pieces drawn once a moment and stamped wherever they are shown.
///
/// A nameplate or a frame is drawn from code: blurs, layers, the plate shader. The phone's renderer keeps nothing
/// between frames, so a chat scrolling past twenty of one person's messages drew all of that twenty times a frame. Here
/// each look, at each size, is drawn into a picture once per tick of the app's clock (30 a second; once for good where it
/// is still), and every copy on screen draws that picture: one image a frame each, whatever the piece is made of.
abstract final class FxCache {
  /// How many looks are kept, the oldest let go first.
  static const _keep = 48;

  /// How many bytes of pictures are kept, the oldest let go first: a plate's is under one megabyte, but a profile card's
  /// frame is eight or more, and there is one for each height of card. What the frame being drawn has used stays,
  /// however much it is, or each copy of it would be drawn anew.
  static int get _most => MemoryPolicy.effectBytes;

  /// Current byte ceiling enforced by [FxCache].
  static int get maxBytes => _most;

  static final _held = <Object, ({Object tick, ui.Image image, Duration used})>{};

  /// Off, each copy draws itself as before (for a test that compares the two).
  static bool enabled = true;

  /// How many pictures have been drawn, for a test.
  static int drawn = 0;

  /// How many are held (for a test), and the bytes they take.
  static int get held => _held.length;
  static int _bytes = 0;
  static int get bytes => _bytes;

  static void _release(ui.Image image) {
    _bytes -= image.width * image.height * 4;
    image.dispose();
  }

  /// Draws what [draw] paints across [size] onto [canvas], from the picture held for [look] at [tick] where there is
  /// one, else drawn now at [dpr] pixels a point, [bleed] round the box for what reaches past it.
  static void paint(Canvas canvas, Size size, {required Object look, required Object tick, required double dpr, required EdgeInsets bleed, required void Function(Canvas canvas, Size size) draw}) {
    if (!enabled || size.isEmpty || !dpr.isFinite || dpr <= 0) return draw(canvas, size);
    final key = (look, size, dpr, bleed);
    final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    var held = _held.remove(key);
    if (held == null || held.tick != tick) {
      if (held != null) _release(held.image);
      final out = bleed.inflateRect(Offset.zero & size);
      final w = (out.width * dpr).ceil(), h = (out.height * dpr).ceil();
      if (w <= 0 || h <= 0 || w * h > 4096 * 4096) {
        return draw(canvas, size);
      }
      final recorder = ui.PictureRecorder();
      final c = Canvas(recorder)
        ..scale(dpr)
        ..translate(-out.left, -out.top);
      draw(c, size);
      final picture = recorder.endRecording();
      final image = picture.toImageSync(w, h);
      picture.dispose();
      held = (tick: tick, image: image, used: now);
      drawn++;
      while (_held.length >= _keep || (_held.isNotEmpty && bytes + w * h * 4 > _most && _held.values.first.used != now)) {
        _release(_held.remove(_held.keys.first)!.image);
      }
      _bytes += w * h * 4;
    }
    final img = held.image;
    _held[key] = (tick: held.tick, image: img, used: now);
    final out = bleed.inflateRect(Offset.zero & size);
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      Rect.fromLTWH(out.left, out.top, img.width / dpr, img.height / dpr),
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  /// Lets the oldest pictures go until the cache fits within [limitBytes] (defaults to [MemoryPolicy.effectBytes]).
  static void trim([int? limitBytes]) {
    final limit = limitBytes ?? _most;
    if (limit <= 0) return clear();
    while (_held.isNotEmpty && bytes > limit) {
      _release(_held.remove(_held.keys.first)!.image);
    }
  }

  /// Lets every picture go: the app is put away, memory is short (lib/perf/pictures_away.dart), or a test. What is on the
  /// screen stays there, and is drawn again as it is next painted.
  static void clear() {
    for (final h in _held.values) {
      h.image.dispose();
    }
    _held.clear();
    _bytes = 0;
  }
}
