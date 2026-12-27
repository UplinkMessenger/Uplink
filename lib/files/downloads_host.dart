part of 'files_store.dart';

/// The part file, or the browser sink, and the bounded set of lots waiting for their write.
class DownloadHost {
  DownloadHost(this.store, this.seat, this.transfer, this.api) {
    handle = seat.takeDownload(this);
    var began = false;
    running.add(
      _part = core.CorePart(
        begin: (_) {
          if (began) {
            unawaited(_finish(error: FilesError(0, 'Stopped.')));
          } else {
            began = true;
            unawaited(_begin());
          }
        },
      ),
    );
  }

  final FilesStore store;
  final AppCore seat;
  final Transfer transfer;
  final FilesApi api;
  SpaceFile get file => transfer.file!;
  core.Core get running => seat.running;
  late final int handle;
  late final core.CorePart _part;
  late final File _disk = File(store._partPath(file));
  final _lots = <int, Uint8List>{};
  RandomAccessFile? _out;
  HeldSink? _held;
  FileDigestSink? _hash;
  String? _path;
  Future<void> _writes = Future.value();
  bool _ended = false;

  Future<void> _begin() async {
    try {
      var length = 0;
      if (store.browser) {
        _held = HeldFiles.sink();
        _hash = FileDigestSink();
      } else {
        await _disk.parent.create(recursive: true);
        if (_ended) return;
        final out = await _disk.open(mode: FileMode.append);
        if (_ended) {
          await out.close();
          return;
        }
        _out = out;
        length = await out.length();
      }
      if (_ended) return;
      transfer.state = TransferState.running;
      final started = await running.downloadBegin(
        handle: handle,
        file: file.encoded(includeThumb: false),
        length: length,
        ways: store.browser ? 1 : core.fileReaders(Voice.instance.session != null, PlatformInfo.numberOfProcessors),
      );
      if (!started) await _finish(error: FilesError(-2, 'Invalid file.'));
    } catch (e) {
      await _finish(error: FilesError(0, '$e'));
    }
  }

  void take(core.DownloadJob job) {
    if (_ended) return;
    switch (job.step) {
      case core.DownloadStep.read:
        unawaited(_read(job));
      case core.DownloadStep.forget:
        _lots.remove(job.number);
      case core.DownloadStep.moved:
        transfer.done = job.length;
        // The core already paces these updates, including the last one in a burst.
        store._showProgress();
      case core.DownloadStep.failed:
        final why = job.failure!;
        unawaited(_finish(error: FilesError(why.status, why.message.isEmpty ? 'The file could not be downloaded.' : why.message)));
      case core.DownloadStep.here:
        unawaited(_finish());
      default:
        _writes = _writes.then((_) => _write(job)).catchError((Object e) {
          unawaited(_finish(error: FilesError(0, '$e')));
        });
    }
  }

  Future<void> _read(core.DownloadJob job) async {
    var status = 0;
    int? pause;
    try {
      final bytes = BytesBuilder(copy: false);
      final stream = await api.read(file.id, start: job.start, end: job.last).timeout(Duration(milliseconds: job.wait));
      // FilesApi already applies the core's range and idle timeout to this stream.
      await for (final piece in stream) {
        if (_ended) return;
        bytes.add(piece);
        // Even a few bytes can take seconds on a slow link. Bound pending
        // reports to one per range and leave the display cadence to the core.
        await running.downloadReading(handle: handle, number: job.number, got: bytes.length);
      }
      if (_ended) return;
      final got = bytes.length;
      final refused = core.downloadStatus(got: got, expected: job.length);
      if (refused != null) {
        status = refused;
      } else {
        final plain = await core.openChunks(file: file.sealed, first: job.first, sealed: bytes.takeBytes());
        if (_ended) return;
        status = core.downloadStatus(got: got, expected: job.length, opened: plain != null)!;
        if (plain != null) _lots[job.number] = plain;
      }
    } on FilesError catch (e) {
      status = e.status;
      pause = e.pause;
    } catch (_) {}
    if (!_ended) await running.downloadCame(handle: handle, number: job.number, status: status, pause: pause);
  }

  Future<void> _close() async {
    final out = _out;
    _out = null;
    if (out == null) return;
    try {
      await out.flush();
    } finally {
      await out.close();
    }
  }

  Future<void> _write(core.DownloadJob job) async {
    if (_ended && job.step != core.DownloadStep.drop) return;
    switch (job.step) {
      case core.DownloadStep.cut:
        // Moved reports the resume offset. Reads can advance while the disk seeks.
        await _out?.truncate(job.length);
        await _out?.setPosition(job.length);
      case core.DownloadStep.write:
        final bytes = _lots.remove(job.number)!;
        _held?.add(bytes);
        _hash?.add(bytes);
        await _out?.writeFrom(bytes);
        if (!_ended) await running.downloadWritten(handle: handle, number: job.number, done: true);
      case core.DownloadStep.hash:
        await _close();
        final sha = _hash?.hex() ?? await shaOfFile(_disk.path);
        if (!_ended) await running.downloadHashed(handle, sha);
      case core.DownloadStep.drop:
        await _close();
        if (!store.browser) FilesStore._deleteQuietly(_disk.path);
      case core.DownloadStep.place:
        await _close();
        if (_ended) return;
        if (_held case final sink?) {
          _path = store._held[file.id] = sink.finish(file.mime);
          _held = null;
        } else {
          final at = File(store.cachedPath(file));
          await at.parent.create(recursive: true);
          if (_ended) return;
          await _disk.rename(at.path);
          await markFromInternet(at.path);
          _path = at.path;
        }
        if (!_ended) await running.downloadPlaced(handle, true);
      default:
        break;
    }
  }

  Future<void> stop({bool discard = false}) => _finish(error: FilesError(-1, 'Stopped.'), discard: discard);

  Future<void> _finish({FilesError? error, bool discard = false}) async {
    if (_ended) return;
    _ended = true;
    running.remove(_part);
    seat.releaseDownload(handle);
    await running.downloadEnd(handle);
    await _writes;
    _lots.clear();
    try {
      await _close();
    } catch (_) {}
    final close = core.downloadClose(browser: store.browser, discard: discard, failed: error != null);
    if (close.delete) FilesStore._deleteQuietly(_disk.path);
    _held?.abort();
    transfer._download = null;
    if (close.complete) {
      transfer.state = TransferState.done;
      transfer.done = file.size;
    }
    store._endDownload(transfer, path: close.complete ? _path : null, error: error);
  }
}
