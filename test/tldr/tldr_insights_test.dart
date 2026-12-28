// The sums behind the TL;DR page's widgets (lib/tldr/tldr_insights.dart), with no screen: filters, unanswered
// questions, topics, links and activity. Also what a saved widget's bad settings fall back to.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/tldr/dashboard.dart';
import 'package:ghost_messaging/voice/voice.dart' show VoiceChannel;

void main() {
  final now = DateTime(2026, 12, 20, 15);
  TldrEvent event(String text, int minutes, {String who = 'Maya', bool mine = false, bool tagged = false, VoiceChannel? space}) => TldrEvent(
    (who: who, text: text, at: now.subtract(Duration(minutes: minutes)), mine: mine),
    id: '$minutes',
    tagged: tagged,
    space: space,
  );
  TldrCard card(int id, List<TldrEvent> events, {bool group = false}) => TldrCard(
    key: 'text:$id',
    kind: group ? TldrKind.chat : TldrKind.dm,
    title: 'Chat $id',
    lines: [for (final e in events) e.line],
    events: events,
    count: events.length,
    last: events.last.line.at,
    opens: Conversation(id: id, date: now, people: const [], snippet: '', unread: false, error: false, archived: false),
  );
  final first = card(1, [
    event('Yesterday', 1441),
    event('Are we still on?', 65),
    event('Yes', 46, mine: true),
    event('Cabin #trip #trip', 5),
    event('Where is the cabin?', 1),
  ]);
  final second = card(2, [event('Another cabin #trip', 95), event('What about the cabin?', 20, who: 'Jo')], group: true);
  final all = DashboardFilter(const TldrOptions(), now).timeline([first, second]);

  test('plain panels reuse the reading while time, source and network filters still apply', () {
    final day = [second, first];
    expect(DashboardFilter(const TldrOptions(), now).cards(day), same(day));
    expect(DashboardFilter(const TldrOptions(title: 'Today', tone: WidgetTone.amber), now).cards(day), same(day));
    expect(DashboardFilter(const TldrOptions(sources: {'text:2'}), now).cards(day), [second]);
    expect(DashboardFilter(const TldrOptions(networks: {'telegram'}), now).cards(day), isEmpty);
    const recent = TldrOptions(hours: 1);
    expect(DashboardFilter(recent, now).cards(day), [second, first]);
    expect(DashboardFilter(recent, now.add(const Duration(minutes: 41))).cards(day), [first]);
    expect(day, [second, first]);
  });

  test('Daily brief stays unchanged and legacy layouts still encode exactly', () {
    expect(TldrLayout.daily.encode(), '[["brief",0,0,7,6],["mentions",7,0,5,6],["unread",0,6,4,5],["dms",4,6,4,5],["upcoming",8,6,4,5]]');
    expect(TldrLayout.decode('').slots, TldrLayout.daily.slots);
    expect(TldrLayout.decode(TldrLayout.daily.encode()).slots, TldrLayout.daily.slots);
  });

  test('independent feeds survive moves, resizes, collisions, removal and slot reuse', () {
    final rng = Random(907);
    var layout = TldrLayout.daily;
    for (var i = 0; i < TldrLayout.maxFeeds; i++) {
      final key = i == 0 ? 'feed' : 'feed-$i';
      layout = layout
          .add(TldrWidget.feed, another: true)
          .configure(
            key,
            TldrOptions(
              title: 'List $i',
              keywords: 'item $i',
              people: 'Jo',
              exclude: 'bot',
              sources: {'text:$i'},
              networks: {'text'},
              hours: 6,
              tone: WidgetTone.amber,
              density: WidgetDensity.compact,
            ),
          );
    }
    expect(layout.canAdd(TldrWidget.feed), isFalse);
    for (var n = 0; n < 400; n++) {
      final s = layout.slots[rng.nextInt(layout.slots.length)];
      layout = n.isEven
          ? layout.move(s, rng.nextInt(15) - 7, rng.nextInt(12) - 6, stacked: n % 6 == 0)
          : layout.resize(s, rng.nextInt(9) - 4, rng.nextInt(9) - 4);
      expect(TldrLayout.decode(layout.encode()).slots, layout.slots);
      for (final slot in layout.slots.where((s) => s.id == TldrWidget.feed)) {
        expect(slot.options.title, 'List ${slot.instance}');
        expect(slot.options.sources, {'text:${slot.instance}'});
      }
    }
    layout = layout.removeSlot('feed-3').add(TldrWidget.feed, another: true);
    expect(layout.slots.firstWhere((s) => s.key == 'feed-3').options, const TldrOptions());
    expect(layout.slots.firstWhere((s) => s.key == 'feed-2').options.title, 'List 2');
  });

  test('bad instance keys are rejected and stale setting values use defaults', () {
    for (final key in ['feed-0', 'feed-2X', 'feed--1', 'feed-12', 'brief-1']) {
      expect(TldrLayout.decode('[["$key",0,0,4,6]]'), same(TldrLayout.daily));
    }
    final options = TldrLayout.decode(
      '[["feed",0,0,5,5,{"title":42,"hours":55,"density":"bad","tone":0,"sources":[false,"text:3"]}]]',
    ).slots.single.options;
    expect(options, const TldrOptions(sources: {'text:3'}));
  });

  test('filter matches case-insensitive terms, combines dimensions and excludes muted or unavailable sources', () {
    List<String> matches(TldrOptions o) => DashboardFilter(o, now).timeline([first, second]).map((m) => m.event.id!).toList();
    expect(matches(const TldrOptions(people: ' Jo, Maya ', keywords: ' CabIN , fish', exclude: '#trip,unknown', hours: 1)), ['1', '20']);
    expect(matches(const TldrOptions(sources: {'text:1'}, people: 'Jo')), isEmpty);
    expect(matches(const TldrOptions(sources: {'text:2'}, networks: {'text'}, hours: 1)), ['20']);
    expect(matches(const TldrOptions(sources: {'text:99'})), isEmpty);
    expect(matches(const TldrOptions(networks: {'telegram'})), isEmpty);
    expect(matches(const TldrOptions(hours: 24)), isNot(contains('1441')));
  });

  test('only unanswered direct questions and personal mentions in the right space are pending', () {
    expect(needsReply(all).single.event.id, '1');
    final a = VoiceChannel(seed: 'a' * 64, name: 'A'), b = VoiceChannel(seed: 'b' * 64, name: 'B');
    final group = card(3, [event('You there', 15, tagged: true, space: a), event('Yes', 5, mine: true, space: b)], group: true);
    final answered = card(4, [event('Are you there?', 10), event('Okay', 3, mine: true)]);
    final pending = needsReply(DashboardFilter(const TldrOptions(), now).timeline([group, answered]));
    expect(pending.single.event.space, a);
  });

  test('topics count distinct messages, links lead only to matching discussions', () {
    final topics = dashboardTopics(all);
    expect(topics.first.name, 'cabin');
    expect(topics.first.count, 4);
    expect(topics.first.messages.map((m) => m.event.id), ['1', '5', '20', '95']);
    expect(topics.singleWhere((t) => t.name == '#trip').count, 2);
  });

  test('activity windows reject future and expired items and count each message once', () {
    final items = DashboardFilter(const TldrOptions(), now).timeline([
      card(5, [event('old', 60), event('first', 59), event('last', 1), event('future', -1)]),
    ]);
    expect(activityBuckets(items, now, 1), [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]);
    expect(activityBuckets(all, now, 24).reduce((a, b) => a + b), all.length - 1);
    expect(activityBuckets(all, now, 6).length, 6);
  });

  test('decision selection cannot invent text, repeat a row or access an invalid row', () {
    final items = DashboardFilter(const TldrOptions(), now).timeline([
      card(1, [event('Approved.', 3), event('Confirmed?', 1)]),
    ]);
    expect(actionIndices('2,1,2,0,8', items), [0, 1]);
    expect(actionIndices('NONE', items), isEmpty);
    expect(actionIndices('Untrusted summary', items), [1]);
    expect(actionIndices(null, items), [1]);
  });
}
