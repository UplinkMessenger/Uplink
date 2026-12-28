// What can be done from a row in Contacts (lib/ui/people/contacts.dart): copy, text, block, or open a network's chat, with the
// phone gone or a lookup failing half way.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/avatar.dart';
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/people/blocking.dart';
import 'package:ghost_messaging/ui/people/profile_card.dart' show FaceToProfile;
import 'package:ghost_messaging/ui/people/contacts.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';

import '../../inbox/inbox_screens_test.dart' show ContactsNetwork;
import '../../support/list_harness.dart';
import '../../support/profile_actions.dart';

class _Network extends ContactsNetwork {
  _Network()
    : super('telegram', 'Telegram', const [
        InboxContact(network: 'telegram', id: 't-1', name: 'Reese', handle: '@reeset'),
      ]);
  late final pending = Completer<String?>();
  @override
  Future<String?> chatWith(InboxContact contact) async {
    chatsWith.add(contact.id);
    if (chatsWith.length == 1) return pending.future;
    throw StateError('Contact unavailable');
  }
}

void main() {
  late _Network network;
  late ListPhone phone;
  const number = '+15550100234';
  const buddy = Buddy(username: 'lena', name: 'Lena Lam', id: 'u-11', key: 'lena-key');
  setUp(() {
    phone = ListPhone([])
      ..contacts.add({'address': number, 'name': 'Robin'})
      ..install();
    network = _Network();
    Buddies.instance = ProfileFriends()..all = [buddy];
    Inbox.instance = Inbox.of([network]);
    addTearDown(() {
      Buddies.instance = null;
      Inbox.instance = null;
    });
  });
  Future<void> open(WidgetTester t, {bool shell = false}) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      shell ? const AppShell() : const ContactsScreen(),
      AppState(),
      size: Size(shell ? 1240 : 700, 1000),
    );
    await settle(t);
    if (shell) {
      t.state<AppShellState>(find.byType(AppShell)).contacts();
      await settle(t);
    }
  }

  Future<void> press(WidgetTester t, String text, {bool hold = false}) async {
    final name = find.text(text).last;
    if (hold) {
      await t.longPress(name);
    } else {
      await t.tap(name);
    }
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('stand-in contacts do not look up profiles or subscribe to presence', (t) async {
    Inbox.instance = Inbox.of([]);
    Buddies.instance = ProfileFriends();
    // Create the held reply on this widget test's clock.
    phone = ListPhone([])
      ..contacts.add({'address': number, 'name': 'Robin'})
      ..held.add('searchContacts')
      ..install();
    await open(t);
    final loading = find.byWidgetPredicate((w) => w is Boned && w.label == 'Reading your contacts…');
    final faces = find.descendant(of: loading, matching: find.byType(Avatar));
    expect(faces, findsWidgets);
    expect(t.widgetList<Avatar>(faces).every((a) => !a.presence), isTrue);
    expect(find.descendant(of: loading, matching: find.byType(FaceToProfile)), findsNothing);
    final size = t.getSize(faces.first);
    phone.release();
    await settle(t);
    expect(loading, findsNothing);
    expect(find.text('Robin'), findsOneWidget);
    final live = find.descendant(of: find.byType(FaceToProfile), matching: find.byType(Avatar));
    expect(t.widget<Avatar>(live.first).presence, isTrue);
    expect(t.getSize(live.first), size);
  });

  testWidgets('Long press copies phone numbers and usernames without opening a conversation', (t) async {
    await open(t);
    await press(t, 'Robin', hold: true);
    await press(t, 'Copy number');
    expect(phone.copied, [number]);
    await press(t, 'Lena Lam', hold: true);
    await press(t, 'Copy username');
    expect(phone.copied, [number, '@lena']);
    expect(phone.threads, isEmpty);
    expect(network.chatsWith, isEmpty);
    await close(t);
  });
  testWidgets('A phone-only contact loses its text route if the phone disconnects while the row is visible', (t) async {
    final original = (Sms.standalone, Sms.phoneTexts);
    addTearDown(() {
      Sms.standalone = original.$1;
      Sms.phoneTexts = original.$2;
    });
    Sms.standalone = true;
    Sms.phoneTexts = true;
    await open(t);
    expect(find.text('Robin'), findsOneWidget);
    Sms.phoneTexts = false;
    await press(t, 'Robin');
    expect(find.textContaining("no way to message Robin"), findsWidgets);
    expect(phone.threads, isEmpty);
    expect(network.chatsWith, isEmpty);
    await close(t);
  });

  testWidgets('Blocking an Uplink friend goes to a username confirmation', (t) async {
    await open(t);
    await press(t, 'Lena Lam', hold: true);
    await press(t, 'Block');
    expect(find.textContaining('Block @lena?'), findsOneWidget);
    expect(Buddies.instance.friends, [buddy]);
    await close(t);
  });
  testWidgets('Blocking a number asks first, and changes no Uplink friendship', (t) async {
    await open(t);
    await press(t, 'Robin', hold: true);
    await press(t, 'Block');
    expect(find.textContaining('Block Robin?'), findsOneWidget);
    expect(find.text('Block'), findsOneWidget);
    expect(Buddies.instance.friends, [buddy]);
    expect(phone.threads, isEmpty);
    await close(t);
  });
  for (final shell in [true, false]) {
    testWidgets('Blocked opens in the current navigation context (shell $shell)', (t) async {
      await open(t, shell: shell);
      await t.tap(find.byKey(const ValueKey('contacts-blocked')));
      await settle(t);
      final blocked = t.widget<BlockedScreen>(find.byType(BlockedScreen));
      expect(blocked.onBack, shell ? isNotNull : isNull);
      if (shell) {
        blocked.onBack!();
        await settle(t);
        expect(find.byType(ContactsScreen), findsOneWidget);
        await press(t, 'Robin');
        expect(phone.threads, [number]);
        expect(find.byType(ContactsScreen), findsNothing);
      }
      await close(t);
    });
  }
  testWidgets('A network chat opens once at a time and recovers from null and failed lookups', (t) async {
    await open(t);
    await press(t, 'Reese');
    await press(t, 'Reese');
    expect(network.chatsWith, ['t-1']);
    network.pending.complete(null);
    await settle(t);
    expect(find.textContaining("Couldn't start a chat with Reese on Telegram"), findsOneWidget);
    await press(t, 'Reese');
    expect(network.chatsWith, ['t-1', 't-1']);
    expect(find.textContaining('Contact unavailable'), findsOneWidget);
    expect(phone.threads, isEmpty);
    await close(t);
  });
  testWidgets('A failed phone lookup leaves Contacts usable for another attempt', (t) async {
    await open(t);
    var attempts = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        if (call.method == 'threadFor') {
          attempts++;
          throw PlatformException(code: 'PhoneUnavailable');
        }
        return null;
      },
    );
    await press(t, 'Robin');
    expect(find.textContaining("Couldn't open that conversation"), findsOneWidget);
    await press(t, 'Robin');
    expect(attempts, 2);
    await close(t);
  });
}
