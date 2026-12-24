// Three small drawing rules: Settings' icons are all different, app scale keeps a fold and a camera cutout where they
// are, and a shared relay's size is worded right (lib/ui/network/host_relay_public.dart).
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:uplink_plugin_sdk/plugin_icon.dart';
import 'package:ghost_messaging/kit/settings_icons.dart';
import 'package:ghost_messaging/relay_host/public_share.dart';
import 'package:ghost_messaging/ui/common/app_scale.dart';
import 'package:ghost_messaging/ui/network/host_relay_public.dart';

import '../../support/list_harness.dart';
import '../../support/settings_actions.dart';

void main() {
  testWidgets('settings glyphs draw distinct marks with consistent dimensions and preserve custom artwork', (tester) async {
    const ink = Color(0xFF375471);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: Wrap(
          children: [for (final glyph in SettingsGlyph.values) SettingsIcon(glyph, key: ValueKey(glyph), size: 22, color: ink)],
        ),
      ),
    );
    final rendered = <SettingsGlyph, LucideIcon>{};
    for (final glyph in SettingsGlyph.values) {
      final mark = find.descendant(of: find.byKey(ValueKey(glyph)), matching: find.byType(AppIcon));
      final icon = tester.widget<AppIcon>(mark);
      rendered[glyph] = icon.icon;
      expect(tester.getSize(mark), const Size.square(22), reason: glyph.name);
      expect(icon.color, ink);
      expect(icon.strokeWidth, glyph == SettingsGlyph.arrowLeft ? 2.4 : 2);
    }
    expect(rendered.values.toSet(), hasLength(SettingsGlyph.values.length));
    expect(rendered[SettingsGlyph.hardDriveDownload], same(Lucide.hardDriveDownload));
    expect(rendered[SettingsGlyph.hardDriveUpload], same(Lucide.hardDriveUpload));
    expect(rendered[SettingsGlyph.puzzle], same(pluginIcon));
    expect(rendered[SettingsGlyph.volume], same(Lucide.volume2));
    expect(rendered[SettingsGlyph.contact], same(Lucide.contactRound));
    expect(rendered[SettingsGlyph.users], same(Lucide.users));
  });

  testWidgets('a foldable hinge and camera cutout stay aligned to the same window coordinates under app scale', (tester) async {
    const features = [
      DisplayFeature(bounds: Rect.fromLTWH(390, 0, 20, 600), type: DisplayFeatureType.hinge, state: DisplayFeatureState.postureHalfOpened),
      DisplayFeature(bounds: Rect.fromLTWH(100, 0, 36, 25), type: DisplayFeatureType.cutout, state: DisplayFeatureState.unknown),
    ];
    const marker = ValueKey('scaled');
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(800, 600), displayFeatures: features),
        child: AppScale(child: SizedBox.expand(key: marker)),
      ),
    );
    final context = tester.element(find.byKey(marker));
    final scaled = MediaQuery.displayFeaturesOf(context);
    final factor = AppScale.of(context);
    expect(factor, greaterThan(1));
    expect(scaled, hasLength(features.length));
    for (final (i, f) in scaled.indexed) {
      expect(f.type, features[i].type);
      expect(f.state, features[i].state);
      expect((f.bounds.topLeft * factor - features[i].bounds.topLeft).distance, lessThan(.001));
      expect((f.bounds.bottomRight * factor - features[i].bounds.bottomRight).distance, lessThan(.001));
    }
  });

  testWidgets('the relay public share line rounds up a partial KB and switches units at the GB boundary', (tester) async {
    ListPhone([]).install();
    for (final (bytes, label) in [(1, '1 KB'), (1025, '2 KB'), (1 << 20, '1.0 MB'), (1 << 30, '1.0 GB'), (3 << 29, '1.5 GB')]) {
      await drawSettings(
        tester,
        ListView(
          children: [
            PublicShareLine(
              view: PublicShareView(state: 'public', bytes: bytes),
            ),
          ],
        ),
      );
      expect(find.text('Sharing · $label kept for everyone'), findsOneWidget);
    }
  });
}
