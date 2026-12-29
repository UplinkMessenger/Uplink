import 'dart:async';
import 'package:flutter/foundation.dart';

import '../../agents/agents.dart';
import '../../app/app_seen.dart';
import '../../app_state.dart';
import '../../platform_info.dart';
import '../../sms.dart';
import '../pack/installed.dart';
import '../pack/pack_plugin.dart';
import '../plugin.dart';
import '../registry.dart';
import 'catalog.dart';
import 'hosted_delivery.dart';
import 'old_school.dart';
import 'provider.dart';
import 'space_delivery.dart';
import 'tracker.dart';

/// Owns jobs on this device. A portable program never receives a tracker.
class ProgressHost extends ChangeNotifier {
  ProgressHost(this.app, this.provider, this.manager, this.installed, this.registry) {
    final key = 'plugin_progress_${provider.id}';
    tracker = ProgressTracker(
      provider: provider,
      delivery: provider is OldSchoolHiscores ? HostedDelivery(manager, provider.name) : SpaceDelivery(manager, provider.name),
      enabled: () => _allowed(),
      read: () => Sms.instance.secretRead(key),
      write: (value) => Sms.instance.secretKeep(key, value),
      changed: _changed,
    );
    installed.addListener(_sync);
    registry.addListener(_sync);
    manager.addListener(_changed);
    manager.circles.addListener(_changed);
    app.addListener(_sync);
    _sync();
  }
  final AppState app;
  final ProgressProvider provider;
  final AgentsManager manager;
  final InstalledPlugins installed;
  final PluginRegistry registry;
  late final ProgressTracker tracker;
  PackPlugin? _plugin;
  bool Function()? _authorized;
  PacedTimer? _timer;
  Timer? _retryStop;
  bool _disposed = false, _clearing = false, _forget = false;
  static final _hosts = <String, ProgressHost>{};

  static void shutdown() {
    for (final host in _hosts.values) {
      host.dispose();
    }
    _hosts.clear();
  }

  static void start(AppState app) {
    shutdown();
    if (kIsWeb) return;
    for (final provider in progressProviders) {
      _hosts[provider.id] = ProgressHost(app, provider, AgentsManager.instance, InstalledPlugins.instance, PluginRegistry.instance);
    }
  }

  static ProgressHost? forPlugin(PackPlugin plugin) {
    final host = _hosts[plugin.pack.id];
    return host != null && identical(host._plugin, plugin) && host._allowed() ? host : null;
  }

  PackPlugin? _mounted() {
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
        progressProvider(plugin.pack) == provider) {
      return plugin;
    }
    // Allow interactive testing of the exact compiled fixture in debug builds.
    // Arbitrary drafts, previews and developer installs on release builds never run.
    if (kDebugMode && entry == null && app.flag('dev_mode', fallback: false)) {
      final dev = installed.devOf(provider.id);
      final draft = dev?.plugin;
      if (draft != null &&
          dev!.running &&
          draft.source == PluginSource.dev &&
          draft.digest == provider.programHash &&
          progressProvider(draft.pack) == provider) {
        return draft;
      }
    }
    return null;
  }

  bool _allowed() =>
      !_disposed &&
      !_forget &&
      !_clearing &&
      identical(AgentsManager.instance, manager) &&
      _plugin != null &&
      !_plugin!.paused &&
      identical(_mounted(), _plugin) &&
      _authorized?.call() == true;

  void _sync() {
    if (_disposed || !installed.loaded) return;
    final candidate = _mounted();
    final active = candidate != null && !candidate.paused && registry.isOn(candidate, AppStore(app));
    if (identical(candidate, _plugin) && active == (_authorized != null) && (!active || _authorized!())) return;
    if (_plugin != null && candidate == null && installed.storeOf(provider.id)?.problem != 'paused') _forget = true;
    if (!active && _authorized != null && isHosted(tracker.grant)) _forget = true;
    tracker.invalidate();
    _plugin = candidate;
    _authorized = active ? registry.authorize(candidate, AppStore(app)) : null;
    _timer?.cancel();
    _timer = null;
    if (active && !tracker.ready && !tracker.busy) unawaited(tracker.restore());
    _changed();
  }

  void _changed() {
    if (_disposed) return;
    if (_forget && !_clearing && !tracker.busy && _retryStop == null) {
      _clearing = true;
      unawaited(_disconnect());
    }
    if (_allowed() && tracker.grant != null && !isHosted(tracker.grant)) {
      const pace = Duration(seconds: 10);
      final desktop = PlatformInfo.isLinux || PlatformInfo.isMacOS || PlatformInfo.isWindows;
      _timer ??= PacedTimer(pace, desktop ? pace : null, () => unawaited(tracker.tick()));
    } else {
      _timer?.cancel();
      _timer = null;
    }
    notifyListeners();
  }

  Future<void> _disconnect() async {
    try {
      await tracker.forget();
      _forget = false;
    } catch (_) {
      // A failed cleanup must not reactivate an old grant.
      tracker.issue = isHosted(tracker.grant) ? TrackIssue.stop : TrackIssue.storage;
      if (!_disposed) {
        _retryStop = Timer(const Duration(minutes: 1), () {
          _retryStop = null;
          _changed();
        });
      }
    } finally {
      _clearing = false;
    }
    if (!_disposed && !_forget) _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    _retryStop?.cancel();
    tracker.invalidate();
    installed.removeListener(_sync);
    registry.removeListener(_sync);
    manager.removeListener(_changed);
    manager.circles.removeListener(_changed);
    app.removeListener(_sync);
    _timer?.cancel();
    super.dispose();
  }
}
