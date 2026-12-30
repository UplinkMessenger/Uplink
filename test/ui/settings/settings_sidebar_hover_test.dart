// Hovering rows in the Settings sidebar must stay isolated to the hovered row so
// section headings (such as "APP & CONNECTIONS") never repaint or jitter on hover.
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/plugins/settings.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';

import '../../support/hover.dart';
import '../../support/list_harness.dart';

class _PaintCounter extends SingleChildRenderObjectWidget {
  const _PaintCounter({required this.onPaint, required super.child});
  final VoidCallback onPaint;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPaintCounter(onPaint);

  @override
  void updateRenderObject(BuildContext context, _RenderPaintCounter renderObject) => renderObject.onPaint = onPaint;
}

class _RenderPaintCounter extends RenderProxyBox {
  _RenderPaintCounter(this.onPaint);
  VoidCallback onPaint;

  @override
  void paint(PaintingContext context, Offset offset) {
    onPaint();
    super.paint(context, offset);
  }
}

void main() {
  List<SettingsSection> sidebarSections() => [
    SettingsSection(id: 'you', label: 'Profile & account', icon: const AppIcon(Lucide.userRound), hue: 'graphite', group: 'me', page: (_, _) => []),
    SettingsSection(id: 'presence', label: 'Presence', icon: const AppIcon(Lucide.userRound), hue: 'graphite', group: 'me', page: (_, _) => []),
    SettingsSection(id: 'conversations', label: 'Messages', icon: const AppIcon(LucideMore.messageCircle), hue: 'blue', group: 'preferences', page: (_, _) => []),
    SettingsSection(id: 'alerts', label: 'Notifications & sounds', icon: const AppIcon(Lucide.bell), hue: 'amber', group: 'preferences', page: (_, _) => []),
    SettingsSection(id: 'voice', label: 'Voice & video', icon: const AppIcon(Lucide.bell), hue: 'cyan', group: 'preferences', page: (_, _) => []),
    SettingsSection(id: 'look', label: 'Appearance', icon: const AppIcon(Lucide.palette), hue: 'purple', group: 'preferences', page: (_, _) => []),
    SettingsSection(id: 'local', label: 'Local AI', icon: const AppIcon(Lucide.bell), hue: 'green', group: 'preferences', page: (_, _) => []),
    SettingsSection(id: 'security', label: 'Privacy & security', icon: const AppIcon(Lucide.shieldCheck), hue: 'green', group: 'system', page: (_, _) => []),
    SettingsSection(id: 'storage', label: 'Storage', icon: const AppIcon(Lucide.trash2), hue: 'teal', group: 'system', page: (_, _) => []),
    SettingsSection(id: 'devices', label: 'Devices & chat apps', icon: const AppIcon(Lucide.link), hue: 'rose', group: 'system', page: (_, _) => []),
    SettingsSection(id: 'network', label: 'Routes & VPN', icon: const AppIcon(Lucide.route), hue: 'indigo', group: 'system', page: (_, _) => []),
    SettingsSection(id: 'about-app', label: 'General', icon: const AppIcon(Lucide.slidersHorizontal), hue: 'blue', group: 'system', page: (_, _) => []),
    SettingsSection(id: 'plugin-power', label: 'Power Typing', icon: const SizedBox.square(dimension: 18), hue: 'purple', group: pluginPagesGroup, page: (_, _) => []),
  ];

  testWidgets('hovering sidebar rows does not repaint SettingsList or section headings', (tester) async {
    ListPhone(const []).install();
    final app = AppState()..setTheme('dark');
    final model = SettingsModel(app);
    addTearDown(model.dispose);
    var listPaints = 0;
    await pumpScreen(
      tester,
      await loadSheet(tester),
      RepaintBoundary(
        key: const ValueKey('page'),
        child: ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(9, 0, 9, 24),
          children: [
            _PaintCounter(
              onPaint: () => listPaints++,
              child: SettingsList(model: model, sections: sidebarSections(), beside: true, chosen: 'about-app'),
            ),
          ],
        ),
      ),
      app,
      platform: 'desktop',
      theme: 'dark',
      size: const Size(340, 1000),
    );
    await settle(tester);

    Future<int> brightnessAt(Offset point) async {
      final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('page')));
      return (await tester.runAsync(() async {
        final image = await box.toImage();
        final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        final green = data.getUint8((point.dy.round() * image.width + point.dx.round()) * 4 + 1);
        image.dispose();
        return green;
      }))!;
    }

    final heading = find.text('APP & CONNECTIONS');
    final headingRect = tester.getRect(heading);
    final privacy = find.byKey(const ValueKey('settings-nav-security'));
    final localAi = find.byKey(const ValueKey('settings-nav-local'));
    final privacySample = Offset(tester.getRect(privacy).right - 20, tester.getCenter(privacy).dy);
    final restTone = await brightnessAt(privacySample);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(10, 950));
    addTearDown(mouse.removePointer);
    await tester.pump();

    listPaints = 0;
    for (final label in ['General', 'Routes & VPN', 'Devices & chat apps', 'Storage', 'Privacy & security', 'Local AI', 'Appearance', 'Messages']) {
      await mouse.moveTo(tester.getCenter(find.text(label)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.getRect(heading), headingRect);
    }

    // Hovering Privacy & security still paints its hover wash visibly, and slides across APP & CONNECTIONS to Local AI.
    await mouse.moveTo(tester.getCenter(privacy));
    await settle(tester);
    expect(hoverGround(privacy), isNotNull);
    expect(await brightnessAt(privacySample), greaterThan(restTone));

    await mouse.moveTo(tester.getCenter(localAi));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final sliding = hoverGround(localAi);
    expect(sliding, isNotNull);
    expect(sliding!.bottom, greaterThan(tester.getRect(localAi).bottom), reason: 'hover ground still slides across the heading gap');
    await settle(tester);

    await mouse.moveTo(const Offset(10, 950));
    await settle(tester);
    expect(hoverGround(localAi), isNull);
    expect(listPaints, 0, reason: 'hovering rows must not repaint the enclosing list or section headings');
  });

  testWidgets('changing the selected sidebar row still travels cleanly with isolated rows', (tester) async {
    ListPhone(const []).install();
    final app = AppState()..setTheme('dark');
    final model = SettingsModel(app);
    addTearDown(model.dispose);
    var chosen = 'about-app';
    late StateSetter rebuild;
    await pumpScreen(
      tester,
      await loadSheet(tester),
      StatefulBuilder(
        builder: (_, setState) {
          rebuild = setState;
          return ListView(
            padding: const EdgeInsetsDirectional.fromSTEB(9, 0, 9, 24),
            children: [
              SettingsList(model: model, sections: sidebarSections(), beside: true, chosen: chosen),
            ],
          );
        },
      ),
      app,
      platform: 'desktop',
      theme: 'dark',
      size: const Size(340, 1000),
    );
    await settle(tester);

    rebuild(() => chosen = 'conversations');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await settle(tester);
    expect(tester.takeException(), isNull);
  });
}
