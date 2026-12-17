// The selector comparisons live in the Studio target only. All six versions
// use the live inbox's tabs, badge counts, context menus and filter rows.
import 'dart:math' as math;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/art/lucide.g.dart';
import 'package:ghost_messaging/art/lucide_more.dart';
import 'package:ghost_messaging/plugins/ui.dart';
import 'package:ghost_messaging/ui/inbox_selector.dart';
import 'package:ghost_messaging/ui/nav_bar.dart' show HoverTip;
import 'package:ghost_messaging/ui/shell.dart';

const selectorScene = 'Network selector';
const _paper = Color(0xff101010), _track = Color(0xff1b1b1d), _edge = Color(0xff303033);
const _ink = Color(0xfff1f1f2), _muted = Color(0xffb5b5bc), _accent = Color(0xffb2c7ff);
const _selected = Color(0xff343437), _hover = Color(0xff252528);

enum Treatment {
  inset('Inset'),
  line('Underline'),
  split('Split groups'),
  rings('Hairline circles'),
  expanded('Active label'),
  dot('Quiet dot');

  const Treatment(this.label);
  final String label;
  String get number => (index + 1).toString().padLeft(2, '0');
}

enum MarkColor {
  brand('Brand'),
  active('Active only'),
  mono('Mono');

  const MarkColor(this.label);
  final String label;
}

typedef _Source = ({SectionTabs tabs, FilterButton? filter});

class _Choices extends ChangeNotifier {
  Treatment? current = Treatment.split;
  double height = 40, icon = 18;
  MarkColor colors = MarkColor.brand;
  void choose(Treatment? value) {
    if (current == value) return;
    current = value;
    notifyListeners();
  }

  void tune({double? height, double? icon, MarkColor? colors}) {
    this.height = height ?? this.height;
    this.icon = icon ?? this.icon;
    this.colors = colors ?? this.colors;
    current ??= Treatment.split;
    notifyListeners();
  }

  void reset() {
    current = Treatment.split;
    tune(height: 40, icon: 18, colors: MarkColor.brand);
  }
}

class SelectorPlayground extends StatefulWidget {
  const SelectorPlayground({super.key});
  @override
  State<SelectorPlayground> createState() => _SelectorPlaygroundState();
}

class _SelectorPlaygroundState extends State<SelectorPlayground> {
  final shell = GlobalKey<AppShellState>();
  final source = ValueNotifier<_Source?>(null);
  final choices = _Choices();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) shell.currentState?.show(_Comparison(source, choices));
    });
  }

  @override
  void dispose() {
    source.dispose();
    choices.dispose();
    super.dispose();
  }

  Widget _bar(SectionTabs tabs, FilterButton? filter, Widget standard) {
    final next = (tabs: tabs, filter: filter);
    // A sibling pane listens to the current inbox. Publish after layout so a
    // change in the list cannot mark the pane dirty while it is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) source.value = next;
    });
    return ListenableBuilder(
      listenable: choices,
      builder: (context, _) {
        final look = choices.current;
        if (look == null) return standard;
        return _Selector(next, look, choices);
      },
    );
  }

  @override
  Widget build(BuildContext context) => InboxBarTheme(
    builder: _bar,
    child: AppShell(key: shell),
  );
}

class _Selector extends StatelessWidget {
  const _Selector(this.source, this.look, this.settings);
  final _Source source;
  final Treatment look;
  final _Choices settings;

  bool _brand(bool on) => settings.colors == MarkColor.brand || (settings.colors == MarkColor.active && on);

  @override
  Widget build(BuildContext context) {
    final tabs = source.tabs;
    final filter = source.filter;
    if (look == Treatment.split) {
      return SplitInboxSelector(
        tabs: tabs,
        filter: filter,
        height: settings.height,
        iconSize: settings.icon,
        useBrand: _brand,
        onInteract: () => settings.choose(look),
      );
    }
    final items = tabs.items;
    final h = settings.height;
    final inset = look == Treatment.inset;
    final rings = look == Treatment.rings;
    final line = look == Treatment.line;
    final dot = look == Treatment.dot;
    final labeled = look == Treatment.expanded;
    final filterSize = filter == null ? 0.0 : h + (inset ? 1 : 7);
    final minWidth = filterSize + items.length * (rings ? 35 : 31) + (labeled ? 68 : 0) + 6;

    Widget target(InboxTab item, {VoidCallback? toggle, bool opened = false}) {
      final funnel = toggle != null;
      final on = funnel ? opened || filter!.only : tabs.chosen == item.id;
      final name = item.name;
      final radius = rings ? 100.0 : 7.0;
      final button = GlacierPressable(
        key: ValueKey('selector-${look.name}-$name'),
        semanticLabel: item.count == 0 ? name : '$name, ${item.count}',
        selected: on,
        onPressed: () {
          settings.choose(look);
          if (funnel) {
            toggle();
          } else {
            tabs.onPick(item.id);
          }
        },
        onLongPress: funnel || tabs.onMenu == null ? null : () => tabs.onMenu!(item.id),
        builder: (context, state) {
          final hover = state.hovered || state.pressed;
          final ink = on
              ? (rings || dot || line ? _accent : _ink)
              : hover
              ? _ink
              : _muted;
          final showLabel = labeled && on && !funnel;
          final fill = on && (funnel || (!line && !dot))
              ? (rings ? const Color(0xff24304b) : _selected)
              : hover && !on
              ? _hover
              : null;
          final border = state.focused
              ? _accent
              : rings && on
              ? const Color(0xff859fd7)
              : rings
              ? const Color(0xff3b3b3f)
              : null;
          final face = inboxTabIcon(item, settings.icon, ink, brand: _brand(on));
          return LayoutBuilder(
            builder: (context, box) {
              final d = math.min(box.maxWidth - 2, h - 6);
              return Center(
                child: Container(
                  width: rings ? d : box.maxWidth - 2,
                  height: rings ? d : h - 6,
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(radius),
                    border: border == null ? null : Border.all(color: border),
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(bottom: (dot || line) && !funnel ? 3 : 0),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            ExcludeSemantics(child: face),
                            if (showLabel) ...[
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.tokens.textAt(12, weight: 'semibold', color: ink),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if ((line || dot) && on && !funnel)
                        Positioned(
                          bottom: 0,
                          child: Container(
                            width: dot ? 4 : 23,
                            height: dot ? 4 : 2,
                            decoration: BoxDecoration(color: _accent, borderRadius: BorderRadius.circular(4)),
                          ),
                        ),
                      if (item.count > 0)
                        PositionedDirectional(
                          top: 0,
                          end: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                            decoration: BoxDecoration(color: _accent, borderRadius: BorderRadius.circular(6)),
                            child: Text(
                              item.count > 99 ? '99+' : '${item.count}',
                              style: context.tokens.textAt(9, color: _paper, weight: 'bold'),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
      return funnel ? button : HoverTip(message: name, below: true, child: button);
    }

    final row = Container(
      height: h,
      padding: EdgeInsets.symmetric(horizontal: inset ? 2 : 0),
      decoration: BoxDecoration(
        color: inset ? _track : null,
        border: line ? const Border(bottom: BorderSide(color: _edge)) : null,
        borderRadius: inset ? BorderRadius.circular(10) : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in items) Expanded(flex: labeled && tabs.chosen == item.id ? 30 : 10, child: target(item)),
          if (filter != null) ...[
            if (inset || dot || rings)
              Center(
                child: Container(
                  height: 20,
                  width: 1,
                  margin: EdgeInsets.symmetric(horizontal: inset ? 0 : 3),
                  color: _edge,
                ),
              )
            else
              const SizedBox(width: 7),
            SizedBox(
              width: h,
              child: FilterButton(
                hidden: filter.hidden,
                rows: filter.rows,
                only: filter.only,
                triggerBuilder: (toggle, open) => target(
                  (id: null, name: 'Filter', icon: LucideMore.funnel, mark: null, count: filter.hidden),
                  toggle: toggle,
                  opened: open,
                ),
              ),
            ),
          ],
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth >= minWidth) return row;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(width: minWidth, child: row),
        );
      },
    );
  }
}

class _Comparison extends StatelessWidget {
  const _Comparison(this.source, this.settings);
  final ValueNotifier<_Source?> source;
  final _Choices settings;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Text text(String label, double size, {Color color = _ink, String weight = 'medium', double tracking = 0}) => Text(
      label,
      style: t.textAt(size, color: color, weight: weight, tracking: tracking),
    );
    Widget action(String label, VoidCallback tap, {bool active = false, LucideIcon? icon}) => GlacierPressable(
      onPressed: tap,
      selected: active,
      builder: (context, state) => Container(
        constraints: const BoxConstraints(minHeight: 30),
        decoration: BoxDecoration(
          color: active
              ? _selected
              : state.hovered || state.pressed
              ? _hover
              : null,
          borderRadius: BorderRadius.circular(6),
          border: state.focused ? Border.all(color: _accent) : null,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 11),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[AppIcon(icon, size: 14, color: _muted, wash: false), const SizedBox(width: 6)],
            text(label, 12, color: active ? _ink : _muted, weight: 'semibold'),
          ],
        ),
      ),
    );
    Widget control<T>(String label, List<T> options, T value, String Function(T) name, ValueChanged<T> select) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        text(label, 12, color: _muted),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(color: _paper, borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.all(3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [for (final item in options) action(name(item), () => select(item), active: value == item)],
          ),
        ),
      ],
    );
    Widget card(_Source data, Treatment look, double width) {
      final active = settings.current == look;
      final color = active ? _accent : _muted;
      return SizedBox(
        width: width,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _paper,
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: active ? const Color(0xff859bca) : _edge),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: width < 336 ? 10 : 16, vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlacierPressable(
                  key: ValueKey('pick-${look.name}'),
                  onPressed: () => settings.choose(look),
                  selected: active,
                  builder: (context, state) => SizedBox(
                    height: 30,
                    child: Row(
                      children: [
                        text(look.number, 11, color: color, weight: 'semibold', tracking: .65),
                        const SizedBox(width: 10),
                        Expanded(
                          child: text(look.label, 14, weight: 'semibold', color: active || state.hovered ? _ink : _muted),
                        ),
                        AppIcon(
                          active ? Lucide.circleCheck : Lucide.circle,
                          size: 17,
                          wash: false,
                          color: active || state.hovered || state.focused ? _accent : const Color(0xff55555b),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _Selector(data, look, settings),
                const SizedBox(height: 6),
              ],
            ),
          ),
        ),
      );
    }

    return ColoredBox(
      color: const Color(0xff161617),
      child: ListenableBuilder(
        listenable: Listenable.merge([source, settings]),
        builder: (context, _) {
          final data = source.value;
          return LayoutBuilder(
            builder: (context, box) {
              final padding = box.maxWidth < 470 ? 14.0 : 30.0;
              final contentWidth = math.min(818.0, box.maxWidth - 2 * padding);
              final columns = contentWidth >= 630 ? 2 : 1;
              final width = (contentWidth - 14 * (columns - 1)) / columns;
              return SingleChildScrollView(
                padding: EdgeInsets.symmetric(horizontal: padding, vertical: 28),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    width: contentWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 16,
                          runSpacing: 6,
                          children: [
                            text(selectorScene, 23, weight: 'bold', tracking: -.65),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                action(
                                  'Original',
                                  () => settings.choose(null),
                                  icon: Lucide.panelLeft,
                                  active: settings.current == null,
                                ),
                                action('Reset', settings.reset, icon: Lucide.undo2),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 7),
                        text('Choose a style or click a network to preview it in Messages.', 13, color: _muted, weight: 'regular'),
                        const SizedBox(height: 24),
                        if (data != null)
                          Wrap(spacing: 14, runSpacing: 14, children: [for (final look in Treatment.values) card(data, look, width)])
                        else
                          text('Open Messages in the sidebar to compare selectors.', 14, color: _muted),
                        const SizedBox(height: 26),
                        Container(color: _edge, height: 1),
                        const SizedBox(height: 20),
                        Wrap(
                          spacing: 28,
                          runSpacing: 16,
                          children: [
                            control('Icon color', MarkColor.values, settings.colors, (c) => c.label, (c) => settings.tune(colors: c)),
                            control<double>(
                              'Row height',
                              [36, 40, 44],
                              settings.height,
                              (n) => '${n.toInt()} px',
                              (n) => settings.tune(height: n),
                            ),
                            control<double>(
                              'Icon size',
                              [16, 18, 20],
                              settings.icon,
                              (n) => '${n.toInt()} px',
                              (n) => settings.tune(icon: n),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
