import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../kit/graphite.dart';
import '../common/app_scale.dart';
import '../dialup/bevel.dart' show isBevelChrome;
import '../common/text_scale.dart' show ScaledBy;

/// The extra increase for spaces and connected people, on top of [AppScale].
const sidebarSpaceScale = 1.05;

/// Fit the row to the sidebar at its natural height. This scales its padding,
/// icons and hit target together, including two-line and large-text rows.
class SidebarSpaceRow extends StatelessWidget {
  const SidebarSpaceRow({super.key, required this.child});
  final Widget child;

  /// Start participant pictures under the first letter of the space name.
  static double nameInset(Tokens t) {
    if (t.spaceTree) return (11 + 10 + t.lenOf('1.0625rem') + 10) * sidebarSpaceScale;
    final bevel = isBevelChrome(t);
    final mark = bevel ? 28.0 : t.lenOf('1.875rem');
    return ((bevel ? 0 : t.space(2)) + t.space(3) + mark + t.space(3) + 2) * sidebarSpaceScale;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => SizedBox(
      width: box.maxWidth,
      child: FittedBox(
        fit: BoxFit.fitWidth,
        child: SizedBox(width: box.maxWidth / sidebarSpaceScale, child: child),
      ),
    ),
  );
}

/// Cancel both increases for the letters only. The line still grows with
/// the row, and the device and Appearance preferences continue to apply.
class SpaceLabel extends StatelessWidget {
  const SpaceLabel(this.name, {super.key, required this.style});
  final String name;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final scale = AppScale.of(context) * sidebarSpaceScale;
    return Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textScaler: ScaledBy(MediaQuery.textScalerOf(context), 1 / scale),
      style: style.copyWith(height: style.height == null ? null : style.height! * scale),
    );
  }
}
