/// A picture's tile in a Files space's grid: the picture itself, sharp at the tile's size, over the small one its list
/// entry carries (160 pixels across at most, which a tile stretched).
library;

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../files_store.dart';
import '../../voice/voice.dart' show VoiceChannel;
import '../../ui/common/skeleton.dart' show SkeletonPicture;
import 'file_badge.dart';
import 'held_picture.dart';

/// [file]'s own copy where it is on this device, else brought down once through the store's ordinary download while its
/// tile is drawn, as a chat's pictures are: large originals wait to
/// be opened. Until it is here, and where it can't be had, its small picture stands.
class TilePicture extends StatefulWidget {
  const TilePicture({super.key, required this.channel, required this.file, required this.store});
  final VoiceChannel channel;
  final SpaceFile file;
  final FilesStore store;

  @override
  State<TilePicture> createState() => _TilePictureState();
}

class _TilePictureState extends State<TilePicture> {
  /// Tiles whose picture isn't here yet, two brought down at a time (each is read several pieces at once already). One
  /// scrolled away before its turn is taken out, so passing a long grid doesn't bring down all of it.
  static final _waiting = Queue<_TilePictureState>();
  static int _running = 0;

  /// Files the relay no longer has, or that came down wrong: not asked for again each time they scroll into view.
  static final _gone = Expando<Set<(String, String)>>();
  int _generation = 0;

  ImageProvider? _picture;
  bool _coming = false;

  /// [_picture] has been drawn: it stays while it is decoded again for another size, rather than the small one between.
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _find(ask: true);
  }

  @override
  void didUpdateWidget(TilePicture old) {
    super.didUpdateWidget(old);
    if (old.file.id != widget.file.id || old.channel.seed != widget.channel.seed || !identical(old.store, widget.store)) {
      _generation++;
      _waiting.remove(this);
      _picture = null;
      _coming = _shown = false;
      _find(ask: true);
    } else if (!_coming && (_picture == null || widget.store.browser || old.file.name != widget.file.name)) {
      // Opened or saved meanwhile, or its copy renamed with it (or, in a browser, held anew elsewhere in the tab): only
      // looked for, never asked for again by a rebuild.
      _find(ask: false);
    }
  }

  @override
  void dispose() {
    _waiting.remove(this);
    super.dispose();
  }

  void _find({required bool ask}) {
    final f = widget.file, store = widget.store;
    final path = ask ? store.cached(f) : store.cachedSeen(f);
    if (path != null && !store.browser) {
      _picture = FileImage(File(path));
      return;
    }
    if (path != null) {
      _picture = HeldPicture(path);
      return;
    }
    final wait = core.filesPictureWait(
      name: f.name, mime: f.mime, size: f.size, browser: store.browser, ask: ask, inspector: false,
      missing: _gone[store]?.contains((widget.channel.seed, f.id)) ?? false,
    );
    if (wait == null) return;
    _coming = true;
    _waiting.add(this);
    // After this build: the store tells its listeners, this grid among them, that a download has begun.
    scheduleMicrotask(_next);
  }

  static void _next() {
    final slots = core.filesThumbSlots(_running, _waiting.length);
    for (var i = 0; i < slots && _waiting.isNotEmpty; i++) {
      final tile = _waiting.removeFirst();
      _running++;
      unawaited(tile._bring().whenComplete(() {
        _running--;
        _next();
      }));
    }
  }

  Future<void> _bring() async {
    final f = widget.file, store = widget.store;
    final generation = _generation, channel = widget.channel;
    ImageProvider? picture;
    try {
      final path = await store.fetch(channel, f);
      if (!mounted || generation != _generation) return;
      if (store.browser) {
        picture = HeldPicture(path);
      } else {
        // By the name it has now, in case it was renamed on its way.
        picture = FileImage(File(store.cached(widget.file) ?? path));
      }
    } on FilesError catch (e) {
      if (core.filesTileMissing(e.status)) {
        (_gone[store] ??= <(String, String)>{}).add((channel.seed, f.id));
      }
    } catch (_) {
      // Out of reach: the small picture stands, and the tile asks again the next time it scrolls into view.
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _picture = picture;
      _coming = false;
    });
  }

  /// [picture] decoded only as large as it takes to cover [box], in steps so that dragging the window's edge doesn't
  /// decode it for every pixel.
  ImageProvider _sized(ImageProvider picture, BoxConstraints box, double ratio) {
    final f = widget.file;
    final w = box.maxWidth * ratio, h = box.maxHeight * ratio;
    final shape = f.width > 0 && f.height > 0 ? f.width / f.height : null;
    int px(double v) => ((v / 128).ceil() * 128).clamp(128, 4096);
    return ResizeImage(picture, policy: ResizeImagePolicy.fit,
      width: px(shape == null ? math.max(w, h) * 2 : math.max(w, h * shape)),
      height: px(shape == null ? math.max(w, h) * 2 : math.max(h, w / shape)));
  }

  @override
  Widget build(BuildContext context) {
    final picture = _picture;
    final small = widget.file.thumb == null && (_coming || picture != null) ? const SkeletonPicture() : FileTilePicture(file: widget.file);
    if (picture == null) return small;
    return LayoutBuilder(
      builder: (context, box) => Image(
        key: ValueKey('tile-original-${widget.file.id}'),
        image: _sized(picture, box, MediaQuery.devicePixelRatioOf(context)),
        width: box.maxWidth,
        height: box.maxHeight,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        frameBuilder: (_, child, frame, _) => (_shown = _shown || frame != null) ? child : small,
        errorBuilder: (_, _, _) => FileTilePicture(file: widget.file),
      ),
    );
  }
}
