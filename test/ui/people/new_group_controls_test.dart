// The New group form (lib/ui/people/new_group.dart) when things change under it: a friend who is no longer one, and a group
// that is refused after its name and people were filled in.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/friends/groups.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/people/new_group.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';

import '../../support/chat_group.dart';
import '../../support/list_harness.dart';

const _address = '+15550100199';
const _original = E2eState(
  address: _address,
  id: 'demo-maya',
  person: Person(address: _address, name: 'Maya'),
  friend: 'yes',
);

class _Port extends Fake implements FriendsPort {}

class _Roster extends Friends {
  _Roster() : super(_Port());
  @override
  List<E2eState> friends = [_original];

  void replace(List<E2eState> next) {
    friends = next;
    notifyListeners();
  }
}

class _Groups extends ChatGroup {
  _Groups() : super(17);
  final attempts = <(String, List<String>)>[];
  Object? error;

  @override
  Future<Group> create(String name, List<String> addresses) async {
    attempts.add((name, addresses));
    if (error case final refusal?) throw refusal;
    return this.group;
  }
}

void main() {
  late _Roster roster;
  late _Groups groups;
  setUp(() {
    roster = _Roster();
    Friends.instance = roster;
    groups = _Groups();
    Inbox.instance = Inbox.of([]);
    ListPhone([ListPhone.conversation(17, _address, 'Meeting', name: 'Maya')]).install();
    addTearDown(() {
      Friends.instance = null;
      Inbox.instance = null;
      roster.dispose();
    });
  });

  Future<AppShellState> open(WidgetTester t) async {
    const page = NewGroupScreen();
    expect(page.usagePage, 'new/group');
    await pumpScreen(
      t,
      await loadSheet(t),
      const AppShell(),
      classicListState(),
      platform: 'desktop',
      size: const Size(1280, 960),
    );
    final shell = t.state<AppShellState>(find.byType(AppShell));
    shell.show(page, showing: 'new');
    await settle(t);
    final pageFinder = find.byType(NewGroupScreen);
    await t.enterText(find.descendant(of: pageFinder, matching: find.byType(EditableText)).first, 'Film club');
    await t.tap(find.descendant(of: pageFinder, matching: find.text('Maya')).first);
    await settle(t);
    expect(find.text('1 chosen. You will be its admin.'), findsOneWidget);
    return shell;
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  for (final replaced in [false, true]) {
    testWidgets('A stale selection cannot create a group after a roster change (replacement $replaced)', (t) async {
      await open(t);
      final maya = find.descendant(of: find.byType(NewGroupScreen), matching: find.text('Maya')).first;
      await t.tap(maya);
      await settle(t);
      expect(find.textContaining('Choose who is in it'), findsOneWidget);
      await t.tap(maya);
      await settle(t);
      expect(find.text('1 chosen. You will be its admin.'), findsOneWidget);
      roster.replace([
        if (replaced)
          const E2eState(
            address: _address,
            id: 'another',
            person: Person(address: _address, name: 'Robin'),
            friend: 'yes',
          ),
      ]);
      await settle(t);
      expect(find.textContaining('Choose who is in it'), findsOneWidget);
      if (replaced) expect(find.text('Robin'), findsOneWidget);
      await t.tap(find.text('Create'));
      await settle(t);
      expect(groups.attempts, isEmpty);
      await close(t);
    });
  }

  for (final stateError in [true, false]) {
    testWidgets(
      'The desktop group form preserves inputs after a refusal and opens the confirmed group (state error $stateError)',
      (t) async {
        final shell = await open(t);
        groups.error = stateError ? StateError('Too many members') : Exception('Unavailable');
        await t.tap(find.text('Create'));
        await settle(t);
        expect(groups.attempts.single.$2, [_address]);
        expect(find.text(stateError ? 'Too many members' : "Couldn't make the group"), findsOneWidget);
        expect(find.byType(ThreadScreen), findsNothing);
        groups.error = null;
        await t.tap(find.text('Create'));
        await settle(t);
        expect(groups.attempts.map((v) => v.$1), ['Film club', 'Film club']);
        expect(shell.thread, 17);
        expect(t.widget<ThreadScreen>(find.byType(ThreadScreen)).people.single.name, 'Maya');
        await close(t);
      },
    );
  }
}
