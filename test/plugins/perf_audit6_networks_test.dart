// A loaded machine takes its time over 200 chats; a test cut short would go on counting under the ones after it.
@Timeout(Duration(minutes: 10))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/alerts.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/chat/chat_rows.dart' show ChatListView;
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxChatRow, InboxChatScreen, InboxMediaView;
import 'package:ghost_messaging/ui/workspace/workspace_pages.dart' show WorkspaceMembersPage, WorkspacePersonFace;

import '../inbox/inbox_account_helper_test.dart' show FakeHelper, settle;
import '../support/list_harness.dart' show ListPhone, loadSheet, pumpScreen;

/// The sixth performance audit, batch "networks" (lib/inbox): what a Slack or Discord presence event costs, how many
/// chats' keys a look at the alerts writes out, and what writing the kept store costs. Each measurement prints
/// `PERF|<finding>|<what>|<number>|<unit>`.
void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

const _acme = {'id': 'T1', 'name': 'Acme', 'domain': 'acme', 'url': 'https://acme.slack.com/', 'me': 'U1', 'my_name': 'Matt', 'connected': true};
const _t0 = 1763200000000;

/// A picture of one pixel, as a PNG file.
const _pixel = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

/// Slack signed in to one workspace with [chats] direct messages, each holding [held] messages (this account's own,
/// so nothing is unread).
Future<(AccountHelper, FakeHelper)> _slack(Directory dir, {int chats = 200, int held = 50, Object? Function(Map<String, Object?> r)? answer}) async {
  final helper = FakeHelper()..linked = true;
  helper.answer = (r) => switch (r['op']) {
        'workspaces' => [_acme],
        'chats' => [
            for (var c = 0; c < chats; c++) {'id': 'T1-D$c', 'title': 'Person $c', 'group': false, 'team': 'T1', 'kind': 'dm', 'unread': 0, 'last': _t0 + c * 1000},
          ],
        _ => answer?.call(r),
      };
  final n = AccountHelper(slackService, link: () async => helper, folder: dir.path);
  await n.start(AppState());
  await settle();
  for (var c = 0; c < chats; c++) {
    for (var m = 0; m < held; m++) {
      helper.event({
        'ev': 'message', 'chat': 'T1-D$c', 'group': false, 'id': '${1763200000 + c}.${m.toString().padLeft(6, '0')}', 'from': 'U1', 'name': 'Matt', 'mine': true,
        'ts': _t0 + c * 1000 + m, 'text': 'Message $m of chat $c, with a few more words to make it a line.', 'media': const <Object?>[],
      });
    }
  }
  await settle();
  return (n, helper);
}

/// What was built under the list of conversations while [during] ran.
Future<int> _listBuilds(Future<void> Function() during) async {
  var built = 0;
  debugOnRebuildDirtyWidget = (e, once) {
    if (e.widget is ConversationsScreen) {
      built++;
      return;
    }
    e.visitAncestorElements((a) {
      if (a.widget is! ConversationsScreen) return true;
      built++;
      return false;
    });
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return built;
}

/// What a helper said, heard and drawn.
Future<void> _heard(WidgetTester tester) async {
  await tester.runAsync(settle);
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Whether [who]'s row of the People page has the dot of someone who is on.
bool _on(WidgetTester tester, String who) =>
    tester.widget<WorkspacePersonFace>(find.descendant(of: find.byKey(ValueKey('people-row-$who')), matching: find.byType(WorkspacePersonFace))).active;

// Its own function, so what goes to the other isolate is the data and nothing of a test.
Future<int> _encodedAside(Object? data) => Isolate.run(() => utf8.encode(jsonEncode(data)).length);

double _median(List<int> micros) {
  final sorted = [...micros]..sort();
  return sorted[sorted.length ~/ 2] / 1000;
}

double _least(List<int> micros) => micros.reduce((a, b) => a < b ? a : b) / 1000;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    dir = Directory.systemTemp.createTempSync('perf-audit6-networks');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('convlist1, lens-state7: a workspace member\'s presence', () {
    test('100 events for 10 people, 60 of them the word already held', () async {
      final (n, helper) = await _slack(dir);
      addTearDown(n.dispose);
      expect(n.shownChats, hasLength(200));
      expect(n.messagesOf('T1-D7'), hasLength(50));
      var general = 0, members = 0, same = 0;
      n.addListener(() => general++);
      n.memberPresenceChanges.addListener(() => members++);
      final stamp = n.stamp;
      var shown = n.shownChats;
      AccountHelper.debugChatRows = 0;
      // Each person: on, on, on, away, away, away, on, on, away, away: four changes of ten.
      const words = ['active', 'active', 'active', 'away', 'away', 'away', 'active', 'active', 'away', 'away'];
      for (final word in words) {
        for (var p = 0; p < 10; p++) {
          helper.event({'ev': 'presence', 'id': 'U${100 + p}', 'presence': word});
          await settle();
          final now = n.shownChats;
          if (identical(now, shown)) same++;
          shown = now;
        }
      }
      perf('convlist1', 'whole-network notifications for 100 presence events (10 people, 40 real changes)', general, 'notifications');
      perf('convlist1', 'rise of the network stamp over those 100 presence events', n.stamp - stamp, 'bumps');
      perf('convlist1', 'member-presence notifications for those 100 presence events', members, 'notifications');
      perf('convlist1', 'reads of shownChats after a presence event that gave the list already made, of 100', same, 'reads');
      perf('convlist1', 'chat rows re-made for those 100 presence events (200 chats)', AccountHelper.debugChatRows, 'rows');
      // Before: 100 whole-network notifications, the stamp up by 100, every one of the 100 reads a list made anew
      // (20,000 rows). Now only who draws a member's presence is told, and only of the 40 real changes.
      expect(general, 0);
      expect(n.stamp, stamp);
      expect(members, 40);
      expect(same, 100);
      expect(AccountHelper.debugChatRows, 0);
      // What is known of each is what was last said, whoever was told.
      for (var p = 0; p < 10; p++) {
        expect(n.memberPresence('U${100 + p}'), 'away');
      }
      expect(n.shownChats, hasLength(200));
    });

    test('200 chats of 50 messages with the alerts watching: 100 people, then the same 100 again', () async {
      final (n, helper) = await _slack(dir);
      addTearDown(n.dispose);
      final told = <InboxAlert>[], cancelled = <String>[];
      InboxAlerts(notify: told.add, cancel: cancelled.add, keepAlive: (_) {}, inFront: () => false).watch(Inbox.of([n]));
      final unread = {for (final c in n.shownChats) c.id: c.unread};
      var general = 0, members = 0;
      n.addListener(() => general++);
      n.memberPresenceChanges.addListener(() => members++);
      AccountHelper.debugChatRows = 0;
      InboxAlerts.debugKeys = 0;
      for (var p = 0; p < 100; p++) {
        helper.event({'ev': 'presence', 'id': 'U${100 + p}', 'presence': p.isEven ? 'active' : 'away'});
      }
      await settle();
      final firstGeneral = general, firstMembers = members;
      for (var p = 0; p < 100; p++) {
        helper.event({'ev': 'presence', 'id': 'U${100 + p}', 'presence': p.isEven ? 'active' : 'away'});
      }
      await settle();
      perf('lens-state7', 'whole-network notifications for 100 people\'s presence said twice', general, 'notifications');
      perf('lens-state7', 'of those, for the second saying (nothing changed)', general - firstGeneral, 'notifications');
      perf('lens-state7', 'chat rows re-made for those 200 presence events (200 chats, alerts watching)', AccountHelper.debugChatRows, 'rows');
      perf('lens-state7', 'alert keys written out for those 200 presence events', InboxAlerts.debugKeys, 'strings');
      perf('lens-state7', 'member-presence notifications for the first saying', firstMembers, 'notifications');
      perf('lens-state7', 'member-presence notifications for the second saying', members - firstMembers, 'notifications');
      // Before: 200 whole-network notifications, each a look by the alerts that made 200 rows and wrote 200 keys.
      expect(general, 0);
      expect(AccountHelper.debugChatRows, 0);
      expect(InboxAlerts.debugKeys, 0);
      expect(firstMembers, 100);
      expect(members - firstMembers, 0, reason: 'the word already held is no news');
      for (var p = 0; p < 100; p++) {
        expect(n.memberPresence('U${100 + p}'), p.isEven ? 'active' : 'away');
      }
      expect({for (final c in n.shownChats) c.id: c.unread}, unread, reason: 'a presence changes no count');
      expect(told, isEmpty);
      expect(cancelled, isEmpty);
    });

    test('an answer about who is on tells only when a word differs', () async {
      final (n, _) = await _slack(dir, chats: 20, held: 2, answer: (r) => r['op'] == 'presence' ? {for (final w in r['who'] as List) '$w': w == 'U2' ? 'active' : 'away'} : null);
      addTearDown(n.dispose);
      var general = 0, members = 0;
      n.addListener(() => general++);
      n.memberPresenceChanges.addListener(() => members++);
      final stamp = n.stamp;
      expect(await n.presence('T1', ['U2', 'U3']), {'U2': 'active', 'U3': 'away'});
      final first = members;
      expect(await n.presence('T1', ['U2', 'U3']), {'U2': 'active', 'U3': 'away'});
      perf('convlist1', 'whole-network notifications for the same presence answer given twice', general, 'notifications');
      perf('convlist1', 'rise of the network stamp for those two answers', n.stamp - stamp, 'bumps');
      expect((first, members), (1, 1), reason: 'the same answer again is no news');
      // Before: 2 and 2.
      expect(general, 0);
      expect(n.stamp, stamp);
      expect(n.memberPresence('U2'), 'active');
      expect(n.memberPresence('U3'), 'away');
    });

    testWidgets('the list of conversations over 20 presence events, one frame after each', (tester) async {
      final (n, helper) = (await tester.runAsync(() => _slack(dir, chats: 30, held: 3)))!;
      final was = Inbox.instance;
      Inbox.instance = Inbox.of([n]);
      addTearDown(() => Inbox.instance = was);
      ListPhone(const []).install();
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), AppState());
      expect(find.text('Person 29'), findsOneWidget);
      final built = await _listBuilds(() async {
        for (var i = 0; i < 20; i++) {
          helper.event({'ev': 'presence', 'id': 'U${100 + i % 5}', 'presence': (i ~/ 5).isEven ? 'active' : 'away'});
          await tester.runAsync(settle);
          await tester.pump(const Duration(milliseconds: 50));
        }
      });
      perf('convlist1', 'widgets rebuilt under the conversation list for 20 presence changes, a frame after each', built, 'builds');
      // Before: 23,281 (the whole list, twenty times). Now nothing of the list is built for them; the one build seen
      // is a picture of the header's finishing its load meanwhile.
      expect(built, lessThan(20), reason: 'less than one for each event');
      expect(n.memberPresence('U100'), 'away');
      // A message still redraws its row.
      helper.event({'ev': 'message', 'chat': 'T1-D3', 'group': false, 'id': '1863200000.000001', 'from': 'U9', 'name': 'Nia', 'mine': false, 'ts': _t0 + 9000000, 'text': 'A new line from Nia', 'media': const <Object?>[]});
      await tester.runAsync(settle);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('A new line from Nia'), findsOneWidget);
      n.dispose();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a People row\'s dot follows a presence event, and an answer about who is on', (tester) async {
      final (n, helper) = (await tester.runAsync(() => _slack(dir, chats: 3, held: 1, answer: (r) => switch (r['op']) {
            'people' => [
                {'id': 'U2', 'name': 'Jo Bloggs', 'handle': 'jo'},
                {'id': 'U3', 'name': 'Sam Lee', 'handle': 'sam'},
              ],
            'presence' => {for (final w in r['who'] as List) '$w': w == 'U2' ? 'active' : 'away'},
            _ => null,
          })))!;
      Future<void> heard() => _heard(tester);
      bool on(String who) => _on(tester, who);

      await pumpScreen(tester, await loadSheet(tester), WorkspaceMembersPage(network: n, workspace: 'T1'), AppState());
      await heard();
      expect((on('U2'), on('U3')), (true, false), reason: 'as the answer said');
      helper.event({'ev': 'presence', 'id': 'U3', 'presence': 'active'});
      await heard();
      expect((on('U2'), on('U3')), (true, true));
      helper.event({'ev': 'presence', 'id': 'U2', 'presence': 'away'});
      await heard();
      expect((on('U2'), on('U3')), (false, true));
      // The same word again changes nothing drawn.
      helper.event({'ev': 'presence', 'id': 'U2', 'presence': 'away'});
      await heard();
      expect((on('U2'), on('U3')), (false, true));
      n.dispose();
      await tester.pumpWidget(const SizedBox());
    });
  });

  // A list of people, or someone's profile, brings names, pictures and who is on, kept as they come: whoever draws them
  // still hears of it now that a word of who is on is not told to the whole network.
  group('convlist1: what is learnt of people from a list of them', () {
    testWidgets('a People row\'s dot follows the event that says what their profile said first', (tester) async {
      final (n, helper) = (await tester.runAsync(() => _slack(dir, chats: 3, held: 1, answer: (r) => switch (r['op']) {
            'people' => [
                {'id': 'U3', 'name': 'Sam Lee', 'handle': 'sam'},
              ],
            'presence' => {for (final w in r['who'] as List) '$w': 'away'},
            'profile' => {'id': 'U3', 'name': 'Sam Lee', 'handle': 'sam', 'presence': 'active'},
            _ => null,
          })))!;
      await pumpScreen(tester, await loadSheet(tester), WorkspaceMembersPage(network: n, workspace: 'T1'), AppState());
      await _heard(tester);
      expect(_on(tester, 'U3'), isFalse, reason: 'as the answer said');
      // They come on. Their profile, opened over the page, is asked of Slack afresh and knows it before Slack's stream
      // says so.
      await tester.runAsync(() => n.profile('T1', 'U3'));
      helper.event({'ev': 'presence', 'id': 'U3', 'presence': 'active'});
      await _heard(tester);
      expect(n.memberPresence('U3'), 'active');
      expect(_on(tester, 'U3'), isTrue);
      n.dispose();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the People page given another network follows that one', (tester) async {
      Object? answer(Map<String, Object?> r) => switch (r['op']) {
            'people' => [
                {'id': 'U3', 'name': 'Sam Lee', 'handle': 'sam'},
              ],
            'presence' => {for (final w in r['who'] as List) '$w': 'away'},
            _ => null,
          };
      final (one, first) = (await tester.runAsync(() => _slack(Directory('${dir.path}/one'), chats: 1, held: 1, answer: answer)))!;
      final (two, second) = (await tester.runAsync(() => _slack(Directory('${dir.path}/two'), chats: 1, held: 1, answer: answer)))!;
      final shown = ValueNotifier<InboxNetwork>(one);
      addTearDown(shown.dispose);
      await pumpScreen(tester, await loadSheet(tester),
          ValueListenableBuilder(valueListenable: shown, builder: (context, n, _) => WorkspaceMembersPage(network: n, workspace: 'T1')), AppState());
      await _heard(tester);
      first.event({'ev': 'presence', 'id': 'U3', 'presence': 'active'});
      await _heard(tester);
      expect(_on(tester, 'U3'), isTrue);
      shown.value = two;
      await _heard(tester);
      expect(_on(tester, 'U3'), isFalse, reason: 'nobody is on there');
      second.event({'ev': 'presence', 'id': 'U3', 'presence': 'active'});
      await _heard(tester);
      expect(_on(tester, 'U3'), isTrue);
      one.dispose();
      two.dispose();
      await tester.pumpWidget(const SizedBox());
    });

    test('a name and a picture are in the chats\' rows with the next word of who is on, and told of once', () async {
      final (n, helper) = await _slack(dir, chats: 2, held: 1, answer: (r) => switch (r['op']) {
            'channel_members' => {
                'members': [
                  {'id': 'U2', 'name': 'Jo Bloggs', 'handle': 'jo', 'avatar': 'jo.png'},
                ],
                'next': '',
              },
            'profile' => {'id': 'U3', 'name': 'Sam Lee', 'handle': 'sam', 'avatar': 'sam.png'},
            'presence' => {for (final w in r['who'] as List) '$w': 'away'},
            _ => null,
          });
      addTearDown(n.dispose);
      // Two direct messages with people Slack has named by their ids alone.
      for (final (chat, who) in const [('T1-D8', 'U2'), ('T1-D9', 'U3')]) {
        helper.event({'ev': 'chat', 'id': chat, 'group': false, 'team': 'T1', 'kind': 'dm', 'members': [{'id': who}], 'last': _t0});
      }
      await settle();
      (String, String?) row(String chat) {
        final c = n.shownChats.singleWhere((c) => c.id == chat);
        return (c.title, c.avatar);
      }

      expect([row('T1-D8'), row('T1-D9')], [('Slack chat', null), ('Slack chat', null)]);
      var general = 0;
      n.addListener(() => general++);
      // As a channel's members page asks: who they are, then which of them are on.
      await n.channelMembers('T1-C1');
      expect(general, 0, reason: 'told with the word of who is on, not at once: a mention asks for people at each letter');
      await n.presence('T1', ['U2']);
      expect(row('T1-D8'), ('Jo Bloggs', 'jo.png'));
      // Someone's profile, then any word of who is on, one already held too.
      await n.profile('T1', 'U3');
      helper.event({'ev': 'presence', 'id': 'U2', 'presence': 'away'});
      await settle();
      expect(row('T1-D9'), ('Sam Lee', 'sam.png'));
      expect(general, 2);
      // The same again brings nothing new to a row, and the network is not told of it (before: twice more).
      await n.channelMembers('T1-C1');
      await n.profile('T1', 'U3');
      await n.presence('T1', ['U2', 'U3']);
      helper.event({'ev': 'presence', 'id': 'U2', 'presence': 'active'});
      await settle();
      perf('convlist1', 'whole-network notifications when a members page and a profile already seen are asked for again and someone comes on', general - 2, 'notifications');
      expect(general, 2);
    });

    testWidgets('a picture brought by a channel\'s members is drawn in the list of conversations', (tester) async {
      final picture = File('${dir.path}/jo.png')..writeAsBytesSync(base64Decode(_pixel));
      final (n, helper) = (await tester.runAsync(() => _slack(dir, chats: 3, held: 1, answer: (r) => switch (r['op']) {
            'channel_members' => {
                'members': [
                  {'id': 'U2', 'name': 'Jo Bloggs', 'handle': 'jo', 'avatar': picture.path},
                ],
                'next': '',
              },
            'presence' => {for (final w in r['who'] as List) '$w': 'away'},
            // Nothing for `who`, which each row without a picture asks: it could not be had then.
            _ => null,
          })))!;
      helper.event({'ev': 'chat', 'id': 'T1-D9', 'title': 'Jo Bloggs', 'group': false, 'team': 'T1', 'kind': 'dm', 'members': [{'id': 'U2', 'name': 'Jo Bloggs'}], 'last': _t0 + 9000});
      await tester.runAsync(settle);
      final was = Inbox.instance;
      Inbox.instance = Inbox.of([n]);
      addTearDown(() => Inbox.instance = was);
      ListPhone(const []).install();
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), AppState());
      String? drawn() => tester.widgetList<InboxChatRow>(find.byType(InboxChatRow)).singleWhere((w) => w.chat.id == 'T1-D9').chat.avatar;
      expect(drawn(), isNull);
      await tester.runAsync(() async {
        await n.channelMembers('T1-C1');
        await n.presence('T1', ['U2']);
      });
      await _heard(tester);
      expect(drawn(), picture.path);
      n.dispose();
      await tester.pumpWidget(const SizedBox());
    });
  });

  // Each word of who is on told the whole network once, and so brought to the screen what had been learnt where nobody is
  // told of it. The next word still does, where there is any.
  group('convlist1: what is learnt where nobody is told', () {
    Map<String, Object?> said(String id, String from, {int at = 0, String text = 'Hello', List<Object?> media = const []}) =>
        {'ev': 'message', 'chat': 'T1-D0', 'group': false, 'id': id, 'from': from, 'name': '', 'mine': false, 'ts': _t0 + at, 'text': text, 'media': media};
    Map<String, Object?> picture(String url) => {'mime': 'image/png', 'name': '$url.png', 'width': 40, 'height': 30, 'pointer': {'url': url}};

    test('a name is told with the next word, once; a picture on the disk already and a file that could not be had are not', () async {
      final (n, helper) = await _slack(dir, chats: 1, held: 0, answer: (r) => switch (r['op']) {
            'search' => {
                'messages': [
                  {'chat': 'T1-D0', 'id': '0.1', 'from': 'U2', 'name': 'Jo Bloggs', 'ts': _t0 - 1000, 'text': 'Long ago'},
                ],
              },
            // A page that has nothing but what is held, with the name this time.
            'history' => {
                'messages': [
                  {...said('1.2', 'U3', at: 2000), 'name': 'Sam Lee'},
                ],
              },
            'download' => throw StateError('That file is gone'),
            _ => null,
          });
      addTearDown(n.dispose);
      helper.event(said('1.1', 'U2', at: 1000));
      helper.event(said('1.2', 'U3', at: 2000));
      helper.event(said('1.3', 'U3', at: 3000, media: [picture('here')]));
      helper.event(said('1.4', 'U3', at: 4000, media: [picture('gone')]));
      await settle();
      InboxMessage held(String id) => n.messagesOf('T1-D0').singleWhere((m) => m.id == id);
      var general = 0, on = false;
      n.addListener(() => general++);
      Future<int> toldByAWord() async {
        final before = general;
        on = !on;
        helper.event({'ev': 'presence', 'id': 'U9', 'presence': on ? 'active' : 'away'});
        await settle();
        return general - before;
      }

      Future<void> learn(String what, Future<void> Function() how, {bool told = true}) async {
        final before = general;
        await how();
        await settle();
        expect(general, before, reason: '$what: nobody is told');
        expect(await toldByAWord(), told ? 1 : 0, reason: '$what: with the next word of who is on');
        expect(await toldByAWord(), 0, reason: '$what: once');
      }

      expect((held('1.1').sender, held('1.2').sender, held('1.3').media.single.path), ('', '', null));
      await learn('a name with a search', () => n.search('T1', 'ago'));
      expect(held('1.1').sender, 'Jo Bloggs');
      await learn('a name with a page of history', () => n.load('T1-D0'));
      expect(held('1.2').sender, 'Sam Lee');
      final here = held('1.3').media.single.fileId;
      final file = File('${dir.path}/files/$here.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(base64Decode(_pixel));
      // What draws a picture waits for its file itself (below), and asks again as it is drawn again.
      await learn('a picture on the disk already', () => n.fileOf(here), told: false);
      expect(held('1.3').media.single.path, file.path);
      await learn('a file that could not be had', () => n.fileOf(held('1.4').media.single.fileId), told: false);
      expect(n.error, 'That file is gone');
    });

    test('signed out of and in again, what is known is counted anew', () async {
      final (n, helper) = await _slack(dir, chats: 1, held: 0, answer: (r) => r['op'] == 'search'
          ? {
              'messages': [
                {'chat': 'T1-D0', 'id': '0.1', 'from': 'U2', 'name': 'Jo Bloggs', 'ts': _t0 - 1000, 'text': 'Long ago'},
              ],
            }
          : null);
      addTearDown(n.dispose);
      // One name known at the last word of who is on, and one again at the first word after.
      helper.event({...said('1.1', 'U3'), 'name': 'Sam Lee'});
      helper.event({'ev': 'presence', 'id': 'U9', 'presence': 'active'});
      await settle();
      await n.signOut();
      helper.event({'ev': 'linked', 'me': 'U1', 'name': 'Matt'});
      await settle();
      helper.event(said('1.2', 'U2', at: 1000));
      await settle();
      expect(n.messagesOf('T1-D0').single.sender, '');
      var general = 0;
      n.addListener(() => general++);
      await n.search('T1', 'ago');
      await settle();
      expect(general, 0);
      helper.event({'ev': 'presence', 'id': 'U9', 'presence': 'active'});
      await settle();
      expect(general, 1);
      expect(n.messagesOf('T1-D0').single.sender, 'Jo Bloggs');
    });

    testWidgets('a picture on the disk already, scrolled to in the open chat, is drawn as it is found', (tester) async {
      final (n, helper) = (await tester.runAsync(() => _slack(dir, chats: 1, held: 0)))!;
      final was = Inbox.instance;
      Inbox.instance = Inbox.of([n]);
      addTearDown(() => Inbox.instance = was);
      ListPhone(const []).install();
      // Above the screen as the chat opens, and far from the oldest, where the page asks for more and is built anew.
      for (var i = 0; i < 100; i++) {
        helper.event(said('1.${i.toString().padLeft(3, '0')}', 'U2', at: i * 1000, text: i == 40 ? '' : 'Line $i', media: [if (i == 40) picture('here')]));
      }
      await tester.runAsync(settle);
      await tester.runAsync(() => n.load('T1-D0', older: true));
      expect(n.hasOlder('T1-D0'), isFalse);
      final here = n.messagesOf('T1-D0').singleWhere((m) => m.media.isNotEmpty).media.single.fileId;
      File('${dir.path}/files/$here.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(base64Decode(_pixel));
      await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: n, chatId: 'T1-D0'), AppState());
      await _heard(tester);
      final shown = find.byType(InboxMediaView), drawn = find.descendant(of: shown, matching: find.byType(Image));
      expect(shown, findsNothing);
      final list = tester.widget<ChatListView>(find.byType(ChatListView)).controller!;
      for (var i = 0; i < 60 && shown.evaluate().isEmpty; i++) {
        list.jumpTo(list.position.pixels + 300);
        await _heard(tester);
      }
      expect(shown, findsOneWidget);
      await _heard(tester);
      expect(drawn, findsOneWidget, reason: 'with no word from anybody');
      n.dispose();
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('lens-state7: the alerts\' look at a network\'s chats', () {
    test('one new message among 200 chats: keys written out, and what is told and taken away', () async {
      final (n, helper) = await _slack(dir, held: 2);
      addTearDown(n.dispose);
      final told = <InboxAlert>[], cancelled = <String>[];
      InboxAlerts(notify: told.add, cancel: cancelled.add, keepAlive: (_) {}, inFront: () => false).watch(Inbox.of([n]));
      final soon = DateTime.now().millisecondsSinceEpoch + 60000;
      InboxAlerts.debugKeys = 0;
      helper.event({'ev': 'message', 'chat': 'T1-D5', 'group': false, 'id': '1963200000.000001', 'from': 'U9', 'name': 'Nia', 'mine': false, 'ts': soon, 'text': 'Are you about?', 'media': const <Object?>[]});
      await settle();
      final forNew = InboxAlerts.debugKeys;
      perf('lens-state7', 'alert keys written out for one new message among 200 chats', forNew, 'strings');
      expect(told.map((a) => (a.key, a.title, a.body, a.count)), [('slack:T1-D5\u001e1963200000.000001', 'Person 5', 'Are you about?', 1)]);
      expect(cancelled, isEmpty);
      // Read in Slack's own app: the notification goes, by the name it was told under.
      InboxAlerts.debugKeys = 0;
      helper.event({'ev': 'receipt', 'chat': 'T1-D5', 'from': 'U1', 'id': '1963200000.000001', 'kind': 'read'});
      await settle();
      final forRead = InboxAlerts.debugKeys;
      perf('lens-state7', 'alert keys written out for one chat read among 200', forRead, 'strings');
      // Before: 200 each, one for every chat looked at.
      expect((forNew, forRead), (1, 1));
      expect(n.chatById('T1-D5')!.unread, 0);
      expect(cancelled, ['slack:T1-D5\u001e1963200000.000001']);
      expect(told, hasLength(1));
    });
  });

  // Not made (see the batch's report): handing the whole store to another isolate, as KeptWriter does, copies every
  // map and list of it on the calling thread first, so it saves only a part of the time, and less the bigger the store
  // (compiled ahead of time, noisy: two thirds of it at 0.6 to 2.5 MB of messages, a tenth at 12 MB). This keeps the
  // measurement, and what a timed save writes.
  group('lens-state2: the kept store of a helper\'s account', () {
    test('a timed save of 200 chats of 200 messages: what it writes, and what handing it to another isolate would cost', () async {
      final after = AccountHelper.saveAfter, within = AccountHelper.saveWithin;
      AccountHelper.saveAfter = const Duration(milliseconds: 150);
      AccountHelper.saveWithin = const Duration(minutes: 5);
      addTearDown(() {
        AccountHelper.saveAfter = after;
        AccountHelper.saveWithin = within;
      });
      final (n, helper) = await _slack(dir, held: 200);
      addTearDown(n.dispose);
      final file = File('${dir.path}/chats.json');
      expect(file.existsSync(), isFalse, reason: 'changes kept coming until now');
      for (var i = 0; i < 1000 && !file.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final timed = file.readAsBytesSync();
      perf('lens-state2', 'size of the file one timed save writes, all of it made into JSON on the calling thread (200 chats x 200 messages)', timed.length, 'bytes');
      final kept = jsonDecode(utf8.decode(timed)) as Map;
      expect((kept['chats'] as Map).length, 200);
      expect(((kept['messages'] as Map)['T1-D199'] as List).length, 200);
      expect((((kept['messages'] as Map)['T1-D199'] as List).last as Map)['text'], 'Message 199 of chat 199, with a few more words to make it a line.');
      expect(kept.keys, ['chats', 'workspaces', 'messages', 'names', 'avatars']);
      // The same again written at once (a chat said as it is changes nothing): byte for byte the same.
      helper.event({'ev': 'chat', 'id': 'T1-D5', 'team': 'T1', 'kind': 'dm'});
      await settle();
      n.flush();
      expect(sha256.convert(file.readAsBytesSync()), sha256.convert(timed));
      expect(File('${file.path}.tmp').existsSync(), isFalse);

      // A noisy timing, 9 runs: making that file's JSON and its bytes here, against handing the same maps to another
      // isolate (the time until the hand-over returns, which is the copying; the isolate then makes them).
      final snapshot = <String, Object?>{
        'chats': {for (final e in (kept['chats'] as Map).entries) '${e.key}': (e.value as Map).cast<String, Object?>()},
        'workspaces': kept['workspaces'],
        'messages': {for (final e in (kept['messages'] as Map).entries) '${e.key}': [for (final m in e.value as List) (m as Map).cast<String, Object?>()]},
        'names': kept['names'],
        'avatars': kept['avatars'],
      };
      final here = <int>[], handed = <int>[];
      for (var i = 0; i < 9; i++) {
        final a = Stopwatch()..start();
        final bytes = utf8.encode(jsonEncode(snapshot)).length;
        here.add(a.elapsedMicroseconds);
        final b = Stopwatch()..start();
        final aside = _encodedAside(snapshot);
        handed.add(b.elapsedMicroseconds);
        expect(await aside, bytes);
        expect(bytes, timed.length);
      }
      perf('lens-state2', 'NOISY median time on the calling thread to make that file\'s JSON and bytes', _median(here), 'ms');
      perf('lens-state2', 'NOISY median time on the calling thread to hand the same maps to another isolate', _median(handed), 'ms');
      perf('lens-state2', 'NOISY least time on the calling thread to make that file\'s JSON and bytes', _least(here), 'ms');
      perf('lens-state2', 'NOISY least time on the calling thread to hand the same maps to another isolate', _least(handed), 'ms');
    });
  });
}
