/// Settings › Plugins: what was the Marketplace's ring from 2026-11-20 is a section of Settings again, its page the
/// Marketplace's list of sections
/// (lib/ui/market/marketplace_screen.dart), each plugin's settings on its page in Discover. Its search page lists the
/// kit's cards and rows ([pluginsPane]), every plugin with its switch, so Settings' search finds a plugin by name, and a
/// hit opens Discover at it (lib/ui/settings/settings.dart, AppShellState.settings). Each plugin that is on and has something to
/// set has a page of its own in Settings too ([pluginPages]; GMFB-174), the same cards as its page in Discover.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import '../platform_info.dart';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../app_state.dart';
import '../art/app_icon.dart';
import 'package:uplink_plugin_sdk/plugin_icon.dart';
import '../kit/settings_kit.dart';
import '../sms.dart';
import '../market/market_state.dart';
import '../ui/inbox/inbox_ui.dart' show inboxMark, networkPluginCard, networkSummary;
import '../ui/market/marketplace_screen.dart' show MarketplaceScreen;
import '../ui/settings/settings.dart';
import '../ui/plugins_page/plugin_art.dart' show pluginPicture;
import '../ui/plugins_page/plugins_page.dart';
import '../ui/plugins_page/plugin_sync_row.dart';
import 'catalog.dart';
import 'networks.dart';
import 'plugin.dart';
import 'registry.dart';
import '../l10n/words.dart';

/// The plugins' sections of Settings: Plugins itself, there once the app has a plugin to switch, and after it a
/// section for each plugin with a page of its own ([pluginPages]), in a group of their own at the list's foot
/// (SettingsSources.around).
List<SettingsSection> pluginsSettings() => PluginRegistry.instance.isEmpty ? const [] : [pluginsSection(), ...pluginPages()];

List<GhostPlugin> _switches(PluginRegistry registry) {
  final all = registry.plugins;
  final rows = core.pluginSettingsSwitches([for (final p in all) (area: p.home.area, circleOnly: p.circleOnly)]);
  return [for (final i in rows) all[i]];
}

/// Settings › Plugins, for the app's own plugins or, in a test, for [registry]'s: a row at the head of Settings' list
/// (SettingsSources.around) and in the Settings ring's menu, the Marketplace's ring and list as they were, renamed.
/// Its [screen] is that list
/// (Discover, Added, Updates, Make your own, the review queue), each row's page over it; Discover is its first
/// section, with the plugin's own settings on its page. Its [page] is never drawn: it is what Settings' search reads
/// (every plugin's switch row by name, and the cards of those that are on, packs included), and a hit there opens
/// Discover at that plugin. Its line says how many updates wait, as the ring's number did, then which are on.
SettingsSection pluginsSection([PluginRegistry? registry]) => SettingsSection(
      id: 'plugins',
      label: 'Plugins',
      icon: const AppIcon(pluginIcon, size: 18),
      hue: 'rose',
      group: 'plugins',
      summary: (m) {
        final r = registry ?? PluginRegistry.instance;
        final store = AppStore(m.app);
        final switches = _switches(r);
        final on = [for (final i in core.windowIndexes([for (final p in switches) r.isOn(p, store)])) switches[i].name];
        final updates = MarketState.instance.updates.length;
        // Its own words, translated whole (review, 2026-12-04: they stayed English beside a translated "None on").
        return [if (updates > 0) updates == 1 ? '1 update waiting'.t : '{n} updates waiting'.tf({'n': updates}), if (on.isEmpty) 'None on' else ...on].join(' · ');
      },
      screen: (context, m) => const MarketplaceScreen(),
      page: (context, m) => pluginsPane(context, m.app, registry ?? PluginRegistry.instance),
    );

/// The Plugins page for the app's own plugins or [registry]'s, each one's settings on its page once it is added: the
/// cards its own section in Settings has ([pluginPages]). The tests' shelves: the app's are [marketPluginsScreen].
Widget pluginsScreen([PluginRegistry? registry, String? open]) {
  final r = registry ?? PluginRegistry.instance;
  return PluginsPage(registry: r, open: open, settingsOf: (context, p) => _ownOf(context, p, r), summaryOf: (context, p) => _summaryOf(context, p, r));
}

/// Plugins' shelves (Discover, Added, In development): the app's plugins with those from other developers, the
/// checked listings among them, so a plugin's own settings still show on its page once it is added. [shelf] is the chip
/// chosen at first; [head] false is that shelf alone, with no band, search or chips; [lead] stands above it.
Widget marketPluginsScreen({String title = 'Discover', String? shelf, String? open, bool openListing = false, bool head = true, Widget? lead, String? search, ValueChanged<String>? onCatalogSearch}) => PluginsPage(
      registry: PluginRegistry.instance,
      title: title,
      shelf: shelf,
      open: open,
      openListing: openListing,
      head: head,
      lead: lead,
      search: search,
      onCatalogSearch: onCatalogSearch,
      market: MarketState.instance,
      settingsOf: (context, p) => _ownOf(context, p, PluginRegistry.instance),
      summaryOf: (context, p) => _summaryOf(context, p, PluginRegistry.instance),
    );

/// [plugin]'s own settings as the kit's cards, as its page in Plugins and its page in Settings ([pluginPages]) both draw
/// them once it is on: a dev pack's own screen too.
/// [app] where the page is read with no app round it (Settings' search).
List<Widget> pluginOwnSettings(BuildContext context, GhostPlugin plugin, [PluginRegistry? registry, AppState? app]) => _ownOf(context, plugin, registry ?? PluginRegistry.instance, app);

List<Widget> _ownOf(BuildContext context, GhostPlugin p, PluginRegistry r, [AppState? app]) {
  final n = p is NetworkPlugin ? p.connection : null;
  return [if (n != null) networkPluginCard(context, n), ..._own(context, p, r, AppStore(app ?? AppState.of(context)), title: null)];
}

String? _summaryOf(BuildContext context, GhostPlugin p, PluginRegistry r) => p.settingsPage?.summary?.call(r.prefsOf(p, AppStore(AppState.of(context))));

/// The group of Settings' list the plugins' own pages are in, at its foot under its own heading (GMFB-174).
const pluginPagesGroup = 'plugin-pages';

core.PluginPage _facts(GhostPlugin p, PluginRegistry r, [AppState? app]) => (
  id: p.id, area: p.home.area, circleOnly: p.circleOnly,
  networkSoon: p is NetworkPlugin ? (p.connection?.soon ?? true) : null, settings: r.hasSettings(p),
  on: app != null && r.isOn(p, AppStore(app)), devMode: app?.flag('dev_mode', fallback: false) ?? false,
  callsHere: app != null && Sms.callsHere,
);

// A network can connect and a switch can move without a registry edit.
// Compare the complete rule input on every use. A replacement plugin gets
// a fresh entry and no cached page, callback or account is kept.
final _rules = Expando<({core.PluginPage facts, core.PluginPageRule rule})>();

core.PluginPageRule _page(GhostPlugin p, PluginRegistry r, [AppState? app]) {
  final facts = _facts(p, r, app);
  final previous = _rules[p];
  if (previous != null && previous.facts == facts) return previous.rule;
  final rule = core.pluginPageRule(facts);
  _rules[p] = (facts: facts, rule: rule);
  return rule;
}

final _areas = <core.PluginArea, String>{};
String _group(core.PluginArea area) => _areas[area] ??= core.registryPreferences(area) ? 'preferences' : pluginPagesGroup;

// Grouping is a property of the registered plugins, independent of the
// open page. Keep only the last indexes and groups. Always use the live
// plugins for their labels, switches, callbacks and account details.
({List<core.PluginPage> facts, List<(int, String)> groups})? _lastGroups;

List<(int, String)> _groups(List<core.PluginPage> facts) {
  final last = _lastGroups;
  if (last != null && listEquals(last.facts, facts)) return last.groups;
  final pages = core.registryPages(facts.map(core.pluginPageRule).toList());
  final groups = [for (final i in pages.listed) (i, _group(facts[i].area))];
  _lastGroups = (facts: facts, groups: groups);
  return groups;
}

bool hasPluginPage(GhostPlugin p, PluginRegistry r) => _page(p, r).listed;

/// A page of Settings for each plugin that is on and has something to set, a row each under Plugins at the foot of
/// Settings' list, by name (Matt, 2026-12-12, GMFB-174: "There should be a section in the settings for plugins in the
/// sidebar. Plugins should be able to have their own pages in settings, you shouldn't have to go through the plugins page
/// to get to the settings for a plugin like discord any more"). The app's own, the networks and the packs from other
/// developers alike. The page is the plugin's switch at the top, then the cards its page in Plugins has
/// ([pluginOwnSettings]). Switched off, its row and its page go ([SettingsSection.when]), and a link to it opens the
/// plugin in Discover, where
/// it is added (AppShellState.settings).
List<SettingsSection> pluginPages([PluginRegistry? registry]) {
  final r = registry ?? PluginRegistry.instance;
  final plugins = r.plugins;
  final groups = _groups([for (final p in plugins) _facts(p, r)]);
  return [for (final (index, group) in groups) _section(plugins[index], r, group)];
}

/// A link from another page (Sounds → Quiet hours) needs just its own
/// plugin's current visibility, summary and destination.
SettingsSection? pluginSettingsPage(String id, SettingsModel model) {
  final registry = PluginRegistry.instance;
  final plugin = registry.plugins.where((p) => p.id == id).firstOrNull;
  if (plugin == null || !_page(plugin, registry, model.app).listed) return null;
  final section = _section(plugin, registry, _group(plugin.home.area));
  return settingsHere(section, model) ? section : null;
}

SettingsSection _section(GhostPlugin p, PluginRegistry r, String group) => SettingsSection(
      id: 'plugin-${p.id}',
      label: p.settingsPage?.label ?? p.name,
      icon: _icon(p),
      hue: p.hue,
      group: group,
      when: (m) => _page(p, r, m.app).shown,
      summary: (m) {
        if (!r.isOn(p, AppStore(m.app))) return 'Off';
        final n = p is NetworkPlugin ? p.connection : null;
        return n != null ? networkSummary(n) : p.settingsPage?.summary?.call(r.prefsOf(p, AppStore(m.app))) ?? p.tagline;
      },
      page: (context, m) {
        final on = r.isOn(p, AppStore(m.app));
        return [
          PaneSection(
            description: p.settingsPage?.intro == null ? null : Text(p.settingsPage!.intro!),
            children: [
              SettingRow(
                key: ValueKey('plugin-page-switch-${p.id}'),
                icon: _icon(p),
                label: p.name,
                hint: p.scopeHint != null ? Text(p.scopeHint!) : on ? null : Text('Off. ${p.description}'),
                control: GlacierSwitch(checked: on, onCheckedChange: (yes) => switchPlugin(context, r, p, yes), ariaLabel: p.name),
              ),
            ],
          ),
          if (on) ...pluginOwnSettings(context, p, r, m.app),
        ];
      },
    );

/// [p]'s icon for its row: a network's own mark, as Settings › Connections draws it, a pack's own picture, or its icon.
Widget _icon(GhostPlugin p) {
  final n = p is NetworkPlugin ? p.connection : null;
  if (n != null) return inboxMark(n);
  final icon = AppIcon(p.icon, size: 18);
  return p.iconPng == null ? icon : SizedBox.square(dimension: 18, child: ClipRRect(borderRadius: BorderRadius.circular(4), child: pluginPicture(p, 18, symbol: icon)));
}

/// Every plugin in one card with its switch, then a card of its own settings for each that is on and has no page of
/// its own: Plugins' search page (Settings' search reads it), drawn only where a test draws it.
List<Widget> pluginsPane(BuildContext context, AppState app, PluginRegistry registry) {
  final store = AppStore(app);
  final plugins = registry.plugins;
  final pages = core.registryPages([for (final p in plugins) _page(p, registry, app)]);
  return [
    PaneSection(
      title: 'Plugins',
      description: Text('Extra things the app can do with your messages. Each one works on this ${Sms.remote ? (PlatformInfo.isIOS ? 'iPhone' : 'computer') : 'phone'} alone, and does nothing while it is off.'),
      footer: pages.listed.isNotEmpty ? const Tr('Each plugin\'s settings are on its page in Plugins.') : null,
      children: [
        for (final p in _switches(registry))
          SettingRow(
            icon: AppIcon(p.icon, size: 18),
            label: p.name,
            hint: Text(p.description),
            control: GlacierSwitch(checked: registry.isOn(p, store), onCheckedChange: (on) => switchPlugin(context, registry, p, on), ariaLabel: p.name),
          ),
      ],
    ),
    // A card here for each plugin that is on and has no page of its own.
    for (final i in pages.inline) ..._own(context, plugins[i], registry, store, title: plugins[i].name),
    // Which are on, synced across the Uplink account's devices (GMFB-9): the app's own plugins', not a test's registry.
    if (identical(registry, PluginRegistry.instance)) pluginSyncSection(context, app),
  ];
}

/// A plugin's own settings as cards: the rows it describes in words ([GhostPlugin.settings]), a new card at each of
/// its headings, then what it puts in the settings slot. No card where it has neither.
List<Widget> _own(BuildContext context, GhostPlugin plugin, PluginRegistry registry, PluginStore store, {required String? title}) {
  final prefs = registry.prefsOf(plugin, store);
  final cards = <PaneSection>[];
  var heading = title;
  Widget? intro;
  var rows = <Widget>[];
  void close() {
    if (rows.isNotEmpty) cards.add(PaneSection(title: heading, description: intro, children: rows));
    rows = <Widget>[];
  }

  for (final s in registry.settingsOf(plugin)) {
    if (s.heading) {
      close();
      heading = s.label.t;
      intro = s.hint == null ? null : Text(s.hint!.t);
      continue;
    }
    final levels = core.registryLevels(id: plugin.id, key: s.key, choices: s.options.length);
    if (levels && SettingsPaneScope.maybeOf(context) != null && !settingsSought(context, s.options.map((o) => o.label.t))) {
      rows.add(_Strictness(s, prefs));
    } else {
      // Search indexes each option and can still open the original row directly.
      rows.addAll(_row(s, prefs));
    }
  }
  rows.addAll(registry.widgets(Slots.settings, context, const SettingsPlace(), store, only: plugin));
  close();
  return cards;
}

core.RegistryOption _selection(PluginSetting setting, PluginPrefs prefs) => core.registryOption(
  choices: [for (final option in setting.options) option.value],
  saved: prefs.get(setting.key!), fallback: setting.choice,
);

/// Give short level names one track. Keep the labelled rows where a translation
/// or a larger font needs more room than an equal share of the track.
class _Strictness extends StatelessWidget implements PaneRow {
  const _Strictness(this.setting, this.prefs);
  final PluginSetting setting;
  final PluginPrefs prefs;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final options = setting.options;
    final picked = _selection(setting, prefs).selected;
    final selected = picked == null ? null : options[picked];
    final style = t.textAt(t.fontSize('sm'), weight: 'semibold');
    return LayoutBuilder(builder: (context, box) {
      final width = (box.maxWidth - 12) / options.length - 16;
      bool fits(String label) {
        final text = TextPainter(
          text: TextSpan(text: label, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final fits = text.width <= width;
        text.dispose();
        return fits;
      }
      if (selected == null || !options.every((o) => fits(o.label.t))) {
        return Column(children: _row(setting, prefs));
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        GlacierSegmentedControl(
          key: const ValueKey('plugin-strictness'),
          ariaLabel: setting.label.t,
          size: t.attrs['platform'] == 'desktop' ? GlacierSegmentedSize.sm : GlacierSegmentedSize.md,
          fullWidth: true,
          value: selected.value,
          onValueChange: (value) => prefs.set(setting.key!, value),
          options: [for (final o in options) GlacierSegmentedOption(value: o.value, label: Tr(o.label))],
        ),
        if (selected.hint != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(selected.hint!.t, style: t.textAt(t.fontSize('sm'), color: t.color('app-ink-2'))),
          ),
      ]);
    });
  }
}

/// The row, or rows, one setting is drawn as.
List<Widget> _row(PluginSetting s, PluginPrefs prefs) {
  final icon = s.icon == null ? null : AppIcon(s.icon!, size: 18);
  if (s.options.isNotEmpty) {
    final chosen = _selection(s, prefs);
    return [
      if (s.hint != null || icon != null) SettingRow(icon: icon, label: s.label, hint: s.hint == null ? null : Text(s.hint!.t)),
      for (final (i, o) in s.options.indexed)
        SettingRow(
          label: o.label,
          hint: o.hint == null ? null : Text(o.hint!.t),
          control: Pick(checked: chosen.checked[i], label: '${s.label}: ${o.label}', onPress: () => prefs.set(s.key!, o.value)),
        ),
    ];
  }
  if (s.words) {
    return [
      SettingRow(
        icon: icon,
        label: s.label,
        hint: s.hint == null ? null : Text(s.hint!.t),
        layout: SettingRowLayout.stacked,
        control: _WordsField(key: ValueKey('words-${s.key}'), prefs: prefs, keyName: s.key!, label: s.label, placeholder: s.placeholder),
      ),
    ];
  }
  return [
    SettingRow(
      icon: icon,
      label: s.label,
      hint: s.hint == null ? null : Text(s.hint!.t),
      control: s.key == null ? null : GlacierSwitch(checked: prefs.flag(s.key!, fallback: s.fallback), onCheckedChange: (on) => prefs.setFlag(s.key!, on), ariaLabel: s.label),
    ),
  ];
}

/// Words typed with commas between them, kept a line each when the field is left or Enter is pressed.
class _WordsField extends StatefulWidget {
  const _WordsField({super.key, required this.prefs, required this.keyName, required this.label, this.placeholder});
  final PluginPrefs prefs;
  final String keyName;
  final String label;
  final String? placeholder;

  @override
  State<_WordsField> createState() => _WordsFieldState();
}

class _WordsFieldState extends State<_WordsField> {
  late final _text = TextEditingController(text: core.pluginWordDisplay(widget.prefs.get(widget.keyName)));

  @override
  void dispose() {
    _save();
    _text.dispose();
    super.dispose();
  }

  /// Kept a line each, as [wordsOf] reads them; written only where they changed, and once more as the field goes.
  void _save() {
    final kept = core.pluginWordEdit(_text.text, widget.prefs.get(widget.keyName));
    if (kept != null) widget.prefs.set(widget.keyName, kept);
  }

  @override
  Widget build(BuildContext context) => GlacierInput(
        controller: _text,
        placeholder: (widget.placeholder ?? 'Words, with commas between them').t,
        ariaLabel: widget.label,
        autoCorrect: false,
        autoCapitalize: TextCapitalization.none,
        size: GlacierFieldSize.md,
        onSubmitted: (_) => _save(),
        onBlur: _save,
      );
}
