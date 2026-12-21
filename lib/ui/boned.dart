/// The real thing in bones: [Boned] lays a widget out as it is and paints its words, pictures and icons as grey shapes
/// (Matt, 2026-12-12: "making every single thing that's async a skeletal loader", "make sure they maintain the same exact
/// shape as the real thing"). What stands there while something loads is the very widget that will, given stand-in words
/// ([boneWords]): the same padding, the same lines, the same corners in every look, so nothing moves when it comes.
library;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../kit/settings_kit.dart' show PaneRow, SettingRow;
import 'dialup/bevel.dart' show isBevelChrome;
import 'common/skeleton.dart';

/// [child], laid out as it is and drawn in bones. It can't be pressed, isn't read aloud and its animations rest.
/// [label], what is being waited for, is read in its place; null inside a [Skeleton] that says it for several.
class Boned extends StatelessWidget {
  const Boned({super.key, this.label = 'Loading', required this.child});

  /// One of several under one [Skeleton], which holds the light and says what is loading.
  const Boned.part({super.key, required this.child}) : label = null;

  final String? label;
  final Widget child;

  /// Whether [context] is in something drawn in bones, its words stand-ins: nothing is to be asked of anyone about them (a
  /// translation, a picture, a link's card).
  static bool within(BuildContext context) => context.getInheritedWidgetOfExactType<_InBones>() != null;

  @override
  Widget build(BuildContext context) {
    // An outer Boned already walks this subtree and owns its semantics.
    // Don't create an idle clock and a second renderer for every nested row.
    if (within(context)) return child;
    final drawn = IgnorePointer(
      child: ExcludeFocus(
        child: ExcludeSemantics(
          child: TickerMode(enabled: false, child: _InBones(child: Builder(builder: (context) => _Bones(child: child)))),
        ),
      ),
    );
    // Alone, with nothing to say, it still has the light.
    if (label == null && Skeleton.clockOf(context) != null) return drawn;
    return Skeleton(label: label, child: drawn);
  }
}

class _InBones extends InheritedWidget {
  const _InBones({required super.child});
  @override
  bool updateShouldNotify(_InBones old) => false;
}

/// A row of a settings card being read: the kit's own [SettingRow] with stand-in words, so the card is as tall as it will
/// be. [icon] the row's own where it is the same for all of them, else a stand-in of its [face]'s size; [hint], [value]
/// and [label]'s lengths in letters, none where 0.
class BonedRow extends StatelessWidget implements PaneRow {
  const BonedRow({super.key, this.i = 0, this.icon, this.face, this.label = 18, this.hint = 0, this.value = 0, this.control, this.press = false, this.said});

  /// Its place in the list: each has words of its own length.
  final int i;
  final Widget? icon;
  final double? face;
  final int label, hint, value;
  final Widget? control;

  /// The row is a button, with a chevron.
  final bool press;

  /// What is being waited for, on the first of several.
  final String? said;

  /// [count] of them.
  static List<Widget> many(int count, {Widget? icon, double? face, int label = 18, int hint = 0, int value = 0, Widget? control, bool press = false, String said = 'Loading'}) =>
      [for (var i = 0; i < count; i++) BonedRow(i: i, icon: icon, face: face, label: label, hint: hint, value: value, control: control, press: press, said: i == 0 ? said : null)];

  static void _nothing() {}

  @override
  Widget build(BuildContext context) => Boned(
        label: said,
        child: SettingRow(
          icon: icon ?? (face == null ? null : SizedBox.square(dimension: face, child: const DecoratedBox(decoration: BoxDecoration(color: Color(0xFF808080), shape: BoxShape.circle)))),
          label: boneWords(label, i),
          hint: hint == 0 ? null : Text(boneWords(hint, i + 2)),
          value: value == 0 ? null : Text(boneWords(value, i + 4)),
          control: control,
          onPress: press ? _nothing : null,
        ),
      );
}

/// [child] in bones while [waiting], itself after: a row or a part that is laid out the same whatever it will say. It is
/// one of a card's rows ([PaneRow]) where [child] is one.
Widget bonedWhile(bool waiting, Widget child, {String? label}) =>
    !waiting ? child : (child is PaneRow ? _BonedPane(label: label, child: child) : Boned(label: label, child: child));

class _BonedPane extends StatelessWidget implements PaneRow {
  const _BonedPane({this.label, required this.child});
  final String? label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Boned(label: label, child: child);
}

/// Words not known yet, as a bar of bone in the line they will stand in: a balance, a count, a row's answer. [standIn]
/// is as long as they will be, more or less, and [style] is theirs.
class BonedText extends StatelessWidget {
  const BonedText(this.standIn, {super.key, this.style, this.label = 'Loading', this.textAlign});
  final String standIn;
  final TextStyle? style;
  final String? label;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final words = Text(standIn, style: style, textAlign: textAlign, maxLines: 1, overflow: TextOverflow.ellipsis);
    return label == null ? Boned.part(child: words) : Boned(label: label, child: words);
  }
}

/// Its child is one shape in bones, whatever is in it: a message's bubble, a button. Outside [Boned] it is its child.
class BoneWhole extends SingleChildRenderObjectWidget {
  const BoneWhole({super.key, required super.child}) : round = false;

  /// One whose drawing is a disc (a coin's face, drawn by a painter, which can't be asked what it draws).
  const BoneWhole.round({super.key, required super.child}) : round = true;
  final bool round;
  @override
  RenderObject createRenderObject(BuildContext context) => RenderBoneWhole(round);

  @override
  void updateRenderObject(BuildContext context, RenderBoneWhole renderObject) => renderObject.round = round;
}

class RenderBoneWhole extends RenderProxyBox {
  RenderBoneWhole(this.round);
  bool round;
}

/// [count] of the real rows in bones, for a list being read: as tall as they are, or with [fill] as many as fit the room,
/// cut off at its foot.
class BonedList extends StatelessWidget {
  const BonedList({super.key, required this.count, required this.row, this.label = 'Loading', this.fill = false, this.padding = EdgeInsets.zero, this.reverse = false});
  final int count;

  /// The real row with stand-in words, the [int]th: a length of its own for each, so the list is no ladder.
  final Widget Function(BuildContext, int) row;
  final String label;
  final bool fill, reverse;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Boned(
        label: label,
        child: fill
            ? ListView.builder(
                // A skeleton never scrolls. There is no next screen to prebuild.
                scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                addAutomaticKeepAlives: false,
                addRepaintBoundaries: false,
                addSemanticIndexes: false,
                physics: const NeverScrollableScrollPhysics(),
                primary: false,
                padding: padding,
                reverse: reverse,
                itemCount: count,
                itemBuilder: row,
              )
            : Padding(
                padding: padding,
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (var i = 0; i < count; i++) Builder(builder: (context) => row(context, i))]),
              ),
      );
}

/// Stand-in words [letters] long, more or less: another length for each [i]. Never seen, only measured.
String boneWords(int letters, [int i = 0]) {
  const lengths = [1.0, 0.7, 1.2, 0.85, 1.1, 0.6, 0.95, 1.3];
  const words = 'lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore et dolore magna aliqua ';
  final n = (letters * lengths[i % lengths.length]).round().clamp(1, 4000);
  final at = (i * 7) % 40;
  final all = words.substring(at) + words * (n ~/ words.length + 1);
  // Neither end a space, which would be no part of the line.
  return all.trimLeft().substring(0, n).trimRight().padRight(n, 'n');
}

class _Bones extends SingleChildRenderObjectWidget {
  const _Bones({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) {
    final r = RenderBoned();
    updateRenderObject(context, r);
    return r;
  }

  @override
  void updateRenderObject(BuildContext context, RenderBoned renderObject) {
    final t = context.tokens;
    final (rest, light) = Bone.colours(t);
    renderObject.take(rest: rest, light: light, square: isBevelChrome(t), clock: Skeleton.clockOf(context), window: MediaQuery.sizeOf(context));
  }
}

/// One thing to draw: a shape of bone, or a surface as the widget has it (a card's ground and edge).
class _Shape {
  _Shape(this.box, this.to, {this.decoration, this.direction = TextDirection.ltr, this.clips = const []});
  final RRect box;
  final Matrix4 to;
  final Decoration? decoration;
  final TextDirection direction;

  /// What its surroundings cut it to, in [RenderBoned]'s own measure.
  final List<Path> clips;

  // Nearly every shape is just translated. Draw those directly and compute
  // paths for clipped or transformed shapes once per layout, never per tick.
  late final Offset? translation = MatrixUtils.getAsTranslation(to);
  late final RRect? translated = translation == null ? null : box.shift(translation!);
  late final Path? path = () {
    if (clips.isEmpty && (decoration != null || translated != null)) return null;
    final d = decoration;
    var path = (Path()
          ..addRRect(d is BoxDecoration && d.shape == BoxShape.circle ? RRect.fromRectXY(box.outerRect, box.width / 2, box.height / 2) : box))
        .transform(to.storage);
    final r = path.getBounds().deflate(0.5);
    var whole = true;
    for (final c in clips) {
      if ([r.topLeft, r.topRight, r.bottomLeft, r.bottomRight].every(c.contains)) continue;
      whole = false;
      path = Path.combine(PathOperation.intersect, path, c);
    }
    return whole && (d != null || translated != null) ? null : path;
  }();
}

/// Lays its child out and, in its place, paints what is in it as bones.
class RenderBoned extends RenderProxyBox {
  Color _rest = const Color(0x00000000), _light = const Color(0x00000000);
  bool _square = false;
  Size _window = Size.zero;
  Animation<double>? _clock;

  /// Found in the child at the last painting that wasn't the light's alone.
  List<_Shape>? _shapes;
  bool _lightOnly = false;
  double _last = 0;

  void take({required Color rest, required Color light, required bool square, required Animation<double>? clock, required Size window}) {
    if (identical(clock, _clock) && rest == _rest && light == _light && square == _square && window == _window) return;
    if (!identical(clock, _clock)) {
      if (attached) _clock?.removeListener(_lit);
      _clock = clock;
      if (attached) _clock?.addListener(_lit);
    }
    _rest = rest;
    _light = light;
    _square = square;
    _window = window;
    markNeedsPaint();
  }

  void _lit() {
    // Each time the light comes again what is in the child is looked at anew: a font that has come has moved its words.
    final now = _clock?.value ?? 0;
    _lightOnly = now >= _last;
    _last = now;
    markNeedsPaint();
    _lightOnly = false;
  }

  @override
  void markNeedsPaint() {
    if (!_lightOnly) _shapes = null;
    super.markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _clock?.addListener(_lit);
  }

  @override
  void detach() {
    _clock?.removeListener(_lit);
    super.detach();
  }

  @override
  void performLayout() {
    super.performLayout();
    _shapes = null;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;

  @override
  void paint(PaintingContext context, Offset offset) {
    final shapes = _shapes ??= _find();
    final canvas = context.canvas;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    final bone = boneLight(at: _clock?.value ?? 0, window: _window, rest: _rest, light: _light, shift: -localToGlobal(Offset.zero));
    for (final s in shapes) {
      final d = s.decoration;
      final cut = s.path;
      // Cut to what is round it as a path: a clip here flashes the window white on Impeller (d51092c5).
      if (cut != null) {
        final fill = d == null ? bone : (d is BoxDecoration && d.color != null ? (Paint()..color = d.color!) : null);
        if (fill != null) canvas.drawPath(cut, fill);
        continue;
      }
      if (d != null) {
        canvas.save();
        canvas.transform(s.to.storage);
        // ShapeDecoration requires a callback even for a static surface.
        final painter = d.createBoxPainter(markNeedsPaint);
        painter.paint(canvas, Offset(s.box.left, s.box.top), ImageConfiguration(size: s.box.outerRect.size, textDirection: s.direction));
        painter.dispose();
        canvas.restore();
      } else {
        canvas.drawRRect(s.translated!, bone);
      }
    }
    canvas.restore();
  }

  // --- what is in it ----------------------------------------------------------------------------------------------

  List<_Shape> _find() {
    final out = <_Shape>[];
    final top = child;
    if (top != null) _look(top, out, const []);
    // A component that reserves space before it has content (for example
    // an empty image slot) has no paintable leaves yet. Use its actual
    // bounds, without turning the gaps between other components into bars.
    if (!size.isEmpty && !out.any((shape) => shape.decoration == null)) {
      out.add(_Shape(_rounded(Offset.zero & size, 8), Matrix4.identity()));
    }
    return out;
  }

  Matrix4 _to(RenderObject o) => o.getTransformTo(this);

  void _bone(RenderObject o, RRect box, List<_Shape> out, List<Path> clips) {
    if (box.width < 1 || box.height < 1) return;
    final to = _to(o);
    // Far off its edges (a list's rows past the foot): nothing to draw.
    if (!MatrixUtils.transformRect(to, box.outerRect).overlaps(Offset.zero & size)) return;
    out.add(_Shape(box, to, clips: clips));
  }

  RRect _rounded(Rect r, double corner) => RRect.fromRectAndRadius(r, Radius.circular(_square ? 0 : corner));

  void _look(RenderObject o, List<_Shape> out, List<Path> clips) {
    // IndexedStack lays out every tab, including the ones hidden behind
    // the current tab. Only the visible tab contributes to the placeholder.
    if (o is RenderIndexedStack) {
      final index = o.index;
      if (index == null) return;
      var tab = o.firstChild;
      for (var i = 0; i < index && tab != null; i++) {
        tab = o.childAfter(tab);
      }
      if (tab != null) _look(tab, out, clips);
      return;
    }
    if (o is RenderBox && (!o.hasSize || o.size.isEmpty)) {
      // Of no size itself, yet what is in it may be drawn past it.
      o.visitChildren((c) {
        if (o.paintsChild(c)) _look(c, out, clips);
      });
      return;
    }
    var inside = clips;
    if (o is RenderBoneWhole) {
      _whole(o, out, clips);
      return;
    }
    if (o is RenderParagraph) {
      _words(o, out, clips);
    } else if (o is RenderEditable) {
      // Opaque even when empty. Never measure a password or its length.
      _bone(o, _rounded(Offset.zero & o.size, 6), out, clips);
      return;
    } else if (o is RenderImage) {
      _bone(o, _rounded(Offset.zero & o.size, 4), out, clips);
      return;
    } else if (o is RenderDecoratedBox) {
      if (o.position == DecorationPosition.background && _ground(o, out, clips)) return;
    } else if (o is RenderPhysicalModel) {
      _surface(o, BoxDecoration(color: o.color, borderRadius: o.shape == BoxShape.circle ? null : o.borderRadius, shape: o.shape), out, clips);
    } else if (o is RenderClipOval) {
      inside = [...clips, (Path()..addOval(Offset.zero & o.size)).transform(_to(o).storage)];
    } else if (o is RenderClipRRect) {
      inside = [...clips, (Path()..addRRect(o.borderRadius.resolve(o.textDirection).toRRect(Offset.zero & o.size))).transform(_to(o).storage)];
    } else if (o is RenderClipRect || o is RenderViewportBase) {
      inside = [...clips, (Path()..addRect(Offset.zero & (o as RenderBox).size)).transform(_to(o).storage)];
    } else if (o is RenderBox && !(o is RenderCustomPaint && o.painter == null && o.foregroundPainter == null) && _draws(o)) {
      // A mark drawn by itself: an icon, a face's pattern, a wave. As round as it is small.
      _bone(o, _rounded(Offset.zero & o.size, o.size.shortestSide <= 28 ? o.size.shortestSide / 3.5 : 8), out, clips);
      return;
    }
    final before = out.length;
    o.visitChildren((c) {
      if (o.paintsChild(c)) _look(c, out, inside);
    });
    // CustomPaint often sizes itself with an empty child (icons, waveforms,
    // QR codes). It still paints even though no leaf supplied a shape.
    if (o is RenderCustomPaint && out.length == before && (o.painter != null || o.foregroundPainter != null)) {
      _bone(o, _rounded(Offset.zero & o.size, 6), out, clips);
    }
  }

  /// [o] as one shape, with the corners of the first ground found in it.
  void _whole(RenderBox o, List<_Shape> out, List<Path> clips) {
    if (o is RenderBoneWhole && o.round) return _bone(o, RRect.fromRectXY(Offset.zero & o.size, o.size.width / 2, o.size.height / 2), out, clips);
    RenderDecoratedBox? ground;
    void seek(RenderObject x) {
      if (ground != null) return;
      if (x is RenderDecoratedBox) {
        ground = x;
      } else {
        x.visitChildren(seek);
      }
    }

    seek(o);
    final g = ground;
    final d = g?.decoration;
    if (g == null || d is! BoxDecoration) {
      _bone(o, _rounded(Offset.zero & o.size, 8), out, clips);
    } else {
      _bone(g, _cornersOf(g, d), out, clips);
    }
  }

  RRect _cornersOf(RenderDecoratedBox o, BoxDecoration d) {
    final box = Offset.zero & o.size;
    if (d.shape == BoxShape.circle) return RRect.fromRectAndRadius(Rect.fromCircle(center: box.center, radius: box.shortestSide / 2), Radius.circular(box.shortestSide / 2));
    return d.borderRadius?.resolve(o.configuration.textDirection).toRRect(box) ?? RRect.fromRectAndRadius(box, Radius.zero);
  }

  /// Whether [o] has nothing in it and draws something of its own. Room kept empty (a SizedBox) draws nothing.
  bool _draws(RenderBox o) {
    var any = false;
    o.visitChildren((_) => any = true);
    return !any && !(o is RenderProxyBox && o is! RenderCustomPaint) && o is! RenderShiftedBox && o is! RenderFlex && o is! RenderStack && o is! RenderWrap && o is! RenderErrorBox;
  }

  /// A box's ground: a card's surface is drawn as it is, with what is in it looked at next; a face's or a picture's, or
  /// one in a colour of its own (a button, a count), is a bone, and what is on it isn't looked at (true).
  bool _ground(RenderDecoratedBox o, List<_Shape> out, List<Path> clips) {
    final d = o.decoration;
    // Never ask an image provider for the contents of a placeholder.
    if (d is ShapeDecoration && (d.image != null || d.shape is CircleBorder)) {
      final bounds = Offset.zero & o.size;
      final border = d.shape;
      final radius = switch (border) {
        CircleBorder() || StadiumBorder() => BorderRadius.circular(bounds.shortestSide / 2),
        RoundedRectangleBorder() => border.borderRadius.resolve(o.configuration.textDirection),
        _ => BorderRadius.circular(8),
      };
      _bone(o, radius.toRRect(bounds), out, clips);
      return true;
    }
    if (d is! BoxDecoration) {
      _surface(o, d, out, clips);
      return false;
    }
    final round = d.shape == BoxShape.circle;
    final colour = d.color;
    final own = d.image != null || d.gradient != null || (colour != null && colour.a > 0.2 && HSLColor.fromColor(colour).saturation > 0.45 && HSLColor.fromColor(colour).lightness > 0.2);
    final small = o.size.height <= 72;
    // As dark as the ink on a light page (a chosen tab), or as bright as it on a dark one (a QR code's white): nothing
    // that isn't there yet stands out so.
    final strong = colour != null && colour.a > 0.8 && (HSLColor.fromColor(colour).lightness - HSLColor.fromColor(_rest).lightness).abs() < 0.2;
    if (strong && small) {
      _bone(o, _cornersOf(o, d), out, clips);
      return true;
    }
    if (d.image != null || (own && small) || (round && colour != null && colour.a > 0.02)) {
      _bone(o, _cornersOf(o, d), out, clips);
      return true;
    }
    _surface(o, d, out, clips);
    return false;
  }

  void _surface(RenderBox o, Decoration d, List<_Shape> out, List<Path> clips) {
    final to = _to(o);
    if (!MatrixUtils.transformRect(to, Offset.zero & o.size).overlaps(Offset.zero & size)) return;
    final direction = o is RenderDecoratedBox ? o.configuration.textDirection : null;
    out.add(_Shape(RRect.fromRectAndRadius(Offset.zero & o.size, Radius.zero), to, decoration: d, direction: direction ?? TextDirection.ltr, clips: clips));
  }

  /// One bar for each line of words, as long as the line, where its letters stand.
  void _words(RenderParagraph p, List<_Shape> out, List<Path> clips) {
    final length = p.text.toPlainText(includeSemanticsLabels: false).length;
    final lines = <Rect>[];
    for (final b in p.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: length))) {
      final r = b.toRect();
      if (r.width <= 0) continue;
      if (lines.isNotEmpty && (r.center.dy - lines.last.center.dy).abs() < lines.last.height / 2) {
        lines.last = lines.last.expandToInclude(r);
      } else {
        lines.add(r);
      }
    }
    for (final l in lines) {
      // The letters take a little over half of a line's height; what is left is the room between lines.
      final cut = Rect.fromLTRB(l.left, l.top, l.right, l.bottom).intersect(Offset.zero & p.size);
      if (cut.width <= 0 || cut.height <= 0) continue;
      final high = cut.height * 0.6;
      final bar = Rect.fromCenter(center: cut.center, width: cut.width, height: high);
      _bone(p, _rounded(bar, high / 2), out, clips);
    }
  }
}
