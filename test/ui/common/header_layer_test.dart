// Page headers draw without an opacity layer, which would split the page into extra layers to paint. The test counts
// the layers Flutter built. A disabled icon is dimmed by its ink instead.

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/kit/settings_type.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/ui/common/app_scale.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/common/text_scale.dart';
import 'package:glacier/glacier.dart';

import '../../support/space_call_harness.dart';

int _countLayers<T extends Layer>(Layer? root) {
  if (root == null) return 0;
  var n = root is T ? 1 : 0;
  if (root is ContainerLayer) {
    for (var child = root.firstChild; child != null; child = child.nextSibling) {
      n += _countLayers<T>(child);
    }
  }
  return n;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('top-bar IconTap does not split GhostPage with an OpacityLayer under AppScale', (tester) async {
    final h = await SpaceHarness.load(tester);
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final state = AppState()..setLook(Look.orbit);
    Future<void> pump(Widget home) async {
      await tester.pumpWidget(
        AppScale(
          child: AppScope(
            state: state,
            child: WidgetsApp(
              color: const Color(0xFF4F5BD5),
              debugShowCheckedModeBanner: false,
              pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
              builder: (context, child) => Directionality(
                textDirection: TextDirection.ltr,
                child: GlacierTheme(
                  sheet: h.sheet,
                  attrs: ghostAttrs(state, 'desktop'),
                  typography: ghostTypography(state.emoji),
                  child: AppTextScale(child: InkOverrides(child: child!)),
                ),
              ),
              home: home,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    // Space-style header with leading panelLeft IconTap and ChatTitleMenu.
    await pump(
      Builder(builder: (context) {
        final t = context.tokens;
        final name = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Bug Reports', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
          Text('Text space', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
        ]);
        return GhostPage(
          title: 'Bug Reports',
          back: false,
          rule: true,
          headerStart: t.space(1),
          titleWidget: Row(children: [
            IconTap(icon: Lucide.panelLeft, label: 'Toggle sidebar', box: 36, size: 17, color: t.color('app-ink-2'), onPressed: () {}),
            const SizedBox(width: 8),
            AppIcon(Lucide.messageSquare, size: 19, color: t.color('app-ink'), wash: false),
            Flexible(child: ChatTitleMenu(onOpen: (_) {}, child: name)),
          ]),
          body: const SizedBox.expand(),
        );
      }),
    );

    expect(_countLayers<OpacityLayer>(tester.binding.renderViews.first.debugLayer), 0);

    // Standard GhostPage with a leading Back IconTap.
    await pump(const GhostPage(title: 'Settings', back: true, body: SizedBox.expand()));
    expect(_countLayers<OpacityLayer>(tester.binding.renderViews.first.debugLayer), 0);
  });

  testWidgets('disabled IconTap dims plain icons via ink alpha and custom marks via Opacity', (tester) async {
    final h = await SpaceHarness.load(tester);
    final state = AppState()..setLook(Look.orbit);
    Widget wrap(Widget child) => AppScope(
          state: state,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: GlacierTheme(
              sheet: h.sheet,
              attrs: ghostAttrs(state, 'desktop'),
              typography: ghostTypography(state.emoji),
              child: child,
            ),
          ),
        );

    const ink = Color(0xFFFFFFFF);
    await tester.pumpWidget(wrap(const IconTap(icon: Lucide.panelLeft, label: 'Toggle sidebar', color: ink, onPressed: null)));
    await tester.pump();
    expect(find.byType(Opacity), findsNothing);
    expect(_countLayers<OpacityLayer>(tester.binding.renderViews.first.debugLayer), 0);
    final icon = tester.widget<AppIcon>(find.byType(AppIcon));
    expect(icon.color!.a, closeTo(0.4, 0.01));

    await tester.pumpWidget(wrap(const IconTap(icon: Lucide.panelLeft, label: 'Custom', mark: SizedBox.square(dimension: 16), onPressed: null)));
    await tester.pump();
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 0.4);
  });
}
