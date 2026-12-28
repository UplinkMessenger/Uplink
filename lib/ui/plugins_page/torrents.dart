/// The trusted desktop plugin's entry points, from Settings, Files and chat.
/// Opening a message never launches this page or resolves a magnet on its own.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../account/account.dart';
import '../../app/native_client.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../files/drive.dart';
import '../../files/file_platform.dart';
import '../../files/files_store.dart';
import '../../files/ui/file_actions.dart' show folderWhere;
import '../../files/ui/folder_sync_entry.dart' show FolderPickerHost, pickSyncFolder;
import '../../files/ui/my_files.dart' show myFilesHere;
import '../../files/ui/share_in.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../plugins/pack/pack.dart';
import '../../plugins/plugin.dart' show PluginPrefs, PluginSource, SettingOption;
import '../../plugins/registry.dart';
import '../../plugins/torrents.dart';
import '../../store_build.dart';
import '../../torrents/files.dart';
import '../../torrents/transfers.dart';
import '../../torrents/worker.dart' show DesktopTorrentWorker, TorrentWorker, torrentWorkspace;
import '../../voice/voice.dart' show VoiceChannel;
import '../account/account_screens.dart' show phoneAccountHere;
import '../common/boned.dart';
import '../common/common.dart';

part 'torrent_jobs.dart';
part 'torrent_review.dart';

bool get torrentsSupported => NativeClient.current == NativeClient.desktop && !StoreBuild.on;

PackPlugin? _installed(PluginRegistry registry) {
  if (!torrentsSupported) return null;
  for (final p in registry.plugins.whereType<PackPlugin>()) {
    if (p.pack.core != CoreFeature.torrents) continue;
    if (core.torrentAvailable(
      desktop: NativeClient.current == NativeClient.desktop, store: StoreBuild.on,
      reviewed: p.source == PluginSource.reviewed, paused: p.paused,
      version: p.pack.version,
      digest: p.digest, approval: p.approval == null ? null : jsonEncode(p.approval!.toJson()),
    )) {
      return p;
    }
  }
  return null;
}

bool torrentsEnabled(AppState app) {
  final registry = PluginRegistry.instance;
  final plugin = _installed(registry);
  return plugin != null && registry.isOn(plugin, AppStore(app));
}

String? get _owner {
  final address = Account.instance.address ?? phoneAccountHere()?.address;
  return address == null || address.isEmpty || address.length > 96 ? null : address;
}

class TorrentSettingsRow extends StatelessWidget implements PaneRow {
  const TorrentSettingsRow({super.key});

  @override
  Widget build(BuildContext context) => SettingRow(
    key: const ValueKey('torrent-settings'),
    icon: AppIcon(Lucide.magnet, size: 18),
    label: 'Open transfers',
    disabled: !torrentsSupported,
    hint: torrentsSupported ? null : const Tr('Use a Mac, Windows or Linux computer.'),
    onPress: () => openTorrents(context),
  );
}

Future<void> openTorrents(
  BuildContext context, {
  String? magnet,
  String? torrentPath,
  String? sourcePath,
  String? sourceName,
  List<TorrentSource>? sourceFiles,
  VoiceChannel? space,
  String? folder,
}) async {
  final app = AppState.of(context);
  final registry = PluginRegistry.instance;
  final plugin = _installed(registry);
  if (!torrentsSupported) {
    toast(context, 'Open this on a Mac, Windows or Linux computer.'.t);
    return;
  }
  if (plugin == null) {
    toast(context, 'Install the reviewed Torrents plugin to manage transfers.'.t);
    return;
  }
  final owner = _owner;
  if (owner == null) {
    toast(context, _failure('account'));
    return;
  }
  if (!torrentsEnabled(app)) {
    await showChoices(context, title: 'Turn on Torrents by Uplink?', choices: [
      Choice('Turn on for this computer', Lucide.magnet, () {
        if (context.mounted && _owner == owner && identical(registry, PluginRegistry.instance) && identical(plugin, _installed(registry))) {
          registry.setOn(plugin, AppStore(app), true);
        }
      }, hint: 'You will be asked before contacting peers.'),
    ]);
  }
  if (!context.mounted || _owner != owner || !torrentsEnabled(app)) return;
  final session = TorrentSession.forApp(app, owner);
  await push<void>(context, (_) => TorrentsPage(
    session: session, magnet: magnet, torrentPath: torrentPath, sourcePath: sourcePath, sourceName: sourceName, sourceFiles: sourceFiles,
    destination: space == null ? null : TorrentDestination(space, folder),
  ));
}

/// A completed staged download still needs an explicit Upload, including
/// after restart. Do not save a space seed, permission or upload approval.
class TorrentSession extends ChangeNotifier {
  TorrentSession(this.transfers, this.workspace, {
    this.targets, this.prefs = PluginPrefs.none, this.pickFile = _file,
    Future<String?> Function(String prompt)? pickFolder, FolderPickerHost? folderHost,
  }) : pickFolder = pickFolder ?? ((prompt) => pickSyncFolder('Torrents', prompt, folderHost)) {
    transfers.addListener(_changed);
  }

  final TorrentTransfers transfers;
  final Directory workspace;
  final TorrentTargets? targets;
  final PluginPrefs prefs;
  final Future<String?> Function(String prompt) pickFolder;
  final Future<String?> Function() pickFile;
  final destinations = <String, TorrentDestination>{};
  final sent = <String>{};
  final busy = <String>{};
  final _restored = <String>{};

  static Future<String?> _file() async => (await FilePlatform.pickPaths(most: 1)).firstOrNull;

  static ({AppState app, String owner, TorrentSession session})? _current;

  static TorrentSession forApp(AppState app, String owner, {TorrentWorker Function(String) createWorker = DesktopTorrentWorker.new}) {
    final previous = _current;
    if (previous != null) {
      if (identical(previous.app, app) && previous.owner == owner && previous.session.transfers.active) return previous.session;
      previous.session.transfers.close();
    }
    final registry = PluginRegistry.instance;
    final plugin = _installed(registry);
    if (plugin == null || !registry.isOn(plugin, AppStore(app))) throw StateError('Torrents unavailable');
    final account = Account.instance;
    final local = account.address;
    final workspace = torrentWorkspace(owner);
    final transfers = TorrentTransfers(
      createWorker(owner),
      watch: [app, registry, account],
      allowed: () => identical(account, Account.instance) && account.address == local && identical(registry, PluginRegistry.instance) &&
          identical(plugin, _installed(registry)) && registry.isOn(plugin, AppStore(app)) && _owner == owner,
    );
    final session = TorrentSession(transfers, workspace, targets: TorrentTargets(workspace), prefs: registry.prefsOf(plugin, AppStore(app)));
    _current = (app: app, owner: owner, session: session);
    return session;
  }

  void _changed() {
    if (!transfers.active) {
      destinations.clear();
      sent.clear();
      transfers.removeListener(_changed);
      if (identical(_current?.session, this)) _current = null;
      return;
    }
    if (targets == null) return;
    for (final job in transfers.jobs) {
      if (job.staged && _restored.add(job.id)) unawaited(_restore(job.id));
    }
  }

  Future<void> _restore(String id) async {
    final previous = await targets!.restore(id);
    if (previous == null || !transfers.active || destinations.containsKey(id)) return;
    if (transfers.jobs.any((job) => job.id == id && job.staged)) {
      destinations[id] = previous;
      notifyListeners();
    }
  }

  Future<void> select(String id, TorrentDestination destination) async {
    if (!transfers.active) throw const TorrentFailure('disabled');
    destinations[id] = destination;
    notifyListeners();
    await targets?.save(id, destination);
  }
}

/// Embedded alongside the ordinary Files queue. Restoring the worker only
/// lists local state. Interrupted jobs stay paused until Resume is pressed.
class TorrentQueue extends StatelessWidget {
  const TorrentQueue({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context);
    if (!torrentsEnabled(app)) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Account.instance,
      builder: (context, _) {
        final owner = _owner;
        if (owner == null) return const SizedBox.shrink();
        final transfers = TorrentSession.forApp(app, owner).transfers;
        if (!transfers.loaded) unawaited(transfers.refresh());
        return ListenableBuilder(
          listenable: transfers,
          builder: (context, _) {
            if (!transfers.active || transfers.jobs.isEmpty) return const SizedBox.shrink();
            return TorrentQueueSummary(jobs: transfers.jobs, onOpen: () => openTorrents(context));
          },
        );
      },
    );
  }
}

String _failure(String? code) => switch (code) {
  'account' => 'Sign in on this computer to manage torrents.'.t,
  'disabled' => 'Torrents stopped. Check the plugin and your account.'.t,
  'invalid' => 'Choose a valid .torrent file or magnet link.'.t,
  'unsafePath' => 'Unsafe file name, path or link. Choose a different source or destination.'.t,
  'unsupported' => 'Choose a public v1 torrent. Private trackers are unsupported.'.t,
  'tooLarge' => 'Choose up to 4,096 files with at most 8 MiB of torrent metadata.'.t,
  'missing' => 'The file or review is no longer available. Open it again.'.t,
  'changed' => 'A selected file changed during review. Choose the files again.'.t,
  'folder' => 'Could not preserve these folders. Choose a shallower folder or save locally.'.t,
  'conflict' => 'A file with this name already exists. Choose another name or folder.'.t,
  'noSpace' => 'There is not enough free space for this transfer.'.t,
  'permission' => 'You can no longer add files here. Choose another folder.'.t,
  'consent' => 'Allow the connection before contacting peers.'.t,
  'busy' => 'This transfer is already running.'.t,
  'network' => 'Could not reach peers. Check your connection and try again.'.t,
  'storage' => 'Could not read or save the files. Check the folder and free space.'.t,
  'worker' => 'Could not reach the torrent helper. Check this Uplink installation.'.t,
  _ => 'The transfer failed. Try again.'.t,
};

class TorrentsPage extends StatelessWidget {
  const TorrentsPage({
    super.key, required this.session, this.magnet, this.torrentPath, this.sourcePath, this.sourceName, this.sourceFiles, this.destination,
  });

  final TorrentSession session;
  final String? magnet, torrentPath, sourcePath, sourceName;
  final List<TorrentSource>? sourceFiles;
  final TorrentDestination? destination;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.transfers,
    child: _Review(page: this),
    builder: (context, child) => session.transfers.active
        ? child!
        : GhostPage(title: 'Torrents'.t, body: SettingsCallout(child: Text(_failure('disabled')))),
  );
}
