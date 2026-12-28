import 'package:ghost_messaging/stardust/stardust_v2.dart' show StardustSpent;
// The shop's fitting room, where a whole look is tried on before it is bought. Covers phones,
// computers, German and Arabic on a small screen, and the builds and devices where buying is not allowed.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/stardust/stardust_here.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/shop/shop_page.dart';
import 'package:ghost_messaging/ui/people/souls.dart' show SoulFlame, soulsCount;

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

Finder key(String name) => find.byKey(ValueKey(name));

Future<void> press(WidgetTester tester, String id) async {
  await tester.ensureVisible(key(id));
  await tester.pump();
  await tester.tap(key(id));
  await settle(tester);
}

void main() {
  setUp(() async {
    await Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null);
    ShopPage.sampleCheckout = (item, _) async {
      await Me.instance.buy(item);
      return const StardustSpent(done: true);
    };
  });
  const out = '../build/shop';
  tearDown(() async {
    StoreBuild.testAs(null);
    StardustHere.testAsIPhone(null);
    ShopPage.sampleCheckout = null;
    Me.instance.asking = null;
    await Me.instance.forgetOwned();
    await Me.instance.seedSouls(0);
  });

  for (final (platform, size) in [('desktop', const Size(1120, 800)), ('mobile', const Size(390, 844)), ('small', const Size(320, 640))]) {
    testWidgets('shop layout and reversible fitting on $platform', (tester) async {
      final h = await SpaceHarness.load(tester);
      final me = Me.instance;
      await me.seedSouls(7200);
      final before = me.cosmetics;
      final requests = <String>[];
      me.asking = (what) async {
        requests.add(what['dir'].toString());
        return {'ok': false};
      };
      final dark = platform != 'small';
      await h.shoot(tester, const ShopPage(), 'browse-$platform', dark: dark, size: size, dir: out);
      expect(find.byType(SoulFlame), findsWidgets);
      final fit = tester.getRect(key('shop-fitting-room'));
      final first = tester.getRect(key('shop-try-d-orbit'));
      if (platform == 'desktop') {
        expect(fit.left, greaterThan(first.right));
      } else {
        expect(fit.bottom, lessThan(first.top));
      }
      await press(tester, 'shop-try-set');
      final orbit = CosmeticCatalog.forSale.where((c) => c.id == 'orbit');
      expect(orbit.length, 2);
      expect(tester.widget<Text>(key('shop-total')).data, soulsCount(orbit.fold<int>(0, (sum, c) => sum + c.price!)));
      await h.again(tester, 'set-$platform', dark: dark, dir: out);
      await press(tester, 'shop-mode-chat');
      expect(key('shop-chat-preview'), findsOneWidget);
      await h.again(tester, 'chat-$platform', dark: dark, dir: out);
      await press(tester, 'shop-try-set');
      expect(key('shop-total'), findsNothing);
      await press(tester, 'shop-try-d-orbit');
      await press(tester, 'shop-try-d-lotus');
      if (platform != 'desktop') {
        await tester.tap(key('shop-return'));
        await settle(tester);
      }
      expect(key('shop-remove-d-orbit'), findsNothing);
      expect(key('shop-remove-d-lotus'), findsOneWidget);
      expect(tester.widget<Text>(key('shop-total')).data, '5,000');
      await press(tester, 'shop-save-d-lotus');
      await press(tester, 'shop-filter-saved');
      expect(key('shop-item-d-orbit'), findsNothing);
      expect(key('shop-item-d-lotus'), findsOneWidget);
      await press(tester, 'shop-next');
      await press(tester, 'shop-try-set');
      expect(key('shop-remove-sakura'), findsOneWidget);
      await press(tester, 'shop-try-set');
      expect(key('shop-item-d-orbit'), findsNothing, reason: 'Undo restores the saved filter and previous look');
      expect(key('shop-remove-d-lotus'), findsOneWidget);
      await press(tester, 'shop-next');
      await press(tester, 'shop-try-set');
      expect(key('shop-remove-pe-aurora'), findsOneWidget);
      expect(key('shop-profile-preview'), findsOneWidget);
      expect(me.cosmetics, before);
      expect(me.souls, 7200);
      expect(requests, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final lang in ['de', 'ar']) {
    testWidgets('localized fitting room on a small phone in $lang', (tester) async {
      final h = await SpaceHarness.load(tester);
      final words = Words.instance;
      Map<String, String> read(String code) => Words.parseArb(File('assets/l10n/app_$code.arb').readAsStringSync());
      final en = read('en');
      words.setForTest(lang, {for (final e in read(lang).entries) if (en.containsKey(e.key)) en[e.key]!: e.value});
      addTearDown(() => words.setForTest('en', const {}));
      expect('Fitting room'.t, isNot('Fitting room'));
      final page = Directionality(textDirection: words.direction, child: const ShopPage());
      await h.shoot(tester, page, 'browse-$lang', size: const Size(320, 640), dir: out);
      final previous = tester.getCenter(key('shop-previous')).dx;
      final next = tester.getCenter(key('shop-next')).dx;
      expect(previous > next, lang == 'ar');
      await press(tester, 'shop-try-set');
      expect(find.text('Fitting room'.t), findsOneWidget);
      expect(tester.widget<Text>(key('shop-total')).data, '5,000');
      await h.again(tester, 'fitting-$lang', dir: out);
      await press(tester, 'shop-review');
      expect(find.text('Review purchase'.t), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a five-piece look survives resizing and shows any shortfall before checkout', (tester) async {
    final h = await SpaceHarness.load(tester);
    await Me.instance.seedSouls(1000);
    await h.shoot(tester, const ShopPage(), 'mixed', size: const Size(1120, 800), dark: true, dir: out);
    await press(tester, 'shop-try-d-orbit');
    await press(tester, 'shop-try-prism');
    await press(tester, 'shop-try-np-galaxy');
    await press(tester, 'shop-filter-effects');
    await press(tester, 'shop-try-pe-aurora');
    await press(tester, 'shop-filter-frames');
    await press(tester, 'shop-try-fr-star-spine');
    expect(tester.widget<Text>(key('shop-total')).data, '13,500');
    tester.view.physicalSize = const Size(640, 1280);
    await settle(tester);
    expect(tester.widget<Text>(key('shop-total')).data, '13,500');
    await h.again(tester, 'all-kinds', dark: true, dir: out);
    await press(tester, 'shop-review');
    expect(find.text('Still needed'), findsOneWidget);
    expect(tester.widget<Text>(key('shop-remaining')).data, '12,500');
    await h.again(tester, 'mobile-review', dark: true, dir: out);
    expect(Me.instance.souls, 1000);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Crystal Valley can be tried together, bought separately and worn together', (tester) async {
    final h = await SpaceHarness.load(tester);
    final me = Me.instance;
    final store = MemoryMeStore()..set('me_username', 'echo')..set('me_display', 'Echo');
    await tester.runAsync(() => me.start(store, ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => me.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    final before = me.cosmetics;
    await me.seedSouls(3000);
    final bought = <String>[];
    me.asking = (what) async {
      expect(what['dir'], 'shop-buy');
      bought.add(what['item'] as String);
      return {
        'dir': 'shop-buy',
        'ok': true,
        'item': bought.last,
        'n': 3000 - bought.length * 1000,
        'owned': [...bought],
      };
    };
    await h.shoot(tester, const ShopPage(), 'crystal-valley', size: const Size(1120, 800), dark: true, dir: out);
    await press(tester, 'shop-previous');
    await press(tester, 'shop-try-set');
    expect(key('shop-profile-preview'), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await h.again(tester, 'crystal-valley-try', dark: true, dir: out);
    for (final keyName in ['decoration-crystal-valley', 'np-art-crystal-valley', 'fr-art-crystal-valley']) {
      expect(find.descendant(of: key('shop-fitting-room'), matching: key(keyName)), findsOneWidget);
    }
    tester.view.physicalSize = const Size(780, 1688);
    await settle(tester);
    await h.again(tester, 'crystal-valley-phone', dark: true, dir: out);
    expect(tester.widget<Text>(key('shop-total')).data, '3,000');
    tester.view.physicalSize = const Size(2240, 1600);
    await settle(tester);
    expect(me.cosmetics, before);
    expect(bought, isEmpty);
    for (final (kind, label, total) in [
      ('d', 'border', '3,000'),
      ('np', 'nameplate', '2,000'),
      ('fr', '· Profile frame', '1,000'),
    ]) {
      expect(key('shop-remove-$kind-crystal-valley'), findsOneWidget);
      expect(tester.widget<Text>(key('shop-total')).data, total);
      await press(tester, 'shop-review');
      await tester.tap(find.text('Buy Crystal Valley $label'));
      await settle(tester);
      expect(bought, isNotEmpty);
      expect(bought.last, '$kind:crystal-valley');
      await tester.pump(const Duration(seconds: 4));
    }
    expect(key('shop-total'), findsNothing);
    expect(me.souls, 0);
    await press(tester, 'shop-review');
    expect(me.cosmetics.toJson(), containsPair('d', 'crystal-valley'));
    expect(me.cosmetics.toJson(), containsPair('np', 'crystal-valley'));
    expect(me.cosmetics.toJson(), containsPair('fr', 'crystal-valley'));
    await press(tester, 'shop-review');
    expect(me.cosmetics, before);
    expect(bought, ['d:crystal-valley', 'np:crystal-valley', 'fr:crystal-valley']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('review spends only the chosen ID and excludes owned items from the total', (tester) async {
    final h = await SpaceHarness.load(tester);
    final me = Me.instance;
    await me.seedSouls(8000);
    final bought = <String>[];
    me.asking = (what) async {
      expect(what['dir'], 'shop-buy');
      bought.add(what['item'] as String);
      return {
        'dir': 'shop-buy',
        'ok': true,
        'item': bought.last,
        'n': 8000 - 2500 * bought.length,
        'owned': [...bought],
      };
    };
    await h.shoot(tester, const ShopPage(), 'order', size: const Size(960, 760), dir: out);
    await press(tester, 'shop-try-set');
    await press(tester, 'shop-review');
    expect(key('shop-order'), findsOneWidget);
    expect(find.descendant(of: key('shop-order'), matching: find.text('Total')), findsNothing, reason: 'two are bought one at a time: no press pays their sum');
    expect(key('shop-remaining'), findsNothing);
    await h.again(tester, 'review-desktop', dir: out);
    expect(bought, isEmpty);
    await tester.tap(find.text('Not now').last);
    await settle(tester);
    expect(bought, isEmpty);
    await press(tester, 'shop-review');
    await tester.tap(find.text('Buy Orbit border'));
    await settle(tester);
    expect(bought, ['d:orbit']);
    expect(tester.widget<Text>(key('shop-total')).data, '2,500');
    await tester.pump(const Duration(seconds: 4));
    await press(tester, 'shop-review');
    expect(find.descendant(of: key('shop-order'), matching: find.text('Total')), findsOneWidget);
    expect(tester.widget<Text>(key('shop-remaining')).data, '3,000');
    await tester.tap(find.text('Buy Orbit nameplate'));
    await settle(tester);
    expect(bought, ['d:orbit', 'np:orbit']);
    expect(me.souls, 3000);
    expect(key('shop-total'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('preview cannot start a purchase on restricted devices', (tester) async {
    final h = await SpaceHarness.load(tester);
    StardustHere.testAsIPhone(true);
    await h.shoot(tester, const ShopPage(), 'preview', dir: out);
    await press(tester, 'shop-try-set');
    expect(find.text('Preview only'), findsOneWidget);
    expect(key('shop-action-d-orbit'), findsNothing);
    await tester.tap(key('shop-review'));
    await settle(tester);
    expect(key('shop-order'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (platform, size) in [('desktop', const Size(1180, 800)), ('mobile', const Size(390, 844))]) {
    testWidgets('Appearance offers Shop only in developer mode on $platform', (tester) async {
      ListPhone([]).install();
      await SpaceHarness.load(tester);
      final app = AppState()..set(NavStyle.pref, NavStyle.rail.name);
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), app, size: size, platform: platform, theme: 'dark');
      await settle(tester);
      expect(key('rail-shop'), findsNothing);
      await press(tester, 'rail-settings');
      await press(tester, 'settings-nav-look');
      expect(key('settings-shop'), findsNothing);
      AppShellState.live!.go('shop');
      await settle(tester);
      expect(key('shop-home'), findsNothing);

      app.setFlag('dev_mode', true);
      await settle(tester);
      await press(tester, 'settings-shop');
      expect(key('shop-home'), findsOneWidget);
      expect(key('shop-page'), findsOneWidget);
      if (platform == 'desktop') {
        expect(AppShellState.live!.canToggleSide, isFalse);
        await press(tester, 'shop-try-set');
        AppShellState.live!.go('shop');
        await settle(tester);
        expect(key('shop-remove-np-orbit'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Appearance outside the shell pushes Shop and returns to settings', (tester) async {
    ListPhone([]).install();
    await SpaceHarness.load(tester);
    final app = AppState()..setFlag('dev_mode', true);
    await pumpScreen(tester, await loadSheet(tester), const SettingsSectionScreen('appearance'), app, size: const Size(412, 892));
    await settle(tester);
    expect(find.byType(AppShell), findsNothing);
    await press(tester, 'settings-shop');
    expect(find.byType(ShopPage), findsOneWidget);
    expect(key('shop-page'), findsOneWidget);
    Navigator.of(tester.element(find.byType(ShopPage))).pop();
    await settle(tester);
    expect(find.byType(ShopPage), findsNothing);
    expect(key('settings-shop'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('App Store builds omit the shop destination', (tester) async {
    StoreBuild.testAs(true);
    ListPhone([]).install();
    final app = AppState()..set(NavStyle.pref, NavStyle.rail.name);
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), app, size: const Size(412, 892));
    app.setFlag('dev_mode', true);
    await settle(tester);
    await press(tester, 'rail-settings');
    await press(tester, 'settings-nav-look');
    expect(key('settings-shop'), findsNothing);
    expect(key('rail-shop'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
