import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show SettingRow;
import 'package:ghost_messaging/plugins/codes.dart';
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/plugins/networks.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/quiet.dart';
import 'package:ghost_messaging/plugins/record_call.dart';
import 'package:ghost_messaging/plugins/scribe.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/settings.dart';
import 'package:ghost_messaging/plugins/spam.dart';
import 'package:ghost_messaging/plugins/translate.dart';
import 'package:ghost_messaging/ui/people/me.dart' show NetworkMark;
import 'package:ghost_messaging/ui/plugins_page/plugin_cards.dart';
import 'package:ghost_messaging/ui/plugins_page/plugin_detail.dart';
import 'package:ghost_messaging/ui/plugins_page/spotlight.dart';
import 'package:ghost_messaging/ui/chat/translated_card.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/hover.dart';
import '../../support/list_harness.dart';

/// The Plugins page (lib/ui/plugins_page/): its shelves, its search and chips, Add on a card, a
/// plugin's page with Remove, and that page beside the shelves with room. Four of the shipped plugins, Link previews
/// and Quiet hours switched off, so there is something on both shelves.
const _plugins = <GhostPlugin>[CodesPlugin(), SpamPlugin(), EmbedsPlugin(), QuietPlugin()];

Finder _key(String key) => find.byKey(ValueKey(key));

class _NewQuiet extends QuietPlugin {
  const _NewQuiet(this.tagline);
  @override
  String get id => 'xquiet';
  @override
  final String tagline;
}

class _LinkedTelegram extends FakeNetwork {
  _LinkedTelegram(this.state) : super('telegram', 'Telegram', const [], const {});
  int signOuts = 0;

  @override
  InboxState state;
  @override
  Future<void> signOut() async {
    signOuts++;
    state = InboxState.signedOut;
  }
}

void main() {
  late PluginRegistry registry;
  late ListPhone phone;
  late AppState state;

  setUp(() {
    registry = PluginRegistry(_plugins);
    phone = ListPhone(const [])..install();
    state = AppState()
      ..setFlag('plugin_embeds', false)
      ..setFlag('plugin_quiet', false);
  });

  Future<void> page(WidgetTester tester, {Size size = const Size(412, 892), String? open}) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, pluginsScreen(registry, open), state, size: size);
  }

  testWidgets('the shelves: the band\'s count, the featured plugins, then those added and those to discover', (tester) async {
    await page(tester);
    expect(find.text('4 plugins · 2 added'), findsOneWidget);
    // Codes and the Spam filter are featured (Translate is too, where the app has it).
    expect(find.byType(FeaturedPluginCard), findsNWidgets(2));
    expect(_key('plugins-shelf-added'), findsOneWidget);
    expect(_key('plugins-shelf-discover'), findsOneWidget);
    final added = find.descendant(of: _key('plugins-shelf-added'), matching: find.byType(PluginCard));
    expect([for (final e in added.evaluate()) (e.widget as PluginCard).plugin.id], ['codes', 'spam']);
    final discover = find.descendant(of: _key('plugins-shelf-discover'), matching: find.byType(PluginCard));
    expect([for (final e in discover.evaluate()) (e.widget as PluginCard).plugin.id], ['embeds', 'quiet']);
  });

  testWidgets('a replacement with the same shelf inputs supplies the current card and switch', (tester) async {
    const original = _NewQuiet('The original tagline');
    registry = PluginRegistry([const CodesPlugin(), original]);
    state.setFlag(PluginRegistry.switchKey(original), false);
    await page(tester, size: const Size(412, 2400));
    PluginCard card() => tester.widgetList<PluginCard>(find.byType(PluginCard)).singleWhere((c) => c.plugin.id == 'xquiet');
    expect(card().plugin, same(original));
    const replacement = _NewQuiet('A replacement with the same shelf and id');
    expect(registry.replace(replacement), isNull);
    await settle(tester);
    expect(card().plugin, same(replacement));
    expect(find.text(replacement.tagline), findsOneWidget);
    expect(card().added, isFalse);
    await tester.tap(_key('plugins-add-xquiet'));
    await settle(tester);
    expect(card().added, isTrue);
    expect(card().plugin, same(replacement));
    expect(find.descendant(of: _key('plugins-shelf-added'), matching: _key('plugins-card-xquiet')), findsOneWidget);
    expect(registry.uninstall('xquiet'), isTrue);
    await settle(tester);
    expect(_key('plugins-card-xquiet'), findsNothing);
  });

  for (final status in [InboxState.ready, InboxState.signingIn]) {
    testWidgets('removing Telegram waits for confirmation before signing out ($status)', (tester) async {
      final telegram = _LinkedTelegram(status)..listStore = state;
      final before = Inbox.instance;
      Inbox.instance = Inbox.of([telegram]);
      addTearDown(() {
        Inbox.instance = before;
        telegram.dispose();
      });
      registry = PluginRegistry([..._plugins, ...networkPlugins]);
      await page(tester, size: const Size(1080, 1500), open: 'nettelegram');
      final remove = _key('plugins-remove-nettelegram');
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await settle(tester);
      expect(find.text('Turn off Telegram?'), findsOneWidget);
      expect(telegram.signOuts, 0);
      expect(telegram.state, status);
      await tester.tap(find.text('Turn off and sign out'));
      await settle(tester);
      expect(telegram.signOuts, 1);
      expect(telegram.enabled, isFalse);
      expect(state.choice(Inbox.offByHandKey('telegram'), ''), 'hand');
    });
  }

  testWidgets('hover on a featured plugin highlights it without opening or adding it', (tester) async {
    var opened = 0, added = 0;
    final card = PluginCard(plugin: const CodesPlugin(), added: false, onOpen: () => opened++, onAdd: () => added++);
    await pumpScreen(tester, await loadSheet(tester), Center(child: PluginSpotlight(cards: [card])), state);
    final surface = _key('plugins-card-codes');
    final box = tester.getRect(surface);
    expect(hoverGround(surface), isNull);
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getTopLeft(surface) + const Offset(15, 15));
    await settle(tester);
    expect(hoverGround(surface), box, reason: 'the card\'s own shape, which has not moved');
    expect(tester.getRect(surface), box);
    expect((opened, added), (0, 0));
    await mouse.removePointer();
    await settle(tester);
    expect(hoverGround(surface), isNull);
  });

  testWidgets('the networks are plugins on a Networks shelf, each with its mark and its connection once added', (tester) async {
    registry = PluginRegistry([..._plugins, ...networkPlugins]);
    await page(tester, size: const Size(412, 3200));
    final cards = [for (final e in find.byType(PluginCard).evaluate()) (e.widget as PluginCard).plugin.id];
    for (final p in networkPlugins) {
      expect(cards, contains(p.id), reason: p.name);
    }
    expect(find.byType(NetworkMark), findsWidgets, reason: 'a network\'s own mark on its tile');
    await tester.runAsync(() async {
      final image = await captureImage(find.byType(WidgetsApp).evaluate().single);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      File('build/themes/networks/shelf.png')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
    await tester.ensureVisible(_key('plugins-chip-networks'));
    await settle(tester);
    await tester.tap(_key('plugins-chip-networks'));
    await settle(tester);
    final shown = [for (final e in find.byType(PluginCard).evaluate()) (e.widget as PluginCard).plugin.id];
    expect(shown, [for (final p in networkPlugins) p.id]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plugins meant for circles are shown apart from those for this device alone, under their own chip', (tester) async {
    registry = PluginRegistry([..._plugins, const RecordCallPlugin(), const ScribePlugin()]);
    state.setFlag('plugin_recordcall', true);
    await page(tester, size: const Size(412, 2400));
    List<String> on(String shelf) => [for (final e in find.descendant(of: _key(shelf), matching: find.byType(PluginCard)).evaluate()) (e.widget as PluginCard).plugin.id];
    expect(on('plugins-shelf-circles'), ['recordcall', 'scribe'], reason: 'added or not, a circle\'s plugin is in its own section');
    expect(on('plugins-shelf-added'), ['codes', 'spam']);
    expect(on('plugins-shelf-discover'), ['embeds', 'quiet']);
    await tester.tap(_key('plugins-chip-circles'));
    await settle(tester);
    expect(on('plugins-shelf-circles'), ['recordcall', 'scribe']);
    expect(_key('plugins-shelf-discover'), findsNothing);
  });

  testWidgets('Add on a card switches the plugin on, and its card moves to the added', (tester) async {
    await page(tester);
    final add = find.descendant(of: _key('plugins-shelf-discover'), matching: _key('plugins-add-embeds'));
    await tester.dragUntilVisible(add, _key('plugins-scroll'), const Offset(0, -240));
    await settle(tester);
    await tester.tap(add);
    await settle(tester);
    expect(state.flag(PluginRegistry.switchKey(const EmbedsPlugin())), isTrue);
    expect(phone.prefs['plugin_embeds'], 'on');
    expect(find.descendant(of: _key('plugins-shelf-added'), matching: _key('plugins-card-embeds')), findsOneWidget);
    expect(find.text('4 plugins · 3 added'), findsOneWidget);
  });

  testWidgets('search finds a plugin by its name, its line or what it adds, and says when nothing matches', (tester) async {
    await page(tester);
    await tester.enterText(find.byType(EditableText), 'preview');
    await settle(tester);
    expect(_key('plugins-shelf-found'), findsOneWidget);
    expect(find.byType(PluginCard), findsOneWidget);
    expect(_key('plugins-card-embeds'), findsOneWidget);
    expect(find.byType(FeaturedPluginCard), findsNothing, reason: 'the featured shelf is the page unsearched');

    // What it adds: Quiet hours' "Quiet hours from 10 PM to 7 AM".
    await tester.enterText(find.byType(EditableText), '10 pm');
    await settle(tester);
    expect([for (final e in find.byType(PluginCard).evaluate()) (e.widget as PluginCard).plugin.id], ['quiet']);

    await tester.enterText(find.byType(EditableText), 'zebra');
    await settle(tester);
    expect(find.byType(PluginCard), findsNothing);
    expect(find.text('Nothing called “zebra”.'), findsOneWidget);
    await tester.tap(find.text('Show every plugin'));
    await settle(tester);
    expect(find.byType(PluginCard), findsNWidgets(4));
  });

  testWidgets('a chip shows one shelf: Added, or the plugins of a kind', (tester) async {
    await page(tester);
    // Only the shelves that have a plugin have a chip.
    expect(_key('plugins-chip-safety'), findsOneWidget);
    expect(_key('plugins-chip-organise'), findsOneWidget);
    expect(_key('plugins-chip-messages'), findsOneWidget);
    expect(_key('plugins-chip-tools'), findsNothing);

    // On a phone the chips are a row that scrolls: the last is brought into view first, as a thumb would.
    await tester.ensureVisible(_key('plugins-chip-safety'));
    await settle(tester);
    await tester.tap(_key('plugins-chip-safety'));
    await settle(tester);
    expect([for (final e in find.byType(PluginCard).evaluate()) (e.widget as PluginCard).plugin.id], ['spam', 'quiet']);
    expect(find.byType(FeaturedPluginCard), findsNothing);

    await tester.ensureVisible(_key('plugins-chip-added'));
    await settle(tester);
    await tester.tap(_key('plugins-chip-added'));
    await settle(tester);
    expect([for (final e in find.byType(PluginCard).evaluate()) (e.widget as PluginCard).plugin.id], ['codes', 'spam']);

    await tester.ensureVisible(_key('plugins-chip-all'));
    await settle(tester);
    await tester.tap(_key('plugins-chip-all'));
    await settle(tester);
    expect(find.byType(PluginCard), findsNWidgets(4));
  });

  testWidgets('on a phone a plugin\'s page opens over the shelves, with Remove, and Add to have it back', (tester) async {
    await page(tester);
    final card = find.descendant(of: _key('plugins-shelf-added'), matching: _key('plugins-card-spam'));
    await tester.dragUntilVisible(card, _key('plugins-scroll'), const Offset(0, -240));
    await settle(tester);
    await tester.tap(card);
    await settle(tester);
    expect(find.byType(PluginDetailPage), findsOneWidget);
    expect(_key('plugins-detail-spam'), findsOneWidget);
    expect(find.text('What it reads and keeps'), findsOneWidget);
    // Added, its own settings are on its page: the Spam filter's strictness.
    expect(_key('plugins-detail-settings'), findsOneWidget);

    await tester.tap(_key('plugins-remove-spam'));
    await settle(tester);
    expect(state.flag(PluginRegistry.switchKey(const SpamPlugin())), isFalse);
    expect(_key('plugins-detail-settings'), findsNothing, reason: 'removed, its settings wait for it to be added again');

    await tester.tap(_key('plugins-add-spam'));
    await settle(tester);
    expect(state.flag(PluginRegistry.switchKey(const SpamPlugin())), isTrue);
    expect(_key('plugins-remove-spam'), findsOneWidget);
  });

  testWidgets('with room a plugin\'s page stands beside the shelves, its card ringed, and closes with its X', (tester) async {
    await page(tester, size: const Size(1180, 860));
    expect(_key('plugins-pane'), findsNothing);
    // The band's line is longer since the Marketplace (plugins from other developers too): the shelf starts lower.
    await tester.ensureVisible(find.descendant(of: _key('plugins-shelf-added'), matching: _key('plugins-card-codes')));
    await settle(tester);
    await tester.tap(find.descendant(of: _key('plugins-shelf-added'), matching: _key('plugins-card-codes')));
    await settle(tester);
    expect(_key('plugins-pane'), findsOneWidget);
    expect(find.byType(PluginDetailPage), findsNothing, reason: 'beside, not over');
    expect(find.descendant(of: _key('plugins-pane'), matching: _key('plugins-detail-codes')), findsOneWidget);
    expect(tester.widget<PluginCard>(find.descendant(of: _key('plugins-shelf-added'), matching: find.byType(PluginCard)).first).selected, isTrue);
    await tester.tap(_key('plugins-detail-close'));
    await settle(tester);
    expect(_key('plugins-pane'), findsNothing);
  });

  testWidgets('pressing the same plugin again on desktop closes its details without turning it off', (tester) async {
    await page(tester, size: const Size(1180, 860));
    final card = find.descendant(of: _key('plugins-shelf-added'), matching: _key('plugins-card-codes'));
    await tester.ensureVisible(card);
    await settle(tester);
    await tester.tap(card);
    await settle(tester);
    final plugin = find.ancestor(of: card, matching: find.byType(PluginCard));
    expect(tester.widget<PluginCard>(plugin).selected, isTrue);
    expect(_key('plugins-detail-codes'), findsOneWidget);
    await tester.ensureVisible(card);
    await settle(tester);
    await tester.tap(card);
    await settle(tester);
    expect(tester.widget<PluginCard>(plugin).selected, isFalse);
    expect(_key('plugins-pane'), findsNothing);
    expect(registry.isOn(const CodesPlugin(), AppStore(state)), isTrue);
  });

  testWidgets('a plugin open from the start is beside the shelves with room', (tester) async {
    await page(tester, size: const Size(1180, 860), open: 'quiet');
    expect(find.descendant(of: _key('plugins-pane'), matching: _key('plugins-detail-quiet')), findsOneWidget);
  });

  testWidgets('a plugin open from the start is over the shelves on a phone', (tester) async {
    await page(tester, open: 'quiet');
    expect(find.byType(PluginDetailPage), findsOneWidget);
    expect(_key('plugins-detail-quiet'), findsOneWidget);
  });

  test('Settings lists Plugins again, its page Plugins\' list of sections; each plugin that is on and has something to set has a page of its own, listed', () {
    // Matt, 2026-12-04: "remove shop and rename it to plugins and place it under settings", the Marketplace's ring gone.
    final section = pluginsSection(registry);
    expect(section.listed, isTrue);
    expect(section.label, 'Plugins');
    expect(section.group, 'plugins', reason: 'the group Settings\' list puts first (SettingsSources.around)');
    expect(section.entry, isNull, reason: 'a row like the others: the band is on its page');
    expect(section.screen, isNotNull, reason: 'its page is the Marketplace\'s list of sections, renamed');
    // Matt, 2026-12-12 (GMFB-174): "you shouldn't have to go through the plugins page to get to the settings for a plugin
    // like discord any more".
    final model = SettingsModel(state);
    addTearDown(model.dispose);
    final own = [for (final s in pluginPages(registry)) if (s.when!(model)) s];
    expect(own, isNotEmpty);
    expect(own.every((s) => s.listed && s.group == 'preferences' && s.screen == null), isTrue);
  });

  testWidgets('Settings\' search finds a plugin by name, and the seek it carries opens the plugin\'s page', (tester) async {
    final sheet = await loadSheet(tester);
    final model = SettingsModel(state);
    addTearDown(model.dispose);
    final section = pluginsSection(registry);
    await pumpScreen(tester, sheet, SectionPage(section: section, model: model), state);
    final context = tester.element(find.byType(SectionPage));
    final hits = searchSettings(context, model, [section, ...pluginPages(registry)], 'link previews');
    expect([for (final h in hits) h.section.id], contains('plugin-embeds'));
    // A hit carries the setting it found to the shelves ([SettingsSeek]), which open that plugin: in the app Discover
    // in Settings › Plugins (lib/ui/shell/shell.dart, test/market/marketplace_test.dart).
    await pumpScreen(tester, sheet, SettingsSeek(seek: 'Link previews', child: pluginsScreen(registry)), state);
    expect(find.byType(PluginDetailPage), findsOneWidget);
    expect(_key('plugins-detail-embeds'), findsOneWidget);
  });

  testWidgets('on a phone the chips scroll sideways in one row; with room they wrap', (tester) async {
    await page(tester);
    expect(find.descendant(of: _key('plugins-chips'), matching: find.byType(Wrap)), findsNothing);
    expect(tester.widget(_key('plugins-chips')), isA<SingleChildScrollView>());
    final ys = {for (final k in ['all', 'added', 'safety', 'organise', 'messages']) tester.getTopLeft(_key('plugins-chip-$k')).dy};
    expect(ys, hasLength(1), reason: '"Messages" was left alone on a second row');
    await page(tester, size: const Size(1180, 860));
    expect(tester.widget(_key('plugins-chips')), isA<Wrap>());
  });

  testWidgets('Translate\'s page shows a translated text as it looks: the translation and its inline control', (tester) async {
    registry = PluginRegistry([const TranslatePlugin(), ..._plugins]);
    await page(tester, open: 'translate');
    expect(_key('plugins-detail-translate'), findsOneWidget);
    expect(_key('plugins-detail-preview'), findsOneWidget);
    final preview = find.byType(TranslatePreview);
    expect(find.descendant(of: preview, matching: find.byType(TranslationMark)), findsOneWidget);
    expect(find.descendant(of: preview, matching: find.text('¿Sigues viniendo a la cena del sábado?')), findsNothing);
    expect(find.descendant(of: preview, matching: find.textContaining('Are you still coming to dinner on Saturday?')), findsOneWidget);
    // Featured, its pitch is whole: written for three lines, not the tagline cut off.
    expect(const TranslatePlugin().pitch.length, lessThan(80));
  });

  testWidgets('a plugin\'s page in Settings is its switch, then the very cards its page in Plugins has', (tester) async {
    registry = PluginRegistry([const TranslatePlugin(), ..._plugins]);
    final own = pluginPages(registry).firstWhere((s) => s.id == 'plugin-translate');
    state.setFlag(PluginRegistry.switchKey(const TranslatePlugin()), true);
    List<String> rows() => [for (final e in find.byType(SettingRow, skipOffstage: false).evaluate()) (e.widget as SettingRow).label];
    final sheet = await loadSheet(tester);
    final model = SettingsModel(state);
    addTearDown(model.dispose);
    await pumpScreen(tester, sheet, SectionPage(section: own, model: model), state, size: const Size(412, 4000));
    final here = rows();
    expect(_key('plugin-page-switch-translate'), findsOneWidget);
    expect(here.first, 'Translate', reason: 'its switch at the top');
    await page(tester, open: 'translate', size: const Size(412, 4000));
    expect(rows(), here.skip(1).toList());
    expect(here, contains('Translate texts as they come'));
    expect(find.textContaining('Set to: Into'), findsOneWidget, reason: 'what its settings come to, named as such');
  });
}
