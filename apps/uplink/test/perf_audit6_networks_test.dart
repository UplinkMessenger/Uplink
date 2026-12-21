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
import 'package:ghost_messaging/ui/conversations.dart';
import 'package:ghost_messaging/ui/workspace/workspace_pages.dart' show WorkspaceMembersPage, WorkspacePersonFace;

import 'inbox_account_helper_test.dart' show FakeHelper, settle;
import 'support/list_harness.dart' show ListPhone, loadSheet, pumpScreen;

/// The sixth performance audit, batch "networks" (lib/inbox): what a Slack or Discord presence event costs, how many
/// chats' keys a look at the alerts writes out, and what writing the kept store costs. Each measurement prints
/// `PERF|<finding>|<what>|<number>|<unit>`.
void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

const _acme = {'id': 'T1', 'name': 'Acme', 'domain': 'acme', 'url': 'https://acme.slack.com/', 'me': 'U1', 'my_name': 'Matt', 'connected': true};
const _t0 = 1763200000000;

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
      expect(members, 1);
      expect(await n.presence('T1', ['U2', 'U3']), {'U2': 'active', 'U3': 'away'});
      expect(members, 1, reason: 'the same answer again is no news');
      perf('convlist1', 'whole-network notifications for the same presence answer given twice', general, 'notifications');
      perf('convlist1', 'rise of the network stamp for those two answers', n.stamp - stamp, 'bumps');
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
      Future<void> heard() async {
        await tester.runAsync(settle);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }
      bool on(String who) => tester.widget<WorkspacePersonFace>(find.descendant(of: find.byKey(ValueKey('people-row-$who')), matching: find.byType(WorkspacePersonFace))).active;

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
      perf('lens-state7', 'alert keys written out for one new message among 200 chats', InboxAlerts.debugKeys, 'strings');
      // Before: 200, one for every chat looked at.
      expect(InboxAlerts.debugKeys, 1);
      expect(told.map((a) => (a.key, a.title, a.body, a.count)), [('slack:T1-D5\u001e1963200000.000001', 'Person 5', 'Are you about?', 1)]);
      expect(cancelled, isEmpty);
      // Read in Slack's own app: the notification goes, by the name it was told under.
      InboxAlerts.debugKeys = 0;
      helper.event({'ev': 'receipt', 'chat': 'T1-D5', 'from': 'U1', 'id': '1963200000.000001', 'kind': 'read'});
      await settle();
      perf('lens-state7', 'alert keys written out for one chat read among 200', InboxAlerts.debugKeys, 'strings');
      expect(InboxAlerts.debugKeys, 1);
      expect(n.chatById('T1-D5')!.unread, 0);
      expect(cancelled, ['slack:T1-D5\u001e1963200000.000001']);
      expect(told, hasLength(1));
    });
  });

  // Not made (see the batch's report): handing the whole store to another isolate, as KeptWriter does, copies every
  // map and list of it on the calling thread first, and with a store this size that copy takes the calling thread
  // about as long as making the JSON did. This keeps the measurement, and what a timed save writes.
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
      // The same again written at once (a receipt for nothing changes nothing): byte for byte the same.
      helper.event({'ev': 'receipt', 'chat': 'nowhere', 'from': 'U7', 'id': 'none'});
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
