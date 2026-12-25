// Talks to TDLib, Telegram's own C library. This is the device's half of lib/inbox/td_json.dart.
// lib/inbox/telegram.dart is the client built on it.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import '../platform_info.dart';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;

import 'td_json.dart' show TdTransport;

bool _clientClosed(Map<String, Object?> event) =>
    event['@type'] == 'updateAuthorizationState' &&
    (event['authorization_state'] as Map?)?['@type'] == 'authorizationStateClosed';

/// TDLib's JSON client (libtdjson, built by tool/build/build-tdlib.sh), through its four C functions.
///
/// `td_receive` blocks, and TDLib aborts the whole process if it is ever called from two threads at once, so it is
/// called from ONE isolate for the life of the app ([_Receiver]), whatever clients come and go: each client takes
/// from it what carries its own "@client_id".
class TdJson implements TdTransport {
  TdJson._(this._lib, this._id, Stream<Map<String, Object?>> all) {
    _active.add(this);
    _sub = all.listen((j) {
      if (j['@client_id'] != _id) return;
      _out.add(j);
      if (_clientClosed(j)) _finish();
    });
  }

  static final _active = <TdJson>{};
  static Future<void>? _shutdown;
  final _closed = Completer<void>();
  bool _closing = false;

  // The library, this client's number in it, and what TDLib says for this client alone.
  final DynamicLibrary _lib;
  final int _id;
  late final StreamSubscription<Map<String, Object?>> _sub;
  final _out = StreamController<Map<String, Object?>>.broadcast();
  late final _send = _lib.lookupFunction<Void Function(Int32, Pointer<Utf8>), void Function(int, Pointer<Utf8>)>('td_send');

  // The library once opened, and where it was found: the receiving isolate opens it again by that path.
  static String? _path;
  static DynamicLibrary? _opened;

  /// Where the library is: inside the app on a Mac (Contents/Frameworks), by name on Android (the APK's lib folder),
  /// or [fetched], the path of one a computer fetched (lib/inbox/helper_store.dart).
  static DynamicLibrary? open({String? fetched}) {
    if (_opened != null) return _opened;
    final tries = <String>[
      ?fetched,
      if (PlatformInfo.isAndroid && !kReleaseMode) 'libtdjson.so',
      if (PlatformInfo.isMacOS && !kReleaseMode) ...[
        '${File(PlatformInfo.resolvedExecutable).parent.parent.path}/Frameworks/libtdjson.dylib',
        // A build run from the checkout (flutter run, flutter test), before the release puts it in the app.
        // Never looked for by a released app: whatever folder it was started in could hold anything.
        if (!kReleaseMode) '${Directory.current.path}/build/tdlib/mac/libtdjson.dylib',
      ],
    ];
    for (final path in tries) {
      try {
        _opened = DynamicLibrary.open(path);
        _path = path;
        return _opened;
      } catch (_) {}
    }
    return null;
  }

  /// A new TDLib client, or null where the library is not in this build.
  static Future<TdJson?> start({String? fetched}) async {
    if (_shutdown != null) return null;
    final lib = open(fetched: fetched);
    if (lib == null) return null;
    final all = await _Receiver.start(lib, _path!);
    if (_shutdown != null) return null;
    final create = lib.lookupFunction<Int32 Function(), int Function()>('td_create_client_id');
    return TdJson._(lib, create(), all);
  }

  @override
  Stream<Map<String, Object?>> get received => _out.stream;

  @override
  void send(Map<String, Object?> request) {
    if (_closed.isCompleted || _closing) return;
    final s = jsonEncode(request).toNativeUtf8();
    _send(_id, s);
    malloc.free(s);
  }

  @override
  void close() {
    if (_closing || _closed.isCompleted) return;
    send({'@type': 'close'});
    _closing = true;
  }

  void _finish() {
    if (_closed.isCompleted) return;
    _active.remove(this);
    unawaited(_sub.cancel());
    unawaited(_out.close());
    _closed.complete();
  }

  /// Close every client without logging out. Keep receiving through the
  /// final authorizationStateClosed before AppKit tears down the library.
  static Future<void> shutdown() => _shutdown ??= _closeAll();

  static Future<void> _closeAll() async {
    final clients = _active.toList();
    try {
      for (final client in clients) {
        client.close();
      }
      await Future.wait([for (final client in clients) client._closed.future])
          .timeout(const Duration(seconds: 3));
    } finally {
      await _Receiver.stop();
    }
  }
}

/// The one isolate that calls `td_receive`, a second at a time, for as long as the app runs.
class _Receiver {
  static Future<Stream<Map<String, Object?>>>? _started;
  static final _control = Completer<SendPort>();
  static final _stopped = Completer<void>();

  static Future<void> stop() async {
    if (_started == null) return;
    await _started;
    if (!_stopped.isCompleted) (await _control.future).send(null);
    await _stopped.future;
  }

  /// Everything TDLib says, for every client: the isolate is started at the first asking and the same stream handed
  /// back after.
  static Future<Stream<Map<String, Object?>>> start(DynamicLibrary lib, String path) => _started ??= () async {
        final execute = lib.lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>), Pointer<Utf8> Function(Pointer<Utf8>)>('td_execute');
        // TDLib's own log, kept to errors: it writes to stderr otherwise.
        final quiet = jsonEncode({'@type': 'setLogVerbosityLevel', 'new_verbosity_level': 1}).toNativeUtf8();
        execute(quiet);
        malloc.free(quiet);
        final port = ReceivePort();
        final out = StreamController<Map<String, Object?>>.broadcast();
        // What TDLib says is read (JSON) in the receiving isolate, not here: thousands of updates as it starts were
        // each parsed on the thread that draws (docs/reports/performance-audit.md, finding 2). A map comes across as it is.
        port.listen((m) {
          if (m is SendPort) _control.complete(m);
          if (m is Map<String, Object?>) out.add(m);
          if (m == null) {
            port.close();
            unawaited(out.close());
            _stopped.complete();
          }
        });
        await Isolate.spawn(_loop, (port.sendPort, path), debugName: 'tdlib', onExit: port.sendPort);
        return out.stream;
      }();

  // A native receive can block for one second. Yield between batches so
  // the stop request is handled outside FFI, even under constant traffic.
  static Future<void> _loop((SendPort, String) args) async {
    final (out, path) = args;
    final lib = DynamicLibrary.open(path);
    final receive = lib.lookupFunction<Pointer<Utf8> Function(Double), Pointer<Utf8> Function(double)>('td_receive');
    final control = ReceivePort();
    var stopping = false;
    control.listen((_) => stopping = true);
    out.send(control.sendPort);
    var batch = 0;
    var justClosed = false;
    while (!stopping) {
      // After the closing event, let the owner acknowledge it without
      // leaving the receiver inside another full second of native waiting.
      final r = receive(justClosed ? .02 : 1.0);
      justClosed = false;
      if (r != nullptr) {
        try {
          final j = jsonDecode(r.toDartString());
          if (j is Map<String, Object?>) {
            out.send(j);
            justClosed = _clientClosed(j);
          }
        } catch (_) {}
        if (!justClosed && ++batch < 64) continue;
      }
      batch = 0;
      await Future<void>.delayed(Duration.zero);
    }
    control.close();
  }
}
