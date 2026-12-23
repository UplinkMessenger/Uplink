part of 'native_compute_io.dart';

typedef _DigestRead = Int32 Function(Pointer<Uint8>, Size);

@Native<Int32 Function(Pointer<NativeFunction<_DigestRead>>, Pointer<Uint8>)>(symbol: 'uplink_digest_v1')
external int _digest(Pointer<NativeFunction<_DigestRead>> read, Pointer<Uint8> output);

/// The reader borrows the native buffer only for one synchronous read.
Uint8List? nativeFileDigest(int Function(Uint8List) read) {
  if (!useNativeCompute) return null;
  Object? failure;
  StackTrace? trace;
  var started = false;
  final callback = NativeCallable<_DigestRead>.isolateLocal((Pointer<Uint8> p, int length) {
    started = true;
    try {
      return read(p.asTypedList(length));
    } catch (e, stack) {
      failure = e;
      trace = stack;
      return -1;
    }
  }, exceptionalReturn: -1);
  try {
    return using((arena) {
      final out = arena<Uint8>(32);
      final int result;
      try {
        result = _digest(callback.nativeFunction, out);
      } on ArgumentError {
        if (started) rethrow;
        return null;
      }
      if (failure != null) Error.throwWithStackTrace(failure!, trace!);
      if (result != 1) throw StateError('File checksum failed');
      return Uint8List.fromList(out.asTypedList(32));
    });
  } finally {
    callback.close();
  }
}
