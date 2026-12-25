// What the Marketplace's submit, report and review pages do when something goes wrong: signed out, relay away, a broken
// file, a slow answer pressed twice. The relay is the stand-in in test/support/market_fakes.dart.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/assistant/mcp_image_panel.dart';
import '../support/mcp_images.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show SettingRow;
import 'package:ghost_messaging/market/market_api.dart';
import 'package:ghost_messaging/market/market_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/market/market_flows.dart';
import 'package:ghost_messaging/ui/market/marketplace_screen.dart';
import 'package:ghost_messaging/ui/market/my_submissions.dart';
import 'package:ghost_messaging/ui/market/people_reports_page.dart';
import 'package:ghost_messaging/ui/market/reports_page.dart';
import 'package:ghost_messaging/ui/market/review_item.dart';
import 'package:ghost_messaging/ui/market/review_queue.dart';
import 'package:ghost_messaging/ui/market/submit_screen.dart';
import 'package:ghost_messaging/ui/settings/settings.dart' show SettingsSectionScreen;
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch;

import '../support/list_harness.dart';
import '../support/market_fakes.dart';

void main() {
  final savedInstalled = InstalledPlugins.instance;
  final savedRegistry = PluginRegistry.instance;
  final savedMarket = MarketState.instance;
  late Directory folder;
  late FakeRelay relay;
  late MarketApi api;
  late MarketState market;
  late AppState app;
  late ListPhone phone;
  setUp(() {
    phone = ListPhone(const [])..install();
    folder = Directory.systemTemp.createTempSync('market-recovery-');
    app = AppState();
    PluginRegistry.instance = PluginRegistry(shippedPlugins);
    relay = FakeRelay();
    api = MarketApi(hubUrl: 'https://relay.test', signer: devSigner, transport: relay.call);
    market = MarketState.instance = MarketState(
      api: () => api,
      cache: Directory('${folder.path}/market'),
      appVersion: '0.10.1',
    );
    SubmitPluginScreen.debugPlatform = 'android';
  });
  tearDown(() {
    SubmitPluginScreen.debugPlatform = null;
    MarketState.instance = savedMarket;
    PluginRegistry.instance = savedRegistry;
    InstalledPlugins.instance = savedInstalled;
    folder.deleteSync(recursive: true);
  });
  Finder key(String s) => find.byKey(ValueKey(s));
  Finder field(String s) => find.descendant(of: key(s), matching: find.byType(EditableText));
  final bills = packFile(billsJson(), (j) {
    j['developer'] = 'maya';
    j['version'] = '1.0.0';
  });
  Future<void> show(WidgetTester t, Widget page) async {
    if (identical(InstalledPlugins.instance, savedInstalled)) {
      InstalledPlugins.instance = await installedFor(app, Directory('${folder.path}/plugins'));
      await t.runAsync(
        () => Me.instance.start(MemoryMeStore()..set('me_username', 'maya'), ValueNotifier(0), () => null),
      );
      addTearDown(() => t.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    }
    await t.pumpWidget(const SizedBox());
    await pumpScreen(t, await loadSheet(t), page, app, size: const Size(460, 5200));
  }

  Future<void> tap(WidgetTester t, Finder row) async {
    await t.ensureVisible(row);
    await t.pump();
    await t.tap(row);
    await settle(t);
  }

  Future<void> expire(WidgetTester t) async {
    await t.pump(const Duration(seconds: 8));
    await settle(t);
  }

  Future<void> signIn(WidgetTester t) async {
    await t.enterText(field('admin-user'), 'admin');
    await t.enterText(field('admin-pass'), 'right');
    await tap(t, key('admin-sign-in'));
  }

  Future<Map<String, dynamic>> ask(Map<String, Object?> request) async {
    expect(request['dir'], 'admin-login');
    final ok = request['pass'] == 'right';
    relay.store.admin = ok;
    return {'ok': ok};
  }

  testWidgets('an unauthenticated submission opens the identity section outside the shell', (t) async {
    final anonymous = MarketApi(hubUrl: 'https://relay.test', transport: relay.call);
    await show(t, SubmitPluginScreen(api: anonymous, market: market));
    await tap(t, key('market-submit-me'));
    final page = t.widget<SettingsSectionScreen>(find.byType(SettingsSectionScreen));
    expect(page.id, 'me');
    expect(page.seek, 'Become the same you as your phone');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a submission without a username opens the identity pane in the desktop shell', (t) async {
    await show(t, const SizedBox());
    await t.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null));
    final shell = GlobalKey<AppShellState>();
    await pumpScreen(
      t,
      await loadSheet(t),
      AppShell(key: shell),
      app,
      size: const Size(1320, 940),
      platform: 'desktop',
    );
    shell.currentState!.show(
      SubmitPluginScreen(api: api, market: market),
      showing: 'market',
    );
    await settle(t);
    await tap(t, key('market-submit-me'));
    expect(key('market-submit-me'), findsNothing);
    expect(find.byType(AppShell), findsOneWidget);
    expect(shell.currentState!.paneShowing, 'settings');
    expect(t.widget<SettingsSectionScreen>(key('settings-me-')).id, 'me');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a failed report can be submitted once with an explicitly selected username', (t) async {
    await show(t, const SizedBox(key: ValueKey('plugin-detail')));
    final pack = billsPack();
    await addStore(InstalledPlugins.instance, pack);
    unawaited(
      reportPlugin(
        t.element(key('plugin-detail')),
        InstalledPlugins.instance.storeOf(pack.id)!.plugin!,
        market: market,
      ),
    );
    await settle(t);
    await tap(t, find.text("It's spam"));
    final toggle = find.descendant(of: key('market-report-name'), matching: find.byType(GlacierSwitch));
    expect(t.widget<GlacierSwitch>(toggle).checked, isFalse);
    await tap(t, toggle);
    relay.down = true;
    await tap(t, key('market-report-send'));
    expect(key('market-report-send'), findsOneWidget);
    expect(t.widget<GlacierSwitch>(toggle).checked, isTrue);
    await expire(t);
    relay.down = false;
    // Dispatch twice before the disabled state can be drawn.
    final send = t.widget<SettingRow>(key('market-report-send')).onPress!;
    send();
    send();
    await settle(t);
    final sent = relay.asked.where((r) => r.url.path == '/market/report').toList();
    expect(sent, hasLength(2));
    expect(String.fromCharCodes(sent.last.body), contains('"username":"maya"'));
    expect(key('market-report-send'), findsNothing);
    await expire(t);
  });

  testWidgets('submission picture chooser preserves originals and releases content-provider copies', (t) async {
    var accepted = 0;
    final image = File('${folder.path}/icon.png')..writeAsBytesSync(billsIcon);
    final copy = File('${folder.path}/copied.png')..writeAsBytesSync(billsIcon);
    await show(
      t,
      SubmitPluginScreen(
        api: api,
        market: market,
        start: parsed(billsJson()),
        iconOf: (bytes) async {
          expect(bytes, billsIcon);
          accepted++;
          return null;
        },
      ),
    );
    List<String> paths = [];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'pickImages') return paths;
      if (call.method == 'cacheCopy') return copy.path;
      return null;
    });
    final button = key('market-submit-icon');
    await tap(t, button);
    expect(accepted, 0);
    for (final path in [image.path, 'content://fixture/picture']) {
      paths = [path];
      final before = accepted;
      await tap(t, button);
      for (var i = 0; i < 200 && accepted == before; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump();
      }
      expect(accepted, before + 1);
      expect(image.existsSync(), isTrue);
      await expire(t);
    }
    expect(copy.existsSync(), isFalse);
  });

  testWidgets('Cancelled, inaccessible and malformed files can be replaced without abandoning submission', (t) async {
    var step = 0;
    await show(
      t,
      SubmitPluginScreen(
        api: api,
        market: market,
        pickFile: () async {
          step++;
          if (step == 1) return null;
          if (step == 2) throw StateError('picker unavailable');
          return (name: 'bills.uplinkplugin', bytes: step == 3 ? Uint8List.fromList([1, 2]) : bills, path: null);
        },
      ),
    );
    final file = key('market-submit-file');
    await tap(t, file);
    expect(key('market-submit-name'), findsNothing);
    await tap(t, file);
    expect(find.textContaining('picker unavailable'), findsOneWidget);
    await expire(t);
    await tap(t, file);
    expect(find.textContaining("couldn't be loaded"), findsOneWidget);
    await tap(t, file);
    expect(find.textContaining("couldn't be loaded"), findsNothing);
    expect(t.widget<EditableText>(field('market-submit-name')).controller.text, billsJson()['name']);
    expect(step, 4);
  });

  testWidgets('Broken pictures leave the submission usable and removing a replacement updates the draft', (t) async {
    var fail = true, accept = false;
    await show(
      t,
      SubmitPluginScreen(
        api: api,
        market: market,
        start: parsed(billsJson()),
        pickPicture: () async {
          if (fail) throw StateError('missing picture');
          return billsIcon;
        },
        iconOf: (_) async => null,
        shotOf: (image) async => accept ? image : null,
      ),
    );
    final icon = key('market-submit-icon'), shot = key('market-submit-shot-add');
    for (final button in [icon, shot]) {
      await tap(t, button);
      expect(find.textContaining('missing picture'), findsOneWidget);
      await expire(t);
    }
    fail = false;
    await tap(t, icon);
    expect(find.textContaining('make an icon'), findsOneWidget);
    await expire(t);
    await tap(t, shot);
    expect(find.textContaining('64 to 2,400 pixels'), findsOneWidget);
    await expire(t);
    accept = true;
    await tap(t, shot);
    expect(market.draftOf('mybills')!.shots, hasLength(1));
    await tap(t, key('market-submit-shot-remove-0'));
    expect(market.draftOf('mybills')!.shots, isEmpty);
    await show(t, SubmitPluginScreen(api: api, market: market, start: parsed(billsJson())));
    expect(key('market-submit-shot-0'), findsNothing);
  });

  testWidgets('A listed version arriving after the form opens advances an untouched version and saves it', (t) async {
    relay.store.put(bills, status: 'approved');
    final pack = parsed(billsJson()..['version'] = '1.0.0');
    await show(t, SubmitPluginScreen(api: api, market: market, start: pack));
    expect(market.currentVersionOf(pack.id), '1.0.0');
    // Let the Marketplace finish persisting the listing before the form receives its completion.
    final watch = Stopwatch()..start();
    while (market.draftOf(pack.id)?.version != '1.0.1' && watch.elapsed < const Duration(seconds: 8)) {
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
    }
    final version = t.widget<EditableText>(field('market-submit-version')).controller.text;
    expect(version, '1.0.1');
    expect(market.draftOf(pack.id)!.version, version);
  });

  testWidgets('image plugin account is managed from the marketplace settings', (t) async {
    final old = PluginRegistry.instance;
    addTearDown(() => PluginRegistry.instance = old);
    final plugin = imagePack();
    PluginRegistry.instance = PluginRegistry([plugin]);
    app.set(PluginRegistry.switchKey(plugin), 'on');
    await show(t, const MarketplaceScreen());
    await tap(t, key('market-tools'));
    await tap(t, find.text('Art Room account'));
    expect(t.widget<McpImagePanel>(find.byType(McpImagePanel)).settings, isTrue);
  });

  testWidgets('Submission codes are copied only after the server returns a valid one', (t) async {
    await show(t, const MarketplaceScreen());
    expect(marketSummary('discover', app).text, contains('plugin'));
    expect(marketSummary('updates', app).text, "Everything's up to date");
    await tap(t, key('market-tools'));
    final button = key('market-web-code');
    const endpoint = 'POST /market/web-code';
    relay.answers[endpoint] = (status: 200, body: {'ok': true, 'code': 'absent'});
    await tap(t, button);
    expect(find.textContaining('No submission code'), findsOneWidget);
    expect(phone.copied, isEmpty);
    await expire(t);
    final code = 'a' * 32;
    relay.answers[endpoint] = (status: 200, body: {'ok': true, 'code': code});
    await tap(t, button);
    expect(phone.copied, [code]);
    expect(find.textContaining('Code copied'), findsOneWidget);
    await expire(t);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') throw PlatformException(code: 'unavailable');
        return null;
      },
    );
    await tap(t, button);
    expect(find.textContaining('Could not copy'), findsOneWidget);
  });

  testWidgets('A reviewer can reload a failed queue, open a row and return to an empty queue', (t) async {
    final sid = relay.store.put(bills);
    relay.down = true;
    await show(t, ReviewQueueScreen(api: api, ask: ask));
    relay.down = false;
    await tap(t, find.text('Try again'));
    await tap(t, key('market-review-$sid'));
    expect(key('market-review-item-$sid'), findsOneWidget);
    relay.store.submissions.clear();
    Navigator.of(t.element(key('market-review-item-$sid'))).pop();
    await settle(t);
    expect(find.text('Nothing waits for review.'), findsOneWidget);
  });

  testWidgets('A failed review reload can recover through sign-in and lifting a developer block', (t) async {
    final sid = relay.store.put(bills);
    relay.store.blocked = true;
    relay.down = true;
    await show(t, ReviewItemScreen(sid, api: api, ask: ask));
    relay.down = false;
    relay.store.admin = false;
    await tap(t, find.text('Try again'));
    expect(key('market-review-signin'), findsOneWidget);
    await signIn(t);
    expect(find.text('Let them submit again'), findsOneWidget);
    await tap(t, key('market-review-block'));
    relay.down = true;
    await tap(t, find.text('Let @maya submit again'));
    expect(relay.store.blocked, isTrue);
    expect(relay.store.decided, isEmpty);
    await expire(t);
    relay.down = false;
    await tap(t, key('market-review-block'));
    relay.store.admin = false;
    await tap(t, find.text('Let @maya submit again'));
    await signIn(t);
    expect(relay.store.blocked, isFalse);
    expect(relay.store.decided, hasLength(1));
  });

  for (final people in [false, true]) {
    testWidgets('Mark done stays busy through sign-in and a delayed acknowledgement (people $people)', (t) async {
      const rid = '1234567890abcdef';
      final section = people ? 'abuse' : 'reports';
      final prefix = people ? 'people' : 'market';
      final path = 'POST /market/$section/$rid';
      relay.answers['GET /market/$section'] = (
        status: 200,
        body: {
          'ok': true,
          'reports': [
            if (people)
              {'rid': rid, 'sealed': 'unavailable', 'at': 1}
            else
              {
                'rid': rid,
                'plugin': 'mybills',
                'version': '1.0.0',
                'reason': 'spam',
                'text': '',
                'username': null,
                'verified': false,
                'at': 1,
                'done': false,
                'doneAt': null,
              },
          ],
        },
      );
      relay.answers[path] = (status: 422, body: {'ok': false, 'error': 'stale', 'message': 'Refresh this report'});
      final pending = Completer<void>();
      final delayed = MarketApi(
        hubUrl: 'https://relay.test',
        signer: devSigner,
        transport: (method, url, headers, body, {required most}) async {
          if (method == 'POST' && relay.answers[path]?.status == 200) await pending.future;
          return relay.call(method, url, headers, body, most: most);
        },
      );
      await show(
        t,
        people
            ? PeopleReportsScreen(api: delayed, ask: ask, keys: () async => reviewKeys)
            : ReportsScreen(api: delayed, ask: ask),
      );
      final done = key('$prefix-report-done-$rid');
      await tap(t, done);
      expect(find.text('Refresh this report'), findsOneWidget);
      await expire(t);
      relay.answers[path] = (status: 403, body: {'ok': false, 'error': 'not_admin', 'message': 'Session expired'});
      await tap(t, done);
      expect(key('$prefix-reports-signin-sheet'), findsOneWidget);
      await t.enterText(field('admin-user'), 'admin');
      await t.enterText(field('admin-pass'), 'wrong');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
      expect(find.text("That isn't right."), findsOneWidget);
      relay.answers[path] = (status: 200, body: {'ok': true});
      await signIn(t);
      expect(find.text('Marking…'), findsOneWidget);
      expect(find.text('Mark done'), findsNothing);
      pending.complete();
      await settle(t);
      expect(done, findsNothing);
      expect(find.text('Done'), findsWidgets);
      expect(relay.asked.where((req) => req.method == 'POST'), hasLength(3));
      await expire(t);
    });
  }

  testWidgets('Reports and the queue distinguish an outage from a refused refresh', (t) async {
    relay.down = true;
    await show(t, ReportsScreen(api: api, ask: ask));
    relay.down = false;
    relay.answers['GET /market/reports'] = (
      status: 422,
      body: {'ok': false, 'error': 'invalid', 'message': 'Invalid report list'},
    );
    await tap(t, find.text('Try again'));
    expect(find.text('Invalid report list'), findsOneWidget);
    relay.answers.remove('GET /market/reports');
    await tap(t, find.bySemanticsLabel('Refresh').first);
    expect(key('market-reports-none'), findsOneWidget);
    const path = 'GET /market/review';
    relay.answers[path] = (status: 422, body: {'ok': false, 'error': 'invalid', 'message': 'Invalid queue'});
    await show(t, ReviewQueueScreen(api: api, ask: ask));
    expect(find.text('Invalid queue'), findsOneWidget);
    relay.answers.remove(path);
    await tap(t, key('market-review-refresh'));
    expect(key('market-review-empty'), findsOneWidget);
    relay.down = true;
    await tap(t, key('market-review-refresh'));
    expect(key('market-review-empty'), findsOneWidget);
    expect(find.textContaining("Couldn't reach the Marketplace"), findsOneWidget);
  });

  testWidgets('A missing review key is distinguished from a relay outage and a sign-in request', (t) async {
    var ready = false;
    relay.down = true;
    await show(
      t,
      PeopleReportsScreen(
        api: api,
        ask: ask,
        keys: () async {
          if (!ready) throw StateError('device locked');
          return reviewKeys;
        },
      ),
    );
    relay.down = false;
    const endpoint = 'GET /market/abuse';
    relay.answers[endpoint] = (status: 403, body: {'ok': false, 'error': 'not_admin', 'message': 'Log in'});
    await tap(t, find.text('Try again'));
    expect(key('people-reports-signin'), findsOneWidget);
    relay.answers[endpoint] = (status: 200, body: {'ok': true, 'reports': []});
    await signIn(t);
    expect(find.textContaining('device locked'), findsOneWidget);
    final refresh = find.bySemanticsLabel('Refresh').first;
    relay.answers[endpoint] = (status: 422, body: {'ok': false, 'error': 'invalid', 'message': 'Reports unavailable'});
    await tap(t, refresh);
    expect(find.textContaining('device locked'), findsNothing);
    expect(find.text('Reports unavailable'), findsOneWidget);
    ready = true;
    relay.answers[endpoint] = (status: 200, body: {'ok': true, 'reports': []});
    await tap(t, refresh);
    expect(key('people-reports-none'), findsOneWidget);
  });

  testWidgets('My submissions shows a route warning and keeps a failed withdrawal available', (t) async {
    final sid = relay.store.put(bills);
    await show(t, MySubmissionsScreen(api: api, market: market, hub: 'wss://relay.example.org/hub'));
    expect(key('market-mine-server'), findsOneWidget);
    relay.down = true;
    await tap(t, key('market-mine-$sid'));
    expect(find.text("Couldn't read its package."), findsOneWidget);
    await tap(t, key('market-mine-withdraw'));
    await tap(t, find.text('Withdraw from review').last);
    expect(relay.store.submissions[sid]!['status'], 'submitted');
    expect(key('market-mine-withdraw'), findsOneWidget);
    await expire(t);
    relay.down = false;
    await tap(t, key('market-mine-withdraw'));
    await tap(t, find.text('Withdraw from review').last);
    expect(relay.store.submissions[sid]!['status'], 'withdrawn');
  });

  testWidgets('A failed unlisting leaves the listing intact until the owner retries', (t) async {
    relay.store.put(bills, status: 'approved');
    await show(t, MySubmissionsScreen(api: api, market: market));
    final unlist = key('market-mine-unlist-mybills');
    for (final down in [true, false]) {
      relay.down = down;
      await tap(t, unlist);
      await tap(t, find.text('Take it off the Marketplace').last);
      if (down) {
        expect(relay.store.decided, isEmpty);
        expect(unlist, findsOneWidget);
        await expire(t);
      }
    }
    expect(relay.store.decided.single['listed'], isFalse);
  });
}
