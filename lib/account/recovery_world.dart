/// What a start over with new keys tells and copies on this install (lib/account/recovery.dart; docs/security/compromise-recovery.md,
/// sections 5 to 8): friends, circles, paired computers and My files.
library;

import 'dart:convert';
import 'package:uplink_core/uplink_core.dart' as rust;

import '../circles/circles.dart';
import '../files/drive.dart';
import '../files/files_store.dart';
import '../friends/buddies.dart';
import '../net/hub_carrier.dart' show NetSigner;
import '../net/move_statement.dart';
import '../net/net.dart';
import '../platform_info.dart';
import '../sms.dart';
import '../voice/voice.dart' show VoiceChannel;
import 'account.dart';

/// The app's own: Buddies, Circles, the phone's paired computers, and FilesStore.
class AppRecoveryWorld implements RecoveryWorld {
  AppRecoveryWorld({DriveFiles? files}) : _files = files;
  final DriveFiles? _files;

  @override
  Future<bool> ready() async => Buddies.instance.started && Circles.instance.signer != null;

  @override
  Future<void> wipeIdentityKeys() async {
    try {
      await Net.instance.board?.forget();
    } catch (_) {}
    try {
      await Circles.instance.keys.wipe();
    } catch (_) {}
  }

  @override
  Future<({int told, int of})> tellFriends(MoveStatement mv, Set<String> done) => Buddies.instance.tellMoved(mv, done);

  @override
  Future<({int told, int of})> tellCircles(NetSigner old, MoveStatement mv, Set<String> done) => Circles.instance.sayMoved(old, mv, done);

  @override
  Future<bool> forgetComputers() async {
    // A phone's pairings (the Android side keeps them): a copied computer's pairing key would be handed the new identity
    // at its next handover (section 7). Elsewhere there are none to forget here.
    if (!PlatformInfo.isAndroid || Sms.standalone) return true;
    try {
      for (final c in await Sms.instance.computers()) {
        await Sms.instance.unpairComputer(c.id);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> copyDrive(List<int> oldMine, List<int> newMine, Map<String, Object?> kept) =>
      DriveMove(_files ?? StoreDriveFiles()).turn(Drive.channelOf(oldMine), Drive.channelOf(newMine), kept);
}

/// One file of a drive, as copying it needs.
typedef DriveFile = ({String id, String name, String? folder, int size});

/// A drive's files, as [DriveMove] reads and writes them: FilesStore's ([StoreDriveFiles]), or a test's.
abstract class DriveFiles {
  /// [c]'s files and folders as the relay has them now; null where it couldn't be read.
  Future<({List<DriveFile> files, Set<String> folders})?> read(VoiceChannel c);
  Future<bool> newFolder(VoiceChannel c, String path);

  /// [id] of [c] brought down to this device: its path; null where it couldn't be.
  Future<String?> fetch(VoiceChannel c, String id);

  /// The file at [path] put in the upload queue for [c]'s [folder] (kept across restarts).
  void upload(VoiceChannel c, String path, String? folder);
  Future<bool> delete(VoiceChannel c, String id);
}

/// Copying My files to the new words' drive (section 8): every folder made there, every file brought down and put in
/// the upload queue (resumable, as any upload is), and each file removed from the old drive once the new one lists a
/// file of its name, size and folder. A turn does what it can and says whether the old drive is empty.
class DriveMove {
  DriveMove(this.files);
  final DriveFiles files;

  /// [kept]: `q` the old files put in the queue, `gone` those removed from the old drive, `of` how many there were,
  /// `copied` how many are on the new drive, `done` once the old drive is empty.
  Future<bool> turn(VoiceChannel from, VoiceChannel to, Map<String, Object?> kept) async {
    final had = await files.read(from);
    final have = await files.read(to);
    if (had == null || have == null) return false;
    final before = jsonEncode(kept), old = (files: had.files, folders: had.folders.toList());
    final plan = rust.recoveryFiles(kept: before, old: old, next: (files: have.files, folders: have.folders.toList()));
    for (final folder in plan.folders) {
      await files.newFolder(to, folder);
    }
    final queued = <String>[], gone = <String>[];
    final folders = {for (final f in had.files) f.id: f.folder};
    for (final id in plan.copy) {
      final path = await files.fetch(from, id);
      if (path == null) continue;
      files.upload(to, path, folders[id]);
      queued.add(id);
    }
    for (final id in plan.delete) {
      if (await files.delete(from, id)) gone.add(id);
    }
    final result = rust.recoveryCopied(kept: before, old: old, queued: queued, gone: gone);
    kept..clear()..addAll((jsonDecode(result.kept) as Map).cast());
    return result.done;
  }
}

/// [DriveFiles] through the app's FilesStore.
class StoreDriveFiles implements DriveFiles {
  StoreDriveFiles([FilesStore? store]) : _store = store;
  final FilesStore? _store;
  FilesStore get store => _store ?? FilesStore.instance;

  @override
  Future<({List<DriveFile> files, Set<String> folders})?> read(VoiceChannel c) async {
    final s = store.of(c);
    await s.refresh();
    if (s.error != null || !s.ready) return null;
    return (files: [for (final f in s.files.values) (id: f.id, name: f.name, folder: f.folder, size: f.size)], folders: s.folders);
  }

  @override
  Future<bool> newFolder(VoiceChannel c, String path) {
    final i = path.lastIndexOf('/');
    return store.newFolder(c, i < 0 ? path : path.substring(i + 1), parent: i < 0 ? null : path.substring(0, i));
  }

  @override
  Future<String?> fetch(VoiceChannel c, String id) async {
    final f = store.of(c).files[id];
    if (f == null) return null;
    try {
      return await store.fetch(c, f);
    } catch (_) {
      return null;
    }
  }

  @override
  void upload(VoiceChannel c, String path, String? folder) => store.upload(c, [path], folder: folder, synced: true);

  @override
  Future<bool> delete(VoiceChannel c, String id) async {
    final f = store.of(c).files[id];
    return f == null ? true : store.delete(c, f);
  }
}
