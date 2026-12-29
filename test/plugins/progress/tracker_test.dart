import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/agents/agents.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/progress/catalog.dart';
import 'package:ghost_messaging/plugins/progress/host.dart';
import 'package:ghost_messaging/plugins/progress/old_school.dart';
import 'package:ghost_messaging/plugins/progress/provider.dart';
import 'package:ghost_messaging/plugins/progress/tracker.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:uplink_crypto/crypto.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Loop f;
  setUp(() async {
    f = Loop();
    await f.job.restore();
  });
  test('registration validates entire batch before creating a Space grant', () async {
    for (final invalid in ['A,,B', '?x=1', 'A,B,C,D,E,F', 'abcdefghijklmnop', '_']) {
      expect(await f.job.add(invalid, target), isFalse);
    }
    expect(f.calls, 0);
    f.fetch = (uri) async => uri.queryParameters['player'] == 'Missing' ? null : sample(91);
    expect(await f.job.add('Oak Leaf, Missing', target), isFalse);
    expect(f.job.issue, TrackIssue.missing);
    expect(f.delivery.grants, 0);
    expect(f.saved, isNull);
    expect(await f.job.add('Oak Leaf, oak_leaf, Rune Finch', target), isTrue);
    expect(f.job.players.length, 2);
    expect(f.delivery.grants, 1);
    expect(f.delivery.cards, isEmpty);
    expect(await f.job.add('Oak-Leaf', target), isFalse);
    expect(f.job.issue, TrackIssue.duplicate);
    expect(await f.job.add('Demo', (circle: 'other', space: 'space', label: 'other')), isFalse);
    expect(await f.job.remove('Rune Finch'), isTrue);
    expect(f.job.players.single.name, 'oak_leaf');
    expect(await f.job.remove('Oak Leaf'), isTrue);
    expect(f.saved, isEmpty);
    expect(f.delivery.authorized, isFalse);
  });

  test('automatic cards survive a restart, skip XP and regressions and merge gains', () async {
    expect(await f.job.add('Rune Finch', target), isTrue);
    expect((await f.job.inspect('Rune Finch'))?.levels['Fishing'], 91);
    expect(f.calls, 1);
    f.fetch = (_) async => sample(91, xp: 6500000);
    await f.advance(4);
    expect(f.calls, 1);
    await f.advance(1);
    expect(f.delivery.cards, isEmpty);
    f.fetch = (_) async => sample(92);
    await f.advance();
    final first = f.delivery.cards.single;
    expect(first['ti'], 'Rune Finch reached 92 Fishing');
    expect(first['ds'], contains('Halfway'));
    expect(Uri.parse(first['u'] as String).queryParameters, {'user1': 'Rune Finch'});
    f.job = f.create();
    await f.job.restore();
    expect(f.job.players.single.levels['Fishing'], 92);
    for (final level in [92, 90, 92]) {
      f.fetch = (_) async => sample(level, mining: -1);
      await f.advance();
    }
    expect(f.delivery.cards.length, 1);
    f.fetch = (_) async => sample(99, mining: 50, xp: 13034431);
    await f.advance();
    expect(f.delivery.cards.length, 2);
    expect(f.delivery.cards.last['ds'], contains('45 to 50'));
    expect(f.delivery.cards.last['c'], '#f3c451');
    expect(await f.job.stop(), isTrue);
    expect(f.delivery.authorized, isFalse);
    expect(f.saved, isEmpty);
  });

  test('one-off stats have no posting authority or persistent side effects', () async {
    final data = await f.job.inspect('Demo');
    expect(data!.activities, {'Zulrah': 12});
    expect(f.delivery.grants, 0);
    expect(f.saved, isNull);
    f.fetch = (_) async => {...sample(90), 'name': 'Other'};
    expect(await f.job.inspect('Demo'), isNull);
  });

  test('a failed send keeps the watermark, outages and throttling do not erase players', () async {
    await f.job.add('Demo', target);
    f.fetch = (_) async => throw const RateLimited(Duration(minutes: 10));
    await f.advance();
    await f.advance();
    expect(f.calls, 2);
    f.fetch = (_) async => null;
    await f.advance();
    expect(f.job.problem('Demo'), TrackIssue.missing);
    f.fetch = (_) async => sample(93);
    f.delivery.fail = true;
    await f.advance(60);
    expect(f.job.players.single.levels['Fishing'], 91);
    f.delivery.fail = false;
    await f.advance(1);
    expect(f.delivery.cards.single['ti'], contains('93'));
  });

  test('permission and account changes suspend polling, even mid-request', () async {
    await f.job.add('Demo', target);
    f.delivery.account = 'other';
    await f.advance();
    expect(f.job.players, isEmpty);
    f.delivery.account = 'owner';
    f.on = false;
    await f.advance();
    expect(f.calls, 1);
    f.on = true;
    final started = Completer<void>(), response = Completer<Map<String, dynamic>>();
    f.fetch = (_) {
      started.complete();
      return response.future;
    };
    final poll = f.advance();
    await started.future;
    f.delivery.authorized = false;
    response.complete(sample(92));
    await poll;
    expect(f.delivery.cards, isEmpty);
    expect(f.job.players.single.levels['Fishing'], 91);
    await f.advance();
    expect(f.calls, 2);
  });

  test('only the pinned program receives the native capability, including with marketplace shots', () {
    final data = jsonDecode(File('test/fixtures/progress/oldschoolrunescape.uplinkplugin').readAsStringSync()) as Map<String, dynamic>;
    PluginPack parse(Map<String, dynamic> json) => parsePackJson(json, appVersion: '0.17.2', submission: true).pack!;
    expect(progressProvider(parse(data)), isA<OldSchoolHiscores>());
    expect(
      progressProvider(
        parse({
          ...data,
          'shots': ['a' * 64],
        }),
      ),
      isA<OldSchoolHiscores>(),
    );
    expect(progressProvider(parse({...data, 'tagline': 'Changed text'})), isNull);
    expect(progressProvider(parse({...data, 'developer': 'elsewhere'})), isNull);
    expect(progressProvider(parse({...data, 'version': '1.0.2'})), isNull);
    expect(packReaches(parse(data)).length, 3);
  });

  test('reviewed installation binds only while enabled and detaches on removal', () async {
    final controller = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const sms = MethodChannel('ghost_messaging/sms');
    controller.setMockMethodCallHandler(sms, (_) async => null);
    final temp = Directory.systemTemp.createTempSync('osrs-host-');
    final app = AppState();
    final registry = PluginRegistry([]);
    final reviewer = KeysSigner(NetKeys.generate());
    final installed = InstalledPlugins(
      root: temp,
      registry: registry,
      storeAllowed: true,
      devAllowed: true,
      reviewKeys: [base64Encode(reviewer.publicKey)],
    );
    final old = (PluginRegistry.instance, InstalledPlugins.instance, AgentsManager.instance);
    PluginRegistry.instance = registry;
    InstalledPlugins.instance = installed;
    AgentsManager.instance = AgentsManager.forTest();
    addTearDown(() {
      ProgressHost.shutdown();
      installed.dispose();
      PluginRegistry.instance = old.$1;
      InstalledPlugins.instance = old.$2;
      AgentsManager.instance = old.$3;
      controller.setMockMethodCallHandler(sms, null);
      temp.deleteSync(recursive: true);
    });
    await installed.load(app, appVersion: '0.17.2');
    ProgressHost.start(app);
    final bytes = File('test/fixtures/progress/oldschoolrunescape.uplinkplugin').readAsBytesSync();
    final approval = await signApproval(reviewer, plugin: 'oldschoolrunescape', version: '1.2.1', sha256: sha256Hex(bytes));
    expect((await installed.installReviewed(bytes, approval)).code, "needs_consent");
    final result = await installed.installReviewed(bytes, approval, approvedEffects: approval.sha256);
    expect(result.ok, isTrue, reason: result.message);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final plugin = installed.storeOf('oldschoolrunescape')!.plugin!;
    expect(ProgressHost.forPlugin(plugin), isNotNull);
    registry.setOn(plugin, AppStore(app), false);
    expect(ProgressHost.forPlugin(plugin), isNull);
    registry.setOn(plugin, AppStore(app), true);
    expect(ProgressHost.forPlugin(plugin), isNotNull);
    await installed.removeStore('oldschoolrunescape');
    expect(ProgressHost.forPlugin(plugin), isNull);
    await pumpEventQueue();

    app.set('dev_mode', 'on');
    final loaded = await installed.loadDev(bytes, const DevSource('paste'));
    expect(loaded.ok, isTrue, reason: loaded.message);
    expect(loaded.needsConsent, isTrue);
    expect((await installed.agreeDev('oldschoolrunescape')).ok, isTrue);
    await installed.running.settled;
    final draft = installed.devOf('oldschoolrunescape')!.plugin!;
    expect(ProgressHost.forPlugin(draft), isNotNull);
    app.set('dev_mode', 'off');
    await installed.running.settled;
    expect(ProgressHost.forPlugin(draft), isNull);
  });
}
