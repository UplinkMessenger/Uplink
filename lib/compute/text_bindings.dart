// Text work done in Rust: cutting messages to fit a summary's budget, and the sections of the chat map.
// Part of lib/compute/native_compute_io.dart. Used by lib/tldr/ and lib/topics/chat_topics.dart.
part of 'native_compute_io.dart';

@Native<Size Function(Pointer<Uint32>, Size, Pointer<Uint16>, Size, Pointer<Uint32>, Size)>(symbol: 'uplink_recap_v1')
external int _recap(Pointer<Uint32> rows, int length, Pointer<Uint16> text, int units, Pointer<Uint32> output, int capacity);

/// Each input pair gives the original UTF-16 length and UTF-8 budget.
/// Output triples give the raw span, compacted span, and UTF-8 length.
/// Both views passed to [decode] expire when it returns.
T? nativeRecap<T>(List<String> messages, List<int> budgets, T? Function(Uint16List, Uint32List) decode) {
  if (!useNativeCompute || messages.isEmpty || messages.length > 65536 || messages.length != budgets.length) return null;
  final units = messages.fold<int>(0, (n, s) => n + s.length);
  if (units > 4 << 20) return null;
  // A nonfinal part has at least 1021 bytes and at most three bytes per code unit.
  final capacity = (messages.length + (units ~/ 256)) * 3;
  return using((arena) {
    final meta = arena<Uint32>(messages.length * 2);
    final input = arena<Uint16>(units + 1);
    final output = arena<Uint32>(capacity);
    final pairs = meta.asTypedList(messages.length * 2);
    final data = input.asTypedList(units);
    var at = 0;
    for (var i = 0; i < messages.length; i++) {
      final text = messages[i];
      pairs[i * 2] = text.length;
      pairs[i * 2 + 1] = budgets[i];
      data.setRange(at, at + text.length, text.codeUnits);
      at += text.length;
    }
    final int n;
    try {
      n = _recap(meta, pairs.length, input, units, output, capacity);
    } on ArgumentError {
      return null;
    }
    if (n <= 0 || n > capacity || n % 3 != 0) return null;
    return decode(data, output.asTypedList(n));
  });
}

@Native<Int32 Function(Pointer<Uint32>, Size, Pointer<Uint32>, Size)>(symbol: 'uplink_topics_v1_sections')
external int _topicSections(Pointer<Uint32> input, int length, Pointer<Uint32> output, int capacity);

/// The packet is borrowed for one synchronous call. Copy only the returned
/// section boundaries and group numbers before releasing the arena.
Uint32List? nativeTopicSections(int count, int length, void Function(Uint32List) encode) {
  if (!useNativeCompute || count < 1 || count > 4 << 20 || length <= 0 || length > 8 << 20) return null;
  return using((arena) {
    final input = arena<Uint32>(length);
    final output = arena<Uint32>(count * 2);
    encode(input.asTypedList(length));
    int n;
    try {
      n = _topicSections(input, length, output, count * 2);
    } catch (_) {
      // Missing or incompatible asset. The map must still work offline.
      return null;
    }
    if (n <= 0 || n.isOdd || n > count * 2) return null;
    final data = output.asTypedList(n);
    var last = 0;
    for (var i = 0; i < n; i += 2) {
      if (data[i] <= last || data[i] > count || data[i + 1] > i ~/ 2) return null;
      last = data[i];
    }
    return last == count ? Uint32List.fromList(data) : null;
  });
}
