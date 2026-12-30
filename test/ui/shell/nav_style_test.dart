import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart' show AppIcon;
import 'package:ghost_messaging/me/me.dart' show MemoryMeStore;
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/ui/circles/circle_face.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind;
import 'package:glacier/glacier.dart';

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';

/// One navigation on every page. Each style is pictured on a phone and a wide window, on the conversations and inside
/// a circle, at `build/themes/nav-style/<style>-<size>-<where>.png`.
Future<void> _fonts() async {
  final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
  await loader.load();
}

Circle _circle(String n, String name, String hue, String icon, {String? picture}) => Circle(
      seed: n * 64,
      owner: '',
      manifest: CircleManifest(owner: '', version: 1, name: name, hue: hue, icon: icon, picture: picture, spaces: [
        CircleSpace(seed: '${n}a' * 32, name: 'General', kind: SpaceKind.text),
        CircleSpace(seed: '${n}b' * 32, name: 'Lounge', order: 1),
      ]),
    );

final _owls = _circle('7', 'Night Owls', 'indigo', 'sparkles');
// With a picture of its own: a square one, a dark ground to its edges, which the rail's round must fill with none of
// the circle's colour round its rim.
final _alpha = _circle('8', 'Alpha Testers', 'teal', 'flask-conical', picture: base64.encode(File('test/fixtures/circle-face.png').readAsBytesSync()));

Future<void> _keep(WidgetTester tester, String name) async {
  final element = find.byType(WidgetsApp).evaluate().single;
  await tester.runAsync(() async {
    final image = await captureImage(element);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File('build/themes/nav-style/$name.png');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);
  setUp(() => ListPhone([
        ListPhone.conversation(1, '+15551230001', 'See you at 7', name: 'Maya Chen'),
        ListPhone.conversation(2, '+15551230002', 'The build is out', name: 'Sam Ortiz'),
      ]).install());
  tearDown(() async => Circles.instance.clear());

  for (final (platform, size) in [('desktop', const Size(1100, 740)), ('mobile', const Size(360, 720))]) {
    testWidgets('Contacts opens directly and My files sits above Archived on $platform', (tester) async {
      ListPhone([
        ListPhone.conversation(1, '+15550001', 'See you later', name: 'Maya'),
        ListPhone.conversation(2, '+15550002', 'Good night', name: 'Sam', archived: true),
      ]).install();
      final previous = Account.instance;
      addTearDown(() => Account.instance = previous);
      Account.instance = Account(
        relay: HubAccountRelay(),
        port: SmsAccountPort(),
        store: MemoryMeStore()..kept['acct_address'] = '0x52908400098527886E0F7030069857D2E4169EE7',
        profiles: AppAccountProfiles(),
      );
      await Circles.instance.join(_owls);
      final state = AppState()..set(NavStyle.pref, NavStyle.rail.name);
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), state, size: size, platform: platform, theme: 'dark');
      await settle(tester);
      final contacts = _key('rail-contacts');
      expect(_key('rail-connect'), findsNothing, reason: 'the phone host has no Connect shortcut');
      expect(contacts.hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(contacts).dy, greaterThan(tester.getBottomLeft(_key('rail-home')).dy));
      expect(tester.getBottomLeft(contacts).dy, lessThan(tester.getTopLeft(_key('rail-circle-${_owls.seed}')).dy));
      final wallet = _key('rail-wallet');
      expect(wallet.hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(wallet).dy, greaterThan(tester.getBottomLeft(_key('rail-circle-${_owls.seed}')).dy));
      expect(tester.getBottomLeft(wallet).dy, lessThan(tester.getTopLeft(_key('rail-new')).dy));
      for (final id in ['more', 'files', 'plugins', 'shop']) {
        expect(_key('rail-$id'), findsNothing);
      }
      // A mark is all there is of most places on the rail: it fills over half of its ring (NavRing.markScale).
      for (final id in ['rail-contacts', 'rail-wallet', 'rail-new']) {
        expect(tester.getSize(find.descendant(of: _key(id), matching: find.byType(AppIcon)).first).width / tester.getSize(_key(id)).width, greaterThan(.5), reason: id);
      }
      final files = _key('my-files-row'), archive = _key('archived-row');
      expect(files.hitTestable(), findsOneWidget);
      expect(archive.hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(files).dy, closeTo(tester.getTopLeft(archive).dy, 1));
      await _keep(tester, 'destinations-$platform');
      await tester.tap(_key('rail-profile'));
      await settle(tester);
      expect(_key('profile-peek-wallet').hitTestable(), findsOneWidget);
      await _keep(tester, 'wallet-shortcut-$platform');
      await tester.tap(_key('rail-profile'));
      await settle(tester);
      await tester.tap(contacts);
      await settle(tester);
      expect(_key('contacts'), findsOneWidget);
    });

    testWidgets('Wallet opens directly from the home rail on $platform', (tester) async {
      final state = AppState()..set(NavStyle.pref, NavStyle.rail.name);
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), state, size: size, platform: platform, theme: 'dark');
      await settle(tester);
      final wallet = _key('rail-wallet');
      expect(wallet.hitTestable(), findsOneWidget);
      await tester.tap(wallet);
      await settle(tester);
      expect(_key('wallet-home'), findsOneWidget);
    });

    testWidgets('Plugins and Shop are reachable from Settings on $platform', (tester) async {
      final state = AppState()
        ..set(NavStyle.pref, NavStyle.rail.name)
        ..setFlag('dev_mode', true);
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), state, size: size, platform: platform, theme: 'dark');
      await settle(tester);
      await tester.tap(_key('rail-settings'));
      await settle(tester);
      expect(_key('settings-plugins').hitTestable(), findsOneWidget);
      await _keep(tester, 'settings-$platform');
      await tester.tap(_key('settings-nav-look'));
      await settle(tester);
      final shop = _key('settings-shop');
      expect(shop, findsOneWidget);
      // The theme previews wrap to four rows on a narrow phone.
      if (shop.hitTestable().evaluate().isEmpty) {
        await Scrollable.ensureVisible(tester.element(shop), alignment: .5);
        await settle(tester);
      }
      expect(shop.hitTestable(), findsOneWidget);
      await _keep(tester, 'appearance-$platform');
    });
  }

  for (final (size, at) in [('phone', const Size(412, 892)), ('wide', const Size(1000, 760))]) {
    for (final style in NavStyle.values) {
      testWidgets('${style.name} on a $size: the conversations and a circle', (tester) async {
        await Circles.instance.join(_owls);
        await Circles.instance.join(_alpha);
        final state = AppState()..setTheme('light')..set(NavStyle.pref, style.name);
        final sheet = await loadSheet(tester);
        await pumpScreen(tester, sheet, const AppShell(), state, size: at);
        await settle(tester);
        await _keep(tester, '${style.name}-$size-home');
        // Mark all read and Share feedback are rows under the search in every style, not a ring of the rail or a button
        // beside the search.
        expect(_key('quick-mark-read'), findsOneWidget);
        expect(_key('share-feedback'), findsOneWidget);
        expect(tester.getTopLeft(_key('share-feedback')).dy, greaterThan(tester.getTopLeft(_key('quick-mark-read')).dy));
        // Share feedback opens over the whole app, in the middle of the window, not in the sidebar.
        await tester.tap(_key('share-feedback'));
        await settle(tester);
        expect(_key('feedback-drawer'), findsOneWidget);
        expect(tester.getCenter(_key('feedback-drawer')).dx, closeTo(at.width / 2, 2));
        await _keep(tester, '${style.name}-$size-feedback');
        await tester.tapAt(const Offset(4, 4));
        await settle(tester);
        expect(_key('feedback-drawer'), findsNothing);
        // What souls are opens over the whole app too, not in the list's column beside the rail (GMFB-76, Matt, Android
        // 0.12.48: "Viewing souls from the sidebar on mobile limits the popup to the sidebar instead it should open over
        // the whole app like the share feedback modal does").
        await tester.tap(_key('souls'));
        await settle(tester);
        expect(_key('souls-sheet'), findsOneWidget);
        expect(tester.getCenter(_key('souls-sheet')).dx, closeTo(at.width / 2, 2));
        await _keep(tester, '${style.name}-$size-souls');
        await tester.tapAt(const Offset(4, 4));
        await settle(tester);
        expect(_key('souls-sheet'), findsNothing);

        AppShellState.live!.openCircle(_owls);
        await settle(tester);
        await _keep(tester, '${style.name}-$size-circle');

        switch (style) {
          case NavStyle.classic:
            // The circle's own dock in place of the app's.
            expect(_key('nav-home'), findsOneWidget);
            expect(_key('nav-messages'), findsNothing);
          case NavStyle.dock:
            // The app's rings stay, inside the circle too. No Marketplace among them: the plugins are Settings › Plugins.
            expect(_key('nav-home'), findsNothing);
            for (final id in ['new', 'messages', 'contacts', 'archive', 'settings']) {
              expect(_key('nav-$id'), findsOneWidget, reason: id);
            }
            expect(_key('nav-marketplace'), findsNothing);
          case NavStyle.rail:
            // No pill: the rail, its circles by their faces, and Home taking the circle away.
            expect(_key('nav-messages'), findsNothing);
            // Settings stays below Contacts in both rail arrangements.
            final contacts = tester.getTopLeft(_key('rail-contacts')).dy, settings = tester.getTopLeft(_key('rail-settings')).dy;
            expect(settings, greaterThan(contacts));
            expect(_key('rail-archive'), findsNothing);
            expect(_key('rail-marketplace'), findsNothing);
            expect(_key('rail-circle-${_owls.seed}'), findsOneWidget);
            expect(_key('rail-circle-${_alpha.seed}'), findsOneWidget);
            await tester.tap(_key('rail-circle-${_alpha.seed}'));
            await settle(tester);
            expect(AppShellState.live!.openCircleSeed, _alpha.seed);
            // Its picture fills its face, one ring round it, the rail's halo.
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
            await settle(tester);
            await _keep(tester, '${style.name}-$size-picture-open');
            // The open circle's mark is a halo in its own colour round its face, not a bar at the rail's edge.
            final halo = tester.widget<AnimatedContainer>(_key('rail-halo-${_alpha.seed}'));
            expect(((halo.decoration as BoxDecoration).border as Border).top.color.a, 1, reason: 'whole round the open one');
            final other = tester.widget<AnimatedContainer>(_key('rail-halo-${_owls.seed}'));
            expect(((other.decoration as BoxDecoration).border as Border).top.color.a, 0, reason: 'none round the others');
            await tester.tap(_key('rail-home'));
            await settle(tester);
            expect(AppShellState.live!.circleOpen, isFalse);
        }

        // What is unread in Messages is counted on its ring, the rail's Home or the pill's Messages (GMFB-17, Matt:
        // "When messages have unreads the message bubble icon in the sidebar should show the count in a unread badge").
        AppShellState.live!.messagesUnread.value = 3;
        await tester.pump();
        final ring = _key(style == NavStyle.rail ? 'rail-home' : 'nav-messages');
        if (ring.evaluate().isNotEmpty) expect(find.descendant(of: ring, matching: find.text('3')), findsOneWidget, reason: 'the count on Messages');
        AppShellState.live!.messagesUnread.value = 0;
        await tester.pump();

        // Settings: the same navigation stays where it is unified, on a phone too.
        AppShellState.live!.settings();
        await settle(tester);
        await _keep(tester, '${style.name}-$size-settings');
        if (style == NavStyle.rail) expect(_key('rail-settings'), findsOneWidget);
      });
    }
  }

  // The rail's rings a little smaller on a computer, the pill's size on a phone.
  testWidgets('the rail\'s rings are smaller on a computer than on a phone', (tester) async {
    final sides = <String, double>{};
    for (final platform in ['mobile', 'desktop']) {
      final state = AppState()..set(NavStyle.pref, NavStyle.rail.name);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const AppShell(), state, size: const Size(1000, 760), platform: platform);
      await settle(tester);
      await _keep(tester, 'rail-$platform-rings');
      sides[platform] = tester.getSize(_key('rail-settings')).height;
    }
    expect(sides['desktop']!, lessThan(sides['mobile']! * 0.95));
    expect(sides['desktop']!, greaterThan(sides['mobile']! * 0.75));
  });
  testWidgets('Graphite rail icons stay borderless and tips sit six pixels from the visible face', (tester) async {
    await Circles.instance.join(_owls);
    final state = AppState()..set(NavStyle.pref, NavStyle.rail.name)..setTheme('dark');
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), state, size: const Size(1000, 760), platform: 'desktop', theme: 'dark');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 400));
    addTearDown(mouse.removePointer);
    final circle = find.descendant(of: _key('rail-circle-${_owls.seed}'), matching: find.byType(CircleFace));
    final contacts = _key('rail-contacts');
    void checkRail() {
      expect(_key('rail-halo-${_owls.seed}'), findsNothing);
      expect(tester.widget<CircleFace>(circle).ringed, isFalse);
      final marks = tester.widgetList<Container>(find.descendant(of: contacts, matching: find.byType(Container)))
          .map((c) => c.decoration).whereType<BoxDecoration>();
      expect(marks, isNotEmpty);
      expect(marks.every((decoration) => decoration.border == null), isTrue);
    }
    checkRail();
    for (final (item, name) in [(circle, 'Night Owls'), (contacts, 'Contacts')]) {
      final face = tester.getRect(item);
      await mouse.moveTo(face.center);
      await tester.pump(const Duration(milliseconds: 600));
      checkRail();
      final tip = tester.getRect(find.ancestor(of: find.text(name), matching: find.byType(IgnorePointer)).first);
      expect(tip.left - face.right, closeTo(6, 0.5), reason: name);
      expect(tip.center.dy, closeTo(face.center.dy, 0.5));
      await mouse.moveTo(const Offset(600, 400));
      await tester.pump();
      expect(find.text(name), findsNothing);
    }
    await tester.tap(circle);
    await settle(tester);
    expect(tester.widget<CircleFace>(circle).selected, isTrue);
    checkRail();
    await tester.tap(contacts);
    await settle(tester);
    checkRail();
  });

  // No word under the rail's places: each ring's name comes beside it under the mouse, and goes when the mouse leaves.
  testWidgets('the rail\'s places have no words under them; a mouse over one shows its name', (tester) async {
    final state = AppState()..set(NavStyle.pref, NavStyle.rail.name);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), state, size: const Size(1000, 760), platform: 'desktop');
    await settle(tester);
    for (final id in ['messages', 'new', 'add-circle', 'contacts', 'settings', 'profile', 'feedback']) {
      expect(_key('rail-word-$id'), findsNothing, reason: id);
    }
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 400));
    addTearDown(mouse.removePointer);
    for (final (ring, name) in [('rail-contacts', 'Contacts'), ('rail-new', 'New'), ('rail-settings', 'Settings')]) {
      expect(find.text(name), findsNothing, reason: '$name before the mouse is over it');
      await mouse.moveTo(tester.getCenter(_key(ring)));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text(name), findsOneWidget, reason: '$name under the mouse');
      final tip = tester.getRect(find.text(name));
      expect(tip.left, greaterThan(tester.getRect(_key(ring)).right - 1), reason: '$name beside its ring');
      await mouse.moveTo(const Offset(600, 400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(name), findsNothing, reason: '$name gone once the mouse leaves');
    }
  });

  // Under Uplink's own look the rail's marks are round, their ring soft, and a circle's face has no line round it.
  testWidgets('the rail\'s marks are round with a soft ring, and a circle\'s face has no line', (tester) async {
    await Circles.instance.join(_owls);
    final state = AppState()..setTheme('light')..set(NavStyle.pref, NavStyle.rail.name);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), state, size: const Size(1000, 760), platform: 'desktop');
    await settle(tester);
    await _keep(tester, 'rail-round-marks');
    final t = tester.element(_key('rail-contacts')).tokens;
    expect(t.raw('app-rail-marks')?.trim(), 'plain', reason: 'Uplink\'s own look');
    final rings = [
      for (final c in tester.widgetList<Container>(find.descendant(of: _key('rail-contacts'), matching: find.byType(Container))))
        if (c.decoration case BoxDecoration(border: final Border b, borderRadius: final BorderRadius r)) (b, r),
    ];
    expect(rings, isNotEmpty);
    final (border, radius) = rings.first;
    final side = tester.getSize(_key('rail-contacts')).shortestSide;
    expect(radius.topLeft.x, greaterThanOrEqualTo(side / 2 - 1), reason: 'a circle, not a rounded square');
    expect(border.top.color, t.color('glacier-border'), reason: 'a step softer than the strong border');
    final faceLines = tester.widgetList<DecoratedBox>(find.descendant(of: _key('rail-circle-${_owls.seed}'), matching: find.byType(DecoratedBox))).where(
          (d) => d.position == DecorationPosition.foreground && d.decoration is BoxDecoration && (d.decoration as BoxDecoration).border != null,
        );
    expect(faceLines, isEmpty, reason: 'no hairline round a circle\'s face');
  });
}
