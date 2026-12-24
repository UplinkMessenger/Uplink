// The whole app is drawn a little larger than its layout (lib/ui/common/app_scale.dart). Window edges, the keyboard, drags and
// menus must still land where the pointer is.
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/main.dart' show GhostMessagingApp;
import 'package:ghost_messaging/ui/common/app_scale.dart';
import 'package:ghost_messaging/ui/circles/circle_list.dart';
import 'package:ghost_messaging/ui/circles/circle_view.dart';
import 'package:ghost_messaging/ui/common/common.dart' show Avatar, RightClick;
import 'package:ghost_messaging/ui/shell/split_handle.dart';

import '../../support/circle_sample.dart';
import '../../support/space_call_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(RightClick.watch);

  final sample = sampleCircleView();
  final lounge = sample.spaces.firstWhere((s) => s.name == 'Lounge');
  final call = CircleSpaceView(
    space: lounge.space,
    channel: lounge.channel,
    inVoice: const ['Maya'],
    people: const [CircleVoicePerson(id: 'maya', name: 'Maya')],
  );

  testWidgets('window bounds, safe areas, and the keyboard stay in place after scaling and resizing', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.padding = const FakeViewPadding(top: 48);
    tester.view.viewPadding = const FakeViewPadding(top: 48, bottom: 32);
    tester.view.viewInsets = const FakeViewPadding(bottom: 440);
    addTearDown(tester.view.reset);
    const page = AppScale(child: SizedBox.expand(key: ValueKey('page')));
    final body = find.byKey(const ValueKey('page'));
    for (final size in [const Size(360, 720), const Size(1100, 740)]) {
      tester.view.physicalSize = size * 2;
      await tester.pumpWidget(page);
      final media = MediaQuery.of(tester.element(body));
      expect(media.devicePixelRatio, 2.1);
      expect(media.size, size / 1.05);
      expect(tester.getSize(body), media.size);
      expect(tester.getRect(body).size.width, closeTo(size.width, .001));
      expect(tester.getRect(body).size.height, closeTo(size.height, .001));
      expect(media.padding.top * 1.05, closeTo(24, .001));
      expect(media.viewPadding.bottom * 1.05, closeTo(16, .001));
      expect(media.viewInsets.bottom * 1.05, closeTo(220, .001));
    }
  });

  testWidgets('space rows and connected people get both increases while space labels keep their text settings', (tester) async {
    final h = await SpaceHarness.load(tester);
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(720, 1440);
    addTearDown(tester.view.reset);
    final app = AppState()..setTheme('dark');
    var opened = false;
    final home = Column(
      children: [
        CircleSpaceTile(space: sample.spaces.first, onPress: () {}),
        CircleSpaceTile(space: call, onPress: () {}),
        CircleVoicePeople(space: call, onPress: () => opened = true),
        CircleSpaceTile(space: sample.spaces.last, onPress: () {}),
      ],
    );
    await tester.pumpWidget(GhostMessagingApp(sheet: h.sheet, state: app, home: home));
    await tester.pump();

    double renderedFont(String name) {
      final text = find.text(name);
      final paragraph = tester.renderObject<RenderParagraph>(text);
      final size = tester.widget<Text>(text).style!.fontSize!;
      return paragraph.textScaler.scale(size) * paragraph.getTransformTo(null).getMaxScaleOnAxis();
    }

    final row = find.byType(CircleSpaceTile).first;
    final icon = find.descendant(of: row, matching: find.byType(AppIcon)).first;
    final face = find.byType(Avatar);
    const combined = 1.05 * 1.05;
    expect(tester.getRect(row).height, closeTo(44 * combined, .01));
    expect(tester.getRect(find.byType(CircleSpaceTile).last).height, closeTo(44 * combined, .01));
    expect(tester.getRect(icon).width, closeTo(17 * combined, .01));
    expect(tester.getRect(face).width, closeTo(23 * combined, .01));
    expect(tester.getTopLeft(face).dx, closeTo(tester.getTopLeft(find.text('Lounge')).dx, .01));
    for (final percent in [100, 150]) {
      app.setTextPercent(percent);
      await tester.pump();
      final textScale = 1.05 * percent / 100;
      for (final label in ['General', 'Lounge', 'Photos']) {
        expect(renderedFont(label), closeTo(14 * textScale, .01));
      }
      expect(renderedFont('Maya'), closeTo(13 * textScale * combined, .01));
    }
    await tester.tap(find.text('Maya'));
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pane drags and voice menus follow the pointer in the scaled app', (tester) async {
    final h = await SpaceHarness.load(tester);
    var moved = 0.0;
    await tester.pumpWidget(
      GhostMessagingApp(
        sheet: h.sheet,
        state: AppState(),
        home: Column(
          children: [
            const SizedBox(height: 120),
            CircleVoicePeople(space: call, onPress: () {}),
            SizedBox(width: 10, height: 140, child: SplitHandle(onDrag: (by) => moved += by)),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.drag(find.byType(SplitHandle), const Offset(105, 0));
    expect(moved, closeTo(100, .01));
    final at = tester.getCenter(find.text('Maya'));
    await tester.tapAt(at, kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final menu = tester.getTopLeft(find.byKey(const ValueKey('choice-menu')));
    expect((menu - at).distance, lessThan(.01));
  });
}
