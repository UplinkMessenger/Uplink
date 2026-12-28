// The card that opens from someone's picture (lib/ui/people/profile_card.dart): their name style, adding them, and writing to
// them by the address that was chosen.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/ui/common/common.dart' show RightClick;
import 'package:ghost_messaging/ui/name_tags/name_tags.dart' show NameTag;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/people/profile_card.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';

import '../../support/list_harness.dart';
import '../../support/profile_actions.dart';
import '../../support/settings_actions.dart';

class _Network extends InboxNetwork {
  final lookedUp = <(String, String)>[];
  final opened = <InboxContact>[];
  bool found = true, canOpen = true;
  @override
  String get id => 'telegram';
  @override
  String get name => 'Telegram';
  @override
  String? get account => 'robin';
  @override
  String? get error => null;
  @override
  bool get hasProfiles => true;
  @override
  InboxState get state => InboxState.ready;
  @override
  final List<InboxChat> chats = [];
  @override
  InboxPresence? presenceOf(String id) => id == '101' ? const InboxPresence(network: 'telegram', busy: true) : null;
  @override
  List<InboxMessage> messagesOf(String chatId) => [];
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> signOut() async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async {}
  @override
  Future<InboxProfile?> profileOf({String user = '', String username = ''}) async {
    lookedUp.add((user, username));
    return found ? InboxProfile(network: id, id: user.isEmpty ? '101' : user, username: 'maya', name: 'Maya Lake') : null;
  }

  @override
  Future<String?> chatWith(InboxContact contact) async {
    opened.add(contact);
    return canOpen ? 'dm101' : null;
  }
}

const _friend = Buddy(
  username: 'maya',
  id: 'maya-id',
  key: '',
  name: 'Maya Lake',
  links: {'phone': '+15550100101', 'telegram': '@maya', 'newservice': 'sky'},
  cosmetics: Cosmetics(nameplate: 'crystal-valley'),
);
const _who = ProfileSubject.ghost(username: 'maya', name: 'Maya Lake');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  RightClick.watch();
  late ProfileFriends friends;
  late _Network network;
  late ListPhone phone;

  setUp(() async {
    phone = ListPhone([])..install();
    friends = ProfileFriends()..all = [_friend];
    await startProfile(friends);
    network = _Network();
    Inbox.instance = Inbox.of([network]);
  });
  tearDown(() => Inbox.instance = null);

  Future<void> show(WidgetTester tester, ProfileSubject who, {bool graphite = false, bool desktop = false, String look = 'ghost'}) async {
    final app = AppState()..set('look', graphite ? 'graphite' : look);
    await drawSettings(
      tester,
      Builder(
        builder: (context) => Center(
          child: GestureDetector(
            onTap: () => showProfile(context, who),
            onSecondaryTap: () => showProfile(context, who),
            child: const Text('Open profile'),
          ),
        ),
      ),
      app: app,
      desktop: desktop,
      size: const Size(720, 1280),
    );
    await selectText(tester, 'Open profile');
  }

  testWidgets('a merged address opens the available profile and shows the network’s busy status', (tester) async {
    ChatLinks.reset(AppState());
    addTearDown(() => ChatLinks.reset());
    network.chats.add(InboxChat(network: 'telegram', id: '101', title: 'Maya', date: DateTime.now()));
    final linked = ChatLinks.instance.link('signal:missing', 'telegram:101');
    final address = '${MergedChats.networkId}:$linked';
    final who = subjectOfAddress(address);
    expect(who?.network, same(network));
    expect(who?.id, '101');
    await show(tester, who!, graphite: true);
    expect(find.textContaining('Busy'), findsOneWidget);
    expect(subjectOfAddress('${MergedChats.networkId}:missing'), isNull);
  });

  testWidgets('a non-Graphite profile uses the selected friend nameplate', (tester) async {
    await show(tester, _who, look: 'mist');
    expect(tester.widget<NameTag>(keyed('profile-plate')).id, _friend.cosmetics.nameplate);
    expect(keyed('profile-name'), findsNothing);
  });
  testWidgets('a profile photo that no longer exists falls back to the first initial', (tester) async {
    await drawSettings(
      tester,
      const Center(
        child: ProfileFace(name: 'Maya', file: '/missing-profile-fixture/portrait.png'),
      ),
    );
    for (var i = 0; i < 40 && find.text('M').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(find.text('M'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('a secondary press on a linked face leads to the full profile without opening a chat', (tester) async {
    await drawSettings(
      tester,
      const Center(
        child: FaceToProfile(address: '@maya', child: Text('Maya')),
      ),
      desktop: true,
      size: const Size(1100, 950),
    );
    await tester.tap(keyed('face-@maya'), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await settle(tester);
    expect(find.text('View profile'), findsOneWidget);
    expect(find.text('Open chat'), findsOneWidget);
    await selectText(tester, 'View profile');
    expect(keyed('profile-dm'), findsOneWidget);
    expect(phone.threads, isEmpty);
  });

  testWidgets('a named network mention supports both menu activation and a direct mention action', (tester) async {
    var mentioned = 0;
    final mention = subjectOfMention('u:maya', words: '@Maya', network: network, onMention: () => mentioned++);
    final byId = subjectOfMention('n:101', words: '@Maya', network: network);
    expect((mention.username, mention.name), ('maya', 'Maya'));
    expect((byId.id, byId.name), ('101', 'Maya'));
    await drawSettings(
      tester,
      Builder(
        builder: (context) => Center(
          child: GestureDetector(onSecondaryTap: () => showProfile(context, mention), child: const Text('Mentioned user')),
        ),
      ),
      desktop: true,
      size: const Size(1100, 950),
    );
    await tester.tap(find.text('Mentioned user'), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await settle(tester);
    await selectText(tester, 'Mention');
    expect(mentioned, 1);
    expect(network.opened, isEmpty);
  });

  for (final offline in [false, true]) {
    testWidgets('adding a person from Graphite reports whether a request was sent (offline: $offline)', (tester) async {
      friends.all = [];
      friends.offline = offline;
      await show(tester, _who, graphite: true);
      expect(keyed('profile-dm'), findsNothing);
      expect(find.text('You can write to them once they say yes'), findsOneWidget);
      await press(tester, keyed('profile-primary'));
      expect(friends.calls, ['ask maya']);
      expect(find.text(offline ? 'Friend requests unavailable' : 'Asked @maya to be friends'), findsOneWidget);
    });
  }

  for (final sms in [false, true]) {
    testWidgets('opening a conversation uses the selected address (number: $sms)', (tester) async {
      await show(tester, _who);
      if (sms && keyed('profile-more').evaluate().isNotEmpty) await press(tester, keyed('profile-more'));
      await selectText(tester, sms ? 'Text +15550100101' : 'Open chat');
      expect(phone.threads, [sms ? '+15550100101' : '@maya']);
      expect(find.byType(ThreadScreen), findsOneWidget);
    });

    testWidgets('a failed conversation lookup reports the failure from the card (number: $sms)', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        if (call.method == 'threadFor') throw PlatformException(code: 'Unavailable');
        return null;
      });
      await show(tester, _who);
      if (sms && keyed('profile-more').evaluate().isNotEmpty) await press(tester, keyed('profile-more'));
      await selectText(tester, sms ? 'Text +15550100101' : 'Open chat');
      expect(find.textContaining("Couldn't start that chat"), findsOneWidget);
      expect(find.byType(ThreadScreen), findsNothing);
    });
  }

  for (final route in ['link', 'id', 'unknown', 'unreachable', 'channel']) {
    testWidgets('network chat actions handle $route profile subjects', (tester) async {
      network.found = route != 'unknown';
      network.canOpen = route != 'unreachable';
      final subject = route == 'link'
          ? _who
          : ProfileSubject.on(
              network,
              id: route == 'channel'
                  ? '-40'
                  : route == 'id'
                  ? '101'
                  : '',
              username: 'maya',
            );
      await show(tester, subject);
      if (route == 'link' && keyed('profile-more').evaluate().isNotEmpty) await press(tester, keyed('profile-more'));
      await selectText(tester, 'Message on Telegram');
      if (route == 'unknown' || route == 'unreachable') {
        expect(find.textContaining("Couldn't start that chat"), findsOneWidget);
        expect(find.byType(InboxChatScreen), findsNothing);
      } else {
        expect(find.byType(InboxChatScreen), findsOneWidget);
        if (route == 'channel') {
          expect(network.opened, isEmpty);
        } else {
          expect(network.opened.single.id, '101');
        }
        if (route == 'link') expect(network.lookedUp, contains(('', 'maya')));
      }
    });
  }

  for (final outcome in ['success', 'failure', 'continued typing']) {
    testWidgets('the profile composer keeps the right draft after $outcome', (tester) async {
      final response = Completer<int>();
      final sent = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        if (call.method == 'send') {
          sent.add(call);
          return response.future;
        }
        return null;
      });
      await show(tester, _who);
      final input = find.descendant(of: keyed('profile-dm'), matching: find.byType(EditableText));
      await tester.enterText(input, ' Hello Maya  ');
      await tester.pump();
      await press(tester, keyed('profile-dm-send'));
      expect(sent, hasLength(1));
      expect(sent.single.arguments['addresses'], ['@maya']);
      expect(sent.single.arguments['body'], 'Hello Maya');
      if (outcome == 'continued typing') await tester.enterText(input, 'Next message');
      if (outcome == 'failure') {
        response.completeError(PlatformException(code: 'Offline'));
      } else {
        response.complete(42);
      }
      await settle(tester);
      expect(tester.widget<EditableText>(input).controller.text, switch (outcome) {
        'success' => '',
        'failure' => ' Hello Maya  ',
        _ => 'Next message',
      });
      expect(find.textContaining(outcome == 'failure' ? "Couldn't send" : 'Sent to Maya Lake'), findsOneWidget);
    });
  }

  testWidgets('your profile waits for an account key and copies it once loaded', (tester) async {
    final identity = Completer<Map<String, String>>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'netIdentity') return identity.future;
      return null;
    });
    await show(tester, const ProfileSubject.ghost(username: 'robin'), graphite: true);
    expect(keyed('profile-did-copy'), findsNothing);
    final key = NetKeys.generate();
    identity.complete({'id': key.id, 'key': base64Encode(key.public)});
    await settle(tester);
    await press(tester, keyed('profile-did-copy'));
    expect(phone.copied.single, startsWith('did:key:'));
    await press(tester, find.bySemanticsLabel('Close profile'));
    expect(keyed('profile-content'), findsNothing);
  });
}
