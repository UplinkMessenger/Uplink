// The scroll bar of a long chat on a computer (lib/ui/chat/chat_spine.dart) and the photos it shows, and two other drawings
// in a chat: a voice message on its way out, and a vote changed on a poll.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:ghost_messaging/friends/file_card.dart';
import 'package:uplink_crypto/crypto.dart' show NetCrypto, NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/ui/chat/chat_rail.dart';
import 'package:ghost_messaging/ui/chat/chat_rows.dart';
import 'package:ghost_messaging/ui/chat/day_chapter.dart';
import 'package:ghost_messaging/ui/chat/poll_card.dart';
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart';
import 'package:ghost_messaging/ui/people/standing.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/ui/calls/voice.dart' show voiceClock;
import 'package:ghost_messaging/ui/calls/voice_strands.dart';
import 'package:ghost_messaging/files/chat_uploads.dart' show OutgoingFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/voice/voice_shape.dart';

import '../../support/list_harness.dart';
import '../../support/solid_png.dart';
import '../../support/space_call_harness.dart' show OfflineVoiceRoute;
import '../../support/space_store.dart';

const _day = Duration.millisecondsPerDay;
final _now = DateTime(2026, 12, 20, 15).millisecondsSinceEpoch;
const _maya = Person(address: '@maya', name: 'Maya Chen');

List<RailMark> _marks(int n, {int apart = _day}) => [
      for (var i = 0; i < n; i++) RailMark(id: '$i', at: _now - i * apart, who: i.isEven ? 'maya' : 'me', mine: i.isOdd, name: 'Maya', text: 'line $i'),
    ];

void main() {
  group('chat spine photos, drag-exit release, and wheel scroll', () {
    Future<ScrollController> openSpine(
      WidgetTester tester,
      List<RailMark> marks, {
      Map<int, Future<Uint8List?> Function()> Function()? photos,
    }) async {
      final sheet = await loadSheet(tester), c = ScrollController();
      addTearDown(c.dispose);
      await pumpScreen(
        tester,
        sheet,
        ChatRail(
          controller: c,
          marks: marks,
          chat: 'spine-cov',
          photos: photos,
          child: ChatListView.builder(
            controller: c,
            reverse: true,
            itemCount: marks.length,
            idOf: (i) => marks[i].id,
            itemBuilder: (_, i) => SizedBox(key: ValueKey('row-${marks[i].id}'), height: 48, child: Text(marks[i].text)),
          ),
        ),
        AppState(),
        size: const Size(900, 700),
        platform: 'desktop',
      );
      await tester.pumpAndSettle();
      return c;
    }

    Finder bar() => find.byKey(const ValueKey('chat-spine'));

    testWidgets('picks up to six spaced photos, skips out-of-range and crowded entries, and renders valid, empty, and unreadable thumbnails', (tester) async {
      final valid = solidPng(0x336699);
      final bad = Uint8List.fromList([1, 2, 3, 4, 5]);
      final asked = <int>[];
      Future<Uint8List?> Function() supply(int index, Uint8List? bytes) => () async {
            asked.add(index);
            return bytes;
          };

      await openSpine(
        tester,
        _marks(300),
        photos: () => {
          -1: supply(-1, valid),
          300: supply(300, valid),
          0: supply(0, valid),
          2: supply(2, valid),
          50: supply(50, null),
          100: supply(100, Uint8List(0)),
          150: supply(150, bad),
          200: supply(200, valid),
          250: supply(250, valid),
          299: supply(299, valid),
        },
      );

      final edge = tester.getRect(bar());
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset(edge.right - 4, edge.center.dy));
      await mouse.moveTo(Offset(edge.right - 4, edge.center.dy + 1));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump();

      expect(asked, [0, 50, 100, 150, 200, 250], reason: 'skips out-of-range (-1, 300), crowded (2), and stops after 6');
      final thumbs = find.byWidgetPredicate((w) => w is Image && w.width == 32 && w.height == 32);
      expect(thumbs, findsNWidgets(4), reason: 'three valid PNGs and one corrupt image routed through errorBuilder');
      expect(tester.takeException(), isNull);

      await mouse.moveTo(const Offset(40, 40));
      await tester.pumpAndSettle();
      await mouse.removePointer();
    });

    testWidgets('wheel scrolling over the spine scrolls the chat, and releasing a drag outside the bar closes it', (tester) async {
      final c = await openSpine(tester, _marks(300));
      final edge = tester.getRect(bar());
      expect(c.offset, 0);

      await tester.sendEventToBinding(PointerScrollEvent(
        position: Offset(edge.right - 4, edge.center.dy),
        kind: PointerDeviceKind.mouse,
        scrollDelta: const Offset(0, -240),
      ));
      await tester.pumpAndSettle();
      expect(c.offset, greaterThan(0), reason: 'pointer wheel over the spine bar scrolls the list');

      final mouse = await tester.startGesture(Offset(edge.right - 4, edge.center.dy), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(tester.getSize(bar()).width, greaterThan(edge.width));

      // Leave the spine MouseRegion while still holding, then release outside so _let closes the bar.
      await mouse.moveTo(Offset(40, edge.center.dy));
      await tester.pumpAndSettle();
      expect(tester.getSize(bar()).width, greaterThan(edge.width), reason: 'stays open while held');

      await mouse.up();
      await tester.pumpAndSettle();
      expect(tester.getRect(bar()), edge, reason: 'closes once released outside the spine');
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  group('ThreadScreen spine photo wiring', () {
    testWidgets('supplies MMS image parts and file-card thumbnails to the desktop spine and skips stickers', (tester) async {
      final png = solidPng(0x336699);
      final card = FileCard(
        seed: 'a' * 64,
        files: [
          SpaceFile(
            id: NetCrypto.hex(NetCrypto.randomBytes(16)),
            name: 'trip.png',
            size: png.length,
            mime: 'image/png',
            sha: '',
            key: NetCrypto.randomBytes(32),
            prefix: NetCrypto.randomBytes(8),
            by: _maya.address,
            byName: _maya.name!,
            at: 0,
            thumb: png,
          ),
        ],
      );

      final requestedParts = <int>[];
      final messages = <Map<String, Object?>>[
        for (var i = 0; i < 90; i++)
          {
            'id': 42000 + i,
            'kind': i == 2 || i == 10 ? 'mms' : 'sms',
            'address': _maya.address,
            'body': i == 45 ? card.words : 'Message $i in this thread',
            'date': _now - i * _day,
            'outgoing': i.isOdd,
            'state': i.isOdd ? 'delivered' : 'received',
            'read': true,
            if (i == 2)
              'parts': [
                {'id': 910001, 'type': 'image/png', 'name': 'photo.png'},
              ],
            if (i == 10)
              'parts': [
                {'id': 910002, 'type': 'image/png', 'name': 'ghost-sticker-wave.png'},
              ],
          },
      ];

      final phone = ListPhone([ListPhone.conversation(42, _maya.address, 'Photo')]);
      phone.messages[42] = messages;
      phone.readPart = (id) {
        requestedParts.add(id);
        return id == 910001 ? png : null;
      };
      phone.install();

      final sheet = await loadSheet(tester);
      await pumpScreen(
        tester,
        sheet,
        const ThreadScreen(thread: 42, people: [_maya]),
        AppState(),
        size: const Size(900, 700),
        platform: 'desktop',
      );
      await settle(tester);

      final bar = find.byKey(const ValueKey('chat-spine'));
      expect(bar, findsOneWidget);
      final edge = tester.getRect(bar);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset(edge.right - 4, edge.center.dy));
      await mouse.moveTo(Offset(edge.right - 4, edge.center.dy + 1));
      await tester.pump(const Duration(milliseconds: 120));
      await settle(tester);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump();

      expect(requestedParts, contains(910001), reason: 'MMS image part is fetched through Sms.instance.part');
      expect(requestedParts, isNot(contains(910002)), reason: 'sticker attachments are excluded from spine photos');
      final spineThumbs = find.byWidgetPredicate((w) => w is Image && w.width == 32 && w.height == 32);
      expect(spineThumbs, findsNWidgets(2), reason: 'renders both the MMS photo and the FileCard thumbnail');
      expect(tester.takeException(), isNull);

      await mouse.moveTo(const Offset(40, 40));
      await settle(tester);
      await mouse.removePointer();
    });
  });

  group('DayTalk hashCode', () {
    test('equal DayTalk instances produce matching hashCodes and deduplicate in sets and maps', () {
      DayTalk make(DateTime day, int count) => DayTalk.of(
            count - 1,
            (i) => day.add(Duration(minutes: 600 - i)).millisecondsSinceEpoch,
          )!;

      final a = make(DateTime(2026, 12, 22), 6);
      final b = make(DateTime(2026, 12, 22), 6);
      final differentCount = make(DateTime(2026, 12, 22), 7);
      final differentDay = make(DateTime(2026, 12, 21), 6);

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect({a, b}, hasLength(1));
      expect({a: 'first', b: 'second'}, {a: 'second'});
      expect({a, differentCount, differentDay}, hasLength(3));
    });
  });

  group('SpaceOutgoing voice waveform', () {
    testWidgets('renders VoiceStrands and duration clock for an outgoing voice message with a shape', (tester) async {
      final sheet = await loadSheet(tester);
      final shape = VoiceShape.of([0.1, 0.4, 0.9, 0.5, 0.2], const Duration(seconds: 12));
      final outgoing = OutgoingMessage(
        id: 'voice-out-1',
        text: '',
        at: _now,
        voice: true,
        shape: shape,
        files: [OutgoingFile(path: '/nowhere/voice.m4a', name: 'voice.m4a', size: 24000, mime: 'audio/mp4')],
      );

      await pumpScreen(
        tester,
        sheet,
        Center(
          child: SpaceOutgoing(
            message: outgoing,
            maxWidth: 420,
            ground: const Color(0xff222222),
            ink: const Color(0xffeeeeee),
            onRetry: () {},
            onDiscard: () {},
          ),
        ),
        AppState(),
      );

      final strands = tester.widget<VoiceStrands>(find.byType(VoiceStrands));
      expect(strands.shape, equals(shape));
      expect(strands.through, 0);
      expect(find.text(voiceClock(shape.length)), findsOneWidget);
      expect(find.bySemanticsLabel('Voice message'), findsOneWidget);
      expect(find.byType(AppIcon), findsOneWidget);
      expect(find.text('Sending…'), findsOneWidget);
    });
  });

  group('PollCard crossing delegate repaint', () {
    testWidgets('repaints crossing faces when a vote changes while a face is mid-crossing', (tester) async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

      final keys = NetKeys.generate(), owner = NetKeys.generate();
      final channel = VoiceChannel(
        seed: NetCrypto.hex(NetCrypto.randomBytes(32)),
        name: 'general',
        owner: NetCrypto.hex(owner.public),
        kind: SpaceKind.text,
      );
      final store = MemoryHangoutStore();
      store.keepRoster(channel.chatRoom, Roster.first(channel.owner));
      final room = HangoutRoom(
        channel: channel,
        route: OfflineVoiceRoute(keys.id),
        name: 'Me',
        signer: KeysSigner(keys),
        store: store,
      );
      await room.open();
      addTearDown(room.close);

      expect(await room.sendPoll('Dinner?', PollSpec.of(['Tacos', 'Pasta', 'Sushi'], shown: true)!), isTrue);
      final poll = room.messages.last;
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, Center(child: PollCard(room: room, message: poll, maxWidth: 420)), AppState());

      Finder option(int i) => find.byKey(ValueKey('poll-${poll.id}-option-$i'));
      Finder faces(int i) => find.descendant(of: option(i), matching: find.byType(StandingFace));

      await tester.tap(option(0));
      await tester.pumpAndSettle();
      expect(faces(0), findsOneWidget);

      // Start crossing from option 0 to option 1.
      await tester.tap(option(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.descendant(of: find.byType(Flow), matching: find.byType(StandingFace)), findsOneWidget);

      // Change vote again while Flow is still mounted to update the _Across delegate and invoke shouldRepaint.
      await tester.tap(option(2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.descendant(of: find.byType(Flow), matching: find.byType(StandingFace)), findsOneWidget);

      await tester.pumpAndSettle();
      expect(faces(0), findsNothing);
      expect(faces(1), findsNothing);
      expect(faces(2), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
      expect(find.text('Choose any'), findsNothing);

      expect(await room.sendPoll('Days?', PollSpec.of(['Fri', 'Sat'], multi: true)!), isTrue);
      final days = room.messages.last;
      await pumpScreen(tester, sheet, Center(child: PollCard(room: room, message: days, maxWidth: 420)), AppState());
      expect(find.text('Choose any'), findsOneWidget);
      expect(find.text('Fri'), findsOneWidget);
      expect(find.text('Sat'), findsOneWidget);
    });
  });
}
