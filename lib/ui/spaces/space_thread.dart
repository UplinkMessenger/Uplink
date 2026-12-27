/// A thread in a space's chat (GMFB-36, from the Uplink gap review: forums and threads were promised in Uplink #1434):
/// replies to one message kept off the chat, with a line under the message saying how many and who wrote last. It opens
/// in the aside at the window's end in a wide window and as a page of its own on a phone (lib/ui/chat/thread_aside.dart).
///
/// A reply in a thread is a message like any other, with `th` naming the message it hangs from (lib/voice/hangout.dart)
/// and that message quoted, so a build from before shows it in the chat as a reply. In the thread it is drawn as the
/// chat draws a message (SpaceLine, lib/ui/calls/hangout_screen.dart): its files, reactions, mentions and edits with it.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import '../../topics/chat_map_data.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart';
import '../../circles/circles.dart' show Circles;
import '../../files/files_store.dart' show FilesStore;
import '../../friends/buddies.dart' show Buddies;
import '../../voice/channels.dart' show Voice;
import '../../files/chat_uploads.dart' show ChatUploads;
import '../../voice/hangout.dart';
import '../common/common.dart';
import '../chat/composer_box.dart' show KeyboardFoot;
import '../calls/hangout_screen.dart' show SpaceComposer, SpaceComposerState, SpaceGoing, SpaceLine;
import '../shell/shell.dart' show ShellAside;
import '../chat/thread_aside.dart';
import '../calls/watched.dart' show DrawnFor, Look;

export '../chat/thread_aside.dart' show ThreadLine, ago;

/// Opens [root]'s thread in [room] as a page of its own. [write]: opened to reply in, so its box has the keys.
/// [uploads], [circles]: the chat's own where it was given any (a test's), the app's otherwise.
Future<void> openThread(BuildContext context, HangoutRoom room, HangoutMessage root, {bool write = false, ChatUploads? uploads, Circles? circles}) =>
    push(context, (_) => SpaceThreadScreen(room: room, root: root, write: write, uploads: uploads, circles: circles));

/// What the thread of [room] that hangs from [root] is called in the shell's aside (ShellAside.id). With '' for
/// [root], what every thread of the room's starts with.
String spaceThreadAsideId(HangoutRoom room, String root) => 'space:${room.channel.seed}:$root';

/// A thread's page, on a phone: the message it hangs from, its replies, and a box to reply in ([SpaceThreadView]).
class SpaceThreadScreen extends StatelessWidget implements UsagePage {
  const SpaceThreadScreen({super.key, required this.room, required this.root, this.write = false, this.uploads, this.circles});
  final HangoutRoom room;
  final HangoutMessage root;
  final bool write;
  final ChatUploads? uploads;
  final Circles? circles;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'space/thread';

  @override
  Widget build(BuildContext context) =>
      GhostPage(title: 'Thread', subtitle: room.channel.name, body: SpaceThreadView(room: room, root: root, write: write, uploads: uploads, circles: circles));
}

/// A thread beside its chat where there is no shell to hold it in its aside (GMFB-36: "threads show as a side panel
/// with a reply count on the message"): the thread's frame ([ThreadAside]) over what its page has ([SpaceThreadView]).
class SpaceThreadPanel extends StatelessWidget {
  const SpaceThreadPanel({super.key, required this.room, required this.root, required this.onClose, this.write = false, this.uploads, this.circles});
  final HangoutRoom room;
  final HangoutMessage root;
  final VoidCallback onClose;
  final bool write;
  final ChatUploads? uploads;
  final Circles? circles;

  /// How wide a chat must be for the panel to stand beside it, and how wide it is there: the aside's own.
  static const besideAt = ShellAside.besideAt;
  static double widthIn(double width) => ShellAside.widthIn(width);

  @override
  Widget build(BuildContext context) => ThreadAside(
        chat: room.channel.name,
        onClose: onClose,
        child: SpaceThreadView(key: ValueKey('thread-${root.id}'), room: room, root: root, write: write, uploads: uploads, circles: circles),
      );
}

/// What a thread shows, in the aside or on its page: the message it hangs from, its replies, and the space's own
/// composer to reply in ([SpaceComposer]): files, stickers, voice messages, emoji and mentions go into the thread as
/// words do.
class SpaceThreadView extends StatefulWidget {
  const SpaceThreadView({super.key, required this.room, required this.root, this.write = false, this.uploads, this.circles});
  final HangoutRoom room;
  final HangoutMessage root;

  /// Opened to reply in ("Reply in thread"): the box has the keys at once. Opened to read (its line pressed), it has
  /// them once it is pressed, so no keyboard comes up over a thread someone only meant to read.
  final bool write;

  /// What sends the thread's files up, and the circles whose roles say who may write: the chat's own ([HangoutChat]).
  final ChatUploads? uploads;
  final Circles? circles;

  @override
  State<SpaceThreadView> createState() => _SpaceThreadViewState();
}

class _SpaceThreadViewState extends State<SpaceThreadView> {
  /// The box the thread is replied in, the space's own.
  var _composer = GlobalKey<SpaceComposerState>();
  final _scroll = ScrollController();

  /// How many times anything but the room may have changed a line of the thread or its box, as the chat beside it counts
  /// it: the circles (whose roles colour the names), the calls, the theme and the rest of what the thread stands in.
  int _around = 0;
  void _aroundChanged() => _around++;
  final _others = Listenable.merge([Circles.instance, Voice.instance.shape]);

  /// How many replies were here at the last look, those still on their way among them: one more, and the list follows
  /// it where it was at its foot.
  int _had = 0;

  /// Someone is blocked, or no longer: the map's marks go by it ([ChatMapData.space]).
  late final Look _blocks;

  ChatUploads get _uploads => widget.uploads ?? FilesStore.instance;

  /// The thread's replies with files still on their way up, oldest first.
  List<OutgoingMessage> get _going {
    final outgoing = widget.room.outgoing;
    return [for (final i in core.pageThreadOutgoing([for (final o in outgoing) o.thread], widget.root.id)) outgoing[i]];
  }

  @override
  void initState() {
    super.initState();
    _others.addListener(_aroundChanged);
    _had = widget.room.threadOf(widget.root.id).length + _going.length;
    // Its newest reply first: drawn from its foot up (ThreadList), a thread opens at what was said last.
    widget.room.addListener(_roomChanged);
    _blocks = Look(Buddies.instance, () => core.windowIds(ChatMapData.blockedIds().toList()), () => setState(() {}));
  }

  @override
  void didUpdateWidget(SpaceThreadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.room != widget.room) {
      oldWidget.room.removeListener(_roomChanged);
      widget.room.addListener(_roomChanged);
    }
    if (identical(oldWidget.room, widget.room) && identical(oldWidget.root, widget.root)) return;
    core.PageDraftPlace place(SpaceThreadView view) => (room: view.room.channel.chatRoom, actor: view.room.me, thread: view.root.id);
    if (core.pageDraftChange(place(oldWidget), place(widget))) {
      _composer = GlobalKey<SpaceComposerState>();
      _had = widget.room.threadOf(widget.root.id).length + _going.length;
    }
  }

  @override
  void setState(VoidCallback fn) {
    _around++;
    super.setState(fn);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _around++;
  }

  @override
  void dispose() {
    widget.room.removeListener(_roomChanged);
    _blocks.dispose();
    _scroll.dispose();
    _others.removeListener(_aroundChanged);
    super.dispose();
  }

  /// A reply came (or went): the list goes to its foot where it was there already, or where the reply is this
  /// person's own. Read further up, it stays where it is.
  void _roomChanged() {
    final replies = widget.room.threadOf(widget.root.id);
    final going = _going.length;
    final editing = _composer.currentState?.editing;
    final plan = core.pageThread((
      previous: _had, going: going, replies: replies.length, last: replies.lastOrNull?.from, me: widget.room.me,
      editing: editing?.id, ids: [if (editing != null) for (final m in replies) m.id],
      foot: _scroll.hasClients && ThreadList.atFoot(_scroll),
    ));
    _had = plan.count;
    if (plan.stopEditing) _composer.currentState?.stopEditing();
    if (plan.follow && _scroll.hasClients) ThreadList.follow(_scroll, this);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final room = widget.room;
    return ListenableBuilder(
      listenable: room,
      builder: (context, _) {
        // The message as it is now (edited since), or as it was opened where it has gone.
        final index = core.pageItem([for (final m in room.messages) m.id], widget.root.id);
        final root = index == null ? widget.root : room.messages[index];
        final replies = room.threadOf(root.id);
        final now = SpaceLine.rulesNow(room);
        // Kept while there is nothing new to say in it, as the chat's lines are.
        Widget line(HangoutMessage m, {required bool first}) => DrawnFor(
              key: ValueKey(m.id),
              of: [...SpaceLine.drawnFrom(room, m), now, first, t, _around],
              builder: (_) => SpaceLine(room: room, message: m, first: first, onDelete: () => room.delete(m), onEdit: () => _composer.currentState?.edit(m)),
            );
        final going = _going;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: ThreadList(
              chat: ChatMapData.threadKey('space:${room.channel.room}', root.id),
              marks: [for (final m in replies.reversed) ChatMapData.space(m, room.me)],
              lead: going.length,
              controller: _scroll,
              padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(3), t.space(3), t.space(3)),
              children: [
                // The message the thread hangs from: never deleted or changed from here, where it would take the
                // thread's place in the chat with it.
                DrawnFor(key: ValueKey('thread-root-${root.id}'), of: [...SpaceLine.drawnFrom(room, root), now, t, _around], builder: (_) => SpaceLine(room: room, message: root)),
                ThreadCount(replies.length),
                for (final (i, m) in replies.indexed)
                  // A run from one person within five minutes is under one face and name, as in the chat.
                  line(m, first: i == 0 || replies[i - 1].from != m.from || m.at - replies[i - 1].at > 5 * 60 * 1000),
                // Replies with files still on their way up, under the rest as in the chat.
                for (final o in going) SpaceGoing(key: ValueKey('going-${o.id}'), room: room, message: o, uploads: _uploads, flat: true),
              ],
            ),
          ),
          KeyboardFoot(
            // The chat's own foot, over the keyboard while it is up: on a phone the thread is a page's body, which the
            // page leaves under the keyboard. The box is its own to draw, as the chat's is.
            child: DrawnFor(
              of: [_composer, room, root.id, widget.uploads, widget.circles, widget.write, t, _around],
              builder: (_) => SpaceComposer(key: _composer, room: room, thread: root.id, uploads: widget.uploads, circles: widget.circles, write: widget.write),
            ),
          ),
        ]);
      },
    );
  }
}
