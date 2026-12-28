// Looking around the shop (lib/ui/shop/shop_page.dart): filters, trying things on, previews and checkout that fails.
// Every purchase stops at a made-up ledger, so no wallet, key or network is used.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/stardust_icon.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/ui/look/cosmetics_picker.dart' show wear;
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:ghost_messaging/ui/shop/shop_page.dart';

import '../../support/stardust_relay.dart' show noStardustRelay;
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

Finder _key(String id) => find.byKey(ValueKey(id));

/// All checkout requests stop here. No signing key, wallet or network.
class _Ledger extends StardustV2 {
  _Ledger() : super(api: noStardustRelay);
  @override
  bool get on => true;
  final attempts = <(String, int)>[];
  Object? error;

  /// Had at once, not a few seconds later.
  bool settles = false;
  @override
  Future<StardustSpent> buy(String item, int price) async {
    attempts.add((item, price));
    if (error case final failure?) throw failure;
    if (!settles) return const StardustSpent(done: false);
    final me = Me.instance;
    await me.hear({'dir': 'souls', 'n': me.souls - price, 'owned': [...me.owned, item]});
    return const StardustSpent(done: true);
  }
}

void main() {
  final me = Me.instance;
  final original = StardustV2.instance;
  late _Ledger ledger;
  setUp(() async {
    await me.start(MemoryMeStore(), ValueNotifier(0), () => null);
    ledger = _Ledger();
    StardustV2.instance = ledger;
    ShopPage.sampleCheckout = ledger.buy;
    me.asking = (what) async => throw StateError('unexpected request: $what');
  });

  tearDown(() async {
    StardustV2.instance = original;
    ledger.dispose();
    ShopPage.sampleOffers = null;
    ShopPage.sampleCheckout = null;
    me.asking = null;
    await me.forgetOwned();
    await me.seedSouls(0);
    await me.start(MemoryMeStore(), ValueNotifier(0), () => null);
  });

  Future<void> balances(int amount, [List<String> owned = const []]) async {
    await me.hear({'dir': 'souls', 'n': amount, 'owned': owned});
    expect(me.souls, amount);
    expect(me.owned, owned);
  }

  Future<void> open(WidgetTester t) async {
    final h = await SpaceHarness.load(t);
    await pumpScreen(t, h.sheet, const ShopPage(), AppState(), size: const Size(1220, 1260), platform: 'desktop');
    expect(_key('shop-page'), findsOneWidget);
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.pump();
    await t.tap(target);
    await settle(t);
  }

  Future<void> press(WidgetTester t, String id) => tap(t, _key('shop-$id'));

  testWidgets('an empty catalog or category offers no checkout and recovers when items arrive', (t) async {
    final original = CosmeticCatalog.testCatalog;
    addTearDown(() => CosmeticCatalog.testCatalog = original);
    final piece = CosmeticCatalog.find(CosmeticKind.name, 'prism')!;
    ShopPage.sampleOffers = () => CosmeticCatalog.forSale;
    CosmeticCatalog.testCatalog = const [];
    await open(t);
    const soon = 'New pieces are on their way. Check back soon.';
    expect(find.text(soon), findsOneWidget);
    expect(_key('shop-featured'), findsNothing);
    expect(_key('shop-item-prism'), findsNothing);
    await press(t, 'shuffle');
    expect(find.text(soon), findsOneWidget);
    CosmeticCatalog.testCatalog = [piece];
    await press(t, 'filter-frames');
    expect(find.text(soon), findsOneWidget);
    await press(t, 'filter-names');
    expect(find.text(soon), findsNothing);
    expect(_key('shop-item-prism'), findsOneWidget);
    expect(ledger.attempts, isEmpty);
  });

  testWidgets('Saved and Owned have different empty states and the balance opens its own sheet', (t) async {
    await balances(3400);
    await open(t);
    await press(t, 'filter-saved');
    expect(find.text('Save items with the heart to find them here.'), findsOneWidget);
    await press(t, 'filter-yours');
    expect(_key('shop-yours-none'), findsOneWidget);
    expect(find.textContaining('Nothing here is yours yet'), findsOneWidget);
    await press(t, 'stardust');
    expect(_key('souls-sheet'), findsOneWidget);
    expect(find.descendant(of: _key('souls-sheet'), matching: find.text('3,400')), findsOneWidget);
    expect(ledger.attempts, isEmpty);
  });

  testWidgets('a shuffle changes each selected slot without buying or wearing anything', (t) async {
    await balances(8000);
    await open(t);
    Set<String> selection() => t
        .widgetList<Widget>(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('shop-remove-')))
        .map((w) => (w.key as ValueKey<String>).value)
        .toSet();
    await press(t, 'shuffle');
    final first = selection();
    expect(first, hasLength(2));
    expect(first.where((k) => k.startsWith('shop-remove-d-')), hasLength(1));
    expect(first.where((k) => k.startsWith('shop-remove-np-')), hasLength(1));
    await press(t, 'shuffle');
    expect(first.intersection(selection()), isEmpty);
    expect(selection(), hasLength(2));
    expect(ledger.attempts, isEmpty);
    expect(me.cosmetics.isEmpty, isTrue);
    expect(me.souls, 8000);
  });

  testWidgets('trying a piece twice removes it, leaving a collection keeps the outfit but exposes the catalog', (t) async {
    await open(t);
    await press(t, 'try-d-orbit');
    expect(_key('shop-remove-d-orbit'), findsOneWidget);
    await press(t, 'try-d-orbit');
    expect(_key('shop-remove-d-orbit'), findsNothing);
    await press(t, 'try-set');
    expect(_key('shop-remove-np-orbit'), findsOneWidget);
    await tap(t, find.text('All items'));
    expect(_key('shop-sort'), findsOneWidget);
    expect(_key('shop-item-prism'), findsOneWidget);
    expect(_key('shop-remove-np-orbit'), findsOneWidget);
    expect(ledger.attempts, isEmpty);
  });

  testWidgets('sorting by price uses alphabetical order for equal prices, then restores the featured order', (t) async {
    await open(t);
    final lead = t.getTopLeft(_key('shop-item-d-orbit'));
    await press(t, 'sort');
    final prices = t
        .widgetList<Text>(
          find.byWidgetPredicate((w) => w is Text && w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('shop-price-')),
        )
        .map((w) => int.parse(w.data!.replaceAll(',', '')))
        .toList();
    expect(prices.length, greaterThan(2));
    expect(prices, orderedEquals([...prices]..sort()));
    final sold = [...CosmeticCatalog.forSale]..sort((a, b) => a.price == b.price ? a.label.compareTo(b.label) : a.price!.compareTo(b.price!));
    final top = sold.first;
    final id = top.kind == CosmeticKind.name ? top.id : '${top.kind.wire}-${top.id}';
    expect(t.getTopLeft(_key('shop-item-$id')), lead);
    await press(t, 'sort');
    expect(t.getTopLeft(_key('shop-item-d-orbit')), lead);
    expect(ledger.attempts, isEmpty);
  });

  testWidgets('both Orbit and Star Spine previews identify the five levels without charging for a preview', (t) async {
    await open(t);
    await press(t, 'item-d-orbit');
    expect(find.text('A galaxy ring round your picture.'), findsOneWidget);
    expect(find.text('Adds an orbit circling it.'), findsOneWidget);
    expect(find.text('Adds stars sparkling round it.'), findsOneWidget);
    await tap(t, find.text('Not now').last);
    await press(t, 'filter-frames');
    await press(t, 'item-fr-star-spine');
    expect(find.text("The galaxy down your card's edge."), findsOneWidget);
    expect(find.text('Adds the core at its top.'), findsOneWidget);
    expect(find.text('Adds the wings.'), findsOneWidget);
    expect(find.text('Level 5'), findsOneWidget);
    await tap(t, find.text('Not now').last);
    expect(ledger.attempts, isEmpty);
  });

  testWidgets('buying from the preview confirms the shown price exactly once', (t) async {
    ledger.settles = true;
    await balances(3000);
    await open(t);
    await press(t, 'item-d-orbit');
    expect(ledger.attempts, isEmpty);
    await tap(t, find.text('Buy for 2,500 Stardust').last);
    expect(ledger.attempts, [('d:orbit', 2500)]);
    expect(me.owned, contains('d:orbit'));
    expect(me.souls, 500);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('owned Orbit can be worn directly in its preview, with the level-up price checked before confirmation', (t) async {
    await balances(400, ['d:orbit']);
    await open(t);
    await press(t, 'item-d-orbit');
    await tap(t, find.text('Put on').last);
    expect(me.cosmetics.decoration, startsWith('orbit'));
    await press(t, 'action-d-orbit');
    expect(find.text('You need 100 more Stardust for that.'), findsOneWidget);
    expect(ledger.attempts, isEmpty);
    expect(me.owned, ['d:orbit']);
  });

  for (final err in [MeError('Item no longer sold'), const StardustSpendError('declined', 'Payment was declined'), StateError('internal detail')]) {
    testWidgets('a failed checkout preserves funds and reports a safe reason for ${err.runtimeType}', (t) async {
      ledger.error = err;
      await balances(3000);
      await open(t);
      await press(t, 'action-d-orbit');
      await tap(t, find.text('Buy').last);
      expect(ledger.attempts, [('d:orbit', 2500)]);
      expect(me.owned, isEmpty);
      expect(me.souls, 3000);
      expect(
        find.text(
          err is MeError
              ? err.message
              : err is StardustSpendError
              ? err.message
              : "The shop couldn't sell that just now.",
        ),
        findsOneWidget,
      );
      expect(find.textContaining('internal detail'), findsNothing);
    });
  }

  for (final failed in [false, true]) {
    testWidgets('a ${failed ? "declined" : "pending"} level upgrade leaves the current level unchanged', (t) async {
      await balances(1000, ['d:orbit']);
      final piece = CosmeticCatalog.find(CosmeticKind.decoration, 'orbit')!;
      await me.setCosmetics(Cosmetics(decoration: me.wornIdOf(piece)));
      if (failed) ledger.error = const StardustSpendError('offline', 'Ledger unavailable');
      await open(t);
      await press(t, 'action-d-orbit');
      expect(find.textContaining('to level 2 for 500'), findsWidgets);
      await tap(t, find.text('Level up').last);
      expect(ledger.attempts, [('d:orbit-2', 500)]);
      expect(find.textContaining(failed ? 'Ledger unavailable' : 'Signed and on its way.'), findsOneWidget);
      expect(piece.levelIn(me.held), 1);
      expect(me.owned, ['d:orbit']);
      expect(me.cosmetics.decoration, me.wornIdOf(piece));
    });
  }

  group('while the shop dialog is open', () {
    testWidgets('a piece that is no longer owned cannot be put on in the preview', (t) async {
      await balances(4000, ['d:orbit']);
      await open(t);
      await press(t, 'item-d-orbit');
      expect(find.text('Put on'), findsWidgets);
      await balances(4000);
      await settle(t);
      expect(me.owned, isEmpty);
      await tap(t, find.text('Put on').last);
      expect(ledger.attempts, isEmpty);
      expect(me.cosmetics, Cosmetics.none);
    });

    for (final upgrading in [false, true]) {
      testWidgets('a falling balance stops a pending ${upgrading ? "level-up" : "purchase"} before checkout', (t) async {
        final owned = upgrading ? ['d:orbit'] : <String>[];
        await balances(3000, owned);
        if (upgrading) {
          final orbit = CosmeticCatalog.find(CosmeticKind.decoration, 'orbit')!;
          await me.setCosmetics(Cosmetics(decoration: me.wornIdOf(orbit)));
        }
        await open(t);
        await press(t, 'action-d-orbit');
        final action = find.text(upgrading ? 'Level up' : 'Buy').last;
        expect(action, findsOneWidget);
        await balances(400, owned);
        await settle(t);
        await tap(t, action);
        expect(ledger.attempts, isEmpty);
        expect(me.souls, 400);
        expect(me.owned, owned);
        expect(find.text('You need ${upgrading ? "100" : "2,100"} more Stardust for that.'), findsOneWidget);
      });
    }

    testWidgets('an upgrade bought elsewhere does not get charged again through its old preview', (t) async {
      await balances(3000, ['d:orbit']);
      final orbit = CosmeticCatalog.find(CosmeticKind.decoration, 'orbit')!;
      await me.setCosmetics(Cosmetics(decoration: me.wornIdOf(orbit)));
      await open(t);
      await press(t, 'item-d-orbit');
      final upgrade = find.text('Level up to 2 for 500 Stardust');
      expect(upgrade, findsOneWidget);
      await balances(2500, ['d:orbit', 'd:orbit-2']);
      await settle(t);
      await tap(t, upgrade);
      expect(ledger.attempts, isEmpty);
      expect(orbit.levelIn(me.held), 2);
      expect(me.souls, 2500);
    });
  });

  testWidgets('what is paid is seen to go out of the balance and into the piece, which lights up as it lands', (t) async {
    await balances(9000);
    ledger.settles = true;
    await open(t);
    final card = _key('d:lotus');
    final lit = find.descendant(of: card, matching: find.byType(TraceBorder));
    Trace said() => t.widget<TraceBorder>(lit.first).state;
    Finder flying() => find.byWidgetPredicate((w) => w is StardustIcon && w.size == 28);
    await t.ensureVisible(card);
    await settle(t);
    expect(said(), Trace.none);

    // Bought, then taken up a level: the same way each time.
    for (final (ask, sure) in [('Buy', 'Buy'), ('Level up', 'Level up')]) {
      await t.tap(find.descendant(of: card, matching: find.text(ask)));
      await settle(t);
      await t.tap(find.text(sure).last);
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
      await t.pump(const Duration(milliseconds: 16));
      expect(flying(), findsOneWidget, reason: ask);
      expect(said(), Trace.busy);
      final from = t.getCenter(flying());
      await t.pump(const Duration(milliseconds: 500));
      final on = t.getCenter(flying());
      expect((on - t.getCenter(card)).distance, lessThan((from - t.getCenter(card)).distance));
      await t.pump(const Duration(milliseconds: 400));
      await t.pump();
      expect(said(), Trace.done);
      expect(flying(), findsNothing);
      await settle(t);
      await t.pump(const Duration(seconds: 1));
      final lotus = CosmeticCatalog.find(CosmeticKind.decoration, 'lotus')!;
      expect(lotus.openTo(me.held), isTrue);
      await wear(me.cosmetics.withKind(lotus.kind, me.wornIdOf(lotus)));
      await settle(t);
    }
    expect(ledger.attempts, hasLength(2));
    expect(CosmeticCatalog.find(CosmeticKind.decoration, 'lotus')!.levelIn(me.held), 2);
  });
}
