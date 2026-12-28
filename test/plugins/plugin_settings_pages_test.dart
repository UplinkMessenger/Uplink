import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart' show EventChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/l10n/words.dart' show Words, Translated;
import 'package:ghost_messaging/market/market_state.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/settings.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show addInboxSettings, inboxSettingsSections;
import 'package:ghost_messaging/ui/people/me.dart' show NetworkMark;
import 'package:ghost_messaging/ui/market/marketplace_screen.dart';
import 'package:ghost_messaging/ui/motion/motion.dart' show TravelMark;
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/network/world_tiles.dart' show loadWorldOverview;
import 'package:glacier/glacier.dart' show GlacierSwitch;

import '../inbox/inbox_account_helper_test.dart' show FakeHelper;
import '../support/hover.dart';
import '../support/list_harness.dart';
import '../support/market_fakes.dart';
import '../support/space_call_harness.dart';

/// The plugins' own pages in Settings (Matt, 2026-12-12, GMFB-174: "There should be a section in the settings for plugins
/// in the sidebar. Plugins should be able to have their own pages in settings, you shouldn't have to go through the
/// plugins page to get to the settings for a plugin like discord any more"): a group under Plugins at the foot of
/// Settings' list, a row for each plugin that is on and has something to set, by name, each opening a page of Settings
/// with the cards its page in Plugins has.
Finder _key(String k) => find.byKey(ValueKey(k));

const _phone = Size(412, 892), _wide = Size(1000, 760);

void main() {
  late Directory dir;
  late AppState state;
  var made = 0;
  final oldInstalled = InstalledPlugins.instance, oldMarket = MarketState.instance, oldRegistry = PluginRegistry.instance, oldInbox = Inbox.instance;

  setUp(() {
    ListPhone(const []).install();
    dir = Directory.systemTemp.createTempSync('plugin-pages-');
    PluginRegistry.instance = PluginRegistry(shippedPlugins);
    MarketState.instance = marketOver(FakeRelay(), Directory('${dir.path}/market'));
    state = AppState();
  });
  tearDown(() {
    InstalledPlugins.instance = oldInstalled;
    MarketState.instance = oldMarket;
    PluginRegistry.instance = oldRegistry;
    Inbox.instance = oldInbox;
    SettingsSources.remove(inboxSettingsSections);
    Words.instance.setForTest('en', const {});
    dir.deleteSync(recursive: true);
  });

  AppShellState shell() => AppShellState.live!;

  Future<InstalledPlugins> ready() async => InstalledPlugins.instance = await installedFor(state, Directory('${dir.path}/plugins-${made++}'));

  Future<void> frame(WidgetTester tester, {Size size = _phone, bool dark = false, TextDirection? direction}) async {
    await SpaceHarness.load(tester);
    state
      ..set(NavStyle.pref, NavStyle.rail.name)
      ..setTheme(dark ? 'dark' : 'light');
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), state, size: size, direction: direction, platform: size == _wide ? 'desktop' : 'mobile');
  }

  testWidgets('Presence tracks plugin choices without phone reads and starts them on navigation', (tester) async {
    final phone = ListPhone(const [])..install();
    final page = ValueNotifier<String>('presence');
    addTearDown(page.dispose);
    await pumpScreen(tester, await loadSheet(tester), ValueListenableBuilder<String>(
      valueListenable: page,
      builder: (_, id, _) => SettingsSectionScreen(id),
    ), state, direction: TextDirection.rtl);
    final music = _key('settings-part-plugin-musicactivity');
    expect(music, findsOneWidget);
    expect(_key('settings-part-plugin-gameactivity'), findsOneWidget);
    expect(find.descendant(of: music, matching: find.text('Off')), findsOneWidget);
    state.set('plugin_musicactivity', 'on');
    await settle(tester);
    expect(find.descendant(of: music, matching: find.text('Off')), findsNothing);
    expect(phone.archiveCounts, 0);

    page.value = 'conversations';
    await settle(tester);
    expect(_key('settings-part-archived'), findsOneWidget);
    expect(phone.archiveCounts, 1);
    page.value = 'presence';
    await settle(tester);
    expect(music, findsOneWidget);
    expect(phone.archiveCounts, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('opening the settings index while Presence is open starts the shared phone reads once', (tester) async {
    final phone = ListPhone(const [])..install();
    final presence = SettingsModel.take(state, readPhone: false);
    addTearDown(presence.give);
    expect(presence.waiting('status'), isFalse);
    final index = SettingsModel.take(state);
    addTearDown(index.give);
    expect(index, same(presence));
    expect(index.waiting('status'), isTrue);
    final another = SettingsModel.take(state);
    addTearDown(another.give);
    await settle(tester);
    expect(presence.status, isNotNull);
    expect(phone.archiveCounts, 1);
  });

  Future<void> openSettings(WidgetTester tester) async {
    await tester.tap(_key('rail-settings'));
    await settle(tester);
  }

  /// The rows of Settings' list, as they are in it, and the heading's place among them.
  List<String> listed(WidgetTester tester) => [
        for (final e in find.descendant(of: find.byType(SettingsScreen), matching: find.byType(SettingsSectionRow), skipOffstage: false).evaluate()) (e.widget as SettingsSectionRow).label,
      ];

  Finder row(String label) => find.descendant(of: find.byType(SettingsScreen), matching: find.byWidgetPredicate((w) => w is SettingsSectionRow && w.label == label), skipOffstage: false);

  test('a plugin with nothing to set, or whose settings are Settings\' own, has no page; the others are under Plugins, by name', () {
    final model = SettingsModel(state);
    addTearDown(model.dispose);
    for (final id in ['spotify', 'wallet', 'notion', 'netbluesky']) {
      final p = PluginRegistry.instance.plugins.where((p) => p.id == id).firstOrNull;
      if (p == null) continue;
      expect(hasPluginPage(p, PluginRegistry.instance), isFalse, reason: id);
    }
    for (final id in ['codes', 'spam', 'kinds', 'translate', 'cleaner', 'actions', 'strangers', 'performance', 'recordcall', 'netdiscord', 'netslack']) {
      final p = PluginRegistry.instance.plugins.firstWhere((p) => p.id == id);
      expect(hasPluginPage(p, PluginRegistry.instance), isTrue, reason: id);
    }
    final pages = [for (final s in settingsSections) if (s.group == pluginPagesGroup) s];
    final all = [for (final s in settingsSections) s.id];
    expect(all.sublist(all.length - pages.length), [for (final s in pages) s.id], reason: 'last of all');
    final names = [for (final s in pages) s.label];
    expect(names, [...names]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())));
    final homes = {for (final p in settingsSections) p.id: p.inside};
    expect(homes['plugin-codes'], 'conversations');
    expect(homes['plugin-cleaner'], 'storage');
    expect(homes['plugin-spam'], 'security');
    expect(homes['plugin-performance'], 'developer');
    expect(homes['plugin-recordcall'], 'voice');
    expect(homes['plugin-musicactivity'], 'presence');
    expect(pages.map((e) => e.id), isNot(contains('plugin-spam')));
    expect(settingsGroupLabel(pluginPagesGroup), 'Plugins');
  });

  test('direct plugin links follow switches, fresh summaries, developer mode and removal', () {
    final model = SettingsModel(state);
    addTearDown(model.dispose);
    final registry = PluginRegistry.instance;
    final quiet = registry.plugins.firstWhere((p) => p.id == 'quiet');
    SettingsSection? link(String id) {
      final direct = pluginSettingsPage(id, model);
      final listed = settingsNamed(pluginPages(), 'plugin-$id', model);
      expect(direct?.id, listed?.id);
      expect(direct?.group, listed?.group);
      expect(direct?.summary?.call(model), listed?.summary?.call(model));
      return direct;
    }

    state.set(PluginRegistry.switchKey(quiet), 'on');
    state.set('plugin_quiet_hours', 'on');
    expect(link('quiet')!.summary!(model), contains('Strangers quiet at night'));
    state.set('plugin_quiet_everyone', 'on');
    expect(link('quiet')!.summary!(model), contains('Quiet 10 PM–7 AM'));
    state.set(PluginRegistry.switchKey(quiet), 'off');
    expect(link('quiet')!.summary!(model), 'Off');
    expect(link('performance'), isNull);
    state.setFlag('dev_mode', true);
    expect(link('performance')?.id, 'plugin-performance');
    state.setFlag('dev_mode', false);
    expect(link('performance'), isNull);
    // Built-ins cannot be uninstalled. A registry for a different build
    // may omit the plugin altogether, and a previously drawn link must go.
    expect(registry.uninstall('quiet'), isFalse);
    expect(link('quiet'), isNotNull);
    PluginRegistry.instance = PluginRegistry(registry.plugins.where((p) => p.id != 'quiet'));
    addTearDown(PluginRegistry.instance.dispose);
    expect(link('quiet'), isNull);
  });

  test('reopening Settings uses the current plugin order and fresh page callbacks', () {
    final registry = PluginRegistry.instance;
    final first = pluginPages(registry);
    final again = pluginPages(registry);
    expect(again.map((s) => (s.id, s.group)), first.map((s) => (s.id, s.group)));
    expect(again.first.page, isNot(same(first.first.page)));
    final fewer = PluginRegistry(registry.plugins.where((p) => p.id == 'cleaner' || p.id == 'codes'));
    addTearDown(fewer.dispose);
    final subset = pluginPages(fewer);
    expect(subset.map((s) => s.id), unorderedEquals(['plugin-codes', 'plugin-cleaner']));
    expect(pluginPages(registry).map((s) => s.id), first.map((s) => s.id));
  });

  testWidgets('Graphite desktop destinations', (tester) async {
    await ready();
    await tester.runAsync(loadWorldOverview);
    await frame(tester, size: _wide, dark: true);
    await tester.runAsync(() => precacheImage(const ResizeImage(AssetImage('assets/art/profile-panorama.webp'), width: 1200),
        tester.element(find.byType(AppShell))));
    await openSettings(tester);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockStreamHandler(const EventChannel('FlutterWebRTC.Event'), MockStreamHandler.inline(onListen: (_, _) {}));
    for (final id in ['you', 'conversations', 'alerts', 'voice', 'look', 'security', 'devices', 'network', 'about-app']) {
      shell().settings(id);
      await settle(tester);
      expect(_key('settings-nav-$id'), findsOneWidget);
      if (id == 'network') {
        expect(_key('world-overview-tiles'), findsOneWidget);
        expect(tester.getSize(_key('routes-relay-map')).width, greaterThan(500));
        expect(tester.getTopLeft(find.text('DIAGNOSTICS')).dy, tester.getTopLeft(find.text('SERVICES')).dy);
      }
      if (id == 'you') {
        expect(_key('settings-profile-edit'), findsOneWidget);
        expect(tester.getTopLeft(_key('settings-part-wallet')).dy, tester.getTopLeft(_key('settings-part-friends-joining')).dy);
      }
      if (autoUpdateGoldenFiles) await expectLater(find.byType(AppShell), matchesGoldenFile('../build/settings-$id.png'));
      if (id == 'network') {
        await tester.tap(_key('world-map-nearer'));
        await settle(tester);
        expect(_key('world-map-whole'), findsOneWidget);
        await tester.tap(_key('world-map-whole'));
        await settle(tester);
        expect(_key('world-map-whole'), findsNothing);
      }
    }
  });

  testWidgets('Graphite opens the shared profile editor and switches between its sections', (tester) async {
    await ready();
    await frame(tester, size: _wide, dark: true);
    await openSettings(tester);
    await tester.tap(_key('settings-profile-edit'));
    await settle(tester);
    final editor = _key('profile-modal');
    expect(editor, findsOneWidget);
    for (final tab in ['Appearance', 'Identity', 'Profile']) {
      await tester.tap(find.descendant(of: editor, matching: find.text(tab)).last);
      await settle(tester);
      expect(_key('profile-picture'), findsOneWidget);
      if (autoUpdateGoldenFiles) await expectLater(editor, matchesGoldenFile('../build/settings-edit-$tab.png'));
    }
    await tester.tap(_key('profile-close'));
    await settle(tester);
    expect(editor, findsNothing);
  });

  testWidgets('Storage uses the same icon sizing and label alignment as Privacy & security', (tester) async {
    await ready();
    await frame(tester, size: _wide, dark: true);
    await openSettings(tester);
    expect(tester.widget<SettingsSectionRow>(row('Storage')).accent, isNotNull);
    double labelStart(String label) => tester.getTopLeft(find.descendant(of: row(label), matching: find.text(label))).dx;
    expect(labelStart('Storage'), labelStart('Privacy & security'));
  });

  testWidgets('a pointer\'s ground is each row\'s own box, moves nothing and leaves the chosen row chosen, in every motion mode', (tester) async {
    await ready();
    await frame(tester, size: _wide, dark: true);
    await openSettings(tester);
    await tester.tap(row('Appearance'));
    await settle(tester);
    Finder surface(String label) => find.descendant(of: row(label), matching: find.byType(TravelMark));
    final voice = tester.getRect(surface('Voice & video'));
    final selected = tester.getRect(surface('Appearance'));
    expect(selected.top - voice.bottom, 4);
    // The chosen one's ground is the mark that goes from row to row: solid, on one row alone, wherever it rests.
    TravelMark mark(String label) => tester.widget(find.descendant(of: row(label), matching: find.byType(TravelMark)));
    expect(mark('Appearance').on, isTrue);
    expect(mark('Appearance').color.a, 1);
    expect(mark('Voice & video').on, isFalse);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(voice.centerLeft + const Offset(12, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(hoverGround(row('Voice & video')), voice);
    expect(hoverGround(row('Appearance')), isNull);
    expect(tester.getRect(surface('Voice & video')), voice);
    expect(tester.getRect(surface('Appearance')), selected);
    expect(mark('Voice & video').on, isFalse);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(AppShell), matchesGoldenFile('../build/settings-hover.png'));
    await mouse.moveTo(Offset.zero);
    await settle(tester);
    expect(hoverGround(row('Voice & video')), isNull);
    state.set('interface_motion', 'off');
    await settle(tester);
    await mouse.moveTo(voice.center);
    await tester.pump();
    expect(hoverGround(row('Voice & video')), voice, reason: 'at once, where nothing moves');
    await mouse.removePointer();
    await tester.tap(row('Notifications & sounds'));
    await settle(tester);
    final sample = _key('settings-notification-preview');
    expect(find.descendant(of: sample, matching: find.text('The desktop version is ready.')), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(SectionPage), matching: find.byType(GlacierSwitch)).first);
    await settle(tester);
    expect(find.descendant(of: sample, matching: find.text('New message')), findsOneWidget);
  });

  for (final size in [_phone, _wide]) {
    final wide = size == _wide;
    testWidgets('${wide ? 'beside its page' : 'on a phone'}: the safety folder opens Spam without a marketplace installation', (tester) async {
      await ready();
      await frame(tester, size: size);
      await openSettings(tester);
      expect(listed(tester), containsAll(['Profile & account', 'Presence', 'Messages', 'Storage']));
      expect(listed(tester), isNot(contains('Spam filter')));
      shell().settings('security');
      await settle(tester);
      final spam = _key('settings-part-plugin-spam');
      await tester.ensureVisible(spam);
      await settle(tester);
      await tester.tap(spam);
      await settle(tester);
      await settle(tester);
      expect(_key('plugin-page-switch-spam'), findsOneWidget);
      expect(find.text('Relaxed'), findsOneWidget);
      expect(find.byType(MarketplaceScreen), findsNothing, reason: 'not through the Plugins page');
      if (wide) {
        expect(find.byType(MarketplaceScreen), findsNothing);
        expect(_key('plugin-strictness'), findsOneWidget);
        await tester.tap(find.text('Relaxed'));
        await settle(tester);
        expect(find.textContaining('Three signs before a text is spam'), findsOneWidget);
      }
    });

    testWidgets('${wide ? 'beside its page' : 'on a phone'}: a disabled core feature remains reachable', (tester) async {
      await ready();
      await frame(tester, size: size);
      shell().settings('plugin-codes');
      await settle(tester);
      await settle(tester);
      expect(_key('plugin-page-switch-codes'), findsOneWidget);
      await tester.tap(find.descendant(of: _key('plugin-page-switch-codes'), matching: find.byType(GlacierSwitch)));
      await settle(tester);
      await settle(tester);
      expect(state.choice('plugin_codes', ''), 'off');
      expect(_key('plugin-page-switch-codes'), findsOneWidget);
      shell().settings('plugin-codes');
      await settle(tester);
      expect(shell().settingsSection.value, 'plugin-codes');
      expect(find.byType(MarketplaceScreen), findsNothing);
    });
  }

  testWidgets('with nothing on that has anything to set, there is no group and no heading', (tester) async {
    await ready();
    for (final p in PluginRegistry.instance.plugins) {
      if (p.id.startsWith('net')) continue;
      state.set(PluginRegistry.switchKey(p), 'off');
    }
    await frame(tester, size: _wide);
    await openSettings(tester);
    expect(find.byKey(const ValueKey('settings-plugins-heading'), skipOffstage: false), findsNothing);
    expect([for (final s in settingsSections) if (s.group == pluginPagesGroup && settingsHere(s, SettingsModel(state))) s], isEmpty);
  });

  testWidgets('a plugin from the Marketplace has its page too, and Settings\' search finds it and what is on it', (tester) async {
    await addStore(await ready(), billsPack());
    await frame(tester, size: _wide);
    await openSettings(tester);
    expect(row('Bills'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).first, 'more words for bills');
    await settle(tester);
    final hits = [for (final e in find.descendant(of: find.byType(SettingsScreen), matching: find.byType(SettingsSectionRow)).evaluate()) ((e.widget as SettingsSectionRow).label, (e.widget as SettingsSectionRow).summary)];
    expect(hits, contains(('More words for bills', 'Bills')));
    await tester.tap(row('More words for bills'));
    await settle(tester);
    await settle(tester);
    expect(shell().settingsSection.value, 'plugin-xbills');
  });

  testWidgets('Discord\'s page is its sign-in and account, its mark on its row, and is found once by a search', (tester) async {
    final helper = FakeHelper()..linked = true;
    final discord = AccountHelper(discordService, link: () async => helper.lines, folder: '${dir.path}/discord');
    Inbox.instance = Inbox.of([discord]);
    discord.listStore = state;
    state.set('inbox_on_discord', 'on');
    await tester.runAsync(() async {
      await discord.start(state);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    addInboxSettings();
    await ready();
    await frame(tester, size: _wide);
    await openSettings(tester);
    expect(row('Discord'), findsOneWidget);
    expect(find.descendant(of: row('Discord'), matching: find.byType(NetworkMark)), findsOneWidget, reason: 'Discord\'s own mark');
    await tester.enterText(find.byType(EditableText).first, 'discord');
    await settle(tester);
    expect(find.descendant(of: find.byType(SettingsScreen), matching: find.byWidgetPredicate((w) => w is SettingsSectionRow && w.label == 'Discord' && w.summary != 'Plugins'.t)), findsOneWidget, reason: 'its page, not Connections\' page for it as well; and Plugins › Discord, its switch there, as every plugin has');
    await tester.enterText(find.byType(EditableText).first, '');
    await settle(tester);
    shell().settings('plugin-netdiscord');
    await settle(tester);
    await settle(tester);
    expect(_key('plugin-page-switch-netdiscord'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget, reason: 'signed in to here, not a row leading to another page');
    discord.dispose();
  });

  testWidgets('drawn right to left, the heading and its rows start at the right', (tester) async {
    await ready();
    state.setFlag('plugin_humancheck', true);
    Words.instance.setForTest('ar', const {});
    await frame(tester, size: _wide, direction: TextDirection.rtl);
    await openSettings(tester);
    final heading = find.descendant(of: find.byKey(const ValueKey('settings-plugins-heading'), skipOffstage: false), matching: find.byType(Text));
    final list = tester.getRect(find.byType(SettingsScreen));
    expect(tester.getRect(heading).right, greaterThan(list.center.dx));
    expect(Directionality.of(tester.element(heading)), TextDirection.rtl, reason: 'its word at the start, which is the right');
    expect(tester.getRect(row('Human check')).right, closeTo(tester.getRect(heading).right, 40));
  });

  // The pictures: the list's foot, wide and on a phone, light and dark, in build/settings.
  for (final dark in [false, true]) {
    for (final size in [_phone, _wide]) {
      testWidgets('picture: the Plugins group, ${size == _wide ? 'wide' : 'phone'}, ${dark ? 'dark' : 'light'}', (tester) async {
        await ready();
    state.setFlag('plugin_humancheck', true);
        await frame(tester, size: size, dark: dark);
        await openSettings(tester);
        await tester.ensureVisible(find.byKey(const ValueKey('settings-plugins-heading'), skipOffstage: false));
        await settle(tester);
        if (size == _wide) {
          await tester.tap(row('Human check'));
          await settle(tester);
          await settle(tester);
        }
        await tester.drag(find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first, const Offset(0, -2000));
        await settle(tester);
        if (autoUpdateGoldenFiles) await expectLater(find.byType(AppShell), matchesGoldenFile('../build/settings/plugin-pages-${size == _wide ? 'wide' : 'phone'}-${dark ? 'dark' : 'light'}.png'));
      });
    }
  }
}
