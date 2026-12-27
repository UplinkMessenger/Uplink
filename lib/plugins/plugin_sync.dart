/// Which plugins are on, the same on every device signed in to one Uplink account, for whoever has that switched on.
///
/// The core keeps them the same (native/core/src/sign_ins/switches.rs): a list in the account's sealed blob, a line for each
/// plugin the person switched, with when, and a Marketplace pack's version. How the plugins are on this device, and
/// switching or fetching one, is done here as it asks.
///
///   * Only what the person does is a line: a switch pressed, a pack added or removed, here or by the app's API. What the app
///     does by itself (a network settled off at an upgrade, a pack withdrawn or paused) is none. Nor is a plugin in
///     development, which came from this device's own files.
///   * A Marketplace pack not on this device is fetched and checked as any is (MarketState.install), once its listing is
///     here. One removed on another device is switched off here, not deleted.
///   * A network synced on offers its sign-in on that device, nothing more; one that has to fetch what it runs on is left off
///     until there is a sign-in for it (lib/inbox/curl_sync.dart). One signed in to here is never signed out.
///   * Quiet: nothing is asked or toasted.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import '../app_state.dart';
import '../market/market_state.dart';
import '../me/me.dart';
import 'networks.dart';
import 'pack/installed.dart';
import 'pack/pack_plugin.dart';
import 'plugin.dart';
import 'portable_sync.dart';
import 'registry.dart';

/// What fetching a Marketplace pack came to.
enum PackFetch {
  /// It is on this device now, switched on.
  done,

  /// Not yet (no listing yet, an older one, a newer app needed, the Marketplace unreachable): tried again later.
  later,

  /// It can't be on this device (an iPhone, which has no packs; withdrawn): nothing more is tried for this line.
  never,
}

/// What the core asks for the plugins of this device.
mixin SwitchesHost implements core.Host {
  core.Core get running;
  PluginSync? plugins;
  PluginSync get _plugins => plugins ?? (throw const core.CoreRefusal('Not started'));

  @override
  Future<core.SwitchesHere> switchesHere() async => (account: _plugins.account, told: _plugins.told, plugins: _plugins.here());

  @override
  void pluginTurn(String id, bool on) => _does(id, () async {
        await _plugins.turn(id, on);
        return true;
      });

  @override
  void packFetch(String id, String? version) => _does(id, () async => core.registryAcknowledge((await _plugins.fetch(core.pluginSyncId(id), version)).name));

  Future<void> _does(String id, Future<bool> Function() what) async => running.pluginDone(id, await _plugins.byItself(id, what)).ignore();
}

/// Plugin sync for this device: [switched] when the person moves a switch, [sync] to meet the account's list.
class PluginSync {
  static PluginSync instance = PluginSync();

  AppState? _app;
  AppCore? _seat;
  core.Core? get _core => _seat?.running;

  /// The switch in Settings › Plugins (and the Marketplace's Added): on unless switched off. Nothing is synced without
  /// an Uplink account, whatever it says.
  static const onKey = 'plugins_sync_on';

  /// Where the core keeps this device's copy. Not under `plugin_`, the plugins' own choices.
  static const stateKey = 'plugins_sync';

  String? get _choice => _app?.choice(onKey, '');
  bool get enabled => core.pluginSyncEnabled(_choice);

  Map<String, core.PluginSaid> _said = const {};

  /// Done once what this device kept of the list is known ([saidOnAt]).
  Future<void> get known => _known;
  Future<void> _known = Future.value();

  /// Ids a sync is switching right now: what the switches say of them is the sync's doing, not the person's.
  final Set<String> _applying = {};

  /// Starts it on [app]: the registry's switches heard, the Marketplace's listings watched (a pack waiting for them), and
  /// the app coming to the front.
  void start(AppState app) {
    if (_app != null) return;
    begin(app, AppCore.of(app));
    PortableSync.instance.start(app);
    PluginRegistry.switched = _registrySwitched;
    // A pack waiting for its listing may have one now.
    MarketState.instance.addListener(() => _core?.switchesLookAgain().ignore());
    WidgetsBinding.instance.addObserver(_Front(this));
  }

  @visibleForTesting
  void begin(AppState app, AppCore seat) {
    _app = app;
    _seat = seat
      ..plugins = this
      ..running.pluginsSaid().listen((said) => _said = {for (final one in said) one.id: one})
      ..running.add(core.CorePart(begin: (core) => _known = core.switchesBegin().catchError((Object _) {})));
  }

  // --- the person's changes -----------------------------------------------------------------------------------------

  /// A plugin's switch moved in the registry: a line for it, with a Marketplace pack's version.
  void _registrySwitched(GhostPlugin plugin, bool on) {
    final pack = plugin is PackPlugin ? plugin : null;
    _write(plugin.id, on, pack?.pack.version, pack == null ? null : pack.source == PluginSource.reviewed);
  }

  /// Whether the person last switched [id] on, here or on another of their devices, so far as this one knows. False where
  /// nothing is synced.
  bool saidOn(String id) => core.registrySaid(_said[id], enabled);

  /// When they did; 0 where [saidOn] is false, and [onBefore] at most where it was on before the list began, which is no
  /// press of a switch.
  int saidOnAt(String id) => core.pluginSyncSaid(_said[id], enabled);
  static int get onBefore => core.pluginSyncSeed();

  /// The person switched [id] on or off here (a pack added or removed, a network's switch in Settings › Connections):
  /// a line, kept for the other devices a few seconds later.
  void switched(String id, bool on, {String? version}) => _write(id, on, version, null);

  void _write(String id, bool on, String? version, bool? reviewed) {
    if (core.pluginSyncWrite(choice: _choice, applying: _applying.contains(id), reviewed: reviewed)) {
      _core!.pluginSwitched(id: id, on: on, version: version).ignore();
    }
  }

  /// Sync switched on or off in Settings. On again: what this device chose meanwhile is told, and it syncs.
  void setEnabled(bool on) => _core?.switchesSet(on).ignore();

  // --- meeting the account's list ------------------------------------------------------------------------------------

  /// Joins the account's list with this device's now, and is done once what is new here was switched.
  Future<void> sync() async {
    try {
      await _seat?.forAccount((core, work) => core.switchesSync(work));
    } catch (_) {
      // The relay away, or the blob unreadable: the next sync tries again.
    }
  }

  // --- how things stand on this device, for the core

  PluginRegistry get _registry => PluginRegistry.instance;
  AppStore get _store => AppStore(_app!);

  String get account => _app!.choice('acct_address', '');

  /// Whether the relay tells when the account's blob has changed.
  bool get told => (_seat!.keeper ?? Me.instance).syncV2;

  /// The plugins that can be switched on this device. One in development is told as off and as nobody's choice, and is never
  /// switched by a sync: it is this device's own, and what the list says is of the Marketplace's.
  List<core.PluginHere> here() => core.pluginSyncHere(_registry.plugins.map(_local).toList());

  core.LocalPlugin _local(GhostPlugin p) {
    final n = p is NetworkPlugin ? p.connection : null;
    final pack = p is PackPlugin ? p.pack : null;
    return (
      id: p.id, network: p is NetworkPlugin, soon: n?.soon ?? false, listed: n?.listStore != null,
      status: n?.state.name, helper: n?.helperName != null,
      version: pack?.version, portable: pack?.portable ?? false, effects: pack?.effects != null, reviewed: p.source == PluginSource.reviewed,
      on: p is NetworkPlugin ? p.on : _registry.isOn(p, _store),
      chosen: _store.read(PluginRegistry.switchKey(p)) != null,
    );
  }

  /// Does [what] to a plugin without its switch being taken for the person's doing. False where it failed.
  Future<bool> byItself(String id, Future<bool> Function() what) async {
    _applying.add(id);
    try {
      return await what();
    } catch (_) {
      return false;
    } finally {
      _applying.remove(id);
    }
  }

  /// Switches [id] on or off here, as its switch does (a network: started, or stopped where it isn't signed in to).
  Future<void> turn(String id, bool on) async {
    final plugins = _registry.plugins;
    final index = core.pageItem([for (final plugin in plugins) plugin.id], id);
    if (index == null) return;
    final p = plugins[index];
    switch (core.pluginSyncTurn(_local(p), on)) {
      case 'network':
        return (p as NetworkPlugin).turn(on);
      case 'turn':
        _registry.setOn(p, _store, on);
    }
  }

  /// Whether a Marketplace listing at [listed] may be added for a line that synced [synced]: as new or newer (an older
  /// listing is a catalog not read again yet; the version the person had is waited for).
  static bool listingWillDo(String listed, String? synced) => _checked(core.pluginSyncListing(listed, synced)) == 'install';

  static String _checked(core.PluginFetchPlan plan) {
    if (plan.invalid case final version?) throw FormatException('Not a version: "$version"', version);
    return plan.action;
  }

  // The latest retry returned by the core, keyed by artifact rather than plugin.
  final _tried = <String, core.PluginRetry>{};

  /// Fetches and adds the Marketplace pack [packId], at [version] or newer, switched on.
  Future<PackFetch> fetch(String packId, String? version) async {
    final installed = InstalledPlugins.instance;
    final market = MarketState.instance;
    final listings = market.listings.toList();
    final catalog = market.catalog;
    final match = core.registryListing(
      id: packId, listings: [for (final l in listings) l.pack.id],
      catalog: catalog == null ? null : [for (final entry in catalog.plugins) entry.id],
    );
    final l = match.index == null ? null : listings[match.index!];
    final plan = core.pluginSyncFetch(
      allowed: installed.storeAllowed, installed: installed.storeOf(packId) != null,
      listing: l == null ? null : (version: l.pack.version, portable: l.pack.portable, effects: l.pack.effects != null, newer: l.needsNewerApp),
      withdrawn: match.withdrawn, synced: version,
      retry: _tried[l?.entry.sha256], now: DateTime.now().microsecondsSinceEpoch,
    );
    switch (_checked(plan)) {
      case 'refresh':
        unawaited(market.refresh());
        return PackFetch.later;
      case 'install':
        final hash = l!.entry.sha256;
        final out = await market.install(l);
        final result = core.pluginSyncReply(ok: out.ok, code: out.code ?? '', previous: plan.retry, now: DateTime.now().microsecondsSinceEpoch);
        if (result.retry case final retry?) {
          _tried[hash] = retry;
        } else {
          _tried.remove(hash);
        }
        return PackFetch.values.byName(result.action);
      default:
        return PackFetch.values.byName(plan.action);
    }
  }
}

/// Tells [PluginSync] when the app is resumed.
class _Front with WidgetsBindingObserver {
  _Front(this.sync);
  final PluginSync sync;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) sync._core?.switchesFront().ignore();
  }
}
