/// Native file cache settings: usage, manual clear, and automatic cleanup limits.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../file_cache_manager.dart';
import '../files_store.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../platform_info.dart';
import '../../sms.dart';
import '../../ui/common/boned.dart';
import '../../ui/common/common.dart';
import '../../ui/settings/settings_model.dart';

/// Localized label for a cache size limit in MiB.
String fileCacheLimitLabel(int? limitMiB) => switch (limitMiB) {
  null => 'Off'.t,
  256 => '256 MiB'.t,
  1024 => '1 GiB'.t,
  2048 => '2 GiB'.t,
  5120 => '5 GiB'.t,
  final n when n >= 1024 && n % 1024 == 0 => '{n} GiB'.tf({'n': n ~/ 1024}),
  final n => '{n} MiB'.tf({'n': n}),
};

/// Localized label for a cache expiry window in days since last written.
String fileCacheExpiryLabel(int? days) => switch (days) {
  null => 'Off'.t,
  1 => '1 day'.t,
  final n => '{n} days'.tf({'n': n}),
};

/// Settings catalog section for Settings > Storage > File cache.
/// Absent in a browser; independent of the Cleaner plugin.
List<SettingsSection> fileCacheSettings({FileCacheManager? manager}) => [
  SettingsSection(
    id: 'file-cache',
    label: 'File cache',
    icon: const AppIcon(Lucide.hardDrive, size: 18),
    hue: 'mint',
    group: 'system',
    when: (_) => core.filesCacheHere(Sms.browser, PlatformInfo.isWeb),
    page: (_, _) => [FileCachePane(manager: manager)],
  ),
];

/// Settings > Storage > File cache pane.
///
/// Performs no disk I/O during construction, search indexing ([findable]), or
/// while offstage/inactive.
class FileCachePane extends StatefulWidget implements PaneFindable {
  const FileCachePane({super.key, this.manager});

  /// Optional override for widget tests. Defaults to [FilesStore.instance.diskCache].
  final FileCacheManager? manager;

  @override
  List<(String, String)> get findable => [
    ('Cache usage'.t, ''),
    ('Total cached'.t, ''),
    ('Downloaded files'.t, ''),
    ('Parts of streamed videos and music'.t, ''),
    ('Automatic cleanup'.t, ''),
    ('Size limit'.t, ''),
    ('Expire after'.t, ''),
  ];

  @override
  State<FileCachePane> createState() => _FileCachePaneState();
}

class _FileCachePaneState extends State<FileCachePane> {
  FileCacheManager get _manager => widget.manager ?? FilesStore.instance.diskCache;

  DiskUsage? _usage;
  CacheLimits? _limits;
  bool _loaded = false;
  bool _loading = false;
  bool _busy = false;
  String? _error;
  String? _notice;

  static bool _isOffstage(BuildContext context) {
    var hidden = false;
    context.visitAncestorElements((element) {
      final w = element.widget;
      if (w is Offstage && w.offstage) {
        hidden = true;
        return false;
      }
      return true;
    });
    return hidden;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded && !Boned.within(context) && !_isOffstage(context) && TickerMode.valuesOf(context).enabled) {
      _loaded = true;
      unawaited(_load());
    }
  }

  @override
  void didUpdateWidget(FileCachePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.manager, widget.manager) && _loaded) {
      _loading = false;
      _busy = false;
      _usage = null;
      _limits = null;
      _error = null;
      _notice = null;
      unawaited(_load());
    }
  }

  Future<void> _load({bool userInitiated = false}) async {
    if (!mounted || _loading || _busy) return;
    final manager = _manager;
    setState(() {
      _loading = true;
      _error = null;
      if (userInitiated) _notice = null;
    });
    DiskUsage? usage = _usage;
    CacheLimits? limits = _limits;
    var inspectFailed = false;
    var limitsFailed = false;
    try {
      usage = await manager.inspect();
    } catch (_) {
      inspectFailed = true;
    }
    try {
      limits = await manager.limits();
    } on FormatException {
      // Invalid settings disable automatic removal. Let the user replace
      // the bad policy explicitly instead of locking the pickers forever.
      limits = const CacheLimits();
      limitsFailed = true;
    } catch (_) {
      limitsFailed = true;
    }
    if (!mounted || !identical(manager, _manager)) return;
    final error = switch (core.filesCacheIssue(inspect: inspectFailed, limits: limitsFailed, errors: usage?.errors ?? 0)) {
      core.FileCacheIssue.both => 'Could not read file cache details. Try refreshing.'.t,
      core.FileCacheIssue.usage => 'Could not read cache usage. Try refreshing.'.t,
      core.FileCacheIssue.limits => 'Could not read cache limits. Try refreshing.'.t,
      core.FileCacheIssue.incomplete => 'Some cached files could not be read.'.t,
      core.FileCacheIssue.none => null,
    };
    setState(() {
      _usage = usage;
      _limits = limits;
      _loading = false;
      _error = error;
    });
  }

  void _confirmClear(DiskGroup group) {
    if (_busy || _loading) return;
    final downloads = group == DiskGroup.downloads;
    showChoices(
      context,
      title: (downloads
              ? 'Clear downloaded files from cache? This removes local cached copies on this device. Opening them again may require a connection. Messages and saved files are not deleted.'
              : 'Clear the parts of streamed videos and music kept on this device? Opening them again may require a connection. Messages and saved files are not deleted.')
          .t,
      choices: [
        Choice(
          (downloads ? 'Clear downloaded files' : 'Clear').t,
          Lucide.trash2,
          () => unawaited(_clear(group)),
          danger: true,
        ),
        Choice('Cancel'.t, Lucide.x, () {}),
      ],
    );
  }

  void _showUsage(DiskUsage result, {DiskGroup? group, CacheLimits? limits}) {
    final report = core.filesCacheReport(
      errors: result.errors, removed: result.removed, downloads: result.downloads, streams: result.streams,
      stream: group == null ? null : group == DiskGroup.streams,
    );
    final saved = limits != null;
    final size = {'size': fileSize(result.removed)};
    final (error, notice) = switch (report) {
      core.FileCacheReport.failed => (saved ? 'Cache limit saved, but some cached files could not be removed.'.t : 'Some cached files could not be removed.'.t, null),
      core.FileCacheReport.partial => (saved
          ? 'Cache limit saved. Removed {size}, but some cached files could not be removed.'.tf(size)
          : 'Cleared {size}, but some cached files could not be removed.'.tf(size), null),
      core.FileCacheReport.cleared => (null, saved ? 'Cache limit saved. Removed {size}.'.tf(size) : 'Cleared {size}.'.tf(size)),
      core.FileCacheReport.saved => (null, 'Cache limit saved.'.t),
      core.FileCacheReport.busy => (null, 'Files currently in use were kept.'.t),
      core.FileCacheReport.empty => (null, 'Cache is already empty.'.t),
    };
    setState(() {
      if (limits != null) _limits = limits;
      _usage = result;
      _busy = false;
      _error = error;
      _notice = notice;
    });
  }

  Future<void> _clear(DiskGroup group) async {
    if (!mounted || _busy || _loading) return;
    final manager = _manager;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final result = await manager.clear(group);
      if (!mounted || !identical(manager, _manager)) return;
      _showUsage(result, group: group);
    } catch (_) {
      DiskUsage? refreshed = _usage;
      try {
        refreshed = await manager.inspect();
      } catch (_) {}
      if (!mounted || !identical(manager, _manager)) return;
      final error = (group == DiskGroup.downloads
              ? 'Could not clear downloaded files. Try again.'
              : 'Some cached files could not be removed.')
          .t;
      setState(() {
        _usage = refreshed;
        _busy = false;
        _error = error;
      });
    }
  }

  void _pickLimit() {
    final current = _limits;
    if (_busy || _loading || current == null) return;
    showChoices(
      context,
      title: 'Size limit'.t,
      choices: [
        for (final limitMiB in fileCacheSizeChoices)
          Choice(
            fileCacheLimitLabel(limitMiB),
            current.limitMiB == limitMiB ? Lucide.check : Lucide.hardDrive,
            () => _selectLimits(CacheLimits(limitMiB: limitMiB, days: current.days)),
            selected: current.limitMiB == limitMiB,
          ),
      ],
    );
  }

  void _pickExpiry() {
    final current = _limits;
    if (_busy || _loading || current == null) return;
    showChoices(
      context,
      title: 'Expire after'.t,
      choices: [
        for (final days in fileCacheExpiryChoices)
          Choice(
            fileCacheExpiryLabel(days),
            current.days == days ? Lucide.check : Lucide.clock,
            () => _selectLimits(CacheLimits(limitMiB: current.limitMiB, days: days)),
            selected: current.days == days,
          ),
      ],
    );
  }

  void _selectLimits(CacheLimits next) {
    final current = _limits;
    if (!mounted || _busy || _loading || current == null) return;
    final choice = core.filesCacheChoice((mib: current.limitMiB, days: current.days), (mib: next.limitMiB, days: next.days));
    if (choice == core.FileCacheChoice.stay) return;
    if (choice == core.FileCacheChoice.confirm) {
      showChoices(
        context,
        title:
            'Apply this cache limit now? Cached files over the new limit may be removed right away. Opening them again may require a connection. Messages and saved files are not deleted.'
                .t,
        choices: [
          Choice('Apply limit'.t, Lucide.check, () => unawaited(_applyLimits(next)), danger: true),
          Choice('Cancel'.t, Lucide.x, () {}),
        ],
      );
      return;
    }
    unawaited(_applyLimits(next));
  }

  Future<void> _applyLimits(CacheLimits next) async {
    if (!mounted || _busy || _loading) return;
    final manager = _manager;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final result = await manager.configure(next);
      if (!mounted || !identical(manager, _manager)) return;
      _showUsage(result, limits: next);
    } catch (_) {
      CacheLimits? persisted = _limits;
      DiskUsage? refreshed = _usage;
      try {
        persisted = await manager.limits();
      } catch (_) {}
      try {
        refreshed = await manager.inspect();
      } catch (_) {}
      if (!mounted || !identical(manager, _manager)) return;
      final error = 'Could not save cache settings. Try again.'.t;
      setState(() {
        _limits = persisted;
        _usage = refreshed;
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final gap = SizedBox(height: settingsSectionGap(t));
    final usage = _usage;
    final limits = _limits;
    final usagePending = _loading && usage == null;
    final limitsPending = _loading && limits == null;
    final tools = core.filesCacheTools(
      busy: _busy, loading: _loading, limits: limits != null, downloads: usage?.downloads, streams: usage?.streams,
    );

    Widget usageValue(int? bytes, String standIn) {
      if (usagePending) return BonedText(standIn, label: null);
      if (bytes == null) return Text('Unavailable'.t);
      return Text(fileSize(bytes));
    }

    Widget policyValue(String? label, String standIn) {
      if (limitsPending) return BonedText(standIn, label: null);
      if (label == null) return Text('Unavailable'.t);
      return Text(label);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[
          SettingsCallout(
            key: const ValueKey('cache-error'),
            icon: AppIcon(Lucide.triangleAlert, size: 18, color: t.danger),
            child: Text(_error!, style: pageText(t, t.fontSize('sm'), color: t.danger)),
          ),
          gap,
        ] else if (_notice != null) ...[
          SettingsCallout(
            key: const ValueKey('cache-notice'),
            icon: const AppIcon(Lucide.check, size: 18),
            child: Text(_notice!),
          ),
          gap,
        ],
        PaneSection(
          title: 'Cache usage',
          description: const Tr(
            'Copies of files kept on this device. Clearing them does not delete messages or saved files; opening them again may require a connection.',
          ),
          children: [
            SettingRow(
              key: const ValueKey('cache-total'),
              icon: const AppIcon(Lucide.hardDrive, size: 18),
              label: 'Total cached',
              value: usageValue(usage?.total, '128 MB'),
              control: _busy || _loading
                  ? const GhostSpinner(size: 16)
                  : IconTap(
                      key: const ValueKey('cache-refresh'),
                      icon: Lucide.refreshCw,
                      size: 16,
                      label: 'Refresh',
                      onPressed: () => unawaited(_load(userInitiated: true)),
                    ),
            ),
            SettingRow(
              key: const ValueKey('cache-downloads'),
              icon: const AppIcon(Lucide.download, size: 18),
              label: 'Downloaded files',
              value: usageValue(usage?.downloads, '96 MB'),
              control: RowAction(
                key: const ValueKey('cache-clear-downloads'),
                disabled: !tools.downloads,
                onPress: () => _confirmClear(DiskGroup.downloads),
                child: const Tr('Clear'),
              ),
            ),
            SettingRow(
              key: const ValueKey('cache-streams'),
              icon: const AppIcon(Lucide.film, size: 18),
              label: 'Parts of streamed videos and music',
              value: usageValue(usage?.streams, '32 MB'),
              control: RowAction(
                key: const ValueKey('cache-clear-streams'),
                disabled: !tools.streams,
                onPress: () => _confirmClear(DiskGroup.streams),
                child: const Tr('Clear'),
              ),
            ),
          ],
        ),
        gap,
        PaneSection(
          title: 'Automatic cleanup',
          description: const Tr(
            'Choose optional limits for local cached files. Enabling or tightening a limit may remove cached files right away.',
          ),
          footer: const Tr(
            'Parts of streamed videos and music are kept for 14 days at most, up to 1 GiB. Automatic cleanup never deletes messages or saved files.',
          ),
          children: [
            SettingRow(
              key: const ValueKey('cache-limit'),
              icon: const AppIcon(Lucide.gauge, size: 18),
              label: 'Size limit',
              value: policyValue(limits == null ? null : fileCacheLimitLabel(limits.limitMiB), 'Off'),
              disabled: !tools.limits,
              onPress: _pickLimit,
            ),
            SettingRow(
              key: const ValueKey('cache-expiry'),
              icon: const AppIcon(Lucide.clock, size: 18),
              label: 'Expire after',
              value: policyValue(limits == null ? null : fileCacheExpiryLabel(limits.days), 'Off'),
              disabled: !tools.limits,
              onPress: _pickExpiry,
            ),
          ],
        ),
      ],
    );
  }
}
