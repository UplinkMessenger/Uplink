// What moves in the sign-in scene: windmills, waterfalls, beacons, flowers and light on the crystals.
// Part of lib/ui/orbit/orbit_scene.dart. Its positions are measured on the paintings in assets/art/orbit/.
part of 'orbit_scene.dart';

const _turn = math.pi * 2;

// Remove the painted rotors while keeping their towers and the hillside.
// Coordinates are in the 820-unit wind farm quadrant of havens.webp.
class _RemoveBlades extends CustomClipper<Path> {
  const _RemoveBlades();

  @override
  Path getClip(Size size) {
    final path = Path()..fillType = PathFillType.evenOdd..addRect(Offset.zero & size);
    for (final (x, y, r) in _turbines) {
      path.addPolygon([
        for (final (dx, dy) in const [(-1.1, -1.1), (1.1, -1.1), (1.1, .79), (.08, .79), (.08, .10), (-.08, .10), (-.08, .79), (-1.1, .79)])
          Offset(x + r * dx, y + r * dy) * (size.width / 820),
      ], true);
    }
    return path;
  }

  @override
  bool shouldReclip(_RemoveBlades old) => false;
}

const _turbines = [(201.0, 216.0, 70.0), (513.0, 112.0, 108.0), (661.0, 269.0, 47.0)];

/// Each landmark shares the translation of its island. The rotor geometry
/// and waterfall paths follow the website's landmarks.mjs.
class _Landmarks extends CustomPainter {
  _Landmarks(this.clock, this.layer) : super(repaint: clock);
  final Animation<double> clock;
  final _Layer layer;

  @override
  void paint(Canvas canvas, Size size) {
    final phase = clock.value * _turn;
    if (layer == _wind) {
      canvas.save();
      canvas.scale(size.width / 820);
      for (var i = 0; i < _turbines.length; i++) {
        final (x, y, r) = _turbines[i];
        canvas.save();
        canvas.translate(x, y);
        canvas.scale(r / 88);
        // Each group of three blades repeats after one third of a turn.
        canvas.rotate(i * .83 + phase * const [7, 5, 9][i] / 3);
        for (var blade = 0; blade < 3; blade++) {
          canvas.drawPath(_blade, Paint()..color = const Color(0xfffff5e6));
          canvas.drawPath(_shade, Paint()..color = const Color(0xffb298e9));
          canvas.drawCircle(const Offset(1, -82), 5, Paint()..color = const Color(0xffffa898));
          canvas.rotate(_turn / 3);
        }
        canvas.drawCircle(Offset.zero, 10, Paint()..color = const Color(0xff988ad0));
        canvas.drawCircle(const Offset(0, -2), 6, Paint()..color = const Color(0xfffff1dd));
        canvas.restore();
      }
      canvas.restore();
    }
    if (layer == _east || layer == _falls) {
      final east = layer == _east;
      final tracks = east ? _observatory : _cascade;
      canvas.save();
      canvas.scale(size.width / (east ? 1374 : 627));
      final paint = Paint()..style = PaintingStyle.stroke..strokeCap = StrokeCap.round
        ..strokeWidth = east ? 9 : 6;
      for (var i = 0; i < tracks.length; i++) {
        final track = tracks[i];
        for (var j = 0; j < 4; j++) {
          final t = (clock.value * 16 + i * .39 + j / 4) % 1;
          final start = track.length * t * t;
          paint.color = const Color(0xffeeffff).withValues(alpha: math.sin(math.pi * t) * .95);
          canvas.drawPath(track.extractPath(start, start + track.length * (.025 + t * .115)), paint);
        }
      }
      canvas.restore();
    }
    if (layer.beacon == Offset.zero) return;
    final center = layer.beacon.scale(size.width, size.height);
    final pulse = (math.cos(phase * 10 + layer.phase) + 1) / 2;
    final r = size.width * .07;
    final glow = RadialGradient(colors: [
      const Color(0xffff7cda).withValues(alpha: .18 + .74 * pulse), const Color(0x00ff4190),
    ]);
    canvas.pourCircle(center, r, Paint()..shader = glow.createShader(Rect.fromCircle(center: center, radius: r)));
    canvas.drawCircle(center, r * (.12 + .13 * pulse), Paint()..color = const Color(0xfffffaff));
  }

  static final _blade = Path()..moveTo(-4, -2)..lineTo(-10, -30)
    ..quadraticBezierTo(-9, -59, 0, -88)..quadraticBezierTo(5, -90, 6, -79)..lineTo(5, 0)..close();
  static final _shade = Path()..moveTo(-4, -5)..lineTo(-10, -30)..lineTo(0, -85)..lineTo(-2, -30)..close();

  static final _observatory = [
    for (final (x, end) in const [(913.0, 1100.0), (950.0, 1050.0), (980.0, 995.0)])
      (Path()..moveTo(x, 628)..cubicTo(x + 108, 638, 1030 + (x - 910) * .65, 660, 1040 + (x - 910) * .55, 705)
        ..lineTo(1047 + (x - 910) * .48, end)).computeMetrics().first,
  ];
  static final _cascade = [
    (Path()..moveTo(310, 249)..quadraticBezierTo(320, 252, 318, 273)..lineTo(318, 331)).computeMetrics().first,
    (Path()..moveTo(305, 347)..quadraticBezierTo(330, 351, 323, 382)..lineTo(321, 628)).computeMetrics().first,
    (Path()..moveTo(296, 350)..quadraticBezierTo(315, 356, 312, 382)..lineTo(306, 613)).computeMetrics().first,
  ];

  @override
  bool shouldRepaint(_Landmarks old) => old.clock != clock || old.layer != layer;
}

class _ShorePainter extends CustomPainter {
  _ShorePainter(this.clock, this.painting) : super(repaint: clock);
  final Animation<double> clock;
  final ui.Image painting;

  @override
  void paint(Canvas canvas, Size size) {
    final phase = clock.value * _turn;
    final extra = size.width - _lake.width;
    canvas.save();
    canvas.translate(0, size.height - _lake.height);
    _reflections(canvas, size.width, phase);
    for (final right in [false, true]) {
      canvas.save();
      if (right) canvas.translate(extra, 0);
      _crystals(canvas, phase, right);
      for (final flower in right ? _rightFlowers : _leftFlowers) {
        flower.paint(canvas, phase, painting);
      }
      canvas.restore();
    }
    canvas.restore();
  }

  void _reflections(Canvas canvas, double width, double phase) {
    // The shoreline is fixed. Only pixels inside the water refract.
    canvas.save();
    canvas.translate(0, 1150);
    canvas.clipPath(Path()
      ..moveTo(165, 17)..lineTo(479, 1)..lineTo(width - 535, 1)
      ..lineTo(width - 225, 12)..lineTo(width - 205, 43)..lineTo(width - 265, 65)
      ..lineTo(width - 358, 93)..lineTo(width - 417, 125)..lineTo(width - 493, 131)
      ..lineTo(width - 536, 144)..lineTo(531, 132)..lineTo(460, 104)..lineTo(384, 110)
      ..lineTo(351, 79)..lineTo(270, 56)..lineTo(225, 73)..lineTo(163, 59)..close());
    // Reflections on the far shore have shorter, finer ripples. Combine
    // two wave trains so the columns of light shimmer at different rates.
    final ripple = Paint()..filterQuality = FilterQuality.low..isAntiAlias = false;
    final extra = width - _lake.width;
    for (var y = 0.0; y < 144; y += 2) {
      final depth = y / 144;
      final wave = math.log(1 + depth * 5) * 31;
      final a = math.sin(phase * 9 + wave), b = math.sin(phase * 14 - wave * 1.8);
      final dx = (a * 2.4 + b * 1.8) * (.44 + depth);
      final dy = (a - b) * (.4 + depth * .7);
      void band(double start, double end, double left, double right) {
        canvas.drawImageRect(painting,
          Rect.fromLTWH(start + dx, 1150 + y + dy, end - start, 2),
          Rect.fromLTWH(left, y, right - left, 2), ripple);
      }
      if (extra.abs() < .5) {
        band(150, 1000, 150, 1000);
      } else {
        // Follow the same center slice as the landscape.
        band(150, 302, 150, 302);
        band(302, 714, 302, 714 + extra);
        band(714, 1000, 714 + extra, 1000 + extra);
      }
    }
    final light = Paint();
    for (var i = 0; i < 52; i++) {
      final t = (phase / _turn * 8 + i * .38197) % 1;
      final glow = math.sin(t * math.pi);
      final x = 196 + (width - 448) * ((i * .75488) % 1) + t * 6;
      final y = 5 + (i * 37 % 113) + t * 4;
      light.color = const Color(0xffbdfbff).withValues(alpha: glow * glow * .77);
      canvas.drawOval(Rect.fromCenter(center: Offset(x, y), width: (5 + y * .09) * glow, height: 1.4), light);
    }
    canvas.restore();
  }

  // The painted facets are inset from the bright outer edges. Refracted
  // ribbons move at different angles on the two sides of the lake.
  static final _westFaces = Path()
    ..moveTo(2, 852)..lineTo(44, 754)..lineTo(60, 772)..lineTo(21, 861)..close()
    ..moveTo(47, 753)..lineTo(96, 718)..lineTo(61, 770)..close()
    ..moveTo(62, 771)..lineTo(97, 721)..lineTo(88, 780)..close()
    ..moveTo(62, 776)..lineTo(86, 783)..lineTo(30, 932)..lineTo(25, 863)..close()
    ..moveTo(88, 785)..lineTo(101, 784)..lineTo(42, 932)..close()
    ..moveTo(53, 941)..lineTo(86, 903)..lineTo(99, 917)..lineTo(67, 972)..close()
    ..moveTo(91, 905)..lineTo(110, 890)..lineTo(102, 914)..close()
    ..moveTo(131, 998)..lineTo(145, 972)..lineTo(155, 997)..lineTo(143, 993)..close()
    ..moveTo(132, 1000)..lineTo(143, 997)..lineTo(144, 1070)..lineTo(130, 1058)..close();
  static final _eastFaces = Path()
    ..moveTo(1145, 843)..lineTo(1173, 795)..lineTo(1167, 838)..close()
    ..moveTo(1176, 797)..lineTo(1188, 817)..lineTo(1188, 838)..lineTo(1171, 836)..close()
    ..moveTo(1145, 849)..lineTo(1168, 842)..lineTo(1162, 992)..lineTo(1149, 948)..close()
    ..moveTo(1171, 844)..lineTo(1188, 842)..lineTo(1188, 927)..lineTo(1173, 969)..close()
    ..moveTo(1085, 964)..lineTo(1092, 934)..lineTo(1116, 953)..lineTo(1099, 958)..close()
    ..moveTo(1086, 969)..lineTo(1101, 963)..lineTo(1128, 1063)..lineTo(1100, 1040)..close()
    ..moveTo(1039, 1037)..lineTo(1049, 1014)..lineTo(1067, 1030)..lineTo(1050, 1034)..close()
    ..moveTo(1040, 1040)..lineTo(1068, 1035)..lineTo(1080, 1080)..lineTo(1054, 1092)..close()
    ..moveTo(979, 1120)..lineTo(1000, 1134)..lineTo(1012, 1176)..lineTo(986, 1160)..close();

  void _crystals(Canvas canvas, double phase, bool right) {
    final faces = right ? _eastFaces : _westFaces;
    final bounds = faces.getBounds();
    canvas.save();
    canvas.clipPath(faces);
    final x = bounds.center.dx;
    final y = 720 + (right ? 77 : 0) - (166 + 68 * 68 / 166) * (phase / _turn * 5 % 1);
    final diagonal = right ? 68.0 : -68.0;
    canvas.pourRect(bounds, Paint()
      ..shader = ui.Gradient.linear(Offset(x, y), Offset(x + diagonal, y + 166), const [
        Color(0x453005a1), Color(0x9635dfff), Color(0xc9ffffff), Color(0x99ff9dff), Color(0x453005a1),
      ], const [0, .32, .42, .49, 1], TileMode.repeated));
    canvas.restore();
  }

  // Petal silhouettes follow the illustration so each bloom can sway
  // independently without lifting a piece of the rock behind it.
  static final _leftFlowers = [
    _Flower(const Offset(50, 1126), 19, const [41, 1103, 52, 1110, 53, 1119, 59, 1116, 66, 1119, 61, 1125, 69, 1126, 73, 1133, 65, 1132, 70, 1145, 57, 1140, 52, 1134, 48, 1141, 38, 1138, 37, 1128, 42, 1125, 34, 1123, 29, 1113, 35, 1111, 41, 1116]),
    _Flower(const Offset(71, 1159), 14, const [61, 1142, 70, 1153, 74, 1147, 79, 1153, 76, 1156, 87, 1159, 88, 1165, 80, 1163, 84, 1172, 75, 1171, 72, 1166, 63, 1170, 63, 1165, 58, 1161, 61, 1158, 51, 1148, 57, 1145, 63, 1150]),
    _Flower(const Offset(110, 1158), 16, const [93, 1142, 102, 1147, 105, 1143, 109, 1148, 112, 1143, 116, 1148, 114, 1155, 122, 1151, 124, 1157, 119, 1160, 128, 1162, 129, 1174, 122, 1168, 122, 1175, 110, 1166, 104, 1172, 99, 1162, 104, 1158, 95, 1151]),
    _Flower(const Offset(24, 1212), 15, const [5, 1204, 12, 1202, 17, 1205, 17, 1197, 24, 1198, 27, 1205, 32, 1198, 36, 1205, 33, 1208, 40, 1208, 40, 1214, 33, 1214, 40, 1219, 38, 1223, 27, 1220, 24, 1225, 17, 1222, 19, 1219, 9, 1221, 7, 1215, 13, 1211]),
    _Flower(const Offset(43, 1252), 15, const [25, 1244, 32, 1243, 37, 1246, 36, 1239, 39, 1236, 44, 1240, 48, 1238, 49, 1247, 55, 1243, 58, 1249, 52, 1253, 61, 1258, 50, 1263, 46, 1259, 42, 1264, 31, 1262, 30, 1258, 34, 1254]),
    _Flower(const Offset(93, 1240), 30, const [57, 1220, 67, 1219, 79, 1225, 79, 1211, 90, 1217, 94, 1226, 100, 1220, 111, 1221, 111, 1229, 108, 1234, 119, 1234, 127, 1244, 114, 1245, 124, 1252, 126, 1263, 116, 1259, 111, 1259, 99, 1250, 99, 1256, 88, 1260, 76, 1253, 78, 1243, 59, 1234, 60, 1229, 66, 1229]),
    _Flower(const Offset(155, 1262), 14, const [141, 1250, 151, 1256, 153, 1249, 158, 1250, 160, 1257, 167, 1257, 171, 1264, 164, 1266, 172, 1274, 161, 1272, 158, 1269, 155, 1273, 150, 1271, 151, 1266, 143, 1265, 146, 1260, 140, 1255]),
  ];
  static final _rightFlowers = [
    _Flower(const Offset(984, 1282), 23, const [954, 1299, 960, 1289, 969, 1285, 961, 1279, 969, 1273, 976, 1276, 975, 1270, 986, 1261, 991, 1271, 997, 1263, 1009, 1262, 1001, 1273, 1013, 1273, 1005, 1281, 994, 1283, 995, 1292, 988, 1297, 978, 1296, 977, 1291, 966, 1298]),
    _Flower(const Offset(1029, 1266), 22, const [1002, 1278, 1009, 1268, 1005, 1260, 1014, 1257, 1020, 1259, 1022, 1253, 1031, 1246, 1035, 1254, 1042, 1249, 1051, 1247, 1046, 1257, 1055, 1260, 1047, 1265, 1036, 1268, 1037, 1275, 1032, 1280, 1023, 1282, 1019, 1275, 1022, 1272, 1012, 1278]),
    _Flower(const Offset(1130, 1273), 23, const [1103, 1292, 1108, 1281, 1114, 1278, 1103, 1275, 1109, 1268, 1118, 1268, 1116, 1261, 1123, 1256, 1132, 1259, 1137, 1254, 1149, 1251, 1144, 1263, 1152, 1264, 1153, 1270, 1139, 1277, 1140, 1285, 1130, 1291, 1122, 1284, 1123, 1280, 1115, 1289]),
    _Flower(const Offset(1085, 1165), 17, const [1065, 1179, 1069, 1167, 1077, 1165, 1070, 1158, 1079, 1156, 1082, 1159, 1088, 1148, 1090, 1153, 1102, 1146, 1097, 1158, 1106, 1159, 1103, 1165, 1095, 1166, 1098, 1176, 1093, 1177, 1088, 1169, 1081, 1184, 1077, 1180, 1079, 1173]),
    _Flower(const Offset(1155, 1181), 21, const [1132, 1199, 1135, 1188, 1132, 1185, 1137, 1178, 1146, 1178, 1144, 1170, 1151, 1163, 1159, 1168, 1160, 1173, 1166, 1163, 1176, 1161, 1172, 1170, 1179, 1170, 1171, 1179, 1164, 1181, 1165, 1188, 1156, 1195, 1150, 1189, 1142, 1192]),
    _Flower(const Offset(1172, 1251), 15, const [1154, 1260, 1157, 1253, 1163, 1252, 1158, 1246, 1162, 1240, 1169, 1244, 1171, 1239, 1178, 1238, 1179, 1244, 1184, 1241, 1188, 1243, 1182, 1251, 1187, 1255, 1181, 1262, 1176, 1258, 1172, 1264, 1167, 1259, 1162, 1262]),
  ];

  @override
  bool shouldRepaint(_ShorePainter old) => old.clock != clock || old.painting != painting;
}

class _Flower {
  _Flower(this.center, this.radius, List<double> points) {
    Offset at(int i) => Offset(points[i % points.length], points[(i + 1) % points.length]);
    final start = (at(0) + at(2)) / 2;
    outline.moveTo(start.dx, start.dy);
    for (var i = 2; i <= points.length; i += 2) {
      final p = at(i), mid = (p + at(i + 2)) / 2;
      outline.quadraticBezierTo(p.dx, p.dy, mid.dx, mid.dy);
    }
    outline.close();
  }

  final Offset center;
  final double radius;
  final outline = Path();

  void paint(Canvas canvas, double phase, ui.Image painting) {
    final t = phase * 6 - center.dx * .012;
    final breeze = math.sin(t) + .4 * math.sin(phase * 11 - center.dx * .023);
    final tilt = .079 * breeze + .058 * math.pow(math.sin(phase * 2 - center.dx * .003), 6);
    final length = radius * 2.45;
    final root = center + Offset(-radius * .25, length);
    final flower = center + Offset(math.sin(tilt), 1 - math.cos(tilt)) * length;
    canvas.drawPath(outline, Paint()..color = Color(center.dy < 1200 ? 0xff443669 : 0xff101a40));
    canvas.drawPath(Path()..moveTo(root.dx, root.dy)
      ..quadraticBezierTo(root.dx, center.dy + length * .45, flower.dx, flower.dy), Paint()
      ..style = PaintingStyle.stroke..strokeWidth = 1.6..color = const Color(0xff456360));
    canvas.save();
    canvas.translate(flower.dx, flower.dy);
    canvas.rotate(tilt * .8);
    canvas.translate(-center.dx, -center.dy);
    canvas.clipPath(outline);
    final rect = outline.getBounds().inflate(1);
    canvas.drawImageRect(painting, rect, rect, Paint()..filterQuality = FilterQuality.medium);
    canvas.restore();
  }
}
