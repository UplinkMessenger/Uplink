// Follow this topic (lib/topics/topics.dart): saved quotes, suggested changes and the update draft. A source that was
// edited or deleted is checked again before anything is confirmed. See docs/app/follow-this-topic.md.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/topics/topics.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/sms.dart' show Sms;
import 'package:ghost_messaging/tldr/tldr.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';

import 'package:ghost_messaging/ui/chat/chat_rail.dart' show ChatRail;
import 'package:ghost_messaging/ui/common/buttons.dart' show IconTap;
import 'package:ghost_messaging/ui/chat/followed_topics.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show HangoutScreen;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/calls/recording_float.dart' show RecordingPlaybackDrawer;
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/scribe.dart';
import 'package:ghost_messaging/voice/voice.dart' show VoiceChannel;

import '../support/drawn_ink.dart';
import '../support/list_harness.dart';
import '../support/open_space_fakes.dart' show FakeHub, FakeRoute;
import '../support/space_store.dart';

const _name = 'Friday’s show';
const _before = 'East gate at 7 PM';
const _after = 'North gate at 8:15 PM. I’m still sorting out our fee.';
final _now = DateTime(2026, 12, 18, 19);

class _Net extends InboxNetwork {
  _Net(this.id, this.name, this.title, this.mine);
  @override
  final String id, name;
  final String title;
  final bool mine;
  bool muted = false, blocked = false, disappearing = false, gone = false, group = false;
  int reads = 0, loads = 0, sends = 0;
  String? edit;
  @override
  InboxState state = InboxState.ready;
  @override
  String? get error => null;
  @override
  String get account => 'Same display name';
  String stableId = 'account-one';
  @override
  String? topicAccountFor(String chat, String message) => disappearing ? null : stableId;
  @override
  bool isBlocked(String chatId) => blocked;
  @override
  List<InboxChat> get chats => [InboxChat(network: id, id: 'chat', title: title, date: _now, muted: muted, group: group)];
  @override
  List<InboxMessage> messagesOf(String chatId) => [
    if (!gone)
      InboxMessage(
        id: 'one',
        text: edit ?? (mine ? _before : _after),
        date: mine ? _now : _now.add(const Duration(minutes: 10)),
        mine: mine,
        senderId: 'author',
        edited: edit != null,
      ),
  ];
  TopicSource? get source => TopicSource.linked(this, 'chat', messagesOf('chat').single);
  @override
  Future<void> load(String chatId, {bool older = false}) async {
    loads++;
  }

  @override
  Future<void> send(String chatId, String text) async {
    sends++;
  }

  @override
  Future<void> markRead(String chatId) async {
    reads++;
  }

  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
  void change() => notifyListeners();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')
      ..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)));
    await loader.load();
  });
  late _Net signal, telegram;
  late AppState app;
  late FollowedTopics topics;
  late ListPhone phone;

  setUp(() {
    Net.instance.id = 'this-device';
    app = AppState();
    ChatLinks.reset(app);
    MergedChats.reset();
    topics = FollowedTopics(app);
    signal = _Net('signal', 'Signal', 'Jo', true)..listStore = app;
    telegram = _Net('telegram', 'Telegram', 'Maya', false)..listStore = app;
    Inbox.instance = Inbox.of([signal, telegram]);
    phone = ListPhone([ListPhone.conversation(1, '@jo', _before, name: 'Jo', unread: true)])..install();
    phone.messages[1] = [
      {'id': 1, 'kind': 'sms', 'address': '@jo', 'body': _before, 'date': _now.millisecondsSinceEpoch, 'outgoing': true, 'state': 'sent'},
    ];
  });

  tearDown(() {
    Inbox.instance = null;
    ChatLinks.reset();
    MergedChats.reset();
    Net.instance.id = null;
  });

  Future<TopicChange> confirm(TopicRef a, TopicRef b) async {
    expect(await topics.attach(_name, b), isTrue);
    expect(await topics.attach(_name, a), isTrue);
    expect(await topics.attach(_name, a), isTrue);
    expect(topics.all.single.refs.map((r) => r.id), [a.id, b.id]);
    expect(topics.all.single.change, isNull);
    expect(await topics.confirm(_name, b, a), isFalse);
    expect(await topics.confirm(_name, a, b), isTrue);
    return topics.all.single.change!;
  }

  testWidgets('the local references, shared join and suggestions agree with the Dart recording', (tester) async {
    final recorded = <Object?>[];
    phone.messages[1]!.first['date'] = 1000;
    final text = (await FollowedTopics.readText(1, 'sms:1'))!.ref;
    final link = TopicSource.linked(signal, 'chat', InboxMessage(
      id: 'm1', text: 'Show @ East gate, 7 PM', date: DateTime.fromMillisecondsSinceEpoch(2000),
      mine: true, senderId: 'test', edited: true,
    ))!.ref;
    for (final ref in [text, link]) {
      recorded.add([ref.toJson(), ref.id, ref.version]);
    }
    expect(await topics.attach('Shared', text), isTrue);
    topics.take({'Shared': [link], 'Second': [link]}, {'Shared': false}, (_, _) => false);
    recorded.add(topics.snapshot);
    topics.take({}, {}, (name, ref) => name == 'Shared' && ref.id == link.id);
    recorded.add(topics.snapshot);
    topics.remove('Shared');
    topics.remove('Second');
    signal.edit = 'Friday show at 7 PM east gate';
    expect(await topics.attach(_name, signal.source!.ref), isTrue);
    final engine = TopicSuggestions.of(app)..attach();
    addTearDown(engine.detach);
    for (final next in [
      'Friday show at 19:00 east gate',
      'Friday show at 7 east gate',
      'Friday show at 7 am east gate',
      'Saturday show at 7 PM east gate',
      'Friday show at 7 PM north gate',
      'Friday show at 7:05 p.m. north gate',
      'Maybe Friday show at 8 PM north gate?',
      'Friday show has not moved to Saturday',
      'Friday show cancelled',
      'Friday show - never cancelled',
      'Friday only',
      'Friday show at   7 PM east  gate',
    ]) {
      telegram.edit = next;
      telegram.change();
      await settle(tester);
      recorded.add([engine.changeCount, for (final hit in engine.forTopic(_name))
        [hit.ref.provider, hit.score, hit.flag, hit.before?.provider]]);
    }
    expect(recorded, jsonDecode(File('test/topics/followed_topics_before.json').readAsStringSync()));
  });

  test('private local Uplink and linked refs resolve in order without marking read or storing quotes', () async {
    final earlier = await FollowedTopics.readText(1, 'sms:1');
    final change = await confirm(earlier!.ref, telegram.source!.ref);
    expect((await topics.destination(_name, change, to: earlier.ref))!.destination, 'Jo · Uplink');
    expect(phone.conversations.single['unread'], isTrue);
    expect(phone.asked, isEmpty);
    expect(telegram.reads + telegram.loads + telegram.sends, 0);
    final raw = app.withPrefix('local_topics_').values.single;
    expect(raw, contains(_name));
    for (final secret in [_before, _after, 'Jo', 'Maya', 'account-one', '@jo']) {
      expect(raw, isNot(contains(secret)));
    }
    phone.conversations.single['muted'] = true;
    expect(await topics.destination(_name, change, to: earlier.ref), isNull);
    phone.messages[1] = [];
    phone.conversations.single['muted'] = false;
    expect(await topics.resolve(earlier.ref), isNull);
  });

  test('stale drafts fail after edits, deletion, account change or removing a reference', () async {
    final a = signal.source!.ref;
    final b = telegram.source!.ref;
    final change = await confirm(a, b);
    expect((await topics.destination(_name, change, to: a))!.network, signal);
    telegram.edit = 'Could we do nine?';
    expect((await topics.resolve(b))!.ref.revision, isNot(b.revision));
    expect(await topics.destination(_name, change, to: a), isNull);
    expect(await topics.confirm(_name, a, b), isFalse);
    telegram.edit = null;
    signal.stableId = 'different-account';
    expect(await topics.destination(_name, change, to: a), isNull);
    signal.stableId = 'account-one';
    telegram.gone = true;
    expect(await topics.resolve(b), isNull);
    expect(await topics.destination(_name, change, to: a), isNull);
    telegram.gone = false;
    Net.instance.id = 'another-device';
    expect(topics.all, isEmpty);
    expect(FollowedTopics(app).all, isEmpty);
    expect(await topics.attach(_name, a), isFalse);
    Net.instance.id = 'this-device';
    topics.remove(_name, a);
    expect(topics.all.single.change, isNull);
    expect(await topics.destination(_name, change, to: a), isNull);
    topics.remove(_name);
    expect(topics.all, isEmpty);
  });

  test('mutes, disappearing sources, blocked senders, codes and disconnected accounts are gaps', () async {
    final ref = telegram.source!.ref;
    telegram.muted = true;
    telegram.change();
    expect(await topics.resolve(ref), isNull);
    telegram.muted = false;
    telegram.change();
    telegram.disappearing = true;
    expect(await topics.resolve(ref), isNull);
    telegram.disappearing = false;
    telegram.blocked = true;
    expect(await topics.resolve(ref), isNull);
    telegram.blocked = false;
    telegram.edit = 'Your verification code is 123456';
    expect(await topics.resolve(ref), isNull);
    telegram.edit = null;
    telegram.state = InboxState.unavailable;
    expect(await topics.resolve(ref), isNull);
  });

  testWidgets('automatic matches are private, scoped to revisions and removed on mute or pause', (tester) async {
    final first = await FollowedTopics.readText(1, 'sms:1');
    expect(await topics.attach(_name, first!.ref), isTrue);
    final engine = TopicSuggestions.of(app);
    void listen() {}
    engine.addListener(listen);
    addTearDown(() => engine.removeListener(listen));
    await settle(tester);
    final change = engine.forTopic(_name).single;
    expect(change.flag, 'Time and place');
    expect(change.ref.provider, 'telegram');
    expect(change.before!.version, first.ref.version);
    expect(topics.all.single.refs, hasLength(1));
    expect(topics.all.single.change, isNull);
    expect(phone.conversations.single['unread'], isTrue);
    expect(telegram.reads + telegram.loads + telegram.sends, 0);
    topics.dismiss(_name, change.ref);
    await settle(tester);
    expect(engine.forTopic(_name), isEmpty);
    expect(topics.snapshot, isNot(contains(_after)));
    telegram.edit = 'North gate at 9 PM instead?';
    telegram.change();
    await settle(tester);
    expect(engine.forTopic(_name).single.flag, isNull);
    expect(await topics.confirm(_name, first.ref, change.ref, suggestion: true), isFalse);
    telegram.edit = 'East gate at 19:00';
    telegram.change();
    await settle(tester);
    expect(engine.forTopic(_name).single.flag, isNull);
    telegram.edit = 'Soccer practice Friday at 8 PM';
    telegram.change();
    await settle(tester);
    expect(engine.forTopic(_name), isEmpty);
    telegram.edit = 'Friday’s show has been cancelled';
    telegram.change();
    await settle(tester);
    expect(engine.forTopic(_name).single.flag, 'Plan');
    telegram.muted = true;
    telegram.change();
    await settle(tester);
    expect(engine.forTopic(_name), isEmpty);
    telegram.muted = false;
    telegram.disappearing = true;
    telegram.change();
    await settle(tester);
    expect(engine.forTopic(_name), isEmpty);
    telegram.disappearing = false;
    telegram.change();
    await settle(tester);
    expect(engine.changeCount, 1);
    topics.suggestions(_name, false);
    await settle(tester);
    expect(engine.forTopic(_name), isEmpty);
    expect(FollowedTopics(app).named(_name)!.suggest, isFalse);
    topics.suggestions(_name, true);
    await settle(tester);
    expect(engine.changeCount, 1);
    Net.instance.id = 'other';
    expect(engine.forTopic(_name), isEmpty);
    expect(engine.changeCount, 0);
  });

  testWidgets('the foreground watcher notices a new Uplink message and a saved edit with the dashboard closed', (tester) async {
    final engine = TopicSuggestions.of(app)..attach();
    addTearDown(engine.detach);
    telegram.gone = true;
    await topics.attach(_name, signal.source!.ref);
    await settle(tester);
    expect(engine.forTopic(_name), isEmpty);
    final pages = phone.lots.length;
    phone.conversations.add(ListPhone.conversation(2, '@maya', _after, unread: true));
    phone.messages[2] = [
      {
        'id': 2,
        'kind': 'sms',
        'address': '@maya',
        'body': _after,
        'date': _now.add(const Duration(minutes: 6)).millisecondsSinceEpoch,
        'outgoing': false,
        'state': 'received',
      },
    ];
    Sms.instance.changes.add(2);
    await settle(tester);
    final change = engine.forTopic(_name).single;
    expect(change.flag, 'Time and place');
    expect(change.ref.provider, 'text');
    expect(phone.lots, hasLength(pages), reason: 'A single arrival should only check the changed conversation.');
    expect(phone.conversations.last['unread'], isTrue);
    expect(await topics.confirm(_name, signal.source!.ref, change.ref, suggestion: true), isTrue);
    await settle(tester);
    expect(engine.changeCount, 0);
    phone.messages[2]!.first['body'] = 'North gate at 8:45 PM';
    Sms.instance.changes.add(2);
    await settle(tester);
    expect(engine.changeCount, 1);
    expect(await topics.reviewEdit(_name, change.ref), isFalse);
    final current = await topics.resolve(change.ref);
    expect(await topics.reviewEdit(_name, current!.ref), isTrue);
    await settle(tester);
    expect(engine.changeCount, 0);
    expect(topics.all.single.change, isNull);
    expect(topics.snapshot, isNot(contains('8:45')));
    topics.remove(_name);
    await settle(tester);
    expect(engine.forTopic(_name), isEmpty);
  });

  testWidgets('dates, equivalent clocks and a possible change from a confirmed baseline', (tester) async {
    final engine = TopicSuggestions.of(app)..attach();
    addTearDown(engine.detach);
    signal.edit = 'Friday show at 8:15 PM, room 1';
    telegram.edit = 'Friday show at 20:15 in room 1';
    await topics.attach(_name, signal.source!.ref);
    await settle(tester);
    expect(engine.forTopic(_name).single.flag, isNull);
    telegram.edit = 'Friday show at 8:15 AM, room 1';
    telegram.change();
    await settle(tester);
    expect(engine.forTopic(_name).single.flag, 'Time');
    telegram.edit = 'Show on Saturday at 8:15 PM, room 1';
    telegram.change();
    await settle(tester);
    expect(engine.forTopic(_name).single.flag, 'Date');
    final hit = engine.forTopic(_name).single;
    expect(await topics.confirm(_name, hit.before!, hit.ref, suggestion: true), isTrue);
    phone.messages[1]!.first.addAll({
      'body': 'Show on Saturday at 8:15 PM, room 1',
      'date': _now.add(const Duration(minutes: 12)).millisecondsSinceEpoch,
    });
    await settle(tester);
    expect(engine.forTopic(_name).single.flag, isNull);
    phone.messages[1]!.first['body'] = 'Show on Saturday at 8:15 PM, room 2';
    Sms.instance.changes.add(1);
    await settle(tester);
    expect(engine.forTopic(_name).single.before!.version, hit.ref.version);
    expect(engine.forTopic(_name).single.flag, 'Place');
  });

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder.first);
    await tester.tap(finder.first);
    await settle(tester);
  }

  Future<void> openList(WidgetTester tester) async {
    await pumpScreen(
      tester, await loadSheet(tester),
      Builder(builder: (context) => GestureDetector(
        onTap: () => openFollowedTopics(context),
        child: const Text('Read topics'),
      )), app,
    );
    await press(tester, find.text('Read topics'));
    await press(tester, find.text(_name));
  }

  Finder topicButton(String label) => find.byWidgetPredicate((w) => w is IconTap && w.label == label);

  testWidgets('saving an Uplink message validates the name and the source again on submission', (tester) async {
    final message = (await Sms.instance.messages(1, localOnly: true)).single;
    await pumpScreen(tester, await loadSheet(tester), Builder(builder: (context) {
      final choice = followTextChoice(context, 1, message)!;
      return GestureDetector(onTap: choice.onPress, child: Text(choice.label));
    }), app);
    await press(tester, find.text('Follow this topic'));
    await press(tester, find.text('Save topic'));
    expect(find.text('Give your topic a name.'), findsOneWidget);
    final saved = phone.messages.remove(1)!;
    await tester.enterText(find.byType(EditableText), _name);
    await press(tester, find.text('Save topic'));
    expect(topics.all, isEmpty);
    expect(find.text('The source changed or is unavailable. Open it again to follow.'), findsOneWidget);
    phone.messages[1] = saved;
    await press(tester, find.text('Save topic'));
    expect(topics.all.single.refs.single.provider, 'text');
    phone.messages.remove(1);
    await press(tester, find.text('Follow this topic'));
    expect(find.text('This message is unavailable for topics.'), findsOneWidget);
    expect(find.text('Save topic'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a local edit can be reviewed and a removed source stays out of the timeline', (tester) async {
    final text = (await FollowedTopics.readText(1, 'sms:1'))!;
    expect(await topics.attach(_name, text.ref), isTrue);
    await openList(tester);
    await press(tester, find.text('Pause suggestions'));
    expect(topics.all.single.suggest, isFalse);
    expect(find.text('Follow another message to compare details.'), findsOneWidget);
    phone.messages[1]!.single['body'] = 'Rescheduled to Thursday';
    Sms.instance.changes.add(1);
    await settle(tester);
    expect(find.text('Rescheduled to Thursday'), findsOneWidget);
    await press(tester, find.text('Mark edit reviewed'));
    expect(topics.all.single.refs.single.revision, isNot(text.ref.revision));
    expect(find.text('Mark edit reviewed'), findsNothing);
    await press(tester, topicButton('Refresh sources'));
    await press(tester, find.text('Resume suggestions'));
    expect(topics.all.single.suggest, isTrue);
    await press(tester, topicButton('Stop following'));
    await press(tester, find.text('Remove'));
    expect(topics.all, isEmpty);
    expect(find.text('Followed topics'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  });

  testWidgets('manual comparison distinguishes tied timestamps and rechecks sources before confirmation', (tester) async {
    final text = (await FollowedTopics.readText(1, 'sms:1'))!;
    for (final source in [text, signal.source!, telegram.source!]) {
      expect(await topics.attach(_name, source.ref), isTrue);
    }
    await openList(tester);
    expect(find.text('Compare'), findsNWidgets(3));
    await press(tester, find.text('Compare'));
    await press(tester, find.text('Selected'));
    expect(find.text('Selected'), findsNothing);
    await press(tester, find.text('Compare'));
    await press(tester, find.text('Compare'));
    expect(find.text('The sources have the same timestamp. Choose an earlier message.'), findsOneWidget);
    await press(tester, find.text('Compare'));
    expect(find.text('Selected'), findsOneWidget);
    await press(tester, find.text('Compare'));
    telegram.gone = true;
    await press(tester, find.text('Confirm change'));
    expect(topics.all.single.change, isNull);
    expect(find.text('Review the sources again before confirming.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    await press(tester, find.text('Source unavailable'));
    await press(tester, find.text('Remove'));
    expect(topics.all.single.refs.map((r) => r.provider), unorderedEquals(['text', 'signal']));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a merged conversation cannot follow an unseen edit with the same timestamp', (tester) async {
    final person = ChatLinks.instance.link('text:@jo', 'telegram:chat');
    final merged = MergedChats.instance;
    merged.noteTexts([(await Sms.instance.conversation(1, localOnly: true))!]);
    await merged.load(person);
    await pumpScreen(tester, await loadSheet(tester), Builder(builder: (context) {
      final sent = merged.shownMessages(person).firstWhere((m) => m.mine);
      final choice = followInboxChoice(context, merged, person, sent)!;
      return GestureDetector(onTap: choice.onPress, child: Text(choice.label));
    }), app);
    phone.messages[1]!.single['body'] = 'Unseen replacement';
    await press(tester, find.text('Follow this topic'));
    expect(find.text('Save topic'), findsNothing);
    expect(find.text('This message is unavailable for topics.'), findsOneWidget);
    expect(topics.all, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('opening a stale source refreshes the timeline and review rejects a second unseen edit', (tester) async {
    await topics.attach(_name, signal.source!.ref);
    topics.suggestions(_name, false);
    await openList(tester);
    signal.edit = 'Changed quote';
    await press(tester, find.text('Open original'));
    expect(find.byType(InboxChatScreen), findsNothing);
    expect(find.text('Changed quote'), findsOneWidget);
    final saved = topics.all.single.refs.single;
    signal.edit = 'Another change';
    await press(tester, find.text('Mark edit reviewed'));
    expect(topics.all.single.refs.single.version, saved.version);
    expect(find.text('Another change'), findsOneWidget);
    expect(find.text('Mark edit reviewed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a topic review closes if the same conversation becomes a group', (tester) async {
    await confirm(signal.source!.ref, telegram.source!.ref);
    await openList(tester);
    await press(tester, find.text('Draft update'));
    await tester.enterText(find.byType(EditableText), 'Private change');
    await settle(tester);
    final direct = signal.source!.ref;
    signal.group = true;
    signal.change();
    await settle(tester);
    expect(signal.source!.ref.version, direct.version);
    expect(signal.source!.canDraft, isFalse);
    expect(find.text('Private change'), findsNothing);
    expect(find.text('Open draft for Jo · Signal'), findsNothing);
    expect(find.byType(InboxChatScreen), findsNothing);
    expect(signal.sends, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a followed space message opens its exact channel and message', (tester) async {
    final channel = VoiceChannel.make('Band practice');
    final previous = Voice.instance.own;
    final message = HangoutMessage(
      id: 'booking', from: 'actor', name: 'Jo', text: 'Private rehearsal time', at: _now.millisecondsSinceEpoch,
    );
    final room = HangoutRoom(
      channel: channel, route: FakeRoute(FakeHub(), 'this-device'), store: MemoryHangoutStore(), name: 'You',
    );
    await room.says(message);
    Voice.instance
      ..own = [channel]
      ..putHangout(room);
    addTearDown(() {
      Voice.instance
        ..own = previous
        ..clearHangouts();
    });
    final source = TopicSource.inSpace(channel, room.messages.single)!;
    expect(await topics.attach(_name, source.ref), isTrue);
    await openList(tester);
    await press(tester, find.text('Open original'));
    final original = tester.widget<HangoutScreen>(find.byType(HangoutScreen));
    expect(original.channel.room, channel.room);
    expect(original.showMessage, message.id);
    expect(room.messages.single.id, message.id);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a draft is blocked when its source changes during review', (tester) async {
    await confirm(signal.source!.ref, telegram.source!.ref);
    await openList(tester);
    await press(tester, find.text('Draft update'));
    await press(tester, find.text('Open draft for Jo · Signal'));
    expect(find.text('Write the corrected details first.'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'Meet at the north gate');
    await settle(tester);
    telegram.gone = true;
    await press(tester, find.text('Open draft for Jo · Signal'));
    expect(find.text('Review the topic again. The destination or a source changed.'), findsOneWidget);
    expect(find.byType(InboxChatScreen), findsNothing);
    telegram.change();
    await settle(tester);
    expect(find.text('Meet at the north gate'), findsNothing);
    expect(signal.sends, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('returning from an unchanged draft keeps the confirmed change and never sends automatically', (tester) async {
    final change = await confirm(signal.source!.ref, telegram.source!.ref);
    await openList(tester);
    await press(tester, find.text('Draft update'));
    await tester.enterText(find.byType(EditableText), 'Please use the north entrance');
    await settle(tester);
    await press(tester, find.text('Open draft for Jo · Signal'));
    final chat = tester.widget<InboxChatScreen>(find.byType(InboxChatScreen));
    expect(chat.draft, 'Please use the north entrance');
    expect(await chat.validateDraft!(), isTrue);
    Navigator.of(tester.element(find.byType(InboxChatScreen))).pop();
    await settle(tester);
    await settle(tester);
    expect(find.text('Undo confirmation'), findsOneWidget);
    expect(find.text('Please use the north entrance'), findsNothing);
    expect(topics.all.single.change, change);
    expect(signal.sends + telegram.sends, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  });

  testWidgets('a confirmed update can have no recipients or several outgoing messages to choose from', (tester) async {
    phone.messages[1]!.single['outgoing'] = false;
    final received = (await FollowedTopics.readText(1, 'sms:1'))!;
    await confirm(received.ref, telegram.source!.ref);
    await openList(tester);
    expect(find.textContaining('Add an earlier direct message'), findsOneWidget);
    expect(find.text('Draft update'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
    topics.remove(_name);
    phone.messages[1]!.single['outgoing'] = true;
    final sent = (await FollowedTopics.readText(1, 'sms:1'))!;
    await confirm(sent.ref, telegram.source!.ref);
    expect(await topics.attach(_name, signal.source!.ref), isTrue);
    await openList(tester);
    expect(find.textContaining('Choose who to update.'), findsOneWidget);
    expect(find.text('Draft update'), findsNWidgets(2));
    expect(find.text('To Jo on Signal'), findsOneWidget);
    expect(find.text('To Jo on Uplink'), findsOneWidget);
    expect(signal.sends + telegram.sends, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  });

  testWidgets('a newer suggestion can be inspected without replacing the confirmed change', (tester) async {
    signal.edit = 'Friday show at 8:15 PM, room 1';
    telegram.edit = 'Show on Saturday at 8:15 PM, room 1';
    final change = await confirm(signal.source!.ref, telegram.source!.ref);
    phone.messages[1]!.single.addAll({
      'body': 'Show on Saturday at 8:15 PM, room 2',
      'date': _now.add(const Duration(minutes: 12)).millisecondsSinceEpoch,
    });
    await openList(tester);
    await press(tester, find.text('Possible change · Place'));
    expect(find.text('Back to confirmed change'), findsOneWidget);
    expect(find.textContaining('room 2'), findsWidgets);
    await press(tester, find.text('Back to confirmed change'));
    expect(find.text('Draft update'), findsOneWidget);
    expect(find.text('Back to confirmed change'), findsNothing);
    expect(topics.all.single.change, change);
    expect(topics.all.single.refs, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  });

  testWidgets('an edited suggestion cannot be added unseen to the timeline', (tester) async {
    await topics.attach(_name, signal.source!.ref);
    await openList(tester);
    expect(find.text(_after), findsWidgets);
    telegram.edit = 'Later edit that has not been reviewed';
    await press(tester, find.text('Add to timeline'));
    expect(find.text('The source changed or is unavailable.'), findsWidgets);
    expect(topics.all.single.refs.single.provider, 'signal');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('launcher plan changes require both original messages and open the confirmed topic', (tester) async {
    await confirm(signal.source!.ref, telegram.source!.ref);
    final room = VoiceChannel.make('The band');
    Voice.instance.own = [room];
    final store = MemoryHangoutStore()
      ..keepMessages(room.chatRoom, [
        HangoutMessage(id: 'space-message', from: 'ava', name: 'Ava', text: 'See you there', at: _now.millisecondsSinceEpoch),
      ]);
    Voice.instance.putHangout(HangoutRoom(channel: room, route: FakeRoute(FakeHub(), 'me'), name: 'Me', store: store));
    final day = TldrDay(app: app, cacheOnly: true, clock: () => _now.add(const Duration(hours: 1)))..start();
    try {
      await pumpScreen(tester, await loadSheet(tester), const Center(child: Text('Open change')), app);
      await settle(tester);
      final actions = <String, ValueChanged<BuildContext>>{};
      final data = await HomeWidgets.snapshot(day, {'changes'}, actions: actions);
      final change = (data['changes'] as List).single as Map;
      expect(change['name'], _name);
      expect(change['before'], _before);
      expect(change['text'], _after);
      actions[change['tap']]!(tester.element(find.text('Open change')));
      await settle(tester);
      expect(find.text(_name), findsWidgets);
      telegram.blocked = true;
      expect((await HomeWidgets.snapshot(day, {'changes'}))['changes'], isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    } finally {
      day.dispose();
      Voice.instance.own = [];
      Voice.instance.clearHangouts();
    }
  });

  testWidgets('launcher rewind uses a saved marker and opens playback at the matching line', (tester) async {
    final dir = Directory.systemTemp.createTempSync('widget-call-');
    CallRecorder.folderForTest = dir;
    final room = VoiceChannel.make('The band');
    Voice.instance.own = [room];
    final day = TldrDay(app: app, cacheOnly: true);
    final recordings = [
      for (final i in [0, 1, 2])
        Recording(
          id: 'rewind-$i',
          path: '${dir.path}/clip$i.mp4',
          space: room.name,
          seed: room.seed,
          at: _now.add(Duration(minutes: i)),
          seconds: 120,
          people: ['Maya'],
          markers: i == 2
              ? [48]
              : i == 1
              ? [10]
              : [],
        ),
    ];
    const line = SaidLine(who: 'Maya', start: Duration(seconds: 47), end: Duration(seconds: 50), text: 'Bring the speakers');
    const last = SaidLine(who: 'Maya', start: Duration(seconds: 80), end: Duration(seconds: 83), text: 'Bye!');
    final actions = <String, ValueChanged<BuildContext>>{};
    Future<List> read() async {
      final data = await tester.runAsync(() => HomeWidgets.snapshot(day, {'rewind'}, actions: actions));
      return data!['rewind'] as List;
    }

    try {
      await pumpScreen(tester, await loadSheet(tester), const Center(child: Text('Rewind')), app);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost/scribe'),
        (_) async => throw PlatformException(code: 'No decoder'),
      );
      expect(await read(), isEmpty);
      for (final (i, r) in recordings.indexed) {
        File(r.path).createSync();
        File('${dir.path}/clip$i.transcript.json').writeAsStringSync(jsonEncode(const Transcript(lines: [line, last])));
        CallRecorder.instance.keep(r);
        final row = (await read()).single as Map;
        expect(row['offset'], i == 2 ? 47 : 80);
        expect(row['levels'], hasLength(40));
        if (i == 2) {
          actions[row['tap']]!(tester.element(find.text('Rewind')));
        }
      }
      await settle(tester);
      expect(tester.widget<RecordingPlaybackDrawer>(find.byType(RecordingPlaybackDrawer)).start, line.start);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    } finally {
      day.dispose();
      Voice.instance.own = [];
      for (final recording in recordings) {
        CallRecorder.instance.delete(recording);
      }
      CallRecorder.folderForTest = null;
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a followed call opens at the selected transcript line and expires when its file disappears', (tester) async {
    final dir = Directory.systemTemp.createTempSync('topic-call-');
    CallRecorder.folderForTest = dir;
    final room = VoiceChannel.make('The band');
    Voice.instance.own = [room];
    final recording = Recording(
      id: 'rec-moment',
      path: '${dir.path}/show.mp4',
      space: room.name,
      seed: room.seed,
      at: _now,
      seconds: 200,
      people: ['Maya'],
    );
    const line = SaidLine(
      who: 'Maya',
      start: Duration(seconds: 47),
      end: Duration(seconds: 50),
      text: 'Loading the speakers',
    );
    addTearDown(() {
      Voice.instance.own = [];
      CallRecorder.instance.delete(recording);
      CallRecorder.folderForTest = null;
      dir.deleteSync(recursive: true);
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost/scribe'),
      (_) async => throw PlatformException(code: 'No media decoder in this test'),
    );
    File('${dir.path}/show.transcript.json').writeAsStringSync(jsonEncode(const Transcript(lines: [line])));
    await pumpScreen(tester, await loadSheet(tester), const Center(child: Text('Transcript')), app);
    final context = tester.element(find.text('Transcript'));
    followMoment(context, recording, line);
    await settle(tester);
    expect(find.text('This recording is unavailable for topics.'), findsWidgets);
    expect(find.text('Save topic'), findsNothing);
    File(recording.path).createSync();
    CallRecorder.instance.keep(recording);
    followMoment(context, recording, line);
    await settle(tester);
    await tester.enterText(find.byType(EditableText), _name);
    await press(tester, find.text('Save topic'));
    expect(topics.all.single.refs.single.provider, 'call');
    openFollowedTopics(context, name: _name);
    await settle(tester);
    await press(tester, find.text('Open original'));
    final drawer = tester.widget<RecordingPlaybackDrawer>(find.byType(RecordingPlaybackDrawer));
    expect(drawer.recording.id, recording.id);
    expect(drawer.start, line.start);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    File(recording.path).deleteSync();
    expect(await topics.resolve(topics.all.single.refs.single), isNull);
  });


  for (final provider in ['text', 'signal']) {
    testWidgets('a chat map follows only the selected $provider message and ignores missing rows', (tester) async {
      final Widget page = provider == 'text'
          ? ThreadScreen(thread: 1, people: (await FollowedTopics.readText(1, 'sms:1'))!.conversation!.people)
          : InboxChatScreen(network: signal, chatId: 'chat');
      await pumpScreen(tester, await loadSheet(tester), page, app);
      final map = tester.widget<ChatRail>(find.byType(ChatRail));
      expect(map.follow!('removed'), isNull);
      final action = map.follow!(map.marks.single.id)!;
      expect(action.label, 'Follow this topic');
      action.onPress();
      await settle(tester);
      await tester.enterText(find.byType(EditableText).last, _name);
      await press(tester, find.text('Save topic'));
      expect(topics.all.single.refs.single.provider, provider);
      expect(topics.all.single.refs.single.message, provider == 'text' ? 'sms:1' : 'one');
      expect(signal.sends, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });
  }


  testWidgets('the dashboard flags a change across chats, lets you dismiss it and accepts a newer revision', (tester) async {
    await topics.attach(_name, signal.source!.ref);
    await pumpScreen(tester, await loadSheet(tester), const FollowedTopicStrip(), app);
    expect(find.text('1 possible change'), findsOneWidget);
    expect(find.text(_after), findsNothing);
    await tester.tap(find.text(_name));
    await settle(tester);
    expect(find.text('Possible change · Time and place'), findsOneWidget);
    await tester.ensureVisible(find.text('Dismiss'));
    await tester.tap(find.text('Dismiss'));
    await settle(tester);
    expect(find.text(_after), findsNothing);
    telegram.edit = 'Friday show will have an encore';
    telegram.change();
    await settle(tester);
    expect(find.text(telegram.edit!), findsOneWidget);
    await tester.ensureVisible(find.text('Add to timeline'));
    await tester.tap(find.text('Add to timeline'));
    await settle(tester);
    expect(topics.all.single.refs, hasLength(2));
    expect(topics.all.single.change, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  });

  test('a timestamp links to the local call and can support a correction for a separately selected DM', () async {
    final dir = Directory.systemTemp.createTempSync('follow-call');
    CallRecorder.folderForTest = dir;
    final room = VoiceChannel.make('The band');
    Voice.instance.own = [room];
    final recording = Recording(
      id: 'rec-one',
      path: '${dir.path}/show.mp4',
      space: room.name,
      seed: room.seed,
      at: _now.subtract(const Duration(minutes: 13)),
      seconds: 1500,
      people: ['Maya'],
    );
    addTearDown(() {
      Voice.instance.own = [];
      CallRecorder.instance.delete(recording);
      CallRecorder.folderForTest = null;
      dir.deleteSync(recursive: true);
    });
    File(recording.path).createSync();
    const line = SaidLine(
      who: 'Maya',
      start: Duration(minutes: 12, seconds: 8),
      end: Duration(minutes: 12, seconds: 12),
      text: 'Load-in at the east gate',
    );
    const later = SaidLine(
      who: 'Maya',
      start: Duration(minutes: 14),
      end: Duration(minutes: 14, seconds: 5),
      text: 'Meet at the north gate at 8:15 PM',
    );
    File('${dir.path}/show.transcript.json').writeAsStringSync(jsonEncode(const Transcript(lines: [line, later])));
    CallRecorder.instance.keep(recording);
    final call = TopicSource.moment(recording, line)!;
    expect(call.via, 'Call · 12:08');
    await topics.attach(_name, signal.source!.ref);
    final engine = TopicSuggestions.of(app);
    final scanned = Completer<void>();
    void listen() {
      if (!scanned.isCompleted && engine.forTopic(_name).isNotEmpty) scanned.complete();
    }
    engine.addListener(listen);
    try {
      await scanned.future.timeout(const Duration(seconds: 15));
      final fromCall = engine.forTopic(_name).where((h) => h.ref.provider == 'call').toList();
      expect(fromCall.first.flag, 'Time and place');
      expect((await topics.resolve(fromCall.first.ref))!.via, 'Call · 14:00');
      expect(fromCall.last.ref.version, call.ref.version);
      expect(fromCall.last.flag, isNull, reason: 'Earlier context cannot override a newer plan.');
      expect(engine.changeCount, 2);
    } finally {
      engine.removeListener(listen);
    }
    topics.remove(_name);
    final change = await confirm(call.ref, telegram.source!.ref);
    final jo = signal.source!.ref;
    expect(await topics.destination(_name, change, to: jo), isNull);
    expect(await topics.attach(_name, jo), isTrue);
    expect((await topics.destination(_name, change, to: jo))!.network, signal);
    final stored = app.withPrefix('local_topics_').values.single;
    for (final text in [recording.path, room.seed, line.text, line.who]) {
      expect(stored, isNot(contains(text)));
    }
    File(recording.path).deleteSync();
    expect(await topics.resolve(call.ref), isNull);
    expect(await topics.destination(_name, change, to: jo), isNull);
  });

  testWidgets('TL;DR opens the comparison without marking read and returns to the original Uplink message', (tester) async {
    final earlier = (await FollowedTopics.readText(1, 'sms:1'))!;
    await confirm(earlier.ref, telegram.source!.ref);
    await pumpScreen(tester, await loadSheet(tester), const FollowedTopicStrip(), app, size: const Size(900, 720), theme: 'dark');
    expect(find.text(_before), findsNothing);
    await tester.tap(find.text(_name));
    await settle(tester);
    expect(phone.asked, isEmpty);
    expect(telegram.reads + telegram.loads, 0);
    expect(find.text(_before), findsOneWidget);
    expect(find.text(_after), findsOneWidget);
    expect(tester.getCenter(find.text(_before)).dx, lessThan(tester.getCenter(find.text(_after)).dx));
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/topics/desktop.png');
    await tester.tap(find.text('Open original').first);
    await settle(tester);
    final thread = tester.widget<ThreadScreen>(find.byType(ThreadScreen));
    expect(thread.thread, 1);
    expect(thread.showMessage, 'sms:1');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Friday’s show opens the exact Signal composer with only the typed correction', (tester) async {
    final sheet = await loadSheet(tester);
    final person = ChatLinks.instance.link('signal:chat', 'telegram:chat');
    final merged = MergedChats.instance;
    await pumpScreen(
      tester,
      sheet,
      Builder(
        builder: (context) {
          final sent = merged.shownMessages(person).firstWhere((m) => m.mine);
          final choice = followInboxChoice(context, merged, person, sent)!;
          return GestureDetector(onTap: choice.onPress, child: Text(choice.label));
        },
      ),
      app,
      size: const Size(360, 800),
    );

    Future<void> tap(String label) async {
      final target = find.text(label).first;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await settle(tester);
    }

    await tap('Follow this topic');
    await tester.enterText(find.byType(EditableText), _name);
    await tap('Save topic');
    expect(topics.all.single.refs.single.provider, 'signal');
    openFollowedTopics(tester.element(find.text('Follow this topic')), name: _name);
    await settle(tester);
    expect(find.text(_before), findsWidgets);
    expect(find.text(_after), findsWidgets);
    expect(find.text('Possible change · Time and place'), findsOneWidget);
    expect(topics.all.single.refs, hasLength(1));
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/topics/review.png');
    await tap('Confirm change');
    expect(topics.all.single.refs, hasLength(2));
    expect(topics.all.single.change, isNotNull);
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/topics/phone.png');
    await tap('Draft update');
    expect(signal.loads + telegram.loads + signal.reads + telegram.reads, 0);
    const update = 'North gate at 8:15 PM';
    await tester.enterText(find.byType(EditableText), update);
    await settle(tester);
    await tap('Open draft for Jo · Signal');
    final page = tester.widget<InboxChatScreen>(find.byType(InboxChatScreen));
    expect(page.network, same(signal));
    expect(page.chatId, 'chat');
    expect(page.draft, update);
    expect(find.text(update), findsOneWidget);
    expect(find.text(_after), findsNothing);
    expect(signal.sends + telegram.sends + telegram.reads, 0);
    telegram.gone = true;
    telegram.change();
    await settle(tester);
    expect(await page.validateDraft!(), isFalse);
    expect(find.byType(InboxChatScreen), findsNothing);
    expect(find.text(update), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
  });
}
