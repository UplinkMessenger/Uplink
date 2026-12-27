/// Sending what was written, one way for every chat of texts, of friends by username and of their groups. Where a message
/// goes, what follows each step on its way and why it did not go is the core's to say
/// (native/core/src/open_chat/going.rs); here each step is done.
library;

import 'package:flutter/services.dart' show PlatformException;
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_core/uplink_core.dart' show Asks, Going, NoWay, SendStep, Sender;

import '../friends/friend_files.dart';
import '../friends/friends.dart';
import '../friends/groups.dart';
import '../sms.dart';
import '../standalone/friend_directory.dart';

/// Why a message was not sent, and that in words for the person.
class NotSent implements Exception {
  const NotSent(this.why, this.said, {this.cause});

  /// The scheduler records the transport error as it was thrown. An interactive
  /// composer shows the shorter wording in [said].
  final Object? cause;
  final NoWay why;
  final String said;
  @override
  String toString() => said;
}

/// What went wrong, as the phone put it, without the wrapping a channel's error comes in.
String saidOf(Object e) => e is PlatformException ? (e.message ?? e.code) : '$e';

/// Sends [words] with [files] to these numbers and usernames. Throws [NotSent] where they did not go.
///
/// [friend]: whether the one they go to is a friend, for one person's chats put together. [thread]: the conversation they
/// are written in, and [wentTo] is told which one a text went into. [resend] sends a picture message that failed again, in
/// place of its words; [deleteOld] takes away the copy of any other that failed.
Future<void> sendTo(
  Asks asks,
  List<String> to,
  String words, {
  List<String> files = const [],
  bool friend = false,
  Going? plan,
  int? thread,
  void Function(int thread)? wentTo,
  Future<void> Function()? resend,
  Future<void> Function()? deleteOld,
}) async {
  final named = to.length == 1 && FriendDirectory.isUsername(to.first);
  final destination = named ? friendDestination(to.first) : null;
  bool same() => !named || friendDestination(to.first) == destination;
  String refusal(String otherwise) => Friends.instance.lastRefusal ?? otherwise;
  await _go(
    plan ?? core.sendToPeople(
      asks: asks,
      to: to,
      friend: friend,
      words: words.isNotEmpty,
      files: files.isNotEmpty || resend != null,
      from: !Sms.paired ? Sender.own : (Sms.ownNetwork ? Sender.pairedWithAccount : Sender.paired),
    ),
    {
      SendStep.friend: () => Friends.instance.sendText(to.first, words),
      SendStep.files: () => sendFilesToFriend(to.first, files).then((_) => true),
      SendStep.text: () async {
        final into = await Sms.instance.send(to, words, attachments: files, thread: thread);
        wentTo?.call(into);
        return true;
      },
      SendStep.resend: () => resend!().then((_) => true),
      SendStep.deleteOld: () => _done(deleteOld),
    },
    same: same,
    // A relay that refused them says why (their relay can't be reached from yours, or won't take them).
    says: (why) => switch (why) {
      NoWay.filesFromPhone => 'pictures and files go to a friend by username from the phone itself, or from a computer with an account of its own',
      NoWay.fromPhone => 'a friend by username is written to from the phone itself, or from a computer with an account of its own',
      NoWay.captionLeft when !same() => 'Files sent. The account or friend changed before the caption could be sent.',
      NoWay.captionLeft => 'the files went, the words did not: ${refusal('no connection')}',
      _ when asks == Asks.together => 'This Uplink friend cannot be reached',
      _ => refusal('no connection. A friend by username is reached over the internet, through the relay'),
    },
  );
}

/// Sends [words] to the group of friends [id]. [closed]: why nothing can be written there, where nothing can.
Future<void> sendToFriends(Asks asks, String id, String words, {Going? plan, String? closed, Future<void> Function()? deleteOld}) => _go(
  plan ?? core.sendToGroup(asks: asks, google: false, open: closed == null, words: words.isNotEmpty, files: false),
  {SendStep.friendGroup: () => Groups.instance.sendText(id, words), SendStep.deleteOld: () => _done(deleteOld)},
  says: (why) => why == NoWay.closed ? closed! : 'no connection. A group of friends needs the internet',
);

/// Sends [words] with [files] to the group of Google Messages that [thread] is.
Future<void> sendToGoogleGroup(Asks asks, int thread, String conv, String words, {Going? plan, List<String> files = const [], Future<void> Function()? deleteOld}) => _go(
  plan ?? core.sendToGroup(asks: asks, google: true, open: true, words: words.isNotEmpty, files: files.isNotEmpty),
  {
    SendStep.googleGroup: () => Sms.instance.sendGmGroup(thread, conv, words, attachments: files).then((_) => true),
    SendStep.deleteOld: () => _done(deleteOld),
  },
  says: (_) => gmGroupUnavailable,
);

Future<bool> _done(Future<void> Function()? step) async {
  await step?.call();
  return true;
}

/// Does the [steps] of a message on its way, one after another as the core says. [same]: whether it still goes to who it
/// was written to.
Future<void> _go(Going going, Map<SendStep, Future<bool> Function()> steps, {bool Function()? same, required String Function(NoWay why) says}) async {
  Object? error;
  for (var step = going.step; step != null; step = going.step) {
    bool? went;
    try {
      went = await steps[step]!();
    } catch (e) {
      error = e;
    }
    going = core.sendOn(going: going, went: went, same: same?.call() ?? true);
  }
  if (going.why case final why?) throw NotSent(why, error == null ? says(why) : saidOf(error), cause: error);
}
