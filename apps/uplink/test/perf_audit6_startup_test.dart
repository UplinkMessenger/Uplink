// The sixth performance audit, batch "startup": what the stylesheets and the translations cost as the app starts, and
// what a change of colour or look reads again, counted.
//
// Each measurement prints one line, `PERF|<finding>|<what>|<number>|<unit>`. The counts are exact; the times are the
// middle of many runs on whatever machine this is, and are printed only, never held to.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/accent.dart';
import 'package:ghost_messaging/appearance/backgrounds.dart';
import 'package:ghost_messaging/appearance/custom_css.dart';
import 'package:ghost_messaging/appearance/custom_theme.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/desktop/main.dart' show DesktopApp, DesktopLaunch, desktopMain;
import 'package:ghost_messaging/emoji/emoji_data.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/main.dart' show GhostMessagingApp, phoneMain;
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/packs/resource_pack.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/unreadable.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/space_history.dart';
import 'package:ghost_messaging/vpn/vpn.dart';
import 'package:ghost_messaging/web/app.dart';
import 'package:ghost_messaging/web/browser.dart';
import 'package:ghost_messaging/web/store.dart';
import 'package:glacier/glacier.dart';

import 'support/list_harness.dart';

void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// The three stylesheets the app starts with, in the order the page would load them.
const sheetAssets = [glacierTokensAsset, 'assets/css/ink.css', 'assets/css/app.css'];

/// Where a file of the app's assets stands in the repository.
File assetFile(String key) => File(key.startsWith('packages/glacier/') ? '../../$key' : key);
String assetText(String key) => assetFile(key).readAsStringSync();

/// What a string of the VM's holds in memory: a byte a character where all of them are Latin-1, two otherwise.
int heldBytes(String text) => text.codeUnits.any((c) => c > 0xff) ? text.length * 2 : text.length;

/// Waits, in real time, until [ready] says so.
Future<void> until(bool Function() ready, String what) async {
  final watch = Stopwatch()..start();
  while (!ready()) {
    if (watch.elapsed > const Duration(seconds: 60)) fail('waited a minute for $what');
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

/// The app's assets as `flutter test` answers them, with what was asked for written down, and the answers to what
/// [holds] names kept back until [answer].
class Assets {
  Assets({this.holds, this.missing});
  final bool Function(String key)? holds, missing;

  /// Every key asked for, in order.
  final asked = <String>[];

  /// The questions waiting for their answer, and the most that ever waited at once.
  final waiting = <(String, Completer<ByteData?>)>[];
  var most = 0;

  int count(String suffix) => asked.where((k) => k.endsWith(suffix)).length;

  void install() {
    rootBundle.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (message) {
      final key = Uri.decodeFull(utf8.decode(Uint8List.sublistView(message!)));
      asked.add(key);
      if (missing?.call(key) ?? false) return null;
      if (holds?.call(key) ?? false) {
        final question = Completer<ByteData?>();
        waiting.add((key, question));
        most = math.max(most, waiting.length);
        return question.future;
      }
      final data = _read(key);
      return data == null ? null : SynchronousFuture(data);
    });
  }

  static ByteData? _read(String key) {
    var file = File('${Platform.environment['UNIT_TEST_ASSETS']}/$key');
    // A package's own assets, asked for by the app's own name (flutter_test's handler does the same).
    final own = 'packages/${Platform.environment['APP_NAME']}/';
    if (!file.existsSync() && key.startsWith(own)) file = File('${Platform.environment['UNIT_TEST_ASSETS']}/${key.substring(own.length)}');
    return file.existsSync() ? ByteData.sublistView(file.readAsBytesSync()) : null;
  }

  /// Answers everything waiting now, the last asked for first: one round trip's worth.
  void answer() {
    final now = waiting.reversed.toList();
    waiting.clear();
    for (final (key, question) in now) {
      question.complete(_read(key));
    }
  }

  /// Whether the bundle still holds [key]'s text: asked for again, nothing is read. Its text either way.
  Future<(bool, String)> held(String key) async {
    final before = asked.length;
    final text = await rootBundle.loadString(key, cache: true);
    final kept = asked.length == before;
    if (!kept) rootBundle.evict(key);
    return (kept, text);
  }

  /// The texts among [keys] the bundle holds, and the bytes they take.
  Future<({int texts, int bytes})> heldOf(Iterable<String> keys) async {
    var texts = 0, bytes = 0;
    for (final key in keys) {
      final (kept, text) = await held(key);
      if (!kept) continue;
      texts++;
      bytes += heldBytes(text);
    }
    return (texts: texts, bytes: bytes);
  }
}

/// The repository's own files as an asset bundle, with what was read counted.
class Files extends CachingAssetBundle {
  final loads = <String>[];

  /// A file that cannot be read.
  String? missing;

  /// Files that are not there until the test says so.
  final held = <String, Completer<void>>{};
  var most = 0;
  var _now = 0;

  @override
  Future<ByteData> load(String key) async {
    loads.add(key);
    if (key == missing) throw FlutterError('Unable to load asset: "$key".');
    most = math.max(most, ++_now);
    try {
      await held[key]?.future;
      return ByteData.sublistView(await assetFile(key).readAsBytes());
    } finally {
      _now--;
    }
  }
}

String arbKey(String language) => 'assets/l10n/app_$language.arb';
Map<String, String> arb(String language) => Words.parseArb(assetText(arbKey(language)));

/// What the German file has for [english].
String germanFor(String english) => arb('de')[arb('en').entries.firstWhere((e) => e.value == english).key]!;

/// A rule as one line, everything that decides where and over what it stands: two sheets with the same lines in the
/// same order draw the same.
String ruleLine(TokenRule r) {
  String asks(Iterable<TokenCondition> all) => [for (final c in all) '${c.isClass ? '.' : ''}${c.negated ? '!' : ''}${c.key}${c.value == null ? '' : '=${c.value}'}'].join(' ');
  return '${r.specificity} ${r.order} ${r.reducedMotion} [${asks(r.conditions)}] about ${r.subject == null ? 'anything' : '[${asks(r.subject!)}]'} { ${[for (final d in r.declarations.entries) '${d.key}: ${d.value}'].join('; ')} }';
}

List<String> ruleLines(TokenSheet sheet) => [for (final r in sheet.rules) ruleLine(r)];

/// The CSS [accents] lays over the stylesheets for [app], as its own code puts it together (AccentSheets).
String? cssOver(AccentSheets accents, AppState app) {
  final pages = accents.pagesOf(app.look);
  final custom = CustomTheme.used(app)?.css, accent = accentCss(app.bubble, lightPage: pages.light, darkPage: pages.dark);
  return custom == null && accent == null ? null : '${custom ?? ''}${accent ?? ''}';
}

/// The middle of [runs] timings of [body], in milliseconds.
double medianMillis(void Function() body, {int runs = 50}) {
  final times = <int>[];
  for (var i = 0; i < runs; i++) {
    final watch = Stopwatch()..start();
    body();
    times.add(watch.elapsedMicroseconds);
  }
  times.sort();
  return times[times.length ~/ 2] / 1000;
}

/// Somewhere a start waits until the test has looked at what it had asked for by then. Looked at in real time, not
/// completed: a future made on a widget test's own clock is never heard of while the start runs on the real one.
class Gate {
  bool reached = false, open = false;

  Future<void> pass() async {
    reached = true;
    await until(() => open, 'the test to look');
  }
}

/// A browser that has the app's choices kept already: [language], and an emoji set of the app's own, whose font the page
/// starts with (this machine's own set has no such font).
Future<MemoryBrowserProfile> browserIn(String language) async {
  final profile = MemoryBrowserProfile();
  final saved = StandaloneCalls.on(WebStandaloneStore(profile.store));
  await saved.load();
  for (final (key, value) in [(Words.key, language), ('emoji', 'noto'), (Analytics.shareKey, 'off'), ('theme', 'light')]) {
    await saved.invokeMethod('setPref', {'key': key, 'value': value});
  }
  await saved.flushed();
  return profile;
}

/// A browser whose store is opened only when the test says so.
class SlowStore extends MemoryBrowser {
  SlowStore({super.profile});
  final gate = Gate();

  @override
  Future<BrowserStore> openStore() async {
    await gate.pass();
    return super.openStore();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// What a start changes for the whole process, put back after the test.
  void keepProcess() {
    final calls = Sms.calls;
    final standalone = Sms.standalone, texts = Sms.phoneTexts, browser = Sms.browser, name = Sms.browserName;
    final browserCalls = Sms.browserCalls, browserFiles = Sms.browserFiles, wide = Sms.browserWide;
    final home = Net.homeHub, node = Net.p2pNode;
    final http = HttpOverrides.current;
    final appFolder = AppAccountProfiles.appFolder, models = Qwen.folder, recordings = CallRecorder.folderForTest;
    final plugins = InstalledPlugins.instance;
    final onError = FlutterError.onError, onPlatformError = PlatformDispatcher.instance.onError;
    addTearDown(() {
      Sms.calls = calls;
      Sms.standalone = standalone;
      Sms.phoneTexts = texts;
      Sms.browser = browser;
      Sms.browserName = name;
      Sms.browserCalls = browserCalls;
      Sms.browserFiles = browserFiles;
      Sms.browserWide = wide;
      Net.homeHub = home;
      Net.p2pNode = node;
      HttpOverrides.global = http;
      AppAccountProfiles.appFolder = appFolder;
      Qwen.folder = models;
      CallRecorder.folderForTest = recordings;
      InstalledPlugins.instance = plugins;
      FlutterError.onError = onError;
      PlatformDispatcher.instance.onError = onPlatformError;
    });
  }

  setUp(() {
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/events'), (_) async => null);
    Assets().install();
  });
  tearDown(() => Words.instance.setForTest('en', const {}));

  // startup3: the three stylesheets were read one after another, and only once the account's store had been.
  group('the stylesheets as the app starts', () {
    test('startup3: how many round trips they take', () async {
      final assets = Assets(holds: sheetAssets.contains)..install();
      AccentSheets? sheets;
      final loading = AccentSheets.load().then((s) => sheets = s);
      var trips = 0;
      while (true) {
        await until(() => sheets != null || assets.waiting.isNotEmpty, 'the stylesheets to be asked for');
        if (sheets != null) break;
        trips++;
        // The last asked for is answered first: the sheets still stand in their own order.
        assets.answer();
      }
      await loading;
      perf('startup3', 'round trips one after another before the three stylesheets are there', trips, 'round trips');
      perf('startup3', 'most stylesheets asked for at once', assets.most, 'files');
      // Budgets: one trip for the three of them.
      expect((trips, assets.most), (1, 3));
      expect(assets.asked.where(sheetAssets.contains), unorderedEquals(sheetAssets), reason: 'each asked for once');
      expect(ruleLines(sheets!.base), ruleLines(TokenSheet.parseAll([for (final a in sheetAssets) assetText(a)])));
    });

    // The one start of a phone there can be in a process (its API's methods are registered once), so it is a German one
    // and says what the translations cost too.
    testWidgets('startup3, startup4: a phone\'s whole start in German', (tester) async {
      final dir = Directory.systemTemp.createTempSync('uplink-start-phone-');
      addTearDown(() => dir.deleteSync(recursive: true));
      keepProcess();
      final gate = Gate();
      messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        switch (call.method) {
          case 'buddiesKept':
            // The friends by username, the last of what a phone read before it asked for the stylesheets.
            await gate.pass();
            return '[]';
          case 'prefs':
            return {Words.key: 'de', 'theme': 'light', 'look': 'ghost', 'onboarded': 'on', 'api_local': 'off', 'api_remote': 'off', Analytics.shareKey: 'off', ResourcePacks.pref: ''};
          case 'status':
            return {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true};
          case 'perfOn':
            return false;
          default:
            return null;
        }
      });
      InstalledPlugins.instance = InstalledPlugins(root: Directory('${dir.path}/plugins'), storeAllowed: false, devAllowed: false);
      ResourcePacks.instance = ResourcePacks(root: Directory('${dir.path}/packs'));
      CallRecorder.folderForTest = Directory('${dir.path}/recordings');
      SpaceHistory.instance.dirForTest = null;
      Vpn.instance = Vpn(offered: false);
      Analytics.instance.ownWordsForTest = const {};
      addTearDown(() => Analytics.instance.ownWordsForTest = const {});
      final assets = Assets()..install();
      final starts = <AppState>[];
      await tester.pumpWidget(const SizedBox());
      final error = FlutterError.onError, platformError = PlatformDispatcher.instance.onError;
      Words.parsedChars = 0;
      late int early, parsed, reads;
      late ({int texts, int bytes}) kept, sheetsKept;
      try {
        await tester.runAsync(() => IOOverrides.runZoned(
              () async {
                final started = phoneMain(startServices: starts.add);
                await until(() => gate.reached, 'the phone to read its friends');
                early = assets.count('.css');
                gate.open = true;
                await started;
                // The usage events' own list of the app's words, which nothing waits for.
                await until(() => Analytics.instance.ownWord('Appearance'.t) != null, 'the app\'s own words');
                parsed = Words.parsedChars;
                reads = assets.count('.arb');
                expect(assets.count('.css'), 3, reason: 'each read once in a start');
                kept = await assets.heldOf([arbKey('en'), arbKey('de')]);
                sheetsKept = await assets.heldOf(sheetAssets);
              },
              // Where the phone keeps its conversations with friends by username (OverlayCalls.defaultFile).
              getSystemTempDirectory: () => Directory('${dir.path}/tmp')..createSync(),
            ));
      } finally {
        FlutterError.onError = error;
        PlatformDispatcher.instance.onError = platformError;
      }
      perf('startup3', 'stylesheets asked for before a phone has read its friends and conversations', early, 'files');
      expect(early, 3, reason: 'asked for before the phone reads anything');
      perf('startup5', 'bytes of the stylesheets\' text still held after a phone\'s whole start', sheetsKept.bytes, 'bytes');
      expect(sheetsKept, (texts: 0, bytes: 0));
      perf('startup4', 'translation files read in a phone\'s whole start in German', reads, 'reads');
      perf('startup4', 'characters of JSON parsed on the thread that draws in a phone\'s whole start in German', parsed, 'characters');
      perf('startup4', 'bytes of translation files\' text still held after a phone\'s whole start in German', kept.bytes, 'bytes');
      // Budgets: each file once, the usage events going by the English read with the German; none of it here, none kept.
      expect((reads, parsed, kept.texts), (2, 0, 0));
      expect(Words.instance.language, 'de');
      expect('Appearance'.t, germanFor('Appearance'));
      // Usage events still name a control by the app's own English, whatever language it is drawn in, and nothing else.
      expect(Analytics.instance.ownWord('Appearance'.t), 'Appearance');
      expect(Analytics.instance.ownWord('Alice Example'), isNull);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(starts, hasLength(1));
      final app = tester.widget<GhostMessagingApp>(find.byType(GhostMessagingApp));
      expect(app.sheet, same(app.accents!.base));
      expect(app.sheet.rules.length, greaterThan(150));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('startup3: a computer\'s, before its account has been read', (tester) async {
      final dir = Directory.systemTemp.createTempSync('uplink-sheets-desktop-');
      keepProcess();
      final starts = <DesktopLaunch>[];
      addTearDown(() {
        for (final start in starts) {
          start.desktop.updates?.dispose();
          start.desktop.calls.dispose();
          start.desktop.link.dispose();
        }
        dir.deleteSync(recursive: true);
      });
      final gate = Gate();
      messenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/system'), (call) async {
        // The computer's name, asked for once its choices are read and before the phone linked to it and its own account are.
        if (call.method != 'name') return null;
        await gate.pass();
        return 'Local';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/system'), null));
      CallRecorder.folderForTest = Directory('${dir.path}/recordings');
      SpaceHistory.instance.dirForTest = null;
      final assets = Assets()..install();
      await tester.pumpWidget(const SizedBox());
      late int early;
      await tester.runAsync(() async {
        final local = StandaloneCalls(Directory('${dir.path}/standalone'), keychain: false);
        await local.load();
        await local.invokeMethod('setPref', {'key': 'theme', 'value': 'light'});
        await local.flushed();
        local.close();
        final started = desktopMain(
          folder: dir.path,
          updates: false,
          peers: const [],
          bonjour: false,
          startServices: (launch) async {
            starts.add(launch);
            return () {};
          },
        );
        await until(() => gate.reached, 'the computer to ask its name');
        early = assets.count('.css');
        gate.open = true;
        await started;
      });
      perf('startup3', 'stylesheets asked for before a computer has read its account', early, 'files');
      expect(early, 3);
      expect(assets.count('.css'), 3, reason: 'each read once in a start');
      expect(starts.single.desktop.state.choice('theme', ''), 'light');
      expect(starts.single.desktop.sheet, same(starts.single.desktop.accents!.base));
      await settle(tester);
      expect(find.byType(DesktopApp), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('startup3: a browser\'s, before its store has been opened', (tester) async {
      keepProcess();
      final tab = SlowStore(profile: await browserIn('en'));
      final assets = Assets()..install();
      final starts = <AppState>[];
      await tester.pumpWidget(const SizedBox());
      final error = FlutterError.onError, platformError = PlatformDispatcher.instance.onError;
      late int early;
      try {
        await tester.runAsync(() async {
          final started = webMain(browser: tab, startServices: (app, _) => starts.add(app));
          await until(() => tab.gate.reached, 'the browser to open its store');
          early = assets.count('.css');
          tab.gate.open = true;
          await started;
        });
      } finally {
        FlutterError.onError = error;
        PlatformDispatcher.instance.onError = platformError;
      }
      perf('startup3', 'stylesheets asked for before a browser has opened its store (each is a request of its own there)', early, 'requests');
      expect(early, 3);
      expect(assets.count('.css'), 3, reason: 'each read once in a start');
      expect(starts, hasLength(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(WebHome), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
    });
  });

  // The stylesheets are asked for before the ways out of a start that draw a notice in the app's place: none of those
  // waits for them any more, so what goes wrong with them there must be nobody's error.
  group('stylesheets that cannot be read', () {
    testWidgets('startup3: a browser that keeps nothing still says so, and nothing else', (tester) async {
      keepProcess();
      final assets = Assets(missing: sheetAssets.contains)..install();
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await webMain(browser: MemoryBrowser()..noStore = true, startServices: (_, _) => fail('started with nowhere to keep anything'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump();
      expect(assets.count('.css'), 3);
      expect(find.byType(WebNotice), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('startup3: a computer whose account cannot be read still says so, and nothing else', (tester) async {
      final dir = Directory.systemTemp.createTempSync('uplink-sheets-damaged-');
      addTearDown(() => dir.deleteSync(recursive: true));
      keepProcess();
      CallRecorder.folderForTest = Directory('${dir.path}/recordings');
      // A split store with no history beside it, as test/desktop_launch_test.dart has it.
      File('${dir.path}/standalone/standalone.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"history":1,"prefs":{"me_username":"local"}}');
      final assets = Assets(missing: sheetAssets.contains)..install();
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await desktopMain(folder: dir.path, peers: const [], bonjour: false, updates: false);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await settle(tester);
      expect(assets.count('.css'), 3);
      expect(find.byType(StoreUnreadableNotice), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('startup3: where a start does wait for them, it still says what went wrong', (tester) async {
      keepProcess();
      final profile = await browserIn('en');
      Assets(missing: sheetAssets.contains).install();
      await tester.pumpWidget(const SizedBox());
      Object? said;
      await tester.runAsync(() async {
        try {
          await webMain(browser: MemoryBrowser(profile: profile), startServices: (_, _) => fail('started with no stylesheets'));
        } catch (e) {
          said = e;
        }
      });
      expect('$said', contains('Unable to load asset'));
      expect(tester.takeException(), isNull);
    });
  });

  // startup4: the English and the language's own file were read one after the other, both parsed on the thread that
  // draws, and both texts kept by the asset bundle for as long as the app ran.
  group('a language as the app starts', () {
    test('startup4: German, what is read, parsed here and kept', () async {
      final files = Files();
      Words.parsedChars = 0;
      await Words.instance.follow(AppState()..set(Words.key, 'de'), bundle: files);
      expect(Words.instance.language, 'de');
      final parsed = Words.parsedChars, most = files.most;
      expect(files.loads, [arbKey('en'), arbKey('de')]);
      var texts = 0, bytes = 0;
      for (final language in ['en', 'de']) {
        final before = files.loads.length;
        final text = await files.loadString(arbKey(language));
        if (files.loads.length > before) continue;
        texts++;
        bytes += heldBytes(text);
      }
      perf('startup4', 'most translation files read at once, a start in German', most, 'files');
      perf('startup4', 'characters of JSON parsed on the thread that draws, a start in German', parsed, 'characters');
      perf('startup4', 'translation files\' texts the asset bundle still holds after a start in German', texts, 'texts');
      perf('startup4', 'bytes those texts take', bytes, 'bytes');
      expect((most, parsed, texts), (2, 0, 0));
    });

    test('startup4: every language\'s words are its file\'s, by the English they stand for', () async {
      final files = Files();
      final app = AppState()..set(Words.key, 'en');
      await Words.instance.follow(app, bundle: files);
      final en = arb('en');
      for (final language in Words.languages.keys.where((l) => l != 'en')) {
        await Words.instance.use(language);
        final there = arb(language);
        final want = {
          for (final e in there.entries)
            if (en.containsKey(e.key) && e.value.trim().isNotEmpty) en[e.key]!: e.value,
        };
        expect(Words.instance.language, language);
        expect(Words.instance.coverage, (translated: want.length, all: en.length), reason: language);
        for (final english in en.values) {
          if (Words.instance.say(english) != (want[english] ?? english)) fail('$language: "$english" is "${Words.instance.say(english)}", not "${want[english]}"');
        }
        // Two pieces of English can have one translation: which of them it is taken for goes by the file's order.
        final back = {for (final e in want.entries) e.value: e.key};
        for (final shown in back.keys) {
          if (Words.instance.englishOf(shown) != back[shown]) fail('$language: "$shown" is taken for "${Words.instance.englishOf(shown)}", not "${back[shown]}"');
        }
      }
      await Words.instance.use('en');
    });

    test('startup4: a language chosen again is read again and drawn, and one whose file cannot be read is English', () async {
      final files = Files();
      final app = AppState()..set(Words.key, 'de');
      await Words.instance.follow(app, bundle: files);
      final german = 'Appearance'.t, coverage = Words.instance.coverage;
      expect(german, germanFor('Appearance'));
      app.set(Words.key, 'en');
      await Words.instance.settled;
      expect('Appearance'.t, 'Appearance');
      app.set(Words.key, 'de');
      await Words.instance.settled;
      expect(('Appearance'.t, Words.instance.coverage), (german, coverage));
      expect(files.loads, [for (var i = 0; i < 2; i++) ...[arbKey('en'), arbKey('de')]]);
      for (final missing in [arbKey('fr'), arbKey('en')]) {
        files.missing = missing;
        await Words.instance.use('fr');
        expect((Words.instance.language, 'Appearance'.t), ('en', 'Appearance'), reason: 'without $missing');
        files.missing = null;
        await Words.instance.use('fr');
        expect(Words.instance.language, 'fr');
      }
    });

    // Each language is read on its own, so one chosen first can be there after one chosen since.
    test('startup4: a language still being read when another is chosen is not drawn over it', () async {
      final files = Files();
      final app = AppState()..set(Words.key, 'en');
      await Words.instance.follow(app, bundle: files);
      Future<void> overtaken(String next) async {
        final german = files.held[arbKey('de')] = Completer<void>();
        app.set(Words.key, 'de');
        final read = Words.instance.settled;
        app.set(Words.key, next);
        if (Words.instance.language != next) await Words.instance.settled;
        german.complete();
        await read;
        // The one gone back to may be read once more: it is over before the next begins.
        await Words.instance.settled;
        expect(Words.instance.language, next, reason: 'chosen after German');
        expect('Appearance'.t, arb(next)[arb('en').entries.firstWhere((e) => e.value == 'Appearance').key]);
      }

      // Back to the language drawn all along, on to another, and back to that one.
      for (final next in ['en', 'fr', 'fr']) {
        await overtaken(next);
      }
    });

    // Usage events name a control only where its name is one of the app's own words, so they read English's file at
    // every start, in English too.
    test('startup4: English, what is read for the usage events, parsed here and kept', () async {
      keepProcess();
      final press = GlacierPressable.onAnyPress;
      addTearDown(() {
        GlacierPressable.onAnyPress = press;
        Analytics.instance
          ..useForTest(AppState())
          ..ownWordsForTest = const {};
      });
      final files = Files();
      final app = AppState()..set(Words.key, 'en');
      Analytics.instance.ownWordsForTest = const {};
      Words.parsedChars = 0;
      await Words.instance.follow(app, bundle: files);
      expect(files.loads, isEmpty, reason: 'nothing is read to draw English');
      Analytics.instance.start(app, appVersion: '1.0.0', bundle: files, opened: false);
      await until(() => Analytics.instance.ownWord('Settings') != null, 'the app\'s own words');
      final parsed = Words.parsedChars;
      expect(files.loads, [arbKey('en')]);
      expect(parsed, 0);
      final text = await files.loadString(arbKey('en'));
      expect(files.loads, hasLength(2), reason: 'its text is not kept');
      perf('startup4', 'characters of JSON parsed on the thread that draws, a start in English', parsed, 'characters');
      perf('startup4', 'bytes of translation files\' text still held after a start in English', files.loads.length > 1 ? 0 : heldBytes(text), 'bytes');
      for (final english in arb('en').values.where((w) => w.length <= 60)) {
        if (Analytics.instance.ownWord(english) != english) fail('"$english" is not among the app\'s own words');
      }
      expect(Analytics.instance.ownWord('Alice Example'), isNull);
    });

    test('startup4: the emoji\'s names', () async {
      const key = 'assets/emoji/emoji.tsv';
      final assets = Assets()..install();
      final data = await EmojiData.load();
      expect(assets.asked, [key]);
      final kept = await assets.heldOf([key]);
      perf('startup4', 'bytes of the emoji list\'s text still held once it has been read', kept.bytes, 'bytes');
      expect(kept.texts, 0);
      expect(data.all.length, greaterThan(1500));
      expect(await EmojiData.load(), same(data));
    });
  });

  // startup5: a bubble colour, a theme of one's own or a look read all three stylesheets again to lay a few rules over them.
  group('a colour laid over the stylesheets', () {
    late List<String> sources;
    setUpAll(() => sources = [for (final a in sheetAssets) assetText(a)]);

    test('startup5: the first sheet of a start with the default white bubble on the dark page, and each colour after it', () {
      final read = sources.fold(0, (n, s) => n + s.length);
      final app = AppState()
        ..set(Look.pref, Look.ghost.name)
        ..setTheme('dark');
      expect(app.bubble, 'white');
      AccentSheets.parsedChars = 0;
      final accents = AccentSheets(sources);
      expect(AccentSheets.parsedChars, read, reason: 'the stylesheets themselves, once');
      installSettingsStyles(accents.base);
      // A rule only given a new place in a sheet keeps the declarations it was read with; one read again has its own.
      final own = Set<Object>.identity()..addAll([for (final r in accents.base.rules) r.declarations]);
      int again(TokenSheet sheet) => sheet.rules.where((r) => !own.contains(r.declarations)).length;
      AccentSheets.parsedChars = 0;
      final first = accents.of(app);
      final css = cssOver(accents, app)!;
      expect(css.length, inInclusiveRange(100, 1000));
      perf('startup5', 'characters of the accent\'s own rules (what changed)', css.length, 'characters');
      perf('startup5', 'characters of CSS parsed to lay the default white bubble over the sheets already read', AccentSheets.parsedChars, 'characters');
      perf('startup5', 'rules of the stylesheets and of Settings read from their CSS again for it (of ${accents.base.rules.length})', again(first) - TokenSheet.parse(css).rules.length, 'rules');
      expect(accents.of(app), same(first), reason: 'the same colour is made once');
      // Budgets: only what changed is read.
      expect(AccentSheets.parsedChars, css.length, reason: 'the accent\'s own rules, and nothing read before');
      expect(again(first), TokenSheet.parse(css).rules.length, reason: 'the stylesheets\' rules and Settings\' are the ones read already');
      AccentSheets.parsedChars = 0;
      const tried = ['blue', 'green', 'pink', 'orange', 'ghost'];
      var written = 0;
      for (final id in tried) {
        app.setBubble(id);
        accents.of(app);
        written += cssOver(accents, app)!.length;
      }
      perf('startup5', 'characters of CSS parsed as five swatches are tried in Settings ($written of them the colours\' own)', AccentSheets.parsedChars, 'characters');
      expect(AccentSheets.parsedChars, written);
    });

    // Held here to what the whole parse makes, rule for rule: where a rule stands (specificity, then order) and what
    // it is about (subject) decide which one wins.
    test('startup5: every colour, look and theme gives the sheet that reading everything again would', () {
      final accents = AccentSheets(sources);
      installSettingsStyles(accents.base);
      var compared = 0;
      // What a page and the list down its side are drawn in.
      List<String?> drawn(TokenSheet sheet, AppState app) {
        final page = Tokens.root(sheet, attrs: ghostAttrs(app, 'desktop')), side = page.child(classes: const {'app-side'});
        return [
          for (final t in [page, side])
            for (final name in const ['app-accent', 'app-on-accent', 'app-bubble-mine', 'glacier-segment-thumb', 'app-on-segment']) t.raw(name),
        ];
      }

      // Read again from the start, once for each CSS there is to lay over them.
      final whole = <String?, TokenSheet>{};
      void same(AppState app, String what) {
        final css = cssOver(accents, app);
        final want = whole[css] ??= TokenSheet.parseAll([...sources, ?css]);
        installSettingsStyles(want);
        final got = accents.of(app);
        if (!listEquals(ruleLines(got), ruleLines(want))) expect(ruleLines(got), ruleLines(want), reason: what);
        expect(drawn(got, app), drawn(want, app), reason: what);
        compared++;
      }

      for (final look in Look.values) {
        for (final theme in ['light', 'dark']) {
          for (final colour in bubbleColors) {
            final app = AppState()
              ..set(Look.pref, look.name)
              ..setTheme(theme)
              ..setBubble(colour.id);
            same(app, '${look.name}, $theme, ${colour.id}');
          }
        }
      }
      const dusk = CustomTheme(name: 'Dusk', dark: true, paper: Color(0xFF1B1626), surface: Color(0xFF2A2338), ink: Color(0xFFEDE6F7), accent: Color(0xFFE08A3C), font: 'arimo');
      for (final bubble in ['theme', 'white', 'blue']) {
        final app = AppState();
        CustomTheme.save(app, dusk);
        app.setBubble(bubble);
        expect(CustomTheme.used(app)?.font, 'arimo');
        same(app, 'a look of one\'s own, $bubble');
      }
      expect(compared, Look.values.length * 2 * bubbleColors.length + 3);
    });

    // What is laid over the stylesheets goes over the ones read, not over what was laid over them last.
    test('startup5: a colour taken back leaves the stylesheets as they were, and CSS of one\'s own still goes over it', () {
      final accents = AccentSheets(sources);
      installSettingsStyles(accents.base);
      final plain = ruleLines(accents.base);
      final app = AppState()
        ..set(Look.pref, Look.ghost.name)
        ..setTheme('dark')
        ..setBubble('blue');
      String accent() => Tokens.root(accents.of(app), attrs: ghostAttrs(app, 'mobile')).raw('app-accent')!;
      final blue = accent();
      final rules = ruleLines(accents.of(app));
      expect(blue, hex(bubbleColor('blue').color!).toLowerCase());
      app.setBubble('green');
      expect(accent(), hex(bubbleColor('green').color!).toLowerCase());
      CustomCss.save(app, ':root { --app-accent: #123456; }', on: true);
      expect(accent(), '#123456');
      CustomCss.save(app, '', on: false);
      app.setBubble('blue');
      expect(ruleLines(accents.of(app)), rules);
      app.setBubble('ink');
      expect(accents.of(app), same(accents.base));
      expect(ruleLines(accents.base), plain);
    });

    test('startup5: the time it takes (a noisy timing, printed only)', () {
      final accents = AccentSheets(sources);
      final app = AppState()..setBubble('white');
      final ids = ['blue', 'green'];
      var i = 0;
      final whole = medianMillis(() => TokenSheet.parseAll([...sources, accentCss('blue')!]));
      accents.of(app);
      final changed = medianMillis(() => accents.of(app..setBubble(ids[i++ % 2])));
      perf('startup5', 'reading the three sheets and a colour from the start, the middle of 50 (noisy, debug build)', whole, 'ms');
      perf('startup5', 'a change of bubble colour, the middle of 50 (noisy, debug build)', changed, 'ms');
    });
  });
}
