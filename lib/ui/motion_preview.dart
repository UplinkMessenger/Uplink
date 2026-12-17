import 'package:flutter/widgets.dart';

/// Anchors for reviewing proposed interactions on the real controls in Studio.
/// Outside a review the original widget is returned, with no subtree, gesture
/// handler or animation controller added to the app.
enum MotionTarget {
  metrics,
  deck,
  replies,
  rail,
  network,
  unread,
  attachment,
  send,
  emoji,
  circle,
  channel,
  pins,
  member,
  microphone,
  speaker,
  folder,
  document,
  upload,
  contact,
  profile,
  note,
  plugin,
  settings,
  wallet,
  markRead,
  search,
  suggestions,
  identity,
  callTools,
  fileMode,
  inspector,
  feedback,
}

typedef PreviewBuilder = Widget Function(MotionTarget target, Widget child, Object? value, bool selected, int? order);

class MotionPreview extends InheritedWidget {
  const MotionPreview({super.key, required this.wrap, required super.child});
  final PreviewBuilder wrap;

  @override
  bool updateShouldNotify(MotionPreview oldWidget) => oldWidget.wrap != wrap;
}

extension MotionAnchor on Widget {
  Widget previewMotion(BuildContext context, MotionTarget target, {Object? value, bool selected = true, int? order}) {
    final preview = context.dependOnInheritedWidgetOfExactType<MotionPreview>();
    return preview?.wrap(target, this, value, selected, order) ?? this;
  }
}
