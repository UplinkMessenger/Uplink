// Adds a TL;DR dashboard to a circle or a workspace, for this person alone: the menu choice, and its row in the list.
// The dashboard itself is lib/ui/tldr/tldr_dashboard.dart.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../kit/graphite.dart';
import '../../kit/settings_type.dart';
import '../../tldr/dashboard.dart';
import '../common/common.dart';
import '../shell/shell.dart';
import '../tldr/tldr_dashboard.dart';

export '../../tldr/tldr.dart' show TldrScope;

void _open(BuildContext context, TldrScope scope) {
  // A rail menu can be opened from the shell's own context.
  final shell = AppShell.maybeOf(context) ?? AppShellState.live;
  if (shell != null && shell.mounted) {
    shell.openDashboard(scope);
  } else {
    push<void>(context, (_) => TldrDashboard.forScope(scope));
  }
}

/// Takes the shortcut and the dashboard away, and keeps the saved grid.
void _remove(BuildContext context, AppState app, TldrScope scope) {
  final shell = (context.mounted ? AppShell.maybeOf(context) : null) ?? AppShellState.live;
  scope.setEnabled(app, false);
  if (shell != null && shell.mounted) {
    shell.closeDashboard(scope);
  } else if (context.mounted && context.findAncestorWidgetOfExactType<TldrDashboard>() != null) {
    // Opened with no shell to hold it, it is a page of its own.
    unawaited(Navigator.of(context).maybePop());
  }
}

/// A personal choice available to every member, independent of permissions
/// to create channels or spaces. Removing the shortcut keeps the saved grid.
Choice? dashboardChoice(BuildContext context, TldrScope scope) {
  final app = AppState.maybeOf(context);
  if (app == null) return null;
  if (scope.enabled(app)) {
    return Choice('Remove TL;DR dashboard', Lucide.layoutGrid, () => _remove(context, app, scope), hint: 'Your layout will be kept.');
  }
  return Choice('Add TL;DR dashboard', Lucide.grid2x2Plus, () {
    scope.setEnabled(app, true);
    if (context.mounted) _open(context, scope);
  }, hint: 'Only you will see it.');
}

/// The dashboard's own menu, from its row in the list and from its page.
void showDashboardMenu(BuildContext context, TldrScope scope) =>
    showChoices(context, title: 'TL;DR', choices: [?dashboardChoice(context, scope)]);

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
      // Held, or pressed with a mouse's other button.
      onLongPress: () => showDashboardMenu(context, scope),
      toggled: selected,
      semanticLabel: title,
      builder: (context, state) => Container(
        margin: t.spaceTree ? t.treeRowMargin : EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1),
        padding: t.spaceTree ? t.treeRowPadding : EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
        constraints: BoxConstraints(minHeight: t.spaceTree ? t.treeRowHeight - t.treeRowMargin.vertical : 40),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(t.radius('md')),
          color: selected ? (t.spaceTree ? t.selection : t.color('app-paper-3'))
              : state.focused || state.pressed ? t.color('app-paper-2') : null,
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
