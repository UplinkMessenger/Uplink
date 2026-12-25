// Who is active in a circle's space right now, whom to invite over, and its gatherings ("meet when enough say yes").
// Works only from what this device already has. Drawn by lib/ui/circles/live_chat_card.dart.
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../friends/buddies.dart';
import '../me/me.dart';
import '../chat/mentions.dart';
import '../chat/snooze.dart';
import '../voice/channels.dart';
import '../voice/hangout.dart';
import '../voice/roles.dart';
import '../voice/voice.dart';
import 'circles.dart';

typedef ChatGuest = ({String id, String name, String reason});
typedef ChatInvite = ({String text, List<Mention> mentions});

class GatheringState {
  const GatheringState(this.message, this.goal, this.tally, this.now);

  final HangoutMessage message;
  final Gathering goal;
  final PollTally tally;
  final int now;
  int get count => tally.counts.first;
  bool get mine => tally.mine.contains(0);
  bool get ended => now >= goal.until;
  bool get ready => !ended && count >= goal.needed;
}

/// A local view of an existing Circle space. No network lookups or new room
/// memberships. Read again at action time, since roles and presence can change
/// while someone reviews an invitation.
class LiveChat {
  LiveChat._(this.room, this.circle, this.circles, this.now);

  final HangoutRoom room;
  final Circle circle;
  final Circles circles;
  final int now;
  VoiceChannel get channel => room.channel;
  static const recent = Duration(minutes: 5);
  static const inviteLimit = 5;

  /// How many spaces were read (test/ui/circles/perf_audit6_circleside_test.dart).
  @visibleForTesting
  static int reads = 0;

  static LiveChat? read(HangoutRoom room, {Circles? circles, int? now}) {
    reads++;
    final manager = circles ?? Circles.instance;
    final c = room.channel;
    final circle = manager.circleOf(c);
    final space = circle?.space(c.seed);
    // Only a single Circle's own chat. In particular, don't post names to
    // a website, SMS bridge, shared blend or billed space.
    if (circle == null ||
        space == null ||
        c.blend ||
        circle.channelOf(space).blend ||
        space.kind != c.kind ||
        space.kindWire != null ||
        c.kind == SpaceKind.files ||
        space.webOpen ||
        c.webOpen ||
        space.extra['sms'] != null ||
        circle.manifest.extra['pay'] != null ||
        manager.isReadOnly(c) ||
        room.putOut != null ||
        room.waitingForKey ||
        Voice.instance.archived(c)) {
      return null;
    }
    final chat = LiveChat._(room, circle, manager, now ?? DateTime.now().millisecondsSinceEpoch);
    return chat.eligible(room.me) ? chat : null;
  }

  bool get connected => room.opened && room.reached && !room.receivingHistory;
  bool get snoozed => Snoozed.instance.hides(Snoozed.space(channel.room));
  bool get inCall => Voice.instance.session?.channel.room == channel.room;

  bool _blocked(String id) {
    final b = Buddies.instance;
    final username = room.usernames[id] ?? b.byId(id)?.username;
    return b.isBlocked(id) || b.isBlocked(circles.sameAs(id)) || (username != null && username.isNotEmpty && b.blockedFor(username) != null);
  }

  String _person(String id) {
    final who = circles.sameAs(id);
    final user = who == circles.sameAs(room.me) ? room.username ?? Me.instance.username : Buddies.instance.byId(who)?.username ?? room.usernames[who];
    return user == null || user.isEmpty ? who : 'u:${user.toLowerCase()}';
  }

  final _eligibility = <String, bool>{};
  bool eligible(String id) => _eligibility.putIfAbsent(id, () => _allowed(id));

  bool _allowed(String id) {
    if (id.isEmpty || circles.isOut(circle, id) || _blocked(id)) return false;
    final who = circles.sameAs(id);
    final perms = circle.manifest.permsIn(who, channel.seed);
    return perms.contains(CirclePerm.write) &&
        room.roster.can(who, Perm.chat) &&
        !room.roster.banned.contains(id) &&
        (!channel.hasVoice || (perms.contains(CirclePerm.voice) && room.heard(who)));
  }

  bool _mayInvite(String id) =>
      circle.manifest.permsIn(circles.sameAs(id), channel.seed).contains(CirclePerm.invite) && room.roster.can(id, Perm.invite);
  bool get mayInvite => connected && room.mayWrite && _mayInvite(room.me);
  bool get waiting {
    final seconds = circles.slowModeFor(channel);
    if (seconds == 0) return false;
    return room.messages.reversed.takeWhile((m) => m.at > now - seconds * 1000).any((m) => _person(m.from) == _person(room.me));
  }

  String name(String id) {
    if (_person(id) == _person(room.me)) return 'You';
    final present = room.present[id]?.name;
    if (present != null && present.isNotEmpty) return present;
    final said = room.messages.reversed.where((m) => m.from == id && m.name.isNotEmpty).firstOrNull;
    return said?.name ?? Voice.instance.nameOf(id);
  }

  List<String> _unique(Iterable<String> ids) {
    final seen = <String>{};
    return [
      for (final id in ids)
        if (seen.add(_person(id))) id,
    ];
  }

  late final List<String> voice = !connected || !channel.hasVoice
      ? []
      : _unique((inCall ? [room.me, ...Voice.instance.session!.members.keys] : Voice.instance.inChannel(channel)).where(eligible));

  // Chat subscriptions remain open in the background. Only actual, recent
  // top-level contributions are evidence someone has been writing.
  late final List<HangoutMessage> _recent = !connected
      ? []
      : [
          for (final m in room.messages.reversed.takeWhile((m) => m.at > now - recent.inMilliseconds))
            if (m.at <= now && m.thread == null && m.poll == null && m.note == null && !room.heldOwn.contains(m.id) && eligible(m.from)) m,
        ];
  late final List<String> writers = _unique(_recent.map((m) => m.from));

  /// Reuse the same permission, moderation and recency filters as the
  /// activity count. Reading these excerpts never marks the room as read.
  List<HangoutMessage> get excerpts => _recent.take(3).toList().reversed.toList(growable: false);
  bool get mentioned => _recent.any((m) => room.mentionsMe(m) && _person(m.from) != _person(room.me));
  bool get active => voice.isNotEmpty || writers.length >= 2 || mentioned;
  int get latest => _recent.firstOrNull?.at ?? 0;

  GatheringState? gathering(HangoutMessage message) {
    final goal = message.poll?.gatheringAt(message.at);
    if (goal == null || message.at > now || !eligible(message.from) || !_mayInvite(message.from) || room.heldOwn.contains(message.id)) {
      return null;
    }
    return GatheringState(message, goal, room.gatheringTally(message, now, eligible), now);
  }

  Iterable<GatheringState> get gatherings sync* {
    if (!connected) return;
    for (final m in room.gatheringPolls(now)) {
      if (m.poll!.gathering!.until <= now) continue;
      final g = gathering(m);
      if (g != null) yield g;
    }
  }

  late final GatheringState? featured = () {
    GatheringState? first;
    for (final g in gatherings) {
      if (g.mine && g.ready) return g;
      if (first == null || (g.mine && !first.mine)) first = g;
    }
    return first;
  }();

  // Active Circle membership comes from this space's chat subscription or
  // the Circle roster. A saved friend or an old post alone isn't sufficient.
  late final List<ChatGuest> suggestions = _suggest();
  List<ChatGuest> _suggest() {
    if (!mayInvite) return [];
    final buddies = Buddies.instance;
    final here = {...room.present.keys, ...circles.presentIn(circle)};
    final exclude = {
      for (final id in [room.me, ...voice, ...writers]) _person(id),
      for (final m in _recent)
        if (_person(m.from) == _person(room.me))
          for (final mention in m.mentions) _person(mention.id),
    };
    final previous = <String, HangoutMessage>{};
    for (final m in room.messages.reversed.take(250)) {
      if (m.at <= now && m.note == null && here.contains(m.from)) previous.putIfAbsent(m.from, () => m);
    }
    final seen = circles.seenIn(circle);
    final candidates = <ChatGuest>[];
    for (final id in [...buddies.roomFriends.map((b) => b.id), ...previous.keys, ...here]) {
      if (!here.contains(id) || exclude.contains(_person(id)) || !eligible(id) || Voice.instance.silenced(id) || room.present[id]?.guest == true) {
        continue;
      }
      final buddy = buddies.byId(id);
      if (buddy != null && (buddy.state != 'yes' || buddies.beyond(buddy))) continue;
      final was = previous[id];
      final name = [
        room.present[id]?.name,
        was?.name,
        seen[id],
        buddy?.username,
      ].whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).firstOrNull;
      if (name == null || name.contains(RegExp(r'[\r\n]')) || name.length >= Mention.longest) continue;
      final reason = buddy != null
          ? (was == null ? 'Friend in this Circle' : 'Friend who chats here')
          : was != null
          ? 'Chatted here before'
          : 'Online in this Circle';
      candidates.add((id: id, name: name, reason: reason));
      exclude.add(_person(id));
      if (candidates.length == inviteLimit) break;
    }
    return candidates;
  }

  ChatInvite? preview(Set<String> selected) {
    if (!mayInvite || selected.isEmpty || selected.length > inviteLimit) return null;
    final names = StringBuffer();
    final mentions = <Mention>[];
    for (final p in suggestions.where((p) => selected.contains(p.id))) {
      if (names.isNotEmpty) names.write(' ');
      mentions.add(Mention(names.length, p.name.length + 1, p.id));
      names.write('@${p.name}');
    }
    names.write(channel.hasVoice ? ' Want to join voice here?' : ' Want to chat here?');
    final text = names.toString();
    if (Mention.checked(mentions, text).length != selected.length) return null;
    return (text: text, mentions: mentions);
  }

  LiveChat? refresh() => read(room, circles: circles);

  bool invite(Set<String> selected, String reviewed) {
    final current = refresh();
    final invite = current?.preview(selected);
    if (current == null || current.waiting || invite == null || invite.text != reviewed) return false;
    return room.sendWith(text: invite.text, mentions: invite.mentions);
  }

  bool start(int needed, int minutes, {String activity = ''}) {
    final current = refresh();
    if (current == null ||
        !current.mayInvite ||
        current.waiting ||
        current.featured != null ||
        needed < 2 ||
        needed > PollSpec.maxGroup ||
        minutes <= 0 ||
        minutes > PollSpec.maxWait.inMinutes) {
      return false;
    }
    final until = current.now + Duration(minutes: minutes).inMilliseconds;
    final poll = PollSpec(options: PollSpec.gatheringOptions, gathering: (needed: needed, until: until));
    final topic = activity.trim();
    if (topic.length > PollSpec.questionMost - 80) return false;
    final what = topic.isEmpty ? 'I’m in' : topic;
    return room.sendPoll('$what if $needed of us are free in the next $minutes minutes.', poll, countMeIn: true);
  }
}
