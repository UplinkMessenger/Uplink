part of 'native_compute_io.dart';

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
