/// Native file cache settings: usage, manual clear, and automatic cleanup limits.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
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
    when: (_) => !Sms.browser && !PlatformInfo.isWeb,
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
    ('Downloaded files'.t, 'Local copies of files you opened or downloaded.'.t),
    ('Partial streams'.t, 'Temporary media chunks from streaming.'.t),
    ('Automatic cleanup'.t, ''),
    ('Size limit'.t, 'Maximum local file cache size before older cached files are removed.'.t),
    ('Expire after'.t, 'Remove cached copies after this many days since last written.'.t),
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
    String? error;
    if (inspectFailed && limitsFailed) {
      error = 'Could not read file cache details. Try refreshing.'.t;
    } else if (inspectFailed) {
      error = 'Could not read cache usage. Try refreshing.'.t;
    } else if (limitsFailed) {
      error = 'Could not read cache limits. Try refreshing.'.t;
    } else if (usage != null && usage.errors > 0) {
      error = 'Some cached files could not be read.'.t;
    }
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
              : 'Clear partial streams from cache? This removes temporary streamed media data on this device. Opening them again may require a connection. Messages and saved files are not deleted.')
          .t,
      choices: [
        Choice(
          (downloads ? 'Clear downloaded files' : 'Clear partial streams').t,
          Lucide.trash2,
          () => unawaited(_clear(group)),
          danger: true,
        ),
        Choice('Cancel'.t, Lucide.x, () {}),
      ],
    );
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
      if (result.errors > 0) {
        final error = result.removed > 0
            ? 'Cleared {size}, but some cached files could not be removed.'.tf({'size': fileSize(result.removed)})
            : 'Some cached files could not be removed.'.t;
        setState(() {
          _usage = result;
          _busy = false;
          _error = error;
        });
        return;
      }
      final remaining = group == DiskGroup.downloads ? result.downloads : result.streams;
      final notice = result.removed > 0
          ? 'Cleared {size}.'.tf({'size': fileSize(result.removed)})
          : remaining > 0
          ? 'Files currently in use were kept.'.t
          : 'Cache is already empty.'.t;
      setState(() {
        _usage = result;
        _busy = false;
        _notice = notice;
      });
    } catch (_) {
      DiskUsage? refreshed = _usage;
      try {
        refreshed = await manager.inspect();
      } catch (_) {}
      if (!mounted || !identical(manager, _manager)) return;
      final error = (group == DiskGroup.downloads
              ? 'Could not clear downloaded files. Try again.'
              : 'Could not clear partial streams. Try again.')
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
    if (current.limitMiB == next.limitMiB && current.days == next.days) return;
    if (cachePolicyTightens(current, next)) {
      showChoices(
        context,
        title:
            'Apply this cache limit now? Cached files and partial streams over the new limit may be removed immediately. Opening them again may require a connection. Messages and saved files are not deleted.'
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
      if (result.errors > 0) {
        final error = result.removed > 0
            ? 'Cache limit saved. Removed {size}, but some cached files could not be removed.'.tf({'size': fileSize(result.removed)})
            : 'Cache limit saved, but some cached files could not be removed.'.t;
        setState(() {
          _limits = next;
          _usage = result;
          _busy = false;
          _error = error;
        });
        return;
      }
      final notice = result.removed > 0
          ? 'Cache limit saved. Removed {size}.'.tf({'size': fileSize(result.removed)})
          : 'Cache limit saved.'.t;
      setState(() {
        _limits = next;
        _usage = result;
        _busy = false;
        _notice = notice;
      });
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
    final interactive = !_busy && !_loading;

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
            'Local copies of files and partial streams kept on this device. Clearing them does not delete messages or saved files; opening them again may require a connection.',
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
              hint: const Tr('Local copies of files you opened or downloaded.'),
              value: usageValue(usage?.downloads, '96 MB'),
              control: RowAction(
                key: const ValueKey('cache-clear-downloads'),
                disabled: !interactive || usage == null || usage.downloads == 0,
                onPress: () => _confirmClear(DiskGroup.downloads),
                child: const Tr('Clear'),
              ),
            ),
            SettingRow(
              key: const ValueKey('cache-streams'),
              icon: const AppIcon(Lucide.film, size: 18),
              label: 'Partial streams',
              hint: const Tr('Temporary media chunks from streaming.'),
              value: usageValue(usage?.streams, '32 MB'),
              control: RowAction(
                key: const ValueKey('cache-clear-streams'),
                disabled: !interactive || usage == null || usage.streams == 0,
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
            'Partial streams also have a built-in safety cap of 1 GiB and 14 days. Automatic cleanup never deletes messages or saved files.',
          ),
          children: [
            SettingRow(
              key: const ValueKey('cache-limit'),
              icon: const AppIcon(Lucide.gauge, size: 18),
              label: 'Size limit',
              hint: const Tr('Maximum local file cache size before older cached files are removed.'),
              value: policyValue(limits == null ? null : fileCacheLimitLabel(limits.limitMiB), 'Off'),
              disabled: !interactive || limits == null,
              onPress: _pickLimit,
            ),
            SettingRow(
              key: const ValueKey('cache-expiry'),
              icon: const AppIcon(Lucide.clock, size: 18),
              label: 'Expire after',
              hint: const Tr('Remove cached copies after this many days since last written.'),
              value: policyValue(limits == null ? null : fileCacheExpiryLabel(limits.days), 'Off'),
              disabled: !interactive || limits == null,
              onPress: _pickExpiry,
            ),
          ],
        ),
      ],
    );
  }
}
