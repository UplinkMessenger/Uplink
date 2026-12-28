import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/l10n/words.dart' show Tr, Words;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show SettingRow, SettingsFindableMark;
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides;
import 'package:ghost_messaging/market/market_api.dart';
import 'package:ghost_messaging/market/market_state.dart';
import 'package:ghost_messaging/wallet/rpc.dart';
import 'package:ghost_relay/market_team_protocol.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/ui.dart' show SectionTabs;
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/market/marketplace_screen.dart';
import 'package:ghost_messaging/ui/shell/nav_bar.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/plugins_page/spotlight.dart';
import 'package:ghost_messaging/ui/plugins_page/plugins_page.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:glacier/glacier.dart';

import '../support/wallet_harness.dart' show chainSaid, ownWallet, signedText;
import '../support/list_harness.dart';
import '../support/space_call_harness.dart' show SpaceHarness;
import '../support/market_fakes.dart';

/// The standalone Plugins catalog, the Settings shortcut and plugin deep links.
Finder _key(String k) => find.byKey(ValueKey(k));

const _phone = Size(412, 892), _wide = Size(1000, 760);

/// Plugins' row on Settings' list.
Finder _pluginsRow() => find.descendant(of: find.byType(SettingsScreen), matching: find.byType(SettingsCatalogAction));

/// [lang]'s words as the app loads them (Words.use): English → its translation, from the language files themselves.
Map<String, String> _wordsOf(String lang) {
  final en = Words.parseArb(File('assets/l10n/app_en.arb').readAsStringSync());
  final there = Words.parseArb(File('assets/l10n/app_$lang.arb').readAsStringSync());
  return {
    for (final e in there.entries)
      if (e.value.trim().isNotEmpty) ?en[e.key]: e.value,
  };
}

class _ReviewerWallet extends Wallet {
  final key = ownWallet(4);
  bool connected = true;
  @override
  Future<void> load() async {
    if (unavailable) throw const WalletError('Wallet is unavailable');
  }
  bool unavailable = false;
  @override
  List<WalletChain> get chains => connected ? [OwnChain.chain] : [];
  @override
  String addressOn(WalletChain chain) => key.address;
  @override
  Future<WalletSignature> signMessage(String text) async => WalletSignature(chain: OwnChain.chain, address: key.address, signature: signedText(key, text));

  void disconnectForTest() {
    connected = false;
    notifyListeners();
  }
}

void main() {
  late Directory dir;
  InstalledPlugins? installed;
  late FakeRelay relay;
  late MarketState market;
  late AppState state;
  var made = 0;
  final oldInstalled = InstalledPlugins.instance, oldMarket = MarketState.instance, oldRegistry = PluginRegistry.instance;

  setUp(() {
    ListPhone([
      ListPhone.conversation(1, '+15551230001', 'See you at 7', name: 'Maya Chen'),
      ListPhone.conversation(2, '+15551230002', 'The build is out', name: 'Sam Ortiz', archived: true),
    ]).install();
    dir = Directory.systemTemp.createTempSync('marketplace-');
    PluginRegistry.instance = PluginRegistry(shippedPlugins);
    relay = FakeRelay();
    // It reads InstalledPlugins.instance as it goes: each test puts its own in place.
    market = marketOver(relay, Directory('${dir.path}/market'));
    MarketState.instance = market;
    state = AppState();
    installed = null;
  });
  tearDown(() {
    InstalledPlugins.instance = oldInstalled;
    MarketState.instance = oldMarket;
    PluginRegistry.instance = oldRegistry;
    dir.deleteSync(recursive: true);
  });

  _ReviewerWallet connectTeamWallet() {
    final oldWallet = Wallet.instance, oldRpc = ChainRpc.straight;
    addTearDown(() {
      Wallet.instance = oldWallet;
      ChainRpc.straight = oldRpc;
    });
    final wallet = _ReviewerWallet();
    Wallet.instance = wallet;
    ChainRpc.straight = (url, body) async {
      final request = jsonDecode(body);
      expect(request['params'][0]['to'], TeamProtocol.contract);
      final data = [10143, 64, 1].map((i) => i.toRadixString(16).padLeft(64, '0')).join();
      return chainSaid({'result': '0x$data${wallet.key.address.substring(2).padLeft(64, '0')}'});
    };
    return wallet;
  }

  AppShellState shell() => AppShellState.live!;

  /// This device's packs, read for the app the frame draws from: made inside the test, whose zone its work runs in.
  Future<InstalledPlugins> ready({bool storeAllowed = true}) async {
    final here = await installedFor(state, Directory('${dir.path}/plugins-${made++}'), storeAllowed: storeAllowed);
    InstalledPlugins.instance = installed = here;
    return here;
  }

  Future<void> frame(WidgetTester tester, {Size size = _phone, NavStyle style = NavStyle.rail}) async {
    if (installed == null) await ready();
    state.set(NavStyle.pref, style.name);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), state, size: size);
  }

  Finder page(String title) => find.byWidgetPredicate((w) => w is PluginsPage && w.title == title);

  testWidgets('Plugins has a rail destination and stays in the Settings header for every navigation style', (tester) async {
    await frame(tester);
    expect(_key('rail-marketplace'), findsNothing);
    for (final id in ['new', 'more', 'settings']) {
      expect(_key('rail-$id'), findsOneWidget, reason: id);
    }
    for (final style in [NavStyle.dock, NavStyle.classic]) {
      await frame(tester, style: style);
      expect(_key('nav-marketplace'), findsNothing, reason: style.name);
      expect(tester.widget<NavPill>(find.byType(NavPill)).items.map((i) => i.id), ['new', 'messages', 'contacts', 'archive', 'settings'], reason: style.name);
    }
    await frame(tester);
    await tester.tap(_key('rail-settings'));
    await settle(tester);
    final rows = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(SettingsSectionRow));
    expect(tester.widget<SettingsSectionRow>(rows.first).label, 'Profile & account');
    expect(tester.getCenter(_pluginsRow()).dy, lessThan(tester.getTopLeft(rows.first).dy));
    expect(_pluginsRow(), findsOneWidget);
  });

  testWidgets('rail Plugins shows Spotlight across the full pane and each plugin only once', (tester) async {
    await SpaceHarness.load(tester);
    await ready();
    state.setTheme('dark');
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), state,
        size: const Size(1280, 860), platform: 'desktop', theme: 'dark');
    await tester.tap(_key('rail-more'));
    await settle(tester);
    await tester.tap(_key('rail-plugins'));
    await settle(tester);
    expect(shell().settingsOpen, isFalse);
    expect(shell().canToggleSide, isFalse);
    expect(tester.widget<NavRing>(_key('rail-more')).shown, isTrue);
    expect(tester.getSize(_key('plugins-home')).width, greaterThan(1150));
    expect(find.byType(PluginSpotlight), findsOneWidget);
    expect(_key('plugins-pane'), findsNothing);
    for (final id in ['humancheck', 'voicechanger', 'discordcloner']) {
      expect(_key('plugins-card-$id'), findsOneWidget);
      expect(find.descendant(of: find.byType(PluginSpotlight), matching: _key('plugins-card-$id')), findsOneWidget);
    }
    final switcher = find.ancestor(of: _key('market-row-discover'), matching: find.byType(GlacierSegmentedControl));
    expect(tester.widget<GlacierSegmentedControl>(switcher).size, GlacierSegmentedSize.md);
    expect(tester.widget<GlacierSearchField>(_key('market-search')).size, GlacierFieldSize.md);
    final lead = tester.getRect(_key('plugins-card-humancheck'));
    final voicechanger = tester.getRect(_key('plugins-card-voicechanger'));
    final discordcloner = tester.getRect(_key('plugins-card-discordcloner'));
    expect(voicechanger.left, greaterThan(lead.right));
    expect(lead.top, voicechanger.top);
    expect(lead.bottom, closeTo(discordcloner.bottom, 0.1));
    expect(_key('plugins-shelf-circles'), findsOneWidget);
    if (autoUpdateGoldenFiles) {
      await expectLater(find.byType(AppShell), matchesGoldenFile('../build/plugin-layouts/spotlight-desktop.png'));
    }
    await tester.tap(_key('rail-home'));
    await settle(tester);
    expect(_key('plugins-home'), findsNothing);
    await tester.tap(_key('rail-more'));
    await settle(tester);
    await tester.tap(_key('rail-plugins'));
    await settle(tester);
    expect(find.byType(PluginSpotlight), findsOneWidget);
  });

  testWidgets('Spotlight search narrows the grid, opens a detail pane and keeps the query in Added', (tester) async {
    await frame(tester, size: _wide);
    await tester.tap(_key('rail-more'));
    await settle(tester);
    await tester.tap(_key('rail-plugins'));
    await settle(tester);
    final search = find.descendant(of: _key('market-search'), matching: find.byType(EditableText));
    await tester.enterText(search, 'Human check');
    await settle(tester);
    await tester.tap(_key('plugins-card-humancheck'));
    await settle(tester);
    expect(_key('plugins-detail-humancheck'), findsOneWidget);
    expect(find.byType(PluginSpotlight), findsNothing);
    await tester.tap(_key('rail-more'));
    await settle(tester);
    await tester.tap(_key('rail-plugins'));
    await settle(tester);
    expect(tester.widget<EditableText>(search).controller.text, 'Human check');
    expect(_key('plugins-card-voicechanger'), findsNothing);
    expect(_key('plugins-detail-humancheck'), findsOneWidget);
    await tester.tap(_key('plugins-detail-close'));
    await settle(tester);
    await tester.tap(_key('plugins-add-humancheck'));
    await settle(tester);
    expect(_key('plugins-added-humancheck'), findsOneWidget);
    await tester.tap(_key('market-row-added'));
    await settle(tester);
    expect(_key('plugins-card-humancheck'), findsOneWidget);
    expect(_key('plugins-added-humancheck'), findsNothing, reason: 'every one on this page is added');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Spotlight filters the catalog and closes a detail when its category changes', (tester) async {
    await frame(tester, size: _wide);
    shell().plugins();
    await settle(tester);
    await tester.tap(_key('market-categories'));
    await settle(tester);
    await tester.tap(find.text('Safety').last);
    await settle(tester);
    expect(find.byType(PluginSpotlight), findsNothing);
    expect(_key('plugins-card-voicechanger'), findsNothing);
    expect(_key('plugins-card-discordcloner'), findsNothing);
    await tester.tap(_key('plugins-card-humancheck'));
    await settle(tester);
    expect(_key('plugins-detail-humancheck'), findsOneWidget);
    await tester.tap(_key('market-categories'));
    await settle(tester);
    await tester.tap(find.text('All categories').last);
    await settle(tester);
    expect(_key('plugins-detail-humancheck'), findsNothing);
    expect(find.byType(PluginSpotlight), findsOneWidget);
    await tester.tap(_key('rail-settings'));
    await settle(tester);
    expect(_key('plugins-home'), findsNothing);
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets('phone Spotlight stacks the recommendations and adds a plugin in place', (tester) async {
    await SpaceHarness.load(tester);
    await frame(tester, size: const Size(390, 844));
    await tester.tap(_key('rail-more'));
    await settle(tester);
    await tester.tap(_key('rail-plugins'));
    await settle(tester);
    expect(tester.getTopLeft(_key('plugins-card-voicechanger')).dy, greaterThan(tester.getBottomLeft(_key('plugins-card-humancheck')).dy));
    expect(find.byType(PluginSpotlight), findsOneWidget);
    if (autoUpdateGoldenFiles) {
      await expectLater(find.byType(AppShell), matchesGoldenFile('../build/plugin-layouts/spotlight-phone.png'));
    }
    final height = tester.getSize(_key('plugins-card-humancheck')).height;
    await tester.tap(_key('plugins-add-humancheck'));
    await settle(tester);
    expect(_key('plugins-added-humancheck'), findsOneWidget);
    expect(tester.getSize(_key('plugins-card-humancheck')).height, height);
    expect(_key('plugins-detail-humancheck'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Back').last);
    await settle(tester);
    expect(_key('rail-more').hitTestable(), findsOneWidget);
  });

  testWidgets('Spotlight reflows on a narrow RTL phone and opens plugin pages', (tester) async {
    await SpaceHarness.load(tester);
    await ready();
    await relay.list(billsPack());
    await tester.runAsync(() => market.refresh(force: true));
    tester.platformDispatcher.textScaleFactorTestValue = 1.45;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), state,
        size: const Size(320, 780), direction: TextDirection.rtl);
    await tester.tap(_key('rail-more'));
    await settle(tester);
    await tester.tap(_key('rail-plugins'));
    await settle(tester);
    expect(_key('plugins-card-xbills'), findsOneWidget);
    expect(_key('plugins-pane'), findsNothing);
    expect(tester.takeException(), isNull);
    if (autoUpdateGoldenFiles) {
      await expectLater(find.byType(AppShell), matchesGoldenFile('../build/plugin-layouts/spotlight-rtl.png'));
    }
    await tester.ensureVisible(_key('plugins-card-voicechanger'));
    await settle(tester);
    await tester.tap(_key('plugins-card-voicechanger'));
    await settle(tester);
    expect(_key('plugins-detail-voicechanger'), findsOneWidget);
  });

  testWidgets('Graphite catalog shows a single search and the live plugin list', (tester) async {
    await SpaceHarness.load(tester);
    await ready();
    state..setTheme('dark')..set(NavStyle.pref, NavStyle.rail.name);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), state, size: const Size(1110, 800), platform: 'desktop');
    shell().settings('plugins');
    await settle(tester);
    expect(_key('market-search'), findsOneWidget);
    expect(_key('plugins-search'), findsNothing);
    expect(_key('plugins-card-voicechanger'), findsOneWidget);
    expect(_key('plugins-featured'), findsOneWidget);
    expect(find.byType(PluginSpotlight), findsOneWidget);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(AppShell), matchesGoldenFile('../build/catalog-graphite.png'));
    await tester.tap(_key('market-categories'));
    await settle(tester);
    await tester.tap(find.text('For circles').last);
    await settle(tester);
    expect(_key('plugins-shelf-circles'), findsOneWidget);
    expect(_key('plugins-card-voicechanger'), findsNothing);
  });

  testWidgets('a narrow RTL catalog keeps all three tabs usable at larger text sizes', (tester) async {
    await SpaceHarness.load(tester);
    await addStore(await ready(), billsPack());
    await relay.list(billsPack(version: '1.1.0'));
    await tester.runAsync(() => market.refresh(force: true));
    tester.platformDispatcher.textScaleFactorTestValue = 1.45;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), state,
        size: const Size(320, 720), direction: TextDirection.rtl);
    shell().settings('plugins');
    await settle(tester);
    for (final tab in ['added', 'updates', 'discover']) {
      await tester.tap(_key('market-row-$tab'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(_key('market-search'), findsOneWidget);
    }
  });

  testWidgets('the Plugins ring counts the updates waiting, and the Settings shortcut says how many', (tester) async {
    await addStore(await ready(), billsPack());
    await relay.list(billsPack(version: '1.1.0'));
    await tester.runAsync(() => market.refresh(force: true));
    await frame(tester);
    expect(tester.widget<NavRing>(_key('rail-more')).item.count, 1);
    expect(tester.widget<NavRing>(_key('rail-settings')).item.count, 0);
    await tester.tap(_key('rail-settings'));
    await settle(tester);
    expect(find.descendant(of: _pluginsRow(), matching: find.byWidgetPredicate((w) => w is Text && w.semanticsLabel == '1 update waiting')), findsOneWidget);
    // Updated, nothing waits.
    expect((await market.update(market.updates.single.listing)).ok, isTrue);
    await settle(tester);
    expect(tester.widget<NavRing>(_key('rail-more')).item.count, 0);
    expect(find.descendant(of: _pluginsRow(), matching: find.byWidgetPredicate((w) => w is Text && w.semanticsLabel != null)), findsNothing);
  });

  // One or more, in English and in other languages: the app's own words, translated whole, as the language files have
  // them (review, 2026-12-04: the line stayed English beside a translated "None on").
  for (final (lang, ids, line) in [
    ('en', ['bills', 'tickets'], '2 updates waiting'),
    ('de', ['bills'], '1 Update wartet'),
    ('de', ['bills', 'tickets'], '2 Updates warten'),
    ('ja', ['bills', 'tickets'], '待機中のアップデート 2 件'),
  ]) {
    testWidgets('Plugins\' row says how many updates wait, in the app\'s words ($lang, ${ids.length})', (tester) async {
      Words.instance.setForTest(lang, lang == 'en' ? const {} : _wordsOf(lang));
      addTearDown(() => Words.instance.setForTest('en', const {}));
      final here = await ready();
      for (final id in ids) {
        await addStore(here, billsPack(id: id, name: id));
        await relay.list(billsPack(id: id, name: id, version: '1.1.0'));
      }
      await tester.runAsync(() => market.refresh(force: true));
      await frame(tester);
      expect(tester.widget<NavRing>(_key('rail-more')).item.count, ids.length);
      await tester.tap(_key('rail-settings'));
      await settle(tester);
      expect(find.descendant(of: _pluginsRow(), matching: find.byWidgetPredicate((w) => w is Text && w.semanticsLabel == line)), findsOneWidget);
    });
  }

  testWidgets('wide: Plugins opens directly to Discover and switches shelves in place', (tester) async {
    await frame(tester, size: _wide);
    await tester.tap(_key('rail-settings'));
    await settle(tester);
    await tester.tap(_pluginsRow());
    await settle(tester);
    expect(shell().settingsOpen, isTrue);
    expect(shell().settingsSection.value, 'plugins');
    final hub = find.byType(MarketplaceScreen);
    expect(hub, findsOneWidget);
    expect(tester.getRect(hub).left, greaterThanOrEqualTo(tester.getRect(find.byType(SettingsScreen)).right - 1), reason: 'beside the list, not over it');
    expect(tester.widget<SettingsCatalogAction>(_pluginsRow()).selected, isTrue);
    expect(tester.widget<NavRing>(_key('rail-settings')).shown, isTrue);
    // Discover and its search are already visible.
    expect(page('Discover'), findsOneWidget);
    expect(_key('market-search'), findsOneWidget);
    expect(find.descendant(of: hub, matching: find.bySemanticsLabel('Back')), findsNothing, reason: 'beside the list, as any section\'s page');
    // Switching shelves keeps the same page, search and sidebar selection.
    await tester.tap(_key('market-row-added'));
    await settle(tester);
    expect(page('Added'), findsOneWidget);
    expect(tester.getRect(page('Added')).left, greaterThanOrEqualTo(tester.getRect(find.byType(SettingsScreen)).right - 1));
    expect(shell().settingsSection.value, 'plugins');
    expect(tester.widget<SettingsCatalogAction>(_pluginsRow()).selected, isTrue);
    expect(_key('market-search'), findsOneWidget);
    await tester.tap(_key('market-row-discover'));
    await settle(tester);
    expect(page('Added'), findsNothing);
    expect(hub, findsOneWidget);
    expect(shell().settingsOpen, isTrue);
  });

  testWidgets('a phone: switch shelves, filter the current shelf and go back to Settings', (tester) async {
    await frame(tester);
    await tester.tap(_key('rail-settings'));
    await settle(tester);
    await tester.tap(_pluginsRow());
    await settle(tester);
    expect(find.byType(MarketplaceScreen), findsOneWidget);
    expect(shell().settingsSection.value, 'plugins');
    expect(page('Discover'), findsOneWidget);
    expect(_key('market-search'), findsOneWidget);
    await tester.tap(_key('market-row-added'));
    await settle(tester);
    expect(page('Added'), findsOneWidget);
    await tester.tap(_key('market-row-discover'));
    await settle(tester);
    expect(page('Discover'), findsOneWidget);
    // Back from Plugins' page is Settings' list.
    await tester.tap(find.bySemanticsLabel('Back').last);
    await settle(tester);
    expect(find.byType(MarketplaceScreen), findsNothing);
    expect(shell().settingsOpen, isTrue);
    expect(shell().settingsSection.value, isNull);
    expect(_pluginsRow().hitTestable(), findsOneWidget);
    await tester.tap(_pluginsRow());
    await settle(tester);
    // Author tools are grouped away from the shelves.
    await tester.tap(_key('market-tools'));
    await settle(tester);
    expect(_key('market-row-submit'), findsOneWidget);
    expect(_key('market-docs'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Back').last);
    await settle(tester);
    // And plugins, by name, tag or who made them: a listing among them, opening Discover at its page.
    await relay.list(billsPack());
    await tester.runAsync(() => market.refresh(force: true));
    await tester.enterText(find.descendant(of: _key('market-search'), matching: find.byType(EditableText)), 'maya');
    await settle(tester);
    expect(_key('plugins-card-xbills'), findsOneWidget);
    await tester.tap(_key('market-row-added'));
    await settle(tester);
    expect(_key('plugins-card-xbills'), findsNothing, reason: 'uninstalled listing');
    expect(_key('plugins-nothing'), findsOneWidget);
    await tester.tap(_key('market-row-discover'));
    await settle(tester);
    expect(_key('plugins-shelf-found'), findsOneWidget);
    await tester.tap(_key('plugins-card-xbills'));
    await settle(tester);
    await settle(tester);
    expect(_key('plugins-detail-xbills'), findsOneWidget);
    expect(tester.widget<Text>(_key('plugins-detail-source')).data, contains('Reviewed by Uplink'));
  });

  testWidgets('a swipe backs out of the catalog on a phone, while the wide pane stays', (tester) async {
    for (final size in [_phone, _wide]) {
      await frame(tester, size: size);
      shell().settings('plugins');
      await settle(tester);
      await tester.tap(_key('market-row-added'));
      await settle(tester);
      final at = tester.getTopLeft(page('Added'));
      await tester.timedDragFrom(Offset(at.dx + 40, 400), const Offset(330, 0), const Duration(milliseconds: 600));
      await settle(tester);
      expect(page('Added'), size == _phone ? findsNothing : findsOneWidget);
    }
  });

  testWidgets('Updates can be filtered and stays open after the last update', (tester) async {
    await addStore(await ready(), billsPack());
    await relay.list(billsPack(version: '1.1.0'));
    await tester.runAsync(() => market.refresh(force: true));
    await frame(tester);
    shell().settings('plugins');
    await settle(tester);
    await tester.tap(_key('market-row-updates'));
    await settle(tester);
    expect(_key('market-update-bills'), findsOneWidget);
    final field = find.descendant(of: _key('market-search'), matching: find.byType(EditableText));
    await tester.enterText(field, 'unrelated');
    await settle(tester);
    expect(_key('market-update-bills'), findsNothing);
    expect(_key('market-update-all'), findsNothing);
    await tester.enterText(field, '');
    await settle(tester);
    expect((await market.update(market.updates.single.listing)).ok, isTrue);
    await settle(tester);
    expect(_key('market-updates-none'), findsOneWidget);
    await tester.tap(_key('market-row-discover'));
    await settle(tester);
    expect(_key('market-row-updates'), findsNothing);
  });

  // Opened from inside one of Plugins' pages, still one of its pages over it (review, 2026-12-04: these two were pushed
  // with no way to drag them back off).
  testWidgets('on a phone My submissions\' way to send a first plugin comes back off with a finger', (tester) async {
    await tester.runAsync(() => Me.instance.start(MemoryMeStore()..set('me_username', 'maya'), ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    await ready();
    await frame(tester);
    shell().plugins(section: 'mine');
    await settle(tester);
    await tester.tap(_key('market-mine-none'));
    await settle(tester);
    expect(_key('market-submit'), findsOneWidget);
    await tester.timedDragFrom(const Offset(40, 500), const Offset(330, 0), const Duration(milliseconds: 600));
    await settle(tester);
    expect(_key('market-submit'), findsNothing);
    expect(_key('market-mine-none'), findsOneWidget, reason: 'My submissions under it');
  });

  testWidgets('on a phone a tag\'s search, over Added, comes back off with a finger', (tester) async {
    await addStore(await ready(), billsPack());
    await frame(tester);
    await tester.tap(_key('rail-settings'));
    await settle(tester);
    await tester.tap(_pluginsRow());
    await settle(tester);
    await tester.tap(_key('market-row-added'));
    await settle(tester);
    await tester.ensureVisible(_key('plugins-card-xbills'));
    await settle(tester);
    await tester.tap(_key('plugins-card-xbills'));
    await settle(tester);
    final tag = find.descendant(of: _key('plugins-detail-xbills'), matching: _key('plugins-detail-label-bills'));
    await tester.ensureVisible(tag);
    await settle(tester);
    await tester.tap(tag);
    await settle(tester);
    expect(_key('plugins-shelf-found'), findsOneWidget, reason: 'Discover, searching for Bills');
    await tester.timedDragFrom(const Offset(40, 500), const Offset(330, 0), const Duration(milliseconds: 600));
    await settle(tester);
    expect(_key('plugins-shelf-found'), findsNothing);
    expect(page('Added'), findsOneWidget, reason: 'Added under it');
  });

  testWidgets('opened on a phone and widened, Plugins\' page is beside Settings\' list', (tester) async {
    await frame(tester);
    shell().settings('plugins');
    await settle(tester);
    expect(find.byType(MarketplaceScreen), findsOneWidget);
    tester.view.physicalSize = _wide * 2.0;
    await settle(tester);
    await settle(tester);
    expect(shell().settingsSection.value, 'plugins');
    final hub = find.byType(MarketplaceScreen);
    expect(hub, findsOneWidget);
    expect(tester.getRect(hub).left, greaterThanOrEqualTo(tester.getRect(find.byType(SettingsScreen)).right - 1));
  });

  testWidgets('author docs and developer settings stay available when the wallet cannot load', (t) async {
    final wallet = connectTeamWallet();
    await frame(t, size: _wide);
    state.setFlag('dev_mode', true);
    wallet.unavailable = true;
    shell().settings('plugins');
    await settle(t);
    await t.tap(_key('market-tools'));
    await settle(t);
    final links = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'openLink') {
        links.add(call.arguments['url'] as String);
        return true;
      }
      return null;
    });
    await t.tap(_key('market-docs'));
    await settle(t);
    expect(links.single, endsWith('/docs/build-a-plugin/'));
    await t.tap(_key('market-row-dev'));
    await settle(t);
    await t.tap(_key('market-dev-manage'));
    await settle(t);
    expect(shell().settingsSection.value, 'developer');
    expect(t.takeException(), isNull);
  });

  testWidgets('an empty Updates section stays in place only while reading it', (tester) async {
    await frame(tester, size: _wide);
    List<String> pages([String? current]) => marketSectionsNow(state, current: current).map((p) => p.id).toList();
    expect(pages(), isNot(contains('updates')));
    expect(pages('updates').take(3), ['discover', 'added', 'updates']);
    expect(pages('added'), isNot(contains('updates')));
  });

  testWidgets('In development only in developer mode; the Review queue only for the admin with an identity', (tester) async {
    await frame(tester, size: _wide);
    shell().settings('plugins');
    await settle(tester);
    expect(_key('market-row-review'), findsNothing);
    await tester.tap(_key('market-tools'));
    await settle(tester);
    expect(_key('market-row-dev'), findsNothing);
    state.setFlag('dev_mode', true);
    await settle(tester);
    expect(_key('market-row-dev'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Back').last);
    await settle(tester);
    expect(_key('market-row-review'), findsNothing, reason: 'not the admin');
    await tester.runAsync(() => Me.instance.start(MemoryMeStore()..set('me_username', 'matt'), ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    await settle(tester);
    expect(marketOffered('review', state), isFalse, reason: 'a username is not an admin grant');
    final wallet = connectTeamWallet();
    await tester.tap(_key('market-tools'));
    await settle(tester);
    expect(_key('market-row-review'), findsOneWidget);
    expect(marketOffered('review', state), isTrue);
    expect(_key('market-web-code'), findsOneWidget);
    await tester.tap(_key('market-row-review'));
    await settle(tester);
    expect(_key('market-review'), findsOneWidget);
    expect(relay.asked.last.headers[TeamProtocol.header], isNotEmpty);
    wallet.disconnectForTest();
    await settle(tester);
    expect(_key('market-review'), findsNothing);
    // A computer that follows its phone has no identity of its own: no review from there.
    MarketState.instance = MarketState(api: () => MarketApi(hubUrl: 'https://relay.test', transport: relay.call), cache: dir);
    expect(marketOffered('review', state), isFalse);
    // Developer mode off: In development goes, and its page with it, Plugins' own page in its place.
    MarketState.instance = market;
    shell().plugins(section: 'dev');
    await settle(tester);
    expect(_key('market-dev-manage'), findsOneWidget);
    expect(tester.widget<SettingsCatalogAction>(_pluginsRow()).selected, isTrue, reason: 'Plugins marked on Settings\' list');
    state.setFlag('dev_mode', false);
    await settle(tester);
    await settle(tester);
    expect(_key('market-dev-manage'), findsNothing);
    expect(find.byType(MarketplaceScreen), findsOneWidget);
    expect(_key('market-row-dev'), findsNothing);
    expect(shell().settingsSection.value, 'plugins');
  });

  testWidgets('no Make your own on an iPhone, nor anything from other developers', (tester) async {
    await ready(storeAllowed: false);
    state.setFlag('dev_mode', true);
    await frame(tester);
    shell().settings('plugins');
    await settle(tester);
    for (final k in ['market-tools', 'market-row-submit', 'market-row-mine', 'market-row-dev', 'market-docs']) {
      expect(_key(k), findsNothing, reason: k);
    }
    expect(find.text('MAKE YOUR OWN'), findsNothing);
    expect(_key('market-row-discover'), findsOneWidget);
  });

  testWidgets('Messages and Archive put it away with Settings, and Archive after it is Archive', (tester) async {
    await frame(tester, size: _wide);
    shell().settings('plugins');
    await settle(tester);
    await tester.tap(_key('rail-home'));
    await settle(tester);
    expect(shell().settingsOpen, isFalse);
    expect(find.byType(MarketplaceScreen), findsNothing);
    // Archive (its key, or the Archived row at the foot of Messages), then Plugins, then Archive again.
    shell().go('archive');
    await settle(tester);
    shell().settings('plugins');
    await settle(tester);
    expect(find.byType(MarketplaceScreen), findsOneWidget);
    shell().go('archive');
    await settle(tester);
    expect(shell().settingsOpen, isFalse);
    expect(find.byWidgetPredicate((w) => w is ConversationsScreen && w.archived).hitTestable(), findsOneWidget);
    expect(find.byType(MarketplaceScreen), findsNothing);
    expect(tester.widget<NavRing>(_key('rail-home')).shown, isTrue, reason: 'the archive is in Messages\' place');
    expect(tester.widget<NavRing>(_key('rail-settings')).shown, isFalse);
    // Another of Settings' sections takes its place in the pane.
    shell().settings('plugins');
    await settle(tester);
    await tester.tap(find.descendant(of: find.byType(SettingsScreen), matching: find.byWidgetPredicate((w) => w is SettingsSectionRow && w.label != 'Plugins')).first);
    await settle(tester);
    expect(find.byType(MarketplaceScreen), findsNothing);
    expect(shell().settingsSection.value, isNot('plugins'));
    expect(tester.widget<SettingsCatalogAction>(_pluginsRow()).selected, isFalse);
  });

  testWidgets('in the classic style on a phone the pill goes under Plugins\' pages, as under Settings\'', (tester) async {
    await frame(tester, style: NavStyle.classic);
    // The list, the pill with it, is not drawn under a page that covers it: found all the same.
    final opacity = find.ancestor(of: find.byType(NavPill, skipOffstage: false), matching: find.byType(AnimatedOpacity, skipOffstage: false)).first;
    expect(tester.widget<AnimatedOpacity>(opacity).opacity, 1);
    shell().plugins(plugin: 'spam');
    await settle(tester);
    expect(shell().settingsOpen, isTrue);
    expect(tester.widget<AnimatedOpacity>(opacity).opacity, 0);
    // Under Plugins' own page, from Settings' list, likewise.
    shell().go('messages');
    await settle(tester);
    expect(tester.widget<AnimatedOpacity>(opacity).opacity, 1);
    shell().settings('plugins');
    await settle(tester);
    expect(find.byType(MarketplaceScreen), findsOneWidget);
    expect(tester.widget<AnimatedOpacity>(opacity).opacity, 0);
  });

  testWidgets('a core feature stays in Settings when off, including from legacy links', (tester) async {
    await frame(tester);
    // ui.openSettings('plugin-spam'), and any old link to it: a page of Settings while it is on (GMFB-174).
    shell().settings('plugin-spam');
    await settle(tester);
    expect(shell().settingsSection.value, 'plugin-spam');
    expect(_key('plugin-page-switch-spam'), findsOneWidget);
    expect(_key('plugins-detail-spam'), findsNothing);
    state.set('plugin_spam', 'off');
    await settle(tester);
    await settle(tester);
    expect(shell().settingsSection.value, 'plugin-spam');
    shell().plugins(plugin: 'spam');
    await settle(tester);
    expect(_key('plugin-page-switch-spam'), findsOneWidget);
    expect(_key('plugins-detail-spam'), findsNothing);
    shell().go('messages');
    await settle(tester);
    expect(shell().settingsOpen, isFalse);
    // ui.openSettings('plugins'): Plugins' own page.
    shell().settings('plugins');
    await settle(tester);
    expect(shell().settingsSection.value, 'plugins');
    expect(find.byType(MarketplaceScreen), findsOneWidget);
    expect(page('Discover'), findsOneWidget);
  });

  testWidgets('asked for before the first frame, it opens once there is a frame', (tester) async {
    final sheet = await loadSheet(tester);
    state.set(NavStyle.pref, NavStyle.rail.name);
    tester.view.physicalSize = _phone * 2.0;
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    // Built and not yet laid out: the frame's list is made as it is laid out, so there is no list to open it in.
    await tester.pumpWidget(_app(sheet, state, const AppShell()), phase: EnginePhase.build);
    shell().settings('plugin-spam');
    expect(shell().settingsOpen, isFalse, reason: 'held until there is a list to open it in');
    await settle(tester);
    await settle(tester);
    expect(shell().settingsOpen, isTrue);
    expect(shell().settingsSection.value, 'plugin-spam');
    expect(_key('plugin-page-switch-spam'), findsOneWidget);
  });

  testWidgets('a Settings search hit for a plugin\'s name opens its page in Settings', (tester) async {
    await frame(tester, size: _wide);
    await tester.tap(_key('rail-settings'));
    await settle(tester);
    await tester.enterText(find.byType(EditableText).first, 'link previews');
    await settle(tester);
    await tester.tap(find.descendant(of: find.byType(SettingsScreen), matching: find.text('Link previews')).first);
    await settle(tester);
    await settle(tester);
    expect(shell().settingsOpen, isTrue);
    // Link previews is the plugin's own name: its page in Settings (GMFB-174).
    expect(shell().settingsSection.value, 'plugin-embeds');
    expect(_key('plugin-page-switch-embeds'), findsOneWidget);
  });

  testWidgets('at 412x892: a hit in Plugins\' own rows opens its plugin; a pack\'s setting opens its page with the row lit', (tester) async {
    await frame(tester);
    Future<void> search(String words, String hit) async {
      await tester.tap(_key('rail-settings'));
      await settle(tester);
      await tester.enterText(find.byType(EditableText).first, words);
      await settle(tester);
      await tester.tap(find.descendant(of: find.byType(SettingsScreen), matching: find.text(hit)).first);
      await settle(tester);
      await settle(tester);
    }

    await search('watch together', 'Watch together');
    expect(shell().settingsSection.value, 'plugins');
    expect(_key('plugins-detail-watch'), findsOneWidget);
    shell().go('messages');
    await settle(tester);
    // Bills, added from the Marketplace: its own settings are on its page in Settings, as a built-in's are (GMFB-174).
    await addStore(installed!, billsPack());
    await settle(tester);
    await search('more words for bills', 'More words for bills');
    expect(shell().settingsSection.value, 'plugin-xbills');
    expect(_key('plugin-page-switch-xbills'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    final lit = [for (final e in find.byKey(SettingsFindableMark.lightKey).evaluate()) SettingsFindableMark.isLit(e.widget)];
    expect(lit, contains(true), reason: 'the row the search found is lit');
  });

  testWidgets('a hit in a plugin\'s own section opens that plugin, whichever other plugin shares its words', (tester) async {
    // Kinds of text comes before Spam filter and shares "Signal and Telegram" with it: a hit in Spam filter's own
    // section opened Kinds of text's page, and with Kinds off a page that didn't even draw the setting (review,
    // 2026-11-20).
    for (final kinds in ['on', 'off']) {
      state.set('plugin_kinds', kinds);
      await frame(tester);
      await tester.tap(_key('rail-settings'));
      await settle(tester);
      await tester.enterText(find.byType(EditableText).first, 'signal and telegram');
      await settle(tester);
      final hits = [for (final e in find.byType(SettingsSectionRow).evaluate()) (e.widget as SettingsSectionRow).summary];
      expect(hits, contains('Privacy & security › Spam filter'), reason: 'Kinds $kinds');
      if (kinds == 'on') expect(hits, contains('Messages › Kinds of text'));
      await tester.tap(find.byWidgetPredicate((w) => w is SettingsSectionRow && w.label == 'Signal and Telegram' && w.summary == 'Privacy & security › Spam filter'));
      await settle(tester);
      await settle(tester);
      expect(shell().settingsSection.value, 'plugin-spam', reason: 'Kinds $kinds');
      expect(_key('plugin-page-switch-spam'), findsOneWidget, reason: 'Kinds $kinds');
      shell().go('messages');
      await settle(tester);
    }
  });

  testWidgets('In development lists a plugin whose copy doesn\'t load, with its problems, as its row counts it', (tester) async {
    // The row said "1 loaded" over a page that said "Nothing loaded yet." (review, 2026-11-20).
    state.setFlag('dev_mode', true);
    final here = await ready();
    expect((await here.loadDev(packFile(billsJson(), (j) => j['hue'] = 'chartreuse'), const DevSource('paste'))).code, 'invalid');
    await frame(tester, size: _wide);
    shell().settings('plugins');
    await settle(tester);
    await tester.tap(_key('market-tools'));
    await settle(tester);
    expect(find.descendant(of: _key('market-row-dev'), matching: find.text('1 not loading')), findsOneWidget);
    await tester.tap(_key('market-row-dev'));
    await settle(tester);
    expect(_key('plugins-nothing'), findsNothing);
    expect(find.descendant(of: _key('plugins-dev-broken-mybills'), matching: find.text('1 problem')), findsOneWidget);
    await tester.tap(_key('plugins-dev-broken-mybills'));
    await settle(tester);
    expect(_key('dev-plugin-screen-mybills'), findsOneWidget);
    // Its own screen can't send it for review until it loads: the form opened on it held another plugin.
    final submit = tester.widget<SettingRow>(_key('dev-plugin-submit-mybills'));
    expect([submit.disabled, submit.onPress], [true, null]);
    expect(switch (submit.hint) { Tr(:final words) => words, Text(:final data) => data, _ => null }, 'Put its problems right first.');
    // One that loads beside it: counted and listed apart.
    await addDev(here, billsPack(id: 'mytickets', name: 'Tickets mine'));
    shell().settings('plugins');
    await settle(tester);
    await tester.tap(_key('market-tools'));
    await settle(tester);
    expect(find.descendant(of: _key('market-row-dev'), matching: find.text('1 loaded · 1 not loading')), findsOneWidget);
    await tester.tap(_key('market-row-dev'));
    await settle(tester);
    expect(_key('plugins-shelf-dev'), findsOneWidget);
    expect(_key('plugins-dev-broken-mybills'), findsOneWidget);
  });

  testWidgets('a tab\'s menu names the plugin that made it, and opens its page, on a phone and beside the list', (tester) async {
    state.setTheme('light'); // SectionTabs belongs to the classic layout.
    // A puzzling new tab leads back to its plugin (D.6), by a long press or the other button: nothing held the line
    // (review, 2026-11-20).
    final bill = packSamples.firstWhere((s) => s.id == 's01').text;
    ListPhone([
      {...ListPhone.conversation(3, '72975', bill, unread: true), 'heard': bill},
    ]).install();
    // Kinds of text's Payment reminders would take the bill first.
    state.set('plugin_kinds', 'off');
    await addStore(await ready(), billsPack());
    Finder tab(String label) {
      Finder by(bool Function(Widget w) test) => find.descendant(of: find.byType(SectionTabs), matching: find.byWidgetPredicate(test));
      final exact = by((w) => (w is Semantics && w.properties.label == label) || (w is Text && w.data == label));
      return exact.evaluate().isNotEmpty ? exact.last : by((w) => w is Semantics && (w.properties.label ?? '').startsWith('$label, ')).last;
    }

    for (final (size, wide) in [(_phone, false), (_wide, true)]) {
      await frame(tester, size: size);
      for (final (label, about, page) in [('Bills', 'About Bills', 'plugins-detail-xbills'), ('Codes', 'About Codes', 'plugin-page-switch-codes')]) {
        // The tab's label wraps its press beside the list, which the hit test doesn't name: the menu that opens says it
        // was this tab's.
        wide ? await tester.tap(tab(label), buttons: kSecondaryButton, warnIfMissed: false) : await tester.longPress(tab(label));
        await settle(tester);
        expect(find.text(about), findsOneWidget, reason: '$label, ${wide ? 'wide' : 'a phone'}');
        await tester.tap(find.text(about));
        await settle(tester);
        await settle(tester);
        expect(shell().settingsOpen, isTrue);
        expect(shell().settingsSection.value, label == 'Codes' ? 'plugin-codes' : 'plugins');
        expect(_key(page), findsOneWidget, reason: '$label, ${wide ? 'wide' : 'a phone'}');
        shell().go('messages');
        await settle(tester);
        await settle(tester);
      }
    }
  });

  testWidgets('beside Settings the first section opened is Me, though Plugins heads the list', (tester) async {
    await frame(tester, size: _wide);
    await tester.tap(_key('rail-settings'));
    await settle(tester);
    // Me's page, folded from Me and Friends joining (GMFB-112).
    expect(shell().settingsSection.value, 'you');
    expect(find.byType(MarketplaceScreen), findsNothing);
    expect(find.byType(PluginsPage), findsNothing);
    expect(tester.widget<SettingsSectionRow>(find.descendant(of: find.byType(SettingsScreen), matching: find.byType(SettingsSectionRow)).first).label, 'Profile & account');
  });

  testWidgets('the Settings ring\'s menu has Plugins, opening its page', (tester) async {
    await frame(tester, size: _wide);
    await tester.tap(_key('rail-settings'), buttons: kSecondaryButton);
    await settle(tester);
    final item = find.widgetWithText(GlacierMenuItem, 'Plugins');
    expect(item, findsOneWidget);
    await tester.tap(item);
    await settle(tester);
    expect(shell().settingsSection.value, 'plugins');
    expect(find.byType(MarketplaceScreen), findsOneWidget);
  });

  testWidgets('the keyboard\'s Plugins command (primary and 5) opens the rail destination', (tester) async {
    await frame(tester, size: _wide);
    final primary = Platform.isMacOS ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(primary);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit5);
    await tester.sendKeyUpEvent(primary);
    await settle(tester);
    expect(shell().settingsOpen, isFalse);
    expect(tester.widget<NavRing>(_key('rail-more')).shown, isTrue);
    expect(find.byType(MarketplaceScreen), findsOneWidget);
  });

  testWidgets('a successful submission in the desktop shell highlights only its new entry', (t) async {
    await t.runAsync(
      () => Me.instance.start(MemoryMeStore()..set('me_username', 'maya'), ValueNotifier(0), () => null),
    );
    addTearDown(() => t.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    state.setFlag('dev_mode', true);
    await addDev(await ready(), billsPack(id: 'mybills'));
    await frame(t, size: const Size(1200, 5200));
    shell().plugins(section: 'submit', arg: 'mybills');
    await settle(t);
    await t.tap(
      find.descendant(
        of: _key('market-submit-agree'),
        matching: find.text('I made this plugin, and it follows the Marketplace guidelines'),
      ),
    );
    await settle(t);
    await t.tap(_key('market-submit-send'));
    await settle(t);
    expect(shell().settingsSection.value, 'plugins');
    final sid = relay.store.submissions.keys.single;
    expect(_key('market-submit'), findsNothing);
    expect(find.descendant(of: _key('market-mine-marked'), matching: _key('market-mine-$sid')), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('Submit with a dev pack opens the form with it loaded, and My submissions at a submission marks it', (tester) async {
    await tester.runAsync(() => Me.instance.start(MemoryMeStore()..set('me_username', 'maya'), ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    state.setFlag('dev_mode', true);
    await addDev(await ready(), billsPack());
    await frame(tester, size: _wide);
    shell().plugins(section: 'submit', arg: 'bills');
    await settle(tester);
    expect(shell().settingsSection.value, 'plugins');
    expect(_key('market-submit'), findsOneWidget);
    expect(find.descendant(of: _key('market-submit-loaded'), matching: find.textContaining('bills · 1.0.0')), findsOneWidget);
    expect(tester.widget<SettingsCatalogAction>(_pluginsRow()).selected, isTrue, reason: 'Plugins marked on Settings\' list');
    final sid = relay.store.put(packBytes(billsPack()), status: 'submitted');
    shell().plugins(section: 'mine', arg: sid);
    await settle(tester);
    expect(shell().settingsSection.value, 'plugins');
    expect(_key('market-mine'), findsOneWidget);
    expect(find.descendant(of: _key('market-mine-marked'), matching: _key('market-mine-$sid')), findsOneWidget);
    // A contract-approved wallet does not depend on a username or developer mode.
    state.setFlag('dev_mode', false);
    connectTeamWallet();
    await InstalledPlugins.instance.team.refresh();
    await settle(tester);
    shell().plugins(section: 'review');
    await settle(tester);
    expect(_key('market-review'), findsOneWidget);
    expect(_key('market-review-$sid'), findsOneWidget);
    expect(market.reviewWaiting, 1);
  });
}

/// The app's tree as pumpScreen (test/support/list_harness.dart) makes it, to pump only part of a frame.
Widget _app(TokenSheet sheet, AppState state, Widget screen) => AppScope(
      state: state,
      child: WidgetsApp(
        color: const Color(0xFF4F5BD5),
        debugShowCheckedModeBanner: false,
        pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
        builder: (context, child) => GlacierTheme(
          sheet: sheet,
          attrs: {'theme': 'light', ...ghostAttrs(state, 'mobile')},
          child: InkOverrides(child: GlacierToastProvider(child: child!)),
        ),
        home: screen,
      ),
    );
