/// The web of Uplink's relays on Settings › Routes › Relay server (Matt, 2026-12-05: "all relays should talk to each
/// other and a network web should be shown under routes"): each official relay where it is in the world
/// (lib/net/official_relays.dart), a line between two wherever they said their link is up (dashed in the danger
/// colour where it is down), the one this device uses ringed, and each relay's ping from here. Pressing a relay moves to it, as the title
/// bar's pill does (lib/ui/relay_pill.dart). The world under it is real map tiles, flat (lib/ui/world_tiles.dart; Matt,
/// 2026-12-06: "the map ... is very low poly and looks terrible, in the app and on the website use something like
/// mapbox tiles", then "I want them on a flat map, not a globe"), with the old coasts standing in until they come.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../kit/semantic_colors.dart';
import '../kit/settings_type.dart';
import '../l10n/words.dart';
import '../net/net.dart';
import '../net/official_relays.dart';
import 'relay_pill.dart' show pickRelay, pingWords, relayHue;
import 'world_tiles.dart';

/// The part of the world the web draws, in degrees: the whole of it from Alaska east, from the Arctic shores to Cape
/// Horn, so the land reads as the world.
const _world = WorldBox(west: -168, east: 180, north: 74, south: -50);

/// The small map's: the polar seas left off, so it is low enough for the top of Routes with the world's own shape.
const _band = WorldBox(west: -168, east: 180, north: 60, south: -40);

/// Whether a relay's name goes under its dot, so near neighbours (Frankfurt and Warsaw) don't cover each other.
const _nameBelow = {'ewr', 'sao', 'fra', 'jnb', 'bom', 'syd'};

class RelayWeb extends StatelessWidget {
  const RelayWeb({super.key, this.relays, this.net, this.onPick, this.trueShape = false}) : _small = false;

  /// The map behind the summary at the top of Settings › Routes (Matt, 2026-12-06: "show the relay map over a SVG of
  /// the world map and show it on the main routes page at the top"): as large as the space it is given allows, to the
  /// end of it (the right, mirrored the left), each relay a dot with no name, only the links of the one in use, no
  /// grid and nothing to press, so what is drawn over it reads as before.
  const RelayWeb.behind({super.key, this.relays, this.net}) : _small = true, onPick = null, trueShape = true;

  final OfficialRelays? relays;
  final Net? net;

  /// What pressing a relay does where the map stands above the app's pages (the title bar's popunder,
  /// lib/ui/relay_pill.dart), whose own context can't ask; [pickRelay] here where null.
  final void Function(OfficialRelay relay)? onPick;

  /// The world's own proportions however narrow the space (the title bar's popunder); otherwise taller where under 520.
  final bool trueShape;
  final bool _small;
  WorldBox get _frame => _small ? _band : _world;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final rs = relays ?? OfficialRelays.instance;
    final n = net ?? Net.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([rs, n]),
      builder: (context, _) {
        final here = officialRelayAt(n.hubUrl);
        final links = rs.links;
        final up = links.where((l) => l.up).length;
        bool tall(double width) => !_small && !trueShape && width < 520;
        final map = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            LayoutBuilder(
              builder: (context, outer) => Padding(
                // Room under the map for the names below its southernmost relays (Sydney), which hang past its foot.
                padding: EdgeInsets.only(bottom: _small || tall(outer.maxWidth) ? 0 : 28),
                child: AspectRatio(
                // As wide as the world is, so the land isn't stretched (Matt, 2026-12-06: "the relay pill card map is
                // stretched out"); taller only on a phone, where near relays' names need room above and below each other.
                aspectRatio: _small ? _band.aspect : (tall(outer.maxWidth) ? 1.35 : _world.aspect),
                child: WorldMap(
                  box: _frame,
                  land: t.color('app-ink').withValues(alpha: 0.1),
                  // The lines between countries on the map you look at; none behind Routes' summary, kept quiet there.
                  border: _small ? null : t.color('app-ink').withValues(alpha: 0.12),
                  over: (context, at) {
                    Offset of(OfficialRelay r) => at(r.lon, r.lat);
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: CustomPaint(
                            key: const ValueKey('relay-web-lines'),
                            painter: _WebPainter(
                              links: [
                                for (final l in links)
                                  if (!_small || l.a == here?.code || l.b == here?.code) (a: of(_byCode(l.a)), b: of(_byCode(l.b)), up: l.up),
                              ],
                              line: t.color('app-ink-3'),
                              down: t.danger,
                            ),
                          ),
                        ),
                        for (final r in officialRelays)
                          _small ? _dot(context, r, of(r), rs.statusOf(r), r == here) : _node(context, r, of(r), rs.statusOf(r), r == here, n),
                      ],
                    );
                  },
                ),
              ),
              ),
            ),
            if (!_small) SizedBox(height: t.space(3)),
            if (!_small)
              Text(
                [
                  if (here != null) 'Using {city}'.tf({'city': here.city}),
                  !rs.asked ? 'Asking each relay how it stands…'.t : '{up} of {all} links between the relays up'.tf({'up': up, 'all': officialRelays.length * (officialRelays.length - 1) ~/ 2}),
                ].join(' · '),
                key: const ValueKey('relay-web-said'),
                style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')),
              ),
          ],
        );
        if (!_small) return map;
        // Behind: the map whole within the space, at its end.
        return ExcludeSemantics(
          child: LayoutBuilder(
            builder: (context, box) {
              final w = math.min(box.maxWidth, box.maxHeight * _band.aspect);
              return Align(
                alignment: AlignmentDirectional.centerEnd,
                child: SizedBox(width: w, height: w / _band.aspect, child: map),
              );
            },
          ),
        );
      },
    );
  }

  static OfficialRelay _byCode(String code) => officialRelays.firstWhere((r) => r.code == code);

  /// A relay on the small map: its dot alone, in the colour of how it stands, the one in use larger and ringed.
  Widget _dot(BuildContext context, OfficialRelay r, Offset at, RelayStatus? s, bool inUse) {
    final t = context.tokens;
    final dot = inUse ? 12.0 : 8.0;
    return Positioned(
      key: ValueKey('relay-web-${r.code}'),
      left: at.dx - dot / 2,
      top: at.dy - dot / 2,
      width: dot,
      height: dot,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: relayHue(t, s),
          border: Border.all(color: inUse ? t.online.withValues(alpha: 0.35) : t.color('app-paper'), width: inUse ? 3 : 1.5),
        ),
      ),
    );
  }

  Widget _node(BuildContext context, OfficialRelay r, Offset at, RelayStatus? s, bool inUse, Net n) {
    final t = context.tokens;
    final hue = relayHue(t, s);
    final below = _nameBelow.contains(r.code);
    final dot = inUse ? 14.0 : 10.0;
    const w = 96.0;
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          r.city,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: pageText(t, t.fontSize('xs'), weight: inUse ? 'bold' : 'semibold', color: t.color('app-ink')),
        ),
        Text(
          pingWords(s),
          maxLines: 1,
          textAlign: TextAlign.center,
          style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')),
        ),
      ],
    );
    return Positioned(
      left: at.dx - w / 2,
      top: below ? at.dy - dot / 2 : at.dy - dot / 2 - 34,
      width: w,
      child: GlacierPressable(
        key: ValueKey('relay-web-${r.code}'),
        semanticLabel: '${r.city}, ${pingWords(s)}${inUse ? ', ${'in use'.t}' : ''}',
        onPressed: inUse ? null : () => onPick != null ? onPick!(r) : unawaited(pickRelay(context, r, net: n)),
        builder: (context, press) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!below)
              SizedBox(
                height: 34,
                child: Align(alignment: Alignment.bottomCenter, child: words),
              ),
            Container(
              width: dot,
              height: dot,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: hue,
                border: Border.all(color: inUse ? t.online.withValues(alpha: 0.35) : t.color('app-paper'), width: inUse ? 4 : 2),
                boxShadow: press.hovered ? [BoxShadow(color: hue.withValues(alpha: 0.5), blurRadius: 8)] : null,
              ),
            ),
            if (below) words,
          ],
        ),
      ),
    );
  }
}

/// The links between the relays, over the map (the world itself is lib/ui/world_tiles.dart's, under it).
class _WebPainter extends CustomPainter {
  _WebPainter({required this.links, required this.line, required this.down});
  final List<({Offset a, Offset b, bool up})> links;
  final Color line, down;

  @override
  void paint(Canvas canvas, Size size) {
    // Each link as a gentle arc, as a route on a map is drawn: solid while up, dashed in the danger colour while down.
    for (final l in links) {
      final path = _arc(l.a, l.b);
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = l.up ? 1.2 : 1
        ..color = l.up ? line.withValues(alpha: 0.55) : down.withValues(alpha: 0.6);
      canvas.drawPath(l.up ? path : _dashed(path), p);
    }
  }

  static Path _arc(Offset a, Offset b) {
    const lift = 0.15;
    final mid = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
    final len = (b - a).distance;
    final control = mid - Offset(0, len * lift);
    return Path()
      ..moveTo(a.dx, a.dy)
      ..quadraticBezierTo(control.dx, control.dy, b.dx, b.dy);
  }

  static Path _dashed(Path source) {
    final out = Path();
    for (final m in source.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        out.addPath(m.extractPath(d, math.min(d + 4, m.length)), Offset.zero);
        d += 8;
      }
    }
    return out;
  }

  @override
  bool shouldRepaint(_WebPainter old) => true;
}
