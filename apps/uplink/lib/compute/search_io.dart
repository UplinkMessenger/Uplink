import 'dart:async';
import 'dart:isolate';

import 'message_search.dart';
import 'native_search_io.dart';

WorkerFactory? get platformSearch => SearchIsolate.new;

/// One isolate per active snapshot. Never send Flutter objects, action closures
/// or the whole index through a port. Keep at most one waiting edit.
class SearchIsolate implements MessageWorker {
  SearchIsolate(this._input, {required bool native}) {
    _replies.listen(_receive);
    unawaited(_start(native));
  }

  final SearchInput _input;
  final _replies = ReceivePort();
  SendPort? _commands;
  CancelToken? _cancel;
  bool _closed = false, _ready = false;
  MessageQuery? _latest;
  int? _running;
  Completer<MessageReply?>? _answer;

  Future<void> _start(bool native) async {
    final port = _replies.sendPort;
    try {
      await Isolate.spawn(_serve, (port, _input.snapshot, native), onExit: port, onError: port, debugName: 'Message search');
    } catch (_) {
      _replies.close();
      close();
    }
  }

  Future<void> _sendRows(SendPort port) async {
    try {
      final watch = Stopwatch()..start();
      for (var start = 0; start < _input.length; start += 1024) {
        if (_closed) return;
        final end = (start + 1024).clamp(0, _input.length);
        port.send([for (var i = start; i < end; i++) _input.row(i)]);
        if (watch.elapsedMicroseconds >= 1500) {
          await Future<void>.delayed(Duration.zero);
          watch.reset();
        }
      }
      if (!_closed) port.send(true);
    } catch (_) {
      close();
    }
  }

  void _receive(dynamic event) {
    if (event is SendPort) {
      _commands = event;
      if (_closed) {
        event.send(null);
        _replies.close();
      } else {
        unawaited(_sendRows(event));
      }
    } else if (event is CancelToken || event == true) {
      if (event is CancelToken) _cancel = event;
      _ready = true;
      _dispatch();
    } else if (event is MessageReply || event == false) {
      final finished = _running;
      _running = null;
      if (_latest?.id == finished && _answer != null) {
        _answer!.complete(event is MessageReply && event.validFor(_latest!, _input.length) ? event : null);
        _answer = null;
        _latest = null;
      }
      _dispatch();
    } else {
      // Startup failure, uncaught worker error or unexpected exit.
      _replies.close();
      close();
    }
  }

  @override
  Future<MessageReply?> find(MessageQuery query) {
    if (_closed || query.snapshot != _input.snapshot) return Future.value();
    cancel();
    _latest = query;
    final answer = _answer = Completer<MessageReply?>();
    _dispatch();
    return answer.future;
  }

  void _dispatch() {
    if (_closed || !_ready || _running != null || _latest == null) return;
    _running = _latest!.id;
    _commands!.send(_latest);
  }

  @override
  void cancel() {
    if (_running case final id?) {
      if (_cancel case final token?) cancelNative(token, id);
    }
    _latest = null;
    _answer?.complete(null);
    _answer = null;
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    cancel();
    // Keep the handshake alive if we closed before the isolate started.
    if (_commands != null) {
      _commands!.send(null);
      _replies.close();
    }
  }
}

Future<void> _serve((SendPort, Snapshot, bool) config) async {
  const shadow = String.fromEnvironment('UPLINK_SEARCH') == 'shadow';
  final (replies, snapshot, native) = config;
  final commands = ReceivePort();
  replies.send(commands.sendPort);
  final rows = <PreparedMessage>[];
  NativeSearch? index;
  try {
    await for (final event in commands) {
      if (event == null) break;
      if (event is List<SearchRow>) {
        rows.addAll(event.map(PreparedMessage.new));
      } else if (event == true) {
        if (native) index = NativeSearch.open(snapshot, rows);
        if (index != null && !shadow) rows.clear();
        replies.send(index?.token ?? true);
      } else if (event is MessageQuery) {
        final reply = index?.find(event);
        if (index == null || shadow) {
          final dart = dartMatches(rows, event);
          if (shadow && reply != null && !_same(reply, dart)) {
            // Never publish the native answer in comparison builds.
            index?.close();
            index = null;
            replies.send(false);
          } else {
            replies.send(dart);
          }
        } else {
          replies.send(reply ?? false);
        }
      }
    }
  } finally {
    index?.close();
    commands.close();
  }
}

bool _same(MessageReply a, MessageReply b) {
  if (a.snapshot != b.snapshot || a.id != b.id || a.total != b.total || a.slots.length != b.slots.length) return false;
  for (var i = 0; i < a.slots.length; i++) {
    if (a.slots[i] != b.slots[i]) return false;
  }
  return true;
}
