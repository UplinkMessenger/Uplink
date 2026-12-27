// Choosing a look in Appearance (lib/ui/look/theme_picker.dart, lib/appearance/looks.dart), and what each shipped look sets.
// Checks that text stays readable, that Orbit is the look at first, and that saved choices come back.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/appearance/accent.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/custom_theme.dart';
import 'package:ghost_messaging/kit/graphite.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/look/theme_picker.dart';
import 'package:glacier/glacier.dart';

import '../../studio/color_studies.dart';
import '../../support/list_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('theme previews reuse their resolved styles only within the same sheet and reading direction', (tester) async {
    final sheet = await loadSheet(tester);
    final app = AppState();
    Future<CustomPainter> preview(TokenSheet source, TextDirection direction) async {
      await pumpScreen(tester, source, SingleChildScrollView(child: ThemePicker(app: app)), app, direction: direction);
      final option = find.byKey(ValueKey('theme-${Look.rose.name}'));
      final clip = find.descendant(of: option, matching: find.byType(ClipRRect));
      final sample = find.descendant(of: clip, matching: find.byType(CustomPaint));
      return tester.widget<CustomPaint>(sample).painter!;
    }
    final first = await preview(sheet, TextDirection.ltr);
    app.setLook(Look.rose);
    expect(await preview(sheet, TextDirection.ltr), same(first));
    expect(await preview(sheet, TextDirection.rtl), isNot(same(first)));
    expect(await preview(TokenSheet.kept(sheet.rules), TextDirection.ltr), isNot(same(first)));
  });

  testWidgets('Pool Tile keeps the circle icons readable on its cobalt rail', (tester) async {
    final base = await loadSheet(tester);
    final page = Tokens.root(base, attrs: Look.poolTile.attrs(platform: 'desktop'));
    final rail = page.child(classes: {'app-side', 'app-rail'});
    for (final hue in ['indigo', 'blue', 'purple', 'red', 'green', 'graphite']) {
      final icon = rail.child(attrs: {'hue': hue}, classes: {'circle-face'});
      final background = Color.alphaBlend(settingsHueWash(icon), rail.color('app-paper'));
      expect(contrast(settingsHue(icon), background), greaterThanOrEqualTo(3), reason: hue);
    }
  });

  test('Uplink starts in Orbit and honors saved looks and bubble colors', () {
    final state = AppState();
    expect(state.theme, 'dark');
    expect(state.look, Look.orbit);
    expect(state.bubble, 'theme');
    expect(ghostAttrs(state, 'desktop')['theme-preset'], 'orbit');
    expect(ghostAttrs(state, 'desktop')['theme'], 'dark');
    state.setTheme('light');
    expect(state.look, Look.ghost);
    expect(state.bubble, 'white');
    state.setTheme('dark');
    expect(state.look, Look.orbit);
    state.setLook(Look.ghost);
    expect(state.choice(Look.pref, ''), 'ghost');
    expect(state.look, Look.ghost);
    expect(state.bubble, 'white');
    state.setLook(Look.porcelain);
    state.setBubble('pink');
    expect(state.look, Look.porcelain);
    expect(state.bubble, 'pink');
    expect(ghostAttrs(AppState(), 'mobile')['theme-preset'], 'orbit');
  });

  testWidgets('system dark mode selects Orbit until a preset is chosen', (tester) async {
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    final app = AppState();
    await tester.pumpWidget(AppScope(
      state: app,
      child: Builder(builder: (context) => Text(AppState.of(context).look.name, textDirection: TextDirection.ltr)),
    ));
    expect(find.text('orbit'), findsOneWidget);
    app.setTheme('system');
    await tester.pump();
    expect(find.text('ghost'), findsOneWidget);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pump();
    expect(find.text('orbit'), findsOneWidget);
    expect(app.bubble, 'theme');
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pump();
    expect(find.text('ghost'), findsOneWidget);
    app.setLook(Look.ghost);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pump();
    expect(find.text('ghost'), findsOneWidget);
  });

  testWidgets('Orbit keeps flat reading surfaces legible on both layouts', (tester) async {
    final base = await loadSheet(tester);
    for (final platform in ['desktop', 'mobile']) {
      final page = Tokens.root(base, attrs: Look.orbit.attrs(platform: platform, theme: 'light'));
      final side = page.child(classes: {'app-side'});
      final rail = page.child(classes: {'app-side', 'app-rail'});
      expect(page.isDark && page.graphite, isTrue);
      expect(side.rowMark(true, 8), isNull);
      expect(page.color('glacier-bg').toARGB32(), 0xff121418);
      expect(side.color('glacier-bg').toARGB32(), 0xff0d0f12);
      expect(rail.color('glacier-bg').toARGB32(), 0xff08090b);
      final line = page.color('app-rule');
      expect(line.a, closeTo(.035, .002));
      for (final scope in [page, side]) {
        expect(scope.controlRule.a, closeTo(.07, .002));
      }
      expect(page.len('glacier-hairline'), 1);
      expect(page.color('app-graphite-edge'), line);
      expect(page.color('app-card-rule'), line);
      expect(rail.color('app-rail-rule'), line);
      for (final scope in [page, side, page.child(classes: {'settingsGraphiteList'})]) {
        expect(scope.color('app-rule'), line);
        expect(scope.color('glacier-border-subtle'), line);
      }
      expect(page.color('app-graphite-compose').toARGB32(), 0xff1d2128);
      expect(page.color('app-bubble-mine').toARGB32(), 0xff33465f);
      for (final token in ['app-accent', 'app-pair-fill', 'glacier-focus-ring']) {
        expect(page.color(token).toARGB32(), 0xfff0f6ff, reason: '$platform $token');
      }
      expect(contrast(page.color('app-on-accent'), page.color('app-accent')), greaterThanOrEqualTo(4.5));
      for (final surface in [page, side, rail]) {
        final paper = surface.color('glacier-bg');
        for (final ink in ['app-ink', 'app-ink-2', 'app-ink-3']) {
          expect(contrast(surface.color(ink), paper), greaterThanOrEqualTo(4.5), reason: '$platform $ink');
        }
      }
      expect(contrast(page.color('app-on-bubble-mine'), page.color('app-bubble-mine')), greaterThanOrEqualTo(4.5));
      expect(contrast(page.color('app-on-pair-fill'), page.color('app-pair-fill')), greaterThanOrEqualTo(4.5));
      expect(contrast(page.color('app-ink'), page.color('app-bubble-theirs')), greaterThanOrEqualTo(4.5));
      expect(contrast(page.color('app-ink-3'), page.color('app-graphite-compose')), greaterThanOrEqualTo(4.5));
      expect(contrast(side.color('app-ink'), side.selection), greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('shipped themes match the selected studies across panes and chat surfaces', (tester) async {
    final base = await loadSheet(tester);
    for (final look in Look.themes.skip(1).where((look) => look != Look.orbit)) {
      final study = studies.singleWhere((s) => s.name == look.after);
      final source = study.apply(base);
      for (final platform in ['desktop', 'mobile']) {
        final original = Tokens.root(source, attrs: study.attributes(platform));
        final page = Tokens.root(base, attrs: look.attrs(platform: platform));
        expect(page.isDark, original.isDark);
        expect(page.graphite, isTrue);
        void compare(Tokens app, Tokens reference, List<String> names) {
          for (final name in names) {
            expect(
              app.color(name).toARGB32(),
              reference.color(name).toARGB32(),
              reason: '${look.name} $platform ${app.classes} $name',
            );
          }
        }

        for (final classes in const <Set<String>>[
          {},
          {'app-side'},
          {'app-side', 'app-rail'},
          {'settingsGraphiteList'},
          {'settingsGraphiteDetail'},
        ]) {
          final app = classes.isEmpty ? page : page.child(classes: classes);
          final reference = classes.isEmpty ? original : original.child(classes: classes);
          compare(app, reference, [
            'glacier-bg',
            'app-paper',
            'app-paper-2',
            'app-paper-3',
            'app-ink',
            'app-ink-2',
            'app-ink-3',
            'app-rule',
            'glacier-focus-ring',
          ]);
        }
        compare(page, original, [
          'app-bubble-mine',
          'app-on-bubble-mine',
          'app-bubble-theirs',
          'app-received-stroke',
          'app-sent-stroke',
          'app-graphite-compose',
          'app-graphite-edge',
          'app-graphite-aside',
          'app-graphite-unread',
          'app-graphite-count',
          'app-graphite-selection',
          'app-selection-stroke',
          'app-card-rule',
          'app-accent',
          'app-on-accent',
          if (study.rows != Mark.none) 'app-row-stroke',
        ]);
        for (final name in [
          'app-row-mark',
          if (look != Look.surroundings) 'app-selection-mark',
          'app-settings-group',
          'app-compose-shape',
          'app-compose-radius',
        ]) {
          expect(page.raw(name), original.raw(name), reason: '${look.name} $name');
        }
        expect(page.raw('app-selection-mark'), isNot('bar'));
        expect(page.number('glacier-radius-scale'), study.round);
      }
    }
  });

  for (final (platform, size) in [('desktop', const Size(850, 780)), ('mobile', const Size(390, 844))]) {
    testWidgets('Appearance switches themes live and restores each choice on $platform', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      ListPhone([]).install();
      final app = AppState()
        ..setBubble('green')
        ..setTheme('light');
      final sheets = (await tester.runAsync(AccentSheets.load))!;
      installSettingsStyles(sheets.base);
      final frame = GlobalKey();
      final shots = Platform.environment['THEME_PICKER_SHOTS'] == '1';
      if (shots) {
        await tester.runAsync(() async {
          await (FontLoader('Inter Variable')..addFont(rootBundle.load('assets/fonts/InterVariable-latin.ttf'))).load();
          await (FontLoader('Ghost Emoji Noto')..addFont(rootBundle.load('assets/emoji/NotoColor.ttf'))).load();
        });
      }
      await tester.pumpWidget(
        AppScope(
          state: app,
          child: WidgetsApp(
            color: const Color(0xff151515),
            debugShowCheckedModeBanner: false,
            builder: (_, _) => ListenableBuilder(
              listenable: app,
              builder: (context, child) => GlacierTheme(
                attrs: ghostAttrs(app, platform),
                sheet: sheets.of(app),
                typography: ghostTypography('noto'),
                child: InkOverrides(
                  child: GlacierToastProvider(
                    child: RepaintBoundary(key: frame, child: const SettingsSectionScreen('look')),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      Finder option(Look look) => find.byKey(ValueKey('theme-${look.name}'));
      expect(Look.themes.map((look) => look.themeLabel), [
        'Graphite',
        'Porcelain',
        'Surroundings',
        'Pool Tile',
        'Black Cherry',
        'Rose',
        'Orbit',
      ]);
      for (final look in [...Look.themes, Look.ghost]) {
        expect(option(look).hitTestable(), findsOneWidget);
        await tester.tap(option(look));
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(app.look, look);
        final t = tester.element(find.byType(ThemePicker)).tokens;
        expect(t.isDark, look.dark);
        expect(t.graphite, isTrue);
        expect(tester.widget<GlacierPressable>(option(look)).selected, isTrue);
        expect(app.bubble, look == Look.ghost ? 'green' : 'theme');
        final loaded = AppState();
        await loaded.load();
        expect(loaded.look, look);
        expect(ghostAttrs(loaded, platform), ghostAttrs(app, platform));
        expect(loaded.bubble, app.bubble);
        if (shots) {
          final boundary = frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            await File('build/theme-${look.name}-$platform.png').writeAsBytes(bytes!.buffer.asUint8List());
          });
        }
      }
      expect(app.theme, 'dark');
      final graphite = tester.element(find.byType(ThemePicker)).tokens.rootTokens;
      expect(graphite.attrs.containsKey('theme-preset'), isFalse);
      if (platform == 'desktop') expect(graphite.color('app-paper').toARGB32(), 0xff151515);
      const own = CustomTheme(
        name: 'Night',
        dark: true,
        paper: Color(0xff101418),
        surface: Color(0xff1c222b),
        ink: Color(0xffe6eaf0),
        accent: Color(0xff7aa2f7),
      );
      CustomTheme.save(app, own);
      await settle(tester);
      await tester.tap(option(Look.rose));
      await settle(tester);
      expect(CustomTheme.used(app), isNull);
      expect(CustomTheme.saved(app), [own]);
      expect(app.look, Look.rose);
      app.setBubble('blue');
      await settle(tester);
      await tester.tap(option(Look.rose));
      await settle(tester);
      expect(app.bubble, 'blue');
      expect(tester.element(option(Look.rose)).tokens.color('app-accent').toARGB32(), 0xff0a84ff);
      await tester.tap(find.text('Use system theme'));
      await settle(tester);
      expect(app.look, Look.ghost);
      expect(app.theme, 'system');
      expect(app.bubble, 'blue');
      expect(app.choice(Look.pref, ''), isEmpty);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await settle(tester);
      expect(tester.widget<GlacierPressable>(option(Look.orbit)).selected, isTrue);
      expect(app.bubble, 'blue');
      expect(tester.element(option(Look.orbit)).tokens.color('app-paper').toARGB32(), 0xff121418);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await settle(tester);
      expect(tester.widget<GlacierPressable>(option(Look.orbit)).selected, isFalse);
      expect(app.theme, 'system');
    });
  }
}
