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
  Map<String, dynamic> ready = const {};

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
      if (own != null && (offer == null || !await _core.pairShow(own, offer))) throw const LinkDown();
      final step = await _core.pairDial(
        line: _line,
        endpoint: (local: transport.via == 'local', name: name, app: app, how: mode),
        key: pairKey,
        link: link,
      );
      if (_closed) {
        await _core.pairClose(_line);
        return;
      }
      _sub = transport.frames.listen(
        (frame) => _queue(() async => _apply(await _core.pairFrame(_line, frame))),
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

  Future<void> _apply(core.PairStep step, {Completer<dynamic>? request}) async {
    if (_closed) return;
    _wake?.cancel();
    final before = _state;
    _state = step.state;
    final state = _state;
    if (request != null) {
      final id = int.tryParse(step.message ?? '');
      if (id == null) {
        request.completeError(const LinkDown());
      } else {
        _waiting[id] = request;
      }
    }
    for (final frame in step.frames) {
      transport.send(frame);
    }
    for (final id in step.timedOut) {
      _waiting.remove(id)?.completeError(const LinkDown('The phone did not answer'));
    }
    if (request == null && step.message != null) {
      final m = jsonDecode(step.message!) as Map<String, dynamic>;
      switch (core.pairDelivery(
        kind: m['t'] is String ? m['t'] as String : null, error: m['err'] != null, opened: _opened.isCompleted, success: m['ok'] == true,
      )) {
        case core.PairDelivery.refused:
          throw LinkRefused(m['err'].toString());
        case core.PairDelivery.ready:
          ready = m;
        case core.PairDelivery.success:
          _waiting.remove(m['id'])?.complete(m['r']);
        case core.PairDelivery.failure:
          _waiting.remove(m['id'])?.completeError(PhoneError('${m['e'] ?? 'The phone could not do that'}'));
        case core.PairDelivery.event:
          _events.add((name: m['m'] as String, args: (m['a'] as Map?)?.cast<String, dynamic>() ?? const {}));
        case core.PairDelivery.skip:
          break;
      }
    }
    final effect = core.pairStepEffect(
      save: state?.save, mine: state?.mine == true, theirs: state?.theirs == true, confirmed: before?.theirs == true,
    );
    if (effect.confirmed) _events.add((name: 'confirmed', args: const {}));
    switch (effect.commit) {
      case core.PairCommit.close:
        await close();
        return;
      case core.PairCommit.forget:
        _events.add((name: 'unpaired', args: const {}));
        return;
      case core.PairCommit.acknowledge:
        return _apply(await _core.pairStored(_line, true));
      case core.PairCommit.material:
        final value = await _core.pairMaterial(_line);
        if (value == null || _closed) throw const LinkDown();
        var saved = false;
        try {
          if (state!.save == core.PairSave.link && _onNext != null) {
            await _onNext!(value);
            saved = true;
          } else if (state.save == core.PairSave.paired) {
            saved = await _save(this, value, state);
          }
        } catch (_) {
          await _core.pairStored(_line, false);
          rethrow;
        }
        return _apply(await _core.pairStored(_line, saved));
      case core.PairCommit.proceed:
        break;
    }
    if (live && !_opened.isCompleted) _opened.complete();
    if (step.wake case final at?) {
      _wake = Timer(Duration(milliseconds: at - AppCore.clock().millisecondsSinceEpoch), () {
        unawaited(_queue(() async => _apply(await _core.pairDue(_line))));
      });
    }
  }

  Future<dynamic> request(String method, [Map<String, dynamic>? args, Duration? timeout]) {
    if (!live) return Future.error(const LinkDown());
    final reply = Completer<dynamic>();
    unawaited(_queue(() async {
      final step = await _core.pairRequest(line: _line, method: method, args: args == null ? null : jsonEncode(args), timeout: timeout?.inMilliseconds ?? pairTimers.request);
      await _apply(step, request: reply);
    }).then((_) {
      if (_closed && !reply.isCompleted) reply.completeError(const LinkDown());
    }));
    return reply.future;
  }

  Future<void> event(String name, [Map<String, dynamic>? args]) => _queue(() async {
    if (!live) return;
    final step = name == 'confirmed'
        ? await _core.pairConfirm(_line)
        : await _core.pairEvent(line: _line, name: name, args: args == null ? null : jsonEncode(args));
    await _apply(step);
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
