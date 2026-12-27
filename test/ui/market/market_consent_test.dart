// The sheet that asks before a marketplace plugin is added (lib/ui/market/market_consent.dart): its colour is taken
// from the plugin's icon, and its buttons stay in reach on a small phone.

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/ui/market/market_consent.dart';
import 'package:ghost_messaging/ui/market/try_pack.dart';

import '../../support/list_harness.dart';
import '../../support/market_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Opaque purple 64px PNG, with no metadata.
  PluginPack purple() => billsPack(
    icon: base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAeklEQVR4nO3PUQkAIBTAwBfNHKY2kiH8OITBAtxmr/N1wwUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWPHYBzRShS3D+rPgAAAAASUVORK5CYII=',
    ),
  );

  test('the PNG can supply an accent different from the declared amber hue', () async {
    final pack = purple();
    expect(pack.hue, 'amber');
    final color = await pluginIconHue(pack.icon!);
    expect(HSLColor.fromColor(color!).hue, closeTo(251, 2));
    expect(await pluginIconHue(brokenPng()), isNull);
    expect(await pluginIconHue(billsIcon), isNull, reason: 'The white glyph uses the tile color');
  });

  testWidgets('a reused consent card repaints when a new plugin supplies its own color', (t) async {
    final selection = ValueNotifier(billsPack(noIcon: true));
    addTearDown(selection.dispose);
    await pumpScreen(
      t,
      await loadSheet(t),
      ValueListenableBuilder(
        valueListenable: selection,
        builder: (_, pack, _) => MarketConsent(
          pack: pack,
          plugin: PackPlugin(pack, source: PluginSource.reviewed),
        ),
      ),
      AppState(),
    );
    CustomPainter rings() => t
        .widgetList<Positioned>(find.descendant(of: find.byType(MarketConsent), matching: find.byType(Positioned)))
        .map((p) => p.child)
        .whereType<CustomPaint>()
        .first
        .painter!;
    expect(find.text('Reviewed by Uplink'), findsOneWidget);
    expect(find.byKey(const ValueKey('market-consent-dev')), findsNothing);
    final before = rings();
    selection.value = purple();
    await settle(t);
    for (var i = 0; i < 100 && !rings().shouldRepaint(before); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
    final after = rings();
    expect(after.shouldRepaint(before), isTrue);
    expect(after.shouldRepaint(after), isFalse);
    selection.value = billsPack(noIcon: true);
    await settle(t);
    expect(rings().shouldRepaint(before), isFalse);
  });

  testWidgets('a preview of an unsupported plugin reports its error without installing anything', (t) async {
    const unsupported = PluginPack(
      id: 'local',
      name: 'Local',
      version: '1.0.0',
      tagline: '',
      description: '',
      hue: 'amber',
      shelf: 'unknown',
      labels: [],
    );
    await pumpScreen(
      t,
      await loadSheet(t),
      const SingleChildScrollView(child: TryPackSection(unsupported, keyPrefix: 'preview-')),
      AppState(),
    );
    await t.enterText(
      find.descendant(of: find.byKey(const ValueKey('preview-try-text')), matching: find.byType(EditableText)),
      'Sample',
    );
    await t.tap(find.byKey(const ValueKey('preview-try')));
    await settle(t);
    expect(find.textContaining("It couldn't be tried"), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  for (final desktop in [true, false]) {
    testWidgets('Spotlight keeps consent actions visible on ${desktop ? "desktop" : "phone"}', (tester) async {
      final pack = billsPack();
      final plugin = PackPlugin(pack, source: PluginSource.reviewed);
      final size = desktop ? const Size(800, 850) : const Size(360, 600);
      const key = ValueKey('open');
      await pumpScreen(
        tester,
        await loadSheet(tester),
        const SizedBox(key: key),
        AppState(),
        size: size,
        theme: 'dark',
        platform: desktop ? 'desktop' : 'mobile',
      );
      final answer = showMarketConsent(tester.element(find.byKey(key)), pack: pack, plugin: plugin);
      await settle(tester);
      expect(find.text('Not now').hitTestable(), findsOneWidget);
      expect(find.text('Add Bills').hitTestable(), findsOneWidget);
      final before = tester.getCenter(find.text('Add Bills'));
      await tester.ensureVisible(find.text('WHAT CHANGES'));
      await settle(tester);
      expect(tester.getCenter(find.text('Add Bills')), before);
      await tester.tap(find.text('Not now'));
      await settle(tester);
      expect(await answer, isFalse);
    });
  }
}
