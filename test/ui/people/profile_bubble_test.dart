import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/common/common.dart' show Avatar;
import 'package:ghost_messaging/ui/calls/call_sign.dart';
import 'package:ghost_messaging/ui/people/picture_crop.dart';
import 'package:ghost_messaging/ui/people/your_callsign.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/people/profile.dart';
import 'package:ghost_messaging/ui/people/profile_card.dart' show ProfileFace;
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:glacier/glacier.dart';
import 'package:image/image.dart' as img;

import '../../../tool/l10n.dart' as l10n;
import '../../support/list_harness.dart';
import '../../support/profile_art.dart';
import '../../support/space_call_harness.dart' show SpaceHarness;

/// The profile bubble at the rail's foot (lib/ui/people/profile_bubble.dart): where it stands, the mark it wears, and what
/// its card does.
///
/// Since 2026-12-11 it is the face of the island at the sidebar's foot (Matt: "I like the "from your face" version
/// with the settings cog included to the right"; lib/ui/people/profile_island.dart). Your status and the ways of being shown
/// are written and chosen in the island itself (test/ui/people/profile_island_test.dart), so the card hung from it has neither.
Finder _key(String k) => find.byKey(ValueKey(k));

const _phone = Size(412, 892), _wide = Size(1000, 760);

void main() {
  late AppState state;

  setUp(() {
    // Three days back, so the list shows its weekday, the same width at any hour, where the time of day ("1:42 PM",
    // "12:42 PM") made the pictures differ by the hour they were made.
    ListPhone([ListPhone.conversation(1, '+15551230001', 'See you at 7', name: 'Maya Chen', minutes: 3 * 24 * 60)]).install();
    state = AppState();
  });

  Future<void> frame(WidgetTester tester,
      {Size size = _wide, Map<String, String> more = const {}, String platform = 'mobile', bool dark = false, TextDirection? direction}) async {
    final store = MemoryMeStore()..set('me_username', 'matt')..set('me_display', 'Matt');
    more.forEach(store.set);
    await Me.instance.start(store, ValueNotifier(0), () => null);
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    state.set(NavStyle.pref, NavStyle.rail.name);
    state.setTheme(dark ? 'dark' : 'light');
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), state, size: size, platform: platform, direction: direction);
  }

  for (final (platform, size) in [('mobile', _phone), ('desktop', _wide)]) {
    testWidgets('Wallet opens from your profile and closes the popup on $platform', (tester) async {
      await frame(tester, size: size, platform: platform, dark: true);
      await tester.tap(_key('rail-profile'));
      await settle(tester);
      final wallet = _key('profile-peek-wallet');
      expect(wallet.hitTestable(), findsOneWidget);
      expect(tester.getCenter(wallet).dx, greaterThan(tester.getCenter(_key('profile-peek-mark-online')).dx));
      await tester.tap(wallet);
      await settle(tester);
      expect(wallet, findsNothing);
      expect(_key('wallet-home'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the App Store profile has no Wallet shortcut', (tester) async {
    StoreBuild.testAs(true);
    addTearDown(() => StoreBuild.testAs(null));
    await frame(tester, size: _phone);
    await tester.tap(_key('rail-profile'));
    await settle(tester);
    expect(_key('profile-peek-name'), findsOneWidget);
    expect(_key('profile-peek-wallet'), findsNothing);
  });

  testWidgets('Crystal Valley fits the personal popup and sidebar', (tester) async {
    const look = Cosmetics(decoration: 'crystal-valley', frame: 'crystal-valley', nameplate: 'crystal-valley');
    await frame(tester, more: {'me_cosmetics': jsonEncode(look.toJson())});
    await tester.tap(_key('rail-profile'));
    await settle(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 160)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_key('decoration-crystal-valley'), findsWidgets);
    expect(_key('frame-crystal-valley'), findsOneWidget);
    expect(_key('np-art-crystal-valley'), findsWidgets);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/profile-plate/valley-popup.png'));
    await tester.tap(_key('rail-profile'));
    await settle(tester);
  });

  // The Space Station set: "the profile frame", then "the profile popup decoration".
  testWidgets('wearing the Space Station set: the frame round your face and the frame round the card', (tester) async {
    const station = Cosmetics(decoration: 'space-station', frame: 'space-station');
    CosmeticArt.instance.reset({for (final k in [CosmeticKind.decoration, CosmeticKind.frame]) CosmeticCatalog.find(k, 'space-station')!.asset});
    addTearDown(() => CosmeticArt.instance.reset());
    await frame(tester, more: {'me_cosmetics': jsonEncode(station.toJson())});
    await tester.tap(_key('rail-profile'));
    // The frame's art is read off the main thread.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(_key('decoration-space-station'), findsOneWidget);
    expect(_key('frame-space-station'), findsOneWidget);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/space-station-look/profile-popup.png'));
    await tester.tap(_key('rail-profile'));
    await settle(tester);
  });

  testWidgets('it is in the panel over the foot, Settings at its end, and wears how you are shown', (tester) async {
    await frame(tester);
    // In the profile panel over the foot of the rail and the list, Settings at its end
    // (test/ui/people/profile_panel_test.dart). Contacts scrolls below the circles.
    final bubble = tester.getRect(_key('rail-profile')), settings = tester.getRect(_key('rail-settings')), contacts = tester.getRect(_key('rail-contacts'));
    expect(bubble.top, greaterThan(contacts.bottom - 1));
    expect(bubble.right, lessThan(settings.left + 1));
    expect(settings.center.dy, closeTo(bubble.center.dy, 1));
    expect(_key('profile-bubble-mode-online'), findsOneWidget);
    // No card until it is pressed.
    expect(_key('profile-peek-name'), findsNothing);
  });

  // The mark was over half the rail's face twice:
  // In the island the face is large, most of the island's own height, so its mark is a profile's share of it, at its
  // corner as the card's is.
  for (final platform in ['mobile', 'desktop']) {
    testWidgets('its mark is a profile\'s share of the island\'s large face ($platform)', (tester) async {
      await frame(tester, platform: platform);
      final ring = tester.element(_key('rail-profile')).tokens.lenOf('2.875rem');
      final face = tester.getRect(_key('profile-bubble-face')), mark = tester.getRect(_key('profile-bubble-mode-online'));
      expect(face.width, closeTo(ring, 0.01));
      final dot = Avatar.dotOnProfile(ring);
      expect(mark.width, closeTo(dot, 0.01));
      expect(mark.width, lessThan(face.width * 0.35), reason: 'not humungous');
      expect(face.right - mark.center.dx, closeTo(Avatar.dotAt(ring, dot) + dot / 2, 0.01));
      expect(face.bottom - mark.center.dy, closeTo(Avatar.dotAt(ring, dot) + dot / 2, 0.01));
    });
  }

  // The card's mark was anyone's 0.58 of its big face, "humungous": a profile's own share now.
  testWidgets('its card\'s mark is a profile\'s share of the face', (tester) async {
    await frame(tester);
    await tester.tap(_key('rail-profile'));
    await settle(tester);
    final face = tester.element(_key('rail-profile')).tokens.lenOf('4.5rem');
    final mark = tester.getSize(_key('profile-peek-mark-online'));
    expect(mark.width, closeTo(Avatar.dotOnProfile(face), 0.01));
    expect(mark.width, lessThan(face * 0.35));
  });

  // Pictures of the rail's foot and the card open from it, on a computer, light and dark.
  for (final dark in [false, true]) {
    testWidgets('pictures: the rail\'s face and its card (${dark ? 'dark' : 'light'})', (tester) async {
      await SpaceHarness.load(tester);
      // Restore a stable phone after the font harness installs blank channels.
      ListPhone([
        {...ListPhone.conversation(1, '+15551230001', 'See you at 7', name: 'Maya Chen'), 'date': DateTime(2020, 1, 20).millisecondsSinceEpoch},
      ]).install();
      await frame(tester, platform: 'desktop', dark: dark);
      await tester.tap(_key('rail-profile'));
      await settle(tester);
      await settleProfileArt(tester);
      expect(_key('profile-peek-mark-online'), findsOneWidget);
      await expectLater(find.byType(WidgetsApp), matchesGoldenFile('expected/profile-card-rail-${dark ? 'dark' : 'light'}.png'));
    });
  }

  // The
  // card was cut rounder than the popover it hangs in, so its border stood off the banner at every corner. The panel's
  // outline is one hairline stroke along its box, at the kit's radius: the card fills that box, cut to the same curve.
  for (final dark in [false, true]) {
    testWidgets('its card is cut to the popover\'s own outline at every corner (${dark ? 'dark' : 'light'})', (tester) async {
      await frame(tester, platform: 'desktop', dark: dark);
      await tester.tap(_key('rail-profile'));
      await settle(tester);
      final glass = find.ancestor(of: _key('profile-peek-all'), matching: find.byType(GlacierArrowGlass));
      final cut = find.descendant(of: glass, matching: find.byType(ClipRRect)).first;
      final t = tester.element(glass).tokens;
      expect(tester.getRect(cut), tester.getRect(glass));
      expect(tester.widget<GlacierArrowGlass>(glass).radius, isNull, reason: 'the kit\'s lg');
      expect(tester.widget<ClipRRect>(cut).borderRadius, BorderRadius.circular(t.radius('lg')));
    });
  }

  // Drawn right to left the marks keep to the face's end corner, its bottom left there, as on anyone's face.
  for (final lang in ['ar', 'fa', 'he', 'ur']) {
    testWidgets('$lang: the marks at the bottom left of the face, right to left', (tester) async {
      final en = l10n.readArb(File('assets/l10n/app_en.arb')), there = l10n.readArb(File('assets/l10n/app_$lang.arb'));
      Words.instance.setForTest(lang, {for (final e in there.entries) if (en[e.key] != null) en[e.key]!: e.value});
      addTearDown(() => Words.instance.setForTest('en', const {}));
      await frame(tester, platform: 'desktop', direction: TextDirection.rtl);
      final face = tester.getRect(_key('profile-bubble-face')), mark = tester.getRect(_key('profile-bubble-mode-online'));
      final dot = Avatar.dotOnProfile(face.width), at = Avatar.dotAt(face.width, dot) + dot / 2;
      expect(mark.center.dx - face.left, closeTo(at, 0.01));
      expect(face.bottom - mark.center.dy, closeTo(at, 0.01));
      await tester.tap(_key('rail-profile'));
      await settle(tester);
      final big = tester.element(_key('rail-profile')).tokens.lenOf('4.5rem');
      final card = tester.getRect(_key('profile-peek-mark-online'));
      final pic = tester.getRect(find.byWidgetPredicate((w) => w is ProfileFace && w.size == big));
      expect(card.width, closeTo(Avatar.dotOnProfile(big), 0.01));
      expect(card.left, lessThan(pic.center.dx - big * 0.2), reason: 'on the face\'s left, where its end is');
      expect(card.bottom, greaterThan(pic.center.dy + big * 0.2));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('its card: who you are, hung above the island; your status and how you are shown are the island\'s', (tester) async {
    await frame(tester);
    await tester.tap(_key('rail-profile'));
    await settle(tester);
    expect(find.descendant(of: _key('profile-peek-name'), matching: find.text('Matt')), findsOneWidget);
    expect(find.text('@matt'), findsOneWidget);
    // Above the island it hangs from, inside the window.
    final card = tester.getRect(_key('profile-peek-all'));
    expect(card.bottom, lessThan(tester.getRect(_key('rail-profile')).top));
    expect(card.top, greaterThan(0));
    // The status and the ways of being shown are in the island under it, once: not in the card too.
    expect(_key('profile-peek-status'), findsNothing);
    expect(_key('profile-peek-mode'), findsNothing);
    expect(_key('island-status'), findsOneWidget);
    await tester.tap(_key('island-mode-busy'));
    await settle(tester);
    expect(Me.instance.presenceMode, 'busy');
    expect(_key('profile-bubble-mode-busy'), findsOneWidget);
    expect(_key('profile-peek-mark-busy'), findsOneWidget, reason: 'the card\'s face wears it too');
    // A press anywhere else puts the card away.
    await tester.tapAt(const Offset(700, 100));
    await settle(tester);
    expect(_key('profile-peek-name'), findsNothing);
  });

  testWidgets('the callsign opens from the profile menu, replays, and returns to the app', (tester) async {
    await SpaceHarness.load(tester);
    await frame(tester);
    await tester.tap(_key('rail-profile'));
    await settle(tester);
    await tester.tap(_key('profile-peek-callsign'));
    await settle(tester);
    expect(_key('profile-peek-callsign'), findsNothing);
    expect(_key('rail-profile'), findsOneWidget, reason: 'the app stays behind the callsign');
    expect(find.text('Your callsign'), findsOneWidget);
    expect(find.descendant(of: _key('callsign-popup'), matching: find.text('Matt')), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(_key('callsign-replay'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1400));
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/callsign/reveal.png'));
    await tester.tap(_key('callsign-done'));
    await settle(tester);
    expect(_key('callsign-done'), findsNothing);
    expect(_key('rail-profile'), findsOneWidget);
  });

  testWidgets('reduced motion keeps all four arcs visible on a short phone', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await frame(tester, size: const Size(340, 540));
    final nav = Navigator.of(tester.element(find.byType(AppShell)), rootNavigator: true);
    final done = showYourCallsign(nav, welcome: true);
    await settle(tester);
    expect(tester.widget<SignMark>(find.byType(SignMark)).still, isTrue);
    expect(find.descendant(of: _key('callsign-popup'), matching: find.text('Matt')), findsOneWidget);
    await tester.ensureVisible(_key('callsign-done'));
    await tester.tap(_key('callsign-done'));
    await settle(tester);
    await done;
    expect(tester.takeException(), isNull);
  });

  testWidgets('All profile settings opens the profile in a window of its own and puts the card away', (tester) async {
    await frame(tester);
    await tester.tap(_key('rail-profile'));
    await settle(tester);
    await tester.tap(_key('profile-peek-all'));
    await settle(tester);
    expect(find.descendant(of: _key('profile-modal'), matching: find.byType(ProfileScreen)), findsOneWidget);
    expect(_key('profile-callsign'), findsOneWidget);
    expect(_key('profile-peek-name'), findsNothing);
    expect(profileEditorOpen.value, isTrue);
    // Its cross closes it.
    await tester.tap(_key('profile-close'));
    await settle(tester);
    expect(find.byType(ProfileScreen), findsNothing);
    expect(profileEditorOpen.value, isFalse);
    // A press outside it closes it too.
    await tester.tap(_key('rail-profile'));
    await settle(tester);
    await tester.tap(_key('profile-peek-all'));
    await settle(tester);
    expect(find.byType(ProfileScreen), findsOneWidget);
    await tester.tapAt(const Offset(4, 400));
    await settle(tester);
    expect(find.byType(ProfileScreen), findsNothing);
  });

  testWidgets('changing the username and placing a picture are pages of the profile\'s window, not windows over it', (tester) async {
    await frame(tester);
    unawaited(openProfileEditor(AppShellState.live!.context));
    await settle(tester);
    Finder inWindow(String k) => find.descendant(of: _key('profile-modal'), matching: _key(k));
    final barriers = find.byType(ModalBarrier).evaluate().length;
    await tester.ensureVisible(_key('edit-username'));
    await settle(tester);
    await tester.tap(_key('edit-username'));
    await settle(tester);
    expect(inWindow('username-editor'), findsOneWidget);
    expect(find.text('Change username'), findsOneWidget, reason: 'its title, once');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(_key('username-editor'), findsNothing);
    expect(find.byType(ProfileScreen), findsOneWidget);

    final picture = img.encodePng(img.Image(width: 64, height: 48));
    final crop = showPictureCrop(tester.element(find.byType(ProfileScreen)), picture);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(tester);
    expect(inWindow('picture-crop'), findsOneWidget);
    expect(find.text('Position your picture'), findsOneWidget, reason: 'its title, once');
    expect(find.byType(ModalBarrier).evaluate().length, lessThanOrEqualTo(barriers));
    await tester.tap(_key('picture-crop-use'));
    await settle(tester);
    expect(await crop, isNotNull);
    await tester.tap(_key('profile-close'));
    await settle(tester);
    expect(profileEditorOpen.value, isFalse);
  });

  testWidgets('on a phone the profile opens over the whole screen, with a cross to close it', (tester) async {
    await frame(tester, size: const Size(412, 892));
    final shell = AppShellState.live!;
    unawaited(openProfileEditor(shell.context));
    await settle(tester);
    expect(_key('profile-modal'), findsNothing);
    final page = find.byType(ProfileScreen);
    expect(page, findsOneWidget);
    expect(tester.getSize(page), const Size(412, 892));
    await tester.tap(_key('profile-close'));
    await settle(tester);
    expect(page, findsNothing);
  });

  testWidgets('the banner is changed from the card: the pencil on it opens the banners, a press wears one', (tester) async {
    await frame(tester);
    await tester.tap(_key('rail-profile'));
    await settle(tester);
    expect(_key('profile-peek-banners'), findsNothing);
    await tester.tap(_key('profile-peek-banner-change'));
    await settle(tester);
    expect(_key('profile-peek-banner-none'), findsOneWidget);
    await tester.tap(_key('profile-peek-banner-midnight-fog'));
    await settle(tester);
    expect(Me.instance.cosmetics.banner, 'midnight-fog');
    expect(_key('profile-peek-name'), findsOneWidget, reason: 'the card stays');
    await tester.tap(_key('profile-peek-banner-none'));
    await settle(tester);
    expect(Me.instance.cosmetics.banner, isEmpty);
    // The pencil again puts them away.
    await tester.tap(_key('profile-peek-banner-change'));
    await settle(tester);
    expect(_key('profile-peek-banners'), findsNothing);
  });

  testWidgets('the badge beside your name is chosen from a list hung from it, and the card stays open', (tester) async {
    await frame(tester, more: {'me_special': 'founder,alpha'});
    expect(Me.instance.special, ['founder', 'alpha']);
    await tester.tap(_key('rail-profile'));
    await settle(tester);
    expect(_key('profile-peek-badge'), findsOneWidget);
    expect(_key('profile-peek-badge-alpha'), findsNothing);
    await tester.tap(_key('profile-peek-badge'));
    await settle(tester);
    expect(find.text('Founder'), findsOneWidget);
    expect(find.text('Tried it before anyone else'), findsOneWidget);
    await tester.tap(_key('profile-peek-badge-alpha'));
    await settle(tester);
    expect(Me.instance.showcase, 'alpha');
    expect(_key('profile-peek-badge-alpha'), findsNothing, reason: 'the list is put away');
    expect(_key('profile-peek-name'), findsOneWidget, reason: 'the card is not');
    // A press outside both now puts the card away.
    await tester.tapAt(const Offset(700, 100));
    await settle(tester);
    expect(_key('profile-peek-name'), findsNothing);
  });

  testWidgets('no badge to choose where you have none', (tester) async {
    await frame(tester);
    await tester.tap(_key('rail-profile'));
    await settle(tester);
    expect(_key('profile-peek-badge'), findsNothing);
  });

  testWidgets('on a phone the card fits above the panel', (tester) async {
    await frame(tester, size: _phone);
    await tester.tap(_key('rail-profile'));
    await settle(tester);
    final all = tester.getRect(_key('profile-peek-all'));
    expect(all.bottom, lessThan(tester.getRect(_key('rail-profile')).top));
    expect(all.left, greaterThan(0));
    expect(all.right, lessThan(_phone.width));
    expect(tester.takeException(), isNull);
  });
}
