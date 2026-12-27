part of 'files_store.dart';

/// Files and their sealed pieces stay with the device. The queue and the order of work live in the core.
class UploadQueue {
  UploadQueue(this.store, this.seat) {
    running.add(
      _part = core.CorePart(
        begin: (_) {
          final restart = _queue != 0;
          if (restart) {
            seat.releaseUploads(_queue);
            _pieces.clear();
            for (final t in _items.values) {
              t._handle = null;
            }
            _items.clear();
          }
          _queue = seat.takeUploads(this);
          // On recovery, let the spaces register their books before the first look.
          if (restart) {
            scheduleMicrotask(_add);
          } else {
            _add();
          }
        },
      ),
    );
  }

  final FilesStore store;
  final AppCore seat;
  late final core.CorePart _part;
  core.Core get running => seat.running;
  int _queue = 0;
  bool _ended = false;
  final _items = <int, Transfer>{};
  final _pieces = <int, UploadBody>{};
  Future<void> _writes = Future.value();

  Future<void> end() async {
    _ended = true;
    running.remove(_part);
    seat.releaseUploads(_queue);
    _pieces.clear();
    for (final item in _items.values) {
      final done = item._chatDone;
      if (done != null && !done.isCompleted) done.completeError(FilesError(-1, 'Stopped.'));
    }
    _items.clear();
    await running.uploadEnd(_queue);
    await _writes;
  }

  void _add() {
    if (_ended) return;
    final files = <core.UploadInput>[];
    for (final index in store._queueWork.register) {
      final t = store.transfers[index];
      final space = store.of(t.space);
      // Register even when the room cannot open yet. The first queue write
      // must include every pending upload, and each one can be cancelled.
      space._connect();
      final handle = t._handle = seat.fileHandle();
      _items[handle] = t;
      final author = t.chat ? t.chatName ?? '' : store._myName();
      files.add((handle: handle, space: space._handle, record: t._record(), chat: t.chat, author: author));
    }
    if (files.isNotEmpty) unawaited(running.uploadAdd(queue: _queue, files: files, chunks: store.piece));
  }

  // Do not mistake an upload's in-progress replacement for an abandoned file.
  Future<void> _discardInterruptedWrite() =>
      _writes = _writes.then((_) => FilesStore._discardQueueWrite(File('${store._data().path}/queue.json')));

  Future<void> leave(Iterable<String> seeds) async {
    for (final seed in seeds) {
      await running.uploadLeave(_queue, seed);
    }
    await _writes;
  }

  Future<void> cancel(Transfer t) async {
    if (t._handle case final id?) await running.uploadCancel(_queue, id);
    await _writes;
  }

  void retry(Transfer t) {
    if (t._handle case final id?) {
      unawaited(running.uploadRetry(_queue, id));
    } else {
      _add();
    }
  }

  void back() {
    _add();
    unawaited(running.uploadBack(_queue));
  }

  void show(List<core.UploadView> changed, List<int> gone) {
    var notify = gone.isNotEmpty;
    var moved = false;
    for (final handle in gone) {
      final item = _items.remove(handle);
      if (item != null) store.transfers.remove(item);
    }
    for (final row in changed) {
      final item = _items[row.handle];
      if (item == null || item._cancel) continue;
      final update = core.filesUploadChange(
        previous: item._view,
        row: row,
        keys: (store._spaces[item.space.seed]?.waitingForKey ?? false) ? 'Waiting for keys…' : null,
      );
      if (update == null) continue;
      store._untold |= update.renamed;
      notify |= update.notify;
      moved |= update.moved;
      item
        ..state = TransferState.values[row.state.index]
        ..retryable = row.retryable
        ..error = update.error
        ..done = row.done
        ..tries = row.tries
        ..blob = row.blob;
      if (update.clearStatus) item.status = null;
      if (update.failure case final status?) {
        final done = item._chatDone;
        if (done != null && !done.isCompleted) {
          done.completeError(FilesError(status, row.error ?? "It didn't go up."));
        }
      }
    }
    if (notify) {
      store.notifyListeners();
    } else if (moved) {
      store._moved();
    }
  }

  void look(int handle) {
    final t = _items[handle];
    if (t == null || t._cancel) return;
    // A signer or the circles may have arrived since the previous attempt.
    store.of(t.space)._connect();
    int? size, modified;
    if (t.source case final source?) {
      size = source.size;
      modified = source.modified;
    } else if (t.path case final path?) {
      final stat = File(path).statSync();
      if (stat.type == FileSystemEntityType.file) {
        size = stat.size;
        modified = stat.modified.millisecondsSinceEpoch;
      }
    }
    t.modified = modified;
    unawaited(running.uploadLooked(queue: _queue, handle: handle, size: size, modified: modified));
  }

  Future<void> hash(int handle, bool check) async {
    final t = _items[handle], queue = _queue;
    if (t == null || t._cancel) return;
    final status = check ? 'Checking it before going on' : 'Getting it ready';
    t.status = status;
    store.notifyListeners();
    String? sha;
    try {
      int? said;
      sha = await store._shaOf(
        t,
        !core.uploadShowProgress(t.size, store.browser)
            ? null
            : (read) {
                if (_ended || t._cancel) return;
                final pct = core.uploadHashProgress(read: read, size: t.size, previous: said);
                if (pct == null) return;
                said = pct;
                t.status = '$status · $pct%';
                store._moved();
              },
      );
    } catch (_) {}
    if (_ended || queue != _queue || t._cancel) return;
    t.status = null;
    if (!check) t.sha = sha;
    await running.uploadHashed(queue: queue, handle: handle, sha: sha);
  }

  Future<void> draw(int handle) async {
    final t = _items[handle], queue = _queue;
    if (t == null || t._cancel) return;
    core.SmallPicture? made;
    try {
      final kind = FileKind.of(t.name, t.mime);
      switch (core.filesThumbSource(kind: kind.index, size: t.size, path: t.path != null, enabled: store.thumbnails)) {
        case core.FileThumbSource.disk:
          made = await FilesStore.thumbnailOfFile(t.path!, kind, most: t.thumbMost);
        case core.FileThumbSource.bytes:
          made = await FilesStore.thumbnailOf(await t.source!.read(0, t.size), most: t.thumbMost);
        case core.FileThumbSource.skip:
          break;
      }
    } catch (_) {}
    if (_ended || queue != _queue || t._cancel) return;
    t.thumb = made?.png;
    t.width = made?.width ?? 0;
    t.height = made?.height ?? 0;
    await running.uploadDrawn(queue: queue, handle: handle, png: t.thumb, width: t.width, height: t.height);
  }

  void keep(int number, String text) {
    final queue = _queue;
    _writes = _writes.then((_) async {
      if (queue != _queue) return;
      var written = store.browser;
      if (!written) {
        try {
          final dir = store._data()..createSync(recursive: true);
          await FilesStore._writeQueue(File('${dir.path}/queue.json'), text);
          written = true;
        } on FileSystemException {
          written = false;
        }
      }
      if (!_ended && queue == _queue) await running.uploadKept(queue: queue, number: number, written: written);
    });
  }

  Future<void> seal(core.UploadPiece piece) async {
    final t = _items[piece.handle], queue = _queue;
    if (t == null || t._cancel) return;
    t.fileKey = piece.key;
    t.prefix = piece.prefix;
    t.blob = piece.blob;
    String? sha;
    var length = 0;
    try {
      final whole = (key: piece.key, prefix: piece.prefix, id: piece.blob, size: piece.size, chunk: FileSeal.chunk);
      final UploadBody body;
      if (t.path case final path?) {
        final sealed = await core.sealPiece(file: whole, path: path, first: piece.first, count: piece.count);
        if (sealed == null) throw const FileSystemException('The file changed while it was going up.');
        body = UploadBody(sealed.bytes, sealed.sha);
      } else {
        final plain = await t.source!.read(piece.offset, piece.length);
        if (plain.length != piece.length) throw const FileSystemException('The file changed while it was going up.');
        body = UploadBody(await core.sealChunks(file: whole, first: piece.first, plain: plain));
      }
      final send = body.skipping(piece.skip);
      final hash = await send.checksum;
      if (_ended || queue != _queue || t._cancel) return;
      sha = hash;
      length = send.bytes.length;
      _pieces[piece.number] = UploadBody(send.bytes, hash);
    } catch (_) {}
    if (!_ended && queue == _queue) await running.uploadSealed(queue: queue, number: piece.number, sha: sha, length: length);
  }

  void forget(int number) => _pieces.remove(number);

  Future<void> send(FilesSpace? space, int number, core.FileRequest request, int? piece) async {
    final queue = _queue;
    core.FileAnswer answer;
    try {
      final body = _pieces[piece];
      if (piece != null && body == null) throw const core.CoreRefusal('Stopped.');
      answer = await space!.request(request, piece: body);
    } catch (_) {
      answer = (status: 0, body: Uint8List(0), pause: null);
    }
    if (!_ended && queue == _queue) await running.uploadAnswered(queue: queue, number: number, answer: answer);
  }

  Future<void> up(int handle, String file, String author, int at) async {
    final t = _items[handle], queue = _queue;
    if (t == null || t._cancel) return;
    final result = core.uploadCompleted(file: file, author: author, at: at, chat: t.chat, drive: Drive.isDrive(t.space));
    if (result == null) {
      t
        ..state = TransferState.failed
        ..retryable = false
        ..error = 'Invalid file.';
      t._chatDone?.completeError(FilesError(0, 'Invalid file.'));
      store.notifyListeners();
      return;
    }
    final f = SpaceFile.fromDescriptor(result.file, by: store._meOf(t.space) ?? '', verified: true);
    await store._keepLocal(t, f);
    if (_ended || queue != _queue || t._cancel) return;
    t
      ..state = TransferState.done
      ..status = null
      ..done = t.size;
    if (result.destination == core.UploadDestination.chat) {
      t._chatFile = f;
      final done = t._chatDone;
      if (done != null && !done.isCompleted) done.complete(f);
    } else if (result.destination == core.UploadDestination.announce) {
      store._announce?.call(t.space, '${f.byName.isEmpty ? 'Someone' : f.byName} added ${f.name} (${fileSize(f.size)})');
    }
    store.notifyListeners();
  }

  void release(String path) => FilesStore._deleteQuietly(path);
}
