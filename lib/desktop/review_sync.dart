import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart';

import '../standalone/chats.dart';
import '../standalone/store_files.dart';

/// A one-shot cold start. Run before opening the stores, so no running helper
/// or debounced writer can put the old lists back into the new session.
class ReviewSync {
  ReviewSync(this.profile);

  final Directory profile;
  File get _request => File('${profile.path}/.review-resync');
  File get _monitor => File('${profile.path}/.review-monitor');
  bool _restarting = false;
  bool watching = false;
  bool roomsOnly = false;
  String? error;

  Future<void> request(Future<bool> Function() restart, {bool roomsOnly = false}) async {
    if (_restarting) return;
    _restarting = true;
    try {
      await _request.writeAsString(deskReviewRequest(roomsOnly), flush: true);
      // On success the desktop restart flushes preferences and exits.
      if (await restart()) return;
      throw StateError('Review did not restart');
    } catch (_) {
      if (await _request.exists()) await _request.delete();
      rethrow;
    } finally {
      _restarting = false;
    }
  }

  // A second desktop launch can interrupt startup. Resume the observer
  // briefly, without ever replaying the destructive request.
  Future<void> dismissMonitor() async {
    try {
      if (await _monitor.exists()) await _monitor.delete();
    } on FileSystemException {
      // The marker expires on its own.
    }
  }

  Future<void> prepare(Future<Directory?> Function() spaceDirectory) async {
    if (!await _request.exists()) {
      final stat = await _monitor.stat();
      if (stat.type == FileSystemEntityType.file) {
        final age = DateTime.now().difference(stat.modified);
        watching = deskReviewWatching(age.inMicroseconds);
        if (!watching) await dismissMonitor();
      }
      return;
    }
    try {
      final mode = await _request.readAsString();
      await _request.delete();
      roomsOnly = deskReviewMode(mode) ?? (throw StateError('Unknown Review reset'));
      final spaces = await spaceDirectory();
      if (spaces == null || !deskReviewPaths(profile.path, spaces.path)) {
        throw StateError('No isolated Review space cache');
      }
      await _reset(spaces);
      watching = true;
    } catch (_) {
      error = 'Could not clear the Review caches. Check the local profile and available disk space.';
      return;
    }
    try {
      await _monitor.create();
      await _monitor.setLastModified(DateTime.now());
    } on FileSystemException {
      // This launch can still measure the sync.
    }
  }

  /// Manual recovery if the relay can't supply an account list. Only the
  /// newest reset of this same installation may supply memberships. Never
  /// replace the running profile or put its room history back.
  Future<List<Object?>> savedMemberships(String account, String device) async {
    final prefix = deskReviewBackup(profile: profile.path, account: account, device: device);
    if (prefix == null) return const [];
    final entries = <DeskReviewDirectory>[];
    await for (final dir in profile.list(followLinks: false)) {
      if (dir is Directory && dir.path.startsWith(prefix)) {
        entries.add((path: dir.path, modified: (await dir.stat()).modified.microsecondsSinceEpoch));
      }
    }
    final latest = deskReviewLatest(entries);
    if (latest == null) return const [];
    final file = File('$latest/standalone.json');
    if (await FileSystemEntity.type(file.path, followLinks: false) != FileSystemEntityType.file) return const [];
    final members = await deskReviewMemberships(text: await file.readAsString(), account: account, device: device);
    if (members == null) throw const FormatException('Invalid saved Review memberships');
    return jsonDecode(members) as List;
  }

  Future<void> _reset(Directory spaces) async {
    final local = Directory('${profile.path}/standalone');
    final store = StandaloneFiles(local, keychain: false);
    final raw = await store.readState();
    if (raw == null) throw StateError('No local profile');
    final input = await deskReviewInput(raw);
    if (input == null) throw StateError('No account to restore');
    final marks = input.overlays ? await store.readBeside('marks') : null;
    final activity = input.overlays ? await store.readBeside('activity') : null;
    Uint8List? kept;
    if (!roomsOnly) {
      final chats = UsernameChats(buddies: () => const []);
      await chats.open(
        file: store.chatsFile,
        oldForm: store.oldChatsFile,
        record: input.legacy ? utf8.encode(raw) : null,
        unreadable: () => throw const FormatException('Conversations that make no sense'),
      );
      try {
        kept = await chats.oldForm();
      } finally {
        await chats.close();
      }
    }
    final plan = await deskReviewOutput(text: raw, rooms: roomsOnly, marks: marks, activity: activity, chats: kept);
    if (plan == null) throw const FormatException('Invalid Review profile');
    final recovery = await profile.createTemp('before-resync-');
    await File('${local.path}/standalone.json').copy('${recovery.path}/standalone.json');
    final undo = <int, Future<void> Function()>{};
    try {
      for (final (slot, move) in plan.writes.indexed) {
        switch (move.action) {
          case DeskReviewAction.service:
            final name = move.service!;
            final file = File('${profile.path}/$name/chats.json');
            if (!await file.exists()) continue;
            final old = await file.rename('${recovery.path}/$name-chats.json');
            undo[slot] = () => old.rename(file.path);
          case DeskReviewAction.spaces:
            if (!await spaces.exists()) continue;
            final old = await spaces.rename('${recovery.path}/spaces');
            undo[slot] = () => old.rename(spaces.path);
          case DeskReviewAction.current:
          case DeskReviewAction.legacy:
            final file = File(move.action == DeskReviewAction.current ? store.chatsFile : store.oldChatsFile);
            if (!await file.exists()) continue;
            final old = await file.rename('${recovery.path}/${file.uri.pathSegments.last}');
            undo[slot] = () => old.rename(file.path);
          case DeskReviewAction.trim:
            final file = File(store.chatsFile);
            if (!await file.exists()) continue;
            // Closing the database checkpoints the file before the copy.
            final chats = UsernameChats(buddies: () => const []);
            await chats.open(file: store.chatsFile);
            await chats.close();
            final old = await file.copy('${recovery.path}/${file.uri.pathSegments.last}');
            undo[slot] = () => old.copy(store.chatsFile);
            await chats.open(file: store.chatsFile);
            try {
              await chats.seat.spaces.roomsForget();
            } finally {
              await chats.close();
            }
          case DeskReviewAction.commit:
            await store.writeState(plan.text);
        }
      }
    } catch (_) {
      for (final slot in plan.rollback) {
        await undo[slot]?.call();
      }
      rethrow;
    }
    await store.removeBeside().catchError((_) {});
  }

}
