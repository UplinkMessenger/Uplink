// Finding your way in a space's chat (lib/ui/calls/hangout_screen.dart): threads, search results, pins, tips and message
// menus. Two spaces can hold the same message ID, so a stale tap must never act on the other space.
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/snooze.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/stardust/stardust_bridge_api.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/stardust/tips.dart';
import 'package:ghost_messaging/ui/chat/chat_rows.dart' show ChatListView;
import 'package:ghost_messaging/ui/chat/emoji_picker.dart';
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/chat/message_line.dart';
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart';
import 'package:ghost_messaging/ui/spaces/space_thread.dart';
import 'package:ghost_messaging/ui/wallet/tips_ui.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/files/chat_uploads.dart' show OutgoingFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind, VoiceChannel;
import 'package:glacier/glacier.dart';
import 'package:uplink_crypto/crypto.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';
import '../../support/space_store.dart';

void main() {
  final v = Voice.instance;
  Future<HangoutRoom> chat(SpaceHarness h, {VoiceChannel? of, SpaceKind kind = SpaceKind.voice}) async {
    final room = h.room(threaded: true, of: of, kind: kind);
    addTearDown(room.close);
    await room.debugHear(const []);
    return room;
  }

  Future<void> show(WidgetTester tester, SpaceHarness h, Widget page, {bool bevel = false}) async {
    final sheet = bevel ? TokenSheet.kept([...h.sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]) : h.sheet;
    await pumpScreen(tester, sheet, page, AppState(), size: const Size(1130, 940));
  }

  Future<({ValueNotifier<HangoutRoom> active, HangoutRoom next})> switchable(WidgetTester tester) async {
    final h = await SpaceHarness.load(tester);
    final current = ValueNotifier(await chat(h));
    addTearDown(current.dispose);
    final next = await chat(h);
    await show(
      tester,
      h,
      ValueListenableBuilder<HangoutRoom>(
        valueListenable: current,
        builder: (_, room, _) => HangoutChat(room: room),
      ),
    );
    return (active: current, next: next);
  }

  tearDown(() {
    HangoutChat.threadAsked.value = null;
    v.clearHangouts();
  });

  testWidgets('selecting a thread from another space opens that thread when the pane changes', (tester) async {
    final (:active, :next) = await switchable(tester);
    HangoutChat.threadAsked.value = (seed: next.channel.seed, root: '1', write: true);
    expect(find.byType(SpaceThreadView), findsNothing);
    active.value = next;
    await settle(tester);
    final thread = tester.widget<SpaceThreadView>(find.byType(SpaceThreadView));
    expect(thread.room, next);
    expect(thread.root.id, '1');
    expect(thread.write, isTrue);
    expect(HangoutChat.threadAsked.value, isNull);
  });

  testWidgets('a pending callback from the previous room cannot open another thread with the same ID', (tester) async {
    final (:active, :next) = await switchable(tester);
    HangoutChat.threadAsked.value = (seed: active.value.channel.seed, root: '1', write: false);
    active.value = next;
    await settle(tester);
    expect(find.byType(SpaceThreadView), findsNothing);
    expect(HangoutChat.threadAsked.value, isNull);
  });

  testWidgets('a search result for a threaded reply survives changing spaces in place', (tester) async {
    final (:active, :next) = await switchable(tester);
    final key = Snoozed.space(next.channel.room);
    addTearDown(() => Snoozed.instance.takeShow(key));
    Snoozed.instance.showOnOpen(key, 't2');
    active.value = next;
    await settle(tester);
    expect(tester.widget<SpaceThreadView>(find.byType(SpaceThreadView)).room, next);
    expect(find.textContaining('The new one with the robots', findRichText: true), findsWidgets);
    expect(Snoozed.instance.takeShow(key), isNull);
  });

  testWidgets('deleting a message just before navigation never deletes a matching ID from another space', (tester) async {
    final (:active, :next) = await switchable(tester);
    final previous = active.value;
    await tester.longPress(find.byKey(const ValueKey('4')).first);
    await settle(tester);
    final remove = find.text('Delete for everyone');
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    active.value = next;
    await settle(tester);
    expect(next.messages.map((m) => m.id), contains('4'));
    expect(previous.messages.map((m) => m.id), isNot(contains('4')));
  });

  testWidgets('old search and thread links explain deleted messages and still open valid replies', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = await chat(h);
    await show(tester, h, HangoutChat(room: room, showMessage: 'missing'));
    expect(find.textContaining("message isn't here any more"), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    HangoutChat.threadAsked.value = (seed: room.channel.seed, root: 'missing', write: false);
    await settle(tester);
    expect(HangoutChat.threadAsked.value, isNull);
    expect(find.byType(HangoutChat), findsOneWidget);
    expect(find.textContaining("thread isn't here any more"), findsOneWidget);
    final key = Snoozed.space(room.channel.room);
    Snoozed.instance.showOnOpen(key, '3');
    await settle(tester);
    expect(find.byType(SpaceThreadView), findsNothing);
    Snoozed.instance.showOnOpen(key, 't1');
    await settle(tester);
    expect(tester.widget<SpaceThreadView>(find.byType(SpaceThreadView)).root.id, '1');
  });

  testWidgets('the wide beveled transcript shows callers, status changes and outgoing files', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = await chat(h)..opened = true;
    room.present['a'] = const HangoutPerson('a', name: 'Maya');
    room.present['c'] = const HangoutPerson('c', name: 'Riley');
    room.outgoing.add(
      OutgoingMessage(
        id: 'new',
        text: 'Outline',
        files: [OutgoingFile(path: '/unread/meeting.pdf', name: 'meeting.pdf', size: 12, mime: 'application/pdf')],
        at: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    v.putLook(room.channel.room, ['c']);
    addTearDown(() => v.putLook(room.channel.room, []));
    await show(tester, h, HangoutChat(room: room), bevel: true);
    expect(find.text('People Here: 1'), findsOneWidget);
    expect(find.byType(SpaceOutgoing), findsOneWidget);
    v.putLook(room.channel.room, ['a', 'c']);
    await settle(tester);
    expect(find.text('People Here: 2'), findsOneWidget);
    expect(find.textContaining('has entered the room.', findRichText: true), findsWidgets);
    v.putLook(room.channel.room, ['a']);
    await settle(tester);
    expect(find.textContaining('has left the room.', findRichText: true), findsWidgets);
    expect(find.text('People Here: 1'), findsOneWidget);
  });

  testWidgets('the beveled message menu copies, replies and deletes the selected line', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = await chat(h);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    await show(tester, h, HangoutChat(room: room), bevel: true);
    Future<void> choose(String id, String action) async {
      final row = find.descendant(of: find.byKey(ValueKey(id)), matching: find.byType(MessageLine));
      await tester.longPress(row);
      await settle(tester);
      final item = find.text(action);
      await tester.ensureVisible(item);
      await tester.tap(item);
      await settle(tester);
    }

    await choose('1', 'Copy');
    expect(copied, room.messages.first.text);
    await choose('1', 'Reply');
    await tester.enterText(find.byType(EditableText).first, 'Okay');
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('composer-send')));
    await settle(tester);
    expect(room.messages.last.reply, isNotNull);
    await choose('4', 'Delete for everyone');
    expect(room.messages.map((m) => m.id), isNot(contains('4')));
    await choose('1', 'Reply in thread');
    expect(tester.widget<SpaceThreadView>(find.byType(SpaceThreadView)).root.id, '1');
  });

  testWidgets('joining a space while offline leaves the chat in place and explains the failure', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = await chat(h);
    v.putHangout(room);
    await show(tester, h, HangoutScreen(channel: room.channel), bevel: true);
    await tester.tap(find.text('Join voice'));
    await settle(tester);
    expect(find.textContaining("Couldn't join"), findsOneWidget);
    expect(find.byType(HangoutChat), findsOneWidget);
    expect(v.session, isNull);
  });

  testWidgets('a removed participant sees the reason in place of a composer', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = await chat(h, of: VoiceChannel.make('Friday hang', owner: NetCrypto.hex(NetKeys.generate().public)))..opened = true;
    v.putHangout(room);
    await room.putsOut();
    await show(tester, h, HangoutScreen(channel: room.channel));
    expect(find.text('You were removed from this space.'), findsOneWidget);
    expect(find.byType(SpaceComposer), findsNothing);
  });

  testWidgets('chat rows group consecutive authors and regroup when the first line is deleted', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = h.room();
    addTearDown(room.close);
    await show(tester, h, HangoutChat(room: room));
    Finder line(String id) => find.descendant(of: find.byKey(ValueKey(id)), matching: find.byType(FlatLine));
    FlatLine row(String id) => tester.widget<FlatLine>(line(id));
    expect(row('1').name, 'Maya Chen');
    expect(row('1').first, isTrue);
    expect(row('2').first, isFalse);
    expect(row('3').first, isTrue);
    expect(row('4').name, 'Me');
    await tester.longPress(line('1'));
    await settle(tester);
    await tester.tap(find.text('Delete for everyone'));
    await settle(tester);
    expect(room.messages.map((m) => m.id), isNot(contains('1')));
    expect(row('2').first, isTrue);
    expect(row('2').name, 'Maya Chen');
  });

  testWidgets('a thread lists only files queued for that conversation', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = await chat(h);
    final root = room.messages.first;
    for (final id in ['elsewhere', root.id]) {
      room.outgoing.add(
        OutgoingMessage(
          id: 'upload-$id',
          thread: id,
          text: 'Draft',
          files: [OutgoingFile(path: '/local/$id.pdf', name: '$id.pdf', size: 123, mime: 'application/pdf')],
          at: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
    await show(tester, h, SpaceThreadScreen(room: room, root: root));
    expect(tester.widget<SpaceThreadScreen>(find.byType(SpaceThreadScreen)).usagePage, 'space/thread');
    expect(find.byType(SpaceGoing), findsOneWidget);
    expect(tester.widget<SpaceGoing>(find.byType(SpaceGoing)).message.id, 'upload-${root.id}');
    expect(SpaceThreadPanel.widthIn(SpaceThreadPanel.besideAt), 300);
    expect(SpaceThreadPanel.widthIn(940), 376);
    expect(SpaceThreadPanel.widthIn(1680), 420);
  });

  group('space chat controls', () {
    testWidgets('beveled text rooms show readers including people outside a call', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = await chat(h, kind: SpaceKind.text)..opened = true;
      await room.greets(const HangoutPerson('a', name: 'Maya'));
      await room.greets(const HangoutPerson('c', name: 'Riley'));
      await show(tester, h, HangoutChat(room: room), bevel: true);
      expect(find.text('People Here: 3'), findsOneWidget);
      expect(find.text('You'), findsWidgets);
      expect(find.text('Join voice'), findsNothing);
    });

    testWidgets('a pending call cannot be joined twice from the people tab', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = await chat(h);
      final c = room.channel;
      v.putHangout(room);
      v.putLook(c.room, ['a']);
      v.joining = c;
      addTearDown(() {
        v.joining = null;
        v.putLook(c.room, const []);
      });
      await pumpScreen(tester, h.sheet, HangoutScreen(channel: c), AppState());
      expect(find.text('Joining…'), findsOneWidget);
      await tester.tap(find.text('Joining…'));
      await settle(tester);
      expect(v.joining, c);
      expect(find.textContaining("Couldn't join"), findsNothing);
    });

    testWidgets('the space title opens its menu and description editor', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = await chat(h);
      v.putHangout(room);
      await show(tester, h, HangoutScreen(channel: room.channel));
      await tester.tap(find.byKey(const ValueKey('space-title-menu')));
      await settle(tester);
      expect(find.text('Space settings'), findsOneWidget);
      await tester.tap(find.text('Edit description'));
      await settle(tester);
      expect(find.byType(EditableText), findsOneWidget);
    });

    testWidgets('double tap resets both the pane ratio and the saved preference', (tester) async {
      final h = await SpaceHarness.load(tester);
      final app = AppState();
      await pumpScreen(
        tester,
        h.sheet,
        const SpaceSplit(call: Text('Call'), chat: Text('Chat')),
        app,
        size: const Size(900, 940),
      );
      final handle = find.byKey(const ValueKey('space-split-handle'));
      double height() => tester.getSize(find.byKey(const ValueKey('space-split-call'))).height;
      final original = height();
      await tester.drag(handle, const Offset(0, 96));
      await settle(tester);
      expect(height(), greaterThan(original));
      expect(app.choice(SpaceSplit.pref, ''), isNotEmpty);
      await tester.tap(handle);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(handle);
      await settle(tester);
      expect(height(), original);
      expect(app.choice(SpaceSplit.pref, ''), isEmpty);
    });
  });

  group('message actions', () {
    testWidgets('more reactions opens the full picker for the selected message', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = await chat(h);
      final message = room.messages.first;
      await show(tester, h, HangoutChat(room: room));
      await tester.longPress(find.text(message.text, findRichText: true).first);
      await settle(tester);
      await tester.drag(find.byKey(const ValueKey('reaction-pick-row')), const Offset(-1000, 0));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('react-more')));
      await settle(tester);
      expect(find.byType(EmojiSheet), findsOneWidget);
      expect(find.text('Reply'), findsNothing);
    });

    testWidgets('the tip page targets the author and the receipt appears on that message only', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = await chat(h);
      final message = room.messages.first;
      final previousBook = TipBook.instance;
      final previous = StardustV2.instance;
      final book = TipBook.instance = TipBook();
      StardustV2.instance = StardustV2(api: () => throw StateError('offline'));
      Me.instance.seedChain({'chain': 10143, 'token': '0xaeeA20c8B730bE209a62D8D82375662ac8A1D7ab', 'balance': 900});
      addTearDown(() {
        TipBook.instance = previousBook;
        StardustV2.instance = previous;
        Me.instance.seedChain(null);
        book.dispose();
      });
      await show(tester, h, HangoutChat(room: room));
      await tester.longPress(find.text(message.text, findRichText: true).first);
      await settle(tester);
      await tester.tap(find.text('Tip stardust'));
      await settle(tester);
      final screen = tester.widget<TipScreen>(find.byType(TipScreen));
      expect(screen.to, message.from);
      expect(screen.name, message.name);
      final id = 'ab' * 16;
      expect(screen.hashFor(id), tipHashInSpace(room.channel.chatRoom, message.id));
      // Supply a confirmed local receipt without contacting a relay or spending anything.
      book.madeHere(StardustTipPaid(id: id, from: room.me, to: message.from, n: 25, m: screen.hashFor(id)));
      expect(await screen.said(25, id), isTrue);
      Navigator.of(tester.element(find.byType(TipScreen))).pop();
      await settle(tester);
      expect(tester.widget<TipBadge>(find.byType(TipBadge)).tally, const TipTally(25, 1));
      await tester.tap(find.byKey(const ValueKey('tips-1')));
      await settle(tester);
      expect(find.text('You · 25 stardust'), findsOneWidget);
    });
  });

  group('message navigation', () {
    testWidgets('the background menu can open members without acting on a nearby message', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = await chat(h);
      await show(tester, h, HangoutChat(room: room));
      final list = find.byType(ChatListView);
      await tester.tapAt(tester.getTopLeft(list) + const Offset(10, 14), buttons: kSecondaryButton);
      await settle(tester);
      expect(find.text('Space settings'), findsOneWidget);
      expect(find.text('Reply'), findsNothing);
      await tester.tap(find.text('Members'));
      await settle(tester);
      expect(find.byType(SpaceMembers), findsOneWidget);
    });

    testWidgets('discarding a failed upload in a thread leaves another chat upload in place', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = await chat(h);
      final root = room.messages.first;
      for (final id in ['second', root.id]) {
        room.outgoing.add(
          OutgoingMessage(
            id: 'upload-$id',
            thread: id,
            text: 'Draft',
            files: [OutgoingFile(path: '/local/$id.pdf', name: '$id.pdf', size: 123, mime: 'application/pdf')..error = 'Offline'],
            at: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
      await show(tester, h, SpaceThreadScreen(room: room, root: root));
      expect(find.byType(SpaceGoing), findsOneWidget);
      await tester.tap(find.text("Don't send"));
      await settle(tester);
      expect(find.byType(SpaceGoing), findsNothing);
      expect(room.outgoing.single.thread, 'second');
    });

    testWidgets('a pin and a thread menu can both take readers to the same parent message', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = await chat(h);
      final root = room.messages.first;
      expect(await room.setPin(root.id), isTrue);
      await show(tester, h, HangoutChat(room: room));
      final pinned = find.byKey(const ValueKey('space-pinned'));
      await tester.tap(pinned);
      await settle(tester);
      expect(tester.widget<Text>(find.byKey(const ValueKey('space-pinned-words'))).data, root.text);
      await tester.longPress(find.byKey(const ValueKey('thread-card')));
      await settle(tester);
      await tester.tap(find.text('Jump to parent'));
      await settle(tester);
      expect(find.byType(SpaceThreadView), findsNothing);
      expect(room.pinned, root.id);
      expect(find.textContaining('too far back'), findsNothing);
    });
  });
}
