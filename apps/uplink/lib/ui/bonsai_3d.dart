import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DeviceGestureSettings;
import 'package:flutter/widgets.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;

import '../bonsai/bonsai_form.dart';
import '../bonsai/bonsai_model.dart';
import 'bonsai_canvas.dart';
import 'interaction_motion.dart';

/// A software-rendered diorama. Only the care sheet owns an orbit gesture.
class Bonsai3dCanvas extends StatefulWidget {
  const Bonsai3dCanvas({
    super.key,
    required this.state,
    required this.now,
    this.width = 320,
    this.height = 220,
    this.interactive = false,
    this.compact = false,
    this.waterAnim = 0,
    this.pruneAnim = 0,
    this.allowTestAnimation = false,
  });

  final BonsaiState state;
  final DateTime now;
  final double width, height, waterAnim, pruneAnim;
  final bool compact, interactive, allowTestAnimation;

  @override
  State<Bonsai3dCanvas> createState() => _Bonsai3dCanvasState();
}

class _Bonsai3dCanvasState extends State<Bonsai3dCanvas> with SingleTickerProviderStateMixin {
  late final _sway = AnimationController(vsync: this, duration: const Duration(seconds: 16));
  late _Scene _scene;
  double _yaw = -.38;
  double _pitch = .32;
  bool _dragged = false;

  bool get _interactive => widget.interactive && !widget.compact;

  @override
  void initState() {
    super.initState();
    _buildScene();
  }

  void _buildScene() {
    final form = BonsaiForm(widget.state, widget.state.healthAt(widget.now));
    _scene = _Scene(form, widget.compact);
  }

  @override
  void didUpdateWidget(Bonsai3dCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.state != oldWidget.state ||
        widget.compact != oldWidget.compact ||
        widget.state.healthAt(widget.now) != _scene.form.health) {
      _buildScene();
    }
    _syncMotion();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  void _syncMotion() {
    // The test binding has no real-time idle clock. Leave it quiescent for
    // pumpAndSettle, while keeping the same gesture-driven camera updates.
    final form = _scene.form;
    final activeLights = form.bionic && (form.health == BonsaiHealth.thriving || form.health == BonsaiHealth.thirsty);
    if (!_interactive ||
        (_dragged && !activeLights) ||
        UiMotion.of(context) == UiMotion.off ||
        (!widget.allowTestAnimation && WidgetsBinding.instance is! WidgetsFlutterBinding)) {
      _sway.stop();
    } else if (!_sway.isAnimating) {
      _sway.repeat();
    }
  }

  @override
  void dispose() {
    _sway.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget view = CustomPaint(
      painter: _OrbitPainter(
        _scene,
        _sway,
        widget.compact ? -.52 : _yaw,
        widget.compact ? .43 : _pitch,
        widget.waterAnim,
        widget.pruneAnim,
        autoOrbit: !_dragged,
      ),
    );
    if (_interactive) {
      // Claim a vertical orbit before the surrounding sheet starts scrolling.
      view = MediaQuery(
        data: MediaQuery.of(context).copyWith(gestureSettings: const DeviceGestureSettings(touchSlop: 5)),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (details) {
            if (!_dragged) _yaw += .12 * math.sin(_sway.value * math.pi * 2);
            setState(() {
              _dragged = true;
              _yaw += details.delta.dx * .014;
              _pitch = (_pitch + details.delta.dy * .009).clamp(.15, .87);
            });
            _syncMotion();
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              view,
              if (!_dragged)
                const Positioned(
                  right: 10,
                  bottom: 8,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0x9e192822),
                      borderRadius: BorderRadius.all(Radius.circular(12)),
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      child: Text('Drag to orbit', style: TextStyle(fontSize: 10, color: Color(0xfffafaf4))),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return BonsaiStudio(size: Size(widget.width, widget.height), compact: widget.compact, child: view);
  }
}

/// Orthographic camera. The depth coordinate grows toward the eye.
class _Camera {
  _Camera(double yaw, double pitch)
    : right = Vector3(math.cos(yaw), 0, math.sin(yaw)),
      eye = Vector3(-math.sin(yaw) * math.cos(pitch), math.sin(pitch), math.cos(yaw) * math.cos(pitch)) {
    down = right.cross(eye);
  }
  final Vector3 right, eye;
  late final Vector3 down;
  Offset project(Vector3 p) => Offset(right.dot(p), down.dot(p));
}

enum _Kind { facet, tuft, flower, leaf, drop, crystal, mote, filament, led }

enum _Finish { matte, metal, vein, luminous }

/// A mesh face or a small camera-facing element anchored in world space.
class _Part {
  _Part(this.center, this.kind, this.color, this.radius, this.height, {this.normal})
    : corners = null,
      finish = _Finish.matte;

  _Part.face(Vector3 a, Vector3 b, Vector3 c, Vector3 d, this.normal, this.color, [this.finish = _Finish.matte])
    : center = (a + b + c + d) * .25,
      corners = [a, b, c, d],
      kind = _Kind.facet,
      radius = 0,
      height = 0;

  final Vector3 center;
  final _Kind kind;
  final _Finish finish;
  final Color color;
  final double radius, height;
  final List<Vector3>? corners;
  final Vector3? normal;
  double depth = 0;
}

class _Scene {
  _Scene(this.form, this.compact) {
    _buildPot();
    final wood = form.health == BonsaiHealth.dead
        ? (form.bionic ? const Color(0xff566679) : const Color(0xff978775))
        : const Color(0xff986145);
    for (final limb in form.limbs) {
      _tube(limb, wood);
    }
    final random = math.Random(form.seed);
    if (form.health == BonsaiHealth.dead) return;
    if (form.sapling) {
      _sprout(form.limbs.last.points.last);
    }
    for (final pad in form.pads) {
      final r = pad.radius;
      _tuft(pad.center, r * .8, pad.height, leaf);
      for (var i = 0; i < (compact ? 8 : 14); i++) {
        final a = i * 2.4;
        final outer = i < 8;
        final p = pad.center + _radial(a, r * (outer ? .64 : .34))
          ..y += pad.height * (outer ? -.15 : .47) + random.nextDouble() * 3;
        final color = Color.lerp(
          leaf,
          outer ? const Color(0xff133e34) : const Color(0xffe6ef91),
          random.nextDouble() * .24,
        )!;
        _tuft(p, (.31 + random.nextDouble() * .15) * r, pad.height * .63, color);
        if (form.bionic && outer && i.isOdd) {
          final node = p + _radial(a, .39 * r)
            ..y += pad.height * .24;
          parts.add(_Part(node, _Kind.crystal, BonsaiPaint.cyan, compact ? 4.7 : 3.6, 0));
        }
        if (form.blooming && outer && i.isEven) {
          parts.add(
            _Part(
              p + _radial(a, (form.bionic ? .26 : .34) * r)
                ..y += pad.height * .3,
              _Kind.flower,
              color,
              compact ? 6 : 5,
              0,
            ),
          );
        }
      }
    }
    for (final shoot in form.shoots) {
      final mid = (shoot.base + shoot.tip) * .5 + Vector3(-3, 0, 3);
      final fiber = (points: [shoot.base, mid, shoot.tip], base: 1.5, tip: .8);
      if (form.bionic) {
        _tube(fiber, BonsaiPaint.cyan, finish: _Finish.luminous);
        parts.add(_Part(shoot.tip, _Kind.crystal, BonsaiPaint.cyan, 3.8, 0));
        continue;
      }
      _tube(fiber, const Color(0xff9fa734));
      parts.add(_Part(shoot.tip, _Kind.leaf, const Color(0xffbbc946), 9, -1.2));
      parts.add(_Part(shoot.tip + (mid - shoot.tip) * .38, _Kind.leaf, leaf, 9, -2.7));
    }
  }

  final BonsaiForm form;
  final bool compact;
  final parts = <_Part>[];
  final pot = <_Part>[];
  final soil = <Vector3>[];
  final visible = <_Part>[];
  Color get leaf => switch (form.health) {
    BonsaiHealth.thriving => form.bionic ? const Color(0xff258569) : const Color(0xff569656),
    BonsaiHealth.thirsty => const Color(0xff7c9951),
    BonsaiHealth.parched => const Color(0xffc29946),
    BonsaiHealth.wilting || BonsaiHealth.dead => const Color(0xffb76b39),
  };

  static Vector3 _radial(double angle, double radius) => Vector3(math.cos(angle) * radius, 0, math.sin(angle) * radius);
  void _tuft(Vector3 p, double radius, double height, Color color) {
    parts.add(_Part(p, _Kind.tuft, color, radius, height));
  }

  // Every blade folds along a raised midrib. Give the reverse side a
  // darker surface so it stays visible when the camera moves behind it.
  void _sprout(Vector3 stem) {
    _tuft(stem, 2.1, 2.1, leaf);
    for (var i = 0; i < 3; i++) {
      final angle = i * 2.1 + .21;
      final axis = _radial(angle, i == 2 ? 19 : 32)..y = form.health == BonsaiHealth.wilting ? -7 : 20 - i * 3;
      final mid = stem + axis * .48 + Vector3(0, 5, 0);
      final tip = stem + axis;
      for (final side in [-1, 1]) {
        final width = _radial(angle + math.pi / 2, side * 10.0)..y = -3;
        final edge = mid + width;
        final normal = width.cross(axis).normalized() * side.toDouble();
        final color = Color.lerp(leaf, const Color(0xffc7ea87), side > 0 ? .4 : .15)!;
        for (final (a, b, c) in [(stem, edge - axis * .19, mid), (tip, edge + axis * .19, mid)]) {
          parts.add(_Part.face(a, b, edge, c, normal, color));
          parts.add(_Part.face(a, b, edge, c, -normal, leaf));
        }
      }
    }
  }

  void _buildPot() {
    final count = compact ? 20 : 36;
    // Lathe a shallow flared profile with a recessed foot and bevelled lip.
    final profile = form.bionic
        ? const [
            (42.0, -30.0, 0xff29374a),
            (47.0, -27.0, 0xff536879),
            (49.0, -23.0, 0xff25384b),
            (50.0, -21.0, 0xffed985c),
            (56.0, -9.0, 0xff425970),
            (56.0, -6.0, 0xff182738),
            (61.0, -5.0, 0xffcb8255),
            (61.0, .0, 0xff33485c),
            (59.5, 2.0, 0xffc4dae4),
            (54.0, 2.0, 0xff93adbd),
            (53.0, -.5, 0xff384553),
          ]
        : const [
            (42.0, -30.0, 0xff61302c),
            (47.0, -27.0, 0xff8a4534),
            (56.0, -9.0, 0xffb35d41),
            (56.0, -6.0, 0xff71322a),
            (61.0, -5.0, 0xff874330),
            (61.0, .0, 0xffc46a46),
            (59.5, 2.0, 0xffe28a5d),
            (54.0, 2.0, 0xffc67652),
            (53.0, -.5, 0xff683326),
          ];
    Vector3 point(int i, int j) => _radial(i * 2 * math.pi / count, profile[j].$1)..y = profile[j].$2;
    for (var i = 0; i < count; i++) {
      soil.add(point(i, profile.length - 1));
      if (form.bionic) {
        final normal = _radial((i + .5) * 2 * math.pi / count, 1);
        final led = normal * 61.2
          ..y = -2.5;
        pot.add(_Part(led, _Kind.led, BonsaiPaint.graphite, compact ? 2 : 1.55, 0, normal: normal));
      }
      for (var j = 1; j < profile.length; j++) {
        final a = point(i, j - 1);
        final b = point(i, j);
        final c = point(i + 1, j);
        pot.add(
          _Part.face(
            a,
            b,
            c,
            point(i + 1, j - 1),
            (b - a).cross(c - b).normalized(),
            Color(profile[j].$3),
            form.bionic ? _Finish.metal : _Finish.matte,
          ),
        );
      }
    }
    for (var i = 0; i < 4; i++) {
      final foot = _radial(math.pi * (.25 + i * .5), 36);
      _tube(
        (points: [foot.clone()..y = -36, foot.clone()..y = -29], base: 6, tip: 7),
        form.bionic ? BonsaiPaint.graphite : const Color(0xff67382e),
        target: pot,
      );
    }
    final random = math.Random(68);
    for (var i = 0; i < 27; i++) {
      final p = _radial(i * 2.4, 20 + random.nextDouble() * 25);
      final stone = i % 4 == 0;
      _tuft(
        p,
        stone ? 4 : 6 + random.nextDouble() * 5,
        stone ? 2 : 1.5 + random.nextDouble() * 2,
        stone
            ? const Color(0xffa09783)
            : form.health == BonsaiHealth.dead
            ? const Color(0xff886643)
            : const Color(0xff8a9e49),
      );
    }
  }

  void _tube(BonsaiLimb limb, Color color, {List<_Part>? target, _Finish finish = _Finish.matte}) {
    final sleeves = form.sleeves[limb];
    final points = limb.points;
    final sides = compact || limb.base < 3 ? 5 : 8;
    var right = Vector3(1, 0, 0);
    List<Vector3>? last;
    for (var i = 0; i < points.length; i++) {
      final tangent = (points[math.min(i + 1, points.length - 1)] - points[math.max(i - 1, 0)]).normalized();
      if (right.dot(tangent).abs() > .99) right = Vector3(0, 0, 1);
      final across = tangent.cross(right).normalized();
      right = across.cross(tangent);
      final collar = sleeves?.contains(i) ?? false;
      final edge = sleeves?.contains(i + 1) ?? false;
      final radius = limb.base + (limb.tip - limb.base) * i / (points.length - 1) + (collar || edge ? 1.5 : 0);
      final ring = [
        for (var j = 0; j < sides; j++)
          points[i] +
              right * (radius * math.cos(j * 2 * math.pi / sides)) +
              across * (radius * math.sin(j * 2 * math.pi / sides)),
      ];
      if (last != null) {
        for (var j = 0; j < sides; j++) {
          final k = (j + 1) % sides;
          final normal = (ring[j] + ring[k] - points[i] * 2).normalized();
          var material = finish;
          var tint = color;
          if (sleeves != null) {
            if (collar || edge) {
              material = _Finish.metal;
              tint = collar ? BonsaiPaint.titanium : BonsaiPaint.copper;
            } else if (j % 3 == 0) {
              material = form.health == BonsaiHealth.dead ? _Finish.metal : _Finish.vein;
              tint = BonsaiPaint.graphite;
            }
          }
          (target ?? parts).add(_Part.face(last[j], last[k], ring[k], ring[j], normal, tint, material));
        }
      }
      last = ring;
    }
  }
}

class _OrbitPainter extends CustomPainter {
  _OrbitPainter(this.scene, this.sway, this.yaw, this.pitch, this.water, this.prune, {required this.autoOrbit})
    : super(repaint: sway);

  final _Scene scene;
  final Animation<double> sway;
  final double yaw, pitch, water, prune;
  final bool autoOrbit;
  final _paint = Paint();
  final _path = Path();
  static final _sun = Vector3(-.6, .84, .48).normalized();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final camera = _Camera(autoOrbit ? yaw + .12 * math.sin(sway.value * math.pi * 2) : yaw, pitch);
    final tilt = camera.eye.y;
    // Fit the swept volume, so turning a shoot toward the back never
    // clips its tip and a change of yaw doesn't change magnification.
    final form = scene.form;
    final vertical = math.cos(pitch);
    double top(Vector3 p) => p.y * vertical + math.sqrt(p.x * p.x + p.z * p.z) * tilt;
    var rise = form.sapling ? 88.0 : 90.0;
    for (final pad in form.pads) {
      rise = math.max(rise, top(pad.center) + pad.height + pad.radius * tilt * .68 + 6);
    }
    for (final shoot in form.shoots) {
      rise = math.max(rise, top(shoot.tip) + 10);
    }
    final depth = 36 * vertical + 43 * tilt;
    final scale = math.min(size.width / (form.sapling ? 168 : 270), size.height / (rise + depth + 22));
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2 + (rise - depth) * scale / 2);
    canvas.scale(scale);
    BonsaiPaint.shadow(canvas, camera.project(Vector3(4, -36, 0)), 151, 15 + tilt * 100);
    _sort(scene.pot, camera);
    final signal = BonsaiPaint.signal(form.health, sway.value * 7);
    for (final face in scene.visible) {
      if (face.kind == _Kind.led) {
        final at = camera.project(face.center);
        canvas.drawCircle(at, 2.3, _paint..color = const Color(0xff101b27));
        if (form.health != BonsaiHealth.dead) BonsaiPaint.glow(canvas, at, face.radius, signal);
      } else {
        _face(canvas, camera, face);
      }
    }
    _polygon(canvas, camera, scene.soil, const Color(0xff402f28));
    if (water > 0 && water < 1) {
      BonsaiPaint.ripple(canvas, camera.project(Vector3(16, 1, 6)), (water - .45) * 1.9, tilt);
      BonsaiPaint.ripple(canvas, camera.project(Vector3(-20, 1, -8)), (water - .61) * 2.6, tilt);
    }

    _sort(scene.parts, camera, particles: true);
    for (final part in scene.visible) {
      switch (part.kind) {
        case _Kind.facet:
        case _Kind.led:
          _face(canvas, camera, part);
        case _Kind.tuft:
          final r = part.radius;
          final h = math.sqrt(part.height * part.height * (1 - tilt * tilt) + r * r * tilt * tilt);
          final oval = Rect.fromCenter(center: camera.project(part.center), width: r * 2, height: h * 2);
          final shader = RadialGradient(
            center: Alignment(.47 * _sun.dot(camera.right), -.67),
            radius: .96,
            colors: [
              Color.lerp(part.color, const Color(0xfffff79b), .44)!,
              part.color,
              Color.lerp(part.color, const Color(0xff071e22), .67)!,
            ],
            stops: const [0, .4, 1],
          ).createShader(oval);
          canvas.drawOval(oval, _paint..shader = shader);
          _paint.shader = null;
        case _Kind.flower:
          BonsaiPaint.blossom(canvas, camera.project(part.center), part.radius, bionic: form.bionic);
        case _Kind.crystal:
          BonsaiPaint.crystal(canvas, camera.project(part.center), part.radius, part.color);
        case _Kind.mote:
          BonsaiPaint.glow(canvas, camera.project(part.center), part.radius, part.color);
        case _Kind.filament:
          BonsaiPaint.filament(canvas, camera.project(part.center), part.height, part.color.a);
        case _Kind.leaf:
          BonsaiPaint.leaf(canvas, camera.project(part.center), part.height, part.radius, part.color);
        case _Kind.drop:
          BonsaiPaint.drop(canvas, camera.project(part.center), part.radius);
      }
    }
    canvas.restore();
  }

  void _sort(List<_Part> parts, _Camera camera, {bool particles = false}) {
    final visible = scene.visible..clear();
    void add(_Part part) {
      if (part.normal != null && part.normal!.dot(camera.eye) <= 0) return;
      part.depth = camera.eye.dot(part.center);
      visible.add(part);
    }

    for (final part in parts) {
      add(part);
    }
    if (particles && scene.form.bionic && !scene.compact && scene.form.health == BonsaiHealth.thriving) {
      for (var i = 0; i < 9; i++) {
        final a = i * 2.4 + sway.value * 2 * math.pi;
        final p = _Scene._radial(a, 96 - i * 5)..y = 63 + i * 10 + math.sin(a * 2) * 6;
        add(_Part(p, _Kind.mote, BonsaiPaint.cyan, 1.1 + .4 * math.cos(a), 0));
      }
    }
    if (particles && water > 0 && water < 1) {
      for (var i = 0; i < 16; i++) {
        final t = (water - i * .023) / .56;
        if (t <= 0 || t >= 1) continue;
        final p = _Scene._radial(i * 2.4, 16 + i % 4 * 9)..y = 157 * (1 - t * t);
        add(_Part(p, _Kind.drop, const Color(0x00000000), math.sin(t * math.pi), 0));
      }
    }
    final pads = scene.form.pads;
    if (particles && scene.form.health != BonsaiHealth.dead && prune > 0 && prune < 1 && pads.isNotEmpty) {
      for (var i = 0; i < 14; i++) {
        final pad = pads[i % pads.length];
        final angle = i * 2.4 + prune;
        final p = pad.center + _Scene._radial(angle, pad.radius + 22 * prune)
          ..y -= prune * prune * (pad.center.y + 21);
        final kind = scene.form.bionic ? _Kind.filament : _Kind.leaf;
        final color = scene.form.bionic ? BonsaiPaint.cyan : scene.leaf;
        add(_Part(p, kind, color.withValues(alpha: 1 - prune * prune), 11, angle + prune * 9));
      }
    }
    visible.sort((a, b) => a.depth.compareTo(b.depth));
  }

  void _face(Canvas canvas, _Camera camera, _Part face) {
    if (face.finish == _Finish.luminous) {
      _polygon(canvas, camera, face.corners!, face.color);
      return;
    }
    final normal = face.normal!;
    final light = math.max(0.0, _sun.dot(normal));
    final rim = math.pow(1 - normal.dot(camera.eye), 3) * .28;
    final shaded = Color.lerp(const Color(0xff25191a), face.color, .47 + light * .53)!;
    var color = Color.lerp(shaded, const Color(0xffffe2a4), light * light * .19 + rim)!;
    if (face.finish == _Finish.metal) {
      final highlight = 2 * normal.dot(camera.eye) * light - camera.eye.dot(_sun);
      final specular = math.pow(highlight.clamp(.0, 1.0), 12) * .68;
      color = Color.lerp(color, const Color(0xffe6faff), specular)!;
    }
    final corners = face.corners!;
    _polygon(canvas, camera, corners, color);
    if (face.finish == _Finish.vein) {
      // Trace the center of the actual tube facet, so veins turn out of
      // sight with the bark and pass underneath the joint sleeves.
      final a = (camera.project(corners[0]) + camera.project(corners[1])) * .5;
      final b = (camera.project(corners[2]) + camera.project(corners[3])) * .5;
      final pulse = water > 0 && water < 1 && (face.center.y - water * 140).abs() < 11;
      canvas.drawLine(
        a,
        b,
        _paint
          ..strokeWidth = pulse ? 3.4 : 1.65
          ..strokeCap = StrokeCap.round
          ..color = pulse ? const Color(0xffedffff) : BonsaiPaint.cyan,
      );
    }
  }

  void _polygon(Canvas canvas, _Camera camera, List<Vector3> corners, Color color) {
    _path.reset();
    final first = camera.project(corners.first);
    _path.moveTo(first.dx, first.dy);
    for (var i = 1; i < corners.length; i++) {
      final next = camera.project(corners[i]);
      _path.lineTo(next.dx, next.dy);
    }
    _path.close();
    canvas.drawPath(
      _path,
      _paint
        ..color = color
        ..isAntiAlias = false,
    );
    _paint.isAntiAlias = true;
  }

  @override
  bool shouldRepaint(_OrbitPainter old) =>
      old.scene != scene ||
      old.autoOrbit != autoOrbit ||
      old.yaw != yaw ||
      old.pitch != pitch ||
      old.water != water ||
      old.prune != prune;
}
