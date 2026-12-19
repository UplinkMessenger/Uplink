import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../art/app_icon.dart';
import 'semantic_colors.dart';
import 'settings_type.dart';

/// Common styling for anchored action lists and menus with custom navigation.
BoxDecoration menuSurface(Tokens t) => BoxDecoration(
  color: t.color('app-paper-2'),
  borderRadius: BorderRadius.circular(t.radius('lg')),
  border: Border.all(color: t.color('app-rule'), width: t.len('glacier-hairline')),
  boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6))],
);

GlacierMenuItemStyle menuItemStyle(Tokens t) => GlacierMenuItemStyle(
  minHeight: t.lenOf('2rem'),
  textStyle: pageText(t, t.fontSize('sm'), weight: 'medium'),
  iconSize: 16,
  hoverColor: t.color('app-paper-3'),
);

/// The caller owns the press handler, keyboard traversal and dismissal.
Widget menuRow(
  Tokens t,
  PressState state,
  String label, {
  LucideIcon? icon,
  Widget? leading,
  Widget? trailing,
  String? hint,
  bool danger = false,
  bool active = false,
}) {
  final ink = danger ? t.danger : t.color('app-ink');
  return Container(
    margin: EdgeInsets.symmetric(horizontal: t.space(1), vertical: 1),
    padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: hint == null ? t.space(1) + 1 : t.space(2) - 1),
    decoration: BoxDecoration(
      color: state.focused || state.hovered || state.pressed || active ? t.color('app-paper-3') : null,
      borderRadius: BorderRadius.circular(t.radius('md')),
    ),
    child: Row(children: [
      if (leading != null || icon != null) ...[
        leading ?? AppIcon(icon!, size: 16, color: ink),
        SizedBox(width: t.space(2)),
      ],
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink)),
          if (hint != null) Text(hint, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
        ]),
      ),
      if (trailing != null) ...[SizedBox(width: t.space(2)), trailing],
    ]),
  );
}
