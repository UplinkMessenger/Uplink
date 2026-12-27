/// Messages written now and sent later. Pressed and held, or right-clicked, Send offers Schedule message; what is
/// written is kept with when it goes, and sent then by the same way the conversation's Send would have taken.
///
/// The core keeps them and knows when each is due (native/core/src/open_chat/later.rs), while the app runs: a message whose
/// time came while Uplink was closed goes as soon as it opens again. Words only, no pictures.
///
/// Four kinds of conversation, by [ScheduledMessage.kind]:
/// - `text`: a text, or to a friend by the app's routes where one is up, as the conversation's Send does
///   ([ScheduledMessage.target] the addresses, comma separated);
/// - `group`: a group of friends (its id);
/// - `inbox`: a chat on a linked network, Telegram, Signal and the rest (`network:chatId`);
/// - `space`: a space's or a circle's chat (its seed).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' show Asks, Core, CoreFault, NoWay, ScheduledMessage, ScheduledWay, Turns, scheduledBatches, scheduledRoute;

import '../app_core.dart';
import '../app_state.dart';
import '../inbox/inbox.dart';
import '../voice/channels.dart';
import 'sending.dart';

export 'package:uplink_core/uplink_core.dart' show ScheduledMessage;

extension Scheduling on ScheduledMessage {
  DateTime get when => DateTime.fromMillisecondsSinceEpoch(at);

  /// Which conversation: its kind and its target together.
  String get conversation => '$kind:$target';
}

/// A conversation's key for scheduling: the kind and target a [ScheduledMessage] carries.
typedef ScheduleTarget = ({String kind, String target, String who});

/// The messages waiting. Tells its listeners on any change.
class Scheduled extends ChangeNotifier {
  Scheduled._();
  static final Scheduled instance = Scheduled._();

  /// The app's choice the list is kept under.
  static const storeKey = 'scheduled_messages';

  /// How a message is sent: true where it went. A test puts its own here.
  static Future<bool> Function(ScheduledMessage m) sender = sendScheduled;

  AppCore? _seat;
  Core get _core => _seat!.running;

  /// Whether messages can be kept for later here. In a bubble they can't: the app beside it keeps them.
  bool get loaded => _seat != null;
  StreamSubscription<List<ScheduledMessage>>? _news;

  /// Why each that is being sent did not go, or null where it went.
  var _sending = <String, Future<String?>>{};

  /// Every message waiting, soonest first.
  List<ScheduledMessage> get all => _all;
  List<ScheduledMessage> _all = const [];
  Map<(String, String), List<int>> _rows = const {};

  /// Those waiting for one conversation, soonest first.
  List<ScheduledMessage> forConversation(String kind, String target) => [
    for (final i in _rows[(kind, target)] ?? const <int>[]) _all[i],
  ];

  /// Shows what was kept, and sends what is due from now on.
  void start(AppState app) {
    final seat = AppCore.of(app);
    if (identical(seat, _seat)) return;
    unawaited(_news?.cancel());
    _seat = seat..keepLater(app);
    _sending = {};
    _news = _core.scheduled().listen((all) {
      final batches = scheduledBatches([for (final m in all) m.kind], [for (final m in all) m.target]);
      _all = all;
      _rows = {for (final batch in batches) (batch.kind, batch.target): batch.rows};
      notifyListeners();
    });
  }

  /// For a test: as it was before [start].
  @visibleForTesting
  void reset() {
    unawaited(_news?.cancel());
    unawaited(_seat?.end());
    _seat = null;
    _all = const [];
    _rows = const {};
  }

  /// Keeps [text] for [to], to go at [at], and answers what it is known by.
  Future<String> add(ScheduleTarget to, String text, DateTime at) =>
      _core.schedule(kind: to.kind, target: to.target, who: to.who, text: text, at: at.millisecondsSinceEpoch);

  Future<void> cancel(String id) => _core.scheduleCancel(id);

  /// A send attempt, cancellation or edit since the picker opened invalidates its choice.
  Future<bool> reschedule(ScheduledMessage message, DateTime at) =>
      _core.scheduleMove(id: message.id, revision: message.revision, at: at.millisecondsSinceEpoch);

  /// Sends one now, whatever its time; true where it went. One that is on its way already is not sent twice.
  Future<bool> sendNow(String id) async {
    await _core.scheduleNow(id);
    final sending = _sending[id];
    if (sending == null) return false;
    final failed = await sending;
    await _core.settled; // It is out of the list by then.
    return failed == null;
  }

  /// The core's word that [m] is to go. A core that failed as it was told that one went asks for it again, and is told again.
  Future<void> send(ScheduledMessage m) async {
    final core = _core, sending = _sending;
    final failed = await (sending[m.id] ??= _send(m));
    try {
      await core.scheduleWent(m.id, failed);
    } on CoreFault {
      if (failed == null) return;
    }
    unawaited(sending.remove(m.id));
  }

  static Future<String?> _send(ScheduledMessage m) async {
    try {
      return await sender(m) ? null : 'Couldn\'t reach them just now.';
    } catch (e) {
      return '$e';
    }
  }
}

/// Sends [m] the way its conversation's Send does.
Future<bool> sendScheduled(ScheduledMessage m) async {
  final route = scheduledRoute(m.kind, m.target);
  if (route == null) return false;
  switch (route.way) {
    case ScheduledWay.text:
      return _went(sendTo(Asks.later, route.addresses, m.text));
    case ScheduledWay.group:
      return _went(sendToFriends(Asks.later, route.target, m.text));
    case ScheduledWay.inbox:
      final network = Inbox.instance.named(route.network);
      if (network == null) return false;
      return InboxNetwork.accepted(() => network.send(route.target, m.text));
    case ScheduledWay.space:
      final channel = Voice.instance.channels.where((c) => c.seed == route.target).firstOrNull;
      final room = channel == null ? null : Voice.instance.hangoutFor(channel);
      return room != null && await room.send(m.text);
  }
}

/// Whether it went. Why it did not is told where what it was handed to said so.
Future<bool> _went(Future<void> sending) async {
  try {
    await sending;
    return true;
  } on NotSent catch (e) {
    if (e.why == NoWay.refused) {
      if (e.cause case final cause?) throw cause;
      rethrow;
    }
    return false;
  }
}
