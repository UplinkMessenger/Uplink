// Looking a person up in a network's directory (lib/ui/people/people_lookup.dart). A name typed for one account or workspace
// must never be sent to another that took its place meanwhile.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/people/people_lookup.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/list_harness.dart';

class _Directory extends FakeNetwork {
  _Directory(String id, String name) : super(id, name, [], {});
  @override
  String account = 'first';
  @override
  String get lookupHint => 'Enter two or more characters';
  @override
  Map<String, String> lookupScopes = {};
  @override
  Set<String> hiddenFromDirectory = {};
  final calls = <(String, String, String?)>[];
  Object? failure;
  Completer<void>? pending;
  InboxContact get person => InboxContact(
    network: id,
    id: id == 'matrix' ? '@ana:example.invalid' : 'ana',
    name: 'Ana Taylor',
    workspaceName: 'Team',
  );
  @override
  Future<List<InboxContact>> lookupPeople(String query, {String? scope}) async {
    calls.add((account, query, scope));
    await pending?.future;
    if (failure case final error?) throw error;
    return [person];
  }
}

void main() {
  final opened = <InboxContact>[];
  const findRow = ValueKey('search-beyond-contacts');
  late _Directory n;
  setUp(() {
    opened.clear();
    n = _Directory('slack', 'Slack');
  });
  tearDown(() => Inbox.instance = null);
  Future<void> start(WidgetTester t, {String query = ' Ana ', _Directory? second}) async {
    Inbox.instance = Inbox.of([n, ?second]);
    addTearDown(n.dispose);
    if (second != null) addTearDown(second.dispose);
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: PeopleLookup(query: query, open: opened.add),
      ),
      AppState(),
    );
    await t.tap(find.byKey(findRow));
    await settle(t);
  }

  Future<void> tap(WidgetTester t, String text) async {
    await t.tap(find.text(text).last);
    await settle(t);
  }

  for (final service in ['Slack', 'Discord']) {
    testWidgets('$service directory only receives the trimmed query in the chosen group', (t) async {
      n = _Directory(service.toLowerCase(), service)..lookupScopes = {'1': 'Design', '2': 'Team'};
      await start(t);
      expect(n.calls, isEmpty);
      expect(find.text(service == 'Slack' ? 'Choose a workspace' : 'Choose a server'), findsOneWidget);
      await tap(t, 'Team');
      expect(n.calls, [('first', 'Ana', '2')]);
      await tap(t, 'Ana Taylor');
      expect(opened.single.key, n.person.key);
    });
  }
  for (final change in ['account', 'workspace', 'adapter']) {
    testWidgets('Changing the $change while choosing a workspace cancels the directory request', (t) async {
      n.lookupScopes = {'2': 'Team'};
      await start(t);
      switch (change) {
        case 'account':
          n.account = 'different';
        case 'workspace':
          n.lookupScopes.clear();
        case 'adapter':
          Inbox.instance = Inbox.of([]);
      }
      await tap(t, 'Team');
      expect(n.calls, isEmpty);
      expect(opened, isEmpty);
    });
  }
  testWidgets('A stale single-network search button cannot pass its query into a replacement account', (t) async {
    Inbox.instance = Inbox.of([n]);
    addTearDown(n.dispose);
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: PeopleLookup(query: 'Ana', open: opened.add),
      ),
      AppState(),
    );
    n.account = 'replacement';
    await t.tap(find.byKey(findRow));
    await settle(t);
    expect(n.calls, isEmpty);
    expect(opened, isEmpty);
  });
  testWidgets('A new account cannot inherit a directory query from the network picker', (t) async {
    await start(t, second: _Directory('signal', 'Signal'));
    n.account = 'different';
    await tap(t, 'Slack');
    expect(n.calls, isEmpty);
    expect(opened, isEmpty);
  });
  testWidgets('A scope withdrawn while searching prevents a result from opening', (t) async {
    n.lookupScopes = {'2': 'Team'};
    final pending = n.pending = Completer<void>();
    await start(t);
    await tap(t, 'Team');
    expect(n.calls, hasLength(1));
    n.lookupScopes.clear();
    pending.complete();
    await settle(t);
    expect(find.text('Ana Taylor'), findsNothing);
    expect(find.text('Search on Slack'), findsOneWidget);
  });
  testWidgets('An invalid directory query stays local and explains the network format', (t) async {
    await start(t, query: ' A ');
    expect(find.text('Slack · ${n.lookupHint}'), findsOneWidget);
    expect(n.calls, isEmpty);
  });
  testWidgets('Directory permission and connection failures leave search available for retry', (t) async {
    n.failure = const LookupPermission('Directory access unavailable');
    await start(t);
    expect(find.text('Directory access unavailable'), findsOneWidget);
    n.failure = StateError('offline');
    await t.tap(find.byKey(findRow));
    await settle(t);
    expect(find.textContaining('Couldn’t search Slack'), findsOneWidget);
    n.failure = null;
    await t.tap(find.byKey(findRow));
    await settle(t);
    await tap(t, 'Ana Taylor');
    expect(opened.single.key, n.person.key);
    expect(n.calls, hasLength(3));
  });
  testWidgets('A Matrix contact hidden after the invitation prompt cannot receive an invite', (t) async {
    n = _Directory('matrix', 'Matrix');
    await start(t);
    await tap(t, 'Ana Taylor');
    n.hiddenFromDirectory.add(n.person.id);
    await tap(t, 'Send invitation');
    expect(opened, isEmpty);
  });
}
