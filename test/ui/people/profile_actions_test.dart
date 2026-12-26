// A person's own profile: the small panel, the full editor, the username and the friends list (lib/ui/people/profile.dart).
// Saving sends only what was changed, so an edit from another device is not overwritten.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/me/picture_make.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/ui/shell/nav_bar.dart';
import 'package:ghost_messaging/ui/people/profile.dart';
import 'package:ghost_messaging/ui/people/profile_bubble.dart';
import 'package:ghost_messaging/ui/account/sign_up_from.dart';
import 'package:ghost_messaging/ui/people/souls.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/rpc.dart';
import 'package:glacier/glacier.dart' show GlacierContext, GlacierSwitch, TokenSheet;
import 'package:image/image.dart' as img;

import '../../support/list_harness.dart';
import '../../support/profile_actions.dart';
import '../../support/settings_actions.dart';

void main() {
  late ProfileFriends friends;
  late MemoryMeStore store;
  late ListPhone phone;
  late int opens, settings;
  final me = Me.instance;
  final pixels = img.encodePng(img.Image(width: 48, height: 48)..clear(img.ColorRgb8(42, 123, 173)));
  final face = base64Encode(pixels);
  setUp(() async {
    phone = ListPhone([])..install();
    friends = ProfileFriends();
    store = await startProfile(friends);
    opens = settings = 0;
  });

  Future<void> panel(WidgetTester tester, {bool bevel = false, bool graphite = false}) async {
    final source = await loadSheet(tester);
    final sheet = bevel ? TokenSheet.kept([...source.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]) : source;
    final app = AppState()..set('look', graphite ? 'graphite' : 'ghost');
    await pumpScreen(
      tester,
      sheet,
      Align(
        alignment: Alignment.bottomLeft,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: bevel
              ? SizedBox(
                  width: 300,
                  child: ProfilePanel(
                    onOpenProfile: () => opens++,
                    settings: const NavItem(id: 'settings', label: 'Settings', icon: Lucide.plus),
                    settingsShown: false,
                    onSettings: () => settings++,
                  ),
                )
              : ProfileBubble(key: const ValueKey('rail-profile'), onOpenProfile: () => opens++),
        ),
      ),
      app,
      size: const Size(1080, 1080),
      platform: 'desktop',
    );
  }

  Future<void> peek(WidgetTester tester) async {
    await press(tester, keyed('rail-profile'));
    expect(keyed('profile-peek-banner'), findsOneWidget);
  }

  for (final plate in [true, false]) {
    testWidgets('a bevel profile panel opens the correct action and displays the selected name style (plate: $plate)', (tester) async {
      if (plate) me.setCosmetics(const Cosmetics(nameplate: 'crystal-valley', effect: 'light'));
      await panel(tester, bevel: true);
      expect(keyed('profile-panel'), findsOneWidget);
      expect(keyed('profile-panel-name'), findsOneWidget);
      final tokens = tester.element(keyed('profile-panel')).tokens;
      final panelBounds = tester.getRect(keyed('profile-panel'));
      final faceBounds = tester.getRect(keyed('profile-bubble-face'));
      expect(faceBounds.left, greaterThanOrEqualTo(panelBounds.left - ProfilePanel.overhangOf(tokens)));
      expect(faceBounds.bottom, lessThanOrEqualTo(panelBounds.bottom + ProfilePanel.standOf(tokens)));
      expect(keyed('profile-panel-plate-crystal-valley'), plate ? findsOneWidget : findsNothing);
      expect(keyed('profile-panel-badges'), findsOneWidget);
      await press(tester, keyed('rail-settings'));
      expect(settings, 1);
      expect(opens, 0);
      await peek(tester);
      await press(tester, keyed('profile-peek-all'));
      expect(opens, 1);
      expect(keyed('profile-peek-banner'), findsNothing);
    });
  }

  testWidgets('the small profile editor saves on Enter and on dismissal, picks a presence mode and copies the full handle', (tester) async {
    await panel(tester);
    await peek(tester);
    await tester.enterText(find.byType(EditableText), ' At   lunch ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(me.status, 'At lunch');
    expect(friends.shares, 1);
    await press(tester, keyed('profile-peek-mode'));
    await press(tester, keyed('profile-peek-mode-away'));
    expect(me.presenceMode, 'away');
    expect(keyed('profile-bubble-mode-away'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), ' In a  meeting  ');
    await press(tester, keyed('profile-peek-copy'));
    expect(me.status, 'In a meeting');
    expect(friends.shares, 2);
    expect(phone.copied, ['@robin']);
    expect(keyed('profile-peek-status'), findsNothing);
  });

  testWidgets('an untouched focused status in the profile island never republishes an older value', (tester) async {
    await drawSettings(
      tester,
      Align(
        alignment: Alignment.bottomLeft,
        child: SizedBox(
          width: 490,
          child: ProfilePanel(
            onOpenProfile: () {},
            settings: const NavItem(id: 'settings', label: 'Settings', icon: Lucide.plus),
            settingsShown: false,
            onSettings: () {},
          ),
        ),
      ),
    );
    await peek(tester);
    final field = find.descendant(of: keyed('island-status'), matching: find.byType(EditableText));
    await tester.showKeyboard(field);
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    me.setProfile(status: 'Updated on tablet');
    await settle(tester);
    await press(tester, keyed('rail-profile'));
    expect(me.status, 'Updated on tablet');
    expect(friends.shares, 0);
    await peek(tester);
    expect(tester.widget<EditableText>(field).controller.text, 'Updated on tablet');
    await tester.enterText(field, ' Local change ');
    await press(tester, keyed('rail-profile'));
    expect(me.status, 'Local change');
    expect(friends.shares, 1);
  });
  testWidgets('closing an untouched profile card preserves a newer status received from another device', (tester) async {
    await panel(tester);
    await peek(tester);
    me.setProfile(status: 'Updated on tablet');
    await settle(tester);
    await tester.tapAt(const Offset(970, 130));
    await settle(tester);
    expect(keyed('profile-peek-status'), findsNothing);
    expect(me.status, 'Updated on tablet');
    expect(friends.shares, 0);
  });

  testWidgets('selecting stardust closes the small profile editor first', (tester) async {
    await panel(tester);
    await peek(tester);
    await press(tester, keyed('profile-peek-souls'));
    expect(find.byType(SoulsSheet), findsOneWidget);
    expect(keyed('profile-peek-banner'), findsNothing);
  });

  testWidgets('a cancelled banner selection keeps the current banner and closes the popup', (tester) async {
    var picks = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'pickImages') {
        picks++;
        return [];
      }
      return null;
    });
    await panel(tester, graphite: true);
    await peek(tester);
    await press(tester, keyed('profile-peek-banner-change'));
    await press(tester, keyed('profile-peek-banner-own'));
    expect(picks, 1);
    expect(friends.shares, 0);
    expect(keyed('profile-peek-banner'), findsNothing);
  });

  /// Leaves the field being written in, which keeps what it says.
  Future<void> leave(WidgetTester tester) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(tester);
  }

  testWidgets('leaving a field of the profile preserves the others changed on another device', (tester) async {
    await drawSettings(tester, const ProfileScreen(), desktop: true, size: const Size(1080, 1550));
    await tester.enterText(find.byType(EditableText).first, 'Robin Smith');
    me.setProfile(status: 'Away at lunch', bio: 'Outdoors', displayName: 'Robin on phone');
    await settle(tester);
    await leave(tester);
    expect((me.displayName, me.status, me.bio), ('Robin Smith', 'Away at lunch', 'Outdoors'));
    expect(friends.shares, 1);
    expect(find.text('Saved. Your friends will see it.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    me.setProfile(displayName: 'Edited elsewhere');
    await settle(tester);
    await tester.showKeyboard(find.byType(EditableText).first);
    await leave(tester);
    expect(me.displayName, 'Edited elsewhere');
    expect(friends.shares, 1);
    expect(tester.widget<EditableText>(find.byType(EditableText).first).controller.text, me.displayName);
  });

  testWidgets('the full editor trims each field as it is left, shares only changes and saves a link-sharing choice', (tester) async {
    await drawSettings(tester, const ProfileScreen(), desktop: true, size: const Size(1080, 1550));
    for (final (index, value) in [' Alex ', ' In  a meeting   ', ' Weekend hiking '].indexed) {
      await tester.enterText(find.byType(EditableText).at(index), value);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(friends.shares, index + 1);
    }
    expect((me.displayName, me.status, me.bio), ('Alex', 'In a meeting', 'Weekend hiking'));
    expect(tester.widget<EditableText>(find.byType(EditableText).at(1)).controller.text, 'In a meeting');
    await tester.showKeyboard(find.byType(EditableText).first);
    await leave(tester);
    expect(friends.shares, 3);
    await press(tester, find.byType(GlacierSwitch).first);
    expect(me.shareLinks, isTrue);
    expect(friends.shares, 4);
  });

  testWidgets('closing the profile keeps what was being written', (tester) async {
    await drawSettings(tester, const ProfileScreen(), desktop: true, size: const Size(1080, 1550));
    await tester.enterText(find.byType(EditableText).at(1), 'On a train');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    expect(me.status, 'On a train');
    expect(friends.shares, 1);
  });

  testWidgets('importing profile suggestions keeps a bio already typed and does not claim the imported username', (tester) async {
    store.set('me_username', '');
    await drawSettings(tester, const ProfileScreen(), desktop: true, size: const Size(1080, 1550));
    await tester.enterText(find.byType(EditableText).at(2), 'Keep this bio');
    tester
        .widget<SignUpFromSection>(find.byType(SignUpFromSection))
        .onFilled(
          SignUpProfile(
            from: 'Telegram',
            username: 'Robin',
            name: 'Alex',
            status: 'Running',
            bio: 'Imported',
            picture: ProfilePicture(sharp: face, small: face, full: face),
          ),
        );
    await settle(tester);
    expect(find.text('Filled in from Telegram. Now choose your username.'), findsOneWidget);
    expect(me.bio, 'Keep this bio');
    expect(me.displayName, 'Alex');
    expect(me.status, 'Running');
    expect(me.pictureOwn, face);
    expect(me.username, isNull);
  });

  for (final fails in [true, false]) {
    testWidgets('releasing a username waits for confirmation and keeps the name on failure (offline: $fails)', (tester) async {
      final sent = <Object?>[];
      me.asking = (q) async {
        sent.add(q['dir']);
        if (fails) throw MeError('Offline, try later');
        return {'ok': true};
      };
      await drawSettings(tester, const ProfileScreen(), desktop: true, size: const Size(1080, 1550));
      await selectText(tester, 'Identity');
      await selectText(tester, 'Give up @robin');
      expect(me.username, 'robin');
      await selectText(tester, 'Give it up');
      expect(sent, contains('release'));
      expect(me.username, fails ? 'robin' : null);
      if (fails) expect(find.text('Offline, try later'), findsOneWidget);
    });
  }

  testWidgets('an active profile bubble in a light preset has a visible focus ring', (tester) async {
    await drawSettings(
      tester,
      Align(
        alignment: Alignment.center,
        child: ProfileBubble(shown: true, onOpenProfile: () {}),
      ),
      app: AppState()..set('look', 'mist'),
    );
    final frame = find.ancestor(
      of: keyed('profile-bubble-face'),
      matching: find.byWidgetPredicate((w) => w is Container && w.foregroundDecoration is BoxDecoration),
    );
    final ring = tester.widget<Container>(frame.first).foregroundDecoration! as BoxDecoration;
    expect(ring.shape, BoxShape.circle);
    expect((ring.border! as Border).top.width, 2);
  });
  testWidgets('a cancelled phone picture choice keeps the current photo and publishes nothing', (tester) async {
    var picks = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'pickImages') {
        picks++;
        return [];
      }
      return null;
    });
    await drawSettings(tester, const ProfileScreen(), size: const Size(520, 2200));
    expectPage(tester, ProfileScreen, 'profile');
    await selectText(tester, 'Choose a picture');
    expect(picks, 1);
    expect(me.pictureOwn, isEmpty);
    expect(friends.shares, 0);
  });
  testWidgets('the profile warning identifies only the handle whose directory and on-chain identities disagree', (tester) async {
    final previous = OwnChain.names;
    final priorRpc = me.chainVia;
    addTearDown(() {
      OwnChain.names = previous;
      me.chainVia = priorRpc;
    });
    OwnChain.names = '0x${'12' * 20}';
    final relay = NetKeys.generate(), chain = NetKeys.generate();
    me.asking = (request) async => {'dir': 'whois', 'name': 'alex', 'id': relay.id, 'key': base64Encode(relay.public)};
    String word(int value) => value.toRadixString(16).padLeft(64, '0');
    // Local holderOf response in the contract's (bytes, bytes16, uint64) format.
    final result =
        '0x${word(96)}${chain.id.padRight(64, '0')}${word(1767225600)}${word(33)}${NetCrypto.hex(chain.public).padRight(128, '0')}';
    me.chainVia = ChainRpc(
      OwnChain.chain,
      post: (_, _) async => (status: 200, body: jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': result})),
    );
    final found = await tester.runAsync(() => me.whois('alex'));
    expect(found?.id, chain.id);
    await drawSettings(tester, const Text('Profile checks'));
    final context = tester.element(find.text('Profile checks'));
    chainWarning(context, 'robin');
    await settle(tester);
    expect(find.textContaining('disagree'), findsNothing);
    chainWarning(context, '@Alex');
    await settle(tester);
    expect(find.textContaining('disagree about who @alex is'), findsOneWidget);
  });
  testWidgets('the friend list validates, reports an offline request and clears the field on success', (tester) async {
    await drawSettings(tester, const BuddiesScreen());
    expectPage(tester, BuddiesScreen, 'friends');
    await tester.enterText(find.byType(EditableText), 'bad name');
    await selectText(tester, 'Send a friend request');
    expect(find.textContaining('Type their username'), findsOneWidget);
    expect(friends.calls, isEmpty);
    friends.offline = true;
    await tester.enterText(find.byType(EditableText), ' @maya ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('Friend requests unavailable'), findsOneWidget);
    friends.offline = false;
    await selectText(tester, 'Send a friend request');
    expect(friends.calls, ['ask maya', 'ask maya']);
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
    expect(friends.asked.single.username, 'maya');
  });

  testWidgets('pressing Enter twice while waiting submits only one friend request', (tester) async {
    friends.pending = Completer<Buddy>();
    await drawSettings(tester, const BuddiesScreen());
    await tester.enterText(find.byType(EditableText), 'maya');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    await tester.enterText(find.byType(EditableText), 'sky');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    friends.pending!.complete(const Buddy(username: 'maya', id: 'maya', key: '', state: 'asked'));
    await settle(tester);
    expect(friends.calls, ['ask maya']);
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'sky');
  });

  for (final accept in [true, false]) {
    testWidgets('pending and accepted friend menus keep the selected person (accept: $accept)', (tester) async {
      friends.all = const [
        Buddy(username: 'maya', name: 'Maya', id: '1', key: '', state: 'invited'),
        Buddy(username: 'sky', name: 'Sky', id: '2', key: '', state: 'yes', bio: 'Hiking'),
        Buddy(username: 'river', name: 'River', id: '3', key: '', state: 'asked'),
      ];
      await drawSettings(tester, const BuddiesScreen());
      await selectText(tester, 'Maya');
      await selectText(tester, accept ? 'Accept' : 'Decline');
      // A friend's row is the way to their card, what can be done with them under its More.
      await selectText(tester, 'Sky');
      expect(friends.calls, hasLength(1));
      await press(tester, keyed('profile-more'));
      await selectText(tester, 'Remove friend');
      await selectText(tester, 'River');
      await selectText(tester, 'Take it back');
      expect(friends.calls, [accept ? 'accept maya' : 'decline maya', 'remove sky', 'remove river']);
      expect(friends.all.map((b) => b.username), [if (accept) 'maya']);
    });
  }

  Future<void> until(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 500 && !ready(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(ready(), isTrue);
    await settle(tester);
  }

  for (final popup in [true, false]) {
    testWidgets('a cropped picture is saved and shared through the ${popup ? 'popup' : 'editor'}', (tester) async {
      final folder = Directory.systemTemp.createTempSync('uplink-profile-picture-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final chosen = File('${folder.path}/portrait.png')..writeAsBytesSync(pixels);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        if (call.method == 'pickImages') return [chosen.path];
        return null;
      });
      if (popup) {
        await panel(tester);
        await peek(tester);
        await press(tester, keyed('profile-peek-picture'));
      } else {
        await drawSettings(tester, const ProfileScreen(), desktop: true, size: const Size(1080, 1550));
        await selectText(tester, 'Appearance');
        await selectText(tester, 'Choose a picture');
      }
      await until(tester, () => keyed('picture-crop-use').evaluate().isNotEmpty);
      await press(tester, keyed('picture-crop-use'));
      await until(tester, () => me.pictureOwn.isNotEmpty);
      expect(friends.shares, 1);
      expect(img.decodeImage(base64Decode(me.pictureOwn)), isNotNull);
    });
  }

  testWidgets('an unreadable past picture is rejected and a previously saved image can be restored', (tester) async {
    store.set('me_picture_past', jsonEncode([face]));
    await drawSettings(tester, const PastPictures());
    await PastPictures.use(tester.element(find.byType(PastPictures)), 'not image data!');
    await settle(tester);
    expect(find.textContaining("Couldn't use that picture"), findsOneWidget);
    await press(tester, keyed('past-picture-0'));
    await until(tester, () => me.pictureOwn.isNotEmpty);
    expect(me.pictureOwn, face);
    expect(friends.shares, 1);
  });

  for (final mouse in [true, false]) {
    testWidgets('forgetting a saved picture requires confirmation (mouse: $mouse)', (tester) async {
      store.set('me_picture_past', jsonEncode([face]));
      await drawSettings(tester, const PastPictures());
      final item = keyed('past-picture-0');
      if (mouse) {
        await tester.tap(item, kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
      } else {
        await tester.longPress(item);
      }
      await settle(tester);
      expect(me.picturesPast, [face]);
      await selectText(tester, 'Forget it');
      expect(me.picturesPast, isEmpty);
      expect(friends.shares, 0);
    });
  }

  test('pending and failed username publishing states have distinct language', () {
    expect(chainWords('sending'), contains('Putting your username'));
    expect(chainWords('failed'), contains('tries again'));
  });
}
