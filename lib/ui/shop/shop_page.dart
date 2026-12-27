/// The Stardust shop shares the profile's cosmetic renderers and the existing
/// per-item checkout. Only the fitting room holds a provisional look.
library;

import 'dart:async';
import 'dart:convert';
import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../kit/gradient_fill.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../me/cosmetics.dart';
import '../../me/me.dart';
import '../../stardust/stardust_here.dart';
import '../../stardust/stardust_v2.dart';
import '../../store_build.dart';
import '../common/common.dart';
import '../look/cosmetics_picker.dart' show wear;
import '../look/cosmetics_ui.dart';
import '../name_tags/name_tags.dart' show NameTag;
import '../people/profile_card.dart' show ProfileFace;
import '../motion/motion.dart';
import '../people/souls.dart' show SoulFlame, soulsCount, showSouls;
import '../people/souls_send.dart' show stardustLight;
import '../people/special_badges.dart' show heartIcon;

part 'shop_browser.dart';
part 'shop_fitting_room.dart';

/// The call to the shop on the profile page: your Stardust, and a press into the shop.
class ShopCta extends StatelessWidget {
  const ShopCta({super.key, this.onOpen});

  /// What a press does, where the shop must open some other way (from a sheet that closes first); into the shop over
  /// this page otherwise.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    // No shop in the App Store build (lib/store_build.dart).
    if (StoreBuild.on) return const SizedBox.shrink();
    final t = context.tokens;
    return ListenableBuilder(
      listenable: Me.instance,
      builder: (context, _) => GlacierPressable(
        key: const ValueKey('profile-shop'),
        onPressed: onOpen ?? () => push<void>(context, (_) => const ShopPage()),
        semanticLabel: '${'Shop'.t}, ${soulsCount(Me.instance.souls)} ${'Stardust'.t}',
        builder: (context, state) => Container(
          padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(3)),
          decoration: BoxDecoration(
            color: t.color(state.pressed ? 'app-ink-2' : 'app-ink'),
            borderRadius: BorderRadius.circular(t.radius('full')),
          ),
          child: Row(children: [
            const SoulFlame(size: 22),
            SizedBox(width: t.space(3)),
            Expanded(
              child: Tr('Shop', style: pageText(t, t.fontSize('md'), weight: 'bold', color: t.color('app-paper'))),
            ),
            Text(soulsCount(Me.instance.souls), style: pageText(t, t.fontSize('md'), weight: 'bold', color: t.color('app-paper'))),
            SizedBox(width: t.space(2)),
            AppIcon(Lucide.chevronRight, size: 18, color: t.color('app-paper-3')),
          ]),
        ),
      ),
    );
  }
}

/// The kinds sold, in the order the shop shows them, each with its key, its heading and what it is (in the app's
/// language).
List<(CosmeticKind, String, String, String)> get _kinds => [
      (CosmeticKind.name, 'shop-names', 'Name effects'.t, 'Your name, moving, wherever people see it: in chats, on your profile and in members lists.'.t),
      (CosmeticKind.decoration, 'shop-decorations', 'Profile picture borders'.t, 'Round your picture on your profile card and by your messages in chats.'.t),
      (CosmeticKind.effect, 'shop-effects', 'Profile effects'.t, 'Over your whole profile card. Each plays for a while, settles, and comes back.'.t),
      (CosmeticKind.nameplate, 'shop-nameplates', 'Nameplates'.t, 'A plate behind your name in members lists, with a badge of its own and an effect round it.'.t),
      (CosmeticKind.frame, 'shop-frames', 'Profile frames'.t, 'Round your whole profile card, wherever someone opens it.'.t),
    ];

/// What the shop is showing: every kind, one kind, or what is yours.
enum _Filter { all, names, decorations, effects, nameplates, frames, yours, saved }

/// A piece's key in the shop: a name effect's by its id, the other kinds' by kind too, since ids are shared (a Nebula
/// name and a Nebula effect).
String _keyOf(Cosmetic c) => c.kind == CosmeticKind.name ? c.id : '${c.kind.wire}-${c.id}';

// Some sets give two different purchases the same name and price.
String _itemName(Cosmetic c) {
  if (!CosmeticCatalog.forSale.any((other) => other.label == c.label && other.kind != c.kind)) return c.label;
  return switch (c.kind) {
    CosmeticKind.decoration => '{name} border'.tf({'name': c.label}),
    CosmeticKind.nameplate => '{name} nameplate'.tf({'name': c.label}),
    _ => '${c.label} · ${c.kind.label.t}',
  };
}

/// The shop itself.
class ShopPage extends StatelessWidget implements UsagePage {
  const ShopPage({super.key});

  @visibleForTesting
  static Future<StardustSpent> Function(String, int)? sampleCheckout;
  @visibleForTesting
  static List<Cosmetic> Function()? sampleOffers;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'shop';

  @override
  Widget build(BuildContext context) {
    if (StoreBuild.on) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, box) => ListenableBuilder(
      listenable: Me.instance,
      builder: (context, _) => _ShopBrowser(key: ValueKey(Me.instance.username), wideBar: box.maxWidth >= 720),
    ));
  }
}

/// [piece] as it would look on you: your name in it, your picture in it, or a small card with it over it.
class _Look extends StatelessWidget {
  const _Look({required this.piece, this.large = false});
  final Cosmetic piece;
  final bool large;

  /// The id [piece] is drawn as: as you wear it once it's yours ([Me.wornIdOf]), whole ([Cosmetic.shownId]) till then.
  static String idOf(Cosmetic piece) => piece.openTo(Me.instance.held) ? Me.instance.wornIdOf(piece) : piece.shownId;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final me = Me.instance;
    final c = piece;
    return LayoutBuilder(builder: (context, box) {
      final side = math.min(box.maxWidth, box.maxHeight);
      switch (c.kind) {
        case CosmeticKind.decoration:
          // The Valley flowers sit close to the face, inside the clear
          // margin other decorations use for wings and shader effects.
          final face = side * (c.id == CosmeticCatalog.crystalValley ? .73 : .56);
          return Center(child: DressedFace(size: face, cosmetics: Cosmetics.none.withKind(c.kind, idOf(c)), face: ProfileFace(name: me.shownName, picture: me.pictureSharp, size: face)));
        case CosmeticKind.effect:
          // A small profile card: a face and lines for its words, the effect over all of it.
          final w = math.min(box.maxWidth, box.maxHeight * 0.78), h = w / 0.78;
          final face = w * 0.26;
          return Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(t.radius('lg')),
              child: SizedBox(
                width: w,
                height: h,
                child: Stack(children: [
                  Positioned.fill(child: ColoredBox(color: t.color('app-paper'))),
                  Positioned(left: w * 0.1, top: h * 0.12, child: ProfileFace(name: me.shownName, picture: me.pictureSharp, size: face)),
                  for (final (top, width) in [(0.44, 0.62), (0.54, 0.42), (0.68, 0.8), (0.78, 0.8)])
                    Positioned(
                      left: w * 0.1,
                      top: h * top,
                      child: Container(width: w * width, height: h * 0.05, decoration: BoxDecoration(color: t.color('app-paper-3'), borderRadius: BorderRadius.circular(h))),
                    ),
                  Positioned.fill(child: ProfileEffectLayer(id: c.id)),
                ]),
              ),
            ),
          );
        case CosmeticKind.frame:
          // A small card in the frame, with room round it for all of the frame.
          final w = side * (c.id == CosmeticCatalog.crystalValley ? .65 : .5), h = w * 1.3;
          return Center(
            child: Padding(
              padding: CardFrame.reachOf(c.id, w),
              child: CardFrame(
                id: idOf(c),
                child: Container(
                  width: w,
                  height: h,
                  padding: EdgeInsets.all(w * 0.09),
                  alignment: Alignment.topLeft,
                  decoration: BoxDecoration(color: t.color('app-paper'), borderRadius: BorderRadius.circular(t.radius('lg')), border: Border.all(color: t.color('app-rule'))),
                  child: ProfileFace(name: me.shownName, picture: me.pictureSharp, size: w * 0.3),
                ),
              ),
            ),
          );
        case CosmeticKind.nameplate:
          // Your own name on the plate, as wide as the card lets it be.
          final name = me.shownName.isEmpty ? c.label : me.shownName;
          return Center(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: t.space(1)),
              child: FittedBox(fit: BoxFit.scaleDown, child: NameTag(name, id: idOf(c), style: pageText(t, large ? t.fontSize('xl') : t.fontSize('md'), weight: 'bold'))),
            ),
          );
        default:
          final name = me.shownName.isEmpty ? c.label : me.shownName;
          return Center(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: t.space(2)),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: NameEffectText(name, id: c.id, style: pageText(t, large ? t.fontSize('2xl') : t.fontSize('lg'), weight: 'bold', color: t.color('app-ink'))),
              ),
            ),
          );
      }
    });
  }
}

/// What a piece's button says and does for this person: Buy, Put on once it's theirs, Level up while it's worn and
/// has a level they haven't bought, or Worn; with the level they have of it (0 for none) and the next one's. On an
/// iPhone nothing is bought with Stardust (lib/stardust/stardust_here.dart): no Buy, no Level up, and [label] is ''
/// for a piece that isn't theirs.
({String label, bool worn, bool mine, int level, int? next}) _stateOf(Cosmetic c) {
  final item = _item(c);
  return (
    label: switch (item?.button) {
      core.ShopButton.buy => 'Buy'.t,
      core.ShopButton.putOn => 'Put on'.t,
      core.ShopButton.levelUp => 'Level up'.t,
      core.ShopButton.worn => 'Worn'.t,
      _ => '',
    },
    worn: item?.worn ?? false,
    mine: (item?.level ?? 0) > 0,
    level: item?.level ?? 0,
    next: item?.next,
  );
}

/// Says how a buying went wrong: the relay's words, or the shop's own.
void _sayProblem(BuildContext context, Object e) {
  if (!context.mounted) return;
  final words = switch (e) {
    MeError(:final message) => message,
    StardustSpendError(:final message) => message,
    _ => 'The shop couldn\'t sell that just now.'.t,
  };
  toast(context, words, tone: GlacierToastTone.danger);
}

/// What level [n] of [c] adds to it, for whoever levels it up; null where nothing is said of it.
String? levelAdds(Cosmetic c, int n) => switch ((c.kind, c.id)) {
      (CosmeticKind.nameplate, 'galaxy') => switch (n) {
          1 => 'The galaxy plate in its frame.'.t,
          2 => 'Adds silver rails along its top and foot.'.t,
          3 => 'Adds the orb at its end.'.t,
          4 => 'Adds the wings.'.t,
          5 => 'Adds stars sparkling round it.'.t,
          _ => null,
        },
      (CosmeticKind.decoration, 'lotus') => switch (n) {
          1 => 'A galaxy cradle under the chin.'.t,
          2 => 'Adds a silver rail along the cradle.'.t,
          3 => 'Adds the core at its heart.'.t,
          4 => 'Adds the wings.'.t,
          5 => 'Adds stars sparkling round it.'.t,
          _ => null,
        },
      (CosmeticKind.decoration, 'orbit') => switch (n) {
          1 => 'A galaxy ring round your picture.'.t,
          2 => 'Adds silver rails along the ring.'.t,
          3 => 'Adds the core at its foot.'.t,
          4 => 'Adds an orbit circling it.'.t,
          5 => 'Adds stars sparkling round it.'.t,
          _ => null,
        },
      (CosmeticKind.nameplate, 'orbit') => switch (n) {
          1 => 'The galaxy plate.'.t,
          2 => 'Adds silver rails along its top and foot.'.t,
          3 => 'Adds the core at its end.'.t,
          4 => 'Adds an orbit circling it.'.t,
          5 => 'Adds stars sparkling round it.'.t,
          _ => null,
        },
      (CosmeticKind.frame, 'star-spine') => switch (n) {
          1 => 'The galaxy down your card\'s edge.'.t,
          2 => 'Adds the galaxy round the whole card.'.t,
          3 => 'Adds the core at its top.'.t,
          4 => 'Adds the wings.'.t,
          5 => 'Adds stars sparkling round it.'.t,
          _ => null,
        },
      _ => null,
    };

typedef _Checkout = Future<StardustSpent> Function(String, int);

// Capture the account shown before asking. The in-memory shop captures
// its own ledger here and never touches a wallet.
_Checkout _checkout([ShopReview? shown]) {
  if (ShopPage.sampleCheckout case final sample?) return sample;
  final review = shown ?? shopReview(StardustV2.instance);
  return (id, price) => buyWithStardust(id, price, shown: review);
}

/// Another device may spend from the same balance while the confirmation is open.
bool _hasBalance(BuildContext context, int price) {
  final needed = core.shopOrder(total: price, count: 1, balance: Me.instance.souls).missing;
  if (needed <= 0) return true;
  toast(context, 'You need {n} more Stardust for that.'.tf({'n': soulsCount(needed)}));
  return false;
}

/// Takes [c], which is theirs, up a level (asked first where [ask]): the relay takes that level's price and keeps it as
/// theirs. Worn, it is worn at the new level at once. Says how it went.
Future<void> levelUp(BuildContext context, Cosmetic c, {bool ask = true, ShopReview? shown}) =>
    _levelUp(context, c, _checkout(shown), ask: ask);

Future<void> _levelUp(BuildContext context, Cosmetic c, _Checkout buy, {required bool ask}) async {
  final me = Me.instance;
  final plan = me.shopLevel(c);
  if (plan == null) return;
  final level = plan.level, price = plan.nextPrice, item = plan.purchase;
  if (price == null || item == null) return;
  if (!context.mounted || !_hasBalance(context, price)) return;
  if (ask) {
    var sure = false;
    await showChoices(
      context,
      title: 'Take {name} to level {n} for {price} Stardust?'.tf({'name': _itemName(c), 'n': '${level + 1}', 'price': soulsCount(price)}),
      choices: [
        Choice('Level up'.t, Lucide.sparkles, () => sure = true, mark: const SoulFlame(size: 19)),
        Choice('Not now'.t, Lucide.x, () {}),
      ],
    );
    if (!sure || !context.mounted || !_hasBalance(context, price)) return;
  }
  try {
    final done = await buy(item, price);
    if (!done.done) {
      if (context.mounted) toast(context, 'Signed and on its way. It\'s yours once Monad makes it final, in a few seconds.'.t);
      return;
    }
    if (context.mounted) _paid(context, c);
    if (context.mounted) toast(context, '{name} is level {n} now.'.tf({'name': c.label, 'n': '${level + 1}'}));
  } catch (e) {
    if (context.mounted) _sayProblem(context, e);
  }
}

/// Seen to be paid: Stardust out of the balance and into [c], which lights up as it lands.
void _paid(BuildContext context, Cosmetic c) => sendOver(context, from: Places.purse, to: Places.piece(c.shopId), color: stardustLight, child: const StardustIcon(size: 28));

/// Buys [c] (asked first where [ask]): the relay takes its price and keeps it as theirs. Says how it went.
Future<void> _buy(BuildContext context, Cosmetic c, {bool ask = true, _Checkout? shown}) async {
  final buy = shown ?? _checkout();
  final price = _item(c)?.price;
  if (price == null || !_canBuy(c) || !context.mounted || !_hasBalance(context, price)) return;
  if (ask) {
    var sure = false;
    await showChoices(
      context,
      title: 'Buy {name} for {price} Stardust?'.tf({'name': _itemName(c), 'price': soulsCount(price)}),
      choices: [
        Choice('Buy'.t, Lucide.sparkles, () => sure = true, mark: const SoulFlame(size: 19)),
        Choice('Not now'.t, Lucide.x, () {}),
      ],
    );
    if (!sure || !context.mounted || !_hasBalance(context, price)) return;
  }
  try {
    if (!_canBuy(c)) return;
    final done = await buy(c.shopId, price);
    if (context.mounted && done.done) _paid(context, c);
    if (context.mounted) toast(context, done.done ? 'It\'s yours: put it on here or in Profile › Look.'.t : 'Signed and on its way. It\'s yours once Monad makes it final, in a few seconds.'.t);
  } catch (e) {
    if (context.mounted) _sayProblem(context, e);
  }
}

/// [c] large, in a sheet: how it looks on you, what it is, and Buy or Put on.
Future<void> _open(BuildContext context, Cosmetic c) async {
  final t = context.tokens;
  final s = _stateOf(c);
  final buy = _checkout();
  final kind = _kinds.firstWhere((k) => k.$1 == c.kind);
  Future<void>? pending;
  await showChoices(
    context,
    header: Padding(
      key: ValueKey('shop-open-${_keyOf(c)}'),
      padding: EdgeInsets.fromLTRB(t.space(2), t.space(2), t.space(2), t.space(2)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          height: t.lenOf('14rem'),
          decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg'))),
          child: _Look(piece: c, large: true),
        ),
        SizedBox(height: t.space(3)),
        Text(c.label, style: pageText(t, t.fontSize('xl'), weight: 'bold', color: t.color('app-ink'))),
        SizedBox(height: t.space(1)),
        Text(kind.$4, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4)),
        if (c.levels.isNotEmpty) ...[
          SizedBox(height: t.space(3)),
          _Levels(piece: c),
        ],
      ]),
    ),
    choices: [
      if (_canBuy(c))
        Choice(
          'Buy for {price} Stardust'.tf({'price': soulsCount(c.price!)}),
          Lucide.sparkles,
          () => pending = _buy(context, c, ask: false, shown: buy),
          mark: const SoulFlame(size: 19),
        ),
      if (s.mine && !s.worn)
        Choice('Put on'.t, Lucide.check, () {
          final me = Me.instance;
          if (context.mounted && _stateOf(c).mine) wear(me.cosmetics.withKind(c.kind, me.wornIdOf(c)));
        }),
      if (s.next case final n?)
        Choice('Level up to {n} for {price} Stardust'.tf({'n': '$n', 'price': soulsCount(c.priceOfLevel(s.level) ?? 0)}), Lucide.chevronsUp, () {
          if (s.level == _item(c)?.level) pending = _levelUp(context, c, buy, ask: false);
        }),
      Choice(s.worn ? 'Close'.t : 'Not now'.t, Lucide.x, () {}),
    ],
  );
  await pending;
}

/// A piece's levels, one under another: each drawn with your name
/// as it would be at that level, what it adds, and its price, or a tick where it's yours.
class _Levels extends StatelessWidget {
  const _Levels({required this.piece});
  final Cosmetic piece;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final me = Me.instance;
    final c = piece;
    final level = c.levelIn(me.held);
    final picked = level > 0 ? me.choicesFor(c) : [for (final ch in c.choices) ch.options.first.$1];
    final name = me.shownName.isEmpty ? c.label : me.shownName;
    return Column(key: ValueKey('shop-levels-${c.id}'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var n = 1; n <= c.topLevel; n++)
        Padding(
          padding: EdgeInsets.only(bottom: t.space(2)),
          child: Row(children: [
            SizedBox(
              width: t.lenOf('7rem'),
              height: c.kind == CosmeticKind.decoration || c.kind == CosmeticKind.frame ? t.lenOf('4rem') : t.lenOf('2.25rem'),
              child: c.kind == CosmeticKind.frame
                  // A small card in the frame as it would be at that level.
                  ? Center(
                      child: Padding(
                        padding: CardFrame.reachOf(c.id, t.lenOf('2rem')),
                        child: CardFrame(
                          id: c.wornId(level: n, picked: picked),
                          child: Container(width: t.lenOf('2rem'), height: t.lenOf('2.6rem'), decoration: BoxDecoration(color: t.color('app-paper-3'), borderRadius: BorderRadius.circular(t.radius('sm')))),
                        ),
                      ),
                    )
                  : c.kind == CosmeticKind.decoration
                  // The frame round your face as it would be at that level.
                  ? Center(child: DressedFace(size: t.lenOf('2.75rem'), cosmetics: Cosmetics.none.withKind(c.kind, c.wornId(level: n, picked: picked)), face: ProfileFace(name: me.shownName, picture: me.pictureSharp, size: t.lenOf('2.75rem'))))
                  : FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: NameTag(name, id: c.wornId(level: n, picked: picked), style: pageText(t, t.fontSize('sm'), weight: 'bold'))),
            ),
            SizedBox(width: t.space(3)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Level {n}'.tf({'n': '$n'}), style: pageText(t, t.fontSize('sm'), weight: 'bold', color: t.color('app-ink'))),
                if (levelAdds(c, n) case final adds?) Text(adds, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'))),
              ]),
            ),
            if (n <= level)
              AppIcon(Lucide.check, size: 16, color: t.color('app-ink-2'))
            else ...[
              const SoulFlame(size: 13),
              const SizedBox(width: 3),
              Text(soulsCount((n == 1 ? c.price : c.priceOfLevel(n - 1)) ?? 0), style: pageText(t, t.fontSize('sm'), weight: 'bold', color: t.color('app-ink'))),
            ],
          ]),
        ),
    ]);
  }
}
