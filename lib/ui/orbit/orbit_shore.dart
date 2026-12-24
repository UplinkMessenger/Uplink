// The lake in the wide sign-in scene: the painting, the banks in front of the form and the light on the water.
// Part of lib/ui/orbit/orbit_scene.dart. Its outlines are traced on assets/art/orbit/shore.webp.
part of 'orbit_scene.dart';

const _shore = AssetImage('assets/art/orbit/shore.webp');

// The source includes the entire shoreline. These are the vertical edges of
// the sky, not the bounds of the crystals. Use one continuous draw for both.
const _skyLeft = 87.0, _skyWidth = 1131.0, _shoreHeight = 1206.0;

// The foreground follows the two banks all the way to the bottom of the
// painting. Nothing terminates at a form edge. The same alignment as the
// background keeps every flower and reflection registered with the still.
class _ShoreForeground extends CustomPainter {
  _ShoreForeground(this.image);
  final ui.Image image;
  static final _banks = Path()
    ..moveTo(87, 837)
    ..lineTo(208, 837)
    ..lineTo(237, 915)
    ..lineTo(246, 875)
    ..lineTo(262, 856)
    ..lineTo(273, 878)
    ..lineTo(270, 949)
    ..lineTo(280, 931)
    ..lineTo(293, 924)
    ..lineTo(296, 938)
    ..lineTo(287, 969)
    ..lineTo(298, 959)
    ..lineTo(301, 969)
    ..lineTo(294, 983)
    ..lineTo(303, 980)
    ..lineTo(305, 991)
    ..lineTo(300, 997)
    ..lineTo(289, 1001)
    ..lineTo(285, 1007)
    ..lineTo(287, 1016)
    ..lineTo(271, 1026)
    ..lineTo(268, 1033)
    ..lineTo(270, 1043)
    ..lineTo(265, 1051)
    ..lineTo(270, 1058)
    ..lineTo(272, 1070)
    ..lineTo(283, 1079)
    ..lineTo(286, 1091)
    ..lineTo(298, 1097)
    ..lineTo(306, 1113)
    ..lineTo(310, 1142)
    ..lineTo(327, 1170)
    ..lineTo(366, 1206)
    ..lineTo(87, 1206)
    ..close()
    ..moveTo(1218, 856)
    ..lineTo(1075, 925)
    ..lineTo(1071, 912)
    ..lineTo(1066, 929)
    ..lineTo(1055, 905)
    ..lineTo(1038, 891)
    ..lineTo(1028, 915)
    ..lineTo(1039, 958)
    ..lineTo(1031, 952)
    ..lineTo(1027, 954)
    ..lineTo(1036, 979)
    ..lineTo(1020, 988)
    ..lineTo(1014, 969)
    ..lineTo(1000, 956)
    ..lineTo(996, 968)
    ..lineTo(1006, 1011)
    ..lineTo(1012, 1016)
    ..lineTo(1010, 1023)
    ..lineTo(1015, 1037)
    ..lineTo(1013, 1048)
    ..lineTo(1008, 1055)
    ..lineTo(1007, 1061)
    ..lineTo(1001, 1071)
    ..lineTo(1004, 1078)
    ..lineTo(999, 1086)
    ..lineTo(1002, 1097)
    ..lineTo(996, 1112)
    ..lineTo(994, 1135)
    ..lineTo(973, 1186)
    ..lineTo(932, 1206)
    ..lineTo(1218, 1206)
    ..close();

  @override
  void paint(Canvas c, Size size) {
    c.save();
    _LakePlate.align(c, size);
    c.clipPath(_LakePlate._outline);
    c.clipPath(_banks);
    c.drawImage(image, Offset.zero, Paint()..filterQuality = FilterQuality.medium);
    c.restore();
  }

  @override
  bool shouldRepaint(_ShoreForeground old) => old.image != image;
}

class _LakePlate extends CustomPainter {
  _LakePlate(this.image);
  final ui.Image image;
  static final _outline = Path()
    ..moveTo(118, 0)
    ..lineTo(1187, 0)
    ..quadraticBezierTo(1218, 0, 1218, 31)
    ..lineTo(1218, 786)
    ..lineTo(1225, 798)
    ..lineTo(1236, 777)
    ..lineTo(1266, 751)
    ..lineTo(1305, 751)
    ..lineTo(1305, 984)
    ..lineTo(1293, 1009)
    ..lineTo(1282, 1018)
    ..lineTo(1286, 1032)
    ..lineTo(1270, 1043)
    ..lineTo(1260, 1077)
    ..lineTo(1237, 1086)
    ..lineTo(1232, 1105)
    ..lineTo(1218, 1118)
    ..lineTo(1218, 1175)
    ..quadraticBezierTo(1218, 1206, 1187, 1206)
    ..lineTo(118, 1206)
    ..quadraticBezierTo(87, 1206, 87, 1175)
    ..lineTo(87, 1124)
    ..lineTo(67, 1114)
    ..lineTo(53, 1083)
    ..lineTo(38, 1075)
    ..lineTo(37, 1053)
    ..lineTo(19, 1033)
    ..lineTo(13, 1016)
    ..lineTo(0, 1006)
    ..lineTo(0, 726)
    ..lineTo(87, 726)
    ..lineTo(87, 31)
    ..quadraticBezierTo(87, 0, 118, 0)
    ..close();

  static void align(Canvas c, Size size) {
    c.scale(size.width / _skyWidth, size.height / _shoreHeight);
    c.translate(-_skyLeft, 0);
  }

  @override
  void paint(Canvas c, Size size) {
    c.save();
    align(c, size);
    c.clipPath(_outline);
    c.drawImage(image, Offset.zero, Paint()..filterQuality = FilterQuality.medium);
    c.restore();
  }

  @override
  bool shouldRepaint(_LakePlate old) => old.image != image;
}

// Coordinates in shore.webp. Animate the facets and flowers on both sides
// of the former crop, and refract the water with a single textured strip.
class _LakeLight extends CustomPainter {
  _LakeLight(this.clock, this.image, this.water, {required this.banks}) : super(repaint: clock);
  final bool banks;
  final Animation<double> clock;
  final ui.Image image;
  final ui.ImageShader? water;
  static final _facets = Path()
    ..moveTo(16, 839)
    ..lineTo(33, 848)
    ..lineTo(61, 909)
    ..close()
    ..moveTo(33, 777)
    ..lineTo(53, 802)
    ..lineTo(89, 881)
    ..lineTo(75, 885)
    ..close()
    ..moveTo(72, 743)
    ..lineTo(87, 770)
    ..lineTo(105, 855)
    ..close()
    ..moveTo(117, 698)
    ..lineTo(138, 688)
    ..lineTo(119, 850)
    ..lineTo(113, 824)
    ..close()
    ..moveTo(174, 672)
    ..lineTo(220, 634)
    ..lineTo(192, 698)
    ..close()
    ..moveTo(174, 676)
    ..lineTo(191, 699)
    ..lineTo(139, 838)
    ..lineTo(145, 763)
    ..close()
    ..moveTo(193, 700)
    ..lineTo(224, 705)
    ..lineTo(161, 833)
    ..close()
    ..moveTo(210, 802)
    ..lineTo(233, 790)
    ..lineTo(194, 875)
    ..close()
    ..moveTo(250, 879)
    ..lineTo(267, 871)
    ..lineTo(259, 950)
    ..close()
    ..moveTo(280, 932)
    ..lineTo(292, 925)
    ..lineTo(271, 963)
    ..close()
    ..moveTo(997, 969)
    ..lineTo(1000, 957)
    ..lineTo(1014, 968)
    ..close()
    ..moveTo(1128, 734)
    ..lineTo(1155, 690)
    ..lineTo(1154, 746)
    ..close()
    ..moveTo(1130, 737)
    ..lineTo(1153, 747)
    ..lineTo(1164, 896)
    ..lineTo(1136, 843)
    ..close()
    ..moveTo(1157, 748)
    ..lineTo(1184, 729)
    ..lineTo(1170, 871)
    ..close()
    ..moveTo(1187, 776)
    ..lineTo(1208, 771)
    ..lineTo(1180, 896)
    ..close()
    ..moveTo(1236, 792)
    ..lineTo(1269, 765)
    ..lineTo(1256, 801)
    ..close()
    ..moveTo(1234, 793)
    ..lineTo(1254, 802)
    ..lineTo(1196, 912)
    ..close()
    ..moveTo(1269, 835)
    ..lineTo(1290, 829)
    ..lineTo(1230, 914)
    ..close()
    ..moveTo(1084, 822)
    ..lineTo(1101, 849)
    ..lineTo(1107, 917)
    ..close()
    ..moveTo(1030, 897)
    ..lineTo(1047, 889)
    ..lineTo(1062, 969)
    ..close();
  static final _waterline = Path()
    ..moveTo(278, 1029)
    ..lineTo(850, 1029)
    ..lineTo(934, 1039)
    ..lineTo(932, 1066)
    ..lineTo(867, 1091)
    ..lineTo(746, 1129)
    ..lineTo(675, 1160)
    ..lineTo(616, 1158)
    ..lineTo(534, 1126)
    ..lineTo(448, 1120)
    ..lineTo(398, 1099)
    ..lineTo(351, 1076)
    ..lineTo(272, 1066)
    ..close();
  static final _flowers = [
    _Flower(const Offset(111, 987), 18, const [
      89,
      981,
      95,
      977,
      102,
      979,
      101,
      968,
      110,
      973,
      115,
      982,
      122,
      977,
      131,
      977,
      128,
      984,
      119,
      990,
      125,
      997,
      117,
      999,
      110,
      994,
      104,
      999,
      97,
      995,
      102,
      989,
    ]),
    _Flower(const Offset(171, 1107), 15, const [
      152,
      1101,
      159,
      1095,
      166,
      1100,
      169,
      1093,
      177,
      1101,
      187,
      1103,
      186,
      1110,
      178,
      1111,
      181,
      1119,
      171,
      1116,
      165,
      1120,
      157,
      1117,
      161,
      1110,
    ]),
    _Flower(const Offset(211, 1093), 22, const [
      185,
      1080,
      194,
      1077,
      206,
      1082,
      202,
      1070,
      213,
      1075,
      220,
      1088,
      231,
      1084,
      241,
      1090,
      222,
      1095,
      229,
      1105,
      224,
      1112,
      214,
      1103,
      203,
      1111,
      197,
      1104,
      200,
      1096,
    ]),
    _Flower(const Offset(1173, 1026), 17, const [
      1149,
      1020,
      1160,
      1016,
      1167,
      1020,
      1166,
      1010,
      1177,
      1014,
      1182,
      1021,
      1194,
      1019,
      1192,
      1026,
      1183,
      1030,
      1183,
      1037,
      1173,
      1034,
      1164,
      1037,
      1160,
      1031,
      1165,
      1027,
    ]),
    _Flower(const Offset(1099, 1117), 16, const [
      1078,
      1116,
      1087,
      1107,
      1094,
      1110,
      1098,
      1101,
      1107,
      1109,
      1117,
      1112,
      1113,
      1119,
      1105,
      1123,
      1103,
      1130,
      1093,
      1124,
      1086,
      1126,
      1087,
      1120,
    ]),
    _Flower(const Offset(1145, 1081), 12, const [
      1129,
      1078,
      1139,
      1074,
      1143,
      1067,
      1150,
      1077,
      1161,
      1075,
      1158,
      1084,
      1149,
      1086,
      1145,
      1091,
      1139,
      1086,
      1131,
      1086,
    ]),
  ];
  static final _waves = List.generate(67, (i) => math.log(1 + i * 5 / 66) * 31);
  static final _positions = Float32List(_waves.length * 4);
  static final _uv = Float32List(_positions.length);
  @override
  void paint(Canvas c, Size size) {
    final phase = clock.value * _turn;
    c.save();
    _LakePlate.align(c, size);
    if (banks) _paintBanks(c, phase);
    if (water != null) _paintWater(c, phase);
    c.restore();
  }

  void _paintBanks(Canvas c, double phase) {
    c.save();
    c.clipPath(_facets);
    final y = 635 - 216 * ((clock.value * 5) % 1);
    c.drawRect(
      _facets.getBounds(),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, y),
          Offset(90, y + 168),
          const [Color(0x183005a1), Color(0x6635dfff), Color(0xafffffff), Color(0x79ff9dff), Color(0x183005a1)],
          const [0, .32, .42, .49, 1],
          TileMode.repeated,
        ),
    );
    c.restore();
    for (final f in _flowers) {
      f.paint(c, phase, image);
    }
  }

  void _paintWater(Canvas c, double phase) {
    c.save();
    c.clipPath(_waterline);
    for (int i = 0; i < _waves.length; i++) {
      final y = 1028.0 + 2 * i;
      final depth = i / 66;
      final a = math.sin(phase * 9 + _waves[i]), b = math.sin(phase * 14 - _waves[i] * 1.8);
      final dx = (a * 2.4 + b * 1.8) * (.44 + depth), dy = (a - b) * (.4 + depth * .7);
      final k = i * 4;
      _positions[k] = 264;
      _positions[k + 2] = 942;
      _positions[k + 1] = _positions[k + 3] = y;
      _uv[k] = 264 + dx;
      _uv[k + 2] = 942 + dx;
      _uv[k + 1] = _uv[k + 3] = y + dy;
    }
    final ribbon = ui.Vertices.raw(ui.VertexMode.triangleStrip, _positions, textureCoordinates: _uv);
    c.drawVertices(ribbon, BlendMode.modulate, Paint()..shader = water);
    ribbon.dispose();
    final paint = Paint();
    for (var i = 0; i < 52; i++) {
      final t = (clock.value * 8 + i * .38197) % 1;
      final glow = math.sin(math.pi * t);
      paint.color = const Color(0xffbdfbff).withValues(alpha: .75 * glow * glow);
      final x = 286 + 632 * ((i * .75488) % 1) + t * 6;
      c.drawOval(Rect.fromCenter(center: Offset(x, 1030 + i * 37 % 120 + t * 4), width: 11 * glow, height: 1.4), paint);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_LakeLight old) => old.clock != clock || old.image != image || old.water != water || old.banks != banks;
}
