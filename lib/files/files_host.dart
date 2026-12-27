import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart';

import 'files_store.dart' show DownloadHost, FilesSpace, UploadQueue;

/// Device resources used by the file engines. Handles are local to a running core.
mixin FilesHost implements Host {
  Core get running;

  int _handle = 0;
  int fileHandle() => ++_handle;

  final _drops = <int, void Function(String, bool)>{};

  int takeDrop(void Function(String, bool) finish) {
    final id = fileHandle();
    _drops[id] = finish;
    return id;
  }

  void releaseDrop(int wire) => _drops.remove(wire);

  @override
  void dropFinished({required int wire, required String id, required bool taken}) => _drops[wire]?.call(id, taken);

  final _spaces = <int, FilesSpace>{};

  int takeFiles(FilesSpace space) {
    final handle = fileHandle();
    _spaces[handle] = space;
    return handle;
  }

  void releaseFiles(int handle) => _spaces.remove(handle);

  FilesSpace _space(int handle) => _spaces[handle] ?? (throw const CoreRefusal('The room is gone'));

  @override
  Future<FileAnswer> fileRequest(int space, FileRequest request) => _space(space).request(request);

  @override
  Future<Uint8List> fileSign(int space, Uint8List words) => _space(space).sign(words);

  @override
  void fileDone({required int space, required int task, FileFailure? failure}) => _spaces[space]?.done(task, failure);

  @override
  void fileTell(int space, int seq) => _spaces[space]?.tell(seq);

  @override
  void fileLocked(int space) => _spaces[space]?.locked();

  final _queues = <int, UploadQueue>{};
  int takeUploads(UploadQueue queue) {
    final handle = fileHandle();
    _queues[handle] = queue;
    return handle;
  }

  void releaseUploads(int handle) => _queues.remove(handle);

  @override
  void uploadShow({required int queue, required List<UploadView> changed, required List<int> gone}) => _queues[queue]?.show(changed, gone);

  @override
  void uploadLook(int queue, int handle) => _queues[queue]?.look(handle);

  @override
  void uploadHash({required int queue, required int handle, required bool check}) => _queues[queue]?.hash(handle, check);

  @override
  void uploadDraw(int queue, int handle) => _queues[queue]?.draw(handle);

  @override
  void uploadKeep({required int queue, required int number, required String text}) => _queues[queue]?.keep(number, text);

  @override
  void uploadSeal(int queue, UploadPiece piece) => _queues[queue]?.seal(piece);

  @override
  void uploadSend({required int queue, required int space, required int number, required FileRequest request, int? piece}) =>
      _queues[queue]?.send(_spaces[space], number, request, piece);

  @override
  void uploadForget(int queue, int number) => _queues[queue]?.forget(number);

  @override
  void uploadRelease(int queue, String path) => _queues[queue]?.release(path);

  @override
  void uploadUp({required int queue, required int handle, required String file, required String author, required int at}) =>
      _queues[queue]?.up(handle, file, author, at);

  final _downloads = <int, DownloadHost>{};

  int takeDownload(DownloadHost download) {
    final handle = fileHandle();
    _downloads[handle] = download;
    return handle;
  }

  void releaseDownload(int handle) => _downloads.remove(handle);

  @override
  void downloadDo(int handle, DownloadJob job) => _downloads[handle]?.take(job);
}
