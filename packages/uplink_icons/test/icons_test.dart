// Every icon the package carries can be drawn: its paths parse and stay on its grid, its name is its own, and
// AppIcon draws it at the size asked, turned round where the language reads right to left.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_icons/app_icon.dart';
import 'package:uplink_icons/ghost_icons.dart';
import 'package:uplink_icons/icon_wash.dart';
import 'package:uplink_icons/lucide.g.dart';
import 'package:uplink_icons/pixel_icons.g.dart';
import 'package:uplink_icons/svg_path.dart';

import 'support/drawn.dart';

void main() {
  // LucideMore and GhostIcons have no list of their own, so theirs are read from the files they are written in.
  final written = RegExp(r"LucideIcon\.phosphor\('([^']+)',\s*'([^']*)',\s*'([^']*)'\)");
  final more = [
    for (final file in ['lib/lucide_more.dart', 'lib/ghost_icons.dart'])
      for (final m in written.allMatches(File(file).readAsStringSync())) LucideIcon.phosphor(m.group(1)!, m.group(2)!, m.group(3)!),
  ];
  final icons = <LucideIcon>[...{...Lucide.all.values}, ...more];

  test('the files of further icons were read', () {
    expect(more.length, greaterThan(50));
    expect(more.map((icon) => icon.name), contains(GhostIcons.bellOff.name));
  });

  test('the set is there', () {
    expect(Lucide.all.length, greaterThan(200));
    expect(pixelIcons.length, greaterThan(200));
  });

  test('every icon has a name, an outline, and paths that parse on the 256 grid', () {
    for (final icon in icons) {
      expect(icon.name, matches(RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$')), reason: icon.name);
      expect(icon.outline, isNotNull, reason: '${icon.name} has no outline');
      for (final d in [icon.outline!, if ((icon.body ?? '').isNotEmpty) icon.body!]) {
        final bounds = drawn(d);
        expect(bounds.isEmpty, isFalse, reason: '${icon.name} draws nothing');
        expect(bounds.left, greaterThanOrEqualTo(-1), reason: icon.name);
        expect(bounds.top, greaterThanOrEqualTo(-1), reason: icon.name);
        expect(bounds.right, lessThanOrEqualTo(257), reason: icon.name);
        expect(bounds.bottom, lessThanOrEqualTo(257), reason: icon.name);
      }
    }
  });

  test('an icon is found under a name that is its own or one it also goes by', () {
    // Lucide.all is "by a word": most keys are the icon's own name, the rest are other words for one that is there.
    final names = {for (final icon in Lucide.all.values) icon.name};
    var own = 0;
    for (final entry in Lucide.all.entries) {
      if (entry.key == entry.value.name) own++;
      expect(names, contains(entry.value.name));
    }
    expect(own, greaterThan(Lucide.all.length ~/ 2));
  });

  test('every pixel icon parses and stays on its 24 grid', () {
    for (final entry in pixelIcons.entries) {
      final bounds = parseSvgPath(entry.value).getBounds();
      expect(bounds.isEmpty, isFalse, reason: '${entry.key} draws nothing');
      expect(bounds.left, greaterThanOrEqualTo(0), reason: entry.key);
      expect(bounds.top, greaterThanOrEqualTo(0), reason: entry.key);
      expect(bounds.right, lessThanOrEqualTo(24), reason: entry.key);
      expect(bounds.bottom, lessThanOrEqualTo(24), reason: entry.key);
    }
  });

  test('the icons that turn round in a right-to-left language are icons the set has', () {
    final names = {for (final icon in icons) icon.name, ...Lucide.all.keys};
    for (final name in mirrored) {
      expect(names, contains(name));
    }
  });

  test('walkPath measures a path and says whether it is closed', () {
    final closed = walkPath('M2 3 L10 3 L10 9 Z');
    expect(closed.closed, isTrue);
    expect(closed.bounds!.left, 2);
    expect(closed.bounds!.right, 10);
    expect(closed.bounds!.top, 3);
    expect(closed.bounds!.bottom, 9);
    expect(closed.bounds!.area, 48);
    expect(walkPath('M2 3 L10 3').closed, isFalse);
  });

  group('AppIcon', () {
    Widget host(Widget child, {TextDirection direction = TextDirection.ltr}) =>
        Directionality(textDirection: direction, child: Center(child: child));

    testWidgets('draws at the size asked, 24 where none is', (tester) async {
      await tester.pumpWidget(host(const AppIcon(Lucide.activity)));
      expect(tester.getSize(find.byType(AppIcon)), const Size.square(24));
      await tester.pumpWidget(host(const AppIcon(Lucide.activity, size: 40)));
      expect(tester.getSize(find.byType(AppIcon)), const Size.square(40));
      expect(tester.takeException(), isNull);
    });

    testWidgets('every icon paints without throwing', (tester) async {
      await tester.pumpWidget(host(Wrap(children: [for (final icon in icons) AppIcon(icon, size: 12)])));
      expect(tester.takeException(), isNull);
      expect(find.byType(AppIcon), findsNWidgets(icons.length));
    });

    testWidgets('an icon that points a way is turned round right to left, and no other is', (tester) async {
      final back = Lucide.all['arrow-left']!;
      Finder flipIn(LucideIcon icon) => find.descendant(of: find.byWidgetPredicate((w) => w is AppIcon && w.icon == icon), matching: find.byType(Transform));
      await tester.pumpWidget(host(Row(mainAxisSize: MainAxisSize.min, children: [AppIcon(back), const AppIcon(Lucide.activity)])));
      expect(flipIn(back), findsNothing);
      await tester.pumpWidget(host(Row(mainAxisSize: MainAxisSize.min, children: [AppIcon(back), const AppIcon(Lucide.activity)]), direction: TextDirection.rtl));
      expect(flipIn(back), findsOneWidget);
      expect(flipIn(Lucide.activity), findsNothing);
    });

    testWidgets('is silent to a screen reader unless it is given words', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(host(const AppIcon(Lucide.activity)));
      expect(find.bySemanticsLabel('Activity'), findsNothing);
      await tester.pumpWidget(host(const AppIcon(Lucide.activity, semanticLabel: 'Activity')));
      expect(find.bySemanticsLabel('Activity'), findsOneWidget);
      handle.dispose();
    });
  });

  test('a painter repaints when what it draws changes, and not otherwise', () {
    const a = DrawnIconPainter(strokes: ['M0 0 L1 1'], washed: [], color: Color(0xFF000000), strokeWidth: 2);
    const same = DrawnIconPainter(strokes: ['M0 0 L1 1'], washed: [], color: Color(0xFF000000), strokeWidth: 2);
    const thicker = DrawnIconPainter(strokes: ['M0 0 L1 1'], washed: [], color: Color(0xFF000000), strokeWidth: 3);
    const other = DrawnIconPainter(strokes: ['M0 0 L2 2'], washed: [], color: Color(0xFF000000), strokeWidth: 2);
    expect(a.shouldRepaint(same), isFalse);
    expect(a.shouldRepaint(thicker), isTrue);
    expect(a.shouldRepaint(other), isTrue);
  });
}
