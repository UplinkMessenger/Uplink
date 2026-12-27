import 'dart:io' show File, FileSystemException;

import '../analytics/analytics.dart';
import '../files/file_platform.dart' show PickedFile;
import '../files/files_store.dart';
import '../me/me.dart' show Me;
import 'package:uplink_core/uplink_core.dart' as core;
import '../platform_info.dart';
import '../sms.dart';
import '../files/chat_uploads.dart' show OutgoingFile;
import 'buddies.dart';
import 'file_card.dart';
import 'friends.dart';

/// Why pictures or files to a friend did not go, in words to show: "… is on another relay …".
class FriendFilesRefused implements Exception {
  const FriendFilesRefused(this.why);
  final String why;
  @override
  String toString() => why;
}

Future<void> _discardCopies(Iterable<String> copies) async {
  for (final path in copies) {
    try {
      await File(path).delete();
    } on FileSystemException {
      // Do not let one absent or locked copy hide a failure or block cleanup.
    }
  }
}

/// Private copies of phone picks must survive retries, but desktop originals
/// belong to the person who selected them and are never removed.
class FriendFileCopies {
  final _owned = <String>{};

  void track(Iterable<PickedFile> picked) {
    _owned.addAll([for (final file in picked) if (file.owned) file.path]);
  }

  Future<void> discard(Iterable<String> paths) {
    // The live draft may change while the first file is being deleted.
    return _discardCopies(paths.where(_owned.remove).toList());
  }
}

({Buddy? friend, String? refused}) _friendAt(String address) {
  final buddies = Buddies.instance;
  final shown = buddies.shownFriends;
  final target = core.friendFileTarget(address, [for (final b in shown) (username: b.username, beyond: buddies.beyond(b))]);
  if (target == null) return (friend: null, refused: null);
  final friend = shown[target.index];
  return (friend: friend, refused: target.allowed ? null : friend.shown);
}

/// A username can start referring to a different account during an upload.
({String? sender, String? recipient}) friendDestination(String address) =>
    (sender: Buddies.instance.me?.id, recipient: _friendAt(address).friend?.id);

/// Sends the files at [picks] to the friend by username [address] ("@name"), as a conversation with them sends them
/// (lib/ui/chat/thread.dart; lib/friends/file_card.dart): put up sealed in the account's space of files sent to friends, and
/// a card sent that says where they are. One person's chats put together send the same way (lib/inbox/merged_chats.dart).
/// Throws [FriendFilesRefused] with the reason where nothing could go.
Future<void> sendFilesToFriend(String address, List<String> picks) async {
  // A linked composer can hold more files than fit on one friend card.
  // Reject the whole selection before any uploads so nothing disappears.
  final selection = core.filesPicks(paths: picks, sizes: const [], windows: PlatformInfo.isWindows, assistant: false, drop: false);
  if (selection.problem == 'many') {
    throw FriendFilesRefused('Up to ${FileCard.mostFiles} files go with one message.');
  }
  final recipient = _friendAt(address);
  final destination = (sender: Buddies.instance.me?.id, recipient: recipient.friend?.id);
  Analytics.instance.capture(UsageEvent.fileShared, {'chat': 'friend', 'count': picks.length});
  // The files are kept on the box for every one of Uplink's relays (FilesStore, sharedHubFor), so a friend on any of
  // them fetches them there; one on a relay beyond Uplink's would ask their own, which doesn't have them.
  if (recipient.refused case final name?) {
    throw FriendFilesRefused('$name is on another relay. Pictures and files can only be sent to friends on yours for now');
  }
  final mineKey = await Me.instance.mineKey();
  if (mineKey == null) throw const FriendFilesRefused('pictures and files to a friend need an Uplink account on this device');
  final seed = FileCard.seedOf(mineKey);
  final channel = FileCard.channelOf(seed);
  void checkDestination() {
    final current = friendDestination(address);
    if (!core.filesSameTarget(sender: destination.sender, recipient: destination.recipient, nowSender: current.sender, nowRecipient: current.recipient)) {
      throw const FriendFilesRefused('The account or friend changed. Choose the files again.');
    }
  }

  final out = <OutgoingFile>[];
  final files = <SpaceFile>[];
  // Each content URI produces a private copy. It belongs to the picker until
  // the transfer takes it, including while other files are being prepared.
  final unclaimed = <String>{};
  try {
    for (final pick in selection.picks) {
      if (pick.copy) {
        final kept = await Sms.instance.keepFile(pick.path);
        unclaimed.add(kept.path);
        out.add(OutgoingFile(path: kept.path, name: kept.name, size: kept.size, mime: FileKind.mimeOf(kept.name), owned: true));
      } else {
        out.add(OutgoingFile(path: pick.path, name: pick.name, size: await File(pick.path).length(), mime: pick.mime));
      }
    }
    if (out.isEmpty) throw const FriendFilesRefused('there was nothing to send');
    for (final f in out) {
      checkDestination();
      final transfer = FilesStore.instance.uploadForChat(channel, f, byName: Me.instance.username ?? '', thumbMost: selection.thumb, moved: () {});
      if (f.owned) unclaimed.remove(f.path);
      files.add(await transfer);
    }
  } finally {
    if (unclaimed.isNotEmpty) await _discardCopies(unclaimed);
  }
  checkDestination();
  final card = FileCard(seed: seed, files: files);
  if (!await Friends.instance.sendText(address, card.words)) {
    throw FriendFilesRefused(Friends.instance.lastRefusal ?? 'no connection. A friend by username is reached over the internet, through the relay');
  }
}
