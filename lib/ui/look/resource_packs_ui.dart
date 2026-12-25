import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../common/boned.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../appearance/custom_theme.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../packs/resource_pack.dart';
import '../common/common.dart';

/// Settings › Appearance lists the current family's built-in textures.
/// Runestone was the only look with downloadable textures. Saved choices for
/// that retired look are restored to Uplink by Look.settle before this opens.
PaneSection texturesSection(BuildContext context, AppState app) {
  final t = context.tokens;
  final look = app.look, family = look.family;
  Widget? tick(bool on) => on ? AppIcon(Lucide.check, size: 18, color: t.color('app-ink')) : null;

  return PaneSection(
    title: 'Textures',
    footer: family.packs.isNotEmpty
        ? Text('What {look} is drawn with. Each pack brings its own colours, and is light or dark by itself.'.tf({'look': family.label}))
        : Text('Nobody has made a pack for {look} yet.'.tf({'look': family.label})),
    children: [
      SettingRow(
        key: const ValueKey('pack-none'),
        icon: AppIcon(family.icon, size: 18),
        label: family.label,
        hint: const Tr('The look as it comes, with no pack'),
        value: tick(look == family),
        onPress: () {
          if (look != family) CustomTheme.chooseLook(app, family);
        },
      ),
      for (final pack in family.packs)
        SettingRow(
          key: ValueKey('pack-${pack.name}'),
          icon: AppIcon(pack.icon, size: 18),
          label: pack.label,
          hint: Text(pack.description.t),
          value: tick(look == pack),
          onPress: () => CustomTheme.chooseLook(app, pack),
        ),
    ],
  );
}

/// The hub's packs, to fetch one from: each with who made it, a field to find one by name, and Get.
class ResourcePackHubScreen extends StatefulWidget {
  const ResourcePackHubScreen({super.key, required this.app, this.packs});
  final AppState app;

  /// The packs asked, [ResourcePacks.instance] where null.
  final ResourcePacks? packs;

  @override
  State<ResourcePackHubScreen> createState() => _ResourcePackHubScreenState();
}

class _ResourcePackHubScreenState extends State<ResourcePackHubScreen> {
  List<PackEntry>? _list;
  String? _problem;
  String _find = '';

  /// The pack being fetched, by its id.
  String? _getting;

  ResourcePacks get _packs => widget.packs ?? ResourcePacks.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _problem = null);
    try {
      final list = await _packs.hub();
      if (mounted) setState(() => _list = list);
    } catch (_) {
      if (mounted) setState(() => _problem = 'The list of packs couldn\'t be fetched. Check the connection and try again.'.t);
    }
  }

  Future<void> _get(PackEntry e) async {
    if (_getting != null) return;
    setState(() => _getting = e.id);
    try {
      await _packs.install(widget.app, e);
      // Finishing a download must not dismiss a page or dialog opened in the meantime.
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      toast(context, '${ResourcePacks.nameOf(e)}: ${'in use'.t}');
      Navigator.of(context).maybePop();
    } catch (_) {
      if (mounted) toast(context, '${ResourcePacks.nameOf(e)}: ${'couldn\'t be fetched'.t}', tone: GlacierToastTone.danger);
    } finally {
      if (mounted) setState(() => _getting = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final find = _find.trim().toLowerCase();
    final shown = [
      for (final e in _list ?? const <PackEntry>[])
        if (find.isEmpty || e.name.toLowerCase().contains(find) || e.author.toLowerCase().contains(find) || e.tags.any((tag) => tag.toLowerCase().contains(find))) e,
    ];
    final have = {for (final e in _packs.installed()) e.id: e.commit};
    return GhostPage(
      title: 'Resource packs',
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: ListView(
          padding: EdgeInsets.fromLTRB(t.space(4), t.space(2), t.space(4), t.space(8)),
          children: [
            PaneSection(
              description: const Tr('Each pack is its artist\'s own work, made for the game Runestone is modelled on and kept in the packs\' hub on GitHub. Get fetches one to this device; nothing of it is sent anywhere.'),
              children: [
                SettingRowBox(
                  child: GlacierInput(
                    key: const ValueKey('pack-find'),
                    placeholder: 'Find a pack',
                    ariaLabel: 'Find a pack',
                    onChange: (v) => setState(() => _find = v),
                  ),
                ),
              ],
            ),
            SizedBox(height: t.space(5)),
            if (_problem != null)
              PaneSection(children: [
                SettingRow(icon: AppIcon(Lucide.wifiOff, size: 18), label: 'Not fetched', hint: Text(_problem!), value: Text('Try again'.t), onPress: _load),
              ])
            else if (_list == null)
              PaneSection(title: 'Packs', children: BonedRow.many(8, icon: const AppIcon(Lucide.image, size: 18), label: 18, hint: 16, value: 3, press: true, said: 'Fetching the list'))
            else
              PaneSection(
                title: 'Packs',
                children: [
                  for (final e in shown)
                    SettingRow(
                      key: ValueKey('hub-${e.id}'),
                      icon: AppIcon(Lucide.image, size: 18),
                      label: ResourcePacks.nameOf(e),
                      hint: Text(e.author.isEmpty ? 'A resource pack'.t : '${'By'.t} ${e.author}'),
                      value: Text(_getting == e.id ? 'Fetching'.t : (have[e.id] == null ? 'Get'.t : (have[e.id] == e.commit ? 'Use'.t : 'Update'.t))),
                      disabled: _getting != null && _getting != e.id,
                      onPress: () => _get(e),
                    ),
                  if (shown.isEmpty) SettingRow(icon: AppIcon(Lucide.search, size: 18), label: 'No pack by that name'),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
