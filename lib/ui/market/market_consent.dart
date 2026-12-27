// What a plugin will be able to do, shown before it is added, and again when an update asks for more.
// Opened by lib/ui/market/market_flows.dart. Nothing is installed until this returns true.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/gradient_fill.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../plugins/pack/pack.dart';
import '../../plugins/plugin.dart';
import '../common/common.dart';
import '../plugins_page/plugin_art.dart';
import '../plugins_page/plugins_page.dart' show pluginsHere;

typedef MarketChanges = ({List<PluginReach> reaches, List<String> adds});

Future<bool> showMarketConsent(
  BuildContext context, {
  required PluginPack pack,
  required GhostPlugin plugin,
  bool dev = false,
  MarketChanges? changes,
}) async {
  final result = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: context.tokens.sheetScrim,
    transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 120),
    pageBuilder: (_, _, _) => SafeArea(
      minimum: const EdgeInsets.all(12),
      child: Center(
        child: MarketConsent(
          key: ValueKey(changes == null ? 'market-consent' : 'market-update-grew'),
          pack: pack,
          plugin: plugin,
          dev: dev,
          changes: changes,
        ),
      ),
    ),
  );
  return result == true;
}

// Count the most prominent hue, ignoring transparent backgrounds and neutral lettering.
// Only ever decode the checked package artwork, never the catalog thumbnail.
Future<Color?> pluginIconHue(Uint8List png) async {
  try {
    final codec = await ui.instantiateImageCodec(png, targetWidth: 24, targetHeight: 24);
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        final pixels = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
        if (pixels == null) return null;
        final scores = List<double>.filled(24, 0);
        final swatches = List<Color?>.filled(24, null);
        for (var i = 0; i < pixels.lengthInBytes; i += 4) {
          if (pixels.getUint8(i + 3) < 160) continue;
          final pixel = Color.fromARGB(255, pixels.getUint8(i), pixels.getUint8(i + 1), pixels.getUint8(i + 2));
          final hsv = HSVColor.fromColor(pixel);
          if (hsv.saturation < .18 || hsv.value < .18) continue;
          final bin = (hsv.hue / 15).round() % 24;
          scores[bin] += hsv.saturation * hsv.value;
          swatches[bin] = Color.lerp(swatches[bin] ?? pixel, pixel, .15);
        }
        var best = 0;
        for (var i = 1; i < scores.length; i++) {
          if (scores[i] > scores[best]) best = i;
        }
        return swatches[best];
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  } catch (_) {
    // A damaged icon uses the same fallback hue as PluginTile.
    return null;
  }
}

class MarketConsent extends StatefulWidget {
  const MarketConsent({super.key, required this.pack, required this.plugin, this.dev = false, this.changes});
  final PluginPack pack;
  final GhostPlugin plugin;
  final bool dev;
  final MarketChanges? changes;

  @override
  State<MarketConsent> createState() => _MarketConsentState();
}

class _MarketConsentState extends State<MarketConsent> {
  Future<Color?>? _iconHue() => widget.pack.icon == null ? null : pluginIconHue(widget.pack.icon!);
  late Future<Color?>? hue = _iconHue();

  @override
  void didUpdateWidget(MarketConsent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pack.icon != widget.pack.icon) hue = _iconHue();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final pack = widget.pack;
    final changes = widget.changes;
    final update = changes != null;
    final dev = widget.dev;
    final name = pack.name;
    final title = dev
        ? 'Switch on $name?'
        : update
        ? 'Update $name?'
        : 'Add $name?';
    final accept = dev
        ? 'Switch it on'
        : update
        ? 'Update $name'
        : 'Add $name';
    final reaches = changes?.reaches ?? packReaches(pack);
    final adds = changes?.adds ?? packAdds(pack);
    final ink = t.color('app-ink');
    final paper = t.color('app-paper-2');
    final label = pageText(t, t.lenOf('0.875rem'), weight: 'semibold', color: ink);
    final body = pageText(t, t.lenOf('0.8125rem'), height: 1.5, color: t.color('app-ink-2'));
    final quiet = pageText(t, t.lenOf('0.75rem'), height: 1.45, color: t.color('app-ink-3'));
    const pad = EdgeInsets.symmetric(horizontal: 19);
    void dismiss([bool accepted = false]) => Navigator.of(context).pop(accepted);

    return FutureBuilder<Color?>(
      future: hue,
      builder: (context, snapshot) {
        // A pending FutureBuilder can retain an earlier plugin's resolved icon.
        final iconColor = snapshot.connectionState == ConnectionState.done ? snapshot.data : null;
        final source = iconColor ?? PluginHues.of(t, widget.plugin.hue).accent;
        final hsl = HSLColor.fromColor(source);
        final accent = hsl.withLightness(t.isDark ? .81 : .35).toColor();
        final onAccent = onColour(const Color(0xffffffff), const Color(0xff101014), [accent], least: 4.5);
        final surface = Color.alphaBlend(source.withValues(alpha: .045), paper);
        Widget line(LucideIcon icon, String text, {String? hint, bool permission = false}) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: AppIcon(icon, size: 16, color: accent, wash: false),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text, style: permission ? label : body.copyWith(color: ink)),
                  if (hint != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(hint, style: body),
                    ),
                ],
              ),
            ),
          ],
        );
        final header = Stack(
          fit: StackFit.passthrough,
          alignment: Alignment.topCenter,
          children: [
            Positioned.fill(child: CustomPaint(painter: _Rings(source))),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 18),
              child: Column(
                children: [
                  PluginTile(plugin: widget.plugin, size: 56, shadow: true),
                  const SizedBox(height: 10),
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      textAlign: TextAlign.center,
                      style: pageText(t, t.lenOf('1.1875rem'), weight: 'semibold', color: ink),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 6,
                    children: [
                      if (pack.developer != null) Text('By @${pack.developer}', style: quiet),
                      if (dev)
                        Text(
                          'Not reviewed by anyone: switch this on only if you made it.',
                          key: const ValueKey('market-consent-dev'),
                          textAlign: TextAlign.center,
                          style: label.copyWith(color: t.warn),
                        )
                      else if (widget.plugin.source == PluginSource.reviewed)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AppIcon(LucideMore.badgeCheck, size: 15, color: t.online, wash: false),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text('Reviewed by Uplink', style: quiet.copyWith(color: Color.lerp(t.online, ink, .32))),
                            ),
                          ],
                        ),
                    ],
                  ),
                ],
              ),
            ),
            PositionedDirectional(
              top: 6,
              end: 6,
              child: IconTap(icon: Lucide.x, label: 'Close', size: 17, onPressed: dismiss),
            ),
          ],
        );
        final details = Padding(
          padding: pad,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (update)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text('It can now:', style: label),
                ),
              if (reaches.isNotEmpty)
                ClipRRect(
                  borderRadius: BorderRadius.circular(pluginCorner(t, 11)),
                  child: Column(
                    children: [
                      for (final reach in reaches) ...[
                        if (reach != reaches.first) const SizedBox(height: 1),
                        ColoredBox(
                          color: ink.withValues(alpha: .038),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: line(reach.icon, reach.label, hint: reach.hint, permission: true),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(5, 0, 5, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (adds.isNotEmpty) ...[
                      if (!update)
                        Padding(
                          padding: const EdgeInsets.only(top: 17),
                          child: Text('WHAT CHANGES', style: quiet.copyWith(letterSpacing: 1, fontWeight: FontWeight.w600)),
                        ),
                      for (final add in adds) Padding(padding: const EdgeInsets.only(top: 8), child: line(Lucide.check, add)),
                    ],
                    if (!update)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Text('Only on this ${pluginsHere()}. Remove it anytime from Plugins.', style: quiet),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
        Widget button(bool primary) {
          final text = primary ? accept : 'Not now';
          final fg = primary ? onAccent : ink;
          return GlacierPressable(
            semanticLabel: text,
            onPressed: () => dismiss(primary),
            builder: (_, state) => GlacierFocusRing(
              visible: state.focused,
              radius: 8,
              child: Container(
                constraints: const BoxConstraints(minHeight: 42),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(pluginCorner(t, 8)),
                  color: Color.alphaBlend(
                    fg.withValues(
                      alpha: state.pressed
                          ? .16
                          : 0,
                    ),
                    primary ? accent : Color.alphaBlend(ink.withValues(alpha: .06), surface),
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (primary) ...[
                      AppIcon(
                        dev
                            ? Lucide.check
                            : update
                            ? Lucide.download
                            : Lucide.plus,
                        size: 16,
                        color: fg,
                        wash: false,
                      ),
                      const SizedBox(width: 7),
                    ],
                    Flexible(
                      child: Text(
                        text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: label.copyWith(color: fg),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final footer = Padding(
          padding: const EdgeInsets.fromLTRB(19, 12, 19, 19),
          child: Row(
            children: [
              Expanded(child: button(false)),
              const SizedBox(width: 8),
              Expanded(child: button(true)),
            ],
          ),
        );
        return Container(
          width: 440,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(pluginCorner(t, 18)),
            border: Border.all(color: t.color('app-rule'), width: t.len('glacier-hairline')),
            boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 32, offset: Offset(0, 14))],
          ),
          child: LayoutBuilder(
            builder: (context, bounds) {
              final pin = bounds.maxHeight > 260 && MediaQuery.textScalerOf(context).scale(14) < 26;
              final content = SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [header, details, if (!pin) footer],
                ),
              );
              if (!pin) return content;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: content),
                  footer,
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _Rings extends CustomPainter {
  const _Rings(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, 52);
    final radius = size.width * .65;
    canvas.save();
    canvas.scale(1, .46);
    canvas.pourRect(
      Rect.fromLTWH(0, 0, size.width, size.height / .46),
      Paint()..shader = ui.Gradient.radial(Offset(size.width / 2, 56), radius, [color.withValues(alpha: .34), color.withValues(alpha: 0)]),
    );
    canvas.restore();
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(1, .43);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15;
    for (double r = 68; r < radius; r += 30) {
      pen.color = color.withValues(alpha: .28 * (1 - r / radius));
      canvas.drawCircle(Offset.zero, r, pen);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Rings oldDelegate) => oldDelegate.color != color;
}
