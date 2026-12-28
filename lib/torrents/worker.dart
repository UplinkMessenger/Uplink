/// Private pipe to the bundled desktop helper. No socket, shell, plugin
/// command line or inherited account credentials.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;

import '../desktop/private_file_writer.dart';
import '../desktop/profile.dart';
import '../platform_info.dart';

typedef TorrentReply = Map<String, dynamic>;

class TorrentFailure implements Exception {
  const TorrentFailure(this.code);
  final String code;
}

abstract interface class TorrentWorker {
  Future<TorrentReply> request(String operation, Map<String, Object?> fields);
  Future<void> close();
}

/// Restrict the directory name to one path component on all three systems.
/// Accounts normally use hexadecimal addresses. Never interpret an address as
/// a path, including on a computer that received it from a paired phone.
String torrentAccountFolder(String address) {
  if (address.isEmpty || address.length > 96) throw const TorrentFailure('account');
  final hex = utf8.encode(address).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return 'account-$hex';
}

Directory torrentWorkspace(String owner) =>
    Directory('${DeskProfile.current.stateDir.absolute.path}/torrents/${torrentAccountFolder(owner)}');

class DesktopTorrentWorker implements TorrentWorker {
  DesktopTorrentWorker(this.owner);

  final String owner;
  final _pending = <int, Completer<TorrentReply>>{};
  Future<Process>? _opening;
  Process? _process;
  bool _closed = false;
  int _next = 0;

  String get _binary {
    final override = kDebugMode ? PlatformInfo.environment['UPLINK_TORRENTS_BIN'] : null;
    if (override != null && File(override).isAbsolute) return override;
    final bin = File(PlatformInfo.resolvedExecutable).parent;
    if (PlatformInfo.isMacOS) return '${bin.parent.path}/Helpers/uplink-torrents';
    return '${bin.path}/uplink-torrents${PlatformInfo.isWindows ? '.exe' : ''}';
  }

  Future<Process> _launch() async {
    final state = torrentWorkspace(owner);
    const private = PrivateFileWriter();
    await private.ensurePrivateDir(state.parent);
    await private.ensurePrivateDir(state);
    if (_closed) throw const TorrentFailure('disabled');
    final process = await Process.start(
      _binary, ['--state', state.path],
      workingDirectory: state.path,
      includeParentEnvironment: false,
      environment: {
        if (PlatformInfo.isWindows)
          for (final key in ['SystemRoot', 'WINDIR']) key: ?PlatformInfo.environment[key],
      },
    );
    // Do not forward helper output to logs. It could contain private paths
    // or a magnet's tracker parameters.
    process.stderr.drain<void>().ignore();
    if (_closed) {
      process.kill();
      await process.exitCode;
      throw const TorrentFailure('disabled');
    }
    _process = process;
    void lost() {
      if (!identical(_process, process)) return;
      _process = null;
      _opening = null;
      process.kill();
      _fail('worker');
    }
    unawaited(process.stdin.done.then<void>((_) {}, onError: (Object _) => lost()));
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      if (!identical(_process, process)) return;
      try {
        final message = jsonDecode(line) as TorrentReply;
        final id = message['id'] as int;
        final waiter = _pending.remove(id);
        if (waiter == null) return;
        if (message['ok'] == true) {
          waiter.complete(message);
        } else {
          final error = message['error'];
          waiter.completeError(TorrentFailure(error is String ? error : 'failed'));
        }
      } catch (_) {
        lost();
      }
    }, onError: (Object _) => lost(), onDone: lost, cancelOnError: true);
    return process;
  }

  @override
  Future<TorrentReply> request(String operation, Map<String, Object?> fields) async {
    if (_closed) throw const TorrentFailure('disabled');
    final id = ++_next;
    final line = utf8.encode('${jsonEncode({...fields, 'op': operation, 'id': id})}\n');
    // An oversized request would close the worker's input and interrupt
    // unrelated downloads. Reject it before touching the pipe.
    if (line.length > 8 * 1024 * 1024) throw const TorrentFailure('tooLarge');
    final opening = _opening ??= _launch();
    final Process p;
    try {
      p = await opening;
    } catch (e) {
      if (identical(opening, _opening)) _opening = null;
      if (e is TorrentFailure) rethrow;
      throw TorrentFailure(e is ProcessException ? 'worker' : 'storage');
    }
    if (_closed || !identical(p, _process)) throw const TorrentFailure('disabled');
    final done = Completer<TorrentReply>();
    _pending[id] = done;
    try {
      p.stdin.add(line);
      return await done.future;
    } finally {
      _pending.remove(id);
    }
  }

  void _fail(String reason) {
    for (final pending in _pending.values) {
      pending.completeError(TorrentFailure(reason));
    }
    _pending.clear();
  }

  @override
  Future<void> close() async {
    _closed = true;
    final process = _process;
    final opening = _opening;
    _process = null;
    _opening = null;
    _fail('disabled');
    if (process != null) {
      process.stdin.close().ignore();
      process.kill();
      await process.exitCode;
    } else if (opening != null) {
      // An account can disappear while Process.start is still pending.
      // The launcher will terminate that child before returning.
      await opening.then<void>((_) {}, onError: (Object _) {});
    }
  }
}
