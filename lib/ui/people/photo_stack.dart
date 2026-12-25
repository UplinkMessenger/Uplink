import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../appearance/backgrounds.dart';
import '../../kit/picture_decode.dart' show wholeDecodeHeight;
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../common/common.dart' show IconTap;
import '../look/interaction_motion.dart';

/// The chat still owns the image, its transfer and what happens on a press.
/// The optional small preview is safe to draw without requesting the full file.
class ChatPhoto {
  const ChatPhoto({required this.build, this.name, this.width = 0, this.height = 0, this.preview});

  final String? name;
  final int width, height;
  final ImageProvider? preview;
  final Widget Function(Size size, BoxFit fit) build;

  bool get hasSize => width > 0 && height > 0;
}

/// A single print or a swipeable stack. The photo area keeps the same height
/// across pages so portrait and landscape images don't move the conversation.
class PhotoStack extends StatefulWidget {
  const PhotoStack({super.key, required this.photos, this.maxWidth = double.infinity, this.naturalSingle = false});
  final List<ChatPhoto> photos;
  final double maxWidth;

  /// Phone parts carry no dimensions. Let the decoder and its remembered
  /// placeholder size a single picture, within the same limits as other chats.
  final bool naturalSingle;

  static double maxAcross(BuildContext context) => math.min(context.tokens.lenOf('46rem'), MediaQuery.sizeOf(context).width * .86);

  static double maxHeight(BuildContext context) => math.min(_tallest(context), MediaQuery.sizeOf(context).height * .48);

  static double _tallest(BuildContext context) => context.tokens.lenOf('30rem');

  /// How tall to unpack a picture drawn in a slot of [size] with [fit] ([fittedPicture]); null where it is cropped to
  /// fill it, which takes all of its width. For the tallest the slot can be with the window as wide as it is, not for
  /// its height now: a window made taller or shorter would unpack every picture in it again. In an album the decoder
  /// keeps that stable slot size even as the front frame follows the selected picture.
  static int? decodeHeight(BuildContext context, Size size, [BoxFit fit = BoxFit.contain]) =>
      fit == BoxFit.contain ? wholeDecodeHeight(context, size.height > size.width ? _tallest(context) : math.min(_tallest(context), size.width)) : null;

  @override
  State<PhotoStack> createState() => _PhotoStackState();
}

class _PhotoStackState extends State<PhotoStack> {
  static const _rim = 4.0;

  int _index = 0;
  bool _all = false;
  double _drag = 0;

  @override
  void didUpdateWidget(PhotoStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_index >= widget.photos.length) _index = 0;
    if (widget.photos.length < 2) _all = false;
  }

  void _show(int index) => setState(() {
    _index = index % widget.photos.length;
    _all = false;
  });

  @override
  Widget build(BuildContext context) {
    if (widget.photos.isEmpty) return const SizedBox.shrink();
    final t = context.tokens;
    final photos = widget.photos;
    final album = photos.length > 1;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final radius = lookCorner(t, '1rem', most: 1);
    final limit = math.min(widget.maxWidth, PhotoStack.maxAcross(context));
    final maxHeight = PhotoStack.maxHeight(context);
    return LayoutBuilder(
      builder: (context, box) {
        final available = math.min(limit, box.maxWidth);
        if (available < 24) return const SizedBox.shrink();
        if (_all) return _grid(context, available, radius);

        final first = photos.first;
        final pad = math.min(available * .02, 6.0);
        final inset = pad + 1;
        final ratio = first.hasSize ? first.width / first.height : 1.5;
        if (album) {
          final layers = math.min(photos.length - 1, 2);
          final shift = math.min(available * .038, 22.0);
          final room = available - layers * shift - math.max(inset, _rim) * 2;
          // Only the first picture sets the height. A swipe mustn't move the messages below.
          final height = math.min(maxHeight, room / ratio.clamp(1.05, 3.0));
          return _album(context, Size(room, height), available, shift, radius, rtl);
        }

        final room = available - inset * 2;
        final width = !first.hasSize ? room : math.min(room, math.max(96.0, maxHeight * ratio));
        final height = widget.naturalSingle ? maxHeight : math.min(maxHeight, width / ratio);
        final footer = first.hasSize || (first.name?.isNotEmpty ?? false);
        return Container(
          width: width + 2 * inset,
          decoration: BoxDecoration(
            color: t.color('app-paper-2'),
            boxShadow: const [BoxShadow(color: Color(0x10000000), offset: Offset(0, 2), blurRadius: 5)],
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: t.color('app-rule')),
          ),
          padding: EdgeInsets.fromLTRB(pad, pad, pad, footer ? 0 : pad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: height),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(math.max(0, radius - pad)),
                  child: KeyedSubtree(key: ValueKey(_index), child: first.build(Size(width, height), BoxFit.contain)),
                ),
              ),
              if (footer) _footer(context, first, width, rtl),
            ],
          ),
        );
      },
    );
  }

  Widget _album(BuildContext context, Size slot, double available, double shift, double radius, bool rtl) {
    final photos = widget.photos;
    final current = photos[_index], next = photos[(_index + 1) % photos.length];
    final t = context.tokens;
    final fitted = current.hasSize
        ? applyBoxFit(BoxFit.contain, Size(current.width.toDouble(), current.height.toDouble()), slot).destination
        : slot;
    // Leave a target for All even on a panorama or a very narrow screenshot.
    final size = Size(math.min(slot.width, math.max(48, fitted.width)), math.min(slot.height, math.max(44, fitted.height)));
    final frame = size.width + 2 * _rim;
    final stage = slot.height + 2 * _rim;
    final layers = math.min(photos.length - 1, 2);
    // A wide preview can fill the side. Keep narrow prints overlapping and show
    // only the stacked edges when the sender hasn't supplied a thumbnail.
    final ratio = next.hasSize ? (next.width / next.height).clamp(.5, 2.5) : 1.5;
    final backHeight = math.min((size.height + 2 * _rim) * .91, (available - (layers - 1) * shift - _rim) / ratio);
    final reveal = next.preview == null ? 0.0 : math.min(slot.width - size.width, backHeight * ratio * .75);
    final rounded = BorderRadius.circular(radius);

    Widget back(int depth) {
      final photo = photos[(_index + depth) % photos.length];
      final preview = photo.preview;
      final h = depth == 1 ? backHeight : backHeight * .92;
      final paper = t.color('app-paper-2');
      return PositionedDirectional(
        start: depth * shift,
        width: frame + reveal,
        top: (stage - h) / 2,
        height: h,
        child: Transform.rotate(
          key: ValueKey('photo-preview-$depth'),
          angle: (rtl ? -1 : 1) * depth * .015,
          child: GlacierPressable(
            onPressed: preview == null ? null : () => _show(_index + depth),
            excludeSemantics: preview == null,
            semanticLabel: photo.name ?? 'Picture'.t,
            builder: (context, state) => DecoratedBox(
              decoration: BoxDecoration(
                color: Color.lerp(paper, t.color('app-ink'), .09 * depth),
                border: Border.all(color: state.focused ? t.color('app-accent') : paper, width: 2),
                borderRadius: rounded,
                image: preview == null ? null : DecorationImage(image: preview, fit: BoxFit.cover, onError: (_, _) {}),
              ),
            ),
          ),
        ),
      );
    }

    final front = Container(
      width: frame,
      height: size.height + 2 * _rim,
      decoration: BoxDecoration(
        color: t.color('app-paper-2'),
        border: Border.all(color: t.color('app-rule')),
        boxShadow: const [BoxShadow(color: Color(0x40000000), offset: Offset(0, 3), blurRadius: 9)],
        borderRadius: rounded,
      ),
      padding: const EdgeInsets.all(_rim - 1),
      // Tight layout constraints fit the frame. Keep the decode width independent of window height.
      child: _albumImage(context, size.width, current.build(slot, BoxFit.contain), radius),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _show(_index + (rtl ? 1 : -1)),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _show(_index + (rtl ? -1 : 1)),
      },
      child: SizedBox(
        width: available,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragStart: (_) => _drag = 0,
              onHorizontalDragUpdate: (d) => _drag += d.delta.dx,
              onHorizontalDragEnd: (d) {
                final dx = d.velocity.pixelsPerSecond.dx;
                if (_drag.abs() < math.min(32, available * .15) && dx.abs() < 350) return;
                final forward = (dx.abs() >= 350 ? dx : _drag) < 0;
                _show(_index + (forward != rtl ? 1 : -1));
              },
              child: SizedBox(
                width: available,
                height: stage,
                child: Stack(
                  alignment: AlignmentDirectional.centerStart,
                  children: [
                    for (var depth = layers; depth > 0; depth--) back(depth),
                    front,
                  ],
                ),
              ),
            ),
            _footer(context, current, available, rtl),
          ],
        ),
      ),
    );
  }

  Widget _albumImage(BuildContext context, double width, Widget picture, double radius) {
    final t = context.tokens;
    final image = ClipRRect(
      borderRadius: BorderRadius.circular(math.max(0, radius - _rim)),
      child: KeyedSubtree(key: ValueKey(_index), child: picture),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        MotionCue(value: _index, cue: Cue.swap, ms: 175, child: image),
        PositionedDirectional(
          top: 0,
          end: 0,
          child: GlacierPressable(
            semanticLabel: 'All'.t,
            onPressed: () => setState(() => _all = true),
            builder: (context, state) => Container(
              alignment: Alignment.center,
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(state.focused ? 0xEC101018 : 0xB8101018),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const AppIcon(Lucide.layoutGrid, size: 15, color: Color(0xFFFFFFFF), wash: false),
                      if (width >= 200) ...[
                        const SizedBox(width: 6),
                        Text(
                          'All'.t,
                          style: pageText(t, t.fontSize('xs'), color: const Color(0xFFFFFFFF), weight: 'semibold'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _footer(BuildContext context, ChatPhoto current, double width, bool rtl) {
    final t = context.tokens;
    final ink = t.color('app-ink');
    final photos = widget.photos;
    final album = photos.length > 1;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: album ? 40 : 30),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 4),
              child: Text(
                current.name ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: pageText(t, t.fontSize('xs'), color: ink),
              ),
            ),
          ),
          if (album) ...[
            IconTap(
              icon: rtl ? Lucide.chevronRight : Lucide.chevronLeft,
              label: 'Previous image',
              size: 17,
              box: math.min(44, width * .28),
              onPressed: () => _show(_index - 1),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: width * .4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${_index + 1} / ${photos.length}',
                  textDirection: TextDirection.ltr,
                  style: pageText(t, t.fontSize('xs'), color: ink),
                ),
              ),
            ),
            IconTap(
              icon: rtl ? Lucide.chevronLeft : Lucide.chevronRight,
              label: 'Next image',
              size: 17,
              box: math.min(44, width * .28),
              onPressed: () => _show(_index + 1),
            ),
          ] else if (current.hasSize && width >= 170)
            Text(
              '${current.width} × ${current.height}',
              textDirection: TextDirection.ltr,
              style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2')),
            ),
        ],
      ),
    );
  }

  Widget _grid(BuildContext context, double width, double radius) {
    final t = context.tokens;
    const gap = 5.0;
    final cols = math.min(widget.photos.length, width >= 520 ? 3 : 2);
    final side = (width - (cols - 1) * gap) / cols;
    final size = Size(side, side * .82);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => _show(_index)},
      child: SizedBox(
        width: width,
        child: Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (i, photo) in widget.photos.indexed)
              GlacierPressable(
                selected: i == _index,
                semanticLabel: '${photo.name ?? 'Picture'.t}, ${i + 1} / ${widget.photos.length}',
                onPressed: () => _show(i),
                builder: (context, state) => Container(
                  width: side,
                  height: size.height,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(radius),
                    border: Border.all(
                      width: 2,
                      color: state.focused || i == _index ? t.color('app-accent') : const Color(0x00000000),
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(math.max(0, radius - 2)),
                    child: ExcludeSemantics(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ExcludeFocus(child: IgnorePointer(child: _thumbnail(photo, size))),
                          if (side >= 68)
                            PositionedDirectional(
                              start: 6,
                              top: 6,
                              child: DecoratedBox(
                                decoration: BoxDecoration(color: const Color(0xA6101018), borderRadius: BorderRadius.circular(12)),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                  child: Text('${i + 1}', style: pageText(t, t.fontSize('xs'), color: const Color(0xFFFFFFFF))),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // Use a supplied preview before asking the chat to load another original.
  Widget _thumbnail(ChatPhoto photo, Size size) {
    final preview = photo.preview;
    if (preview == null) return photo.build(size, BoxFit.cover);
    return Image(image: preview, fit: BoxFit.cover, errorBuilder: (_, _, _) => photo.build(size, BoxFit.cover));
  }
}
