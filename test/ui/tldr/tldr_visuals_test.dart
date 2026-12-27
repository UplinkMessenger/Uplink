// The TL;DR page's picture widgets, such as the seating chart, link echoes and call rewind
// (lib/tldr/visual_insights.dart). They show only what was really said or sent, and looking at one marks nothing read.
// The rewind tests do not run on Linux.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart' show GlacierPressable;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart' show Lucide;
import 'package:ghost_messaging/files/files_model.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/tldr/dashboard.dart';
import 'package:ghost_messaging/tldr/visual_insights.dart';
import 'package:ghost_messaging/topics/followed_topics.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart' show MembersDrawer;
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxChatScreen;
import 'package:ghost_messaging/ui/calls/recording_float.dart' show RecordingPlaybackDrawer;
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/scribe.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/drawn_ink.dart';
import '../../support/list_harness.dart';
import '../../support/spotify_stand_ins.dart' show FakeHub, FakeRoute;
import '../../support/space_store.dart';

class _Linked extends FakeNetwork {
  _Linked(String name, List<InboxMessage> messages)
    : super(name.toLowerCase(), name, [InboxChat(network: name.toLowerCase(), id: 'dm', title: 'Jo', date: messages.last.date)], {'dm': messages});
  @override
  String? topicAccountFor(String chat, String message) => 'account';
}

Finder _plotLine(String text) => find.descendant(of: find.byType(MembersDrawer), matching: find.textContaining(text));

// Keep message timestamps and the recording start on the same millisecond
// boundaries as messages restored from a hangout.
Future<({Recording recording, File transcript, HangoutMessage share})> _savedCall(VoiceChannel room, DateTime at, Map<int, List<String>> files) async {
  final folder = Directory.systemTemp.createTempSync('tldr-moments');
  final previous = CallRecorder.folderForTest;
  CallRecorder.folderForTest = folder;
  final start = at.millisecondsSinceEpoch;
  final recording = Recording(
    id: 'test-moments',
    path: '${folder.path}/voice.mp4',
    seed: room.seed,
    space: room.name,
    at: DateTime.fromMillisecondsSinceEpoch(start),
    seconds: 180,
    people: ['Jo'],
  );
  addTearDown(() {
    if (CallRecorder.instance.kept.contains(recording)) CallRecorder.instance.delete(recording);
    CallRecorder.folderForTest = previous;
    folder.deleteSync(recursive: true);
  });
  HangoutMessage share(int second, List<String> names) {
    final stamp = start + second * 1000;
    return HangoutMessage(
      id: 'post-$second',
      from: 'jo',
      name: 'Jo',
      text: 'Shared the venue map',
      at: stamp,
      files: [
        for (final (index, name) in names.indexed)
          SpaceFile(
            id: '${(second + 500) * 10 + index}'.padLeft(32, '0'),
            name: name,
            size: 20,
            mime: 'application/pdf',
            sha: '',
            key: Uint8List(32),
            prefix: Uint8List(8),
            by: 'jo',
            byName: 'Jo',
            at: stamp,
          ),
      ],
    );
  }

  final messages = [for (final entry in files.entries) share(entry.key, entry.value)];
  final store = MemoryHangoutStore()..keepMessages(room.chatRoom, messages);
  Voice.instance.own = [room];
  final chat = HangoutRoom(channel: room, route: FakeRoute(FakeHub(), 'me'), name: 'Me', store: store);
  Voice.instance.putHangout(chat);
  await chat.debugHear(const []);
  File(recording.path).createSync();
  CallRecorder.instance.keep(recording);
  return (recording: recording, transcript: File('${folder.path}/voice.transcript.json'), share: chat.messages.first);
}

const _savedSpeech = SaidLine(who: 'Jo', text: 'Use the east entrance', start: Duration(seconds: 59), end: Duration(seconds: 64));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();
  DateTime ago(int minutes) => now.subtract(Duration(minutes: minutes));
  TldrEvent event(String id, int minutes, {String? text, String? reply, String? thread, bool ping = false, VoiceChannel? space}) =>
      TldrEvent((who: 'Jo', text: text ?? id, at: ago(minutes), mine: false), id: id, replyTo: reply, thread: thread, tagged: ping, space: space);
  TldrCard card(String key, List<TldrEvent> events) => TldrCard(
    key: key,
    kind: TldrKind.dm,
    title: 'Jo',
    events: events,
    lines: events.map((e) => e.line).toList(),
    count: events.length,
    last: now,
    opens: key,
  );
  List<DashboardMessage> timeline(List<TldrCard> cards, [TldrOptions options = const TldrOptions()]) => DashboardFilter(options, now).timeline(cards);

  test('mention depth and adjacent lines stay inside one space, deduplicating overlapping context', () {
    final a = VoiceChannel.make('A'), b = VoiceChannel.make('B');
    final runs = mentionRuns(
      timeline([
        card('circle', [
          event('0', 6, space: a),
          event('1', 5, ping: true, space: a),
          event('2', 4, ping: true, space: a),
          event('3', 3, space: b),
          event('4', 2, space: a),
        ]),
      ]),
    );
    expect(runs.map((r) => r.index), [1, 2]);
    expect(aroundMentions(runs, 0).map((m) => m.event.id), ['2', '1']);
    expect(aroundMentions(runs, 2).map((m) => m.event.id), ['4', '2', '1', '0']);
  });
  test('exact URL matches span distinct visible chats, ignore duplicate pastes, keep query strings separate', () {
    const link = 'https://example.org/t?show=M';
    final cards = [
      card('one', [event('a', 4, text: '($link) $link'), event('b', 2, text: link)]),
      card('two', [event('a', 5, text: '${link}2')]),
      card('three', [event('c', 1, text: 'See $link.')]),
    ];
    final echoes = repeatedLinks(timeline(cards));
    expect(echoes.single.name, link);
    expect(echoes.single.items, hasLength(3));
    expect(repeatedLinks(timeline(cards, const TldrOptions(sources: {'one', 'two'}))), isEmpty);
  });
  test('only explicit cross-network links create a handoff', () {
    final items = timeline([
      card('one', [event('a', 2)]),
      card('two', [event('a', 1)]),
    ]);
    expect(linkedRuns(items, (_) => null, (c) => c.key), isEmpty);
    expect(linkedRuns(items, (_) => 'friend', (_) => 'same'), isEmpty);
    expect(linkedRuns(items, (_) => 'friend', (c) => c.key).single.items, items);
  });
  test('reply trees keep provider IDs local, prefer explicit parents and ignore cycles and missing roots', () {
    final trees = replyTrees(
      timeline([
        card('one', [event('a', 5), event('b', 4, thread: 'a'), event('c', 3, reply: 'b', thread: 'a', ping: true), event('d', 1, reply: 'a')]),
        card('two', [event('e', 2, reply: 'a'), event('x', 3, reply: 'y'), event('y', 3, reply: 'x')]),
      ]),
    );
    expect(trees.single.root.event.id, 'a');
    expect(trees.single.branches.first.map((m) => m.event.id), ['c', 'b']);
    expect(trees.single.branches.last.single.event.id, 'd');
  });
  test('tides count one occurrence per message in the selected window with a shared scale', () {
    final items = timeline([
      card('one', [event('a', 60, text: '#roof'), event('b', 59, text: '#roof #roof'), event('c', 0, text: '#roof')]),
      card('two', [event('a', 30, text: '#roof'), event('b', -1, text: '#roof')]),
    ]);
    final buckets = topicTides(items, now, 1).single.buckets;
    expect(buckets, hasLength(24));
    expect(buckets.first.single.event.id, 'b');
    expect(buckets.last.single.event.id, 'c');
    expect(buckets.expand((b) => b), hasLength(3));
  });
  test('a file in a pause has no invented speaker', () {
    const line = SaidLine(who: 'Jo', text: 'here', start: Duration(seconds: 8), end: Duration(seconds: 10));
    expect(speakingAt([line], line.start), line);
    expect(speakingAt([line], line.end), isNull);
  });

  late AppState app;
  late _Linked signal, telegram;
  final room = VoiceChannel(seed: 'ae' * 32, name: 'Studio', kind: SpaceKind.voice);
  const link = 'https://example.org/roof';
  setUp(() {
    Net.instance.id = 'me';
    app = AppState()..setFlag('summaries', false);
    ListPhone([]).install();
    ChatLinks.reset(app);
    signal = _Linked('Signal', [
      InboxMessage(id: 'old', text: 'Doors at 6 #roof $link', date: ago(10), mine: true),
      InboxMessage(id: 'ask', text: '@you Can I park here?', date: ago(8), mine: false, mentioned: true, replyTo: 'old'),
      InboxMessage(id: 'latest', text: 'Coming from the east', date: ago(6), mine: false, replyTo: 'old'),
    ])..listStore = app;
    telegram = _Linked('Telegram', [InboxMessage(id: 'new', text: 'Doors at 8 #roof $link', date: ago(3), mine: false)])..listStore = app;
    Inbox.instance = Inbox.of([signal, telegram]);
    Voice.instance.testApp = app;
  });
  tearDown(() {
    Voice.instance.putLook(room.room, []);
    Voice.instance.own = [];
    Voice.instance.clearHangouts();
    Voice.instance.testApp = null;
    Inbox.instance = null;
    Net.instance.id = null;
    ChatLinks.reset();
  });
  Finder key(String s) => find.byKey(ValueKey('tldr-$s'));
  Future<void> open(WidgetTester t, String layout, {double width = 1024}) async {
    app.set(TldrLayout.preference, layout);
    await pumpScreen(t, await loadSheet(t), const TldrDashboard(), app, size: Size(width, 1210), platform: 'desktop');
    await settle(t);
    await settle(t);
  }

  Future<void> tapPlot(WidgetTester t, String control) async {
    await t.tap(key(control));
    await settle(t);
  }

  void expectPreview(WidgetTester t, String plot, int selected, String text) {
    final mark = t.widget<GlacierPressable>(key('$plot-mark-$selected'));
    final footer = t.widget<GlacierPressable>(key('$plot-open'));
    expect(mark.toggled, isTrue);
    expect(mark.semanticLabel, contains(text));
    expect(footer.semanticLabel, contains(text));
    expect(find.descendant(of: key('$plot-open'), matching: find.textContaining(text)), findsOneWidget);
  }

  testWidgets('RTL handoffs page by exchange, share a boundary stop and reset when the person is unlinked', (t) async {
    // Seven exchanges. The last has two messages but only the newer one should represent it.
    InboxMessage stop(int i) => InboxMessage(id: 's$i', text: 'Stop $i', date: ago(i + 2), mine: false);
    signal = _Linked('Signal', [stop(6), stop(4), stop(2), stop(0), InboxMessage(id: 'end', text: 'Arrived', date: ago(1), mine: false)])
      ..listStore = app;
    telegram = _Linked('Telegram', [stop(5), stop(3), stop(1)])..listStore = app;
    Inbox.instance = Inbox.of([signal, telegram]);
    app.set(TldrLayout.preference, '[["handoffs",0,0,12,5]]');
    await pumpScreen(
      t,
      await loadSheet(t),
      const TldrDashboard(),
      app,
      size: const Size(820, 960),
      platform: 'desktop',
      direction: TextDirection.rtl,
    );
    await settle(t);
    expect(key('handoffs-open'), findsNothing);
    expect(find.textContaining('Link DMs from different apps'), findsOneWidget);
    ChatLinks.instance.link('signal:dm', 'telegram:dm');
    await settle(t);
    expectPreview(t, 'handoffs', 4, 'Arrived');
    expect(t.widget<IconTap>(key('handoffs-prev')).icon, Lucide.chevronRight);
    expect(t.widget<IconTap>(key('handoffs-next')).icon, Lucide.chevronLeft);
    await tapPlot(t, 'handoffs-mark-0');
    expectPreview(t, 'handoffs', 0, 'Stop 4');
    await tapPlot(t, 'handoffs-prev');
    expect(find.textContaining('2 / 2'), findsOneWidget);
    expectPreview(t, 'handoffs', 2, 'Stop 4');
    expect(key('handoffs-mark-3'), findsNothing);
    await tapPlot(t, 'handoffs-mark-0');
    expectPreview(t, 'handoffs', 0, 'Stop 6');
    await tapPlot(t, 'handoffs-next');
    expectPreview(t, 'handoffs', 4, 'Arrived');
    await tapPlot(t, 'handoffs-next');
    ChatLinks.instance.unlink('telegram:dm');
    await settle(t);
    expect(key('handoffs-open'), findsNothing);
    expect(key('handoffs-next'), findsNothing);
    ChatLinks.instance.link('signal:dm', 'telegram:dm');
    await settle(t);
    expectPreview(t, 'handoffs', 4, 'Arrived');
    expect(signal.read, isEmpty);
    expect(telegram.read, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('buried mentions rank by depth and only the selected footer opens its provider message', (t) async {
    signal = _Linked('Signal', [
      for (var i = 6; i >= 1; i--) InboxMessage(id: 'p$i', text: 'Ping $i', date: ago(i + 1), mine: false, mentioned: true),
      InboxMessage(id: 'tail', text: 'Afterwards', date: ago(1), mine: false),
    ])..listStore = app;
    Inbox.instance = Inbox.of([signal, telegram]);
    await open(t, '[["buriedMentions",0,0,12,5]]');
    expectPreview(t, 'buriedMentions', 0, 'Ping 6');
    expect(find.textContaining('6 messages · Jo'), findsOneWidget);
    final gesture = await t.startGesture(t.getCenter(key('buriedMentions-mark-1')));
    await t.pump(const Duration(milliseconds: 150));
    await gesture.cancel();
    await settle(t);
    expectPreview(t, 'buriedMentions', 0, 'Ping 6');
    await tapPlot(t, 'buriedMentions-mark-1');
    expectPreview(t, 'buriedMentions', 1, 'Ping 5');
    expect(t.widget<GlacierPressable>(key('buriedMentions-mark-0')).toggled, isFalse);
    await tapPlot(t, 'buriedMentions-next');
    expectPreview(t, 'buriedMentions', 0, 'Ping 1');
    expect(find.textContaining('1 message · Jo'), findsOneWidget);
    expect(key('buriedMentions-mark-1'), findsNothing);
    expect(find.byType(InboxChatScreen), findsNothing);
    expect(signal.read, isEmpty);
    await tapPlot(t, 'buriedMentions-open');
    final page = t.widget<InboxChatScreen>(find.byType(InboxChatScreen));
    expect(page.network, same(signal));
    expect(page.chatId, 'dm');
    expect(page.showMessage, 'p1');
    expect(telegram.read, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('link echoes keep query variants on different pages and preview one stop per chat', (t) async {
    signal = _Linked('Signal', [
      InboxMessage(id: 'a', text: 'North $link?hall=A', date: ago(8), mine: false),
      InboxMessage(id: 'b', text: 'South $link?hall=B', date: ago(7), mine: false),
    ])..listStore = app;
    telegram = _Linked('Telegram', [
      InboxMessage(id: 'c', text: 'Entrance $link?hall=B', date: ago(5), mine: false),
      InboxMessage(id: 'd', text: 'Meeting ($link?hall=A).', date: ago(3), mine: false),
      InboxMessage(id: 'e', text: 'Repeat $link?hall=A', date: ago(1), mine: false),
    ])..listStore = app;
    Inbox.instance = Inbox.of([signal, telegram]);
    await open(t, '[["linkEchoes",0,0,12,5]]');
    expect(find.text('$link?hall=A'), findsOneWidget);
    expectPreview(t, 'linkEchoes', 0, 'North');
    expect(key('linkEchoes-mark-2'), findsNothing);
    await tapPlot(t, 'linkEchoes-mark-1');
    expectPreview(t, 'linkEchoes', 1, 'Meeting');
    await tapPlot(t, 'linkEchoes-next');
    expect(find.text('$link?hall=B'), findsOneWidget);
    expectPreview(t, 'linkEchoes', 0, 'South');
    await tapPlot(t, 'linkEchoes-mark-1');
    expectPreview(t, 'linkEchoes', 1, 'Entrance');
    expect(signal.read, isEmpty);
    expect(telegram.read, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('reply branches prefer a mention and show only its ancestors, descendants and root', (t) async {
    signal = _Linked('Signal', [
      InboxMessage(id: 'a', text: 'Choose a station', date: ago(8), mine: false),
      InboxMessage(id: 'b', text: 'Central', date: ago(7), mine: false, replyTo: 'a'),
      InboxMessage(id: 'c', text: 'Which exit?', date: ago(6), mine: false, replyTo: 'b', mentioned: true),
      InboxMessage(id: 'd', text: 'East stairs', date: ago(5), mine: false, replyTo: 'c'),
      InboxMessage(id: 'e', text: 'Airport', date: ago(2), mine: false, replyTo: 'a'),
    ])..listStore = app;
    Inbox.instance = Inbox.of([signal]);
    await open(t, '[["replyBranches",0,0,12,5]]');
    expectPreview(t, 'replyBranches', 0, 'Which exit?');
    expect(find.text('Jo · 3 messages'), findsOneWidget);
    await tapPlot(t, 'replyBranches-mark-1');
    expectPreview(t, 'replyBranches', 1, 'Airport');
    await tapPlot(t, 'replyBranches-mark-0');
    await tapPlot(t, 'replyBranches-open');
    for (final line in ['East stairs', 'Which exit?', 'Central', 'Choose a station']) {
      expect(_plotLine(line), findsOneWidget);
    }
    expect(_plotLine('Airport'), findsNothing);
    expect(signal.read, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('context zoom deduplicates overlapping windows and keeps other chats out of the drawer', (t) async {
    signal = _Linked('Signal', [
      for (var i = 0; i <= 7; i++) InboxMessage(id: 'line$i', text: 'Line $i', date: ago(9 - i), mine: false, mentioned: i == 3 || i == 4),
    ])..listStore = app;
    Inbox.instance = Inbox.of([signal, telegram]);
    await open(t, '[["contextZoom",0,0,12,5]]');
    expectPreview(t, 'contextZoom', 1, '± 1 · 4 messages');
    await tapPlot(t, 'contextZoom-mark-0');
    expectPreview(t, 'contextZoom', 0, 'Mentions');
    await tapPlot(t, 'contextZoom-mark-2');
    expectPreview(t, 'contextZoom', 2, '± 2 · 6 messages');
    await tapPlot(t, 'contextZoom-open');
    for (var i = 1; i <= 6; i++) {
      expect(_plotLine('Line $i'), findsOneWidget);
    }
    expect(_plotLine('Line 0'), findsNothing);
    expect(_plotLine('Line 7'), findsNothing);
    expect(_plotLine('Doors at 8'), findsNothing);
    expect(t.getTopLeft(_plotLine('Line 6')).dy, lessThan(t.getTopLeft(_plotLine('Line 1')).dy));
    expect(signal.read, isEmpty);
    expect(telegram.read, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('topic tides distinguish an empty interval from the peak across two chats with the same title', (t) async {
    signal = _Linked('Signal', [
      InboxMessage(id: 'a', text: 'North #roof #roof', date: ago(4), mine: false),
      InboxMessage(id: 'b', text: 'Unrelated', date: ago(3), mine: false),
    ])..listStore = app;
    telegram = _Linked('Telegram', [InboxMessage(id: 'c', text: 'East #roof', date: ago(2), mine: false)])..listStore = app;
    Inbox.instance = Inbox.of([signal, telegram]);
    await open(t, '[["topicTides",0,0,12,5]]', width: 360);
    expectPreview(t, 'topicTides', 5, '2 messages');
    expect(find.text('2 / 2 · Jo'), findsOneWidget);
    await tapPlot(t, 'topicTides-mark-0');
    expectPreview(t, 'topicTides', 0, '0 messages');
    await tapPlot(t, 'topicTides-open');
    expect(_plotLine('All caught up'), findsOneWidget);
    expect(_plotLine('North'), findsNothing);
    await t.tap(find.byKey(const ValueKey('members-close')));
    await settle(t);
    await tapPlot(t, 'topicTides-mark-5');
    await tapPlot(t, 'topicTides-open');
    expect(_plotLine('North #roof #roof'), findsOneWidget);
    expect(_plotLine('East #roof'), findsOneWidget);
    expect(_plotLine('Unrelated'), findsNothing);
    expect(signal.read, isEmpty);
    expect(telegram.read, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('one chat alone cannot create shared link or topic plots and missing parents stay hidden', (t) async {
    signal = _Linked('Signal', [
      InboxMessage(id: 'a', text: 'South #roof $link', date: ago(3), mine: false),
      InboxMessage(id: 'b', text: 'North #roof $link', date: ago(2), mine: false, replyTo: 'missing'),
      InboxMessage(id: 'c', text: 'My own mention', date: ago(1), mine: true, mentioned: true),
    ])..listStore = app;
    Inbox.instance = Inbox.of([signal]);
    const plots = ['linkEchoes', 'topicTides', 'replyBranches', 'buriedMentions', 'contextZoom'];
    await open(
      t,
      jsonEncode([
        for (final (i, plot) in plots.indexed) [plot, (i % 2) * 6, i ~/ 2 * 5, 6, 5],
      ]),
    );
    expect(find.text('No links shared across chats'), findsOneWidget);
    expect(find.text('No shared topics in this time range'), findsOneWidget);
    expect(find.text('No linked replies in these chats'), findsOneWidget);
    expect(find.text('No mentions'), findsNWidgets(2));
    for (final plot in plots) {
      expect(key('$plot-open'), findsNothing);
    }
    expect(signal.read, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the seating chart follows a screen share, pages through rooms and recovers when the last page closes', (t) async {
    final voice = Voice.instance;
    await open(t, '[["seatingChart",0,0,12,5]]', width: 390);
    expect(find.text('No active rooms'), findsOneWidget);
    expect(key('seatingChart-open'), findsNothing);

    final crowd = VoiceChannel(seed: 'ba' * 32, name: 'Hall', kind: SpaceKind.voice);
    final pair = VoiceChannel(seed: 'bb' * 32, name: 'Booth', kind: SpaceKind.voice);
    final solo = VoiceChannel(seed: 'bc' * 32, name: 'Desk', kind: SpaceKind.voice);
    voice.own = [crowd, room, pair, solo];
    addTearDown(() {
      for (final channel in [crowd, pair, solo]) {
        voice.putLook(channel.room, []);
      }
    });
    final studio = HangoutRoom(channel: room, route: FakeRoute(FakeHub(), 'me'), name: 'Me');
    studio.present['host'] = const HangoutPerson('host', screen: true);
    voice.putHangout(studio);
    voice.putLook(crowd.room, [for (var i = 0; i < 21; i++) 'guest-$i']);
    voice.putLook(room.room, ['host']);
    voice.putLook(pair.room, ['a', 'b']);
    voice.putLook(solo.room, ['me']);
    await settle(t);
    expect(find.text('Studio · 1 · Screen sharing'), findsOneWidget);
    expect(find.text('Join'), findsOneWidget);
    expect(key('seatingChart-mark-2'), findsOneWidget);
    await t.tap(key('seatingChart-mark-0'));
    await settle(t);
    expect(find.text('Hall · 21'), findsOneWidget);
    expect(voice.session, isNull);
    await t.tap(key('seatingChart-next'));
    await settle(t);
    expect(find.text('Desk · 1'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
    expect(key('seatingChart-mark-1'), findsNothing);
    voice.putLook(solo.room, []);
    await settle(t);
    expect(key('seatingChart-next'), findsNothing);
    expect(find.text('Studio · 1 · Screen sharing'), findsOneWidget);
    studio.present['host'] = const HangoutPerson('host', camera: true);
    voice.putLook(room.room, ['host', 'visitor']);
    await settle(t);
    expect(find.textContaining('Screen sharing'), findsNothing);
    await t.tap(key('seatingChart-mark-1'));
    await settle(t);
    expect(find.text('Studio · 2'), findsOneWidget);
    expect(voice.session, isNull);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Review opens the confirmed change without reading or sending, and undo removes the dashboard action', (t) async {
    final topics = FollowedTopics(app);
    final before = TopicSource.linked(signal, 'dm', signal.messagesOf('dm').first)!.ref;
    final after = TopicSource.linked(telegram, 'dm', telegram.messagesOf('dm').single)!.ref;
    expect(await topics.attach('Venue', before), isTrue);
    expect(await topics.attach('Venue', after), isTrue);
    expect(await topics.confirm('Venue', before, after), isTrue);
    await open(t, '[["planChanges",0,0,12,5]]');
    expect(find.text('Review'), findsOneWidget);
    expect(find.textContaining('Earlier DM · '), findsOneWidget);
    await t.tap(key('planChanges-open'));
    await settle(t);
    final undo = find.text('Undo confirmation');
    expect(undo, findsOneWidget);
    expect(find.text('Draft update'), findsOneWidget);
    final nav = Navigator.of(t.element(undo));
    await t.ensureVisible(undo);
    await t.tap(undo);
    await settle(t);
    expect(topics.named('Venue')!.change, isNull);
    nav.pop();
    await settle(t);
    expect(find.text('No confirmed changes in followed topics'), findsOneWidget);
    expect(key('planChanges-open'), findsNothing);
    expect([...signal.sent, ...telegram.sent], isEmpty);
    expect([...signal.read, ...telegram.read], isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a confirmed change from SMS to a linked chat can be reviewed without reading the thread or drafting an SMS', (t) async {
    const address = '+15550188';
    final phone = ListPhone([ListPhone.conversation(88, address, 'See you there', name: 'Ava', minutes: 8, unread: true)])..install();
    phone.messages[88] = [
      {
        'id': 12,
        'kind': 'sms',
        'address': address,
        'body': 'See you there',
        'date': ago(8).millisecondsSinceEpoch,
        'outgoing': false,
        'read': false,
        'state': 'received',
      },
      {
        'id': 11,
        'kind': 'sms',
        'address': address,
        'body': 'Doors at six',
        'date': ago(12).millisecondsSinceEpoch,
        'outgoing': true,
        'read': true,
        'state': 'sent',
      },
    ];
    final earlier = (await FollowedTopics.readText(88, 'sms:11'))!;
    final later = TopicSource.linked(telegram, 'dm', telegram.messagesOf('dm').single)!;
    final topics = FollowedTopics(app);
    expect(await topics.attach('Opening time', earlier.ref), isTrue);
    expect(await topics.attach('Opening time', later.ref), isTrue);
    expect(await topics.confirm('Opening time', earlier.ref, later.ref), isTrue);
    await open(t, '[["planChanges",0,0,12,5]]');
    expect(earlier.via, 'Text message');
    expectPreview(t, 'planChanges', 0, earlier.destination);
    expect(find.textContaining('Earlier · '), findsOneWidget);
    await tapPlot(t, 'planChanges-open');
    expect(find.text('Undo confirmation'), findsOneWidget);
    expect(find.text('Draft update'), findsNothing);
    expect(phone.conversations.single['unread'], isTrue);
    expect(phone.asked, isNot(contains('markRead 88')));
    expect(telegram.read, isEmpty);
    expect(telegram.sent, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an incoming correction uses its original source and disappears if that version is edited', (t) async {
    final topics = FollowedTopics(app);
    final before = TopicSource.linked(signal, 'dm', signal.messagesOf('dm').last)!.ref;
    final messages = telegram.messagesOf('dm');
    final original = messages.single;
    final after = TopicSource.linked(telegram, 'dm', original)!.ref;
    expect(await topics.attach('Route', before), isTrue);
    expect(await topics.attach('Route', after), isTrue);
    expect(await topics.confirm('Route', before, after), isTrue);
    await open(t, '[["planChanges",0,0,12,5]]');
    expect(find.text('Jo · Signal'), findsOneWidget);
    expect(find.textContaining('Earlier · '), findsOneWidget);
    expect(find.textContaining('Earlier DM'), findsNothing);
    final change = topics.named('Route')!.change;

    // Re-resolve the same message ID after its words changed.
    messages[0] = InboxMessage(id: original.id, text: 'The entrance has moved', date: original.date, mine: false);
    topics.suggestions('Route', !topics.named('Route')!.suggest);
    await t.pump();
    expect(key('planChanges-open'), findsNothing);
    await settle(t);
    expect(find.text('No confirmed changes in followed topics'), findsOneWidget);
    expect(topics.named('Route')!.change, change);
    expect(telegram.read, isEmpty);

    messages[0] = original;
    topics.suggestions('Route', !topics.named('Route')!.suggest);
    await settle(t);
    expect(key('planChanges-open'), findsOneWidget);
    // A press can land after the change is undone but before the next frame.
    topics.undoChange('Route');
    await t.tap(key('planChanges-open'));
    await settle(t);
    expect(find.text('Undo confirmation'), findsNothing);
    expect(find.text('No confirmed changes in followed topics'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  if (CallRecorder.supported) {
    testWidgets('rewind keeps files inside the call, previews silence and opens the selected playback offset', (t) async {
      final saved = await _savedCall(room, ago(5), {
        -1: ['before.pdf'],
        0: ['opening.pdf'],
        59: ['map.pdf', 'parking.pdf'],
        64: ['closing.pdf'],
        180: ['after.pdf'],
      });
      saved.transcript.writeAsStringSync(jsonEncode(const Transcript(lines: [_savedSpeech])));
      const channel = MethodChannel('ghost/scribe');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        throw PlatformException(code: 'fixture', message: 'Missing voice track');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await open(t, '[["callRewind",0,0,12,5]]');
      await filmShown(t, key('callRewind-mark-0'));
      expect(key('callRewind-mark-2'), findsOneWidget);
      expect(key('callRewind-mark-3'), findsNothing);
      expect(key('callRewind-next'), findsNothing);
      expect(find.text('0:00 · opening.pdf'), findsOneWidget);
      expect(find.text('No speech at this point'), findsOneWidget);
      await t.tap(key('callRewind-mark-2'));
      await settle(t);
      expect(find.text('1:04 · closing.pdf'), findsOneWidget);
      expect(find.text('No speech at this point'), findsOneWidget);
      await t.tap(key('callRewind-mark-1'));
      await settle(t);
      expect(find.text('0:59 · map.pdf +1'), findsOneWidget);
      expect(find.text('Jo: Use the east entrance'), findsOneWidget);
      expect(calls, isEmpty);
      await t.tap(key('callRewind-open'));
      await settle(t);
      final drawer = t.widget<RecordingPlaybackDrawer>(find.byType(RecordingPlaybackDrawer));
      expect(drawer.recording.id, saved.recording.id);
      expect(drawer.start, const Duration(seconds: 59));
      expect(calls.single.method, 'decode');
      expect((calls.single.arguments as Map)['path'], saved.recording.path);
      expect(find.textContaining('Missing voice track'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('recording-collapse')));
      await settle(t);
      expect(find.byType(RecordingPlaybackDrawer), findsNothing);
      expect(find.text('0:59 · map.pdf +1'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('rewind drops stale previews while reloading, on sign-out and when a saved recording is deleted', (t) async {
      final saved = await _savedCall(room, ago(5), {
        60: ['gate.pdf'],
      });
      const empty = 'No saved transcripts with shared files';
      final net = Net.instance;
      final recent = net.recent.toList();
      addTearDown(() {
        net.recent
          ..clear()
          ..addAll(recent);
      });
      saved.transcript.writeAsStringSync('{broken');
      await open(t, '[["callRewind",0,0,12,5]]');
      await t.runAsync(() async {
        expect(await CallScribe.instance.readSaved(saved.recording), isNull);
      });
      await settle(t);
      expect(find.text(empty), findsOneWidget);
      expect(key('callRewind-open'), findsNothing);

      void replace(Transcript transcript) {
        CallScribe.instance.forget(saved.recording);
        saved.transcript.writeAsStringSync(jsonEncode(transcript));
      }

      replace(const Transcript(lines: [_savedSpeech]));
      await filmShown(t, key('callRewind-open'));
      expect(find.text('Jo: Use the east entrance'), findsOneWidget);

      replace(const Transcript(lines: []));
      await t.pump();
      expect(key('callRewind-open'), findsNothing);
      expect(find.textContaining('east entrance'), findsNothing);
      await t.runAsync(() async {
        expect((await CallScribe.instance.readSaved(saved.recording))!.lines, isEmpty);
      });
      await settle(t);
      expect(find.text(empty), findsOneWidget);

      replace(const Transcript(lines: [_savedSpeech]));
      await filmShown(t, key('callRewind-open'));
      net.id = null;
      net.noted('Signed out');
      await settle(t);
      expect(find.text(empty), findsOneWidget);
      expect(key('callRewind-open'), findsNothing);
      net.id = 'me';
      net.noted('Signed back in');
      await filmShown(t, key('callRewind-open'));
      expect(find.text('Jo: Use the east entrance'), findsOneWidget);

      CallRecorder.instance.delete(saved.recording);
      await t.tap(key('callRewind-open'));
      await settle(t);
      expect(find.byType(RecordingPlaybackDrawer), findsNothing);
      expect(find.text(empty), findsOneWidget);
      expect(key('callRewind-open'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a saved correction in a visible space disappears when the transcript is forgotten', (t) async {
      final saved = await _savedCall(room, ago(5), {
        5: ['map.pdf'],
      });
      saved.transcript.writeAsStringSync(jsonEncode(const Transcript(lines: [_savedSpeech])));
      final topics = FollowedTopics(app);
      final before = TopicSource.inSpace(room, saved.share)!.ref;
      final after = TopicSource.moment(saved.recording, _savedSpeech)!.ref;
      expect(await topics.attach('Entrance', before), isTrue);
      expect(await topics.attach('Entrance', after), isTrue);
      expect(await topics.confirm('Entrance', before, after), isTrue);
      await open(t, '[["planChanges",0,0,12,5]]');
      expect(key('planChanges-open'), findsOneWidget);
      expect(find.text('Studio · Uplink'), findsOneWidget);
      expect(find.textContaining('Earlier · '), findsOneWidget);
      CallScribe.instance.forget(saved.recording);
      await settle(t);
      expect(await topics.resolve(after), isNull);
      expect(key('planChanges-open'), findsNothing);
      expect(find.text('No confirmed changes in followed topics'), findsOneWidget);
      expect(topics.named('Entrance')!.change, isNotNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the six message plots preview real lines without marking chats read and keep narrow layouts usable', (t) async {
    ChatLinks.instance.link('signal:dm', 'telegram:dm');
    final ids = ['handoffs', 'buriedMentions', 'linkEchoes', 'replyBranches', 'contextZoom', 'topicTides'];
    await open(
      t,
      jsonEncode([
        for (final (i, id) in ids.indexed) [id, (i % 2) * 6, i ~/ 2 * 5, 6, 5],
      ]),
    );
    for (final id in ids) {
      final first = key('$id-mark-0');
      expect(first, findsOneWidget, reason: id);
      await t.ensureVisible(first);
      await t.tap(first);
      await settle(t);
      expect(t.takeException(), isNull);
    }
    expect(find.textContaining('Signal · '), findsWidgets);
    await t.tap(key('contextZoom-mark-2'));
    await settle(t);
    expect(find.textContaining('± 2'), findsOneWidget);
    (await Drawn.of(t, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/visuals.png');
    expect(signal.read, isEmpty);
    expect(telegram.read, isEmpty);
    t.view.physicalSize = Size(340 * t.view.devicePixelRatio, 840 * t.view.devicePixelRatio);
    await settle(t);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('seating chart updates on departure without autojoining', (t) async {
    Voice.instance.own = [room];
    Voice.instance.putLook(room.room, ['guest']);
    await open(t, '[["seatingChart",0,0,12,5]]', width: 360);
    expect(key('seatingChart-mark-0'), findsOneWidget);
    await t.tap(key('seatingChart-mark-0'));
    expect(Voice.instance.session, isNull);
    Voice.instance.putLook(room.room, []);
    await settle(t);
    expect(key('seatingChart-mark-0'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('change of plans needs confirmation and disappears when undone', (t) async {
    final topics = FollowedTopics(app);
    final a = TopicSource.linked(signal, 'dm', signal.messagesOf('dm').first)!.ref;
    final b = TopicSource.linked(telegram, 'dm', telegram.messagesOf('dm').single)!.ref;
    expect(await topics.attach('Rooftop', a), isTrue);
    expect(await topics.attach('Rooftop', b), isTrue);
    await open(t, '[["planChanges",0,0,12,5]]');
    expect(key('planChanges-mark-0'), findsNothing);
    expect(await topics.confirm('Rooftop', a, b), isTrue);
    await settle(t);
    expect(key('planChanges-mark-0'), findsOneWidget);
    expect(find.text('Jo · Signal'), findsOneWidget);
    topics.undoChange('Rooftop');
    await settle(t);
    expect(key('planChanges-mark-0'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('a layout with Call rewind keeps its other widgets on every platform', (t) async {
    await open(t, '[["callRewind",0,0,6,5],["contextZoom",6,0,6,5]]');
    expect(find.text('Call rewind'), findsOneWidget);
    expect(key('contextZoom-mark-0'), findsOneWidget);
    if (!CallRecorder.supported) {
      expect(find.text('Call rewind needs a device that supports call recording.'), findsOneWidget);
    }
    await t.pumpWidget(const SizedBox());
  });

  if (CallRecorder.supported) {
    testWidgets('rewind aligns a shared file to existing speech from the same space', (t) async {
      final folder = Directory.systemTemp.createTempSync('rewind');
      CallRecorder.folderForTest = folder;
      final r = Recording(id: 'saved', path: '${folder.path}/set.mp4', space: room.name, seed: room.seed, at: ago(5), seconds: 180, people: ['Jo']);
      addTearDown(() {
        CallRecorder.instance.delete(r);
        CallRecorder.folderForTest = null;
        folder.deleteSync(recursive: true);
      });
      Voice.instance.own = [room];
      final at = ago(4).millisecondsSinceEpoch;
      final store = MemoryHangoutStore()
        ..keepMessages(room.chatRoom, [
          HangoutMessage(
            id: 'file',
            from: 'jo',
            name: 'Jo',
            text: 'Map',
            at: at,
            files: [
              SpaceFile(
                id: '1d' * 16,
                name: 'roof.pdf',
                size: 123,
                mime: 'application/pdf',
                sha: '',
                key: Uint8List(32),
                prefix: Uint8List(8),
                by: 'jo',
                byName: 'Jo',
                at: at,
              ),
            ],
          ),
        ]);
      Voice.instance.putHangout(HangoutRoom(channel: room, route: FakeRoute(FakeHub(), 'me'), name: 'Me', store: store));
      await t.pump();
      File(r.path).createSync();
      const transcript = Transcript(
        lines: [SaidLine(who: 'Jo', text: 'Meet by the stage', start: Duration(seconds: 59), end: Duration(seconds: 64))],
      );
      File('${folder.path}/set.transcript.json').writeAsStringSync(jsonEncode(transcript));
      CallRecorder.instance.keep(r);
      await open(t, '[["callRewind",0,0,12,5]]');
      await filmShown(t, key('callRewind-mark-0'));
      expect(key('callRewind-mark-0'), findsOneWidget);
      expect(find.textContaining('Meet by the stage'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  }
}
