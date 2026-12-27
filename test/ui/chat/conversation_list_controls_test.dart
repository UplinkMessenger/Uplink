// The list of conversations (lib/ui/chat/conversations.dart): search, swipes, menus, joining a call from a row, and holding
// the order of the rows still while the pointer is over them.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/boned.dart' show BonedText;
import 'package:ghost_messaging/ui/circles/live_chat_card.dart' show LiveChats;
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/chat/compose.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show inboxTab;
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/chat/chat_list.dart' show listKey;
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/ui/calls/voice_screen.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart' show SpaceCallPage;
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show TokenSheet;

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/chat_group.dart';
import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart' show FakeHub, FakeMedia, FakeRoute;
import '../../support/test_plugins.dart' show TicketsPlugin;
import '../../support/space_store.dart';

class _DevTickets extends TicketsPlugin {
  @override
  PluginSource get source => PluginSource.dev;
}

class _Jump extends TicketsPlugin {
  @override
  List<SlotFill> get slots => [
    Slots.conversationMenu.fill(
      (place, prefs) => [
        PluginAction(label: 'Related thread', icon: Lucide.link, run: (host) => host.open(2)),
        PluginAction(label: 'Missing thread', icon: Lucide.link, run: (host) => host.open(100)),
      ],
    ),
  ];
}

class _Paired implements SmsCalls, CapableCalls {
  _Paired(this.phone);
  final SmsCalls phone;
  @override
  Set<String> get caps => {};
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) => phone.invokeMethod<T>(method, arguments);
}

class _NewText extends _Paired implements PhoneSide {
  _NewText(super.phone);

  final sent = <String>[];

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'send') {
      sent.add(arguments['body'] as String);
      return 1 as T;
    }
    if (method == 'markRead' && arguments['thread'] == -42) return null;
    return super.invokeMethod<T>(method, arguments);
  }
}

class _Rejected extends _Paired implements PhoneSide {
  _Rejected(super.phone);
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'markRead' && arguments['thread'] == 2) throw PlatformException(code: 'Unavailable');
    return super.invokeMethod<T>(method, arguments);
  }
}

void main() {
  late ListPhone phone;
  late AppState app;
  setUp(() {
    final plugins = PluginRegistry.instance;
    final calls = Sms.calls;
    PluginRegistry.instance = PluginRegistry([]);
    Inbox.instance = Inbox.of([]);
    app = classicListState();
    phone = ListPhone([
      ListPhone.conversation(1, '+15550000001', 'New plans', name: 'Riley'),
      ListPhone.conversation(2, '+15550000002', 'Tea?', name: 'Jo', unread: true, minutes: 120),
    ])..install();
    addTearDown(() {
      Sms.calls = calls;
      PluginRegistry.instance = plugins;
      Inbox.instance = null;
    });
  });
  Future<void> open(WidgetTester t, {bool shell = false}) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      shell ? const AppShell() : const ConversationsScreen(),
      app,
      size: Size(shell ? 1250 : 540, 970),
    );
    await settle(t);
    expect(find.byType(LiveChats), findsNothing);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  Future<void> swipe(WidgetTester t, String key, {bool left = true}) async {
    final row = find.byKey(ValueKey(key));
    final box = t.getRect(row);
    final x = left ? 0.91 : 0.12;
    await t.dragFrom(Offset(box.left + x * box.width, box.center.dy), Offset((left ? -.82 : .4) * box.width, 0));
    await settle(t);
  }

  Future<void> select(WidgetTester t, String label) async {
    await t.tap(find.text(label).last);
    await settle(t);
  }

  VoiceChannel space({SpaceKind kind = SpaceKind.text}) {
    final before = Voice.instance.own;
    final channel = VoiceChannel(seed: '62' * 32, name: 'Painting club', kind: kind);
    final room = HangoutRoom(
      channel: channel,
      route: FakeRoute(FakeHub(), 'me'),
      store: MemoryHangoutStore()
        ..keepMessages(channel.chatRoom, [HangoutMessage(id: 'new', from: 'alex', name: 'Alex', text: 'Hello', at: DateTime.now().millisecondsSinceEpoch)]),
      name: 'Me',
    );
    Voice.instance
      ..own = [channel]
      ..putHangout(room);
    addTearDown(() {
      Voice.instance
        ..own = before
        ..clearHangouts();
    });
    return channel;
  }

  VoiceSession connected(VoiceChannel channel) {
    final voice = Voice.instance;
    final session = VoiceSession(channel: channel, route: FakeRoute(FakeHub(), 'me'), media: FakeMedia(), name: 'Me')
      ..joined = true;
    voice.session = session;
    addTearDown(() async {
      voice.session = null;
      await session.leave();
    });
    return session;
  }

  testWidgets('Inbox search matches space and network previews and respects the selected tab', (t) async {
    space();
    final network = FakeNetwork('telegram', 'Telegram', [
      InboxChat(network: 'telegram', id: '12', title: 'Taylor', date: DateTime.now(), snippet: 'Hello again'),
      InboxChat(network: 'telegram', id: '13', title: 'Blair', date: DateTime.now(), snippet: 'Bye'),
    ], {});
    Inbox.instance = Inbox.of([network]);
    await open(t);
    Future<void> search(String text) async {
      await t.enterText(find.byType(EditableText).first, text);
      await settle(t);
    }

    await search('HELLO');
    expect(find.text('Painting club'), findsOneWidget);
    expect(find.text('Taylor'), findsOneWidget);
    expect(find.text('Blair'), findsNothing);
    await search('');
    ConversationsScreen.wantTab.value = inboxTab(network);
    await settle(t);
    expect(ConversationsScreen.shownTab.value, inboxTab(network));
    await search('again');
    expect(find.text('Taylor'), findsOneWidget);
    expect(find.text('Blair'), findsNothing);
    expect(find.text('Painting club'), findsNothing);
    await search('BLAIR');
    expect(find.text('Taylor'), findsNothing);
    expect(find.text('Blair'), findsOneWidget);
    await close(t);
  });

  testWidgets('Selecting a connected voice space on a phone opens the active call', (t) async {
    final room = space(kind: SpaceKind.voice);
    await open(t);
    final running = connected(room);
    await t.tap(find.text('Painting club').first);
    await settle(t);
    expect(find.byType(SpaceCallPage), findsOneWidget);
    expect(Voice.instance.session, same(running));
    await close(t);
  });

  testWidgets('An open space on a phone returns to its own floor instead of a second call', (t) async {
    final room = space(kind: SpaceKind.open);
    await open(t);
    final running = connected(room);
    await t.tap(find.text('Painting club').first);
    await settle(t);
    expect(find.byType(VoiceScreen), findsOneWidget);
    expect(find.byType(SpaceCallPage), findsNothing);
    expect(Voice.instance.session, same(running));
    await close(t);
  });

  for (final elapsed in const [Duration(seconds: 25), Duration(seconds: 61), Duration(hours: -1)]) {
    testWidgets('Resuming checks the list age after the clock moves by $elapsed', (t) async {
      var now = DateTime.now();
      AppCore.clock = () => now;
      addTearDown(() => AppCore.clock = DateTime.now);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await open(t);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      phone.conversations.add(ListPhone.conversation(7, '+15550000007', 'Missed this', name: 'Nadia'));
      now = now.add(elapsed);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(t);
      expect(find.text('Nadia'), elapsed == const Duration(seconds: 25) ? findsNothing : findsOneWidget);
      await close(t);
    });
  }

  testWidgets('The desktop composer opens the chosen contact with the original draft', (t) async {
    phone.contacts.add({'address': '+15550000003', 'name': 'Nadia'});
    phone.conversations.add(ListPhone.conversation(901, '+15550000003', 'Last time', name: 'Nadia'));
    await open(t, shell: true);
    final shell = t.state<AppShellState>(find.byType(AppShell));
    shell.compose(body: 'Sunday plans');
    await settle(t);
    await select(t, 'Nadia');
    await select(t, 'Next');
    expect(phone.threads, ['+15550000003']);
    expect(shell.thread, 901);
    final conversation = t.widget<ThreadScreen>(find.byType(ThreadScreen));
    expect(conversation.people.single.name, 'Nadia');
    expect(conversation.draft, 'Sunday plans');
    await close(t);
  });

  testWidgets('Selecting a space that just connected opens the existing desktop call', (t) async {
    final room = space(kind: SpaceKind.voice);
    await open(t, shell: true);
    final shell = t.state<AppShellState>(find.byType(AppShell));
    final running = connected(room);
    await t.tap(find.text('Painting club').first);
    await settle(t);
    expect(shell.paneShowing, 'voice');
    expect(Voice.instance.session, same(running));
    await close(t);
  });

  for (final desktop in [true, false]) {
    testWidgets('Joining an already connected group brings its current call forward (desktop $desktop)', (t) async {
      final club = ChatGroup(1).group;
      final channel = VoiceChannel.ofGroup(club.id, club.name);
      const people = [Person(address: '+15550000001', name: 'Riley')];
      AppShellState? shell;
      if (desktop) {
        await open(t, shell: true);
        shell = t.state<AppShellState>(find.byType(AppShell));
        shell.openThread(1, people);
      } else {
        await pumpScreen(
          t,
          await loadSheet(t),
          const ThreadScreen(thread: 1, people: people),
          app,
          size: const Size(680, 980),
        );
      }
      await settle(t);
      final join = find.byWidgetPredicate((w) => w is IconTap && w.label == 'Join voice');
      expect(join, findsOneWidget);
      final running = connected(channel);
      await t.tap(join);
      await settle(t);
      expect(Voice.instance.session, same(running));
      if (shell != null) {
        expect(shell.paneShowing, 'voice');
      } else {
        expect(find.byType(VoiceScreen), findsOneWidget);
      }
      await close(t);
    });
  }

  test('The conversation list rejects an unknown row instead of assigning it a text key', () {
    expect(() => listKey('bad'), throwsArgumentError);
  });
  testWidgets('Mark all reports a failed SMS receipt while reading another thread and a local space', (t) async {
    final channel = space();
    phone.conversations.first['unread'] = true;
    Sms.calls = _Rejected(Sms.calls);
    await open(t);
    expect(Voice.instance.unreadIn(channel), 1);
    await t.tap(find.byKey(const ValueKey('quick-mark-read')));
    await settle(t);
    expect(Voice.instance.unreadIn(channel), 0);
    expect(phone.asked, contains('markRead 1'));
    expect(find.text('2 marked as read. 1 could not be marked.'), findsOneWidget);
    expect(t.widget<ConversationRow>(find.widgetWithText(ConversationRow, 'Jo')).conversation.unread, isTrue);
    await close(t);
  });
  testWidgets('Hovering and wheeling over a just-read conversation keeps its position until the list is idle', (
    t,
  ) async {
    AppCore.clock = t.binding.clock.now;
    addTearDown(() => AppCore.clock = DateTime.now);
    await open(t);
    double y(String name) => t.getCenter(find.text(name)).dy;
    expect(y('Jo'), lessThan(y('Riley')));
    await t.tap(find.byKey(const ValueKey('quick-mark-read')));
    await settle(t);
    await t.pump(const Duration(seconds: 100));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(2, 2));
    final point = t.getCenter(find.text('Jo'));
    await mouse.moveTo(point);
    await t.pump(const Duration(seconds: 30));
    expect(y('Jo'), lessThan(y('Riley')));
    await t.sendEventToBinding(PointerScrollEvent(position: point, scrollDelta: const Offset(0, 40)));
    await t.pump(const Duration(seconds: 100));
    expect(y('Jo'), lessThan(y('Riley')));
    await mouse.removePointer();
    await t.pump(const Duration(seconds: 25));
    await settle(t);
    expect(y('Riley'), lessThan(y('Jo')));
    await close(t);
  });
  testWidgets('An active list drag defers sorting through the timeout until the pointer lifts', (t) async {
    AppCore.clock = t.binding.clock.now;
    addTearDown(() => AppCore.clock = DateTime.now);
    await open(t);
    await t.tap(find.byKey(const ValueKey('quick-mark-read')));
    await settle(t);
    double y(String name) => t.getCenter(find.text(name)).dy;
    final hand = await t.startGesture(t.getCenter(find.text('Jo')));
    await hand.moveBy(const Offset(0, -35));
    await t.pump(const Duration(seconds: 125));
    expect(y('Jo'), lessThan(y('Riley')));
    await hand.cancel();
    await settle(t);
    expect(y('Jo'), lessThan(y('Riley')));
    await t.pump(const Duration(seconds: 125));
    await settle(t);
    expect(y('Jo'), greaterThan(y('Riley')));
    await close(t);
  });

  testWidgets('The empty list opens text settings in the shell without enabling texts', (t) async {
    final previous = Sms.textsOff;
    Sms.textsOff = true;
    addTearDown(() => Sms.textsOff = previous);
    phone.conversations.clear();
    await open(t, shell: true);
    await select(t, 'Turn on texts');
    expect(t.state<AppShellState>(find.byType(AppShell)).settingsSection.value, 'texts');
    expect(Sms.textsOff, isTrue);
    await close(t);
  });

  testWidgets('The Graphite development warning links directly to the plugins section in Developer', (t) async {
    app.set('dev_mode', 'on');
    final plugin = _DevTickets();
    final registry = PluginRegistry.instance = PluginRegistry([plugin]);
    registry.setOn(plugin, AppStore(app), true);
    app.setTheme('dark');
    await pumpScreen(
      t,
      await loadSheet(t),
      const AppShell(),
      app,
      size: const Size(1280, 970),
      platform: 'desktop',
      theme: 'dark',
    );
    final warning = find.byKey(const ValueKey('dev-plugins-on'));
    expect(warning, findsOneWidget);
    await t.tap(warning);
    await settle(t);
    expect(t.state<AppShellState>(find.byType(AppShell)).settingsSection.value, 'developer');
    expect(find.byKey(const ValueKey('settings-developer-Plugins in development')), findsOneWidget);
    await close(t);
  });

  testWidgets('A Dial-Up conversation hides its old preview until loading finishes', (t) async {
    final sheet = await loadSheet(t);
    final theme = TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
    Widget row(bool loading) => Center(
      child: ConversationRow(
        conversation: Conversation.from(phone.conversations.first),
        loadingPreview: loading,
        onPress: () {},
        onLongPress: () {},
      ),
    );
    await pumpScreen(t, theme, row(true), app);
    expect(find.text('Riley'), findsOneWidget);
    expect(find.byType(BonedText), findsWidgets);
    expect(find.text('New plans', findRichText: true), findsNothing);
    await pumpScreen(t, theme, row(false), app);
    expect(find.text('New plans', findRichText: true), findsOneWidget);
    await close(t);
  });

  testWidgets('A phone too old to support deletion gets an update prompt on a full swipe', (t) async {
    Sms.calls = _Paired(Sms.calls);
    await open(t);
    await swipe(t, 'swipe-2');
    expect(find.textContaining('Update Uplink on your phone'), findsOneWidget);
    expect(phone.conversations, hasLength(2));
    await close(t);
  });
  testWidgets('Deleting a network chat with a swipe asks first and keeps the chat until consent', (t) async {
    final chat = InboxChat(network: 'telegram', id: '12', title: 'Taylor', date: DateTime.now());
    final tg = FakeNetwork('telegram', 'Telegram', [chat], {});
    Inbox.instance = Inbox.of([tg]);
    await open(t);
    await swipe(t, 'swipe-inbox-telegram-12');
    expect(find.textContaining('Delete this chat on Telegram?'), findsOneWidget);
    expect(find.text("Delete, and don't ask again"), findsOneWidget);
    expect(tg.chats, [chat]);
    await close(t);
  });
  for (final action in ['menu', 'delete', 'leave']) {
    testWidgets('A space row opens the $action action without leaving the space', (t) async {
      final channel = space();
      await open(t);
      if (action == 'menu') {
        await t.longPress(find.text(channel.name));
        await settle(t);
        expect(find.text('Export chat'), findsOneWidget);
        expect(find.text('Delete space'), findsOneWidget);
      } else if (action == 'leave') {
        await t.longPress(find.text(channel.name));
        await settle(t);
        await t.tap(find.text('Leave space'));
        await settle(t);
        expect(find.textContaining('Leave Painting club?'), findsOneWidget);
      } else {
        // It can't be pinned, so nothing is behind it on the other side.
        await swipe(t, 'swipe-space-${channel.room}', left: false);
        expect(find.textContaining('Painting club?'), findsNothing);
        await swipe(t, 'swipe-space-${channel.room}');
        expect(find.textContaining('Delete Painting club?'), findsOneWidget);
      }
      expect(Voice.instance.channels, contains(channel));
      await close(t);
    });
  }
  testWidgets('An empty main list keeps its archived row and opens the archived conversations', (t) async {
    for (final c in phone.conversations) {
      c['archived'] = true;
    }
    await open(t);
    expect(find.text('Riley'), findsNothing);
    await t.tap(find.byKey(const ValueKey('archived-row-label')));
    await settle(t);
    expect(find.text('Riley'), findsOneWidget);
    expect(find.text('Jo'), findsOneWidget);
    await close(t);
  });
  testWidgets('The shell replaces a temporary chat with the thread returned for the first text', (t) async {
    final adapter = _NewText(Sms.calls);
    Sms.calls = adapter;
    await open(t, shell: true);
    final shell = t.state<AppShellState>(find.byType(AppShell));
    shell.openThread(-42, const [Person(address: '+15550000001', name: 'Riley')]);
    await settle(t);
    expect(shell.thread, -42);
    final field = find.descendant(of: find.byType(ThreadScreen), matching: find.byType(EditableText));
    await t.enterText(field, 'First text');
    await settle(t);
    await t.tap(find.byKey(const ValueKey('composer-send')));
    await settle(t);
    expect(adapter.sent, ['First text']);
    expect(shell.thread, 1);
    expect(t.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, 1);
    await close(t);
  });

  testWidgets('The conversation background menu mutes only the thread open beside the list', (t) async {
    await open(t, shell: true);
    await select(t, 'Riley');
    final area = t.getRect(find.byType(ThreadScreen));
    await t.tapAt(area.center, buttons: kSecondaryButton);
    await settle(t);
    await select(t, 'Mute notifications');
    expect(phone.asked, contains('muted 1 true'));
    expect(phone.conversations.first['muted'], isTrue);
    expect(phone.conversations.last['muted'], isFalse);
    expect(find.textContaining('Messages still arrive'), findsWidgets);
    await close(t);
  });

  testWidgets('The list background menu opens a new conversation in the desktop pane', (t) async {
    await open(t, shell: true);
    final area = t.getRect(find.byType(ConversationsScreen).first);
    await t.tapAt(Offset(area.center.dx, area.bottom - 210), buttons: kSecondaryButton);
    await settle(t);
    await select(t, 'New chat');
    expect(find.byType(ComposeScreen), findsOneWidget);
    expect(find.byType(ConversationsScreen), findsOneWidget);
    await close(t);
  });
  testWidgets('A plugin can jump to another listed conversation while a stale target is ignored', (t) async {
    PluginRegistry.instance = PluginRegistry([_Jump()]);
    await open(t);
    for (final menu in ['Missing thread', 'Related thread']) {
      await t.longPress(find.text('Riley'));
      await settle(t);
      await select(t, menu);
      if (menu == 'Missing thread') expect(find.byType(ThreadScreen), findsNothing);
    }
    expect(t.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, 2);
    await close(t);
  });
}
