// Claiming a first username, and friend requests made by username or by an add-me link (lib/ui/people/username_friends.dart).
// Nothing is claimed or sent twice, and a request is taken back only after asking.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/add_link.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/stardust/pay_to_dm.dart';
import 'package:uplink_core/uplink_core.dart' show FirstMessage;
import 'package:ghost_messaging/ui/people/add_me.dart';
import 'package:ghost_messaging/ui/people/username_friends.dart';
import 'package:ghost_messaging/ui/people/username_prompt.dart';

import '../../support/list_harness.dart';
import '../../support/profile_actions.dart';

class _Profile extends Fake implements Me {
  final claimed = <String>[];
  Completer<void>? waiting;
  bool refused = false;
  int wakes = 0;
  @override
  void wake() => wakes++;
  @override
  String? username;
  @override
  Future<void> claimUsername(String name) async {
    claimed.add(name);
    await waiting?.future;
    if (refused) throw MeError('Name unavailable');
    username = name;
  }
}

class _Directory extends ProfileFriends {
  final requestIds = <String?>[];
  @override
  Future<Buddy> add(String username, {String? keyPrefix, String? pay}) {
    requestIds.add(keyPrefix);
    return super.add(username, keyPrefix: keyPrefix, pay: pay);
  }

  @override
  Future<void> block(String id, {String username = '', String key = ''}) async {
    calls.add('block $username');
    all = [
      for (final b in all)
        if (b.id != id) b,
    ];
    notifyListeners();
  }
}

// Only the view's local status. No ledger or transfer API is involved.
class _Requests extends PayToDm {
  @override
  FirstMessage? paidFor(Buddy b) => b.pay.isEmpty ? null : (id: b.pay, from: b.id, to: 'tester', count: 6, state: 'held', until: 1);
}

void main() {
  late AppState app;
  late _Directory friends;
  late ListPhone phone;
  late _Requests requests;
  late _Profile profile;
  setUp(() {
    app = AppState();
    friends = _Directory();
    requests = _Requests();
    profile = _Profile();
    phone = ListPhone([])..install();
    Buddies.instance = friends;
    addTearDown(() {
      Buddies.instance = null;
      friends.dispose();
    });
  });
  Finder key(String name) => find.byKey(ValueKey(name));
  Future<void> show(WidgetTester t, Widget page) async =>
      pumpScreen(t, await loadSheet(t), page, app, size: const Size(580, 1160));
  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target.last);
    await t.tap(target.last);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  Future<void> current(WidgetTester t, {String? username}) async {
    final store = MemoryMeStore();
    if (username != null) store.set('me_username', username);
    await t.runAsync(() => Me.instance.start(store, ValueNotifier(0), () => null));
    addTearDown(() => t.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
  }

  Future<void> prompt(WidgetTester t) async {
    await show(
      t,
      Center(
        child: Builder(
          builder: (context) => GestureDetector(
            onTap: () => showUsernamePrompt(context, me: profile),
            child: const Text('Choose name'),
          ),
        ),
      ),
    );
    await tap(t, find.text('Choose name'));
    expect(t.widget<UsernamePromptDrawer>(find.byType(UsernamePromptDrawer)).usagePage, 'drawer/username');
  }

  testWidgets('The live username prompt defers another reminder when dismissed', (t) async {
    await current(t);
    final active = usernamePromptLive;
    usernamePromptLive = true;
    addTearDown(() => usernamePromptLive = active);
    await show(
      t,
      Center(
        child: Builder(
          builder: (context) => GestureDetector(onTap: () => maybePromptUsername(context), child: const Text('Home')),
        ),
      ),
    );
    await tap(t, find.text('Home'));
    expect(key('username-prompt'), findsOneWidget);
    await tap(t, key('username-prompt-later'));
    expect(app.choice(usernamePromptKey, ''), isNotEmpty);
    await tap(t, find.text('Home'));
    expect(key('username-prompt'), findsNothing);
    await close(t);
  });
  testWidgets('The username drawer requests a relay connection before the first claim', (t) async {
    // A phone already able to text can reach this drawer without visiting the welcome page or Me.
    await prompt(t);
    expect(profile.wakes, 1);
    expect(profile.claimed, isEmpty);
    await t.enterText(find.byType(EditableText), 'Riley');
    await tap(t, key('username-prompt-save'));
    expect(profile.wakes, 1);
    expect(profile.claimed, ['riley']);
    await close(t);
  });

  testWidgets('A refused username can be corrected and submitted from the keyboard', (t) async {
    profile.refused = true;
    await prompt(t);
    final field = find.byType(EditableText);
    await t.enterText(field, '@Luna');
    await tap(t, key('username-prompt-save'));
    expect(find.textContaining('Name unavailable'), findsOneWidget);
    profile.refused = false;
    await t.enterText(field, ' @Luna_2 ');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(profile.claimed, ['luna', 'luna_2']);
    expect(profile.username, 'luna_2');
    expect(key('username-prompt'), findsNothing);
    expect(app.choice(usernamePromptKey, ''), isEmpty);
    await close(t);
  });
  testWidgets('Keyboard submit while a username is saving does not claim it twice', (t) async {
    profile.waiting = Completer<void>();
    await prompt(t);
    final field = find.byType(EditableText);
    await t.enterText(field, 'Luna');
    await tap(t, key('username-prompt-save'));
    await t.showKeyboard(field);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    profile.waiting!.complete();
    await settle(t);
    expect(profile.claimed, ['luna']);
    expect(t.takeException(), isNull);
    await close(t);
  });
  testWidgets('Copying an add-me link uses the local clipboard without sending a request', (t) async {
    await show(t, const Center(child: AddMeSection(username: 'luna')));
    await tap(t, key('add-me-copy'));
    expect(phone.copied.single, startsWith('https://uplinkmessenger.com/add/luna'));
    expect(find.textContaining('Copied your add-me link'), findsOneWidget);
    expect(friends.calls, isEmpty);
    await close(t);
  });

  testWidgets('An unavailable clipboard does not report a copied invitation link', (t) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') throw PlatformException(code: 'blocked');
      return null;
    });
    await show(t, const Center(child: AddMeSection(username: 'luna')));
    await tap(t, key('add-me-copy'));
    expect(find.textContaining("Couldn't copy to the clipboard"), findsOneWidget);
    expect(find.textContaining('Copied your add-me link'), findsNothing);
    expect(friends.calls, isEmpty);
    await close(t);
  });

  for (final mode in ['already friends', 'accepted', 'locked']) {
    testWidgets('An add-me link recognizes a local invite ($mode)', (t) async {
      await current(t, username: 'robin');
      if (mode == 'already friends') friends.all = [const Buddy(id: 'luna', key: '', username: 'luna')];
      if (mode == 'locked') {
        Me.instance.seedLocked({
          'n': 7,
          'age': 14,
          'list': [
            {'n': 7, 'until': 'grown'},
          ],
        });
        addTearDown(() => Me.instance.seedLocked(null));
      }
      const code = 'K7PQ2MXR';
      final link = mode == 'already friends' ? addMeLink('luna') : referralLink('luna', code);
      await show(
        t,
        Center(
          child: Builder(
            builder: (context) => GestureDetector(
              onTap: () => askToAdd(context, link, acceptedCode: code),
              child: const Text('Open invite'),
            ),
          ),
        ),
      );
      await tap(t, find.text('Open invite'));
      if (mode == 'already friends') {
        expect(find.textContaining('friends already'), findsOneWidget);
        expect(find.text('Send a friend request'), findsNothing);
      } else {
        expect(find.text('Invite accepted'), findsOneWidget);
        expect(find.textContaining(mode == 'locked' ? '14 days' : 'code is in'), findsOneWidget);
      }
      expect(friends.calls, isEmpty);
      await close(t);
    });
  }

  testWidgets('A link without a relay keeps its account ID on the fallback request', (t) async {
    await current(t, username: 'robin');
    final hub = Net.homeHub;
    Net.homeHub = 'wss://relay.example.test/hub';
    addTearDown(() => Net.homeHub = hub);
    final id = '81' * 16;
    friends.offline = true;
    await show(
      t,
      Center(
        child: Builder(
          builder: (context) => GestureDetector(
            onTap: () => askToAdd(context, addMeLink('luna', id: id)),
            child: const Text('Open invite'),
          ),
        ),
      ),
    );
    await tap(t, find.text('Open invite'));
    expect(friends.calls, isEmpty);
    expect(find.textContaining('this link names no relay'), findsOneWidget);
    await tap(t, find.text('Send a friend request'));
    expect(friends.calls, ['ask luna', 'ask luna@$ghostRelayHost']);
    expect(friends.requestIds, [id, id]);
    expect(find.textContaining('Friend requests unavailable'), findsOneWidget);
    await close(t);
  });

  testWidgets('A sent request is withdrawn only after confirming its username', (t) async {
    friends.all = [const Buddy(id: 'luna', key: '', username: 'luna', state: 'asked')];
    await show(
      t,
      Center(
        child: UsernameFriends(buddies: friends, pay: requests),
      ),
    );
    expect(find.text('Friend request sent'), findsNothing, reason: 'the heading says it');
    await tap(t, find.text('luna'));
    expect(find.textContaining('Take back your request to @luna'), findsOneWidget);
    expect(friends.calls, isEmpty);
    await tap(t, find.text('Take it back'));
    expect(friends.calls, ['remove luna']);
    expect(find.text('Waiting for them'), findsNothing);
    await close(t);
  });

  for (final paid in [false, true]) {
    for (final action in ['Accept', 'Decline', if (paid) 'Block']) {
      testWidgets('The requesting profile applies $action to the selected user (priority $paid)', (t) async {
        friends.all = [
          Buddy(id: '11' * 16, key: '', username: 'luna', state: 'invited', name: 'Luna', pay: paid ? 'receipt' : ''),
        ];
        await show(
          t,
          Center(
            child: paid
                ? PaidRequests(buddies: friends, pay: requests)
                : UsernameFriends(buddies: friends, pay: requests),
          ),
        );
        await tap(t, find.text('Luna').first);
        await tap(t, key('profile-more'));
        expect(friends.calls, isEmpty);
        await tap(t, find.text(action).last);
        expect(friends.calls, ['${action.toLowerCase()} luna']);
        expect(friends.requests, isEmpty);
        await close(t);
      });
    }
  }
}
