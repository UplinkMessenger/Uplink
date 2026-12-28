part of 'files_store.dart';

/// The part file, or the browser sink, and the bounded set of lots waiting for their write.
class DownloadHost {
  DownloadHost(this.store, this.seat, this.transfer, this.api, this._direct, this._includeMembers) {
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
  final FilesApi? api;
  final DirectFileLinks? _direct;
  final _lines = <P2pStream>{};
  final _failedPeers = <String>{};
  // A retried lot gets a new job number, but keeps the same first chunk.
  final _verified = <int, ({int first, int received, BytesBuilder bytes})>{};
  List<String> get _members => _includeMembers ? store._offers.members(transfer.space, friends: true) : const [];
  final bool _includeMembers;
  _FileMeeting? _meeting;
  late final _peers = _discover();

  Future<List<({String account, String node, core.IrohFileTicket? ticket})>> _discover() async {
    final links = _direct!;
    final proved = links.sources(_members).catchError((Object _) => <core.IrohFilePeer>[]);
    if (_includeMembers && !_ended) {
      _meeting = _FileMeeting.create(store._offers, transfer.space, file, links, null);
      await _meeting?.join();
    }
    final ready = await proved;
    final nodes = {for (final peer in ready) peer.node};
    return [
      for (final peer in ready) (account: peer.account, node: peer.node, ticket: null),
      for (final ticket in _meeting?.tickets ?? const <core.IrohFileTicket>[])
        if (nodes.add(ticket.node)) (account: ticket.account, node: ticket.node, ticket: ticket),
    ];
  }

  late final _descriptor = file.encoded(includeThumb: false);
  late final _room = FileSeal.filesRoom(transfer.space.seed);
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
        file: _descriptor,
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

  /// A successful tag advances this lot's cursor. A lost stream, bad tag or
  /// short frame leaves it at the first missing chunk for the next device or
  /// the relay. The core still orders disk writes and verifies the final SHA.
  Future<void> _receive(core.DownloadJob job, DirectFileLinks links) async {
    final held = _verified[job.first];
    var first = held?.first ?? job.first, received = held?.received ?? 0;
    final plain = held?.bytes ?? BytesBuilder(copy: false);
    final sizes = core.irohFileSizes(file: _descriptor, first: job.first, length: job.length);
    if (sizes == null) return;
    final idle = Duration(milliseconds: DirectFileLinks.limits.idleMs);
    final frame = DirectFileLinks.limits.frame;
    bool active() => !_ended && identical(store._offers.node?.files, links) && store._offers._current(transfer.space, file);
    for (final source in await _peers) {
      if (!active() || received == job.length) break;
      final peer = source.node, account = source.account;
      final own = account == links.me;
      final ticket = source.ticket;
      bool approved() => active() && (own || (ticket == null ? _members.contains(account) : _meeting?.active(account) == true));
      Future<bool> permitted() => ticket == null ? links.permits(peer, account: account) : links.valid(ticket);
      if (_failedPeers.contains(peer) || !approved()) continue;
      P2pStream? line;
      StreamIterator<Uint8List>? input;
      try {
        final end = job.first + sizes.length;
        final request = (room: _room, blob: file.id, first: first, count: end - first);
        line = ticket == null ? await links.open(peer, account: account) : await links.openMember(ticket);
        if (line == null || !approved()) continue;
        _lines.add(line);
        input = StreamIterator(line.frames);
        final Uint8List? ask;
        if (own) {
          ask = core.irohFileAsk(request);
        } else {
          final reader = links.localNodeId;
          if (reader == null || !await input.moveNext().timeout(idle) || !await permitted() || !approved()) {
            continue;
          }
          ask = core.irohProveRange(
            key: file.sealed.key, request: request, sender: peer, reader: reader, challenge: input.current,
          );
        }
        if (ask == null) continue;
        await line.add(ask).timeout(idle);
        while (first < end && !_ended) {
          final size = sizes[first - job.first];
          final sealed = BytesBuilder(copy: false);
          while (sealed.length < size) {
            if (!await input.moveNext().timeout(idle)) throw const FormatException();
            if (_ended) return;
            if (!own && (!await permitted() || !approved())) throw const FormatException();
            final bytes = input.current;
            if (bytes.length != (size - sealed.length).clamp(0, frame)) throw const FormatException();
            sealed.add(bytes);
          }
          final opened = await core.openChunks(file: file.sealed, first: first, sealed: sealed.takeBytes());
          if (opened == null || !approved()) throw const FormatException();
          plain.add(opened);
          first++;
          received += size;
          _verified[job.first] = (first: first, received: received, bytes: plain);
          await running.downloadReading(handle: handle, number: job.number, got: received);
        }
      } catch (_) {
        _failedPeers.add(peer);
      } finally {
        input?.cancel().ignore();
        if (line != null) {
          _lines.remove(line);
          line.close().ignore();
        }
      }
    }
  }

  Future<void> _read(core.DownloadJob job) async {
    var status = 0;
    int? pause;
    try {
      final links = _direct;
      if (links != null && (links.canFind(_members) || _includeMembers && links.mayMeet)) {
        final release = links.hold();
        try {
          await _receive(job, links);
        } finally {
          release();
        }
        if (_ended) return;
      }
      final prefix = _verified[job.first];
      final first = prefix?.first ?? job.first, received = prefix?.received ?? 0;
      if (prefix != null && received == job.length) {
        _verified.remove(job.first);
        _lots[job.number] = prefix.bytes.takeBytes();
        await running.downloadCame(handle: handle, number: job.number, status: 200);
        return;
      }
      final relay = api;
      if (relay == null || store.left(transfer.space)) throw FilesError.issue(core.FileIssue.missing);
      final bytes = BytesBuilder(copy: false);
      final stream = await relay.read(file.id, start: job.start + received, end: job.last).timeout(Duration(milliseconds: job.wait));
      // FilesApi already applies the core's range and idle timeout to this stream.
      await for (final piece in stream) {
        if (_ended) return;
        bytes.add(piece);
        // Even a few bytes can take seconds on a slow link. Bound pending
        // reports to one per range and leave the display cadence to the core.
        await running.downloadReading(handle: handle, number: job.number, got: bytes.length + received);
      }
      if (_ended) return;
      final got = bytes.length + received;
      final refused = core.downloadStatus(got: got, expected: job.length);
      if (refused != null) {
        status = refused;
      } else {
        final plain = await core.openChunks(file: file.sealed, first: first, sealed: bytes.takeBytes());
        if (_ended) return;
        status = core.downloadStatus(got: got, expected: job.length, opened: plain != null)!;
        if (plain != null) {
          if (prefix == null) {
            _lots[job.number] = plain;
          } else {
            _verified.remove(job.first);
            prefix.bytes.add(plain);
            _lots[job.number] = prefix.bytes.takeBytes();
          }
        }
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
    _meeting?.close();
    for (final line in _lines.toList()) {
      line.close().ignore();
    }
    running.remove(_part);
    seat.releaseDownload(handle);
    await running.downloadEnd(handle);
    await _writes;
    _lots.clear();
    final out = _out;
    if (error != null && !discard && out != null && _verified.isNotEmpty) {
      // A disconnect with no other provider preserves the authenticated
      // prefix. Never leave a hole or make the incomplete file visible.
      try {
        final length = await out.length();
        final prefix = _verified[length ~/ file.chunk];
        if (length % file.chunk == 0 && prefix != null && length + prefix.bytes.length < file.size) {
          await out.writeFrom(prefix.bytes.takeBytes());
        }
      } catch (_) {
        // As for a failed write, the next resume truncates any partial chunk.
      }
    }
    _verified.clear();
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
