// The way into the core in a browser, which has it as WebAssembly (web/uplink_core.wasm, built by
// tool/build/build-core-web.mjs). The page has a copy of its own for what is answered at once. What may take its time
// goes to a worker with a second one (web/uplink_core.js), so that the page never waits for it.
import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'bytes.dart';

@JS('WebAssembly.compileStreaming')
external JSPromise<JSObject> _compile(JSPromise<web.Response> response);

@JS('WebAssembly.Instance')
extension type _Instance._(JSObject _) implements JSObject {
  external _Instance(JSObject module, _World world);
  external _Core get exports;
}

/// What the core asks of the browser: random bytes (src/door.rs).
extension type _World._(JSObject _) implements JSObject {
  external factory _World({_Asked env});
}

extension type _Asked._(JSObject _) implements JSObject {
  external factory _Asked({@JS('uplink_random') JSFunction random});
}

extension type _Core._(JSObject _) implements JSObject {
  external _Memory get memory;
  @JS('uplink_contract')
  external int contract();
  @JS('uplink_room')
  external int room(int old, int length);
  @JS('uplink_len')
  external int len(int room);
  @JS('uplink_free')
  external void free(int room);
  @JS('uplink_call')
  external int call(int number, int room, int length);
}

extension type _Memory._(JSObject _) implements JSObject {
  external JSArrayBuffer get buffer;
}

/// What goes to the worker (the core once, then requests) and comes back from it: no answer where the core failed.
extension type _Post._(JSObject _) implements JSObject {
  external factory _Post.core({JSObject module});
  external factory _Post.ask({int ticket, int number, JSUint8Array request});
  external int get ticket;
  external JSUint8Array? get said;
}

/// A request written in the page's own copy of the core.
class _Request extends Out {
  _Request(this._core, void Function(Out) write) {
    write(this);
  }

  final _Core _core;
  int at = 0;

  @override
  Uint8List room(int size) {
    at = _core.room(at, size);
    if (at == 0) throw CoreFault('a request of $size bytes');
    // The memory may have been moved to make room.
    return _core.memory.buffer.toDart.asUint8List(at, size);
  }
}

/// A request written here, to be sent to the worker.
class _Message extends Out {
  _Message(void Function(Out) write) {
    write(this);
  }

  @override
  Uint8List room(int size) => Uint8List(size)..setRange(0, length, written);
}

class Door {
  Door(this._contract);

  final int _contract;
  late final JSObject _module;
  late _Core _core;

  Future<void> open() async {
    _module = await _compile(web.window.fetch('uplink_core.wasm'.toJS)).toDart;
    _core = _start();
    if (_core.contract().toUnsigned(32) != _contract) throw CoreFault('a core of another build');
  }

  _Core _start() {
    late final _Core core;
    void random(int at, int length) => web.window.crypto.getRandomValues(core.memory.buffer.toDart.asUint8List(at, length).toJS);
    return core = _Instance(_module, _World(env: _Asked(random: random.toJS))).exports;
  }

  T call<T>(int number, void Function(Out) write, T Function(In) read) {
    final int said;
    try {
      final request = _Request(_core, write);
      said = _core.call(number, request.at, request.length);
    } on CoreFault {
      rethrow;
    } catch (_) {
      // A fault stops a copy of the core where it stands. This one keeps nothing from call to call, so another is as good.
      _core = _start();
      throw CoreFault('call $number');
    }
    if (said == 0) throw CoreFault('an answer too long');
    final answer = _core.memory.buffer.toDart.asUint8List(said, _core.len(said));
    try {
      return In.answer(answer, read, lent: true);
    } finally {
      _core.free(said);
    }
  }

  Future<T> ask<T>(int number, void Function(Out) write, T Function(In) read) {
    if (debugCoreInline) return Future.sync(() => call(number, write, read));
    final request = _Message(write).written;
    final ticket = _ticket++;
    final answer = Completer<Uint8List>();
    _asked[ticket] = answer;
    _worker.postMessage(_Post.ask(ticket: ticket, number: number, request: request.toJS));
    return answer.future.then((said) => In.answer(said, read));
  }

  int _ticket = 0;
  final _asked = <int, Completer<Uint8List>>{};

  late final _worker = web.Worker('uplink_core.js'.toJS)
    ..onmessage = ((web.MessageEvent event) {
      final post = event.data as _Post, said = post.said, answer = _asked.remove(post.ticket)!;
      said == null ? answer.completeError(CoreFault('in the worker')) : answer.complete(said.toDart);
    }).toJS
    ..onerror = ((web.Event _) {
      for (final answer in _asked.values) {
        answer.completeError(CoreFault('the worker did not start'));
      }
      _asked.clear();
    }).toJS
    ..postMessage(_Post.core(module: _module));
}
