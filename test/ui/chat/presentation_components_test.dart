import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/desktop/window_size.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/packs/resource_pack.dart';
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage;
import 'package:ghost_messaging/ui/chat/conversations.dart' show ConversationRow, ConversationsScreen;
import 'package:ghost_messaging/ui/dialup/dialup.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/chat/message_line.dart';
import 'package:ghost_messaging/ui/orbit/orbit_scene.dart';
import 'package:ghost_messaging/ui/look/ripple_avatar.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/workspace/workspace_pages.dart' show openWorkspaceAside;
import 'package:ghost_messaging/ui/chat/translated_card.dart';

import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

/// Exercise the retained presentation components without making retired
/// presets selectable again or downloading any third-party texture pack.
Future<void> _window(WidgetTester tester, Widget child, {bool sprites = false, ListPhone? phone}) async {
  (phone ?? ListPhone(const [])).install();
  final sheet = await loadSheet(tester);
  final extra = TokenSheet.parse(':root { --app-chrome-style: bevel; --app-chrome-sprites: ${sprites ? "pack" : "none"}; }');
  await pumpScreen(tester, TokenSheet.kept([...sheet.rules, ...extra.rules]), child, AppState(), direction: TextDirection.rtl);
}

void main() {
  testWidgets('the same workspace action opens and dismisses a desktop side pane', (tester) async {
    ListPhone([]).install();
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), AppState(), size: const Size(1280, 800), platform: 'desktop');
    await settle(tester);
    final shell = AppShellState.live!;
    shell.show(Builder(builder: (context) => Center(child: GestureDetector(
      onTap: () => openWorkspaceAside(context, const Center(child: Text('Channel details')), 'channel-details'),
      child: const Text('Toggle details'),
    ))), showing: 'workspace:example');
    await settle(tester);
    await tester.tap(find.text('Toggle details'));
    await settle(tester);
    expect(shell.asideOpen, 'channel-details');
    expect(find.text('Channel details'), findsOneWidget);
    await tester.tap(find.text('Toggle details'));
    await settle(tester);
    expect(shell.asideOpen, isNull);
    expect(find.text('Channel details'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('desktop conversation stepping follows the visible order and stays at each end', (tester) async {
    ListPhone([
      ListPhone.conversation(8, '+15551230008', 'Second', minutes: 10, name: 'Sam'),
      ListPhone.conversation(2, '+15551230002', 'First', minutes: 1, name: 'Maya'),
    ]).install();
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), AppState(), size: const Size(1280, 800), platform: 'desktop');
    await settle(tester);
    final shell = AppShellState.live!;
    final order = ConversationsScreen.live!.order.map((c) => c.id).toList();
    expect(order, unorderedEquals([2, 8]));
    for (final (direction, expected) in [(1, order.first), (1, order.last), (1, order.last), (-1, order.first), (-1, order.first)]) {
      expect(shell.stepConversation(direction), isTrue);
      await settle(tester);
      expect(shell.thread, expected);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compact conversation rows preserve draft and mention priority, selection and actions', (tester) async {
    var pressed = 0, held = 0;
    Widget row(int id, String name, {String? draft, bool selected = false}) => ConversationRow(
      conversation: Conversation(
        id: id,
        date: DateTime(2026),
        people: [Person(address: '+1555123000$id', name: name)],
        snippet: 'Last message',
        unread: true,
        error: false,
        archived: false,
        encrypted: selected,
        draft: draft,
        pinned: selected,
        muted: selected,
      ),
      selecting: selected,
      selected: selected,
      mentioned: selected,
      unreadCount: selected ? 3 : null,
      live: selected ? 2 : null,
      summary: 'A summary',
      onPress: () => pressed++,
      onLongPress: () => held++,
    );
    await _window(
      tester,
      Column(
        children: [
          row(1, 'Jo', draft: 'Meet\nat noon', selected: true),
          row(2, 'Sam'),
        ],
      ),
    );
    expect(find.text('Jo (@3)'), findsOneWidget);
    expect(find.text('Draft: Meet at noon'), findsOneWidget);
    expect(find.text('Sam (new)'), findsOneWidget);
    expect(find.text('» A summary'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'Jo, selected\b')), findsOneWidget);
    await tester.tap(find.text('Sam (new)'));
    await tester.longPress(find.text('Jo (@3)'));
    await settle(tester);
    expect((pressed, held), (1, 1));
  });

  testWidgets('text transcript orders days, retains the failed line, and copies only the selected message', (tester) async {
    const person = Person(address: '+15551230009', name: 'Maya');
    final phone = ListPhone([ListPhone.conversation(8, person.address, 'Check in', name: person.name)]);
    final today = DateTime(2026, 1, 3, 12);
    phone.messages[8] = [
      for (final (id, text, state, ago) in [(3, 'Check in', 'failed', 0), (2, 'Meet at noon', 'received', 10), (1, 'At the park', 'delivered', 1440)])
        {
          'id': id,
          'kind': 'sms',
          'address': person.address,
          'body': text,
          'date': today.subtract(Duration(minutes: ago)).millisecondsSinceEpoch,
          'outgoing': state != 'received',
          'state': state,
          'read': true,
        },
    ];
    await _window(tester, const ThreadScreen(thread: 8, people: [person]), phone: phone);
    await settle(tester);
    Finder line(String body) => find.byWidgetPredicate((w) => w is MessageLine && w.body == body);
    final received = line('Meet at noon');
    expect(tester.widget<MessageLine>(received).name, 'Maya');
    expect(tester.widget<MessageLine>(line('Check in')).failed, isTrue);
    expect(tester.getTopLeft(line('At the park')).dy, lessThan(tester.getTopLeft(received).dy));
    expect(tester.getTopLeft(received).dy, lessThan(tester.getTopLeft(line('Check in')).dy));
    final headings = tester.widgetList<HostLine>(find.byType(HostLine)).map((h) => h.text);
    expect(headings, containsAll([HostLine.day(today).text, HostLine.day(today.subtract(const Duration(days: 1))).text]));
    await tester.longPress(received);
    await settle(tester);
    await tester.tap(find.text('Copy text'));
    await settle(tester);
    expect(phone.copied, ['Meet at noon']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('group transcript distinguishes host events, edits and a failed reply', (tester) async {
    final now = DateTime(2026, 1, 3, 12);
    final chat = InboxChat(network: 'signal', id: 'g', title: 'Walkers', date: now, snippet: 'On my way', group: true);
    final network = FakeNetwork(
      'signal',
      'Signal',
      [chat],
      {
        chat.id: [
          InboxMessage(id: 'a', text: 'Jo joined', date: now.subtract(const Duration(days: 1)), mine: false, event: true),
          InboxMessage(id: 'b', text: 'Meet at noon', date: now.subtract(const Duration(minutes: 3)), mine: false, sender: 'Jo', edited: true),
          InboxMessage(id: 'c', text: 'On my way', date: now, mine: true, state: 'failed'),
        ],
      },
    );
    Inbox.instance = Inbox.of([network]);
    addTearDown(() => Inbox.instance = null);
    await _window(tester, InboxChatScreen(network: network, chatId: chat.id));
    await settle(tester);
    final hosts = tester.widgetList<HostLine>(find.byType(HostLine)).map((h) => h.text);
    expect(hosts, containsAll(['*** Jo joined ***', 'Messages here are sealed end to end.', '*** You are in "Walkers". ***']));
    final rows = tester.widgetList<MessageLine>(find.byType(MessageLine));
    expect(rows, hasLength(2));
    final edited = rows.singleWhere((r) => r.body == 'Meet at noon');
    expect(edited.name, 'Jo');
    expect(edited.edited, 'Edited');
    final failed = rows.singleWhere((r) => r.body == 'On my way');
    expect(failed.mine && failed.failed, isTrue);
    expect(failed.status, 'Not sent');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a compact transcript expands the connected people, marking who is in voice', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = h.room();
    addTearDown(room.dispose);
    room.present['a'] = const HangoutPerson('a', name: 'Maya Chen', inVoice: true);
    Voice.instance.putLook(room.channel.room, const ['a']);
    addTearDown(() => Voice.instance.putLook(room.channel.room, const []));
    await _window(tester, HangoutChat(room: room));
    await settle(tester);
    final bar = find.textContaining('People Here:');
    expect(bar, findsOneWidget);
    await tester.tap(bar);
    await settle(tester);
    expect(find.bySemanticsLabel('Maya Chen, in voice'), findsOneWidget);
    await tester.tap(bar);
    await settle(tester);
    expect(find.bySemanticsLabel('Maya Chen, in voice'), findsNothing);
    await _window(tester, SpaceMembers(room: room));
    await settle(tester);
    final maya = tester.widgetList<RippleAvatar>(find.byType(RippleAvatar)).singleWhere((avatar) => avatar.name == 'Maya Chen');
    expect(maya.ringed, isTrue);
  });

  testWidgets('a new website visitor is identified beside the message, never beside earlier messages', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = h.room();
    addTearDown(room.dispose);
    final c = room.channel;
    room.updateChannel(VoiceChannel(seed: c.seed, owner: c.owner, name: c.name, kind: c.kind, web: 1));
    room.messages = [
      ...room.messages,
      HangoutMessage(id: 'guest', from: 'visiting', name: 'Jo', text: 'Hello from the site', at: DateTime.now().millisecondsSinceEpoch),
    ];
    ListPhone(const []).install();
    await pumpScreen(tester, h.sheet, HangoutChat(room: room), AppState());
    await settle(tester);
    expect(find.byKey(const ValueKey('space-from-website-guest')), findsOneWidget);
    expect(find.text('From the website'), findsOneWidget);
  });

  testWidgets('the page title and the primary action are independently pressable', (tester) async {
    final calls = <String>[];
    await _window(
      tester,
      GhostPage(
        title: 'Book Club',
        subtitle: 'Members',
        onTitle: () => calls.add('title'),
        body: Center(
          child: RetroButton(label: 'Join', onPressed: () => calls.add('join')),
        ),
      ),
    );
    await tester.tap(find.text('Book Club'));
    await tester.tap(find.text('Join'));
    expect(calls, ['title', 'join']);
  });

  testWidgets('RTL title actions, toolbar, counter, segmented choice and composer stay independent', (tester) async {
    final calls = <String>[];
    await _window(
      tester,
      Column(
        children: [
          TitleBar(
            title: 'Chat',
            subtitle: 'Maya',
            onClose: () => calls.add('close'),
            actions: [TitleBarButton(glyph: TitleGlyph.help, label: 'Help', onPressed: () => calls.add('help'))],
          ),
          DialupPanel(
            child: Row(
              children: [
                DialupTool(icon: Lucide.plus, label: 'Attach', onPressed: () => calls.add('attach')),
                const DialupCount(count: 120),
                const DialupCheck(checked: true),
                const Expanded(child: DialupWell(child: Text('Hello'))),
                DialupSendButton(onPressed: () => calls.add('send')),
              ],
            ),
          ),
          const SizedBox(
            height: 44,
            child: RetroSegment(
              look: GlacierSegmentLook(
                label: Text('Open'),
                style: TextStyle(),
                padding: 8,
                selected: true,
                pressed: false,
                hovered: false,
                focused: false,
                disabled: false,
              ),
            ),
          ),
          const DialupSendButton(label: 'Disabled', onPressed: null),
        ],
      ),
    );
    expect(find.text('99+'), findsOneWidget);
    expect(find.byType(Sunken), findsWidgets);
    expect(tester.widget<Bevel>(find.descendant(of: find.byType(RetroSegment), matching: find.byType(Bevel))).style, BevelStyle.pressed);
    await tester.tap(find.text('Disabled'));
    for (final label in ['Attach', 'Send', 'Help', 'Back']) {
      await tester.tap(label == 'Send' ? find.text(label) : find.bySemanticsLabel(label));
      await settle(tester);
    }
    expect(calls, ['attach', 'send', 'help', 'close']);
  });

  testWidgets('a packed contact is round but its speaking tile keeps the four framed corners', (tester) async {
    const ink = Color(0xff336699);
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(ink, BlendMode.src);
    final picture = recorder.endRecording();
    final tile = picture.toImageSync(34, 34);
    final packs = ResourcePacks.instance;
    final saved = packs.current;
    addTearDown(() {
      packs.current = saved;
      tile.dispose();
      picture.dispose();
    });
    packs.current = ResourcePack(
      entry: const PackEntry(id: 'local', name: 'Fixture', author: 'Test', commit: 'local'),
      sprites: {'other/minimap_orb_frame_small': tile, 'other/window_close_button': tile, 'chatbox/buttons_background_stones': tile},
      colours: const PackColours(window: ink, panel: ink, parchment: ink, band: ink, button: ink, line: ink),
    );
    int closes = 0;
    await _window(
      tester,
      Column(
        children: [
          TitleBar(title: 'Call', titleChild: const Text('Studio'), onClose: () => closes++),
          const DialupFace(size: 44, child: Text('M')),
          const TalkingLine(
            corner: 17,
            width: 2,
            color: ink,
            child: VoiceFace(size: 44, child: Text('S')),
          ),
        ],
      ),
      sprites: true,
    );
    expect(find.descendant(of: find.byType(DialupBand), matching: find.text('Studio')), findsOneWidget);
    expect(find.descendant(of: find.byType(DialupFace), matching: find.byType(ClipOval)), findsOneWidget);
    expect(find.descendant(of: find.byType(VoiceFace), matching: find.byType(ClipRRect)), findsWidgets);
    final painters = tester.widgetList<CustomPaint>(find.byType(CustomPaint)).map((w) => w.painter);
    expect(painters.whereType<OrbPainter>().single.orb, same(tile));
    expect(painters.whereType<SquirclePainter>().single.orb, same(tile));
    await tester.tap(find.bySemanticsLabel('Back'));
    expect(closes, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a transcript keeps original words and distinguishes host and message actions', (tester) async {
    var notes = 0;
    Rect? selected;
    await _window(
      tester,
      Transcript(
        child: Column(
          children: [
            HostLine('Session started', onLongPress: () => notes++),
            MessageLine(name: 'Sam', nameColor: const Color(0xff884422), body: 'Ready for testing', onLongPress: (box) => selected = box),
            const TranslatePreview(),
          ],
        ),
      ),
    );
    expect(find.byType(TranslatePreview), findsOneWidget);
    expect(find.textContaining('dinner on Saturday?', findRichText: true), findsOneWidget);
    await tester.longPress(find.byType(HostLine));
    await settle(tester);
    expect(notes, 1);
    await tester.longPress(find.byType(MessageLine));
    await settle(tester);
    expect(selected?.isEmpty, isFalse);
    expect(notes, 1);
  });

  testWidgets('the extended Orbit welcome paints both banks without intercepting the entry action', (tester) async {
    ListPhone(const []).install();
    final old = DeskWindow.extended;
    addTearDown(() => DeskWindow.extended = old);
    DeskWindow.extended = true;
    int taps = 0;
    await pumpScreen(
      tester,
      await loadSheet(tester),
      OrbitScene(
        welcome: true,
        child: Center(
          child: GestureDetector(onTap: () => taps++, child: const Text('Enter')),
        ),
      ),
      AppState(),
      platform: 'desktop',
      size: const Size(1000, 760),
    );
    final art = find.byKey(const ValueKey('orbit-foreground'));
    for (var i = 0; i < 200 && art.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(art, findsOneWidget);
    expect(tester.getSize(art), const Size(684, 760));
    expect(tester.widget<IgnorePointer>(art).ignoring, isTrue);
    await tester.tap(find.text('Enter'));
    expect(taps, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
