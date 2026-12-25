/// The dock while a circle is open: Home first, back
/// to the conversations with the circle closed, then the circle's own places. The frame (lib/ui/shell/shell.dart) swaps
/// these in for the app's own rings while a circle is in the list's place, on a phone and a computer alike, and
/// answers them (AppShellState's circle dock). It wears the circle's face at its head and the circle's hue on the
/// ring shown, so it reads as the circle's at a glance and not as the app's own pill with other icons (Dial-Up's
/// taskbar stays as it is).
library;

import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../shell/nav_bar.dart';
import '../people/special_badges.dart' show uplinkLogoIcon;

/// The rings' ids, which the frame answers.
abstract final class CircleDock {
  static const home = 'home';
  static const spaces = 'circle-spaces';
  static const members = 'circle-members';
  static const newSpace = 'circle-new';
  static const settings = 'circle-settings';
  static const invite = 'circle-invite';

  /// The rings for [c]: Home, its spaces, its members (the drawer), a new space where this device may add one, and the
  /// app's Settings. Read by the name the circle's own menu gives them.
  static List<NavItem> items(Circle c, {required bool canEdit}) => [
        // Uplink's mark, as Home is everywhere else (lib/ui/shell/shell.dart `goHome`).
        const NavItem(id: home, icon: uplinkLogoIcon, label: 'Home', logo: true),
        const NavItem(id: spaces, icon: Lucide.layoutList, label: 'Spaces'),
        const NavItem(id: members, icon: Lucide.users, label: 'Members'),
        // No Invite of its own: adding people is in the Members drawer.
        // "New" on Dial-Up's taskbar, where "New space" was drawn smaller than the other words to fit.
        if (canEdit) const NavItem(id: newSpace, icon: Lucide.plus, label: 'New space', short: 'New'),
        // The app's Settings; the circle's own are in its menu, under its name.
        const NavItem(id: settings, icon: Lucide.settings, label: 'Settings'),
      ];
}
