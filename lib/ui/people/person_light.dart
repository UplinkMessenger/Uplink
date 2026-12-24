/// The light a person gives, taken from their own picture: on their tile in a call and on what is beside it as they
/// talk, round the room while a friend is rung, and on the part of a voice message that has been heard.
///
/// It is made once for a picture, as three small images already soft, so nothing is blurred while a call runs: each
/// frame lays one or two of them down, larger, at the strength of the voice.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../friends/buddies.dart' show Buddies;
import '../../kit/picture_decode.dart' show fileBytes, pictureBytes;
import '../../me/me.dart' show Me;
import '../../platform_info.dart';
import '../../sms.dart';
import '../../standalone/chats.dart' show UsernameChats;
import '../motion/motion.dart';
import '../calls/watched.dart' show Watched;

class PersonLight {
  PersonLight._(this.vivid, {this.wash, this.halo, this.room});

  /// Whoever has no picture, or whose picture has not been read yet: a cool near-white.
  static final plain = PersonLight._(const Color(0xffb9c4d6));

  /// The strongest colour in their picture, at a lightness that reads on the dark.
  final Color vivid;

  /// Their picture gone soft: filling a tile, falling past the edge of one, and filling a room out to nothing.
  final ui.Image? wash, halo, room;

  /// The rings round their face while they talk: nearly white, warmed or cooled by it.
  late final Color ring = Color.lerp(vivid, const Color(0xffffffff), .62)!;

  /// [vivid] where it can be read on [ground], light or dark.
  Color on(Color ground) {
    if (ground.computeLuminance() < .35) return vivid;
    final c = HSLColor.fromColor(vivid);
    return c.withLightness(math.min(c.lightness, .4)).toColor();
  }

  /// The colour of what has been heard of their voice, on [ground]: [ink] where they have no picture to take one from.
  Color heard(Color ground, Color ink) => identical(this, plain) ? ink : on(ground);

  /// How much of [halo]'s side is its soft edge.
  static const _edge = 15 / _side, _side = 96.0;

  /// Lights by the bytes they were made from, which [pictureBytes] gives the same each time: the newest [_most].
  static final _kept = Map<Uint8List, PersonLight>.identity(), _making = Map<Uint8List, Future<PersonLight>>.identity();
  static const _most = 64;

  static PersonLight? kept(Uint8List picture) => _kept[picture];

  static Future<PersonLight> learn(Uint8List picture) => _making[picture] ??= _make(picture).then((light) {
    _kept[picture] = light;
    // Let go of, not disposed of: a tile may still be drawing with it.
    if (_kept.length > _most) _kept.remove(_kept.keys.first);
    return light;
  }).whenComplete(() {
    // In braces: what a map hands back here is this very future, and it would wait for itself.
    _making.remove(picture);
  });

  static Future<PersonLight> _make(Uint8List picture) async {
    ui.Image? dots;
    try {
      final codec = await ui.instantiateImageCodec(picture, targetWidth: 9, targetHeight: 9);
      try {
        dots = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
      final read = await dots.toByteData();
      if (read != null) {
        return PersonLight._(_strongest(read), wash: await _soft(dots, _wash), halo: await _soft(dots, _halo), room: await _soft(dots, _room));
      }
    } catch (_) {
      // Use the same fallback for a failed decode and unavailable pixels.
    } finally {
      dots?.dispose();
    }
    return plain;
  }

  static Color _strongest(ByteData dots) {
    var best = HSLColor.fromColor(plain.vivid), most = .06;
    for (var i = 0; i + 3 < dots.lengthInBytes; i += 4) {
      final c = HSLColor.fromColor(Color.fromARGB(255, dots.getUint8(i), dots.getUint8(i + 1), dots.getUint8(i + 2)));
      final say = c.saturation * (1 - (c.lightness - .5).abs() * 1.6);
      if (say > most) {
        most = say;
        best = c;
      }
    }
    // A grey picture gives a grey light, and not whichever hue its last dot leaned to.
    return HSLColor.fromAHSL(1, best.hue, best.saturation < .12 ? best.saturation : math.max(.62, best.saturation), .7).toColor();
  }

  static Future<ui.Image> _soft(ui.Image dots, void Function(Canvas canvas, ui.Image dots, Rect from, Rect all) draw) async {
    final recorder = ui.PictureRecorder();
    const all = Rect.fromLTWH(0, 0, _side, _side);
    draw(Canvas(recorder, all), dots, Offset.zero & Size(dots.width * 1.0, dots.height * 1.0), all);
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(_side.round(), _side.round());
    } finally {
      picture.dispose();
    }
  }

  static Paint _pen(double rich, double blur, TileMode past) => Paint()
    ..filterQuality = FilterQuality.medium
    ..colorFilter = PersonLight.rich(rich)
    ..imageFilter = ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur, tileMode: past);

  static void _wash(Canvas canvas, ui.Image dots, Rect from, Rect all) => canvas.drawImageRect(dots, from, all.inflate(12), _pen(1.5, 9, TileMode.clamp));
  static void _halo(Canvas canvas, ui.Image dots, Rect from, Rect all) => canvas.drawImageRect(dots, from, all.deflate(15), _pen(1.7, 6, TileMode.decal));
  static void _room(Canvas canvas, ui.Image dots, Rect from, Rect all) => canvas
    ..drawImageRect(dots, from, all.inflate(6), _pen(1.7, 9, TileMode.clamp))
    ..drawRect(all, Paint()
      ..blendMode = BlendMode.dstIn
      ..shader = ui.Gradient.radial(all.center, _side / 2, const [Color(0xe6000000), Color(0x99000000), Color(0x38000000), Color(0x00000000)], const [0, .38, .72, 1]));

  /// Every colour [s] times as strong, and no lighter for it.
  static ColorFilter rich(double s) {
    const r = .213, g = .715, b = .072;
    return ColorFilter.matrix([
      r + (1 - r) * s, g - g * s, b - b * s, 0, 0, //
      r - r * s, g + (1 - g) * s, b - b * s, 0, 0, //
      r - r * s, g - g * s, b + (1 - b) * s, 0, 0, //
      0, 0, 0, 1, 0,
    ]);
  }
}

/// Hands [builder] the light of [picture], base64 as a profile keeps one or the path of a file as a linked network's
/// are kept, and [PersonLight.plain] until it is made.
class LitBy extends StatefulWidget {
  const LitBy({super.key, required this.picture, this.file = false, this.bytes, required this.builder});
  final String? picture;
  final bool file;

  /// The picture itself, where whoever draws it holds it: the same bytes each time.
  final Uint8List? bytes;
  final Widget Function(BuildContext context, PersonLight light) builder;

  @override
  State<LitBy> createState() => _LitByState();
}

class _LitByState extends State<LitBy> {
  Uint8List? _of;
  PersonLight _light = PersonLight.plain;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void didUpdateWidget(LitBy old) {
    super.didUpdateWidget(old);
    if (old.picture != widget.picture || old.file != widget.file || !identical(old.bytes, widget.bytes)) _look();
  }

  void _look() {
    final picture = widget.picture;
    final bytes = widget.bytes ?? (picture == null || picture.isEmpty ? null : widget.file ? fileBytes(picture) : pictureBytes(picture));
    if (identical(bytes, _of) && bytes != null) return;
    _of = bytes;
    if (bytes == null || bytes.isEmpty) {
      _light = PersonLight.plain;
      return;
    }
    final had = PersonLight.kept(bytes);
    if (had != null) {
      _light = had;
      return;
    }
    // The one before it stays lit until this is made: a new picture is not a lamp going out.
    unawaited(PersonLight.learn(bytes).then((light) {
      if (mounted && identical(_of, bytes)) setState(() => _light = light);
    }));
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _light);
}

/// Hands [builder] the light of [person], from the picture their face is drawn with (lib/ui/common/avatar.dart); of you
/// where there is no [person].
class LitByPerson extends StatelessWidget {
  const LitByPerson({super.key, this.person, required this.builder});
  final Person? person;
  final Widget Function(BuildContext context, PersonLight light) builder;

  @override
  Widget build(BuildContext context) {
    final who = person;
    if (who == null) return Watched(listenable: Me.instance, of: () => [Me.instance.pictureSharp], builder: (context) => LitBy(picture: Me.instance.pictureSharp, builder: builder));
    final photo = who.photo;
    if (photo == null || photo.startsWith('https://')) return LitBy(picture: null, builder: builder);
    if (photo.startsWith(UsernameChats.photoPrefix)) {
      final id = photo.substring(UsernameChats.photoPrefix.length);
      return Watched(listenable: Buddies.instance, of: () => [Buddies.instance.byId(id)?.picture], builder: (context) => LitBy(picture: Buddies.instance.byId(id)?.picture, builder: builder));
    }
    if (photo.startsWith('/') || (PlatformInfo.isWindows && File(photo).isAbsolute)) return LitBy(picture: photo, file: true, builder: builder);
    return FutureBuilder<Uint8List?>(future: Sms.instance.photo(photo), builder: (context, snap) => LitBy(picture: null, bytes: snap.data, builder: builder));
  }
}

/// Someone's light under [child] in a call. On a tile ([corner]) it is the ground of it, and falls past its edge as
/// they talk; round a face ([corner] null) there is only what falls. [level] is 0 to 1, and it comes up as a lamp does:
/// quickly, and down slowly.
class VoiceLight extends StatefulWidget {
  const VoiceLight({super.key, required this.light, required this.level, this.corner, required this.child});
  final PersonLight light;
  final double level;
  final double? corner;
  final Widget child;

  @override
  State<VoiceLight> createState() => _VoiceLightState();
}

class _VoiceLightState extends State<VoiceLight> with SingleTickerProviderStateMixin {
  late final _lamp = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _follow();
  }

  @override
  void didUpdateWidget(VoiceLight old) {
    super.didUpdateWidget(old);
    if (old.level != widget.level) _follow();
  }

  void _follow() {
    final to = widget.level.clamp(0.0, 1.0);
    if (Pace.still(context)) {
      _lamp.value = to;
    } else if (_lamp.value != to || _lamp.isAnimating) {
      _lamp.animateTo(to, duration: Duration(milliseconds: to > _lamp.value ? 260 : 700), curve: Curves.easeOut);
    }
  }

  @override
  void dispose() {
    _lamp.dispose();
    super.dispose();
  }

  // Painted by the lamp and not built by it, and the child in a layer of its own: neither a face nor a name is drawn
  // again as the light moves.
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _VoiceLight(widget.light, _lamp, widget.corner), child: RepaintBoundary(child: widget.child));
}

class _VoiceLight extends CustomPainter {
  _VoiceLight(this.light, this.lamp, this.corner) : super(repaint: lamp);
  final PersonLight light;
  final Animation<double> lamp;
  final double? corner;

  @override
  void paint(Canvas canvas, Size size) {
    final level = lamp.value, box = Offset.zero & size, corner = this.corner;
    if (level > .01) {
      final past = 18 + 26 * level;
      const inside = 1 - PersonLight._edge * 2;
      final to = corner == null
          ? Rect.fromCircle(center: box.center, radius: size.shortestSide * (.9 + .22 * level))
          : Rect.fromCenter(center: box.center, width: (size.width + past * 2) / inside, height: (size.height + past * 2) / inside);
      final strong = (corner == null ? .8 : .34) * level;
      // Round a face it is the round one, which goes out to nothing on every side.
      if ((corner == null ? light.room : light.halo) case final halo?) {
        canvas.drawImageRect(halo, _whole, to, Paint()
          ..filterQuality = FilterQuality.medium
          ..blendMode = BlendMode.plus
          ..color = Color.fromRGBO(0, 0, 0, strong));
      } else {
        canvas.drawRect(to, Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.radial(Offset.zero, 1, [light.vivid.withValues(alpha: strong * (corner == null ? .45 : .7)), light.vivid.withValues(alpha: 0)], const [.2, 1], TileMode.clamp,
            (Matrix4.translationValues(to.center.dx, to.center.dy, 0)..scaleByDouble(to.width / 2, to.height / 2, 1, 1)).storage));
      }
    }
    if (corner == null) return;
    canvas
      ..save()
      ..clipRRect(RRect.fromRectAndRadius(box, Radius.circular(corner)))
      ..drawColor(const Color(0xff0b0c0f), BlendMode.src);
    if (light.wash case final wash?) {
      canvas.drawImageRect(wash, _whole, box, Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(0, 0, 0, .4 + .3 * level));
    } else {
      canvas.drawColor(light.vivid.withValues(alpha: .1 + .16 * level), BlendMode.srcOver);
    }
    canvas
      // Deeper toward the edge, so the light is seen to come from them.
      ..drawRect(box, Paint()..shader = ui.Gradient.radial(
        box.center.translate(0, -size.height * .06), size.longestSide * .66,
        [const Color(0x00000000), Color.fromRGBO(4, 5, 8, .72 - .2 * level)], const [.1, 1]))
      ..restore();
  }

  static const _whole = Rect.fromLTWH(0, 0, PersonLight._side, PersonLight._side);

  @override
  bool shouldRepaint(_VoiceLight old) => old.light != light || old.lamp != lamp || old.corner != corner;
}

/// A friend being called: their light fills the room behind [child] and breathes as their devices ring, and stands
/// still once they have answered.
class RungLight extends StatefulWidget {
  const RungLight({super.key, required this.picture, required this.ringing, required this.child});
  final String? picture;
  final bool ringing;
  final Widget child;

  @override
  State<RungLight> createState() => _RungLightState();
}

class _RungLightState extends State<RungLight> with SingleTickerProviderStateMixin {
  late final _breath = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));
  late final _soft = CurvedAnimation(parent: _breath, curve: Curves.easeInOutSine);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _follow();
  }

  @override
  void didUpdateWidget(RungLight old) {
    super.didUpdateWidget(old);
    if (old.ringing != widget.ringing) _follow();
  }

  void _follow() {
    if (Pace.still(context)) {
      _breath.value = .5;
    } else if (!widget.ringing) {
      _breath.animateTo(1);
    } else if (!_breath.isAnimating) {
      _breath.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _soft.dispose();
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LitBy(
    picture: widget.picture,
    builder: (context, light) => Stack(fit: StackFit.passthrough, children: [
      // It comes up from the dark, the first time and when their picture is read a moment later.
      Positioned.fill(child: IgnorePointer(child: AnimatedSwitcher(
        duration: Pace.time(context, 700),
        child: RepaintBoundary(key: ObjectKey(light), child: CustomPaint(size: Size.infinite, painter: _RungLight(light, _soft))),
      ))),
      RepaintBoundary(child: widget.child),
    ]),
  );
}

class _RungLight extends CustomPainter {
  _RungLight(this.light, this.breath) : super(repaint: breath);
  final PersonLight light;
  final Animation<double> breath;

  @override
  void paint(Canvas canvas, Size size) {
    final v = breath.value;
    final to = Rect.fromCenter(center: Offset(size.width / 2, size.height * .42), width: size.width * (1.12 + .06 * v), height: size.height * (1.18 + .08 * v));
    if (light.room case final room?) {
      canvas.drawImageRect(room, _VoiceLight._whole, to, Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(0, 0, 0, .52 + .2 * v));
    } else {
      canvas.drawRect(to, Paint()
        ..shader = ui.Gradient.radial(Offset.zero, 1, [light.vivid.withValues(alpha: .16 + .06 * v), light.vivid.withValues(alpha: 0)], const [0, 1], TileMode.clamp,
          (Matrix4.translationValues(to.center.dx, to.center.dy, 0)..scaleByDouble(to.width / 2, to.height / 2, 1, 1)).storage));
    }
  }

  @override
  bool shouldRepaint(_RungLight old) => old.light != light || old.breath != breath;
}
