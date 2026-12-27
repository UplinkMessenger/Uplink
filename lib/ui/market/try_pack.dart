/// Trying a pack without real texts: a text and who it's from, run through the pack as the app would run it, and what
/// came of it (its tags, the tab it went to, its row, the buttons offered where, what it would do as the text came, and
/// any built-in that would take the text first); and the sample texts every pack is tried on, a line each. On a dev
/// pack's own page, the submission form and the reviewer's page, so changing, reloading and trying happen in one place.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../plugins/pack/pack.dart';
import '../../plugins/pack/portable_ui.dart';
import '../common/common.dart' show push;
import '../chat/composer_box.dart' show ComposerField;
import '../chat/composer_effects.dart';
import '../workspace/workspace_tools.dart' show WorkspaceFormPage;
import '../../plugins/registry.dart' show PluginStore;
import '../../l10n/words.dart';
import 'market_forms.dart' show marketTabs;

/// Where a pack's button is offered, in words.
String _slotWords(String slot) => switch (slot) {
      'row' => 'On its row',
      'list.conversation.menu' => 'In a conversation\'s menu in the list',
      'conversation.header' => 'In a conversation\'s header',
      'conversation.message.menu' => 'In a message\'s menu',
      _ => slot,
    };

/// What one trial came to, as lines: what it tagged, where the text went, its row, its buttons, what it would do as
/// the text came, and what in this app would take it first.
List<String> trialLines(PluginPack pack, PackTrial r) {
  if (pack.mcp != null || pack.spaces.isNotEmpty || pack.core != null || pack.effects != null) return packAdds(pack);
  if (pack.tool?.usesCall == true) return const ['Call preview uses sample data. No sound is shared.'];
  if (pack.tool != null) return const ['This tool only uses its own fields.'];
  if (pack.form != null) return const ['This form only uses the fields you enter.'];
  final extra = marketTabs(pack, r.section).extra;
  if (!r.seen) return const ['It doesn\'t see this text: it reads texts from numbers not in your contacts, one to one, and nothing else.'];
  String label(String key) => pack.rules.sections.where((s) => s.key == key).firstOrNull?.label ?? key;
  return [
    r.tags.isEmpty ? 'No tags' : 'Tags: ${[for (final e in r.tags.entries) e.value == null ? e.key : '${e.key}=${e.value}'].join(', ')}',
    r.section == null ? 'It stays in Messages' : extra ? 'Also shown in ${label(r.section!)} when visible' : 'It goes to ${label(r.section!)}',
    if (r.card != null) 'Message card · ${r.card}',
    if (r.row != null && (r.row!.value != null || r.row!.caption != null)) 'Its row: ${[?r.row!.value, ?r.row!.caption].join(' · ')}',
    for (final e in r.actions.entries)
      if (e.value.isNotEmpty) '${_slotWords(e.key)}: ${e.value.join(', ')}',
    if (r.incoming.isNotEmpty) 'As it comes: ${[for (final i in r.incoming) i == 'markread' ? 'mark it read' : 'take its notification away'].join(' and ')}',
    if (r.shadowedBy != null) 'In this app, ${r.shadowedBy} takes this text first',
    'Took ${(r.took.inMicroseconds / 1000).toStringAsFixed(1)} ms',
  ];
}

/// "Try it" and "Try the samples" for [pack]. Its keys are [keyPrefix], then a name (try-text, try-from, try-on, try,
/// try-result, samples), then [keySuffix]: a dev pack's page passes `dev-plugin-` and `-<packId>`. Given the person's
/// [store], a built-in that would take a text first is named.
class TryPackSection extends StatefulWidget {
  const TryPackSection(this.pack, {super.key, required this.keyPrefix, this.keySuffix = '', this.store});

  final PluginPack pack;
  final String keyPrefix;
  final String keySuffix;
  final PluginStore? store;

  @override
  State<TryPackSection> createState() => _TryPackSectionState();
}

class _TryPackSectionState extends State<TryPackSection> {
  final _text = TextEditingController();
  final _previewFocus = FocusNode();
  final _from = TextEditingController(text: '72975');
  bool _on = false;
  List<String>? _result;
  List<(PackSample, String)>? _samples;

  Key _k(String name) => ValueKey('${widget.keyPrefix}$name${widget.keySuffix}');

  @override
  void dispose() {
    _previewFocus.dispose();
    _text.dispose();
    _from.dispose();
    super.dispose();
  }

  /// Runs the typed text through the pack; with no sender typed it is from the short code 72975.
  void _try() {
    final trial = core.panelTrial(_text.text, _from.text);
    if (trial == null) return;
    final text = trial.text, from = trial.sender;
    setState(() {
      try {
        _result = trialLines(widget.pack, tryPack(widget.pack, text: text, from: from, switchesOn: _on, store: widget.store));
      } catch (e) {
        _result = ['It couldn\'t be tried: $e'];
      }
    });
  }

  /// Runs every sample text through the pack, and keeps a line for each saying what came of it.
  void _trySamples() {
    setState(() {
      _samples = [
        for (final s in packSamples)
          (
            s,
            () {
              try {
                final r = tryPack(widget.pack, text: s.text, from: s.from, switchesOn: _on, store: widget.store);
                if (!r.seen) return 'not seen';
                final label = r.section == null ? null : widget.pack.rules.sections.where((x) => x.key == r.section).firstOrNull?.label;
                final tags = [for (final e in r.tags.entries) e.value == null ? e.key : '${e.key}=${e.value}'];
                if (label == null && tags.isEmpty) return 'nothing';
                return [?label, ...tags].join(' · ');
              } catch (e) {
                return 'couldn\'t be tried';
              }
            }(),
          ),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pack.spaces.isNotEmpty) {
      return PaneSection(title: 'Local spaces', children: [
        Text('Open this plugin from a Slack or Discord workspace. Includes ${widget.pack.spaces.join(', ')}.'),
      ]);
    }
    if (widget.pack.mcp != null) {
      return PaneSection(title: 'MCP images', children: [
        SettingRow(icon: AppIcon(Lucide.image, size: 18), label: widget.pack.name, hint: const Text('Preview only. Sign-in and generation require an approved installation and a supported provider.')),
      ]);
    }
    if (widget.pack.core != null) {
      return PaneSection(title: 'Core feature', children: [
        SettingRow(icon: AppIcon(Lucide.lock, size: 18), label: widget.pack.name, hint: Text('Only available after approval and installation. No access to real items in previews.')),
      ]);
    }
    if (widget.pack.effects != null) {
      return PaneSection(title: 'Try typing effects', children: [
        ClipRect(child: ComposerEffects.preview(
          pack: widget.pack,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ComposerField(controller: _text, focusNode: _previewFocus, hint: 'Type a sample message', onSubmitted: () {}),
          ),
        )),
      ]);
    }
    if (widget.pack.tool != null) {
      return PaneSection(title: 'Try the tool', children: [
        SettingRow(icon: const AppIcon(Lucide.play, size: 18), label: widget.pack.name,
            onPress: () => push<void>(context, (_) => PortableToolPage(pack: widget.pack))),
      ]);
    }
    if (widget.pack.form != null) {
      return PaneSection(title: 'Try the form', children: [
        for (final target in ['Slack · Example team · #testing', 'Discord · Example server · #forum · Test thread'])
          SettingRow(icon: const AppIcon(Lucide.play, size: 18), label: target, onPress: () =>
            push<void>(context, (_) => WorkspaceFormPage(pack: widget.pack, destination: target))),
      ]);
    }
    final t = context.tokens;
    final quiet = pageText(t, t.fontSize('sm'), height: 1.4, color: t.color('app-ink-2'));
    final mono = TextStyle(fontFamily: 'JetBrains Mono Variable', fontSize: t.fontSize('xs'), height: 1.45, color: t.color('app-ink-2'));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PaneSection(
        title: 'Try it',
        description: const Tr('A text as if a number not in your contacts sent it, run through the plugin as the app would run it.'),
        children: [
          SettingRowBox(child: GlacierInput(key: _k('try-text'), controller: _text, placeholder: 'A text to try it on'.t, ariaLabel: 'A text to try it on', size: GlacierFieldSize.md, onSubmitted: (_) => _try())),
          SettingRow(icon: const AppIcon(Lucide.phone, size: 18), label: 'From', control: SizedBox(width: t.lenOf('8rem'), child: GlacierInput(key: _k('try-from'), controller: _from, ariaLabel: 'From', size: GlacierFieldSize.sm))),
          SettingRow(
            icon: const AppIcon(Lucide.slidersHorizontal, size: 18),
            label: 'Every switch on',
            hint: const Tr('Its settings\' switches all on, as if you had turned them on.'),
            control: GlacierSwitch(key: _k('try-on'), checked: _on, onCheckedChange: (on) => setState(() => _on = on), ariaLabel: 'Every switch on'),
          ),
          SettingRow(key: _k('try'), icon: const AppIcon(Lucide.play, size: 18), label: 'Try it', onPress: _try),
          if (_result != null)
            SettingRowBox(
              key: _k('try-result'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final line in _result!) Padding(padding: EdgeInsets.only(bottom: t.space(1)), child: Text(line, style: quiet))]),
            ),
        ],
      ),
      SizedBox(height: t.space(4)),
      PaneSection(
        title: 'Try the samples',
        description: const Tr('Bills, receipts and parcels, and texts no plugin like these should touch: a sign-in code, a friend\'s question, an appointment, a prize scam, a political text.'),
        children: [
          SettingRow(icon: const AppIcon(Lucide.listChecks, size: 18), label: _samples == null ? 'Try the samples' : 'Try them again', onPress: _trySamples),
          if (_samples != null)
            SettingRowBox(
              key: _k('samples'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final (s, said) in _samples!) Padding(padding: EdgeInsets.only(bottom: t.space(1)), child: Text('${s.id} · $said · ${s.text}', maxLines: 2, overflow: TextOverflow.ellipsis, style: mono)),
              ]),
            ),
        ],
      ),
    ]);
  }
}
