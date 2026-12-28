import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/message_format.dart';
import 'package:ghost_messaging/chat/reactions.dart';
import 'package:ghost_messaging/friends/file_card.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/inbox/workspaces.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/souls/souls_send.dart' show SoulsCard;
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/skeleton.dart' show SkeletonCards;
import 'package:ghost_messaging/wallet/pay_card.dart' show walletPreview;

import '../../support/list_harness.dart';

/// The sixth performance audit's findings in the list of conversations (lib/ui/chat/conversations.dart), each measured by a
/// count: `PERF|<finding>|<what>|<number>|<unit>`.
///
/// convlist2: the list drew itself whole for every word from a network, typing and receipts among them.
/// convlist5: one build of the list walked the linked chats three times and counted Messages' unread chats twice.
/// convlist8: a row's preview line was parsed from its snippet at every build and every hover.

/// A network signed in, held in memory, that hands back a list made anew at each asking, as Signal's, WhatsApp's and
/// an account helper's do.
class _Net extends InboxNetwork {
  _Net(this.id, this.name, this.held);
  @override
  final String id;
  @override
  final String name;
  List<InboxChat> held;
  InboxState now = InboxState.ready;
  InboxStep asks = InboxStep.none;
  final read = <String>[];

  /// How many times its chats were asked for.
  int made = 0;

  @override
  InboxState get state => now;
  @override
  InboxStep get step => asks;
  @override
  String? get error => null;
  @override
  String? get account => '@matt';
  @override
  List<InboxChat> get chats {
    made++;
    return [...held];
  }

  @override
  List<InboxMessage> messagesOf(String chatId) => const [];
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async => read.add(chatId);
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}

  /// Says something changed, whether or not anything did.
  void tell() => notifyListeners();

  /// [id]'s chat becomes [to] of it, and the network says so.
  void change(String id, InboxChat Function(InboxChat) to) {
    held = [for (final c in held) c.id == id ? to(c) : c];
    notifyListeners();
  }
}

/// Slack with one workspace: its #general, which is the workspace's alone, and a direct message, which Messages has too
/// while the workspace is on the rail.
class _Slack extends _Net implements InboxWorkspaces {
  _Slack()
      : super('slack', 'Slack', [
          InboxChat(network: 'slack', id: 'general', title: '#general', date: _ago(1), snippet: 'to everyone', group: true),
          InboxChat(network: 'slack', id: 'ann', title: 'Ann Lee', date: _ago(2), snippet: 'to you'),
        ]);
  static const _acme = InboxWorkspace(network: 'slack', id: 'T1', name: 'Acme');
  bool hid = false;
  WorkspaceChatKind general = WorkspaceChatKind.channel;

  @override
  List<InboxWorkspace> get workspaces => const [_acme];
  @override
  InboxWorkspace? workspaceOf(String chatId) => _acme;
  @override
  WorkspaceChatKind? kindOf(String chatId) => chatId == 'general' ? general : WorkspaceChatKind.dm;
  @override
  bool synced(String workspace) => true;
  @override
  bool hidden(String workspace) => hid;
  @override
  List<String> typingIn(String chatId) => const [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _now = DateTime.now();
DateTime _ago(int minutes) => _now.subtract(Duration(minutes: minutes));

/// [c] with what [InboxChat.copyWith] leaves as it is.
InboxChat _with(InboxChat c, {bool? pinned, bool? muted, bool? stranger, bool? cold, String? flag}) => InboxChat(
      network: c.network,
      id: c.id,
      title: c.title,
      date: c.date,
      snippet: c.snippet,
      unread: c.unread,
      group: c.group,
      avatar: c.avatar,
      lastFromMe: c.lastFromMe,
      pinned: pinned ?? c.pinned,
      service: c.service,
      stranger: stranger ?? c.stranger,
      cold: cold ?? c.cold,
      flag: flag ?? c.flag,
      muted: muted ?? c.muted,
    );

List<InboxChat> _chats(String network, int n) => [
      for (var i = 0; i < n; i++) InboxChat(network: network, id: 'c$i', title: 'Person $i', date: _ago(10 + i), snippet: 'words of $i'),
    ];

/// How often the list, and its rows, were built while [during] ran.
Future<({int screen, int chatRows, int rows})> _built(WidgetTester tester, Future<void> Function() during) async {
  var screen = 0, chatRows = 0, rows = 0;
  debugOnRebuildDirtyWidget = (e, once) {
    final w = e.widget;
    if (w is ConversationsScreen) screen++;
    if (w is InboxChatRow) chatRows++;
    if (w is ConversationRow) rows++;
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return (screen: screen, chatRows: chatRows, rows: rows);
}

/// A frame, with what a network said just before it looked at first.
Future<void> _frame(WidgetTester tester) => tester.pump(const Duration(milliseconds: 16));

/// How often the list is built for [change], and the frame after it.
Future<int> _draws(WidgetTester tester, void Function() change) async => (await _built(tester, () async {
      change();
      await _frame(tester);
    }))
        .screen;

void _perf(String id, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$id|$what|$n|$unit');
}

/// A row's preview words as the row worked them out before convlist8: the proof's "before", and what the words must
/// still be.
String _oldPreview(String snippet) =>
    (reactionSnippet(snippet) ?? MessageFormat.plain(FileCard.preview(walletPreview(SoulsCard.preview(snippet))))).replaceAll('\n', ' ');

const _snippets = <String>[
  'See you at seven',
  'Loved “See you at seven”',
  'Laughed at an image',
  'Reacted 🎉 to “We won”',
  'Removed a heart from “See you at seven”',
  'Removed ❤️ from “See you at seven”',
  '❤️ to “See you at seven”',
  '👍 to an image',
  '📎 plans.pdf · 2 MB',
  'I sent you 5 MON',
  'My wallet address is 0x1234',
  'I sent you 3 souls',
  'Look at https://example.com/a?b=c now',
  'This is **bold** and _soft_ and `code`',
  'A ||secret|| word',
  '> quoted\nand an answer',
  'one\ntwo\nthree',
  '',
  '   ',
  'You: on my way',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState app;
  setUp(() {
    app = classicListState();
    ChatLinks.reset(app);
    MergedChats.reset();
    MergedChats.isFriend = (_) => false;
    // One moment for the whole run, so no midnight falls in it.
    AppCore.clock = () => _now;
    ListPhone([
      ListPhone.conversation(1, '+15550000001', 'New plans', name: 'Riley', minutes: 2),
      ListPhone.conversation(2, '+15550000002', 'Tea?', name: 'Jo', minutes: 3),
      ListPhone.conversation(3, '+15550000003', 'On my way', name: 'Sam', minutes: 4),
    ]).install();
    addTearDown(() {
      AppCore.clock = DateTime.now;
      Inbox.instance = null;
      ChatLinks.reset();
      MergedChats.reset();
    });
  });

  Future<void> open(WidgetTester tester, {bool shell = false}) async {
    await pumpScreen(tester, await loadSheet(tester), shell ? const AppShell() : const ConversationsScreen(), app, size: Size(shell ? 1250 : 540, 970));
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('an inbox row reuses its conversation until its chat changes', (tester) async {
    final chats = _chats('signal', 1);
    Inbox.instance = Inbox.of([_Net('signal', 'Signal', chats)..listStore = app]);
    final chat = ValueNotifier(chats.single);
    final selected = ValueNotifier(false);
    addTearDown(chat.dispose);
    addTearDown(selected.dispose);
    await pumpScreen(tester, await loadSheet(tester), Center(
      child: ListenableBuilder(
        listenable: Listenable.merge([chat, selected]),
        builder: (context, _) => InboxChatRow(chat: chat.value, selected: selected.value, onPress: () {}),
      ),
    ), app);
    ConversationRow row() => tester.widget(find.byType(ConversationRow));
    final first = row().conversation;
    selected.value = true;
    await tester.pump();
    expect(row().selected, isTrue);
    expect(row().conversation, same(first));
    chat.value = chat.value.copyWith(title: 'Renamed', snippet: 'Hello', unread: 4);
    await tester.pump();
    final changed = row().conversation;
    expect(changed.title, 'Renamed');
    expect(changed.snippet, 'Hello');
    expect(changed.unread, isTrue);
    await close(tester);
  });

  group('convlist2: a network that says something changed', () {
    testWidgets('nothing the list draws changed: how often the list and its rows are built', (tester) async {
      final net = _Net('signal', 'Signal', _chats('signal', 30))..listStore = app;
      Inbox.instance = Inbox.of([net]);
      await open(tester);
      expect(find.text('Person 0'), findsOneWidget);
      final shown = tester.widgetList(find.byType(InboxChatRow)).length;
      expect(shown, greaterThan(5));

      final told = await _built(tester, () async {
        for (var i = 0; i < 20; i++) {
          net.tell();
          await _frame(tester);
        }
      });
      // As a typing mark, a read receipt or a deleted message in one chat is said (InboxNetwork.notifyChat).
      final chat = await _built(tester, () async {
        for (var i = 0; i < 20; i++) {
          net.notifyChat('c0');
          await _frame(tester);
        }
      });
      _perf('convlist2', 'builds of the list for 40 notifications of a network (30 chats) that change nothing it draws', told.screen + chat.screen, 'builds');
      _perf('convlist2', 'rows of other networks\' chats built for those 40 notifications ($shown on the screen)', told.chatRows + chat.chatRows, 'row builds');
      _perf('convlist2', 'conversation rows built for those 40 notifications', told.rows + chat.rows, 'row builds');
      // It was 40 builds of the list, 400 of the chats' rows and 520 conversation rows.
      expect(told.screen + chat.screen, 0);
      expect(told.chatRows + chat.chatRows, 0);
      expect(told.rows + chat.rows, 0);
      // What is left of a run of news said in one breath: the chats made and compared once.
      final made = net.made;
      expect(await _draws(tester, () {
        for (var i = 0; i < 20; i++) {
          net.tell();
        }
      }), 0);
      expect(net.made - made, 1);
      expect(find.text('Person 0'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('each thing the list draws of a network is drawn when it changes', (tester) async {
      final net = _Net('signal', 'Signal', _chats('signal', 6))..listStore = app;
      Inbox.instance = Inbox.of([net]);
      await open(tester);
      InboxChat rowOf(String title) => tester.widget<InboxChatRow>(find.widgetWithText(InboxChatRow, title)).chat;
      ConversationRow drawn(String title) => tester.widget<ConversationRow>(find.widgetWithText(ConversationRow, title));
      List<String> order() => [for (final r in tester.widgetList<InboxChatRow>(find.byType(InboxChatRow))) r.chat.id];

      Future<int> after(void Function() change) => _draws(tester, change);

      // Its last words.
      expect(await after(() => net.change('c1', (c) => c.copyWith(snippet: 'a new line'))), 1);
      expect(find.text('a new line'), findsOneWidget);
      // Unread.
      expect(drawn('Person 2').conversation.unread, isFalse);
      expect(await after(() => net.change('c2', (c) => c.copyWith(unread: 1))), 1);
      expect(rowOf('Person 2').unread, 1);
      expect(drawn('Person 2').conversation.unread, isTrue);
      expect(await after(() => net.change('c2', (c) => c.copyWith(unread: 0))), 1);
      expect(drawn('Person 2').conversation.unread, isFalse);
      // Its name.
      expect(await after(() => net.change('c3', (c) => c.copyWith(title: 'Renamed'))), 1);
      expect(find.text('Renamed'), findsOneWidget);
      expect(find.text('Person 3'), findsNothing);
      // Its picture.
      expect(await after(() => net.change('c4', (c) => c.copyWith(avatar: '/nowhere/face.png'))), 1);
      expect(rowOf('Person 4').avatar, '/nowhere/face.png');
      // Its time, and so its place.
      expect(order().indexOf('c5'), greaterThan(order().indexOf('c0')));
      expect(await after(() => net.change('c5', (c) => c.copyWith(date: _now.add(const Duration(minutes: 1))))), 1);
      expect(order().indexOf('c5'), lessThan(order().indexOf('c0')));
      // Whose its last words are.
      expect(await after(() => net.change('c1', (c) => c.copyWith(lastFromMe: true))), 1);
      expect(find.text('You: a new line'), findsOneWidget);
      // Pinned on the network, and muted there.
      expect(await after(() => net.change('c4', (c) => _with(c, pinned: true))), 1);
      expect(order().first, 'c4');
      expect(drawn('Person 4').conversation.pinned || rowOf('Person 4').pinned, isTrue);
      expect(await after(() => net.change('c4', (c) => _with(c, muted: true))), 1);
      expect(rowOf('Person 4').muted, isTrue);
      // One more, and one fewer.
      expect(await after(() {
        net.held = [...net.held, InboxChat(network: 'signal', id: 'new', title: 'Newcomer', date: _now, snippet: 'hello')];
        net.tell();
      }), 1);
      expect(find.text('Newcomer'), findsOneWidget);
      expect(await after(() {
        net.held = [for (final c in net.held) if (c.id != 'new') c];
        net.tell();
      }), 1);
      expect(find.text('Newcomer'), findsNothing);
      // Pinned and archived in Uplink's own lists for it.
      expect(order().first, 'c4');
      await net.pin('c0', true);
      await _frame(tester);
      expect(order().take(2).toSet(), {'c4', 'c0'});
      await net.archive('c0', true);
      await _frame(tester);
      expect(find.text('Person 0'), findsNothing);
      expect(find.byKey(const ValueKey('archived-row-count')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const ValueKey('archived-row-count'))).data, ' (1)');
      await net.archive('c0', false);
      await _frame(tester);
      expect(find.text('Person 0'), findsOneWidget);
      // Signed out: its chats go.
      expect(await after(() {
        net.now = InboxState.signedOut;
        net.tell();
      }), 1);
      expect(find.byType(InboxChatRow), findsNothing);
      expect(find.text('Riley'), findsOneWidget);
      expect(await after(() {
        net.now = InboxState.ready;
        net.tell();
      }), 1);
      expect(find.text('Renamed'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('a network\'s own tab draws what changes in any of its chats, and nothing for the rest', (tester) async {
      final net = _Net('signal', 'Signal', _chats('signal', 6))..listStore = app;
      final other = _Net('matrix', 'Matrix', [InboxChat(network: 'matrix', id: 'm', title: 'Elsewhere', date: _ago(1), snippet: 'over here')])..listStore = app;
      Inbox.instance = Inbox.of([net, other]);
      await open(tester);
      ConversationsScreen.wantTab.value = inboxTab(net);
      await _frame(tester);
      await settle(tester);
      expect(find.text('Riley'), findsNothing, reason: 'the tab holds the network\'s chats alone');
      expect(find.text('Elsewhere'), findsNothing);
      expect(find.byType(InboxChatRow), findsNWidgets(6));
      // Archived here, it is still one of the network's own.
      await net.archive('c1', true);
      await _frame(tester);
      expect(find.text('Person 1'), findsOneWidget);
      final quiet = await _built(tester, () async {
        for (var i = 0; i < 10; i++) {
          net.tell();
          await _frame(tester);
          net.notifyChat('c0');
          await _frame(tester);
          other.tell();
          await _frame(tester);
        }
      });
      expect(quiet.screen, 0, reason: 'nothing the tab draws changed');
      // The archived one's words are among the tab's, and in no other list of the network's that Messages draws.
      net.change('c1', (c) => c.copyWith(snippet: 'said from the archive'));
      await _frame(tester);
      expect(find.text('said from the archive'), findsOneWidget);
      net.change('c2', (c) => c.copyWith(title: 'Renamed here', unread: 2));
      await _frame(tester);
      expect(find.text('Renamed here'), findsOneWidget);
      expect(tester.widget<InboxChatRow>(find.widgetWithText(InboxChatRow, 'Renamed here')).chat.unread, 2);
      net.held = [...net.held, InboxChat(network: 'signal', id: 'new', title: 'Newcomer', date: _now, snippet: 'hello')];
      net.tell();
      await _frame(tester);
      expect(find.text('Newcomer'), findsOneWidget);
      // Back in Messages, what the other network said meanwhile is there.
      other.change('m', (c) => c.copyWith(snippet: 'said meanwhile'));
      await _frame(tester);
      // A tab the list has not: it gives way to Messages.
      ConversationsScreen.wantTab.value = '';
      await _frame(tester);
      await settle(tester);
      expect(find.text('Riley'), findsOneWidget);
      expect(find.text('said meanwhile'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('the Archived page draws what changes in an archived chat', (tester) async {
      final net = _Net('signal', 'Signal', _chats('signal', 6))..listStore = app;
      Inbox.instance = Inbox.of([net]);
      await net.archive('c1', true);
      await net.archive('c4', true);
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(archived: true), app, size: const Size(540, 970));
      await settle(tester);
      expect(find.byType(InboxChatRow), findsNWidgets(2));
      final quiet = await _built(tester, () async {
        for (var i = 0; i < 10; i++) {
          net.tell();
          await _frame(tester);
        }
        // One that is not archived: nothing of this page's.
        net.change('c0', (c) => c.copyWith(snippet: 'in Messages'));
        await _frame(tester);
      });
      expect(quiet.screen, lessThanOrEqualTo(1), reason: 'Messages\' chats are part of what the list reads; the tellings that changed nothing drew nothing');
      net.change('c4', (c) => c.copyWith(snippet: 'from the archive', unread: 1));
      await _frame(tester);
      expect(find.text('from the archive'), findsOneWidget);
      await net.archive('c1', false);
      await _frame(tester);
      expect(find.text('Person 1'), findsNothing);
      expect(find.byType(InboxChatRow), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('a stranger\'s chat that turns into a scam leaves Messages for Spam, and comes back', (tester) async {
      const scam = 'I can help you invest in crypto with guaranteed profit, send USDT to my wallet';
      final net = _Net('telegram', 'Telegram', [
        InboxChat(network: 'telegram', id: 'x', title: 'Stranger', date: _ago(1), snippet: scam),
        InboxChat(network: 'telegram', id: 'y', title: 'Friend', date: _ago(2), snippet: 'see you at seven'),
      ])..listStore = app;
      Inbox.instance = Inbox.of([net]);
      await open(tester);
      expect(find.text('Stranger'), findsOneWidget);
      net.change('x', (c) => _with(c, stranger: true, cold: true));
      await _frame(tester);
      expect(find.text('Stranger'), findsNothing, reason: 'a stranger\'s scam is in Spam, which Messages hides');
      expect(find.text('Friend'), findsOneWidget);
      net.change('x', (c) => _with(c, stranger: false, cold: false));
      await _frame(tester);
      expect(find.text('Stranger'), findsOneWidget);
      // What the network itself says of an account.
      net.change('y', (c) => _with(c, flag: 'Telegram marks this account as a scam'));
      await _frame(tester);
      expect(find.text('Friend'), findsNothing);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('a chat the Human check holds is out of Messages and of its network\'s tab until it is let in', (tester) async {
      var held = const <String>{};
      final before = InboxNetwork.holding;
      InboxNetwork.holding = (_) => held;
      addTearDown(() => InboxNetwork.holding = before);
      final net = _Net('signal', 'Signal', _chats('signal', 4))..listStore = app;
      Inbox.instance = Inbox.of([net]);
      await open(tester);
      expect(find.text('Person 1'), findsOneWidget);
      held = {'c1'};
      expect(await _draws(tester, net.tell), 1);
      expect(find.text('Person 1'), findsNothing);
      expect(await _draws(tester, net.tell), 0);
      // Its own tab has every chat of its own but those.
      ConversationsScreen.wantTab.value = inboxTab(net);
      await _frame(tester);
      await settle(tester);
      expect(find.text('Riley'), findsNothing);
      expect(find.byType(InboxChatRow), findsNWidgets(3));
      expect(find.text('Person 1'), findsNothing);
      held = const {};
      expect(await _draws(tester, net.tell), 1);
      expect(find.text('Person 1'), findsOneWidget);
      expect(await _draws(tester, net.tell), 0);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('a network that starts says its chats are coming, until they are here', (tester) async {
      final net = _Net('signal', 'Signal', _chats('signal', 3))
        ..listStore = app
        ..now = InboxState.signingIn;
      Inbox.instance = Inbox.of([net]);
      await open(tester);
      final coming = find.byWidgetPredicate((w) => w is SkeletonCards && w.label == 'Loading chats…');
      expect(coming, findsOneWidget);
      expect(await _draws(tester, net.tell), 0);
      // It waits for the person: nothing is on its way.
      expect(await _draws(tester, () {
        net.asks = InboxStep.code;
        net.tell();
      }), 1);
      expect(coming, findsNothing);
      expect(await _draws(tester, () {
        net.asks = InboxStep.none;
        net.tell();
      }), 1);
      expect(coming, findsOneWidget);
      expect(await _draws(tester, () {
        net.now = InboxState.ready;
        net.tell();
      }), 1);
      expect(coming, findsNothing);
      expect(find.text('Person 0'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('a workspace\'s chats are in Messages as the workspace has them, though nothing of the chats changes', (tester) async {
      final slack = _Slack()..listStore = app;
      Inbox.instance = Inbox.of([slack]);
      await open(tester);
      expect(find.text('Ann Lee'), findsOneWidget);
      expect(find.text('#general'), findsNothing);
      expect(await _draws(tester, slack.tell), 0);
      // Hidden from the rail, its direct messages are the workspace's alone too.
      expect(await _draws(tester, () {
        slack.hid = true;
        slack.tell();
      }), 1);
      expect(find.text('Ann Lee'), findsNothing);
      expect(await _draws(tester, slack.tell), 0);
      expect(await _draws(tester, () {
        slack.hid = false;
        slack.tell();
      }), 1);
      expect(find.text('Ann Lee'), findsOneWidget);
      // What was listed before its kind was known is a group's, not a channel's.
      expect(await _draws(tester, () {
        slack.general = WorkspaceChatKind.group;
        slack.tell();
      }), 1);
      expect(find.text('#general'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('the first word of a network in a new day draws the list, whose rows say their times by the day', (tester) async {
      final net = _Net('signal', 'Signal', _chats('signal', 3))..listStore = app;
      Inbox.instance = Inbox.of([net]);
      await open(tester);
      expect(await _draws(tester, net.tell), 0);
      AppCore.clock = () => _now.add(const Duration(days: 2));
      expect(await _draws(tester, net.tell), 1);
      expect(await _draws(tester, net.tell), 0);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('a run of changes before one frame is looked at once, and the last of each is drawn', (tester) async {
      final net = _Net('signal', 'Signal', _chats('signal', 30))..listStore = app;
      Inbox.instance = Inbox.of([net]);
      await net.archive('c29', true);
      await open(tester);
      final made = net.made;
      final run = await _built(tester, () async {
        // Each heard by itself, as a helper's events are when it tells of all its chats.
        for (var i = 0; i < 50; i++) {
          net.change('c${i % 5}', (c) => c.copyWith(snippet: 'word $i'));
          await tester.idle();
        }
        await _frame(tester);
      });
      _perf('convlist2', 'chats of a network made for 50 changes of it before one frame, one chat archived', net.made - made, 'makings');
      expect(run.screen, 1);
      // The chats shown and the archived ones, for the look at the first change and for the frame: not for each change.
      expect(net.made - made, lessThanOrEqualTo(4));
      for (var i = 45; i < 50; i++) {
        expect(find.text('word $i'), findsOneWidget);
      }
      // Drawn, it looks again at each word.
      expect(await _draws(tester, net.tell), 0);
      expect(await _draws(tester, () => net.change('c0', (c) => c.copyWith(snippet: 'and one more'))), 1);
      expect(find.text('and one more'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('with the window hidden a network\'s words cost the list nothing, and it is drawn once on coming back', (tester) async {
      final net = _Net('signal', 'Signal', _chats('signal', 6))..listStore = app;
      Inbox.instance = Inbox.of([net]);
      await net.archive('c5', true);
      await open(tester);
      Future<void> go(List<AppLifecycleState> states) async {
        states.forEach(tester.binding.handleAppLifecycleStateChanged);
        await _frame(tester);
      }

      const away = [AppLifecycleState.inactive, AppLifecycleState.hidden], back = [AppLifecycleState.inactive, AppLifecycleState.resumed];
      addTearDown(() => back.forEach(tester.binding.handleAppLifecycleStateChanged));
      await go(away);
      final made = net.made;
      final hidden = await _built(tester, () async {
        for (var i = 0; i < 20; i++) {
          net.tell();
          await _frame(tester);
        }
        net.change('c1', (c) => c.copyWith(snippet: 'said while hidden', unread: 1));
        await _frame(tester);
      });
      _perf('convlist2', 'chats of a network made for 21 words of it with the window hidden, one chat archived', net.made - made, 'makings');
      // Nothing is drawn there, so nothing is looked at for it.
      expect(net.made - made, 0);
      expect(hidden.screen, 0);
      expect(find.text('said while hidden'), findsNothing);
      expect((await _built(tester, () => go(back))).screen, 1);
      expect(find.text('said while hidden'), findsOneWidget);
      // Shown, it is as it was: drawn for what it draws alone.
      expect(await _draws(tester, net.tell), 0);
      expect(await _draws(tester, () => net.change('c2', (c) => c.copyWith(snippet: 'said since'))), 1);
      expect(find.text('said since'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('the Messages ring counts a network\'s unread chat as it comes and goes', (tester) async {
      final net = _Net('signal', 'Signal', _chats('signal', 6))..listStore = app;
      Inbox.instance = Inbox.of([net]);
      await open(tester, shell: true);
      final shell = tester.state<AppShellState>(find.byType(AppShell));
      expect(shell.messagesUnread.value, 0);
      net.change('c2', (c) => c.copyWith(unread: 3));
      await _frame(tester);
      await _frame(tester);
      expect(shell.messagesUnread.value, 1);
      net.change('c4', (c) => c.copyWith(unread: 1));
      await _frame(tester);
      await _frame(tester);
      expect(shell.messagesUnread.value, 2);
      net.change('c2', (c) => c.copyWith(unread: 0));
      net.change('c4', (c) => c.copyWith(unread: 0));
      await _frame(tester);
      await _frame(tester);
      expect(shell.messagesUnread.value, 0);
      expect(tester.takeException(), isNull);
      await close(tester);
    });
  });

  group('convlist5: one build of the list', () {
    /// Two networks, 200 chats on one, and one person's chat on each linked as theirs.
    (_Net, _Net) linked() {
      final telegram = _Net('telegram', 'Telegram', [
        InboxChat(network: 'telegram', id: 't-kev', title: 'Kevin Ortiz', date: _ago(5), snippet: 'see you there', unread: 1),
        ..._chats('telegram', 199),
      ])..listStore = app;
      final discord = _Net('discord', 'Discord', [
        InboxChat(network: 'discord', id: 'd-kev', title: 'kevo', date: _ago(6), snippet: 'gg', unread: 2),
      ])..listStore = app;
      Inbox.instance = Inbox.of([telegram, discord]);
      ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      return (telegram, discord);
    }

    testWidgets('how often the linked chats are walked and Messages\' unread chats counted', (tester) async {
      linked();
      await open(tester);
      expect(find.text('Kevin Ortiz'), findsOneWidget);
      expect(find.text('kevo'), findsNothing, reason: 'the two are one row');
      final list = tester.element(find.byType(ConversationsScreen));
      const builds = 10;
      final walks = MergedChats.walks, unread = ConversationsScreen.live!.unreadShown;
      for (var i = 0; i < builds; i++) {
        list.markNeedsBuild();
        await _frame(tester);
      }
      _perf('convlist5', 'walks of every linked person\'s chats (MergedChats._people) for one build of Messages', (MergedChats.walks - walks) / builds, 'walks per build');
      expect(MergedChats.walks, walks);
      expect(ConversationsScreen.live!.unreadShown, unread);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('the unread number follows what is read, archived and unlinked', (tester) async {
      final (telegram, discord) = linked();
      await open(tester, shell: true);
      final shell = tester.state<AppShellState>(find.byType(AppShell));
      // The window's empty pane names unread chats too (its TL;DR cards): the list's own rows alone.
      Finder inList(String words) => find.descendant(of: find.byType(ConversationsScreen), matching: find.text(words));
      Future<void> frames() async {
        await _frame(tester);
        await _frame(tester);
      }

      // The linked pair is one unread row.
      expect(shell.messagesUnread.value, 1);
      expect(ConversationsScreen.live!.unreadShown, 1);
      telegram.change('c3', (c) => c.copyWith(unread: 4));
      await frames();
      expect(shell.messagesUnread.value, 2);
      expect(ConversationsScreen.live!.unreadShown, 2);
      // Archived here: out of Messages, and out of its count.
      await telegram.archive('c3', true);
      await frames();
      expect(inList('Person 3'), findsNothing);
      expect(shell.messagesUnread.value, 1);
      // Apart again: two rows, each unread.
      ChatLinks.instance.unlink('discord:d-kev');
      await frames();
      expect(inList('kevo'), findsOneWidget);
      expect(inList('Kevin Ortiz'), findsOneWidget);
      expect(shell.messagesUnread.value, 2);
      expect(ConversationsScreen.live!.unreadShown, 2);
      // And together again, one of them read.
      ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      discord.change('d-kev', (c) => c.copyWith(unread: 0));
      await frames();
      expect(inList('kevo'), findsNothing);
      expect(shell.messagesUnread.value, 1);
      telegram.change('t-kev', (c) => c.copyWith(unread: 0));
      await frames();
      expect(shell.messagesUnread.value, 0);
      // Asked outside a build (the command palette, a menu), the count is worked out then, never kept from the last
      // build: a linked chat that became unread with no word to the list is counted.
      discord.held = [for (final c in discord.held) c.copyWith(unread: 2)];
      discord.stamp++;
      expect(ConversationsScreen.live!.unreadShown, 1);
      telegram.held = [for (final c in telegram.held) c.id == 'c7' ? c.copyWith(unread: 1) : c];
      telegram.stamp++;
      expect(ConversationsScreen.live!.unreadShown, 2);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('the Archived page has one person\'s archived chats as one row, walked once a build', (tester) async {
      final (telegram, discord) = linked();
      await telegram.archive('t-kev', true);
      await discord.archive('d-kev', true);
      await telegram.archive('c9', true);
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(archived: true), app, size: const Size(540, 970));
      await settle(tester);
      expect(find.text('Kevin Ortiz'), findsOneWidget);
      expect(find.text('kevo'), findsNothing);
      expect(find.text('Person 9'), findsOneWidget);
      expect(find.byType(InboxChatRow), findsNWidgets(2));
      final list = tester.element(find.byType(ConversationsScreen));
      final walks = MergedChats.walks;
      for (var i = 0; i < 10; i++) {
        list.markNeedsBuild();
        await _frame(tester);
      }
      expect(MergedChats.walks, walks);
      // One of the pair back in Messages: the person is no longer the archive's.
      await discord.archive('d-kev', false);
      await _frame(tester);
      expect(find.text('Kevin Ortiz'), findsNothing);
      expect(find.byType(InboxChatRow), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('a build of Messages with 2,000 chats, timed (indicative)', (tester) async {
      final telegram = _Net('telegram', 'Telegram', [
        InboxChat(network: 'telegram', id: 't-kev', title: 'Kevin Ortiz', date: _ago(5), snippet: 'see you there', unread: 1),
        ..._chats('telegram', 1999),
      ])..listStore = app;
      final discord = _Net('discord', 'Discord', [InboxChat(network: 'discord', id: 'd-kev', title: 'kevo', date: _ago(6), snippet: 'gg', unread: 2)])..listStore = app;
      Inbox.instance = Inbox.of([telegram, discord]);
      ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      await open(tester);
      final list = tester.element(find.byType(ConversationsScreen));
      final times = <int>[];
      for (var i = 0; i < 50; i++) {
        list.markNeedsBuild();
        final watch = Stopwatch()..start();
        await _frame(tester);
        times.add(watch.elapsedMicroseconds);
      }
      times.sort();
      _perf('convlist5', 'one build and frame of Messages with 2,000 chats and one linked pair, median of 50 (noisy timing)', times[times.length ~/ 2], 'µs');
      await close(tester);
    });
  });

  group('convlist8: a row\'s preview words', () {
    test('how often a snippet is parsed for 1,000 askings over 20 snippets', () {
      // Snippets of this test's own, so what another test left kept is not counted on.
      final own = [for (final s in _snippets) 'own: $s'];
      final before = reactionParses;
      for (var i = 0; i < 1000; i++) {
        previewWords(own[i % own.length]);
      }
      _perf('convlist8', 'parses of a snippet as a reaction for 1,000 previews over 20 snippets', reactionParses - before, 'parses');
      expect(reactionParses - before, own.length, reason: 'it was 1,000: one for each asking');
    });

    test('one preview, timed as the row worked it out and as it is kept (indicative)', () {
      final own = [for (final s in _snippets) 'timed: $s'];
      int median(String Function(String) words) {
        final rounds = <int>[];
        for (var r = 0; r < 21; r++) {
          final watch = Stopwatch()..start();
          for (var i = 0; i < 20000; i++) {
            words(own[i % own.length]);
          }
          rounds.add(watch.elapsedMicroseconds * 1000 ~/ 20000);
        }
        rounds.sort();
        return rounds[rounds.length ~/ 2];
      }

      // Both in this one run, so the machine's load weighs on both alike.
      _perf('convlist8', 'one preview worked out from its snippet as the row did, median of 21 rounds of 20,000 (noisy timing)', median(_oldPreview), 'ns');
      _perf('convlist8', 'one preview from the words kept, median of 21 rounds of 20,000 (noisy timing)', median(previewWords), 'ns');
    });

    test('the words kept are the words the row worked out before', () {
      final table = [
        ..._snippets,
        'Loved an image',
        'Liked “ok”',
        'Disliked “no”',
        'Emphasized “now”',
        'Questioned “really”',
        'Reacted 😂 to an image',
        'Removed a like from “ok”',
        '❤️ to nothing quoted',
        'Reacted to nothing',
        '📎 plans.pdf · 2 MB\nGhost file: {"n":"plans.pdf"}',
        'I sent you 5 MON\nWallet payment: 0xabc',
        'My wallet address is 0x1234\nWallet address: 0x1234',
        'I sent you 3 souls\nSouls receipt: 0123456789abcdef0123456789abcdef',
        'I sent you 3 Stardust\nStardust receipt: 0123456789abcdef',
        '[the plan](https://example.com/plan) is here',
        '~~gone~~ *leaning* __under__',
        '```\ncode in a block\n```',
        '\n\nleading lines',
        'تمام، أراك في السابعة',
        'x' * 500,
        'y' * 501,
        '${'z ' * 1000}z',
        '❤️ to “${'long ' * 500}”',
      ];
      for (final s in table) {
        // Twice: worked out, then from what is kept.
        expect(previewWords(s), _oldPreview(s), reason: s.length > 60 ? '${s.substring(0, 60)}…' : s);
        expect(previewWords(s), _oldPreview(s));
      }
      expect(previewWords('Reacted 🎉 to “We won”'), 'Reacted 🎉 to “We won”');
      expect(previewWords('Loved “See you at seven”'), 'Reacted ❤️ to “See you at seven”');
      expect(previewWords('one\ntwo\nthree'), 'one two three');
      // A long one is not kept: asked twice, parsed twice.
      final long = 'q' * 501;
      final before = reactionParses;
      previewWords(long);
      previewWords(long);
      expect(reactionParses - before, 2);
    });

    test('no more than 512 snippets are kept, and one let go is worked out again', () {
      final first = 'kept: first';
      previewWords(first);
      var before = reactionParses;
      previewWords(first);
      expect(reactionParses - before, 0);
      // Enough others to fill it, whatever it held: it is emptied, and filled again.
      for (var i = 0; i < 1100; i++) {
        expect(previewWords('filler $i\nline'), 'filler $i line');
      }
      before = reactionParses;
      expect(previewWords(first), 'kept: first');
      previewWords(first);
      expect(reactionParses - before, 1);
    });

    testWidgets('how often a row\'s snippet is parsed as the pointer goes over it', (tester) async {
      final sheet = await loadSheet(tester);
      await pumpScreen(
        tester,
        sheet,
        ListView(children: [
          for (var i = 0; i < 20; i++)
            ConversationRow(
              key: ValueKey('row-$i'),
              conversation: Conversation(id: i + 1, date: _ago(i), people: [Person(address: '+1555000${100 + i}', name: 'Person $i')], snippet: _snippets[i], unread: false, error: false, archived: false),
              onPress: () {},
              onLongPress: () {},
            ),
        ]),
        app,
      );
      expect(find.text('Reacted 🎉 to “We won”'), findsOneWidget);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 960));
      addTearDown(mouse.removePointer);
      await tester.pump();
      final before = reactionParses;
      final on = tester.getCenter(find.byKey(const ValueKey('row-3')));
      for (var i = 0; i < 10; i++) {
        await mouse.moveTo(on);
        await tester.pump(const Duration(milliseconds: 16));
        await mouse.moveTo(const Offset(1, 960));
        await tester.pump(const Duration(milliseconds: 16));
      }
      _perf('convlist8', 'parses of a row\'s snippet for the pointer going over the row and off it 10 times', reactionParses - before, 'parses');
      expect(reactionParses - before, 0, reason: 'it was 20: one as the pointer came, one as it went');
      expect(find.text('Reacted 🎉 to “We won”'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
