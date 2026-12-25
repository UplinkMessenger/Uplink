// The search behind the command palette, without its screen (lib/app/command_search.dart): filters, typed operators, dates,
// and saved searches that run by themselves.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/command_search.dart';
import 'package:ghost_messaging/compute/palette.dart';

void main() {
  const a = FilterValue(Facet.from, 'a', 'Maya Chen');
  const b = FilterValue(Facet.from, 'b', 'Nia Brooks');
  const review = FilterValue(Facet.tag, 'own:review', 'Review');

  test('a group is a union, groups intersect, counts exclude their own group and the display limit', () {
    final index = FacetIndex<int>();
    for (var i = 0; i < 1000; i++) {
      index.add(i, [i.isEven ? a : b, if (i % 5 == 0) withFile, if (i % 10 == 0) review]);
    }
    expect(index.matching([a, b, withFile]), hasLength(200));
    expect(index.matching([a, withFile]), hasLength(100));
    expect(index.counts(Facet.from, [a, withFile], (id) => true), {a: 100, b: 100});
    expect(index.counts(Facet.from, [b, withFile], (id) => id < 20), {a: 2, b: 2});
    expect(index.matching([b, review]), isEmpty);
    expect(index.matching([a, withLink]), isEmpty);
    expect(index.matching([a, b, withImage, withFile]).toSet(), index.matching([withFile]).toSet());
  });

  test('bounded ranking agrees with a full sort on 10,000 candidates', () {
    final random = Random(7);
    final items = List.generate(10000, (_) => random.nextInt(1300));
    final best = selectRows(items, MatchMode.ranked, '', (i) => MatchFields('', date: i), limit: 60);
    items.sort((a, b) => b.compareTo(a));
    expect(best.total, items.length);
    expect(best.items, items.take(60));
  });

  test('operators, quoted names, unknown values, pending values and ordinary URLs', () {
    ParsedSearch parse(String input) =>
        ParsedSearch.parse(input, (field) => [...fixedFilters, a, b, review].where((v) => v.field == field));
    final q = parse('launch from:"Maya Chen" tag:review HAS:image is:unread when:7d');
    expect(q.text, 'launch');
    expect(q.filters, {a, review, withImage, unreadValue, sevenValue});
    expect(parse('launch tag:re').pending, Facet.tag);
    expect(parse('launch tag:re').fragment, 're');
    expect(parse('launch tag:re').text, 'launch');
    expect(parse('https://example.test/tag:design').text, 'https://example.test/tag:design');
    expect(parse('from:unknown hello').text, 'from:unknown hello');
  });

  test('relative dates use local midnight and start weeks on Monday', () {
    final now = DateTime(2026, 3, 9, 0, 2);
    expect(dateFilters(DateTime(2026, 3, 8, 23, 58), now), [yesterdayValue, sevenValue, monthValue]);
    expect(dateFilters(now, now), [todayValue, weekValue, sevenValue, monthValue]);
    expect(dateFilters(DateTime(2026, 3, 2), now), [monthValue]);
  });

  test('a saved search round trips with filters, no stored result bodies, and distinct same-name senders', () {
    var raw = '';
    final lib = SearchLibrary((s) => raw = s);
    lib.searches.add(SavedSearch('Launch', SearchSpec('launch', [a, review], kind: 'messages', deep: true, scope: 'abc')));
    lib.toggleTag('m1', 'Review', thread: 'thread');
    final loaded = SearchLibrary((_) {}, raw: raw);
    expect(loaded.readable, isTrue);
    final spec = loaded.searches.single.spec;
    expect(spec.text, 'launch');
    expect(spec.kind, 'messages');
    expect(spec.deep, isTrue);
    expect(spec.scope, 'abc');
    expect(spec.filters, {a, review});
    expect(loaded.tags['m1'], {'Review'});
    expect(loaded.threads['m1'], 'thread');
    loaded.toggleTag('m1', 'Review');
    expect(loaded.threads, isEmpty);
    expect(spec.filters.contains(const FilterValue(Facet.from, 'someoneElse', 'Maya Chen')), isFalse);
    expect(paletteId(['a:b', 'c']), isNot(paletteId(['a', 'b:c'])));
    final damaged = SearchLibrary((_) => fail('overwrote unreadable preferences'), raw: 'not JSON');
    damaged.commit();
    expect(damaged.readable, isFalse);
  });

  test('arrival actions skip old messages, deduplicate, preserve manual edits and pause on change', () {
    var raw = '';
    final lib = SearchLibrary((s) => raw = s);
    final now = DateTime(2026, 5, 20, 17);
    final at = now.millisecondsSinceEpoch;
    final rule = SavedSearch('Follow up', SearchSpec('launch', []))
      ..configure(SearchTrigger.arrival, SearchEffect.review)
      ..enabledAt = at;
    lib.searches.add(rule);
    lib.toggleTag('m1', 'review');
    final targets = [(ref: 'old', at: at, thread: null), (ref: 'm1', at: at + 1, thread: 'thread'), (ref: 'm2', at: at + 2, thread: null)];
    expect(lib.run(rule, targets, now, automatic: true), 1);
    expect(lib.tags.keys, unorderedEquals(['m1', 'm2']));
    expect(lib.run(rule, targets, now, automatic: true), 0);
    lib.undo();
    expect(lib.tags, {
      'm1': {'review'},
    });
    final loaded = SearchLibrary((_) {}, raw: raw);
    final next = loaded.searches.single;
    expect(loaded.run(next, targets, now, automatic: true), 0);
    next.configure(SearchTrigger.weekday, SearchEffect.digest);
    expect(next.enabled, isFalse);
    expect(loaded.run(next, targets, now, automatic: true), 0);
    expect(loaded.run(next, targets, now), 3);
    expect(loaded.digest, hasLength(3));
    loaded.undo();
    expect(loaded.digest, isEmpty);
  });

  test('weekday automation runs once per eligible morning, rolls over weekends and schedules local reminders', () {
    final lib = SearchLibrary((_) {});
    final fri = DateTime(2026, 5, 22, 8);
    final rule = SavedSearch('Morning', SearchSpec('', [unreadValue]))
      ..configure(SearchTrigger.weekday, SearchEffect.remind)
      ..enabledAt = fri.millisecondsSinceEpoch;
    expect(rule.due(fri), isFalse);
    final now = DateTime(2026, 5, 22, 11);
    expect(rule.due(now), isTrue);
    expect(lib.run(rule, [(ref: 'm', at: 123, thread: null)], now, automatic: true), 1);
    expect(rule.due(now), isFalse);
    expect(lib.reminders['m'], DateTime(2026, 5, 23, 9).millisecondsSinceEpoch);
    expect(rule.due(DateTime(2026, 5, 23, 11)), isFalse);
    expect(rule.due(DateTime(2026, 5, 25, 9)), isTrue);
    lib.removeItem('m', SearchEffect.remind);
    expect(lib.reminders, isEmpty);
  });
}
