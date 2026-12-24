// The ways to write to one person, in the contact menu (lib/ui/people/person_reach.dart): by phone number, or by the network
// account that was picked. A chat found after that account has changed must not open.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/people.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/people/person_reach.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/list_harness.dart';

const number = '+15550000394';
const contact = InboxContact(network: 'telegram', id: 'luna', name: 'Luna Fox', handle: '@luna');

class _Port extends Fake implements FriendsPort {}

class _Directory extends Friends {
  _Directory() : super(_Port());
  bool known = false;
  @override
  List<E2eState> get friends => [if (known) const E2eState(address: number, state: 'on', friend: 'yes')];
  @override
  Future<void> look() async {}
  @override
  bool get available => false;
}

class _Network extends FakeNetwork {
  _Network() : super('telegram', 'Telegram', const [], {});
  String identity = 'first';
  @override
  String get account => identity;
  final requested = <String>[];
  late final result = Completer<String?>();
  @override
  Future<String?> chatWith(InboxContact contact) async {
    requested.add(contact.id);
    return result.future;
  }
}

void main() {
  late _Network network;
  late _Directory directory;
  late ListPhone phone;
  setUp(() {
    final registry = PluginRegistry.instance;
    PluginRegistry.instance = PluginRegistry([]);
    network = _Network();
    directory = _Directory();
    Friends.instance = directory;
    Inbox.instance = Inbox.of([network]);
    phone = ListPhone([ListPhone.conversation(901, number, 'Lunch', name: 'Luna Fox')])..install();
    addTearDown(() {
      Inbox.instance = null;
      Friends.instance = null;
      PluginRegistry.instance = registry;
      directory.dispose();
      network.dispose();
    });
  });

  Future<void> show(WidgetTester t, {bool shell = false}) async {
    final button = Center(
      child: Builder(
        builder: (context) => GestureDetector(
          onTap: () => showChoices(
            context,
            title: 'Other ways to chat',
            choices: reachChoices(context, 'Luna Fox', const [Reach.phone(number), Reach.on(contact)]),
          ),
          child: const Text('Contact choices'),
        ),
      ),
    );
    await pumpScreen(
      t,
      await loadSheet(t),
      shell ? const AppShell() : button,
      classicListState(),
      size: Size(shell ? 1330 : 550, 970),
    );
    if (shell) {
      t.state<AppShellState>(find.byType(AppShell)).show(button);
      await settle(t);
    }
    await t.tap(find.text('Contact choices'));
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  for (final known in [true, false]) {
    testWidgets('The desktop contact menu opens the phone route for its selected number (friend $known)', (t) async {
      directory.known = known;
      await show(t, shell: true);
      final shell = t.state<AppShellState>(find.byType(AppShell));
      expect(find.textContaining('@luna'), findsOneWidget);
      await t.tap(find.text(known ? 'New chat on Uplink' : 'New text message'));
      await settle(t);
      expect(phone.threads, [number]);
      expect(shell.thread, 901);
      final thread = t.widget<ThreadScreen>(find.byType(ThreadScreen));
      expect(thread.people.single.address, number);
      expect(network.requested, isEmpty);
      await close(t);
    });
  }

  for (final outcome in ['ready', 'not found', 'error', 'account switch', 'removed']) {
    testWidgets('An alternate Telegram contact opens only in the selected account ($outcome)', (t) async {
      await show(t);
      await t.tap(find.text('New chat on Telegram'));
      await settle(t);
      expect(network.requested, ['luna']);
      expect(find.byType(InboxChatScreen), findsNothing);
      if (outcome == 'account switch') network.identity = 'replacement';
      if (outcome == 'removed') Inbox.instance = Inbox.of([]);
      if (outcome == 'error') {
        network.result.completeError(StateError('Contact unavailable'));
      } else {
        network.result.complete(outcome == 'not found' ? null : 'personal');
      }
      await settle(t);
      if (outcome == 'ready') {
        final screen = t.widget<InboxChatScreen>(find.byType(InboxChatScreen));
        expect(screen.chatId, 'personal');
        expect(screen.network, same(network));
      } else {
        expect(find.byType(InboxChatScreen), findsNothing);
        final reason = switch (outcome) {
          'error' => 'Contact unavailable',
          'not found' => "Couldn't start a chat with Luna Fox on Telegram",
          _ => 'The account changed.',
        };
        expect(find.textContaining(reason), findsOneWidget);
      }
      expect(phone.threads, isEmpty);
      await close(t);
    });
  }
  testWidgets('An unavailable contact network is identified without opening another route', (t) async {
    Inbox.instance = Inbox.of([]);
    await show(t);
    await t.tap(find.text('New chat on telegram'));
    await settle(t);
    expect(find.textContaining('no longer connected'), findsOneWidget);
    expect(network.requested, isEmpty);
    await close(t);
  });
}
