// Settings' File cache page (lib/files/ui/settings_cache.dart): what is kept, its limits and clearing it. Anything that
// would delete files asks first, and errors are told in plain words.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/file_cache_manager.dart';
import 'package:ghost_messaging/files/file_kinds.dart' show fileSize;
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/files/ui/settings_cache.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';
import '../../support/settings_actions.dart';

class _FakeFileCacheManager implements FileCacheManager {
  _FakeFileCacheManager({
    this.usage = const DiskUsage(downloads: 4200000, streams: 1500000),
    this.currentLimits = const CacheLimits(),
  });

  DiskUsage usage;
  CacheLimits currentLimits;
  int inspectCalls = 0;
  int limitsCalls = 0;
  final List<DiskGroup> cleared = [];
  final List<CacheLimits> configured = [];

  Object? inspectError;
  Object? limitsError;
  Object? clearError;
  Object? configureError;
  DiskUsage Function(DiskGroup group)? onClear;
  DiskUsage Function(CacheLimits limits)? onConfigure;

  @override
  Future<DiskUsage> inspect() async {
    inspectCalls++;
    if (inspectError != null) throw inspectError!;
    return usage;
  }

  @override
  Future<CacheLimits> limits() async {
    limitsCalls++;
    if (limitsError != null) throw limitsError!;
    return currentLimits;
  }

  @override
  Future<DiskUsage> clear(DiskGroup group) async {
    cleared.add(group);
    if (clearError != null) throw clearError!;
    if (onClear != null) return usage = onClear!(group);
    if (group == DiskGroup.downloads) {
      final removed = usage.downloads;
      return usage = DiskUsage(downloads: 0, streams: usage.streams, removed: removed);
    }
    final removed = usage.streams;
    return usage = DiskUsage(downloads: usage.downloads, streams: 0, removed: removed);
  }

  @override
  Future<DiskUsage> configure(CacheLimits limits) async {
    configured.add(limits);
    if (configureError != null) throw configureError!;
    currentLimits = limits;
    if (onConfigure != null) return usage = onConfigure!(limits);
    return usage;
  }

  @override
  void added() {}

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> trimStreams() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState app;
  late SettingsModel model;

  setUp(() {
    ListPhone([]).install();
    app = AppState();
    model = SettingsModel(app);
    Sms.browser = false;
    Words.instance.setForTest('en', const {});
  });

  tearDown(() {
    Sms.browser = false;
    Words.instance.setForTest('en', const {});
    model.dispose();
  });

  Future<void> openPane(WidgetTester tester, FileCacheManager manager, {bool desktop = false}) async {
    final section = fileCacheSettings(manager: manager).single;
    await drawSettings(
      tester,
      SectionPage(section: section, model: model),
      app: app,
      desktop: desktop,
      size: const Size(560, 1250),
    );
  }

  group('policy tightening logic', () {
    test('enabling or tightening either limit requires confirmation; relaxing or disabling does not', () {
      const off = CacheLimits();
      const oneGiB = CacheLimits(limitMiB: 1024);
      const twoGiB = CacheLimits(limitMiB: 2048);
      const twoFiftySix = CacheLimits(limitMiB: 256);
      const thirtyDays = CacheLimits(days: 30);
      const sevenDays = CacheLimits(days: 7);
      const ninetyDays = CacheLimits(days: 90);

      expect(cachePolicyTightens(off, oneGiB), isTrue);
      expect(cachePolicyTightens(off, thirtyDays), isTrue);
      expect(cachePolicyTightens(twoGiB, oneGiB), isTrue);
      expect(cachePolicyTightens(oneGiB, twoFiftySix), isTrue);
      expect(cachePolicyTightens(thirtyDays, sevenDays), isTrue);
      expect(cachePolicyTightens(const CacheLimits(limitMiB: 2048, days: 30), const CacheLimits(limitMiB: 2048, days: 14)), isTrue);

      expect(cachePolicyTightens(oneGiB, twoGiB), isFalse);
      expect(cachePolicyTightens(oneGiB, off), isFalse);
      expect(cachePolicyTightens(sevenDays, ninetyDays), isFalse);
      expect(cachePolicyTightens(thirtyDays, off), isFalse);
      expect(cachePolicyTightens(oneGiB, oneGiB), isFalse);
      expect(cachePolicyTightens(off, off), isFalse);
    });
  });

  group('catalog, visibility, and search', () {
    test('File cache lives in Storage on phone and computer, independent of Cleaner, and is absent in browser', () {
      for (final where in [SettingsWhere.phone, SettingsWhere.computer]) {
        final sections = settingsSectionsOn(where);
        final storage = sections.firstWhere((s) => s.id == 'storage');
        final cache = sections.firstWhere((s) => s.id == 'file-cache');
        expect(settingsOwner(sections, 'file-cache'), 'storage');
        expect(cache.apart, isTrue);
        expect(settingsHere(storage, model), isTrue);
        expect(settingsHere(cache, model), isTrue);
      }

      // Independent of Cleaner plugin being switched off.
      final cleaner = PluginRegistry.instance.plugins.where((p) => p.id == 'cleaner').firstOrNull;
      if (cleaner != null) {
        app.set(PluginRegistry.switchKey(cleaner), 'off');
      }
      final sectionsWithoutCleaner = settingsSectionsOn(SettingsWhere.phone);
      final storage = sectionsWithoutCleaner.firstWhere((s) => s.id == 'storage');
      final cache = sectionsWithoutCleaner.firstWhere((s) => s.id == 'file-cache');
      expect(settingsHere(storage, model), isTrue);
      expect(settingsHere(cache, model), isTrue);

      // Absent in browser.
      Sms.browser = true;
      final browserSections = settingsSectionsOn(SettingsWhere.computer);
      final browserCache = browserSections.firstWhere((s) => s.id == 'file-cache');
      expect(settingsHere(browserCache, model), isFalse);
    });

    testWidgets('search indexes File cache settings and offstage construction triggers zero disk I/O', (tester) async {
      final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
      installSettingsStyles(sheet);
      final fake = _FakeFileCacheManager();
      final section = fileCacheSettings(manager: fake).single;

      late BuildContext ctx;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: GlacierTheme(
          sheet: sheet,
          attrs: const {'platform': 'mobile', 'theme': 'light'},
          child: SingleChildScrollView(
            child: Column(children: [
              Builder(builder: (c) {
                ctx = c;
                return const SizedBox.shrink();
              }),
              Offstage(offstage: true, child: FileCachePane(manager: fake)),
              TickerMode(enabled: false, child: FileCachePane(manager: fake)),
            ]),
          ),
        ),
      ));
      await tester.pump();

      final hits = searchSettings(ctx, model, settingsSections, 'file cache');
      expect(hits.map((h) => h.section.id), contains('file-cache'));
      final limitHits = searchSettings(ctx, model, settingsSections, 'size limit');
      expect(limitHits.any((h) => h.section.id == 'file-cache' && h.setting == 'Size limit'), isTrue);
      final streamHits = searchSettings(ctx, model, settingsSections, 'streamed videos');
      expect(streamHits.any((h) => h.section.id == 'file-cache' && h.setting == 'Parts of streamed videos and music'), isTrue);
      final expireHits = searchSettings(ctx, model, settingsSections, 'expire after');
      expect(expireHits.any((h) => h.section.id == 'file-cache' && h.setting == 'Expire after'), isTrue);

      // Constructing the section page for search and mounting offstage/inactive panes must not hit disk.
      expect(pageEntries(section.page(ctx, model)), isNotEmpty);
      expect(fake.inspectCalls, 0);
      expect(fake.limitsCalls, 0);
      expect(fake.cleared, isEmpty);
      expect(fake.configured, isEmpty);
    });
  });

  group('FileCachePane interactions', () {
    test('custom limits use GiB only for exact multiples', () {
      expect(fileCacheLimitLabel(3072), '3 GiB');
      expect(fileCacheLimitLabel(1536), '1536 MiB');
    });

    testWidgets('changing the cache manager discards the previous usage, limits and errors', (tester) async {
      final first = _FakeFileCacheManager(
        usage: const DiskUsage(downloads: 4200000, errors: 1),
        currentLimits: const CacheLimits(limitMiB: 1024),
      );
      await openPane(tester, first);
      expect(find.text('Some cached files could not be read.'), findsOneWidget);
      expect(find.text('1 GiB'), findsOneWidget);

      final second = _FakeFileCacheManager(usage: const DiskUsage(streams: 700000));
      await openPane(tester, second);
      expect(second.inspectCalls, 1);
      expect(keyed('cache-error'), findsNothing);
      expect(find.descendant(of: keyed('cache-total'), matching: find.text(fileSize(700000))), findsOneWidget);
      expect(find.descendant(of: keyed('cache-limit'), matching: find.text('Off')), findsOneWidget);
    });

    testWidgets('usage and policy can fail independently', (tester) async {
      final fake = _FakeFileCacheManager(currentLimits: const CacheLimits(days: 14))
        ..inspectError = StateError('unreadable directory');
      await openPane(tester, fake);
      expect(find.text('Could not read cache usage. Try refreshing.'), findsOneWidget);
      expect(find.text('14 days'), findsOneWidget);

      fake
        ..inspectError = null
        ..limitsError = const FormatException('bad policy');
      await press(tester, keyed('cache-refresh'));
      expect(find.text('Could not read cache limits. Try refreshing.'), findsOneWidget);
      expect(find.descendant(of: keyed('cache-total'), matching: find.text(fileSize(fake.usage.total))), findsOneWidget);
      expect(find.descendant(of: keyed('cache-expiry'), matching: find.text('Off')), findsOneWidget);
    });

    testWidgets('clearing zero bytes distinguishes errors, busy files and an empty cache', (tester) async {
      final fake = _FakeFileCacheManager();
      await openPane(tester, fake);
      Future<void> clearWith(DiskUsage result, String message) async {
        fake.onClear = (_) => result;
        await press(tester, keyed('cache-clear-downloads'));
        await selectText(tester, 'Clear downloaded files');
        expect(find.text(message), findsOneWidget);
      }

      await clearWith(const DiskUsage(downloads: 100, errors: 1), 'Some cached files could not be removed.');
      await clearWith(const DiskUsage(downloads: 100), 'Files currently in use were kept.');
      await clearWith(const DiskUsage(), 'Cache is already empty.');
    });

    testWidgets('cleanup errors leave the saved limit and remaining usage visible', (tester) async {
      final fake = _FakeFileCacheManager();
      await openPane(tester, fake);
      Future<void> apply(String limit, DiskUsage result, String message) async {
        fake.onConfigure = (_) => result;
        await press(tester, keyed('cache-limit'));
        await selectText(tester, limit);
        await selectText(tester, 'Apply limit');
        expect(find.text(message), findsOneWidget);
        expect(find.descendant(of: keyed('cache-limit'), matching: find.text(limit)), findsOneWidget);
        expect(find.descendant(of: keyed('cache-total'), matching: find.text(fileSize(result.total))), findsOneWidget);
      }

      await apply('1 GiB', const DiskUsage(downloads: 2000000, removed: 3700000, errors: 1),
          'Cache limit saved. Removed ${fileSize(3700000)}, but some cached files could not be removed.');
      await apply('256 MiB', const DiskUsage(downloads: 2000000, errors: 1),
          'Cache limit saved, but some cached files could not be removed.');
    });

    testWidgets('shows total and per-category usage, clear explanation, and stream safety cap', (tester) async {
      final fake = _FakeFileCacheManager(
        usage: const DiskUsage(downloads: 4200000, streams: 1500000),
        currentLimits: const CacheLimits(),
      );
      await openPane(tester, fake);

      expect(fake.inspectCalls, 1);
      expect(fake.limitsCalls, 1);
      expect(find.descendant(of: keyed('cache-total'), matching: find.text(fileSize(5700000))), findsOneWidget);
      expect(find.descendant(of: keyed('cache-downloads'), matching: find.text(fileSize(4200000))), findsOneWidget);
      expect(find.descendant(of: keyed('cache-streams'), matching: find.text(fileSize(1500000))), findsOneWidget);
      expect(find.descendant(of: keyed('cache-limit'), matching: find.text('Off')), findsOneWidget);
      expect(find.descendant(of: keyed('cache-expiry'), matching: find.text('Off')), findsOneWidget);
      expect(find.textContaining('does not delete messages or saved files'), findsOneWidget);
      expect(find.textContaining('opening them again may require a connection'), findsOneWidget);
      expect(find.textContaining('kept for 14 days at most, up to 1 GiB'), findsOneWidget);
    });

    testWidgets('manual clear per category requires confirmation and updates remaining usage', (tester) async {
      final fake = _FakeFileCacheManager(
        usage: const DiskUsage(downloads: 4200000, streams: 1500000),
      );
      await openPane(tester, fake);

      // Cancel downloads clear: no call.
      await press(tester, keyed('cache-clear-downloads'));
      expect(find.textContaining('Clear downloaded files from cache?'), findsOneWidget);
      await selectText(tester, 'Cancel');
      expect(fake.cleared, isEmpty);

      // Confirm downloads clear: clears downloads and refreshes totals.
      await press(tester, keyed('cache-clear-downloads'));
      await selectText(tester, 'Clear downloaded files');
      expect(fake.cleared, [DiskGroup.downloads]);
      expect(find.descendant(of: keyed('cache-downloads'), matching: find.text('0 B')), findsOneWidget);
      expect(find.descendant(of: keyed('cache-streams'), matching: find.text(fileSize(1500000))), findsOneWidget);
      expect(find.descendant(of: keyed('cache-total'), matching: find.text(fileSize(1500000))), findsOneWidget);

      // Confirm streams clear: clears streams and updates total to 0 B.
      await press(tester, keyed('cache-clear-streams'));
      expect(find.textContaining('Clear the parts of streamed videos and music'), findsOneWidget);
      await selectText(tester, 'Clear');
      expect(fake.cleared, [DiskGroup.downloads, DiskGroup.streams]);
      expect(find.descendant(of: keyed('cache-streams'), matching: find.text('0 B')), findsOneWidget);
      expect(find.descendant(of: keyed('cache-total'), matching: find.text('0 B')), findsOneWidget);
    });

    testWidgets('reports partial clear errors and hides raw exceptions on failure while refreshing usage', (tester) async {
      final fake = _FakeFileCacheManager(
        usage: const DiskUsage(downloads: 3000000, streams: 1000000),
      )..onClear = (group) => const DiskUsage(downloads: 500000, streams: 1000000, removed: 2500000, errors: 2);

      await openPane(tester, fake);
      await press(tester, keyed('cache-clear-downloads'));
      await selectText(tester, 'Clear downloaded files');

      expect(find.descendant(of: keyed('cache-downloads'), matching: find.text(fileSize(500000))), findsOneWidget);
      expect(find.descendant(of: keyed('cache-total'), matching: find.text(fileSize(1500000))), findsOneWidget);
      expect(find.descendant(of: keyed('cache-error'), matching: find.textContaining('some cached files could not be removed')), findsOneWidget);

      // Raw exception on clear must not leak to the UI and must refresh usage via inspect().
      fake
        ..onClear = null
        ..clearError = const FileSystemException('EACCES /private/var/secret/path')
        ..usage = const DiskUsage(downloads: 500000, streams: 900000);
      final inspectBefore = fake.inspectCalls;
      await press(tester, keyed('cache-clear-streams'));
      await selectText(tester, 'Clear');

      expect(fake.inspectCalls, inspectBefore + 1);
      expect(find.textContaining('FileSystemException'), findsNothing);
      expect(find.textContaining('EACCES'), findsNothing);
      expect(find.textContaining('/private/var/secret/path'), findsNothing);
      expect(find.descendant(of: keyed('cache-total'), matching: find.text(fileSize(1400000))), findsOneWidget);
      expect(find.descendant(of: keyed('cache-error'), matching: find.text('Some cached files could not be removed.')), findsOneWidget);
    });

    testWidgets('enabling or tightening quota and expiry confirms first; relaxing or disabling applies directly', (tester) async {
      final fake = _FakeFileCacheManager(
        usage: const DiskUsage(downloads: 5000000, streams: 1000000),
        currentLimits: const CacheLimits(),
      )..onConfigure = (limits) {
        if (limits.limitMiB == 1024) {
          return const DiskUsage(downloads: 2000000, streams: 1000000, removed: 3000000);
        }
        return const DiskUsage(downloads: 2000000, streams: 1000000);
      };
      await openPane(tester, fake);

      // Enabling quota (Off -> 1 GiB) asks confirmation; cancel leaves Off.
      await press(tester, keyed('cache-limit'));
      for (final label in ['Off', '256 MiB', '1 GiB', '2 GiB', '5 GiB']) {
        expect(find.text(label), findsWidgets);
      }
      await selectText(tester, '1 GiB');
      expect(find.textContaining('Apply this cache limit now?'), findsOneWidget);
      await selectText(tester, 'Cancel');
      expect(fake.configured, isEmpty);
      expect(find.descendant(of: keyed('cache-limit'), matching: find.text('Off')), findsOneWidget);

      // Confirm enabling 1 GiB: applies and refreshes usage.
      await press(tester, keyed('cache-limit'));
      await selectText(tester, '1 GiB');
      await selectText(tester, 'Apply limit');
      expect(fake.configured.single.limitMiB, 1024);
      expect(fake.configured.single.days, isNull);
      expect(find.descendant(of: keyed('cache-limit'), matching: find.text('1 GiB')), findsOneWidget);
      expect(find.descendant(of: keyed('cache-total'), matching: find.text(fileSize(3000000))), findsOneWidget);

      // Relaxing quota (1 GiB -> 5 GiB): applies directly without confirmation.
      await press(tester, keyed('cache-limit'));
      await selectText(tester, '5 GiB');
      expect(find.textContaining('Apply this cache limit now?'), findsNothing);
      expect(fake.configured.last.limitMiB, 5120);
      expect(find.descendant(of: keyed('cache-limit'), matching: find.text('5 GiB')), findsOneWidget);

      // Tightening quota (5 GiB -> 256 MiB): requires confirmation.
      await press(tester, keyed('cache-limit'));
      await selectText(tester, '256 MiB');
      expect(find.textContaining('Apply this cache limit now?'), findsOneWidget);
      await selectText(tester, 'Apply limit');
      expect(fake.configured.last.limitMiB, 256);

      // Enabling expiry (Off -> 30 days): requires confirmation.
      await press(tester, keyed('cache-expiry'));
      for (final label in ['Off', '7 days', '14 days', '30 days', '90 days']) {
        expect(find.text(label), findsWidgets);
      }
      await selectText(tester, '30 days');
      expect(find.textContaining('Apply this cache limit now?'), findsOneWidget);
      await selectText(tester, 'Apply limit');
      expect(fake.configured.last.limitMiB, 256);
      expect(fake.configured.last.days, 30);
      expect(find.descendant(of: keyed('cache-expiry'), matching: find.text('30 days')), findsOneWidget);

      // Disabling expiry (30 days -> Off): applies directly without confirmation.
      await press(tester, keyed('cache-expiry'));
      await selectText(tester, 'Off');
      expect(find.textContaining('Apply this cache limit now?'), findsNothing);
      expect(fake.configured.last.days, isNull);
      expect(find.descendant(of: keyed('cache-expiry'), matching: find.text('Off')), findsOneWidget);
    });

    testWidgets('initial load errors and configure errors hide raw exceptions and recover on refresh', (tester) async {
      final fake = _FakeFileCacheManager()
        ..inspectError = StateError('raw-inspect-boom')
        ..limitsError = const FormatException('raw-json-boom');

      await openPane(tester, fake);
      expect(find.textContaining('raw-inspect-boom'), findsNothing);
      expect(find.textContaining('raw-json-boom'), findsNothing);
      expect(find.descendant(of: keyed('cache-error'), matching: find.text('Could not read file cache details. Try refreshing.')), findsOneWidget);

      // Recover via refresh button.
      fake
        ..inspectError = null
        ..limitsError = null
        ..usage = const DiskUsage(downloads: 2000000, streams: 500000)
        ..currentLimits = const CacheLimits(limitMiB: 2048, days: 14);
      await press(tester, keyed('cache-refresh'));
      expect(keyed('cache-error'), findsNothing);
      expect(find.descendant(of: keyed('cache-total'), matching: find.text(fileSize(2500000))), findsOneWidget);
      expect(find.descendant(of: keyed('cache-limit'), matching: find.text('2 GiB')), findsOneWidget);
      expect(find.descendant(of: keyed('cache-expiry'), matching: find.text('14 days')), findsOneWidget);

      // Configure failure hides raw exception and preserves persisted policy.
      fake.configureError = StateError('raw-write-boom');
      await press(tester, keyed('cache-limit'));
      await selectText(tester, 'Off');
      expect(find.textContaining('raw-write-boom'), findsNothing);
      expect(find.descendant(of: keyed('cache-error'), matching: find.text('Could not save cache settings. Try again.')), findsOneWidget);
      expect(find.descendant(of: keyed('cache-limit'), matching: find.text('2 GiB')), findsOneWidget);
    });

    testWidgets('uses active localization catalog when translations are loaded', (tester) async {
      Words.instance.setForTest('fr', {
        'Cache usage': 'Utilisation du cache',
        'Total cached': 'Total en cache',
        'Automatic cleanup': 'Nettoyage automatique',
        'Size limit': 'Limite de taille',
        'Expire after': 'Expirer après',
        'Off': 'Désactivé',
      });
      final fake = _FakeFileCacheManager();
      await openPane(tester, fake);

      expect(find.text('UTILISATION DU CACHE'), findsOneWidget);
      expect(find.text('Total en cache'), findsOneWidget);
      expect(find.text('Limite de taille'), findsOneWidget);
      expect(find.text('Expirer après'), findsOneWidget);
      expect(find.text('Désactivé'), findsNWidgets(2));
    });
  });
}
