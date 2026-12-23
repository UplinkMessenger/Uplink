/// UI widgets for the Bonsai plugin:
/// - [BonsaiListCard]: compact card shown above the conversation list ([Slots.aboveList]).
/// - [BonsaiSheet]: full interactive panel with style switcher, keyboard shortcuts (w/p/c),
///   care actions, rename, copy snapshot, and replant.
/// - [BonsaiSettingsPreview]: live preview & quick care row for Settings › Plugins › Bonsai.
/// - [BonsaiDiscoverPreview]: sample preview shown on the Discover detail page before adding.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../analytics/analytics.dart';
import '../app_state.dart';
import '../art/app_icon.dart';
import '../bonsai/bonsai_model.dart';
import '../bonsai/bonsai_store.dart';
import '../bonsai/bonsai_tree.dart';
import '../kit/semantic_colors.dart';
import '../kit/settings_kit.dart' show PaneRow;
import '../kit/settings_type.dart';
import '../plugins/registry.dart';
import 'bonsai_3d.dart';
import 'bonsai_canvas.dart';
import 'common.dart';

/// Opens the full interactive [BonsaiSheet] panel over the current screen.
void showBonsaiSheet(BuildContext context, {required PluginPrefs prefs}) {
  showPanel<void>(context, (_) => BonsaiSheet(prefs: prefs));
}

/// Compact card above the conversation list ([Slots.aboveList]) showing the bonsai at a glance
/// with inline Water and Prune buttons, and tapping anywhere opens [BonsaiSheet].
class BonsaiListCard extends StatefulWidget {
  const BonsaiListCard({super.key, required this.prefs});
  final PluginPrefs prefs;

  @override
  State<BonsaiListCard> createState() => _BonsaiListCardState();
}

class _BonsaiListCardState extends State<BonsaiListCard> with SingleTickerProviderStateMixin {
  late final AnimationController _fx = AnimationController(vsync: this, duration: const Duration(milliseconds: 650));
  String _fxKind = '';

  @override
  void dispose() {
    _fx.dispose();
    super.dispose();
  }

  void _triggerFx(String kind) {
    _fxKind = kind;
    _fx.forward(from: 0);
  }

  void _water() {
    final res = BonsaiStorage.water(widget.prefs);
    if (res.changed) _triggerFx('water');
    if (mounted) {
      setState(() {});
      toast(context, res.message);
    }
  }

  void _prune() {
    final res = BonsaiStorage.prune(widget.prefs);
    if (res.changed) _triggerFx('prune');
    if (mounted) {
      setState(() {});
      toast(context, res.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final now = BonsaiStorage.now();
    final state = BonsaiStorage.load(widget.prefs, at: now);
    final style = BonsaiStorage.styleOf(widget.prefs);
    final needsWater = state.needsWaterAt(now);
    final needsPrune = state.needsPrune;

    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(1), t.space(3), t.space(2)),
      child: GlacierPressable(
        key: const ValueKey('bonsai-list-card'),
        onPressed: () => showBonsaiSheet(context, prefs: widget.prefs),
        semanticLabel: '${state.name}, ${state.stage.label}, day ${state.growthDays}, ${state.careHint(now)}',
        builder: (context, press) => Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: t.color(press.hovered || press.pressed ? 'app-paper-3' : 'app-paper-2'),
            borderRadius: BorderRadius.circular(t.radius('xl')),
            border: Border.all(
              color: state.needsAttentionAt(now)
                  ? t.color('app-accent').withValues(alpha: 0.45)
                  : t.color('app-rule'),
            ),
          ),
          child: AnimatedBuilder(
            animation: _fx,
            builder: (context, _) {
              final waterAnim = _fxKind == 'water' ? _fx.value : 0.0;
              final pruneAnim = _fxKind == 'prune' ? _fx.value : 0.0;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _bonsaiView(style, state, now, compact: true, waterAnim: waterAnim, pruneAnim: pruneAnim),
                  SizedBox(width: t.space(3)),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                state.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink')),
                              ),
                            ),
                            Text(
                              'Day ${state.growthDays}',
                              style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        _CareLine(state, now, compact: true),
                        SizedBox(height: t.space(2)),
                        Wrap(
                          spacing: 6,
                          runSpacing: t.space(1),
                          children: [
                            if (state.dead)
                              _MiniPill(
                                key: const ValueKey('bonsai-card-replant'),
                                icon: Lucide.rotateCcw,
                                label: 'Replant',
                                active: true,
                                onPressed: () {
                                  final res = BonsaiStorage.replant(widget.prefs);
                                  if (mounted) {
                                    setState(() {});
                                    toast(context, res.message);
                                  }
                                },
                              )
                            else ...[
                              _MiniPill(
                                key: const ValueKey('bonsai-card-water'),
                                icon: state.wateredToday(now) ? Lucide.check : BonsaiIcons.droplet,
                                label: state.wateredToday(now) ? 'Watered' : 'Water',
                                active: needsWater,
                                onPressed: _water,
                              ),
                              if (state.canPrune)
                                _MiniPill(
                                  key: const ValueKey('bonsai-card-prune'),
                                  icon: Lucide.scissors,
                                  label: needsPrune ? 'Prune' : 'Trim',
                                  active: needsPrune,
                                  onPressed: _prune,
                                ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Full expandable panel for caring for, inspecting, renaming, and sharing the bonsai.
class BonsaiSheet extends StatefulWidget implements UsagePage {
  const BonsaiSheet({super.key, required this.prefs});
  final PluginPrefs prefs;

  @override
  String get usagePage => 'drawer/bonsai';

  @override
  State<BonsaiSheet> createState() => _BonsaiSheetState();
}

class _BonsaiSheetState extends State<BonsaiSheet> with SingleTickerProviderStateMixin {
  late final AnimationController _fx = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
  final FocusNode _keyFocus = FocusNode();
  final FocusNode _nameFocus = FocusNode();
  late final TextEditingController _nameController;
  String _fxKind = '';
  bool _renaming = false;
  bool _confirmReplant = false;
  String? _statusBanner;

  @override
  void initState() {
    super.initState();
    final state = BonsaiStorage.load(widget.prefs);
    _nameController = TextEditingController(text: state.name);
  }

  @override
  void dispose() {
    _fx.dispose();
    _keyFocus.dispose();
    _nameFocus.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _triggerFx(String kind) {
    _fxKind = kind;
    _fx.forward(from: 0);
  }

  void _water() {
    final res = BonsaiStorage.water(widget.prefs);
    if (res.changed) _triggerFx('water');
    setState(() {
      _confirmReplant = false;
      _statusBanner = res.message;
    });
  }

  void _prune() {
    final res = BonsaiStorage.prune(widget.prefs);
    if (res.changed) _triggerFx('prune');
    setState(() {
      _confirmReplant = false;
      _statusBanner = res.message;
    });
  }

  void _replant() {
    final res = BonsaiStorage.replant(widget.prefs);
    setState(() {
      _confirmReplant = false;
      _statusBanner = res.message;
    });
  }

  void _copySnapshot() {
    final now = BonsaiStorage.now();
    final state = BonsaiStorage.load(widget.prefs, at: now);
    final text = BonsaiGenerator.chatSnapshot(state, now);
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    setState(() => _statusBanner = 'ASCII bonsai copied to clipboard.');
  }

  void _setStyle(BonsaiStyle style) {
    BonsaiStorage.setStyle(widget.prefs, style);
    setState(() {});
  }

  void _saveName() {
    final next = BonsaiStorage.rename(widget.prefs, _nameController.text);
    _nameController.text = next.name;
    setState(() {
      _renaming = false;
      _statusBanner = 'Renamed to "${next.name}".';
    });
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (_renaming || event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyW) {
      _water();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyP) {
      _prune();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyC) {
      _copySnapshot();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyR && BonsaiStorage.load(widget.prefs).dead) {
      _replant();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final pad = MediaQuery.paddingOf(context);
    final now = BonsaiStorage.now();
    final state = BonsaiStorage.load(widget.prefs, at: now);
    final style = BonsaiStorage.styleOf(widget.prefs);

    final trimLabel = switch (state.trim) {
      BonsaiTrim.tidy => 'Tidy',
      BonsaiTrim.sprouting => 'Light shoots',
      BonsaiTrim.needsTrim => 'Needs trim',
      BonsaiTrim.overgrown => 'Overgrown',
    };

    return Focus(
      focusNode: _keyFocus,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: Align(
        alignment: panelAlignment(context),
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(3), 0, t.space(3), pad.bottom + t.space(3)),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: t.lenOf('28rem'),
              maxHeight: MediaQuery.sizeOf(context).height - pad.top - pad.bottom - t.space(8),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(t.radius('xl')),
              child: ColoredBox(
                color: t.color('app-paper-2'),
                child: SingleChildScrollView(
                  padding: EdgeInsets.all(t.space(4)),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header: name + stage + style switcher + close
                      Row(
                        children: [
                          Expanded(
                            child: _renaming
                                ? Row(
                                    children: [
                                      Expanded(
                                        child: Container(
                                          padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1)),
                                          decoration: BoxDecoration(
                                            color: t.color('app-paper-3'),
                                            borderRadius: BorderRadius.circular(t.radius('md')),
                                            border: Border.all(color: t.color('app-accent')),
                                          ),
                                          child: EditableText(
                                            key: const ValueKey('bonsai-rename-field'),
                                            controller: _nameController,
                                            focusNode: _nameFocus,
                                            autofocus: true,
                                            style: pageText(t, t.fontSize('base'), weight: 'semibold', color: t.color('app-ink')),
                                            cursorColor: t.color('app-accent'),
                                            backgroundCursorColor: t.color('app-ink-3'),
                                            onSubmitted: (_) => _saveName(),
                                          ),
                                        ),
                                      ),
                                      SizedBox(width: t.space(1)),
                                      IconTap(icon: Lucide.check, label: 'Save name', size: 17, onPressed: _saveName),
                                    ],
                                  )
                                : Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          state.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: pageText(t, t.fontSize('lg'), weight: 'bold', color: t.color('app-ink')),
                                        ),
                                      ),
                                      SizedBox(width: t.space(1)),
                                      IconTap(
                                        key: const ValueKey('bonsai-rename-button'),
                                        icon: Lucide.pencil,
                                        label: 'Rename bonsai',
                                        size: 14,
                                        box: 28,
                                        color: t.color('app-ink-3'),
                                        onPressed: () {
                                          _nameController.text = state.name;
                                          setState(() => _renaming = true);
                                        },
                                      ),
                                    ],
                                  ),
                          ),
                          _StyleToggle(
                            style: style,
                            onChanged: _setStyle,
                          ),
                          SizedBox(width: t.space(1)),
                          IconTap(
                            key: const ValueKey('bonsai-sheet-close'),
                            icon: Lucide.x,
                            label: 'Close',
                            size: 18,
                            box: 32,
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                      SizedBox(height: t.space(1)),
                      _CareLine(state, now),
                      SizedBox(height: t.space(3)),

                      AnimatedBuilder(
                        animation: _fx,
                        builder: (context, _) => _bonsaiView(
                          style, state, now,
                          interactive: true,
                          waterAnim: _fxKind == 'water' ? _fx.value : 0,
                          pruneAnim: _fxKind == 'prune' ? _fx.value : 0,
                        ),
                      ),

                      if (_statusBanner != null) ...[
                        SizedBox(height: t.space(2)),
                        Text(
                          _statusBanner!,
                          textAlign: TextAlign.center,
                          style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.color('app-accent')),
                        ),
                      ],
                      SizedBox(height: t.space(3)),

                      // Metrics row
                      Row(
                        children: [
                          Expanded(child: _StatChip(label: 'Growth', value: 'Day ${state.growthDays}')),
                          const SizedBox(width: 6),
                          Expanded(child: _StatChip(label: 'Streak', value: '${state.streak}d')),
                          const SizedBox(width: 6),
                          Expanded(child: _StatChip(label: 'Best', value: '${state.bestStreak}d')),
                          const SizedBox(width: 6),
                          Expanded(child: _StatChip(label: 'Canopy', value: trimLabel)),
                        ],
                      ),
                      SizedBox(height: t.space(3)),

                      // Care actions
                      if (state.dead)
                        _SheetButton(
                          key: const ValueKey('bonsai-replant-button'),
                          icon: Lucide.rotateCcw,
                          label: 'Plant a new sapling',
                          primary: true,
                          onPressed: _replant,
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: _SheetButton(
                                key: const ValueKey('bonsai-water-button'),
                                icon: state.wateredToday(now) ? Lucide.check : BonsaiIcons.droplet,
                                label: state.wateredToday(now) ? 'Watered today' : 'Water (w)',
                                primary: state.needsWaterAt(now),
                                onPressed: _water,
                              ),
                            ),
                            SizedBox(width: t.space(2)),
                            Expanded(
                              child: _SheetButton(
                                key: const ValueKey('bonsai-prune-button'),
                                icon: Lucide.scissors,
                                label: state.needsPrune ? 'Prune (p)' : 'Trim (p)',
                                primary: !state.needsWaterAt(now) && state.needsPrune,
                                muted: !state.canPrune,
                                onPressed: _prune,
                              ),
                            ),
                          ],
                        ),
                      SizedBox(height: t.space(2)),
                      Row(
                        children: [
                          Expanded(
                            child: _SheetButton(
                              key: const ValueKey('bonsai-copy-button'),
                              icon: Lucide.copy,
                              label: 'Copy ASCII (c)',
                              onPressed: _copySnapshot,
                            ),
                          ),
                          if (!state.dead) ...[
                            SizedBox(width: t.space(2)),
                            if (_confirmReplant)
                              Expanded(
                                child: _SheetButton(
                                  key: const ValueKey('bonsai-confirm-replant'),
                                  icon: Lucide.rotateCcw,
                                  label: 'Confirm replant',
                                  danger: true,
                                  onPressed: _replant,
                                ),
                              )
                            else
                              Expanded(
                                child: _SheetButton(
                                  key: const ValueKey('bonsai-ask-replant'),
                                  icon: Lucide.rotateCcw,
                                  label: 'New seed',
                                  muted: true,
                                  onPressed: () => setState(() => _confirmReplant = true),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Live preview row inside Settings › Plugins › Bonsai (and Settings › Bonsai).
class BonsaiSettingsPreview extends StatefulWidget implements PaneRow {
  const BonsaiSettingsPreview({super.key, required this.prefs});
  final PluginPrefs prefs;

  @override
  State<BonsaiSettingsPreview> createState() => _BonsaiSettingsPreviewState();
}

class _BonsaiSettingsPreviewState extends State<BonsaiSettingsPreview> {
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final now = BonsaiStorage.now();
    final state = BonsaiStorage.load(widget.prefs, at: now);
    final style = BonsaiStorage.styleOf(widget.prefs);

    return Padding(
      padding: EdgeInsets.all(t.space(3)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _bonsaiView(style, state, now),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${state.name} · Day ${state.growthDays} · ${state.streak}d streak',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')),
                ),
              ),
              _MiniPill(
                key: const ValueKey('bonsai-settings-open'),
                icon: BonsaiIcons.sprout,
                label: 'Care',
                active: state.needsAttentionAt(now),
                onPressed: () => showBonsaiSheet(context, prefs: widget.prefs),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Preview widget shown on the Discover detail page before or after enabling Bonsai.
class BonsaiDiscoverPreview extends StatelessWidget {
  const BonsaiDiscoverPreview({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final app = AppState.maybeOf(context);
    final now = BonsaiStorage.now();
    final plugin = PluginRegistry.instance.plugins.where((p) => p.id == 'bonsai').firstOrNull;
    final prefs = app != null && plugin != null ? PluginRegistry.instance.prefsOf(plugin, AppStore(app)) : PluginPrefs.none;
    final saved = BonsaiState.decode(prefs.get(BonsaiPrefsKeys.state));
    final sample = saved?.evaluate(now) ??
        BonsaiState(
          seed: 7331,
          plantedDay: BonsaiState.formatDay(now.subtract(const Duration(days: 9))),
          lastWateredDay: BonsaiState.formatDay(now),
          growthDays: 9,
          streak: 6,
          bestStreak: 6,
          waterCount: 9,
          overgrowth: 2,
        );
    final style = BonsaiStorage.styleOf(prefs);

    return Padding(
      padding: EdgeInsets.symmetric(vertical: t.space(1)),
      child: _bonsaiView(style, sample, now),
    );
  }
}

Widget _bonsaiView(
  BonsaiStyle style,
  BonsaiState state,
  DateTime now, {
  bool compact = false,
  bool interactive = false,
  double waterAnim = 0,
  double pruneAnim = 0,
}) {
  final key = interactive ? ValueKey('bonsai-${style.id}-view') : null;
  final size = compact
      ? const Size(108, 88)
      : interactive
      ? const Size(320, 220)
      : const Size(260, 185);
  return switch (style) {
    BonsaiStyle.ascii => SizedBox(
      width: compact ? 136 : null,
      child: BonsaiAsciiView(
        key: key,
        state: state,
        now: now,
        compact: compact,
        showFooter: !compact,
        waterAnim: waterAnim,
        pruneAnim: pruneAnim,
      ),
    ),
    BonsaiStyle.vector => Center(
      heightFactor: 1,
      child: BonsaiVectorCanvas(
        key: key,
        state: state,
        now: now,
        compact: compact,
        width: size.width,
        height: size.height,
        waterAnim: waterAnim,
        pruneAnim: pruneAnim,
      ),
    ),
    BonsaiStyle.threeD => Center(
      heightFactor: 1,
      child: Bonsai3dCanvas(
        key: key,
        state: state,
        now: now,
        compact: compact,
        width: size.width,
        height: size.height,
        interactive: interactive,
        waterAnim: waterAnim,
        pruneAnim: pruneAnim,
      ),
    ),
  };
}

class _StyleToggle extends StatelessWidget {
  const _StyleToggle({required this.style, required this.onChanged});
  final BonsaiStyle style;
  final ValueChanged<BonsaiStyle> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget item(BonsaiStyle value, String label) {
      final selected = style == value;
      return Semantics(
        selected: selected,
        child: GlacierPressable(
          key: ValueKey('bonsai-style-${value.id}'),
          onPressed: () => onChanged(value),
          semanticLabel: 'Style $label',
          builder: (context, state) => Container(
            constraints: const BoxConstraints(minWidth: 42, minHeight: 28),
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1)),
            decoration: BoxDecoration(
              color: selected
                  ? t.color('app-accent')
                  : state.hovered || state.pressed
                  ? t.color('app-paper')
                  : null,
              borderRadius: BorderRadius.circular(t.radius('full')),
            ),
            child: Text(
              label,
              style: pageText(
                t,
                t.fontSize('xs'),
                weight: selected ? 'semibold' : 'medium',
                color: selected ? t.color('app-on-accent') : t.color('app-ink-3'),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.color('app-paper-3'),
        borderRadius: BorderRadius.circular(t.radius('full')),
        border: Border.all(color: t.color('app-rule')),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          item(BonsaiStyle.ascii, 'ASCII'),
          item(BonsaiStyle.vector, 'Vector'),
          item(BonsaiStyle.threeD, '3D'),
        ],
      ),
    );
  }
}

class _CareLine extends StatelessWidget {
  const _CareLine(this.state, this.now, {this.compact = false});

  final BonsaiState state;
  final DateTime now;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final health = state.healthAt(now);
    final warning = health == BonsaiHealth.wilting || health == BonsaiHealth.dead;
    final care = state.careHint(now);
    final hint = Text(
      compact || state.isBionic ? care : '${state.stage.label} · $care',
      maxLines: compact ? (state.isBionic ? 2 : 1) : null,
      overflow: TextOverflow.ellipsis,
      style: pageText(t, t.fontSize('xs'), color: warning ? t.danger : t.color('app-ink-3')),
    );
    if (!state.isBionic) return hint;
    final ink = state.dead ? t.color('app-ink-3') : BonsaiPalette.of(t, health).conduit;
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: ink.withValues(alpha: .1),
            borderRadius: BorderRadius.circular(t.radius('full')),
          ),
          child: Text(
            state.stage.label,
            style: pageText(t, 10.5, weight: 'semibold', color: ink),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(child: hint),
      ],
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 6),
      decoration: BoxDecoration(
        color: t.color('app-paper-3'),
        borderRadius: BorderRadius.circular(t.radius('md')),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink')),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: pageText(t, 10.5, color: t.color('app-ink-3')),
          ),
        ],
      ),
    );
  }
}

class _MiniPill extends StatelessWidget {
  const _MiniPill({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.active = false,
  });

  final LucideIcon icon;
  final String label;
  final VoidCallback onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, state) => Container(
        padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1)),
        decoration: BoxDecoration(
          color: active
              ? t.color('app-accent').withValues(alpha: state.pressed ? 0.82 : state.hovered ? 0.92 : 1)
              : t.color(state.pressed || state.hovered ? 'app-paper-3' : 'app-paper'),
          borderRadius: BorderRadius.circular(t.radius('full')),
          border: active ? null : Border.all(color: t.color('app-rule')),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(
              icon,
              size: 13,
              color: active ? t.color('app-on-accent') : t.color('app-ink-2'),
              wash: false,
            ),
            SizedBox(width: t.space(1)),
            Text(
              label,
              style: pageText(
                t,
                t.fontSize('xs'),
                weight: 'semibold',
                color: active ? t.color('app-on-accent') : t.color('app-ink'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetButton extends StatelessWidget {
  const _SheetButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.danger = false,
    this.muted = false,
  });

  final LucideIcon icon;
  final String label;
  final VoidCallback onPressed;
  final bool primary;
  final bool danger;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final red = t.danger;
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, state) => Container(
        padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: danger
              ? red.withValues(alpha: state.pressed ? 0.85 : state.hovered ? 0.92 : 1)
              : primary
                  ? t.color('app-accent').withValues(alpha: state.pressed ? 0.85 : state.hovered ? 0.92 : 1)
                  : state.pressed || state.hovered
                      ? t.color('app-paper-3')
                      : null,
          borderRadius: BorderRadius.circular(t.radius('full')),
          border: primary || danger ? null : Border.all(color: t.color('app-rule')),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppIcon(
              icon,
              size: 15,
              color: danger
                  ? const Color(0xFFFFFFFF)
                  : primary
                      ? t.color('app-on-accent')
                      : muted
                          ? t.color('app-ink-3')
                          : t.color('app-ink'),
              wash: false,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: pageText(
                  t,
                  t.fontSize('sm'),
                  weight: 'semibold',
                  color: danger
                      ? const Color(0xFFFFFFFF)
                      : primary
                          ? t.color('app-on-accent')
                          : muted
                              ? t.color('app-ink-3')
                              : t.color('app-ink'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
