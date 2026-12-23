import 'dart:convert';
import 'dart:ffi';
import 'dart:io' show File;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../platform_info.dart';
import 'message_search.dart';

typedef _Load = Uint64 Function(Uint64, Uint64, Pointer<Uint8>, Size);
typedef _Find = Size Function(Uint64, Uint64, Uint64, Uint64, Pointer<Uint8>, Size, Pointer<Uint64>, Size);
typedef _Cancel = Void Function(Uint64, Uint64);
typedef _Drop = Void Function(Uint64);

String? get _library {
  const test = String.fromEnvironment('UPLINK_SEARCH_TEST_LIBRARY');
  if (!const bool.fromEnvironment('dart.vm.product') && test.isNotEmpty) return test;
  final dir = File(PlatformInfo.resolvedExecutable).parent.path;
  if (PlatformInfo.isMacOS) return '$dir/../Frameworks/libuplink_compute.dylib';
  if (PlatformInfo.isLinux) return '$dir/lib/libuplink_compute.so';
  if (PlatformInfo.isWindows) return '$dir/uplink_compute.dll';
  return null;
}

// A length prefix allows embedded NULs. Invalid UTF-16 must stay in Dart.
// The unicode flag makes a valid pair one character outside this range.
final _unpaired = RegExp(r'[\uD800-\uDFFF]', unicode: true);

// Encode directly into caller-owned native memory. Three bytes per UTF-16
// code unit is an upper bound even for a surrogate pair. Enforce the actual
// byte limit before each write and release the packet on every exit.
class _Packet {
  _Packet(this.raw, int capacity) : bytes = raw.asTypedList(capacity);
  final Pointer<Uint8> raw;
  final Uint8List bytes;
  late final data = ByteData.sublistView(bytes);
  int size = 0;

  void number(int value) {
    if (size + 4 > bytes.length) throw const FormatException();
    data.setUint32(size, value, Endian.little);
    size += 4;
  }

  void date(int value) {
    if (size + 8 > bytes.length) throw const FormatException();
    data.setInt64(size, value, Endian.little);
    size += 8;
  }

  void text(String value) {
    if (size + 4 + value.length > bytes.length || _unpaired.hasMatch(value)) throw const FormatException();
    final encoded = utf8.encode(value);
    number(encoded.length);
    if (size + encoded.length > bytes.length) throw const FormatException();
    bytes.setRange(size, size + encoded.length, encoded);
    size += encoded.length;
  }

  static T? write<T>(int capacity, T? Function(_Packet) fill) {
    final raw = malloc<Uint8>(capacity);
    try {
      return fill(_Packet(raw, capacity));
    } on FormatException {
      return null;
    } finally {
      malloc.free(raw);
    }
  }
}

/// Cancel is the only call made from outside the worker isolate. It touches
/// just the registry and a monotonic atomic. The library stays loaded.
typedef CancelToken = ({int function, int handle});

void cancelNative(CancelToken token, int request) {
  final cancel = Pointer<NativeFunction<_Cancel>>.fromAddress(token.function).asFunction<void Function(int, int)>();
  cancel(token.handle, request);
}

class NativeSearch {
  NativeSearch._(DynamicLibrary library)
    : _load = library.lookupFunction<_Load, int Function(int, int, Pointer<Uint8>, int)>('uplink_search_v1_load'),
      _find = library.lookupFunction<_Find, int Function(int, int, int, int, Pointer<Uint8>, int, Pointer<Uint64>, int)>(
        'uplink_search_v1_find',
      ),
      _drop = library.lookupFunction<_Drop, void Function(int)>('uplink_search_v1_drop'),
      _cancel = library.lookup<NativeFunction<_Cancel>>('uplink_search_v1_cancel').address;

  final int Function(int, int, Pointer<Uint8>, int) _load;
  final int Function(int, int, int, int, Pointer<Uint8>, int, Pointer<Uint64>, int) _find;
  final void Function(int) _drop;
  final int _cancel;
  int _handle = 0;
  CancelToken get token => (function: _cancel, handle: _handle);

  static NativeSearch? open(Snapshot snapshot, List<PreparedMessage> rows) {
    final path = _library;
    if (path == null || rows.length > 250000) return null;
    try {
      final search = NativeSearch._(DynamicLibrary.open(path));
      var units = 0;
      for (final row in rows) {
        units += row.title.length + row.foldedTitle.length + row.foldedSearch.length;
      }
      const limit = 96 << 20;
      final header = 4 + 20 * rows.length;
      if (header + units > limit) return null;
      return _Packet.write((header + 3 * units).clamp(4, limit), (packet) {
        packet.number(rows.length);
        for (final row in rows) {
          packet.date(row.date);
          packet.text(row.title);
          packet.text(row.foldedTitle);
          packet.text(row.foldedSearch);
        }
        search._handle = search._load(snapshot.epoch, snapshot.revision, packet.raw, packet.size);
        return search._handle == 0 ? null : search;
      });
    } on ArgumentError {
      return null; // No library or a different version of the ABI.
    }
  }

  MessageReply? find(MessageQuery q) => _Packet.write(64 << 10, (packet) {
    packet.text(q.text);
    for (final term in q.terms) {
      packet.text(term);
    }
    return using((arena) {
      const capacity = 4 + messageLimit;
      final result = arena<Uint64>(capacity);
      final n = _find(_handle, q.snapshot.epoch, q.snapshot.revision, q.id, packet.raw, packet.size, result, capacity);
      if (n < 4 || n > capacity) return null;
      return MessageReply(
        (epoch: result[0], revision: result[1]),
        result[2],
        result[3],
        [for (var i = 4; i < n; i++) result[i]],
        native: true,
      );
    });
  });

  void close() {
    if (_handle != 0) _drop(_handle);
    _handle = 0;
  }
}
