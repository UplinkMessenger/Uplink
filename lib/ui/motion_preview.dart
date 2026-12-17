part of 'interaction_motion.dart';

/// Studio overrides playback for replay, comparison and slow motion.
typedef PreviewBuilder = Widget Function(ControlEffect target, Widget child, Object? value, bool selected, int? order);

class MotionPreview extends InheritedWidget {
  const MotionPreview({super.key, required this.wrap, this.enabled = true, this.speed = 1, required super.child});
  final bool enabled;
  final double speed;
  final PreviewBuilder wrap;

  @override
  bool updateShouldNotify(MotionPreview oldWidget) => oldWidget.wrap != wrap || oldWidget.enabled != enabled || oldWidget.speed != speed;
}
