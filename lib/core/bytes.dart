// What crosses between the app and its core, as native/core/src/wire.rs has it: little-endian numbers, texts and bytes
// behind their length, in the order core.g.dart writes and reads them.
import 'dart:convert';
import 'dart:math' show max;
import 'dart:typed_data';

/// What kept the core from doing it was outside it: a file that is not there, a full disk.
class CoreRefusal implements Exception {
  const CoreRefusal(this.why);
  final String why;
  @override
  String toString() => 'CoreRefusal: $why';
}

/// A fault in the core, by its place in native/core.
class CoreFault extends Error {
  CoreFault(this.where);
  final String where;
  @override
  String toString() => 'CoreFault: $where';
}

/// For tests alone: what would go to the core's own threads is done in place. A widget test's clock is not a real one,
/// and nothing comes back from another thread while it stands still.
bool debugCoreInline = false;

/// A browser's numbers are all doubles: it has none of 64 bits, and one is exact there up to 2^53.
const _browser = identical(0, 0.0);

/// A request being written.
abstract class Out {
  Out() {
    _grow(0);
  }

  Uint8List _bytes = Uint8List(0);
  ByteData _data = ByteData(0);

  /// How much is written.
  int length = 0;

  /// Room for [size] bytes in all, with what is written so far.
  Uint8List room(int size);

  /// What is written.
  Uint8List get written => Uint8List.sublistView(_bytes, 0, length);

  @pragma('vm:prefer-inline')
  int _next(int size) {
    final at = length;
    if (at + size > _bytes.length) _grow(at + size);
    length = at + size;
    return at;
  }

  void _grow(int least) {
    _bytes = room(max(least + 256, _bytes.length * 2));
    _data = ByteData.sublistView(_bytes);
  }

  void u8(int v) {
    final at = _next(1);
    _bytes[at] = v;
  }

  void flag(bool v) => u8(v ? 1 : 0);

  void i32(int v) {
    final at = _next(4);
    _data.setInt32(at, v, Endian.little);
  }

  void u32(int v) {
    final at = _next(4);
    _data.setUint32(at, v, Endian.little);
  }

  void i64(int v) {
    final at = _next(8);
    if (_browser) {
      final low = v % 0x100000000;
      _data.setUint32(at, low, Endian.little);
      _data.setInt32(at + 4, (v - low) ~/ 0x100000000, Endian.little);
    } else {
      _data.setInt64(at, v, Endian.little);
    }
  }

  void f64(double v) {
    final at = _next(8);
    _data.setFloat64(at, v, Endian.little);
  }

  void bytes(Uint8List v) {
    u32(v.length);
    final at = _next(v.length);
    _bytes.setRange(at, at + v.length, v);
  }

  /// In UTF-8. Half of a pair, which a Dart text can have, goes as U+FFFD.
  void text(String v) {
    u32(0);
    final from = _next(v.length);
    var i = 0;
    for (; i < v.length; i++) {
      final unit = v.codeUnitAt(i);
      if (unit > 0x7f) break;
      _bytes[from + i] = unit;
    }
    if (i < v.length) {
      final rest = utf8.encode(i == 0 ? v : v.substring(i));
      length = from + i;
      final at = _next(rest.length);
      _bytes.setRange(at, at + rest.length, rest);
    }
    _data.setUint32(from - 4, length - from, Endian.little);
  }

  void u32s(List<int> v) => _numbers(v, u32);
  void i64s(List<int> v) => _numbers(v, i64);

  /// Many numbers begin on an eight-byte boundary.
  void _numbers(List<int> v, void Function(int) put) {
    u32(v.length);
    while (length % 8 != 0) {
      u8(0);
    }
    v.forEach(put);
  }

  void list<T>(List<T> v, void Function(T) put) {
    u32(v.length);
    v.forEach(put);
  }

  void maybe<T extends Object>(T? v, void Function(T) put) {
    flag(v != null);
    if (v != null) put(v);
  }
}

/// An answer being read. Of one that is only [_lent], and gone once it is read, bytes and numbers are copied; of the
/// rest they are looked at where they are.
class In {
  In._(this._bytes, this._lent) : _data = ByteData.sublistView(_bytes);

  final Uint8List _bytes;
  final ByteData _data;
  final bool _lent;
  int _at = 0;

  /// Reads an answer with [read], or throws what it says went wrong. An answer begins with how it went and a ticket,
  /// four bytes each (native/core/src/calls.rs).
  static T answer<T>(Uint8List bytes, T Function(In) read, {bool lent = false}) {
    final i = In._(bytes, lent);
    final went = i.u32();
    i.u32();
    return switch (went) {
      0 => read(i),
      1 => throw CoreRefusal(i.text()),
      2 => throw CoreFault('a request it could not read'),
      _ => throw CoreFault(i.text()),
    };
  }

  @pragma('vm:prefer-inline')
  int _next(int size) {
    final at = _at;
    _at = at + size;
    return at;
  }

  int u8() => _bytes[_next(1)];
  bool flag() => u8() == 1;
  int u32() => _data.getUint32(_next(4), Endian.little);

  int i64() {
    final at = _next(8);
    if (!_browser) return _data.getInt64(at, Endian.little);
    return _data.getInt32(at + 4, Endian.little) * 0x100000000 + _data.getUint32(at, Endian.little);
  }

  Uint8List bytes() => _some(u32());

  Uint8List _some(int size) {
    final at = _next(size);
    return _lent ? _bytes.sublist(at, _at) : Uint8List.sublistView(_bytes, at, _at);
  }

  String text() {
    final size = u32(), at = _next(size), end = at + size;
    // The decoder leaves out a mark at the start (U+FEFF), taking it for the file's and not the text's.
    var marks = 0;
    while (at + marks * 3 + 2 < end && _isMark(at + marks * 3)) {
      marks++;
    }
    final text = const Utf8Decoder().convert(_bytes, at + marks * 3, end);
    return marks == 0 ? text : '\ufeff' * marks + text;
  }

  bool _isMark(int at) => _bytes[at] == 0xef && _bytes[at + 1] == 0xbb && _bytes[at + 2] == 0xbf;

  Uint32List u32s() => Uint32List.sublistView(_numbers(4));
  Float64List f64s() => Float64List.sublistView(_numbers(8));

  Uint8List _numbers(int size) {
    final many = u32();
    _at = (_at + 7) & ~7;
    return _some(many * size);
  }

  List<T> list<T>(T Function() read) => List.generate(u32(), (_) => read(), growable: false);
  T? maybe<T extends Object>(T Function() read) => flag() ? read() : null;
}
