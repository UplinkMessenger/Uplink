/// Files destinations stay in Uplink. The worker receives a staging request
/// with no space name, key, chat id or instruction to upload.
library;

import 'dart:convert';
import 'dart:io';

import '../desktop/private_file_writer.dart';
import '../files/drive.dart';
import '../files/files_store.dart';
import '../platform_info.dart';
import '../voice/channels.dart';
import '../voice/voice.dart';
import 'transfers.dart';

/// A selection is a capability for the account that made it, not just a
/// folder string that another signed-in user could accidentally inherit.
class TorrentDestination {
  TorrentDestination(this.channel, this.folder)
      : _store = FilesStore.instance,
        _permitted = FilesStore.instance.uploadPermission(channel);

  final VoiceChannel channel;
  final String? folder;
  final FilesStore _store;
  final bool Function() _permitted;

  bool get drive => Drive.isDrive(channel);
  String get label => [channel.name, ...SpaceFile.folderNames(folder)].join(' › ');
  bool get _current => identical(_store, FilesStore.instance) && _permitted() &&
      (drive || Voice.instance.channels.any((c) => c.seed == channel.seed));
  bool get allowed => _current && (folder == null || _store.of(channel).hasFolder(folder!));

  // Use the same canonical folder rules as a manual Files upload. Refuse to
  // silently shorten names or clip a deep path into a different directory.
  ({List<String> conflicts, Map<String?, List<int>> groups, Set<String> folders}) _layout(Iterable<String> paths) {
    final current = _store.of(channel);
    final seen = {
      for (final f in current.files.values) (f.folder?.toLowerCase(), f.name.toLowerCase()),
      for (final t in _store.transfers)
        if (t.up && t.space.seed == channel.seed) (t.folder?.toLowerCase(), t.name.toLowerCase()),
    };
    final folders = <String>{};
    final groups = <String?, List<int>>{};
    final conflicts = <String>[];
    for (final (index, path) in paths.indexed) {
      final parts = path.split('/');
      final name = parts.removeLast();
      if (name.isEmpty || name == '.' || name == '..' || SpaceFile.cleanName(name) != name) {
        throw const TorrentFailure('unsafePath');
      }
      var parent = folder;
      for (final part in parts) {
        final expected = parent == null ? part : '$parent/$part';
        if (part.isEmpty || part.contains('\\') || SpaceFile.joinFolder(parent, part) != expected) {
          throw const TorrentFailure('folder');
        }
        parent = expected;
        folders.add(expected);
      }
      if (!seen.add((parent?.toLowerCase(), name.toLowerCase()))) conflicts.add(path);
      (groups[parent] ??= []).add(index);
    }
    return (conflicts: conflicts, groups: groups, folders: folders);
  }

  List<String> conflicts(Iterable<String> paths) => _layout(paths).conflicts;

  Future<void> upload(TorrentTransfers transfers, TorrentJob job, Directory workspace) async {
    bool permitted() => transfers.active && allowed && job.canPublish && transfers.jobs.any((j) => j.id == job.id && j.canPublish);
    if (!transfers.active || !_current) throw const TorrentFailure('permission');
    if (drive && (await Drive.mine())?.seed != channel.seed) throw const TorrentFailure('permission');
    if (!transfers.active || !_current) throw const TorrentFailure('permission');
    final space = _store.of(channel);
    if (!space.ready) {
      await space.refresh();
      if (!space.ready) throw const TorrentFailure('network');
    }
    if (!permitted()) throw const TorrentFailure('permission');
    final layout = _layout(job.relativePaths);
    if (layout.conflicts.isNotEmpty) throw const TorrentFailure('conflict');
    // The worker can remove its private payload while the encrypted queue
    // is paused, or continue seeding it after the upload has finished.
    final copies = await copyTorrentFiles(workspace, job, permitted);
    try {
      final list = _store.of(channel);
      for (final path in layout.folders) {
        if (!permitted()) throw const TorrentFailure('permission');
        if (list.hasFolder(path)) continue;
        if (!_store.canFolder(channel)) throw const TorrentFailure('permission');
        await _store.newFolder(channel, SpaceFile.folderName(path), parent: SpaceFile.folderParent(path));
        if (!list.hasFolder(path)) throw const TorrentFailure('folder');
      }
      if (!permitted() || !layout.folders.every(list.hasFolder)) throw const TorrentFailure('permission');
      if (conflicts(job.relativePaths).isNotEmpty) throw const TorrentFailure('conflict');
    } catch (_) {
      await copies.directory.delete(recursive: true);
      rethrow;
    }
    for (final group in layout.groups.entries) {
      _store.upload(channel, [for (final index in group.value) copies.paths[index]], folder: group.key, owned: true);
    }
  }
}

Future<({Directory directory, List<String> paths})> copyTorrentFiles(Directory root, TorrentJob job, bool Function() allowed) async {
  if (!job.canPublish || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(job.id)) throw const TorrentFailure('unsafePath');
  final payload = Directory('${root.path}/jobs/${job.id}/payload');
  if (!allowed()) throw const TorrentFailure('permission');
  final sep = PlatformInfo.pathSeparator;
  final prefix = '${await payload.resolveSymbolicLinks()}$sep';
  final base = await root.resolveSymbolicLinks();
  if (prefix != '$base${sep}jobs$sep${job.id}${sep}payload$sep') throw const TorrentFailure('unsafePath');
  final output = await root.createTemp('upload-');
  try {
    await const PrivateFileWriter().ensurePrivateDir(output);
    final paths = <String>[];
    var total = 0;
    for (final (index, path) in job.paths.indexed) {
      if (!allowed()) throw const TorrentFailure('permission');
      final source = File(path);
      if (!source.isAbsolute || await FileSystemEntity.type(path, followLinks: false) != FileSystemEntityType.file) {
        throw const TorrentFailure('unsafePath');
      }
      final actual = await source.resolveSymbolicLinks();
      final relative = job.relativePaths[index].replaceAll('/', sep);
      if (actual != '${prefix}content$sep$relative' &&
          (relative.contains(sep) || (actual != '${prefix}renamed$sep$relative' && actual != '$prefix$relative'))) {
        throw const TorrentFailure('unsafePath');
      }
      final before = await source.stat();
      final name = SpaceFile.cleanName(torrentLeaf(path));
      if (name != torrentLeaf(job.relativePaths[index])) throw const TorrentFailure('unsafePath');
      final dir = await Directory('${output.path}/$index').create();
      final file = File('${dir.path}/$name');
      await file.create(exclusive: true);
      await source.copy(file.path);
      final after = await source.stat();
      if (before.size != after.size || before.modified != after.modified || await file.length() != before.size) {
        throw const TorrentFailure('changed');
      }
      total += before.size;
      paths.add(file.path);
    }
    if (total != job.bytes) throw const TorrentFailure('changed');
    if (!allowed()) throw const TorrentFailure('permission');
    return (directory: output, paths: paths);
  } catch (_) {
    await output.delete(recursive: true);
    rethrow;
  }
}

String torrentLeaf(String path) => path.split(RegExp(r'[/\\]')).last;

/// Stored beside the worker's job so removing a job forgets the suggestion.
/// A room identifier is enough to find a current channel, never to reconstruct
/// one. No space key, access token or upload consent is written to disk.
class TorrentTargets {
  const TorrentTargets(this.workspace);
  final Directory workspace;

  Future<File> _file(String id) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id)) throw const TorrentFailure('unsafePath');
    final sep = PlatformInfo.pathSeparator;
    final base = await workspace.resolveSymbolicLinks();
    final expected = '$base${sep}jobs$sep$id';
    if (await Directory(expected).resolveSymbolicLinks() != expected) throw const TorrentFailure('unsafePath');
    return File('$expected${sep}files-target.json');
  }

  Future<void> save(String id, TorrentDestination target) async {
    final file = await _file(id);
    final encoded = jsonEncode({'room': target.channel.chatRoom, 'drive': target.drive, 'folder': target.folder});
    await const PrivateFileWriter().writePrivateFile(file, encoded, secureParent: false);
  }

  Future<TorrentDestination?> restore(String id) async {
    try {
      final file = await _file(id);
      if (await FileSystemEntity.type(file.path, followLinks: false) != FileSystemEntityType.file || await file.length() > 8192) return null;
      final saved = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final folder = saved['folder'] as String?;
      if (SpaceFile.cleanFolder(folder) != folder) return null;
      final channel = saved['drive'] == true
          ? await Drive.mine()
          : Voice.instance.channels.where((c) => c.kind == SpaceKind.files && c.chatRoom == saved['room']).firstOrNull;
      if (channel == null || channel.chatRoom != saved['room'] || Drive.isDrive(channel) != saved['drive']) return null;
      final target = TorrentDestination(channel, folder);
      return target._current && (!target._store.of(channel).ready || target.allowed) ? target : null;
    } on Object {
      // Deleted or unreadable suggestions require choosing the folder again.
      return null;
    }
  }
}
