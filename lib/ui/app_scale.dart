import 'dart:ui' show DisplayFeature;

import 'package:flutter/widgets.dart';

/// Lay out the app in a smaller logical viewport, then fit it to the whole
/// window. The theme, navigators and overlays all use the same coordinates.
class AppScale extends StatelessWidget {
  const AppScale({super.key, required this.child});
  final Widget child;

  static const _factor = 1.05;

  /// The number of window points per layout point. Standalone widgets and
  /// previews outside the app still use the window's coordinates directly.
  static double of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Scale>()?.factor ?? 1;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final size = media.size / _factor;
    final scaled = media.copyWith(
      size: size,
      devicePixelRatio: media.devicePixelRatio * _factor,
      padding: media.padding / _factor,
      viewPadding: media.viewPadding / _factor,
      viewInsets: media.viewInsets / _factor,
      systemGestureInsets: media.systemGestureInsets / _factor,
      displayFeatures: [
        for (final feature in media.displayFeatures)
          DisplayFeature(
            bounds: feature.bounds.topLeft / _factor & (feature.bounds.size / _factor),
            type: feature.type,
            state: feature.state,
          ),
      ],
    );
    return FittedBox(
      fit: BoxFit.fill,
      child: SizedBox.fromSize(
        size: size,
        child: _Scale(
          factor: _factor,
          child: MediaQuery(data: scaled, child: child),
        ),
      ),
    );
  }
}

class _Scale extends InheritedWidget {
  const _Scale({required this.factor, required super.child});
  final double factor;

  @override
  bool updateShouldNotify(_Scale oldWidget) => factor != oldWidget.factor;
}
