// The rules of the TL;DR page's grid (lib/tldr/tldr_layout.dart): no overlaps, nothing out of bounds, bad saves
// repaired. One test makes thousands of random edits and checks the grid after each.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/tldr/tldr_layout.dart';

void main() {
  const daily = TldrLayout.daily;
  void verify(TldrLayout layout) {
    final ids = <TldrWidget>{};
    var position = -1;
    for (final (i, s) in layout.slots.indexed) {
      expect(ids.add(s.id), isTrue);
      expect(s.x, greaterThanOrEqualTo(0));
      expect(s.y, greaterThanOrEqualTo(0));
      expect(s.end, lessThanOrEqualTo(12));
      expect(s.w, greaterThanOrEqualTo(3));
      expect(s.h, inInclusiveRange(s.id.minimum, TldrLayout.maxHeight));
      expect(s.y * 12 + s.x, greaterThan(position));
      position = s.y * 12 + s.x;
      expect(layout.slots.take(i).any(s.overlaps), isFalse);
    }
    expect(TldrLayout.decode(layout.encode()).slots, layout.slots);
  }

  test('only Daily brief ships as a starting layout, and an intentionally empty layout round trips', () {
    expect(daily.slots.map((s) => s.id), [TldrWidget.brief, TldrWidget.mentions, TldrWidget.unread, TldrWidget.dms, TldrWidget.upcoming]);
    var layout = daily;
    for (final s in daily.slots) {
      expect(layout.add(s.id), same(layout));
      layout = layout.removeSlot(s.key);
      verify(layout);
    }
    expect(TldrLayout.decode(layout.encode()).slots, isEmpty);
    expect(layout.add(TldrWidget.dms).slots.single.y, 0);
  });

  test('invalid, unknown, duplicate, overlapping and out-of-bounds placements fall back safely', () {
    for (final bad in [
      '', '[', '{}', 'null', '[null]', '[["missing",0,0,5,6]]', '[["brief",0,0,7.0,6]]',
      '[["brief",0,0,2,5]]', '[["dms",10,0,3,6]]', '[["dms",-1,0,3,6]]', '[["dms",0,0,4,99]]',
      '[["brief",0,0,7,1]]', '[["brief",0,5000000,7,5]]', '[["brief",0,0,7,5],["dms",6,4,4,6]]',
      '[["brief",0,0,7,5],["brief",0,5,7,6]]',
    ]) {
      expect(TldrLayout.decode(bad), same(daily), reason: bad);
    }
  });

  test('a direct swap keeps the rest still and a resize uses spare room in a neighboring column', () {
    final brief = daily.slots.first;
    final shifted = daily.move(brief, 5, 0);
    expect(shifted.slots.first, daily.slots[1].at(0, 0));
    expect(shifted.slots[1], brief.at(5, 0));
    expect(shifted.slots.skip(2), daily.slots.skip(2));
    final larger = daily.resize(brief, 1, 0);
    expect(larger.slots[1], const TldrSlot(id: TldrWidget.mentions, x: 8, y: 0, w: 4, h: 6));
    expect(larger.rows, 11);
    expect(daily.slots.first.w, 7);
    expect(daily.removeSlot(TldrWidget.dms.name).add(TldrWidget.chats).slots[3].x, 4);
  });

  test('a stacked reorder keeps each width and moves by reading position', () {
    final shifted = daily.move(daily.slots.first, 0, 3, stacked: true);
    expect(shifted.slots[3], isA<TldrSlot>().having((s) => s.id, 'moved', TldrWidget.brief));
    expect(shifted.slots[3].w, 7);
    verify(shifted);
  });

  test('thousands of edit operations keep every grid valid and serializable', () {
    final random = Random(17);
    const ids = TldrWidget.values;
    var layout = daily;
    int delta() => random.nextInt(31) - 15;
    for (var i = 0; i < 2500; ++i) {
      final before = layout.slots.map((s) => s.id).toSet();
      final id = ids[random.nextInt(ids.length)];
      if (before.isEmpty || random.nextInt(6) == 0) {
        layout = layout.add(id);
        before.add(id);
      } else {
        final slot = layout.slots[random.nextInt(layout.slots.length)];
        switch (random.nextInt(8)) {
          case 0:
            layout = layout.removeSlot(slot.key);
            before.remove(slot.id);
          case 1:
            layout = layout.move(slot, 0, delta(), stacked: true);
          case 2 || 3 || 4:
            layout = layout.resize(slot, delta(), delta());
          default:
            layout = layout.move(slot, delta(), delta());
        }
      }
      expect(layout.slots.map((s) => s.id).toSet(), before);
      verify(layout);
    }
  });
}
