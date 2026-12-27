import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/sms.dart' show Sms;
import 'package:ghost_messaging/ui/chat/chat_rows.dart' show SendBubble;
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/common/common.dart' show MenuTarget;
import 'package:ghost_messaging/ui/chat/composer_box.dart' show composerFootPadding;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/inbox/inbox_thread.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxComposer;
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart' show SpaceCall;
import 'package:ghost_messaging/ui/space_designs/telegram.dart';
import 'package:ghost_messaging/ui/spaces/space_thread.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart' show SpaceHarness;
import '../../support/space_store.dart';

/// What a phone's keyboard costs while it comes up and goes, and what the command palette costs while it is used and
/// while it is only open (performance audit 6, batch "keyboard"): the conversation drawn again at every frame the
/// keyboard moves (keyboard1), every row of the palette drawn again for one the mouse or an arrow key crosses, and for
/// every frame of the keyboard (keyboard2), and a frame at every refresh for the palette's caret (keyboard3). Each number
/// is printed as `PERF|<finding>|<what>|<number>|<unit>`.
///
///   flutter test --no-pub test/ui/chat/perf_audit6_keyboard_test.dart

void _perf(String finding, String what, Object number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// A phone held upright: its size, what its screen keeps clear at its head and its foot, and how tall its keyboard is.
const _phone = Size(390, 844);
const _head = 47.0, _foot = 34.0, _keys = 340.0;

/// The frames the keyboard takes to come up, a third of a second at sixty a second, and as many to go.
const _frames = 20;

/// The keyboard standing [up] points high, as the engine tells of it: what the screen keeps clear at its foot is what
/// of that the keyboard does not cover.
void _stand(WidgetTester tester, double up) {
  final r = tester.view.devicePixelRatio;
  tester.view.viewInsets = FakeViewPadding(bottom: up * r);
  tester.view.padding = FakeViewPadding(top: _head * r, bottom: math.max(0, _foot - up) * r);
}

/// The keyboard comes up and goes again, a frame at a time; [at] is told how high it stands once each is drawn.
Future<void> _slide(WidgetTester tester, void Function(double up) at) async {
  for (final step in [for (var i = 1; i <= _frames; i++) i, for (var i = _frames - 1; i >= 0; i--) i]) {
    final up = _keys * step / _frames;
    _stand(tester, up);
    await tester.pump(const Duration(milliseconds: 16));
    at(up);
  }
}

/// [page] on that phone, its keyboard down.
Future<void> _draw(WidgetTester tester, TokenSheet sheet, Widget page) async {
  tester.view.devicePixelRatio = 2;
  _stand(tester, 0);
  await pumpScreen(tester, sheet, page, AppState(), size: _phone);
  await settle(tester);
}

/// [during], each element that is built again in it handed to [told].
Future<void> _building(void Function(Element e) told, Future<void> Function() during) async {
  debugOnRebuildDirtyWidget = (e, _) => told(e);
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
}

/// The page taken away before the test ends, with what it had running.
Future<void> _away(WidgetTester tester) async {
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

// --- keyboard1: conversations

/// [n] messages by twelve people, a minute apart, the newest `<by><n - 1>`.
List<HangoutMessage> _said(int n, {String by = 'm', String? thread}) {
  final day = DateTime(2026, 11, 16, 9).millisecondsSinceEpoch;
  return [
    for (var i = 0; i < n; i++)
      HangoutMessage(id: '$by$i', from: 'writer${i % 12}', name: 'Writer ${i % 12}', text: 'Message number $i', at: day + i * 60000, thread: thread),
  ];
}

Future<HangoutRoom> _room(SpaceHarness h, List<HangoutMessage> said) async {
  final room = h.room();
  await room.holds(said);
  addTearDown(room.close);
  return room;
}

/// Another network with one chat, and in it a message with a thread under it.
class _Net extends InboxNetwork {
  static final _day = DateTime(2026, 12, 1, 9);
  final said = [
    InboxMessage(id: 'root', text: 'Standup notes are up', date: _day, mine: false, sender: 'Maya Chen', senderId: 'U0'),
    for (var i = 0; i < 30; i++)
      InboxMessage(id: 'r$i', text: 'Reply number $i', date: _day.add(Duration(minutes: i + 1)), mine: false, sender: 'Writer ${i % 5}', senderId: 'U${i % 5}', thread: 'root', replyTo: 'root'),
  ];
  @override
  String get id => 'slack';
  @override
  String get name => 'Slack';
  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => '@matt';
  @override
  List<InboxChat> get chats => [InboxChat(network: 'slack', id: 'c', title: '#general', date: _day, group: true)];
  @override
  List<InboxMessage> messagesOf(String chatId) => said;
  @override
  bool get hasThreads => true;
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
}

/// How often the whole of a conversation was drawn again, and how many of its rows, messages and composers.
typedef _Drawn = ({int whole, int rows, int messages, int composers});

/// What the keyboard coming up and going costs the conversation [view] draws, its messages drawn by [line] and written
/// in [composer]. At every one of its frames the composer stands where it is to: over the keyboard, or over what the
/// page keeps clear under it ([under]) with none; and the newest message ([newest]) as far over the composer as before.
Future<_Drawn> _typing(WidgetTester tester, String where, {required Type view, required Type composer, required String line, required String newest, double under = _foot}) async {
  final box = find.byType(composer), last = find.byKey(ValueKey(newest));
  final whole = tester.element(find.descendant(of: find.byType(view), matching: find.byType(ListenableBuilder)).first);
  final t = whole.tokens;
  final gap = tester.getRect(box).top - tester.getRect(last).bottom, tall = tester.getRect(last).height;
  var wholes = 0, rows = 0, messages = 0, composers = 0, all = 0;
  var places = 0.0;
  await _building((e) {
    all++;
    if (identical(e, whole)) wholes++;
    if (e.widget is SendBubble) rows++;
    final kind = e.widget.runtimeType;
    if (kind == composer) composers++;
    if ('$kind' == line) messages++;
  }, () => _slide(tester, (up) {
        final b = tester.getRect(box), m = tester.getRect(last);
        expect(b.bottom, closeTo(_phone.height - composerFootPadding(t, bottom: up > 0 ? up : under).bottom, .01), reason: 'the composer, with the keyboard $up high');
        expect(b.top - m.bottom, closeTo(gap, .01), reason: 'the newest message over the composer, with the keyboard $up high');
        expect(m.height, closeTo(tall, .01));
        places += b.top + b.bottom + m.top + m.bottom;
      }));
  _perf('keyboard1', 'times the whole of $where was drawn again while a keyboard came up and went in ${_frames * 2} frames', wholes, 'draws');
  if (line == '_Message') _perf('keyboard1', 'rows of messages made again in those frames, $where', rows, 'rows');
  _perf('keyboard1', 'messages drawn again in those frames, $where', messages, 'messages');
  _perf('keyboard1', 'times the box to write in was made again in those frames, $where', composers, 'times');
  _perf('keyboard1', 'widgets built in all in those frames, $where', all, 'widget builds');
  _perf('keyboard1', 'the edges of the composer and of the newest message in all those frames added up, $where (the same before and after)', places.toStringAsFixed(2), 'points');
  return (whole: wholes, rows: rows, messages: messages, composers: composers);
}

/// The keyboard moved the conversation and changed nothing of it: what was made is the few messages that the list let go
/// of at its far end as it got shorter, each once as it grew again.
void _onlyMoved(_Drawn n) {
  expect((n.whole, n.composers), (0, 0));
  expect(n.rows, lessThanOrEqualTo(10));
  expect(n.messages, lessThanOrEqualTo(10));
}

// --- keyboard2, keyboard3: the command palette

int _drawnFrames = 0;

Finder _inPalette(Finder what) => find.descendant(of: find.byKey(const ValueKey('quick-switcher')), matching: what);
Finder _row(String id) => find.byKey(ValueKey('command-hit-$id'));
final _card = find.byKey(const ValueKey('command-preview')), _detail = find.byKey(const ValueKey('command-detail'));

/// One of the palette's rows being drawn: what it brings its menu up with, round the row's own key.
bool _isRow(Element e) => switch (e.widget) { MenuTarget(child: MouseRegion(key: GlobalKey())) => true, _ => false };

bool _ofPalette(Element e) {
  var yes = false;
  e.visitAncestorElements((a) => !(yes = a.widget.key == const ValueKey('quick-switcher')));
  return yes;
}

/// The one row the cursor is on, by its id.
String _chosen(WidgetTester tester) {
  const mark = 'command-hit-';
  final lit = tester.widgetList<GlacierPressable>(_inPalette(find.byType(GlacierPressable))).where((w) => w.selected == true && '${(w.key as ValueKey?)?.value}'.startsWith(mark));
  return '${(lit.single.key! as ValueKey).value}'.substring(mark.length);
}

/// Everything written in [part], in order.
List<String> _words(WidgetTester tester, Finder part) =>
    [for (final w in tester.widgetList<Text>(find.descendant(of: part, matching: find.byType(Text)))) w.data ?? w.textSpan!.toPlainText()];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => WidgetsBinding.instance.addPersistentFrameCallback((_) => _drawnFrames++));

  group('keyboard1: a conversation while the keyboard comes up and goes', () {
    testWidgets('a space\'s chat, on its page', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = await _room(h, _said(300));
      Voice.instance.putHangout(room);
      addTearDown(Voice.instance.clearHangouts);
      await _draw(tester, h.sheet, HangoutScreen(channel: room.channel));
      _perf('keyboard1', 'rows of messages held of a space of 300', find.byType(SendBubble).evaluate().length, 'rows');
      final n = await _typing(tester, 'a space\'s chat', view: HangoutChat, composer: SpaceComposer, line: '_Message', newest: 'row-m299');
      _onlyMoved(n);
      await _away(tester);
    });

    testWidgets('a call\'s chat, over the call', (tester) async {
      final h = await SpaceHarness.load(tester);
      final made = h.call();
      addTearDown(made.room!.close);
      final room = await _room(h, _said(300));
      final call = SpaceCall(channel: room.channel, people: made.people, levels: made.levels, changes: made.changes, room: room, since: made.since, onMute: () {}, onLeave: () {}, onPerson: (_, _) {},
          chatBuilder: ({double bottom = 0}) => HangoutChat(room: room, bottom: bottom));
      await _draw(tester, h.sheet, TelegramCall(call: call));
      await tester.tap(find.bySemanticsLabel('Chat'));
      await settle(tester);
      _perf('keyboard1', 'rows of messages held of a call\'s chat of 300', find.byType(SendBubble).evaluate().length, 'rows');
      // The call's page keeps the screen's foot clear under the chat, and the chat keeps it clear again.
      final n = await _typing(tester, 'a call\'s chat', view: HangoutChat, composer: SpaceComposer, line: '_Message', newest: 'row-m299', under: _foot * 2);
      // The call's page stands by the screen's own foot, which goes in the keyboard's first two frames and comes back in
      // its last two: the chat is drawn again with it in those four.
      expect(n.whole, lessThanOrEqualTo(4));
      expect(n.composers, lessThanOrEqualTo(4));
      expect(n.messages, lessThan(80));
      await _away(tester);
    });

    testWidgets('a thread in a space', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = await _room(h, [..._said(1), ..._said(30, by: 'r', thread: 'm0')]);
      await _draw(tester, h.sheet, SpaceThreadScreen(room: room, root: room.messages.first));
      _perf('keyboard1', 'messages held of a space\'s thread of 30', find.byType(SpaceLine).evaluate().length, 'messages');
      final n = await _typing(tester, 'a space\'s thread', view: SpaceThreadView, composer: SpaceComposer, line: 'SpaceLine', newest: 'r29');
      _onlyMoved(n);
      await _away(tester);
    });

    testWidgets('a thread on another network', (tester) async {
      final h = await SpaceHarness.load(tester);
      final net = _Net();
      addTearDown(net.dispose);
      await _draw(tester, h.sheet, InboxThreadScreen(network: net, chatId: 'c', root: net.said.first, chat: '#general'));
      final n = await _typing(tester, 'another network\'s thread', view: InboxThreadView, composer: InboxComposer, line: 'InboxLine', newest: 'r29');
      _onlyMoved(n);
      await _away(tester);
    });

    testWidgets('what is written, said and kept clear while the keyboard is up is drawn as it was', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = await _room(h, _said(300));
      final bottom = ValueNotifier<double>(0);
      addTearDown(bottom.dispose);
      await _draw(tester, h.sheet, ValueListenableBuilder(valueListenable: bottom, builder: (_, b, _) => HangoutChat(room: room, bottom: b)));
      final t = tester.element(find.byType(HangoutChat)).tokens;
      final composer = find.byType(SpaceComposer), field = find.byType(EditableText);
      void stands(double over) => expect(tester.getRect(composer).bottom, closeTo(_phone.height - composerFootPadding(t, bottom: over).bottom, .01));
      double gap(String id) => tester.getRect(composer).top - tester.getRect(find.byKey(ValueKey('row-$id'))).bottom;
      stands(_foot);
      final before = gap('m299');

      // Half a thought, written before the keyboard goes and comes: kept, and the field still has the keys.
      final box = tester.state(composer);
      await tester.enterText(field, 'Half a thought');
      await tester.pump();
      await _slide(tester, (_) {});
      expect(tester.state(composer), same(box));
      expect(tester.widget<EditableText>(field).controller.text, 'Half a thought');
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);

      // Said while it is up: drawn over the composer, as far as the one before it was.
      _stand(tester, _keys);
      await tester.pump();
      stands(_keys);
      room.send('Hello');
      await settle(tester);
      expect(room.messages.last.text, 'Hello');
      expect(gap(room.messages.last.id), closeTo(before, .01));
      expect(find.descendant(of: find.byKey(ValueKey('row-${room.messages.last.id}')), matching: find.textContaining('Hello', findRichText: true)), findsWidgets);

      // What the page keeps clear under it grows: nothing of that while the keyboard is up, and all of it once it goes.
      bottom.value = 60;
      await tester.pump();
      stands(_keys);
      _stand(tester, 0);
      await tester.pump();
      stands(60 + _foot);
      bottom.value = 0;
      await tester.pump();
      stands(_foot);
      await _away(tester);
    });
  });

  group('the command palette', () {
    late PluginRegistry shipped;
    late ListPhone phone;
    late AppState state;
    late SpaceHarness h;
    setUp(() {
      shipped = PluginRegistry.instance;
      PluginRegistry.instance = PluginRegistry(const []);
      Inbox.instance = Inbox.of(const []);
    });
    tearDown(() {
      PluginRegistry.instance = shipped;
      Inbox.instance = null;
    });

    Future<void> window(WidgetTester tester, {required Size size, required String platform}) =>
        pumpScreen(tester, h.sheet, const AppShell(), state, size: size, platform: platform, theme: 'dark');

    /// The app in its own dark look with forty conversations, the palette open over it.
    Future<AppShellState> open(WidgetTester tester, {Size size = const Size(1230, 780), String platform = 'desktop'}) async {
      h = await SpaceHarness.load(tester);
      phone = ListPhone([for (var i = 1; i <= 40; i++) ListPhone.conversation(i, '+155501${i + 100}', 'See you at $i', name: 'Anna $i', minutes: i)])..install();
      state = AppState()
        ..setTheme('dark')
        ..set(NavStyle.pref, NavStyle.rail.name);
      await window(tester, size: size, platform: platform);
      await settle(tester);
      final shell = AppShellState.live!..quickSwitch();
      await settle(tester);
      expect(_card, findsOneWidget);
      return shell;
    }

    Future<void> type(WidgetTester tester, String words) async {
      await tester.enterText(_inPalette(find.byType(EditableText)), words);
      await settle(tester);
    }

    List<String> ids() => [for (final r in CommandPalette.live!.rows) r.id];

    testWidgets('keyboard2: a mouse over ten of its rows, and ten arrow keys', (tester) async {
      final shell = await open(tester);
      await type(tester, 'a');
      final rows = ids();
      expect(rows.take(40), [for (var i = 1; i <= 40; i++) 'c:$i'], reason: 'the newest first');
      _perf('keyboard2', 'rows the palette lists for one letter typed, with 40 conversations', rows.length, 'rows');
      expect(_chosen(tester), rows.first);
      final card = tester.getRect(_card);
      final others = _words(tester, _row(rows[7]));

      var drawn = 0, all = 0;
      void count(Element e) {
        if (_isRow(e)) drawn++;
        if (_ofPalette(e)) all++;
      }

      void on(int i) {
        expect(_chosen(tester), rows[i]);
        expect(_words(tester, _detail), contains('Anna ${i + 1}'), reason: 'the pane beside the list shows the row chosen');
        expect(tester.getRect(_card), card);
      }

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await tester.pump();
      const over = [1, 2, 3, 4, 5, 4, 3, 2, 1, 2];
      await _building(count, () async {
        for (final i in over) {
          await mouse.moveTo(tester.getCenter(_row(rows[i])));
          await tester.pump();
          on(i);
        }
      });
      _perf('keyboard2', 'rows of the palette drawn again while a mouse crossed ten of them', drawn, 'rows');
      _perf('keyboard2', 'widgets of the palette built in all while a mouse crossed ten of its rows', all, 'widget builds');
      expect(drawn, lessThanOrEqualTo(2 * over.length), reason: 'the row it comes to, and the one it leaves');

      await mouse.moveTo(Offset.zero);
      await tester.pump();
      drawn = all = 0;
      await _building(count, () async {
        for (var i = 1; i <= 10; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
          on(2 + i);
        }
      });
      _perf('keyboard2', 'rows of the palette drawn again for ten arrow keys', drawn, 'rows');
      _perf('keyboard2', 'widgets of the palette built in all for ten arrow keys', all, 'widget builds');
      expect(drawn, lessThanOrEqualTo(2 * 10));

      // The twelfth stood under the list's foot: brought into view, whole. The rows passed say what they said.
      final list = tester.getRect(find.ancestor(of: _row(rows[12]), matching: find.byType(SingleChildScrollView)).first), at = tester.getRect(_row(rows[12]));
      expect(at.top, greaterThanOrEqualTo(list.top - .01));
      expect(at.bottom, lessThanOrEqualTo(list.bottom + .01));
      expect(_words(tester, _row(rows[7])), others);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect((shell.paletteOpen, shell.thread), (false, 13));
      await _away(tester);
    });

    testWidgets('keyboard2: a phone\'s keyboard under it, with nothing typed and with a letter', (tester) async {
      tester.view.devicePixelRatio = 2;
      _stand(tester, 0);
      final shell = await open(tester, size: _phone, platform: 'mobile');

      /// Where the card stands over a keyboard [up] high: as tall as there is room for, a little over the middle of it.
      Rect card(double up) {
        const top = _head + 12;
        final room = _phone.height - math.max(0, _foot - up) - 12 - up - top;
        final height = math.min(598.0, room);
        return Rect.fromLTWH(10, top + (room - height) * .38, _phone.width - 20, height);
      }

      for (final typed in ['', 'a']) {
        await type(tester, typed);
        final what = typed.isEmpty ? 'nothing typed' : 'one letter typed';
        final rows = ids(), first = _chosen(tester);
        final said = _words(tester, _detail);
        _perf('keyboard2', 'rows the palette lists on a phone, $what', rows.length, 'rows');
        var drawn = 0, all = 0, still = 0, seen = 0, stillAll = 0, seenAll = 0, whole = 0;
        var foot = _foot;
        await _building((e) {
          if (_isRow(e)) drawn++;
          if (_ofPalette(e)) all++;
        }, () => _slide(tester, (up) {
              // What the screen keeps clear at its foot goes in the keyboard's first two frames and comes back in its last
              // two: the whole app is laid out by that, and in those four the palette is drawn again with it.
              final now = math.max(0.0, _foot - up);
              if (now == foot) {
                still += drawn - seen;
                stillAll += all - seenAll;
              } else {
                whole = math.max(whole, all - seenAll);
              }
              (foot, seen, seenAll) = (now, drawn, all);
              final want = card(up), got = tester.getRect(_card);
              expect(got.topLeft, within(distance: .01, from: want.topLeft), reason: 'the card, with the keyboard $up high');
              expect(got.bottomRight, within(distance: .01, from: want.bottomRight), reason: 'the card, with the keyboard $up high');
              expect(_chosen(tester), first);
              // The pane under the list has room only in a card 440 high.
              if (want.height >= 440) expect(_words(tester, _detail), said);
              if (want.height < 440) expect(_detail, findsNothing);
            }));
        _perf('keyboard2', 'rows of the palette drawn again while a keyboard came up and went in ${_frames * 2} frames, $what', drawn, 'rows');
        _perf('keyboard2', 'of those rows, the ones in the 36 frames in which nothing but the keyboard moved, $what', still, 'rows');
        _perf('keyboard2', 'widgets of the palette built in all in those frames, $what', all, 'widget builds');
        _perf('keyboard2', 'of those widgets, the ones in the 36 frames in which nothing but the keyboard moved, $what', stillAll, 'widget builds');
        expect(still, 0, reason: 'the card is another height in each, with the same rows in it');
        expect(drawn, lessThanOrEqualTo(4 * rows.length));
        // The card is made again only as the pane under its list goes, and as it comes back.
        expect(stillAll, lessThan(3 * whole), reason: 'the whole palette is $whole widgets');
        final field = tester.widget<EditableText>(_inPalette(find.byType(EditableText)));
        expect((field.controller.text, field.focusNode.hasFocus), (typed, true));
        expect(ids(), rows);
      }

      // Under a keyboard so tall that the card has no room for all of it, each part goes and comes at its own height.
      bool there(String key) => find.byKey(ValueKey('command-$key')).evaluate().isNotEmpty;
      for (final up in [for (var h = _keys; h <= 660; h += 4) h, for (var h = 660.0; h >= 0; h -= 20) h]) {
        _stand(tester, up);
        await tester.pump();
        expect(tester.getRect(_card).height, closeTo(card(up).height, .01));
        final high = card(up).height - 2;
        expect((there('coverage'), there('filter-all'), there('more'), there('detail')), (high > 190, high > 216, high > 272, high >= 440), reason: 'a card with $high inside its border');
      }
      _stand(tester, _keys);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect((shell.paletteOpen, shell.thread), (false, 1));
      await _away(tester);
    });

    testWidgets('keyboard2: a row is drawn again for what is typed, for who writes, and for the app\'s font', (tester) async {
      final shell = await open(tester);

      /// The name on the row [id], in the pieces it is drawn in: before the letters looked for, them, and after.
      List<String> name(String id) =>
          [for (final s in (tester.widgetList<Text>(find.descendant(of: _row(id), matching: find.byType(Text))).firstWhere((w) => w.textSpan != null).textSpan! as TextSpan).children!) (s as TextSpan).text!];
      String? font(String id) => tester.widgetList<Text>(find.descendant(of: _row(id), matching: find.byType(Text))).firstWhere((w) => w.textSpan != null).style!.fontFamily;

      await type(tester, 'a');
      expect([name('c:1'), name('c:9')], [['', 'A', 'nna 1'], ['', 'A', 'nna 9']]);
      await type(tester, 'an');
      expect([name('c:1'), name('c:9')], [['', 'An', 'na 1'], ['', 'An', 'na 9']]);

      // Anna 9 writes: hers is the first row now, and the cursor stays on the row it was on.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(_chosen(tester), 'c:2');
      phone.conversations[8]
        ..['date'] = DateTime.now().add(const Duration(seconds: 1)).millisecondsSinceEpoch
        ..['snippet'] = 'Are you there?';
      Sms.instance.changes.add(9);
      await settle(tester);
      await settle(tester);
      expect(ids().take(3), ['c:9', 'c:1', 'c:2']);
      expect(tester.getRect(_row('c:9')).top, lessThan(tester.getRect(_row('c:1')).top));
      expect(_chosen(tester), 'c:2');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(_chosen(tester), 'c:9');
      expect(_words(tester, _detail), contains('Are you there?'));

      // Another face for the app's words: every row is in it, the one chosen and the ones not touched.
      final was = font('c:1');
      state.setFont('readable');
      await window(tester, size: const Size(1230, 780), platform: 'desktop');
      expect(font('c:1'), isNot(was));
      expect({for (final id in ['c:1', 'c:2', 'c:9', 'c:20']) font(id)}, hasLength(1));

      // And a press is the row's that is there now.
      await tester.tap(_row('c:9'));
      await settle(tester);
      expect((shell.paletteOpen, shell.thread), (false, 9));
      await _away(tester);
    });

    testWidgets('keyboard3: open and left alone', (tester) async {
      await open(tester);
      await tester.pump(const Duration(seconds: 1));
      _drawnFrames = 0;
      for (var i = 0; i < 625; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      _perf('keyboard3', 'frames drawn in ten seconds with the palette open and nothing touched', _drawnFrames, 'frames');
      final field = tester.widget<EditableText>(_inPalette(find.byType(EditableText)));
      expect(field.focusNode.hasFocus, isTrue);
      await type(tester, 'an');
      expect(field.controller.text, 'an');
      expect(ids().first, 'c:1');
      await _away(tester);
    });
  });
}
