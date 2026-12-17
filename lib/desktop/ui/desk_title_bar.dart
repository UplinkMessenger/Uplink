import '../../ui/souls.dart' show SoulsChip, showSouls;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../ui/common.dart' show Choice, MenuTarget, showChoices;
import '../../ui/app_scale.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../art/lucide.g.dart';
import '../../art/lucide_more.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../sms.dart' show Sms;
import '../../ui/nav_bar.dart' show HoverTip;
import '../../ui/nav_history.dart';
import '../../ui/dialup/bevel.dart' show DialupColors, isBevelChrome;
import '../../ui/feedback_screen.dart';
import '../../ui/relay_pill.dart';
import '../../ui/shell.dart' show AppShell;
import '../../ui/vpn_pill.dart';
import '../../platform_info.dart';
import '../../ui/window_chrome.dart';
import '../../ui/window_title.dart';
import 'windows_caption.dart';

/// The Mac window's title strip (Matt, 2026-11-19: "I want the top bar where we drag like the window titlebar to house
/// these buttons we can roll a custom titlebar if we need to that's a bit thicker to fit the content"): across the
/// whole window above every page, in the look's colours, the three window buttons centred at its left
/// (macos/Runner/MainFlutterWindow.swift places them by the height said here), in the middle the name of what is open
/// (the circle, the conversation, or the app's own with neither: lib/ui/window_title.dart), and the
/// app's own buttons at its right: Share feedback, and whatever else is put in [extras]. After the window's buttons,
/// Back and Forward (Matt, 2026-12-02: "add forward and back arrows to the titlebar section on the app and fully wire
/// the navigation functionality"): through the places the window has shown, as a browser's are
/// (lib/ui/nav_history.dart). Pressed and dragged anywhere else it moves the window; a double click zooms it, as a
/// title bar does ([WindowDragArea]).
class DeskTitleBar extends StatelessWidget {
  const DeskTitleBar({super.key, required this.navigator, this.onReviewSync});

  final VoidCallback? onReviewSync;

  /// The app's navigator: the strip stands above it, so what its buttons open goes there.
  final GlobalKey<NavigatorState> navigator;

  /// How tall the strip is: a little more than the Mac's own, to fit buttons.
  static const double height = 40;

  /// Counted up after a page comes to or goes from the app's navigator ([watch]): Back closes what is open on it (a
  /// drawer, a page over the whole window) before the window goes anywhere.
  static final ValueNotifier<int> rootChanged = ValueNotifier<int>(0);

  /// What the app's navigator is watched with, for [rootChanged].
  static NavigatorObserver watch() => NavTold(() => WidgetsBinding.instance.addPostFrameCallback((_) => rootChanged.value++));

  /// More buttons for the strip's right end, before Share feedback, each made with the app's navigator.
  static final List<Widget Function(BuildContext context, GlobalKey<NavigatorState> navigator)> extras = [];

  /// Whether signing up or in, or what comes before the app (linking a phone, the offer of an account, opening again),
  /// fills the window: the strip then holds the title alone, with the window's own buttons, none of the app's (Matt,
  /// 2026-12-10: "Don't show the titlebar stardust, share feedback or other controls on the sign up / onboarding
  /// flow"). Said by the computer's home (lib/desktop/main.dart, DeskHome), and as the app starts, before its first
  /// frame.
  static final ValueNotifier<bool> setup = ValueNotifier<bool>(false);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([MacChrome.covered, setup, MacChrome.onboarding]),
        // Nothing of it under a video at full screen, which is drawn over the pages below this strip alone. Bare over
        // a page of signing up that is open over the app too (the recovery words, MacChrome.onboarding).
        builder: (context, _) => MacChrome.covered.value
            ? const SizedBox.shrink()
            // In the rail's tone (Matt, 2026-12-12: "make the top titlebar on mac the same color as the navigation
            // rail"): the rail and the strip are one frame round the app's body (UnderStrip, lib/ui/window_chrome.dart).
            // Only Uplink's own look gives the rail a tone of its own; under the others both are the page's.
            : GlacierScope(classes: const {'app-side', 'app-rail'}, child: Builder(builder: (context) => _strip(context, bare: setup.value || MacChrome.onboarding.value > 0))),
      );

  /// Back and Forward: each lit only while it has somewhere to go; then the list's toggle.
  Widget _arrows({required bool compact}) => ValueListenableBuilder<NavHistory?>(
        valueListenable: NavHistory.live,
        builder: (context, history, _) => ListenableBuilder(
          listenable: Listenable.merge([history, rootChanged]),
          builder: (context, _) {
            final nav = navigator.currentState;
            // Something on the app's navigator over the frame: Back closes it, and Forward waits.
            final over = history != null && (nav?.canPop() ?? false);
            VoidCallback? recent(bool forward) {
              final root = nav?.overlay?.context;
              if (over || root == null || history == null || history.goTo == null || history.over) return null;
              return () {
                final places = history.nearby(forward: forward).toList();
                if (places.isEmpty || !root.mounted) return;
                showChoices(root, title: forward ? 'Forward' : 'Back', choices: [
                  for (final place in places)
                    Choice(place.title ?? place.side, forward ? Lucide.arrowRight : Lucide.arrowLeft, () => history.goTo!(place)),
                ]);
              };
            }
            return Row(mainAxisSize: MainAxisSize.min, children: [
              _Arrow(
                key: const ValueKey('desk-back'),
                icon: Lucide.chevronLeft,
                label: 'Back',
                onMenu: recent(false),
                onPressed: over ? () => nav?.maybePop() : (history?.canBack ?? false) ? () => history?.goBack?.call() : null,
              ),
              _Arrow(
                key: const ValueKey('desk-forward'),
                icon: Lucide.chevronRight,
                label: 'Forward',
                onMenu: recent(true),
                onPressed: !over && (history?.canForward ?? false) ? () => history?.goForward?.call() : null,
              ),
              // Show or hide the list, to the arrows' right (Matt, 2026-12-03: "add a sidebar toggle in the titlebar
              // to the right of the arrows"): as the keys do (KeyCommand.toggleSidebar), so only beside something
              // open on a wide window; lit while the list is put away.
              if (!compact) Padding(
                padding: const EdgeInsetsDirectional.only(start: 4),
                child: _Arrow(
                  key: const ValueKey('desk-sidebar'),
                  icon: Lucide.panelLeft,
                  label: 'Show or hide the list',
                  on: history?.sideHidden ?? false,
                  onPressed: !over && (history?.canToggleSide ?? false) ? () => history?.toggleSide?.call() : null,
                ),
              ),
            ]);
          },
        ),
      );

  void _open(ValueChanged<BuildContext> action) {
    final under = navigator.currentContext;
    if (under != null) action(under);
  }

  // The map popovers need more room than a phone-sized window. Link straight
  // to the corresponding settings here and keep the title free for dragging.
  Widget _more(BuildContext context) {
    return GlacierMenu(
      placement: Placement.bottomEnd,
      ariaLabel: 'More'.t,
      trigger: (context, trigger) => _Arrow(
        key: const ValueKey('desk-more'),
        icon: Lucide.ellipsis,
        label: 'More',
        on: trigger.isOpen,
        onPressed: trigger.toggle,
      ),
      children: [
        if (onReviewSync != null)
          GlacierMenuItem(icon: const AppIcon(Lucide.refreshCw, size: 16), onSelect: onReviewSync, child: const Tr('Clear cache and resync')),
        for (final make in extras) make(context, navigator),
        if (!PlatformInfo.isWeb)
          GlacierMenuItem(icon: const AppIcon(Lucide.globe, size: 16), onSelect: () => _open(openVpnSettings), child: const Tr('VPN settings')),
        if (!PlatformInfo.isWeb && Sms.ownNetwork && relayPillShown(AppState.maybeOf(context)))
          GlacierMenuItem(icon: const AppIcon(Lucide.shield, size: 16), onSelect: () => _open(openRelaySettings), child: const Tr('Relay settings')),
        GlacierMenuItem(icon: const AppIcon(LucideMore.messageSquareWarning, size: 16), onSelect: () => _open(FeedbackButton.open), child: const Tr('Share feedback')),
      ],
    );
  }

  /// The strip; [bare] while signing up or in ([setup]): its title alone, between the window's own buttons and the end.
  Widget _strip(BuildContext context, {required bool bare}) {
    final t = context.tokens;
    final dialup = isBevelChrome(t);
    final ground = dialup ? DialupColors.of(t).chrome : t.color('glacier-bg');
    MacChrome.sayStrip(height: height * AppScale.of(context), dark: ground.computeLuminance() < 0.4);
    final room = t.space(1);
    // On Windows the window's own three buttons at the end, the full height of the strip, and outside the part that
    // drags the window (lib/desktop/ui/windows_caption.dart); with them the strip starts with Back, a gap before it.
    final buttons = MacChrome.windowsButtons;
    final compact = MediaQuery.sizeOf(context).width < AppShell.wideAt;
    final row = WindowDragArea(
      child: Padding(
        // The Mac's window buttons stay on the left in right-to-left layouts too.
        padding: EdgeInsets.only(left: buttons ? t.space(2) : MacChrome.stripStart, right: t.space(2)),
        child: Row(children: [
          if (!bare) _arrows(compact: compact),
          Expanded(
            child: Center(
              // The circle or conversation that is open, where one is, and the app's name otherwise (Matt,
              // 2026-11-24: "show the active circle or conversation name in the titlebar where the "ghost messaging"
              // title is"; lib/ui/window_title.dart). The window is told too, for the Window menu and Mission Control.
              child: ValueListenableBuilder<String?>(
                valueListenable: WindowTitle.now,
                builder: (context, open, _) {
                  final name = open ?? WindowTitle.app;
                  MacChrome.sayTitle(name);
                  return Text(name, key: const ValueKey('desk-title'), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color(open == null ? 'app-ink-3' : 'app-ink-2')));
                },
              ),
            ),
          ),
          if (!bare && !compact) ...[
            if (onReviewSync != null) Padding(padding: EdgeInsetsDirectional.only(start: room), child: _ReviewSyncButton(onReviewSync!)),
            for (final make in extras) Padding(padding: EdgeInsetsDirectional.only(start: room), child: make(context, navigator)),
            // A shield, then the relay in use, its city and ping, pressed for privacy's switches and the map of every official relay, to move or to take it off the
            // strip (lib/ui/relay_pill.dart;
            // Matt, 2026-12-05: "add a status pill to the titlebar that we can hover to see all the offical relay status").
            // The VPN, a globe beside the shield, pressed for its switch, the places it leaves through with their flags,
            // and the map with where this computer appears (lib/ui/vpn_pill.dart; Matt, 2026-12-08).
            if (!PlatformInfo.isWeb) Padding(padding: EdgeInsetsDirectional.only(start: room), child: VpnPill(side: 28, under: () => navigator.currentContext)),
            if (!PlatformInfo.isWeb && relayPillShown(AppState.maybeOf(context))) Padding(padding: EdgeInsetsDirectional.only(start: room), child: RelayPill(side: 28, under: () => navigator.currentContext)),
            // IP masking and Tor are in the relay pill's popunder, behind its shield (Matt, 2026-12-07: "move ip masking,
            // onion router and the relay into one popunder that has a shield icon").
          ],
          if (!bare) ...[
            // Keep the gift listener active at every width.
            Padding(
              padding: EdgeInsetsDirectional.only(start: room),
              child: SoulsChip(side: 28, compact: compact, onOpen: () => _open(showSouls)),
            ),
            Padding(
              padding: EdgeInsetsDirectional.only(start: room),
              child: compact ? _more(context) : FeedbackButton(side: 28, onOpen: () => _open(FeedbackButton.open)),
            ),
          ],
        ]),
      ),
    );
    return Container(
      key: const ValueKey('desk-title-bar'),
      height: height,
      // No line under it: the body's card draws its own edge (AppShell), and the Dial-Up eras' chrome keeps theirs.
      decoration: BoxDecoration(color: ground, border: dialup ? Border(bottom: BorderSide(color: t.color('app-rule'))) : null),
      child: !buttons
          ? row
          : Stack(children: [
              Positioned.fill(
                child: Row(children: [
                  Expanded(child: row),
                  WindowsCaptionButtons(height: dialup ? height - 1 : height, ink: dialup ? DialupColors.of(t).onChrome : t.color('app-ink-2')),
                ]),
              ),
              // The top edge resizes the window, over the buttons too, as Windows' title bar's did.
              const Positioned(left: 0, right: 0, top: 0, child: WindowsTopEdge()),
            ]),
    );
  }
}

class _ReviewSyncButton extends StatelessWidget {
  const _ReviewSyncButton(this.onPressed);
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final compact = MediaQuery.sizeOf(context).width < 900;
    final ink = t.color('app-ink');
    return HoverTip(
      below: true,
      message: 'Restart Review and reload chats, circles and servers',
      child: GlacierPressable(
        key: const ValueKey('review-resync'),
        semanticLabel: 'Clear cache and resync',
        onPressed: onPressed,
        builder: (context, state) => GlacierFocusRing(
          visible: state.focused,
          radius: 14,
          child: Container(
            height: 28,
            padding: EdgeInsets.symmetric(horizontal: compact ? 6 : t.space(3)),
            decoration: BoxDecoration(
              color: t.color(state.pressed || state.hovered ? 'app-paper-3' : 'app-paper-2'),
              border: Border.all(color: t.color('app-rule')),
              borderRadius: BorderRadius.circular(14),
            ),
            child: ExcludeSemantics(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                AppIcon(Lucide.refreshCw, size: 16, color: ink),
                if (!compact) ...[
                  SizedBox(width: t.space(1) + 2),
                  Text('Clear cache & resync', maxLines: 1, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// One of the strip's arrows (or the list's toggle): its sign alone, a disc under it while pressed or pointed at, or
/// while [on], faint with nowhere to go.
class _Arrow extends StatelessWidget {
  const _Arrow({super.key, required this.icon, required this.label, required this.onPressed, this.onMenu, this.on = false});
  final VoidCallback? onMenu;
  final LucideIcon icon;
  final String label;
  final VoidCallback? onPressed;
  final bool on;

  static const double side = 28;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final dialup = isBevelChrome(t);
    final off = onPressed == null;
    return MenuTarget(open: off ? null : onMenu, child: GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label.t,
      builder: (context, state) {
        final ink = dialup ? DialupColors.of(t).onChrome : t.color('app-ink-2');
        final lit = !off && (state.pressed || state.hovered);
        return GlacierFocusRing(
          visible: state.focused,
          radius: side,
          child: Container(
            width: side,
            height: side,
            decoration: BoxDecoration(shape: BoxShape.circle, color: (lit || (on && !off)) && !dialup ? t.color(state.pressed ? 'app-paper-3' : 'app-paper-2') : const Color(0x00000000)),
            alignment: Alignment.center,
            child: Opacity(opacity: off ? 0.35 : 1, child: AppIcon(icon, size: 18, color: ink)),
          ),
        );
      },
    ));
  }
}
