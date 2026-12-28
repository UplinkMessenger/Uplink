/// How the app is got round. Chosen in Settings › Developer; lib/ui/shell/shell.dart draws it.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import '../../app_state.dart';
import '../../art/app_icon.dart';

/// The ways round the app, each with the name, the line and the icon Settings › Developer shows for it.
enum NavStyle {
  /// As it was: the pill, which a circle swaps for its own dock, which Settings hides on a phone, and which a space's
  /// call beside the list gives way to.
  classic('Changing dock', 'The earlier way: the pill becomes a circle\'s own dock inside a circle and goes away under Settings on a phone.', Lucide.repeat),

  /// The app's own pill, the same five rings on every page: a circle's places are in its menu, under its name.
  dock('One dock', 'The same pill on every page: New, Messages, Contacts, Archive and Settings. A circle\'s members, new spaces and settings are in its menu, under its name.', Lucide.layoutGrid),

  /// The default rail keeps Contacts above the circles and Settings at the foot.
  rail('Rail with circles', 'Home and Contacts above your circles, with Settings at the bottom. My files and Archived are in Messages.', Lucide.panelLeft);

  const NavStyle(this.label, this.description, this.icon);
  final String label;
  final String description;
  final LucideIcon icon;

  static const pref = 'dev_nav_style';

  /// What a device that never chose has: the rail.
  static final fallback = NavStyle.values.byName(core.windowStyle('').name);

  /// The one chosen on this device, kept under [pref] by name; [fallback] where none, or a name no longer known.
  static NavStyle of(AppState app) => NavStyle.values.byName(core.windowStyle(app.choice(pref, '')).name);

  /// Every page has the same navigation: no circle's dock swapped in, nothing hidden under Settings.
  bool get unified => core.windowStyle(name).unified;
}
