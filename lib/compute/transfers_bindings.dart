// Seals, opens and checksums files in Rust, for lib/files/transfer_crypto.dart and lib/files/file_digest.dart.
// Part of lib/compute/native_compute_io.dart. The memory a key was in is wiped before it is given back.
part of 'native_compute_io.dart';

@Native<Int32 Function(Pointer<Uint8>, Size, Size, Uint32)>(symbol: 'uplink_file_chunk_v1')
external int _fileChunk(Pointer<Uint8> packet, int length, int aadLength, int seal);

@Native<Int32 Function(Pointer<Uint8>, Size)>(symbol: 'uplink_wipe_v1')
external int _clear(Pointer<Uint8> buffer, int length);

/// Clears what a key or an opened file was in, before the memory goes back.
/// For 4 MiB, Dart's own fill takes longer than the encryption does.
void _wipe(Pointer<Uint8> buffer, int length) {
  if (ifFound(() => _clear(buffer, length)) != 1) buffer.asTypedList(length).fillRange(0, length, 0);
}

/// [data] includes its trailing 16-byte tag when opening. A failed
/// authentication never exposes partial output or selects a second decoder.
/// Throws [NativeMissing] where there is no library to ask.
Uint8List? nativeFileChunk(Uint8List key, Uint8List nonce, Uint8List aad, Uint8List data, {required bool seal}) {
  if (!useNativeCompute || key.length != 32 || nonce.length != 12 || aad.length > 1024) return null;
  const tag = 16;
  final plain = seal ? data.length : data.length - tag;
  if (plain < 0 || plain > 4 << 20) return null;
  final start = 44 + aad.length;
  final size = start + plain + tag;
  return using((arena) {
    final packet = arena<Uint8>(size);
    final bytes = packet.asTypedList(size);
    try {
      bytes
        ..setAll(0, key)
        ..setAll(32, nonce)
        ..setAll(44, aad)
        ..setAll(start, data);
      final done = ifFound(() => _fileChunk(packet, size, aad.length, seal ? 1 : 0)) ?? (throw const NativeMissing());
      if (done != 1) return null;
      return bytes.sublist(start, seal ? size : size - tag);
    } finally {
      _wipe(packet, size);
    }
  });
}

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

@Native<Int32 Function(Pointer<Uint8>, Size)>(symbol: 'uplink_peer_batch_v1')
external int _peerKeys(Pointer<Uint8> packet, int size);

/// 33-byte compressed public keys go in. Each result is a 32-byte route
/// key, or null for a peer that failed public key validation.
List<Uint8List?>? nativePeerKeys(Uint8List scalar, List<Uint8List> peers) {
  if (!useNativeCompute || scalar.length != 32 || peers.isEmpty || peers.length > 512 || peers.any((p) => p.length != 33)) return null;
  return using((arena) {
    final size = 32 + 33 * peers.length;
    final buffer = arena<Uint8>(size);
    final bytes = buffer.asTypedList(size);
    try {
      bytes.setAll(0, scalar);
      for (var i = 0; i < peers.length; i++) {
        bytes.setAll(32 + 33 * i, peers[i]);
      }
      final done = ifFound(() => _peerKeys(buffer, size));
      if (done == null) return null;
      if (done != 1) throw StateError('Could not prepare peer keys');
      return [
        for (var pos = 32; pos < size; pos += 33)
          if (bytes[pos] == 1) bytes.sublist(pos + 1, pos + 33) else null,
      ];
    } finally {
      _wipe(buffer, size);
    }
  });
}
