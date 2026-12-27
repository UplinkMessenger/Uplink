import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../../app_core.dart';

/// Shared, immutable defaults. Tests can override individual timers on PhoneLink.
final pairTimers = core.pairTimers();

/// What carries frames between the Mac and the phone: a socket on the local network ([TcpTransport]) or the relay
/// (`RelaySocket`). A session ([LinkSession]) is the same over either.
abstract class FrameTransport {
  /// local, relay.
  String get via;

  /// The frames that arrive; done when the connection ends.
  Stream<Uint8List> get frames;
  void send(Uint8List frame);
  Future<void> close();
}

/// A connection straight to the phone: each frame with its length, four bytes, before it (android DeskService).
class TcpTransport implements FrameTransport {
  TcpTransport._(this._socket) {
    _socket.listen(_onBytes, onDone: _end, onError: (_) => _end(), cancelOnError: true);
    // A write to a connection the phone has dropped fails here, not where it was written: taken as the end.
    _socket.done.then((_) {}, onError: (_) => _end());
  }

  /// Dials the phone at [host] and [port]. Throws where nothing answers within [timeout].
  static Future<TcpTransport> connect(String host, int port, {Duration? timeout}) async {
    final socket = await Socket.connect(host, port, timeout: timeout ?? Duration(milliseconds: pairTimers.connect));
    socket.setOption(SocketOption.tcpNoDelay, true);
    return TcpTransport._(socket);
  }

  final Socket _socket;
  final _frames = StreamController<Uint8List>();

  /// The bytes that have come and are not yet a whole frame.
  final _buffer = BytesBuilder(copy: false);
  bool _closed = false;

  @override
  String get via => 'local';

  @override
  Stream<Uint8List> get frames => _frames.stream;

  /// Cuts what has arrived into frames by their lengths and passes each whole one on; the rest waits for more.
  /// A length of nothing, or over the largest a frame may be, ends the connection.
  void _onBytes(Uint8List bytes) {
    _buffer.add(bytes);
    var all = _buffer.takeBytes();
    var at = 0;
    while (all.length - at >= 4) {
      final length = core.pairFrameSize(Uint8List.sublistView(all, at, at + 4), all.length - at - 4);
      if (length == 0) {
        _end();
        return;
      }
      if (length == null) break;
      _frames.add(Uint8List.sublistView(all, at + 4, at + 4 + length));
      at += 4 + length;
    }
    if (at < all.length) _buffer.add(Uint8List.sublistView(all, at));
  }

  void _end() {
    if (_closed) return;
    _closed = true;
    _socket.destroy();
    _frames.close();
  }

  @override
  void send(Uint8List frame) {
    if (_closed) return;
    try {
      _socket.add(core.pairTcp(frame)!);
    } catch (_) {
      _end();
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    // What was said last is sent before the connection goes.
    try {
      await _socket.flush().timeout(Duration(milliseconds: pairTimers.flush));
    } catch (_) {}
    _end();
  }
}

/// The phone answered a hello with a refusal: `unknown` is a pairing it does not have.
class LinkRefused implements Exception {
  const LinkRefused(this.why);
  final String why;

  @override
  String toString() => 'The phone refused: $why';
}

/// There is no connection to the phone to ask over, or it ended before the answer came.
class LinkDown implements Exception {
  const LinkDown([this.message = 'Your phone isn\'t reachable']);
  final String message;

  @override
  String toString() => message;
}

/// The phone answered a request with an error of its own: its words.
class PhoneError implements Exception {
  const PhoneError(this.message);
  final String message;

  @override
  String toString() => message;
}

/// A socket and its waiting callers. The core owns the handshake, deadlines, keys, frame counters
/// and request numbers. Writes to the key store finish before the next incoming frame is taken.
class LinkSession {
  LinkSession(this.transport, this._core, this._save);
  final FrameTransport transport;
  final core.Core _core;
  final Future<bool> Function(LinkSession, Uint8List, core.PairState) _save;
  static int _next = 0;
  final int _line = ++_next;
  final _waiting = <int, Completer<dynamic>>{};
  final _events = StreamController<({String name, Map<String, dynamic> args})>.broadcast();
  final _done = Completer<void>();
  final _opened = Completer<void>();
  Future<void> _tail = Future.value();
  Future<void> Function(Uint8List next)? _onNext;
  StreamSubscription<Uint8List>? _sub;
  Timer? _wake;
  core.PairState? _state;
  bool _closed = false;
  String readyJson = '{}';
  Map<String, dynamic> get ready => jsonDecode(readyJson) as Map<String, dynamic>;

  String? get code => _state?.code;
  bool get live => !_closed && _state?.live == true;
  bool get closed => _closed;
  Future<void> get done => _done.future;
  Stream<({String name, Map<String, dynamic> args})> get events => _events.stream;

  Future<void> _queue(Future<void> Function() job) {
    final queued = _tail.then((_) async {
      if (!_closed) await job();
    });
    _tail = queued.catchError((Object error, StackTrace trace) {
      if (!_opened.isCompleted) _opened.completeError(error, trace);
      _end();
      unawaited(transport.close());
    });
    return _tail;
  }

  Future<void> open({
    Uint8List? pairKey,
    Uint8List? link,
    Future<void> Function(Uint8List next)? onNext,
    Uint8List? own,
    String? offer,
    required String name,
    required String mode,
    String app = '',
    Duration? timeout,
  }) async {
    _onNext = onNext;
    unawaited(_queue(() async {
      final step = await _core.pairSessionStart(
        line: _line, endpoint: (local: transport.via == 'local', name: name, app: app, how: mode),
        own: own, offer: offer, key: pairKey, link: link,
      );
      if (step == null) throw const LinkDown();
      if (_closed) {
        await _core.pairClose(_line);
        return;
      }
      _sub = transport.frames.listen(
        (frame) => _queue(() async => _apply(await _core.pairSessionFrame(_line, frame))),
        onDone: () => _queue(() async => _end()),
        onError: (_) => _queue(() async => _end()),
        cancelOnError: true,
      );
      await _apply(step);
    }));
    try {
      await _opened.future.timeout(timeout ?? Duration(milliseconds: pairTimers.hello));
    } catch (error) {
      await close();
      if (error is LinkRefused || error is LinkDown) rethrow;
      throw LinkDown(error is TimeoutException ? 'The phone did not answer' : 'The connection ended: $error');
    }
  }

  Future<void> _apply(core.PairSessionPlan step, {Completer<dynamic>? request}) async {
    if (_closed) return;
    _wake?.cancel();
    _state = step.state;
    for (final action in step.actions) {
      switch (action.op) {
        case core.PairSessionOp.bind:
          _waiting[action.number] = request!;
        case core.PairSessionOp.unavailable:
          request!.completeError(const LinkDown());
        case core.PairSessionOp.write:
          for (final frame in step.frames) {
            transport.send(frame);
          }
        case core.PairSessionOp.timeout:
          _waiting.remove(action.number)?.completeError(const LinkDown('The phone did not answer'));
        case core.PairSessionOp.refuse:
          throw LinkRefused(action.text);
        case core.PairSessionOp.ready:
          readyJson = action.json;
        case core.PairSessionOp.resolve:
          _waiting.remove(action.number)?.complete(jsonDecode(action.json));
        case core.PairSessionOp.reject:
          _waiting.remove(action.number)?.completeError(PhoneError(action.text));
        case core.PairSessionOp.event:
          _events.add((name: action.text, args: jsonDecode(action.json) as Map<String, dynamic>));
        case core.PairSessionOp.close:
          return close();
        case core.PairSessionOp.savePair:
        case core.PairSessionOp.saveLink:
          final value = await _core.pairMaterial(_line);
          if (value == null || _closed) throw const LinkDown();
          var saved = false;
          try {
            if (action.op == core.PairSessionOp.savePair) {
              saved = await _save(this, value, step.state!);
            } else if (_onNext case final write?) {
              await write(value);
              saved = true;
            }
          } catch (_) {
            await _core.pairSessionStored(_line, false);
            rethrow;
          }
          return _apply(await _core.pairSessionStored(_line, saved));
        case core.PairSessionOp.open:
          _opened.complete();
        case core.PairSessionOp.wake:
          _wake = Timer(Duration(milliseconds: action.number - AppCore.clock().millisecondsSinceEpoch), () {
            unawaited(_queue(() async => _apply(await _core.pairSessionDue(_line))));
          });
      }
    }
  }

  Future<dynamic> request(String method, [Map<String, dynamic>? args, Duration? timeout]) {
    if (!live) return Future.error(const LinkDown());
    final reply = Completer<dynamic>();
    unawaited(_queue(() async {
      final step = await _core.pairSessionRequest(line: _line, method: method, args: args == null ? null : jsonEncode(args), timeout: timeout?.inMilliseconds ?? pairTimers.request);
      await _apply(step, request: reply);
    }).then((_) {
      if (_closed && !reply.isCompleted) reply.completeError(const LinkDown());
    }));
    return reply.future;
  }

  Future<void> event(String name, [Map<String, dynamic>? args]) => _queue(() async {
    if (!live) return;
    await _apply(await _core.pairSessionEvent(line: _line, name: name, args: args == null ? null : jsonEncode(args)));
  });

  void _end() {
    if (_closed) return;
    _closed = true;
    _wake?.cancel();
    _sub?.cancel();
    if (!_opened.isCompleted) _opened.completeError(const LinkDown());
    for (final w in _waiting.values) {
      if (!w.isCompleted) w.completeError(const LinkDown());
    }
    _waiting.clear();
    _events.close();
    _done.complete();
    unawaited(_core.pairClose(_line));
  }

  Future<void> close() async {
    if (_closed) return;
    _end();
    await transport.close();
  }
}
