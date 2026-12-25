/// A chat's map, in the gutter at its right: a short line for each message, one under another, from the oldest held
/// at the top to the newest at the foot. A line's colour and side are who sent it (one's own in the accent from the
/// right, each other person's in their own colour from the left, as their bubbles are), its length how fast the chat
/// was going there (a long line is one of many within a few minutes, a short one stands alone), and the lines of what
/// is on the screen now are the bright ones.
///
/// The map has one size and one spacing: a line a message, [ChatRail.pitch] apart, whatever the chat's length. Where
/// the chat has more lines than the map has room for, the map shows a part of it and is itself scrolled, kept on the
/// part of the chat that is on the screen, as a frame on it.
///
/// It swells where a finger is on it or a mouse is over it, as the Mac's Dock does, the swell following the pointer
/// with a little lag.
///
/// What it does, since its second making:
///
///  * A press on a line goes to that message: the chat is put near it at once and run in the last of the way, and
///    within a quarter of a second the message is in the middle of the screen, exactly (at once, with motion
///    reduced), and stays there while pictures under it load. The chat's list does this itself now
///    (lib/ui/chat/chat_rows.dart): the map used to guess where a row it could not see was, look again a frame later and
///    guess again, fourteen times at most, and among rows of very different heights the guesses went back and forth
///    and ended a screen or more away.
///  * A mouse's button held on it, or a finger held still for [holdFor], takes hold of the chat: drawn along the map,
///    the chat goes to the message whose line is under the pointer, a message a line. UP the map is OLDER, as the map
///    is drawn. The map stays where it is while held, so the same line is never under the pointer twice, and rolls on
///    only when the pointer has held it a moment near its top or its foot, so one hold goes through the whole chat.
///    Let go, it glides back to its frame.
///  * A wheel, two fingers on a trackpad, or a finger drawn over it at once scroll the chat as they do over the chat
///    itself.
///
/// Topics opens an outline of the conversation. Each exchange can be
/// folded at its bracket, in the outline or from its preview. The map keeps the
/// same scale, with a stack in place of the folded exchange's ticks.
library;

import 'dart:async' show Timer, unawaited;
import 'dart:convert' show jsonEncode;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals, setEquals;
import 'package:flutter/gestures.dart' show Drag, GestureBinding, LongPressGestureRecognizer, PointerDeviceKind, PointerScrollEvent, PointerScrollInertiaCancelEvent, TapGestureRecognizer, VerticalDragGestureRecognizer, kPrimaryButton;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../topics/topics.dart';
import '../../kit/settings_type.dart' show bigText, pageText;
import '../../l10n/words.dart';
import '../../sms.dart' show Person;
import '../../ai/summaries.dart';
import 'chat_rows.dart';
import '../common/common.dart' show Choice, showChoices, IconTap, clock, dayHeading, longDay, messageWhen, monthName;
import '../dialup/bevel.dart' show isBevelChrome;
import '../motion/motion.dart' show Pace;
import '../people/person_light.dart' show LitByPerson, PersonLight;

part 'chat_rail_topics.dart';
part 'chat_brackets.dart';
part 'chat_spine.dart';

/// One message, as the map needs it.
@immutable
class RailMark {
  const RailMark({required this.at, required this.who, required this.mine, this.id = '', this.name = '', this.text = '', this.attachment = '', this.quiet = false, this.summarize = true});

  /// A stable message id within its chat, for bookmarks across edits and paging.
  final String id;

  /// Unidentified messages can only be matched while the same mark is held.
  Object get identity => id.isEmpty ? this : id;

  /// When it was sent, in milliseconds.
  final int at;

  /// Who sent it, by anything that tells senders apart (an address, an id); a face is asked for by it.
  final String who;
  final bool mine;

  /// Their name as the chat shows it.
  final String name;
  String get author => mine ? 'You' : (name.trim().isEmpty ? 'Them' : name.trim());
  String get quote => '$author: $excerpt';

  /// Only actual message text is sent to the on-device summarizer.
  final String text;
  final String attachment;
  static final _spaces = RegExp(r'\s+');
  String get excerpt {
    final words = text.trim();
    if (words.isEmpty) return attachment.isEmpty ? 'Attachment' : attachment;
    // A pasted document should cost no more to preview than a short message.
    final head = words.length > 200 ? '${words.characters.take(200)}…' : words;
    return head.replaceAll(_spaces, ' ');
  }

  /// Something that happened, not something said (a join, a pin): a faint line, and no part of a summary.
  final bool quiet;
  final bool summarize;
}

/// One line of the map: one message, or several where there are more messages than lines.
@immutable
class RailTick {
  const RailTick({required this.who, required this.mine, required this.rate, required this.quiet});

  /// Who sent most of what it stands for.
  final String who;
  final bool mine;

  /// How fast the chat was going there, 0 (one message alone) to 1 (many within minutes).
  final double rate;
  final bool quiet;
}

class ChatRail extends StatefulWidget {
  const ChatRail({super.key, required this.controller, required this.marks, required this.child, this.chat = '', this.face, this.turns = false, this.lead = 0, this.follow, this.photos, this.person, this.whole});

  /// For the bar that is the whole of a long chat ([ChatSpine]): the photos in it by their mark's place in [marks],
  /// asked for as it comes out; whose light it has, where the chat is with one person; and how the messages not held
  /// yet are read.
  final Map<int, Future<Uint8List?> Function()> Function()? photos;
  final Person? person;
  final Future<void> Function()? whole;

  /// Resolve the selected section's opening message only when its menu is requested.
  final Choice? Function(String id)? follow;

  /// Transcripts and thread replies have their own presentation but use
  /// the same measured, reverse chronological list and navigation.
  static Widget timeline({
    required ScrollController controller, required String chat, required List<RailMark> marks,
    required int itemCount, required IndexedWidgetBuilder itemBuilder,
    int lead = 0, bool turns = false, EdgeInsets padding = const EdgeInsets.symmetric(vertical: 4),
    ScrollViewKeyboardDismissBehavior? keyboardDismissBehavior,
    ChildIndexGetter? findChildIndexCallback,
  }) => ChatRail(
    controller: controller, chat: chat, marks: marks, lead: lead, turns: turns,
    child: ChatListView.builder(
      controller: controller, reverse: true, chat: chat,
      keyboardDismissBehavior: keyboardDismissBehavior,
      padding: marks.length < fewest ? padding : padding.copyWith(right: gutter),
      itemCount: itemCount,
      idOf: (i) => i >= lead && i - lead < marks.length ? marks[i - lead].identity : null,
      findChildIndexCallback: findChildIndexCallback,
      itemBuilder: itemBuilder,
    ),
  );

  /// How many rows the list has before the first of [marks] (messages still going up, at a space's foot): a mark's
  /// row in the list is its place in [marks] and these.
  final int lead;

  /// The list's own controller, on a list drawn bottom up.
  final ScrollController controller;

  /// The chat's messages, newest first, as its list has them.
  final List<RailMark> marks;

  /// The chat, by anything that tells it from another: another chat's map starts at its foot.
  final String chat;

  /// Start a section at each prompt in an assistant conversation.
  final bool turns;

  final Widget Function(String who, String name, bool mine, double size)? face;

  /// The chat's list, a [ChatListView]: the map asks it which rows are on the screen and sends it to a row.
  final Widget child;

  /// A reminder or a reply link is a request for the actual message.
  /// Unfold its section before the caller locates the message's row.
  static void revealMessage(ScrollController controller, String id) {
    final rail = controller.positions.singleOrNull?.context.storageContext.findAncestorStateOfType<_ChatRailState>();
    if (rail == null || rail._collapsed.isEmpty) return;
    final index = rail.widget.marks.indexWhere((m) => m.id == id);
    if (index < 0 || index >= rail._sectionAt.length) return;
    final section = rail._sectionAt[index];
    if (section == null || !rail._closed(section)) return;
    rail._expand(rail.widget.marks[section.oldest].identity);
    // The old hold may be on a folded row near the bottom of the screen.
    // Follow the requested message as its neighbours regain their heights.
    rail._rows?.hold(controller.position, index + rail.widget.lead);
  }

  /// Leave enough space for the magnified ticks to the right of the preview.
  static const double previewWidth = 376, previewGap = 26;

  /// Fewer messages than this have no map: there is nothing to find one's way in.
  static const fewest = 12;

  /// How wide the map's lines are drawn: twice what they were, as everything of the map's is.
  static const double width = 24;

  /// The room either side of the map, so it is not flush against the window's edge or the bubbles.
  static const double edge = 14;

  /// The gutter a chat's list keeps at its right for the map: its list's right padding.
  static const double gutter = width + edge * 2;

  // At rest the map icon shares the column used by the fold controls.
  static const double bracketWidth = 40, headerHeight = 54;
  static double gutterFor(int count, {BuildContext? context, double small = 38}) =>
      count < fewest ? small : gutter;
  static EdgeInsetsGeometry listPadding(Tokens t, int count) => count >= fewest
      ? EdgeInsets.fromLTRB(t.space(3), t.space(2), gutter, t.space(2))
      : EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), gutterFor(count), t.space(2));

  /// The space from one line to the next, always.
  static const double pitch = 6;

  /// How thick a line is.
  static const double thick = 3.2;

  /// How much a line is magnified [d] away from the finger or pointer: [magnifyMost] times under it, falling away over
  /// about [magnifyReach], as the Dock's icons do.
  static const double magnifyMost = 2.4, magnifyReach = 44;
  static double magnifyAt(double d, [double amount = 1]) => 1 + (magnifyMost - 1) * amount * math.exp(-(d * d) / (2 * _sigma * _sigma));
  static const double _sigma = magnifyReach / 2;

  /// Where a line [d] from the swell's middle goes, swollen by [amount] (0 to 1): the room each line takes grows as it
  /// is magnified, worked as a whole (the sum of [magnifyAt] from the middle out), so every line moves smoothly as the
  /// swell moves, never one jumping as another comes under the pointer. The line under the middle stays where it is,
  /// and those far off are pushed out by [swellPush] at most.
  static double swollen(double d, [double amount = 1]) => d + swellPush * amount * _erf(d / (_sigma * math.sqrt2));

  /// The most a swell pushes a line: (magnifyMost - 1) * sigma * sqrt(pi / 2).
  static const double swellPush = (magnifyMost - 1) * _sigma * 1.2533141373155;

  /// How far a swollen line can be drawn past the map's own box: out of its left side toward the chat, and half its
  /// thickness past its top and foot. The map is painted in a box that much larger ([RailPainter]), so nothing of it is
  /// drawn outside what is painted by itself.
  static const double spill = 32, spillTall = 4;

  /// And past its right side: the round end of one's own line, swollen, reaches a pixel past the map's box there.
  static const double spillRight = 8;

  /// The error function, to within 1.5e-7 (Abramowitz and Stegun 7.1.26).
  static double _erf(double x) {
    final sign = x < 0 ? -1.0 : 1.0;
    final a = x.abs(), t = 1 / (1 + 0.3275911 * a);
    final y = 1 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * math.exp(-a * a);
    return sign * y;
  }

  /// How much of the chat's height the map may take, and its most.
  static const double share = 0.9, tallest = 680;

  /// A line's length, from one message alone to the busiest.
  static const double shortest = 8, longest = 18;

  /// Messages this near in time count toward how fast the chat was going.
  static const int near = 5 * 60 * 1000;

  /// This many near a message is as fast as the map shows.
  static const int busiest = 8;

  /// How long a finger is held still on the map before it takes hold of the chat. A mouse's button takes hold at once:
  /// a mouse does not scroll by dragging, so there is nothing for it to be told apart from.
  static const holdFor = Duration(milliseconds: 300);

  /// A pointer holding the map this near its top or its foot (or past it) rolls the map on, so a hold goes through
  /// the whole chat; and how fast, in lines a second: [rollLeast] at the zone's start, [rollAtEdge] at the map's edge,
  /// more past it, [rollMost] at most.
  static const double rollZone = 36;
  static const double rollLeast = 12, rollAtEdge = 90, rollMost = 240;

  /// How fast the map rolls with the pointer [into] the zone: 0 at its start, 1 at the map's edge, more past it.
  static double rollRate(double into) => into <= 0 ? 0 : math.min(rollMost, rollLeast + (rollAtEdge - rollLeast) * into * into);

  /// A press runs the chat in to its message over this long, from no further than [runway] off: a chat sent far is
  /// put near at once and only the last of the way is run, as the arrow back to the newest does.
  static const runFor = Duration(milliseconds: 240);
  static const double runway = 360;

  /// The lines for [marks] (newest first) in [rows] rows, the newest first.
  static List<RailTick> ticksOf(List<RailMark> marks, int rows) {
    final n = marks.length;
    if (n == 0 || rows <= 0) return const [];
    // How many others are within [near] of each: two pointers down a list in time's order (newest first).
    final rate = List<double>.filled(n, 0);
    var lo = 0, hi = 0;
    for (var i = 0; i < n; i++) {
      while (marks[lo].at - marks[i].at > near) {
        lo++;
      }
      if (hi < i) hi = i;
      while (hi + 1 < n && marks[i].at - marks[hi + 1].at <= near) {
        hi++;
      }
      rate[i] = ((hi - lo) / busiest).clamp(0.0, 1.0);
    }
    if (n <= rows) return [for (var i = 0; i < n; i++) RailTick(who: marks[i].who, mine: marks[i].mine, rate: rate[i], quiet: marks[i].quiet)];
    return [
      for (var r = 0; r < rows; r++)
        () {
          final from = r * n ~/ rows, to = math.max(from + 1, (r + 1) * n ~/ rows);
          final by = <String, int>{};
          var sum = 0.0, quiet = true;
          for (var i = from; i < to; i++) {
            sum += rate[i];
            if (marks[i].quiet) continue;
            quiet = false;
            by[marks[i].who] = (by[marks[i].who] ?? 0) + 1;
          }
          var who = marks[from].who;
          var best = 0;
          by.forEach((k, v) {
            if (v > best) (who, best) = (k, v);
          });
          final of = marks.sublist(from, to).firstWhere((m) => m.who == who, orElse: () => marks[from]);
          return RailTick(who: who, mine: of.mine, rate: sum / (to - from), quiet: quiet);
        }(),
    ];
  }

  @override
  State<ChatRail> createState() => _ChatRailState();
}

class _ChatRailState extends State<ChatRail> with TickerProviderStateMixin {
  bool _live = false;

  /// Long enough for its scroll bar to be the whole of it ([ChatSpine]).
  bool _long = false;

  /// The chat's list, found once it is laid out and kept while it is on the page.
  RenderChatRows? _rows;

  ScrollController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _ease = createTicker(_easeOn);
    _roll = createTicker(_rollOn);
    _glide = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));
    // The chat is sent at each step of the run in, in the frame of the step (and once more as it ends, to where it
    // rests): asked for a frame later, the chat stood still for the run's first frame.
    _run = AnimationController(vsync: this, duration: ChatRail.runFor)
      ..addListener(() {
        if (_run.isAnimating) _go();
      })
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) _go();
      });
    _previewShown = AnimationController(vsync: this, duration: const Duration(milliseconds: 160))
      ..addStatusListener(_syncCard);
    _preview.addListener(_syncCard);
    _c.addListener(_previewSoon);
    _focus.addListener(_previewSoon);
    _glide.addListener(_previewSoon);
    _frame.addListener(_previewSoon);
    ChatTopics.instance.addListener(_named);
    Summaries.instance.addListener(_named);
    _measureSoon();
  }

  @override
  void didUpdateWidget(ChatRail old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, _c)) {
      old.controller.removeListener(_previewSoon);
      _c.addListener(_previewSoon);
      _rows = null;
    }
    if (old.chat != widget.chat) {
      _collapsed.clear();
      _slots = const {};
      _nextSlot = 0;
      _foldRaw = null;
      _remembered.clear();
      _linked.value = null;
      _outline = false;
      _mapOpen = false;
      _rows = null;
      _at = 0;
      _ticksOf = null;
      _newest = null;
      _glide.value = 1;
      _letGo();
      _to = null;
      _run.stop();
      _preview.value = null;
      _previewOff?.cancel();
      _previewShown.value = 0;
      _target = null;
      _focus.value = null;
    }
    _measureSoon();
  }

  @override
  void dispose() {
    ChatTopics.instance.removeListener(_named);
    Summaries.instance.removeListener(_named);
    _previewOff?.cancel();
    _c.removeListener(_previewSoon);
    _preview.dispose();
    _previewShown.dispose();
    _cardContent.dispose();
    _hold?.cancel();
    _pan?.cancel();
    _rollArm?.cancel();
    _ease.dispose();
    _roll.dispose();
    _glide.dispose();
    _run.dispose();
    _linked.dispose();
    _focus.dispose();
    _frame.dispose();
    super.dispose();
  }

  /// The map's lines and the people's colours, kept until the messages change: a build asks for them each time, and
  /// they are a pass over every message.
  List<RailMark>? _ticksOf;
  bool _turns = false;
  List<RailTick> _ticks = const [];
  List<String> _others = const [];

  /// The newest message as the lines were last made, to find it by when more have come.
  RailMark? _newest;

  /// The same message, as far as the map can tell. (Not by its time alone: a network that dates to the second gives
  /// two messages in one second the same time, and the one that came was not counted.)
  static bool _same(RailMark a, RailMark b) => a.at == b.at && a.id == b.id && a.who == b.who && a.mine == b.mine && a.quiet == b.quiet && a.summarize == b.summarize && a.text == b.text;

  void _lines() {
    final m = widget.marks;
    final was = _newest;
    final had = _ticksOf;
    // An edit can change a boundary or summary without changing either end.
    if (had != null && had.length == m.length && _turns == widget.turns) {
      if (identical(had, m)) return;
      var i = 0;
      while (i < m.length && _same(had[i], m[i]) && had[i].name == m[i].name && had[i].attachment == m[i].attachment) {
        i++;
      }
      if (i == m.length) return;
    }
    if (had != null && had.isNotEmpty && m.isNotEmpty) {
      // New messages at the foot: every message is that many lines further up the chat. The map goes up with them, so
      // no line moves on it, and what is held (a message under the pointer, a message gone to) is still that message;
      // the chat's list keeps the row it holds on that message by itself (lib/ui/chat/chat_rows.dart, idOf). The map used
      // to glide from where it was, which drew every line a step up and brought it down again.
      var fresh = 0;
      if (was != null) {
        final grew = m.length - had.length;
        if (grew > 0 && grew <= 64 && grew < m.length && _same(m[grew], was)) {
          fresh = grew;
        } else if (!_same(m.first, was)) {
          for (var i = 1; i < m.length && i <= 64; i++) {
            if (_same(m[i], was)) {
              fresh = i;
              break;
            }
          }
        }
      }
      if (fresh > 0) {
        final by = fresh * ChatRail.pitch;
        _at += by;
        if (_gripAt != null) _gripAt = _gripAt! + by;
        final g = _grip;
        if (g != null) _grip = (at: g.at + by, y: g.y, line: g.line + fresh);
        if (_to != null) _to = _to! + fresh;
      }
      // More messages in the same chat: the map may now go where it could not, and glides there rather than jumping.
      if (had.length != m.length && !context.tokens.reducedMotion) {
        _glideFrom = _at;
        _glide.forward(from: 0);
      }
      // Held at the map's end with nothing further to roll to, and now there is (older messages read in).
      if (had.length != m.length) _rollIfDue();
    }
    _ticksOf = m;
    _turns = widget.turns;
    _newest = m.isEmpty ? null : m.first;
    // A line a message, however many.
    _ticks = ChatRail.ticksOf(m, m.length);
    _others = {for (final x in m) if (!x.mine && !x.quiet) x.who}.toList()..sort();
    _collapsed.addAll(_remembered);
    _sections = ChatTopics.sectionsOf(m, turns: widget.turns, bookmarks: _bookmarks, collapsed: _collapsed);
    if (_collapsed.isNotEmpty) {
      final valid = {
        for (final s in _sections)
          if (_collapsed.containsKey(m[s.oldest].identity) && listEquals(_collapsed[m[s.oldest].identity], _ids(s))) m[s.oldest].identity,
      };
      _collapsed.removeWhere((id, _) => !valid.contains(id));
    }
    _savedMarks = {for (final s in _sections) if (_bookmarks.contains(m[s.oldest].id)) s.oldest};
    // Reserve known colours first so paging in older messages cannot
    // renumber visible sections. Discard openings that have left the map.
    final groups = <int, int>{};
    for (final s in _sections) {
      final slot = _slots[m[s.oldest].identity];
      if (slot != null) groups[s.group] ??= slot;
    }
    _slots = {
      for (final s in _sections)
        m[s.oldest].identity: groups.putIfAbsent(s.group, () => _nextSlot++ % _topicHues.length),
    };
    _sectionAt = List.filled(m.length, null);
    for (final section in _sections) {
      _sectionAt.fillRange(section.newest, section.oldest + 1, section);
    }
    _chunks = null;
    // Keep the current message even on the rail itself. The next hit test
    // runs after paint, so reusing the old index can flash a different topic.
    final point = _preview.value;
    if (point != null && !_previewShown.isDismissed && had != null && point.mark < had.length) {
      final mark = had[point.mark];
      final index = m.indexWhere((x) => mark.id.isNotEmpty ? x.id == mark.id : _same(x, mark));
      _preview.value = index < 0 ? null : (mark: index, y: point.y);
    }
    _syncCard();
    _previewSoon();
  }

  List<ChatSection> _sections = const [];
  List<ChatSection?> _sectionAt = const [];
  List<TopicChunk>? _chunks;
  Map<int, RailTopic> _topicAt = const {};
  int _version = -1;

  // Only complete, matching exchanges are active. A saved exchange can be
  // outside the first page, so keep it until its messages arrive.
  final _collapsed = <Object, List<Object>>{};
  Map<String, List<String>> _remembered = {};
  String? _foldRaw;

  void _readFolds(AppState? app) {
    final raw = widget.chat.isEmpty ? '' : app?.choice(ChatMapStore.foldKey(widget.chat), '') ?? '';
    if (_foldRaw == raw) return;
    _foldRaw = raw;
    _collapsed.removeWhere((key, _) => _remembered.containsKey(key));
    _remembered = ChatMapStore.folds(raw);
    _ticksOf = null;
  }

  void _remember(Object? id) {
    final app = AppState.maybeOf(context);
    if (app == null || widget.chat.isEmpty) return;
    // Start with the stored set so changing a visible fold never drops an
    // older page or a choice made in another pane.
    final saved = ChatMapStore.foldsFor(app, widget.chat);
    if (id == null) {
      saved.clear();
    } else if (id is String) {
      final members = _collapsed[id];
      if (members == null) {
        saved.remove(id);
      } else if (members.every((m) => m is String && m.isNotEmpty)) {
        saved[id] = List<String>.from(members);
      }
    }
    ChatMapStore.saveFolds(app, widget.chat, saved);
  }
  bool _outline = false;
  bool _mapOpen = false;
  final _linked = ValueNotifier<ChatSection?>(null);
  Map<Object, int> _slots = const {};
  int _nextSlot = 0;

  List<Object> _ids(ChatSection s) => [
    for (var i = s.oldest; i >= s.newest; i--)
      if (!widget.marks[i].quiet) widget.marks[i].identity,
  ];

  bool _closed(ChatSection s) => _collapsed.containsKey(widget.marks[s.oldest].identity);

  void _toggle(ChatSection s) {
    final id = widget.marks[s.oldest].identity;
    final opening = s.oldest + widget.lead;
    final rows = _rows;
    _showPreview(false);
    _run.stop();
    _to = null;
    // Keep the top of a visible opening in place. When the topic was
    // selected from elsewhere, bring its first row into the reading area.
    if (rows != null && rows.attached && _c.hasClients && opening < rows.heights.length) {
      final height = _c.position.viewportDimension;
      final top = rows.heights.before(opening + 1) - rows.scrolled;
      final align = top > 64 && top <= height ? top / height : .78;
      rows.hold(_c.position, opening, within: 1, align: align);
    }
    if (_closed(s)) return _expand(id);
    setState(() => _collapsed[id] = _ids(s));
    _remember(id);
    _measureSoon();
  }

  void _expand([Object? id]) {
    setState(() {
      if (id == null) {
        _collapsed.clear();
      } else {
        _collapsed.remove(id);
      }
      // New speech may now rejoin the end of the open section.
      _ticksOf = null;
    });
    _remember(id);
    _measureSoon();
  }

  Map<int, Widget> _foldedRows(Map<int, Color> colors) {
    if (_collapsed.isEmpty) return const {};
    final folded = <int, Widget>{};
    for (final s in _sections) {
      if (!_closed(s)) continue;
      final first = widget.marks[s.oldest];
      folded[widget.lead + s.oldest] = _FoldedExchange(
        key: first.id.isEmpty ? ObjectKey(first) : ValueKey('chat-fold-${first.id}'),
        marks: widget.marks,
        section: s,
        color: colors[s.oldest]!,
        summary: _topicAt[s.oldest]?.label,
        onExpand: () => _toggle(s),
      );
      for (var i = s.newest; i < s.oldest; i++) {
        if (!widget.marks[i].quiet) folded[widget.lead + i] = const SizedBox.shrink();
      }
    }
    return folded;
  }

  int _destination(int index) {
    if (_collapsed.isEmpty || index < 0 || index >= _sectionAt.length) return index;
    final s = _sectionAt[index];
    return s != null && _closed(s) && !widget.marks[index].quiet ? s.oldest : index;
  }

  void _topicLines(AppState? app) {
    final model = ChatTopics.instance;
    if (!ChatTopics.on || widget.chat.isEmpty) {
      _chunks = null;
      _topicAt = const {};
      return;
    }
    if (_chunks == null || model.versionOf(widget.chat) == 0) {
      _chunks = ChatTopics.chunksOf(widget.marks, sections: _sections);
      model.ask(widget.chat, widget.marks, chunks: _chunks, app: app);
    } else if (_version == model.versionOf(widget.chat)) {
      return;
    }
    _version = model.versionOf(widget.chat);
    final topics = model.topicsFor(widget.chat, widget.marks, chunks: _chunks);
    _topicAt = {for (final topic in topics) topic.oldest: topic};
  }

  void _named() {
    if (!mounted || !_shown || widget.chat.isEmpty) return;
    if (ChatTopics.on != (_chunks != null) || (_chunks != null && _version != ChatTopics.instance.versionOf(widget.chat))) {
      setState(() {});
    }
  }

  // The pointer can cross from the map to the card without changing its
  // destination. Follow scrolling and edge rolls even with a still pointer.
  final _preview = ValueNotifier<({int mark, double y})?>(null);
  late final AnimationController _previewShown;
  // The layout follows every pointer move. The text and actions only change
  // at a section boundary or when the card starts or finishes disappearing.
  final _cardContent = ValueNotifier<({ChatSection section, bool interactive})?>(null);

  void _syncCard([AnimationStatus? _]) {
    final mark = _preview.value?.mark;
    final section = mark == null || mark >= _sectionAt.length ? null : _sectionAt[mark];
    _cardContent.value = section == null || _previewShown.isDismissed
        ? null
        : (section: section, interactive: _previewShown.isForwardOrCompleted);
  }

  Timer? _previewOff;
  bool _previewPending = false;

  void _previewSoon() {
    if (_outline || _previewPending || _target == null || (_byTouch && _grip == null)) return;
    _previewPending = true;
    // The list reports its final position during layout. Wait for the map
    // to paint there before matching the pointer against its magnified ticks.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _previewPending = false;
      final y = _target;
      if (!mounted || !_shown || _outline || y == null || (_byTouch && _grip == null)) return;
      final g = _grip;
      final line = g == null ? _lineAt(y) : _under(g);
      final mark = line.round();
      if (mark < 0 || mark >= _sectionAt.length || _sectionAt[mark] == null) {
        _showPreview(false);
        return;
      }
      _preview.value = (mark: mark, y: y.clamp(0.0, _tall));
      _showPreview(true);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _showPreview(bool show, {Duration after = Duration.zero}) {
    _previewOff?.cancel();
    if (!mounted) return;
    void change() {
      if (!mounted) return;
      if (context.tokens.reducedMotion) {
        _previewShown.value = show ? 1 : 0;
      } else if (show) {
        if (!_previewShown.isForwardOrCompleted) _previewShown.forward();
      } else if (_previewShown.isForwardOrCompleted) {
        _previewShown.reverse();
      }
    }

    if (after == Duration.zero) {
      change();
    } else {
      _previewOff = Timer(after, change);
    }
  }

  // Bookmarks store only the opening message ids, never the excerpts or
  // generated summaries. A saved opening is a boundary even after paging.
  String get _bookmarkKey => 'map_bookmarks_${widget.chat}';
  String? _saved;
  Set<String> _bookmarks = {};
  Set<int> _savedMarks = const {};

  void _readBookmarks(AppState? app) {
    final saved = app?.choice(_bookmarkKey, '') ?? '';
    if (_saved == saved) return;
    _saved = saved;
    _ticksOf = null;
    _bookmarks = ChatMapData.bookmarks(app, widget.chat);
  }

  void _bookmark(AppState app, String id) {
    setState(() {
      if (!_bookmarks.remove(id)) _bookmarks.add(id);
      app.keep(_bookmarkKey, jsonEncode(_bookmarks.toList()));
    });
  }

  Widget _card(AppState? app, double height, double width) {
    return SizedBox(
      width: width,
      height: height,
      child: ValueListenableBuilder(
        valueListenable: _cardContent,
        builder: (context, content, _) {
          if (content == null) return const SizedBox.shrink();
          final section = content.section;
          final first = widget.marks[section.oldest];
          final quotes = section.excerpts(widget.marks);
          final summary = _topicAt[section.oldest]?.label;
          final canSave = app != null && widget.chat.isNotEmpty && first.id.isNotEmpty;
          // Move the small opacity layer with the card. Its display list can
          // be retained as the pointer moves, including during a fade.
          return RepaintBoundary(
            child: CustomSingleChildLayout(
              delegate: _PreviewPosition(_preview, MediaQuery.devicePixelRatioOf(context)),
              child: IgnorePointer(
                ignoring: !content.interactive,
                child: FadeTransition(
                  opacity: _previewShown,
                  child: MouseRegion(
                    onEnter: (_) => _showPreview(true),
                    onExit: (_) => _showPreview(false, after: const Duration(milliseconds: 180)),
                    child: Padding(
                      padding: const EdgeInsets.only(right: ChatRail.previewGap),
                      child: _SectionPreview(
                        key: ValueKey('topic-${section.oldest}'),
                        opening: first,
                        title: quotes.first?.quote ?? 'A message'.t,
                        count: section.count,
                        summary: summary,
                        reply: summary != null ? null : first == quotes.first ? section.reply(widget.marks) : quotes.last,
                        collapsed: _closed(section),
                        onToggle: section.count > 1 ? () => _toggle(section) : null,
                        saved: _bookmarks.contains(first.id),
                        follow: () => widget.follow?.call(first.id),
                        onSave: canSave ? () => _bookmark(app, first.id) : null,
                        onJump: () {
                          _showPreview(false);
                          _goTo(section.oldest.toDouble());
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// All surfaces use the same palette, even when summaries are off.
  static const _topicHues = ['#5b8def', '#e0a526', '#4cb782', '#d9658b', '#8a6fdf', '#3fb1c6', '#c97a3a', '#7d9c3c'];

  /// Looks again, once this frame is laid out, at whether there is a map ([_measure]): once a frame however often it
  /// is asked (the list says its length has changed at every frame of some scrolls).
  bool _measures = false;

  void _measureSoon() {
    if (_measures) return;
    _measures = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measures = false;
      _measure();
    });
  }

  /// There is a map where there is a chat to find one's way in: enough messages, and more of them than a screen.
  void _measure() {
    if (!mounted) return;
    var rows = _rows;
    if (rows != null && !rows.attached) rows = null;
    if (rows == null && _c.hasClients) rows = RenderChatRows.under(_c.position);
    final live = rows != null && _c.hasClients && _c.position.hasContentDimensions &&
        (_collapsed.isNotEmpty || (widget.marks.length >= ChatRail.fewest && _c.position.maxScrollExtent > 40));
    if (!live && _live) _drop();
    final long = live && widget.marks.length >= ChatSpine.fewest && _c.position.maxScrollExtent > _c.position.viewportDimension * ChatSpine.screens;
    if (live != _live || long != _long || !identical(rows, _rows)) {
      setState(() {
        _live = live;
        _long = long;
        _rows = rows;
      });
    }
  }

  /// The map is off the page (too few messages for one now, its list gone, another look): whatever held it has let
  /// go, as far as it can know. Its gestures went with it, and a button let go meanwhile is never heard of: it came
  /// back still held, standing still while the chat scrolled, its swell up with nothing over it.
  void _drop() {
    _outline = false;
    _mouse = false;
    _touching.clear();
    _letGo();
    _to = null;
    _run.stop();
    _glide.value = 1;
    _target = null;
    _previewOff?.cancel();
    _previewShown.value = 0;
    _preview.value = null;
    _ease.stop();
    _focus.value = null;
  }

  /// Whether the map was drawn at the last build.
  bool _shown = false;

  /// Which of the messages are on the screen: from how many messages up from the newest to how many, parts of a
  /// message counted (2.5 is half way up the third), so the map moves with the chat and not a line at a time. As the
  /// chat's list last laid them out; by the scroll's share of its whole length until it has. Pulled past an end, as a
  /// phone's list can be, the chat is still at that end here.
  (double, double) _view() {
    final n = widget.marks.length;
    final rows = _rows;
    final seen = rows != null && rows.attached ? rows.view : null;
    if (seen != null) return ((seen.lo - widget.lead).clamp(0.0, n.toDouble()), (seen.hi - widget.lead).clamp(0.0, n.toDouble()));
    if (n == 0 || !_c.hasClients || !_c.position.hasContentDimensions) return (0, n.toDouble());
    final p = _c.position;
    final whole = p.maxScrollExtent + p.viewportDimension;
    if (whole <= 0) return (0, n.toDouble());
    final at = p.pixels.clamp(0.0, p.maxScrollExtent);
    return (at / whole * n, (at + p.viewportDimension) / whole * n);
  }

  /// How far the map itself is scrolled: how much of its lines is below its foot, nothing with the newest message's
  /// line at the foot. Counted from the newest end, as the chat's own scroll is, so older messages loaded in at the
  /// top move no line.
  double _at = 0;

  /// How tall the map is, as last built.
  double _tall = 0;

  /// The least and most the map can be scrolled, [tall] high: at rest at either end of the chat, and a chat whose
  /// lines don't fill it has them in its middle, not at its foot.
  (double, double) _ends(double tall) {
    final whole = widget.marks.length * ChatRail.pitch;
    final double least = whole < tall ? -(tall - whole) / 2 : 0.0;
    return (least, math.max(least, whole - tall));
  }

  /// Where the map is now, [tall] high, and what of the chat is on the screen ([_view]). The lines of what is on the
  /// screen are kept in the map's middle, so the map moves with the chat as a frame on it, as smoothly as the chat
  /// does; at either end of the chat it rests at its own end. While a pointer holds the map it stays where it was
  /// taken hold of ([_gripAt]). Asked at every paint.
  ({double lo, double hi, double at}) _place(double tall) {
    final (lo, hi) = _view();
    final (least, most) = _ends(tall);
    final held = _gripAt;
    double at;
    if (held != null) {
      at = _gripAt = held.clamp(least, most);
    } else {
      at = ((lo + hi) / 2 * ChatRail.pitch - tall / 2).clamp(least, most);
      if (_glide.isAnimating) {
        if ((at - _glideFrom).abs() < 0.01) {
          // Nowhere to glide to (a message came while far back, the map let go of where it belongs): twenty frames of
          // painting the same thing.
          _glide.stop();
        } else {
          at = _glideFrom + (at - _glideFrom) * Curves.easeOutCubic.transform(_glide.value);
        }
      }
    }
    return (lo: lo, hi: hi, at: _at = at);
  }

  /// Where the map was when more messages came in or it was let go of, and its glide from there to where it belongs.
  double _glideFrom = 0;
  late final AnimationController _glide;

  /// Painted again when this changes: the map rolled under a pointer that has not moved.
  final ValueNotifier<int> _frame = ValueNotifier(0);

  // ---- Going to a message -------------------------------------------------------------------------------------------

  /// The line being gone to (a message, parts of it counted: where a hold was let go is seldom a message's middle),
  /// until the chat is there; and whether the list has been told yet (after which, its letting go of the row means
  /// something else has moved the chat, and the going is given up).
  double? _to;
  bool _told = false;

  /// The run in to a message: how far off the chat started ([_runFrom], no more than [ChatRail.runway]), brought to
  /// nothing over [ChatRail.runFor].
  late final AnimationController _run;
  double _runFrom = 0;

  /// Sends the chat to [line] (39 is the fortieth message's middle in the screen's middle). The list puts it there
  /// itself, whether or not the row was ever built, and keeps it there while what is round it loads
  /// (lib/ui/chat/chat_rows.dart).
  void _goTo(double line) {
    final rows = _rows;
    final n = widget.marks.length;
    if (rows == null || !rows.attached || n == 0 || !_c.hasClients) return;
    final to = _to = line.clamp(-0.499, n - 0.501);
    _told = false;
    final row = to.round();
    final still = context.tokens.reducedMotion;
    // From where it is, or from a little way off if it is far: only the last of the way is seen.
    final off = still ? 0.0 : (rows.scrolled - rows.placeOf(_destination(row) + widget.lead, within: to - row + 0.5)).clamp(-ChatRail.runway, ChatRail.runway);
    if (off.abs() < 1) {
      _run.stop();
      _runFrom = 0;
    } else {
      _runFrom = off;
      _run.forward(from: 0);
    }
    // With nothing holding the map it goes to its frame on the new place as the chat does, not at a leap.
    if (_grip == null && !still) {
      _glideFrom = _at;
      _glide.forward(from: 0);
    }
    _go();
  }

  /// To [line] from the bar at the edge: run in to where it is pressed, and kept under the pointer as it is drawn.
  void _along(double line, {required bool press}) {
    if (press) return _goTo(line);
    _run.stop();
    _to = line;
    _told = false;
    _goSoon();
  }

  /// The chat is sent where it is wanted once a frame, however often the pointer moves in it.
  bool _goes = false;

  void _goSoon() {
    if (_goes) return;
    _goes = true;
    WidgetsBinding.instance.scheduleFrameCallback((_) {
      _goes = false;
      // (While the run in is under way each of its steps sends the chat, this frame's too.)
      if (!_run.isAnimating) _go();
    });
  }

  void _go() {
    final rows = _rows;
    final n = widget.marks.length;
    if (!mounted || rows == null || !rows.attached || n == 0 || !_c.hasClients) return;
    final g = _grip;
    double line;
    if (g != null) {
      // Held: the message whose line is under the pointer now.
      line = _under(g);
    } else {
      final to = _to;
      if (to == null) return;
      // Sent by a press, and since moved by something else (a wheel, a finger on the chat): theirs now.
      if (_told && (rows.held == null || rows.strayed(_c.position))) {
        _to = null;
        _run.stop();
        return;
      }
      line = to;
    }
    line = line.clamp(-0.499, n - 0.501);
    final mark = line.round();
    if (g != null && mark != _ticked) {
      _ticked = mark;
      // A tick at a message under a finger, but not one for each of a hundred crossed in a second.
      final now = DateTime.now();
      if (_byTouch && now.difference(_tickedAt).inMilliseconds >= 40) {
        _tickedAt = now;
        unawaited(HapticFeedback.selectionClick());
      }
    }
    final shift = _run.isAnimating ? _runFrom * (1 - Curves.easeOutCubic.transform(_run.value)) : 0.0;
    // A line is a message from its foot to its top: the pointer half way to the next line is the row's top in the
    // screen's middle, which is the next row's foot.
    final row = _destination(mark);
    rows.hold(_c.position, row + widget.lead, within: row == mark ? line - mark + 0.5 : .5, shift: shift);
    _told = true;
    if (g == null && !_run.isAnimating) {
      _to = null;
      // Brought to the newest end, the chat is the chat again: held there, it stayed on its row as messages came,
      // and they came in under the foot, unseen.
      final p = _c.position;
      if (p.hasContentDimensions && p.pixels <= p.minScrollExtent + 0.5) rows.release();
    }
  }

  /// The line under the pointer that holds the map: up the map is older; and the map rolled on under a pointer that
  /// is still has brought another line under it.
  double _under(({double at, double y, double line}) g) => g.line + (g.y - _gripY) / ChatRail.pitch + ((_gripAt ?? g.at) - g.at) / ChatRail.pitch;

  // ---- Scrolling the chat from over the map ------------------------------------------------------------------------

  /// A wheel turned over the map scrolls the chat, as it would over the chat itself: the map stands over the chat's
  /// list, which never hears the wheel there.
  void _wheel(PointerScrollEvent e) {
    if (!_c.hasClients || e.scrollDelta.dy == 0 || _grip != null) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (e) {
      // The chat's list is drawn bottom up, so a turn down the page is toward its start.
      if (_c.hasClients) _c.position.pointerScroll(-(e as PointerScrollEvent).scrollDelta.dy);
    });
  }

  /// Two fingers on a trackpad or a finger drawn over the map: the chat's own drag, with its glide after, and a
  /// finger put down stops a glide as it does on the chat. Not a
  /// mouse, which does not drag the chat either.
  Drag? _pan;
  ScrollHoldController? _hold;

  // ---- The swell ----------------------------------------------------------------------------------------------------

  /// Where down the map the swell is drawn and how far it has come up (0 to 1), if there is one: the lines round it
  /// are drawn larger and further apart, as the Dock swells under the pointer. It follows [_target] at a short lag
  /// ([_easeOn]), so a mouse's every little movement is not drawn.
  final ValueNotifier<({double y, double amount})?> _focus = ValueNotifier(null);

  /// Where a finger is on the map or a mouse over it, if one is; the swell goes when it is lifted or leaves.
  double? _target;
  bool _byTouch = false;
  late final Ticker _ease;
  Duration _eased = Duration.zero;

  /// How long the swell takes to get most of the way to the pointer (a mouse; a finger's is shorter, as the lines
  /// under it are moving with the chat), and to come up or go.
  static const _lagMouse = 0.07, _lagTouch = 0.03, _lagAmount = 0.09;

  void _aim(double? y, {bool touch = false}) {
    // (A finger still down when the page goes is still heard by what it went down on.)
    if (!mounted) return;
    _target = y;
    if (y != null) {
      _byTouch = touch;
      _previewSoon();
    }
    if (context.tokens.reducedMotion) {
      _focus.value = y == null ? null : (y: y, amount: 1);
      return;
    }
    if (y != null && _focus.value == null) _focus.value = (y: y, amount: 0);
    if (!_ease.isActive) {
      _eased = Duration.zero;
      _ease.start();
    }
  }

  void _easeOn(Duration now) {
    final dt = (now - _eased).inMicroseconds / 1e6;
    _eased = now;
    final f = _focus.value;
    if (f == null) {
      _ease.stop();
      return;
    }
    double toward(double from, double to, double lag) => from + (to - from) * (1 - math.exp(-dt / lag));
    final t = _target;
    final y = t == null ? f.y : toward(f.y, t, _byTouch ? _lagTouch : _lagMouse);
    final amount = toward(f.amount, t == null ? 0 : 1, _lagAmount);
    if (t == null && amount < 0.01) {
      _focus.value = null;
      _ease.stop();
      return;
    }
    _focus.value = (y: y, amount: amount);
    if (t != null && (y - t).abs() < 0.2 && amount > 0.99) {
      _focus.value = (y: t, amount: 1);
      _ease.stop();
    }
  }

  /// The fingers on the map now, by pointer: the swell is under the last one put down.
  final Set<int> _touching = {};

  void _lift(int pointer) {
    if (_touching.remove(pointer) && _touching.isEmpty && !_mouse) {
      _aim(null);
      // Leave the card up long enough to tap after lifting a finger.
      _showPreview(false, after: const Duration(milliseconds: 2500));
    }
  }

  // ---- Taking hold of the chat --------------------------------------------------------------------------------------

  /// While a pointer holds the map (a mouse's button down on it, a finger held on it): how far the map was scrolled
  /// when it took hold, where the pointer was, and which message's line it took hold of. The chat is then at the
  /// message whose line is under the pointer, wherever along the map it is drawn. Up the map is older, as the map is
  /// drawn: it went the other way once, the lines following the
  /// finger (Matt, the same day: "it scrolls in reverse when touching holding and scrolling").
  ({double at, double y, double line})? _grip;

  /// Where the pointer holding the map is now, down the map; whether it has been drawn along at all; and the message
  /// last under it, for a tick at each.
  double _gripY = 0;
  bool _drawn = false;
  int? _ticked;
  DateTime _tickedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// How far the map is scrolled while held: where it was taken hold of, rolled on at its ends ([_rollOn]). Null while
  /// nothing holds it, and the map follows the chat.
  double? _gripAt;

  /// A mouse's button holds the map.
  bool _mouse = false;

  /// The swell is put on the pointer, with no lag, while a pointer presses or holds the map: where the swell's middle
  /// is, the line drawn under the pointer is the line that belongs there, and a line more along the map is a message
  /// more. Left to catch up, the lines round the pointer stood out of their places, and the chat was some messages
  /// from the line under it for as long as it moved.
  void _swellAt(double y, {required bool touch}) {
    _aim(y, touch: touch);
    final f = _focus.value;
    if (f != null && f.y != y) _focus.value = (y: y, amount: f.amount);
  }

  /// A pointer takes hold of the map at [y] down it: the chat goes to the message whose line is there, and from then
  /// on to whichever is under the pointer.
  void _take(double y, {required bool touch}) {
    // One thing at a time: not while a finger is scrolling the chat from over the map, nor twice.
    if (_rows == null || widget.marks.isEmpty || _pan != null || _grip != null) return;
    // The line drawn there now, though it be past either end of the chat's lines (a chat too short to fill the map
    // has room over and under them): drawn on from there, the pointer is on a line when the chat is at its message.
    // During a handoff from mouse to touch, the fading swell can push
    // the last tick into the blank margin. A hold there stays at the end.
    final inset = (_tall - widget.marks.length * ChatRail.pitch) / 2;
    final drawn = inset > 0 && (y < inset || y > _tall - inset)
        ? (_tall - inset - y) / ChatRail.pitch - .5
        : _lineAt(y);
    final line = drawn.roundToDouble();
    // Then the swell on the pointer, and the map moved by as much as the swell had that line out of its place (a
    // mouse pressed while still moving has the swell some way behind it): the line pressed is still the one under the
    // pointer, and stays so.
    _swellAt(y, touch: touch);
    final (least, most) = _ends(_tall);
    final at = (y - _tall + (drawn + 0.5) * ChatRail.pitch).clamp(least, most);
    _grip = (at: at, y: y, line: line);
    _gripAt = at;
    _gripY = y;
    _previewSoon();
    _drawn = false;
    _ticked = _markAt(y);
    if (touch) unawaited(HapticFeedback.selectionClick());
    // It rolls only once held a moment, moved or not: a press at the map's top that slipped a pixel rolled it some
    // lines on, and a button held quite still there never rolled it. (A finger has held it that long already.)
    _rollArm?.cancel();
    _rolls = touch;
    if (!touch) {
      _rollArm = Timer(ChatRail.holdFor, () {
        _rolls = true;
        _rollIfDue();
      });
    }
    _goTo(line);
    _rollIfDue();
  }

  /// The pointer holding the map is now at [y] down it.
  void _draw(double y, {required bool touch}) {
    if (_grip == null) return;
    final moved = y != _gripY;
    if (moved) _drawn = true;
    _gripY = y;
    _swellAt(y, touch: touch);
    _rollIfDue();
    // (Moved sideways only, the chat is where it was.)
    if (moved) _goSoon();
  }

  /// The pointer lets go: the map glides back to its frame on what is on the screen, and the chat goes on to where it
  /// was brought, the list still holding that message in its place until the chat is next scrolled.
  void _letGo() {
    final g = _grip;
    if (g == null) return;
    final n = widget.marks.length;
    // Drawn along: what is left of the run in goes on, to the line let go on. (It was stopped where it stood: a press
    // that slipped a pixel and was let go at once left the chat most of a screen short of its message.) Only
    // pressed: it goes on to the message pressed.
    if (_drawn && n > 0) _to = _under(g).clamp(-0.499, n - 0.501);
    _grip = null;
    _gripAt = null;
    _ticked = null;
    _rollArm?.cancel();
    _rolls = false;
    _roll.stop();
    if (mounted && !context.tokens.reducedMotion) {
      _glideFrom = _at;
      _glide.forward(from: 0);
    }
    _frame.value++;
    // Once more, where it is to rest: the list is told, and at the newest end is let go.
    _goSoon();
  }

  /// The map rolls on while the pointer holding it is near its top or its foot, or past them, so one hold goes
  /// through the whole chat: toward older messages at the top, newer at the foot, faster the further in.
  late final Ticker _roll;
  Duration _rolled = Duration.zero;

  /// Whether the hold has lasted long enough to roll, and what waits for that.
  bool _rolls = false;
  Timer? _rollArm;

  /// How fast the map is to roll now, in lines a second: over 0 toward older messages.
  double _rollBy() {
    if (_grip == null || !_rolls || _tall <= 0) return 0;
    if (_gripY < ChatRail.rollZone) return ChatRail.rollRate((ChatRail.rollZone - _gripY) / ChatRail.rollZone);
    if (_gripY > _tall - ChatRail.rollZone) return -ChatRail.rollRate((_gripY - (_tall - ChatRail.rollZone)) / ChatRail.rollZone);
    return 0;
  }

  /// Starts the roll where it is due and has somewhere to go.
  void _rollIfDue() {
    if (!mounted || _roll.isActive) return;
    final by = _rollBy(), at = _gripAt;
    if (by == 0 || at == null) return;
    final (least, most) = _ends(_tall);
    if (by > 0 ? at >= most : at <= least) return;
    _rolled = Duration.zero;
    _roll.start();
  }

  void _rollOn(Duration now) {
    final dt = (now - _rolled).inMicroseconds / 1e6;
    _rolled = now;
    final by = mounted ? _rollBy() : 0.0;
    final at = _gripAt;
    if (by == 0 || at == null) {
      _roll.stop();
      return;
    }
    if (dt <= 0) return;
    final (least, most) = _ends(_tall);
    final next = (at + by * ChatRail.pitch * dt).clamp(least, most);
    if (next == at) {
      // At an end: nothing to do until there is more (older messages read in start it again, [_lines]), and no frame
      // asked for meanwhile.
      _roll.stop();
      return;
    }
    _gripAt = next;
    _drawn = true;
    _frame.value++;
    _go();
  }

  /// Which message's line is drawn at [y] down the map, swollen as it is, parts of a line counted: 39 is the middle
  /// of the fortieth line from the newest, 39.5 half way to the next.
  double _lineAt(double y) {
    final f = _focus.value;
    var base = y;
    if (f != null) {
      // Back through the swell: where the line drawn at [y] would be without it.
      final d = y - f.y;
      var lo = d - ChatRail.swellPush - 1, hi = d + ChatRail.swellPush + 1;
      for (var k = 0; k < 40; k++) {
        final mid = (lo + hi) / 2;
        if (ChatRail.swollen(mid, f.amount) < d) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      base = (lo + hi) / 2 + f.y;
    }
    return (_at + _tall - base) / ChatRail.pitch - 0.5;
  }

  /// The message whose line is drawn nearest [y] down the map.
  int _markAt(double y) {
    final n = widget.marks.length;
    return n == 0 ? 0 : _lineAt(y).round().clamp(0, n - 1);
  }

  static const _fingers = {PointerDeviceKind.touch, PointerDeviceKind.stylus, PointerDeviceKind.invertedStylus, PointerDeviceKind.unknown};

  /// The map's gestures. A mouse's button down on it takes hold at once and every move of it is followed (it is alone
  /// among the mouse's gestures here, so it has the press from the start; were anything over the map to want a
  /// mouse's drag too, the two would be told apart by the usual slop). A finger's press goes to the message, held
  /// still for [ChatRail.holdFor] it takes hold, and drawn at once it scrolls the chat; a trackpad's two fingers
  /// scroll. Each gets the device's own slop, as the chat's list does.
  void _sectionMenu(TapUpDetails tap) {
    if (_sectionAt.isEmpty) return;
    final index = _markAt(tap.localPosition.dy);
    if (index < 0 || index >= _sectionAt.length) return;
    final section = _sectionAt[index];
    if (section == null) return;
    final id = widget.marks[section.oldest].id;
    final identity = widget.marks[section.oldest].identity;
    final chat = widget.chat;
    final closed = _closed(section);
    final app = AppState.maybeOf(context);
    _showPreview(false);
    showChoices(context, choices: [
      Choice('Jump to section', Lucide.arrowUp, () {
        if (!mounted || chat != widget.chat) return;
        final at = widget.marks.indexWhere((m) => m.identity == identity);
        if (at >= 0 && at < widget.marks.length) _goTo(at.toDouble());
      }),
      if (section.count > 1)
        Choice(closed ? 'Expand topic' : 'Collapse topic', closed ? Lucide.chevronsUpDown : Lucide.chevronsDownUp, () {
          if (!mounted || chat != widget.chat) return;
          final current = _sections.where((s) => widget.marks[s.oldest].identity == identity).firstOrNull;
          if (current != null && current.count > 1 && _closed(current) == closed) _toggle(current);
        }),
      if (app != null && widget.chat.isNotEmpty && id.isNotEmpty)
        Choice(_bookmarks.contains(id) ? 'Remove bookmark' : 'Bookmark', Lucide.bookmark, () {
          if (mounted) _bookmark(app, id);
        }),
      ?widget.follow?.call(id),
    ]);
  }

  Widget _gestures(BuildContext context, Widget child) {
    final settings = MediaQuery.maybeGestureSettingsOf(context);
    final behaviour = ScrollConfiguration.of(context);
    return GestureDetector(onSecondaryTapUp: _sectionMenu, child: Listener(
      onPointerSignal: (e) {
        if (e is PointerScrollEvent) {
          _wheel(e);
        } else if (e is PointerScrollInertiaCancelEvent && _c.hasClients) {
          // Fingers rested on a trackpad stop the chat's glide, as they do over the chat.
          _c.position.pointerScroll(0);
        }
      },
      onPointerHover: (e) {
        if (_touching.isEmpty && !_mouse) _aim(e.localPosition.dy);
      },
      onPointerDown: (e) {
        if (!_fingers.contains(e.kind)) return;
        _touching.add(e.pointer);
        if (_grip == null) _aim(e.localPosition.dy, touch: true);
      },
      onPointerMove: (e) {
        if (_touching.contains(e.pointer) && _grip == null) _aim(e.localPosition.dy, touch: true);
      },
      onPointerUp: (e) => _lift(e.pointer),
      onPointerCancel: (e) => _lift(e.pointer),
      child: RawGestureDetector(
        key: const ValueKey('chat-rail'),
        behavior: HitTestBehavior.opaque,
        gestures: {
          _MouseHold: GestureRecognizerFactoryWithHandlers<_MouseHold>(
            _MouseHold.new,
            (r) => r
              ..gestureSettings = settings
              ..onDown = (d) {
                _mouse = true;
                _take(d.localPosition.dy, touch: false);
              }
              ..onUpdate = ((d) => _draw(d.localPosition.dy, touch: false))
              ..onEnd = ((d) => _mouseUp(d.localPosition))
              ..onCancel = (() => _mouseUp(null)),
          ),
          // A finger's press goes to the message pressed. Not one put down to stop the chat gliding: over the chat
          // that presses nothing either.
          TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
            () => TapGestureRecognizer(supportedDevices: _fingers),
            (r) => r
              ..gestureSettings = settings
              ..onTapUp = (d) {
                if (!_stopped) _goTo(_markAt(d.localPosition.dy).toDouble());
              },
          ),
          // Held still, then drawn along: the chat taken hold of. Not a trackpad's two fingers, which scroll.
          LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(duration: ChatRail.holdFor, supportedDevices: _fingers),
            (r) => r
              ..gestureSettings = settings
              ..onLongPressStart = ((d) => _take(d.localPosition.dy, touch: true))
              ..onLongPressMoveUpdate = ((d) => _draw(d.localPosition.dy, touch: true))
              ..onLongPressEnd = ((_) => _letGo())
              ..onLongPressCancel = _letGo,
          ),
          VerticalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<VerticalDragGestureRecognizer>(
            () => VerticalDragGestureRecognizer(supportedDevices: const {PointerDeviceKind.trackpad, ..._fingers}),
            (r) => r
              ..gestureSettings = settings
              // Its glide after, and its fingers counted, as the chat's own list has them.
              ..velocityTrackerBuilder = behaviour.velocityTrackerBuilder(context)
              ..multitouchDragStrategy = behaviour.getMultitouchDragStrategy(context)
              ..onDown = (d) {
                // Not under a finger that holds the map: a second finger scrolls nothing.
                if (_grip != null) return;
                _stopped = _c.hasClients && _c.position.isScrollingNotifier.value;
                _hold = _c.hasClients ? _c.position.hold(() => _hold = null) : null;
              }
              ..onStart = (d) {
                if (_grip != null) return;
                _pan?.cancel();
                // Beginning the drag ends the hold.
                _pan = _c.hasClients ? _c.position.drag(d, () => _pan = null) : null;
              }
              ..onUpdate = ((d) => _pan?.update(d))
              ..onEnd = ((d) => _pan?.end(d))
              ..onCancel = () {
                _hold?.cancel();
                _pan?.cancel();
              },
          ),
        },
        child: child,
      ),
    ));
  }

  /// The finger now on the map came down while the chat was gliding, and stopped it.
  bool _stopped = false;

  /// The mouse's button is let go, at [at] if that is known.
  void _mouseUp(Offset? at) {
    if (!_mouse) return;
    _mouse = false;
    _letGo();
    // Still over the map, the swell stays under the pointer; let go somewhere else, it goes.
    final over = at != null && at.dy >= 0 && at.dy <= _tall && at.dx >= 0 && at.dx <= ChatRail.gutter;
    if (_touching.isEmpty) _aim(over ? at.dy : null);
    if (!over) _showPreview(false);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    // Not one that has left the page since it was found ([_measure] looks again once this frame is drawn).
    final rows = _rows != null && _rows!.attached ? _rows : null;
    final shown = _shown = _live;
    final app = AppState.maybeOf(context);
    _readFolds(app);
    if (shown || _remembered.isNotEmpty || _collapsed.isNotEmpty) {
      _readBookmarks(app);
      _lines();
      if (shown) _topicLines(app);
    }
    final hasTopics = shown && _sections.isNotEmpty;
    final hues = [if (hasTopics) for (final h in _topicHues) t.colorOf(h)];
    final colors = {if (hasTopics) for (final s in _sections) s.oldest: hues[_slots[_ticksOf![s.oldest].identity]!]};
    final expanded = _mapOpen && hasTopics;
    // On a computer, in place of the ordinary scroll bar. With the map open, the map is what is moved in.
    final spine = shown && _long && !expanded && !widget.turns && t.attrs['platform'] == 'desktop' && !isBevelChrome(t);
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _measureSoon();
        return false;
      },
      child: Stack(children: [
        Padding(
          padding: EdgeInsets.only(right: expanded ? ChatRail.bracketWidth : 0),
          child: ScrollConfiguration(
            behavior: spine ? ScrollConfiguration.of(context).copyWith(scrollbars: false) : ScrollConfiguration.of(context),
            child: ChatRowOverrides(rows: shown ? _foldedRows(colors) : const {}, child: widget.child),
          ),
        ),
        if (shown)
          Positioned.fill(
            child: LayoutBuilder(builder: (context, box) {
              final ticks = _ticks, others = _others;
              final folded = {for (final s in _sections) if (_closed(s)) s.oldest};
              final senders = others.length < 2 ? const <String, Color>{} : {for (var i = 0; i < others.length; i++) others[i]: t.colorOf(_hues[i % _hues.length])};
              final brackets = Listenable.merge([_c, _linked, if (rows != null) rows.laid, _cardContent]);
              final moves = Listenable.merge([brackets, _focus, _glide, _frame, _preview]);
              // Its one size, a whole number of lines, however few the messages: once there are more lines than room
              // the map is scrolled.
              final topics = hasTopics && box.maxHeight >= 104;
              final room = math.max(0.0, box.maxHeight - (topics ? ChatRail.headerHeight : 0));
              final available = math.min(room, math.min(box.maxHeight * ChatRail.share, ChatRail.tallest));
              // Anchor short maps just below Topics. Keep one empty pitch at
              // either end, and glide from the same physical line on paging.
              final height = math.min(ticks.length + 2, (available / ChatRail.pitch).floor()) * ChatRail.pitch;
              if (_glide.isAnimating && _tall > 0) _glideFrom += _tall - height;
              _tall = height;
              final width = math.min(ChatRail.previewWidth + ChatRail.previewGap, box.maxWidth - ChatRail.gutter - 8);
              final map = Align(
                alignment: Alignment.topRight,
                child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, textDirection: TextDirection.ltr, children: [
                  if (width >= 150 && room >= 76 + MediaQuery.textScalerOf(context).scale(40)) _card(app, room, width),
                  MouseRegion(
                    onEnter: (e) {
                      if (_touching.isEmpty && !_mouse) _aim(e.localPosition.dy);
                    },
                    onExit: (_) {
                      if (_touching.isEmpty && !_mouse) {
                        _aim(null);
                        _showPreview(false, after: const Duration(milliseconds: 240));
                      }
                    },
                    child: _gestures(context, Semantics(
                      label: 'Map of this chat',
                      container: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: ChatRail.edge),
                        child: SizedBox(
                          width: ChatRail.width,
                          height: height,
                          // Painted by itself: the map is painted at every frame of a scroll and of the pointer over it,
                          // and nothing else of the chat need be drawn again for that (the whole page was, header and
                          // composer and all). Its box is larger than the map by what a swell spills out of it, so all
                          // of it is inside what is painted.
                          child: OverflowBox(
                            // Its right edge [ChatRail.spillRight] past the map's, the rest of what it is wider by to the left.
                            alignment: const Alignment((ChatRail.spill - ChatRail.spillRight) / (ChatRail.spill + ChatRail.spillRight), 0),
                            minWidth: ChatRail.width + ChatRail.spill + ChatRail.spillRight,
                            maxWidth: ChatRail.width + ChatRail.spill + ChatRail.spillRight,
                            minHeight: height + ChatRail.spillTall * 2,
                            maxHeight: height + ChatRail.spillTall * 2,
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: RailPainter(
                                  ticks: ticks,
                                  tall: height,
                                  place: _place,
                                  focus: _focus,
                                  repaint: moves,
                                  mine: t.color('app-accent'),
                                  theirs: t.color('app-ink-2'),
                                  hues: senders,
                                  quiet: t.color('app-ink-3'),
                                  sectionAt: _sectionAt,
                                  preview: _preview,
                                  shown: _previewShown,
                                  saved: _savedMarks,
                                  collapsed: folded,
                                  colors: colors,
                                  linked: _linked,
                                  topicAt: _topicAt,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    )),
                  ),
                ]),
              );
              if (!topics) return const SizedBox.shrink();
              final button = _TopicButton(
                open: _outline,
                count: _collapsed.length,
                onOpen: (open) {
                  if (open) _showPreview(false);
                  setState(() => _outline = open);
                },
                panel: _TopicList(
                  sections: _sections,
                  marks: widget.marks,
                  summaries: _topicAt,
                  colors: colors,
                  saved: _savedMarks,
                  collapsed: _collapsed,
                  current: () {
                    if (_sectionAt.isEmpty) return null;
                    final (lo, hi) = _view();
                    return _sectionAt[((lo + hi) / 2).floor().clamp(0, _sectionAt.length - 1)];
                  },
                  onJump: (s) {
                    setState(() => _outline = false);
                    _goTo(s.oldest.toDouble());
                  },
                  onToggle: _toggle,
                  onExpandAll: _expand,
                  onClose: () => setState(() => _outline = false),
                ),
              );
              return Stack(children: [
                if (rows != null)
                  Positioned(
                    top: 48, bottom: 0, right: expanded ? ChatRail.gutter : 4, width: ChatRail.bracketWidth,
                    child: _Brackets(
                      rows: rows, lead: widget.lead, sections: _sectionAt, colors: colors, folded: folded,
                      linked: _linked, onToggle: _toggle, moves: brackets, preview: _preview, shown: _previewShown,
                    ),
                  ),
                if (spine && rows != null)
                  Positioned.fill(child: _SpineBar(
                    key: ValueKey('spine-${widget.chat}'),
                    marks: _ticksOf!, view: _view, moves: Listenable.merge([_c, rows.laid]), onGo: _along, onWheel: _wheel,
                    photos: widget.photos, person: widget.person, whole: widget.whole,
                  )),
                if (expanded) ...[
                  Positioned.fill(top: ChatRail.headerHeight, child: map),
                  Positioned(top: 2, right: 4, child: button),
                ],
                Positioned(
                  top: 2,
                  right: expanded ? ChatRail.gutter : 4,
                  child: IconTap(
                    key: const ValueKey('chat-map-toggle'),
                    label: expanded ? 'Close chat map' : 'Chat map',
                    icon: expanded ? Lucide.x : Lucide.listTree,
                    size: 18,
                    box: 44,
                    onPressed: () {
                      if (expanded) _drop();
                      setState(() => _mapOpen = !expanded);
                    },
                  ),
                ),
              ]);
            }),
          ),
      ]),
    );
  }

  /// A few colours far apart, for telling the people of a group from one another; one's own is the accent.
  static const _hues = ['#e08a1e', '#3aa675', '#c45bd6', '#2aa7b8', '#d9534f', '#8a7be8'];
}

/// Centre on the pointer unless the card would leave the chat. Measure
/// the real card first so a short reply and a three-line summary both fit.
class _PreviewPosition extends SingleChildLayoutDelegate {
  const _PreviewPosition(this.point, this.dpr) : super(relayout: point);
  final ValueListenable<({int mark, double y})?> point;
  final double dpr;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final top = (point.value?.y ?? 0) - childSize.height / 2;
    final last = ((size.height - childSize.height) * dpr).floor();
    return Offset(0, (top * dpr).round().clamp(0, last) / dpr);
  }

  @override
  bool shouldRelayout(_PreviewPosition oldDelegate) => oldDelegate.point != point || oldDelegate.dpr != dpr;
}

class _SectionPreview extends StatelessWidget {
  const _SectionPreview({super.key, required this.opening, required this.title, required this.count, required this.summary, required this.reply, required this.saved, required this.onSave, required this.onJump, required this.collapsed, required this.onToggle, required this.follow});
  final Choice? Function() follow;

  final RailMark opening;
  final String title;
  final int count;
  final String? summary;
  final RailMark? reply;
  final bool saved;
  final VoidCallback? onSave;
  final VoidCallback onJump;
  final bool collapsed;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final body = summary ?? reply?.quote;
    final when = messageWhen(DateTime.fromMillisecondsSinceEpoch(opening.at));
    final details = '$when  ·  $count ${count == 1 ? 'message' : 'messages'}';
    final ink = t.color('app-ink');
    final secondary = t.color('app-ink-2');
    final heading = Padding(
      padding: EdgeInsetsDirectional.only(end: onSave == null ? 0 : 24),
      child: Text(title, maxLines: body == null ? 3 : 1, overflow: TextOverflow.ellipsis, style: pageText(t, 13.5, weight: 'semibold', color: ink, height: 1.35)),
    );
    return Stack(children: [
      GlacierPressable(
        key: const ValueKey('chat-rail-preview'),
        onPressed: onJump,
        onLongPress: () => showChoices(context, choices: [
          Choice('Jump to section', Lucide.arrowUp, onJump),
          if (onToggle != null) Choice(collapsed ? 'Expand topic' : 'Collapse topic', collapsed ? Lucide.chevronsUpDown : Lucide.chevronsDownUp, onToggle!),
          if (onSave != null) Choice(saved ? 'Remove bookmark' : 'Bookmark', Lucide.bookmark, onSave!),
          ?follow(),
        ]),
        semanticLabel: 'Go to start of section',
        builder: (context, state) => Container(
          width: double.infinity,
          padding: EdgeInsets.fromLTRB(12, 10, 12, onToggle == null ? 10 : 0),
          decoration: BoxDecoration(
            color: t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: ink.withValues(alpha: state.focused ? .8 : .11)),
            boxShadow: t.shadow('glacier-shadow-2'),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (body == null) Flexible(child: heading) else heading,
            if (body != null) ...[
              const SizedBox(height: 5),
              Flexible(child: Text(body, maxLines: summary == null ? 3 : 8, overflow: TextOverflow.ellipsis, style: pageText(t, 13, color: secondary, height: 1.45))),
            ],
            SizedBox(height: onToggle == null ? 8 : 3),
            Row(children: [
              if (summary != null) ...[
                Semantics(label: 'On-device summary', child: AppIcon(Lucide.brain, size: 12, wash: false, color: secondary)),
                const SizedBox(width: 4),
              ],
              Expanded(child: Text(details, maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, 11, color: secondary, height: 1.25))),
              if (onToggle != null) ...[
                const SizedBox(width: 4),
                _FoldButton(key: const ValueKey('chat-rail-toggle'), collapsed: collapsed, count: count, onPressed: onToggle!),
              ],
            ]),
          ]),
        ),
      ),
      if (onSave != null)
        PositionedDirectional(
          top: 0,
          end: 0,
          child: IconTap(
            key: const ValueKey('chat-rail-bookmark'),
            label: saved ? 'Remove bookmark' : 'Bookmark section',
            icon: saved ? Lucide.bookmarkCheck : Lucide.bookmark,
            size: 16,
            box: 40,
            color: saved ? t.color('app-accent') : secondary,
            onPressed: onSave,
          ),
        ),
    ]);
  }
}

/// Draws the map's lines. Open to tests, which ask it where a message's line is.
@visibleForTesting
class RailPainter extends CustomPainter {
  RailPainter({required this.ticks, required this.tall, required this.place, required this.focus, required Listenable repaint, required this.mine, required this.theirs, required this.hues, required this.quiet, required this.sectionAt, required this.preview, required this.shown, required this.saved, required this.collapsed, required this.colors, required this.linked, required this.topicAt}) : super(repaint: repaint);

  final List<ChatSection?> sectionAt;
  final ValueListenable<({int mark, double y})?> preview;
  final Animation<double> shown;
  final Set<int> saved;
  final Set<int> collapsed;
  final Map<int, Color> colors;
  final ValueListenable<ChatSection?> linked;

  /// The chat's stretches by topic, oldest first, each a band down the map's right edge in its topic's colour.
  final Map<int, RailTopic> topicAt;
  List<RailTopic> get topics => topicAt.values.toList();

  /// Where the band of [topic] is drawn now, from its top to its foot down the map, if any of it is on the map.
  ({double top, double foot})? bandOf(RailTopic topic) {
    final at = place(tall).at;
    final top = _edge(topic.oldest + 1, at), foot = _edge(topic.newest.toDouble(), at);
    if (foot <= 0 || top >= tall) return null;
    return (top: math.max(0, top), foot: math.min(tall, foot));
  }

  /// Where the edge [edge] lines from the newest is drawn (0 the newest line's foot).
  double _edge(double edge, double at) {
    final base = tall - edge * ChatRail.pitch + at;
    final f = focus.value;
    return f == null ? base : f.y + ChatRail.swollen(base - f.y, f.amount);
  }

  /// A line a message, the newest first.
  final List<RailTick> ticks;

  /// How tall the map is.
  final double tall;

  /// Which messages are on the screen and how far the map is scrolled, asked at each paint: the chat's scroll moves
  /// the map without a build.
  final ({double lo, double hi, double at}) Function(double tall) place;

  /// Where down the map the swell is and how far it has come up, if there is one.
  final ValueListenable<({double y, double amount})?> focus;
  final Color mine, theirs, quiet;
  final Map<String, Color> hues;

  /// How many lines past either end of the map are placed too: lines swollen near an end push lines in from past it.
  static final _spare = (ChatRail.swellPush / ChatRail.pitch).ceil() + 1;

  /// Where the line of message [mark] is drawn and how much it is magnified, with the map scrolled [at].
  ({double y, double grow}) _line(int mark, double at) {
    final base = tall - (mark + 0.5) * ChatRail.pitch + at;
    final f = focus.value;
    if (f == null) return (y: base, grow: 1);
    return (y: f.y + ChatRail.swollen(base - f.y, f.amount), grow: ChatRail.magnifyAt(base - f.y, f.amount));
  }

  /// How far down the map the line of message [mark] is now (the newest is 0), swollen or not; off the map where it
  /// is under 0 or over [tall].
  double yOf(int mark) => _line(mark, place(tall).at).y;

  /// How much the line of message [mark] is magnified now: 1 where nothing is near it.
  double growOf(int mark) => _line(mark, place(tall).at).grow;

  /// Which messages are on the screen now, as the map has them: its bright lines.
  ({double lo, double hi}) get seen {
    final (:lo, :hi, at: _) = place(tall);
    return (lo: lo, hi: hi);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final n = ticks.length;
    if (n == 0) return;
    final (:lo, :hi, :at) = place(tall);
    final paint = Paint()..strokeCap = StrokeCap.round;
    // The map itself is [ChatRail.width] wide and [tall] high, [ChatRail.spillRight] in from the box's right: the rest
    // is room for a swell.
    canvas.translate(size.width - ChatRail.width - ChatRail.spillRight, (size.height - tall) / 2);
    const width = ChatRail.width;
    // Only the lines in the map now, and those a swell could push into it: a long chat has many more.
    final first = math.max(0, (at / ChatRail.pitch).floor() - _spare), last = math.min(n - 1, ((at + tall) / ChatRail.pitch).ceil() + _spare);
    if (last < first) return;
    // A short break in the edge bar separates sections without changing
    // the position or hit target of any message. Visit only visible sections.
    final hover = shown.isDismissed ? null : preview.value?.mark;
    final active = linked.value ?? (hover != null && hover < n ? sectionAt[hover] : null);
    final band = Paint()..strokeCap = StrokeCap.round;
    for (var i = first; i <= last;) {
      final section = sectionAt[i];
      if (section == null) break;
      i = section.oldest + 1;
      final top = _edge(i.toDouble(), at), foot = _edge(section.newest.toDouble(), at);
      if (foot < 0 || top > tall) continue;
      final selected = section == active;
      final color = colors[section.oldest]!;
      band
        ..strokeWidth = selected ? 2.8 : 2
        ..color = color.withValues(alpha: selected ? 1 : .68);
      final inset = math.min(3.4, (foot - top) / 2);
      final start = math.max(0.0, top + inset), end = math.min(tall, foot - inset);
      if (end >= start) {
        canvas.drawLine(Offset(width + 5, start), Offset(width + 5, end), band);
        if (end - start >= 6) {
          for (final edge in [start, end]) {
            canvas.drawLine(Offset(width + 2, edge), Offset(width + 5, edge), band);
          }
        }
      }
      if (collapsed.contains(section.oldest)) {
        // Keep the whole band hittable and the neighbouring ticks still.
        // Three nested strokes replace the messages, even without a model.
        final mid = (top + foot) / 2;
        final step = math.min(4.0, (foot - top) / 4);
        paint
          ..color = color.withValues(alpha: selected ? 1 : .85)
          ..strokeWidth = 2.3;
        for (var j = -1; j <= 1; j++) {
          final y = mid + j * step;
          if (y < 0 || y > tall) continue;
          final inset = 3.0 + 3 * (j + 1);
          canvas.drawLine(Offset(inset, y), Offset(width - inset, y), paint);
        }
      }
    }
    for (var i = first; i <= last; i++) {
      // The newest at the foot.
      final (:y, grow: m) = _line(i, at);
      if (y < 0 || y > tall) continue;
      final opening = sectionAt[i]?.oldest == i;
      paint.strokeWidth = (opening || i == hover ? ChatRail.thick : 2.7) * (1 + (m - 1) * 0.6);
      final k = ticks[i];
      final seen = i + 1 > lo && i < hi;
      final colour = i == hover ? mine : k.quiet ? quiet : (k.mine ? mine : (hues[k.who] ?? theirs));
      final length = k.quiet ? ChatRail.shortest : opening ? ChatRail.longest : ChatRail.shortest + (ChatRail.longest - ChatRail.shortest) * k.rate;
      final selected = active != null && active == sectionAt[i];
      paint.color = colour.withValues(alpha: seen || i == hover ? 1 : k.quiet ? .28 : selected ? .82 : .42);
      if (saved.contains(i)) {
        canvas.drawCircle(Offset(width + 2.4, y), 2.5, Paint()..color = mine);
      }
      if (collapsed.contains(sectionAt[i]?.oldest) && !k.quiet) continue;
      // One's own from the right edge and everyone else's from the left, as their bubbles are, so the two are told
      // apart in a look whose accent is its ink.
      // Grow inward from the sender's own edge. The bracket and its
      // neighbour's tap target stay clear at maximum magnification.
      final extent = math.min(width - 4, length * (1 + (m - 1) * .32));
      final x = k.mine && !k.quiet ? width - 2 - extent : 2.0;
      canvas.drawLine(Offset(x, y), Offset(x + extent, y), paint);
    }
  }

  @override
  bool shouldRepaint(RailPainter old) => !identical(old.ticks, ticks) || !identical(old.sectionAt, sectionAt) || !identical(old.topicAt, topicAt) || !setEquals(old.collapsed, collapsed) || old.tall != tall || old.mine != mine || old.theirs != theirs || old.quiet != quiet;
}

/// A mouse's button held on the map and drawn along it: a drag of its own kind, so it can stand beside the drag that
/// scrolls the chat under a finger or a trackpad.
class _MouseHold extends VerticalDragGestureRecognizer {
  _MouseHold() : super(supportedDevices: const {PointerDeviceKind.mouse}, allowedButtonsFilter: _primary);

  static bool _primary(int buttons) => buttons == kPrimaryButton;
}
