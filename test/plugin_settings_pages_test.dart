import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart' show EventChannel;
import 'package:ghost_messaging/ui/settings_hover.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/l10n/words.dart' show Words, Translated;
import 'package:ghost_messaging/market/market_state.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/settings.dart';
import 'package:ghost_messaging/ui/inbox_ui.dart' show addInboxSettings, inboxSettingsSections;
import 'package:ghost_messaging/ui/me.dart' show NetworkMark;
import 'package:ghost_messaging/ui/market/marketplace_screen.dart';
import 'package:ghost_messaging/ui/nav_style.dart';
import 'package:ghost_messaging/ui/settings.dart';
import 'package:ghost_messaging/ui/settings_panes.dart';
import 'package:ghost_messaging/ui/shell.dart';
import 'package:ghost_messaging/ui/world_tiles.dart' show loadWorldOverview;
import 'package:glacier/glacier.dart' show GlacierSwitch;

import 'inbox_account_helper_test.dart' show FakeHelper;
import 'support/list_harness.dart';
import 'support/market_fakes.dart';
import 'support/space_call_harness.dart';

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
    for (final id in ['spotify', 'wallet', 'cleaner', 'actions', 'strangers', 'performance', 'notion', 'recordcall', 'netbluesky']) {
      final p = PluginRegistry.instance.plugins.where((p) => p.id == id).firstOrNull;
      if (p == null) continue;
      expect(hasPluginPage(p, PluginRegistry.instance), isFalse, reason: id);
    }
    for (final id in ['codes', 'spam', 'kinds', 'translate', 'netdiscord', 'netslack']) {
      final p = PluginRegistry.instance.plugins.firstWhere((p) => p.id == id);
      expect(hasPluginPage(p, PluginRegistry.instance), isTrue, reason: id);
    }
    final pages = [for (final s in settingsSections) if (s.group == pluginPagesGroup) s];
    final all = [for (final s in settingsSections) s.id];
    expect(all.sublist(all.length - pages.length), [for (final s in pages) s.id], reason: 'last of all');
    final names = [for (final s in pages) s.label];
    expect(names, [...names]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())));
    expect(pages.where((s) => s.when!(model)).map((s) => s.id), containsAll(['plugin-codes', 'plugin-spam', 'plugin-kinds']), reason: 'on as the app ships');
    expect(settingsGroupLabel(pluginPagesGroup), 'Plugins');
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

  testWidgets('Graphite applies hover immediately and keeps selection solid in every motion mode', (tester) async {
    await ready();
    await frame(tester, size: _wide, dark: true);
    await openSettings(tester);
    await tester.tap(row('Appearance'));
    await settle(tester);
    Finder surface(String label) => find.descendant(of: row(label), matching: find.byType(SettingsHover));
    final voice = tester.getRect(surface('Voice & video'));
    final selected = tester.getRect(surface('Appearance'));
    expect(selected.top - voice.bottom, 4);
    expect(tester.widget<SettingsHover>(surface('Appearance')).active, isTrue);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(voice.centerLeft + const Offset(12, 0));
    await tester.pump();
    Color fill(String label) => tester.widget<ColoredBox>(find.descendant(of: surface(label), matching: find.byType(ColoredBox)).first).color;
    expect(fill('Voice & video').toARGB32(), 0xff212123);
    expect(fill('Appearance'), isNot(fill('Voice & video')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getRect(surface('Voice & video')), voice);
    expect(tester.getRect(surface('Appearance')), selected);
    expect(tester.widget<SettingsHover>(surface('Voice & video')).active, isFalse);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(AppShell), matchesGoldenFile('../build/settings-hover.png'));
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(fill('Voice & video'), const Color(0x00000000));
    state.set('interface_motion', 'off');
    await settle(tester);
    await mouse.moveTo(voice.center);
    await tester.pump();
    expect(fill('Voice & video').toARGB32(), 0xff212123);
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
    testWidgets('${wide ? 'beside its page' : 'on a phone'}: the group heads its rows at the list\'s foot, and a row opens the plugin\'s page in Settings', (tester) async {
      await ready();
      await frame(tester, size: size);
      await openSettings(tester);
      expect(_key('settings-plugins'), findsOneWidget);
      expect(listed(tester).take(9), ['Profile & account', 'Messages', 'Notifications & sounds', 'Voice & video', 'Appearance', 'Privacy & security', 'Devices & chat apps', 'Routes & VPN', 'General']);
      expect(listed(tester).skip(9).toList(), ['Codes', 'Kinds of text', 'Link previews', 'Show all']);
      final more = _key('settings-plugins-expand');
      await tester.ensureVisible(more);
      await settle(tester);
      await tester.tap(more);
      await settle(tester);
      final rows = listed(tester);
      final heading = tester.getTopLeft(find.byKey(const ValueKey('settings-plugins-heading'), skipOffstage: false)).dy;
      final under = [for (final l in rows) if (tester.getTopLeft(row(l)).dy > heading) l];
      expect(under, containsAllInOrder(['Codes', 'Kinds of text', 'Link previews', 'Quiet hours', 'Replies', 'Spam filter']));
      expect(under, isNot(contains('Cleaner')), reason: 'nothing to set');
      expect(rows.last, under.last, reason: 'the group is the list\'s last');
      expect(rows.first, 'Profile & account');
      if (wide) expect(shell().settingsSection.value, 'you', reason: 'Settings still opens at Me');
      await tester.ensureVisible(row('Spam filter'));
      await settle(tester);
      await tester.tap(row('Spam filter'));
      await settle(tester);
      await settle(tester);
      expect(shell().settingsSection.value, 'plugin-spam');
      expect(state.flag('settings_all_plugins', fallback: false), isFalse);
      if (wide) {
        expect(listed(tester), isNot(contains('Quiet hours')));
        expect(listed(tester), contains('Spam filter'));
      }
      expect(_key('plugin-page-switch-spam'), findsOneWidget);
      expect(find.text('Relaxed'), findsOneWidget);
      expect(find.byType(MarketplaceScreen), findsNothing, reason: 'not through the Plugins page');
      if (wide) {
        expect(tester.widget<SettingsSectionRow>(row('Spam filter')).selected, isTrue);
        expect(_key('plugin-strictness'), findsOneWidget);
        await tester.tap(find.text('Relaxed'));
        await settle(tester);
        expect(find.textContaining('Three signs before a text is spam'), findsOneWidget);
      }
    });

    testWidgets('${wide ? 'beside its page' : 'on a phone'}: switched off from its page, the page goes to somewhere it can be added again', (tester) async {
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
      if (wide) {
        // Plugins beside the list, where it can be added again.
        expect(shell().settingsSection.value, 'plugins');
        expect(find.byType(MarketplaceScreen), findsOneWidget);
      } else {
        expect(shell().settingsSection.value, isNull);
        expect(find.byType(SettingsScreen), findsOneWidget);
      }
      expect(row('Codes'), findsNothing);
      // A link to it, off, is the plugin in Discover, with Add.
      shell().settings('plugin-codes');
      await settle(tester);
      await settle(tester);
      expect(shell().settingsSection.value, 'plugins');
      expect(_key('plugins-detail-codes'), findsOneWidget);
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
    final discord = AccountHelper(discordService, link: () async => helper, folder: '${dir.path}/discord');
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
    Words.instance.setForTest('ar', const {});
    await frame(tester, size: _wide, direction: TextDirection.rtl);
    await openSettings(tester);
    final heading = find.descendant(of: find.byKey(const ValueKey('settings-plugins-heading'), skipOffstage: false), matching: find.byType(Text));
    final list = tester.getRect(find.byType(SettingsScreen));
    expect(tester.getRect(heading).right, greaterThan(list.center.dx));
    expect(Directionality.of(tester.element(heading)), TextDirection.rtl, reason: 'its word at the start, which is the right');
    expect(tester.getRect(row('Codes')).right, closeTo(tester.getRect(heading).right, 40));
  });

  // The pictures: the list's foot, wide and on a phone, light and dark, in build/settings.
  for (final dark in [false, true]) {
    for (final size in [_phone, _wide]) {
      testWidgets('picture: the Plugins group, ${size == _wide ? 'wide' : 'phone'}, ${dark ? 'dark' : 'light'}', (tester) async {
        await ready();
        await frame(tester, size: size, dark: dark);
        await openSettings(tester);
        await tester.ensureVisible(find.byKey(const ValueKey('settings-plugins-heading'), skipOffstage: false));
        await settle(tester);
        if (size == _wide) {
          await tester.tap(row('Kinds of text'));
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
