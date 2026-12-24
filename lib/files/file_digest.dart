import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:uplink_crypto/aside.dart';
import '../compute/native_compute.dart' show nativeFileDigest;
import '../desktop/update_native.dart' show nativeUpdateDigest;
import 'package:uplink_crypto/crypto.dart';
import '../platform_info.dart';
import 'apple_sha.dart';

/// The SHA-256 of the file at [path], in hex, read four MiB at a time: run on another isolate.
String shaOfFile(String path, {void Function(int read)? told, @visibleForTesting bool plain = false}) {
  // [plain]: the Dart reader even where the device has its own, for a test of it on a Mac.
  final raf = File(path).openSync();
  try {
    var read = 0;
    int next(Uint8List buf) {
      final n = raf.readIntoSync(buf);
      if (n > 0) {
        read += n;
        told?.call(read);
      }
      return n;
    }

    if (!plain && (PlatformInfo.isAndroid || PlatformInfo.isWindows)) {
      final digest = nativeFileDigest(next);
      if (digest != null) return NetCrypto.hex(digest);
    }
    final hash = (plain ? null : _AppleSha.open()) ?? _DartSha();
    try {
      final buf = Uint8List(4 << 20);
      while (true) {
        final n = next(buf);
        if (n <= 0) break;
        hash.add(buf, n);
      }
      return NetCrypto.hex(hash.end());
    } finally {
      hash.close();
    }
  } finally {
    raf.closeSync();
  }
}

/// [shaOfFile] off the screen's thread, saying how far it has read as it goes ([told], a few times a second at most).
/// A big file takes minutes even at its fastest, so it has to be able to say where it is.
Future<String> shaOfFileAside(String path, {void Function(int read)? told}) async {
  if (told == null) {
    // The bundled Rust reader streams directly from disk. Development builds
    // can omit it. Fall back to the Dart reader for ordinary file errors too.
    if (PlatformInfo.isLinux) {
      final digest = await nativeUpdateDigest(path);
      if (digest != null) return digest;
    }
    return runAside(() => shaOfFile(path));
  }
  final port = ReceivePort();
  final done = Completer<String>();
  port.listen((m) {
    if (m is int) {
      told(m);
    } else if (m is String) {
      done.complete(m);
    } else if (!done.isCompleted) {
      done.completeError(
        m is List && m.isNotEmpty ? FileSystemException('${m.first}', path) : FileSystemException('The file could not be read.', path),
      );
    }
  });
  try {
    await Isolate.spawn(_shaTelling, (path, port.sendPort), onError: port.sendPort, errorsAreFatal: true);
    return await done.future;
  } finally {
    port.close();
  }
}

/// The isolate's side of [shaOfFileAside]: sends how many bytes are read, four times a second at most, and ends by
/// sending the hash.
void _shaTelling((String, SendPort) job) {
  final (path, port) = job;
  final clock = Stopwatch()..start();
  var last = 0;
  final sha = shaOfFile(
    path,
    told: (read) {
      if (clock.elapsedMilliseconds - last < 250) return;
      last = clock.elapsedMilliseconds;
      port.send(read);
    },
  );
  Isolate.exit(port, sha);
}

/// A browser download's SHA-256, taken as its chunks come.
class FileDigestSink {
  final _hash = _DartSha();

  void add(Uint8List bytes) => _hash.add(bytes, bytes.length);
  String hex() => NetCrypto.hex(_hash.end());
}

/// SHA-256 a piece at a time. The plain Dart one (package:crypto) reads about 100 MB a second, five times what
/// pointycastle's did (19 MB/s: twenty minutes and more for a 26 GB file); a Mac's and an iPhone's own, on the
/// processor's SHA instructions, reads faster than the disk gives it.
abstract class _Sha {
  // Takes the first [length] bytes of [bytes]; [end] gives the 32 bytes of the hash; [close] frees what it held.
  void add(Uint8List bytes, int length);
  Uint8List end();
  void close() {}
}

/// package:crypto's, in Dart: what every device has.
class _DartSha implements _Sha {
  _DartSha() {
    _in = crypto.sha256.startChunkedConversion(_out);
  }
  final _DigestSink _out = _DigestSink();
  late final ByteConversionSink _in;

  @override
  void add(Uint8List bytes, int length) => _in.addSlice(bytes, 0, length, false);
  @override
  Uint8List end() {
    _in.close();
    return Uint8List.fromList(_out.value!.bytes);
  }

  @override
  void close() {}
}

/// Holds the one digest package:crypto hands over as its input is closed.
class _DigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}

/// CommonCrypto's, which every Mac and iPhone has (libSystem): CC_SHA256_Init, _Update, _Final. They are reached
/// through `dart:ffi`, which a browser's build can't name, so the calls themselves are in apple_sha.dart's two halves.
class _AppleSha implements _Sha {
  _AppleSha._(this._own);
  final AppleSha _own;

  static _AppleSha? open() {
    final own = AppleSha.open();
    return own == null ? null : _AppleSha._(own);
  }

  @override
  void add(Uint8List bytes, int length) => _own.add(bytes, length);
  @override
  Uint8List end() => _own.end();
  @override
  void close() => _own.close();
}
