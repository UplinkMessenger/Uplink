import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../l10n/words.dart';
import '../../ui/common/common.dart';
import '../../ui/plugins_page/torrents.dart' show openTorrents;
import '../../voice/voice.dart' show VoiceChannel;
import '../files_store.dart';

void offerDirectFile(BuildContext context, VoiceChannel c, SpaceFile f, FilesStore store, {bool includeMembers = false}) {
  Future<void> offer(Duration lifetime, int rate) async {
    final messages = GlacierToast.of(context);
    messages.toast(message: Text('Preparing ${f.name}…'));
    try {
      await store.keepDirect(c, f, forHowLong: lifetime, bytesPerSecond: rate, includeMembers: includeMembers);
      if (context.mounted) messages.toast(message: Text(includeMembers ? 'Available to members with file access.'.t : 'Available to your other devices.'.t), tone: GlacierToastTone.success);
    } on FilesError catch (e) {
      if (context.mounted && core.filesActionError(e.status)) {
        messages.toast(message: Text(e.message), tone: GlacierToastTone.danger);
      }
    }
  }

  final title = includeMembers
      ? 'Friends and other members who already have access can get encrypted parts while Uplink is open. Peers may see your IP address. The relay can see you join a temporary room.'.t
      : 'Only your paired devices can fetch this file while Uplink is open. You can stop sharing from the file menu.'.t;
  showChoices(context, title: title, choices: [
    Choice('For one hour', Lucide.clock, () => offer(const Duration(hours: 1), 256 << 10), hint: 'Up to 256 KiB/s'),
    Choice('For 24 hours', Lucide.clock, () => offer(const Duration(hours: 24), 1 << 20), hint: 'Up to 1 MiB/s'),
  ]);
}

/// Snapshot the exact members of the folder menu. The Rust worker receives
/// components, never a destination path constructed from a space's names.
Future<void> exportTorrentFolder(BuildContext context, VoiceChannel c, String folder, FilesStore store, List<String> members) async {
  final space = store.of(c);
  final prefix = SpaceFile.folderNames(folder);
  final files = [for (final id in members) space.files[id]];
  final sources = <({String path, List<String> components})>[];
  final messages = GlacierToast.of(context);
  messages.toast(message: Text('Preparing ${SpaceFile.folderName(folder)}…'));
  try {
    for (final file in files) {
      if (!context.mounted || !identical(store, FilesStore.instance)) return;
      if (file == null || space.files[file.id] != file) throw FilesError.issue(core.FileIssue.missing);
      final path = await store.fetch(c, file);
      final parts = SpaceFile.folderNames(file.folder);
      if (!listEquals(parts.take(prefix.length).toList(), prefix)) throw FilesError.issue(core.FileIssue.missing);
      sources.add((path: path, components: [...parts.skip(prefix.length), file.name]));
    }
    if (!context.mounted || !identical(store, FilesStore.instance)) return;
    await openTorrents(context, sourceFiles: sources, sourceName: SpaceFile.folderName(folder));
  } on FilesError catch (e) {
    if (context.mounted) messages.toast(message: Text(e.message), tone: GlacierToastTone.danger);
  }
}
