import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/appearance/custom_theme.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/packs/resource_pack.dart';
import 'package:ghost_messaging/ui/look/look_picker.dart';
import 'package:ghost_messaging/ui/settings/settings.dart' show SettingsSectionScreen;
import 'package:glacier/glacier.dart';

import '../support/list_harness.dart';

/// Settings › Appearance with packs under every look: the four looks in the picker, and Textures under each
/// (lib/ui/look/resource_packs_ui.dart). What a look and a pack are is test/themes_test.dart's; how a resource pack is
/// fetched and kept is test/packs/resource_pack_test.dart's. Nothing here is fetched from anywhere.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => call.method == 'prefs' ? <String, String>{} : null);
  });
  tearDown(() => ResourcePacks.instance = ResourcePacks());

  Finder row(String id) => find.byKey(ValueKey('pack-$id'));
  Future<void> press(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pump();
    await tester.tap(what);
    await settle(tester);
  }

  Future<AppState> appearance(WidgetTester tester, AppState app) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const SettingsSectionScreen('appearance'), app, size: const Size(412, 4000));
    await press(tester, find.byKey(const ValueKey('settings-part-manage-looks')));
    return app;
  }

  /// The words on [id]'s row.
  List<String> words(WidgetTester tester, String id) =>
      [for (final e in find.descendant(of: row(id), matching: find.byType(Text)).evaluate()) (e.widget as Text).data ?? ''];

  testWidgets('a saved look offers its menu without applying on hold, applies on tap and can be removed', (tester) async {
    const dusk = CustomTheme(
      name: 'Dusk',
      dark: true,
      paper: Color(0xFF101418),
      surface: Color(0xFF1C222B),
      ink: Color(0xFFE6EAF0),
      accent: Color(0xFF7AA2F7),
    );
    final app = AppState()..setLook(Look.ghost);
    CustomTheme.save(app, dusk);
    CustomTheme.chooseLook(app, Look.ghost);
    await appearance(tester, app);
    final tile = find.byKey(ValueKey('own-look-${dusk.code}'));
    expect(tester.widget<GlacierPressable>(tile).semanticLabel, 'Dusk');
    await tester.ensureVisible(tile);
    await tester.longPress(tile);
    await settle(tester);
    expect(find.text('Copy its code to share'), findsOneWidget);
    expect(CustomTheme.used(app), isNull);
    Navigator.of(tester.element(find.text('Copy its code to share'))).pop();
    await settle(tester);
    await press(tester, tile);
    expect(CustomTheme.used(app), dusk);
    expect(tester.widget<GlacierPressable>(tile).semanticLabel, 'Dusk, chosen');
    await press(tester, tile);
    await press(tester, find.text('Remove').last);
    expect(CustomTheme.saved(app), isEmpty);
    expect(CustomTheme.used(app), isNull);
    expect(tile, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('the picker offers the colour themes and rings Uplink while its pack is in use', (tester) async {
    final app = await appearance(tester, AppState()..setLook(Look.ghost));
    final picker = find.byType(LookPicker);
    List<String> names() => [for (final e in find.descendant(of: picker, matching: find.byType(Text)).evaluate()) (e.widget as Text).data ?? '']
        .where((w) => w != 'Free?' && w != 'Yes!')
        .toList();
    // The tile ringed, by what it tells a screen reader.
    String ringed() => [
          for (final e in find.descendant(of: picker, matching: find.byType(GlacierPressable)).evaluate())
            if ((e.widget as GlacierPressable).semanticLabel case final String label when label.endsWith(', chosen')) label.substring(0, label.length - ', chosen'.length),
        ].join(' + ');
    const builtIns = ['Uplink', 'Porcelain', 'Surroundings', 'Pool Tile', 'Black Cherry', 'Rose', 'Orbit', 'Sharp'];
    expect(names(), builtIns, reason: 'no Mist, Lamplight or Phosphor among the looks');
    expect(ringed(), 'Uplink');
    // The look the tile named [label] is drawn in.
    Look tile(String label) {
      final pressable = find.ancestor(of: find.descendant(of: picker, matching: find.text(label)), matching: find.byType(GlacierPressable)).first;
      return tester.widget<LookPreview>(find.descendant(of: pressable, matching: find.byType(LookPreview))).look;
    }

    expect(tile('Uplink'), Look.ghost);

    // Lamplight, from Textures: Uplink is still the look ringed, and its tile is Lamplight's page.
    await press(tester, row('lamplight'));
    expect(app.look, Look.lamplight);
    expect(names(), builtIns);
    expect(ringed(), 'Uplink');
    expect(tile('Uplink'), Look.lamplight);

    // Sharp, then Uplink again from the picker: back in Lamplight, where it was left.
    await press(tester, find.descendant(of: picker, matching: find.text('Sharp')));
    expect(app.look, Look.sharp);
    expect(ringed(), 'Sharp');
    expect(tile('Uplink'), Look.lamplight, reason: 'the tile shows what pressing it gives');
    await press(tester, find.descendant(of: picker, matching: find.text('Uplink')));
    expect(app.look, Look.lamplight);
  });

  testWidgets('Textures under Uplink: its own, Mist and Lamplight, the one in use ticked', (tester) async {
    final app = await appearance(tester, AppState()..setLook(Look.ghost));
    expect(find.text('TEXTURES'), findsOneWidget);
    expect(words(tester, 'none').first, 'Uplink');
    expect(words(tester, 'mist').first, 'Mist');
    expect(words(tester, 'lamplight').first, 'Lamplight');
    expect(find.byKey(const ValueKey('pack-get')), findsNothing, reason: 'the hub is Runestone\'s');
    bool ticked(String id) => _ticked(row(id));
    expect([ticked('none'), ticked('mist'), ticked('lamplight')], [true, false, false]);

    await press(tester, row('mist'));
    expect([app.look, app.bubble], [Look.mist, 'theme']);
    expect([ticked('none'), ticked('mist'), ticked('lamplight')], [false, true, false]);
    Navigator.of(tester.element(find.byType(LookPicker))).pop();
    await settle(tester);
    expect(find.textContaining('Mist is always light'), findsOneWidget, reason: 'Theme says why it offers no choice');

    await press(tester, find.byKey(const ValueKey('settings-part-manage-looks')));
    await press(tester, row('lamplight'));
    expect(app.look, Look.lamplight);
    Navigator.of(tester.element(find.byType(LookPicker))).pop();
    await settle(tester);
    expect(find.textContaining('Lamplight is always dark'), findsOneWidget);
    await press(tester, find.byKey(const ValueKey('settings-part-manage-looks')));

    await press(tester, row('none'));
    expect([app.look, app.bubble], [Look.ghost, 'white']);
    expect([ticked('none'), ticked('mist'), ticked('lamplight')], [true, false, false]);
  });

  testWidgets('a retired Runestone choice restores Uplink textures and preserves the saved resource pack', (tester) async {
    final app = AppState()
      ..set(Look.pref, 'runestone')
      ..set(ResourcePacks.pref, 'old-stone');
    Look.settle(app);
    await appearance(tester, app);
    expect(app.look, Look.ghost);
    expect(words(tester, 'none').first, 'Uplink');
    expect(_ticked(row('none')), isTrue);
    expect(row('old-stone'), findsNothing);
    expect(row('get'), findsNothing);
    await press(tester, row('mist'));
    expect(app.look, Look.mist);
    expect(app.choice(ResourcePacks.pref, ''), 'old-stone');
  });

  testWidgets('Textures under Sharp: the look\'s own, and a line that no pack has been made yet', (tester) async {
    await appearance(tester, AppState()..setLook(Look.sharp));
    expect(words(tester, 'none').first, 'Sharp');
    expect(find.text('Nobody has made a pack for Sharp yet.'), findsOneWidget);
    expect([row('mist'), row('lamplight'), find.byKey(const ValueKey('pack-get'))].map((f) => f.evaluate().length), [0, 0, 0]);
  });
}

/// Whether the row at [row] shows its tick: the check drawn as its value.
bool _ticked(Finder row) => find.descendant(of: row, matching: find.byWidgetPredicate((w) => w is AppIcon && w.icon == Lucide.check)).evaluate().isNotEmpty;
