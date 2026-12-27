// Who is active in a circle's space right now, whom to invite over, and its gatherings ("meet when enough say yes").
// Works only from what this device already has. Drawn by lib/ui/circles/live_chat_card.dart.
import 'package:uplink_core/uplink_core.dart' as rust;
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
  const GatheringState(this.message, this.goal, this.tally, this.now, this.mine, this._state);

  final HangoutMessage message;
  final Gathering goal;
  final PollTally tally;
  final int now;
  int get count => tally.counts.first;
  final bool mine;
  final rust.LiveGoal _state;
  bool get ended => _state == rust.LiveGoal.ended;
  bool get ready => _state == rust.LiveGoal.ready;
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
  static final recent = Duration(milliseconds: rust.liveLimits().recent);
  static final inviteLimit = rust.liveLimits().guests;

  /// How many spaces were read (test/ui/circles/perf_audit6_circleside_test.dart).
  @visibleForTesting
  static int reads = 0;

  static LiveChat? read(HangoutRoom room, {Circles? circles, int? now}) {
    reads++;
    final manager = circles ?? Circles.instance;
    final channel = room.channel, circle = manager.circleOf(channel);
    final space = circle?.space(channel.seed);
    if (circle == null || space == null) return null;
    final chat = LiveChat._(room, circle, manager, now ?? DateTime.now().millisecondsSinceEpoch);
    final me = room.me, buddies = Buddies.instance;
    final seen = manager.seenIn(circle);
    final observed = <String>[];
    final lines = <rust.LiveLine>[];
    final polls = <rust.LivePoll>[];
    final slow = manager.slowModeFor(channel);
    final window = rust.liveWindow(chat.now, slow);
    for (final m in room.messages.reversed) {
      if (lines.length >= window.atLeast && m.at <= window.since) break;
      observed.add(m.from);
      for (final mention in m.mentions) {
        observed.add(mention.id);
      }
      lines.add((
        id: m.id,
        author: m.from,
        name: m.name,
        at: m.at,
        thread: m.thread != null,
        poll: m.poll != null,
        note: m.note != null,
        held: room.heldOwn.contains(m.id),
        mentionsMe: room.mentionsMe(m),
        mentions: [for (final mention in m.mentions) mention.id],
      ));
      chat._messages[m.id] = m;
    }
    for (final m in room.gatheringPolls(chat.now)) {
      final votes = room.votesOn(m);
      observed.add(m.from);
      observed.addAll(votes.map((it) => it.voter));
      polls.add((id: m.id, author: m.from, at: m.at, held: room.heldOwn.contains(m.id), thread: m.thread != null, poll: m.poll!.asked, votes: votes));
      chat._messages[m.id] = m;
    }
    final attendees = rust.liveAttendees((
      me: me,
      voice: channel.hasVoice,
      inCall: chat.inCall,
      here: room.present.keys.toList(),
      nearby: manager.presentIn(circle).toList(),
      members: chat.inCall ? Voice.instance.session!.members.keys.toList() : Voice.instance.inChannel(channel),
      mentioned: observed,
    ));
    final people = <rust.LivePerson>[];
    for (final id in attendees.ids) {
      final who = manager.sameAs(id), buddy = buddies.byId(id);
      final perms = circle.manifest.permsIn(who, channel.seed);
      final knownAs = room.usernames[id] ?? buddy?.username;
      people.add((
        id: id,
        movedTo: who,
        buddyUsername: buddies.byId(who)?.username,
        roomUsername: room.usernames[who],
        out: manager.isOut(circle, id),
        knownAs: knownAs,
        blocked: buddies.isBlocked(id),
        blockedNow: buddies.isBlocked(who),
        blockedName: knownAs != null && buddies.blockedFor(knownAs) != null,
        banned: room.roster.banned.contains(id),
        write: perms.contains(CirclePerm.write),
        chat: room.roster.can(who, Perm.chat),
        voice: perms.contains(CirclePerm.voice),
        audible: room.heard(who),
        invite: perms.contains(CirclePerm.invite),
        mayInvite: room.roster.can(id, Perm.invite),
        silenced: Voice.instance.silenced(id),
        guest: room.present[id]?.guest == true,
        friendState: buddy?.state,
        beyond: buddy != null && buddies.beyond(buddy),
        presentName: room.present[id]?.name ?? '',
        seenName: seen[id] ?? '',
        friendName: buddy?.username ?? '',
      ));
    }
    final view = rust.liveChat((
      space: (
        joined: true,
        meNow: manager.sameAs(me),
        username: room.username,
        account: Me.instance.username,
        channelBlend: channel.blend,
        channelWeb: channel.webOpen,
        blend: circle.channelOf(space).blend,
        kindMatches: space.kind == channel.kind,
        odd: space.isOdd,
        files: channel.kind == SpaceKind.files,
        web: space.webOpen,
        texted: space.extra['sms'] != null,
        paid: circle.manifest.asksPay,
        readOnly: manager.isReadOnly(channel),
        putOut: room.putOut != null,
        waitingKey: room.waitingForKey,
        archived: Voice.instance.archived(channel),
        opened: room.opened,
        reached: room.reached,
        history: room.receivingHistory,
        voice: channel.hasVoice,
        mayWrite: room.mayWrite,
        slowSeconds: slow,
        me: me,
        person: room.pollPerson,
      ),
      now: chat.now,
      people: people,
      present: attendees.present,
      friends: [for (final b in buddies.roomFriends) b.id],
      speaking: attendees.speaking,
      lines: lines.reversed.toList(),
      polls: polls,
    ));
    if (view == null) return null;
    chat._view = view;
    return chat;
  }

  final _messages = <String, HangoutMessage>{};
  late final rust.LiveChatView _view;
  bool get connected => _view.connected;
  bool get snoozed => Snoozed.instance.hides(Snoozed.space(channel.room));
  bool get inCall => Voice.instance.session?.channel.room == channel.room;
  bool eligible(String id) => _view.eligible.contains(id);
  bool get mayInvite => _view.mayInvite;
  bool get waiting => _view.waiting;
  String name(String id) {
    final label = rust.liveName(id: id, mine: _view.mine.contains(id), present: room.present[id]?.name, past: const []);
    if (label != null) return label;
    return rust.liveName(id: id, mine: false, past: [for (final m in room.messages) (id: m.from, name: m.name)]) ?? Voice.instance.nameOf(id);
  }

  List<String> get voice => _view.voice;
  List<String> get writers => _view.writers;
  List<HangoutMessage> get excerpts => [for (final id in _view.excerpts) ?_messages[id]];
  bool get mentioned => _view.mentioned;
  bool get active => _view.active;
  int get latest => _view.latest;
  GatheringState? gathering(HangoutMessage message) {
    final i = rust.screenPersonIndex([for (final it in _view.gatherings) it.id], message.id);
    if (i == null) return null;
    final g = _view.gatherings[i];
    final goal = message.poll?.gathering;
    if (goal == null) return null;
    final tally = PollTally.of(g.tally);
    final state = rust.liveGoal(now: now, until: goal.until, needed: goal.needed, count: tally.counts.firstOrNull);
    return GatheringState(message, goal, tally, now, g.mine, state);
  }

  List<rust.LiveGathering> get goals => [for (final i in _view.goals) _view.gatherings[i]];
  Iterable<GatheringState> get gatherings => [for (final g in goals) ?gathering(_messages[g.id]!)];
  GatheringState? get featured => _view.featured == null ? null : gathering(_messages[_view.featured]!);
  List<ChatGuest> get suggestions => _view.suggestions;
  ChatInvite? preview(Set<String> selected, {String? reviewed}) {
    final invite = rust.livePreview(mayInvite: mayInvite, waiting: waiting, voice: channel.hasVoice, suggestions: suggestions, selected: selected.toList(), reviewed: reviewed);
    return invite == null ? null : (text: invite.text, mentions: [for (final m in invite.mentions) Mention(m.start, m.length, m.id)]);
  }

  LiveChat? refresh() => read(room, circles: circles);
  Future<bool> invite(Set<String> selected, String reviewed) async {
    final invite = refresh()?.preview(selected, reviewed: reviewed);
    if (invite == null) return false;
    return room.sendWith(text: invite.text, mentions: invite.mentions);
  }

  Future<bool> start(int needed, int minutes, {String activity = ''}) async {
    final current = refresh();
    if (current == null) return false;
    final draft = rust.spaceGather(
      now: current.now,
      mayInvite: current.mayInvite,
      waiting: current.waiting,
      featured: current.featured != null,
      needed: needed,
      minutes: minutes,
      activity: activity,
    );
    if (draft == null) return false;
    return room.sendPoll(draft.topic, PollSpec.from(draft.poll), countMeIn: true);
  }
}
