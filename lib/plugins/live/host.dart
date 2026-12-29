import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../agents/agents.dart';
import '../../app/app_seen.dart';
import '../../app_state.dart';
import '../../l10n/words.dart';
import '../../platform_info.dart';
import '../../sms.dart';
import '../../ui/circles/new_circle.dart' show circlePeople;
import '../../ui/common/common.dart' show toast;
import '../pack/installed.dart';
import '../pack/pack_plugin.dart';
import '../plugin.dart';
import '../registry.dart';
import 'catalog.dart';
import 'provider.dart';
import 'runtime.dart';
import 'space.dart';

/// Bind one device installation to one trusted adapter. The portable program
/// never receives a session, a secret, a raw HTTP client or Space credentials.
class LiveHost {
  LiveHost(this.app, this.installed, this.registry, this.manager) {
    for (final source in [app, installed, registry, manager, manager.circles]) {
      source.addListener(_sync);
    }
    if (!_desktop) AppSeen.now.addListener(_visibility);
    _sync();
  }
  final AppState app;
  final InstalledPlugins installed;
  final PluginRegistry registry;
  final AgentsManager manager;
  static final _desktop = PlatformInfo.isMacOS || PlatformInfo.isLinux || PlatformInfo.isWindows;
  static LiveHost? _host;
  static GlobalKey<NavigatorState>? navigator;
  static void start(AppState app) {
    shutdown();
    if (!kIsWeb) _host = LiveHost(app, InstalledPlugins.instance, PluginRegistry.instance, AgentsManager.instance);
  }

  static void shutdown() {
    _host?.dispose();
    _host = null;
  }

  static LiveRuntime? forPlugin(PackPlugin plugin) => _host?.lookup(plugin);
  final _running = <String, ({PackPlugin plugin, LiveRuntime runtime})>{};
  final _stores = <String, LiveStorage>{};
  bool _disposed = false;
  void _visibility() {
    for (final binding in _running.values) {
      binding.runtime.visibility(AppSeen.now.value);
    }
  }

  LiveRuntime? lookup(PackPlugin plugin) {
    final current = _running[plugin.pack.id];
    if (current == null || !identical(current.plugin, plugin) || !current.runtime.active) return null;
    return current.runtime;
  }

  PackPlugin? _verified(LiveProvider provider) {
    final entry = installed.storeOf(provider.id);
    final plugin = entry?.plugin;
    if (entry != null &&
        plugin != null &&
        entry.running &&
        entry.problem == null &&
        entry.revoked == null &&
        plugin.source == PluginSource.reviewed &&
        entry.approval?.sha256 == entry.sha256 &&
        plugin.digest == entry.sha256 &&
        !installed.isRevoked(provider.id, entry.sha256) &&
        liveProvider(plugin.pack) == provider) {
      return plugin;
    }
    if (kDebugMode && entry == null && app.flag('dev_mode', fallback: false)) {
      final dev = installed.devOf(provider.id);
      final draft = dev?.plugin;
      if (draft != null &&
          dev!.running &&
          draft.source == PluginSource.dev &&
          draft.digest == provider.programHash &&
          !installed.isRevoked(provider.id, draft.digest) &&
          liveProvider(draft.pack) == provider) {
        return draft;
      }
    }
    return null;
  }

  String get _account => app.choice('acct_address', '');
  void _sync() {
    if (_disposed || !installed.loaded) return;
    final owner = _account;
    for (final p in liveProviders) {
      if (p.desktopOnly && !_desktop) continue;
      final plugin = _verified(p);
      final current = _running[p.id];
      final store = AppStore(app);
      final enabled = plugin != null && !plugin.paused && registry.isOn(plugin, store) && owner.isNotEmpty;
      if (current != null) {
        final run = current.runtime;
        if (enabled && identical(current.plugin, plugin) && run.active) {
          run.recheck();
          continue;
        }
        _running.remove(p.id);
        if (!enabled || run.owner != owner || plugin.digest != run.digest) {
          unawaited(run.disconnect(forget: true));
        }
        run.dispose();
      }
      if (!enabled) continue;
      final check = registry.authorize(plugin, store);
      if (!check()) continue;
      final key = 'plugin_live_${sha256.convert(utf8.encode(jsonEncode([owner, p.id])))}';
      final storage = _stores.putIfAbsent(key, () => LiveStorage(() => Sms.instance.secretRead(key), (v) => Sms.instance.secretKeep(key, v)));
      final runtime = LiveRuntime(
        provider: p,
        auth: liveSignIns[p.id],
        android: PlatformInfo.isAndroid,
        desktop: _desktop,
        owner: owner,
        digest: plugin.digest,
        storage: storage,
        enabled: () =>
            !_disposed && owner == _account && identical(manager, AgentsManager.instance) && !plugin.paused && identical(_verified(p), plugin) && check(),
        delivery: LiveSpaces(
          manager,
          p,
          (c) => [
            for (final person in circlePeople(c))
              if (!person.guest && !person.me) (name: person.name, id: person.id),
          ],
        ),
        open: Sms.instance.openLink,
        alert: (message) {
          final context = navigator?.currentState?.overlay?.context;
          if (context != null) toast(context, message.t);
        },
      );
      _running[p.id] = (plugin: plugin, runtime: runtime);
      if (!_desktop) runtime.visibility(AppSeen.now.value);
      unawaited(runtime.restore());
    }
  }

  void dispose() {
    _disposed = true;
    for (final source in [app, installed, registry, manager, manager.circles]) {
      source.removeListener(_sync);
    }
    if (!_desktop) AppSeen.now.removeListener(_visibility);
    for (final binding in _running.values) {
      binding.runtime.dispose();
    }
    _running.clear();
  }
}
