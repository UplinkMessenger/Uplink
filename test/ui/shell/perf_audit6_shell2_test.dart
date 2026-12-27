import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart' show ghostAttrs;
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/tldr/dashboard.dart' show TldrScope;
import 'package:ghost_messaging/ui/circles/circle_screen.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart' show CircleMembersAside;
import 'package:ghost_messaging/ui/common/common.dart' show IconTap, push;
import 'package:ghost_messaging/ui/chat/conversations.dart' show ConversationRow, ConversationsScreen;
import 'package:ghost_messaging/ui/look/custom_css_editor.dart' show CustomCssEditor;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/thread_aside.dart' show ThreadLine;
import 'package:ghost_messaging/ui/calls/voice_screen.dart' show CallBanner;
import 'package:ghost_messaging/ui/workspace/workspace_screen.dart' show WorkspaceChatTile, WorkspaceScreen;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show GlacierPressable, GlacierSwitch, GlacierTheme;

import '../../inbox/inbox_account_helper_test.dart' show FakeHelper;
import '../../inbox/inbox_account_helper_test.dart' as helper show settle;
import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart' show FakeHub, FakeMedia, FakeRoute;
import '../../support/space_store.dart';

/// What one opening draws of the app's frame (the sixth performance audit's second pass, batch "shell2"): how often the
/// whole frame is drawn for one page opened, with the circle's list and its members beside it (shell21); what of the
/// chat being left, or beside a thread, is drawn again (shell22); and what a call's banner asks of the window while the
/// list it is in is out of sight (shell23). Each number is printed as `PERF|<finding>|<what>|<number>|<unit>`.
///
///   flutter test --no-pub test/ui/shell/perf_audit6_shell2_test.dart
void _perf(String finding, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$n|$unit');
}

/// The widgets built while something ran, by their type: each build counted, a new widget's first one included.
class _Count {
  final _of = <String, int>{};
  int all = 0;

  /// Under a space's chat ([HangoutChat]), by type, and of every type together.
  final inChat = <String, int>{};
  int chat = 0;

  /// Under the call's banner, itself included.
  int banner = 0;

  int operator [](String type) => _of[type] ?? 0;

  /// The whole frame is drawn as its scope is built, once each time.
  int get frame => this['_ShellScope'];

  /// The circle's list of spaces made again, every row with it.
  int get list => this['CircleList'];

  /// The members beside the chat made again, each time by a walk through every message of every space (circlePeople).
  int get members => this['_Roster'];

  @override
  String toString() {
    final most = _of.entries.toList()..sort((a, b) => b.value - a.value);
    return 'frame $frame, list $list, members $members, all $all: ${most.take(30).map((e) => '${e.key} ${e.value}').join(', ')}';
  }
}

/// How many frames have been drawn, whoever asked for them.
int _drawn = 0;

const _chatParts = {'_Message', 'SpaceComposer', 'FlatLine', 'ThreadLine', 'HangoutChat'};

Future<_Count> _count(Future<void> Function() during) async {
  final c = _Count();
  debugOnRebuildDirtyWidget = (e, _) {
    final type = '${e.widget.runtimeType}';
    c.all++;
    c._of[type] = (c._of[type] ?? 0) + 1;
    if (e.widget is HangoutChat || e.findAncestorWidgetOfExactType<HangoutChat>() != null) {
      c.chat++;
      if (_chatParts.contains(type)) c.inChat[type] = (c.inChat[type] ?? 0) + 1;
    }
    if (e.widget is CallBanner || e.findAncestorWidgetOfExactType<CallBanner>() != null) c.banner++;
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return c;
}

/// [n] frames of a screen that draws sixty a second.
Future<void> _frames(WidgetTester tester, int n) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// Somebody opens something ([press]), and the three quarters of a second after it: well past a page's own quarter.
Future<_Count> _opening(WidgetTester tester, void Function() press) => _count(() async {
      press();
      await _frames(tester, 45);
    });

const _spaces = 20, _writers = 300, _each = 150;

/// A circle of [spaces] text spaces, and after them its [calls], spaces with a call.
Circle _circle(String digit, String name, int spaces, {List<String> calls = const []}) => Circle(
      seed: digit * 64,
      owner: '',
      manifest: CircleManifest(owner: '', version: 1, name: name, hue: 'indigo', icon: 'sparkles', spaces: [
        for (var i = 0; i < spaces; i++) CircleSpace(seed: '$digit${i.toRadixString(16).padLeft(2, '0')}f' * 16, name: 'Space $i', kind: SpaceKind.text, order: i),
        for (final (i, call) in calls.indexed) CircleSpace(seed: '$digit${i.toRadixString(16).padLeft(2, '0')}e' * 16, name: call, order: spaces + i),
      ]),
    );

/// [n] messages a minute apart, the newest a minute ago, by [_writers] people in turn; the fourth newest has a thread.
List<HangoutMessage> _said(String space, int n) {
  final end = DateTime.now().millisecondsSinceEpoch - 60000;
  String id(int i) => '$space-${'$i'.padLeft(4, '0')}';
  HangoutMessage one(int i, String text, {String? thread}) {
    final who = (i * 7) % _writers;
    return HangoutMessage(id: id(i), from: 'writer${'$who'.padLeft(3, '0')}'.padRight(32, 'e'), name: 'Writer $who', text: text, at: end - (n - i) * 60000, thread: thread);
  }

  return [
    for (var i = 0; i < n; i++) one(i, 'Message number $i in $space'),
    one(n, 'An answer in $space', thread: id(n - 4)),
  ];
}

const _maya = [Person(address: '+15551230001', name: 'Maya Chen')], _sam = [Person(address: '+15551230002', name: 'Sam')];

/// Who reads what of the frame, built again as Flutter says it changed: one asker for each of [AppShell]'s lookups.
final _asks = <String, Object? Function(BuildContext)>{
  'wide': AppShell.wideOf,
  'rail': AppShell.railOf,
  'docked': AppShell.dockedOf,
  'thread': AppShell.threadOf,
  'showing': AppShell.showingOf,
  'aside': AppShell.asideOf,
  'pillRoom': AppShell.pillRoom,
  'filesSidebar': AppShell.filesSidebarOf,
};

/// Beside them, the one made with their being told apart, and the one that asked without being told.
final _allAsks = {..._asks, 'toggle': AppShell.canToggleSideOf, 'status': AppShell.statusOf};
final _asked = <String, int>{};

/// What each was last told.
final _answers = <String, Object?>{};

class _Askers extends StatelessWidget {
  const _Askers();
  @override
  Widget build(BuildContext context) => Column(children: [
        for (final ask in _allAsks.entries)
          Builder(
            key: ValueKey('ask-${ask.key}'),
            builder: (context) {
              _answers[ask.key] = ask.value(context);
              _asked[ask.key] = (_asked[ask.key] ?? 0) + 1;
              return const SizedBox.shrink();
            },
          ),
      ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
    WidgetsBinding.instance.addPersistentFrameCallback((_) => _drawn++);
  });

  late AppState state;
  late Directory dir;
  setUp(() {
    ListPhone([for (var i = 1; i < 9; i++) ListPhone.conversation(i, '+1555123000$i', 'See you at $i', name: 'Friend $i')]).install();
    for (final name in ['ghost/voicefx', 'ghost/sound']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (call) async => null);
    }
    state = AppState();
    Inbox.instance = Inbox.of(const []);
    dir = Directory.systemTemp.createTempSync('perf-shell2');
  });
  tearDown(() async {
    Inbox.instance = null;
    Voice.instance.session = null;
    Voice.instance.clearHangouts();
    Voice.instance.clearRead();
    Voice.instance.testRoute = null;
    openCircleSpaceSeed.value = null;
    await Circles.instance.clear();
    dir.deleteSync(recursive: true);
  });

  /// The app's own window over [circles], every space of theirs with [each] messages in it. One that is to be [dragged]
  /// keeps its theme until its size has stood still, as the computer's does (lib/desktop/main.dart, deskResizeSettle).
  Future<AppShellState> window(WidgetTester tester, List<Circle> circles, {Size size = const Size(1400, 900), String platform = 'desktop', int each = _each, bool dragged = false, bool sharedRooms = false, Widget shell = const AppShell()}) async {
    final route = FakeRoute(FakeHub(), NetKeys.generate().id);
    Voice.instance.testRoute = route;
    for (final c in circles) {
      if (sharedRooms) {
        // Joining can open the rooms straight away. Install them on the
        // circle's in-memory core before it starts listening for messages.
        for (final s in c.channels) {
          Voice.instance.putHangout(HangoutRoom(channel: s, route: route, name: 'Me', store: MemoryHangoutStore(Circles.instance.seat)));
        }
      }
      await Circles.instance.join(c);
      for (final (i, s) in c.channels.indexed) {
        await Voice.instance.hangoutFor(s)!.holds(_said('${c.name} $i', each));
      }
    }
    addTearDown(() async {
      for (final c in circles) {
        for (final s in c.channels) {
          await Voice.instance.heldHangout(s)?.close();
        }
      }
    });
    final sheet = await loadSheet(tester);
    final screen = dragged ? GlacierTheme(sheet: sheet, attrs: {'theme': 'light', ...ghostAttrs(state, platform)}, resizeSettle: const Duration(milliseconds: 120), child: shell) : shell;
    await pumpScreen(tester, sheet, screen, state, size: size, platform: platform);
    await settle(tester);
    return AppShellState.live!;
  }

  BuildContext listOf(WidgetTester tester) => tester.element(find.byType(CircleScreen));

  /// Signed in to Discord, to one server there with three channels of 25 messages, more than are asked for again once
  /// held; and signed out again at the end of a test.
  Future<AccountHelper> discord(WidgetTester tester) async {
    final link = FakeHelper()..linked = true;
    link.answer = (r) => switch (r['op']) {
          'workspaces' => [
              {'id': '100', 'name': 'Book Club', 'domain': '', 'url': 'https://discord.com/channels/100', 'me': '9', 'connected': true},
            ],
          'chats' => [
              for (var i = 0; i < 3; i++) {'id': 'guild:100:$i', 'title': 'Book Club › #room-$i', 'group': true, 'team': '100', 'kind': 'channel', 'name': 'room-$i', 'unread': 0},
            ],
          'history' => {
              'messages': [for (var i = 0; i < 25; i++) {'id': 'm$i', 'from': 'jo-1', 'name': 'Jo', 'ts': 1763200000000 + i * 1000, 'text': 'Message $i'}],
            },
          _ => const [],
        };
    final n = AccountHelper(discordService, link: () async => link.lines, folder: dir.path)..listStore = state;
    Inbox.instance = Inbox.of([n]);
    await tester.runAsync(() async {
      await n.start(state);
      await helper.settle();
    });
    return n;
  }

  Future<void> signOut(WidgetTester tester, AccountHelper n) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      n.dispose();
      await helper.settle();
    });
  }

  group('shell21: how often one opening draws the frame', () {
    testWidgets('on a computer, a circle of twenty spaces and three hundred people with its members beside the chat', (tester) async {
      final busy = _circle('7', 'Night Owls', _spaces);
      final shell = await window(tester, [busy]);
      void say(String what, _Count c, {int times = 1}) {
        _perf('shell21', 'times the whole frame was drawn, $what', c.frame, 'draws');
        _perf('shell21', 'times the circle\'s list of spaces was made again, $what', c.list, 'lists of $_spaces rows');
        _perf('shell21', 'times the members beside the chat were worked out from every message of the circle, $what', c.members, 'walks of ${_spaces * (_each + 1)} messages');
        _perf('shell21', 'widgets built in all, $what', c.all, 'widget builds');
      }

      final first = await _opening(tester, () => shell.openThread(1, _maya));
      say('first conversation opened into the empty pane', first);
      final next = await _opening(tester, () => shell.openThread(2, _sam));
      say('from one conversation to another', next);
      final circle = await _opening(tester, () => shell.openCircle(busy));
      say('a circle opened from a conversation', circle);
      expect(find.byType(CircleMembersAside), findsOneWidget);
      expect(tester.widget<HangoutScreen>(find.byType(HangoutScreen)).channel.name, 'Space 0');
      // Each space opened once before it is counted: the first time its chat is joined, which is news of the people.
      for (final i in [1, 2]) {
        openCircleSpace(listOf(tester), busy.channels[i]);
        await settle(tester);
      }
      final spaces = await _opening(tester, () => openCircleSpace(listOf(tester), busy.channels[1]));
      say('from one space of the circle to another', spaces);
      expect(tester.widget<HangoutScreen>(find.byType(HangoutScreen)).channel.name, 'Space 1');
      expect(find.byKey(ValueKey('members-aside-${busy.seed}')), findsOneWidget);
      // One opening draws the frame once, and with it the circle's list, for the space it marks; the members beside the
      // chat are worked out for news of the people alone.
      expect((first.frame, next.frame, spaces.frame), (1, 1, 1));
      expect((spaces.list, spaces.members), (1, 0), reason: '$spaces');
      // A circle opened: once for the circle, once more for the space it lands in.
      for (final n in [circle.frame, circle.list, circle.members]) {
        expect(n, lessThan(3), reason: '$circle');
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('as the window is dragged wider with that circle open', (tester) async {
      final busy = _circle('7', 'Night Owls', _spaces);
      final shell = await window(tester, [busy], dragged: true);
      shell.openCircle(busy);
      await settle(tester);
      final aside = find.byKey(ValueKey('members-aside-${busy.seed}'));
      expect(aside, findsOneWidget);
      final was = tester.getRect(aside);
      final dragged = await _count(() async {
        for (var i = 1; i <= 20; i++) {
          tester.view.physicalSize = Size(1400.0 + i, 900) * 2.0;
          await tester.pump(const Duration(milliseconds: 16));
        }
      });
      _perf('shell21', 'times the whole frame was drawn as the window was dragged wider in 20 steps', dragged.frame, 'draws');
      _perf('shell21', 'times the circle\'s list of spaces was made again in those 20 steps', dragged.list, 'lists of $_spaces rows');
      _perf('shell21', 'times the members beside the chat were worked out in those 20 steps', dragged.members, 'walks of ${_spaces * (_each + 1)} messages');
      _perf('shell21', 'widgets built in all in those 20 steps', dragged.all, 'widget builds');
      expect(tester.getRect(aside).right, was.right + 20, reason: 'it goes with the window\'s edge');
      // Stood still, all of it is drawn for the size it came to rest at.
      final rested = await _count(() => settle(tester));
      expect(rested.list, greaterThan(0));
      expect(rested.members, greaterThan(0));
      // Until then neither is made again: a wider window is told to whoever asks for its width.
      expect((dragged.list, dragged.members), (0, 0), reason: '$dragged');
      expect(tester.takeException(), isNull);
    });

    testWidgets('on a phone the list goes once the page covers it, and is there again from the first frame of the way back', (tester) async {
      final shell = await window(tester, const [], size: const Size(412, 892), platform: 'mobile');
      bool listed() => find.byType(ConversationsScreen).evaluate().isNotEmpty;
      expect(listed(), isTrue);
      const key = ValueKey('probe-page');
      late Animation<double> a;
      // Drawn exactly while the page over it is on its way.
      void check(String when) => expect(listed(), a.status != AnimationStatus.completed, reason: '$when, at ${a.value} (${a.status})');
      final open = await _count(() async {
        shell.show(const SizedBox.expand(key: key), showing: 'probe');
        await tester.pump();
        a = ModalRoute.of(tester.element(find.byKey(key)))!.animation!;
        for (var f = 0; f < 25; f++) {
          check('coming');
          await tester.pump(const Duration(milliseconds: 16));
        }
      });
      expect(a.status, AnimationStatus.completed);
      expect(listed(), isFalse);
      _perf('shell21', 'times the whole frame was drawn, a page opened over the list on a phone', open.frame, 'draws');
      // Pulled a little way by a finger, and let go: it settles back over the list.
      final finger = await tester.startGesture(const Offset(200, 400));
      await finger.moveBy(const Offset(30, 0));
      await tester.pump();
      await finger.moveBy(const Offset(30, 0));
      await tester.pump();
      expect(a.value, lessThan(1));
      expect(listed(), isTrue, reason: 'seen from the first frame the page moves');
      check('pulled');
      await tester.pump(const Duration(milliseconds: 200));
      await finger.up();
      for (var f = 0; f < 25; f++) {
        await tester.pump(const Duration(milliseconds: 16));
        check('settling back');
      }
      expect(listed(), isFalse);
      // Closed: there again at once, and to stay.
      shell.close();
      await tester.pump();
      expect(listed(), isTrue);
      await settle(tester);
      expect(find.byKey(key), findsNothing);
      expect(listed(), isTrue);
      // A page in another's place: the list is not drawn once the second has landed either.
      shell.show(const SizedBox.expand(key: key), showing: 'probe');
      await settle(tester);
      expect(listed(), isFalse);
      shell.show(const SizedBox.expand(key: ValueKey('probe-page-2')), showing: 'probe-2');
      await settle(tester);
      expect(find.byKey(const ValueKey('probe-page-2')), findsOneWidget);
      expect(listed(), isFalse);
      // The phone unfolded with the page open, and folded again.
      tester.view.physicalSize = const Size(1100, 892) * 2.0;
      await tester.pump();
      expect(listed(), isTrue, reason: 'beside the page');
      await settle(tester);
      expect(listed(), isTrue);
      tester.view.physicalSize = const Size(412, 892) * 2.0;
      await tester.pump();
      expect(listed(), isFalse);
      shell.close();
      await tester.pump();
      expect(listed(), isTrue);
      await settle(tester);
      // For the page, and to put the list away once it is covered.
      expect(open.frame, 2, reason: '$open');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Android\'s back closes the page first, then the Archive, and the phone is told whether there is anything to go back from', (tester) async {
      // In front, as an app that can be pressed is: before that Flutter tells the phone nothing about back.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final shell = await window(tester, const [], size: const Size(412, 892), platform: 'mobile');
      final told = <bool>[];
      var left = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemNavigator.setFrameworkHandlesBack') told.add(call.arguments as bool);
        if (call.method == 'SystemNavigator.pop') left++;
        return null;
      });
      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await settle(tester);
      }

      Finder archive() => find.byWidgetPredicate((w) => w is ConversationsScreen && w.archived, skipOffstage: false);
      shell.go('archive');
      await settle(tester);
      expect(archive(), findsOneWidget);
      expect(told.last, isTrue);
      shell.openThread(1, _maya);
      await settle(tester);
      expect(shell.thread, 1);
      expect(told.last, isTrue);
      await back();
      expect(shell.thread, isNull, reason: 'the page over the list is what back closes');
      expect(archive(), findsOneWidget);
      expect((told.last, left), (true, 0));
      await back();
      expect(archive(), findsNothing);
      expect((told.last, left), (false, 0), reason: 'nothing more to close: back is the phone\'s own');
      await back();
      expect(left, 1);
      // And again from the start: a page alone, then nothing.
      shell.openThread(2, _sam);
      await settle(tester);
      expect(told.last, isTrue);
      await back();
      expect(shell.thread, isNull);
      expect((told.last, left), (false, 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a workspace\'s arrow leaves it, opened in a wide window and pressed there or once the window is a phone\'s', (tester) async {
      final n = await discord(tester);
      final shell = await window(tester, const []);
      Finder arrow() => find.descendant(of: find.byType(WorkspaceScreen), matching: find.byWidgetPredicate((w) => w is IconTap && w.label == 'Back'));
      for (final narrowed in [false, true]) {
        shell.openWorkspace(n, n.workspaces.single, bare: true);
        await settle(tester);
        expect(find.byType(WorkspaceScreen), findsOneWidget);
        expect(shell.openWorkspaceKey, isNotNull);
        expect(arrow(), findsOneWidget);
        if (narrowed) {
          tester.view.physicalSize = const Size(412, 892) * 2.0;
          await tester.pump();
          expect(arrow(), findsOneWidget);
          await settle(tester);
        }
        await tester.tap(arrow());
        await settle(tester);
        expect(find.byType(WorkspaceScreen), findsNothing, reason: narrowed ? 'narrowed' : 'wide');
        expect(shell.openWorkspaceKey, isNull);
      }
      expect(tester.takeException(), isNull);
      await signOut(tester, n);
    });

    testWidgets('a channel is marked in its workspace\'s list in the next window too, opened there first', (tester) async {
      final n = await discord(tester);
      Finder tile(int i) => find.byKey(ValueKey('workspace-chat-guild:100:$i'));
      bool marked(int i) => tester.widget<WorkspaceChatTile>(tile(i)).selected;
      for (final which in const ['the first window', 'the next']) {
        final shell = await window(tester, const []);
        shell.openWorkspace(n, n.workspaces.single, bare: true);
        await settle(tester);
        expect((marked(0), marked(1)), (false, false), reason: which);
        tester.widget<WorkspaceChatTile>(tile(1)).onPress!();
        await tester.pump();
        expect((marked(0), marked(1)), (false, true), reason: '$which, in its first frame');
        await settle(tester);
        expect((marked(0), marked(1)), (false, true), reason: which);
        // Held and read from here on, so in the next window the service has nothing to say of it as it is opened.
        expect(n.messagesOf('guild:100:1'), hasLength(25), reason: which);
        // The window gone with the channel open in it, as it is while an account is started over.
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
      expect(tester.takeException(), isNull);
      await signOut(tester, n);
    });

    testWidgets('how a computer reaches its phone is said under the Archive\'s search as it changes', (tester) async {
      final said = ValueNotifier<String?>(null);
      addTearDown(said.dispose);
      // As the computer's own frame gives it (lib/desktop/ui/shell.dart).
      final shell = await window(tester, const [], shell: ValueListenableBuilder(valueListenable: said, builder: (_, words, _) => AppShell(status: words == null ? null : Text(words))));
      shell.go('archive');
      await settle(tester);
      final archive = find.byWidgetPredicate((w) => w is ConversationsScreen && w.archived);
      expect(archive, findsOneWidget);
      const away = 'Looking for your phone', refused = 'Your phone turned this computer away';
      for (final words in const [away, refused, null]) {
        said.value = words;
        await tester.pump();
        for (final w in const [away, refused]) {
          expect(find.descendant(of: archive, matching: find.text(w)), w == words ? findsOneWidget : findsNothing, reason: '$words');
        }
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('a page in the pane that draws from the choices and is told of none is still drawn again when one changes', (tester) async {
      final shell = await window(tester, const []);
      late BuildContext page;
      shell.show(Builder(builder: (context) {
        page = context;
        return const SizedBox.expand();
      }), showing: 'probe');
      await settle(tester);
      push<void>(page, (_) => CustomCssEditor(app: state));
      await settle(tester);
      final own = find.byWidgetPredicate((w) => w is GlacierSwitch && w.ariaLabel == 'Use my CSS');
      final was = tester.widget<GlacierSwitch>(own).checked!;
      // With nothing written in it the app's look stays as it is, so nothing but this tells the page.
      for (final want in [!was, was]) {
        await tester.tap(own);
        await tester.pump();
        await tester.pump();
        expect(tester.widget<GlacierSwitch>(own).checked, want);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('the TL;DR row of a circle is marked while the dashboard is in the pane, and not under a page of no name', (tester) async {
      final c = _circle('6', 'Book Circle', 2);
      final scope = TldrScope.circle(c);
      scope.setEnabled(state, true);
      final shell = await window(tester, [c], each: 5);
      shell.openCircle(c);
      await settle(tester);
      bool marked() => tester.widget<GlacierPressable>(find.byKey(ValueKey('tldr-row-${scope.key}'))).toggled!;
      expect(shell.pageOpen, isFalse);
      expect(marked(), isTrue);
      // As the paired computers' page is opened from a notification (lib/main.dart): neither a thread nor a name.
      shell.show(const SizedBox.expand());
      await tester.pump();
      expect(marked(), isFalse);
      await settle(tester);
      expect(marked(), isFalse);
      shell.close();
      await settle(tester);
      expect(marked(), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the members beside the chat are the open circle\'s, whatever was open before, and follow its people', (tester) async {
      final a = _circle('7', 'Night Owls', 2), b = _circle('8', 'Runners', 2);
      final shell = await window(tester, [a, b], each: 5, sharedRooms: true);
      Finder aside(Circle c) => find.byKey(ValueKey('members-aside-${c.seed}'));
      shell.openCircle(a);
      await settle(tester);
      expect(aside(a), findsOneWidget);
      shell.openCircle(b);
      await settle(tester);
      expect(aside(a), findsNothing);
      expect(aside(b), findsOneWidget);
      expect(tester.widget<CircleMembersAside>(aside(b)).seed, b.seed);
      // Someone new writes there.
      expect(find.descendant(of: aside(b), matching: find.text('Nina Patel')), findsNothing);
      final room = Voice.instance.heldHangout(b.channels.first)!;
      await room.says(HangoutMessage(id: 'nina', from: 'nina'.padRight(32, 'e'), name: 'Nina Patel', text: 'Hello', at: DateTime.now().millisecondsSinceEpoch));
      await Circles.instance.settled;
      await settle(tester);
      expect(find.descendant(of: aside(b), matching: find.text('Nina Patel')), findsOneWidget);
      // Put away and brought back, and gone with the circle.
      shell.closeCircleMembers();
      // It leaves by the window's end.
      await settle(tester);
      expect(find.byType(CircleMembersAside), findsNothing);
      shell.toggleCircleMembers(a);
      await tester.pump();
      expect(aside(a), findsOneWidget);
      shell.toggleCircleMembers(b);
      await tester.pump();
      expect(aside(a), findsNothing);
      expect(aside(b), findsOneWidget);
      state.setTheme('light');
      await settle(tester);
      expect(aside(b), findsOneWidget);
      shell.goHome();
      await settle(tester);
      expect(find.byType(CircleMembersAside), findsNothing);
      expect(tester.takeException(), isNull);
    });

    // In the light look your profile's island holds the call; in the dark one (Graphite) it has a bar of its own.
    for (final theme in const ['light', 'dark']) {
    testWidgets('the sidebar says the call while another place is open, as it is opened, left and moved, $theme', (tester) async {
      state.setTheme(theme);
      final c = _circle('7', 'Night Owls', 1, calls: ['Lounge', 'Den']);
      final shell = await window(tester, [c], each: 5);
      final general = c.channels[0], lounge = c.channels[1], den = c.channels[2];
      final v = Voice.instance;
      Future<void> join(VoiceChannel? to) async {
        final was = v.session?.channel;
        v.session = to == null ? null : (VoiceSession(channel: to, route: FakeRoute(FakeHub(), 'me-id'), media: FakeMedia(), name: 'Me')..members['a'] = const VoiceMember('a', name: 'Maya Chen'));
        if (was != null) v.putLook(was.room, const []);
        if (to != null) v.putLook(to.room, const ['a']);
        await settle(tester);
      }

      Future<void> look(VoiceChannel at) async {
        openCircleSpace(listOf(tester), at);
        await settle(tester);
      }

      // The call the sidebar names, and whether the pane has it.
      void check(String when, {required String? sidebar, required bool call}) {
        final words = find.descendant(of: find.byType(CallBanner), matching: find.byType(Text)).evaluate();
        expect((words.isEmpty ? null : (words.first.widget as Text).data, find.byType(SpaceSplit).evaluate().isNotEmpty), (sidebar, call), reason: when);
      }

      shell.openCircle(c, bare: true);
      await settle(tester);
      await look(general);
      await join(lounge);
      check('in the Lounge\'s call, looking at the general space', sidebar: 'Lounge', call: false);
      await look(lounge);
      check('the Lounge opened', sidebar: null, call: true);
      await look(den);
      check('the Den opened, still in the Lounge\'s call', sidebar: 'Lounge', call: false);
      await join(den);
      check('moved to the Den\'s call', sidebar: null, call: true);
      await join(lounge);
      check('moved back to the Lounge\'s, looking at the Den', sidebar: 'Lounge', call: false);
      await look(lounge);
      check('and the Lounge opened', sidebar: null, call: true);
      await join(null);
      check('left', sidebar: null, call: false);
      await join(den);
      check('in the Den\'s call, looking at the Lounge', sidebar: 'Den', call: false);
      shell.goHome();
      await settle(tester);
      check('at Home', sidebar: 'Den', call: false);
      await join(null);
      check('and left there', sidebar: null, call: false);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
    }
  });

  group('shell22: what the frame tells its pages', () {
    testWidgets('the chat being left, and the chat beside a thread', (tester) async {
      final busy = _circle('7', 'Night Owls', _spaces);
      final shell = await window(tester, [busy]);
      shell.openCircle(busy);
      await settle(tester);
      shell.closeCircleMembers();
      await settle(tester);
      final rows = find.descendant(of: find.byType(HangoutChat), matching: find.byWidgetPredicate((w) => '${w.runtimeType}' == '_Message')).evaluate().length;
      _perf('shell22', 'messages of the space on the screen', rows, 'rows');
      expect(rows, greaterThan(8));

      // A thread opened beside the chat, and put away again.
      final line = find.byType(ThreadLine);
      expect(tester.widget<ThreadLine>(line).open, isFalse);
      final thread = await _opening(tester, () => tester.widget<ThreadLine>(line).onOpen());
      expect(shell.asideOpen, isNotNull);
      expect(tester.widget<ThreadLine>(line).open, isTrue, reason: 'the open thread\'s line is held down');
      void say(String what, _Count c) {
        _perf('shell22', 'messages drawn again in the chat, $what', c.inChat['_Message'] ?? 0, 'row builds');
        _perf('shell22', 'times its box to write in was built again, $what', c.inChat['SpaceComposer'] ?? 0, 'widget builds');
        _perf('shell22', 'times the chat itself was built again, $what', c.inChat['HangoutChat'] ?? 0, 'widget builds');
        _perf('shell22', 'lines of the chat laid out again for its new width, $what', c.inChat['FlatLine'] ?? 0, 'row builds');
        _perf('shell22', 'widgets built in the chat in all, $what', c.chat, 'widget builds');
      }

      say('a thread opened beside it', thread);
      final closed = await _opening(tester, () => shell.closeAside());
      expect(tester.widget<ThreadLine>(line).open, isFalse);
      say('the thread put away', closed);

      // A conversation of texts opened over it: the space is still in the pane until that has come.
      final left = await _opening(tester, () => shell.openThread(1, _maya));
      say('a conversation opened in its place', left);
      expect(find.byType(HangoutChat), findsNothing);
      // Beside its thread, only the message the thread hangs from, for its line held down; every line is still laid out
      // for the width that is left.
      for (final c in [thread, closed]) {
        expect((c.inChat['_Message'], c.inChat['SpaceComposer'], c.inChat['HangoutChat']), (1, null, null), reason: '${c.inChat}');
        expect(c.inChat['FlatLine'], greaterThanOrEqualTo(rows), reason: '${c.inChat}');
      }
      // On its way out, none of it.
      expect((left.inChat['_Message'], left.inChat['SpaceComposer'], left.inChat['HangoutChat']), (null, null, null), reason: '${left.inChat}');
      expect(tester.takeException(), isNull);
    });

    testWidgets('the line held down is the open thread\'s and no other, as threads and the members take each other\'s place', (tester) async {
      final c = _circle('7', 'Night Owls', 2);
      final shell = await window(tester, [c], each: 12);
      final room = Voice.instance.heldHangout(c.channels.first)!;
      final root = room.messages[10];
      await room.says(HangoutMessage(id: 'other-answer', from: root.from, name: root.name, text: 'Another answer', at: DateTime.now().millisecondsSinceEpoch, thread: root.id));
      shell.openCircle(c);
      await settle(tester);
      // What the chat listens to is what the frame says to whoever asks.
      void same() => expect(shell.asideShown.value, AppShell.asideOf(listOf(tester)));
      Finder line(String words) => find.byWidgetPredicate((w) => w is ThreadLine && w.words == words);
      List<String> held() => [for (final e in find.byType(ThreadLine).evaluate()) if ((e.widget as ThreadLine).open) (e.widget as ThreadLine).words];
      Future<void> open(String words) async {
        tester.widget<ThreadLine>(line(words)).onOpen();
        await tester.pump();
        expect(held(), [words], reason: 'from the first frame');
        await settle(tester);
        expect(held(), [words]);
        same();
      }

      const first = 'An answer in Night Owls 0', second = 'Another answer';
      expect(line(first), findsOneWidget);
      expect(line(second), findsOneWidget);
      expect(held(), isEmpty);
      await open(first);
      await open(second);
      // The members stand where the thread did, and a thread where they did.
      shell.toggleCircleMembers(c);
      await tester.pump();
      expect(find.byType(CircleMembersAside), findsOneWidget);
      expect(held(), isEmpty);
      same();
      await open(first);
      expect(find.byType(CircleMembersAside), findsNothing);
      shell.closeAside();
      await tester.pump();
      expect(held(), isEmpty);
      same();
      await open(second);
      // Another space of the circle: the thread goes with the one it was opened in.
      openCircleSpace(listOf(tester), c.channels[1]);
      await tester.pump();
      expect(held(), isEmpty);
      same();
      await settle(tester);
      expect(line('An answer in Night Owls 1'), findsOneWidget);
      expect(held(), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the row marked in the list, and the way to put the list away in a space\'s header, follow what the pane shows', (tester) async {
      state.setTheme('dark');
      final c = _circle('7', 'Night Owls', 2);
      final shell = await window(tester, [c], each: 5);
      List<int> marked() => [for (final e in find.byType(ConversationRow).evaluate()) if ((e.widget as ConversationRow).selected) (e.widget as ConversationRow).conversation.id];
      expect(find.byType(ConversationRow), findsWidgets);
      expect(marked(), isEmpty);
      shell.openThread(1, _maya);
      await tester.pump();
      expect(marked(), [1]);
      await settle(tester);
      shell.openThread(2, _sam);
      await tester.pump();
      expect(marked(), [2]);
      await settle(tester);
      expect(marked(), [2]);
      shell.show(const SizedBox.expand(), showing: 'probe');
      await tester.pump();
      expect(marked(), isEmpty);
      await settle(tester);

      final toggle = find.descendant(of: find.byType(HangoutScreen), matching: find.byWidgetPredicate((w) => w is IconTap && w.label == 'Toggle sidebar'));
      shell.openCircle(c);
      await settle(tester);
      expect(toggle, findsOneWidget);
      // A page over the whole window in its place: from its first frame there is no list to put away, though the space is
      // still on its way out.
      shell.go('plugins');
      await tester.pump();
      expect(find.byType(HangoutScreen), findsOneWidget);
      expect(toggle, findsNothing);
      await settle(tester);
      shell.goHome();
      await settle(tester);
      shell.openCircle(c);
      await settle(tester);
      expect(toggle, findsOneWidget);
      for (final (size, n) in const [(Size(620, 900), 0), (Size(1400, 900), 1)]) {
        tester.view.physicalSize = size * 2.0;
        await tester.pump();
        expect(toggle, findsNWidgets(n), reason: '$size');
        await settle(tester);
      }
      expect(tester.takeException(), isNull);
    });

    /// Over the list, one asker for each lookup: who of them is told as something changes.
    Future<Future<Map<String, int>> Function(void Function())> askers(WidgetTester tester) async {
      _asked.clear();
      Navigator.of(tester.element(find.byType(ConversationsScreen))).push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const _Askers()));
      await settle(tester);
      return (change) async {
        final was = {..._asked};
        change();
        await settle(tester);
        // Whoever was not told has nothing to be told.
        for (final MapEntry(key: k, value: ask) in _allAsks.entries) {
          expect(_answers[k], ask(tester.element(find.byKey(ValueKey('ask-$k'), skipOffstage: false))), reason: k);
        }
        return {for (final k in _allAsks.keys) if (_asked[k] != was[k]) k: _asked[k]! - was[k]!};
      };
    }

    testWidgets('the room a list leaves for your profile, told as the list is put away and brought back', (tester) async {
      state.setTheme('light');
      final shell = await window(tester, const []);
      final told = await askers(tester);
      await told(() => shell.openThread(1, _maya));
      final over = _answers['pillRoom'];
      for (final room in [lessThan(over as num), over]) {
        expect((await told(() => expect(shell.toggleSide(), isTrue))).keys, unorderedEquals(['pillRoom']));
        expect(_answers['pillRoom'], room);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('each lookup, and what it is told of', (tester) async {
      final shell = await window(tester, const []);
      final told = await askers(tester);
      final thread = await told(() => shell.openThread(1, _maya));
      _perf('shell22', 'of ${_asks.length} askers, built again as a conversation of texts opened', thread.keys.where(_asks.containsKey).length, 'askers');
      final other = await told(() => shell.openThread(2, _sam));
      _perf('shell22', 'of ${_asks.length} askers, built again from one conversation to another', other.keys.where(_asks.containsKey).length, 'askers');
      final page = await told(() => shell.show(const SizedBox.expand(), showing: 'probe'));
      _perf('shell22', 'of ${_asks.length} askers, built again as a page with a name took its place', page.keys.where(_asks.containsKey).length, 'askers');
      final aside = await told(() => shell.openAside(ShellAside(id: 'probe', builder: (_, _) => const SizedBox.expand())));
      _perf('shell22', 'of ${_asks.length} askers, built again as something opened in the aside', aside.keys.where(_asks.containsKey).length, 'askers');
      final away = await told(() => expect(shell.toggleSide(), isTrue));
      _perf('shell22', 'of ${_asks.length} askers, built again as the list was put away', away.keys.where(_asks.containsKey).length, 'askers');
      await told(() => expect(shell.toggleSide(), isTrue));
      final narrow = await told(() => tester.view.physicalSize = const Size(412, 892) * 2.0);
      _perf('shell22', 'of ${_asks.length} askers, built again as the window became a phone\'s', narrow.keys.where(_asks.containsKey).length, 'askers');
      final dock = await told(() => state.set(NavStyle.pref, NavStyle.dock.name));
      _perf('shell22', 'of ${_asks.length} askers, built again as the rail gave way to the dock', dock.keys.where(_asks.containsKey).length, 'askers');
      // Whoever asked for what changed is told, and nobody else.
      expect(thread.keys, unorderedEquals(['thread', 'showing', 'filesSidebar', 'toggle']), reason: 'a page where there was none');
      expect(other.keys, unorderedEquals(['thread']));
      expect(page.keys, unorderedEquals(['thread', 'showing', 'filesSidebar']));
      expect(aside.keys, unorderedEquals(['aside']));
      expect(away, isEmpty, reason: 'this look has no profile over the list\'s foot');
      expect(narrow.keys, unorderedEquals(['wide', 'toggle', 'pillRoom']), reason: 'the pill\'s room by the theme, made for the window\'s size');
      expect(dock.keys, containsAll(['rail', 'pillRoom']));
      expect(dock.keys, isNot(contains('thread')));
      expect(tester.takeException(), isNull);
    });
  });

  group('shell23: a call while its banner is out of sight', () {
    for (final theme in const ['light', 'dark']) {
    testWidgets('with the list put away, and under a page over the whole window, $theme', (tester) async {
      state.setTheme(theme);
      final c = _circle('7', 'Night Owls', 2, calls: ['Lounge']);
      final shell = await window(tester, [c], each: 5);
      final lounge = c.channels.last;
      final media = FakeMedia();
      final s = VoiceSession(channel: lounge, route: FakeRoute(FakeHub(), 'me-id'), media: media, name: 'Me');
      for (final (i, name) in const ['Maya', 'Sam', 'Riley', 'Jo', 'Ana'].indexed) {
        s.members['p$i'] = VoiceMember('p$i', name: name);
      }
      s.since = DateTime.now().subtract(const Duration(minutes: 12));
      Voice.instance.session = s;
      Voice.instance.putLook(lounge.room, [...s.members.keys]);
      shell.openCircle(c, bare: true);
      await settle(tester);
      openCircleSpace(listOf(tester), c.channels.first);
      await settle(tester);

      /// Five seconds of sixteen milliseconds each, [talking] or not: how many frames were drawn, all of them asked for
      /// by something, and what they built. A voice is a little louder and a little quieter all the time, as a real one is.
      Future<({int frames, _Count built})> five({required bool talking}) async {
        media.levels.value = const {};
        await tester.pump(const Duration(seconds: 2));
        await settle(tester);
        final before = _drawn;
        final built = await _count(() async {
          for (var i = 0; i < 313; i++) {
            if (talking && i % 9 == 0) media.levels.value = {'p1': i % 18 == 0 ? 0.3 : 0.5};
            await tester.pump(const Duration(milliseconds: 16));
          }
        });
        return (frames: _drawn - before, built: built);
      }

      final unseen = <String, ({int frames, _Count built})>{};
      Future<void> say(String where, {required bool seen}) async {
        for (final talking in [true, false]) {
          final n = await five(talking: talking);
          final when = '$where, ${talking ? 'one person talking' : 'nobody talking'}, 5 s, $theme look';
          if (!seen) unseen[when] = n;
          _perf('shell23', 'frames of the whole window asked for, $when', n.frames, 'frames');
          _perf('shell23', 'widgets built, $when', n.built.all, 'widget builds');
          _perf('shell23', 'of those, the call\'s banner\'s, $when', n.built.banner, 'widget builds');
        }
        expect(find.byType(CallBanner), seen ? findsOneWidget : findsNothing, reason: where);
        expect(find.byType(CallBanner, skipOffstage: false), seen ? findsOneWidget : findsNothing, reason: '$where: nor made out of sight');
      }

      await say('the list shown', seen: true);
      expect(shell.toggleSide(), isTrue);
      await settle(tester);
      await say('the list put away', seen: false);
      // The list back while someone talks: the banner is as the call is, in its first frame.
      media.levels.value = {'p1': 0.5};
      await tester.pump(const Duration(milliseconds: 300));
      expect(shell.toggleSide(), isTrue);
      await tester.pump();
      final banner = find.byType(CallBanner);
      expect(banner, findsOneWidget);
      expect(find.descendant(of: banner, matching: find.text('Lounge')), findsOneWidget);
      final line = tester.widget<Text>(find.descendant(of: banner, matching: find.textContaining('Sam talking'))).data!;
      final [m, sec] = [for (final x in line.split(' · ').first.split(':')) int.parse(x)];
      expect(m * 60 + sec, closeTo(DateTime.now().difference(s.since!).inSeconds, 2), reason: 'its clock right at once: $line');
      // The island says who is talking and has no faces.
      if (theme == 'dark') expect(find.descendant(of: banner, matching: find.byKey(const ValueKey('call-banner-face-p1'))), findsOneWidget, reason: 'who is talking, at once');
      for (final place in ['plugins', 'wallet']) {
        shell.go(place);
        await settle(tester);
        await settle(tester);
        expect(find.byType(CallBanner, skipOffstage: false), findsNothing, reason: '$place: nor made out of sight');
        // Counted in the second look alone: opened for the first time, these pages go on drawing for a while, longer in one
        // run than in another.
        if (theme == 'dark') await say('$place over the window', seen: false);
        shell.goHome();
        await settle(tester);
        expect(find.byType(CallBanner), findsOneWidget, reason: 'back from $place');
      }
      // Out of sight nothing of it is drawn, and it asks for no frames. In a list put away the card of the space the call
      // is in still goes by who is heard, a few times a second at most.
      expect([for (final n in unseen.values) n.built.banner], everyElement(0), reason: '$unseen');
      expect([for (final e in unseen.entries) if (e.key.startsWith('the list put away')) e.value.frames], everyElement(lessThan(50)), reason: '$unseen');
      expect(tester.takeException(), isNull);
      Voice.instance.session = null;
      Voice.instance.putLook(lounge.room, const []);
      await tester.pumpWidget(const SizedBox());
      // The wallet rests a while after its page has gone.
      await tester.pump(const Duration(seconds: 46));
    });
    }
  });
}
