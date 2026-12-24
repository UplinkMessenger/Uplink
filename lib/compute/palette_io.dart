// Sends one batch of rows to Rust and gets back which match, in order. Part of lib/compute/native_search_io.dart.
// A browser does the same in Dart, in lib/compute/palette_web.dart. The two must agree.
part of 'native_search_io.dart';

@Native<Int32 Function(Uint32, Pointer<Uint32>, Size, Pointer<Uint32>, Size)>(symbol: 'uplink_search_v2_palette')
external int _palette(int op, Pointer<Uint32> data, int length, Pointer<Uint32> out, int capacity);

@visibleForTesting
bool debugRejectPalette = false;

const _maxWords = 24 << 20;

Uint32List _run(int op, int words, int capacity, void Function(Uint32List) write) {
  if (words <= 0 || words > _maxWords || capacity <= 0 || capacity > _maxWords) throw const SearchUnavailable();
  return using((arena) {
    final packet = arena<Uint32>(words);
    final output = arena<Uint32>(capacity);
    write(packet.asTypedList(words));
    int n;
    try {
      assert(!debugRejectPalette, 'Simulated missing native asset');
      n = _palette(op, packet, words, output, capacity);
    } catch (_) {
      // A missing or incompatible asset must never select a Dart matcher.
      throw const SearchUnavailable();
    }
    if (n < 0 || n > capacity) throw const SearchUnavailable();
    return Uint32List.fromList(output.asTypedList(n));
  });
}

MatchBatch selectBatch(List<MatchFields> rows, MatchMode mode, String query, List<String> terms, int limit) {
  final units = 10 + query.length + terms.fold<int>(0, (n, t) => n + 2 + t.length) + rows.fold<int>(0, (n, r) => n + r.units);
  final result = _run(0, 1 + (units + 1) ~/ 2, rows.length + 1, (raw) {
    final data = Uint16List.view(raw.buffer, raw.offsetInBytes);
    final bytes = ByteData.sublistView(data);
    var at = 0;
    void number(int n) {
      data[at++] = n;
      data[at++] = n >> 16;
    }

    void text(String s) {
      number(s.length);
      data.setRange(at, at + s.length, s.codeUnits);
      at += s.length;
    }

    number(units);
    number(mode.index);
    number(limit);
    number(rows.length);
    text(query);
    number(terms.length);
    for (final term in terms) {
      text(term);
    }
    for (final r in rows) {
      number(r.group);
      bytes.setInt64(at * 2, r.date, Endian.little);
      at += 4;
      text(r.title);
      text(r.text);
      text(r.other);
    }
    assert(at == units + 2);
  });
  if (result.isEmpty || result[0] > rows.length || result.length != 1 + (limit == 0 ? result[0] : result[0].clamp(0, limit))) {
    throw const SearchUnavailable();
  }
  final slots = <int>[], keywords = <int>{};
  for (var i = 1; i < result.length; i++) {
    final slot = result[i] & 0x7fffffff;
    if (slot >= rows.length) throw const SearchUnavailable();
    if (slot != result[i]) keywords.add(slot);
    slots.add(slot);
  }
  return (slots: slots, total: result.first, keywords: keywords);
}

List<int> intersectPostings(int length, List<List<Set<int>>> groups) {
  if (length == 0) return const [];
  final size = groups.length + groups.expand((g) => g).fold<int>(0, (n, ids) => n + 1 + ids.length);
  return _run(1, size, length, (data) {
    var at = 0;
    for (final group in groups) {
      data[at++] = group.length;
      for (final ids in group) {
        data[at++] = ids.length;
        for (final id in ids) {
          data[at++] = id;
        }
      }
    }
  });
}

List<int> countValues(List<int> pairs, int length) =>
    length == 0 ? const [] : _run(2, pairs.length, length * 5, (data) => data.setAll(0, pairs));
