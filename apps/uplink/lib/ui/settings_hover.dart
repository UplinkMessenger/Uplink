import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

/// Selection and press take precedence over hover. Read the parent control's
/// pointer state so icons, labels and empty row space behave as one target.
class SettingsHover extends StatelessWidget {
  const SettingsHover({super.key, required this.color, required this.hovered, required this.active, required this.child});

  final Color color;
  final bool active;
  final bool hovered;
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: active ? context.tokens.color('app-paper-3') : hovered ? color : const Color(0x00000000),
        child: child,
      );
}
