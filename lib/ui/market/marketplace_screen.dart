/// Plugins, from Settings or the keyboard shortcut. Discover, Added and pending updates share one search.
/// Submission and review still go through their role-gated routes.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../market/market_state.dart';
import '../../market/market_api.dart';
import '../../market/team_uplink.dart';
import '../../net/net.dart' show Net;
import '../../wallet/wallet.dart';
import '../../drop/host.dart';
import '../../drop/screen.dart';
import '../../mcp_images/host.dart';
import '../assistant/mcp_image_panel.dart' show mcpImageMark, openMcpImages;
import '../../vault/host.dart';
import '../../vault/vault_screen.dart';
import '../../wallet/chains.dart' show shortAddress;
import '../../me/me.dart';
import '../../plugins/pack/pack.dart' show InstalledPlugins;
import '../../plugins/registry.dart';
import '../../plugins/catalog.dart';
import '../../plugins/settings.dart' show marketPluginsScreen;
import 'admin_sign_in.dart' show adminOfferedFor;
import '../common/common.dart';
import '../plugins_page/plugins_page.dart';
import '../plugins_page/market_parts.dart' show MarketButton, MarketButtonLook;
import '../settings/settings.dart';
import '../shell/shell.dart';
import 'market_flows.dart';
import 'my_submissions.dart';
import 'review_queue.dart';
import 'submit_screen.dart';
import '../../l10n/words.dart';

/// One of Plugins' sections: its row, and the heading it stands under ('' for none).
class MarketSection {
  const MarketSection(this.id, this.label, this.icon, this.hue, {this.group = ''});
  final String id;
  final String label;
  final LucideIcon icon;
  final String hue;
  final String group;
}

/// Tab order, followed by author and reviewer tools. See [marketOffered].
const List<MarketSection> marketSections = [
  MarketSection('discover', 'Discover', Lucide.compass, 'indigo'),
  MarketSection('added', 'Added', Lucide.checkCheck, 'green'),
  MarketSection('updates', 'Updates', Lucide.download, 'mint'),
  MarketSection('submit', 'Submit a plugin', Lucide.send, 'blue', group: _make),
  MarketSection('mine', 'My submissions', Lucide.listChecks, 'purple', group: _make),
  MarketSection('dev', 'In development', Lucide.flaskConical, 'graphite', group: _make),
  MarketSection('review', 'Admin', Lucide.shieldCheck, 'coral', group: _admin),
];

// The headings sections are grouped under in the list.
const String _make = 'Make a plugin';
const String _admin = 'Admin';

/// Whether the section [id] is offered now, as the app's choices and this device stand ([current]: the section whose
/// page is open, which an emptied Updates page stays for). On an iPhone no author tools are offered (SPEC G.5).
core.PluginPages _pages(AppState app, {String? current, String? requested}) => core.marketCatalogPages((
  updates: MarketState.instance.updates.isNotEmpty, current: current,
  storeAllowed: !marketOnIphone, devMode: app.flag('dev_mode', fallback: false),
  devAllowed: InstalledPlugins.instance.devAllowed, admin: !marketOnIphone && adminOfferedFor(app),
  signer: MarketState.instance.api.signer != null, requested: requested,
));

bool marketOffered(String id, AppState app, {String? current}) => _pages(app, current: current, requested: id).offered;

final _sectionById = {for (final section in marketSections) section.id: section};
List<MarketSection> _sections(List<String> ids) => [for (final id in ids) _sectionById[id]!];

List<MarketSection> marketSectionsNow(AppState app, {String? current}) => _sections(_pages(app, current: current).all);

/// A section's second line, and whether it is something to act on (My submissions' changes asked for).
({String text, bool danger}) marketSummary(String id, AppState app) {
  final m = MarketState.instance;
  final store = AppStore(app);
  final registry = PluginRegistry.instance;
  switch (id) {
    case 'discover':
      final n = marketPlugins(registry, m).length;
      return (text: '$n ${n == 1 ? 'plugin' : 'plugins'}', danger: false);
    case 'added':
      // What its page lists: every plugin added here, those for circles too, and those from other developers that are
      // here but don't run (review, 2026-11-20: the row said "1 added" over a page that said "Nothing added yet.").
      final counts = core.pluginAdded(
        plugins: [for (final p in registry.plugins) (setting: p.home.inSettings, circle: p.circleOnly, enabled: registry.isOn(p, store))],
        running: [for (final p in InstalledPlugins.instance.store) p.running],
        iphone: marketOnIphone,
      );
      final n = counts.added, stuck = counts.stuck;
      return (text: n == 0 && stuck == 0 ? 'None yet' : [if (n > 0) '$n added', if (stuck > 0) '$stuck not running'].join(' · '), danger: false);
    case 'updates':
      final n = m.updates.length;
      return (text: n == 0 ? 'Everything\'s up to date' : '$n waiting', danger: false);
    case 'submit':
      return (text: 'Send one you made for review', danger: false);
    case 'mine':
      final subs = m.mine?.submissions ?? const [];
      final counts = core.authorCounts([for (final s in subs) s.status]);
      final changes = counts.changes, waiting = counts.waiting;
      if (changes > 0) return (text: '$changes ${changes == 1 ? 'needs' : 'need'} changes${waiting > 0 ? ' · $waiting waiting for review' : ''}', danger: true);
      if (waiting > 0) return (text: '$waiting waiting for review', danger: false);
      return (text: 'None yet', danger: false);
    case 'dev':
      // As its page lists them: those that run, and those whose copy doesn't (review, 2026-11-20: the row said
      // "1 loaded" over a page that said "Nothing loaded yet.").
      final dev = InstalledPlugins.instance.dev;
      final off = core.authorDisabled([for (final d in dev) d.running]);
      return (text: [if (dev.length > off || off == 0) '${dev.length - off} loaded', if (off > 0) '$off not loading'].join(' · '), danger: false);
    case 'review':
      final n = m.reviewWaiting;
      return (text: n == null ? 'Review user submissions and reports' : '$n to review', danger: false);
  }
  return (text: '', danger: false);
}

/// The catalog opens on Discover, with the other shelves one press away.
class MarketplaceScreen extends StatefulWidget implements UsagePage {
  const MarketplaceScreen({super.key}) : standalone = false;
  const MarketplaceScreen.standalone({super.key}) : standalone = true;

  final bool standalone;

  /// What usage events call this page (lib/analytics): Settings' Plugins section's, as its page in the pane is called
  /// (SettingsSectionScreen). Its rows' pages keep the Marketplace's names ('marketplace/discover').
  @override
  String get usagePage => standalone ? 'plugins' : 'settings/plugins';

  @override
  State<MarketplaceScreen> createState() => _MarketplaceScreenState();
}

class _MarketplaceScreenState extends State<MarketplaceScreen> {
  String _query = '';
  String _tab = 'discover';

  @override
  void initState() {
    super.initState();
    // What is older than ten minutes is read again (nothing until the shell has started it: never under a test).
    unawaited(MarketState.instance.opened());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([InstalledPlugins.instance, MarketState.instance, PluginRegistry.instance, Me.instance]),
    builder: (context, _) {
      final t = context.tokens;
      final app = AppState.of(context);
      final pages = _pages(app, current: _tab);
      final tabs = _sections(pages.tabs);
      final updates = MarketState.instance.updates.length;
      void search(String query) => setState(() => _query = query);
      void tools() => unawaited(AppShell.pushOver<void>(context, (_) => const _PluginSettings()));
      final switcher = GlacierSegmentedControl(
        fullWidth: true,
        size: GlacierSegmentedSize.md,
        ariaLabel: 'Plugins'.t,
        value: _tab,
        onValueChange: (tab) => setState(() => _tab = tab),
        options: [
          for (final s in tabs)
            GlacierSegmentedOption(
              value: s.id,
              label: Text(
                s.id == 'updates' && updates > 0 ? '${s.label.t} · $updates' : s.label.t,
                key: ValueKey('market-row-${s.id}'), maxLines: 1, overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      );
      final field = GlacierScope(
        classes: const {'settingsCatalogField'},
        child: GlacierSearchField(
          key: const ValueKey('market-search'), value: _query,
          placeholder: 'Search plugins'.t, size: GlacierFieldSize.md, onValueChange: search,
        ),
      );
      return GlacierScope(
        classes: settingsGraphite(t) ? const {'settingsGraphiteDetail'} : const {},
        child: GhostPage(
          title: 'Plugins', rule: true,
          titleWidget: Row(children: [
            if (!widget.standalone && PaneRoot.beside(context) && AppShell.maybeOf(context) != null)
              IconTap(icon: Lucide.panelLeft, size: 18, label: 'Toggle sidebar', onPressed: () => AppShell.maybeOf(context)?.toggleSide()),
            Expanded(child: SettingsTitle('Plugins'.t, sidebar: widget.standalone)),
          ]),
          actions: [
            if (pages.submit)
              if (AppShell.wideOf(context) && MediaQuery.textScalerOf(context).scale(14) < 19)
                MarketButton(key: const ValueKey('market-tools'), icon: Lucide.settings, label: 'Plugin settings'.t, look: MarketButtonLook.ring, onPress: tools)
              else
                IconTap(key: const ValueKey('market-tools'), icon: Lucide.settings, label: 'Plugin settings'.t, onPressed: tools),
            docsButton('plugins'),
          ],
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(
              constraints: BoxConstraints(maxWidth: 1180 + t.space(4) * 2),
              padding: EdgeInsets.fromLTRB(t.space(4), 14, t.space(4), 6),
              child: LayoutBuilder(builder: (context, box) {
                final track = t.lenOf(tabs.length == 3 ? '20rem' : '14rem');
                return box.maxWidth >= track + t.lenOf('15rem')
                    ? Row(spacing: 16, children: [SizedBox(width: track, child: switcher), Expanded(child: field)])
                    : Column(spacing: 10, children: [switcher, field]);
              }),
            )),
            Expanded(
              child: _tab == 'updates'
                  ? MarketUpdatesPage(embedded: true, query: _query)
                  : marketPluginsScreen(
                      title: _tab == 'added' ? 'Added' : 'Discover',
                      shelf: _tab == 'added' ? 'added' : null,
                      head: _tab == 'discover',
                      search: _query, onCatalogSearch: search,
                    ),
            ),
          ]),
        ),
      );
    },
  );
}

/// Plugin settings holds author tools and the address-gated Admin button.
class _PluginSettings extends StatefulWidget {
  const _PluginSettings();

  @override
  State<_PluginSettings> createState() => _PluginSettingsState();
}

class _PluginSettingsState extends State<_PluginSettings> {
  Timer? _timer;
  bool _copying = false;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
    _timer = Timer.periodic(Duration(milliseconds: core.panelTiming().team), (_) => unawaited(_check()));
  }

  Future<void> _check() async {
    try {
      await Wallet.instance.load();
    } on WalletError {
      // A locked or unavailable wallet must not block the author tools.
      return;
    }
    if (mounted && reviewWallet() != null) await InstalledPlugins.instance.team.refresh(force: true);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _copyCode() async {
    if (_copying) return;
    setState(() => _copying = true);
    try {
      final code = await MarketState.instance.api.webCode();
      if (!mounted) return;
      await Clipboard.setData(ClipboardData(text: code));
      if (mounted) toast(context, 'Code copied. Paste it at uplinkmessenger.com/plugins within 10 minutes.');
    } on MarketError catch (e) {
      if (mounted) toast(context, e.message, tone: GlacierToastTone.danger);
    } catch (_) {
      if (mounted) toast(context, 'Could not copy a submission code. Try again.', tone: GlacierToastTone.danger);
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([MarketState.instance, InstalledPlugins.instance, InstalledPlugins.instance.team, Wallet.instance, Net.instance]),
    builder: (context, _) {
      final app = AppState.of(context);
      final t = context.tokens;
      final pages = _pages(app);
      final sections = _sections(pages.author);
      late final images = imagePlugins(app).toList();
      late final tools = core.pluginTools(
        iphone: marketOnIphone, images: images.isNotEmpty, drop: transferPlugin(app) != null,
        pin: transferPlugin(app, location: true) != null, vault: vaultPlugin(app) != null,
      );
      Widget row(MarketSection section) {
        final summary = marketSummary(section.id, app);
        return SettingRow(
          key: ValueKey('market-row-${section.id}'),
          icon: AppIcon(section.icon, size: 18), label: section.label,
          hint: Text(summary.text, style: summary.danger ? TextStyle(color: t.color('app-danger')) : null),
          onPress: () => openPluginsPage(context, section.id),
        );
      }
      return GhostPage(
        title: 'Plugin settings'.t, titleWidget: SettingsTitle('Plugin settings'.t), rule: true,
        body: SettingsPaneScope(
          finder: SettingsFinder(),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (!marketOnIphone)
                Center(child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (tools.any) ...[
                      PaneSection(title: 'Your plugins', children: [
                        if (tools.drop)
                          SettingRow(icon: const AppIcon(Lucide.send, size: 18), label: 'Drop',
                            hint: const Text('Share with your devices or a verified friend'), onPress: () => openTransfer(context)),
                        if (tools.pin)
                          SettingRow(icon: const AppIcon(Lucide.mapPin, size: 18), label: 'Share Location',
                            hint: const Text('Recent pins and one-time sharing'), onPress: () => openTransfer(context, pin: true)),
                        for (final entry in images)
                          SettingRow(key: ValueKey('mcp-settings-${entry.plugin.id}'), icon: mcpImageMark(entry.provider, 18), label: entry.provider.accountLabel,
                            hint: const Text('Manage your connection on this device'), onPress: () => openMcpImages(context, settings: true, requested: entry.provider)),
                        if (tools.vault)
                          SettingRow(icon: const AppIcon(Lucide.lockKeyhole, size: 18), label: 'Uplink Vault',
                          hint: const Text('Saved items, shared collections and access'), onPress: () => openVault(context)),
                      ]),
                      SizedBox(height: t.space(5)),
                    ],
                    if (pages.review) ...[
                      PaneSection(title: 'Team Uplink', children: [
                        SettingRow(
                          key: const ValueKey('market-row-review'), icon: const AppIcon(Lucide.shieldCheck, size: 18),
                          label: 'Admin', hint: Text(marketSummary('review', app).text),
                          value: Text(shortAddress(reviewWallet()!)),
                          onPress: () => openPluginsPage(context, 'review'),
                        ),
                      ]),
                      SizedBox(height: t.space(5)),
                    ],
                    PaneSection(title: _make, children: [
                    for (final s in sections) row(s),
                    SettingRow(
                      key: const ValueKey('market-web-code'), label: _copying ? 'Getting code…' : 'Copy web submission code',
                      hint: const Tr('Allows one submission as you on uplinkmessenger.com/plugins for 10 minutes. Keep it private.'),
                      icon: const AppIcon(Lucide.copy, size: 18), disabled: _copying, onPress: _copyCode,
                    ),
                    SettingRow(
                      key: const ValueKey('market-docs'), label: 'How to build a plugin',
                      icon: const AppIcon(Lucide.bookOpen, size: 18), onPress: () => openDocs('build-a-plugin'),
                    ),
                    ]),
                  ]),
                )),
            ],
          ),
        ),
      );
    },
  );
}

/// Opens one of Plugins' pages ([MarketSectionScreen]) over the page [context] is on, in the navigator it is in: a row
/// of Plugins' own page, or a way to one from a page beside it in Settings (Settings › Developer's Plugins in
/// development), whose back arrow comes back there. Over the list on a phone a finger can pull it back off
/// (AppShell.pushOver), as it could the Marketplace's pages.
Future<void> openPluginsPage(BuildContext context, String id, {String? plugin, String? arg}) => AppShell.pushOver<void>(context, (context) => MarketSectionScreen(id, plugin: plugin, arg: arg));

/// One section's page by its [id]: what a row of Plugins' list opens over it, or the frame puts in its pane from
/// outside Settings (AppShellState.plugins). [plugin] opens Discover at that plugin's page, [seek] lights a setting on
/// it, [arg] is the section's own (a dev pack's id for Submit, a submission's for My submissions; for Discover,
/// 'listing' where [plugin] names a listing's page, else the words its search starts with). A section not offered now
/// draws nothing, and Plugins' own page takes its place.
class MarketSectionScreen extends StatefulWidget implements UsagePage {
  const MarketSectionScreen(this.id, {super.key, this.plugin, this.seek, this.arg});
  final String id;
  final String? plugin;
  final String? seek;
  final String? arg;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => plugin != null ? 'marketplace/plugin' : 'marketplace/$id';

  @override
  State<MarketSectionScreen> createState() => _MarketSectionScreenState();
}

class _MarketSectionScreenState extends State<MarketSectionScreen> {
  /// Not offered any more, and Plugins' own page asked for in its place: once.
  bool _gone = false;

  @override
  Widget build(BuildContext context) {
    final shell = AppShell.maybeOf(context);
    return ListenableBuilder(
      listenable: Listenable.merge([InstalledPlugins.instance, MarketState.instance, Me.instance, if (widget.id == 'review') ...[InstalledPlugins.instance.team, Wallet.instance, Net.instance]]),
      builder: (context, _) {
        final app = AppState.of(context);
        // Its own page is what is open, so an emptied Updates page stays.
        if (!marketOffered(widget.id, app, current: widget.id)) {
          if (shell == null) return const MarketplaceScreen();
          // Developer mode went off, the admin signed out: Plugins' own page in the pane in its place.
          if (!_gone) {
            _gone = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) shell.settings('plugins');
            });
          }
          return ColoredBox(color: context.tokens.color('glacier-bg'), child: const SizedBox.expand());
        }
        final page = switch (widget.id) {
          'discover' => SettingsSeek(seek: widget.seek, child: marketPluginsScreen(title: 'Discover', open: widget.plugin, openListing: widget.plugin != null && widget.arg == 'listing', search: widget.plugin == null ? widget.arg : null)),
          'added' => marketPluginsScreen(title: 'Added', shelf: 'added', head: false),
          'updates' => const MarketUpdatesPage(),
          'dev' => marketPluginsScreen(title: 'In development', shelf: 'dev', head: false, lead: _devManage(context, shell)),
          // A dev pack's "Submit it" names its pack: the form starts with it (SPEC D.8), or says what stops it where its
          // newest copy doesn't load, never another plugin the form held before.
          'submit' => SubmitPluginScreen(start: widget.arg == null ? null : InstalledPlugins.instance.devOf(widget.arg!)?.pack, startFor: widget.arg),
          // The submission just sent, marked (SPEC D.9).
          'mine' => MySubmissionsScreen(highlight: widget.arg),
          'review' => _review(),
          _ => const MarketplaceScreen(),
        };
        final t = context.tokens;
        return GlacierScope(
          classes: settingsGraphite(t) ? const {'settingsGraphiteDetail'} : const {},
          child: page,
        );
      },
    );
  }

  Widget _review() {
    final api = MarketState.instance.api;
    final wallet = reviewWallet()!;
    final session = api.forReview(TeamReviewer(wallet, InstalledPlugins.instance.team));
    return ReviewQueueScreen(key: ValueKey((api.signer!.id, wallet)), api: session);
  }

  /// The row above In development's list that leads to Settings › Developer, where the packs are loaded.
  Widget _devManage(BuildContext context, AppShellState? shell) => Padding(
        padding: EdgeInsets.only(bottom: context.tokens.space(2)),
        child: PaneSection(children: [
          SettingRow(
            key: const ValueKey('market-dev-manage'),
            icon: const AppIcon(Lucide.terminal, size: 18),
            label: 'Load and manage them in Settings › Developer',
            onPress: shell == null ? null : () => shell.settings('developer', 'Plugins in development'),
          ),
        ]),
      );
}
