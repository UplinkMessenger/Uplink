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
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import '../app_state.dart';
import '../inbox/inbox.dart';
import '../market/market_state.dart';
import '../me/me.dart';
import 'networks.dart';
import 'pack/format.dart' show compareVersions, packIdOf;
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
  void packFetch(String id, String? version) => _does(id, () async => await _plugins.fetch(packIdOf(id) ?? id, version) != PackFetch.later);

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

  bool get enabled => _app != null && _app!.choice(onKey, '') != 'off';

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
    String? version;
    if (plugin is PackPlugin) {
      // A plugin in development is this device's own files: never synced.
      if (plugin.source != PluginSource.reviewed) return;
      version = plugin.pack.version;
    }
    switched(plugin.id, on, version: version);
  }

  /// Whether the person last switched [id] on, here or on another of their devices, so far as this one knows. False where
  /// nothing is synced.
  bool saidOn(String id) => saidOnAt(id) > 0;

  /// When they did; 0 where [saidOn] is false, and [onBefore] at most where it was on before the list began, which is no
  /// press of a switch.
  int saidOnAt(String id) => switch (_said[id]) {
        (id: _, on: true, :final at) when enabled => math.max(at, 1),
        _ => 0,
      };
  static const onBefore = 2;

  /// The person switched [id] on or off here (a pack added or removed, a network's switch in Settings › Connections):
  /// a line, kept for the other devices a few seconds later.
  void switched(String id, bool on, {String? version}) {
    if (enabled && !_applying.contains(id)) _core!.pluginSwitched(id: id, on: on, version: version).ignore();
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
  List<core.PluginHere> here() {
    core.PluginHere one(GhostPlugin p, {required bool on, bool signedIn = false, String? version, required bool chosen}) =>
        (id: p.id, on: on, signedIn: signedIn, version: version, chosen: chosen);
    return [
      for (final p in _registry.plugins)
        if (p is NetworkPlugin) ...[
          // Not started yet (nothing to keep its switch in), or not offered in this build: nothing to switch yet.
          if (p.connection case final n? when !n.soon && n.listStore != null)
            one(p, on: n.enabled, signedIn: n.state == InboxState.ready || n.state == InboxState.signingIn, chosen: n.enabled),
        ] else if (p is PackPlugin)
          p.source == PluginSource.reviewed ? one(p, on: _registry.isOn(p, _store), version: p.pack.version, chosen: true) : one(p, on: false, chosen: false)
        else
          one(p, on: _registry.isOn(p, _store), chosen: _store.read(PluginRegistry.switchKey(p)) != null),
    ];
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
    final p = _registry.plugins.where((p) => p.id == id).firstOrNull;
    if (p == null) return;
    if (p is PackPlugin && (p.source != PluginSource.reviewed || (on && p.pack.portable))) return;
    if (p is NetworkPlugin) {
      // A synced preference alone doesn't download a runtime: a sign-in that comes with it does (CurlSync).
      if (on && p.connection?.enabled != true && p.connection?.helperName != null) return;
      return p.turn(on);
    }
    if (p is PackPlugin && p.pack.effects != null && on) return;
    _registry.setOn(p, _store, on);
  }

  /// Whether a Marketplace listing at [listed] may be added for a line that synced [synced]: as new or newer (an older
  /// listing is a catalog not read again yet; the version the person had is waited for).
  static bool listingWillDo(String listed, String? synced) => synced == null || compareVersions(listed, synced) >= 0;

  // Back off a transient install error by artifact. A new listing can
  // proceed immediately. A permanent refusal is never scheduled for retry.
  final _tried = <String, ({int failures, DateTime after})>{};

  /// Fetches and adds the Marketplace pack [packId], at [version] or newer, switched on.
  Future<PackFetch> fetch(String packId, String? version) async {
    final installed = InstalledPlugins.instance;
    if (!installed.storeAllowed) return PackFetch.never;
    // Installed but not running (paused, stuck, waiting on a newer app): it is this device's copy; nothing to fetch.
    if (installed.storeOf(packId) != null) return PackFetch.never;
    final market = MarketState.instance;
    final l = market.listings.where((l) => l.pack.id == packId).firstOrNull;
    if (l == null) {
      // Withdrawn from the Marketplace: never coming.
      if (market.catalog != null && !market.catalog!.plugins.any((e) => e.id == packId)) return PackFetch.never;
      unawaited(market.refresh());
      return PackFetch.later;
    }
    // New SDK modules need a local review of their inputs and UI placements.
    if (l.pack.portable) return PackFetch.never;
    if (l.needsNewerApp || !listingWillDo(l.pack.version, version)) return PackFetch.later;
    // The local consent sheet must authorize a first install of a visual pack.
    if (l.pack.effects != null) return PackFetch.never;
    final hash = l.entry.sha256;
    final previous = _tried[hash];
    if (previous != null && previous.after.isAfter(DateTime.now())) return PackFetch.later;
    final out = await market.install(l);
    if (out.ok) {
      _tried.remove(hash);
      return PackFetch.done;
    }
    if (const {'revoked', 'not_here', 'developer_changed', 'id_installed'}.contains(out.code)) return PackFetch.never;
    final n = math.min(5, previous?.failures ?? 0);
    _tried[hash] = (failures: n + 1, after: DateTime.now().add(Duration(minutes: 1 << n)));
    return PackFetch.later;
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
