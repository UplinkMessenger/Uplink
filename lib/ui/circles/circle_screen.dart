/// A circle, in the list's place with a way back at its top (AppShell.openCircle; the pattern the server preview had,
/// Matt, 2026-11-17: "it should takeover the normal sidebar when i enter a server with a back button at the top"):
/// its list of spaces (circle_list.dart), and a space opened in the pane, beside it in a wide window and over it on a
/// phone, as a conversation is.
library;

import 'dart:async';

import '../../chat/snooze.dart' show Snoozed;
import '../chat/thread_aside.dart' show threadMenu;
import 'circle_settings.dart' show SpaceSettingsPage, openCircleSettingsFull;
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../../circles/sms_space.dart' show smsTexterOf;
import '../../files/files_store.dart';
import '../../friends/buddies.dart' show Buddies;
import '../../plugins/spotify.dart' show SpotifyPlugin;
import '../../voice/spotify.dart' show SpotifyMusic;
import '../../voice/channels.dart';
import '../../sms.dart' show Conversation, Person, Sms;
import '../../voice/hangout.dart' show HangoutMessage;
import '../../voice/voice.dart';
import '../../kit/settings_kit.dart' show SettingsCallout;
import '../common/common.dart';
import '../spaces/community_dashboard.dart';
import '../calls/watched.dart';
import '../shell/window_title.dart';
import '../chat/conversations.dart' show ConversationRow;
import '../dialup/bevel.dart';
import '../dialup/parts.dart' show DialupFace;
import '../../files/files.dart' show FilesSpaceScreen;
import '../calls/hangout_screen.dart';
import '../shell/shell.dart';
import 'arrange_spaces.dart';
import 'blend_invite.dart' show showInviteCircle;
import 'blend_ui.dart' show BlendMark, confirmLeaveBlend, leaveBlend;
import 'circle_face.dart';
import 'circle_invite.dart';
import 'circle_list.dart';
import 'circle_view.dart';
import 'members_drawer.dart' show showCircleMembers;
import 'new_circle.dart';
import '../../l10n/words.dart';

export 'circle_invite.dart' show showCircleInvite;

/// The seed of the circle space open in the pane, while one is: the row the circle's list marks.
final openCircleSpaceSeed = ValueNotifier<String?>(null);

/// What a circle's space opens as: a voice space its chat with a way into its call, a texting space only its chat (no
/// Join: HangoutScreen leaves it out for a space with no voice), and a Files space its files page. The files page is
/// lib/files/ui/ (FilesSpaceScreen), its chat a press away at its top.
/// In a browser whose build has no Files spaces (Sms.filesHere), a Files space says so in its page's place
/// ([FilesNotHere]).
Widget circleSpacePage(VoiceChannel c, {Key? key}) => c.kind == SpaceKind.files ? (!Sms.filesHere ? FilesNotHere(key: key, channel: c) : FilesSpaceScreen(key: key, channel: c)) : HangoutScreen(key: key, channel: c);

/// A Files space, in a browser: where it can be opened, in its page's place.
class FilesNotHere extends StatelessWidget implements UsagePage {
  const FilesNotHere({super.key, required this.channel});
  final VoiceChannel channel;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'space/files-unavailable';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GhostPage(
      title: channel.name,
      body: Padding(
        padding: EdgeInsets.all(t.space(4)),
        child: Align(alignment: Alignment.topCenter, child: SettingsCallout(child: const Tr('Files spaces aren\'t in the browser yet. This one opens in Uplink on a phone or a computer.'))),
      ),
    );
  }
}

/// Opens [c], a space of a circle, in the pane: beside the circle's list in a wide window, over it on a phone.
void openCircleSpace(BuildContext context, VoiceChannel c) {
  final shell = AppShell.maybeOf(context);
  // A blend more than one of this device's circles is in: opened from this circle's list, it is written in as this
  // circle (lib/circles/blends.dart cameBy).
  Circles.instance.blends.cameBy(c);
  openCircleSpaceSeed.value = c.seed;
  Voice.instance.markRead(c);
  if (shell == null) {
    push<void>(context, (_) => circleSpacePage(c));
    return;
  }
  shell.show(circleSpacePage(c, key: ValueKey('circle-space-page-${c.seed}')), showing: 'circle');
}

/// A space pressed in the circle's list. Beside the pane (a computer, an unfolded Fold) a voice space's call is come
/// into at once and shown, where it took a second press on Join voice in its page (GMFB-72: "join a voice chat when
/// clicking on a space in the sidebar"). On a phone it opens as before: its page there is the chat, or who is talking
/// with Join under them, and a press on a row of a list is too easy to make by chance to start the microphone.
///
/// It comes in as Join voice does, leaving any other call first (Voice.join), and only where Join would: not into a
/// call this device is in or coming into already, a space its role may not talk in or it was put out of (the page
/// says so, and its chat is still to read), an SMS space (it is pressed to text) or an open space, whose floor is
/// walked onto with its own Join. The space's menu still has Open, which opens it without the call.
void pressCircleSpace(BuildContext context, CircleSpaceView s, {required bool wide}) {
  final c = s.channel;
  openCircleSpace(context, c);
  final voice = Voice.instance;
  if (!core.circlePress((
    wide: wide, shell: AppShell.maybeOf(context) != null, kind: core.SpaceKind.values.byName(c.kind.name),
    calls: Sms.callsHere, sms: smsTexterOf(s.space) != null,
    joined: voice.session?.channel.room == c.room, joining: voice.joining?.room == c.room,
    allowed: Circles.instance.allows(c, CirclePerm.voice), removed: voice.heldHangout(c)?.putOut != null, outside: s.blendOut,
  ))) {
    return;
  }
  unawaited(() async {
    try {
      await joinPressedSpace(c);
    } catch (e) {
      // As Join voice says it (HangoutScreen).
      if (context.mounted) toast(context, 'Couldn\'t join: ${e is StateError ? e.message : e}', tone: GlacierToastTone.danger);
    }
  }());
}

/// How a pressed space's call is come into: Voice.join, or a test's own in its place.
@visibleForTesting
Future<void> Function(VoiceChannel c) joinPressedSpace = _joinPressed;
Future<void> _joinPressed(VoiceChannel c) => Voice.instance.join(c);

/// Puts [joinPressedSpace] back after a test.
@visibleForTesting
void resetJoinPressedSpace() => joinPressedSpace = _joinPressed;

/// Opens [c]'s settings over the whole window, with their own sidebar (lib/ui/circles/circle_settings.dart).
void openCircleSettings(BuildContext context, Circle c) => openCircleSettingsFull(context, c.seed);

/// Opens a new space for [c] (under [section], where asked for under one) in the pane, as its settings open.
void openCircleNewSpace(BuildContext context, Circle c, {String? section}) {
  final shell = AppShell.maybeOf(context);
  if (shell == null) {
    push<void>(context, (_) => NewCircleSpaceScreen(circle: c, section: section));
    return;
  }
  shell.show(NewCircleSpaceScreen(key: ValueKey('circle-new-${c.seed}-${section ?? ''}'), circle: c, section: section), showing: 'circle-new');
}

/// A circle's own page: its list of spaces, drawn again whenever the circle, a call, the space open or a Files
/// space's list changes; a line saying so where the circle was left meanwhile.
class CircleScreen extends StatelessWidget implements UsagePage {
  const CircleScreen({super.key, required this.seed, this.onBack});

  /// The circle's seed: it is read from Circles each time it changes.
  final String seed;

  /// Back to the conversations; the list's own navigator's pop where not given.
  final VoidCallback? onBack;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'circle';

  @override
  Widget build(BuildContext context) {
    final circles = Circles.instance;
    final voice = Voice.instance;
    return ListenableBuilder(
      // All but what is written in the spaces and their being read, which the list in it follows by itself.
      listenable: Listenable.merge([circles, voice.people, openCircleSpaceSeed, _musicShown]),
      builder: (context, _) {
        final c = circles.bySeed(seed);
        final back = onBack ?? () => Navigator.of(context).maybePop();
        if (c == null) {
          // Left meanwhile (here, or on the phone or computer).
          return GhostPage(title: 'Circle', onBack: back, body: const Center(child: Tr('You left this circle.')));
        }
        // Of the files only how many its Files spaces hold, whether that is still being read, and the circle's own
        // picture where it came late: the store tells of every piece of a file on its way too, and of one that fails.
        // Of the friends only the names said here.
        final shelves = [for (final s in c.spaces) if (s.kind == SpaceKind.files) c.channelOf(s)];
        return Watched(
          listenable: Listenable.merge([FilesStore.instance, Buddies.instance]),
          of: () => [
            for (final f in shelves) ...[FilesStore.instance.loadingCount(f), FilesStore.instance.heldCount(f)],
            CircleFulls.cameAfterAll(c),
            for (final s in c.spaces) ...namesIn(c.channelOf(s)),
          ],
          builder: (context) {
            // The window is named for the circle while its list is open (lib/ui/shell/window_title.dart).
            // One for each time this is drawn: every row is drawn again with it, and until the next only the rows of the
            // spaces something was said in (CircleView.drawnFor).
            final drawnFor = Object();
            CircleView view(BuildContext context) => circleView(context, c, onBack: back, drawnFor: drawnFor);
            // The list in it draws the same view first, and makes one of its own once something was said.
            final first = view(context);
            CircleView? fresh = first;
            return WindowTitle(
              name: c.name,
              circle: true,
              child: CircleList(
                view: first,
                // During the first replay the roster listener above already
                // observes room readiness. Don't rescan every thread per packet.
                list: circles.loadingPeople(c) ? null : Watched(listenable: voice, of: () => [for (final s in c.spaces) ...spokenIn(c.channelOf(s))], builder: (context) {
                  final now = fresh ?? view(context);
                  fresh = null;
                  return CircleSpaceList(view: now);
                }),
              ),
            );
          },
        );
      },
    );
  }
}

/// What is said in [channel] as its row shows it: its counts, its newest message and its threads (CircleSpaceView.said).
List<Object?> spokenIn(VoiceChannel channel) {
  final voice = Voice.instance;
  if (voice.loadingHistory(channel)) return const [true];
  return [voice.unreadIn(channel), voice.mentionsIn(channel), voice.lastMessage(channel), for (final th in voice.threadsIn(channel)) ...[th.root, th.count, th.lastAt]];
}

/// The names a row says of [channel]'s people that this device knows itself, not the space ([Voice.nameOf]): who is in
/// its call, and who wrote last where the message has no name with it. A friend takes another while the row is on the
/// screen, and someone in the call becomes known, neither of which the space tells.
List<String> namesIn(VoiceChannel channel) {
  final voice = Voice.instance;
  final last = voice.loadingHistory(channel) ? null : voice.lastMessage(channel);
  return [for (final id in voice.inChannel(channel)) voice.nameOf(id), if (last != null && last.name.isEmpty) voice.nameOf(last.from)];
}

/// What plays in the call this device is in, changing only as the song does: the music itself says where it is every
/// few seconds, and the list is not drawn again for that.
final _musicShown = _MusicShown();

class _MusicShown extends ChangeNotifier {
  _MusicShown() {
    SpotifyMusic.instance.addListener(_look);
    _look();
  }
  ({String song, String? cover})? now;
  void _look() {
    final song = SpotifyMusic.instance.state?.now?.song;
    final next = song == null ? null : (song: song.shown, cover: song.coverUrl);
    if (next == now) return;
    now = next;
    notifyListeners();
  }
}

/// The music in [channel]'s call: as the call says it where this device is in it ([here]), else as its DJ greeted the
/// space. None where the circle has Spotify off.
({String song, String? cover})? _musicIn(VoiceChannel channel, {required bool here}) {
  final enabled = Circles.instance.pluginOnIn(channel, SpotifyPlugin.pluginId) == true;
  switch (core.circleMusic(here, enabled)) {
    case core.CircleMusic.silent:
      return null;
    case core.CircleMusic.local:
      return _musicShown.now;
    case core.CircleMusic.remote:
      final song = Voice.instance.heldHangout(channel)?.musicInCall;
      return song == null ? null : (song: song, cover: null);
  }
}

String _author(HangoutMessage message, String? me) =>
    core.circleAuthor(from: message.from, me: me, name: message.name, mine: 'You') ?? Voice.instance.nameOf(message.from);

/// How many times [circleView] ran (test/ui/circles/perf_audit6_circleside_test.dart).
@visibleForTesting
int circleViewRuns = 0;

/// [c] as its list draws it, as it stands now.
CircleView circleView(BuildContext context, Circle c, {required VoidCallback onBack, Object? drawnFor}) {
  circleViewRuns++;
  final circles = Circles.instance;
  final voice = Voice.instance;
  final wide = AppShell.wideOf(context);
  final showing = AppShell.maybeOf(context) == null || AppShell.showingOf(context) == 'circle';
  final loadingSpaces = circles.loadingSpaces(c);
  // Keep known channel names usable. Reveal previews and nested threads
  // together so each room finishing doesn't push the next channel down.
  final gathering = circles.gatheringPeople(c);
  final spaces = [
    if (!loadingSpaces) for (final s in c.spaces)
      () {
        final channel = c.channelOf(s);
        final session = voice.session;
        final room = voice.hangoutFor(channel);
        final preview = core.circleSpacePreview((
          voice: channel.hasVoice,
          joined: session?.channel.room == channel.room ? session!.members.keys.toList() : null,
          nearby: voice.inChannel(channel),
          stageMe: room != null && room.stage ? room.me : null,
          gathering: gathering,
          historyLoading: !gathering && voice.loadingHistory(channel),
          kind: core.SpaceKind.values.byName(s.kind.name),
          fileLoading: FilesStore.instance.loadingCount(channel),
          files: FilesStore.instance.heldCount(channel),
          blend: channel.blend,
          removed: circles.blends.outOf(s.seed),
        ));
        final last = preview.history ? voice.lastMessage(channel) : null;
        final people = [
          for (final person in preview.people)
            () {
              final shows = voice.pictureOf(channel, person.id);
              final name = person.own ? 'You' : voice.nameOf(person.id);
              return CircleVoicePerson(id: person.id, name: name, camera: shows.camera, screen: shows.screen);
            }(),
        ];
        return CircleSpaceView(
          space: s,
          channel: channel,
          loadingPreview: preview.loading,
          blendOut: preview.outside,
          unread: preview.history ? voice.unreadIn(channel) : 0,
          mentions: preview.history ? voice.mentionsIn(channel) : 0,
          lastMessage: last == null ? null : '${_author(last, room?.me)}: ${last.summary}',
          lastAt: last == null ? null : DateTime.fromMillisecondsSinceEpoch(last.at),
          inVoice: [for (final person in people) person.name],
          people: people,
          here: preview.here,
          listening: core.circleListeners([for (final person in preview.people) if (person.listener case final id?) room!.listens(id)]),
          music: people.isEmpty ? null : _musicIn(channel, here: preview.here),
          files: preview.files,
          threads: preview.history ? voice.threadsIn(channel) : const [],
        );
      }(),
  ];
  // As the circle's roles say (lib/circles: CirclePerm): its spaces, and inviting.
  final options = core.circleScreenOptions(
    wide: wide, showing: showing, selected: openCircleSpaceSeed.value, loading: loadingSpaces, edit: circles.can(c, CirclePerm.spaces),
  );
  final canEdit = options.edit;
  return CircleView(
    circle: c,
    replaying: loadingSpaces,
    spaces: spaces,
    selected: options.selected,
    wide: wide,
    canEdit: canEdit,
    online: circles.onlineIn(c),
    drawnFor: drawnFor,
    onOpen: (s) => pressCircleSpace(context, s, wide: wide),
    onSpaceMenu: (s) => showCircleSpaceMenu(context, c, s),
    // A thread pressed (GMFB-102): asked of the space's chat, which opens it as it is drawn, then the space opened.
    onThread: (s, th) {
      HangoutChat.threadAsked.value = (seed: s.channel.seed, root: th.id, write: false);
      pressCircleSpace(context, s, wide: wide);
    },
    onThreadMenu: (s, th) {
      void open(bool write) {
        HangoutChat.threadAsked.value = (seed: s.channel.seed, root: th.id, write: write);
        pressCircleSpace(context, s, wide: wide);
      }
      final room = Voice.instance.hangoutFor(s.channel);
      threadMenu(context, open: () => open(false),
        write: room != null && room.mayWriteIn(th.id) ? () => open(true) : null,
        jump: () {
          Snoozed.instance.showOnOpen(Snoozed.space(s.channel.room), th.id);
          pressCircleSpace(context, s, wide: wide);
        },
      );
    },
    // Arranged where it is drawn, with a mouse (GMFB-139): each change a new manifest, as the Arrange page's.
    onPlaceSpace: canEdit ? (seed, grouping, {before}) => unawaited(circles.placeSpace(circles.bySeed(c.seed) ?? c, seed, grouping, before: before)) : null,
    onMoveGrouping: canEdit ? (name, index) => unawaited(circles.moveGrouping(circles.bySeed(c.seed) ?? c, name, index)) : null,
    onGroupingMenu: canEdit ? (name) => showCircleGroupingMenu(context, c, name) : null,
    onListMenu: canEdit ? () => showCircleListMenu(context, c) : null,
    onNewSpace: ({String? section}) => canEdit ? openCircleNewSpace(context, c, section: section) : null,
    onSettings: () => openCircleSettings(context, c),
    onInvite: () => circles.can(c, CirclePerm.invite) ? showCircleInvite(context, c) : toast(context, 'Your role in ${c.name} can\'t invite people.'),
    onBack: onBack,
    onMenu: () => showCircleMenu(context, c),
    onMenuAt: (at) => showCircleMenu(context, c, anchor: at),
  );
}

/// A circle's menu: mark as read, invite, new space, arranging, settings, leave.
/// [folders]: asked for on the rail, what moves it into a folder there or out of one.
void showCircleMenu(BuildContext context, Circle c, {Offset? anchor, List<Choice> folders = const []}) {
  final circles = Circles.instance;
  final canEdit = circles.can(c, CirclePerm.spaces);
  showChoices(context, anchor: anchor, anchorRight: anchor != null && Directionality.of(context) == TextDirection.ltr, title: c.name, choices: [
    if (anchor != null) Choice('Circle settings', Lucide.settings, () => openCircleSettings(context, c)),
    // Its members here too, where the dock is the same on every page and has no Members of its own (NavStyle.unified).
    // Every space in it read at once, its unread mark gone from the list and the rail.
    Choice('Mark as read', Lucide.checkCheck, () => circles.markRead(c)),
    ?dashboardChoice(context, TldrScope.circle(c)),
    // In the shell's aside; where there is no shell to hold one, the drawer.
    Choice('Members', Lucide.users, () {
      final live = AppShellState.live;
      final shell = AppShell.maybeOf(context) ?? (live != null && live.mounted ? live : null);
      shell != null ? shell.toggleCircleMembers(c) : unawaited(showCircleMembers(context, c));
    }),
    if (circles.can(c, CirclePerm.invite)) Choice('Invite people', Lucide.userPlus, () => showCircleInvite(context, c)),
    if (canEdit) Choice('New space', Lucide.plus, () => openCircleNewSpace(context, c)),
    if (canEdit) Choice('Arrange spaces', Lucide.listTree, () => push<void>(context, (_) => ArrangeCircleSpacesScreen(seed: c.seed)), hint: 'Move, rename or delete them'),
    // Where a circle's settings are, the dock's cog being the app's. Someone who may change nothing still sees them,
    // read only (circle_settings.dart).
    ...folders,
    if (anchor == null) Choice('Circle settings', Lucide.settings, () => openCircleSettings(context, c)),
    Choice('Leave circle', Lucide.logOut, () => confirmLeaveCircle(context, c), danger: true),
  ]);
}

/// The circle's list pressed with the other button where there is no space (GMFB-139, Matt: "have a right click menu
/// on the sidebar in circles to be able to create headings"): a new space, or a new grouping to drag spaces into.
void showCircleListMenu(BuildContext context, Circle c) {
  showChoices(context, title: c.name, choices: [
    Choice('New space', Lucide.plus, () => openCircleNewSpace(context, c)),
    Choice('New grouping', Lucide.listTree, () => askNewCircleGrouping(context, c), hint: 'Drag spaces under it'),
  ]);
}

/// Asks the new grouping's name, and adds it to [c] at the end of its list.
void askNewCircleGrouping(BuildContext context, Circle c) => askCircleWords(context, title: 'New grouping', then: (name) async {
      final circles = Circles.instance;
      final have = circles.bySeed(c.seed) ?? c;
      final check = core.circleGroupingName(name, have.groupings);
      if (check == core.GroupingName.empty) return;
      if (check == core.GroupingName.known) {
        toast(context, 'There\'s a grouping called $name already.');
        return;
      }
      await circles.addGrouping(have, name);
    });

/// A grouping's menu in a circle's list (GMFB-139): a new space in it, rename it, or take it out, its spaces staying.
void showCircleGroupingMenu(BuildContext context, Circle c, String name) {
  final circles = Circles.instance;
  showChoices(context, title: name, choices: [
    Choice('New space in $name', Lucide.plus, () => openCircleNewSpace(context, c, section: name)),
    Choice('New grouping', Lucide.listTree, () => askNewCircleGrouping(context, c)),
    Choice('Rename grouping', Lucide.pencil, () => askCircleWords(context, title: 'Rename $name', initial: name, then: (to) => circles.renameGrouping(circles.bySeed(c.seed) ?? c, name, to))),
    Choice('Remove grouping', Lucide.trash2, () => circles.removeGrouping(circles.bySeed(c.seed) ?? c, name), hint: 'Its spaces stay, under no grouping', danger: true),
  ]);
}

/// A space's menu in a circle: open, and for whoever may change the circle, its settings, rename, grouping, arrange
/// and delete.
void showCircleSpaceMenu(BuildContext context, Circle c, CircleSpaceView s) {
  final circles = Circles.instance;
  final actions = core.circleSpaceActions(
    edit: circles.can(c, CirclePerm.spaces), blend: s.space.isBlend, guest: s.space.blendGuest != null,
    hostRoom: s.space.blendHost?.roomForMore, outside: s.blendOut,
  );
  showChoices(context, title: '${s.name} · ${s.blend ? 'Blend' : spaceKindTitle(s.kind)}', choices: [
    Choice('Open', spaceKindIcon(s.kind), () => openCircleSpace(context, s.channel)),
    // This space alone read, where the circle's menu reads them all (GMFB-140).
    Choice('Mark as read', Lucide.checkCheck, () => Voice.instance.markRead(s.channel)),
    // Its own settings page: Admins only, to make a call private, is there.
    if (actions.settings)
      Choice('Settings', Lucide.settings, () => push<void>(context, (_) => SpaceSettingsPage(seed: c.seed, spaceSeed: s.seed)), hint: s.kind.hasVoice ? 'Make the call private, and more' : null),
    // A space this circle has opened to blend: one more circle invited (lib/ui/circles/blend_invite.dart), by a press
    // on one of this device's other circles, to a friend, or as a link.
    if (actions.invite)
      Choice('Invite a circle', Lucide.plus, () => showInviteCircle(context, circles.bySeed(c.seed) ?? c, s.seed), mark: const BlendMark(size: 18), hint: 'Into this blend'),
    // Any space of this circle's own opened to other circles: what Open to blend in its settings does, and straight
    // on to who to invite. No invite is made until one is sent.
    if (actions.share)
      Choice('Open to blend', Lucide.plus, () async {
        final ok = await circles.blends.enable(circles.bySeed(c.seed) ?? c, s.seed);
        if (!context.mounted) return;
        if (!ok) return toast(context, 'Couldn\'t open {space} to blend'.tf({'space': s.name}), tone: GlacierToastTone.danger);
        unawaited(showInviteCircle(context, circles.bySeed(c.seed) ?? c, s.seed));
      }, mark: const BlendMark(size: 18), hint: 'Share it with other circles'),
    // A blend another circle hosts: this circle taken out of it, or, once it is out, the space taken off the list.
    if (actions.discard)
      Choice('Remove it from the list', Lucide.x, () => unawaited(leaveBlend(context, circles.bySeed(c.seed) ?? c, s.seed)), hint: 'No longer shared with this circle'),
    if (actions.leave)
      Choice('Leave the blend', Lucide.logOut, () => confirmLeaveBlend(context, circles.bySeed(c.seed) ?? c, s.name, s.seed), danger: true),
    if (actions.edit) ...[
      Choice('Rename', Lucide.pencil, () => askCircleWords(context, title: 'Rename ${s.name}', initial: s.name, then: (name) => circles.updateSpace(c, s.seed, name: name))),
      Choice('Grouping', Lucide.listTree, () => askCircleWords(context, title: 'Grouping for ${s.name}', initial: s.section ?? '', hint: 'Spaces in the same grouping are listed together. Leave it empty for none.', then: (h) => circles.updateSpace(c, s.seed, section: h.isEmpty ? null : h, clearSection: h.isEmpty))),
      Choice('Arrange spaces', Lucide.gripVertical, () => push<void>(context, (_) => ArrangeCircleSpacesScreen(seed: c.seed))),
      Choice('Delete space', Lucide.trash2, () => confirmRemoveCircleSpace(context, c, s.space), danger: true),
    ],
  ]);
}

/// Asks first, then leaves [c] on this device and its phone or computer.
void confirmLeaveCircle(BuildContext context, Circle c) {
  showChoices(context, title: 'Leave ${c.name}? It goes from your list; its link brings you back.', choices: [
    Choice('Leave circle', Lucide.logOut, () async {
      final shell = AppShell.maybeOf(context);
      await Circles.instance.leave(c);
      if (shell?.openCircleSeed == c.seed && context.mounted) Navigator.of(context).maybePop();
      if (context.mounted) toast(context, 'Left ${c.name}');
    }, danger: true),
  ]);
}

/// The Circles tab's row for [circle], drawn as a conversation's (ConversationRow), so it has the same card, the same
/// Dial-Up transcript line, its newest activity's time, an unread dot and who is talking: its face, its name, and
/// "Maya is talking", its newest message, or how many spaces it has where nothing was said yet.
class CircleRow extends StatelessWidget {
  const CircleRow({super.key, required this.circle, this.onPress, this.onLongPress, this.selected = false});
  final Circle circle;
  final VoidCallback? onPress;
  final VoidCallback? onLongPress;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final circles = Circles.instance;
    final voice = Voice.instance;
    final channels = circle.channels;
    final rooms = <core.CircleHistory?>[];
    final messages = <HangoutMessage?>[];
    for (final ch in channels) {
      final loading = voice.loadingHistory(ch);
      final message = loading ? null : voice.lastMessage(ch);
      messages.add(message);
      rooms.add(loading ? null : (at: message?.at, unread: voice.unreadIn(ch), mentions: voice.mentionsIn(ch)));
    }
    final summary = core.circleSummary(loading: circles.loadingSpaces(circle), voices: circles.inVoice(circle), rooms: rooms);
    final where = switch (summary.newest) { final i? => channels[i], null => null };
    final newest = switch (summary.newest) { final i? => messages[i], null => null };
    String line;
    if (summary.live != null) {
      final names = summary.speakers.map(voice.nameOf).join(', ');
      line = summary.live == 1 ? talkingAlone(names) : '$names talking';
    } else if (newest != null && where != null) {
      final who = _author(newest, voice.hangoutFor(where)?.me);
      line = '${where.name} · $who: ${newest.summary}';
    } else {
      line = '${circle.spaces.length} ${circle.spaces.length == 1 ? 'space' : 'spaces'}';
    }
    final c = Conversation(
      id: -(circle.seed.hashCode & 0x3fffffff) - 1,
      date: newest == null ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(newest.at),
      people: [Person(address: 'circle:${circle.seed}', name: circle.name)],
      name: circle.name,
      snippet: line,
      unread: summary.unread > 0,
      error: false,
      archived: false,
    );
    return ConversationRow(
      conversation: c,
      loadingPreview: summary.pending,
      unreadCount: summary.unread,
      mentioned: summary.mentioned,
      live: summary.live,
      timed: newest != null,
      selected: selected,
      face: (size) => CircleRowFace(circle: circle, size: size),
      onPress: onPress ?? () => AppShell.maybeOf(context)?.openCircle(circle),
      onLongPress: onLongPress ?? () => showCircleMenu(context, circle),
    );
  }
}

/// A circle's face in its row: round in its colour; in Dial-Up a small square frame as its people's faces have, its
/// icon (or picture) in the page's ink set into it.
class CircleRowFace extends StatelessWidget {
  const CircleRowFace({super.key, required this.circle, required this.size});
  final Circle circle;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (!isBevelChrome(t)) return CircleFace.of(circle, size: size);
    return DialupFace(size: size, child: circle.picture != null ? CircleFace.of(circle, size: size) : Center(child: AppIcon(circleIconOf(circle.icon), size: size * 0.66, color: t.color('app-ink'), wash: false)));
  }
}
