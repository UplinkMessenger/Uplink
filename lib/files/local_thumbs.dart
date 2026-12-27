/// Small pictures made here for files in a Files space that came without one: a picture or GIF sent from a device that
/// made none, or bigger than one is made for at upload, and every video sent before videos had one. Once the file's
/// own copy is on this device, its preview is made from it (a picture's first frame, a video's frame from its first
/// minute) and kept beside that copy, so it is made once. Never sent anywhere: the others make their own.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'files_store.dart';

/// A file's list row and grid tile share one job. Only those views are
/// notified when its picture arrives.
class LocalThumbs {
  LocalThumbs._();
  static final instance = LocalThumbs._();

  final Map<String, Uint8List?> _made = {};
  final _waiting = Queue<({SpaceFile file, File kept, String? source})>();
  final _pending = <String, Completer<Uint8List?>>{};

  /// Files with no preview kept and no copy here to make one from, as the disk last said. Only [_make] keeps one, and
  /// only from a copy, so there is nothing to look for until there is a copy.
  final _absent = <String>{};
  int _running = 0;

  /// Embedded and previously generated pictures are available synchronously.
  /// A file still on the server keeps its ordinary file badge.
  FutureOr<Uint8List?> of(SpaceFile f) {
    if (f.thumb != null) return f.thumb;
    if (_made.containsKey(f.id)) return _made[f.id];
    final pending = _pending[f.id], store = FilesStore.instance;
    core.FileThumbLoad lookup([bool? cached]) => core.filesThumbLookup(
      kind: f.kind.index, size: f.size, pending: pending != null, browser: store.browser, absent: _absent.contains(f.id), cached: cached,
    );
    var action = lookup();
    if (action == core.FileThumbLoad.wait) return pending!.future;
    if (action == core.FileThumbLoad.checkCache) action = lookup(store.cachedSeen(f) != null);
    if (action != core.FileThumbLoad.inspect) return null;
    final kept = _keptFile(f);
    if (kept == null) return null;
    final onDisk = kept.existsSync();
    final source = onDisk ? null : FilesStore.instance.cached(f);
    if (core.filesThumbRead(onDisk, source != null) == core.FileThumbLoad.absent) {
      _absent.add(f.id);
      return null;
    }
    final job = _pending[f.id] = Completer<Uint8List?>();
    _waiting.add((file: f, kept: kept, source: source));
    _next();
    return job.future;
  }

  /// Where [f]'s made preview is kept: beside its copy's folder, as its part file is.
  File? _keptFile(SpaceFile f) {
    try {
      final copy = File(FilesStore.instance.cachedPath(f));
      return File(core.filesThumbPath(copy.parent.parent.path, f.id));
    } catch (_) {
      return null;
    }
  }

  /// Two at a time, so a folder of videos does not start a player each at once.
  void _next() {
    final slots = core.filesThumbSlots(_running, _waiting.length);
    for (var i = 0; i < slots; i++) {
      final next = _waiting.removeFirst();
      _running++;
      unawaited(_make(next.file, next.kept, next.source, _pending[next.file.id]!));
    }
  }

  Future<void> _make(SpaceFile f, File kept, String? source, Completer<Uint8List?> job) async {
    Uint8List? bytes;
    bool tried = false;
    try {
      if (source == null) {
        try {
          bytes = await kept.readAsBytes();
          if (bytes.isEmpty) bytes = null;
        } on FileSystemException {
          // A missing preview can be made again from the downloaded file.
        }
      }
      if (bytes == null && !job.isCompleted) {
        final path = source ?? FilesStore.instance.cached(f);
        if (path == null) return;
        tried = true;
        bytes = (await FilesStore.thumbnailOfFile(path, f.kind))?.png;
        if (bytes != null && !job.isCompleted) await kept.writeAsBytes(bytes);
      }
    } catch (_) {
      // A preview is optional. A failed cache write still leaves usable bytes.
    } finally {
      if (!job.isCompleted) {
        if (core.filesThumbKeep(tried, bytes != null)) _made[f.id] = bytes;
        _pending.remove(f.id);
        job.complete(bytes);
      }
      _running--;
      _next();
    }
  }

  @visibleForTesting
  void reset() {
    _made.clear();
    _absent.clear();
    _waiting.clear();
    for (final job in _pending.values) {
      job.complete(null);
    }
    _pending.clear();
  }
}
