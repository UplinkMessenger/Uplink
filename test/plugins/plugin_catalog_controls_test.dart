// The Plugins page as it is used: finding, adding and opening a plugin, choosing the circle for one that needs a
// circle, and trying a package from a link or a shared file.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/app_version.dart' show appVersion;
import 'package:ghost_messaging/appearance/custom_theme.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys, NetCrypto;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/plugins/codes.dart';
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/plugins/notion.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/pack/portable_ui.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/quiet.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/settings.dart';
import 'package:ghost_messaging/plugins/spam.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/market/dev_plugins.dart';
import 'package:ghost_messaging/ui/market/try_pack.dart';
import 'package:ghost_messaging/ui/workspace/workspace_tools.dart' show WorkspaceFormPage;
import 'package:ghost_messaging/vault/vault_screen.dart' show VaultScreen;
import 'package:ghost_messaging/ui/plugins_page/market_parts.dart';
import 'package:ghost_messaging/ui/plugins_page/plugin_cards.dart';
import 'package:ghost_messaging/ui/plugins_page/plugin_detail.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:glacier/glacier.dart' show TokenSheet;
import 'package:uplink_plugin_kit/sdk.dart' show starterBoard;

import 'package:ghost_messaging/ui/assistant/mcp_image_panel.dart';
import '../support/circle_records.dart';
import '../support/mcp_images.dart';
import '../support/list_harness.dart';
import '../support/market_fakes.dart' show approvalOf;
import '../support/plugin_modules.dart' show collectionModule, coreBytes;
import '../ui/workspace/workspace_capabilities_test.dart' show formPack;

class _Share implements SmsCalls, PhoneSide {
  _Share(this.path);
  final String path;
  final original = Sms.calls;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'cacheCopy') return path as T;
    return original.invokeMethod<T>(method, arguments);
  }
}

void main() {
  late AppState app;
  late PluginRegistry registry;
  late PluginPack pack;
  late Directory data;
  final previous = InstalledPlugins.instance;

  setUp(() {
    ListPhone(const []).install();
    data = Directory.systemTemp.createTempSync('plugin-controls');
    app = AppState()
      ..setFlag('plugin_embeds', false)
      ..setFlag('plugin_quiet', false);
    registry = PluginRegistry(const [CodesPlugin(), SpamPlugin(), EmbedsPlugin(), QuietPlugin(), NotionPlugin()]);
    InstalledPlugins.instance = InstalledPlugins(root: data, registry: registry, storeAllowed: false, devAllowed: true);
    pack = parsePackJson(starterBoard('stagecues'), appVersion: '0.14.4').pack!;
  });
  tearDown(() async {
    Circles.instance.signerOverride = null;
    await Circles.instance.clear();
    InstalledPlugins.instance = previous;
    data.deleteSync(recursive: true);
  });
  Finder key(String id) => find.byKey(ValueKey(id));
  Future<void> open(WidgetTester t, Widget w, {double width = 480, bool bevel = false}) async {
    final source = await loadSheet(t);
    final sheet = bevel
        ? TokenSheet.kept([...source.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules])
        : source;
    await pumpScreen(t, sheet, w, app, size: Size(width, 1650));
  }

  Future<void> tap(WidgetTester t, Finder f, {bool hold = false}) async {
    await t.ensureVisible(f);
    await t.pump();
    if (hold) {
      await t.longPress(f);
    } else {
      await t.tap(f);
    }
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  testWidgets('Dial-Up shelves support selecting a featured plugin and removing it from the card menu', (t) async {
    await open(t, pluginsScreen(registry), width: 1160, bevel: true);
    expect(key('plugins-band-count'), findsOneWidget);
    await tap(t, key('plugins-featured-codes'));
    expect(find.byType(PluginDetail), findsOneWidget);
    expect(key('plugins-detail-status'), findsOneWidget);
    await tap(t, key('plugins-card-codes').last, hold: true);
    await tap(t, find.text('Remove').last);
    expect(app.choice('plugin_codes', ''), 'off');
    await close(t);
  });

  testWidgets('Long-press offers Add on an absent plugin and Open on an installed plugin', (t) async {
    await open(t, pluginsScreen(registry));
    await tap(t, key('plugins-card-quiet'), hold: true);
    await tap(t, find.text('Add').last);
    expect(app.flag('plugin_quiet'), isTrue);
    await tap(t, key('plugins-card-quiet'), hold: true);
    await tap(t, find.text('Open').last);
    expect(t.widget<PluginDetail>(find.byType(PluginDetail)).plugin.id, 'quiet');
    await close(t);
  });

  testWidgets('Seeking a setting by its own label opens that plugin and reveals its row', (t) async {
    app.setFlag('plugin_quiet', true);
    const label = 'Quiet from 10 PM to 7 AM';
    await open(t, SettingsSeek(seek: label, child: pluginsScreen(registry)));
    expect(t.widget<PluginDetail>(find.byType(PluginDetail)).plugin.id, 'quiet');
    expect(find.text(label), findsOneWidget);
    await close(t);
  });

  testWidgets('A circle-only plugin explains missing permissions when no circles can be managed', (t) async {
    await open(t, pluginsScreen(registry));
    await tap(t, key('plugins-add-notion'));
    expect(find.textContaining('A circle admin'), findsWidgets);
    expect(app.choice('plugin_notion', ''), isEmpty);
    await close(t);
  });

  testWidgets('A circle-only plugin opens settings for the selected managed circle', (t) async {
    final owner = NetKeys.generate();
    Circles.instance.signerOverride = KeysSigner(owner);
    final m = CircleManifest(owner: NetCrypto.hex(owner.public), version: 1, name: 'Garden team', hue: 'green');
    await Circles.instance.join(Circle(seed: 'a1' * 32, owner: m.owner, manifest: m));
    await open(t, pluginsScreen(registry));
    await tap(t, key('plugins-add-notion'));
    expect(find.text('Choose a circle'), findsOneWidget);
    await tap(t, find.text('Garden team'));
    expect(find.text('Choose a circle'), findsNothing);
    expect(find.textContaining('Plugins'), findsWidgets);
    await close(t);
  });

  testWidgets('Reviewed grid cards show their provenance and keep Add disabled during installation', (t) async {
    final plugin = PackPlugin(pack, source: PluginSource.reviewed);
    var opens = 0;
    await open(
      t,
      MarketRow(
        width: 330,
        height: 440,
        fade: true,
        children: [
          PluginCard(
            plugin: plugin,
            added: false,
            wide: true,
            adding: true,
            onAdd: () => fail('already installing'),
            onOpen: () => opens++,
          ),
          PluginCard(plugin: plugin, added: false, wide: true, onAdd: null, onOpen: () => opens++),
        ],
      ),
    );
    expect(key('plugins-adding-${plugin.id}'), findsOneWidget);
    expect(find.byType(ShaderMask), findsWidgets);
    await tap(t, find.text(plugin.name).first);
    expect(opens, 1);
    await close(t);
  });

  testWidgets('a custom look keeps the withdrawn label and explanation on the full plugin banner', (t) async {
    const dusk = CustomTheme(
      name: 'Dusk',
      dark: true,
      paper: Color(0xFF101418),
      surface: Color(0xFF1C222B),
      ink: Color(0xFFE6EAF0),
      accent: Color(0xFF7AA2F7),
    );
    CustomTheme.save(app, dusk);
    await open(
      t,
      PluginDetail(
        plugin: PackPlugin(pack, source: PluginSource.reviewed),
        added: false,
        onSwitch: (_) => fail('A withdrawn plugin cannot be switched on'),
        here: 'desktop',
        pack: PackPage(kind: PackKind.stuck, pack: pack, stuck: 'Withdrawn by the publisher'),
      ),
    );
    final tag = t.widget<MarketTag>(key('plugins-detail-status'));
    expect(tag.label, 'Withdrawn');
    expect(tag.ground, isNotNull, reason: 'The status uses the plugin banner palette.');
    expect(find.text('Withdrawn by the publisher'), findsOneWidget);
    await close(t);
  });

  for (final kind in [PackKind.dev, PackKind.store, PackKind.stuck]) {
    testWidgets('Dial-Up detail window displays ${kind.name} package status and attribution', (t) async {
      final plugin = PackPlugin(pack, source: kind == PackKind.dev ? PluginSource.dev : PluginSource.reviewed);
      await open(
        t,
        PluginDetail(
          plugin: plugin,
          added: kind != PackKind.stuck,
          onSwitch: (_) {},
          here: 'desktop',
          pack: PackPage(
            kind: kind,
            pack: pack,
            stuck: stuckWords('invalid', here: 'desktop'),
          ),
        ),
        bevel: true,
      );
      expect(find.text(plugin.name), findsWidgets);
      if (kind == PackKind.dev) expect(key('plugins-detail-dev'), findsOneWidget);
      if (kind == PackKind.stuck) expect(find.textContaining('Update Uplink'), findsWidgets);
      expect(stuckWords('broken', here: 'desktop'), contains('desktop'));
      await close(t);
    });
  }

  testWidgets('Try a form uses sample destinations without accepting messages for delivery', (t) async {
    final form = parsePackJson(formPack(), appVersion: '0.14.6').pack!;
    await open(t, ListView(children: [TryPackSection(form, keyPrefix: 'form-')]));
    for (final target in ['Slack · Example team · #testing', 'Discord · Example server · #forum · Test thread']) {
      await tap(t, find.text(target));
      final editor = find.byType(WorkspaceFormPage);
      final page = t.widget<WorkspaceFormPage>(editor);
      expect(page.destination, target);
      expect(page.insert, isNull);
      Navigator.of(t.element(editor)).pop();
      await settle(t);
    }
    await close(t);
  });

  testWidgets('Workspace previews describe local spaces and a tool preview opens the selected board', (t) async {
    final spaces = parsePackJson(collectionModule(), appVersion: '0.14.6').pack!;
    await open(
      t,
      ListView(
        children: [
          TryPackSection(spaces, keyPrefix: 'spaces-'),
          TryPackSection(pack, keyPrefix: 'tool-'),
        ],
      ),
    );
    expect(find.textContaining('Slack or Discord workspace'), findsOneWidget);
    expect(find.textContaining('pins'), findsOneWidget);
    await tap(t, find.text(pack.name));
    expect(t.widget<PortableToolPage>(find.byType(PortableToolPage)).pack, same(pack));
    await close(t);
  });

  testWidgets('image plugin detail opens its own connection settings', (t) async {
    final plugin = imagePack();
    final original = PluginRegistry.instance;
    addTearDown(() => PluginRegistry.instance = original);
    PluginRegistry.instance = PluginRegistry([plugin]);
    app.set(PluginRegistry.switchKey(plugin), 'on');
    await open(
      t,
      PluginDetail(
        plugin: plugin,
        added: true,
        onSwitch: (_) {},
        here: 'desktop',
        pack: PackPage(kind: PackKind.store, pack: plugin.pack),
      ),
    );
    await tap(t, find.text('Art Room account').last);
    expect(t.widget<McpImagePanel>(find.byType(McpImagePanel)).settings, isTrue);
    await close(t);
  });

  for (final (id, label) in [('drop', 'Open Drop'), ('sharelocation', 'Share Location'), ('vault', 'Open Vault'), ('torrents', 'Open transfers')]) {
    testWidgets('Installed $id detail opens the corresponding local control', (t) async {
      if (id == 'torrents') {
        final previous = NativeClient.overrideForTest;
        addTearDown(() => NativeClient.overrideForTest = previous);
        NativeClient.overrideForTest = NativeClient.desktop;
      }
      final source = parsePack(coreBytes(id), appVersion: appVersion, submission: true).pack!;
      final approval = await t.runAsync(() => approvalOf(source));
      final plugin = PackPlugin(source, source: PluginSource.reviewed, approval: approval!);
      final original = PluginRegistry.instance;
      addTearDown(() => PluginRegistry.instance = original);
      PluginRegistry.instance = PluginRegistry([plugin]);
      app.set(PluginRegistry.switchKey(plugin), 'on');
      await open(
        t,
        PluginDetail(
          plugin: plugin,
          added: true,
          onSwitch: (_) {},
          here: 'desktop',
          pack: PackPage(kind: PackKind.store, pack: source),
        ),
      );
      await tap(t, find.text(label).last);
      if (id == 'torrents') {
        expect(find.text('Sign in on this computer to manage torrents.'), findsOneWidget);
      } else if (id == 'vault') {
        expect(find.byType(VaultScreen), findsOneWidget);
      } else {
        expect(find.text('Sign in and enable the plugin on this device.'), findsOneWidget);
      }
      await close(t);
    });
  }

  testWidgets('Developer link input rejects an address without a scheme before loading anything', (t) async {
    await open(
      t,
      Builder(
        builder: (context) => ListView(children: devPluginsPane(context, app, registry: registry)),
      ),
    );
    await tap(t, key('dev-plugin-link'));
    await t.enterText(find.byType(EditableText), 'path only');
    await tap(t, key('words-save'));
    expect(find.textContaining("isn't an address"), findsWidgets);
    expect(InstalledPlugins.instance.dev, isEmpty);
    await close(t);
  });

  testWidgets('A shared package removes its temporary copy even when the package is invalid', (t) async {
    final file = File('${data.path}/copy.uplinkplugin')..writeAsStringSync('invalid');
    final share = _Share(file.path);
    Sms.calls = share;
    addTearDown(() => Sms.calls = share.original);
    await open(t, const Text('Import'));
    final context = t.element(find.text('Import'));
    await t.runAsync(() => loadSharedPlugin(context, 'content://share/test', 'note.uplinkplugin'));
    await settle(t);
    expect(file.existsSync(), isFalse);
    expect(InstalledPlugins.instance.dev, isEmpty);
    await loadSharedPlugin(context, 'missing', 'missing.uplinkplugin', read: (_) async => null);
    await settle(t);
    expect(find.textContaining('missing.uplinkplugin'), findsWidgets);
    await loadDevPlugin(context, () async => throw StateError('offline storage'));
    await settle(t);
    expect(find.textContaining('offline storage'), findsWidgets);
    await close(t);
  });
}
