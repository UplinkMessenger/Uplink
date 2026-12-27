// Searching for people over every linked network at once (lib/inbox/contact_search.dart), in Contacts and in a new
// message. One slow or failing network must not hold back or replace the others' results.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/contact_search.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/chat/compose.dart';
import 'package:ghost_messaging/ui/people/contacts.dart';
import 'package:glacier/glacier.dart' show GlacierPressable, TokenSheet;

import 'inbox_screens_test.dart' show ContactsNetwork, FakeNetwork;
import '../support/list_harness.dart';

class _Lookup extends ContactsNetwork {
  _Lookup(super.id, super.name, [super.people = const []]);

  final queries = <String>[];
  Future<List<InboxContact>> Function(String)? lookup;
  String? hint;
  final remoteQueries = <String>[];
  Future<List<InboxContact>> Function(String)? external;

  @override
  String? get lookupHint => hint;

  @override
  Future<List<InboxContact>> lookupPeople(String query, {String? scope}) async {
    remoteQueries.add(query);
    return external!(query);
  }
  var online = true;

  @override
  InboxState get state => online ? InboxState.ready : InboxState.signedOut;

  @override
  Future<List<InboxContact>> findPeople(String query) {
    queries.add(query);
    return lookup?.call(query) ?? super.findPeople(query);
  }

  @override
  Future<void> signOut() async {
    online = false;
    notifyListeners();
  }
}

void main() {
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(rootBundle.load('assets/fonts/InterVariable-latin.ttf'));
    await loader.load();
  });
  late ListPhone phone;
  late _Lookup telegram, slack;
  const jo = InboxContact(network: 'slack', id: 'U1', name: 'Jo Lane', handle: '@jo.work');
  setUp(() {
    phone = ListPhone(const [])
      ..contacts.add({'name': 'Jo Lane', 'address': '+15551112222'})
      ..install();
    telegram = _Lookup('telegram', 'Telegram', const [
      InboxContact(network: 'telegram', id: '7', name: 'Jo Lane', handle: '@jojotg'),
    ]);
    slack = _Lookup('slack', 'Slack')..lookup = (q) async => [if (contactAnswers(jo, q)) jo];
    Inbox.instance = Inbox.of([telegram, slack]);
  });
  tearDown(() => Inbox.instance = null);

  testWidgets('an empty address book can be searched, changes of scope keep the query, and a tap opens that network', (tester) async {
    final app = AppState();
    await pumpScreen(tester, await loadSheet(tester), const ContactsScreen(), app, size: const Size(950, 760));
    expect(slack.queries, isEmpty);
    expect(find.byKey(const ValueKey('contacts-source-slack')), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '@jo');
    await settle(tester);
    expect(slack.queries, ['@jo']);
    expect(telegram.queries, ['@jo']);
    expect(find.text('Jo Lane'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('contacts-source-slack')));
    await settle(tester);
    expect(find.text('@jo.work'), findsOneWidget);
    for (final view in ['cards', 'networks', 'directory']) {
      await tester.tap(find.byKey(ValueKey('contacts-view-$view')));
      await settle(tester);
      expect(find.text('Jo Lane'), findsOneWidget);
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, '@jo');
      expect(app.choice('contacts_view', ''), view);
    }
    await tester.enterText(find.byType(EditableText), 'work');
    await settle(tester);
    expect(telegram.queries, ['@jo'], reason: 'Slack is the only selected network');
    expect(slack.queries.last, 'work');
    await tester.tap(find.text('Jo Lane'));
    await settle(tester);
    expect(slack.chatsWith, ['U1']);
    expect(telegram.chatsWith, isEmpty);
    expect(phone.threads, isEmpty);
  });

  testWidgets('The Dial-Up contacts switch filters by service and keeps the typed search', (t) async {
    final sheet = await loadSheet(t);
    final bevel = TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
    final app = AppState();
    await pumpScreen(t, bevel, const ContactsScreen(), app, size: const Size(1024, 740));
    await t.enterText(find.byType(EditableText), '@jo');
    await settle(t);
    await t.tap(find.byKey(const ValueKey('contacts-view-networks')));
    await settle(t);
    expect(app.choice('contacts_view', ''), 'networks');
    final heading = find.byWidgetPredicate((w) => w is GlacierPressable && w.semanticLabel == 'Search only Slack');
    await t.tap(heading);
    await settle(t);
    expect(find.text('@jo.work'), findsOneWidget);
    expect(find.text('@jojotg'), findsNothing);
    await t.tap(find.text('Telegram').first);
    await settle(t);
    expect(find.text('@jojotg'), findsOneWidget);
    expect(find.text('@jo.work'), findsNothing);
    expect(t.widget<EditableText>(find.byType(EditableText)).controller.text, '@jo');
  });

  testWidgets('Retry a failed source without hiding results returned by another service', (t) async {
    var offline = true;
    slack.lookup = (q) async {
      if (offline) throw StateError('Disconnected');
      return [jo];
    };
    await pumpScreen(t, await loadSheet(t), const ContactsScreen(), AppState(), size: const Size(960, 760));
    await t.enterText(find.byType(EditableText), '@jo');
    await settle(t);
    expect(find.textContaining('Couldn’t search Slack'), findsOneWidget);
    expect(find.text('Jo Lane'), findsOneWidget);
    offline = false;
    await t.tap(find.text('Try again'));
    await settle(t);
    expect(find.textContaining('Couldn’t search'), findsNothing);
    expect(slack.queries, ['@jo', '@jo']);
    await t.tap(find.byKey(const ValueKey('contacts-source-slack')));
    await settle(t);
    expect(find.text('@jo.work'), findsOneWidget);
    expect(slack.chatsWith, isEmpty);
  });

  testWidgets('a card button opens just that service even when the person has several routes', (tester) async {
    await pumpScreen(tester, await loadSheet(tester), const ContactsScreen(), AppState());
    await tester.tap(find.byKey(const ValueKey('contacts-view-cards')));
    await settle(tester);
    await tester.tap(find.byWidgetPredicate((w) => w is GlacierPressable && w.semanticLabel == 'Message on Telegram'));
    await settle(tester);
    expect(telegram.chatsWith, ['7']);
    expect(slack.chatsWith, isEmpty);
    expect(phone.threads, isEmpty);
  });

  testWidgets('on a phone a network\'s heading reveals its offscreen filter, and a search with no matches can be expanded', (tester) async {
    await pumpScreen(tester, await loadSheet(tester), const ContactsScreen(), AppState(), size: const Size(350, 760));
    await tester.tap(find.byKey(const ValueKey('contacts-view-networks')));
    await settle(tester);
    await tester.enterText(find.byType(EditableText), '@jo');
    await settle(tester);
    final filter = find.byKey(const ValueKey('contacts-source-slack'));
    expect(filter.hitTestable(), findsNothing);
    await tester.tap(find.byWidgetPredicate((w) => w is GlacierPressable && w.semanticLabel == 'Search only Slack'));
    await settle(tester);
    expect(filter.hitTestable(), findsOneWidget);
    telegram.queries.clear();
    await tester.enterText(find.byType(EditableText), 'jojotg');
    await settle(tester);
    expect(telegram.queries, isEmpty);
    await tester.tap(find.text('Search all networks'));
    await settle(tester);
    expect(telegram.queries, ['jojotg']);
    expect(find.text('Jo Lane'), findsWidgets);
  });

  for (final screen in [const ContactsScreen(), const ComposeScreen()]) {
    testWidgets('${screen.runtimeType} sends the query to just the chosen service and waits for a tap to open a DM', (tester) async {
      telegram
        ..hint = 'Name or @username'
        ..external = (_) async => [const InboxContact(network: 'telegram', id: '77', name: 'Nia Rose', handle: '@niarose')];
      slack.hint = 'Choose a workspace';
      await pumpScreen(tester, await loadSheet(tester), screen, AppState());
      await tester.enterText(find.byType(EditableText), '@niarose');
      await settle(tester);
      expect(telegram.remoteQueries, isEmpty);
      await tester.tap(find.byKey(const ValueKey('search-beyond-contacts')));
      await settle(tester);
      await tester.tap(find.text('Telegram').last);
      await settle(tester);
      expect(telegram.remoteQueries, ['@niarose']);
      expect(slack.remoteQueries, isEmpty);
      expect(telegram.chatsWith, isEmpty);
      await tester.tap(find.text('Nia Rose'));
      await settle(tester);
      expect(telegram.chatsWith, ['77']);
    });
  }

  testWidgets('an external Matrix result waits for an explicit invitation before opening the room', (tester) async {
    final matrix = _Lookup('matrix', 'Matrix')
      ..hint = 'Full Matrix ID'
      ..external = (_) async => [const InboxContact(network: 'matrix', id: '@nia:server', name: 'Nia Rose')];
    Inbox.instance = Inbox.of([matrix]);
    await pumpScreen(tester, await loadSheet(tester), const ContactsScreen(), AppState());
    await tester.enterText(find.byType(EditableText), '@nia:server');
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('search-beyond-contacts')));
    await settle(tester);
    await tester.tap(find.text('Nia Rose'));
    await settle(tester);
    expect(matrix.chatsWith, isEmpty);
    await tester.tap(find.text('Send invitation'));
    await settle(tester);
    expect(matrix.chatsWith, ['@nia:server']);
  });

  testWidgets('a pending network lookup keeps the hint and results in place', (tester) async {
    final pending = Completer<List<InboxContact>>();
    telegram
      ..hint = 'Search for a public name or the full username, including the @ sign'
      ..external = (_) => pending.future;
    await pumpScreen(tester, await loadSheet(tester), const ContactsScreen(), AppState(), size: const Size(350, 760));
    await tester.enterText(find.byType(EditableText), 'Jo');
    await settle(tester);
    final row = find.byKey(const ValueKey('search-beyond-contacts'));
    final before = tester.getRect(row);
    final first = tester.getRect(find.text('Jo Lane').first);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/bones/lookup-real.png'));
    await tester.tap(row);
    await settle(tester);
    expect(find.descendant(of: row, matching: find.byType(Boned)), findsOneWidget);
    expect(tester.getRect(row), before);
    expect(tester.getRect(find.text('Jo Lane').first), first);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/bones/lookup-bones.png'));
    pending.complete([]);
    await settle(tester);
    expect(find.text('No matches on Telegram'), findsOneWidget);
    expect(tester.getRect(row), before);
    expect(tester.getRect(find.text('Jo Lane').first), first);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/bones/lookup-empty.png'));
  });

  testWidgets('a late public search cannot open a picker over a different query', (tester) async {
    final pending = Completer<List<InboxContact>>();
    telegram..hint = 'Public name'..external = (_) => pending.future;
    await pumpScreen(tester, await loadSheet(tester), const ContactsScreen(), AppState());
    await tester.enterText(find.byType(EditableText), 'Nia');
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('search-beyond-contacts')));
    await tester.enterText(find.byType(EditableText), 'Alex');
    await settle(tester);
    pending.complete([const InboxContact(network: 'telegram', id: '77', name: 'Nia Rose')]);
    await settle(tester);
    expect(find.text('Nia Rose'), findsNothing);
    expect(telegram.chatsWith, isEmpty);
  });

  testWidgets('one failing source and a late response do not replace other results', (tester) async {
    final old = Completer<List<InboxContact>>();
    slack.lookup = (q) => q == 'old' ? old.future : Future.value([jo]);
    telegram.lookup = (_) => throw StateError('offline');
    final search = ContactSearch();
    addTearDown(search.dispose);
    await settle(tester);
    search.type('old');
    await settle(tester);
    search.type('@jo.work');
    await settle(tester);
    expect(search.people.single.kinds, {'phone', 'slack', 'telegram'});
    expect(search.failed, {'telegram'});
    old.complete(const [InboxContact(network: 'slack', id: 'old', name: 'Old Jo', handle: '@jo.work')]);
    await settle(tester);
    expect(search.people.single.name, 'Jo Lane');
    search.select('slack');
    await settle(tester);
    expect(search.failed, isEmpty);
    await slack.signOut();
    await settle(tester);
    expect(search.filter, 'all');
    expect(search.people, isEmpty);
  });

  testWidgets('a stalled phone cannot hold up a network and its search times out', (tester) async {
    phone.held.add('searchContacts');
    final search = ContactSearch()..type('work');
    addTearDown(search.dispose);
    await settle(tester);
    expect(search.people.single.name, 'Jo Lane');
    expect(search.pending, {'phone'});
    await tester.pump(const Duration(seconds: 9));
    expect(search.failed, {'phone'});
    expect(search.pending, isEmpty);
    expect(search.people.single.name, 'Jo Lane');
    phone.release();
    await settle(tester);
  });

  testWidgets('all layouts fit narrow and RTL panes, names and routes stay reachable', (tester) async {
    final sheet = await loadSheet(tester);
    Inbox.instance = Inbox.of([
      for (final id in ['telegram', 'signal', 'whatsapp', 'slack', 'discord', 'matrix'])
        _Lookup(id, id, [InboxContact(network: id, id: '1', name: 'Jo Lane', handle: '@verylonghandle')]),
    ]);
    for (final width in [320.0, 390.0, 768.0, 1024.0]) {
      final app = AppState();
      final screen = ContactsScreen(key: ValueKey(width));
      await pumpScreen(tester, sheet, screen, app, size: Size(width, 760), direction: TextDirection.rtl, platform: width > 600 ? 'desktop' : 'mobile');
      for (final view in ['directory', 'cards', 'networks']) {
        await tester.tap(find.byKey(ValueKey('contacts-view-$view')));
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Jo Lane'), findsWidgets);
      }
    }
  });

  test('direct chat fallback skips groups, services, invitations and held messages', () async {
    final network = FakeNetwork('teams', 'Teams', [
      for (final name in ['Jo', 'Room', 'Invite', 'Held', 'Service'])
        InboxChat(network: 'teams', id: name, title: name, date: DateTime(2026), group: name == 'Room', stranger: name == 'Invite', service: name == 'Service'),
    ], {});
    final previous = InboxNetwork.holding;
    InboxNetwork.holding = (_) => {'Held'};
    addTearDown(() => InboxNetwork.holding = previous);
    expect(network.contacts, isEmpty);
    expect(network.directory.single.name, 'Jo');
    expect(await network.chatWith((await network.findPeople('jo')).single), 'Jo');
    expect(await network.chatWith(const InboxContact(network: 'teams', id: 'Room', name: 'Room')), isNull);
  });
}
