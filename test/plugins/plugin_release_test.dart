// The built-in plugins as this build ships them (lib/plugins/catalog.dart), against the table in
// docs/plugin-catalog.md. After a wanted change, --dart-define=UPDATE_PLUGIN_CATALOG=true writes that table again.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/catalog.dart';
import 'package:ghost_messaging/plugins/list.dart';
import 'package:ghost_messaging/plugins/networks.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/store_build.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('every shipped feature has a home and the catalog matches this build', () {
    final features = shippedPlugins.where((p) => p is! NetworkPlugin);
    expect(features.map((p) => p.id), unorderedEquals(featureHomes.keys));
    expect(features.where((p) => p.home.inSettings), hasLength(17));
    expect(features.where((p) => p.home == FeatureHome.optional), hasLength(11));
    expect(shippedPlugins.whereType<NetworkPlugin>(), hasLength(11));
    final rows = [
      for (final p in shippedPlugins)
        '| ${p.id} | ${p.name} | ${p.home.label} | ${p.onByDefault ? "On" : "Off"} | ${p.scopes.map((s) => s.name).join(", ")} | ${StoreBuild.pluginsLeftOut.containsKey(p.id) || p.home == FeatureHome.developer || p is NetworkPlugin ? "No" : "Yes"} |',
    ];
    final doc = File('docs/plugin-catalog.md');
    final content = [
      '# Feature catalog',
      '',
      'Generated from the shipping registry. Run `flutter test --dart-define=UPDATE_PLUGIN_CATALOG=true test/plugins/plugin_release_test.dart` after intentional catalog changes.',
      '',
      '| ID | Name | Destination | Default | Scope | App Store filter allows |',
      '| --- | --- | --- | --- | --- | --- |',
      ...rows,
      '',
    ].join('\n');
    if (const bool.fromEnvironment('UPDATE_PLUGIN_CATALOG')) doc.writeAsStringSync(content);
    expect(doc.readAsStringSync(), content);
    final guide = File('website/docs/pages/plugins.html');
    if (guide.existsSync()) {
      final rows = guide.readAsLinesSync().where((s) => s.contains('data-feature='));
      expect(rows, hasLength(features.length));
      for (final p in features) {
        final row = rows.singleWhere((s) => s.contains('data-feature="${p.id}"'));
        final cells = RegExp('<td>(.*?)</td>').allMatches(row).map((m) => m[1]!.replaceAll(RegExp('<[^>]+>'), '').replaceAll('&amp;', '&'));
        expect(cells, [p.name, p.home.label, p.onByDefault ? 'On' : 'Off', p.scopes.map((s) => s.name).join(', ')]);
      }
    }
  });

  test('settings keep existing switches except for the device-local profiler', () {
    final registry = PluginRegistry(shippedPlugins);
    for (final plugin in shippedPlugins.where((p) => p.home.inSettings)) {
      final profiler = plugin.id == 'performance';
      final key = profiler ? 'plugin_local_performance' : 'plugin_${plugin.id}';
      expect(PluginRegistry.switchKey(plugin), key);
      final store = MemoryStore({key: 'off', '${key}_choice': 'preserved'});
      if (profiler) {
        store.write('plugin_performance', 'on');
        registry.setOn(plugin, store, true);
        expect(store.read(key), 'off');
        store.write('dev_mode', 'on');
      }
      expect(registry.isOn(plugin, store), isFalse);
      registry.setOn(plugin, store, true);
      expect(store.read(key), 'on');
      expect(store.read('${key}_choice'), 'preserved');
      registry.setOn(plugin, store, false);
      expect(store.read(key), 'off');
    }
  });

  test('revoking a device grant and leaving a circle deny pending actions', () {
    final registry = PluginRegistry(shippedPlugins);
    final caption = shippedPlugins.firstWhere((p) => p.id == 'captions');
    final notion = shippedPlugins.firstWhere((p) => p.id == 'notion');
    final store = MemoryStore({'plugin_captions': 'on', 'plugin_notion': 'on'});
    var allowed = true;
    final personal = registry.authorize(caption, store);
    final inCircle = registry.authorize(notion, store, circleOn: () => allowed);
    expect(personal(), isTrue);
    expect(inCircle(), isTrue);
    expect(registry.authorize(notion, store)(), isFalse);
    registry.setOn(caption, store, false);
    registry.setOn(caption, store, true);
    allowed = false;
    expect(personal(), isFalse);
    expect(inCircle(), isFalse);
  });

  test('seven waitlist matches, one primary per text, hidden categories stay hidden', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => null,
    );
    final pack = parsePack(File('test/fixtures/packs/myturn.uplinkplugin').readAsBytesSync(), appVersion: '0.14.1').pack!;
    final plugin = PackPlugin(pack, source: PluginSource.dev);
    final r = PluginRegistry([...shippedPlugins, plugin]);
    final list = ListPlugins(changed: () {}, open: (_) {}, refresh: () async {}, registry: r);
    addTearDown(list.dispose);
    final app = AppState()..set(PluginRegistry.switchKey(plugin), 'on');
    list.bind(app);
    final texts = [
      'Your table is now ready. Please return within 10 minutes.',
      'Your table is ready. Please return within 10 minutes.',
      'YOUR TABLE IS READY! We will hold your table for 5 minutes.',
      'A spot has opened up. Claim it within 15 minutes.',
      'You are off the waitlist, please respond within 30 minutes.',
      'Your turn is up. Check in within 9 minutes.',
      'Your spot is ready. We can hold it for 12 minutes.',
      'Your table is ready. Return within 10 minutes. Verification code 123456.',
    ];
    final rows = [
      for (final (i, text) in texts.indexed)
        Conversation.from({
          'id': i + 1,
          'date': 1000,
          'people': [
            {'address': '72975'},
          ],
          'snippet': text,
          'heard': text,
          'unread': false,
        }),
    ];
    list.take(rows);
    await pumpEventQueue();
    final sorted = list.sort(rows);
    final id = plugin.sections.single.id;
    expect(sorted.at[2]?.plugin.id, 'kinds');
    expect(sorted.views[id]?.keys, unorderedEquals([2, 3]));
    expect(list.pick(rows, id, searching: false).map((c) => c.id), orderedEquals([1, 2, 3, 4, 5, 6, 7]));
    expect(sorted.counts[id], 7);
    list.shown = (_) => false;
    list.sort(rows);
    expect(list.pick(rows, id, searching: false), hasLength(5));
    list.shown = (_) => true;
    r.move(SmsFacts.conversation(rows[1]), list.tags.of(2), null, AppStore(app));
    list.sort(rows);
    expect(list.pick(rows, id, searching: false), hasLength(6));
  });
}
