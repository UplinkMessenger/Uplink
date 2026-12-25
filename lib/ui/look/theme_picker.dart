import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../appearance/appearance.dart';
import '../../kit/graphite.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';

/// A one-tap selection in Appearance. The previews use the same stylesheet as
/// the app, including the separate rail and sidebar scopes of a wide window.
class ThemePicker extends StatelessWidget implements PaneFindable {
  const ThemePicker({super.key, required this.app});

  final AppState app;

  @override
  List<(String, String)> get findable => [('Theme'.t, Look.themes.map((look) => look.themeLabel).join(' '))];

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final custom = CustomTheme.used(app);
    final chosen = custom == null ? app.look : null;
    final mode = t.isDark ? 'Dark'.t : 'Light'.t;
    final current = switch (chosen) {
      null => custom!.name,
      Look.ghost when app.theme == 'system' => 'System'.t,
      Look.ghost when app.theme == 'dark' => Look.ghost.themeLabel,
      _ => chosen.label,
    };
    final labelSize = t.lenOf('0.8125rem');
    final minimum = MediaQuery.textScalerOf(context).scale(labelSize) * 8;
    const gap = 10.0;
    final direction = Directionality.of(context);
    final ink = t.color('app-ink');

    Widget option(Look look, double width) {
      final on = chosen == look && (look != Look.ghost || app.theme == 'dark');
      final preview = WindowPreview.of(t, look, direction);
      return SizedBox(
        width: width,
        child: GlacierPressable(
          key: ValueKey('theme-${look.name}'),
          selected: on,
          semanticLabel: '${look.themeLabel}, ${preview.page.isDark ? 'Dark'.t : 'Light'.t}',
          onPressed: () {
            if (on) return;
            CustomTheme.chooseLook(app, look);
            if (look == Look.ghost) app.setTheme('dark');
          },
          builder: (_, state) => ExcludeSemantics(
            child: AnimatedScale(
              scale: state.pressed ? .97 : 1,
              duration: t.reducedMotion ? Duration.zero : const Duration(milliseconds: 110),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GlacierFocusRing(
                    visible: state.focused,
                    radius: 11,
                    child: Container(
                      height: (width * .58).clamp(72, 114),
                      padding: EdgeInsets.all(on ? 3 : 4),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: on ? ink : ink.withValues(alpha: .17),
                          width: on ? 2 : 1,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: CustomPaint(painter: preview, child: const SizedBox.expand()),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (on) ...[
                        AppIcon(Lucide.check, size: 14, strokeWidth: 2.6, color: ink, wash: false),
                        const SizedBox(width: 3),
                      ],
                      Flexible(
                        child: Text(
                          look.themeLabel,
                          textAlign: TextAlign.center,
                          style: t.textAt(
                            labelSize,
                            weight: on ? 'semibold' : 'medium',
                            color: on ? ink : t.color('app-ink-2'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return SettingRow(
      label: 'Theme',
      value: Text('$current · $mode', maxLines: 1, overflow: TextOverflow.ellipsis),
      layout: SettingRowLayout.stacked,
      control: LayoutBuilder(
        builder: (_, box) {
          final count = ((box.maxWidth + gap) / (minimum + gap)).floor();
          final across = switch (count) {
            >= 7 => 7,
            >= 4 => 4,
            >= 3 => 3,
            >= 2 => 2,
            _ => 1,
          };
          final width = (box.maxWidth - gap * (across - 1)) / across;
          return Wrap(spacing: gap, runSpacing: 16, children: [for (final look in Look.themes) option(look, width)]);
        },
      ),
    );
  }
}

/// A miniature conversation at a fixed logical scale. No screenshot assets
/// or sample account are needed to show the selected row and bubble edges.
class WindowPreview extends CustomPainter {
  WindowPreview._(this.page, this.direction)
    : side = page.child(classes: {'app-side'}),
      rail = page.child(classes: {'app-side', 'app-rail'});

  // Preview styles depend only on the sheet and the built-in preset. Keep
  // selection, locale and hover state on the live controls, outside this cache.
  static final _made = Expando<Map<(Look, String, TextDirection), WindowPreview>>();

  /// [look] as a window of the app, [theme] being which half of a look that has both.
  static WindowPreview of(Tokens t, Look look, TextDirection direction, {String theme = 'dark'}) => (_made[t.sheet] ??= {}).putIfAbsent(
        (look, theme, direction),
        () => WindowPreview._(Tokens.root(t.sheet, attrs: look.attrs(platform: 'desktop', theme: theme)), direction),
      );

  final Tokens page, side, rail;
  final TextDirection direction;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    if (direction == TextDirection.rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    canvas.scale(size.width / 156, size.height / 90);
    final brush = Paint();
    void box(double x, double y, double w, double h, Color fill, {double r = 0, Color? edge}) {
      final rect = RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r));
      canvas.drawRRect(
        rect,
        brush
          ..style = PaintingStyle.fill
          ..color = fill,
      );
      if (edge != null && edge.a > 0) {
        canvas.drawRRect(
          rect.deflate(.5),
          brush
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = edge,
        );
      }
    }

    void dash(double x, double y, double w, Color ink) => box(x, y, w, 2.5, ink, r: 2);

    box(0, 0, 156, 90, page.color('app-paper'));
    box(0, 0, 19, 90, rail.color('app-paper'));
    box(19, 0, 48, 90, side.color('app-paper'));
    box(67, 0, 1, 90, page.color('app-rule'));
    for (var i = 0; i < 4; i++) {
      box(5, 7.0 + i * 16, 9, 9, rail.color('app-ink').withValues(alpha: i == 0 ? .94 : .35), r: 5);
    }
    box(23, 6, 40, 8, side.color('app-paper-2'), r: 4, edge: side.controlRule);
    for (var i = 0; i < 4; i++) {
      final y = 19.0 + i * 17;
      final active = i == 1;
      final mark = side.raw(active ? 'app-selection-mark' : 'app-row-mark');
      final stroke = active ? 'app-selection-stroke' : 'app-row-stroke';
      box(
        22,
        y,
        42,
        15,
        active ? side.selection : side.color('app-paper'),
        r: 3,
        edge: mark == 'frame' ? side.color(stroke) : null,
      );
      if (mark == 'bar') box(22, y, 2, 15, side.color(stroke));
      final ink = side.color('app-ink');
      box(26, y + 3.5, 8, 8, ink.withValues(alpha: .33), r: 4);
      dash(37, y + 4, i.isEven ? 21 : 15, ink.withValues(alpha: active ? .92 : .56));
      dash(37, y + 9, i.isEven ? 15 : 22, ink.withValues(alpha: .22));
    }
    final (sent, onSent) = bubbleOf(page, 'theme');
    final received = theirBubble(page, onBackground: false);
    final ink = page.color('app-ink');
    dash(75, 9, 29, ink.withValues(alpha: .76));
    box(68, 17, 88, 1, page.color('app-rule'));
    void bubble(double x, double y, double w, {bool mine = false}) {
      final stroke = page.messageStroke(mine)?.top;
      box(
        x,
        y,
        w,
        13,
        mine ? sent : received,
        r: 7 * page.number('glacier-radius-scale'),
        edge: stroke?.style == BorderStyle.solid ? stroke?.color : null,
      );
      dash(x + 6, y + 5, w - 12, (mine ? onSent : ink).withValues(alpha: .64));
    }

    bubble(75, 23, 49);
    bubble(111, 40, 38, mine: true);
    bubble(75, 57, 32);
    // As the box itself is drawn (ComposerBox): Graphite's light half has none of its own.
    final styled = page.graphite || page.raw('app-compose-shape') != null;
    final edge = styled ? page.colorOf('var(--app-control-rule, var(--app-graphite-edge))') : page.controlRule;
    final line = page.raw('app-compose-shape') == 'line';
    box(
      75,
      76,
      74,
      9,
      page.color(styled ? 'app-graphite-compose' : 'app-paper-2'),
      r: page.lenOf('var(--app-compose-radius, 10px)') / 4,
      edge: line ? null : edge,
    );
    if (line) box(75, 84, 74, 1, edge);
    box(141, 78, 5, 5, sent, r: 3);
    canvas.restore();
  }

  @override
  bool shouldRepaint(WindowPreview old) => old.page != page || old.direction != direction;
}
