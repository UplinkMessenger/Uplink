import '../notes/notes_doc.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../claude/claude_network.dart';
import '../account/account.dart';
import '../account/shared_choices.dart';
import '../account/shared_parts.dart';
import '../account/strangers.dart';
import '../ai/summary_sync.dart';
import '../net/moves.dart';
import '../app/app_seen.dart';
import '../app_core.dart';
import '../app_state.dart';
import '../platform_info.dart';
import '../plugins/portable_sync.dart' show PortableTopic;
import '../chat/snooze.dart';
import '../sms.dart' show Sms;
import '../circles/circles.dart';
import '../circles/relay_offers.dart';
import '../l10n/words.dart';
import '../standalone/chats.dart';
import 'buddies.dart';
import 'friends.dart';
import 'groups.dart';
import '../me/me.dart';
import '../net/auto_relay.dart';
import '../relay_host/remote_relay.dart';
import '../net/circle_fallback.dart';
import '../net/net.dart';
import '../chat/scheduled.dart';
import '../inbox/code_on_computer.dart';
import '../inbox/telegram_approval.dart';
import '../voice/channels.dart';

/// The app's own network, started where it runs here rather than on a paired phone: on the Android phone, on an
/// iPhone of its own, and on a computer with no phone linked.
///
/// The routes to other phones (lib/net/net.dart), friends reached by them, groups, voice and the circles that ride
/// it, in that order; the accounts linked and the handles watched for (Settings › Me); and friends by username, heard
/// over the hub while any are kept or there is a username of one's own.
/// On a computer paired with a phone that has handed over its identity (lib/desktop/own_calls.dart): the routes, the
/// directory and friends by username run here, beside the phone, under the same identity; texts stay the phone's, and
/// voice and circles are started as a paired computer's (lib/desktop/main.dart).
Future<void> startOwnFriends(AppState app) {
  SummarySync.instance.start(app);
  // Notes, the one note on every device of the account (lib/notes/notes_doc.dart).
  NotesDoc.startApp(app);
  // What the core keeps the same on every device: the rail's order and folders (native/core/src/rail.rs). Friends are in it
  // too, from before the routes bring anything of theirs.
  Buddies.instance.sitIn(AppCore.of(app)..start());
  // Telegram on a phone, let in by a device of the account that is signed in (lib/inbox/telegram_approval.dart).
  TelegramApproval.startApp(app);
  // A linking code the phone can't scan off its own screen, on the account's computer (lib/inbox/code_on_computer.dart).
  CodeOnComputer.startApp();
  // The Claude chat (lib/claude/claude_network.dart), the same on every device, run on a computer.
  ClaudeNetwork.startApp(app);
  // Friends' words go by the routes ([Friends]): a friend by username's, here; a number's, still by the phone's texts.
  _startMoves(app);
  final rooms = Net.instance.start(app).then((_) => Friends.instance.start(app)).then((_) => quietly(_checkRelay)).then((_) => _watchStrangers(app));
  // The fastest of Uplink's relays, used by itself unless someone chose one (lib/net/auto_relay.dart); not mid-call.
  AutoRelay.instance.start(app, busy: () => Voice.instance.session != null);
  // Onto a circle's relays where none of Uplink's answers for 30 s, and back as one does (lib/net/circle_fallback.dart).
  CircleFallback.instance.start(app, busy: () => Voice.instance.session != null);
  Me.instance.start(AppMeStore(app), Net.instance, () => Net.instance.hub, needHub: (yes) => Net.instance.want('me', yes));
  _shareChoices(app);
  // An Uplink account of this computer's own, under the identity it took on.
  Account.instance.start(AppMeStore(app));
  // A start over with new keys made here and not finished (lib/account/recovery.dart): gone on with.
  unawaited(Recovery.instance.start());
  // Messages scheduled from Send (lib/chat/scheduled.dart): sent as their times come, and any that came while closed.
  Scheduled.instance.start(app);
  // Conversations snoozed from Messages (lib/chat/snooze.dart): back at the top as their times come, with a notification.
  startSnoozed(app);
  return Future.wait<void>([rooms, _hearBuddies()]);
}

/// As the app is put away, its conversations are kept in the form the version before reads, too.
void _putAway() {
  if (!AppSeen.now.value) unawaited(UsernameChats.app?.keepOldForm().catchError((_) {}));
}

/// What the account's devices keep the same (lib/account/shared_choices.dart): how the app is arranged, and who and what
/// this person is with, each in a record of its own.
void _shareChoices(AppState app) {
  if (UsernameChats.app case final chats?) {
    chats.onMarked = SharedChoices.changed;
    unawaited(chats.findMarks());
  }
  AppSeen.follow();
  AppSeen.now
    ..removeListener(_putAway)
    ..addListener(_putAway);
  SharedChoices.startApp(
    app,
    {PortableTopic.preferences: sharedParts(app), PortableTopic.connections: sharedPeople(), PortableTopic.packs: sharedLook(app)},
    // Not Voice's every word: a space says something of itself many times a second.
    told: [Buddies.instance, Circles.instance, Voice.instance.shape],
  );
}

/// Looks for a device using the account that isn't on its list (lib/account/strangers.dart), once the routes have
/// started: where words are kept to ask the list with (not a browser). A notification says so on a phone, and
/// Settings › Me › Signed in on these devices everywhere.
void _watchStrangers(AppState app) {
  if (StrangerWatch.instance != null || !Account.keepsWords) return;
  final devices = StrangerDevices(AppMeStore(app));
  (StrangerWatch.instance = StrangerWatch(
    devices: devices,
    siblings: () => Account.instance.signedIn ? Net.instance.siblingPrekeys : null,
    here: () => Net.instance.deviceName,
    listed: Account.instance.devices,
    warn: (s) => unawaited(Sms.instance.notifyInbox(strangerKey, network: 'Uplink', title: 'A device that isn\'t on your list is using your account'.t, body: 'Check the devices signed in on your account in Settings › Me.'.t)),
  ))
      .start();
}

/// The moves this device has heard (lib/net/moves.dart; docs/security/compromise-recovery.md, stage 1), put back before any
/// route can bring another, and kept as each comes. Where this device's own identity is among them, it was moved from
/// another device: a notification says so once, and Settings › Me says what to do.
void _startMoves(AppState app) {
  final moves = Moves.instance;
  if (moves.keep != null) return;
  moves.restore(app.choice(movesKept, ''));
  moves.keep = (json) => app.set(movesKept, json);
  void heard() {
    final me = Net.instance.id;
    if (me == null || !moves.retired(me) || app.choice(movedToldKept, '') == me) return;
    app.set(movedToldKept, me);
    unawaited(Sms.instance.notifyInbox(strangerKey, network: 'Uplink', title: 'Your account moved to new keys'.t, body: 'Sign in again on this device with your new recovery words.'.t));
  }

  moves.addListener(heard);
  heard();
}

/// Where the moves heard are kept, and the identity whose move was last told of.
const movesKept = 'net_moves';
const movedToldKept = 'net_moved_told';

/// What the notification of a device not on the account's list is put up under; pressed, it opens the devices
/// (lib/main.dart).
const strangerKey = 'account:devices';

/// Friends by username are heard over the hub: it is dialled while there are any, or a username of one's own, and
/// each friend is watched on it for their presence. Asked again whenever the friends or the username change.
Future<void> _hearBuddies() {
  void hear() {
    Net.instance.want('buddies', Buddies.instance.all.isNotEmpty || Me.instance.username != null);
    Net.instance.watchToo([for (final b in Buddies.instance.friends) if (!Buddies.instance.apart(b)) b.id]);
  }

  return Buddies.instance.start().then((_) {
    hear();
    Buddies.instance.addListener(hear);
    Me.instance.addListener(hear);
  });
}

/// Starts everything about people where the app's own network runs whole (a phone, a device of its own): the
/// routes, then friends, groups, voice and circles in that order, each built on the one before; and beside them
/// who this is, the account, scheduled messages and friends by username.
Future<void> startPeople(AppState app) {
  SummarySync.instance.start(app);
  // Notes, the one note on every device of the account (lib/notes/notes_doc.dart).
  NotesDoc.startApp(app);
  // What the core keeps the same on every device: the rail's order and folders (native/core/src/rail.rs). Friends are in it
  // too, from before the routes bring anything of theirs.
  Buddies.instance.sitIn(AppCore.of(app)..start());
  // Telegram on a phone, let in by a device of the account that is signed in (lib/inbox/telegram_approval.dart).
  TelegramApproval.startApp(app);
  // A linking code the phone can't scan off its own screen, on the account's computer (lib/inbox/code_on_computer.dart).
  CodeOnComputer.startApp();
  // The Claude chat (lib/claude/claude_network.dart), the same on every device, run on a computer.
  ClaudeNetwork.startApp(app);
  // What checks the relay is started quietly: nothing it does can stop groups, voice and the circles starting after it.
  _startMoves(app);
  final rooms = Net.instance.start(app).then((_) => Friends.instance.start(app)).then((_) => quietly(_checkRelay)).then((_) => Groups.instance.start()).then((_) => Voice.instance.start(app)).then((_) => Circles.instance.start(app)).then((_) => _watchStrangers(app)).then((_) => RelayOffers.instance.watch(here: () => Net.instance.relayHost, remotes: RemoteRelays.instance));
  // The fastest of Uplink's relays, used by itself unless someone chose one (lib/net/auto_relay.dart); not mid-call.
  AutoRelay.instance.start(app, busy: () => Voice.instance.session != null);
  // Onto a circle's relays where none of Uplink's answers for 30 s, and back as one does (lib/net/circle_fallback.dart).
  CircleFallback.instance.start(app, busy: () => Voice.instance.session != null);
  // The accounts linked and the handles watched for (Settings › Me): spoken of to the relay server only once one has
  // been.
  Me.instance.start(AppMeStore(app), Net.instance, () => Net.instance.hub, needHub: (yes) => Net.instance.want('me', yes));
  _shareChoices(app);
  // An Uplink account (lib/account): where this
  // device is signed in to one, the relay is asked whether it still is.
  Account.instance.start(AppMeStore(app));
  // A start over with new keys made here and not finished (lib/account/recovery.dart): gone on with.
  unawaited(Recovery.instance.start());
  // Messages scheduled from Send (lib/chat/scheduled.dart): sent as their times come, and any that came while closed.
  Scheduled.instance.start(app);
  // Conversations snoozed from Messages (lib/chat/snooze.dart): back at the top as their times come, with a notification.
  startSnoozed(app);
  // Friends by username (lib/friends/buddies.dart): heard over the hub, so it is dialled while any are kept, and from
  // the moment there is a username of your own, so a first friend request reaches you.
  return Future.wait<void>([rooms, _hearBuddies()]);
}

/// Runs [step], and whatever goes wrong in it, at once or later, stays in it (the review, S5): what checks the relay sits
/// in the chain that starts groups, voice and the circles, and must never stop them.
@visibleForTesting
Future<void> quietly(FutureOr<void> Function() step) async {
  try {
    await step();
  } catch (_) {}
}

/// What checks the relay where the app runs its own network (docs/network/open-network.md, section 3). Friends' unanswered
/// words are given to the ledger's comparing, to send again straight where a friend's device says they never came
/// (lib/net/ledger.dart; only where the build has the direct route). And Settings › Routes draws what the watch on
/// names found (native/core/src/people/name_watch.rs) as it is found: Net.direct is what its pages listen to.
void _checkRelay() {
  Net.instance.addHolder(Friends.instance.heldFor);
  Buddies.instance.names
    ..removeListener(_namesSeen)
    ..addListener(_namesSeen);
}

void _namesSeen() => Net.instance.direct.value++;

/// Snoozes (lib/chat/snooze.dart), each said when it ends: a notification on the phone that opens the app; on a computer,
/// which has none of its own, in the app while it is open (GMFB-36).
void startSnoozed(AppState app) {
  // Sms.notifyInbox puts one up on an Android phone's own app, and nowhere else.
  Snoozed.notifies = !Sms.remote && PlatformInfo.isAndroid;
  Snoozed.woke = (key, title) {
    final name = title.isEmpty ? 'A conversation' : title;
    if (Snoozed.notifies) {
      unawaited(Sms.instance.notifyInbox('snooze:$key', network: 'Snoozed', title: name, body: 'Back from snooze'));
    } else {
      Snoozed.back?.call(name);
    }
  };
  // One message's (GMFB-36): its words in the notification, which opens its conversation at it (lib/main.dart).
  Snoozed.wokeMessage = (chat, id, title, words) {
    final name = title.isEmpty ? 'A conversation' : title;
    if (Snoozed.notifies) {
      final said = words.length > 120 ? '${words.substring(0, 120)}…' : words;
      unawaited(Sms.instance.notifyInbox('snooze:${Snoozed.message(chat, id)}', network: 'Snoozed', title: name, body: said.isEmpty ? 'A snoozed message is back' : 'Snoozed: $said'));
    } else {
      Snoozed.back?.call('A message in $name');
    }
  };
  Snoozed.instance.start(app);
}
