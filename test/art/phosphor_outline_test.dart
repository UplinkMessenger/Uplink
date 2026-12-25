// The app's icons are drawn from Phosphor outlines in one flat colour (lib/art/app_icon.dart), and the sidebar button
// shows two panes, checked on the outline itself.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/kit/settings_icons.dart';
import 'package:uplink_icons/svg_path.dart';

void main() {
  testWidgets('Phosphor paints only the foreground at the requested size and colour', (tester) async {
    const ink = Color(0xffa2b0cc);
    final icons = {...Lucide.all.values, LucideMore.messageCircle, LucideMore.headphones};
    expect(icons, containsAll([Lucide.plus, Lucide.ellipsis]));
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Wrap(children: [for (final icon in icons) AppIcon(icon, size: 18, color: ink)]),
      ),
    );
    final pictures = tester.widgetList<CustomPaint>(find.descendant(of: find.byType(AppIcon), matching: find.byType(CustomPaint))).toList();
    expect(pictures, hasLength(icons.length));
    for (final (index, icon) in icons.indexed) {
      final picture = pictures[index];
      final painter = picture.painter! as DrawnIconPainter;
      expect(picture.size, const Size.square(18), reason: icon.name);
      expect(painter.color, ink, reason: icon.name);
      expect(painter.viewBox, 256, reason: icon.name);
      expect(painter.washed, isEmpty, reason: icon.name);
      expect(painter.fills, [icon.outline], reason: icon.name);
    }
  });

  test('the sidebar toggle has a full-height left divider and no horizontal bar', () {
    final icon = Lucide.panelLeft;
    expect(Lucide.all['sidebar'], same(icon));
    final outline = svgPath(icon.outline!);
    // Probe the interior of the two panes on Phosphor's 256-unit grid.
    for (var y = 58.0; y < 200; y++) {
      expect(outline.contains(Offset(88, y)), isTrue, reason: 'missing divider at $y');
      expect(outline.contains(Offset(60, y)), isFalse, reason: 'left pane at $y');
      expect(outline.contains(Offset(160, y)), isFalse, reason: 'right pane at $y');
    }
  });

  test('Graphite settings uses the shared Phosphor artwork', () {
    for (final icon in [LucideMore.messageCircle, Lucide.bell, LucideMore.headphones, Lucide.mic, Lucide.video, Lucide.chevronRight]) {
      expect(settingsOutline(icon), same(icon), reason: icon.name);
    }
  });
}
