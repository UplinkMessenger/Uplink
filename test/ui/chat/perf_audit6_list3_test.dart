import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/claude/claude_agent.dart';
import 'package:ghost_messaging/claude/claude_dm.dart';
import 'package:ghost_messaging/claude/claude_network.dart';
import 'package:ghost_messaging/claude/claude_runner.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/groups.dart' show Group;
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show HubCarrier, KeysSigner, RoomEvent;
import 'package:ghost_messaging/plugins/ui.dart' show SectionTabs;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/circles/live_chat_card.dart' show LiveChats;
import 'package:ghost_messaging/ui/circles/members_drawer.dart';
import 'package:ghost_messaging/ui/common/common.dart' show UnreadBadge;
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/inbox/inbox_selector.dart' show SplitInboxSelector;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/motion/motion.dart' show Pose, RenderPosed;
import 'package:ghost_messaging/ui/look/interaction_motion.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/swipe_actions.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/chat_group.dart';
import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart';
import '../../support/space_store.dart';

/// The sixth performance audit's second pass in the list of conversations (lib/ui/chat/conversations.dart): what it is drawn
/// again for, what moves in it, and the linked chats it opens, each finding measured by a count:
/// `PERF|<finding>|<what>|<number>|<unit>`.
///
/// list31: the list was drawn again whole for everyone who came, went or greeted in any space of any circle.
/// list33: and for every word an assistant said of what it is doing, every 2.5 seconds of a task.
/// list34: a message that moved a chat up made every row it passed anew, and their unread marks popped in again.
/// list35: an open linked chat put all its messages together again for a word in any other chat of its networks.
void _perf(String id, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$id|$what|$n|$unit');
}

/// What was built of the list: itself, its rows (a network's chat's holds a [ConversationRow] too), every widget under
/// it but the live chats' cards, which hear the spaces for themselves, and how many of those were made anew.
typedef _Count = ({int list, int rows, int chatRows, int widgets, int made});

Future<_Count> _built(Future<void> Function() during) async {
  var list = 0, rows = 0, chatRows = 0, widgets = 0, made = 0;
  final there = <Element>{};
  void note(Element e) {
    there.add(e);
    e.visitChildren(note);
  }

  _all<ConversationsScreen>().forEach(note);
  debugOnRebuildDirtyWidget = (e, _) {
    final w = e.widget;
    if (w is ConversationsScreen) {
      list++;
      return;
    }
    if (w is ConversationRow) rows++;
    if (w is InboxChatRow) chatRows++;
    e.visitAncestorElements((a) {
      if (a.widget is LiveChats) return false;
      if (a.widget is! ConversationsScreen) return true;
      widgets++;
      if (there.add(e)) made++;
      return false;
    });
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return (list: list, rows: rows, chatRows: chatRows, widgets: widgets, made: made);
}

/// A frame, with what was told just before it looked at first (Look).
Future<void> _frame(WidgetTester tester) => tester.pump(const Duration(milliseconds: 16));

/// Frames until [there].
Future<void> _until(WidgetTester tester, bool Function() there) async {
  for (var i = 0; i < 150 && !there(); i++) {
    await _frame(tester);
  }
  expect(there(), isTrue);
}

/// The window put away, and what it left waiting let go.
Future<void> _shut(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

/// The app's window on a computer.
Future<void> _window(WidgetTester tester, {AppState? app}) async {
  await pumpScreen(tester, await loadSheet(tester), const AppShell(), app ?? AppState(), size: const Size(1400, 900), platform: 'desktop');
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// The phone behind the list: [n] friends' conversations, a minute apart, the newest first and [unread] of them unread.
ListPhone _phone(int n, {int unread = 0}) => ListPhone([
      for (var i = 1; i <= n; i++) ListPhone.conversation(i, '+1555123${'$i'.padLeft(4, '0')}', 'See you at $i', name: 'Friend $i', minutes: i, unread: i <= unread),
    ])
      ..install();

/// A text from friend [i], now.
void _texts(ListPhone phone, int i, String words) {
  final c = phone.conversations.removeAt(phone.conversations.indexWhere((c) => c['id'] == i));
  phone.conversations.insert(0, {...c, 'date': DateTime.now().millisecondsSinceEpoch, 'snippet': words, 'unread': true});
  Sms.instance.changes.add(i);
}

/// Something else of friend [i]'s conversation is so, and the phone says that it changed.
void _changes(ListPhone phone, int i, Map<String, Object?> what) {
  phone.conversations.firstWhere((c) => c['id'] == i).addAll(what);
  Sms.instance.changes.add(i);
}

/// The place [e] has in the list.
int _placeOf(Element e) => e.findAncestorWidgetOfExactType<IndexedSemantics>()!.index;

/// Every element of the list whose widget is a [T], in the room just off the screen too.
Iterable<Element> _all<T extends Widget>() => find.byType(T, skipOffstage: false).evaluate();

/// The rows' names, from the top down.
List<String> _order() => [for (final e in _all<ConversationRow>().toList()..sort((a, b) => _placeOf(a).compareTo(_placeOf(b)))) (e.widget as ConversationRow).conversation.title];

/// The row called [name], or of the conversation with that number.
ConversationRow _row(Object name) => _all<ConversationRow>().map((e) => e.widget as ConversationRow).firstWhere((r) => r.conversation.title == name || r.conversation.id == name);

/// The row an element is in, by its name.
String _rowOf(Element e) => e.findAncestorWidgetOfExactType<ConversationRow>()!.conversation.title;

/// A network signed in, held in memory: a message names its chat, as Telegram's does ([InboxNetwork.notifyChat]).
class _Net extends InboxNetwork {
  _Net(this.id, this.name, this.held, [Map<String, List<InboxMessage>>? said]) : said = said ?? {};
  @override
  final String id;
  @override
  final String name;
  List<InboxChat> held;
  final Map<String, List<InboxMessage>> said;
  InboxState now = InboxState.ready;

  @override
  InboxState get state => now;
  @override
  String? get error => null;
  @override
  String? get account => '@matt';
  @override
  List<InboxChat> get chats => held;
  @override
  bool get canReact => true;
  @override
  bool get canReply => true;
  @override
  List<InboxMessage> messagesOf(String chatId) => said[chatId] ?? const [];
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async {
    held = [for (final c in held) c.id == chatId ? c.copyWith(unread: 0) : c];
    notifyChat(chatId);
  }

  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}

  /// [chatId] hears [text] now.
  void hear(String chatId, String text) {
    final at = DateTime.now();
    said[chatId] = [...messagesOf(chatId), InboxMessage(id: 'h${at.microsecondsSinceEpoch}', text: text, date: at, mine: false)];
    held = [for (final c in held) c.id == chatId ? c.copyWith(date: at, snippet: text, lastFromMe: false, unread: c.unread + 1) : c];
    notifyChat(chatId);
  }

  /// Anything else of the network changed.
  void tell() => notifyListeners();
}

/// One that makes a chat's messages once for each change of it, and has every file on this device already: found as it is
/// first asked for, which nobody is told of.
class _Maker extends _Net {
  _Maker(super.id, super.name, super.held, super.said);
  final _here = <int, String>{};

  /// How many messages it has made.
  int made = 0;
  final _lists = <String, List<InboxMessage>>{};

  @override
  List<InboxMessage> messagesOf(String chatId) => _lists[chatId] ??= () {
        final all = said[chatId] ?? const <InboxMessage>[];
        made += all.length;
        return [
          for (final m in all)
            InboxMessage(id: m.id, text: m.text, date: m.date, mine: m.mine, media: [
              for (final f in m.media) InboxMedia(kind: f.kind, fileId: f.fileId, path: _here[f.fileId]),
            ]),
        ];
      }();

  @override
  void touch([String? chatId]) {
    chatId == null ? _lists.clear() : _lists.remove(chatId);
    super.touch(chatId);
  }

  @override
  void wantFile(int fileId) {
    _here[fileId] = '/here/$fileId.png';
    said.keys.where((chat) => said[chat]!.any((m) => m.media.any((f) => f.fileId == fileId))).forEach(touch);
  }
}

DateTime _ago(int minutes) => DateTime.now().subtract(Duration(minutes: minutes));

List<InboxChat> _chats(String network, int n, {int from = 1, int unread = 0}) => [
      for (var i = 0; i < n; i++) InboxChat(network: network, id: 'c$i', title: '$network $i', date: _ago(from + i), snippet: 'words of $i', unread: i < unread ? 1 : 0),
    ];

// --- spaces ----------------------------------------------------------------------------------------------------------

/// The app's own way to its relay ([HubVoiceRoute]) over rooms held in memory: who is in each room looked at is the
/// hub's to say, and is lost with the connection ([drop]).
class _Line extends HubVoiceRoute {
  _Line(FakeHub rooms, NetKeys keys)
      : _rooms = FakeRoute(rooms, keys.id),
        super(HubCarrier(url: 'wss://relay.test/hub', signer: KeysSigner(keys))) {
    _rooms.events.listen(_events.add);
  }
  final FakeRoute _rooms;
  final _events = StreamController<RoomEvent>.broadcast(sync: true);
  final _joined = <String>{};

  @override
  Future<List<String>> join(String room, String token) {
    _joined.add(room);
    return _rooms.join(room, token);
  }

  @override
  Future<List<String>> joinReadOnly(String room, String token, Map<String, Object?> ro) => join(room, token);
  @override
  void anchor(String room, Map<String, Object?> grants) {}
  @override
  void leave(String room) {
    _joined.remove(room);
    _rooms.leave(room);
  }

  @override
  void send(String room, Uint8List bytes) => _rooms.send(room, bytes);
  @override
  void sendKept(String room, Uint8List bytes) => _rooms.send(room, bytes);
  @override
  void askAllKept(String room) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => _events.stream;
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => _rooms.packets;

  /// The hub says who is in [c]'s call.
  void says(VoiceChannel c, List<String> who) {
    who.isEmpty ? hub.looking.remove(c.room) : hub.looking[c.room] = who;
    Voice.instance.putLook(c.room, who);
  }

  /// The relay is lost, as HubCarrier._drop says it: to each room, and nobody is known to be anywhere.
  void drop() {
    for (final room in _joined) {
      _events.add(RoomEvent(room, closed: true));
    }
    hub.looking.clear();
  }

  /// And there again, with nobody else in any room.
  void back() {
    for (final room in _joined) {
      _events.add(RoomEvent(room, members: const []));
    }
  }
}

Circle _circle(String digit, String name, Map<String, SpaceKind> spaces) => Circle(
      seed: digit * 64,
      owner: '',
      manifest: CircleManifest(owner: '', version: 1, name: name, hue: 'indigo', icon: 'sparkles', spaces: [
        for (final (i, s) in spaces.entries.indexed) CircleSpace(seed: '$digit${i.toRadixString(16)}' * 32, name: s.key, kind: s.value, order: i),
      ]),
    );

/// This device on [hub], holding [circles] and the spaces [own]; everything put back after the test.
_Line _device(FakeHub hub, List<Circle> circles, {List<VoiceChannel> own = const []}) {
  circles.forEach(Circles.instance.join);
  final line = _Line(hub, NetKeys.generate());
  Voice.instance
    ..testRoute = line
    ..own = own;
  addTearDown(() async {
    for (final c in [...own, for (final c in circles) ...c.channels]) {
      line.hub.looking.clear();
      Voice.instance.putLook(c.room, []);
      await Voice.instance.heldHangout(c)?.close();
    }
    Voice.instance
      ..session = null
      ..own = []
      ..clearHangouts()
      ..clearRead()
      ..testRoute = null;
    Circles.instance.signerOverride = null;
    await Circles.instance.clear();
    Buddies.instance.all = [];
    AppCore.clock = DateTime.now;
    ConversationsScreen.wantTab.value = null;
  });
  return line;
}

/// [what] done, and what comes of it [heard], however busy the machine is; nothing drawn yet.
Future<void> _does(WidgetTester tester, void Function() what, {bool Function()? heard}) => tester.runAsync(() async {
      what();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      for (var i = 0; i < 200 && heard?.call() == false; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });

/// This device's rooms of [channels], opened, with what was said before it came into them.
Future<List<HangoutRoom>> _opened(WidgetTester tester, Iterable<VoiceChannel> channels) async {
  final rooms = [for (final c in channels) Voice.instance.hangoutFor(c)!];
  await _does(tester, () {
    for (final r in rooms) {
      unawaited(r.open());
    }
  });
  await _caughtUp(tester, rooms);
  return rooms;
}

Future<void> _caughtUp(WidgetTester tester, List<HangoutRoom> rooms) async {
  for (var i = 0; i < 300 && rooms.any((r) => r.receivingHistory); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect([for (final r in rooms) if (r.receivingHistory) r.channel.name], isEmpty);
}

/// Someone else's device, with a room for each of [channels]; not yet in them.
List<HangoutRoom> _someone(FakeHub hub, String name, Iterable<VoiceChannel> channels) {
  final k = NetKeys.generate();
  final route = FakeRoute(hub, k.id);
  final rooms = [for (final c in channels) HangoutRoom(channel: c, route: route, name: name, signer: KeysSigner(k), store: MemoryHangoutStore())];
  addTearDown(() async {
    for (final r in rooms) {
      await r.close();
    }
  });
  return rooms;
}

/// What is built of the list for [what], done elsewhere and heard here before the next frame. Where [sameIn] is
/// given, [what] is someone's greeting there saying what their last did: it comes, and nobody is told.
Future<_Count> _hears(WidgetTester tester, void Function() what, {HangoutRoom? sameIn}) async {
  var told = 0, came = 0;
  void tell() => told++;
  Voice.instance.people.addListener(tell);
  StreamSubscription<void>? packets;
  try {
    final built = await _built(() async {
      await _does(tester, () {
        packets = sameIn?.route.packets.listen((_) => came++);
        what();
      }, heard: () => (sameIn == null ? told : came) > 0);
      await _frame(tester);
    });
    expect(sameIn == null ? told : came, greaterThan(0), reason: 'it was heard here');
    if (sameIn != null) expect(told, 0, reason: 'and is no news');
    return built;
  } finally {
    Voice.instance.people.removeListener(tell);
    unawaited(packets?.cancel());
  }
}

/// The one group of friends here, listed too ([ChatGroup] is only found by its conversation).
class _Friends extends ChatGroup {
  _Friends(super.thread);
  @override
  List<Group> get all => [this.group];
}

const _png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

// --- what moves ------------------------------------------------------------------------------------------------------

/// The State of each row that can be slid, by its key: what holds a slide, the pointer over it and its marks.
Map<Key, State> _held() => {for (final e in _all<SwipeActions>()) e.widget.key!: (e as StatefulElement).state};

/// How many of the rows there were [before] have been made anew.
int _remade(Map<Key, State> before) {
  final now = _held();
  return [for (final k in before.keys) if (now[k] != null && !identical(now[k], before[k])) k].length;
}

/// How a cue holds what it moves (lib/ui/motion/lifted.dart).
Pose _pose(Element e) {
  RenderPosed? held;
  void look(Element at) => at is RenderObjectElement && at.renderObject is RenderPosed ? held = at.renderObject as RenderPosed : at.visitChildren(look);
  look(e);
  return held!.pose;
}

/// The rows whose unread mark is popping in now: at rest it is drawn as it is.
List<String> _popping() => [
      for (final e in find.byWidgetPredicate((w) => w is MotionCue && w.effect == ControlEffect.unread, skipOffstage: false).evaluate())
        if (!identical(_pose(e), Pose.still)) _rowOf(e),
    ]..sort();

/// How far in each place of the list is, by the place: how much of it is seen, and its size.
Map<int, ({double seen, double size})> _entrance() => {
      for (final e in find.byWidgetPredicate((w) => w is MotionCue && w.effect == null && w.cue == Cue.rise && w.ms == 180 && w.value is String, skipOffstage: false).evaluate())
        _placeOf(e): (seen: _pose(e).light ?? 1, size: _pose(e).wide),
    };

/// How far in a place [at] below the first is, [ms] after the section changed: 180 ms each, 22 ms after the one above.
double _rise(int at, int ms) => const Cubic(.16, 1, .3, 1).transform(((ms - at.clamp(0, 6) * 22) / 180).clamp(0.0, 1.0)).clamp(0.0, 1.0);

/// How much of each unread mark is seen, by its row's place: all of it until it leaves.
Map<int, double> _marks() => {
      for (final e in _all<UnreadBadge>())
        if (e.findAncestorWidgetOfExactType<ConversationRow>() != null) _placeOf(e): e.findAncestorWidgetOfExactType<FadeTransition>()!.opacity.value,
    };

/// How far the row called [name] stands from its place, slid sideways.
double _slid(WidgetTester tester, String name) {
  final row = find.byWidgetPredicate((w) => w is ConversationRow && w.conversation.title == name, skipOffstage: false);
  return tester.getTopLeft(row).dx - tester.getTopLeft(find.ancestor(of: row, matching: find.byType(SwipeActions, skipOffstage: false))).dx;
}

/// A row that says its name.
class _Named extends StatefulWidget {
  const _Named(this.name);
  final String name;
  static int builds = 0;
  @override
  State<_Named> createState() => _NamedState();
}

class _NamedState extends State<_Named> {
  @override
  Widget build(BuildContext context) {
    _Named.builds++;
    return SizedBox(height: 50, child: Text(widget.name));
  }
}

RefreshableList _list(WidgetTester tester) => tester.widget<RefreshableList>(find.byType(RefreshableList));
ScrollPosition _scroll() => Scrollable.of(_all<ConversationRow>().first).position;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  });
  tearDown(() {
    Inbox.instance = null;
    ConversationsScreen.wantTab.value = null;
  });

  group('list31: who is merely in a space', () {
    testWidgets('someone coming, going and greeting in a circle, with the list at its top and scrolled', (tester) async {
      _phone(40);
      final hub = FakeHub();
      final circle = _circle('7', 'Night Owls', {for (final n in ['General', 'Lounge', 'Games', 'Music', 'Pets']) n: SpaceKind.text});
      _device(hub, [circle]);
      await _window(tester);
      final rooms = await _opened(tester, circle.channels);
      // Maya's device, in all five spaces; and Sam's, which comes and goes.
      final maya = _someone(hub, 'Maya', circle.channels);
      await _does(tester, () {
        for (final r in maya) {
          unawaited(r.open());
        }
      }, heard: () => rooms.every((r) => r.present[maya.first.me]?.name == 'Maya'));
      await settle(tester);
      await settle(tester);
      expect((await _built(() => settle(tester))).widgets, 0, reason: 'nothing is drawn while nothing happens');

      for (final (where, down) in [('at its top', 0.0), ('scrolled down', 700.0)]) {
        _scroll().jumpTo(down);
        await settle(tester);
        final greets = await _hears(tester, () => maya.first.sayMe(), sameIn: rooms.first);
        _perf('list31', 'times the conversation list was built when a member of a circle greeted its space again, the list $where', greets.list, 'builds');
        _perf('list31', 'widgets built in the list for that greeting, the list $where', greets.widgets, 'widgets');
        _perf('list31', 'conversation rows built for that greeting, the list $where', greets.rows, 'rows');
        final sam = _someone(hub, 'Sam', circle.channels.take(1)).single;
        await tester.pump();
        final comes = await _hears(tester, () => unawaited(sam.open()));
        _perf('list31', 'times the list was built when someone came into a space, the list $where', comes.list, 'builds');
        _perf('list31', 'widgets built in the list for that coming, the list $where', comes.widgets, 'widgets');
        await _does(tester, () {});
        await settle(tester);
        final goes = await _hears(tester, () => unawaited(sam.close()));
        _perf('list31', 'times the list was built when someone left a space, the list $where', goes.list, 'builds');
        _perf('list31', 'widgets built in the list for that leaving, the list $where', goes.widgets, 'widgets');
        expect([for (final b in [greets, comes, goes]) ...[b.list, b.widgets]], everyElement(0), reason: 'no row says who is in a space');
        await settle(tester);
      }
      _scroll().jumpTo(0);
      await settle(tester);

      // One member coming online in the five spaces of a circle, each a frame after the last.
      final zoe = _someone(hub, 'Zoe', circle.channels);
      var waves = 0, widgets = 0;
      for (final r in zoe) {
        final built = await _hears(tester, () => unawaited(r.open()));
        waves += built.list;
        widgets += built.widgets;
      }
      _perf('list31', 'times the list was built when one member came online in five spaces, a frame apart', waves, 'builds');
      _perf('list31', 'widgets built in the list for that member', widgets, 'widgets');
      expect((waves, widgets), (0, 0));
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });

    testWidgets('and what a row does show of a space, a call or a friend is drawn as it changes', (tester) async {
      _phone(5).conversations[1]['people'] = [
        {'address': '@pal', 'name': 'Friend 2', 'photo': 'friend:pal'},
      ];
      _Friends(1);
      final film = VoiceChannel.ofGroup('demo-group', 'Film club');
      final hub = FakeHub();
      final circle = _circle('7', 'Night Owls', {'General': SpaceKind.text, 'Stage': SpaceKind.voice});
      final studio = VoiceChannel.make('Studio'), club = VoiceChannel.make('Club', kind: SpaceKind.text);
      final line = _device(hub, [circle], own: [studio, club]);
      Buddies.instance.all = [const Buddy(username: 'pal', id: 'pal', key: '')];
      await _window(tester);
      await _opened(tester, [studio, club, ...circle.channels]);
      final maya = _someone(hub, 'Maya', [club, circle.channels.first]);
      await _does(tester, () {
        for (final r in maya) {
          unawaited(r.open());
        }
      }, heard: () => Voice.instance.heldHangout(circle.channels.first)!.present[maya.first.me]?.name == 'Maya');
      await settle(tester);
      await settle(tester);
      String said(String name) => _row(name).conversation.snippet;

      Future<int> draws(void Function() what) async => (await _built(() async {
            what();
            await _frame(tester);
          }))
              .list;
      // Someone in the call of a space of one's own, and out of it; and of a group of friends'.
      expect(_row('Studio').live, 0);
      expect(await draws(() => line.says(studio, ['x'])), 1);
      expect(_row('Studio').live, 1);
      expect(await draws(() => line.says(studio, ['x', 'y'])), 1);
      expect(_row('Studio').live, 2);
      expect(await draws(() => line.says(studio, [])), 1);
      expect(_row('Studio').live, 0);
      expect(_row(1).live, 0);
      expect(await draws(() => line.says(film, ['demo-maya'])), 1);
      expect(_row(1).live, 1);
      expect(await draws(() => line.says(film, [])), 1);
      expect(_row(1).live, 0);

      // The relay lost with someone in a call: an empty space says it waits, and nobody is counted in the call.
      await draws(() => line.says(studio, ['x']));
      await draws(() => line.says(film, ['demo-maya']));
      expect(said('Club'), 'No messages yet');
      final lost = await _built(() async {
        await _does(tester, line.drop, heard: () => Voice.instance.heldHangout(club)!.historyUnavailable);
        await _frame(tester);
      });
      expect(lost.list, 1);
      expect(said('Club'), 'Waiting for the relay server…');
      expect([_row('Studio').live, _row(1).live], [0, 0]);
      final again = await _built(() async {
        await _does(tester, line.back, heard: () => !Voice.instance.heldHangout(club)!.historyUnavailable);
        await _frame(tester);
      });
      expect(again.list, greaterThanOrEqualTo(1));
      expect(said('Club'), isNot('Waiting for the relay server…'));
      await _caughtUp(tester, [Voice.instance.heldHangout(club)!, Voice.instance.heldHangout(studio)!]);
      await settle(tester);
      expect(said('Club'), 'No messages yet');

      // A message in a space of one's own.
      final message = await _built(() async {
        await _does(tester, () => maya.first.send('Anyone about?'), heard: () => Voice.instance.lastMessage(club)?.text == 'Anyone about?');
        await _frame(tester);
      });
      expect(message.list, 1);
      expect(said('Club'), 'Maya: Anyone about?');
      expect(_row('Club').unreadCount, 1);

      // A word of the spaces' that no row shows: someone else comes into one of one's own, or goes again.
      HangoutRoom? sam;
      Future<int> word() async {
        final here = sam;
        sam = here == null ? _someone(hub, 'Sam', [club]).single : null;
        await tester.pump();
        return (await _hears(tester, () => unawaited(here == null ? sam!.open() : here.close()))).list;
      }

      expect([await word(), await word()], [0, 0]);
      // A friend's picture, which tells nobody: drawn with the next word of any space.
      Finder face() => find.descendant(of: find.byWidgetPredicate((w) => w is ConversationRow && w.conversation.title == 'Friend 2'), matching: find.byType(Image));
      expect(face(), findsNothing);
      Buddies.instance.all = [const Buddy(username: 'pal', id: 'pal', key: '', picture: _png)];
      expect(await word(), 1);
      expect(face(), findsOneWidget);
      Buddies.instance.all = [const Buddy(username: 'pal', id: 'pal', key: '')];
      expect(await word(), 1);
      expect(face(), findsNothing);
      // A new friend, and one heard from again, who is put last among them and is as they were.
      const ada = Buddy(username: 'ada', id: 'ada', key: '');
      Buddies.instance.all = [ada, ...Buddies.instance.all];
      expect(await word(), 1);
      Buddies.instance.all = [Buddies.instance.all.last, ada.copyWith(status: 'Out')];
      expect(await word(), 0);

      // And the first word of a new day, by which every row says its time.
      AppCore.clock = () => DateTime.now().add(const Duration(days: 1));
      expect(await word(), 1);
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });

    testWidgets('a new day is drawn as it begins, with nothing heard', (tester) async {
      _phone(5);
      final hub = FakeHub();
      _device(hub, const []);
      var now = DateTime(2026, 12, 22, 23, 59, 50);
      AppCore.clock = () => now;
      await _window(tester);
      await settle(tester);
      Future<int> passes(int seconds) async => (await _built(() async {
            now = now.add(Duration(seconds: seconds));
            await tester.pump(Duration(seconds: seconds));
            await _frame(tester);
          }))
              .list;
      expect(await passes(5), 0);
      expect(await passes(7), 1);
      expect(await passes(60), 0);
      await _shut(tester);
    });

    testWidgets('the Circles tab says who is in a call, and its button in how many circles', (tester) async {
      _phone(3);
      final hub = FakeHub();
      final circle = _circle('7', 'Night Owls', {'General': SpaceKind.text, 'Stage': SpaceKind.voice});
      final line = _device(hub, [circle]);
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), AppState()..set(NavStyle.pref, NavStyle.dock.name));
      await _opened(tester, circle.channels);
      await settle(tester);
      Future<int> draws(void Function() what) async => (await _built(() async {
            what();
            await _frame(tester);
          }))
              .list;
      final stage = circle.channels.last;
      // Counted on the tab while Messages is the one shown, and gone from it with the relay.
      int counted() {
        final split = find.byType(SplitInboxSelector).evaluate();
        final tabs = split.isEmpty ? tester.widget<SectionTabs>(find.byType(SectionTabs)) : (split.single.widget as SplitInboxSelector).tabs;
        return tabs.extra.firstWhere((e) => e.id == ConversationsScreen.circlesTab).count;
      }

      expect(counted(), 0);
      expect(await draws(() => line.says(stage, ['x'])), 1);
      expect(counted(), 1);
      expect(
          (await _built(() async {
            await _does(tester, line.drop, heard: () => !Voice.instance.heldHangout(circle.channels.first)!.reached);
            await _frame(tester);
          }))
              .list,
          1);
      expect(counted(), 0);
      await _does(tester, line.back, heard: () => Voice.instance.heldHangout(circle.channels.first)!.reached);
      await _caughtUp(tester, [for (final c in circle.channels) Voice.instance.heldHangout(c)!]);
      await settle(tester);

      ConversationsScreen.wantTab.value = ConversationsScreen.circlesTab;
      await settle(tester);
      expect(_order(), ['Night Owls']);
      expect(_row('Night Owls').live, isNull);
      expect(await draws(() => line.says(stage, ['x'])), 1);
      expect(_row('Night Owls').live, 1);
      expect(await draws(() => line.says(stage, ['x', 'y'])), 1);
      expect(_row('Night Owls').live, 2);
      expect(
          (await _built(() async {
            await _does(tester, line.drop, heard: () => !Voice.instance.heldHangout(circle.channels.first)!.reached);
            await _frame(tester);
          }))
              .list,
          1);
      expect(_row('Night Owls').live, isNull);
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });
  });

  group('list33: what an assistant is doing', () {
    late AppState app;
    setUp(() {
      _phone(12);
      Inbox.instance = Inbox.of(const []);
      app = AppState()..set('claude_desk', jsonEncode(const ClaudeDeskSetup(runHere: false).toJson()));
      ClaudeNetwork.debugReset();
      ClaudeNetwork.forTest = (
        send: (method, url, headers, body) => Completer<({int status, String body})>().future,
        log: ClaudeTaskMemory(),
        shell: (dir) => FakeClaudeShell((c) async => (code: 0, out: 'ok')),
        key: 'sk-ant-test-0123456789abcdefWXYZ',
      );
      app.set('plugin_claude', 'on');
    });
    tearDown(() {
      ClaudeNetwork.debugReset();
      ClaudeNetwork.forTest = null;
      AppCore.clock = DateTime.now;
    });

    Finder words(String s) => find.textContaining(s, findRichText: true);

    testWidgets('twenty doing lines of one task', (tester) async {
      ClaudeNetwork.startApp(app);
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), app);
      final dm = ClaudeNetwork.instance.dm;
      final id = await dm.write('Fix the list');
      await dm.say(dm.stateOf(id).copyWith(status: ClaudeTaskStatus.running));
      await settle(tester);
      expect(words('Working on 1 task'), findsOneWidget);
      final built = await _built(() async {
        for (var i = 0; i < 20; i++) {
          await dm.say(dm.stateOf(id).copyWith(doing: 'step $i'), live: true);
          await _frame(tester);
        }
      });
      expect(dm.stateOf(id).doing, 'step 19');
      _perf('list33', 'times the conversation list was built for 20 words of what an assistant is doing', built.list, 'builds');
      _perf('list33', 'network chat rows built for them', built.chatRows, 'rows');
      _perf('list33', 'conversation rows built for them', built.rows, 'rows');
      _perf('list33', 'widgets built in the list for them', built.widgets, 'widgets');
      expect((built.list, built.rows, built.chatRows, built.widgets), (0, 0, 0, 0), reason: 'its row says how many tasks there are, not what they do');
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });

    testWidgets('and what its row does show is drawn as it changes', (tester) async {
      ClaudeNetwork.startApp(app);
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), app);
      final n = ClaudeNetwork.instance, dm = n.dm;
      Future<int> draws(FutureOr<void> Function() what) async => (await _built(() async {
            await what();
            await _frame(tester);
            await _frame(tester);
          }))
              .list;
      Future<void> once(String what, FutureOr<void> Function() change, Object there) async {
        expect(await draws(change), 1, reason: what);
        expect(there is String ? words(there).evaluate().length : (there as bool Function())(), there is String ? 1 : true, reason: what);
        // And nothing more comes of it.
        await tester.pump(const Duration(milliseconds: 50));
      }

      InboxChatRow row() => tester.widget<InboxChatRow>(find.byWidgetPredicate((w) => w is InboxChatRow && w.chat.network == 'claude'));
      late String first, second;
      await once('a task', () async => first = await dm.write('Fix the list'), 'Working on 1 task');
      await once('another', () async => second = await dm.write('Then the menu'), 'Working on 2 tasks');
      await draws(() => dm.say(dm.stateOf(first).copyWith(status: ClaudeTaskStatus.running, doing: 'reading')));
      expect(words('Working on 2 tasks'), findsOneWidget);
      await once('one that asks', () => dm.say(dm.stateOf(second).copyWith(status: ClaudeTaskStatus.asking)), 'Waiting for your answer');
      await once('that one ending', () => dm.say(dm.stateOf(second).copyWith(status: ClaudeTaskStatus.done)), 'Working on 1 task');
      var at = row().chat.date;
      await once('a word on how it goes, which moves the row\'s date', () => dm.write('Half way', root: first, by: ClaudeBy.claude, progress: true), () => row().chat.date.isAfter(at) && row().chat.unread == 0);
      await once('its answer', () => dm.write('Done: it was the key', root: first, by: ClaudeBy.claude), () => row().chat.unread == 1);
      await once('the last one ending', () => dm.say(dm.stateOf(first).copyWith(status: ClaudeTaskStatus.done)), 'Done: it was the key');
      at = row().chat.date;
      await once('the chat read', () => unawaited(n.markRead('claude')), () => row().chat.unread == 0);
      await once('unpinned', () => unawaited(n.pin('claude', false)), () => !row().chat.pinned);
      await once('pinned', () => unawaited(n.pin('claude', true)), () => row().chat.pinned);
      await once('archived', () => unawaited(n.archive('claude', true)), () => find.byType(InboxChatRow).evaluate().isEmpty);
      await once('brought back', () => unawaited(n.archive('claude', false)), () => find.byType(InboxChatRow).evaluate().length == 1);
      expect(await draws(() => app.set('plugin_claude', 'off')), greaterThanOrEqualTo(1));
      expect(find.byType(InboxChatRow), findsNothing);
      expect(await draws(() => app.set('plugin_claude', 'on')), greaterThanOrEqualTo(1));
      expect(find.byType(InboxChatRow), findsOneWidget);
      // The first word of a new day, by which every row says its time.
      await dm.say(dm.stateOf(first).copyWith(status: ClaudeTaskStatus.running));
      await settle(tester);
      AppCore.clock = () => DateTime.now().add(const Duration(days: 1));
      await once('a new day', () => dm.say(dm.stateOf(first).copyWith(doing: 'reading'), live: true), 'Working on 1 task');
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });
  });

  group('list34: a message that moves a chat up', () {
    testWidgets('the rows it passes, and their unread marks', (tester) async {
      final phone = _phone(12, unread: 8);
      await _window(tester);
      expect(_order(), [for (var i = 1; i <= 12; i++) 'Friend $i']);
      expect(_popping(), isEmpty);
      for (final (i, where) in [(9, 'the first one read, below eight unread'), (8, 'the lowest unread one')]) {
        final before = _held();
        late int remade;
        late List<String> popping, next;
        final built = await _built(() async {
          _texts(phone, i, 'New words');
          await _until(tester, () => _order().first == 'Friend $i');
          remade = _remade(before);
          popping = _popping();
          await _frame(tester);
          next = _popping();
        });
        _perf('list34', 'rows made anew when a message moved a chat to the top: $where', remade, 'rows');
        _perf('list34', 'unread marks that popped in at that message: $where', popping.length, 'marks');
        _perf('list34', 'widgets made anew in the list for that message: $where', built.made, 'widgets');
        _perf('list34', 'widgets built in the list for that message and the frame after: $where', built.widgets, 'widgets');
        final after = await _built(() => settle(tester));
        _perf('list34', 'widgets built in the list over the 600 ms after that, as the marks popped: $where', after.widgets, 'widgets');
        expect(next, popping);
        expect((remade, popping.join(', ')), (1, ''), reason: 'the one written in, and no mark pops: its number rolls');
        await settle(tester);
        expect(_popping(), isEmpty);
        expect(_row('Friend $i').conversation.snippet, 'New words');
      }
      expect(_order().take(4), ['Friend 8', 'Friend 9', 'Friend 1', 'Friend 2']);
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });

    testWidgets('texts, a network\'s chats and a space together', (tester) async {
      final phone = _phone(3, unread: 3);
      final telegram = _Net('telegram', 'Telegram', _chats('telegram', 3, from: 4, unread: 3));
      Inbox.instance = Inbox.of([telegram]);
      final club = VoiceChannel.make('Club', kind: SpaceKind.text);
      _device(FakeHub(), const [], own: [club]);
      final room = Voice.instance.hangoutFor(club)!;
      await room.says(HangoutMessage(id: 'a', from: 'maya', name: 'Maya', text: 'Hello', at: _ago(8).millisecondsSinceEpoch));
      await _window(tester);
      expect(_order(), ['Friend 1', 'Friend 2', 'Friend 3', 'telegram 0', 'telegram 1', 'telegram 2', 'Club']);
      final comes = {
        'telegram 2': () => telegram.hear('c2', 'From the network'),
        'Club': () => room.says(HangoutMessage(id: 'b', from: 'maya', name: 'Maya', text: 'In the space', at: DateTime.now().millisecondsSinceEpoch)),
        'Friend 3': () => _texts(phone, 3, 'A text'),
      };
      var remade = 0, popped = 0;
      for (final MapEntry(key: name, value: come) in comes.entries) {
        final before = _held();
        come();
        await _until(tester, () => _order().first == name);
        remade += _remade(before);
        popped += _popping().length;
        await settle(tester);
      }
      _perf('list34', 'rows made anew by a message each in the lowest network chat, space and text of a list of seven', remade, 'rows');
      _perf('list34', 'unread marks that popped in at those three messages', popped, 'marks');
      expect((remade, popped), (3, 0));
      expect(_order(), ['Friend 3', 'Club', 'telegram 2', 'Friend 1', 'Friend 2', 'telegram 0', 'telegram 1']);
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });

    testWidgets('what changes of a row is drawn where it stands: read, muted, pinned, unpinned, a draft, a picture', (tester) async {
      final phone = _phone(8, unread: 3);
      await _window(tester);
      Future<void> says(int i, Map<String, Object?> what, bool Function(Conversation c) there) async {
        _changes(phone, i, what);
        await _until(tester, () => there(_row('Friend $i').conversation));
      }

      await says(5, {'muted': true}, (c) => c.muted);
      await says(5, {'muted': false}, (c) => !c.muted);
      await says(6, {'draft': 'Not yet'}, (c) => c.draft == 'Not yet');
      expect(find.textContaining('Not yet', findRichText: true), findsOneWidget);
      await says(7, {'pinned': true}, (c) => c.pinned);
      expect(_order().first, 'Friend 7');
      await says(7, {'pinned': false}, (c) => !c.pinned);
      expect(_order().last, 'Friend 8');
      await says(2, {'unread': false}, (c) => !c.unread);
      await settle(tester);
      expect(_marks().length, 2);
      expect(_order(), ['Friend 1', 'Friend 3', 'Friend 2', 'Friend 4', 'Friend 5', 'Friend 6', 'Friend 7', 'Friend 8']);
      await says(4, {
        'people': [
          {'address': '+15551230004', 'name': 'Friend 4', 'photo': 'https://pictures.test/4.png'},
        ],
      }, (c) => c.people.single.photo != null);
      expect(find.descendant(of: find.byWidgetPredicate((w) => w is ConversationRow && w.conversation.title == 'Friend 4'), matching: find.byType(Image)), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });

    testWidgets('scrolled away from: the list stays where it is, and no more of it is built', (tester) async {
      final phone = _phone(60);
      await _window(tester);
      _scroll().jumpTo(900);
      await settle(tester);
      // One in sight, one still below, and one above.
      for (final (what, pick) in [('in sight', 12), ('below', 45), ('above', 3)]) {
        final seen = _order(), at = _scroll().pixels;
        final name = what == 'in sight' ? seen[pick ~/ 2] : 'Friend $pick';
        final tops = {for (final e in _all<ConversationRow>()) _placeOf(e): (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy};
        final built = await _built(() async {
          _texts(phone, int.parse(name.split(' ').last), 'New words');
          await _until(tester, () => ConversationsScreen.live!.order.first.title == name);
        });
        expect(_scroll().pixels, at, reason: what);
        final now = {for (final e in _all<ConversationRow>()) _placeOf(e): (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy};
        for (final p in tops.keys.toSet().intersection(now.keys.toSet())) {
          expect(now[p], tops[p], reason: '$what: place $p');
        }
        _perf('list34', 'rows built when a message moved a chat $what to the top of the list scrolled away from there', built.rows, 'rows');
        expect(built.rows, lessThanOrEqualTo(seen.length + 2), reason: what);
        await settle(tester);
        expect(_scroll().pixels, at, reason: what);
      }
      _scroll().jumpTo(0);
      await settle(tester);
      expect(_order().take(3), ['Friend 3', 'Friend 45', isNot('Friend 1')]);
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });

    testWidgets('a row held half way, and one let go on Pin or Archive', (tester) async {
      final phone = _phone(12, unread: 6);
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), AppState());
      final g = await tester.startGesture(tester.getCenter(find.text('Friend 3')));
      await g.moveBy(const Offset(-30, 0));
      await g.moveBy(const Offset(-40, 0));
      await _frame(tester);
      final held = _slid(tester, 'Friend 3');
      expect(held, lessThan(-20));
      _texts(phone, 6, 'New words');
      await _until(tester, () => _order().first == 'Friend 6');
      _perf('list34', 'how far a row slid ${-held.round()} px by a finger still stood from its place once a message moved another chat above it', -_slid(tester, 'Friend 3').round(), 'px');
      expect(_slid(tester, 'Friend 3'), held);
      await g.up();
      await settle(tester);
      expect(_slid(tester, 'Friend 3'), 0);

      // Let go on Pin: at the top at once, and in its place there, as every other row is in its own.
      Future<void> slide(String name, double by) async {
        final s = await tester.startGesture(tester.getCenter(find.text(name)));
        for (var i = 0; i < 6; i++) {
          await s.moveBy(Offset(by / 6, 0));
          await _frame(tester);
        }
        await s.up();
      }

      // The phone keeps the pin; this one only writes down that it was asked.
      phone.conversations.firstWhere((c) => c['id'] == 5)['pinned'] = true;
      await slide('Friend 5', 150);
      await _until(tester, () => _order().first == 'Friend 5');
      expect({for (final name in _order()) _slid(tester, name)}, {0.0}, reason: 'pinned');
      expect(phone.asked, contains('pinned 5 true'));
      await settle(tester);
      expect(_order().first, 'Friend 5');
      await slide('Friend 4', -150);
      await _until(tester, () => !_order().contains('Friend 4'));
      expect({for (final name in _order()) _slid(tester, name)}, {0.0}, reason: 'archived');
      expect(phone.asked, contains('archive 4 true'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });

    testWidgets('another section comes in as it did: the places there were, one after another', (tester) async {
      _phone(5);
      final telegram = _Net('telegram', 'Telegram', _chats('telegram', 30, from: 10));
      final discord = _Net('discord', 'Discord', _chats('discord', 3, from: 60));
      Inbox.instance = Inbox.of([telegram, discord]);
      await _window(tester);
      var made = 0, changes = 0;
      Future<void> goes(String tab, String why, {int until = 312}) async {
        final had = _entrance().keys.toSet();
        expect(had, isNotEmpty);
        final built = await _built(() async {
          ConversationsScreen.wantTab.value = tab;
          await tester.pump();
        });
        made += built.made;
        changes++;
        var at = 0, played = 0;
        for (final ms in [0, 60, 120, 180, 240, 312]) {
          if (ms > until) break;
          if (ms > at) await tester.pump(Duration(milliseconds: ms - at));
          at = ms;
          final first = _list(tester).firstResult;
          for (final MapEntry(key: place, value: now) in _entrance().entries) {
            final p = had.contains(place) ? _rise(place - first, ms) : 1.0;
            expect(now.seen, closeTo(p, .005), reason: '$why: place $place after $ms ms');
            expect(now.size, closeTo(1 - .03 * (1 - p), .005), reason: '$why: place $place after $ms ms');
            if (p < 1) played++;
          }
        }
        expect(played, greaterThan(0), reason: why);
      }

      await goes(inboxTab(telegram), 'from Messages to a long tab');
      expect(_order().first, 'telegram 0');
      await goes(inboxTab(discord), 'to a short one');
      expect(_order(), ['discord 0', 'discord 1', 'discord 2']);
      await goes(inboxTab(telegram), 'from a short one to a long one, whose lower places were not there');
      // Those that come into view later stand still.
      _scroll().jumpTo(700);
      await tester.pump();
      expect({for (final e in _entrance().values) e.seen}, {1.0});
      await settle(tester);
      await goes('', 'scrolled, back to Messages');
      _scroll().jumpTo(0);
      await settle(tester);
      // Another while one is still coming in.
      await goes(inboxTab(telegram), 'once more', until: 60);
      await goes(inboxTab(discord), 'before that was in');
      await goes('', 'and to Messages');
      expect(_order().length, greaterThan(10));
      _perf('list34', 'widgets made anew in the list over $changes changes of section', made, 'widgets');
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });

    testWidgets('all read at once, the marks leave one after another down the list, wherever their rows have been', (tester) async {
      final phone = _phone(12, unread: 6);
      await _window(tester);
      for (final i in [8, 11, 4, 7]) {
        _texts(phone, i, 'New words');
        await _until(tester, () => _order().first == 'Friend $i');
        await settle(tester);
      }
      final places = _marks().keys.toSet();
      expect(places, hasLength(9));
      expect(_marks().values.toSet(), {1.0});
      unawaited(ConversationsScreen.live!.markShownRead());
      await tester.pump();
      var at = 0;
      for (final ms in [0, 40, 90, 150, 200, 260]) {
        if (ms > at) await tester.pump(Duration(milliseconds: ms - at));
        at = ms;
        final now = _marks();
        for (final p in places) {
          final delay = (p % 8) * 24, left = math.max(0, 150 + delay - ms) / 150;
          expect(now[p] ?? 0, closeTo(left >= 1 ? 1 : Curves.easeOutCubic.transform(left), .005), reason: 'place $p after $ms ms');
        }
      }
      await settle(tester);
      expect(_marks(), isEmpty);
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });

    testWidgets('a place\'s row by its name: kept where it goes, but not where its own news took it, nor out of sight', (tester) async {
      var rows = [for (var i = 0; i < 60; i++) (name: 'r$i', news: 0)];
      final draw = ValueNotifier(0);
      addTearDown(draw.dispose);
      await pumpScreen(
          tester,
          await loadSheet(tester),
          ListenableBuilder(
            listenable: draw,
            builder: (_, _) => RefreshableList(
              filter: '',
              itemCount: rows.length,
              rowOf: (i) => i < rows.length ? (key: rows[i].name, news: rows[i].news) : null,
              itemBuilder: (_, i) => _Named(rows[i].name),
              onRefresh: () async {},
            ),
          ),
          AppState());
      Map<String, State> there() => {for (final e in _all<_Named>()) (e.widget as _Named).name: (e as StatefulElement).state};

      /// The rows as [to] has them now: those on the screen before and after that were made anew for it.
      Future<List<String>> goes(List<({String name, int news})> to) async {
        final before = there();
        rows = to;
        draw.value++;
        _Named.builds = 0;
        await _frame(tester);
        final now = there();
        expect(_Named.builds, lessThanOrEqualTo(_all<_Named>().length + 1), reason: 'no row but those there are');
        expect([for (final e in _all<_Named>()) if ((e.widget as _Named).name != rows[_placeOf(e)].name) _placeOf(e)], isEmpty);
        return [for (final n in now.keys) if (before.containsKey(n) && !identical(now[n], before[n])) n];
      }

      expect(await goes([rows[5], ...rows.take(5), ...rows.skip(6)]), isEmpty, reason: 'up');
      expect(await goes([(name: 'r9', news: 1), ...rows.where((r) => r.name != 'r9')]), ['r9'], reason: 'up by its news');
      expect(await goes([(name: 'new', news: 0), ...rows]), isEmpty, reason: 'one more');
      expect(await goes([for (final r in rows) (name: r.name, news: 2)]), isEmpty, reason: 'news of all of them, where they stand');
      expect(await goes([...rows.where((r) => r.name != 'r3'), (name: 'r3', news: 2)]), isEmpty, reason: 'out of sight');
      expect(there().keys, isNot(contains('r3')));
      expect(await goes([rows.last, ...rows.take(rows.length - 1)]), isEmpty, reason: 'and back');
      expect(there().keys, contains('r3'));

      // Scrolled away: one in sight taken to the top is not looked for there, past every row between.
      final list = Scrollable.of(_all<_Named>().first).position..jumpTo(1500);
      await _frame(tester);
      final seen = there().keys.elementAt(there().length ~/ 2);
      expect(await goes([(name: seen, news: 2), ...rows.where((r) => r.name != seen)]), isEmpty, reason: 'to the top');
      expect(there().keys, isNot(contains(seen)));
      expect(list.pixels, 1500);
      list.jumpTo(0);
      await _frame(tester);
      expect(there().keys.first, seen);

      // The same name twice is two rows still, wherever they go.
      await goes([rows[4], ...rows]);
      expect(find.text(rows.first.name), findsNWidgets(2));
      await goes([rows[2], rows[0], ...rows.skip(1)]);
      expect(find.text(rows[1].name), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });

    testWidgets('someone coming among a circle\'s members', (tester) async {
      _phone(1);
      final circle = _circle('7', 'Night Owls', {'General': SpaceKind.text});
      // The roster is a feed of the core that holds both the circle and
      // the room. Editing the adapter's copy cannot publish a greeting.
      final line = _device(FakeHub(), const []);
      final room = Voice.instance.hangoutFor(circle.channels.single)!;
      addTearDown(room.close);
      final circles = Circles.instance..seat = room.store.seat;
      await circles.join(circle);
      await _opened(tester, circle.channels);
      for (var i = 1; i <= 10; i++) {
        await room.greets(HangoutPerson('p$i', name: 'Person ${i * 10 + 10}'));
      }
      await circles.settled;
      await pumpScreen(tester, await loadSheet(tester), CircleMembersAside(seed: circle.seed, onClose: () {}), AppState(), size: const Size(268, 900), platform: 'desktop');
      Map<Key, Element> rows() => {for (final e in _all<CircleMemberRow>()) e.widget.key!: e};
      int anew(Map<Key, Element> before) {
        final now = rows();
        return [for (final k in before.keys) if (now[k] != null && !identical(now[k], before[k])) k].length;
      }

      var before = rows();
      expect(before, hasLength(11), reason: 'ten people and this one');
      await room.greets(const HangoutPerson('new', name: 'Person 55'));
      await _frame(tester);
      expect(rows(), hasLength(12));
      _perf('list34', 'members\' rows made anew when someone came into the middle of a circle\'s list of eleven', anew(before), 'rows');
      expect(anew(before), 0);
      expect([for (final e in _all<CircleMemberRow>()) (e.widget as CircleMemberRow).person.name].join(','), contains('Person 50,Person 55,Person 60'));
      // Gone, they are among the offline, below: a row of their own there.
      before = rows()..remove(const ValueKey('circle-member-new'));
      line._events.add(RoomEvent(room.hubRoom, went: 'new'));
      await circles.settled;
      await _frame(tester);
      expect(rows(), hasLength(12));
      _perf('list34', 'the others\' rows made anew when they went again', anew(before), 'rows');
      expect(anew(before), 0);
      // A row whose own person changed says so.
      await room.greets(const HangoutPerson('p5', name: 'Person 60', status: 'Out climbing'));
      await _frame(tester);
      expect(find.text('Out climbing'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });
  });

  group('list35: an open linked chat', () {
    late AppState app;
    late _Net telegram, discord, slack;
    late String person;
    setUp(() {
      ListPhone(const []).install();
      app = AppState();
      ChatLinks.reset(app);
      MergedChats.reset();
      MergedChats.isFriend = (address) => address == 'kevin';
      MergedChats.readPart = (id) async => null;
      List<InboxMessage> talk(String who, int late) => [
            for (var i = 0; i < 200; i++) InboxMessage(id: '$i', text: '$who says $i', date: _ago(2 * (200 - i) + late), mine: i.isOdd),
          ];
      telegram = _Net('telegram', 'Telegram', [
        InboxChat(network: 'telegram', id: 't-kev', title: 'Kevin Ortiz', date: _ago(2), snippet: 'see you there'),
        InboxChat(network: 'telegram', id: 't-jo', title: 'Jo Park', date: _ago(50), snippet: 'ok'),
      ], {
        't-kev': talk('Kevin', 0),
      })
        ..listStore = app;
      discord = _Net('discord', 'Discord', [
        InboxChat(network: 'discord', id: 'd-kev', title: 'kevo', date: _ago(3), snippet: 'gg'),
        for (var i = 0; i < 20; i++) InboxChat(network: 'discord', id: 'd-$i', title: 'Player $i', date: _ago(60 + i), snippet: 'gg'),
      ], {
        'd-kev': talk('kevo', 1),
      })
        ..listStore = app;
      slack = _Net('mastodon', 'Mastodon', _chats('mastodon', 3))..listStore = app;
      Inbox.instance = Inbox.of([telegram, discord, slack]);
      person = ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
    });
    tearDown(() {
      ChatLinks.reset();
      MergedChats.reset();
    });

    /// What the open page costs for [what]: messages put together again, walks of every linked person, and the widgets
    /// built under it.
    Future<({int copies, int walks, int pages, int widgets})> costs(WidgetTester tester, void Function() what) async {
      MergedChats.copies = MergedChats.walks = 0;
      var pages = 0, widgets = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if (e.findAncestorWidgetOfExactType<InboxChatScreen>() == null) return;
        widgets++;
        e.visitAncestorElements((a) {
          if (a.widget is InboxChatScreen) pages++;
          return false;
        });
      };
      try {
        what();
        await _frame(tester);
      } finally {
        debugOnRebuildDirtyWidget = null;
      }
      return (copies: MergedChats.copies, walks: MergedChats.walks, pages: pages, widgets: widgets);
    }

    testWidgets('a word in another chat of its networks', (tester) async {
      // Four more people with linked chats, as someone who links them has.
      for (var i = 0; i < 4; i++) {
        ChatLinks.instance.link('discord:d-${2 * i}', 'discord:d-${2 * i + 1}');
      }
      await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: MergedChats.instance, chatId: person), app);
      expect(find.text('Kevin says 199'), findsOneWidget);
      expect(find.text('kevo says 199'), findsOneWidget);
      final other = await costs(tester, () => telegram.hear('t-jo', 'Something else'));
      expect(other.pages, 0, reason: 'the outer chrome stays untouched for another chat');
      expect(other.widgets, greaterThan(0), reason: 'the open chat body hears of it and checks its list');
      _perf('list35', 'messages put together again for a message in another chat of a linked network, 400 held', other.copies, 'messages');
      _perf('list35', 'walks of every linked person to draw the open chat for that message', other.walks, 'walks');
      _perf('list35', 'widgets built in the open chat for that message', other.widgets, 'widgets');
      final third = await costs(tester, () => slack.hear('c0', 'Elsewhere'));
      _perf('list35', 'messages put together again for a message on a network not linked', third.copies, 'messages');
      _perf('list35', 'walks of every linked person to draw the open chat for that one', third.walks, 'walks');
      _perf('list35', 'widgets built in the open chat for that one', third.widgets, 'widgets');
      expect([for (final c in [other, third]) ...[c.copies, c.walks]], everyElement(0), reason: 'nothing of these two chats changed');
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });

    testWidgets('and what is said in either linked chat, or changes of them, is drawn', (tester) async {
      await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: MergedChats.instance, chatId: person), app);
      Future<void> now(void Function() what) async {
        what();
        await settle(tester);
      }

      await now(() => telegram.hear('t-kev', 'New on Telegram'));
      expect(find.text('New on Telegram'), findsOneWidget);
      await now(() => discord.hear('d-kev', 'New on Discord'));
      expect(find.text('New on Discord'), findsOneWidget);
      // One changed where it stands, told for its chat alone and for the whole network.
      InboxMessage changed(InboxMessage m, String text) => InboxMessage(id: m.id, text: text, date: m.date, mine: m.mine);
      final list = telegram.said['t-kev']!;
      await now(() {
        telegram.said['t-kev'] = [...list.take(list.length - 1), changed(list.last, 'Said better')];
        telegram.notifyChat('t-kev');
      });
      expect(find.text('Said better'), findsOneWidget);
      await now(() {
        telegram.said['t-kev'] = [...list.take(list.length - 1), changed(list.last, 'Said best')];
        telegram.tell();
      });
      expect(find.text('Said best'), findsOneWidget);
      expect(find.text('Said better'), findsNothing);
      // Left out here, by its own page and by another device's list, of which nobody is told by itself.
      final merged = MergedChats.instance;
      await now(() => unawaited(merged.deleteMessage(person, merged.messagesOf(person).last.id)));
      expect(find.text('New on Discord'), findsNothing);
      await now(() {
        app.set('inbox_telegram_deleted_msg_t-kev', list.last.id);
        telegram.hear('t-jo', 'Elsewhere');
      });
      expect(find.text('Said best'), findsNothing);
      expect(find.text('Kevin says 199'), findsOneWidget);
      // A network signed out and in again, its chat let go and linked again.
      await now(() {
        discord.now = InboxState.signedOut;
        discord.tell();
      });
      expect(find.text('kevo says 199'), findsNothing);
      await now(() {
        discord.now = InboxState.ready;
        discord.tell();
      });
      expect(find.text('kevo says 199'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _shut(tester);
    });

    test('a picture found on this device, of which nobody is told, is there at the next word of its network', () {
      List<InboxMessage> talk(String who, int n, {int? picture}) => [
            for (var i = 0; i < n; i++)
              InboxMessage(id: '$who$i', text: '$i', date: _ago(n - i), mine: false, media: [
                if (picture != null && i == n - 1) InboxMedia(kind: 'photo', fileId: picture),
              ]),
          ];
      for (final (why, others, kevs, n) in [
        ('few held', 3, ['kev'], 400),
        ('as many held as may be', 25, ['kev'], 400),
        ('two of its chats, together more than it may hold', 3, ['kev', 'kev-too'], 4100),
      ]) {
        final signal = _Maker('signal', 'Signal', [
          for (final id in [...kevs, for (var i = 0; i < others; i++) 'o$i']) InboxChat(network: 'signal', id: id, title: id, date: _ago(1), snippet: 'x'),
        ], {
          for (final (i, id) in kevs.indexed) id: talk(id, n, picture: 7 + i),
          for (var i = 0; i < others; i++) 'o$i': talk('o$i', 400),
        })
          ..listStore = app;
        Inbox.instance = Inbox.of([signal, discord]);
        MergedChats.reset();
        final merged = MergedChats.instance;
        // Every other chat read, as a week's summary or a search does.
        for (var i = 0; i < others; i++) {
          signal.messagesOf('o$i');
        }
        final kevin = [for (final id in kevs) ChatLinks.instance.link('discord:d-kev', 'signal:$id')].last;
        List<String?> pictures() => [for (final m in merged.messagesOf(kevin)) for (final f in m.media) f.path];
        expect(pictures(), [for (final _ in kevs) null], reason: why);
        for (final m in merged.messagesOf(kevin)) {
          for (final f in m.media) {
            merged.wantFile(f.fileId);
          }
        }
        signal.notifyChat('o1');
        expect(pictures(), unorderedEquals([for (var i = 0; i < kevs.length; i++) '/here/${7 + i}.png']), reason: why);
        // And nothing more is made of it: for a word in another chat, or, of two chats there, as long as none comes.
        MergedChats.copies = signal.made = 0;
        for (var i = 0; i < 5; i++) {
          if (kevs.length == 1) signal.notifyChat('o1');
          pictures();
        }
        expect((MergedChats.copies, signal.made), (0, 0), reason: why);
      }
    });

    test('a person\'s chat is found by their id as it is in the list', () {
      ChatLinks.instance.link('telegram:t-kev', 'mastodon:c0');
      final merged = MergedChats.instance;
      List<Object?>? fields(InboxChat? c) => c == null ? null : [c.network, c.id, c.title, c.date, c.snippet, c.unread, c.avatar, c.lastFromMe, c.pinned, c.muted];
      void same(String why, {required bool there}) {
        final listed = merged.chats.where((c) => c.id == person).firstOrNull;
        expect(fields(merged.chatById(person)), fields(listed), reason: why);
        expect(listed != null, there, reason: why);
      }

      void archive(_Net n, String chat, bool on) {
        n.setLocal('archived', chat, on);
        n.tell();
      }

      same('three linked', there: true);
      expect(merged.chatById(person)!.title, 'Kevin Ortiz');
      archive(telegram, 't-kev', true);
      same('one of them archived', there: true);
      expect(merged.chatById(person)!.title, 'kevo');
      archive(discord, 'd-kev', true);
      same('two of them', there: false);
      archive(slack, 'c0', true);
      same('all three', there: false);
      expect(merged.archivedChats.single.id, person);
      archive(telegram, 't-kev', false);
      archive(discord, 'd-kev', false);
      same('two brought back', there: true);
      discord.now = InboxState.signedOut;
      discord.tell();
      same('one of the two signed out', there: false);
      discord.now = InboxState.ready;
      discord.tell();
      same('and in again', there: true);
      ChatLinks.instance.unlink('discord:d-kev');
      same('let go', there: false);
      expect([merged.chatById(''), merged.chatById('nobody')], [null, null]);
    });
  });
}
