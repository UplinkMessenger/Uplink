import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/topics/topics.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/sms.dart' show Conversation, Message;
import 'package:ghost_messaging/ui/chat/chat_rail.dart';
import 'package:ghost_messaging/ui/common/common.dart' show Avatar, IconTap, PaneRoot;
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:ghost_messaging/ui/inbox/inbox_thread.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/shell/split_handle.dart' show PaneWidth;
import 'package:ghost_messaging/ui/chat/thread_aside.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart' show SpaceHarness;

/// Threads of a chat on another network: a thread's replies are off the chat with a line
/// under the message it hangs from; the line opens the thread in the aside at the window's end in a wide window, in a
/// panel beside the chat where there is no shell, as a page on a phone; and what is written there goes into the thread
/// on the network itself.
class _Net extends InboxNetwork {
  _Net(this._messages, {this.threads = true, this.group = true, this.both = false});
  final List<InboxMessage> _messages;
  final bool threads;
  final bool group;

  /// A reply and a thread are two things here, as on Matrix.
  final bool both;
  @override
  bool get replyIsThread => !both;

  /// What was sent into which thread, what was reacted to, replied to with a quote, and deleted.
  final threaded = <(String, String)>[];
  final reacted = <(String, String, bool)>[];
  final quoted = <(String, String)>[];
  final deleted = <(String, bool)>[];

  /// The network refuses what is sent into a thread.
  bool refuse = false;
  int _n = 0;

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
  List<InboxChat> get chats => [
        InboxChat(network: 'slack', id: 'c', title: group ? '#general' : 'Maya Chen', date: _at(90), group: group),
        InboxChat(network: 'slack', id: 'd', title: '#random', date: _at(1), group: true),
      ];
  @override
  List<InboxMessage> messagesOf(String chatId) => chatId == 'c' ? List.of(_messages) : const [];
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  bool get canReact => true;
  @override
  Future<void> react(String chatId, String messageId, String emoji, {bool remove = false}) async => reacted.add((messageId, emoji, remove));
  @override
  bool get canReply => true;
  @override
  Future<void> reply(String chatId, String messageId, String text) async => quoted.add((messageId, text));
  @override
  bool get hasThreads => threads;
  @override
  Future<void> replyInThread(String chatId, String rootId, String text) async {
    if (refuse) throw StateError('restricted_action');
    threaded.add((rootId, text));
    said(InboxMessage(id: 'sent-${_n++}', text: text, date: _at(200 + _n), mine: true, senderId: 'U9', thread: rootId));
  }

  /// A message arrives.
  void said(InboxMessage m) {
    _messages.add(m);
    notifyListeners();
  }

  @override
  bool canDeleteForEveryone(String chatId, InboxMessage message) => message.mine;
  @override
  Future<void> deleteMessage(String chatId, String messageId, {bool forEveryone = false}) async {
    deleted.add((messageId, forEveryone));
    _messages.removeWhere((m) => m.id == messageId);
    notifyListeners();
  }

  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
}

class _DelayedChat extends _Net {
  _DelayedChat() : super(_channel());

  final gate = Completer<void>();
  String? watchingChat;
  final reads = <String>[];

  @override
  String account = '@matt';

  @override
  set watching(String? chatId) => watchingChat = chatId;

  @override
  Future<void> markRead(String chatId) async => reads.add(chatId);

  @override
  Future<void> load(String chatId, {bool older = false}) async {
    if (chatId == 'c') await gate.future;
  }
}

class _WorkspaceNet extends _Net {
  _WorkspaceNet(this.id) : super([]);

  @override
  final String id;
  final loads = <String>[];
  int reads = 0, opens = 0;
  bool muted = false;
  bool olderPage = false;
  int historyReads = 0;

  @override
  List<InboxMessage> messagesOf(String chatId) {
    if (chatId == 'c') historyReads++;
    return super.messagesOf(chatId);
  }

  @override
  List<InboxChat> get chats => [
    if (olderPage)
      for (var i = 0; i < 15; i++)
        InboxChat(network: id, id: 'other-$i', title: 'Other $i', date: _at(120 - i), group: true, muted: true),
    InboxChat(network: id, id: 'c', title: '#general', date: _at(90), group: true, muted: muted),
    InboxChat(network: id, id: 'quiet', title: '#muted', date: _at(32), group: true, muted: true),
  ];

  @override
  bool isBlocked(String chatId) => chatId == 'hidden';

  @override
  Future<void> load(String chatId, {bool older = false}) async {
    loads.add(chatId);
    if (_messages.isNotEmpty || chatId != 'c') return;
    for (final thread in [null, '0']) {
      for (var i = 0; i < 16; i++) {
        _messages.add(InboxMessage(
          id: thread == null ? '$i' : 'reply-$i',
          thread: thread,
          text: i == 4 ? 'Private blocked content' : '$id ${thread == null ? "channel" : "thread"} line $i for our meeting',
          date: _at(i), mine: false, sender: 'Maya Chen', senderId: i == 4 ? 'hidden' : 'U1',
        ));
      }
    }
    notifyChat(chatId);
  }

  @override
  Future<void> markRead(String chatId) async { reads++; }
  @override
  set watching(String? chatId) { opens++; }
}

final _day = DateTime(2026, 12, 1, 9);
DateTime _at(int min) => _day.add(Duration(minutes: min));

/// A channel: Maya's first message has a thread of two replies, Kevin's a thread of one; a reply to a message from
/// before what is held; and the chat's own messages between them.
List<InboxMessage> _channel() => [
      InboxMessage(id: '1', text: 'Standup notes are up', date: _at(0), mine: false, sender: 'Maya Chen', senderId: 'U1'),
      InboxMessage(id: '2', text: 'Lunch at noon?', date: _at(10), mine: false, sender: 'Kevin Moss', senderId: 'U2'),
      InboxMessage(id: '3', text: 'Shipping the build now', date: _at(20), mine: true, senderId: 'U9'),
      InboxMessage(id: '1a', text: 'Thanks, reading them', date: _at(3), mine: false, sender: 'Kevin Moss', senderId: 'U2', thread: '1', replyTo: '1', replySender: 'Maya Chen', replyText: 'Standup notes are up'),
      InboxMessage(id: '1b', text: 'Added my part', date: _at(30), mine: false, sender: 'Priya Shah', senderId: 'U3', thread: '1', replyTo: '1', replySender: 'Maya Chen', replyText: 'Standup notes are up',
          reactions: const [InboxReaction(emoji: '👍', count: 1)]),
      InboxMessage(id: '2a', text: 'Yes, the usual place', date: _at(12), mine: true, senderId: 'U9', thread: '2', replyTo: '2', replySender: 'Kevin Moss', replyText: 'Lunch at noon?'),
      InboxMessage(id: 'x', text: 'Still on for that', date: _at(40), mine: false, sender: 'Priya Shah', senderId: 'U3', thread: 'old', replyTo: 'old', replySender: 'Maya Chen', replyText: 'Offsite in March'),
    ];

class _Writable extends _Net {
  _Writable() : super(_channel());
  final changes = <(String, String, String)>[];
  final deliveries = <(String, String)>[];
  Completer<void>? pending;

  @override
  bool canEdit(String chatId, InboxMessage m) => chatId == 'c' && m.mine;

  @override
  Future<void> editMessage(String chatId, String messageId, String text) async {
    if (refuse) throw StateError('Not permitted');
    changes.add((chatId, messageId, text));
  }

  @override
  Future<void> send(String chatId, String text) async {
    if (pending case final gate?) await gate.future;
    if (refuse) throw StateError('Not delivered');
    deliveries.add((chatId, text));
  }
}

Future<void> _page(WidgetTester tester, _Net net, {Size size = const Size(412, 892)}) async {
  final sheet = await loadSheet(tester);
  await pumpScreen(tester, sheet, InboxChatScreen(network: net, chatId: 'c'), AppState(), size: size);
  await settle(tester);
}

/// The chat in the app's own frame, in the pane beside the list. With the app's fonts, for its picture
/// (build/threads/*.png, written with --update-goldens and never compared).
Future<AppShellState> _framed(WidgetTester tester, _Net net, {Size size = const Size(1280, 832), AppState? app, TextDirection? direction, String? showMessage}) async {
  final sheet = (await SpaceHarness.load(tester)).sheet;
  ListPhone([ListPhone.conversation(1, '+15551230001', 'See you at 7', name: 'Maya Chen')]).install();
  await pumpScreen(tester, sheet, const AppShell(), app ?? (AppState()..set(NavStyle.pref, NavStyle.classic.name)), size: size, platform: 'desktop', direction: direction);
  await settle(tester);
  final shell = AppShellState.live!;
  shell.show(InboxChatScreen(network: net, chatId: 'c', showMessage: showMessage), showing: 'inbox:slack:c');
  await settle(tester);
  return shell;
}

Future<void> _menu(WidgetTester tester, String words) async {
  await tester.longPress(find.text(words).first);
  await settle(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a quick reaction on the hovered chat message is sent to that message only', (tester) async {
    final net = _Writable();
    await _page(tester, net, size: const Size(1280, 832));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.text('Lunch at noon?')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('hover-react-👍')));
    await settle(tester);
    expect(net.reacted, [('2', '👍', false)]);
    await mouse.removePointer();
  });

  testWidgets('editing a thread reply submits its own id and preserves the parent draft', (tester) async {
    final net = _Writable();
    await _page(tester, net, size: const Size(1280, 832));
    final parent = tester.widget<EditableText>(find.byType(EditableText)).controller;
    await tester.enterText(find.byType(EditableText), 'About the build');
    await tester.tap(find.text('1 reply'));
    await settle(tester);
    final panel = find.byType(InboxThreadPanel);
    await tester.longPress(find.descendant(of: panel, matching: find.text('Yes, the usual place')));
    await settle(tester);
    expect(find.text('Copy'), findsOneWidget);
    await tester.tap(find.text('Edit'));
    await settle(tester);
    final field = find.descendant(of: panel, matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(field).controller.text, 'Yes, the usual place');
    await tester.enterText(field, 'Yes, at 12:30');
    await tester.pump();
    await tester.tap(find.descendant(of: panel, matching: find.byKey(const ValueKey('composer-send'))));
    await settle(tester);
    expect(net.changes, [('c', '2a', 'Yes, at 12:30')]);
    expect(net.threaded, isEmpty);
    expect(parent.text, 'About the build');
  });

  testWidgets('editing an outgoing line preserves a separate unsent draft even on refusal', (tester) async {
    final net = _Writable();
    await _page(tester, net);
    final field = find.byType(EditableText);
    String draft() => tester.widget<EditableText>(field).controller.text;
    await tester.enterText(field, 'Next announcement');
    await _menu(tester, 'Shipping the build now');
    await tester.tap(find.text('Edit'));
    await settle(tester);
    expect(draft(), 'Shipping the build now');
    await tester.enterText(field, 'Shipping tomorrow');
    await tester.pump();
    net.refuse = true;
    await tester.tap(find.byKey(const ValueKey('composer-send')));
    await settle(tester);
    expect(draft(), 'Shipping tomorrow');
    expect(net.changes, isEmpty);
    await tester.tap(find.textContaining('Not permitted'));
    await settle(tester);
    net.refuse = false;
    await tester.tap(find.byKey(const ValueKey('composer-send')));
    await settle(tester);
    expect(net.changes, [('c', '3', 'Shipping tomorrow')]);
    expect(net.deliveries, isEmpty);
    expect(draft(), 'Next announcement');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('late delivery failure cannot overwrite a newer draft', (tester) async {
    final net = _Writable()..refuse = true;
    await _page(tester, net);
    final field = find.byType(EditableText);
    String draft() => tester.widget<EditableText>(field).controller.text;
    Future<void> submit(String text) async {
      await tester.enterText(field, text);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('composer-send')));
      await tester.pump();
    }
    await submit('First');
    await settle(tester);
    expect(draft(), 'First');
    await tester.tap(find.textContaining("Couldn't send the message"));
    await settle(tester);
    expect(find.textContaining("Couldn't send the message"), findsNothing);
    net.pending = Completer<void>();
    await submit('Second');
    expect(draft(), isEmpty);
    await tester.enterText(field, 'Third');
    net.pending!.complete();
    await settle(tester);
    expect(draft(), 'Third');
    expect(net.deliveries, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a reviewed update is bound to the text that was validated and sent once', (tester) async {
    final net = _Writable();
    final checks = <Completer<bool>>[];
    await pumpScreen(tester, await loadSheet(tester), Align(alignment: Alignment.bottomCenter, child: InboxComposer(
      network: net,
      chatId: 'c',
      title: '#general',
      validateDraft: () {
        checks.add(Completer<bool>());
        return checks.last.future;
      },
    )), AppState());
    final field = find.byType(EditableText);
    final send = find.byKey(const ValueKey('composer-send'));
    await tester.enterText(field, 'Status A');
    await tester.pump();
    await tester.tap(send);
    await tester.tap(send);
    expect(checks, hasLength(1));
    await tester.enterText(field, 'Status B');
    checks.single.complete(true);
    await settle(tester);
    expect(net.deliveries, isEmpty);
    await tester.tap(send);
    checks.last.complete(false);
    await settle(tester);
    expect(net.deliveries, isEmpty);
    expect(tester.widget<EditableText>(field).controller.text, 'Status B');
    await tester.tap(send);
    checks.last.complete(true);
    await settle(tester);
    expect(net.deliveries, [('c', 'Status B')]);
    expect(tester.widget<EditableText>(field).controller.text, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('Opening a different service pauses and restores the original network watch', (tester) async {
    final initial = _DelayedChat()..gate.complete();
    final next = _WorkspaceNet('discord');
    await _page(tester, initial);
    final nav = Navigator.of(tester.element(find.byType(InboxChatScreen)));
    unawaited(nav.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => InboxChatScreen(network: next, chatId: 'c'))));
    await settle(tester);
    expect(initial.watchingChat, isNull);
    expect(next.opens, 1);
    nav.pop();
    await settle(tester);
    expect(initial.watchingChat, 'c');
    expect(next.opens, 2);
  });

  testWidgets('A channel preview in the idle pane opens and closes its own thread without replacing the preview', (tester) async {
    final net = _Net(_channel());
    final sheet = (await SpaceHarness.load(tester)).sheet;
    ListPhone([]).install();
    final app = AppState()..setFlag('tldr_dashboard', false)..set(NavStyle.pref, NavStyle.classic.name);
    final frame = AppShell(
      nothing: (_) => PaneRoot(isBeside: true, child: InboxChatScreen(network: net, chatId: 'c')),
    );
    await pumpScreen(tester, sheet, frame, app, size: const Size(1420, 920), platform: 'desktop');
    await settle(tester);
    final shell = tester.state<AppShellState>(find.byType(AppShell));
    expect(shell.pageOpen, isFalse);
    await tester.tap(find.text('2 replies'));
    await settle(tester);
    expect(shell.asideOpen, isNull);
    final panel = find.byType(InboxThreadPanel);
    expect(find.descendant(of: panel, matching: find.text('Added my part')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('thread-panel-close')));
    await settle(tester);
    expect(panel, findsNothing);
    expect(find.text('Shipping the build now'), findsOneWidget);
    expect(shell.pageOpen, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('A channel message without a sender cannot borrow a named sender’s avatar', (tester) async {
    final net = _Net([
      InboxMessage(id: 'first', text: 'Meet at three', date: _at(10), mine: false, sender: 'Maya Chen', senderId: 'U1'),
      InboxMessage(id: 'second', text: 'I will be there', date: _at(16), mine: false),
    ]);
    await _page(tester, net);
    final face = tester.widget<ChatRail>(find.byType(ChatRail)).face!;
    expect((face('U1', 'Maya Chen', false, 24) as InboxFace).id, 'U1');
    expect((face('orphan', 'Someone', false, 24) as InboxFace).id, isEmpty);
    expect((face('U1', 'You', true, 24) as InboxFace).id, isEmpty);
    final avatars = find.descendant(of: find.byType(InboxFace), matching: find.byType(Avatar));
    final people = tester.widgetList<Avatar>(avatars).map((a) => a.people.single);
    expect(people.map((p) => (p.address, p.name)), containsAll([('slack:U1', 'Maya Chen'), ('slack:Someone', 'Someone')]));
  });

  testWidgets('Closing a nested chat restores the original subscription and reads its new messages', (tester) async {
    final net = _DelayedChat()..gate.complete();
    await _page(tester, net);
    final nav = Navigator.of(tester.element(find.byType(InboxChatScreen)));
    unawaited(nav.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => InboxChatScreen(network: net, chatId: 'd'))));
    await settle(tester);
    expect(net.watchingChat, 'd');
    net.said(InboxMessage(id: 'hidden', text: 'While you were away', date: _at(45), mine: false));
    await settle(tester);
    expect(net.reads, ['c', 'd']);
    nav.pop();
    await settle(tester);
    expect(net.watchingChat, 'c');
    expect(find.text('While you were away'), findsOneWidget);
    expect(net.reads.last, 'c');
  });

  for (final change in [false, true]) {
    testWidgets('A deferred load error belongs only to the original profile (switch $change)', (tester) async {
      final net = _DelayedChat();
      await _page(tester, net);
      if (change) net.account = '@another';
      net.gate.completeError(StateError('Offline'));
      await settle(tester);
      expect(find.textContaining("Couldn't load messages:"), change ? findsNothing : findsOneWidget);
      expect(net.reads, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });
  }

  testWidgets('Replacing a channel leaves the new channel watched until it closes', (tester) async {
    final net = _DelayedChat()..gate.complete();
    final shell = await _framed(tester, net);
    expect(net.watchingChat, 'c');
    shell.show(InboxChatScreen(network: net, chatId: 'd'), showing: 'inbox:slack:d');
    await settle(tester);
    expect(net.watchingChat, 'd');
    expect(net.reads, ['c', 'd']);
    await tester.pumpWidget(const SizedBox());
    expect(net.watchingChat, isNull);
  });

  for (final switchAccount in [false, true]) {
    testWidgets('A late notification cannot reopen a thread after a ${switchAccount ? 'profile' : 'channel'} switch', (tester) async {
      final net = _DelayedChat();
      final shell = await _framed(tester, net, showMessage: '1a');
      expect(shell.asideOpen, isNull);
      if (switchAccount) {
        net.account = '@another';
      } else {
        shell.show(InboxChatScreen(network: net, chatId: 'd'), showing: 'inbox:slack:d');
      }
      net.gate.complete();
      await settle(tester);
      expect(shell.paneShowing, switchAccount ? 'inbox:slack:c' : 'inbox:slack:d');
      expect(shell.asideOpen, isNull);
      expect(find.byType(InboxThreadPanel), findsNothing);
      net.said(InboxMessage(id: 'fresh', date: _at(45), text: 'Only the new user should see this', mine: false));
      await settle(tester);
      expect(net.reads, isNot(contains('c')));
    });
  }

  testWidgets('A thread preview follows an outgoing text bubble on a mixed timeline', (tester) async {
    final net = _Net([
      InboxMessage(id: 'root', text: 'My text', date: _at(0), mine: true, via: 'sms'),
      InboxMessage(id: 'reply', text: 'One answer', date: _at(10), mine: false, thread: 'root', sender: 'Robin', senderId: 'U1'),
    ]);
    await _page(tester, net);
    final preview = find.byKey(const ValueKey('thread-line-root'));
    expect(tester.widget<ThreadLine>(preview).end, isTrue);
    await tester.tap(find.text('1 reply'));
    await settle(tester);
    expect(find.byType(InboxThreadScreen), findsOneWidget);
    expect(find.text('One answer'), findsOneWidget);
  });

  testWidgets('channel rows keep their bodies through arrivals and refresh on edit', (tester) async {
    final net = _Net(_channel());
    await _page(tester, net);
    final row = find.byKey(const ValueKey('2'));
    final line = tester.widget<InboxLine>(row);
    final element = tester.element(row);
    net.said(InboxMessage(id: '4', text: 'Another message', date: _at(50), mine: false, sender: 'Maya Chen', senderId: 'U1'));
    await settle(tester);
    expect(tester.element(row), same(element));
    expect(tester.widget<InboxLine>(row), same(line));
    net._messages[1] = InboxMessage(id: '2', text: 'Lunch at one?', date: _at(10), mine: false, sender: 'Kevin Moss', senderId: 'U2');
    net.notifyChat('c');
    await settle(tester);
    expect(tester.element(row), same(element));
    expect(find.text('Lunch at one?'), findsOneWidget);
    expect(find.text('Lunch at noon?'), findsNothing);
    expect(find.byKey(const ValueKey('thread-line-2')), findsOneWidget);
  });

  group('background chat map', () {
    late ChatMapWarmup warmup;
    late AppState app;
    late List<String> prompts;
    late List<_WorkspaceNet> networks;

    setUp(() {
      ListPhone([]).install();
      app = AppState();
      networks = [_WorkspaceNet('slack'), _WorkspaceNet('discord')];
      Inbox.instance = Inbox.of(networks);
      prompts = [];
      ChatTopics.instance.debugReset();
      LocalAi.instance.debugReset();
      ChatTopics.debugOn = () => true;
      LocalAi.debugCalls = (method, args) async {
        if (method != 'summarize') return null;
        final text = args['text'] as String;
        prompts.add(text);
        return '${text.contains("discord") ? "Discord" : "Slack"} ${text.contains("thread") ? "thread" : "channel"} recap';
      };
      warmup = ChatMapWarmup();
    });

    tearDown(() {
      warmup.dispose();
      ChatTopics.debugOn = null;
      LocalAi.debugCalls = null;
      ChatTopics.instance.debugReset();
      LocalAi.instance.debugReset();
      Inbox.instance = null;
    });

    testWidgets('phone warms only visible cached history, never fetching or running in the background', (tester) async {
      await networks.first.load('c');
      networks.first.loads.clear();
      warmup = ChatMapWarmup(phone: true)..start(app);
      final front = AppSeen.front.value;
      addTearDown(() {
        warmup.dispose();
        AppSeen.front.value = front;
      });
      AppSeen.front.value = true;
      await tester.pump(const Duration(seconds: 4));
      expect(prompts, isEmpty);
      warmup.inboxInView('slack', 'c');
      warmup.inboxInView('discord', 'c');
      AppSeen.front.value = false;
      await tester.pump(const Duration(seconds: 5));
      expect(prompts, isEmpty);
      AppSeen.front.value = true;
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(prompts, isNotEmpty);
      expect(prompts.join(), isNot(contains('discord')));
      expect(networks.expand((n) => n.loads), isEmpty);
      expect(networks.every((n) => n.reads == 0 && n.opens == 0), isTrue);
    });

    testWidgets('Discord and Slack preload distinct channel and reply summaries without reading chats', (tester) async {
      // Discord's is held already, as after it was opened: nothing of it is asked for here.
      await networks.last.load('c');
      networks.last.loads.clear();
      warmup.start(app);
      expect(prompts, isEmpty);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(prompts, isNotEmpty);
      expect(prompts.join(), isNot(contains('Private blocked content')));
      for (final n in networks) {
        expect(n.loads, n.id == 'discord' ? isEmpty : ['c']);
        expect(n.reads, 0);
        expect(n.opens, 0);
        final key = ChatMapData.inboxKey(n.id, 'c');
        for (final id in [null, '0']) {
          final marks = [for (final m in n.messagesOf('c').reversed) if (m.thread == id) ChatMapData.inbox(m, n, '#general')];
          final chat = id == null ? key : ChatMapData.threadKey(key, id);
          final topics = ChatTopics.instance.topicsFor(chat, marks);
          expect(topics, isNotEmpty);
          expect(topics.first.label, '${n.id == "slack" ? "Slack" : "Discord"} ${id == null ? "channel" : "thread"} recap');
        }
      }
      final count = prompts.length;
      await _page(tester, networks.last, size: const Size(390, 540));
      expect(find.byKey(const ValueKey('chat-brackets')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-map-toggle')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-rail-topics')));
      await settle(tester);
      expect(find.text('Discord channel recap'), findsWidgets);
      expect(prompts.length, count, reason: 'opening the channel reuses precomputed answers');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a Discord chat nobody opened is not read', (tester) async {
      warmup.start(app);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(networks.first.loads, ['c']);
      expect(networks.last.loads, isEmpty);
    });

    testWidgets('scrolling an older channel into view prepares it without opening it', (tester) async {
      networks.first.olderPage = true;
      networks.last.muted = true;
      warmup.start(app);
      await tester.pump(const Duration(seconds: 2));
      expect(prompts, isEmpty);
      warmup.inboxInView('slack', 'c');
      await tester.pump(const Duration(seconds: 4));
      expect(prompts, isNotEmpty);
      expect(networks.first.loads, ['c']);
      expect(networks.first.opens, 0);
      expect(networks.first.reads, 0);
    });

    testWidgets('warming a changed channel skips unrelated history and respects network-wide updates', (tester) async {
      warmup.start(app);
      await tester.pump(const Duration(seconds: 5));
      final net = networks.first;
      final reads = net.historyReads;
      expect(reads, greaterThan(0));
      net.notifyChat('other');
      await tester.pump(const Duration(seconds: 4));
      expect(net.historyReads, reads);
      net.notifyChat('c');
      await tester.pump(const Duration(seconds: 4));
      expect(net.historyReads, greaterThan(reads));
      final after = net.historyReads;
      net.notifyListeners();
      await tester.pump(const Duration(seconds: 4));
      expect(net.historyReads, greaterThan(after));
    });

    testWidgets('a new channel message refreshes its topic and leaves other channels and replies alone', (tester) async {
      warmup.start(app);
      await tester.pump(const Duration(seconds: 5));
      expect(prompts, isNotEmpty);
      prompts.clear();
      // A speaker change at this length would start a new section.
      networks.first.said(InboxMessage(id: 'next', date: _at(16), mine: false, sender: 'Maya Chen', senderId: 'U1', text: 'slack channel revised meeting time'));
      await tester.pump(const Duration(seconds: 4));
      expect(prompts, hasLength(1));
      expect(prompts.single, contains('revised meeting time'));
      expect(prompts.single, isNot(contains('thread')));
      expect(networks.first.loads, ['c']);
    });

    testWidgets('the message feed warms texts with the same authors as the chat, skipping muted texts', (tester) async {
      const number = '+15551230001';
      final rows = [
        ListPhone.conversation(11, number, 'Meeting agenda', name: 'Maya Chen'),
        ListPhone.conversation(12, '+15551230002', 'Muted', muted: true),
      ];
      final phone = ListPhone(rows)..install();
      for (final id in [11, 12]) {
        phone.messages[id] = [
          for (var i = 13; i >= 0; i--)
            {'id': i, 'kind': 'sms', 'address': number, 'body': 'Meeting agenda for group $id line $i', 'date': _at(i).millisecondsSinceEpoch},
        ];
      }
      for (final n in networks) {
        n.muted = true;
      }
      warmup.textRows(rows.map(Conversation.from).toList());
      warmup.start(app);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      final marks = [for (final m in phone.messages[11]!) ChatMapData.text(Message.from(m), 'Maya Chen')];
      expect(ChatTopics.instance.topicsFor('sms:11', marks), isNotEmpty);
      expect(prompts, hasLength(1));
      expect(prompts.single, startsWith('Maya Chen: Meeting agenda for group 11'));
    });

    testWidgets('off, muted, or disabled while queued never calls the model', (tester) async {
      app.setFlag('chat_map_summaries', false);
      warmup.start(app);
      await tester.pump(const Duration(seconds: 2));
      expect(networks.expand((n) => n.loads), isEmpty);
      networks.last.muted = true;
      app.setFlag('chat_map_summaries', true);
      await tester.pump(ChatTopics.settle);
      expect(networks.first.loads, ['c']);
      expect(networks.last.loads, isEmpty);
      app.setFlag('summaries', false);
      await tester.pump(const Duration(seconds: 3));
      expect(prompts, isEmpty);
    });
  });

  testWidgets('a channel: a thread\'s replies are off the chat, with a line under the message it hangs from; on a phone the line opens the thread\'s page', (tester) async {
    final net = _Net(_channel());
    await _page(tester, net);
    expect(tester.takeException(), isNull);
    expect(find.text('Standup notes are up'), findsOneWidget);
    expect(find.text('Thanks, reading them'), findsNothing, reason: 'a reply in a thread is not in the chat');
    // The newest reply only on the thread's card under its message (GMFB-135).
    expect(find.descendant(of: find.byKey(const ValueKey('thread-card')), matching: find.text('Added my part')), findsOneWidget, reason: 'the newest reply, on the card');
    expect(find.text('Added my part'), findsOneWidget, reason: 'and nowhere else in the chat');
    expect(find.text('Yes, the usual place'), findsOneWidget, reason: 'the newest reply of the other thread, on its card');
    expect(find.text('2 replies'), findsOneWidget);
    expect(find.text('1 reply'), findsOneWidget);
    // Who wrote last in each: Priya, and yourself.
    final who = [for (final e in find.byKey(const ValueKey('thread-who')).evaluate()) (e.widget as Text).data];
    expect(who, unorderedEquals(['Priya Shah', 'You']));
    // The line is under its message and over the next one.
    final line = tester.getRect(find.byKey(const ValueKey('thread-line-1')));
    expect(line.top, greaterThanOrEqualTo(tester.getRect(find.text('Standup notes are up')).bottom - 0.01));
    expect(line.bottom, lessThanOrEqualTo(tester.getRect(find.text('Lunch at noon?')).top));

    await tester.tap(find.text('2 replies'));
    await settle(tester);
    expect(find.byType(InboxThreadScreen), findsOneWidget);
    expect(find.byType(InboxThreadPanel), findsNothing);
    final view = find.byType(InboxThreadView);
    expect(find.descendant(of: view, matching: find.text('Standup notes are up')), findsOneWidget, reason: 'the message it hangs from, at its top');
    expect(find.descendant(of: view, matching: find.text('Thanks, reading them')), findsOneWidget);
    expect(find.descendant(of: view, matching: find.text('Added my part')), findsOneWidget);
    expect(find.descendant(of: view, matching: find.text('2 replies')), findsOneWidget);
    expect(find.descendant(of: view, matching: find.text('Yes, the usual place')), findsNothing, reason: 'another thread\'s');
    expect(find.descendant(of: view, matching: find.text('Reply in thread')), findsOneWidget, reason: 'the box');
    // Each reply quotes the thread's first message for an app with no threads: not said again under it here.
    expect(find.descendant(of: view, matching: find.byType(FlatQuote)), findsNothing);
    // Oldest first.
    expect(tester.getRect(find.descendant(of: view, matching: find.text('Thanks, reading them'))).top, lessThan(tester.getRect(find.descendant(of: view, matching: find.text('Added my part'))).top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('in a wide window with no shell the thread is a panel beside the chat, and its cross puts it away', (tester) async {
    final net = _Net(_channel());
    await _page(tester, net, size: const Size(1280, 832));
    await tester.tap(find.text('2 replies'));
    await settle(tester);
    expect(find.byType(InboxThreadScreen), findsNothing, reason: 'no page over the chat');
    final panel = find.byType(InboxThreadPanel);
    expect(panel, findsOneWidget);
    expect(find.descendant(of: panel, matching: find.text('Thread')), findsOneWidget);
    expect(find.descendant(of: panel, matching: find.text('#general')), findsOneWidget, reason: 'the chat it is in');
    expect(find.descendant(of: panel, matching: find.text('Added my part')), findsOneWidget);
    expect(find.text('Shipping the build now'), findsOneWidget, reason: 'the chat beside it');
    final rect = tester.getRect(panel);
    expect(rect.left, greaterThan(tester.getRect(find.text('Shipping the build now')).right));
    expect(rect.width, inInclusiveRange(300, 420));
    // The other thread's line opens it in the same place.
    await tester.tap(find.text('1 reply'));
    await settle(tester);
    expect(find.byType(InboxThreadPanel), findsOneWidget);
    expect(find.descendant(of: find.byType(InboxThreadPanel), matching: find.text('Yes, the usual place')), findsOneWidget);
    expect(find.descendant(of: find.byType(InboxThreadPanel), matching: find.text('Added my part')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('thread-panel-close')));
    await settle(tester);
    expect(find.byType(InboxThreadPanel), findsNothing);
    expect(find.text('Shipping the build now'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('in the app\'s frame the thread is in the aside at the window\'s end, as tall as the window, the chat beside it', (tester) async {
    final net = _Net(_channel());
    final shell = await _framed(tester, net);
    expect(shell.asideOpen, isNull);
    final chatWide = tester.getRect(find.byType(InboxChatScreen));
    await tester.tap(find.text('2 replies'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(InboxThreadScreen), findsNothing);
    expect(shell.asideOpen, 'inbox:slack:c:1');
    final aside = tester.getRect(find.byKey(const ValueKey('shell-aside')));
    expect((aside.top, aside.bottom, aside.right), (0, 832, 1280), reason: 'the window\'s whole height, at its end');
    expect(aside.width, inInclusiveRange(300, 420));
    final panel = find.byType(InboxThreadPanel);
    expect(find.descendant(of: find.byKey(const ValueKey('shell-aside')), matching: panel), findsOneWidget);
    expect(find.descendant(of: panel, matching: find.text('Added my part')), findsOneWidget);
    // The chat gives it the room: it ends where the aside begins.
    final chat = tester.getRect(find.byType(InboxChatScreen));
    expect(chat.right, lessThanOrEqualTo(aside.left));
    expect(chat.width, lessThan(chatWide.width));
    expect(find.text('Shipping the build now'), findsOneWidget);
    // The line of the thread that is open is drawn held down: found again by the eye.
    expect(tester.widget<ThreadLine>(find.byKey(const ValueKey('thread-line-1'))).open, isTrue);
    expect(tester.widget<ThreadLine>(find.byKey(const ValueKey('thread-line-2'))).open, isFalse);
    // Its head is as tall as the chat's, the rules under the two one line across the window.
    final chatRule = tester.getRect(find.descendant(of: find.byType(InboxChatScreen), matching: find.byKey(const ValueKey('page-rule'))));
    final threadRule = tester.getRect(find.byKey(const ValueKey('thread-rule')));
    expect((threadRule.top, threadRule.bottom), (chatRule.top, chatRule.bottom));
    if (autoUpdateGoldenFiles) await expectLater(find.byType(AppShell), matchesGoldenFile('../build/threads/slack-thread-aside.png'));

    // Another thread takes its place; the cross puts the aside away and the chat has its room back.
    await tester.tap(find.text('1 reply'));
    await settle(tester);
    expect(shell.asideOpen, 'inbox:slack:c:2');
    expect(find.descendant(of: find.byType(InboxThreadPanel), matching: find.text('Yes, the usual place')), findsOneWidget);
    expect(tester.widget<ThreadLine>(find.byKey(const ValueKey('thread-line-2'))).open, isTrue);
    await tester.tap(find.byKey(const ValueKey('thread-panel-close')));
    await settle(tester);
    expect(shell.asideOpen, isNull);
    expect(find.byType(InboxThreadPanel), findsNothing);
    expect(tester.getRect(find.byType(InboxChatScreen)).width, chatWide.width);
    expect(tester.widget<ThreadLine>(find.byKey(const ValueKey('thread-line-2'))).open, isFalse);

    // Open again, and another chat opened in the pane takes the thread with the chat it was of.
    await tester.tap(find.text('2 replies'));
    await settle(tester);
    expect(shell.asideOpen, isNotNull);
    shell.show(InboxChatScreen(network: net, chatId: 'd'), showing: 'inbox:slack:d');
    await settle(tester);
    expect(shell.asideOpen, isNull);
    expect(find.byType(InboxThreadPanel), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final rtl in [false, true]) {
    testWidgets('the line between the chat and its thread is dragged to make the thread wider or narrower, kept, and put back with a double tap${rtl ? ' (mirrored)' : ''}', (tester) async {
      final app = AppState()..set(NavStyle.pref, NavStyle.classic.name);
      final shell = await _framed(tester, _Net(_channel()), app: app, direction: rtl ? TextDirection.rtl : TextDirection.ltr);
      await tester.tap(find.text('2 replies'));
      await settle(tester);
      final aside = find.byKey(const ValueKey('shell-aside'));
      final pane = find.byKey(const ValueKey('shell-pane'));
      final split = find.byKey(const ValueKey('thread-split'));
      expect(split, findsOneWidget);
      final made = tester.getRect(aside).width;
      // The aside at the window's end: its start is the side toward the chat.
      double start() => rtl ? tester.getRect(aside).right : tester.getRect(aside).left;
      final toChat = rtl ? 1.0 : -1.0;
      expect(tester.getCenter(split).dx, closeTo(start(), 1));
      expect(PaneWidth.of(app, 'thread'), isNull);
      // Toward the chat it is wider, the chat giving up the room, and the line goes with it.
      await tester.drag(split, Offset(60 * toChat, 0));
      await tester.pump();
      expect(tester.getRect(aside).width, closeTo(made + 60, 1));
      expect(rtl ? tester.getRect(aside).left : tester.getRect(aside).right, rtl ? 0 : 1280);
      expect(tester.getCenter(split).dx, closeTo(start(), 1));
      expect(PaneWidth.of(app, 'thread'), closeTo(made + 60, 1));
      // No wider than leaves the chat 360.
      await tester.drag(split, Offset(1200 * toChat, 0));
      await tester.pump();
      expect(tester.getRect(pane).width, closeTo(360, 1));
      // No narrower than it is ever made.
      await tester.drag(split, Offset(-1200 * toChat, 0));
      await tester.pump();
      expect(tester.getRect(aside).width, ShellAside.least);
      // Put away and opened again, it is as it was left.
      shell.closeAside();
      await settle(tester);
      expect(split, findsNothing);
      await tester.tap(find.text('2 replies'));
      await settle(tester);
      expect(tester.getRect(aside).width, ShellAside.least);
      // A double tap on the line: as it was made, and nothing kept.
      await tester.tap(split);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(split);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getRect(aside).width, made);
      expect(PaneWidth.of(app, 'thread'), isNull);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Reply in thread, from a message\'s menu, opens its thread to write in; what is sent goes into the thread on the network and is shown there', (tester) async {
    final net = _Net(_channel());
    await _page(tester, net, size: const Size(1280, 832));
    // A message with no thread yet: one is begun under it.
    await _menu(tester, 'Shipping the build now');
    expect(find.text('Reply in thread'), findsOneWidget);
    expect(find.text('Reply'), findsNothing, reason: 'where the chat has threads a reply goes into one');
    await tester.tap(find.text('Reply in thread'));
    await settle(tester);
    final panel = find.byType(InboxThreadPanel);
    expect(panel, findsOneWidget);
    expect(find.descendant(of: panel, matching: find.text('Shipping the build now')), findsOneWidget);
    expect(find.descendant(of: panel, matching: find.text('No replies yet')), findsOneWidget);
    final box = find.descendant(of: panel, matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(box).focusNode.hasFocus, isTrue, reason: 'opened to write in: its box has the keys');
    // Written in the chat's own composer: the same buttons in the same places, greyed out where a thread takes words
    // alone.
    final composer = find.descendant(of: panel, matching: find.byType(InboxComposer));
    expect(find.byType(InboxComposer), findsNWidgets(2), reason: 'the chat\'s, and the thread\'s');
    expect(tester.widget<InboxComposer>(composer).thread, '3');
    for (final key in ['composer-plus', 'composer-stickers', 'composer-mic']) {
      expect(find.byKey(ValueKey(key)), findsNWidgets(2), reason: '$key in the chat and in its thread');
      expect(tester.widget<IconTap>(find.descendant(of: composer, matching: find.byKey(ValueKey(key)))).onPressed, isNull, reason: 'no files into a thread from here');
    }
    await tester.enterText(box, 'Nice, thanks');
    await settle(tester);
    final send = find.descendant(of: composer, matching: find.byKey(const ValueKey('composer-send')));
    expect(send, findsOneWidget, reason: 'Send where the microphone was, as in the chat');
    await tester.tap(send);
    await settle(tester);
    expect(net.threaded, [('3', 'Nice, thanks')]);
    expect(net.quoted, isEmpty);
    expect(tester.widget<EditableText>(box).controller.text, isEmpty);
    expect(find.descendant(of: panel, matching: find.text('Nice, thanks')), findsOneWidget, reason: 'in the thread');
    expect(find.descendant(of: panel, matching: find.text('1 reply')), findsOneWidget);
    // And in the chat only as the message's line.
    expect(find.byKey(const ValueKey('thread-line-3')), findsOneWidget);
    final card = find.descendant(of: find.byKey(const ValueKey('thread-line-3')), matching: find.text('Nice, thanks'));
    expect(card, findsOneWidget, reason: 'the newest reply, on the card (GMFB-135)');
    expect(find.descendant(of: find.byType(InboxChatScreen), matching: find.text('Nice, thanks')).evaluate().where((e) => find.descendant(of: panel, matching: find.byWidget(e.widget)).evaluate().isEmpty && !card.evaluate().contains(e)), isEmpty);

    // Someone else's reply arrives while it is open.
    net.said(InboxMessage(id: '3b', text: 'What changed?', date: _at(300), mine: false, sender: 'Maya Chen', senderId: 'U1', thread: '3'));
    await settle(tester);
    expect(find.descendant(of: panel, matching: find.text('What changed?')), findsOneWidget);
    expect(find.descendant(of: panel, matching: find.text('2 replies')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('where the network refuses what is sent into a thread, the words stay in the box and its reason is said', (tester) async {
    final net = _Net(_channel())..refuse = true;
    await _page(tester, net, size: const Size(1280, 832));
    await tester.tap(find.text('2 replies'));
    await settle(tester);
    final box = find.descendant(of: find.byType(InboxThreadPanel), matching: find.byType(EditableText));
    await tester.enterText(box, 'Can I add one?');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await settle(tester);
    expect(net.threaded, isEmpty);
    expect(tester.widget<EditableText>(box).controller.text, 'Can I add one?');
    expect(find.textContaining('Couldn\'t send: restricted_action'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // The toast goes in its own time.
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
  });

  testWidgets('a reply whose thread began before what is held stays in the chat, saying what it answers; its menu opens that thread', (tester) async {
    final net = _Net(_channel());
    await _page(tester, net, size: const Size(1280, 832));
    expect(find.text('Still on for that'), findsOneWidget, reason: 'never out of sight');
    expect(find.text('Offsite in March'), findsOneWidget, reason: 'what it answers, quoted');
    await _menu(tester, 'Still on for that');
    await tester.tap(find.text('Reply in thread'));
    await settle(tester);
    final panel = find.byType(InboxThreadPanel);
    expect(find.descendant(of: panel, matching: find.text('Offsite in March')), findsOneWidget, reason: 'as much of the first message as the reply says');
    expect(find.descendant(of: panel, matching: find.text('Still on for that')), findsOneWidget);
    expect(find.descendant(of: panel, matching: find.text('1 reply')), findsOneWidget);
    await tester.enterText(find.descendant(of: panel, matching: find.byType(EditableText)), 'Me too');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await settle(tester);
    expect(net.threaded, [('old', 'Me too')], reason: 'into the thread it is in');
    expect(tester.takeException(), isNull);
  });

  testWidgets('in a thread a reaction pressed is given on the network, and a reply deleted there is gone from it', (tester) async {
    final net = _Net(_channel());
    await _page(tester, net, size: const Size(1280, 832));
    await tester.tap(find.text('2 replies'));
    await settle(tester);
    final panel = find.byType(InboxThreadPanel);
    // Its pill pressed gives one (pills again since 2026-12-03, after a while as stickers, GMFB-91).
    await tester.tap(find.descendant(of: find.descendant(of: panel, matching: find.byKey(const ValueKey('reactions-1b'))), matching: find.text('👍')).first);
    await settle(tester);
    expect(net.reacted, isNotEmpty);
    expect((net.reacted.single.$1, net.reacted.single.$2), ('1b', '👍'));
    // A reply's menu has no Reply (the box below is the reply), and Delete takes it out of the thread.
    await _menu(tester, 'Thanks, reading them');
    expect(find.text('Reply in thread'), findsOneWidget, reason: 'the box\'s hint only');
    expect(find.text('Reply'), findsNothing);
    await tester.tap(find.text('Delete'));
    await settle(tester);
    expect(net.deleted, [('1a', false)]);
    expect(find.descendant(of: panel, matching: find.text('Thanks, reading them')), findsNothing);
    expect(find.descendant(of: panel, matching: find.text('1 reply')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Slack keeps the edit marker on a large emoji and sizes a pair below a single emoji', (tester) async {
    final net = _Net([
      InboxMessage(id: '1', text: '🚀', date: _at(0), mine: true, edited: true),
      InboxMessage(id: '2', text: '🎉🎉', date: _at(1), mine: false, sender: 'Maya', senderId: 'U1'),
    ]);
    await _page(tester, net);
    double size(String text) => tester.widget<Text>(find.text(text)).style!.fontSize!;
    expect(size('🚀'), greaterThan(size('🎉🎉')));
    expect(find.byKey(const ValueKey('edited-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('edited-2')), findsNothing);
  });

  testWidgets('Slack DM thread cards align with the message text on the left', (tester) async {
    final net = _Net(_channel(), group: false);
    await _page(tester, net);
    expect(find.text('Thanks, reading them'), findsNothing);
    final theirs = tester.getRect(find.byKey(const ValueKey('thread-line-1')));
    final mine = _Net(_channel()..add(InboxMessage(id: '3a', text: 'Done', date: _at(22), mine: false, sender: 'Maya Chen', senderId: 'U1', thread: '3')), group: false);
    expect(theirs.top, greaterThanOrEqualTo(tester.getRect(find.text('Standup notes are up')).bottom - .001));
    await _page(tester, mine);
    final message = tester.getRect(find.text('Shipping the build now'));
    final line = tester.getRect(find.descendant(of: find.byKey(const ValueKey('thread-line-3')), matching: find.byKey(const ValueKey('thread-card'))));
    expect(line.top, greaterThanOrEqualTo(message.bottom - .001));
    expect(line.left, closeTo(message.left, 1));
    // With one person, whoever the network gives no name is the chat's: in the line, and in the thread's lines.
    final nameless = _Net([
      InboxMessage(id: '1', text: 'Are you around?', date: _at(0), mine: true, senderId: 'U9'),
      InboxMessage(id: '1a', text: 'In an hour', date: _at(5), mine: false, senderId: 'U1', thread: '1'),
    ], group: false);
    await _page(tester, nameless);
    expect(tester.widget<Text>(find.byKey(const ValueKey('thread-who'))).data, 'Maya Chen');
    expect(find.textContaining('Someone'), findsNothing);
    await tester.tap(find.text('1 reply'));
    await settle(tester);
    final field = find.descendant(of: find.byType(InboxThreadView), matching: find.byType(EditableText));
    await tester.enterText(field, 'See you then');
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
    }
    await settle(tester);
    expect(tester.widget<EditableText>(field).controller.text, 'See you then');
    expect(nameless.threaded, isEmpty);
    expect(find.descendant(of: find.byType(InboxThreadView), matching: find.text('Maya Chen')), findsOneWidget);
    expect(find.text('Someone'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('where a reply and a thread are two things (Matrix) the menu offers both, and Reply opens no thread', (tester) async {
    final net = _Net(_channel(), both: true);
    await _page(tester, net, size: const Size(1280, 832));
    await _menu(tester, 'Shipping the build now');
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('Reply in thread'), findsOneWidget);
    await tester.tap(find.text('Reply'));
    await settle(tester);
    expect(find.byType(InboxThreadPanel), findsNothing);
    await _menu(tester, 'Shipping the build now');
    await tester.tap(find.text('Reply in thread'));
    await settle(tester);
    expect(find.byType(InboxThreadPanel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a network with no threads is as it was: every message in the chat, and Reply in its menu', (tester) async {
    final net = _Net(_channel(), threads: false);
    await _page(tester, net);
    // Its messages name no thread: a quote is a quote.
    final plain = _Net([for (final m in _channel()) InboxMessage(id: m.id, text: m.text, date: m.date, mine: m.mine, sender: m.sender, senderId: m.senderId, replyTo: m.replyTo, replyText: m.replyText, replySender: m.replySender)], threads: false);
    await _page(tester, plain);
    expect(find.text('Thanks, reading them'), findsOneWidget);
    expect(find.text('Yes, the usual place'), findsOneWidget);
    expect(find.byType(ThreadLine), findsNothing);
    await _menu(tester, 'Shipping the build now');
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('Reply in thread'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a window made too narrow for both: the thread stands in the chat\'s place, and back puts it away', (tester) async {
    final net = _Net(_channel());
    final shell = await _framed(tester, net);
    await tester.tap(find.text('2 replies'));
    await settle(tester);
    expect(shell.asideOpen, 'inbox:slack:c:1');
    // Narrower: still the list and the pane side by side, the pane too narrow for a chat and a thread.
    tester.view.physicalSize = const Size(760, 832) * 2;
    await settle(tester);
    expect(tester.takeException(), isNull);
    final aside = tester.getRect(find.byKey(const ValueKey('shell-aside')));
    final pane = tester.getRect(find.byKey(const ValueKey('shell-pane')));
    expect((aside.left, aside.right), (pane.left, 760), reason: 'all of the pane');
    expect(find.descendant(of: find.byType(InboxThreadPanel), matching: find.text('Added my part')), findsOneWidget);
    // Back (a phone's, a mouse's side button) closes the thread before anything else.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(shell.asideOpen, isNull);
    expect(find.byType(InboxThreadPanel), findsNothing);
    expect(find.byType(InboxChatScreen), findsOneWidget, reason: 'the chat is still open');
    expect(tester.takeException(), isNull);
  });
}
