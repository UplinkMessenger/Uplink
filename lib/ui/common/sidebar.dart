/// Shared sidebar list and section heading primitives used across the app's
/// desktop and mobile sidebars.
///
/// Every sidebar list puts its rows directly inside a [ListView] under a
/// [TravelScope] so Flutter's per-child [RepaintBoundary] isolates each row's
/// [HoverGround] compositing layer from sibling rows and section headings.
library;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../kit/graphite.dart';
import '../../kit/settings_kit.dart' show PaneCaps;
import '../../kit/settings_type.dart';
import '../motion/fold.dart' show FoldMark;
import '../motion/travel.dart';

/// A scrollable sidebar list with a shared [TravelScope] for the active row
/// mark and per-child [RepaintBoundary] isolation (via [ListView]'s
/// `addRepaintBoundaries: true`) so hovering a row never repaints sibling rows
/// or section headings.
class SidebarList extends StatelessWidget {
  const SidebarList({
    super.key,
    required this.children,
    this.padding,
    this.primary,
    this.controller,
    this.physics,
    this.listKey,
    this.keyboardDismissBehavior = ScrollViewKeyboardDismissBehavior.manual,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry? padding;
  final bool? primary;
  final ScrollController? controller;
  final ScrollPhysics? physics;

  /// Key placed on the inner [ListView] (for example a [PageStorageKey]).
  final Key? listKey;
  final ScrollViewKeyboardDismissBehavior keyboardDismissBehavior;

  @override
  Widget build(BuildContext context) {
    return TravelScope(
      child: ListView(
        key: listKey,
        primary: primary,
        controller: controller,
        physics: physics,
        padding: padding,
        keyboardDismissBehavior: keyboardDismissBehavior,
        children: children,
      ),
    );
  }
}

/// A section heading in a sidebar list: muted uppercase label with optional
/// collapse toggle ([onFold]), trailing action ([trailing]), and context menu
/// ([onMenu]).
///
/// When [caps] is true, draws [PaneCaps] (matching Settings' desktop/mobile and
/// Dial-Up typography). Otherwise draws `t.sectionLabel` in Graphite/space-tree
/// mode and bold small capitals elsewhere.
class SidebarSectionHeading extends StatelessWidget {
  const SidebarSectionHeading(
    this.text, {
    super.key,
    this.padding,
    this.caps = false,
    this.folded = false,
    this.onFold,
    this.hideFoldAtRest = false,
    this.foldSemanticLabel,
    this.trailing,
    this.trailingGap = 0,
    this.onMenu,
    this.menuBehavior = HitTestBehavior.opaque,
  });

  final String text;
  final EdgeInsetsGeometry? padding;

  /// Use [PaneCaps] typography (Settings sidebar and Dial-Up bevel styling).
  final bool caps;
  final bool folded;
  final VoidCallback? onFold;

  /// Hide the fold chevron in space-tree mode until hovered, focused or folded.
  final bool hideFoldAtRest;
  final String? foldSemanticLabel;
  final Widget? trailing;
  final double trailingGap;
  final VoidCallback? onMenu;
  final HitTestBehavior menuBehavior;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final label = caps
        ? PaneCaps(text)
        : Text(
            text.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.spaceTree
                ? t.sectionLabel
                : pageText(t, t.fontSize('xs'), weight: 'bold', color: t.color('app-ink-3'), tracking: 0.6),
          );

    final Widget body;
    if (onFold == null && trailing == null) {
      body = label;
    } else {
      final Widget leading = onFold == null
          ? label
          : Semantics(
              expanded: !folded,
              child: GlacierPressable(
                onPressed: onFold,
                onLongPress: onMenu,
                semanticLabel: foldSemanticLabel ?? text,
                builder: (context, state) {
                  final showMark = !hideFoldAtRest || !t.spaceTree || folded || state.hovered || state.focused;
                  final row = Row(children: [
                    Expanded(child: label),
                    SizedBox(width: t.space(1)),
                    SizedBox.square(
                      dimension: 14,
                      child: showMark ? FoldMark(folded: folded, size: 14, color: t.color('app-ink-3')) : null,
                    ),
                  ]);
                  if (!hideFoldAtRest) return row;
                  return Container(
                    decoration: BoxDecoration(
                      color: state.pressed ? t.color('glacier-hover') : null,
                      borderRadius: BorderRadius.circular(t.radius('sm')),
                    ),
                    padding: EdgeInsets.symmetric(horizontal: t.spaceTree ? 13 : t.space(2), vertical: t.space(1)),
                    child: row,
                  );
                },
              ),
            );
      body = Row(children: [
        Expanded(child: leading),
        if (trailing != null) ...[
          if (trailingGap > 0) SizedBox(width: trailingGap),
          trailing!,
        ],
      ]);
    }

    final padded = Padding(
      padding: padding ?? const EdgeInsetsDirectional.fromSTEB(10, 18, 10, 7),
      child: body,
    );
    if (onMenu == null) return padded;
    return GestureDetector(
      behavior: menuBehavior,
      onSecondaryTap: onMenu,
      onLongPress: onFold == null ? onMenu : null,
      child: padded,
    );
  }
}
