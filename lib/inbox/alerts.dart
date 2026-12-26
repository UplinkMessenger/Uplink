import 'package:flutter/foundation.dart';

import 'human_check.dart';
import 'account_helper.dart';
import 'chat_links.dart';
import 'inbox.dart';
import 'merged_chats.dart';
import 'scams.dart';

/// One notification for a chat on another network.
@immutable
class InboxAlert {
  const InboxAlert({required this.key, required this.network, required this.title, required this.body, this.group = false, this.count = 1});

  /// `network:chat`: the notification's own name, and what a press on it opens (lib/main.dart).
  final String key;

  /// The network's name ("Signal"), shown under the chat's.
  final String network;
  final String title;
  final String body;
  final bool group;
  final int count;
}

/// Notifications for new Signal and Telegram messages, and the phone kept connected to them while Uplink is out of
/// sight.
///
/// Each signed-in network's list is watched: a chat whose unread count rises, whose newest message is not this
/// account's and is newer than the watching began, is notified, unless it is muted on the network, looks like spam
/// (scams.dart), is archived or deleted here ([InboxNetwork.shownChats]), or is open on the screen. A chat read to
/// nothing has its notification taken away. What was unread before Uplink started watching is never notified: the
/// chats a network loads as it starts, and the messages Signal holds for it while it was closed, are not news.
class InboxAlerts {
  InboxAlerts({this.quiet, required this.notify, required this.cancel, required this.keepAlive, required this.inFront, DateTime Function()? now}) : _now = now ?? DateTime.now;

  final void Function(InboxAlert alert) notify;
  final bool Function(InboxNetwork, String)? quiet;
  final void Function(String key) cancel;

  /// The names of the networks signed in, as they change: Android keeps Uplink running while there are any.
  final void Function(List<String> names) keepAlive;

  /// Whether Uplink is on the screen.
  final bool Function() inFront;
  final DateTime Function() _now;

  /// The chat on the screen (`network:chat`), set by its page (lib/ui/inbox/inbox_ui.dart): not notified while Uplink is in
  /// front.
  static String? showing;
  static String? showingThread;
  final _targets = <String,String>{};

  /// Keep both IDs so a notification can open a Slack reply after cache eviction.
  static (String, String?, String?) destination(String id) {
    final at = id.lastIndexOf('\u001e');
    if (at < 0) return (id, null, null);
    final parts = id.substring(at + 1).split('\u001f');
    return (id.substring(0, at), parts.first, parts.length > 1 ? parts.last : null);
  }

  /// The app's own, once watching (lib/main.dart).
  static InboxAlerts? instance;

  /// Whether the chat [key] is on the screen as part of its person's merged chat (`linked:<person>`;
  /// lib/inbox/merged_chats.dart).
  static bool _showingMerged(String key) {
    final s = showing;
    if (s == null || !s.startsWith('${MergedChats.networkId}:')) return false;
    return ChatLinks.instance.personOf(key) == s.substring(MergedChats.networkId.length + 1);
  }

  /// Each network's chats' unread counts at the last look, by network id then chat id: a count that rose is news.
  final _unread = <String, Map<String, int>>{};

  /// When each network was first seen ready: nothing dated before that is notified.
  final _since = <String, DateTime>{};

  /// The names last given to [keepAlive], to tell it only of changes.
  List<String> _alive = const [];

  /// Begins watching every offered network of [inbox], looking at its list on each change.
  void watch(Inbox inbox) {
    for (final n in inbox.networks) {
      if (n.soon) continue;
      n.addListener(() => check(n, inbox));
      check(n, inbox);
    }
  }

  /// How many chats' keys ([InboxAlert.key]) have been written out, counted in a test
  /// (test/plugins/perf_audit6_networks_test.dart).
  @visibleForTesting
  static int debugKeys = 0;

  /// Looks at [n]'s list as it is now.
  @visibleForTesting
  void check(InboxNetwork n, Inbox inbox) {
    // A first message from someone new on a network the Human check guards is held before anything is told of it
    // (lib/inbox/human_check.dart; GMFB-23, Matt, Mac 0.12.6: "stay hidden from notificatoins"): held, it is not in
    // shownChats below, whichever of the two heard of the change first.
    HumanCheck.instance?.review(n);
    final alive = [for (final r in inbox.ready) r.name];
    if (!listEquals(alive, _alive)) {
      _alive = alive;
      keepAlive(alive);
    }
    if (n.state != InboxState.ready) {
      _unread.remove(n.id);
      _since.remove(n.id);
      return;
    }
    final since = _since[n.id] ??= _now();
    final before = _unread[n.id];
    final chats = n.shownChats;
    _unread[n.id] = {for (final c in chats) c.id: c.unread};
    // The first look only takes the counts down: what was unread already is not news.
    if (before == null) return;
    for (final c in chats) {
      // Its key is written out only for a chat there is something to say of: most looks find none.
      final was = before[c.id] ?? 0;
      if (c.unread == 0) {
        if (was > 0) {
          final key = _keyOf(n, c);
          cancel(_targets.remove(key) ?? key);
        }
        continue;
      }
      if (c.unread <= was || c.muted) continue;
      final key = _keyOf(n, c);
      final event = n is AccountHelper ? n.latestEvent(c.id) : null;
      if ((event?.mine ?? c.lastFromMe) || !(event?.date ?? c.date).isAfter(since)) continue;
      if (event != null && (n.isBlocked(event.senderId) || n.localList('deleted_msg_${c.id}').contains(event.id))) continue;
      if (scamOf(c) != null) continue;
      if (quiet?.call(n, c.id) == true) continue;
      final inThread = event?.thread != null && event?.broadcast != true;
      if (inFront() && (inThread ? showingThread == '$key:${event?.thread}' : showing == key || _showingMerged(key))) continue;
      final root = event?.thread;
      final target = event == null ? key : '$key\u001e${event.id}${root == null ? '' : '\u001f$root'}';
      final prior = _targets[key];
      if (prior == target) continue;
      if (prior != null) cancel(prior);
      if (event!=null) _targets[key]=target;
      final body = event == null ? c.snippet : event.text.isNotEmpty ? event.text : 'A picture or file';
      notify(InboxAlert(key: target, network: n.name, title: c.title, body: body, group: c.group, count: c.unread));
    }
  }

  static String _keyOf(InboxNetwork n, InboxChat c) {
    assert(() {
      debugKeys++;
      return true;
    }());
    return '${n.id}:${c.id}';
  }

  /// [c] as it is now is not news: what it holds is not told when it next comes into the list. For a chat the person
  /// let in by hand from the Human check's held list, while looking at it.
  void seen(InboxNetwork n, InboxChat c) => _unread[n.id]?[c.id] = c.unread;
}
