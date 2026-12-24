// Runs a message search off the screen's thread, or at once where the list is small. Only the latest query is answered.
// Part of lib/compute/native_search_io.dart.
part of 'native_search_io.dart';

WorkerFactory? get platformSearch => _open;

// A bounded native call avoids isolate startup for small lists. Large rows
// still take the worker route even if there are very few of them.
MessageWorker _open(SearchInput input) {
  if (input.length <= 96) {
    final rows = List.generate(input.length, input.row, growable: false);
    final size = rows.fold<int>(0, (n, r) => n + r.title.length + r.detail.length + r.keywords.length);
    if (size <= 16384) {
      final index = NativeSearch(input.snapshot, rows.length);
      try {
        index.append(0, rows);
        return index;
      } catch (_) {
        index.close();
        rethrow;
      }
    }
  }
  return SearchIsolate(input);
}

/// Keep one pending edit and one batch of strings in transit. No Flutter
/// objects or arbitrary closures travel to the worker.
class SearchIsolate implements MessageWorker {
  SearchIsolate(this._input) {
    _replies.listen(_receive);
    unawaited(_start());
  }

  final SearchInput _input;
  final _replies = ReceivePort();
  SendPort? _commands;
  int? _handle;
  int _sent = 0;
  bool _closed = false, _ready = false;
  MessageQuery? _latest;
  int? _running;
  Completer<MessageReply?>? _answer;

  Future<void> _start() async {
    final port = _replies.sendPort;
    try {
      await Isolate.spawn(_serve, (port, _input.snapshot, _input.length), onExit: port, onError: port, debugName: 'Message search');
    } catch (_) {
      _replies.close();
      close();
    }
  }

  void _sendBatch() {
    if (_closed) return;
    if (_sent == _input.length) {
      _commands!.send(true);
      return;
    }
    try {
      final end = (_sent + 1024).clamp(0, _input.length);
      final batch = <SearchRow>[];
      var units = 0;
      while (_sent < end && units < 128 << 10) {
        final row = _input.row(_sent++);
        batch.add(row);
        units += row.title.length + row.detail.length + row.keywords.length;
      }
      _commands!.send(batch);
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
        _sendBatch();
      }
    } else if (event == true) {
      _sendBatch();
    } else if (event is int) {
      _handle = event;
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
      if (_handle case final handle?) cancelNative(handle, id);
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

Future<void> _serve((SendPort, Snapshot, int) config) async {
  final (replies, snapshot, count) = config;
  final commands = ReceivePort();
  replies.send(commands.sendPort);
  NativeSearch? index;
  try {
    index = NativeSearch(snapshot, count);
    var first = 0;
    await for (final event in commands) {
      if (event == null) break;
      if (event is List<SearchRow>) {
        index.append(first, event);
        first += event.length;
        replies.send(true);
      } else if (event == true) {
        if (first != count) break;
        replies.send(index.handle);
      } else if (event is MessageQuery) {
        replies.send(index.find(event) ?? false);
      }
    }
  } on FormatException {
    // The exit signal abandons the entire snapshot and requests a retry.
  } finally {
    index?.close();
    commands.close();
  }
}
