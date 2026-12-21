import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/tldr.dart';
import 'package:ghost_messaging/tldr/visual_insights.dart';
import 'package:ghost_messaging/topics/followed_topics.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/scribe.dart';
import 'package:ghost_messaging/voice/voice.dart';

import 'inbox_screens_test.dart' show FakeNetwork;
import 'support/drawn_ink.dart';
import 'support/list_harness.dart';
import 'support/spotify_stand_ins.dart' show FakeHub, FakeRoute;

class _Linked extends FakeNetwork {
  _Linked(String name, List<InboxMessage> messages)
    : super(
        name.toLowerCase(),
        name,
        [InboxChat(network: name.toLowerCase(), id: 'dm', title: 'Jo', date: messages.last.date)],
        {'dm': messages},
      );
  @override
  String? topicAccountFor(String chat, String message) => 'account';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.now();
  DateTime ago(int minutes) => now.subtract(Duration(minutes: minutes));
  TldrEvent event(String id, int minutes, {String? text, String? reply, String? thread, bool ping = false, VoiceChannel? space}) =>
      TldrEvent(
        (who: 'Jo', text: text ?? id, at: ago(minutes), mine: false),
        id: id,
        replyTo: reply,
        thread: thread,
        tagged: ping,
        space: space,
      );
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
  List<DashboardMessage> timeline(List<TldrCard> cards, [TldrOptions options = const TldrOptions()]) =>
      DashboardFilter(options, now).timeline(cards);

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
        card('one', [
          event('a', 5),
          event('b', 4, thread: 'a'),
          event('c', 3, reply: 'b', thread: 'a', ping: true),
          event('d', 1, reply: 'a'),
        ]),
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

  testWidgets('rewind aligns a shared file to existing speech from the same space', (t) async {
    final folder = Directory.systemTemp.createTempSync('rewind');
    CallRecorder.folderForTest = folder;
    final r = Recording(
      id: 'saved',
      path: '${folder.path}/set.mp4',
      space: room.name,
      seed: room.seed,
      at: ago(5),
      seconds: 180,
      people: ['Jo'],
    );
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
              id: 'id',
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
  }, skip: !CallRecorder.supported);
}
