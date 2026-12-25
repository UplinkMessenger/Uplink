// Choosing what to wear on a profile (lib/ui/look/cosmetics_picker.dart): levels, the way to the shop, and a banner of one's
// own.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/look/cosmetics_picker.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/shop/shop_page.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

class _NoNetwork extends Fake implements BuddiesPort {}

class _Friends extends Buddies {
  _Friends() : super(_NoNetwork());
  final profiles = <(Cosmetics, String)>[];
  @override
  Future<void> shareProfile() async {
    profiles.add((Me.instance.cosmetics, Me.instance.banner));
  }
}

Finder _key(String name) => find.byKey(ValueKey(name));

void main() {
  final me = Me.instance;
  late _Friends friends;
  final plate = CosmeticCatalog.find(CosmeticKind.nameplate, 'galaxy')!;
  const section = SingleChildScrollView(child: CosmeticsSection());

  setUp(() async {
    friends = _Friends();
    Buddies.instance = friends;
    final store = MemoryMeStore()
      ..set('me_username', 'finch')
      ..set('me_display', 'Finch');
    await me.start(store, ValueNotifier(0), () => null);
    me.asking = (what) async => throw StateError('Unexpected request $what');
  });

  tearDown(() async {
    Buddies.instance = null;
    CosmeticCatalog.testPieces = [];
    me.asking = null;
    me.forgetOwned();
    me.seedSouls(0);
    await me.start(MemoryMeStore(), ValueNotifier(0), () => null);
  });

  void ownPlate(int level) {
    me.hear({
      'dir': 'souls',
      'n': 0,
      'owned': [for (var i = 1; i <= level; i++) plate.levelItem(i)],
    });
    me.setCosmetics(Cosmetics(nameplate: me.wornIdOf(plate)));
  }

  Future<void> show(WidgetTester t, {Widget body = section, Size size = const Size(610, 1250)}) async {
    final h = await SpaceHarness.load(t);
    await pumpScreen(t, h.sheet, body, AppState()..set(NavStyle.pref, NavStyle.classic.name), size: size);
    await settle(t);
  }

  Future<void> tap(WidgetTester t, Finder which) async {
    await t.ensureVisible(which);
    await settle(t);
    await t.tap(which);
    await settle(t);
  }

  Future<void> until(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue);
    await settle(t);
  }

  testWidgets('a worn plate shows its level on the profile and refuses an unfunded upgrade', (t) async {
    ownPlate(2);
    await show(t);
    expect(find.text('Galaxy, level 2'), findsOneWidget);
    await tap(t, _key('look-nameplate'));
    final screen = t.widget<CosmeticPickerScreen>(find.byType(CosmeticPickerScreen));
    expect(screen.kind, CosmeticKind.nameplate);
    expect(screen.usagePage, 'cosmetics');
    expect(find.text('Level 2 of 5'), findsOneWidget);
    await tap(t, _key('level-up-galaxy'));
    expect(find.textContaining('more Stardust'), findsWidgets);
    expect(plate.levelIn(me.held), 2);
    expect(friends.profiles, isEmpty);
  });

  testWidgets('fully upgraded pieces have no further level-up action', (t) async {
    ownPlate(plate.topLevel);
    await show(t, body: const LookAside(at: CosmeticKind.nameplate));
    expect(find.text('Every level is yours.'), findsOneWidget);
    expect(_key('level-up-galaxy'), findsNothing);
    await tap(t, _key('look-nameplate-none'));
    expect(me.cosmetics.nameplate, isEmpty);
    expect(find.byType(LevelPanel), findsNothing);
    expect(friends.profiles.single.$1.isEmpty, isTrue);
  });

  testWidgets('a pack-only item explains its restriction and a shop effect opens the shop', (t) async {
    await show(t);
    await tap(t, _key('look-decoration'));
    await tap(t, _key('piece-space-station'));
    expect(find.textContaining('Part of the'), findsWidgets);
    expect(find.byType(ShopPage), findsNothing);
    Navigator.of(t.element(find.byType(CosmeticPickerScreen))).pop();
    await settle(t);
    await tap(t, _key('look-effect'));
    await tap(t, _key('piece-aurora'));
    expect(find.byType(ShopPage), findsOneWidget);
    expect(me.cosmetics.isEmpty, isTrue);
    expect(friends.profiles, isEmpty);
  });

  testWidgets('in the shell a profile row opens the look aside and its shop link', (t) async {
    final phone = ListPhone(const [])..install();
    await show(t, body: const AppShell(), size: const Size(1520, 1140));
    phone.install();
    final shell = AppShellState.live!;
    shell.show(section, showing: 'edit-look');
    await settle(t);
    await tap(t, _key('look-nameplate'));
    expect(shell.asideOpen, LookAside.id);
    expect(t.widget<LookAside>(find.byType(LookAside)).at, CosmeticKind.nameplate);
    expect(find.byType(CosmeticPickerScreen), findsNothing);
    await tap(t, _key('look-aside-shop'));
    expect(find.byType(ShopPage), findsOneWidget);
    expect(friends.profiles, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('moving the profile to a different look host routes new scroll requests there', (t) async {
    ValueNotifier<(CosmeticKind?, int)> slot() => ValueNotifier<(CosmeticKind?, int)>((null, 0));
    final first = slot(), second = slot();
    final host = ValueNotifier(first);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    addTearDown(host.dispose);
    await show(
      t,
      body: ValueListenableBuilder(
        valueListenable: host,
        builder: (context, at, _) => LookHost(at: at, child: section),
      ),
    );
    await tap(t, _key('look-banner'));
    expect(first.value, (CosmeticKind.banner, 1));
    host.value = second;
    await settle(t);
    await tap(t, _key('look-effect'));
    expect(first.value, (CosmeticKind.banner, 1));
    expect(second.value, (CosmeticKind.effect, 1));
  });

  testWidgets('a custom banner is cropped and shared, then removed with the rest of the look', (t) async {
    ownPlate(1);
    await show(t);
    final folder = Directory.systemTemp.createTempSync('uplink-banner-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final cached = File('${folder.path}/cached.png');
    const sms = MethodChannel('ghost_messaging/sms');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      sms,
      (call) async => switch (call.method) {
        'pickImages' => ['content://profile/film.png'],
        'cacheCopy' => File('test/fixtures/circle-face.png').copySync(cached.path).path,
        _ => null,
      },
    );
    await tap(t, _key('look-banner'));
    await tap(t, _key('piece-own'));
    await until(t, () => _key('picture-crop').evaluate().isNotEmpty);
    await tap(t, _key('picture-crop-use'));
    await until(t, () => me.banner.isNotEmpty);
    expect(cached.existsSync(), isFalse);
    expect(friends.profiles.single, (me.cosmetics, me.banner));
    expect(find.text('Change your picture'), findsWidgets);
    Navigator.of(t.element(find.byType(CosmeticPickerScreen))).pop();
    await settle(t);
    await tap(t, find.text('Take everything off'));
    expect(me.banner, isEmpty);
    expect(me.cosmetics, Cosmetics.none);
    expect(friends.profiles.last, (Cosmetics.none, ''));
    expect(find.text('Take everything off'), findsNothing);
  });

  testWidgets('cancelling a picture choice in the aside keeps the ready-made banner', (t) async {
    me.setCosmetics(const Cosmetics(banner: 'aurora'));
    await show(t, body: const LookAside(at: CosmeticKind.banner));
    var asked = false;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'pickImages') asked = true;
      return null;
    });
    await tap(t, _key('look-banner-own'));
    expect(asked, isTrue);
    expect(me.cosmetics.banner, 'aurora');
    expect(friends.profiles, isEmpty);
  });

  testWidgets('a new catalog choice displays the label supplied with the piece', (t) async {
    const badge = Cosmetic(
      CosmeticKind.decoration,
      'halo',
      'Halo',
      Color(0xFF3067AA),
      choices: [
        PieceChoice('rays', 'Rays', [('long', 'Long'), ('short', 'Short')]),
      ],
    );
    CosmeticCatalog.testPieces = [badge];
    me.setCosmetics(Cosmetics(decoration: me.wornIdOf(badge)));
    await show(t, body: const CosmeticPickerScreen(kind: CosmeticKind.decoration));
    expect(find.text('Rays'), findsOneWidget);
    expect(find.text('Short'), findsOneWidget);
    await tap(t, find.text('Short'));
    expect(friends.profiles.single.$1.decoration, me.cosmetics.decoration);
  });
}
