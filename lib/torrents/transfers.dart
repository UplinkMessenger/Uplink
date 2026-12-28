/// A desktop session uses one private pipe, bound to the same enabled
/// built-in and account for its entire lifetime. The worker owns the queue,
/// metadata, file validity, destination checks and network protocol.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'worker.dart';

export 'worker.dart' show TorrentFailure;

typedef TorrentEntry = ({int index, String path, int bytes});
typedef TorrentSource = ({String path, List<String> components});

class TorrentPreview {
  // Both inspected and created manifests can contain a magnet. Only
  // exports have a private snapshot that can be saved or seeded here.
  TorrentPreview.from(TorrentReply reply, {bool snapshot = false})
      : token = reply['token'] as String,
        name = reply['name'] as String,
        magnet = snapshot ? reply['magnet'] as String : null,
        files = List.unmodifiable([
          for (final f in (reply['files'] as List).cast<TorrentReply>())
            (index: f['index'] as int, path: f['path'] as String, bytes: f['bytes'] as int),
        ]) {
    if (token.isEmpty || files.isEmpty || files.length > 4096 || files.map((f) => f.index).toSet().length != files.length) {
      throw const TorrentFailure('invalid');
    }
  }

  final String token, name;
  final String? magnet;
  final List<TorrentEntry> files;
}

enum TorrentState { checking, downloading, seeding, complete, paused, failed }

class TorrentActivity {
  TorrentActivity.from(TorrentReply data)
      : download = data['downloadBps'] as int,
        upload = data['uploadBps'] as int,
        peers = data['peers'] as int,
        seeders = data['seeders'] as int,
        remaining = data['remainingSeconds'] as int?;

  final int download, upload, peers, seeders;
  final int? remaining;
}

class TorrentJob {
  TorrentJob.from(TorrentReply data)
      : id = data['id'] as String,
        name = data['name'] as String,
        state = TorrentState.values.byName(data['state'] as String),
        bytes = data['bytes'] as int,
        done = data['done'] as int,
        uploaded = data['uploaded'] as int,
        uploadLimit = data['uploadLimit'] as int,
        downloadLimit = data['downloadLimit'] as int,
        seedSeconds = data['seedSeconds'] as int,
        error = data['error'] as String?,
        activity = data['activity'] == null ? null : TorrentActivity.from(data['activity'] as TorrentReply),
        directory = (data['destination'] as TorrentReply?)?['directory'] as String?,
        staged = data['staged'] as bool,
        paths = List.unmodifiable((data['paths'] as List).cast<String>()),
        relativePaths = List.unmodifiable((data['relativePaths'] as List? ?? const []).cast<String>()) {
    if (staged && paths.length != relativePaths.length) {
      throw const TorrentFailure('unsafePath');
    }
  }

  final String id, name;
  final TorrentState state;
  final int bytes, done, uploaded, uploadLimit, downloadLimit, seedSeconds;
  final String? error, directory;
  final TorrentActivity? activity;
  final bool staged;
  final List<String> paths, relativePaths;

  bool get canRelocate => directory != null && paths.isEmpty && !staged &&
      (state == TorrentState.paused || state == TorrentState.failed);

  bool get running => state == TorrentState.checking || state == TorrentState.downloading || state == TorrentState.seeding;
  // A paused seed still has verified paths. It must never need to rejoin
  // the public network just to upload those files to a private space.
  bool get canPublish => staged && paths.isNotEmpty && done == bytes &&
      (state == TorrentState.complete || state == TorrentState.seeding || state == TorrentState.paused);
}

/// Keep the approved request intact from the space/conflict check through Start.
/// A null directory means worker staging. A Files space seed never crosses the pipe.
class TorrentPlan {
  TorrentPlan._(this._request, TorrentReply reply)
      : free = reply['free'] as int,
        bytes = reply['bytes'] as int,
        conflicts = List.unmodifiable((reply['conflicts'] as List).cast<String>());

  final Map<String, Object?> _request;
  final int free, bytes;
  final List<String> conflicts;

  bool get fits => free >= bytes && conflicts.isEmpty;
}

enum TorrentAction { pause, resume, retry, remove }

typedef TorrentLimits = ({int upload, int download, int seedSeconds});

class TorrentTransfers extends ChangeNotifier {
  TorrentTransfers(this._worker, {required bool Function() allowed, required List<Listenable> watch})
      : _allowed = allowed, _watch = watch {
    for (final source in _watch) {
      source.addListener(_check);
    }
  }

  final TorrentWorker _worker;
  final bool Function() _allowed;
  final List<Listenable> _watch;
  bool _closed = false;
  Timer? _next;
  Future<void>? _reading;
  int _revision = 0;
  int _review = 0;
  List<TorrentJob> _jobs = const [];
  List<TorrentJob> get jobs => _jobs;
  String? error;
  bool loaded = false;

  bool get active => !_closed && _allowed();

  void _check() {
    if (!active) close();
  }

  void _requireActive() {
    if (!active) {
      close();
      throw const TorrentFailure('disabled');
    }
  }

  Future<TorrentReply> _send(String op, Map<String, Object?> fields) async {
    _requireActive();
    try {
      final answer = await _worker.request(op, fields);
      _requireActive();
      return answer;
    } on TorrentFailure {
      rethrow;
    } catch (_) {
      throw const TorrentFailure('worker');
    }
  }

  int nextReview() => ++_review;

  Future<void> cancelReview(int reviewId) async {
    await _send('cancelReview', {'reviewId': reviewId});
  }

  Future<TorrentPreview> inspect(String path, {int? reviewId}) async =>
      TorrentPreview.from(await _send('inspect', {'path': path, 'reviewId': ?reviewId}));

  Future<TorrentPreview> lookup(String magnet, {required bool consent, int? reviewId}) async {
    if (!consent) throw const TorrentFailure('consent');
    return TorrentPreview.from(await _send('inspect', {'magnet': magnet, 'consent': true, 'reviewId': ?reviewId}));
  }

  Future<TorrentPreview> snapshot({String? source, List<TorrentSource>? sourceFiles, String? name, int? reviewId}) async {
    if ((source == null) == (sourceFiles == null)) throw const TorrentFailure('invalid');
    return TorrentPreview.from(await _send('export', {
      'source': ?source, 'name': ?name, 'reviewId': ?reviewId,
      if (sourceFiles != null)
        'sources': [for (final f in sourceFiles) {'path': f.path, 'components': f.components}],
      'consent': false, 'seedSeconds': 0, 'uploadLimit': 0, 'downloadLimit': 0,
    }), snapshot: true);
  }

  Future<TorrentPlan> preflight(TorrentPreview preview, Iterable<int> selected, {String? directory, String? saveAs}) async {
    final request = <String, Object?>{
      'token': preview.token, 'selected': List<int>.unmodifiable(selected), 'directory': directory, 'saveAs': ?saveAs,
    };
    return TorrentPlan._(request, await _send('preflight', request));
  }

  Map<String, Object> _network(TorrentLimits limits) => {
    'consent': true, 'uploadLimit': limits.upload, 'downloadLimit': limits.download, 'seedSeconds': limits.seedSeconds,
  };

  Future<TorrentJob> start(TorrentPlan plan, TorrentLimits limits, {required bool consent}) async {
    if (!consent) throw const TorrentFailure('consent');
    if (!plan.fits) throw TorrentFailure(plan.conflicts.isEmpty ? 'noSpace' : 'conflict');
    final reply = await _send('start', {...plan._request, ..._network(limits)});
    return _record(reply);
  }

  Future<void> save(TorrentPreview preview, String path) async {
    await _send('export', {
      'token': preview.token, 'path': path, 'consent': false, 'seedSeconds': 0, 'uploadLimit': 0, 'downloadLimit': 0,
    });
  }

  Future<void> discard(TorrentPreview preview) async {
    await _send('discard', {'token': preview.token});
  }

  Future<TorrentJob> seed(TorrentPreview preview, TorrentLimits limits, {required bool consent}) async {
    if (!consent || limits.seedSeconds <= 0) throw const TorrentFailure('consent');
    return _record(await _send('export', {'token': preview.token, ..._network(limits)}));
  }

  TorrentJob _record(TorrentReply reply) {
    final job = TorrentJob.from(reply['job'] as TorrentReply);
    _revision++;
    _jobs = [job, for (final other in _jobs) if (other.id != job.id) other];
    error = null;
    notifyListeners();
    _poll();
    return job;
  }

  Future<void> control(String id, TorrentAction action) async {
    await _send(action.name, {'job': id});
    await _reload(id, remove: action == TorrentAction.remove);
  }

  Future<void> relocate(String id, String directory) async {
    await _send('relocate', {'job': id, 'directory': directory});
    await _reload(id);
  }

  Future<void> _reload(String id, {bool remove = false}) async {
    // A jobs request sent before a change may still be in flight.
    _revision++;
    if (remove) {
      _jobs = [for (final other in _jobs) if (other.id != id) other];
      notifyListeners();
    }
    await _reading;
    await refresh();
  }

  Future<void> refresh() => _reading ??= _refresh().whenComplete(() => _reading = null);

  Future<void> _refresh() async {
    _next?.cancel();
    final version = _revision;
    try {
      final reply = await _send('jobs', {});
      if (version != _revision) return;
      _jobs = [for (final item in (reply['jobs'] as List).cast<TorrentReply>()) TorrentJob.from(item)];
      error = null;
    } catch (e) {
      if (_closed || version != _revision) return;
      error = e is TorrentFailure ? e.code : 'worker';
    }
    loaded = true;
    notifyListeners();
    _poll();
  }

  void _poll() {
    _next?.cancel();
    if (_closed || error != null || !_jobs.any((j) => j.running)) return;
    _next = Timer(const Duration(seconds: 1), () => unawaited(refresh()));
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _revision++;
    _next?.cancel();
    for (final source in _watch) {
      source.removeListener(_check);
    }
    unawaited(_worker.close());
    _jobs = const [];
    error = 'disabled';
    notifyListeners();
  }

  @override
  void dispose() {
    close();
    super.dispose();
  }
}
