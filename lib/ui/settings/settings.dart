/// Shared settings navigation, page presentation and search.
library;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../motion/motion.dart';
import '../common/boned.dart';
import '../people/profile_card.dart' show ProfileFace;
import '../look/interaction_motion.dart';
import '../../art/app_icon.dart';
import 'package:uplink_plugin_sdk/plugin_icon.dart';
import '../../dev/test_status.dart' show TestStatusStore;
import '../../wallet/wallet.dart' show Wallet;
import '../../analytics/analytics.dart';
import '../../me/me.dart';
import '../../app_state.dart';
import '../../appearance/backgrounds.dart' show lookCorner;
import '../../kit/fold.dart';
import '../../l10n/words.dart';
import '../../kit/settings_kit.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/graphite.dart';
import '../../market/market_state.dart' show MarketState;
import '../../plugins/settings.dart' show pluginPagesGroup;
import '../common/common.dart' hide clock;
import '../shell/nav_bar.dart';
import '../shell/nav_style.dart';
import 'settings_model.dart';
import 'settings_panes.dart';
import '../shell/shell.dart';

export 'settings_model.dart' hide appVersion, oldModelsKept;

/// Where [s] is opened, with [seek]: a part drawn on another section's page ([SettingsSection.inside]) opens that page
/// at the setting, or at the part's heading; anything else, itself. [sections]: Settings' own, where they are at hand.
(SettingsSection, String?) settingsOpenedAt(SettingsSection s, SettingsModel model, String? seek, {List<SettingsSection>? sections}) {
  final inside = s.inside;
  if (inside == null || s.apart || s.screen != null) return (s, seek);
  final parent = (sections ?? settingsSections).where((p) => p.id == inside && settingsHere(p, model)).firstOrNull;
  if (parent == null) return (s, seek);
  // Alone on its page there is no heading: the page itself is the part.
  final first = s.id == 'me' || s.id == 'appearance' || s.id == 'messages' || s.id == 'notifications' ||
      s.id == 'security-switches' || s.id == 'routes-switches' || s.english == parent.english;
  return (parent, seek ?? (first ? null : s.id == 'privacy' ? 'Blocked'.t : s.label));
}

/// Settings' home: a search field over the list of sections. While words are typed the list gives way to what they
/// find: sections and settings, each with where it is, opening there.
///
/// In the app's frame (lib/ui/shell/shell.dart) it stands in the list's place, and a section's page opens in the pane:
/// over it on a phone, beside it in a window with room, where the first section is open from the start and the
/// row of the one open is marked. That is Ghost.md's Settings in a window.
/// With no frame round it (a test of the one screen) a section's page opens over it.
class SettingsScreen extends StatefulWidget implements UsagePage {
  const SettingsScreen({super.key});

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'settings';

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with WidgetsBindingObserver {
  SettingsModel? _model;
  String _query = '';

  /// What this page is drawn again for; and what it is only while words are typed ([SettingsModel.compared]), since the
  /// search reads the cards that draw themselves again too.
  Listenable? _watched, _compared;

  /// What the search has read of the sections and their pages, kept from one letter typed to the next, and the ids of
  /// those sections. Read again once something it was read from has changed ([_stale]).
  SettingsIndex? _index;
  List<String> _indexed = const [];

  void _stale() => _index = null;

  void _reread() {
    if (mounted && _query.trim().isNotEmpty) setState(_stale);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final model = _model ??= SettingsModel.take(AppState.of(context));
    _watched?.removeListener(_stale);
    // The wallet and the test results too: their lines here stand in bones until each has been read. And the language,
    // which the search's words are in.
    _watched = Listenable.merge([model, ?AppShell.maybeOf(context)?.settingsSection, Wallet.instance, TestStatusStore.instance, Words.instance])..addListener(_stale);
    _compared?.removeListener(_reread);
    _compared = Listenable.merge(SettingsModel.compared)..addListener(_reread);
    _stale();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watched?.removeListener(_stale);
    _compared?.removeListener(_reread);
    _model?.give();
    super.dispose();
  }

  /// What the words typed find among [sections].
  List<SettingsHit> _find(String query, SettingsModel model, List<SettingsSection> sections) {
    final ids = [for (final s in sections) s.id];
    if (!listEquals(ids, _indexed)) _stale();
    _indexed = ids;
    // With this page's own context: a change in what the pages read of the app round them makes the index stale too.
    return (_index ??= settingsIndex(context, model, sections)).search(query);
  }

  /// Back from one of Android's own pages (a permission, the default SMS app): what it allowed is asked again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _model?.refresh(quietly: true);
  }

  /// Opens a section: in the frame's pane where there is a frame, over this page where there is none. A hit on Plugins'
  /// own search page (every plugin's switch, on or off) carries its words as the seek, which alone makes it Discover in
  /// Plugins at that plugin (AppShellState.settings), on a phone as beside the list.
  void _open(SettingsSection s, {String? seek}) {
    (s, seek) = settingsOpenedAt(s, _model!, seek);
    // Keep the chosen plugin visible while folding the other extra rows.
    final app = _model!.app;
    if (s.group == pluginPagesGroup && app.flag('settings_all_plugins', fallback: false)) {
      app.setFlag('settings_all_plugins', false);
    }
    final shell = AppShell.maybeOf(context);
    if (shell != null) return shell.settings(s.id, seek);
    final model = _model!;
    push<void>(context, (context) => s.screen != null ? SettingsSeek(seek: seek, child: Builder(builder: (context) => s.screen!(context, model))) : SectionPage(section: s, model: model, seek: seek));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final model = _model!;
    final shell = AppShell.maybeOf(context);
    // Beside its page: the frame's list and pane are side by side.
    final beside = shell != null && AppShell.wideOf(context);
    return ListenableBuilder(
      listenable: _watched!,
      builder: (context, _) {
        final all = [for (final s in settingsSections) if (s.when?.call(model) ?? true) s];
        final sections = [for (final s in all) if (s.listed) s];
        final query = _query.trim();
        final hits = query.isEmpty ? const <SettingsHit>[] : _find(query, model, all);
        // A part open beside the list marks the section whose page it is on.
        final open = beside ? shell.settingsSection.value : null;
        final chosen = settingsOwner(all, open);
        final catalog = sections.where((s) => s.id == 'plugins').firstOrNull;
        // Beside the pane there is always a section in it: the first (settingsFirst), until another is pressed.
        final first = settingsFirst(sections);
        if (beside && chosen == null && first != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && shell.settingsOpen && shell.wide && shell.settingsSection.value == null) shell.settings(first.id);
          });
        }
        final actions = catalog == null ? const <Widget>[] : [
          SettingsCatalogAction(selected: chosen == catalog.id, onOpen: () => _open(catalog)),
        ];
        return GlacierScope(
          classes: settingsGraphite(t) ? const {'settingsGraphiteList'} : const {},
          child: GhostPage(
            title: 'Settings',
            titleWidget: SettingsTitle('Settings'.t, sidebar: true),
            onBack: beside ? shell.closeSettings : null,
            bigTitle: beside ? true : null,
            actions: actions,
            body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: GlacierSearchField(placeholder: 'Search settings'.t, size: beside ? GlacierFieldSize.sm : GlacierFieldSize.md, onValueChange: (v) => setState(() {
                  _query = v;
                  if (v.trim().isEmpty) _stale();
                })),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsetsDirectional.fromSTEB(9, 0, 9, MediaQuery.paddingOf(context).bottom + (beside && !AppShell.railOf(context) ? NavPill.clearance(t) : (AppShell.maybeOf(context) != null && NavStyle.of(AppState.of(context)).unified ? AppShell.pillRoom(context) + t.space(4) : t.space(8)))),
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    if (query.isEmpty)
                      SettingsList(model: model, sections: sections.where((s) => s.id != 'plugins').toList(), chosen: chosen, beside: beside, onOpen: _open)
                    else if (hits.isEmpty)
                      Padding(
                        padding: EdgeInsets.all(t.space(4)),
                        child: Text('Nothing called “$query”.', textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
                      )
                    else
                      SettingsGroup(flat: true, rows: [
                        for (var i = 0; i < hits.length; i++)
                          SettingsSectionRow(
                            label: hits[i].setting ?? hits[i].section.label,
                            icon: hits[i].section.icon,
                            hue: hits[i].section.hue,
                            accent: settingsAccent(t, settingsOwner(all, hits[i].section.id)),
                            // Show the route back to the main list.
                            summary: <String>{
                              if (hits[i].section.inside != null) all.firstWhere((s) => s.id == settingsOwner(all, hits[i].section.id), orElse: () => hits[i].section).label,
                              if (hits[i].setting != null) hits[i].section.label,
                            }.join(' › '),
                            index: i,
                            chevron: !beside,
                            flat: true,
                            onPress: () => _open(hits[i].section, seek: hits[i].setting),
                          ),
                      ]),
                  ],
                ),
              ),
            ]),
          ),
        );
      },
    );
  }
}

class SettingsCatalogAction extends StatelessWidget {
  const SettingsCatalogAction({super.key, required this.selected, required this.onOpen});
  final bool selected;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final updates = MarketState.instance.updates.length;
    final status = updates == 1 ? '1 update waiting'.t : '{n} updates waiting'.tf({'n': updates});
    return GlacierPressable(
      key: const ValueKey('settings-plugins'),
      onPressed: onOpen,
      semanticLabel: updates == 0 ? 'Plugins'.t : ['Plugins'.t, status].join(', '),
      builder: (_, state) => GlacierFocusRing(
        visible: state.focused, radius: 7, offset: -1,
        child: Container(
          constraints: BoxConstraints(minHeight: AppShell.wideOf(context) ? 34 : 44),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: selected || state.pressed ? t.color('app-paper-3') : null,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AppIcon(pluginIcon, size: 16, color: settingsAccent(t, 'plugins') ?? t.color('app-ink-2'), wash: false),
            const SizedBox(width: 6),
            Flexible(child: Text('Plugins'.t, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.lenOf('.8125rem'), weight: 'medium'))),
            if (updates > 0) Text(' $updates', semanticsLabel: status, style: pageText(t, 12, weight: 'semibold')),
          ]),
        ),
      ),
    );
  }
}

/// One section's page by its [id]: what the frame puts in its pane for a row of Settings' list, and the way in
/// from outside Settings. [seek] is a setting on it to scroll to and light (a search found it).
class SettingsSectionScreen extends StatefulWidget implements UsagePage {
  const SettingsSectionScreen(this.id, {super.key, this.seek});
  final String id;
  final String? seek;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'settings/$id';

  @override
  State<SettingsSectionScreen> createState() => _SettingsSectionScreenState();
}

class _SettingsSectionScreenState extends State<SettingsSectionScreen> {
  SettingsModel? _model;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _model ??= SettingsModel.take(AppState.of(context), readPhone: widget.id != 'presence');
  }

  @override
  void didUpdateWidget(SettingsSectionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id == 'presence' && widget.id != oldWidget.id) _model!.startPhone();
  }

  @override
  void dispose() {
    _model?.give();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = _model!;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final all = settingsSections;
        final section = [for (final s in all) if (s.id == widget.id && (s.when?.call(model) ?? true)) s].firstOrNull;
        // A section that is not here (another kind of device's, a plugin's that was switched off): Settings itself.
        // In the frame that is the list this page was opened from, so the page only has to go.
        if (section == null) {
          final shell = AppShell.maybeOf(context);
          if (shell == null) return const SettingsScreen();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && shell.settingsSection.value == widget.id) shell.settingsGone();
          });
          return ColoredBox(color: context.tokens.color('glacier-bg'), child: const SizedBox.expand());
        }
        if (section.screen != null) return SettingsSeek(seek: widget.seek, child: Builder(builder: (context) => section.screen!(context, model)));
        // A part of another section's page (GMFB-112) is that page, at the part.
        final (page, seek) = settingsOpenedAt(section, model, widget.seek, sections: all);
        return SectionPage(key: ValueKey('section-${page.id}-${seek ?? ''}'), section: page, model: model, seek: seek);
      },
    );
  }
}

/// The list of sections: Settings' home.
class SettingsList extends StatelessWidget {
  const SettingsList({super.key, required this.model, required this.sections, this.onOpen, this.chosen, this.beside = false});

  final SettingsModel model;
  final List<SettingsSection> sections;

  /// Asked to open a section; where not given, its page opens over the list.
  final ValueChanged<SettingsSection>? onOpen;

  /// The section whose page is shown beside the list, which its row is marked for.
  final String? chosen;

  /// A section's page is beside the list, not over it: a row leads nowhere else, so it has no chevron.
  final bool beside;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final groups = <String, List<SettingsSection>>{};
    for (final section in sections) {
      groups.putIfAbsent(section.group, () => []).add(section);
    }
    var index = 0;
    final expanded = model.app.flag('settings_all_plugins', fallback: false);
    void open(SettingsSection s) => onOpen != null ? onOpen!(s) : push<void>(context, (context) =>
        s.screen != null ? s.screen!(context, model) : SectionPage(section: s, model: model));
    Widget entry(SettingsSection section) {
      final selected = beside && section.id == chosen;
      final profile = section.id == 'you';
      return SettingsReveal(
        key: ValueKey('settings-nav-${section.id}'),
        shown: selected,
        foot: beside && !AppShell.railOf(context) ? NavPill.clearance(t) : 0,
        child: section.entry?.call(context, model, () => open(section), selected) ??
          SettingsSectionRow(
            label: section.label,
            icon: profile ? ProfileFace(name: Me.instance.displayName.isEmpty ? Me.instance.username ?? 'You'.t : Me.instance.displayName, picture: Me.instance.pictureSharp, size: 34) : section.icon,
            hue: section.hue,
            accent: settingsAccent(t, section.id),
            summary: profile || section.id == 'alerts' ? model.said(section) : null,
            badge: profile && Me.instance.unseen > 0 ? '${Me.instance.unseen}' : null,
            index: index++,
            selected: selected,
            chevron: !beside,
            flat: true,
            onPress: () => open(section),
          ),
      );
    }

    return TravelScope(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final MapEntry(key: name, value: group) in groups.entries) ...[
        if (name == pluginPagesGroup || name == 'preferences' || name == 'system')
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(10, 18, 10, 7),
            child: Row(children: [
              Expanded(child: name == pluginPagesGroup
                  ? const PaneCaps('Plugin settings', key: ValueKey('settings-plugins-heading'))
                  : PaneCaps(settingsGroupLabel(name))),
              if (name == pluginPagesGroup) Text('${group.length}', style: pageText(t, 11, color: t.color('app-ink-3'))),
            ]),
          ),
        for (final (i, s) in group.indexed)
          if (name != pluginPagesGroup || expanded || i < 3 || s.id == chosen) entry(s),
        if (name == pluginPagesGroup && group.length > 3)
          SettingsSectionRow(
            key: const ValueKey('settings-plugins-expand'), flat: true, chevron: false,
            label: expanded ? 'Show less'.t : 'Show all'.t,
            icon: RotatedBox(quarterTurns: expanded ? 2 : 0, child: AppIcon(settingsDesktop(t) ? settingsOutline(Lucide.chevronDown) : Lucide.chevronDown, size: 17, color: t.color('app-ink-3'))),
            index: index++, summary: null, hue: 'graphite',
            onPress: () => model.app.setFlag('settings_all_plugins', !expanded),
          ),
      ],
    ]));
  }
}

/// Scrolls its child into view when [shown] becomes true and the child is not wholly seen ([foot]: how much of
/// the list's end something stands over, which is not seen either).
class SettingsReveal extends StatefulWidget {
  const SettingsReveal({super.key, required this.shown, required this.child, this.foot = 0});
  final bool shown;
  final double foot;
  final Widget child;

  @override
  State<SettingsReveal> createState() => _SettingsRevealState();
}

class _SettingsRevealState extends State<SettingsReveal> {
  @override
  void initState() {
    super.initState();
    if (widget.shown) _reveal();
  }

  @override
  void didUpdateWidget(SettingsReveal old) {
    super.didUpdateWidget(old);
    if (widget.shown && !old.shown) _reveal();
  }

  /// Scrolls the list, once this frame is laid out, so the row is seen whole.
  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final box = context.findRenderObject();
        final position = Scrollable.maybeOf(context)?.position;
        if (box is! RenderBox || !box.attached || position == null) return;
        final viewport = RenderAbstractViewport.maybeOf(box);
        if (viewport == null) return;
        // Where the list would stand with the row's top at its top, and with the row's foot at its foot.
        final top = viewport.getOffsetToReveal(box, 0).offset, foot = viewport.getOffsetToReveal(box, 1).offset + widget.foot;
        // Seen whole already (a press on it): nothing moves.
        if (position.pixels <= top && position.pixels >= foot) return;
        final t = context.tokens;
        Scrollable.ensureVisible(context, alignment: 0.5, duration: t.graphite || t.reducedMotion ? Duration.zero : const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
      });

  @override
  Widget build(BuildContext context) => widget.child;
}

/// `.settingsScreen__group`: rows sharing one card, a hairline between them. The Marketplace's list's too.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.rows, this.flat = false});
  final List<Widget> rows;

  /// Ruled down the side beside a page: no card, the rows flat on the side's tone with no line between them, each a
  /// card of its own when filled ([SettingsSectionRow.flat]), as the conversations' are.
  final bool flat;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hairline = t.len('glacier-hairline');
    final rule = t.color('app-rule');
    if (flat) {
      return GlacierScope(
        classes: const {'settingsScreen__group'},
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: rows),
      );
    }
    // Under Uplink's own look a card is barely off the page, a hairline round it (`--app-card-line: hairline`).
    final lined = t.raw('app-card-line')?.trim() == 'hairline';
    return GlacierScope(
      classes: const {'settingsScreen__group'},
      child: Container(
        foregroundDecoration: lined ? BoxDecoration(borderRadius: BorderRadius.circular(t.radius('lg')), border: Border.all(color: t.color('app-card-rule'), width: hairline)) : null,
        child: ClipRRect(
        borderRadius: BorderRadius.circular(t.radius('lg')),
        child: ColoredBox(
          color: t.color('app-paper-2'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < rows.length; i++)
                i == 0 ? rows[i] : DecoratedBox(decoration: BoxDecoration(border: Border(top: BorderSide(color: rule, width: hairline))), child: Padding(padding: EdgeInsets.only(top: hairline), child: rows[i])),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

/// `.settingsScreen__row`: the section's chip in its colour, its name and a line under it, and a chevron. Plugins'
/// page draws its sections with it (lib/ui/market/marketplace_screen.dart).
class SettingsSectionRow extends StatelessWidget {
  const SettingsSectionRow({super.key, required this.label, required this.icon, required this.hue, required this.summary, required this.index, required this.onPress, this.selected = false, this.chevron = true, this.danger = false, this.summaryDanger = false, this.flat = false, this.badge, this.accent});

  /// Sidebar and search rows share static hover and selection colours.
  final bool flat;
  final bool danger;

  final String label;
  final Widget icon;
  final String hue;
  final String? summary;
  final int index;
  final VoidCallback onPress;

  /// Its line is something to act on, in the danger tone: My submissions' "1 needs changes".
  final bool summaryDanger;
  final String? badge;
  final Color? accent;

  /// Its page is the one shown beside the list.
  final bool selected;

  /// Whether it leads somewhere else (a page over the list); beside its page it does not.
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final gap = t.space(3);
    if (flat) return _navigation(context, t);
    final chip = t.lenOf('1.85rem');
    final hasSummary = summary != null && summary!.isNotEmpty;
    return SettingsRise(
      index: index,
      child: GlacierPressable(
        onPressed: onPress,
        semanticLabel: label,
        builder: (context, state) => settingsRowSurface(
          context, state,
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: t.lenOf('3.5rem')),
            child: Padding(
              padding: EdgeInsets.all(gap),
              child: Row(
                children: [
                  GlacierScope(
                    attrs: {'hue': hue},
                    child: Builder(
                      builder: (context) {
                        final hued = context.tokens;
                        return Container(
                          width: chip,
                          height: chip,
                          decoration: BoxDecoration(color: settingsHueWash(hued), borderRadius: BorderRadius.circular(t.lenOf('0.55rem'))),
                          alignment: Alignment.center,
                          child: ExcludeSemantics(child: IconTheme.merge(data: IconThemeData(color: settingsHue(hued)), child: icon)),
                        );
                      },
                    ),
                  ),
                  SizedBox(width: gap),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(label, style: pageText(t, t.fontSize('md'), weight: 'medium', color: t.color('app-ink'))),
                        if (hasSummary) ...[
                          SizedBox(height: t.lenOf('0.1rem')),
                          if (summary == settingsWaiting)
                            BonedText(boneWords(18, label.length), label: null, style: pageText(t, t.fontSize('sm')))
                          else
                            Text(translatedParts(summary!), maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color(summaryDanger ? 'app-danger' : 'app-ink-3'))),
                        ],
                      ],
                    ),
                  ),
                  if (chevron) ...[SizedBox(width: gap), ExcludeSemantics(child: SettingsIcon(SettingsGlyph.chevronRight, size: 18, color: t.color('app-ink-4')))],
                ],
              ),
            ),
          ),
          selected: selected,
        ),
      ),
    );
  }

  Widget _navigation(BuildContext context, Tokens t) {
    final item = icon;
    final avatar = item is ProfileFace;
    final accent = danger || avatar ? null : this.accent;
    final glyph = item is AppIcon
        ? SizedBox.square(
            dimension: 18,
            child: Center(child: AppIcon(settingsDesktop(t) ? settingsOutline(item.icon) : item.icon,
                color: accent == null ? null : settingsIconInk(t, accent), size: 17, wash: false, strokeWidth: 1.8)),
          )
        : item;
    final ink = danger ? t.danger : t.color('app-ink');
    final secondary = danger ? t.danger : t.color('app-ink-3');
    final radius = settingsDesktop(t) ? 7.0 : lookCorner(t, '0.4375rem');
    final desktop = t.attrs['platform'] == 'desktop';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Semantics(
        selected: selected,
        child: GlacierPressable(
          onPressed: onPress,
          builder: (context, state) {
            final active = selected || state.pressed;
            return GlacierFocusRing(
              visible: state.focused, radius: radius, offset: -1,
              child: TravelMark(on: selected, color: t.color('app-paper-3'), radius: radius, child: ClipRRect(
                borderRadius: BorderRadius.circular(radius),
                child: ColoredBox(
                  // Pressed, it is a tone of its own: the chosen one's comes to it from the row it was on.
                  color: selected || !state.pressed ? const Color(0x00000000) : settingsGraphite(t) ? t.colorOf('var(--app-row-hover, #212123)') : t.color('app-paper-2'),
                  child: Container(
                    foregroundDecoration: t.rowMark(selected, radius),
                    constraints: BoxConstraints(minHeight: avatar ? 54 : desktop ? 40 : 48),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    child: Row(children: [
                      ExcludeSemantics(child: IconTheme.merge(
                        data: IconThemeData(color: active ? ink : secondary),
                        // Keep custom plugin artwork in the same slot as standard glyphs.
                        child: accent == null ? glyph : Container(
                          width: 28, height: 28,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(shape: BoxShape.circle, color: accent.withValues(alpha: selected ? .24 : .15)),
                          child: glyph,
                        ),
                      ).onActivation(context, ControlEffect.settings, active)),
                      const SizedBox(width: 11),
                      Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(label, style: pageText(t, t.lenOf(desktop ? '0.875rem' : '0.9375rem'),
                          color: active || avatar || danger ? ink : t.color('app-ink-2'), weight: selected || avatar ? 'semibold' : 'medium')),
                        if (summary?.isNotEmpty == true)
                          Text(summary!, style: pageText(t, t.lenOf('0.75rem'), color: secondary), maxLines: 2, overflow: TextOverflow.ellipsis),
                      ])),
                      if (badge != null) Padding(
                        padding: const EdgeInsetsDirectional.only(start: 6),
                        child: Text(badge!, textDirection: TextDirection.ltr, style: pageText(t, 12, weight: 'semibold', color: ink)),
                      ),
                      if (chevron) ExcludeSemantics(child: SettingsIcon(SettingsGlyph.chevronRight, size: 15, color: secondary)),
                    ]),
                  ),
                ),
              )),
            );
          },
        ),
      ),
    );
  }
}

// --- the search -------------------------------------------------------------------------------------------------------
// Ghost Keyboard's settings_search.dart: nothing is listed by hand. The index is read off the pages themselves (each
// is a list of the kit's cards and rows, which say their own names), so a setting is found the day it is added.

final RegExp _notWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// How many times words have been split so far ([_words]): counted for test/ui/settings/perf_audit6_settings_test.dart.
@visibleForTesting
int settingsWordSplits = 0;

/// [text] as its words, folded for matching: letters and numbers kept, everything else a gap.
List<String> _words(String text) {
  settingsWordSplits++;
  return fold(text).split(_notWord).where((w) => w.isNotEmpty).toList();
}

/// Every word of [query] starts a word of [text].
bool settingsMatch(String query, String text) {
  final want = _words(query);
  return want.isNotEmpty && _starts(want, _words(text));
}

/// Every one of [want] starts one of [have].
bool _starts(List<String> want, List<String> have) => want.every((w) => have.any((h) => h.startsWith(w)));

/// One thing found: a section, or a setting on its page.
class SettingsHit {
  const SettingsHit(this.section, {this.setting});
  final SettingsSection section;

  /// The setting found on the section's page, as the page names it; null when the section itself was found.
  final String? setting;
}

/// What a page draws that can be looked for: each card's title, each row's label with its hint. A card is found by
/// its title alone: what its footnote says is about its rows, which are found themselves.
List<(String, String)> pageEntries(List<Widget> widgets) {
  final out = <(String, String)>[];
  String textOf(Widget? w) => w is Tr ? w.words.t : (w is Text ? (w.data ?? '') : '');
  void walk(Widget w) {
    if (w is PaneSection) {
      if ((w.title ?? '').isNotEmpty) out.add((w.title!.t, ''));
      for (final c in w.children) {
        walk(c);
      }
    } else if (w is SettingRow) {
      out.add((w.label.t, textOf(w.hint)));
    } else if (w is PaneHero) {
      out.add((w.title.t, textOf(w.meta)));
    } else if (w is PaneLive) {
      walk(w.cards());
    } else if (w is Column) {
      w.children.forEach(walk);
    } else if (w is PaneFindable) {
      out.addAll((w as PaneFindable).findable);
    }
  }

  for (final w in widgets) {
    walk(w);
  }
  return out;
}

/// What can be found, with the words it is found by split once for every letter typed.
class _Findable {
  _Findable(this.hit, String text, {this.duplicate = false}) : words = _words(text);
  final SettingsHit hit;
  final List<String> words;

  /// A part named as the page it is drawn on, which that name finds instead: this, only by what else it says.
  final bool duplicate;

  /// Its name, which ranks it: folded, and as words.
  late final String name = fold(hit.setting ?? hit.section.label);
  late final List<String> nameWords = _words(name);
}

/// Everything the search can find ([settingsIndex]): sections, then settings, each in the order they stand.
class SettingsIndex {
  SettingsIndex._(this._all);
  final List<_Findable> _all;

  /// Rank exact names and prefixes above matches in hints and state lines.
  List<SettingsHit> search(String query, {int limit = 40}) {
    final want = _words(query);
    if (want.isEmpty) return [];
    final ranked = List.generate(4, (_) => <SettingsHit>[]);
    final needle = fold(query.trim());
    for (final f in _all) {
      if (!_starts(want, f.words) || (f.duplicate && _starts(want, f.nameWords))) continue;
      final rank = f.name == needle ? 0 : f.name.startsWith(needle) ? 1 : _starts(want, f.nameWords) ? 2 : 3;
      ranked[rank].add(f.hit);
    }
    return ranked.expand((group) => group).take(limit).toList();
  }
}

/// What [query] finds in [sections], read for it alone; the search field keeps its index for all that is typed.
List<SettingsHit> searchSettings(BuildContext context, SettingsModel model, List<SettingsSection> sections, String query, {int limit = 40}) =>
    settingsIndex(context, model, sections).search(query, limit: limit);

/// Reads [sections] and their pages for the search.
/// Include the page name so "notifications preview" finds the switch.
SettingsIndex settingsIndex(BuildContext context, SettingsModel model, List<SettingsSection> sections) {
  final found = <_Findable>[];
  final settings = <_Findable>[];
  final seen = <String>{};
  // A section folded from parts (GMFB-112) is found by its name; what is on its page, by its parts', each found where
  // it is.
  final folded = {for (final s in sections) ?s.inside};
  final destinations = {for (final s in sections) s.id: s};
  // Shortcut rows are also destinations. Prefer a direct search result.
  const shortcuts = {'background', 'emoji-effects', 'emoji', 'effects', 'plugin-quiet', 'android-alerts', 'message-marks', 'rcs'};
  final direct = {for (final s in sections) if (shortcuts.contains(s.id)) s.label};
  for (final s in sections) {
    // A network that is a plugin, on, has its page in Settings (GMFB-174): found there, not again at the page
    // Connections leads to.
    if (s.id.startsWith('inbox-') && destinations.containsKey('plugin-net${s.id.substring(6)}')) continue;
    final alias = switch (s.id) {
      'voice' => 'voice and video',
      'friends-joining' => 'Friends joining'.t,
      'about' || 'mac-about' || 'browser-about' => 'About Uplink'.t,
      _ => '',
    };
    final duplicate = !s.apart && destinations[s.inside]?.label == s.label;
    found.add(_Findable(SettingsHit(s), '${s.label} $alias ${model.said(s) ?? ''}', duplicate: duplicate));
    // The combined emoji page uses the two original, searchable routes.
    if (s.id == 'emoji-effects' || (folded.contains(s.id) && s.id != 'developer' && s.id != 'voice')) continue;
    // A section with a screen of its own is searched by its page too, which is empty for most (Archived), and for
    // the Plugins page is every plugin by name: a hit opens the screen at it ([SettingsSeek]).
    for (final (label, detail) in pageEntries(s.page(context, model))) {
      if (label == s.label || (s.inside != null && direct.contains(label)) || !seen.add('${s.id}|$label')) continue;
      settings.add(_Findable(SettingsHit(s, setting: label), '$label $detail ${s.label}'));
    }
  }
  return SettingsIndex._([...found, ...settings]);
}

/// [settingsMatch] of one [query] against many texts: the query is split into its words once.
bool Function(String text) settingsMatcher(String query) {
  final want = _words(query);
  if (want.isEmpty) return (_) => false;
  return (text) {
    final have = _words(text);
    return want.every((w) => have.any((h) => h.startsWith(w)));
  };
}
