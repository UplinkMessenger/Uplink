// The way into the core where it is a library of the app's own: native/core/src/door.rs, built by hook/build.dart.
@DefaultAsset('package:ghost_messaging/core/door_io.dart')
library;

import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'bytes.dart';

@Native<Uint32 Function()>(symbol: 'uplink_contract', isLeaf: true)
external int _contract();

@Native<Pointer<Uint8> Function(Pointer<Uint8>, Size)>(symbol: 'uplink_room', isLeaf: true)
external Pointer<Uint8> _room(Pointer<Uint8> old, int length);

@Native<Size Function(Pointer<Uint8>)>(symbol: 'uplink_len', isLeaf: true)
external int _len(Pointer<Uint8> room);

@Native<Void Function(Pointer<Uint8>)>(symbol: 'uplink_free', isLeaf: true)
external void _free(Pointer<Uint8> room);

@Native<Pointer<Uint8> Function(Uint32, Pointer<Uint8>, Size)>(symbol: 'uplink_call')
external Pointer<Uint8> _call(int number, Pointer<Uint8> room, int length);

@Native<Void Function(Int64, Pointer, Uint32, Uint32, Pointer<Uint8>, Size)>(symbol: 'uplink_ask', isLeaf: true)
external void _ask(int port, Pointer post, int ticket, int number, Pointer<Uint8> room, int length);

/// A request, written where the core will read it.
class _Request extends Out {
  _Request(void Function(Out) write) {
    write(this);
  }

  Pointer<Uint8> at = nullptr;

  @override
  Uint8List room(int size) {
    final larger = _room(at, size);
    if (larger == nullptr) throw CoreFault('a request of $size bytes');
    at = larger;
    return at.asTypedList(size);
  }
}

class Door {
  Door(int contract) {
    // They are built together, and the message to a port is laid out as version 2 of the VM's has it.
    if (_contract() != contract || NativeApi.majorVersion != 2) throw CoreFault('a core of another build');
  }

  Future<void> open() async {}

  T call<T>(int number, void Function(Out) write, T Function(In) read) {
    final request = _Request(write);
    final said = _call(number, request.at, request.length);
    if (said == nullptr) throw CoreFault('an answer too long');
    try {
      return In.answer(said.asTypedList(_len(said)), read, lent: true);
    } finally {
      _free(said);
    }
  }

  Future<T> ask<T>(int number, void Function(Out) write, T Function(In) read) {
    if (debugCoreInline) return Future.sync(() => call(number, write, read));
    final request = _Request(write);
    final ticket = _ticket = (_ticket + 1) & 0xffffffff;
    final answer = Completer<Uint8List>();
    _asked[ticket] = answer;
    _port.keepIsolateAlive = true;
    _ask(_port.sendPort.nativePort, NativeApi.postCObject, ticket, number, request.at, request.length);
    return answer.future.then((said) => In.answer(said, read));
  }

  int _ticket = 0;
  final _asked = <int, Completer<Uint8List>>{};

  /// Where answers come, one for each isolate that asks. It keeps the isolate alive only while one is on its way.
  late final RawReceivePort _port = RawReceivePort((Uint8List said) {
    _asked.remove(ByteData.sublistView(said).getUint32(4, Endian.little))!.complete(said);
    if (_asked.isEmpty) _port.keepIsolateAlive = false;
  }, 'core');
}
