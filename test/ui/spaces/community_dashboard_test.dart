// A dashboard for one Slack workspace, Discord server or circle (lib/ui/spaces/community_dashboard.dart): it reads only from
// its own community, and is added, laid out and removed apart from Home's.
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/chat/scheduled.dart';
import 'package:ghost_messaging/sms.dart' show Sms;
import 'package:ghost_messaging/tldr/dashboard.dart';
import 'package:ghost_messaging/ui/circles/circle_screen.dart';
import 'package:ghost_messaging/ui/spaces/community_dashboard.dart' show CommunityDashboardRow;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxChatScreen;
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind;

import '../../inbox/inbox_account_helper_test.dart' as fake show FakeHelper, msg, settle;
import '../../support/circle_records.dart';
import '../../support/drawn_ink.dart';
import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart' show FakeHub, FakeRoute;
import '../../support/space_store.dart';

Finder _key(String id) => find.byKey(ValueKey(id));

Future<void> _press(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await settle(tester);
}

Future<Circle> _circle(String digit) async {
  final circle = Circle(seed: digit * 64, owner: '', manifest: CircleManifest(
    owner: '', version: 1, name: 'Library $digit', spaces: [
      CircleSpace(seed: '${digit}a' * 32, name: 'fiction', kind: SpaceKind.text),
      CircleSpace(seed: '${digit}b' * 32, name: 'poetry', kind: SpaceKind.text, order: 1),
    ],
  ));
  await Circles.instance.join(circle);
  final keys = NetKeys.generate();
  for (final space in circle.channels) {
    final store = MemoryHangoutStore()
      ..keepRoster(space.chatRoom, Roster.first(space.owner, kind: SpaceKind.text))
      ..keepMessages(space.chatRoom, [
        HangoutMessage(id: '1', from: 'reader', name: 'Kim', text: 'Book for ${circle.name} ${space.name}',
            at: DateTime.now().millisecondsSinceEpoch),
      ]);
    Voice.instance.putHangout(HangoutRoom(channel: space, route: FakeRoute(FakeHub(), keys.id),
        name: 'Me', signer: KeysSigner(keys), store: store));
  }
  return circle;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(rootBundle.load('assets/fonts/InterVariable-latin.ttf'));
    await loader.load();
  });
  late ListPhone phone;
  late AppState app;
  late Directory folder;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('community-dashboard');
    phone = ListPhone([])..install();
    Inbox.instance = Inbox.of([]);
    app = AppState()..setFlag('summaries', false)..setFlag(tldrChoice, false)..set(NavStyle.pref, NavStyle.rail.name);
    Voice.instance.clearRead();
  });
  tearDown(() async {
    Scheduled.instance.reset();
    Inbox.instance = null;
    Voice.instance.clearHangouts();
    Voice.instance.clearRead();
    await Circles.instance.clear();
    folder.deleteSync(recursive: true);
  });

  Future<(AccountHelper, fake.FakeHelper)> connected(HelperService service, {int elsewhere = 1}) async {
    final slack = service == slackService;
    final now = DateTime.now().millisecondsSinceEpoch;
    Map<String, Object?> channel(String id, {String team = '100', int mentions = 0, bool muted = false, bool joined = true, bool archived = false}) =>
        {'id': id, 'team': team, 'title': id == 'other0' ? '#general' : '#$id', 'name': id == 'other0' ? 'general' : id, 'kind': 'channel', 'group': true,
         'last': now - (team == '100' ? 1000 : 0), 'snippet': 'Update in $id', 'member': joined,
         'archived': archived, 'mentions': mentions, 'unread': 2, 'muted': muted};
    final helper = fake.FakeHelper()..linked = true;
    helper.answer = (request) => switch (request['op']) {
      'workspaces' => [
        {'id': '100', 'name': 'North', 'me': 'u1'},
        {'id': '200', 'name': 'South', 'me': 'u2'},
      ],
      'chats' => [
        channel('general', mentions: 1),
        channel('muted', muted: true),
        channel('not-joined', joined: false),
        channel('archived', archived: true),
        {'id': 'dm', if (slack) 'team': '100', 'title': 'Jo', 'kind': 'dm', 'last': now, 'snippet': 'Meeting', 'unread': 1},
        for (var i = 0; i < elsewhere; i++) channel('other$i', team: '200'),
      ],
      'channels' => [],
      'voice_channels' => [
        {'id':'stage','name':'Talk ${request['team']}','people':[
          {'id':'p1','name':'Sam','streaming':true},
        ]},
        {'id':'locked','name':'Staff only','can_connect':false,'people':[{'id':'p2','name':'Jo'}]},
      ],
      _ => null,
    };
    final n = AccountHelper(service, link: () async => helper.lines, folder: '${folder.path}/${service.id}');
    await n.start(app);
    await fake.settle();
    addTearDown(n.dispose);
    return (n, helper);
  }

  for (final service in [slackService, discordService]) {
    test('${service.id} filters before the day limit and keeps reads and schedules local', () async {
      final (n, helper) = await connected(service, elsewhere: TldrDay.most + 1);
      final scope = TldrScope.workspace(n, n.workspaces.first);
      final ids = ['general', if (service == slackService) 'dm'];
      // Slack needs a received message ID as its read cursor. A sidebar
      // snippet on its own is enough to preview, but can't advance the cursor.
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final id in ids) {
        helper.event({...fake.msg(id, '1700000001.000000', 'New in $id', ts: now), 'group': id == 'general'});
      }
      await fake.settle();
      final day = TldrDay(app: app, scope: scope)..start();
      addTearDown(day.dispose);
      expect(day.reading, isFalse);
      expect(day.cards.map((c) => (c.opens as InboxChat).id), ids);
      expect(day.cards.first.mentioned, isTrue);
      expect(day.cards.first.unread, 3);
      expect(phone.lots, isEmpty);
      expect(helper.ops, isNot(contains('read')));
      expect(helper.ops, isNot(contains('history')));
      bool scheduled(String target) => day.includes((id: 's', revision: 0, kind: 'inbox', target: target, text: '', at: 0, who: '', stuck: false, problem: null));
      expect(scheduled('${n.id}:general'), isTrue);
      expect(scheduled('${n.id}:other0'), isFalse);
      expect(scheduled('${n.id}:dm'), service == slackService);
      expect(scheduled('elsewhere:general'), isFalse);
      expect(await day.markRead(day.cards), isTrue);
      final reads = helper.asked.where((m) => m['op'] == 'read');
      expect(reads.map((m) => m['to']), ids);
      expect(reads.map((m) => m['upto']), everyElement('1700000001.000000'));
      expect(day.cards.where((c) => c.missed), isEmpty);
      if (service == discordService) {
        n.setSynced('100', false);
        await Future<void>.delayed(TldrDay.settle + const Duration(milliseconds: 50));
        expect(day.cards, isEmpty);
        expect(scheduled('${n.id}:general'), isFalse);
      }
    });
  }

  test('Slack thread mentions follow their channel source and read only that thread', () async {
    final (network, helper) = await connected(slackService);
    final scope = TldrScope.workspace(network, network.workspaces.last);
    const channel = 'other0', root = '1700000001.000000', reply = '1700000002.000000';
    final now = DateTime.now().millisecondsSinceEpoch;
    helper.event({...fake.msg(channel, root, 'Build ready', ts: now), 'group': true});
    helper.event({
      ...fake.msg(channel, reply, 'Please review', ts: now + 1),
      'thread': root, 'group': true, 'mentions': ['u2'],
    });
    await fake.settle();
    final day = TldrDay(app: app, scope: scope)..start();
    addTearDown(day.dispose);
    final thread = day.cards.singleWhere((c) => c.mentioned);
    expect(thread.message?.thread, root);
    expect(thread.mention?.text, 'Please review');
    expect(day.cards, hasLength(2));
    day.setSources({channel: false});
    expect(day.cards, isEmpty);
    day.setSources({channel: true});
    expect(await day.markRead([thread]), isTrue);
    expect(helper.ops, isNot(contains('read')));
    final action = helper.asked.singleWhere((m) => m['op'] == 'thread_read');
    expect((action['to'], action['target'], action['upto']), (channel, root, reply));
    expect(day.cards.singleWhere((c) => c.missed).message?.id, root);
  });

  test('one card and read action per space, without touching another circle', () async {
    final a = await _circle('1'), b = await _circle('2');
    await pumpEventQueue();
    final scope = TldrScope.circle(a);
    final day = TldrDay(app: app, scope: scope)..start();
    addTearDown(day.dispose);
    expect(day.cards.map((c) => c.key), unorderedEquals(a.channels.map((v) => 'space:${v.seed}')));
    expect(day.cards.every((c) => c.missed && c.replyKey == c.key), isTrue);
    expect(day.cards.first.transcript(), isNot(contains(b.name)));
    expect(await day.markRead([day.cards.first]), isTrue);
    expect(Circles.instance.unread(a), 1);
    expect(Circles.instance.unread(b), 2);
    expect(phone.lots, isEmpty);
    await Circles.instance.clear();
    await Future<void>.delayed(TldrDay.settle + const Duration(milliseconds: 50));
    expect(day.cards, isEmpty);
  });

  test('dashboard and source choices survive reload, with separate keys for each network and circle', () async {
    final (slack, _) = await connected(slackService);
    final (discord, _) = await connected(discordService);
    final a = TldrScope.workspace(slack, slack.workspaces.first);
    final b = TldrScope.workspace(discord, discord.workspaces.first);
    final circle = await _circle('4');
    final c = TldrScope.circle(circle);
    final d = TldrScope.circle(await _circle('5'));
    await pumpEventQueue();
    for (final scope in [a, c]) {
      scope.setEnabled(app, true);
      final day = TldrDay(app: app, scope: scope)..start();
      day.setSources({day.sources.first.id: false});
      expect(day.cards, hasLength(1));
      day.dispose();
    }
    await Sms.instance.prefsWritten();
    final reloaded = AppState();
    await reloaded.load();
    for (final scope in [a, b, c, d]) {
      final day = TldrDay(app: reloaded, scope: scope)..start();
      final customized = scope == a || scope == c;
      expect(scope.enabled(reloaded), customized);
      expect(day.sources.where((s) => !day.shown(s)), hasLength(customized ? 1 : 0));
      day.dispose();
    }
    expect(phone.prefs.toString(), isNot(contains(circle.seed)));
    expect(phone.prefs.toString(), isNot(contains(circle.channels.first.seed)));
  });

  testWidgets('a custom feed opens the matching Slack reply in its parent thread', (tester) async {
    final (network, helper) = (await tester.runAsync(() async {
      final (n, helper) = await connected(slackService);
      final now = DateTime.now().millisecondsSinceEpoch;
      helper.event({...fake.msg('other0', '1700000001.000000', 'Build ready', ts: now), 'group': true});
      helper.event({
        ...fake.msg('other0', '1700000002.000000', 'Please review', ts: now + 1),
        'thread': '1700000001.000000', 'group': true, 'mentions': ['u2'],
      });
      await fake.settle();
      return (n, helper);
    }))!;
    Inbox.instance = Inbox.of([network]);
    final scope = TldrScope.workspace(network, network.workspaces.last);
    app.set('${TldrLayout.preference}:${scope.key}', '[["feed",0,0,12,6,{"keywords":"review"}]]');
    await pumpScreen(tester, await loadSheet(tester), TldrDashboard.forScope(scope), app, size: const Size(1200, 840));
    await settle(tester);
    expect(find.textContaining('Build ready'), findsNothing);
    expect(helper.ops, isNot(contains('thread_read')));
    await _press(tester, find.textContaining('Please review'));
    final page = tester.widget<InboxChatScreen>(find.byType(InboxChatScreen));
    expect((page.chatId, page.showMessage, page.showRoot), ('other0', '1700000002.000000', '1700000001.000000'));
    // Opening the real thread schedules the account's deferred save of the read receipt.
    await tester.pump(const Duration(seconds: 10));
    expect(helper.asked.where((op) => op['op'] == 'thread_read').last['target'], page.showRoot);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Live now and custom feeds only surface permitted channels of this Discord server', (tester) async {
    final (n, helper) = (await tester.runAsync(() => connected(discordService)))!;
    Inbox.instance = Inbox.of([n]);
    final scope = TldrScope.workspace(n, n.workspaces.first);
    final layout = '[["live",0,0,6,6],["feed",6,0,6,6],["feed-1",0,6,12,5,{"sources":["inbox:discord:other0"]}]]';
    app.set('${TldrLayout.preference}:${scope.key}', layout);
    await pumpScreen(tester, await loadSheet(tester), TldrDashboard.forScope(scope), app, size: const Size(1200, 870));
    await settle(tester);
    expect(find.textContaining('Talk 100'), findsOneWidget);
    expect(find.textContaining('Talk 200'), findsNothing);
    expect(find.text('Staff only'), findsNothing);
    expect(find.text('Sam'), findsOneWidget);
    expect(find.text('Join'), findsOneWidget);
    expect(find.textContaining('Update in general'), findsOneWidget);
    expect(find.textContaining('Update in muted'), findsNothing);
    expect(find.textContaining('Update in other'), findsNothing);
    expect(find.text('No matching messages'), findsOneWidget);
    expect(helper.asked.where((r) => r['op'] == 'voice_channels').map((r) => r['team']), ['100']);
    await _press(tester, _key('tldr-sources'));
    await _press(tester, _key('tldr-source-general'));
    await _press(tester, _key('tldr-sources-save'));
    expect(find.textContaining('Update in general'), findsNothing);
    expect(find.text('No matching messages'), findsNWidgets(2));
    expect(helper.ops, isNot(contains('read')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Slack menu adds, removes and restores a layout independent of Home and the other workspace', (tester) async {
    final (n, helper) = (await tester.runAsync(() => connected(slackService)))!;
    Inbox.instance = Inbox.of([n]);
    final a = TldrScope.workspace(n, n.workspaces.first);
    final b = TldrScope.workspace(n, n.workspaces.last);
    final home = TldrLayout.daily.removeSlot(TldrWidget.mentions.name).encode();
    app.set(TldrLayout.preference, home);
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), app, size: const Size(1440, 920), platform: 'desktop');
    final shell = AppShellState.live!;
    shell.openWorkspace(n, a.workspace!);
    await settle(tester);
    await _press(tester, _key('workspace-title'));
    await _press(tester, find.text('Add TL;DR dashboard'));
    expect(a.enabled(app), isTrue);
    expect(b.enabled(app), isFalse);
    expect(_key('tldr-row-${a.key}'), findsOneWidget);
    expect(_key('tldr-dashboard-${a.key}'), findsOneWidget);
    expect(_key('tldr-widget-mentions'), findsOneWidget);
    expect(_key('tldr-switch'), findsNothing);
    expect(_key('tldr-tile-circle'), findsNothing);
    expect(_key('tldr-widget-dms'), findsOneWidget);
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/community-slack.png');
    await _press(tester, _key('tldr-sources'));
    expect(_key('tldr-source-muted'), findsNothing);
    expect(_key('tldr-source-other0'), findsNothing);
    await _press(tester, _key('tldr-source-general'));
    await _press(tester, _key('tldr-sources-save'));
    expect(_key('tldr-card-net:slack:general'), findsNothing);
    expect(_key('tldr-card-net:slack:dm'), findsOneWidget);
    await _press(tester, _key('tldr-edit'));
    await _press(tester, _key('tldr-remove-dms'));
    await _press(tester, _key('tldr-save'));
    await Sms.instance.prefsWritten();
    final reloaded = AppState();
    await reloaded.load();
    expect(TldrLayout.decode(reloaded.choice('${TldrLayout.preference}:${a.key}', '')).has(TldrWidget.dms), isFalse);
    expect(reloaded.choice(TldrLayout.preference, ''), home);
    expect(app.choice(TldrLayout.preference, ''), home);
    expect(tldrChosen(app), isFalse);
    expect(_key('tldr-widget-dms'), findsNothing);
    await _press(tester, _key('workspace-title'));
    await _press(tester, find.text('Remove TL;DR dashboard'));
    expect(_key('tldr-row-${a.key}'), findsNothing);
    expect(find.byType(TldrDashboard), findsNothing);
    await _press(tester, _key('workspace-title'));
    await _press(tester, find.text('Add TL;DR dashboard'));
    expect(_key('tldr-widget-dms'), findsNothing);
    helper.asked.clear();
    b.setEnabled(app, true);
    shell.openWorkspace(n, b.workspace!);
    await settle(tester);
    expect(_key('tldr-widget-dms'), findsOneWidget);
    expect(_key('tldr-dashboard-${a.key}'), findsNothing);
    expect(_key('tldr-dashboard-${b.key}'), findsOneWidget);
    expect(helper.ops, isNot(contains('read')));
    shell.openWorkspace(n, a.workspace!);
    await settle(tester);
    expect(_key('tldr-widget-dms'), findsNothing);
    expect(_key('tldr-card-net:slack:general'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  // Home's TL;DR is on unless switched off, and fills an empty pane: with nothing opened in the community's place,
  // removing its dashboard only seemed to swap one TL;DR for another.
  testWidgets("a workspace's dashboard is removed from its row or its page, with Home's TL;DR on", (tester) async {
    final (n, _) = (await tester.runAsync(() => connected(slackService)))!;
    Inbox.instance = Inbox.of([n]);
    app.setFlag(tldrChoice, true);
    final scope = TldrScope.workspace(n, n.workspaces.first)..setEnabled(app, true);
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), app, size: const Size(1440, 920), platform: 'desktop');
    AppShellState.live!.openWorkspace(n, scope.workspace!);
    await settle(tester);

    String shown() => tester.widget<InboxChatScreen>(find.byType(InboxChatScreen)).chatId;
    void removed() {
      expect(scope.enabled(app), isFalse);
      expect(_key('tldr-row-${scope.key}'), findsNothing);
      expect(find.byType(TldrDashboard), findsNothing);
      // What it opens on without a dashboard: a conversation of its own, the other workspace's left alone.
      expect(shown(), isIn(['dm', 'general']));
    }

    await tester.tap(_key('tldr-row-${scope.key}'), buttons: kSecondaryButton);
    await settle(tester);
    await _press(tester, find.text('Remove TL;DR dashboard'));
    removed();

    await _press(tester, _key('workspace-title'));
    await _press(tester, find.text('Add TL;DR dashboard'));
    expect(_key('tldr-dashboard-${scope.key}'), findsOneWidget);
    await _press(tester, _key('tldr-more'));
    await _press(tester, find.text('Remove TL;DR dashboard'));
    removed();

    await _press(tester, _key('workspace-title'));
    await _press(tester, find.text('Add TL;DR dashboard'));
    await _press(tester, _key('workspace-title'));
    await _press(tester, find.text('Remove TL;DR dashboard'));
    removed();

    // With a conversation open beside the list, that conversation stays.
    final open = shown();
    scope.setEnabled(app, true);
    await settle(tester);
    await tester.tap(_key('tldr-row-${scope.key}'), buttons: kSecondaryButton);
    await settle(tester);
    await _press(tester, find.text('Remove TL;DR dashboard'));
    removed();
    expect(shown(), open);
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
  });

  testWidgets("a circle's dashboard is removed from its row, with Home's TL;DR on", (tester) async {
    final circle = await _circle('8');
    app.setFlag(tldrChoice, true);
    final scope = TldrScope.circle(circle)..setEnabled(app, true);
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), app, size: const Size(1440, 920), platform: 'desktop');
    final shell = AppShellState.live!;
    shell.openCircle(circle);
    await settle(tester);
    expect(_key('tldr-dashboard-${scope.key}'), findsOneWidget);
    await tester.tap(_key('tldr-row-${scope.key}'), buttons: kSecondaryButton);
    await settle(tester);
    await _press(tester, find.text('Remove TL;DR dashboard'));
    expect(scope.enabled(app), isFalse);
    expect(_key('tldr-row-${scope.key}'), findsNothing);
    expect(find.byType(TldrDashboard), findsNothing);
    expect(shell.pageOpen, isTrue);
    expect(shell.circleOpen, isTrue);
    expect(tester.takeException(), isNull);
    // The space it opens on asks for what was said in it.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets("on a phone a dashboard is removed by holding its row, or from its page", (tester) async {
    final circle = await _circle('9');
    final scope = TldrScope.circle(circle)..setEnabled(app, true);
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), app, size: const Size(375, 820));
    AppShellState.live!.openCircle(circle);
    await settle(tester);
    await tester.longPress(_key('tldr-row-${scope.key}'));
    await settle(tester);
    await _press(tester, find.text('Remove TL;DR dashboard'));
    expect(scope.enabled(app), isFalse);
    expect(_key('tldr-row-${scope.key}'), findsNothing);

    scope.setEnabled(app, true);
    await settle(tester);
    await _press(tester, _key('tldr-row-${scope.key}'));
    expect(_key('tldr-dashboard-${scope.key}'), findsOneWidget);
    await _press(tester, _key('tldr-more'));
    await _press(tester, find.text('Remove TL;DR dashboard'));
    expect(scope.enabled(app), isFalse);
    expect(find.byType(TldrDashboard), findsNothing);
    expect(find.byType(CircleScreen), findsOneWidget);
    expect(_key('tldr-row-${scope.key}'), findsNothing);
    expect(Circles.instance.unread(circle), 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Discord dashboard scopes search, edits and scheduled messages to the active server', (tester) async {
    final (n, helper) = (await tester.runAsync(() => connected(discordService, elsewhere: 15)))!;
    Inbox.instance = Inbox.of([n]);
    final scope = TldrScope.workspace(n, n.workspaces.last)..setEnabled(app, true);
    Scheduled.instance.start(app);
    Future<String> schedule(String target) => Scheduled.instance.add(
        (kind: 'inbox', target: target, who: target), 'Later', DateTime.now().add(const Duration(days: 1)));
    final own = await schedule('discord:other11'), foreign = await schedule('discord:general'), dm = await schedule('discord:dm');
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), app, size: const Size(1360, 880), platform: 'desktop');
    AppShellState.live!.openWorkspace(n, scope.workspace!);
    await settle(tester);
    expect(_key('tldr-widget-dms'), findsNothing);
    expect(_key('tldr-widget-recent'), findsOneWidget);
    expect(_key('tldr-upcoming-$own'), findsOneWidget);
    expect(_key('tldr-upcoming-$foreign'), findsNothing);
    expect(_key('tldr-upcoming-$dm'), findsNothing);
    await _press(tester, _key('tldr-sources'));
    await tester.enterText(find.byType(EditableText).last, 'other11');
    await settle(tester);
    expect(_key('tldr-source-other10'), findsNothing);
    await _press(tester, _key('tldr-source-other11'));
    await _press(tester, _key('tldr-sources-save'));
    expect(_key('tldr-upcoming-$own'), findsNothing);
    await _press(tester, _key('tldr-edit'));
    await _press(tester, _key('tldr-remove-recent'));
    await _press(tester, _key('tldr-save'));
    expect(_key('tldr-widget-recent'), findsNothing);
    expect(helper.ops, isNot(contains('read')));
    expect(tester.takeException(), isNull);
    Scheduled.instance.reset();
  });

  testWidgets('desktop circles open on their own recap, preserve unread spaces and return to Home', (tester) async {
    final first = await _circle('6'), second = await _circle('7');
    final a = TldrScope.circle(first)..setEnabled(app, true);
    final b = TldrScope.circle(second)..setEnabled(app, true);
    app.setFlag(tldrChoice, true);
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), app, size: const Size(1440, 920), platform: 'desktop');
    final shell = AppShellState.live!;
    shell.openCircle(first);
    await settle(tester);
    expect(_key('tldr-dashboard-${a.key}'), findsOneWidget);
    expect(Circles.instance.unread(first), 2);
    await _press(tester, _key('tldr-sources'));
    await _press(tester, find.text('Deselect all'));
    await _press(tester, _key('members-close').last);
    expect(_key('tldr-card-space:${first.channels.first.seed}'), findsOneWidget);
    await _press(tester, _key('tldr-sources'));
    await _press(tester, find.text('Deselect all'));
    await _press(tester, _key('tldr-sources-save'));
    expect(find.text('No sources selected'), findsOneWidget);
    shell.openCircle(second);
    await settle(tester);
    expect(_key('tldr-dashboard-${b.key}'), findsOneWidget);
    expect(_key('tldr-card-space:${second.channels.first.seed}'), findsOneWidget);
    expect(Circles.instance.unread(first), 2);
    expect(Circles.instance.unread(second), 2);
    shell.goHome();
    await settle(tester);
    expect(_key('tldr-dashboard'), findsOneWidget);
    expect(_key('tldr-card-circle:${first.seed}'), findsOneWidget);
    expect(_key('tldr-card-circle:${second.seed}'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('circle dashboard on a phone opens over the list, saves and returns to the list', (tester) async {
    final circle = await _circle('3');
    final scope = TldrScope.circle(circle);
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), app, size: const Size(375, 820));
    AppShellState.live!.openCircle(circle);
    await settle(tester);
    await _press(tester, find.descendant(of: find.byType(CircleScreen), matching: find.text(circle.name)).first);
    await _press(tester, find.text('Add TL;DR dashboard'));
    expect(_key('tldr-dashboard-${scope.key}'), findsOneWidget);
    expect(_key('tldr-widget-recent'), findsOneWidget);
    expect(_key('tldr-widget-dms'), findsNothing);
    expect(_key('tldr-tile-circle'), findsNothing);
    expect(Circles.instance.unread(circle), 2);
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/community-circle.png');
    await _press(tester, _key('tldr-sources'));
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/community-sources.png');
    await _press(tester, _key('tldr-source-${circle.channels.first.room}'));
    await _press(tester, _key('tldr-sources-save'));
    expect(_key('tldr-card-space:${circle.channels.first.seed}'), findsNothing);
    expect(_key('tldr-card-space:${circle.channels.last.seed}'), findsOneWidget);
    await _press(tester, _key('tldr-edit'));
    await _press(tester, _key('tldr-remove-mentions'));
    await _press(tester, _key('tldr-save'));
    await _press(tester, _key('tldr-back'));
    expect(find.byType(TldrDashboard), findsNothing);
    await _press(tester, _key('tldr-row-${scope.key}'));
    expect(_key('tldr-widget-mentions'), findsNothing);
    expect(Circles.instance.unread(circle), 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a standalone circle shortcut opens only its dashboard and leaves unread channels intact', (tester) async {
    final current = await _circle('6'), other = await _circle('7');
    final scope = TldrScope.circle(current)..setEnabled(app, true);
    await pumpScreen(tester, await loadSheet(tester), Center(child: CommunityDashboardRow(scope: scope)), app, size: const Size(1024, 760));
    expect(AppShellState.live, isNull);
    await _press(tester, _key('tldr-row-${scope.key}'));
    expect(_key('tldr-dashboard-${scope.key}'), findsOneWidget);
    expect(_key('tldr-dashboard-${TldrScope.circle(other).key}'), findsNothing);
    expect(Circles.instance.unread(current), 2);
    expect(Circles.instance.unread(other), 2);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(TldrDashboard), findsNothing);
    expect(_key('tldr-row-${scope.key}'), findsOneWidget);
    await _press(tester, _key('tldr-row-${scope.key}'));
    await _press(tester, _key('tldr-edit'));
    await _press(tester, _key('tldr-remove-mentions'));
    await _press(tester, _key('tldr-save'));
    final preference = '${TldrLayout.preference}:${scope.key}';
    final layout = app.choice(preference, '');
    expect(layout, isNotEmpty);
    await _press(tester, _key('tldr-more'));
    await _press(tester, find.text('Remove TL;DR dashboard'));
    expect(find.byType(TldrDashboard), findsNothing);
    expect(scope.enabled(app), isFalse);
    expect(app.choice(preference, ''), layout);
    expect(Circles.instance.unread(current), 2);
    expect(Circles.instance.unread(other), 2);
    await tester.pumpWidget(const SizedBox());
  });
}
