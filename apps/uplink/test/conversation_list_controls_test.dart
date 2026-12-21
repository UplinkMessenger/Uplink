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
import 'package:ghost_messaging/ui/compose.dart';
import 'package:ghost_messaging/ui/conversations.dart';
import 'package:ghost_messaging/ui/list_order.dart';
import 'package:ghost_messaging/ui/shell.dart';
import 'package:ghost_messaging/ui/thread.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import 'inbox_screens_test.dart' show FakeNetwork;
import 'support/list_harness.dart';
import 'support/open_space_fakes.dart' show FakeHub, FakeRoute;
import 'support/test_plugins.dart' show TicketsPlugin;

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

  VoiceChannel space() {
    final before = Voice.instance.own;
    final channel = VoiceChannel(seed: '62' * 32, name: 'Painting club', kind: SpaceKind.text);
    final room = HangoutRoom(
      channel: channel,
      route: FakeRoute(FakeHub(), 'me'),
      store: MemoryHangoutStore(),
      name: 'Me',
    );
    room.messages = [
      HangoutMessage(id: 'new', from: 'alex', name: 'Alex', text: 'Hello', at: DateTime.now().millisecondsSinceEpoch),
    ];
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

  test('The conversation list rejects an unknown row instead of assigning it a text key', () {
    expect(() => listEntry('bad'), throwsArgumentError);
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
    ListHold.clock = t.binding.clock.now;
    addTearDown(() => ListHold.clock = DateTime.now);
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
      } else {
        await swipe(t, 'swipe-space-${channel.room}', left: action == 'delete');
        expect(find.textContaining('${action == "delete" ? "Delete" : "Leave"} Painting club?'), findsOneWidget);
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
