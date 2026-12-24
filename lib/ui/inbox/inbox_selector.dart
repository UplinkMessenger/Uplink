// The bar above the conversations that picks Messages, a section or one network, in Uplink's own look (Graphite).
// lib/ui/chat/conversations.dart shows it. It moves through both of its groups with the arrow keys as if they were one.
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../look/interaction_motion.dart';
import '../../art/app_icon.dart';
import '../../plugins/ui.dart';
import '../people/me.dart' show NetworkMark;
import '../shell/nav_bar.dart' show HoverTip;

typedef InboxTab = ({String? id, String name, LucideIcon icon, Widget? mark, int count});

extension InboxTabs on SectionTabs {
  List<InboxTab> get items => [
    (id: null, name: 'Messages', icon: LucideMore.messageCircle, mark: null, count: 0),
    for (final s in sections) (id: s.id, name: s.section.label, icon: s.section.icon, mark: null, count: counts[s.id] ?? 0),
    for (final e in extra) (id: e.id, name: e.label, icon: e.icon, mark: marks[e.id], count: e.count),
  ];
}

Widget inboxTabIcon(InboxTab item, double size, Color ink, {bool brand = true}) {
  final logo = item.mark;
  if (logo is NetworkMark) {
    final color = logo.network.id == 'whatsapp' ? const Color(0xff50d785) : null;
    return NetworkMark(logo.network, size: size - 1, tint: brand ? color : ink);
  }
  return logo ?? AppIcon(item.icon, size: size, color: ink, wash: false);
}

/// Graphite's two visual groups are a single selection. Arrow keys cross the
/// gap, and the filter stays available if the account group needs to scroll.
class SplitInboxSelector extends StatefulWidget {
  const SplitInboxSelector({
    super.key,
    required this.tabs,
    this.filter,
    this.height = 40,
    this.iconSize = 18,
    this.useBrand,
    this.onInteract,
  });

  final SectionTabs tabs;
  final FilterButton? filter;
  final double height, iconSize;
  final bool Function(bool selected)? useBrand;
  final VoidCallback? onInteract;

  @override
  State<SplitInboxSelector> createState() => _SplitInboxSelectorState();
}

class _SplitInboxSelectorState extends State<SplitInboxSelector> {
  final _nodes = <String?, FocusNode>{};

  @override
  void dispose() {
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _pick(InboxTab item) {
    widget.onInteract?.call();
    widget.tabs.onPick(item.id);
  }

  KeyEventResult _arrow(List<InboxTab> items, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final current = items.indexWhere((item) => _nodes[item.id]?.hasFocus == true);
    if (current < 0) return KeyEventResult.ignored;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => rtl ? 1 : -1,
      LogicalKeyboardKey.arrowRight => rtl ? -1 : 1,
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      _ => 0,
    };
    if (step == 0) return KeyEventResult.ignored;
    final next = items[(current + step) % items.length];
    final node = _nodes[next.id]!..requestFocus();
    if (node.context case final target?) Scrollable.ensureVisible(target, alignment: .5);
    _pick(next);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final tabs = widget.tabs, filter = widget.filter;
    final items = tabs.items;
    final ids = items.map((item) => item.id).toSet();
    for (final id in _nodes.keys.toSet().difference(ids)) {
      _nodes.remove(id)?.dispose();
    }
    final stop = ids.contains(tabs.chosen) ? tabs.chosen : null;
    final t = context.tokens;

    Widget target(InboxTab item, {VoidCallback? toggle, bool open = false}) {
      final funnel = toggle != null;
      final selected = funnel ? open || filter!.only : item.id == stop;
      final name = item.name;
      final node = funnel ? null : _nodes.putIfAbsent(item.id, () => FocusNode(debugLabel: name));
      if (node != null) node.skipTraversal = item.id != stop;
      final button = GlacierPressable(
        key: ValueKey('selector-split-$name'),
        focusNode: node,
        selected: selected,
        semanticLabel: item.count == 0 ? name : '$name, ${item.count}',
        onPressed: funnel
            ? () {
                widget.onInteract?.call();
                toggle();
              }
            : () => _pick(item),
        onLongPress: funnel || tabs.onMenu == null ? null : () => tabs.onMenu!(item.id),
        builder: (context, state) {
          final hover = state.pressed;
          final ink = selected || hover ? t.colorOf('var(--app-tab-ink, #f1f1f2)') : t.colorOf('var(--app-tab-muted, #b5b5bc)');
          final fill = selected && funnel
              ? t.colorOf('var(--app-tab-active, #373b47)')
              : hover && !selected
              ? t.colorOf('var(--app-row-hover, #252528)')
              : null;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1, vertical: 3),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(8),
                border: state.focused ? Border.all(color: t.colorOf('var(--app-tab-focus, #b2c7ff)')) : null,
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Center(
                    child: ExcludeSemantics(
                      child: inboxTabIcon(item, widget.iconSize, ink, brand: widget.useBrand?.call(selected) ?? true),
                    ),
                  ),
                  if (item.count > 0)
                    PositionedDirectional(
                      top: 0,
                      end: 0,
                      child: ExcludeSemantics(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                          decoration: BoxDecoration(
                            color: t.colorOf('var(--app-tab-focus, #b2c7ff)'),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            item.count > 99 ? '99+' : '${item.count}',
                            style: t.textAt(9, color: t.colorOf('var(--app-tab-count-ink, #101010)'), weight: 'bold'),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      );
      return funnel ? button : HoverTip(message: name, below: true, child: button);
    }

    Widget group(String key, List<InboxTab> entries) => Padding(
      key: ValueKey(key),
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(children: [for (final item in entries) Expanded(child: target(item))]),
    );

    final motion = UiMotion.of(context);
    final preview = context.dependOnInheritedWidgetOfExactType<MotionPreview>();
    final track = BoxDecoration(color: t.colorOf('var(--app-tab-track, #1b1b1d)'), borderRadius: BorderRadius.circular(10));
    final local = items.where((item) => item.mark == null).toList();
    final services = items.where((item) => item.mark != null).toList();
    return SizedBox(
      height: widget.height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Focus(
              canRequestFocus: false,
              onKeyEvent: (_, event) => _arrow(items, event),
              child: LayoutBuilder(
                builder: (context, box) {
                  const gap = 7.0;
                  final available = box.maxWidth - (services.isEmpty ? 0 : gap);
                  final unit = math.max(34.0, available / items.length);
                  final localWidth = unit * local.length;
                  final serviceWidth = unit * services.length;

                  // Both tracks share a thumb. Keep it in the same scrollable
                  // coordinate space as the buttons, including the group gap.
                  Rect slot(int index) {
                    final remote = index >= local.length;
                    final start = remote ? localWidth + gap : 0.0;
                    final count = remote ? services.length : local.length;
                    final cell = unit - 4 / count;
                    final column = remote ? index - local.length : index;
                    return Rect.fromLTWH(start + 3 + column * cell, 3, cell - 2, widget.height - 6);
                  }

                  final index = [...local, ...services].indexWhere((item) => item.id == stop);
                  final chosen = slot(index);
                  final enabled = motion != UiMotion.off && (preview?.enabled ?? true);
                  Widget selection = DecoratedBox(
                    key: const ValueKey('inbox-selection'),
                    decoration: BoxDecoration(color: t.colorOf('var(--app-tab-active, #373b47)'), borderRadius: BorderRadius.circular(8)),
                  );
                  if (preview != null && items.length > 1) {
                    final adjacent = slot(index == 0 ? 1 : index - 1);
                    final direction = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
                    selection = preview.wrap(ControlEffect.network, selection, (adjacent.left - chosen.left) * direction, true, 0);
                  }
                  final groups = SizedBox(
                    width: unit * items.length + (services.isEmpty ? 0 : gap),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        PositionedDirectional(
                          start: 0,
                          width: localWidth,
                          top: 0,
                          bottom: 0,
                          child: DecoratedBox(decoration: track),
                        ),
                        if (services.isNotEmpty)
                          PositionedDirectional(
                            end: 0,
                            width: serviceWidth,
                            top: 0,
                            bottom: 0,
                            child: DecoratedBox(decoration: track),
                          ),
                        AnimatedPositionedDirectional(
                          // Resize and availability changes establish new bounds immediately.
                          key: ValueKey((enabled, unit, local.length, services.length)),
                          start: chosen.left,
                          width: chosen.width,
                          top: 3,
                          bottom: 3,
                          duration: enabled
                              ? Duration(milliseconds: (ControlEffect.network.ms / (preview?.speed ?? 1)).round())
                              : Duration.zero,
                          curve: Curves.easeOutCubic,
                          child: IgnorePointer(child: selection),
                        ),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(width: localWidth, child: group('inbox-sections', local)),
                            if (services.isNotEmpty) ...[
                              const SizedBox(width: gap),
                              SizedBox(width: serviceWidth, child: group('inbox-networks', services)),
                            ],
                          ],
                        ),
                      ],
                    ),
                  );
                  if (unit * items.length <= available) return groups;
                  return SingleChildScrollView(scrollDirection: Axis.horizontal, child: groups);
                },
              ),
            ),
          ),
          if (filter != null) ...[
            const SizedBox(width: 7),
            SizedBox(
              width: widget.height,
              child: FilterButton(
                hidden: filter.hidden,
                rows: filter.rows,
                only: filter.only,
                triggerBuilder: (toggle, open) => target(
                  (id: null, name: 'Filter', icon: LucideMore.funnel, mark: null, count: filter.hidden),
                  toggle: toggle,
                  open: open,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
