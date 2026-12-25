import 'package:flutter/widgets.dart';

import '../../app/app_seen.dart';

/// Keep the current frame while another window has focus. Flutter's Image
/// still resolves its first frame in a muted TickerMode, so a newly mounted
/// decoration never has to switch to different artwork or disappear.
class DecorativeMotion extends StatelessWidget {
  const DecorativeMotion({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    AppSeen.follow();
    return ValueListenableBuilder<bool>(
      valueListenable: AppSeen.front,
      child: child,
      builder: (_, front, art) => TickerMode(enabled: front, child: art!),
    );
  }
}
