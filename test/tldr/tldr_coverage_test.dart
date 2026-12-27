// The front page widget of the TL;DR page: its lead story, the smaller stories and where the lead picture comes from.
// A broken or missing picture falls back to the next best thing.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:uplink_crypto/crypto.dart' show NetCrypto, NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/tldr/tldr_layout.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxChatScreen;
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../support/list_harness.dart';
import '../support/solid_png.dart';
import '../support/space_call_harness.dart' show OfflineVoiceRoute;
import '../support/space_store.dart';

class _CachedFilesStore extends Fake implements FilesStore {
  _CachedFilesStore(this.paths);
  final Map<String, String> paths;

  @override
  bool browser = false;

  @override
  String? cachedSeen(SpaceFile f) => paths[f.id];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader('Inter Variable')..addFont(rootBundle.load('assets/fonts/InterVariable-latin.ttf'))).load();
  });

  final lead = find.byWidgetPredicate((w) => switch (w.key) { ValueKey<String>(:final value) => value.startsWith('tldr-front-lead-'), _ => false });
  final next = find.byWidgetPredicate((w) => switch (w.key) { ValueKey<String>(:final value) => value.startsWith('tldr-front-') && !value.startsWith('tldr-front-lead-'), _ => false });

  tearDown(() {
    Inbox.instance = null;
    Voice.instance.own = [];
    Voice.instance.clearHangouts();
    Voice.instance.clearRead();
  });

  Future<void> openFrontPage(
    WidgetTester tester, {
    Size size = const Size(1024, 840),
    bool disableAnimations = false,
    FakeNetwork? network,
  }) async {
    final state = AppState()..set(TldrLayout.preference, '[["frontPage",0,0,12,8]]');
    if (network != null) network.listStore = state;
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: disableAnimations),
          child: const TldrDashboard(),
        ),
      ),
      state,
      size: size,
      platform: 'desktop',
    );
    await settle(tester);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
  }

  testWidgets('reduced motion opens at once, shows lead follow-up line, and tapping a secondary story opens its chat', (tester) async {
    ListPhone([]).install();
    final now = DateTime.now();
    final network = FakeNetwork('signal', 'Signal', [
      InboxChat(network: 'signal', id: 'trip', title: 'Cabin weekend', group: true, date: now.subtract(const Duration(minutes: 2)), unread: 2),
      InboxChat(network: 'signal', id: 'dm', title: 'Ana', date: now.subtract(const Duration(minutes: 8))),
    ], {
      'trip': [
        // Ideal-length earlier line wins headline; long follow-up after it scores lower and becomes `story.line`.
        InboxMessage(
          id: 't1',
          text: 'The cabin keys are under the cedar bench beside the porch',
          date: now.subtract(const Duration(minutes: 6)),
          mine: false,
          sender: 'Maya',
        ),
        InboxMessage(
          id: 't2',
          text: 'We stopped at the market along the highway for extra firewood, blankets, coffee beans, lanterns, and fresh sourdough bread so nobody has to head back into town until Sunday afternoon',
          date: now.subtract(const Duration(minutes: 2)),
          mine: false,
          sender: 'Sam',
        ),
      ],
      'dm': [
        InboxMessage(
          id: 'd1',
          text: 'Lunch on Tuesday at the usual place?',
          date: now.subtract(const Duration(minutes: 8)),
          mine: false,
          sender: 'Ana',
        ),
      ],
    });
    Inbox.instance = Inbox.of([network]);

    await openFrontPage(tester, disableAnimations: true, network: network);
    expect(lead, findsOneWidget);
    expect(
      find.descendant(
        of: lead,
        matching: find.text('Sam: We stopped at the market along the highway for extra firewood, blankets, coffee beans, lanterns, and fresh sourdough bread so nobody has to head back into town until Sunday afternoon'),
      ),
      findsOneWidget,
    );
    expect(next, findsOneWidget);

    await tester.tap(next);
    await settle(tester);
    expect(find.byType(InboxChatScreen), findsOneWidget);
    expect(tester.widget<InboxChatScreen>(find.byType(InboxChatScreen)).chatId, 'dm');
    expect(tester.takeException(), isNull);
  });

  testWidgets('lead picture renders from local attachment path and falls back cleanly on corrupt file', (tester) async {
    ListPhone([]).install();
    final png = solidPng(0x2563eb);
    final dir = Directory.systemTemp.createTempSync('tldr-front-path-');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final validPhoto = File('${dir.path}/cabin.png')..writeAsBytesSync(png);
    final missingPhoto = '${dir.path}/missing.png';

    final now = DateTime.now();
    FakeNetwork makeNet(String photoPath) => FakeNetwork('signal', 'Signal', [
      InboxChat(network: 'signal', id: 'trip', title: 'Cabin weekend', group: true, date: now.subtract(const Duration(minutes: 2)), unread: 2),
    ], {
      'trip': [
        InboxMessage(
          id: 'p1',
          text: 'View from the ridge just after sunrise this morning',
          date: now.subtract(const Duration(minutes: 2)),
          mine: false,
          sender: 'Maya',
          media: [InboxMedia(kind: 'photo', fileId: 1, path: photoPath, name: 'cabin.png')],
        ),
      ],
    });

    final goodNet = makeNet(validPhoto.path);
    Inbox.instance = Inbox.of([goodNet]);
    await openFrontPage(tester, network: goodNet);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);

    expect(find.descendant(of: lead, matching: find.byType(Image)), findsOneWidget);
    expect(find.descendant(of: lead, matching: find.byType(ImageFiltered)), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());

    final badNet = makeNet(missingPhoto);
    Inbox.instance = Inbox.of([badNet]);
    await openFrontPage(tester, network: badNet);
    final leadImage = find.descendant(of: lead, matching: find.byType(Image));
    for (var i = 0; i < 30 && find.descendant(of: leadImage, matching: find.byType(AnimatedOpacity)).evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(lead, findsOneWidget);
    expect(leadImage, findsOneWidget);
    expect(
      find.descendant(of: leadImage, matching: find.byType(AnimatedOpacity)),
      findsNothing,
      reason: 'errorBuilder replaces frameBuilder stack with light fallback',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('lead picture loads MMS photo from SMS part channel', (tester) async {
    final png = solidPng(0x16a34a);
    final now = DateTime.now();
    final phone = ListPhone([
      ListPhone.conversation(42, '+15551234567', 'Photo from the trailhead', name: 'Nora', minutes: 2, unread: true),
    ]);
    phone.messages[42] = [
      {
        'id': 901,
        'kind': 'mms',
        'address': '+15551234567',
        'body': 'Arrived at the trailhead with clear skies ahead',
        'date': now.subtract(const Duration(minutes: 2)).millisecondsSinceEpoch,
        'outgoing': false,
        'state': 'received',
        'read': false,
        'parts': [
          {'id': 701, 'type': 'image/png', 'name': 'trailhead.png'},
        ],
      },
    ];
    phone.readPart = (id) => id == 701 ? png : null;
    phone.install();

    Inbox.instance = Inbox.of([]);
    await openFrontPage(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);

    expect(lead, findsOneWidget);
    expect(find.descendant(of: lead, matching: find.byType(Image)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('lead picture uses cached SpaceFile sharp image and falls back to blurred thumbnail when uncached', (tester) async {
    ListPhone([]).install();
    Inbox.instance = Inbox.of([]);

    final png = solidPng(0xea580c);
    final dir = Directory.systemTemp.createTempSync('tldr-front-space-');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final cachedFile = File('${dir.path}/space-photo.png')..writeAsBytesSync(png);

    final keys = NetKeys.generate();
    final space = VoiceChannel.make('Campfire', owner: NetCrypto.hex(keys.public), kind: SpaceKind.text);
    final nowMs = DateTime.now().subtract(const Duration(minutes: 2)).millisecondsSinceEpoch;
    final spaceFile = SpaceFile(
      id: 'a' * 32,
      name: 'campfire.png',
      size: png.length,
      mime: 'image/png',
      sha: '0' * 64,
      key: Uint8List(32),
      prefix: Uint8List(8),
      by: 'member-1',
      byName: 'Maya',
      at: nowMs,
      thumb: png,
    );
    final store = MemoryHangoutStore()
      ..keepRoster(space.chatRoom, Roster.first(space.owner, kind: SpaceKind.text))
      ..keepMessages(space.chatRoom, [
        HangoutMessage(
          id: 'm1',
          from: 'member-1',
          name: 'Maya',
          text: 'Lanterns are lit around the campsite tonight',
          at: nowMs,
          files: [spaceFile],
        ),
      ]);
    Voice.instance.own = [space];
    Voice.instance.putHangout(HangoutRoom(channel: space, route: OfflineVoiceRoute(keys.id), name: 'Me', signer: KeysSigner(keys), store: store));

    final previousStore = FilesStore.instance;
    addTearDown(() => FilesStore.instance = previousStore);

    // 1. Cached full file present: draws sharp Image without blur.
    FilesStore.instance = _CachedFilesStore({spaceFile.id: cachedFile.path});
    await openFrontPage(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);

    expect(lead, findsOneWidget);
    expect(find.descendant(of: lead, matching: find.byType(Image)), findsOneWidget);
    expect(find.descendant(of: lead, matching: find.byType(ImageFiltered)), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());

    // 2. Full file not cached locally: falls back to `a.thumb` with `soft: true` (`ImageFiltered`).
    FilesStore.instance = _CachedFilesStore(const {});
    await openFrontPage(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);

    expect(lead, findsOneWidget);
    expect(find.descendant(of: lead, matching: find.byType(Image)), findsOneWidget);
    expect(find.descendant(of: lead, matching: find.byType(ImageFiltered)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
