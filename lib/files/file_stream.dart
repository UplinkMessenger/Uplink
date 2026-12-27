import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../app_core.dart';
import 'files_api.dart';
import 'files_model.dart';
import 'received_file.dart' show markFromInternet;

/// The sealed bytes [start] to [end] (inclusive) of a file's blob on the relay, as they come: FilesApi.read in the app.
typedef SealedRead = Future<Stream<List<int>>> Function(int start, int end);

/// Something a player can be pointed at before the whole of it is here (lib/ui/calls/video_screen.dart): an address to play
/// from, how much of it is already on this device, and the whole file when another app needs it.
abstract class StreamedMedia {
  /// The address the player opens. Throws a [FilesError] where it can't be served.
  Future<String> open();

  /// The parts already on this device, each as fractions of the whole (start, end): shown on the scrubber where the
  /// player says nothing of its own buffer.
  List<(double, double)> held();

  /// Told whenever [held] grows or the stream fails.
  Listenable get changes;

  /// Why it stopped serving (the relay away, a chunk that didn't open), or null.
  String? get failure;

  /// The whole file on this device (for another app to open), brought down where it isn't; [progress] says how many
  /// plain bytes are here as it comes.
  Future<String> whole(void Function(int done, int size) progress);

  /// Let go by whoever was given it.
  void close();
}

/// A Files-space file served to the app's own player as it comes down.
///
/// - A small HTTP server on 127.0.0.1, on a port the system picks, answers only paths that start with a random token
///   of 128 bits made for this stream: another app on the device can reach the port, but can't guess the address.
/// - It answers Range requests (206, Content-Range, HEAD) as any file server does, so ExoPlayer, AVFoundation and
///   libmpv seek in it as they would in a file on a website. For each range it works out which sealed chunks
///   (packages/crypto/lib/file_seal.dart) hold those bytes, asks the relay for only those with a ranged read, opens each here (its
///   tag checked, so a changed, moved or short chunk is refused, never played), and writes out the plain slice. The
///   relay sees what it always has: sealed chunks.
/// - Each chunk opened is kept on disk beside the app's downloads (`<id>.stream`, written in the order chunks come,
///   with `<id>.chunks` saying where each is), so seeking back or watching again asks for nothing. A few megabytes
///   past where the player is are fetched ahead of it ([readAhead]).
/// - Once every chunk is here the file is put together as the ordinary download (FilesStore.cachedPath), checked
///   against its SHA-256 as a download is, so Save and Open use it afterwards without bringing it down again.
/// - Kept partial files are bounded by the store ([trimPartials]): the oldest go first, as a new stream starts.
class FileStream implements StreamedMedia {
  FileStream({
    required this.file,
    required this.cacheDir,
    required this.assembledPath,
    required SealedRead read,
    AppCore? seat,
    this.readAhead = 8 << 20,
    this.runChunks = 16,
    this.onWhole,
    this.onClosed,
    this.trimPartials,
  }) : _read = read, _given = seat;

  final SpaceFile file;
  final Directory cacheDir;

  /// Where the whole file goes once put together: the store's ordinary download.
  final String assembledPath;
  final SealedRead _read;

  /// How far past where the player is reading to fetch before it asks: 8 MB is a few seconds of a big video, and a
  /// couple of requests to the relay.
  final int readAhead;

  /// The most chunks asked of the relay in one request (16 is 4 MB): fewer round trips, still soon to start.
  final int runChunks;

  /// Told once the file is whole on the device (the store lets its list know), and once it is let go.
  final void Function(String path)? onWhole;
  final VoidCallback? onClosed;

  /// Lets go of what other files' partial streams keep on disk beyond the store's bounds (FileCacheManager.trimStreams):
  /// a store knows every active player, including streams opened during a scan.
  final Future<void> Function()? trimPartials;

  // A chunk's plain size and how many the file has; then where the chunks opened so far are kept, and the index
  // that says which slot each is in.
  int get _chunk => file.chunk;
  late final _shape = core.streamShape(file.size, _chunk)!;
  int get _count => _shape.chunks;
  int _length(int i) => core.streamBytes(size: file.size, chunk: _chunk, index: i)!;
  String get dataPath => '${cacheDir.path}/${file.id}.stream';
  String get indexPath => '${cacheDir.path}/${file.id}.chunks';

  final _changes = _Changes();
  @override
  Listenable get changes => _changes;

  String? _failure;
  @override
  String? get failure => _failure;

  /// Slots mirror acknowledged writes so the file handle can read without a round trip.
  Int32List? _slots;
  core.StreamProgress? _progress;
  final AppCore? _given;
  late final AppCore _seat = _given ?? AppCore();
  late final int _handle = _seat.fileHandle();
  core.CorePart? _part;
  late Future<core.StreamOpened?> _begun;
  int _generation = 0;

  void _cancelAll() {
    for (final run in _runs.values) {
      run.cancel();
    }
    _runs.clear();
  }

  void _begin(core.Core running) {
    _generation++;
    _cancelAll();
    final data = File(dataPath), index = File(indexPath);
    final present = _whole == null && index.existsSync() && data.existsSync() && index.lengthSync() == _shape.indexSize;
    _begun = running.streamBegin(
      handle: _handle,
      size: file.size,
      chunk: _chunk,
      lot: runChunks,
      ahead: readAhead,
      index: present ? index.readAsBytesSync() : Uint8List(0),
      data: present ? data.lengthSync() : 0,
    );
    _begun.ignore();
  }

  Future<core.StreamOpened> _resume() async {
    final generation = _generation;
    final opened = await _begun;
    if (opened == null || generation != _generation || _stopped) throw FilesError(-1, 'Stopped.');
    final slots = Int32List(_count)..fillRange(0, _count, -1);
    for (final item in opened.slots) {
      slots[item.chunk] = item.slot;
    }
    _slots = slots;
    _progress = opened.view;
    return opened;
  }

  RandomAccessFile? _data;
  RandomAccessFile? _index;

  /// The whole file, once it is: read from there from then on, chunk i at slot i.
  String? _whole;
  Future<void>? _loaded;
  Future<void>? _assembling;

  /// Chunks on their way: done once each is on disk.
  final _runs = <int, _InFlightRun>{};

  /// Small bounded in-memory chunk LRU cache (LRU at front, MRU at back) so immediate reads after a fetch avoid
  /// a redundant locked disk re-read.
  final LinkedHashMap<int, Uint8List> _ramCache = LinkedHashMap<int, Uint8List>();
  int? _cursor;

  /// File work one thing at a time: a chunk written, read, or the whole put together.
  Future<void> _lock = Future.value();
  Future<T> _locked<T>(Future<T> Function() work) {
    final next = _lock.then((_) => work());
    _lock = next.then((_) {}, onError: (_) {});
    return next;
  }

  // The local server and the secret first part of its paths, once [open] has made them.
  HttpServer? _server;
  String? _token;

  // How many hold the stream ([hold], [close]) and how many [whole]s are under way: it shuts once both are none.
  int _users = 1;
  int _wholes = 0;
  bool _closed = false;
  bool get closed => _closed;
  bool get _stopped => _closed && _wholes == 0;

  /// How many requests the relay has been sent, for a test.
  @visibleForTesting
  int fetches = 0;

  /// How many contiguous write batches have been flushed to disk, for tests.
  @visibleForTesting
  int diskWriteBatches = 0;

  /// How many chunk reads hit disk vs the in-memory chunk LRU cache, for tests.
  @visibleForTesting
  int diskReads = 0;
  @visibleForTesting
  int ramHits = 0;

  /// Held once more: let go with [close] as many times.
  void hold() => _users++;

  // --- what is here --------------------------------------------------------------------------------------------------

  /// Finds what is on this device, once: the whole file where it came down before, else what an earlier stream of it
  /// kept.
  Future<void> _load() => _loaded ??= _loadNow();

  Future<void> _loadNow() async {
    if (File(assembledPath).existsSync()) {
      await _useWhole(assembledPath);
      return;
    }
    await cacheDir.create(recursive: true);
    if (_stopped) throw FilesError(-1, 'Stopped.');
    final index = File(indexPath), data = File(dataPath);
    _seat.running.add(_part = core.CorePart(begin: (running) {
      if (_whole != null || _stopped) return;
      final restart = _generation != 0;
      _begin(running);
      if (restart) _resume().ignore();
    }));
    final opened = await _resume();
    if (!opened.valid) {
      _deleteQuietly(indexPath);
      _deleteQuietly(dataPath);
    }
    _data = await data.open(mode: FileMode.append);
    _index = await index.open(mode: FileMode.append);
    if (await _index!.length() != _shape.indexSize) {
      await _index!.truncate(0);
      await _index!.setPosition(0);
      await _index!.writeFrom(Uint8List(_shape.indexSize)..fillRange(0, _shape.indexSize, 0xff));
    }
    // Touched, so the oldest kept streams go first, and others' kept beyond the bound go now.
    try {
      data.setLastModifiedSync(DateTime.now());
    } catch (_) {}
    if (trimPartials case final trim?) unawaited(trim().catchError((Object _) {}));
    if (_stopped) {
      await _data?.close();
      await _index?.close();
      _data = null;
      _index = null;
      return;
    }
    if (_progress!.complete) await _assemble();
  }

  /// Reads from the finished file at [path] from now on: every chunk is here, chunk i at slot i.
  Future<void> _useWhole(String path) async {
    _whole = path;
    final n = _count;
    _slots = Int32List.fromList(List.generate(n, (i) => i));
    _progress = null;
    await _data?.close();
    await _index?.close();
    _index = null;
    _data = await File(path).open();
  }

  bool _here(int i) => _slots![i] >= 0;

  @override
  List<(double, double)> held() {
    if (file.size <= 0) return const [];
    if (_whole != null) return const [(0.0, 1.0)];
    return [for (final span in _progress?.held ?? const <core.StreamSpan>[]) (span.first / file.size, (span.last + 1) / file.size)];
  }

  /// How many plain bytes are here.
  int get haveBytes => _whole == null ? _progress?.bytes ?? 0 : file.size;

  // --- bringing chunks down ------------------------------------------------------------------------------------------

  Uint8List? _ramGet(int i) {
    final bytes = _ramCache.remove(i);
    if (bytes == null) return null;
    _ramCache[i] = bytes;
    return bytes;
  }

  void _cacheRun(int first, int last, Uint8List plain, {bool direct = false}) {
    final plan = core.streamCache(held: _ramCache.keys.toList(), cursor: direct ? null : _cursor, first: first, last: last);
    for (final k in plan.discard) {
      _ramCache.remove(k);
    }
    for (final k in plan.insert) {
      final offset = (k - first) * _chunk;
      final len = _length(k);
      _ramCache.remove(k);
      _ramCache[k] = first == last ? plain : plain.sublist(offset, offset + len);
    }
  }

  /// Chunk [i], here: from the RAM cache or disk, or brought down first (with the chunks after it, up to [upTo], in
  /// one request).
  Future<Uint8List> _chunkAt(int i, {int? upTo}) async {
    _cursor = i;
    final cached = _ramGet(i);
    if (cached != null && _here(i)) {
      ramHits++;
      return cached;
    }
    await _ensure(i, upTo: upTo ?? _count - 1);
    final afterFetch = _ramGet(i);
    if (afterFetch != null && _here(i)) {
      ramHits++;
      return afterFetch;
    }
    final bytes = await _locked(() async {
      final raf = _data;
      if (raf == null) throw FilesError(-1, 'Stopped.');
      final slot = _slots![i];
      if (slot < 0) throw FilesError(-2, 'A kept part of the file is short.');
      diskReads++;
      await raf.setPosition(slot * _chunk);
      final want = _length(i);
      final read = await raf.read(want);
      if (read.length != want) throw FilesError(-2, 'A kept part of the file is short.');
      return read;
    });
    _cacheRun(i, i, bytes, direct: true);
    return bytes;
  }

  /// The core owns requests and waiters. This map holds only the associated network subscriptions.
  Future<void> _ensure(int i, {required int upTo}) async {
    if (_here(i)) return;
    final generation = _generation;
    final request = await _seat.running.streamNeed(handle: _handle, first: i, through: upTo);
    if (request == null || _stopped || generation != _generation) throw FilesError(-1, 'Stopped.');
    if (request.fetch case final fetch?) return _launch(fetch);
    if (request.wait case final id?) {
      final run = _runs[id];
      if (run != null) return run.future;
      if (!_here(i)) return _ensure(i, upTo: upTo);
    }
  }

  Future<void> _launch(core.StreamFetch fetch) {
    final run = _InFlightRun(fetch);
    _runs[fetch.number] = run;
    run.future = _fetchRun(run).whenComplete(() async {
      if (!identical(_runs[fetch.number], run)) return;
      try {
        await _seat.running.streamFinished(_handle, fetch.number);
      } finally {
        if (identical(_runs[fetch.number], run)) _runs.remove(fetch.number);
      }
    });
    return run.future;
  }

  Future<void> _cancelStaleReadAhead(int target) async {
    if (_whole != null || _stopped) return;
    final generation = _generation;
    final cancel = await _seat.running.streamSeek(handle: _handle, target: target, saving: _wholes > 0);
    if (generation == _generation) {
      for (final id in cancel) {
        _runs.remove(id)?.cancel();
      }
    }
  }

  Future<Uint8List> _readStream(Stream<List<int>> stream, int want, _InFlightRun run) async {
    final b = BytesBuilder(copy: false);
    final done = Completer<void>();
    Object? streamError;
    StackTrace? streamStack;
    late final StreamSubscription<List<int>> sub;
    sub = stream.listen(
      (piece) {
        if (run.cancelled || done.isCompleted) return;
        b.add(piece);
        if (b.length > want) {
          unawaited(sub.cancel().catchError((Object _) {}));
          if (!done.isCompleted) done.complete();
        }
      },
      onError: (Object e, StackTrace st) {
        if (done.isCompleted) return;
        streamError = e;
        streamStack = st;
        done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    run.attach(sub, done);
    try {
      await done.future;
    } finally {
      run.detach();
    }
    if (run.cancelled) throw FilesError(-1, 'Stopped.');
    if (streamError != null) Error.throwWithStackTrace(streamError!, streamStack ?? StackTrace.current);
    return b.takeBytes();
  }

  Future<void> _delayOrCancel(Duration d, _InFlightRun run) async {
    if (run.cancelled) return;
    final done = Completer<void>();
    final timer = Timer(d, () {
      if (!done.isCompleted) done.complete();
    });
    unawaited(run.onCancel.then((_) {
      if (!done.isCompleted) done.complete();
    }));
    try {
      await done.future;
    } finally {
      timer.cancel();
    }
  }

  /// Brings the chunks in [run] down in one ranged read, opens them, and writes contiguous runs to the data file
  /// before updating the index.
  Future<void> _fetchRun(_InFlightRun run) async {
    final first = run.first, last = run.last;
    final start = run.fetch.start, end = run.fetch.end;
    final wantBytes = run.fetch.length;
    Uint8List? sealed;
    while (true) {
      if (run.cancelled || _stopped) throw FilesError(-1, 'Stopped.');
      final int pause;
      try {
        fetches++;
        final streamFuture = _read(start, end);
        unawaited(streamFuture.then<void>(
          (s) {
            if (run.cancelled) {
              final sub = s.listen((_) {}, onError: (Object _) {});
              unawaited(sub.cancel().catchError((Object _) {}));
            }
          },
          onError: (Object _) {},
        ));
        final stream = await Future.any<Stream<List<int>>?>([
          streamFuture,
          run.onCancel.then<Stream<List<int>>?>((_) => null),
        ]);
        if (stream == null || run.cancelled) {
          if (stream != null) {
            final sub = stream.listen((_) {}, onError: (Object _) {});
            unawaited(sub.cancel().catchError((Object _) {}));
          }
          throw FilesError(-1, 'Stopped.');
        }
        sealed = await _readStream(stream, wantBytes, run);
        if (sealed.length != wantBytes) throw FilesError(0, 'The file came down short.');
        break;
      } catch (e) {
        if (run.cancelled || _stopped) throw FilesError(-1, 'Stopped.');
        final error = e is FilesError ? e : FilesError(0, '$e');
        final wait = await _seat.running.streamRetry(handle: _handle, number: run.fetch.number, status: error.status);
        if (run.cancelled || _stopped) throw FilesError(-1, 'Stopped.');
        if (wait == null) {
          _fail(error.message);
          throw error;
        }
        pause = wait;
      }
      await _delayOrCancel(Duration(milliseconds: pause), run);
      if (run.cancelled || _stopped) throw FilesError(-1, 'Stopped.');
    }
    if (run.cancelled || _stopped) throw FilesError(-1, 'Stopped.');
    final plain = await core.openChunks(file: file.sealed, first: first, sealed: sealed);
    if (run.cancelled || _stopped) throw FilesError(-1, 'Stopped.');
    if (plain == null) {
      const why = 'The file didn\'t open: it was changed on the way, or isn\'t whole.';
      _fail(why);
      throw FilesError(-2, why);
    }
    await _locked(() async {
      final raf = _data, index = _index;
      if (_whole != null || raf == null || index == null || run.cancelled || _stopped) return;
      while (!run.cancelled && !_stopped) {
        final plan = await _seat.running.streamWrite(_handle, run.fetch.number);
        if (plan == null || run.cancelled || _stopped) break;
        // A crash before the index write leaves unreferenced data, never a slot pointing at missing bytes.
        await raf.setPosition(plan.offset);
        await raf.writeFrom(plain, plan.from, plan.from + plan.length);
        await index.setPosition(plan.indexOffset);
        await index.writeFrom(plan.words);
        diskWriteBatches++;
        final view = await _seat.running.streamStored(_handle, plan.slot);
        if (view == null) throw FilesError(-1, 'Stopped.');
        for (var k = 0; k < plan.count; k++) {
          _slots![plan.first + k] = plan.slot + k;
        }
        _progress = view;
      }
      _cacheRun(first, last, plain);
    });
    if (run.cancelled || _stopped) return;
    _changes.tell();
    if (_progress?.complete ?? false) unawaited(_assemble().catchError((_) {}));
  }

  void _readAhead(int from, {int? probe}) {
    if (_stopped || _whole != null) return;
    final generation = _generation;
    _seat.running.streamAhead(handle: _handle, from: from, probe: probe).then((requests) {
      if (_stopped || generation != _generation || _whole != null) return;
      for (final fetch in requests) {
        _launch(fetch).ignore();
      }
    }).ignore();
  }

  /// Notes why serving stopped (the first reason stands) and tells whoever listens.
  void _fail(String why) {
    if (_failure != null) return;
    _failure = why;
    _changes.tell();
  }

  // --- the whole of it -----------------------------------------------------------------------------------------------

  /// Every chunk here: the file put together as the ordinary download, checked against its SHA-256.
  Future<void> _assemble() => _assembling ??= _locked(() async {
        if (_whole != null) return;
        final data = _data!;
        _data = null;
        await data.flush();
        await data.close();
        await _index?.close();
        _index = null;
        final slots = _slots!;
        final inOrder = _progress!.ordered;
        final out = File('$assembledPath.assembling');
        await out.parent.create(recursive: true);
        try {
          final result = await core.streamAssemble(
            path: dataPath, destination: out.path, slots: inOrder ? null : slots.buffer.asUint8List(),
            size: file.size, chunk: _chunk, sha: file.sha,
          );
          switch (result) {
            case core.StreamAssembly.short:
              throw FilesError(-2, 'A kept part of the file is short.');
            case core.StreamAssembly.different:
              throw FilesError(-2, 'The file came down different from what was added.');
            case core.StreamAssembly.ready:
              _deleteQuietly(dataPath);
          }
          await out.rename(assembledPath);
          _deleteQuietly(indexPath);
          await markFromInternet(assembledPath);
          await _useWhole(assembledPath);
        } catch (e) {
          // Nothing kept that is wrong: it is brought down again from the start, if asked for again.
          _deleteQuietly(out.path);
          _deleteQuietly(dataPath);
          _deleteQuietly(indexPath);
          _fail(e is FilesError ? e.message : '$e');
          _ramCache.clear();
          slots.fillRange(0, slots.length, -1);
          _begin(_seat.running);
          await _resume();
          _data = await File(dataPath).open(mode: FileMode.append);
          _index = await File(indexPath).open(mode: FileMode.append);
          await _index!.writeFrom(Uint8List(_shape.indexSize)..fillRange(0, _shape.indexSize, 0xff));
          _assembling = null;
          rethrow;
        }
        onWhole?.call(assembledPath);
        _changes.tell();
      });

  @override
  Future<String> whole(void Function(int done, int size) progress) async {
    _wholes++;
    try {
      await _load();
      progress(haveBytes, file.size);
      while (true) {
        final i = _progress?.missing;
        if (i == null) break;
        _readAhead(i);
        await _ensure(i, upTo: _count - 1);
        progress(haveBytes, file.size);
      }
      if (_whole == null) await _assemble();
      progress(file.size, file.size);
      return _whole!;
    } finally {
      _wholes--;
      _maybeShut();
    }
  }

  // --- the server ----------------------------------------------------------------------------------------------------

  @override
  Future<String> open() async {
    if (_closed) throw FilesError(-1, 'Stopped.');
    await _load();
    final server = _server ??= await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (_token == null) {
      _token = NetCrypto.hex(NetCrypto.randomBytes(16));
      server.autoCompress = false;
      server.idleTimeout = const Duration(seconds: 30);
      server.listen((r) => unawaited(_serve(r)), onError: (_) {});
    }
    // The file's own name after the token, so a player that looks at the ending (libmpv, ExoPlayer) sees .mkv or .mp4.
    final name = Uri.encodeComponent(core.streamName(file.name));
    return 'http://127.0.0.1:${server.port}/$_token/$name';
  }

  /// The port being served on, for a test.
  @visibleForTesting
  int? get port => _server?.port;

  /// `bytes=a-b`, `bytes=a-` or `bytes=-n` of a file of [size]: the first and last byte, or null where it can't be met.
  /// More than one range asked for is answered with the first.
  @visibleForTesting
  static (int, int)? rangeOf(String header, int size) {
    final span = core.streamRange(header, size);
    return span == null ? null : (span.first, span.last);
  }

  /// Answers one request from the player: checks the token and the method, works the range out, then writes the
  /// plain bytes a chunk at a time as each is had.
  Future<void> _serve(HttpRequest r) async {
    final res = r.response;
    var started = false;
    try {
      final reply = core.streamReply(
        token: _token, supplied: r.uri.pathSegments.firstOrNull, method: r.method,
        header: r.headers[HttpHeaders.rangeHeader]?.join(','), mime: file.mime, size: file.size, chunk: _chunk,
      );
      if (reply.allow case final allow?) res.headers.set(HttpHeaders.allowHeader, allow);
      if (reply.mime case final mime?) {
        res.headers
          ..set(HttpHeaders.acceptRangesHeader, 'bytes')
          ..set(HttpHeaders.contentTypeHeader, mime)
          ..set(HttpHeaders.cacheControlHeader, 'no-store');
      }
      void head() {
        res.statusCode = reply.status;
        if (reply.length case final length?) res.contentLength = length;
        if (reply.range case final range?) res.headers.set(HttpHeaders.contentRangeHeader, range);
      }

      final body = reply.body;
      if (body == null) {
        head();
        await res.close();
        return;
      }
      var i = body.first;
      await _cancelStaleReadAhead(i);
      // The first chunk before anything is said: one that can't be had is an error status, not a body cut short.
      // A seek waits for one authenticated chunk. Subsequent reads
      // still fill the normal sequential window.
      var plain = await _chunkAt(i, upTo: i);
      // A short probe after a distant seek should not fetch the
      // entire speculative window. Grow it once the player continues.
      _readAhead(i + 1, probe: body.start);
      head();
      started = true;
      while (true) {
        res.add(Uint8List.sublistView(plain, i == body.first ? body.from : 0, i == body.last ? body.until : plain.length));
        if (i == body.last) break;
        // Sent before the next is fetched: a player that has gone (it seeked, and dropped this connection) stops it.
        await res.flush();
        i++;
        plain = await _chunkAt(i, upTo: body.last);
        _readAhead(i + 1);
      }
      await res.close();
    } catch (e) {
      if (!started) {
        try {
          res.statusCode = HttpStatus.badGateway;
          res.contentLength = -1;
          res.headers.contentType = ContentType.text;
          res.write(e is FilesError ? e.message : 'unavailable');
          await res.close();
        } catch (_) {}
      } else {
        // Part way through: the connection is cut, so the player sees a short body and asks again, not wrong bytes.
        try {
          final socket = await res.detachSocket(writeHeaders: false);
          socket.destroy();
        } catch (_) {
          try {
            await res.close();
          } catch (_) {}
        }
      }
    }
  }

  // --- letting go ----------------------------------------------------------------------------------------------------

  @override
  void close() {
    if (_users <= 0) return;
    _users--;
    if (_users > 0) return;
    _closed = true;
    final server = _server;
    _server = null;
    unawaited(server?.close(force: true));
    _maybeShut();
  }

  /// Closes the files and says so ([onClosed]), once nobody holds the stream and no [whole] is under way.
  void _maybeShut() {
    if (!_closed || _wholes > 0 || _users > 0) return;
    _cancelAll();
    if (_part case final part?) {
      _seat.running.remove(part);
      _part = null;
    }
    _ramCache.clear();
    // Its files closed once whatever is being written is.
    unawaited(_locked(() async {
      _ramCache.clear();
      await _data?.close();
      await _index?.close();
      _data = null;
      _index = null;
      if (_generation != 0) {
        try {
          await _seat.running.streamEnd(_handle);
        } finally {
          if (_given == null) await _seat.end();
        }
      }
    }).catchError((_) {}));
    onClosed?.call();
  }

  static void _deleteQuietly(String path) {
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }
}

/// The host owns the subscription until the read finishes or the core cancels it.
class _InFlightRun {
  _InFlightRun(this.fetch);
  final core.StreamFetch fetch;
  int get first => fetch.first;
  int get last => fetch.last;
  late final Future<void> future;

  bool cancelled = false;
  final Completer<void> _cancelled = Completer<void>();
  StreamSubscription<List<int>>? _sub;
  Completer<void>? _wait;

  Future<void> get onCancel => _cancelled.future;

  void attach(StreamSubscription<List<int>> sub, Completer<void> wait) {
    _sub = sub;
    _wait = wait;
    if (cancelled) _abort();
  }

  void detach() {
    _sub = null;
    _wait = null;
  }

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    if (!_cancelled.isCompleted) _cancelled.complete();
    _abort();
  }

  void _abort() {
    final sub = _sub;
    _sub = null;
    if (sub != null) unawaited(sub.cancel().catchError((Object _) {}));
    final wait = _wait;
    _wait = null;
    if (wait != null && !wait.isCompleted) wait.complete();
  }
}

/// A notifier the stream can tell from outside it (notifyListeners is for a notifier's own class).
class _Changes extends ChangeNotifier {
  void tell() => notifyListeners();
}
