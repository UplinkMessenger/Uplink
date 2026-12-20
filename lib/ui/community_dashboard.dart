import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../app_state.dart';
import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../kit/graphite.dart';
import '../kit/settings_type.dart';
import '../tldr.dart';
import 'common.dart';
import 'shell.dart';
import 'tldr_dashboard.dart';

export '../tldr.dart' show TldrScope;

void _open(BuildContext context, TldrScope scope) {
  // A rail menu can be opened from the shell's own context.
  final shell = AppShell.maybeOf(context) ?? AppShellState.live;
  if (shell != null && shell.mounted) {
    shell.openDashboard(scope);
  } else {
    push<void>(context, (_) => TldrDashboard.forScope(scope));
  }
}

/// A personal choice available to every member, independent of permissions
/// to create channels or spaces. Removing the shortcut keeps the saved grid.
Choice? dashboardChoice(BuildContext context, TldrScope scope) {
  final app = AppState.maybeOf(context);
  if (app == null) return null;
  if (scope.enabled(app)) {
    return Choice('Remove TL;DR dashboard', Lucide.layoutGrid, () {
      scope.setEnabled(app, false);
      if (context.mounted) (AppShell.maybeOf(context) ?? AppShellState.live)?.closeDashboard(scope);
    }, hint: 'Your layout will be kept.');
  }
  return Choice('Add TL;DR dashboard', Lucide.grid2x2Plus, () {
    scope.setEnabled(app, true);
    if (context.mounted) _open(context, scope);
  }, hint: 'Only you will see it.');
}

class CommunityDashboardRow extends StatelessWidget {
  const CommunityDashboardRow({super.key, required this.scope});
  final TldrScope scope;

  @override
  Widget build(BuildContext context) {
    const title = 'TL;DR';
    final app = AppState.maybeOf(context);
    if (app == null || !scope.enabled(app)) return const SizedBox.shrink();
    final shell = AppShell.maybeOf(context);
    final showing = AppShell.showingOf(context);
    final selected = AppShell.wideOf(context) &&
        (shell?.pageOpen == false || showing == 'circle-tldr' || showing == 'workspace:tldr:${scope.key}');
    final t = context.tokens;
    final ink = t.color(selected ? 'app-ink' : 'app-ink-2');
    return GlacierPressable(
      key: ValueKey('tldr-row-${scope.key}'),
      onPressed: () => _open(context, scope),
      toggled: selected,
      semanticLabel: title,
      builder: (context, state) => Container(
        margin: t.spaceTree ? t.treeRowMargin : EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1),
        padding: t.spaceTree ? t.treeRowPadding : EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
        constraints: BoxConstraints(minHeight: t.spaceTree ? t.treeRowHeight - t.treeRowMargin.vertical : 40),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(t.radius('md')),
          color: selected ? (t.spaceTree ? t.selection : t.color('app-paper-3'))
              : state.hovered || state.focused || state.pressed ? t.color('app-paper-2') : null,
        ),
        child: Row(children: [
          AppIcon(Lucide.layoutGrid, size: 18, color: ink, wash: false),
          SizedBox(width: t.space(3)),
          Expanded(child: Text(title, style: pageText(t, t.spaceTree ? t.treeLabel.fontSize! : t.fontSize('md'),
              weight: selected ? 'semibold' : 'medium', color: ink))),
        ]),
      ),
    );
  }
}
