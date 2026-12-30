// Everything here is counted, so a busy machine only makes it take longer; a test cut short would go on counting under
// the ones after it.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/gestures.dart' show PointerDeviceKind, PointerScrollEvent, kSecondaryMouseButton;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/summary_pacer.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart' show ghostAttrs;
import 'package:ghost_messaging/chat/snooze.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/sms.dart' show Conversation, Person, Sms;
import 'package:ghost_messaging/tldr/dashboard.dart';
import 'package:ghost_messaging/tldr/visual_insights.dart' show debugLinks;
import 'package:ghost_messaging/topics/followed_topics.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxChatScreen;
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/thread.dart' show ThreadScreen;
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/scribe.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind, VoiceChannel;
import 'package:glacier/glacier.dart' show GlacierPressable, GlacierTheme;

import '../inbox/inbox_account_helper_test.dart' as fake show FakeHelper, settle;
import '../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../support/circle_records.dart';
import '../support/drawn_ink.dart';
import '../support/list_harness.dart';
import '../support/listed_friends.dart';
import '../support/spotify_stand_ins.dart' show FakeHub, FakeRoute;
import '../support/space_store.dart';

/// The sixth performance audit, batch "tldr2": TL;DR's own widgets. What they are made from is worked out once for each
/// thing that changes it (tldr21, tldr23); they are drawn again for what they show and not for whatever else is told
/// (tldr22, tldr24); a window dragged over them leaves them be (tldr25); and of sixty threads those in view are built
/// (tldr26). Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`.
void _perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// What was drawn again: every widget built, in the whole window and under the dashboard, there by its type too; and
/// every render object painted, the dashboard's plots among them.
class _Drawn {
  int built = 0, inside = 0, painted = 0, plots = 0;
  final parts = <String, int>{};
  int of(String type) => parts[type] ?? 0;
}

Future<_Drawn> _drawn(Future<void> Function() during) async {
  final out = _Drawn();
  debugOnRebuildDirtyWidget = (e, _) {
    out.built++;
    var under = e.widget is TldrDashboard;
    if (!under) e.visitAncestorElements((a) => !(under = a.widget is TldrDashboard));
    if (!under) return;
    out.inside++;
    final type = '${e.widget.runtimeType}';
    out.parts[type] = out.of(type) + 1;
  };
  debugOnProfilePaint = (r) {
    out.painted++;
    if (r is RenderCustomPaint && '${r.painter.runtimeType}' == '_DrawPlot') out.plots++;
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
    debugOnProfilePaint = null;
  }
  return out;
}

Finder _key(String s) => find.byKey(ValueKey('tldr-$s'));

/// What a mark of a plot, or another press of the dashboard, says it is.
String _label(WidgetTester t, String key) => t.widget<GlacierPressable>(_key(key)).semanticLabel!;

/// The day the dashboard on the screen reads.
TldrDay _dayOf(WidgetTester t) => (find.byWidgetPredicate((w) => '${w.runtimeType}' == '_Head', skipOffstage: false).evaluate().first.widget as dynamic).day as TldrDay;

/// A network with one chat, whose messages can be followed in a topic.
class _Linked extends FakeNetwork {
  _Linked(String name, List<InboxMessage> messages)
      : super(name.toLowerCase(), name, [InboxChat(network: name.toLowerCase(), id: 'dm', title: 'Jo', date: messages.last.date)], {'dm': messages});
  @override
  String? topicAccountFor(String chat, String message) => 'account';
}

final _mine = NetKeys.generate();

/// [c]'s chat held here with [messages], none of them read.
void _hold(VoiceChannel c, List<HangoutMessage> messages) {
  final store = MemoryHangoutStore()
    ..keepRoster(c.chatRoom, Roster.first(c.owner, kind: SpaceKind.text))
    ..keepMessages(c.chatRoom, messages);
  Voice.instance.putHangout(HangoutRoom(channel: c, route: FakeRoute(FakeHub(), _mine.id), name: 'Me', signer: KeysSigner(_mine), store: store));
}

const _words = ['roof', 'stage', 'review', 'doors', 'sound', 'lights', 'parking', 'tickets', 'setlist', 'rehearsal'];

/// What was said in a circle's space, the first or the second of two: every other one of [all] messages two minutes
/// apart, the newest [now], the oldest first. Each has two words that others have too, and one in nine a link.
List<HangoutMessage> _said(int space, int all, DateTime now) => [
      for (var i = all - 1; i >= 0; i--)
        if (i % 2 == space)
          HangoutMessage(
              id: 'm$i',
              from: 'p${i % 7}',
              name: 'Person ${i % 7}',
              text: 'The ${_words[i % 10]} needs another ${_words[(i * 3 + 1) % 10]}${i % 9 == 0 ? ' https://example.org/${(i ~/ 9) % 3}' : ''}',
              at: now.subtract(Duration(minutes: i * 2)).millisecondsSinceEpoch),
    ];

/// The fields class [name] of [file] declares, whatever their types: the names at the end of each declaration.
Set<String> _fieldsOf(String file, String name) {
  final source = File(file).readAsStringSync();
  final from = source.indexOf('\nclass $name {');
  final body = source.substring(from, source.indexOf('\n}', from));
  final names = RegExp(r'\w+(?:, \w+)*$');
  return {for (final m in RegExp(r'^  final ([^;=]+);', multiLine: true).allMatches(body)) ...names.firstMatch(m[1]!)![0]!.split(', ')};
}

/// How many transcripts are read from this device's files.
final class _Reads extends IOOverrides {
  int transcripts = 0;

  @override
  File createFile(String path) {
    if (path.endsWith('.transcript.json')) transcripts++;
    return super.createFile(path);
  }
}

/// A text as the phone's store gives it.
Map<String, Object?> _text(int id, String address, String body, DateTime at, {bool outgoing = false, bool read = true, List<Map<String, Object?>> files = const []}) => {
      'id': id, 'kind': 'sms', 'address': address, 'body': body, 'date': at.millisecondsSinceEpoch, 'outgoing': outgoing, 'state': outgoing ? 'sent' : 'received', 'read': read, 'parts': files, //
    };

/// Sixty people written with today, a card each: forty in texts and twenty on Telegram. The first wrote last, at ten
/// past one, and each of the others a minute before the one above: the times on the cards are the same whenever this
/// is run, but in the first hour of a day. Of every fourth something is unread, where [missed]; the one after it was
/// answered last.
class _Sixty {
  _Sixty({bool missed = true}) {
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day, 1, 10);
    final first = today.isAfter(now) ? today.subtract(const Duration(hours: 3)) : today;
    final rows = <Map<String, Object?>>[], chats = <InboxChat>[], held = <String, List<InboxMessage>>{};
    final texts = <int, List<Map<String, Object?>>>{};
    for (var i = 0; i < 60; i++) {
      final at = first.subtract(Duration(minutes: i)), before = at.subtract(const Duration(minutes: 30));
      final unread = missed && i % 4 == 0, name = 'Person $i', words = 'Can you bring chair number $i to the roof';
      if (i % 3 == 2) {
        chats.add(InboxChat(network: 'telegram', id: 'c$i', title: name, date: at, snippet: words, unread: unread ? 1 : 0));
        held['c$i'] = [InboxMessage(id: '1', text: 'The roof is booked', date: before, mine: true), InboxMessage(id: '2', text: words, date: at, mine: false)];
      } else {
        final id = i + 1, address = address_(id), mine = i % 4 == 1;
        rows.add({...ListPhone.conversation(id, address, words, name: name, unread: unread), 'date': at.millisecondsSinceEpoch});
        texts[id] = [_text(id * 10 + 1, address, words, at, outgoing: mine, read: !unread), _text(id * 10, address, 'The roof is booked', before, outgoing: !mine)];
      }
    }
    phone = ListPhone(rows)..messages.addAll(texts);
    telegram = FakeNetwork('telegram', 'Telegram', chats, held);
  }
  late final ListPhone phone;
  late final FakeNetwork telegram;

  static String address_(int id) => '+1555010${id.toString().padLeft(2, '0')}';

  /// The conversation numbered [id] with [what] of it changed, as the store has it.
  void change(int id, Map<String, Object?> what) => phone.conversations.firstWhere((c) => c['id'] == id).addAll(what);

  /// The person of [id] writes [body] now.
  void says(int id, String body) {
    final now = DateTime.now();
    phone.messages[id]!.insert(0, _text(id * 10 + phone.messages[id]!.length, address_(id), body, now, read: false));
    change(id, {'date': now.millisecondsSinceEpoch, 'snippet': body, 'unread': true});
    Sms.instance.changes.add(id);
  }

  /// What [id] wrote was read, here or on another device.
  void reads(int id) {
    change(id, {'unread': false});
    for (final m in phone.messages[id]!) {
      m['read'] = true;
    }
    Sms.instance.reads.add(id);
  }

  /// Our last message to [id] reached them.
  void delivered(int id) {
    final m = phone.messages[id]!;
    expect(m.first['outgoing'], isTrue);
    m.first = {...m.first, 'state': m.first['state'] == 'sent' ? 'delivered' : 'read'};
    Sms.instance.changes.add(id);
  }
}

/// All that the dashboard draws of [day], as words to compare.
String _shown(TldrDay day) {
  String card(TldrCard c) => [
        c.key, c.kind.name, c.title, c.where, c.count, c.unread, c.mentioned, c.mention, c.last, c.sourceId, c.networkId, c.replyKey, c.circle?.name, c.message?.id, day.summaryOf(c), day.repliesOf(c), //
        switch (c.opens) {
          final Conversation o => [o.id, o.title, o.date, o.snippet, o.unread, o.error, o.pinned, o.draft, o.muted, o.blocked, o.encrypted, o.heard, o.groupId].join('~'),
          final InboxChat o => [o.id, o.title, o.date, o.snippet, o.unread, o.group, o.avatar, o.lastFromMe, o.pinned, o.muted].join('~'),
          final VoiceChannel o => [o.seed, o.name, o.circle, o.kind.name, o.owner].join('~'),
          _ => '',
        },
        for (final l in [...c.lines, ...c.replyLines]) l,
        for (final p in c.people) [p.address, p.name, p.photo, p.business],
        for (final e in c.events) [e.id, e.line, e.replyTo, e.thread, e.space?.seed, e.tagged, for (final a in e.assets) [a.kind, a.label, a.path, a.part, a.thumb?.length]],
      ].join('|');
  return [day.reading, day.thinking, day.thought, for (final c in day.cards) card(c), '-', for (final c in day.conversations) card(c)].join('\n');
}

/// A day listened to: how often it has told of itself, and what there was to draw when it last did. A day is told of
/// often enough where that is still all there is once it has come to rest.
class _Heard {
  _Heard(this.day) : seen = _shown(day) {
    day.addListener(() {
      told++;
      seen = _shown(day);
    });
  }
  final TldrDay day;
  int told = 0;
  String seen;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  });

  late AppState app;
  final isFriend = MergedChats.isFriend;
  setUp(() {
    Net.instance.id = 'me';
    app = AppState();
    ListPhone([]).install();
    ChatLinks.reset(app);
    Inbox.instance = Inbox.of([]);
    Voice.instance.testApp = app;
    Voice.instance.clearRead();
    LocalAi.instance.debugReset();
    Qwen.instance.debugReset();
  });
  tearDown(() async {
    IOOverrides.global = null;
    MergedChats.isFriend = isFriend;
    Words.instance.setForTest('en', const {});
    Inbox.instance = null;
    Buddies.instance = null;
    LocalAi.debugCalls = null;
    LocalAi.instance.debugReset();
    Qwen.instance.debugReset();
    Voice.instance.own = [];
    Voice.instance.clearHangouts();
    Voice.instance.clearRead();
    Voice.instance.testApp = null;
    Net.instance.id = null;
    ChatLinks.reset();
    await Circles.instance.clear();
  });

  /// The dashboard with [layout] placed, and nothing summed up.
  Future<void> open(WidgetTester t, String layout, {Size size = const Size(1024, 1210), Widget screen = const TldrDashboard()}) async {
    app
      ..setFlag('summaries', false)
      ..set(TldrLayout.preference, layout);
    await pumpScreen(t, await loadSheet(t), screen, app, size: size, platform: 'desktop');
    await settle(t);
    await settle(t);
  }

  /// Two linked networks: on Signal the person said when the doors open, was mentioned and heard from Jo; on Telegram
  /// Jo said another time. Each can be added to.
  (List<InboxMessage>, List<InboxMessage>, _Linked, _Linked) networks() {
    final now = DateTime.now();
    DateTime ago(int minutes) => now.subtract(Duration(minutes: minutes));
    const link = 'https://example.org/roof';
    final there = [
      InboxMessage(id: 'old', text: 'Doors at 6 #roof $link', date: ago(10), mine: true),
      InboxMessage(id: 'ask', text: '@you Can I park here?', date: ago(8), mine: false, mentioned: true, replyTo: 'old'),
      InboxMessage(id: 'latest', text: 'Coming from the east', date: ago(6), mine: false, replyTo: 'old'),
    ];
    final here = [InboxMessage(id: 'new', text: 'Doors at 8 #roof $link', date: ago(3), mine: false)];
    final signal = _Linked('Signal', there)..listStore = app, telegram = _Linked('Telegram', here)..listStore = app;
    Inbox.instance = Inbox.of([signal, telegram]);
    return (there, here, signal, telegram);
  }

  group('tldr21: what a widget is made from, while nothing of it changes', () {
    testWidgets('a reply typed beside the plots of 500 messages', (t) async {
      final now = DateTime.now();
      final circle = Circle(
        seed: '6' * 64,
        owner: '',
        manifest: CircleManifest(owner: '', version: 1, name: 'Night Owls', hue: 'indigo', icon: 'sparkles', spaces: [
          CircleSpace(seed: '6a' * 32, name: 'stage', kind: SpaceKind.text),
          CircleSpace(seed: '6b' * 32, name: 'doors', kind: SpaceKind.text, order: 1),
        ]),
      );
      await Circles.instance.join(circle);
      void hold([List<HangoutMessage> more = const []]) {
        for (final (i, c) in circle.channels.indexed) {
          _hold(c, [..._said(i, 500, now), if (i == 0) ...more]);
        }
      }

      hold();
      await open(
        t,
        jsonEncode([
          ['brief', 0, 0, 12, 8],
          ['topicTides', 0, 8, 6, 6],
          ['linkEchoes', 6, 8, 6, 6],
          ['trending', 0, 14, 6, 6, {'keywords': 'review', 'sources': ['circle:${circle.room}']}],
        ]),
        size: const Size(1280, 1500),
      );
      for (final id in ['topicTides-mark-0', 'linkEchoes-mark-0']) {
        expect(_key(id), findsOneWidget);
      }
      await t.tap(find.text('Write a reply'));
      await settle(t);
      final box = find.descendant(of: _key('draft'), matching: find.byType(EditableText));
      const letters = 'See you at the stage';
      int topicScans() => debugTopics + debugPanelTopics;
      int linkScans() => debugLinks + debugPanelLinks;
      void none() => debugTopics = debugLinks = debugPanelTopics = debugPanelLinks = debugPanelReads = 0;
      none();
      final typed = await _drawn(() async {
        for (var i = 1; i <= letters.length; i++) {
          await t.enterText(box, letters.substring(0, i));
          await t.pump();
        }
      });
      expect(letters, hasLength(20));
      const typing = '20 letters typed in the reply box over 500 circle messages';
      _perf('tldr21', '$typing: the day gone through for its topics (Topic tides, and Trending with a filter)', topicScans(), 'times');
      _perf('tldr21', '$typing: the day gone through for its links (Link echoes)', linkScans(), 'times');
      _perf('tldr21', '$typing: plots painted again', typed.plots, 'paints');
      expect((topicScans(), linkScans(), typed.plots), (0, 0, 0));
      expect(debugPanelReads, 0, reason: 'typing reuses the completed panels');

      none();
      for (var i = 1; i <= 10; i++) {
        t.view.physicalSize = Size(1280.0 - i, 1500) * 2.0;
        await t.pump();
      }
      const dragged = 'Ten steps of the window\'s edge over 500 circle messages';
      _perf('tldr21', '$dragged: the day gone through for its topics', topicScans(), 'times');
      _perf('tldr21', '$dragged: the day gone through for its links', linkScans(), 'times');
      expect((topicScans(), linkScans()), (0, 0));
      expect(debugPanelReads, 0, reason: 'resizing only changes the plot geometry');

      // A message changes all three, once.
      none();
      hold([HangoutMessage(id: 'new', from: 'p1', name: 'Person 1', text: 'The stage needs a new roof', at: now.millisecondsSinceEpoch)]);
      Voice.instance.view(null);
      await t.pump(TldrDay.settle);
      await t.pump();
      _perf('tldr21', 'One new message: the day gone through for its topics', topicScans(), 'times');
      _perf('tldr21', 'One new message: the day gone through for its links', linkScans(), 'times');
      expect((topicScans(), linkScans()), (2, 1));
      expect(debugPanelReads, 1, reason: 'one read of the new day supplies all three panels');
      expect((debugTopics, debugLinks), (0, 0), reason: 'no second pass over the messages in Dart');
      await t.pumpWidget(const SizedBox());
    });

    final start = DateTime(2026, 3, 1, 12);
    TldrCard card(String key, int every, {DateTime? last}) {
      final events = [
        for (var i = 60; i >= 0; i--)
          TldrEvent((who: i.isEven ? 'Jo' : 'Sam', text: i % 3 == 0 ? 'The roof again' : 'By the stage', at: start.subtract(Duration(minutes: i * every, seconds: key.length)), mine: false), id: '$key$i'),
      ];
      return TldrCard(key: key, kind: TldrKind.dm, title: 'Jo', events: events, lines: [for (final e in events) e.line], count: events.length, last: last ?? events.last.line.at, opens: key);
    }

    // The last card's chat says it is older than what is in it, as a chat whose row a network has yet to bring does.
    List<TldrCard> cards() => [card('one', 3), card('two', 7), card('three', 1), card('four', 2, last: start.subtract(const Duration(minutes: 30)))];

    test('one list for the same cards and options', () {
      final all = cards();
      var now = start;
      final lists = Set<List<DashboardMessage>>.identity();
      for (var i = 0; i < 20; i++) {
        lists.add(DashboardFilter(TldrOptions(keywords: 'roof', hours: 6, sources: {'one', 'two'}), now).timeline(all));
        now = now.add(const Duration(seconds: 1));
      }
      _perf('tldr21', 'A filtered timeline asked for 20 times, the same cards and options: lists made', lists.length, 'lists');
      expect(lists, hasLength(1));
    });

    test('and at any minute it is what filtering afresh gives', () {
      final all = cards(), others = cards();
      const options = [
        TldrOptions(hours: 1), TldrOptions(hours: 6), TldrOptions(keywords: 'roof'), TldrOptions(exclude: 'roof'), TldrOptions(people: 'jo', hours: 1), //
        TldrOptions(sources: {'one', 'four'}), TldrOptions(sources: {'four'}, hours: 1), TldrOptions(sources: {'three'}, hours: 6), //
        TldrOptions(networks: {'text'}), TldrOptions(networks: {'uplink'}, hours: 1), TldrOptions(keywords: 'nothing says this', hours: 1), //
      ];
      List<DashboardMessage> afresh(TldrOptions o, DateTime now, List<TldrCard> of) {
        final filter = DashboardFilter(o, now);
        return [
          for (final m in DashboardFilter(const TldrOptions(), now).timeline(of))
            if (filter.accepts(m.card) && filter.matches(m.event, m.card)) m,
        ];
      }

      // Most of a day a few minutes at a time, then the clock put back, on, and back to where it began.
      for (final minute in [for (var m = 0; m < 460; m += 4) m, 300, 301, 59, 60, 61, 500, 0]) {
        final now = start.add(Duration(minutes: minute));
        for (final o in options) {
          for (final of in [all, others]) {
            expect(DashboardFilter(o, now).timeline(of), afresh(o, now, of), reason: '${o.toJson()} at $minute minutes');
          }
        }
      }
      // The list of all the messages is no one's to change, and is as it was.
      expect(DashboardFilter(const TldrOptions(), start).timeline(all), hasLength(4 * 61));
    });

    testWidgets('each plot is made again for what it draws: messages, options, the language', (t) async {
      final (there, _, signal, _) = networks();
      String layout([Map<String, Object> tides = const {}]) => jsonEncode([
            ['topicTides', 0, 0, 6, 5, tides],
            ['buriedMentions', 6, 0, 6, 5],
            ['contextZoom', 0, 5, 6, 5],
            ['replyBranches', 6, 5, 6, 5],
            ['linkEchoes', 0, 10, 6, 5],
          ]);
      await open(t, layout());
      expect(_key('topicTides-mark-0'), findsOneWidget);
      expect(_label(t, 'buriedMentions-mark-0'), startsWith('1 message · '));
      expect(_label(t, 'contextZoom-mark-2'), startsWith('± 2 · 3 messages'));
      expect(_label(t, 'replyBranches-mark-0'), contains('1 message'));
      expect(_key('linkEchoes-mark-1'), findsOneWidget);

      // A mark chosen stays chosen while the dashboard is drawn again for something else.
      await t.tap(_key('contextZoom-mark-2'));
      await t.pump();
      for (var i = 0; i < 3; i++) {
        app.set('anything', '$i');
        await t.pump();
      }
      expect(t.widget<GlacierPressable>(_key('contextZoom-mark-2')).toggled, isTrue);

      there.add(InboxMessage(id: 'more', text: 'Is the west gate open', date: DateTime.now(), mine: false, replyTo: 'latest'));
      signal.notifyChat('dm');
      await t.pump(TldrDay.settle);
      await t.pump();
      expect(_label(t, 'buriedMentions-mark-0'), startsWith('2 messages · '));
      expect(_label(t, 'contextZoom-mark-2'), startsWith('± 2 · 4 messages'));
      expect([_label(t, 'replyBranches-mark-0'), _label(t, 'replyBranches-mark-1')].where((l) => l.contains('2 messages')), hasLength(1));

      // The first frame requests the changed panels. The next shows the
      // completed result, including an empty plot.
      app.set(TldrLayout.preference, layout({'exclude': 'roof'}));
      await t.pump();
      await t.pump();
      expect(_key('topicTides-mark-0'), findsNothing);
      expect(find.text('No shared topics in this time range'), findsOneWidget);
      app.set(TldrLayout.preference, layout());
      await t.pump();
      await t.pump();
      expect(_key('topicTides-mark-0'), findsOneWidget);

      Words.instance.setForTest('fr', const {'Messages after each mention': 'Après chaque mention', '{n} messages': '{n} mots'});
      app.set('anything', 'French');
      await t.pump();
      expect(find.text('Après chaque mention'), findsOneWidget);
      expect(_label(t, 'buriedMentions-mark-0'), startsWith('2 mots · '));
      Words.instance.setForTest('en', const {});
      app.set('anything', 'English');
      await t.pump();
      expect(find.text('Après chaque mention'), findsNothing);

      // And its press still opens the message it stands for.
      await t.ensureVisible(_key('buriedMentions-open'));
      await t.tap(_key('buriedMentions-open'));
      await settle(t);
      final page = t.widget<InboxChatScreen>(find.byType(InboxChatScreen));
      expect((page.network, page.chatId, page.showMessage), (signal, 'dm', 'ask'));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('handoffs follow who is linked to whom, and who is a friend', (t) async {
      final now = DateTime.now();
      final phone = ListPhone([ListPhone.conversation(1, '+15550101', 'See you there', name: 'Jo', minutes: 5)])..install();
      phone.messages[1] = [_text(1, '+15550101', 'See you there', now.subtract(const Duration(minutes: 5)))];
      networks();
      MergedChats.isFriend = (_) => false;
      await open(t, '[["handoffs",0,0,12,5]]');
      expect(_key('handoffs-mark-0'), findsNothing);
      ChatLinks.instance.link('text:+15550101', 'telegram:dm');
      await t.pump();
      expect(_label(t, 'handoffs-mark-0'), startsWith('Text message · '));
      expect(_label(t, 'handoffs-mark-1'), startsWith('Telegram · '));
      MergedChats.isFriend = (a) => a == '+15550101';
      app.set('anything', 'drawn again');
      await t.pump();
      expect(_label(t, 'handoffs-mark-0'), startsWith('Uplink · '));
      ChatLinks.instance.link('signal:dm', 'telegram:dm');
      await t.pump();
      expect(_key('handoffs-mark-2'), findsOneWidget);
      ChatLinks.instance.unlink('signal:dm');
      ChatLinks.instance.unlink('telegram:dm');
      await t.pump();
      expect(_key('handoffs-mark-0'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('tldr22: who is in voice', () {
    final room = VoiceChannel(seed: 'ae' * 32, name: 'Studio', kind: SpaceKind.voice);
    const chart = '[["seatingChart",0,0,12,5]]';

    /// The dashboard, covered as a conversation covers it while [shown] is off.
    Widget covered(ValueNotifier<bool> shown) => ValueListenableBuilder<bool>(
          valueListenable: shown,
          builder: (_, on, child) => TickerMode(enabled: on, child: child!),
          child: const TldrDashboard(),
        );

    /// The next frame, with all that was told in the same breath looked at by then, as the app's frames have it.
    Future<void> next(WidgetTester t) async {
      await t.idle();
      await t.pump();
    }

    testWidgets('a hundred words from spaces while the same people sit there', (t) async {
      Voice.instance.own = [room];
      Voice.instance.putLook(room.room, ['guest']);
      addTearDown(() => Voice.instance.putLook(room.room, []));
      final shown = ValueNotifier(true);
      await open(t, chart, screen: covered(shown));
      expect(_label(t, 'seatingChart-mark-0'), startsWith('Studio · 1'));
      Future<_Drawn> told(int times) => _drawn(() async {
            for (var i = 0; i < times; i++) {
              Voice.instance.view(null);
              await next(t);
            }
          });
      final still = await told(100);
      _perf('tldr22', '100 words from spaces, nobody coming or going: the seating chart built again', still.of('_Plots'), 'builds');
      _perf('tldr22', '100 words from spaces, nobody coming or going: the seating chart painted again', still.plots, 'paints');
      expect((still.of('_Plots'), still.plots), (0, 0));

      final came = await _drawn(() async {
        Voice.instance.putLook(room.room, ['guest', 'second']);
        await next(t);
      });
      expect((came.of('_Plots'), came.plots), (1, 1), reason: 'drawn once for someone who comes');
      expect(_label(t, 'seatingChart-mark-0'), startsWith('Studio · 2'));

      shown.value = false;
      await t.pump();
      final hidden = await told(100);
      _perf('tldr22', '100 words from spaces under an open conversation: the seating chart built again', hidden.of('_Plots'), 'builds');
      expect(hidden.of('_Plots'), 0);
      Voice.instance.putLook(room.room, ['guest', 'second', 'third']);
      await next(t);
      shown.value = true;
      final back = await _drawn(() => t.pump());
      expect(back.of('_Plots'), 1, reason: 'drawn once as it is uncovered');
      expect(_label(t, 'seatingChart-mark-0'), startsWith('Studio · 3'));

      // Someone blocked is not seated, and the last to go takes the room with them.
      final buddies = Buddies(ListedFriends())..all = [const Buddy(username: 'guest', id: 'guest', key: '', state: 'blocked')];
      Buddies.instance = buddies;
      Voice.instance.view(null);
      await next(t);
      expect(_label(t, 'seatingChart-mark-0'), startsWith('Studio · 2'));
      Voice.instance.putLook(room.room, []);
      await next(t);
      expect(_key('seatingChart-mark-0'), findsNothing);
      expect(find.text('No active rooms'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('Live now follows them too', (t) async {
      Voice.instance.own = [room];
      addTearDown(() => Voice.instance.putLook(room.room, []));
      await open(t, '[["live",0,0,12,6]]');
      expect(find.text('No active rooms'), findsOneWidget);
      Voice.instance.putLook(room.room, ['guest', 'second']);
      await next(t);
      expect(find.text('Someone, Someone'), findsOneWidget);
      final quiet = await _drawn(() async {
        for (var i = 0; i < 100; i++) {
          Voice.instance.view(null);
          await next(t);
        }
      });
      _perf('tldr22', '100 words from spaces, nobody coming or going: Live now built again', quiet.of('_Panel'), 'builds');
      expect(quiet.of('_Panel'), 0);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a room is joined as it is now, though it was drawn before', (t) async {
      Voice.instance.own = [room];
      Voice.instance.putLook(room.room, ['guest']);
      addTearDown(() => Voice.instance.putLook(room.room, []));
      await open(t, chart, size: const Size(1400, 900), screen: const AppShell());
      final now = VoiceChannel(seed: room.seed, name: room.name, kind: SpaceKind.voice, owner: 'someone');
      Voice.instance.own = [now];
      Voice.instance.view(null);
      await next(t);
      await t.tap(_key('seatingChart-open'));
      await settle(t);
      expect(Voice.instance.viewing, same(now));
      expect(Voice.instance.session, isNull);
      Voice.instance.view(null);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a Discord server is asked who is in voice once, and only in view', (t) async {
      final folder = Directory.systemTemp.createTempSync('tldr2');
      final people = [{'id': 'p1', 'name': 'Sam'}];
      final helper = fake.FakeHelper()..linked = true;
      helper.answer = (r) => switch (r['op']) {
            'workspaces' => [{'id': '100', 'name': 'North', 'me': 'u1'}],
            'voice_channels' => [{'id': 'stage', 'name': 'Talk', 'people': [...people]}],
            _ => null,
          };
      final discord = AccountHelper(discordService, link: () async => helper.lines, folder: folder.path);
      await t.runAsync(() async {
        await discord.start(app);
        await fake.settle();
      });
      addTearDown(() {
        discord.dispose();
        folder.deleteSync(recursive: true);
      });
      Inbox.instance = Inbox.of([discord]);
      Iterable<Object?> asked() => helper.asked.where((r) => r['op'] == 'voice_channels');
      final shown = ValueNotifier(false);
      await open(t, chart, screen: covered(shown));
      expect(asked(), isEmpty);
      shown.value = true;
      await settle(t);
      expect(_label(t, 'seatingChart-mark-0'), startsWith('North · Talk · 1'));
      for (var i = 0; i < 5; i++) {
        Voice.instance.view(null);
        await t.pump();
      }
      expect(asked(), hasLength(1));
      people.add({'id': 'p2', 'name': 'Jo'});
      await t.runAsync(() async {
        helper.event({'ev': 'voice_states', 'team': '100'});
        await fake.settle();
      });
      await settle(t);
      expect(_label(t, 'seatingChart-mark-0'), startsWith('North · Talk · 2'));
      expect(_label(t, 'seatingChart-mark-0'), endsWith('Sam, Jo'));
      expect(asked(), hasLength(2));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 10));
    });
  });

  group('tldr23: call rewind and change of plans', () {
    late Directory folder;
    late Recording call;
    late Buddies buddies;
    final room = VoiceChannel(seed: 'ae' * 32, name: 'Studio', kind: SpaceKind.voice);

    void write(Recording r, List<String> words) => File(r.path.replaceFirst('.mp4', '.transcript.json')).writeAsStringSync(jsonEncode(Transcript(lines: [
          for (final (i, w) in words.indexed) SaidLine(who: i.isEven ? 'Jo' : 'Sam', text: w, start: Duration(milliseconds: i * 800), end: Duration(milliseconds: i * 800 + 700)),
        ])));

    Recording record(String id, DateTime at) {
      final r = Recording(id: id, path: '${folder.path}/$id.mp4', space: room.name, seed: room.seed, at: at, seconds: 180, people: const ['Jo', 'Sam']);
      File(r.path).createSync();
      return r;
    }

    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    void tells(ChangeNotifier who) => who.notifyListeners();

    /// A call of three minutes with two hundred lines said in it, and six files shared while it went on: two pages.
    void recorded() {
      folder = Directory.systemTemp.createTempSync('rewind');
      CallRecorder.folderForTest = folder;
      final began = DateTime.now().subtract(const Duration(minutes: 5));
      call = record('saved', began);
      write(call, [for (var i = 0; i < 200; i++) 'Meet by the ${_words[i % 10]} and bring the ${_words[(i * 3 + 1) % 10]}']);
      Voice.instance.own = [room];
      final store = MemoryHangoutStore()
        ..keepMessages(room.chatRoom, [
          for (var i = 0; i < 6; i++)
            HangoutMessage(id: 'file$i', from: 'jo', name: 'Jo', text: 'Map $i', at: began.add(Duration(seconds: 10 + i * 20)).millisecondsSinceEpoch, files: [
              SpaceFile(id: '$i' * 32, name: 'roof$i.pdf', size: 123, mime: 'application/pdf', sha: '', key: Uint8List(32), prefix: Uint8List(8), by: 'jo', byName: 'Jo', at: 0),
            ]),
        ]);
      Voice.instance.putHangout(HangoutRoom(channel: room, route: FakeRoute(FakeHub(), 'me'), name: 'Me', store: store));
      CallRecorder.instance.keep(call);
      buddies = Buddies(ListedFriends());
      Buddies.instance = buddies;
      addTearDown(() {
        IOOverrides.global = null;
        for (final r in CallRecorder.instance.kept) {
          CallRecorder.instance.delete(r);
        }
        CallScribe.instance.working.clear();
        CallRecorder.folderForTest = null;
        folder.deleteSync(recursive: true);
      });
    }

    /// Lets the files asked for be read, and what they hold be drawn.
    Future<void> read(WidgetTester t) async {
      for (var i = 0; i < 12; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await t.pump(const Duration(milliseconds: 20));
      }
    }

    Future<_Reads> rewind(WidgetTester t) async {
      recorded();
      await t.pump();
      await open(t, '[["callRewind",0,0,12,5]]');
      await filmShown(t, _key('callRewind-mark-0'));
      expect(find.text(' 1 / 2'), findsOneWidget);
      await t.tap(_key('callRewind-next'));
      await t.pump();
      expect(find.text(' 2 / 2'), findsOneWidget);
      final reads = _Reads();
      IOOverrides.global = reads;
      return reads;
    }

    testWidgets('twenty drawings and twenty words from friends with a 200-line transcript', (t) async {
      final reads = await rewind(t);
      FollowedTopics.debugDigests = 0;
      for (var i = 0; i < 20; i++) {
        app.set('anything', '$i');
        await t.pump();
      }
      _perf('tldr23', 'The dashboard drawn 20 times with Call rewind of a 200-line call: digests worked out', FollowedTopics.debugDigests, 'digests');
      expect(FollowedTopics.debugDigests, 0);
      expect(reads.transcripts, 0);
      expect(find.text(' 2 / 2'), findsOneWidget);
      var kept = 0;
      for (var i = 0; i < 20; i++) {
        buddies.all = [Buddy(username: 'friend$i', id: 'f$i', key: '')];
        tells(buddies);
        await t.pump();
        if (find.text(' 2 / 2').evaluate().isNotEmpty) kept++;
      }
      await read(t);
      _perf('tldr23', '20 changes to friends, none to who is blocked: transcripts read from their files again', reads.transcripts, 'reads');
      _perf('tldr23', '20 changes to friends, none to who is blocked: the page chosen still in view', kept, 'of 20 times');
      expect((reads.transcripts, kept), (0, 20));

      reads.transcripts = 0;
      for (var i = 0; i < 20; i++) {
        tells(CallRecorder.instance);
        await t.pump();
      }
      await read(t);
      _perf('tldr23', '20 words from the recorder, the kept calls the same: transcripts read again', reads.transcripts, 'reads');
      expect(reads.transcripts, 0);
      reads.transcripts = 0;
      CallScribe.instance.working['another'] = 0;
      tells(CallScribe.instance);
      await t.pump();
      await read(t);
      reads.transcripts = 0;
      for (var i = 1; i <= 20; i++) {
        CallScribe.instance.working['another'] = i / 20;
        tells(CallScribe.instance);
        await t.pump();
      }
      await read(t);
      _perf('tldr23', 'Another call written out in 20 steps: transcripts read again', reads.transcripts, 'reads');
      expect(reads.transcripts, 0);
      expect(_key('callRewind-mark-0'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    }, skip: !CallRecorder.supported);

    testWidgets('someone blocked, words forgotten and a call deleted are gone in the next frame', (t) async {
      final reads = await rewind(t);
      buddies.all = [const Buddy(username: 'x', id: 'x', key: '', state: 'blocked')];
      tells(buddies);
      await t.pump();
      expect(_key('callRewind-mark-0'), findsNothing);
      await read(t);
      expect(_key('callRewind-mark-0'), findsNothing);
      buddies.all = [];
      tells(buddies);
      await t.pump();
      await read(t);
      expect(_key('callRewind-mark-0'), findsOneWidget);

      CallScribe.instance.forget(call);
      await t.pump();
      expect(_key('callRewind-mark-0'), findsNothing);
      await read(t);
      expect(_key('callRewind-mark-0'), findsNothing);

      // Written out again, with other words.
      CallScribe.instance.working[call.id] = 0;
      tells(CallScribe.instance);
      await read(t);
      expect(_key('callRewind-mark-0'), findsNothing);
      write(call, [for (var i = 0; i < 200; i++) 'The west gate']);
      CallScribe.instance.working.remove(call.id);
      tells(CallScribe.instance);
      await read(t);
      expect(_label(t, 'callRewind-mark-0'), contains('The west gate'));
      expect(reads.transcripts, greaterThan(0));

      // The file of the call gone without a word: the next drawing leaves it out.
      final file = File(call.path)..deleteSync();
      app.set('anything', 'drawn again');
      await t.pump();
      expect(_key('callRewind-mark-0'), findsNothing);
      file.createSync();
      app.set('anything', 'and again');
      await t.pump();
      await read(t);
      expect(_key('callRewind-mark-0'), findsOneWidget);

      // A code said aloud is no one's to read here.
      final other = record('second', call.at);
      write(other, ['Your verification code is 482913']);
      CallRecorder.instance.keep(other);
      await read(t);
      expect(find.textContaining('482913'), findsNothing);
      write(other, ['Sound check']);
      CallScribe.instance.working[other.id] = 0;
      tells(CallScribe.instance);
      CallScribe.instance.working.clear();
      tells(CallScribe.instance);
      await read(t);
      expect(find.textContaining('/ 4'), findsOneWidget);

      CallRecorder.instance.delete(other);
      CallRecorder.instance.delete(call);
      await t.pump();
      expect(_key('callRewind-mark-0'), findsNothing);
      await read(t);
      expect(_key('callRewind-mark-0'), findsNothing);
      await t.pumpWidget(const SizedBox());
    }, skip: !CallRecorder.supported);

    testWidgets('a confirmed change of plans, the dashboard drawn 20 times', (t) async {
      final (there, here, signal, telegram) = networks();
      final topics = FollowedTopics(app);
      final a = TopicSource.linked(signal, 'dm', there.first)!.ref, b = TopicSource.linked(telegram, 'dm', here.single)!.ref;
      expect(await topics.attach('Rooftop', a), isTrue);
      expect(await topics.attach('Rooftop', b), isTrue);
      expect(await topics.confirm('Rooftop', a, b), isTrue);
      await open(t, '[["planChanges",0,0,12,5]]');
      expect(_key('planChanges-mark-0'), findsOneWidget);
      FollowedTopics.debugDigests = 0;
      for (var i = 0; i < 20; i++) {
        app.set('anything', '$i');
        await t.pump();
      }
      _perf('tldr23', 'The dashboard drawn 20 times with one change of plans in it: digests worked out', FollowedTopics.debugDigests, 'digests');
      expect(FollowedTopics.debugDigests, 0);
      expect(_key('planChanges-mark-0'), findsOneWidget);
      topics.undoChange('Rooftop');
      await settle(t);
      expect(_key('planChanges-mark-0'), findsNothing);
      expect(await topics.confirm('Rooftop', a, b), isTrue);
      await settle(t);
      expect(_key('planChanges-mark-0'), findsOneWidget);
      // Another account has topics of its own, and none of these.
      Net.instance.id = 'someone else';
      expect(FollowedTopics(app).all, isEmpty);
      expect(topics.all, isEmpty);
      Net.instance.id = 'me';
      expect(topics.all.single.change, isNotNull);
      topics.remove('Rooftop');
      expect(topics.all, isEmpty);
      await settle(t);
      expect(_key('planChanges-mark-0'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  });

  /// The app's window with [sixty]'s conversations in it, on Home. [dragged]: it keeps its theme until its size has
  /// stood still, as the computer's does (lib/desktop/main.dart, deskResizeSettle).
  Future<void> home(WidgetTester t, _Sixty sixty, {Size size = const Size(1440, 920), bool dragged = false}) async {
    sixty.phone.install();
    Inbox.instance = Inbox.of([sixty.telegram..listStore = app]);
    final sheet = await loadSheet(t);
    const shell = AppShell();
    final screen = dragged ? GlacierTheme(sheet: sheet, attrs: {'theme': 'light', ...ghostAttrs(app, 'desktop')}, resizeSettle: const Duration(milliseconds: 120), child: shell) : shell;
    await pumpScreen(t, sheet, screen, app, size: size, platform: 'desktop');
    await settle(t);
    await settle(t);
    expect(_dayOf(t).cards, hasLength(60));
  }

  group('tldr24: told of what there is to draw', () {
    /// What is drawn of [what], once it has been read and any answer to it is in.
    Future<_Drawn> news(WidgetTester t, void Function() what) => _drawn(() async {
          what();
          await t.pump();
          await t.pump(TldrDay.settle);
          await settle(t);
        });

    testWidgets('a receipt, and a message, with 60 conversations on Home', (t) async {
      final sixty = _Sixty();
      await home(t, sixty);
      final heard = _Heard(_dayOf(t));
      Future<_Drawn> count(String what, void Function() does) async {
        heard.told = 0;
        final d = await news(t, does);
        _perf('tldr24', '$what: the day tells of itself', heard.told, 'tellings');
        _perf('tldr24', '$what: waves of drawing', d.of('_Head'), 'waves');
        _perf('tldr24', '$what: thread cards built', d.of('TldrCardView'), 'builds');
        _perf('tldr24', '$what: widgets built in the dashboard', d.inside, 'builds');
        expect(heard.seen, _shown(heard.day), reason: '$what: nothing changed since it was last told');
        return d;
      }

      final delivered = await count('Our message delivered, 60 threads on Home', () => sixty.delivered(2));
      expect((heard.told, delivered.inside), (0, 0), reason: 'nothing of it is drawn anywhere');
      final said = await count('A message in a thread already read, 60 threads on Home', () => sixty.says(4, 'Is the west gate open'));
      expect((heard.told, said.of('_Head')), (1, 1));
      expect(find.textContaining('Is the west gate open'), findsWidgets);
      final read = await count('A thread read on another device, 60 threads on Home', () => sixty.reads(4));
      expect((heard.told, read.of('_Head')), (1, 1));
      expect(_key('mark-text:4'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    test('a card is held against another by every field of it, and of what it opens', () {
      final at = DateTime(2026, 3, 1, 12), later = at.add(const Duration(seconds: 1)), jo = _Sixty.address_(1);
      TldrLine line(String text) => (who: 'Jo', text: text, at: at, mine: false);
      T or<T>(Map<String, Object?> o, String field, T usual) => o.containsKey(field) ? o[field] as T : usual;

      /// What [make] gives with one field said [otherwise] is another, and what it gives twice is the same.
      void each<T>(String file, String name, T Function(Map<String, Object?> o) make, Map<String, Object?> otherwise, bool Function(T a, T b) same) {
        expect(_fieldsOf(file, name), otherwise.keys.toSet(), reason: 'a field new to $name is compared (lib/tldr/tldr.dart), and said otherwise here');
        expect(same(make(const {}), make(const {})), isTrue, reason: name);
        for (final MapEntry(:key, :value) in otherwise.entries) {
          expect(same(make({key: value}), make(const {})), isFalse, reason: '$name.$key');
          expect(same(make({key: value}), make({key: value})), isTrue, reason: '$name.$key');
        }
      }

      const file = 'lib/tldr/tldr.dart';
      TldrAsset asset(Map<String, Object?> o) =>
          TldrAsset(or(o, 'kind', 'photo'), or(o, 'label', 'roof.png'), path: or(o, 'path', null), thumb: or(o, 'thumb', null), part: or(o, 'part', null), file: or(o, 'file', null));
      each(file, 'TldrAsset', asset, {'kind': 'video', 'label': 'gate.png', 'path': '/tmp/roof.png', 'thumb': Uint8List(1), 'part': 2, 'file': SpaceFile(id: 'f1', name: 'roof.png', size: 1, mime: 'image/png', sha: '', key: Uint8List(0), prefix: Uint8List(0), by: 'jo', byName: 'Jo', at: 1)}, (a, b) => a.same(b));

      VoiceChannel space(Map<String, Object?> o) => VoiceChannel(
          seed: or(o, 'seed', 'ae' * 32), name: or(o, 'name', 'Studio'), group: or(o, 'group', null), mine: or(o, 'mine', false), owner: or(o, 'owner', ''), //
          kind: or(o, 'kind', SpaceKind.voice), circle: or(o, 'circle', null), blend: or(o, 'blend', false), adminsOnlyBy: or(o, 'adminsOnlyBy', null), web: or(o, 'web', null));
      InboxChat chat(Map<String, Object?> o) => InboxChat(
          network: or(o, 'network', 'telegram'), id: or(o, 'id', 'c1'), title: or(o, 'title', 'Jo'), date: or(o, 'date', at), snippet: or(o, 'snippet', ''), unread: or(o, 'unread', 0), //
          group: or(o, 'group', false), avatar: or(o, 'avatar', null), lastFromMe: or(o, 'lastFromMe', false), pinned: or(o, 'pinned', false), service: or(o, 'service', false), //
          stranger: or(o, 'stranger', false), cold: or(o, 'cold', false), flag: or(o, 'flag', null), muted: or(o, 'muted', false), listed: or(o, 'listed', true), //
          channel: or(o, 'channel', false), canSend: or(o, 'canSend', true), adminsWrite: or(o, 'adminsWrite', false));
      Conversation texts(int id) => Conversation(id: id, date: at, people: [Person(address: jo)], snippet: '', unread: false, error: false, archived: false);

      TldrEvent event(Map<String, Object?> o) => TldrEvent(or(o, 'line', line('Is it on')),
          id: or(o, 'id', null), space: or(o, 'space', null), tagged: or(o, 'tagged', false), assets: or(o, 'assets', [asset(const {})]), replyTo: or(o, 'replyTo', null), thread: or(o, 'thread', null));
      each(file, 'TldrEvent', event, {
        'line': line('Is it off'), 'id': 'm1', 'space': space(const {}), 'tagged': true, 'replyTo': 'm2', 'thread': 'm3', //
        'assets': [asset(const {'label': 'gate.png'})],
      }, (a, b) => a.same(b));
      expect(event({'assets': const <TldrAsset>[]}).same(event(const {})), isFalse);

      TldrCard card(Map<String, Object?> o) => TldrCard(
          key: or(o, 'key', 'text:1'), kind: or(o, 'kind', TldrKind.dm), title: or(o, 'title', 'Jo'), lines: or(o, 'lines', [line('Is it on')]), count: or(o, 'count', 1), last: or(o, 'last', at), //
          opens: or(o, 'opens', texts(1)), where: or(o, 'where', null), unread: or(o, 'unread', 0), mentioned: or(o, 'mentioned', false), mention: or(o, 'mention', null), events: or(o, 'events', [event(const {})]), //
          people: or(o, 'people', [Person(address: jo)]), network: or(o, 'network', null), message: or(o, 'message', null), circle: or(o, 'circle', null), //
          replyLines: or(o, 'replyLines', [line('Is it on')]));
      each(file, 'TldrCard', card, {
        'key': 'text:2', 'kind': TldrKind.chat, 'title': 'Sam', 'where': 'Telegram', 'lines': [line('Is it off')], 'events': [event(const {}), event(const {})], 'replyLines': <TldrLine>[], //
        'count': 2, 'unread': 1, 'mentioned': true, 'mention': line('@you'), 'last': later, 'opens': texts(2), 'people': [Person(address: jo, photo: 'content://jo')], //
        'network': FakeNetwork('telegram', 'Telegram', [], {}), 'message': InboxMessage(id: 'm1', text: '', date: at, mine: false), //
        'circle': Circle(seed: '6' * 64, owner: '', manifest: CircleManifest(owner: '', version: 1, name: 'Night Owls', hue: 'indigo', icon: 'sparkles', spaces: const [])),
      }, (a, b) => a.same(b));

      bool opened(Object a, Object b) => card({'opens': a}).same(card({'opens': b}));
      each('lib/inbox/inbox_models.dart', 'InboxChat', chat, {
        'network': 'signal', 'id': 'c2', 'title': 'Sam', 'date': later, 'snippet': 'Fine', 'unread': 1, 'group': true, 'avatar': '/tmp/jo.png', 'lastFromMe': true, 'pinned': true, 'service': true, //
        'stranger': true, 'cold': true, 'flag': 'A scam', 'muted': true, 'listed': false, 'channel': true, 'canSend': false, 'adminsWrite': true,
      }, opened);
      each('lib/voice/voice.dart', 'VoiceChannel', space, {
        'seed': 'af' * 32, 'name': 'Stage', 'group': 'g1', 'mine': true, 'owner': 'someone', 'kind': SpaceKind.text, 'circle': '6' * 64, 'blend': true, 'adminsOnlyBy': 'someone', 'web': 1, //
      }, opened);
      expect(opened(texts(1), chat(const {})), isFalse);
    });

    /// A day read by itself for as long as [during] takes: no dashboard, and no model unless one is given.
    Future<void> day(WidgetTester t, Future<void> Function(_Heard heard) during,
        {Future<Object?> Function(String, Map<String, Object?>)? model, DateTime Function()? clock}) async {
      LocalAi.debugCalls = model;
      final day = TldrDay(app: app, clock: clock)..start(), heard = _Heard(day);
      try {
        await settle(t);
        expect(heard.seen, _shown(day));
        await during(heard);
      } finally {
        day.dispose();
      }
    }

    testWidgets('an empty store ends the first reading with one telling', (t) async {
      final day = TldrDay(app: app)..start();
      var told = 0;
      final reading = <bool>[];
      day.addListener(() {
        told++;
        reading.add(day.reading);
      });
      expect(day.reading, isTrue);
      await settle(t);
      _perf('tldr24', 'An empty store read for the first time: the day tells of itself', told, 'tellings');
      expect(told, 1);
      expect(day.reading, isFalse);
      expect(reading.last, isFalse, reason: 'the bones go');
      day.dispose();
    });

    testWidgets('whatever is drawn of a conversation is told of, and nothing else', (t) async {
      final now = DateTime.now(), jo = _Sixty.address_(1), sam = _Sixty.address_(2);
      final phone = ListPhone([
        ListPhone.conversation(1, jo, 'See you there', name: 'Jo', minutes: 5),
        ListPhone.conversation(2, sam, 'Fine', name: 'Sam', minutes: 9),
        ListPhone.conversation(3, _Sixty.address_(3), 'Long ago', name: 'Old Friend', minutes: 60 * 50),
      ])..install();
      Map<String, Object?> picture(int id) => {'id': id, 'type': 'image/png', 'name': 'roof.png'};
      phone.messages[1] = [_text(12, jo, 'See you there', now.subtract(const Duration(minutes: 5)), files: [picture(1)]), _text(11, jo, 'Is it on', now.subtract(const Duration(minutes: 7)))];
      phone.messages[2] = [_text(21, sam, 'Fine', now.subtract(const Duration(minutes: 9)), outgoing: true)];
      phone.messages[3] = [_text(31, _Sixty.address_(3), 'Long ago', now.subtract(const Duration(hours: 50)))];
      await day(t, (heard) async {
        expect(heard.day.cards, hasLength(2));
        expect(heard.day.conversations, hasLength(3));
        Future<int> after(void Function() what, {int thread = 1}) async {
          heard.told = 0;
          what();
          Sms.instance.changes.add(thread);
          await t.pump();
          await t.pump(TldrDay.settle);
          await settle(t);
          expect(heard.seen, _shown(heard.day));
          return heard.told;
        }

        void change(int id, Map<String, Object?> what) => phone.conversations.firstWhere((c) => c['id'] == id).addAll(what);
        Map<String, Object?> person(int id, String name, {String? photo}) => {'address': _Sixty.address_(id), 'name': name, 'photo': photo};
        var quiet = 0;
        quiet += await after(() => phone.messages[2]!.first['state'] = 'delivered', thread: 2);
        quiet += await after(() {}, thread: 1);
        quiet += await after(() {}, thread: 3);
        quiet += await after(() {}, thread: -1);
        _perf('tldr24', 'A receipt and three looks at conversations with nothing new in them: the day tells of itself', quiet, 'tellings');
        expect(quiet, 0);

        final drawn = <String, (int, void Function())>{
          'a new picture of someone': (1, () => change(1, {'people': [person(1, 'Jo', photo: 'content://jo')]})),
          'someone called something else': (1, () => change(1, {'people': [person(1, 'Joanna', photo: 'content://jo')]})),
          'a pin': (1, () => change(1, {'pinned': true})),
          'a draft': (1, () => change(1, {'draft': 'On my w'})),
          'the draft gone on': (1, () => change(1, {'draft': 'On my way'})),
          'a message edited': (1, () => phone.messages[1]![1]['body'] = 'Is it off'),
          'a picture fetched': (1, () => phone.messages[1]!.first['parts'] = [picture(2)]),
          'a file\'s name': (1, () => phone.messages[1]!.first['parts'] = [{...picture(2), 'name': 'gate.png'}]),
          'a message that failed': (2, () => change(2, {'error': true})),
          'a draft where nothing was said today': (3, () => change(3, {'draft': 'Hello again'})),
          'a pin where nothing was said today': (3, () => change(3, {'pinned': true})),
          'a new picture where nothing was said today': (3, () => change(3, {'people': [person(3, 'Old Friend', photo: 'content://old')]})),
          'an old conversation put away': (3, () => change(3, {'archived': true})),
          'and brought back': (3, () => change(3, {'archived': false})),
          'one of today put away': (2, () => change(2, {'archived': true})),
        };
        for (final MapEntry(key: what, value: (thread, does)) in drawn.entries) {
          expect(await after(does, thread: thread), greaterThan(0), reason: what);
        }
        // The same through a reading of them all.
        change(1, {'draft': null});
        expect(await after(() => change(3, {'draft': 'Hello once more'}), thread: -1), greaterThan(0));
      });
    });

    /// How often [heard]'s day tells of itself for a receipt in conversation 1, with nothing new in it.
    Future<int> receipt(WidgetTester t, _Heard heard) async {
      heard.told = 0;
      Sms.instance.changes.add(1);
      await t.pump();
      await t.pump(TldrDay.settle);
      await settle(t);
      expect(heard.seen, _shown(heard.day));
      return heard.told;
    }

    testWidgets('what else has changed by the time a receipt comes is told of with it', (t) async {
      final jo = _Sixty.address_(1), midnight = DateTime(2026, 3, 2);
      final phone = ListPhone([
        {...ListPhone.conversation(1, jo, 'See you there', name: 'Jo'), 'date': midnight.subtract(const Duration(hours: 2)).millisecondsSinceEpoch},
      ])..install();
      phone.messages[1] = [_text(11, jo, 'See you there', midnight.subtract(const Duration(hours: 2)))];
      InboxChat old(String title) => InboxChat(network: 'telegram', id: 'old', title: title, date: DateTime(2026));
      final chats = [old('The roof')], telegram = FakeNetwork('telegram', 'Telegram', chats, {'old': []})..listStore = app;
      Inbox.instance = Inbox.of([telegram]);
      var now = midnight.subtract(const Duration(minutes: 10));
      await day(t, clock: () => now, (heard) async {
        expect((heard.day.cards.length, heard.day.conversations.length), (1, 2));
        expect(await receipt(t, heard), 0);

        // A chat with nothing of the day in it is no card, and a favourite all the same.
        Future<void> called(String title) async {
          chats[0] = old(title);
          telegram.notifyChat('old');
          await t.pump();
          await t.pump(TldrDay.settle);
          await settle(t);
        }

        await called('The stage');
        expect(await receipt(t, heard), 1);
        expect(await receipt(t, heard), 0);
        // One widget is drawn by itself while it is called something else for a while.
        await called('The gate');
        expect(heard.day.conversations.last.title, 'The gate');
        await called('The stage');
        expect(await receipt(t, heard), 1);
        expect(await receipt(t, heard), 0);

        // Past midnight the times are of yesterday.
        now = midnight.add(const Duration(minutes: 5));
        expect(await receipt(t, heard), 1);
        expect(await receipt(t, heard), 0);
      });
    });

    testWidgets('a model found, what it writes, and a minute gone by are told of', (t) async {
      final sixty = _Sixty()..phone.install();
      sixty.phone.conversations.removeRange(3, sixty.phone.conversations.length);
      // One line each, and nothing to sum up: only that there is a model.
      for (final list in sixty.phone.messages.values) {
        list.removeRange(1, list.length);
      }
      var asked = 0;
      Future<Object?> model(String method, Map<String, Object?> args) async {
        if (method == 'status') return 'available';
        if (method == 'replies') return ['On my way'];
        asked++;
        return 'Someone asks about chairs.';
      }

      await day(t, model: model, (heard) async {
        expect(asked, 0);
        // Told of too ([day]): the way to sum up again is drawn once there is a model.
        expect(heard.day.thought, isTrue);

        sixty.says(1, 'And the tables');
        await t.pump();
        await t.pump(TldrDay.settle);
        for (var i = 0; i < 6; i++) {
          await t.pump(SummaryPacer.maxBackgroundRest);
        }
        await settle(t);
        expect(heard.day.summaryOf(heard.day.cards.first), 'Someone asks about chairs.');
        expect(heard.seen, _shown(heard.day));

        heard.day.focusReplies(heard.day.cards.first);
        await settle(t);
        expect(heard.day.repliesOf(heard.day.cards.first), ['On my way']);
        expect(heard.seen, _shown(heard.day));

        // A widget with the time in it moves on by the minute; without one a minute with nothing in it is no news.
        heard.told = 0;
        heard.day.clockSensitive = true;
        await t.pump(TldrDay.every);
        expect(heard.told, greaterThan(0));
        heard.day.clockSensitive = false;
        await settle(t);
        heard.told = 0;
        await t.pump(TldrDay.every);
        expect(heard.told, 0);
      });
    });

    // Whatever happens in whatever order, once all is at rest there is nothing on the screen but what there is.
    for (final models in [false, true]) {
      testWidgets('two hundred things at random, ${models ? 'summed up as they come' : 'with no model'}', (t) async {
        final random = math.Random(7), sixty = _Sixty();
        sixty.phone
          ..conversations.removeRange(6, sixty.phone.conversations.length)
          ..install();
        Inbox.instance = Inbox.of([sixty.telegram..listStore = app]);
        final ids = [for (final c in sixty.phone.conversations) c['id'] as int];
        var spoken = 0;
        Future<Object?> model(String method, Map<String, Object?> args) async {
          if (method == 'status') return 'available';
          // Some answers take a while, and some never come.
          await Future<void>.delayed(Duration(milliseconds: random.nextInt(3) * 40));
          spoken++;
          if (random.nextInt(6) == 0) return null;
          return method == 'replies' ? ['Reply $spoken'] : 'Summary $spoken';
        }

        await day(t, model: models ? model : null, (heard) async {
          final does = <String, FutureOr<void> Function(int id)>{
            'says': (id) => sixty.says(id, 'Word ${random.nextInt(1000)} about the roof'),
            'answered': (id) {
              sixty.says(id, 'Our word ${random.nextInt(1000)}');
              sixty.phone.messages[id]!.first.addAll({'outgoing': true, 'state': 'sent', 'read': true});
              sixty.change(id, {'unread': false});
            },
            'receipt': (id) {
              sixty.phone.messages[id]!.first['state'] = 'delivered';
              Sms.instance.changes.add(id);
            },
            'read': (id) => sixty.reads(id),
            'draft': (id) {
              sixty.change(id, {'draft': random.nextBool() ? 'Half a word ${random.nextInt(9)}' : null});
              Sms.instance.changes.add(id);
            },
            'pin': (id) {
              sixty.change(id, {'pinned': random.nextBool()});
              Sms.instance.changes.add(random.nextBool() ? id : -1);
            },
            'photo': (id) {
              sixty.change(id, {
                'people': [
                  {'address': _Sixty.address_(id), 'name': 'Person $id', 'photo': 'content://${random.nextInt(3)}'},
                ],
              });
              Sms.instance.changes.add(id);
            },
            'edited': (id) {
              sixty.phone.messages[id]!.last['body'] = 'Edited ${random.nextInt(9)}';
              Sms.instance.changes.add(id);
            },
            'put away': (id) {
              sixty.change(id, {'archived': random.nextInt(3) == 0});
              Sms.instance.changes.add(id);
            },
            'on Telegram': (id) => unawaited(sixty.telegram.send('c${(id % 6) * 3 + 2}', 'Word ${random.nextInt(1000)}')),
            'looked at': (id) => heard.day.focusReplies(random.nextInt(4) == 0 ? null : heard.day.cards.elementAtOrNull(random.nextInt(8))),
            'summed up again': (id) {
              if (random.nextInt(4) == 0) heard.day.resummarize();
            },
            'a minute': (id) => t.pump(TldrDay.every),
          };
          final names = does.keys.toList();
          for (var step = 0; step < 200; step++) {
            final what = <String>[];
            for (var n = random.nextInt(2); n >= 0; n--) {
              final name = names[random.nextInt(names.length)];
              what.add(name);
              await does[name]!(ids[random.nextInt(ids.length)]);
              if (random.nextBool()) await t.pump(Duration(milliseconds: random.nextInt(700)));
            }
            await t.pump();
            await t.pump(TldrDay.settle);
            for (var i = 0; i < (models ? 10 : 1); i++) {
              await t.pump(SummaryPacer.maxBackgroundRest);
              await t.pump(const Duration(milliseconds: 200));
            }
            await settle(t);
            expect(heard.seen, _shown(heard.day), reason: 'step $step: ${what.join(', ')}');
          }
        });
        expect(spoken, models ? greaterThan(0) : 0);
      });
    }

    testWidgets('drafts and favourites on the screen follow a conversation of another day', (t) async {
      final old = _Sixty.address_(7);
      final phone = ListPhone([
        ListPhone.conversation(1, _Sixty.address_(1), 'See you there', name: 'Jo', minutes: 5),
        ListPhone.conversation(7, old, 'Long ago', name: 'Old Friend', minutes: 60 * 50),
      ])..install();
      phone.messages[1] = [_text(11, _Sixty.address_(1), 'See you there', DateTime.now().subtract(const Duration(minutes: 5)))];
      phone.messages[7] = [_text(71, old, 'Long ago', DateTime.now().subtract(const Duration(hours: 50)))];
      await open(t, '[["drafts",0,0,6,5],["favorites",6,0,6,5]]');
      expect(find.text('No drafts'), findsOneWidget);
      for (final id in [1, 7]) {
        final c = phone.conversations.firstWhere((c) => c['id'] == id);
        await news(t, () {
          c['draft'] = 'Half a word to $id';
          Sms.instance.changes.add(id);
        });
        expect(find.text('Half a word to $id'), findsOneWidget);
        await news(t, () {
          c['pinned'] = true;
          Sms.instance.changes.add(id);
        });
        expect(find.descendant(of: _key('widget-favorites'), matching: find.text(id == 1 ? 'Jo' : 'Old Friend')), findsOneWidget);
      }
      await t.pumpWidget(const SizedBox());
    });
  });

  group('tldr25: a window dragged with a conversation open over Home', () {
    const daily = ['brief', 'mentions', 'unread', 'dms', 'upcoming'];
    Map<String, Rect> tiles(WidgetTester t) => {for (final id in daily) id: t.getRect(_key('widget-$id'))};

    testWidgets('six steps of its edge', (t) async {
      final sixty = _Sixty();
      await home(t, sixty, size: const Size(1400, 900), dragged: true);
      AppShellState.live!.openThread(2, [Person(address: _Sixty.address_(2), name: 'Person 1')]);
      await settle(t);
      await settle(t);
      expect(_key('widget-mentions'), findsNothing, reason: 'covered');
      expect(find.byKey(const ValueKey('tldr-widget-mentions'), skipOffstage: false), findsOneWidget);
      final dragged = await _drawn(() async {
        for (var i = 1; i <= 6; i++) {
          t.view.physicalSize = Size(1400.0 + i, 900) * 2.0;
          await t.pump();
        }
      });
      _perf('tldr25', 'Six steps of the window\'s edge with a conversation open over Home: widgets built in the dashboard under it', dragged.inside, 'builds');
      _perf('tldr25', 'Six steps of the window\'s edge with a conversation open over Home: widgets built in all', dragged.built, 'builds');
      expect(dragged.inside, lessThanOrEqualTo(6 * 3), reason: 'nothing of a covered dashboard is made again but what takes the room for a notch away');

      // Uncovered, it stands as one drawn at this size from the start.
      await settle(t);
      AppShellState.live!.close();
      await settle(t);
      await settle(t);
      final stands = tiles(t);
      await t.pumpWidget(const SizedBox());
      await home(t, sixty, size: const Size(1406, 900), dragged: true);
      expect(stands, tiles(t));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the room kept for a notch is taken once, wherever it changes', (t) async {
      await open(t, '', size: const Size(1100, 900));
      double top(String key) => t.getTopLeft(find.byKey(ValueKey(key))).dy;
      EdgeInsets below() => MediaQuery.paddingOf(t.element(_key('widget-mentions')));
      expect((top('tldr-scroll'), below()), (0, EdgeInsets.zero));
      t.view.padding = const FakeViewPadding(top: 60, bottom: 40);
      await t.pump();
      expect((top('tldr-scroll'), below()), (30, const EdgeInsets.only(bottom: 20)));
      expect((t.widget<SingleChildScrollView>(_key('scroll')).padding! as EdgeInsets).bottom, 32 + 20);
      t.view.padding = const FakeViewPadding(top: 80);
      await t.pump();
      expect((top('tldr-scroll'), below()), (40, EdgeInsets.zero));
      await t.pumpWidget(const SizedBox());
    });
  });

  group('tldr26: sixty threads where five fit', () {
    final cards = find.byType(TldrCardView, skipOffstage: false);
    final tile = _key('widget-mentions');
    ScrollPosition at(WidgetTester t) => Scrollable.of(t.element(find.byType(TldrCardView).first)).position;

    Future<void> wheel(WidgetTester t, double by) async {
      t.binding.handlePointerEvent(PointerScrollEvent(position: t.getCenter(tile), scrollDelta: Offset(0, by)));
      await t.pump();
    }

    /// The threads as they are drawn, kept to be held against another run's: `LOOK|tldr26|<where>|<picture's digest>`.
    Future<void> look(WidgetTester t, String where) async {
      final path = 'build/tldr/threads-$where.png';
      (await Drawn.of(t, tile.evaluate().single)).keep(path);
      // ignore: avoid_print
      print('LOOK|tldr26|$where|${sha256.convert(File(path).readAsBytesSync())}');
    }

    testWidgets('they are built, painted and passed over', (t) async {
      final sixty = _Sixty();
      await home(t, sixty);
      _perf('tldr26', '60 threads on Home: cards in the tree', cards.evaluate().length, 'cards');
      expect(cards.evaluate().length, lessThanOrEqualTo(12), reason: 'five fit, and as many again are at the ready below them');
      await look(t, 'top');

      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      Offset row(int i) => t.getTopLeft(find.byType(TldrCardView).at(i)) + const Offset(60, 20);
      await mouse.moveTo(row(1));
      await settle(t);
      final passed = await _drawn(() async {
        await mouse.moveTo(row(2));
        await t.pump();
      });
      _perf('tldr26', 'The pointer going from one thread to the next: render objects painted', passed.painted, 'paints');
      expect(passed.painted, lessThan(300));
      await mouse.moveTo(Offset.zero);
      await settle(t);
      await mouse.removePointer();

      final stepped = await _drawn(() => wheel(t, 40));
      expect(at(t).pixels, 40);
      _perf('tldr26', 'One step of the wheel over the threads: render objects painted', stepped.painted, 'paints');
      expect(stepped.painted, lessThan(300));
      await settle(t);
      await look(t, 'after-40');
      await wheel(t, 5000);
      await settle(t);
      await look(t, 'end');
      expect(at(t).pixels, at(t).maxScrollExtent);
      at(t).jumpTo(0);
      await settle(t);

      final said = await _drawn(() async {
        sixty.says(4, 'Is the west gate open');
        await t.pump();
        await t.pump(TldrDay.settle);
        await settle(t);
      });
      _perf('tldr26', 'A message in a thread already read, 60 threads on Home: widgets built in the dashboard', said.inside, 'builds');
      _perf('tldr26', 'A message in a thread already read, 60 threads on Home: cards built', said.of('TldrCardView'), 'builds');
      _perf('tldr26', 'A message in a thread already read, 60 threads on Home: render objects painted', said.painted, 'paints');

      final opened = await _drawn(() async {
        AppShellState.live!.openThread(2, [Person(address: _Sixty.address_(2), name: 'Person 1')]);
        await settle(t);
      });
      _perf('tldr26', 'A conversation opened over Home: widgets built in the dashboard', opened.inside, 'builds');
      expect(said.of('TldrCardView'), lessThanOrEqualTo(12));
      expect(math.max(said.inside, opened.inside), lessThan(1300), reason: 'the other panels, and the threads in view');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('all sixty are there in their order, each one with its press', (t) async {
      await home(t, _Sixty());
      final order = [for (final c in _dayOf(t).cards) c.key];
      final seen = <String>[];
      void gather() {
        for (final e in cards.evaluate()) {
          final c = e.widget as TldrCardView;
          expect(order, contains(c.card.key));
          if (!seen.contains(c.card.key)) seen.add(c.card.key);
        }
      }

      gather();
      while (at(t).pixels < at(t).maxScrollExtent) {
        await wheel(t, 200);
        gather();
      }
      expect(seen, order);
      // The last one's press puts it in the brief.
      await t.tap(_key('card-${order.last}'));
      await settle(t);
      expect(_key('spotlight-${order.last}'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a message leaves them where they were scrolled to; another list begins at its top', (t) async {
      final sixty = _Sixty();
      await home(t, sixty);
      await wheel(t, 300);
      await settle(t);
      expect(at(t).pixels, 300);
      sixty.says(4, 'Is the west gate open');
      await t.pump();
      await t.pump(TldrDay.settle);
      await settle(t);
      expect(_dayOf(t).cards.first.key, 'text:4');
      expect(at(t).pixels, 300);
      sixty.says(40, 'And the east one');
      await t.pump();
      await t.pump(TldrDay.settle);
      await settle(t);
      expect(at(t).pixels, 300);
      at(t).jumpTo(0);
      await t.pump();
      expect(find.byType(TldrCardView).evaluate().map((e) => (e.widget as TldrCardView).card.key).take(2), ['text:40', 'text:4']);

      await wheel(t, 300);
      await settle(t);
      await t.tap(_key('tile-dm'));
      await settle(t);
      expect(at(t).pixels, 0);
      await wheel(t, 300);
      await settle(t);
      await t.tap(find.descendant(of: tile, matching: find.textContaining('Unread', findRichText: true)).first);
      await settle(t);
      expect(at(t).pixels, 0);
      await t.pumpWidget(const SizedBox());
    });

    /// A thread at the top is read on another device: those still unread go above it, and it is out of the window.
    Future<void> readElsewhere(WidgetTester t, _Sixty sixty, int id) async {
      sixty.reads(id);
      await t.pump();
      await t.pump(TldrDay.settle);
      await settle(t);
      expect(_dayOf(t).cards.indexWhere((c) => c.key == 'text:$id'), greaterThan(12));
    }

    testWidgets('what is chosen in a thread\'s menu is done, though it was read elsewhere and is gone from the list', (t) async {
      final sixty = _Sixty();
      await home(t, sixty);
      Snoozed.instance.start(AppState());
      Finder choice(String label) => find.byKey(ValueKey('choice-$label'));
      Future<void> choose(int id, String label) async {
        await t.tapAt(t.getCenter(_key('card-text:$id')), buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
        await settle(t);
        await readElsewhere(t, sixty, id);
        expect(find.byKey(ValueKey('tldr-card-text:$id'), skipOffstage: false), findsNothing);
        await t.tap(choice(label));
        await settle(t);
        expect(choice(label), findsNothing);
      }

      await choose(1, 'Follow up');
      await t.tap(choice('For an hour'));
      await settle(t);
      expect(Snoozed.instance.followUps.single.id, 'sms:11');
      await choose(5, 'Open thread');
      expect(tile, findsNothing, reason: 'its conversation is open over Home');
      expect(find.byType(ThreadScreen), findsOneWidget);
      Snoozed.instance.reset();
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the focus stays with a thread that goes out of the window, and goes on from there', (t) async {
      final sixty = _Sixty();
      await home(t, sixty);
      int unread() => sixty.phone.conversations.where((c) => c['unread'] == true).length;
      final before = unread();
      Future<void> focus(String key, Type within) async {
        Focus.of(t.element(find.descendant(of: _key(key), matching: find.byType(within)).first)).requestFocus();
        await settle(t);
      }

      /// The thread the keyboard is on.
      String? on() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TldrCardView>()?.card.key;

      /// The thread [key] is out of the window with the focus still on it, not back on the button that marks them all as
      /// read, and Enter is its press.
      Future<void> stays(String key) async {
        expect(_key('card-$key'), findsNothing);
        expect(on(), key);
        expect(_key('spotlight-$key'), findsNothing);
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await settle(t);
        expect(_key('spotlight-$key'), findsOneWidget);
        expect(on(), key);
      }

      await focus('mark-all', RichText);
      expect(cards.evaluate().length, lessThanOrEqualTo(12));
      await focus('card-text:1', Row);
      expect(on(), 'text:1');
      // On to the brief, which takes its button away as it goes on to the next thread.
      await focus('open', RichText);
      expect(on(), isNull);
      await readElsewhere(t, sixty, 1);
      await stays('text:1');

      await focus('card-text:5', Row);
      await wheel(t, 1500);
      await settle(t);
      await stays('text:5');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(t);
      expect(on(), 'net:telegram:c8');
      expect(unread(), before - 1);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the tick is drawn in for a thread read at the top, and not for one scrolled back to', (t) async {
      final sixty = _Sixty(missed: false);
      await home(t, sixty);
      // The mark comes in from nothing (ControlEffect.markRead): how much of it shows in this frame.
      double tick(String key) {
        final clips = find.descendant(of: _key('card-$key'), matching: find.byType(ClipRect), skipOffstage: false);
        final widths = [
          for (final e in clips.evaluate())
            if (e.renderObject case final RenderClipRect r when r.clipper != null) r.clipper!.getClip(r.size).width / r.size.width,
        ];
        return widths.isEmpty ? 1 : widths.reduce(math.min);
      }

      final order = [for (final c in _dayOf(t).cards) c.key];
      expect([for (final k in order.take(2)) tick(k)], [1, 1], reason: 'at rest');
      final top = find.byType(TldrCardView).first;
      final first = (t.widget(top) as TldrCardView).card.key;
      expect(first, order.first);

      // Away and back.
      await wheel(t, 1500);
      await settle(t);
      at(t).jumpTo(0);
      await t.pump();
      expect(tick(order.first), 1, reason: 'it was read before');
      await settle(t);

      // Someone writes, and it is read: the tick comes in at the top.
      sixty.says(4, 'Is the west gate open');
      await t.pump();
      await t.pump(TldrDay.settle);
      await settle(t);
      expect(_key('mark-text:4'), findsWidgets);
      sixty.reads(4);
      await t.pump();
      await t.pump(TldrDay.settle);
      var least = 1.0;
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 16));
        if (_key('mark-text:4').evaluate().isEmpty) least = math.min(least, tick('text:4'));
      }
      // ignore: avoid_print
      print('LOOK|tldr26|tick of a thread just read, least shown|${least < 1}');
      await settle(t);
      expect(tick('text:4'), 1);
      await wheel(t, 1500);
      await settle(t);
      at(t).jumpTo(0);
      await t.pump();
      expect(tick('text:4'), 1, reason: 'it has been drawn in once');
      await t.pumpWidget(const SizedBox());
    });
  });
}
