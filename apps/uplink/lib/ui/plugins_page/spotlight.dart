import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../market/listing_plugin.dart';
import '../../plugins/catalog.dart';
import '../../plugins/plugin.dart';
import '../interaction_motion.dart';
import 'catalog_art.dart';
import 'market_parts.dart';
import 'plugin_art.dart';
import 'plugin_cards.dart';

/// Discover's lead plugin and the other recommendations. Each card gets its
/// actions from PluginsPage, including the same consent and context menus.
class PluginSpotlight extends StatelessWidget {
  const PluginSpotlight({super.key, required this.cards});

  final List<PluginCard> cards;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = _scale(context);
      final width = box.maxWidth / scale;
      // Each card its own layer, as MarketGrid has them: one that moves draws itself again, not the page.
      final lead = RepaintBoundary(child: _feature(context, cards.first, compact: width < 490, stacked: width < 245));
      final others = [for (final (i, card) in cards.skip(1).indexed) _smallCard(context.tokens, card, order: i + 1)];
      if (others.isEmpty) return lead;
      if (width >= 860) {
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Expanded(flex: 3, child: lead),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [for (final row in others) Expanded(child: RepaintBoundary(child: row))],
                ),
              ),
            ],
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          lead,
          MarketGrid(minWidth: 300 * scale, gap: 12, most: others.length, children: others),
        ],
      );
    },
  );

  Widget _feature(BuildContext context, PluginCard card, {required bool compact, required bool stacked}) {
    final t = context.tokens;
    final p = card.plugin;
    const white = Color(0xffffffff);
    final art = SpotlightArt(plugin: p);
    final label = Row(
      spacing: 7,
      children: [
        const AppIcon(Lucide.sparkles, size: 16, color: Color(0xff96f6df), wash: false),
        Expanded(
          child: Text(
            'Featured'.t,
            style: pageText(t, 13, weight: 'semibold', color: const Color(0xffbbf9ed)),
          ),
        ),
      ],
    );
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (stacked)
          Row(
            children: [
              Expanded(flex: 3, child: label),
              Flexible(flex: 2, child: SizedBox(height: 76, child: art)),
            ],
          )
        else
          label,
        SizedBox(height: compact ? 12 : 18),
        Semantics(
          header: true,
          child: Text(
            p.name,
            style: pageText(t, compact ? 26 : 33, weight: 'bold', tracking: -.9, color: white),
          ),
        ),
      ],
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (compact && !stacked)
          Row(
            children: [
              Expanded(flex: 3, child: title),
              Flexible(flex: 2, child: SizedBox(height: 82, child: art)),
            ],
          )
        else
          title,
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 310),
          child: Text(p.pitch, maxLines: compact ? null : 3, overflow: TextOverflow.ellipsis, style: pageText(t, 14, height: 1.45, color: const Color(0xffe0f1f3))),
        ),
        SizedBox(height: compact ? 16 : 20),
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: t.lenOf('2.6rem')),
          child: Align(alignment: AlignmentDirectional.centerStart, child: _action(t, card, inverse: true)),
        ),
      ],
    );
    return _Surface(
      card: card,
      order: 0,
      padding: 0,
      child: CustomPaint(
        painter: SpotlightBackdrop(compact: compact, direction: Directionality.of(context)),
        child: Padding(
          padding: EdgeInsets.all(compact ? 18 : 26),
          child: compact
              ? text
              : Row(
                  spacing: 18,
                  children: [
                    Expanded(flex: 6, child: text),
                    Expanded(flex: 4, child: Center(child: art)),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Use a compact row when there's only room for one plugin across.
class SpotlightGrid extends StatelessWidget {
  const SpotlightGrid({super.key, required this.cards});

  final List<PluginCard> cards;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final t = context.tokens;
      final min = 253 * _scale(context);
      if (box.maxWidth < min * 2 + 12) {
        return Column(spacing: 10, crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final card in cards) RepaintBoundary(child: _smallCard(t, card))]);
      }
      return MarketGrid(minWidth: min, gap: 12, children: [for (final card in cards) _tile(t, card)]);
    },
  );

  Widget _tile(Tokens t, PluginCard c) => _Surface(
    card: c,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            PluginTile(plugin: c.plugin, size: 40),
            Flexible(child: _action(t, c)),
          ],
        ),
        const SizedBox(height: 15),
        _name(t, c, size: 16),
        const SizedBox(height: 5),
        _line(t, c.plugin.tagline),
        ?_source(t, c),
      ],
    ),
  );
}

double _scale(BuildContext context) => (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, 1.6);

Widget _smallCard(Tokens t, PluginCard card, {int? order}) {
  final p = card.plugin;
  return _Surface(
    card: card,
    order: order,
    fill: order != null ? Color.alphaBlend(PluginHues.of(t, p.hue).wash, t.color('app-paper')) : null,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          spacing: 10,
          children: [
            PluginTile(plugin: p, size: 36),
            Expanded(child: _name(t, card)),
            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 116), child: _action(t, card)),
          ],
        ),
        const SizedBox(height: 9),
        _line(t, p.tagline),
        ?_source(t, card),
      ],
    ),
  );
}

Widget _name(Tokens t, PluginCard c, {double size = 15}) => Text(
  c.plugin.name,
  maxLines: 2,
  overflow: TextOverflow.ellipsis,
  style: pageText(t, size, weight: 'semibold', tracking: -.25),
);

Widget _line(Tokens t, String text) => Text(
  text,
  maxLines: 3,
  overflow: TextOverflow.ellipsis,
  style: pageText(t, 13, height: 1.4, color: t.color('app-ink-2')),
);

Widget? _source(Tokens t, PluginCard c) => c.plugin.source == PluginSource.builtIn
    ? null
    : Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Builder(builder: (context) => pluginSourceLine(context, c.plugin, labels: true, ink: t.color('app-ink-2'))!),
      );

Widget _action(Tokens t, PluginCard c, {bool inverse = false}) => Adding(adding: c.adding, added: c.added, color: inverse ? const Color(0xffffffff) : PluginHues.of(t, c.plugin.hue).start, child: _act(t, c, inverse: inverse));

Widget _act(Tokens t, PluginCard c, {bool inverse = false}) {
  final p = c.plugin;
  if (p is StuckPackPlugin) return AppIcon(Lucide.circleAlert, size: 18, color: t.color('app-danger'));
  if (c.added && p.home == FeatureHome.connections) {
    return MarketButton(key: ValueKey('plugins-added-${p.id}'), label: 'Manage', look: MarketButtonLook.ring, onPress: c.onOpen);
  }
  if (c.added) {
    final ink = inverse ? const Color(0xffffffff) : t.color('app-ink-2');
    return Semantics(
      key: ValueKey('plugins-added-${p.id}'),
      label: '${p.name}, ${'Added'.t}',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          AddedMark(size: 15, color: ink),
          Flexible(
            child: Text(
              'Added'.t,
              style: pageText(t, 13, weight: 'medium', color: ink),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
  return MarketButton(
    key: ValueKey('plugins-${c.adding ? 'adding' : 'add'}-${p.id}'),
    label: c.adding ? 'Adding…'.t : p.addLabel.t,
    semantics: '${c.adding ? 'Adding…'.t : p.addLabel.t} ${p.name}',
    look: inverse ? MarketButtonLook.filled : MarketButtonLook.ring,
    icon: c.adding ? null : Lucide.plus,
    onPress: c.adding ? null : c.onAdd,
    large: inverse || t.attrs['platform'] != 'desktop',
    color: inverse ? const Color(0xffffffff) : null,
    onColor: inverse ? const Color(0xff0d2c35) : null,
  );
}

class _Surface extends StatelessWidget {
  const _Surface({required this.card, required this.child, this.padding = 16, this.fill, this.order});
  final int? order;

  final PluginCard card;
  final Widget child;
  final double padding;
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final radius = pluginCorner(t, 14);
    final motion = UiMotion.of(context);
    final ink = t.color('app-ink');
    return GlacierPressable(
      key: ValueKey('plugins-card-${card.plugin.id}'),
      semanticLabel: card.plugin.name,
      selected: card.selected,
      onPressed: card.onOpen,
      onLongPress: card.onMenu,
      builder: (context, state) {
        final lift = state.hovered && !state.pressed && motion != UiMotion.off;
        final ground = fill ?? t.color('app-paper-2');
        return GlacierFocusRing(
          visible: state.focused,
          radius: radius,
          child: AnimatedContainer(
            duration: motion.time(135),
            curve: Curves.easeOut,
            transform: Matrix4.translationValues(0, lift ? -2 : 0, 0),
            padding: EdgeInsets.all(padding),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: state.hovered || state.pressed || card.selected
                  ? Color.alphaBlend(ink.withValues(alpha: state.pressed || card.selected ? .1 : .05), ground)
                  : ground,
              borderRadius: BorderRadius.circular(radius),
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                width: card.selected ? 2 : 1,
                color: card.selected
                    ? ink
                    : state.hovered
                    ? ink.withValues(alpha: .3)
                    : t.color('app-rule'),
              ),
            ),
            child: order == null
                ? child
                : child.controlMotion(context, ControlEffect.plugin, order: order!, value: (card.plugin.id, card.selected), onInsert: true),
          ),
        );
      },
    );
  }
}
