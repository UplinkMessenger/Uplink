import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'link/crypto.dart';

/// What a conversation's kept messages are: the messages, newest first; how many were asked of the phone to get
/// them (so a conversation asked for more than that is fetched, not answered short); and whether that was all the
/// phone had (so one asked for more is not fetched for nothing).
typedef KeptMessages = ({List<dynamic> items, int limit, bool ended});

/// The conversations and messages this computer has read from the phone, kept on its disk. The app opens with them on
/// the screen, the phone there or not, and asks the phone
/// only for what is new (lib/desktop/remote.dart).
///
/// **Sealed.** Each file is AES-256-GCM under a key made from the pairing's key (DeskCrypto.derive, "cache"), which
/// is in the Keychain and nowhere on the disk: the files are noise to anything that reads the folder without it. A
/// pairing that ends takes its key with it, and [clear] deletes the files besides.
///
/// **Off the caller isolate.** JSON serialization/deserialization, AES-256-GCM sealing/opening, and disk I/O run on a
/// persistent background isolate that shuts down automatically when idle. Consecutive updates to the same key coalesce
/// before serialization/encryption while preserving strict ordering with [forget] and [clear] and preventing stale
/// writes from surviving [clear].
///
/// **What is kept:** the list of conversations (`list`), and each conversation's messages as the phone last gave
/// them (`t<id>`), up to as many as were asked for. Not pictures, voice messages or videos: those are still fetched
/// from the phone as they are shown.
class DeskCache {
  DeskCache(this.dir, this._key);

  final Directory dir;

  /// The key the files are sealed with; null while no phone is paired, and then nothing is read or written.
  final Uint8List? Function() _key;

  final _CacheWorker _worker = _CacheWorker();

  /// The worker payloads and waiters in the order returned by mirrorQueue.
  final List<_CacheOp> _ops = [];
  final List<Completer<void>> _settledWaiters = [];

  bool _draining = false;
  int _gen = 0;
  int _writes = 0;
  int _dispatchedWrites = 0;

  /// Number of write operations actually dispatched to the background worker (for verifying coalescing in tests).
  @visibleForTesting
  int get dispatchedWrites => _dispatchedWrites;

  void _kick() {
    if (_draining) return;
    _draining = true;
    scheduleMicrotask(_drain);
  }

  Future<void> _drain() async {
    try {
      while (_ops.isNotEmpty) {
        final op = _ops.removeAt(0);
        try {
          switch (op.request.kind) {
            case core.MirrorMutation.write:
              _dispatchedWrites++;
              await _worker.write(dir.path, op.request.thread, op.key!, op.value!, _writes++);
              if (op.gen == _gen) await op.onSaved?.call();
            case core.MirrorMutation.forget:
              await _worker.forget(dir.path, op.request.thread);
            case core.MirrorMutation.clear:
              await _worker.clear(dir.path);
          }
        } catch (_) {
          // Best-effort cache. A failed save must not strand a caller.
        } finally {
          op.complete();
        }
      }
    } finally {
      _draining = false;
      if (_ops.isNotEmpty) {
        _kick();
      } else {
        for (final c in _settledWaiters.toList()) {
          if (!c.isCompleted) c.complete();
        }
        _settledWaiters.clear();
      }
    }
  }

  /// What is kept for [thread], opened and read as JSON on the background isolate; null where there is none, or it
  /// does not open under the key (another pairing's, or damaged).
  Future<KeptMessages?> _read(int? thread) async {
    if (_key() == null) return null;
    await settled();
    final key = _key();
    if (key == null) return null;
    final gen = _gen;
    try {
      final result = await _worker.read(dir.path, thread, Uint8List.fromList(key));
      if (gen != _gen) return null;
      return result as KeptMessages?;
    } catch (_) {
      return null;
    }
  }

  Future<void> _queue(core.MirrorPending request, {Uint8List? key, Object? value, Future<void> Function()? onSaved}) {
    final plan = core.mirrorQueue(pending: [for (final op in _ops) op.request], add: request, generation: _gen);
    _gen = plan.generation;
    final op = _CacheOp(request, _gen, key, value, onSaved);
    if (plan.replace case final slot?) {
      op.waiters = _ops[slot].waiters;
      _ops[slot] = op;
    } else {
      op.waiters = [Completer<void>()];
      for (final slot in plan.cancel.reversed) {
        op.waiters.addAll(_ops.removeAt(slot).waiters);
      }
      _ops.add(op);
    }
    _kick();
    return op.waiters.first.future;
  }

  Future<void> _write(int? thread, Object value, {Future<void> Function()? onSaved}) {
    final rawKey = _key();
    if (rawKey == null) return Future.value();
    return _queue((kind: core.MirrorMutation.write, thread: thread),
        key: Uint8List.fromList(rawKey), value: value, onSaved: onSaved);
  }

  /// The conversations as they were last read, newest first; null where none are kept.
  Future<List<dynamic>?> conversations() async => (await _read(null))?.items;

  Future<void> saveConversations(List<dynamic> items) => _write(null, (items: items, limit: null, ended: false));

  Future<KeptMessages?> messages(int thread) => _read(thread);

  /// An envelope already produced by the text mirror can go straight to the sealing worker.
  Future<void> saveRecord(int? thread, String record, {Future<void> Function()? onSaved}) =>
      _write(thread, record, onSaved: onSaved);

  /// Keeps a conversation's messages, with how many were asked for ([limit]) and whether the phone has none older
  /// ([ended]).
  /// [onSaved] runs only for the payload actually committed, never a skipped,
  /// superseded or failed write. The returned future still settles in all cases.
  Future<void> saveMessages(int thread, List<dynamic> items, int limit, {bool ended = false, void Function()? onSaved}) =>
      _write(thread, (items: items, limit: limit, ended: ended), onSaved: onSaved == null ? null : () async => onSaved());

  /// A conversation that is gone from the phone is gone from here.
  Future<void> forget(int thread) => _queue((kind: core.MirrorMutation.forget, thread: thread));

  /// Pending pre-clear writes are cancelled before removing pairing files.
  Future<void> clear() => _queue((kind: core.MirrorMutation.clear, thread: null));

  /// How much is kept, for Settings: how many conversations' messages, and how many bytes in all.
  Future<({int conversations, int bytes})> size() async {
    await settled();
    final lengths = <core.MirrorLength>[];
    try {
      if (await dir.exists()) {
        await for (final f in dir.list()) {
          if (f is! File) continue;
          final type = core.mirrorFile(f.uri.pathSegments.last);
          if (type == core.MirrorFile.ignore) continue;
          lengths.add((kind: type, bytes: await f.length()));
        }
      }
    } catch (_) {}
    return core.mirrorSize(lengths);
  }

  /// Waits for all queued and in-flight cache operations to finish: before the app closes, and in tests.
  Future<void> settled() async {
    while (_draining || _ops.isNotEmpty) {
      final waiter = Completer<void>();
      _settledWaiters.add(waiter);
      await waiter.future;
    }
  }

  /// Stops the background isolate once any in-flight work finishes.
  void dispose() {
    _worker.stopWhenIdle();
  }
}

class _CacheOp {
  _CacheOp(this.request, this.gen, this.key, this.value, this.onSaved);
  final core.MirrorPending request;
  final int gen;
  final Uint8List? key;
  final Object? value;
  final Future<void> Function()? onSaved;
  late final List<Completer<void>> waiters;

  void complete() {
    for (final c in waiters) {
      if (!c.isCompleted) c.complete();
    }
  }
}

/// Persistent background isolate that performs JSON encoding/decoding, AES-256-GCM sealing/opening, and atomic cache
/// file I/O off the UI isolate, shutting down automatically after a brief idle period.
class _CacheWorker {
  ReceivePort? _receive;
  SendPort? _send;
  Future<SendPort>? _starting;
  int _nextId = 0;
  final Map<int, Completer<Object?>> _pending = {};
  bool _stopWhenIdle = false;
  Completer<SendPort>? _ready;

  void _event(core.MirrorEvent event) {
    final next = core.mirrorWorker(
      event: event, retire: _stopWhenIdle, pending: _pending.length, starting: _starting != null,
    );
    _stopWhenIdle = next.retire;
    if (next.shutdown) _shutdownNow();
  }

  Future<SendPort> _ensureStarted() {
    final existing = _send;
    if (existing != null) return Future.value(existing);
    final starting = _starting;
    if (starting != null) return starting;

    final receive = ReceivePort();
    final ready = Completer<SendPort>();
    _ready = ready;
    _receive = receive;
    _starting = ready.future;

    receive.listen((msg) {
      // The worker ended or threw (onExit sends null, onError [error, stack]) without being told to stop: every read
      // and write waiting on it fails now, and the next call starts a new one, never hanging (PR #2003's review).
      if (msg == null || (msg is List && msg.length == 2 && msg[0] is String)) {
        _died(receive, msg == null ? 'the cache worker stopped' : 'the cache worker failed: ${msg[0]}');
        return;
      }
      if (msg is SendPort) {
        _send = msg;
        _starting = null;
        if (!ready.isCompleted) ready.complete(msg);
        return;
      }
      if (msg is List && msg.length == 1 && msg[0] == 'idle') {
        _event(core.MirrorEvent.idle);
        return;
      }
      if (msg is List && msg.length == 3) {
        final id = msg[0] as int;
        final ok = msg[1] as bool;
        final payload = msg[2];
        final c = _pending.remove(id);
        if (c != null && !c.isCompleted) {
          if (ok) {
            c.complete(payload);
          } else {
            c.completeError(StateError('$payload'));
          }
        }
        _event(core.MirrorEvent.done);
      }
    });

    Isolate.spawn(_cacheWorkerMain, receive.sendPort, debugName: 'DeskCacheWorker', onExit: receive.sendPort, onError: receive.sendPort).catchError((Object e, StackTrace st) {
      _starting = null;
      if (identical(_receive, receive)) {
        receive.close();
        _receive = null;
      }
      if (!ready.isCompleted) ready.completeError(e, st);
      return Isolate.current;
    });

    return ready.future;
  }

  Future<Object?> _call(List<Object?> Function(int id) build) async {
    _event(core.MirrorEvent.call);
    final id = _nextId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    try {
      final send = await _ensureStarted();
      send.send(build(id));
      return await completer.future;
    } catch (_) {
      _pending.remove(id);
      rethrow;
    }
  }

  Future<void> write(String dirPath, int? thread, Uint8List key, Object value, int seq) async {
    await _call((id) => [id, 'write', dirPath, thread, key, value, seq]);
  }

  Future<Object?> read(String dirPath, int? thread, Uint8List key) => _call((id) => [id, 'read', dirPath, thread, key]);

  Future<void> forget(String dirPath, int? thread) async {
    await _call((id) => [id, 'forget', dirPath, thread]);
  }

  Future<void> clear(String dirPath) async {
    await _call((id) => [id, 'clear', dirPath]);
  }

  void stopWhenIdle() => _event(core.MirrorEvent.dispose);

  void _died(ReceivePort receive, String why) {
    if (!identical(_receive, receive)) return;
    receive.close();
    _receive = null;
    _send = null;
    _starting = null;
    _event(core.MirrorEvent.died);
    final ready = _ready;
    if (ready != null && !ready.isCompleted) ready.completeError(StateError(why));
    final waiting = _pending.values.toList();
    _pending.clear();
    for (final c in waiting) {
      if (!c.isCompleted) c.completeError(StateError(why));
    }
  }

  void _shutdownNow() {
    final send = _send;
    _send = null;
    _starting = null;
    send?.send('stop');
    _receive?.close();
    _receive = null;
  }
}

void _cacheWorkerMain(SendPort mainPort) {
  final port = ReceivePort();
  mainPort.send(port.sendPort);
  Timer? idle;

  void armIdle() {
    idle?.cancel();
    idle = Timer(Duration(milliseconds: core.mirrorIdle()), () {
      mainPort.send(const ['idle']);
    });
  }

  port.listen((msg) {
    if (msg == 'stop') {
      idle?.cancel();
      port.close();
      return;
    }
    idle?.cancel();
    if (msg is! List || msg.length < 2) {
      armIdle();
      return;
    }
    final id = msg[0] as int;
    final op = msg[1] as String;
    try {
      switch (op) {
        case 'write':
          final dirPath = msg[2] as String;
          final thread = msg[3] as int?;
          final key = msg[4] as Uint8List;
          final value = msg[5];
          final seq = msg[6] as int;
          final String text;
          if (value is String) {
            text = value;
          } else {
            final data = value as ({List<dynamic> items, int? limit, bool ended});
            text = core.pairCacheText(items: jsonEncode(data.items), limit: data.limit, ended: data.ended);
          }
          final sealed = DeskCrypto.sealAtRest(key, utf8.encode(text));
          final dir = Directory(dirPath);
          dir.createSync(recursive: true);
          final paths = core.mirrorPath(folder: dirPath, thread: thread, sequence: seq);
          final target = File(paths.file);
          final tmp = File(paths.temp);
          try {
            tmp.writeAsBytesSync(sealed, flush: true);
            tmp.renameSync(target.path);
          } catch (_) {
            try {
              if (tmp.existsSync()) tmp.deleteSync();
            } catch (_) {}
            rethrow;
          }
          mainPort.send([id, true, null]);
        case 'read':
          final dirPath = msg[2] as String;
          final thread = msg[3] as int?;
          final key = msg[4] as Uint8List;
          final file = File(core.mirrorPath(folder: dirPath, thread: thread, sequence: 0).file);
          if (!file.existsSync()) {
            mainPort.send([id, true, null]);
          } else {
            final clear = DeskCrypto.openAtRest(key, file.readAsBytesSync());
            final info = clear == null ? null : core.pairCacheInfo(utf8.decode(clear));
            final KeptMessages? decoded = info == null ? null : (items: jsonDecode(info.items) as List, limit: info.limit, ended: info.ended);
            mainPort.send([id, true, decoded]);
          }
        case 'forget':
          final dirPath = msg[2] as String;
          final thread = msg[3] as int?;
          final file = File(core.mirrorPath(folder: dirPath, thread: thread, sequence: 0).file);
          if (file.existsSync()) file.deleteSync();
          mainPort.send([id, true, null]);
        case 'clear':
          final dirPath = msg[2] as String;
          final dir = Directory(dirPath);
          if (dir.existsSync()) {
            final files = dir.listSync(followLinks: false).whereType<File>().toList();
            for (final i in core.mirrorCleanup([for (final file in files) file.uri.pathSegments.last])) {
              files[i].deleteSync();
            }
            if (dir.listSync(followLinks: false).isEmpty) dir.deleteSync();
          }
          mainPort.send([id, true, null]);
        default:
          mainPort.send([id, false, 'Unknown cache op: $op']);
      }
    } catch (e) {
      mainPort.send([id, false, '$e']);
    } finally {
      armIdle();
    }
  });
}
