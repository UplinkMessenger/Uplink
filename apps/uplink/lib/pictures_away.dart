import 'dart:async';

import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/widgets.dart';

import 'app_seen.dart';
import 'kit/picture_decode.dart';
import 'ui/fx_cache.dart';
import 'ui/name_raster_cache.dart';

/// Lets decoded pictures go while the app can't be seen.
///
/// Flutter keeps up to 100 MB of pictures decoded, so that one scrolled back to is there at once, and kept them for as
/// long as the app was put away. No computer and no browser asks an app for memory. An Android phone and an iPhone do,
/// each time the app is put away, and Flutter then empties its cache; but it gives a picture's memory back only after
/// the next frame, and none is drawn of an app nobody can see, so all of it stayed until the app was opened again.
///
/// So the older pictures go once the app has been away for [after], and where pictures are let go a frame is run for
/// it. Those on the screen stay as they are; an older one is decoded again when it is scrolled back to. The pictures
/// that worn plates and frames are kept as ([FxCache]) go with them, all of them: they are drawn, not decoded.
class PicturesAway with WidgetsBindingObserver {
  PicturesAway._();
  static PicturesAway? _started;

  /// How long the app is away before its older pictures go: a look at something else costs none of them.
  static const after = Duration(minutes: 5);

  /// How many bytes of the newest stay: a screen or two of them.
  static const most = 16 << 20;

  /// The time away being counted, or done; null while the app can be seen.
  Timer? _away;

  /// Said as the app starts. Said again (a paired iPhone's start goes on as a computer's), it does nothing.
  static void start() {
    if (_started == null) WidgetsBinding.instance.addObserver(_started = PicturesAway._());
  }

  @visibleForTesting
  static bool get started => _started != null;

  /// For a test: as if it had never been started.
  @visibleForTesting
  static void stop() {
    if (_started case final it?) {
      WidgetsBinding.instance.removeObserver(it);
      it._away?.cancel();
    }
    _started = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (AppSeen.seenIn(state)) {
      _away?.cancel();
      _away = null;
    } else {
      // Once: hidden is followed by paused on a phone.
      _away ??= Timer(after, _trim);
    }
  }

  void _clearRetained() {
    clearPictureBytes();
    NameRasterCache.masks.clear();
    NameRasterCache.litNames.clear();
  }

  void _trim() {
    _clearRetained();
    final cache = PaintingBinding.instance.imageCache;
    if (cache.currentSizeBytes <= most) return FxCache.clear();
    final limit = cache.maximumSizeBytes;
    cache
      ..maximumSizeBytes = most
      ..maximumSizeBytes = limit;
    _free();
  }

  /// Flutter has emptied its cache. Asked for a frame even where they have not stopped: an iPhone says this just before
  /// they do.
  @override
  void didHaveMemoryPressure() {
    _clearRetained();
    _free();
  }

  /// Runs the frame after which the pictures let go are disposed of (none where one is being drawn as it is). [FxCache]
  /// is emptied at its end, not before it: an iPhone's app put away can draw no picture, and a piece painted in that
  /// frame would keep an empty one.
  void _free() => SchedulerBinding.instance
    ..addPostFrameCallback((_) => FxCache.clear())
    ..scheduleWarmUpFrame();
}
