import 'dart:convert';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart';

import '../standalone/bookkeeping.dart';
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
      await _request.writeAsString(roomsOnly ? 'rooms' : '1', flush: true);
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
        watching = !age.isNegative && age < const Duration(minutes: 2);
        if (!watching) await dismissMonitor();
      }
      return;
    }
    try {
      final mode = await _request.readAsString();
      await _request.delete();
      if (mode != '1' && mode != 'rooms') throw StateError('Unknown Review reset');
      roomsOnly = mode == 'rooms';
      final spaces = await spaceDirectory();
      if (!profile.path.endsWith('/Uplink Review') || spaces == null || !RegExp(r'/im\.satellite\.uplink\.review\.[^/]+/spaces$').hasMatch(spaces.path)) {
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

  /// Chat lists owned by the network helpers. Their sign-ins, encryption
  /// stores and downloads live separately. Signal's local history cannot be
  /// downloaded again from Signal.
  static const _services = ['discord', 'slack', 'messenger', 'instagram', 'twitter', 'matrix'];

  /// Manual recovery if the relay can't supply an account list. Only the
  /// newest reset of this same installation may supply memberships. Never
  /// replace the running profile or put its room history back.
  Future<List<Object?>> savedMemberships(String account, String device) async {
    if (account.isEmpty || device.isEmpty || !profile.path.endsWith('/Uplink Review')) return const [];
    Directory? latest;
    DateTime? newest;
    await for (final dir in profile.list(followLinks: false)) {
      if (dir is! Directory || !dir.path.startsWith('${profile.path}/before-resync-')) continue;
      final time = (await dir.stat()).modified;
      if (newest == null || time.isAfter(newest)) {
        latest = dir;
        newest = time;
      }
    }
    if (latest == null) return const [];
    final file = File('${latest.path}/standalone.json');
    if (await FileSystemEntity.type(file.path, followLinks: false) != FileSystemEntityType.file) return const [];
    final prefs = jsonDecode(await file.readAsString())['prefs'] as Map;
    if (prefs['acct_address'] != account || prefs['acct_device'] != device) return const [];
    return jsonDecode(prefs['circles'] as String? ?? '[]') as List;
  }

  Future<void> _reset(Directory spaces) async {
    final local = Directory('${profile.path}/standalone');
    final store = StandaloneFiles(local, keychain: false);
    final raw = await store.readState();
    if (raw == null) throw StateError('No local profile');
    final state = jsonDecode(raw) as Map<String, dynamic>;
    final prefs = state['prefs'] as Map<String, dynamic>;
    if ((prefs['acct_address'] as String? ?? '').isEmpty) throw StateError('No account to restore');
    // What is kept beside the record goes into it first, or what is cleared below would be put back from there. The
    // clean one says no revision, so nothing beside it is its own.
    final revision = state.remove('rev');
    for (final MapEntry(key: name, value: of) in Bookkeeping.files.entries) {
      final text = revision is String ? await store.readBeside(name) : null;
      if (text != null) prefs.addAll(Bookkeeping.read(text, revision, of) ?? const {});
    }
    if (!roomsOnly) {
      // The conversations, written into the record as the version before had them, for the core to begin anew from.
      final chats = UsernameChats(buddies: () => const []);
      await chats.open(
        file: store.chatsFile,
        oldForm: store.oldChatsFile,
        record: state.containsKey('threads') ? utf8.encode(raw) : null,
        unreadable: () => throw const FormatException('Conversations that make no sense'),
      );
      final kept = jsonDecode(utf8.decode(await chats.oldForm())) as Map;
      await chats.close();
      state
        ..remove('history')
        ..addAll({'next': kept['next'], 'threads': kept['threads']});
      // Preserve unsent or failed messages, drafts, and the next local row ID.
      final threads = state['threads'] as List;
      threads.removeWhere((thread) {
        final rows = thread['rows'] as List;
        rows.removeWhere((row) => row['s'] != 'sending' && row['s'] != 'failed');
        return rows.isEmpty && (thread['d'] as String? ?? '').isEmpty;
      });
      state['buddies'] = '[]';
    }
    prefs.removeWhere((key, _) => (!roomsOnly && _cached.contains(key)) || _roomPrefs.contains(key) || key.startsWith('hub_room_at|') || _roomData.hasMatch(key));
    final clean = jsonEncode(state);

    // The relay and other devices can have shorter histories than this Mac.
    // Keep the originals together inside the private Review profile.
    final recovery = await profile.createTemp('before-resync-');
    await File('${local.path}/standalone.json').copy('${recovery.path}/standalone.json');
    final undo = <Future<void> Function()>[];
    try {
      for (final name in roomsOnly ? const <String>[] : _services) {
        final file = File('${profile.path}/$name/chats.json');
        if (!await file.exists()) continue;
        final old = await file.rename('${recovery.path}/$name-chats.json');
        undo.add(() => old.rename(file.path));
      }
      if (await spaces.exists()) {
        final old = await spaces.rename('${recovery.path}/spaces');
        undo.add(() => old.rename(spaces.path));
      }
      for (final file in roomsOnly ? const <File>[] : [File(store.chatsFile), File(store.oldChatsFile)]) {
        if (!await file.exists()) continue;
        final old = await file.rename('${recovery.path}/${file.uri.pathSegments.last}');
        undo.add(() => old.rename(file.path));
      }
      if (roomsOnly && await File(store.chatsFile).exists()) {
        // The rooms are beside the conversations, which stay. The file is all of it only once it was opened and closed.
        final chats = UsernameChats(buddies: () => const []);
        await chats.open(file: store.chatsFile);
        await chats.close();
        final old = await File(store.chatsFile).copy('${recovery.path}/${File(store.chatsFile).uri.pathSegments.last}');
        undo.add(() => old.copy(store.chatsFile));
        await chats.open(file: store.chatsFile);
        await chats.seat.spaces.roomsForget();
        await chats.close();
      }
      // Atomic rename is last. On failure the original profile is still active.
      await store.writeState(clean);
    } catch (_) {
      for (final restore in undo.reversed) {
        await restore();
      }
      rethrow;
    }
    await store.removeBeside().catchError((_) {});
  }

  // Keep identity, device keys, leave/block markers, pending copies, drafts
  // and sign-ins. Reset both the initial history request and catch-up cursors.
  static final _roomData = RegExp(r'^hangout_.+_(?:m|r|v|about|pin)$');
  static const _roomPrefs = {'circles_seen', 'circles_last_join', 'circles_joins', 'circles_system', 'voice_seen'};
  static const _cached = {
    'acct_taken',
    'desktop_initial_sync',
    'circles',
    'circles_was',
    'circles_joined_at',
    'circles_joined',
    'circle_invites',
    'voice_read',
    'voice_channels',
    'history_n',
    'history_done',
    'history_tries',
    'history_last',
    'history_note',
    'history_empty',
    'history_partial',
    'since_last',
    'since_by',
    'since_asks',
    'since_done',
  };
}
