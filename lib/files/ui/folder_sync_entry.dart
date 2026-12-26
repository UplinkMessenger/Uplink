/// "Sync a folder" in My files and in a Files space on a computer (GMFB-38: "Sync a folder on your computer with a
/// drive"): the asking for the folder, then its path, what the sync is doing, and Stop syncing. The rules are
/// lib/files/folder_sync.dart's; this is the way in and the words.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../desktop/windows_programs.dart';
import '../folder_sync.dart';
import '../../kit/settings_kit.dart';
import '../../platform_info.dart';
import '../../ui/common/common.dart';
import '../../l10n/words.dart';
import 'file_actions.dart' show FileDialog, FilePill;

typedef FolderPickerHost = ({String? system, Future<ProcessResult> Function(String, List<String>) run});

/// The computer's own "choose a folder", asked of the system with nothing new built into the app: the Mac's
/// (`choose folder` through osascript), Windows' folder dialog (through PowerShell), and GNOME's zenity or KDE's
/// kdialog on Linux. The path chosen; null where it was put away or there is no chooser.
Future<String?> pickSyncFolder([String drive = 'My files', String? prompt, FolderPickerHost? host]) async {
  final system = host?.system ?? PlatformInfo.operatingSystem;
  // Into a script's and a command's quoted words, and a space's name is whatever its owner wrote: letters, digits
  // and a few marks only, so nothing in it can end the quoted words. [prompt]: what to ask in place of syncing (the
  // Claude chat's code folder).
  final words = (prompt ?? 'Choose a folder to sync with $drive').replaceAll(RegExp(r'[^\p{L}\p{N} ._-]', unicode: true), ' ').trim();
  final tries = <(String, List<String>)>[
    if (system == 'macos') ('osascript', ['-e', 'POSIX path of (choose folder with prompt "$words")']),
    if (system == 'windows')
      (
        windowsPowerShell,
        [
          '-NoProfile',
          '-STA',
          '-Command',
          "[Console]::OutputEncoding = [Text.Encoding]::UTF8; Add-Type -AssemblyName System.Windows.Forms; \$d = New-Object System.Windows.Forms.FolderBrowserDialog; \$d.Description = '$words'; \$d.ShowNewFolderButton = \$true; if (\$d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { [Console]::Out.Write(\$d.SelectedPath) }",
        ]
      ),
    if (system == 'linux') ...[
      ('zenity', ['--file-selection', '--directory', '--title=$words']),
      ('kdialog', ['--getexistingdirectory', PlatformInfo.environment['HOME'] ?? '.', '--title', words]),
    ],
  ];
  for (final (tool, args) in tries) {
    try {
      final r = host == null ? await Process.run(tool, args, stdoutEncoding: utf8) : await host.run(tool, args);
      if (r.exitCode != 0) return null;
      // Strip the dialog's line ending only. Spaces can be part of a folder name.
      final path = '${r.stdout}'.replaceFirst(RegExp(r'\r?\n$'), '');
      return path.isEmpty ? null : path;
    } on ProcessException {
      // Not installed: the next.
      continue;
    } catch (_) {
      return null;
    }
  }
  return null;
}

bool _choosing = false;

/// Says what a sync does to the files on both sides, then asks for the folder to keep in step with [sync]'s drive:
/// it starts as soon as one is chosen. [pick] chooses it, the system's own where null (a test gives its own).
Future<void> chooseSyncFolder(BuildContext context, FolderSync sync, {Future<String?> Function()? pick}) {
  Future<void> choose() async {
    if (_choosing) return;
    _choosing = true;
    try {
      final path = await (pick == null ? pickSyncFolder(sync.driveName) : pick());
      // Another space may have been opened meanwhile.
      if (path == null || !context.mounted) return;
      final why = sync.choose(path);
      if (why != null) toast(context, why);
    } finally {
      _choosing = false;
    }
  }

  final rules = 'New, changed and removed files go both ways. A changed file replaces the older one in {name}. A file removed from {name} is moved into the hidden folder {folder} on this computer, never deleted. When many would be removed at once, you are asked first.'.tf({'name': sync.driveName, 'folder': FolderSyncEngine.binName});
  return showPanel<void>(
    context,
    (dialog) => FileDialog(
      title: 'Sync a folder',
      // A space's folder is everyone's in the space: said before a folder is chosen (GMFB-38).
      words: sync.space == null ? rules : '${'Everyone in the space gets what is in the folder.'.t} $rules',
      action: FilePill(
        key: const ValueKey('folder-sync-pick'),
        label: 'Choose a folder',
        icon: Lucide.folderInput,
        strong: true,
        onPressed: () {
          Navigator.of(dialog).pop();
          unawaited(choose());
        },
      ),
    ),
  );
}

/// The folder in step with My files or a Files space, at the top of its page: its path, its state line and Stop
/// syncing. Nothing where no folder is chosen ([chooseSyncFolder]).
class FolderSyncEntry extends StatefulWidget {
  const FolderSyncEntry({super.key, required this.sync});
  final FolderSync sync;

  @override
  State<FolderSyncEntry> createState() => _FolderSyncEntryState();
}

class _FolderSyncEntryState extends State<FolderSyncEntry> {
  @override
  void initState() {
    super.initState();
    widget.sync.load();
    // My files opened: a pass, where a folder is chosen.
    unawaited(widget.sync.pass());
  }

  @override
  void didUpdateWidget(FolderSyncEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.sync, widget.sync)) return;
    widget.sync.load();
    unawaited(widget.sync.pass());
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: widget.sync,
      builder: (context, _) {
        final root = widget.sync.root;
        if (root == null) return const SizedBox.shrink();
        final name = widget.sync.driveName;
        final quiet = pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'));
        // Too many files gone at once: asked, not done (GMFB-38).
        final here = widget.sync.heldHere.length, there = widget.sync.heldThere.length, held = here + there;
        return Padding(
          key: const ValueKey('folder-sync'),
          padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(1), t.space(3), t.space(2)),
          child: SettingsCallout(
            icon: const AppIcon(Lucide.folderInput, size: 18),
            action: RowAction(key: const ValueKey('folder-sync-stop'), onPress: widget.sync.stop, child: const Tr('Stop syncing')),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(root, key: const ValueKey('folder-sync-path'), maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(widget.sync.line.isEmpty ? (widget.sync.running ? 'Looking for changes' : 'Waiting to sync') : widget.sync.line, key: const ValueKey('folder-sync-line'), style: quiet),
              if (held > 0) ...[
                SizedBox(height: t.space(1)),
                Text(
                  [
                    if (here > 0) '$here ${here == 1 ? 'file is' : 'files are'} gone from this folder. Remove ${here == 1 ? 'it' : 'them'} from $name too?',
                    if (there > 0) '$there ${there == 1 ? 'file is' : 'files are'} gone from $name. Remove ${there == 1 ? 'it' : 'them'} from this folder too?',
                  ].join(' '),
                  key: const ValueKey('folder-sync-held'),
                ),
                SizedBox(height: t.space(1)),
                Wrap(spacing: t.space(2), runSpacing: t.space(1), children: [
                  RowAction(key: const ValueKey('folder-sync-remove-held'), onPress: () => unawaited(widget.sync.removeHeld()), child: Text(held == 1 ? 'Remove it' : 'Remove them')),
                  RowAction(key: const ValueKey('folder-sync-keep-held'), onPress: () => unawaited(widget.sync.keepHeld()), child: Text(held == 1 ? 'Keep it' : 'Keep them')),
                ]),
              ],
            ]),
          ),
        );
      },
    );
  }
}
