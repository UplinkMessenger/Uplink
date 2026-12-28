// Matt, 2026-12-08: "I'd like the screen that shows the uplink logo and says "start a conversation" to have a switch on
// it that says "Enable TL;DR Dashboard" and create a dashboard with cards that summarize the last 24 hours of messages
// with anything missed in circles dms and chats highlighted first".
//
// The switch under the pane's words (lib/ui/shell/shell.dart), the dashboard in the pane's place while it is on
// (lib/ui/tldr/tldr_dashboard.dart), and what it reads (lib/tldr/tldr.dart): texts and friends' conversations from the phone,
// another network's chats, a space of one's own and a circle's spaces. Pictures in build/tldr.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/summary_pacer.dart';
import 'package:ghost_messaging/ai/summary_sync.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/workspaces.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:ghost_messaging/perf/profile.dart' show ProfileTask;
import 'package:ghost_messaging/chat/mentions.dart' show Mention;
import 'package:uplink_crypto/crypto.dart' show NetKeys, NetCrypto;
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent, KeysSigner;
import 'package:ghost_messaging/sms.dart' show Sms;
import 'package:ghost_messaging/chat/snooze.dart';
import 'package:ghost_messaging/ai/summaries.dart';
import 'package:ghost_messaging/tldr/dashboard.dart';
import 'package:ghost_messaging/ui/common/common.dart' show Avatar, IconTap;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxChatScreen;
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind, VoiceChannel, VoiceRoute;
import 'package:glacier/glacier.dart';

import '../../ai/summary_storage.dart';
import '../../support/circle_records.dart';
import '../../support/drawn_ink.dart';
import '../../support/hover.dart';
import '../../support/list_harness.dart';
import '../../support/listed_friends.dart';
import '../../support/space_store.dart';

Future<void> _fonts() async {
  final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
  await loader.load();
}

final _now = DateTime.now();
int _ago(Duration d) => _now.subtract(d).millisecondsSinceEpoch;

Map<String, Object?> _text(int id, String address, String body, Duration ago, {bool outgoing = false, bool read = true}) =>
    {'id': id, 'kind': 'sms', 'address': address, 'body': body, 'date': _ago(ago), 'outgoing': outgoing, 'state': outgoing ? 'sent' : 'received', 'read': read};

Map<String, Object?> _conversation(int id, List<Map<String, Object?>> people, String snippet, Duration ago, {String? name, bool unread = false, bool muted = false}) => {
      'id': id,
      'date': _ago(ago),
      'people': people,
      'snippet': snippet,
      'unread': unread,
      'error': false,
      'archived': false,
      'muted': muted,
      'name': ?name,
    };

/// The phone: Maya's two unread texts and the person's answer before them; a group of three read hours ago; a muted
/// group with two unread; Jo's unread text from yesterday morning, older than the day; an old friend's, read and old.
ListPhone _phone() {
  final maya = ListPhone.person('+15551230001', 'Maya Chen');
  final sam = ListPhone.person('+15551230002', 'Sam Rivera');
  final jo = ListPhone.person('+15551230003', 'Jo Park');
  final old = ListPhone.person('+15551230004', 'Old Friend');
  final band = ListPhone.person('+15551230005', 'Kit Lane');
  final phone = ListPhone([
    _conversation(1, [maya], 'Still on for 7?', const Duration(minutes: 5), unread: true),
    _conversation(5, [band, sam], 'Practice moved', const Duration(hours: 1), name: 'Band', unread: true, muted: true),
    _conversation(2, [sam, jo], 'I booked the cabin', const Duration(hours: 2), name: 'Weekend trip'),
    _conversation(4, [jo], 'Call me when you can', const Duration(hours: 30), unread: true),
    _conversation(3, [old], 'Good to see you', const Duration(hours: 40)),
  ]);
  phone.messages[1] = [
    _text(13, '+15551230001', 'Still on for 7?', const Duration(minutes: 5), read: false),
    _text(12, '+15551230001', 'I found a place near the station', const Duration(minutes: 10), read: false),
    _text(11, '+15551230001', 'Dinner tonight? 🍜', const Duration(minutes: 20), outgoing: true),
  ];
  phone.messages[5] = [
    _text(52, '+15551230005', 'Practice moved to Thursday', const Duration(hours: 1), read: false),
    _text(51, '+15551230002', 'Who has the keys?', const Duration(hours: 1, minutes: 5), read: false),
  ];
  phone.messages[2] = [
    _text(24, '+15551230002', 'I booked the cabin', const Duration(hours: 2)),
    _text(23, '+15551230003', 'Saturday works for me', const Duration(hours: 2, minutes: 10)),
    _text(22, '+15551230002', 'Who is driving?', const Duration(hours: 3), outgoing: true),
    _text(21, '+15551230003', 'Trip planning thread', const Duration(hours: 3, minutes: 30)),
  ];
  phone.messages[4] = [_text(41, '+15551230003', 'Call me when you can', const Duration(hours: 30), read: false)];
  phone.messages[3] = [_text(31, '+15551230004', 'Good to see you', const Duration(hours: 40))];
  return phone;
}

/// A Telegram signed in, held in memory: Ana's chat with one unread message from a few minutes ago.
class _Telegram extends InboxNetwork {
  final reads = <String>[];

  @override
  String get id => 'telegram';
  @override
  String get name => 'Telegram';
  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => '@me';
  @override
  List<InboxChat> get chats => [InboxChat(network: 'telegram', id: 'ana', title: 'Ana Lima', date: DateTime.fromMillisecondsSinceEpoch(_ago(const Duration(minutes: 3))), snippet: 'Are the photos ready?', unread: reads.contains('ana') ? 0 : 1)];
  @override
  List<InboxMessage> messagesOf(String chatId) => [
        InboxMessage(id: '1', text: 'Thanks for yesterday!', date: DateTime.fromMillisecondsSinceEpoch(_ago(const Duration(hours: 20))), mine: true),
        InboxMessage(id: '2', text: 'Are the photos ready?', date: DateTime.fromMillisecondsSinceEpoch(_ago(const Duration(minutes: 3))), mine: false),
      ];
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async {
    reads.add(chatId);
    notifyListeners();
  }
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
}

/// New messages delivered individually over an already open inbox.
class _BusyChat extends _Telegram {
  final messages = <InboxMessage>[];

  void receive() {
    final n = messages.length + 1;
    messages.add(InboxMessage(id: '$n', text: 'Dispatch $n', mine: false, date: _now.subtract(Duration(seconds: 90 - n))));
    notifyListeners();
  }

  @override
  List<InboxChat> get chats => [
    InboxChat(network: id, id: 'ana', title: 'Dispatches', date: messages.last.date, snippet: messages.last.text, unread: messages.length, group: true),
  ];

  @override
  List<InboxMessage> messagesOf(String chatId) => messages;
}

/// A Discord with the server Book Club (its #general, and #mods in a category) and a direct message with Ann. What is
/// muted there is set by the test, which then has it said ([said]).
class _Discord extends _Telegram implements InboxWorkspaces {
  @override
  List<String> typingIn(String chatId) => const [];
  bool server = false, general = false, category = false, dm = false;
  DateTime? serverUntil;

  void said() => notifyListeners();

  InboxWorkspace get _club => InboxWorkspace(network: 'discord', id: '100', name: 'Book Club', muted: server, mutedUntil: serverUntil);

  @override
  String get id => 'discord';
  @override
  String get name => 'Discord';
  @override
  List<InboxWorkspace> get workspaces => [_club];
  @override
  bool hidden(String workspace) => false;
  @override
  bool synced(String workspace) => workspace == _club.id;
  @override
  InboxWorkspace? workspaceOf(String chatId) => chatId == 'ann' ? null : _club;
  @override
  WorkspaceChatKind kindOf(String chatId) => chatId == 'ann' ? WorkspaceChatKind.dm : WorkspaceChatKind.channel;
  @override
  WorkspaceChannel? channelOf(String chatId) => chatId == 'mods' ? WorkspaceChannel(chatId: 'mods', name: 'mods', category: 'Clubs', member: true, muted: category) : null;

  InboxChat _chat(String id, String title, bool muted) => InboxChat(
      network: 'discord', id: id, title: title, date: DateTime.fromMillisecondsSinceEpoch(_ago(const Duration(minutes: 4))), snippet: '$id last', unread: 2, group: id != 'ann', muted: muted);

  @override
  List<InboxChat> get chats => [
        _chat('general', 'Book Club › #general', general || _club.mutedNow),
        _chat('mods', 'Book Club › #mods', _club.mutedNow),
        _chat('ann', 'Ann Lee', dm),
      ];
  @override
  List<InboxMessage> messagesOf(String chatId) => [
        InboxMessage(id: '1', text: '$chatId first', sender: 'Bo', senderId: 'bo', date: DateTime.fromMillisecondsSinceEpoch(_ago(const Duration(minutes: 6))), mine: false),
        InboxMessage(id: '2', text: '$chatId last', sender: 'Cy', senderId: 'cy', date: DateTime.fromMillisecondsSinceEpoch(_ago(const Duration(minutes: 4))), mine: false),
      ];

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _NoRoute implements VoiceRoute {
  _NoRoute(this.me);
  @override
  final String me;
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

final _circle = Circle(
  seed: '6' * 64,
  owner: '',
  manifest: CircleManifest(owner: '', version: 1, name: 'Night Owls', hue: 'indigo', icon: 'sparkles', spaces: [
    CircleSpace(seed: '6a' * 32, name: 'general', kind: SpaceKind.text),
    CircleSpace(seed: '6b' * 32, name: 'music', kind: SpaceKind.text, order: 1),
  ]),
);

final _mine = NetKeys.generate();

/// [c]'s chat held here with [messages], none of them read.
void _hold(VoiceChannel c, List<HangoutMessage> messages) {
  final store = MemoryHangoutStore()
    ..keepRoster(c.chatRoom, Roster.first(c.owner, kind: SpaceKind.text))
    ..keepMessages(c.chatRoom, messages);
  Voice.instance.putHangout(HangoutRoom(channel: c, route: _NoRoute(_mine.id), name: 'Me', signer: KeysSigner(_mine), store: store));
}

/// The circle's #general with two unread from Maya a minute or two ago, its #music quiet since last week; a space of
/// the person's own where they and Sam talked this morning, all of it read.
Future<VoiceChannel> _seedSpaces() async {
  await Circles.instance.join(_circle);
  final general = _circle.channels.first, music = _circle.channels.last;
  _hold(general, [
    HangoutMessage(id: 'g1', from: 'a', name: 'Maya Chen', text: 'Anyone up for the meteor shower?', at: _ago(const Duration(minutes: 2))),
    HangoutMessage(id: 'g2', from: 'a', name: 'Maya Chen', text: 'Peak is at 2am', at: _ago(const Duration(minutes: 1))),
  ]);
  _hold(music, [HangoutMessage(id: 'm1', from: 'b', name: 'Sam Rivera', text: 'New playlist', at: _ago(const Duration(days: 6)))]);
  final hang = VoiceChannel.make('Friday hang', owner: NetCrypto.hex(_mine.public), kind: SpaceKind.text);
  Voice.instance.own = [hang];
  _hold(hang, [
    HangoutMessage(id: 'f1', from: 'b', name: 'Sam Rivera', text: 'Pizza at mine on Friday?', at: _ago(const Duration(hours: 5, minutes: 10))),
    HangoutMessage(id: 'f2', from: _mine.id, name: 'Me', text: 'I will bring drinks', at: _ago(const Duration(hours: 5))),
  ]);
  // Its rooms tell what is in them only later.
  Voice.instance
    ..readUpTo(hang.seed, _ago(const Duration(hours: 4)))
    ..readUpTo(music.seed, _ago(const Duration(days: 5)));
  return hang;
}

final _dashboard = find.byKey(const ValueKey('tldr-dashboard'));
final _switch = find.byKey(const ValueKey('tldr-switch'));
Finder _card(String key) => find.byKey(ValueKey('tldr-card-$key'));

/// The cards' keys in the order they are laid out, those just below the panel's edge too.
List<String> _order(WidgetTester tester) => [for (final e in find.byType(TldrCardView, skipOffstage: false).evaluate()) (e.widget as TldrCardView).card.key];

Finder _spot(String key) => find.byKey(ValueKey('tldr-spotlight-$key'));
Finder _tile(String kind) => find.byKey(ValueKey('tldr-tile-$kind'));

/// Completing a held model call can schedule SummaryPacer's inter-request
/// delay. Advance the test clock through its maximum rest before checking
/// the next call, even if rendering the previous frame took a long time.
Future<void> _advanceSummary(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(SummaryPacer.maxBackgroundRest);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);

  late ListPhone phone;
  late _Telegram telegram;
  setUp(() {
    phone = _phone()..install();
    telegram = _Telegram();
    Inbox.instance = Inbox.of([telegram]);
    Voice.instance.clearRead();
    LocalAi.instance.debugReset();
  });
  tearDown(() async {
    Inbox.instance = null;
    LocalAi.debugCalls = null;
    LocalAi.instance.debugReset();
    Voice.instance.own = [];
    Voice.instance.clearHangouts();
    Voice.instance.clearRead();
    await Circles.instance.clear();
  });

  Future<AppState> open(WidgetTester tester, {Map<String, String> choices = const {}, Size size = const Size(1280, 860), TextDirection? direction}) async {
    final sheet = await loadSheet(tester);
    final state = AppState()..set(NavStyle.pref, NavStyle.classic.name);
    for (final choice in choices.entries) {
      state.set(choice.key, choice.value);
    }
    await pumpScreen(tester, sheet, const AppShell(), state, size: size, direction: direction);
    await settle(tester);
    await settle(tester);
    return state;
  }

  // Reopening a dashboard reads the account database after the old feed
  // has been torn down. The dashboard itself no longer owns a preference cache.
  Future<SummarySync> openRecaps(WidgetTester tester, AppState app) async {
    // File creation needs real I/O. Keep the core's clock and alarms on
    // the same timeline as the dashboard, including rests between jobs.
    final host = AppCore(now: tester.binding.clock.now, timer: AppCore.timersOf(Zone.current));
    final storage = (await tester.runAsync(() => summaryStorage(host: host)))!;
    final sync = SummarySync(desktop: true, account: () => 'local', send: (_) async => false, host: storage);
    SummarySync.debugInstance = sync;
    addTearDown(() {
      SummarySync.debugInstance = null;
      sync.dispose();
    });
    sync.start(app);
    await sync.settled;
    return sync;
  }

  void checkHighlight(WidgetTester tester, String key) {
    final panel = tester.getRect(find.byKey(const ValueKey('tldr-widget-mentions')));
    final row = tester.getRect(find.byKey(ValueKey(key)));
    expect(row.left - panel.left, greaterThanOrEqualTo(10));
    expect(panel.right - row.right, greaterThanOrEqualTo(10));
    final filters = find.descendant(of: find.byKey(const ValueKey('tldr-widget-mentions')), matching: find.byType(GlacierSegmentedControl));
    if (filters.evaluate().isNotEmpty) {
      expect(row.top - tester.getRect(filters).bottom, greaterThanOrEqualTo(6));
    }
  }

  for (final width in [1280.0, 340.0]) {
    testWidgets('weekly digest expands in place, keeps progress and retries on a $width screen', (tester) async {
      Qwen.instance.debugReset();
      final asked = <String>[];
      final retry = Completer<String?>();
      await _seedSpaces();
      LocalAi.debugCalls = (method, args) async {
        if (method == 'status') return 'available';
        if (method != 'summarize') return null;
        final input = args['text']! as String;
        asked.add(input);
        if (input.contains('New playlist') && asked.where((s) => s.contains('New playlist')).length == 2) {
          return retry.future;
        }
        if (input.contains('meteor shower')) return 'Maya says the meteor shower will peak at 2 AM.';
        if (input.contains('photos ready')) return 'Ana asks if the photos from yesterday are ready.';
        if (input.contains('Still on for 7')) return 'Maya found a place by the station and asks if 7 still works.';
        if (input.contains('I booked the cabin')) return 'Sam booked the cabin for Saturday.';
        if (input.contains('Pizza at mine')) return 'Sam is hosting pizza night on Friday. You offered to bring drinks.';
        if (input.contains('Practice moved')) return 'Kit moved band practice to Thursday and asked who has the keys.';
        if (input.contains('Call me when')) return 'Jo asked you to call when you have a moment.';
        if (input.contains('Good to see you')) return 'Your friend enjoyed catching up with you.';
        return 'Sam shared a new playlist.';
      };
      final app = AppState()..setTheme('dark');
      await pumpScreen(tester, await loadSheet(tester), TldrDashboard(clock: () => _now), app,
        size: Size(width, 840), platform: width > 400 ? 'desktop' : 'mobile', theme: 'dark');
      await settle(tester);
      final button = find.byKey(const ValueKey('tldr-week'));
      final panel = find.byKey(const ValueKey('week-inspector'));
      expect(panel, findsNothing);
      expect(find.descendant(of: button, matching: find.text('Weekly catch-up')), findsOneWidget);
      expect(asked.where((s) => s.contains('New playlist')), isEmpty);
      expect(width - tester.getRect(button).right, closeTo(width > 400 ? 40 : 16, .01));
      (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/idle-$width.png');
      await tester.tap(button);
      await settle(tester);
      expect(panel, findsNothing);
      expect(asked.where((s) => s.contains('New playlist')), isEmpty);
      await tester.tap(find.text('Start weekly catch-up'));
      await settle(tester);
      expect(panel, findsOneWidget);
      expect(find.descendant(of: panel, matching: find.text('Weekly catch-up')), findsOneWidget);
      final details = find.byKey(const ValueKey('week-progress'));
      final back = find.byKey(const ValueKey('week-back'));
      final maya = find.byKey(const ValueKey('week-row-text:1'));
      final group = find.byKey(const ValueKey('week-row-text:2'));
      final ana = find.byKey(const ValueKey('week-row-net:telegram:ana'));
      final sources = find.byKey(const ValueKey('week-messages'));
      expect(asked.where((s) => s.contains('New playlist')), hasLength(1), reason: '$asked');
      expect(find.byKey(const ValueKey('week-model')), findsNothing);
      expect(find.descendant(of: panel, matching: find.text('Night Owls · general')), findsOneWidget);
      expect(find.descendant(of: maya, matching: find.textContaining('Maya found a place')), findsOneWidget);
      expect(find.textContaining('Source messages'), findsNothing);
      (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/digest-$width.png');

      await tester.tap(find.byKey(const ValueKey('week-filter-groups')));
      await settle(tester);
      expect(maya, findsNothing);
      expect(group, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('week-filter-direct')));
      await settle(tester);
      expect(ana, findsOneWidget);
      expect(group, findsNothing);
      await tester.tap(find.byKey(const ValueKey('week-apps')));
      await settle(tester);
      await tester.tap(find.text('Phone').last);
      await settle(tester);
      expect(maya, findsOneWidget);
      expect(ana, findsNothing);
      expect(group, findsNothing, reason: 'app and type filters apply together');
      await tester.tap(maya);
      await settle(tester);
      expect(find.byKey(const ValueKey('week-open')), findsOneWidget);
      expect(sources, findsNothing);
      final reveal = find.textContaining('Source messages');
      await tester.tap(reveal);
      await settle(tester);
      expect(find.descendant(of: sources, matching: find.text('Still on for 7?')), findsOneWidget);
      (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/sources-$width.png');
      await tester.tap(maya);
      await settle(tester);
      expect(reveal, findsNothing);
      expect(sources, findsNothing);

      await tester.tap(back);
      await settle(tester);
      expect(panel, findsNothing);
      expect(_card('text:1'), findsOneWidget);
      final reads = phone.lots.length;
      await tester.tap(button);
      await settle(tester);
      expect(phone.lots.length, reads);
      await tester.tap(find.text('Weekly catch-up').last);
      await settle(tester);
      await tester.tap(details);
      await settle(tester);
      final badge = find.descendant(of: find.byKey(const ValueKey('week-model')), matching: find.byType(AppIcon));
      expect(tester.widget<AppIcon>(badge).icon, Lucide.brain);
      if (width < 400) {
        (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/digest-popover.png');
      }
      await tester.tap(find.byKey(const ValueKey('week-retry')));
      await settle(tester);
      expect(asked.where((s) => s.contains('New playlist')), hasLength(2));
      expect(find.descendant(of: details, matching: find.byType(TldrSummingCard)), findsOneWidget);
      (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/digest-active-$width.png');
      await tester.tap(back);
      await settle(tester);
      expect(panel, findsNothing);
      final progress = find.descendant(of: button, matching: find.byType(TldrSummingCard));
      expect(tester.widget<TldrSummingCard>(progress).words, 'Summarizing with ${LocalAi.providerName}');
      expect(tester.widget<TldrSummingCard>(progress).count, isNotNull);
      expect(width - tester.getRect(button).right, closeTo(width > 400 ? 40 : 16, .01));
      (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/progress-$width.png');
      retry.complete('The group discussed plans for this week.');
      await _advanceSummary(tester);
      await settle(tester);
      expect(progress, findsNothing);
      expect(find.descendant(of: button, matching: find.text('Weekly catch-up')), findsOneWidget);
      expect(telegram.reads, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('digest shows the latest batch first, reveals only its sources and can open the thread', (tester) async {
    Qwen.instance.debugReset();
    phone.messages[1] = [
      for (var i = 23; i > 0; i--)
        _text(200 + i, '+15551230001', 'Note $i', Duration(minutes: 25 - i), read: false),
    ];
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method != 'summarize') return null;
      final input = args['text'] as String;
      return input.contains('Note 23') ? 'Latest update from Maya.' : 'Earlier updates.';
    };
    await open(tester, choices: {tldrChoice: 'on'}, direction: TextDirection.rtl);
    await tester.tap(find.byKey(const ValueKey('tldr-week')));
    await settle(tester);
    await tester.tap(find.text('Start weekly catch-up'));
    await settle(tester);
    final row = find.byKey(const ValueKey('week-row-text:1'));
    await _advanceSummary(tester);
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Latest update from Maya.')), findsOneWidget);
    await tester.tap(row);
    await settle(tester);
    final latest = find.text('Source messages 21–23 of 23');
    final earlier = find.text('Source messages 1–20 of 23');
    expect(tester.getTopLeft(latest).dy, lessThan(tester.getTopLeft(earlier).dy));
    final sources = find.byKey(const ValueKey('week-messages'));
    await tester.tap(latest);
    await settle(tester);
    expect(find.descendant(of: sources, matching: find.text('Note 23')), findsOneWidget);
    expect(find.descendant(of: sources, matching: find.text('Note 20')), findsNothing);
    await tester.tap(earlier);
    await settle(tester);
    expect(sources, findsOneWidget);
    expect(find.descendant(of: sources, matching: find.text('Note 20')), findsOneWidget);
    expect(find.descendant(of: sources, matching: find.text('Note 23')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('week-open')));
    await settle(tester);
    expect(find.byKey(const ValueKey('week-inspector')), findsNothing);
    expect(tester.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, 1);
    expect(tester.takeException(), isNull);
  });

  Finder extra(String id) => find.byKey(ValueKey('tldr-widget-$id'));
  Finder inside(String id, String text) => find.descendant(of: extra(id), matching: find.textContaining(text));
  Future<void> extras(
    WidgetTester tester,
    String layout, {
    bool ai = false,
    TextDirection? direction,
    Size size = const Size(1260, 870),
  }) async {
    final app = AppState()
      ..set(TldrLayout.preference, layout)
      ..setFlag('summaries', ai);
    await pumpScreen(tester, await loadSheet(tester), const TldrDashboard(), app, size: size, direction: direction, platform: 'desktop');
    await settle(tester);
    await settle(tester);
  }

  testWidgets('long alerts keep their gradient, controls and stack at the default card size', (tester) async {
    phone.messages[1]!.insert(
      0,
      _text(
        20,
        '+15551230001',
        '[mobile] NetworkServiceError - synchronizing the watch list failed',
        const Duration(seconds: 10),
        read: false,
      ),
    );
    phone.messages[1]![1]['body'] =
        'Repeated connection failures interrupted the latest updates. The team is checking authentication and will follow up.';
    phone.conversations.first['date'] = _ago(const Duration(seconds: 10));
    await extras(tester, TldrLayout.daily.encode(), size: const Size(924, 812));
    expect(inside('brief', 'NetworkServiceError'), findsOneWidget);
    expect(find.byKey(const ValueKey('tldr-next')).hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('tldr-brief-back-2')), findsOneWidget);
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/brief-long.png');
    await tester.tap(find.byKey(const ValueKey('tldr-next')));
    await settle(tester);
    expect(find.byKey(const ValueKey('tldr-brief-back-2')), findsOneWidget);
    expect(inside('brief', 'NetworkServiceError'), findsNothing);
    expect(inside('brief', 'Are the photos ready?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final theme in ['dark', 'light']) {
    testWidgets('Daily brief uses a gradient and one real stack layer per additional card in $theme', (tester) async {
      final state = AppState()..setFlag('summaries', false);
      final sheet = await loadSheet(tester);
      for (final n in [3, 2, 1]) {
        final sources = ['text:1', 'inbox:telegram:ana', 'text:4'].take(n).toSet();
        state.set(TldrLayout.preference, TldrLayout.daily.configure('brief', TldrOptions(sources: sources)).encode());
        await pumpScreen(tester, sheet, const TldrDashboard(), state, size: const Size(968, 820), platform: 'desktop', theme: theme);
        await settle(tester);
        final frame = tester.getRect(extra('brief'));
        final face = find.byKey(const ValueKey('tldr-brief-face'));
        final decoration = tester.widget<DecoratedBox>(face).decoration as BoxDecoration;
        expect(decoration.gradient, isA<LinearGradient>());
        // As see-through as the cards are, where Custom CSS has made them so.
        expect(decoration.color, tester.element(face).tokens.color('app-paper-2'));
        expect(decoration.image, isNull);
        expect(
          find.descendant(of: extra('brief'), matching: find.byWidgetPredicate((w) => w is Image && w.image is AssetImage)),
          findsNothing,
        );
        var rect = tester.getRect(face);
        for (var i = 1; i <= 2; i++) {
          final back = find.byKey(ValueKey('tldr-brief-back-$i'));
          if (i >= n) {
            expect(back, findsNothing);
          } else {
            final layer = tester.getRect(back);
            expect(layer.left, greaterThan(rect.left));
            expect(layer.right, lessThan(rect.right));
            expect(layer.bottom, greaterThan(rect.bottom));
            rect = layer;
          }
        }
        expect(rect.bottom, closeTo(frame.bottom, .01));
        expect(find.byKey(const ValueKey('tldr-mark')).hitTestable(), findsOneWidget);
        expect(find.byKey(const ValueKey('tldr-open')).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('older reminders remain actionable, respect source exclusions and do not copy expired text', (tester) async {
    final z = Snoozed.instance..start(AppState());
    await z.snoozeMessage('text:3', 'sms:31', _now.add(const Duration(hours: 4)), words: 'Expired message');
    await z.snoozeMessage('text:5', 'sms:51', _now.add(const Duration(hours: 1)), words: 'Muted');
    await z.snoozeMessage('text:1', 'sms:13', _now.add(const Duration(hours: 1)), words: 'Outside filter');
    await extras(tester, '[["followUps",0,0,12,6,{"sources":["text:3","text:5"]}]]');
    expect(inside('followUps', 'Old Friend'), findsOneWidget);
    expect(inside('followUps', 'Open thread'), findsOneWidget);
    expect(find.textContaining('Expired message'), findsNothing);
    expect(inside('followUps', 'Band'), findsNothing);
    expect(inside('followUps', 'Maya Chen'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tldr-complete-text:3-sms:31')));
    await settle(tester);
    expect(z.followUpAt('text:3', 'sms:31'), isNull);
    expect(z.followUpAt('text:1', 'sms:13'), isNotNull);
    z.reset();
    expect(tester.takeException(), isNull);
  });

  testWidgets('picking sources on a phone filters a long list and stores only public room identifiers', (tester) async {
    await _seedSpaces();
    for (var i = 0; i < 32; i++) {
      phone.conversations.add(ListPhone.conversation(100 + i, '+123456789$i', 'quiet', name: 'Quiet $i ${'very long name ' * 10}'));
    }
    const initial = '[["feed",0,0,6,6]]';
    await extras(tester, initial, size: const Size(340, 680), direction: TextDirection.rtl);
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await settle(tester);
      await tester.tap(f);
      await settle(tester);
    }

    Finder key(String id) => find.byKey(ValueKey('tldr-$id'));
    await tap(key('edit'));
    await tap(key('options-feed'));
    await tap(find.text('Widget settings'));
    final compact = key('density-compact');
    await tester.ensureVisible(compact);
    await settle(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(compact));
    await settle(tester);
    expect(hoverGround(compact), isNotNull);
    await mouse.moveTo(Offset.zero);
    await settle(tester);
    expect(hoverGround(compact), isNull);
    final search = find.descendant(of: key('setting-search'), matching: find.byType(EditableText));
    await tester.ensureVisible(search);
    await tester.enterText(search, 'Night Owls');
    await settle(tester);
    expect(key('widget-source-text:1'), findsNothing);
    await tap(key('widget-source-circle:${_circle.room}'));
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/feed-settings-phone.png');
    await tap(key('settings-apply'));
    await tap(key('save'));
    await Sms.instance.prefsWritten();
    expect(inside('feed', 'Peak is at 2am'), findsOneWidget);
    expect(inside('feed', 'Are the photos ready'), findsNothing);
    final saved = phone.prefs[TldrLayout.preference]!;
    expect(saved, contains(_circle.room));
    expect(saved, isNot(contains(_circle.seed)));
    expect(saved, isNot(contains('Peak is at 2am')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact media, favorites and draft contents stay usable through a populated resize sweep', (tester) async {
    await _seedSpaces();
    phone.conversations.first['draft'] = 'Still writing';
    phone.conversations.first['pinned'] = true;
    phone.messages[1]!.first['parts'] = [
      {'id': 14, 'type': 'image/png', 'name': 'Photo'},
      {'id': 15, 'type': 'video/mp4', 'name': 'Film'},
      {'id': 16, 'type': 'application/pdf', 'name': 'My file'},
    ];
    final layout = TldrLayout.decode('[["media",0,0,6,5],["favorites",6,0,6,5],["drafts",0,5,6,5],["activity",6,5,6,5]]');
    final state = AppState()
      ..set(TldrLayout.preference, layout.encode())
      ..setFlag('summaries', false);
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.8)),
          child: const TldrDashboard(),
        ),
      ),
      state,
      size: const Size(1100, 840),
      theme: 'light',
      platform: 'desktop',
    );
    await settle(tester);
    expect(inside('media', 'My file'), findsOneWidget);
    expect(inside('drafts', 'Still writing'), findsOneWidget);
    for (final width in [1040, 860, 810, 790, 720, 655, 520, 386, 320, 280, 920]) {
      tester.view.physicalSize = Size(width * 2, 1680);
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull, reason: 'Width $width');
    }
    await settle(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new widgets respect sender, exclusions, time, sources and linked accounts independently', (tester) async {
    await _seedSpaces();
    await extras(
      tester,
      '[["feed",0,0,6,6,{"title":"Trip","people":"Jo","exclude":"driving","sources":["text:2"]}],'
      '["feed-1",6,0,6,6,{"networks":["telegram"],"hours":1}],["needsReply",0,6,6,6],["decisions",6,6,6,6]]',
    );
    expect(inside('feed', 'Saturday works for me'), findsOneWidget);
    expect(inside('feed', 'booked the cabin'), findsNothing);
    expect(inside('feed-1', 'Are the photos ready?'), findsOneWidget);
    expect(inside('feed-1', 'Thanks for yesterday!'), findsNothing);
    expect(inside('needsReply', 'Still on for 7?'), findsOneWidget);
    expect(inside('needsReply', 'Are the photos ready?'), findsOneWidget);
    expect(inside('needsReply', 'Write a reply'), findsNWidgets(2));
    expect(inside('decisions', 'I will bring drinks'), findsOneWidget);
    expect(find.textContaining('Practice moved'), findsNothing);
    expect(telegram.reads, isEmpty);
    expect(tester.takeException(), isNull);
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/extra-feed.png');
  });

  testWidgets('a selected quick reply opens the right linked composer without sending', (tester) async {
    LocalAi.debugCalls = (method, args) async => switch (method) {
      'status' => 'available',
      'replies' => ['Almost there', 'In a moment'],
      _ => null,
    };
    await open(tester, choices: {TldrLayout.preference: '[["needsReply",0,0,12,6,{"networks":["telegram"]}]]'});
    await tester.tap(inside('needsReply', 'Almost there'));
    await settle(tester);
    final page = tester.widget<InboxChatScreen>(find.byType(InboxChatScreen));
    expect(page.chatId, 'ana');
    expect(page.showMessage, '2');
    expect(page.draft, 'Almost there');
    expect(tester.takeException(), isNull);
  });

  testWidgets('local decisions display only original lines and never mix in excluded chats', (tester) async {
    final prompts = <String>[];
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method == 'summarize' && args['kind'] == 'actions') {
        prompts.add(args['text'] as String);
        return '2,2,77';
      }
      return null;
    };
    final app = AppState()
      ..set(TldrLayout.preference, '[["decisions",0,0,12,6,{"sources":["text:1"]}]]')
      ..setFlag('summaries', true);
    final sync = await openRecaps(tester, app);
    final sheet = await loadSheet(tester);
    Future<void> show() async {
      await pumpScreen(tester, sheet, const TldrDashboard(), app, size: const Size(1260, 870), platform: 'desktop');
      await settle(tester);
      await sync.settled;
      await _advanceSummary(tester);
      await sync.settled;
      await settle(tester);
    }
    await show();
    expect(prompts, isNotEmpty);
    expect(prompts.every((p) => p.contains('Still on for 7?') && !p.contains('photos') && !p.contains('cabin')), isTrue);
    expect(inside('decisions', 'near the station'), findsOneWidget);
    expect(inside('decisions', 'Still on for 7?'), findsNothing);
    expect(find.textContaining('77'), findsNothing);
    final count = prompts.length;
    await tester.pumpWidget(const SizedBox.shrink());
    await sync.settled;
    LocalAi.instance.debugReset();
    await sync.settled;
    await show();
    expect(prompts, hasLength(count));
    expect(inside('decisions', 'near the station'), findsOneWidget);
  });

  testWidgets('flag, snooze and finish one message with its original thread identity', (tester) async {
    final z = Snoozed.instance..start(AppState());
    addTearDown(z.reset);
    await extras(tester, '[["followUps",0,0,12,6,{"sources":["text:1"]}]]');
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await settle(tester);
    }

    await tap(find.byKey(const ValueKey('tldr-remind')));
    expect(find.textContaining('photos ready'), findsNothing);
    await tap(find.textContaining('Still on for 7?'));
    await tap(find.text('For an hour'));
    final until = z.messageUntil('text:1', 'sms:13');
    expect(until, isNotNull);
    expect(inside('followUps', 'Still on for 7?'), findsOneWidget);
    await tap(find.byWidgetPredicate((w) => w is IconTap && w.label == 'Snooze'));
    await tap(find.text('For 3 hours'));
    expect(z.messageUntil('text:1', 'sms:13')!.isAfter(until!), isTrue);
    await tap(find.byKey(const ValueKey('tldr-complete-text:1-sms:13')));
    expect(z.followUpAt('text:1', 'sms:13'), isNull);
    expect(inside('followUps', 'Still on for 7?'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('old pinned conversations and saved drafts stay out of the daily recap', (tester) async {
    phone.conversations.last.addAll({'pinned': true, 'draft': 'Finish this later'});
    phone.conversations[1].addAll({'pinned': true, 'draft': 'Muted draft'});
    await extras(tester, '[["drafts",0,0,6,6],["favorites",6,0,6,6],["recent",0,6,12,5]]');
    expect(inside('favorites', 'Old Friend'), findsOneWidget);
    expect(inside('drafts', 'Finish this later'), findsOneWidget);
    expect(inside('recent', 'Old Friend'), findsNothing);
    expect(find.textContaining('Muted draft'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('media filters, trending drill-down and pulse grouping work with populated sources', (tester) async {
    await _seedSpaces();
    phone.conversations.first['pinned'] = true;
    phone.messages[1]!.insert(0, _text(14, '+15551230001', 'See #night https://example.org/night', const Duration(minutes: 1)));
    phone.messages[2]!.insert(0, _text(26, '+15551230002', 'Details for #night', const Duration(minutes: 3)));
    await extras(
      tester,
      '[["media",0,0,6,6],["activity",6,0,6,6],["trending",0,6,6,6],["favorites",6,6,6,6,{"sources":["text:1","inbox:telegram:ana"]}]]',
    );
    expect(inside('media', 'https://example.org/night'), findsOneWidget);
    expect(inside('favorites', 'Ana Lima'), findsOneWidget);
    expect(inside('favorites', 'Maya Chen'), findsOneWidget);
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/extra-activity.png');
    Future<void> tapKey(String id) async {
      await tester.tap(find.byKey(ValueKey('tldr-$id')));
      await settle(tester);
    }

    await tapKey('filter-photo');
    expect(inside('media', 'No shared media'), findsOneWidget);
    await tapKey('filter-link');
    expect(inside('media', 'https://example.org/night'), findsOneWidget);
    await tapKey('pulse-telegram');
    await tapKey('pulse-chart');
    expect(inside('activity', ' – '), findsOneWidget);
    await tapKey('pulse-group');
    expect(find.byKey(const ValueKey('tldr-pulse-text:1')), findsOneWidget);
    await tester.tap(inside('trending', '#night').first);
    await settle(tester);
    expect(find.textContaining('Details for #night'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact cards expand into a browsable list and keep their gutter at RTL phone widths', (tester) async {
    await extras(
      tester,
      '[["needsReply",0,0,3,3],["activity",3,0,3,3],["favorites",6,0,3,3,{"sources":["text:1"]}],["drafts",9,0,3,3]]',
      direction: TextDirection.rtl,
      size: const Size(320, 750),
    );
    await tester.tap(inside('needsReply', 'Open threads'));
    await settle(tester);
    expect(find.textContaining('Still on for 7?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a phone opens TL;DR from the search strip and backs out without changing desktop preferences', (tester) async {
    final state = await open(tester, choices: {tldrChoice: 'off'}, size: const Size(390, 840));
    final button = find.byKey(const ValueKey('messages-dashboard'));
    final header = find.byKey(const ValueKey('messages-dashboard-swipe'));
    expect(button, findsOneWidget);
    expect(_dashboard, findsNothing);
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/phone-entry.png');
    final start = tester.getCenter(header);
    for (final delta in [const Offset(-32, 0), const Offset(96, 0), const Offset(-70, 96)]) {
      await tester.dragFrom(start, delta);
      await settle(tester);
      expect(_dashboard, findsNothing);
    }
    final cancelled = await tester.startGesture(start);
    await cancelled.moveBy(const Offset(-120, 0));
    await cancelled.cancel();
    await settle(tester);
    expect(_dashboard, findsNothing);

    await tester.dragFrom(start, const Offset(-130, 4));
    await settle(tester);
    expect(_dashboard, findsOneWidget);
    expect(_switch, findsNothing);
    expect(find.byKey(const ValueKey('tldr-back')), findsOneWidget);
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/phone-dashboard.png');
    await tester.timedDrag(find.text('TL;DR'), const Offset(275, 0), const Duration(milliseconds: 440));
    await settle(tester);
    expect(_dashboard, findsNothing);
    await tester.tap(button);
    await settle(tester);
    expect(_dashboard, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tldr-back')));
    await settle(tester);
    expect(_dashboard, findsNothing);
    expect(state.choice(tldrChoice, ''), 'off');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a drag within an active search leaves the phone in search', (tester) async {
    await open(tester, size: const Size(390, 840));
    final header = find.byKey(const ValueKey('messages-dashboard-swipe'));
    final search = find.descendant(of: header, matching: find.byType(EditableText));
    await tester.enterText(search, 'Maya');
    await settle(tester);
    await tester.dragFrom(tester.getCenter(header), const Offset(-115, 0));
    await settle(tester);
    expect(_dashboard, findsNothing);
    expect(tester.widget<EditableText>(search).controller.text, 'Maya');
    expect(tester.takeException(), isNull);
  });

  testWidgets('unfolding a phone with the dashboard open keeps one dashboard and preserves the layout', (tester) async {
    await open(tester, size: const Size(320, 780), direction: TextDirection.rtl);
    final button = find.byKey(const ValueKey('messages-dashboard'));
    await tester.tap(button);
    await settle(tester);
    expect(_dashboard, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tldr-edit')));
    await settle(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byKey(const ValueKey('tldr-edit')), findsOneWidget);
    tester.view.physicalSize = const Size(1000, 800) * tester.view.devicePixelRatio;
    await settle(tester);
    expect(button, findsNothing);
    expect(find.byType(TldrDashboard, skipOffstage: false), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tldr-back')));
    await settle(tester);
    expect(find.byKey(const ValueKey('tldr-more')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the dashboard starts on; its menu takes it away and the switch on the logo screen brings it back', (tester) async {
    final state = await open(tester);
    expect(_dashboard, findsOneWidget);
    expect(find.text('TL;DR'), findsOneWidget);
    expect(_switch, findsNothing);
    expect(find.byKey(const ValueKey('pane-logo')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('tldr-more')));
    await settle(tester);
    await tester.tap(find.text('Remove TL;DR dashboard'));
    await settle(tester);
    expect(state.choice(tldrChoice, ''), 'off');
    expect(_dashboard, findsNothing);
    expect(find.text('Choose a conversation'), findsOneWidget);
    expect(find.text('Enable TL;DR Dashboard'), findsOneWidget);
    expect(tester.widget<GlacierSwitch>(_switch).checked, isFalse);
    expect(tester.getRect(_switch).top, greaterThan(tester.getRect(find.text('Choose a conversation')).bottom));

    await tester.tap(_switch);
    await settle(tester);
    expect(state.choice(tldrChoice, ''), 'on');
    expect(_dashboard, findsOneWidget);
    expect(find.text('Choose a conversation'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an existing dashboard opt-out still shows the logo', (tester) async {
    await open(tester, choices: {tldrChoice: 'off'});
    expect(_dashboard, findsNothing);
    expect(find.byKey(const ValueKey('pane-logo')), findsOneWidget);
    expect(tester.widget<GlacierSwitch>(_switch).checked, isFalse);
  });

  testWidgets('Mentions shows the unread ping, opens its space and can switch to all threads', (tester) async {
    await _seedSpaces();
    final general = _circle.channels.first;
    _hold(general, [
      HangoutMessage(id: 'p1', from: 'a', name: 'Maya', text: '@Me bring a tripod?', at: _ago(const Duration(minutes: 3)),
        mentions: [Mention(0, 3, _mine.id)]),
      HangoutMessage(id: 'p2', from: 'a', name: 'Maya', text: 'Peak is at 2am', at: _ago(const Duration(minutes: 2))),
    ]);
    _hold(_circle.channels.last, [
      HangoutMessage(id: 'm2', from: 'b', name: 'Sam', text: 'New playlist', at: _ago(const Duration(minutes: 1))),
    ]);
    await open(tester);
    final row = _card('circle:${_circle.seed}');
    checkHighlight(tester, 'circle:${_circle.seed}');
    expect(find.descendant(of: row, matching: find.textContaining('bring a tripod?')), findsOneWidget);
    final card = tester.widget<TldrCardView>(find.byKey(ValueKey('circle:${_circle.seed}'))).card;
    expect((card.opens as VoiceChannel).seed, general.seed);
    expect(card.replyLines.last.text, 'Peak is at 2am');
    expect(_card('text:1'), findsNothing);
    await tester.tap(find.text('All threads'));
    await settle(tester);
    expect(_card('text:1'), findsOneWidget);
    expect(Circles.instance.unread(_circle), 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Graphite uses a subtle selection wash and unread badges without changing the row size', (tester) async {
    await _seedSpaces();
    final state = AppState()..setTheme('dark')..set(NavStyle.pref, NavStyle.rail.name);
    await pumpScreen(tester, await loadSheet(tester), const AppShell(), state,
        size: const Size(1280, 860), platform: 'desktop', theme: 'dark');
    await settle(tester);
    final before = tester.getSize(_card('text:1'));
    await tester.tap(_card('text:1'));
    await settle(tester);
    expect(tester.getSize(_card('text:1')), before);
    expect(_spot('text:1'), findsOneWidget);
    final row = find.byKey(const ValueKey('text:1'));
    checkHighlight(tester, 'text:1');
    final box = tester.widget<Container>(find.descendant(of: row, matching: find.byType(Container)).first);
    expect((box.decoration! as BoxDecoration).color!.a, closeTo(.10, .005));
    expect(find.byKey(const ValueKey('tldr-unread-text:1')), findsOneWidget);
    expect(find.byKey(const ValueKey('tldr-unread-text:2')), findsNothing);
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/dashboard-graphite.png');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the spotlight leads with the first unread and the inbox groups missed threads before read ones', (tester) async {
    await _seedSpaces();
    await open(tester, choices: {'theme': 'dark'});
    expect(_dashboard, findsOneWidget);
    expect(find.byKey(const ValueKey('tldr-reading')), findsNothing);
    final circle = 'circle:${_circle.seed}';
    checkHighlight(tester, circle);
    expect(_order(tester), [
      circle, 'net:telegram:ana', 'text:1', 'text:4', 'text:2', 'space:${Voice.instance.own.single.seed}',
    ]);
    expect(_card('text:3'), findsNothing, reason: 'old and read');
    expect(_card('text:5'), findsNothing, reason: 'muted');
    expect(tester.getRect(_spot(circle)).right, lessThan(tester.getRect(_card(circle)).left));
    expect(find.descendant(of: _spot(circle), matching: find.textContaining('#general', findRichText: true)), findsOneWidget);
    expect(find.descendant(of: _spot(circle), matching: find.text('“Peak is at 2am”')), findsOneWidget);
    expect(find.descendant(of: _spot(circle), matching: find.textContaining('Anyone up for the meteor shower?')), findsOneWidget);
    expect(find.text('1 of 4'), findsOneWidget);
    expect(find.text('All  6'), findsOneWidget);
    expect(find.descendant(of: _card('text:1'), matching: find.text('Still on for 7?')), findsOneWidget);
    expect(find.descendant(of: _card('text:2'), matching: find.text('Sam Rivera: I booked the cabin')), findsOneWidget);
    expect(find.byKey(const ValueKey('tldr-unread-text:1')), findsOneWidget);
    expect(find.byKey(const ValueKey('tldr-unread-text:2')), findsNothing);

    Finder inTile(String kind, String words) => find.descendant(of: _tile(kind), matching: find.text(words, findRichText: true));
    expect(inTile('circle', '2 missed of 2'), findsOneWidget);
    expect(inTile('dm', '4 missed of 6'), findsOneWidget);
    expect(inTile('chat', '0 missed of 6'), findsOneWidget);

    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/dashboard-dark.png');
    await tester.tap(find.byKey(const ValueKey('tldr-edit')));
    await settle(tester);
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/edit.png');
    await tester.tap(find.byKey(const ValueKey('tldr-add')));
    await settle(tester);
    expect(find.text('Group chats'), findsOneWidget);
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/add-widget.png');
    expect(tester.takeException(), isNull);
  });

  testWidgets('arrows wrap within the current queue, rows preview, and filters never mark anything read', (tester) async {
    await _seedSpaces();
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('tldr-previous')));
    await settle(tester);
    expect(_spot('text:4'), findsOneWidget);
    expect(find.text('4 of 4'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tldr-next')));
    await settle(tester);
    expect(_spot('circle:${_circle.seed}'), findsOneWidget);
    await tester.tap(_card('text:2'));
    await settle(tester);
    expect(find.text('Already read'), findsOneWidget);
    expect(_spot('text:2'), findsOneWidget);
    await tester.tap(find.text('Unread  4', findRichText: true));
    await settle(tester);
    expect(_order(tester).length, 4);
    expect(_card('text:2'), findsNothing);
    await tester.tap(_tile('dm'));
    await settle(tester);
    expect(_order(tester), ['net:telegram:ana', 'text:1', 'text:4']);
    await tester.tap(_tile('dm'));
    await settle(tester);
    expect(_order(tester).length, 4);
    expect(phone.asked.where((a) => a.startsWith('markRead')), isEmpty);
    expect(telegram.reads, isEmpty);
    expect(Circles.instance.unread(_circle), 2);
  });

  testWidgets('mark read acts on the current preview when the counts stay the same', (tester) async {
    await open(tester);
    await tester.tap(_card('text:1'));
    await settle(tester);
    await tester.tap(_card('text:4'));
    await settle(tester);
    expect(_spot('text:4'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tldr-mark')));
    await settle(tester);
    expect(phone.asked, contains('markRead 4'));
    expect(phone.asked, isNot(contains('markRead 1')));
    expect(telegram.reads, isEmpty);
  });

  testWidgets('read actions advance the preview, and mark all only covers the selected source', (tester) async {
    await _seedSpaces();
    await open(tester);
    await tester.tap(_card('text:1'));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('tldr-mark')));
    await settle(tester);
    expect(phone.asked, contains('markRead 1'));
    expect(find.byKey(const ValueKey('tldr-unread-text:1')), findsNothing);
    expect(_spot('text:4'), findsOneWidget);
    await tester.tap(_tile('dm'));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('tldr-mark-all')));
    await settle(tester);
    expect(telegram.reads, ['ana']);
    expect(phone.asked, contains('markRead 4'));
    expect(phone.asked, isNot(contains('markRead 5')));
    expect(_card('text:4'), findsNothing, reason: 'older than the day and read');
    expect(find.text('You’re all caught up'), findsOneWidget);
    expect(Circles.instance.unread(_circle), 2);
    await tester.tap(find.text('Show all sources'));
    await settle(tester);
    await tester.tap(find.byKey(ValueKey('tldr-mark-circle:${_circle.seed}')));
    await settle(tester);
    expect(Circles.instance.unread(_circle), 0);
    expect(find.text('You’re all caught up'), findsOneWidget);
    await tester.tap(find.text('Browse read threads'));
    await settle(tester);
    expect(find.text('Already read'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (theme, size) in [('dark', const Size(900, 700)), ('light', const Size(320, 780))]) {
    testWidgets('the caught-up card needs no image and can reopen a read thread ($theme)', (tester) async {
      await _seedSpaces();
      await pumpScreen(tester, await loadSheet(tester), const TldrDashboard(), AppState()..setTheme(theme),
          size: size, platform: size.width > 600 ? 'desktop' : 'mobile', theme: theme);
      await settle(tester);
      final mark = find.byKey(const ValueKey('tldr-mark-all'));
      await tester.ensureVisible(mark);
      await tester.tap(mark);
      await settle(tester);
      final card = find.byKey(const ValueKey('tldr-caught-up'));
      expect(find.descendant(of: card, matching: find.text('You’re all caught up')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.byType(Image)), findsNothing);
      await tester.ensureVisible(card);
      await settle(tester);
      (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/caught-up-$theme.png');
      await tester.tap(find.text('Browse read threads'));
      await settle(tester);
      expect(card, findsNothing);
      expect(find.text('Already read'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a circle draft and its suggested replies belong to the space the spotlight opens', (tester) async {
    await _seedSpaces();
    final music = _circle.channels.last;
    _hold(music, [HangoutMessage(id: 'm2', from: 'b', name: 'Sam Rivera', text: 'New playlist', at: _ago(Duration.zero))]);
    Voice.instance.markRead(music);
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method != 'replies') return null;
      final last = (args['messages'] as List).last as Map;
      return last['text'] == 'Peak is at 2am' ? ['I’ll be there'] : null;
    };
    await open(tester);
    final circle = 'circle:${_circle.seed}';
    final preview = _spot(circle);
    expect(find.descendant(of: preview, matching: find.textContaining('#general', findRichText: true)), findsOneWidget);
    expect(find.descendant(of: preview, matching: find.text('“Peak is at 2am”')), findsOneWidget);
    await tester.tap(find.text('I’ll be there'));
    await settle(tester);
    expect(find.byKey(const ValueKey('tldr-draft')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tldr-mark')));
    await settle(tester);
    await tester.tap(_card(circle));
    await settle(tester);
    expect(find.descendant(of: preview, matching: find.textContaining('#music', findRichText: true)), findsOneWidget);
    expect(find.descendant(of: preview, matching: find.text('“New playlist”')), findsOneWidget);
    expect(find.byKey(const ValueKey('tldr-draft')), findsNothing);
    expect(find.text('I’ll be there'), findsNothing);
  });

  testWidgets('a local summary adds context below the original quote and makes suggestions editable', (tester) async {
    await _seedSpaces();
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method == 'summarize' && (args['text'] as String).contains('meteor shower')) {
        return 'Maya wants to know who’s staying up to watch the meteor shower.';
      }
      if (method == 'replies' && ((args['messages'] as List).last as Map)['text'] == 'Peak is at 2am') {
        return ['Count me in', 'Where?', 'Too late for me'];
      }
      return null;
    };
    await open(tester, choices: {'theme': 'dark'});
    final preview = _spot('circle:${_circle.seed}');
    expect(find.descendant(of: preview, matching: find.text('“Peak is at 2am”')), findsOneWidget);
    expect(find.descendant(of: preview, matching: find.textContaining('Maya wants to know')), findsOneWidget);
    expect(find.text('Summaries stay on this device'), findsOneWidget);
    (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/dashboard-replies.png');
    await tester.tap(find.text('Count me in'));
    await settle(tester);
    expect(find.byKey(const ValueKey('tldr-draft')), findsOneWidget);
    expect(Circles.instance.unread(_circle), 2);
    await tester.tap(find.byWidgetPredicate((w) => w is IconTap && w.label == 'Discard draft'));
    await settle(tester);
    expect(find.byKey(const ValueKey('tldr-draft')), findsNothing);
    expect(find.text('Count me in'), findsOneWidget);
  });

  testWidgets('a read from an open text thread updates the dashboard without another message', (tester) async {
    await open(tester);
    expect(find.byKey(const ValueKey('tldr-unread-text:1')), findsOneWidget);
    await Sms.instance.markRead(1);
    await tester.pump();
    await tester.pump(TldrDay.settle);
    await settle(tester);
    expect(find.byKey(const ValueKey('tldr-unread-text:1')), findsNothing);
    expect(_card('text:1'), findsOneWidget);
  });

  for (final direction in TextDirection.values) {
    testWidgets('a narrow pane stacks the spotlight above the inbox ($direction)', (tester) async {
      await _seedSpaces();
      await pumpScreen(tester, await loadSheet(tester), const TldrDashboard(), AppState(), size: const Size(320, 780), direction: direction);
      await settle(tester);
      final circle = 'circle:${_circle.seed}';
      expect(tester.getRect(_spot(circle)).bottom, lessThan(tester.getRect(_card(circle)).top));
      checkHighlight(tester, circle);
      if (direction == TextDirection.ltr) {
        (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/dashboard-narrow.png');
      }
      // The threads are scrolled to the card first, and the page by where it stood before that: the second time it is
      // where it is.
      for (var i = 0; i < 2; i++) {
        await tester.ensureVisible(_card('text:1'));
        await settle(tester);
      }
      await tester.tap(_card('text:1'));
      await settle(tester);
      expect(_spot('text:1'), findsOneWidget);
      expect(tester.getRect(_spot('text:1')).top, greaterThanOrEqualTo(-1));
      if (direction == TextDirection.ltr) {
        await tester.ensureVisible(find.byKey(const ValueKey('tldr-edit')));
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('tldr-edit')));
        await settle(tester);
        expect(find.byKey(const ValueKey('tldr-save')).hitTestable(), findsOneWidget);
        (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/edit-narrow.png');
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a thread reveals a brief moved below the fold, and without a brief opens directly', (tester) async {
    await _seedSpaces();
    const layout = TldrLayout.daily;
    final moved = layout.move(layout.slots.first, 0, 4, stacked: true);
    final state = AppState()..set(TldrLayout.preference, moved.encode());
    await pumpScreen(tester, await loadSheet(tester), const TldrDashboard(), state, size: const Size(370, 710));
    await settle(tester);
    expect(tester.getTopLeft(_spot('circle:${_circle.seed}')).dy, greaterThan(710));
    await tester.tap(_card('text:1'));
    await settle(tester);
    final shown = tester.getRect(_spot('text:1'));
    expect(shown.top, greaterThanOrEqualTo(0));
    expect(shown.bottom, lessThanOrEqualTo(711));
    await tester.pumpWidget(const SizedBox());
    await open(tester, choices: {TldrLayout.preference: layout.removeSlot(TldrWidget.brief.name).encode()});
    await tester.tap(_card('text:1'));
    await settle(tester);
    expect(tester.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('populated minimum-width widgets keep their controls usable with large type', (tester) async {
    await _seedSpaces();
    var layout = TldrLayout.daily;
    for (final id in TldrWidget.values) {
      layout = layout.add(id);
      layout = layout.resize(layout.slots.singleWhere((s) => s.id == id), -12, -12);
    }
    final state = AppState()..set(TldrLayout.preference, layout.encode());
    await pumpScreen(tester, await loadSheet(tester), Builder(builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
      child: const TldrDashboard(),
    )), state, size: const Size(880, 850), direction: TextDirection.rtl);
    await settle(tester);
    expect(tester.takeException(), isNull);
    for (final width in [880, 320]) {
      tester.view.physicalSize = Size(width * 2, 1700);
      await settle(tester);
      expect(find.byKey(const ValueKey('tldr-open')).hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('tldr-mark')).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  // The wash under a pointer
  // stopped short of the mark at the row's end; the selected one did not.
  for (final direction in TextDirection.values) {
    testWidgets('a row\'s wash, selected, hovered or pressed, holds the mark at its end ($direction)', (tester) async {
      final semantics = tester.ensureSemantics();
      await _seedSpaces();
      final state = AppState()..setTheme('dark')..set(NavStyle.pref, NavStyle.rail.name);
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), state,
          size: const Size(1280, 860), platform: 'desktop', theme: 'dark', direction: direction);
      await settle(tester);

      /// The grounds drawn in the row of [key], its corners rounded: the selected one, and the pointer's.
      List<Rect> washes(String key) => [
            for (final e in find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(DecoratedBox)).evaluate())
              if ((e.widget as DecoratedBox).decoration case BoxDecoration(color: final Color c, borderRadius: BorderRadius()) when c.a > 0 && c.a < .11)
                if (tester.getRect(find.byElementPredicate((x) => x == e)) case final Rect r when r.width > 200) r,
            for (final at in find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(HoverGround)).evaluate())
              if (HoverGround.shown(at) case final it? when it.rect.width > 200) it.rect,
          ];
      Finder mark(String key) => find.byKey(ValueKey(key == 'text:2' ? 'tldr-read-$key' : 'tldr-mark-$key'));
      void holds(String key, int count, String why) {
        final at = tester.getRect(mark(key));
        final found = washes(key);
        expect(found, hasLength(count), reason: why);
        for (final wash in found) {
          expect(wash.expandToInclude(at), wash, reason: '$why: $wash holds $at');
          expect(wash, found.first, reason: '$why: one shape');
        }
      }

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      // One read, with the room its tick had, and one unread, with its button.
      for (final key in ['text:2', 'text:1']) {
        final words = find.descendant(of: _card(key), matching: find.byType(Text)).first;
        await mouse.moveTo(Offset.zero);
        await settle(tester);
        final markAt = tester.getRect(mark(key)), wordsAt = tester.getRect(words);
        expect(washes(key), isEmpty);
        await mouse.moveTo(tester.getCenter(words));
        await settle(tester);
        holds(key, 1, '$key hovered');
        if (key == 'text:2') {
          (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/row-hover-${direction.name}.png');
        }
        await mouse.moveTo(tester.getCenter(mark(key)));
        await settle(tester);
        holds(key, 1, '$key with the pointer on its mark');
        await mouse.moveTo(tester.getCenter(words));
        await mouse.down(tester.getCenter(words));
        await tester.pump(const Duration(milliseconds: 150));
        holds(key, 2, '$key pressed, under the pointer');
        await mouse.up();
        await settle(tester);
        expect(_spot(key), findsOneWidget);
        holds(key, 2, '$key selected, still hovered');
        await mouse.moveTo(Offset.zero);
        await settle(tester);
        holds(key, 1, '$key selected');
        expect(tester.getRect(mark(key)), markAt, reason: 'nothing moves as it is chosen');
        expect(tester.getRect(words).topLeft.dy, wordsAt.topLeft.dy);
        expect(direction == TextDirection.ltr ? tester.getRect(words).left : tester.getRect(words).right,
            direction == TextDirection.ltr ? wordsAt.left : wordsAt.right);
        if (key == 'text:2') {
          (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/row-selected-${direction.name}.png');
        }
      }

      // The button in the row is still its own: to a screen reader, and to a press, which reads and does not choose.
      expect(tester.getSemantics(mark('net:telegram:ana')), isSemantics(label: 'Mark as read', isButton: true, hasTapAction: true));
      await tester.tap(mark('net:telegram:ana'));
      await settle(tester);
      expect(telegram.reads, ['ana']);
      expect(_spot('text:1'), findsOneWidget);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  }

  for (final direction in TextDirection.values) {
    testWidgets('the quiet buttons have equal room at both ends, the foot\'s inside the card ($direction)', (tester) async {
      await _seedSpaces();
      final state = AppState()..setTheme('dark')..set(NavStyle.pref, NavStyle.rail.name);
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), state,
          size: const Size(1280, 860), platform: 'desktop', theme: 'dark', direction: direction);
      await settle(tester);
      await tester.tap(_card('text:1'));
      await settle(tester);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final spot = _spot('text:1');
      final usual = tester.element(spot).tokens.space(2); // as a context menu's rows have
      final ltr = direction == TextDirection.ltr;
      Finder within(String key, Type type) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(type));

      for (final key in ['tldr-previous', 'tldr-next']) {
        final button = tester.getRect(find.byKey(ValueKey(key)));
        expect(button.width, button.height);
        expect(button.center.dx, closeTo(tester.getCenter(within(key, AppIcon)).dx, .01));
      }
      for (final key in ['tldr-mark', 'tldr-mark-all']) {
        final icon = tester.getRect(within(key, AppIcon)), words = tester.getRect(within(key, Text));
        await mouse.moveTo(tester.getCenter(within(key, Text)));
        await settle(tester);
        final button = find.byKey(ValueKey(key));
        expect(hoverGround(button), isNotNull, reason: key);
        final ground = hoverGround(button)!, held = icon.expandToInclude(words);
        expect(held.left - ground.left, closeTo(ground.right - held.right, .01), reason: '$key: the same at both ends');
        expect(held.left - ground.left, greaterThanOrEqualTo(usual - .01), reason: key);
        expect(ground.height, 36, reason: key);
        expect(tester.getRect(within(key, AppIcon)), icon, reason: '$key: nothing moves under the pointer');
        if (key == 'tldr-mark') {
          final card = tester.getRect(spot);
          expect(card.deflate(2).expandToInclude(ground), card.deflate(2), reason: '$key: inside the card');
          // All of the ground answers the pointer, the part past the content too.
          await mouse.moveTo(Offset.zero);
          await settle(tester);
          expect(hoverGround(button), isNull);
          await mouse.moveTo(ltr ? ground.centerRight - const Offset(2, 0) : ground.centerLeft + const Offset(2, 0));
          await settle(tester);
          expect(hoverGround(button), ground, reason: '$key answers at its edge');
        }
        (await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single)).keep('build/tldr/$key-hover-${direction.name}.png');
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('in the light look, and nothing in the dashboard reads a card as read', (tester) async {
    await _seedSpaces();
    await open(tester, choices: {tldrChoice: 'on', 'theme': 'light'});
    final drawn = await Drawn.of(tester, find.byType(WidgetsApp).evaluate().single);
    drawn.keep('build/tldr/dashboard-light.png');
    checkHighlight(tester, 'circle:${_circle.seed}');
    expect(phone.asked.where((a) => a.startsWith('markRead')), isEmpty);
    expect(telegram.reads, isEmpty);
    expect(Circles.instance.unread(_circle), 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Open thread from a preview opens its conversation, its chat, or its circle\'s space', (tester) async {
    await _seedSpaces();
    await open(tester, choices: {tldrChoice: 'on'});
    await tester.tap(_card('text:1'));
    await settle(tester);
    expect(find.byType(ThreadScreen), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tldr-open')));
    await settle(tester);
    expect(find.byType(ThreadScreen), findsOneWidget);
    expect(tester.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, 1);

    AppShellState.live!.close();
    await settle(tester);
    expect(_dashboard, findsOneWidget, reason: 'back under it when the conversation is shut');
    await tester.tap(_card('net:telegram:ana'));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('tldr-open')));
    await settle(tester);
    expect(find.byType(InboxChatScreen), findsOneWidget);

    AppShellState.live!.close();
    await settle(tester);
    await tester.tap(_card('circle:${_circle.seed}'));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('tldr-open')));
    await settle(tester);
    await settle(tester);
    expect(AppShellState.live!.circleOpen, isTrue, reason: 'the circle open, at its space with the unread');
    expect(tester.takeException(), isNull);
  });

  testWidgets('with the device\'s own model each card is summed up in a sentence; turned off, the newest lines', (tester) async {
    final asked = <String>[];
    final kinds = <Object?>[];
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method == 'summarize') {
        kinds.add(args['kind']);
        final text = args['text'] as String;
        asked.add(text);
        return text.contains('Maya Chen: Still on for 7?') ? 'Maya found a place near the station and asks if 7 still works.' : null;
      }
      return null;
    };
    await open(tester, choices: {tldrChoice: 'on'});
    await settle(tester);
    expect(find.byKey(const ValueKey('tldr-summary-text:1')), findsOneWidget);
    expect(find.descendant(of: _card('text:1'), matching: find.textContaining('Maya found a place near the station and asks if 7 still works.', findRichText: true)), findsOneWidget);
    // As the model reads a conversation, the missed before the rest of the day.
    final maya = asked.indexOf('You: Dinner tonight? 🍜\nMaya Chen: I found a place near the station\nMaya Chen: Still on for 7?');
    expect(maya, greaterThanOrEqualTo(0), reason: '$asked');
    expect(kinds, everyElement('tldr'));
    expect(asked.where((t) => t.contains('Practice moved')), isEmpty, reason: 'a muted group is never read by the model (GMFB-173)');
    expect(asked.indexWhere((t) => t.contains('I booked the cabin')), greaterThan(maya));
    expect(asked.where((t) => t.contains('Call me when you can')), isEmpty, reason: 'one line alone is shown, not summed up');
    expect(tester.takeException(), isNull);
  });

  testWidgets('reopening restores matching recaps, edits only rerun one card, and only visible controls request replies', (tester) async {
    final app = AppState();
    final sync = await openRecaps(tester, app);
    final generated = <String>[];
    var replies = 0;
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method == 'summarize') {
        generated.add(args['text'] as String);
        return 'Recap ${generated.length}';
      }
      if (method == 'replies') {
        replies++;
        return ['Yes'];
      }
      return null;
    };
    var day = TldrDay(app: app)..start();
    await tester.pump();
    final count = generated.length;
    expect(count, greaterThan(1));
    expect(replies, 0);
    expect(app.withPrefix('tldr_summaries_').toString(), isNot(contains('Still on for 7?')));
    day.dispose();
    await sync.settled;
    LocalAi.instance.debugReset();
    await sync.settled;
    day = TldrDay(app: app)..start();
    await tester.pump();
    expect(generated, hasLength(count));
    final card = day.cards.firstWhere((c) => c.key == 'text:1');
    expect(day.summaryOf(card), isNotNull);
    final row = Object();
    day.focusReplies(card, owner: row);
    day.focusReplies(null, owner: row);
    await tester.pump();
    expect(replies, 0, reason: 'An unmounted row should leave the queue');
    day.focusReplies(card, owner: row);
    day.focusReplies(card);
    day.focusReplies(null, owner: row);
    await tester.pump();
    expect(replies, 1);
    expect(day.repliesOf(card), ['Yes']);
    day.dispose();
    await sync.settled;
    LocalAi.instance.debugReset();
    await sync.settled;
    phone.messages[1]![1]['body'] = 'I found a new place near the river';
    day = TldrDay(app: app)..start();
    await tester.pump();
    expect(generated, hasLength(count + 1));
    expect(generated.last, contains('near the river'));
    day.resummarize();
    await tester.pump();
    expect(generated, hasLength(count * 2 + 1));
    day.dispose();
  });

  testWidgets('changing models refreshes the dashboard and ignores an outstanding old answer', (tester) async {
    final old = Completer<String?>();
    final q = Qwen.instance;
    q.debugReset(state: QwenState.ready);
    addTearDown(q.debugReset);
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method == 'summarize') return q.active == QwenModel.qwen25 ? old.future : q.active!.label;
      if (method == 'replies') return [q.active!.label];
      return null;
    };
    final day = TldrDay(app: AppState())..start();
    try {
      await tester.pump();
      final card = day.cards.firstWhere((c) => c.key == 'text:1');
      expect(day.thinking, isNotNull);
      day.focusReplies(card);
      q.debugReset(state: QwenState.ready, model: QwenModel.qwen35Two);
      old.complete('Old summary');
      await tester.pump();
      expect(day.summaryOf(card), QwenModel.qwen35Two.label);
      expect(day.repliesOf(card), [QwenModel.qwen35Two.label]);
      q.debugReset(state: QwenState.ready, model: QwenModel.qwen35Four);
      await tester.pump();
      expect(day.summaryOf(card), QwenModel.qwen35Four.label);
      expect(day.repliesOf(card), [QwenModel.qwen35Four.label]);
    } finally {
      day.dispose();
    }
  });

  testWidgets('where the person turned summaries off, the model is not asked', (tester) async {
    final asked = <String>[];
    LocalAi.debugCalls = (method, args) async {
      asked.add(method);
      return method == 'status' ? 'available' : 'A sentence';
    };
    await open(tester, choices: {tldrChoice: 'on', 'summaries': 'off'});
    await settle(tester);
    expect(asked, isNot(contains('summarize')));
    expect(find.byKey(const ValueKey('tldr-summary-text:1')), findsNothing);
    expect(find.descendant(of: _card('text:1'), matching: find.text('Still on for 7?')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the device\'s model suggests replies where someone else wrote last; the edited draft follows into the composer', (tester) async {
    final heard = <List<Object?>>[];
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method == 'replies') {
        final lines = args['messages'] as List;
        heard.add(lines);
        final last = lines.last as Map;
        return last['text'] == 'Still on for 7?' ? ['Yes, 7 works', 'See you there', 'Running late'] : null;
      }
      return null;
    };
    await open(tester, choices: {tldrChoice: 'on'});
    await settle(tester);
    await tester.tap(_card('text:1'));
    await settle(tester);
    final chips = find.byKey(const ValueKey('tldr-replies-text:1'));
    expect(chips, findsOneWidget);
    for (final r in ['Yes, 7 works', 'See you there', 'Running late']) {
      expect(find.descendant(of: chips, matching: find.text(r)), findsOneWidget);
    }
    expect(heard.any((l) => (l.last as Map)['mine'] == true), isFalse, reason: 'not asked where the person wrote last');
    if (autoUpdateGoldenFiles) await expectLater(_dashboard, matchesGoldenFile('shots/tldr-replies-light.png'));

    await tester.tap(find.descendant(of: chips, matching: find.text('See you there')));
    await settle(tester);
    final draft = find.descendant(of: find.byKey(const ValueKey('tldr-draft')), matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(draft).controller.text, 'See you there');
    await tester.enterText(draft, 'See you there at 7');
    await tester.pump();
    await tester.tap(_card('net:telegram:ana'));
    await settle(tester);
    expect(draft, findsNothing);
    await tester.tap(_card('text:1'));
    await settle(tester);
    expect(tester.widget<EditableText>(draft).controller.text, 'See you there at 7');
    await tester.tap(find.byKey(const ValueKey('tldr-continue')));
    await settle(tester);
    expect(tester.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, 1);
    final field = tester.widget<EditableText>(find.descendant(of: find.byType(ThreadScreen), matching: find.byType(EditableText)).first);
    expect(field.controller.text, 'See you there at 7', reason: 'written in, to send or change; nothing sent');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a chat map alone shows CPU waiting and the active provider without starting a weekly scan', (tester) async {
    LocalAi.debugCalls = (method, args) async => method == 'status' ? 'unavailable' : null;
    await open(tester, choices: {tldrChoice: 'on'});
    final queue = SummaryPacer.instance;
    var busy = true;
    queue.cpuDelay = () => busy ? const Duration(seconds: 8) : null;
    addTearDown(() => queue.cpuDelay = null);
    final held = Completer<String?>();
    final request = queue.run(ProfileTask.prefetch, () => held.future);
    await tester.pump();
    await tester.pump();
    final progress = find.byKey(const ValueKey('tldr-ai-thinking'));
    expect(tester.widget<TldrSummingCard>(progress).words, 'Waiting for lower CPU use');
    expect(tester.widget<TldrSummingCard>(progress).count, 'Chat map');
    busy = false;
    await tester.pump(const Duration(seconds: 8));
    await tester.pump();
    expect(tester.widget<TldrSummingCard>(progress).words, 'Summarizing with ${LocalAi.providerName}');
    await tester.tap(find.byKey(const ValueKey('tldr-week')));
    await settle(tester);
    expect(find.byKey(const ValueKey('week-inspector')), findsNothing);
    expect(find.text('Start weekly catch-up'), findsOneWidget);
    held.complete('A short summary.');
    await tester.pump();
    expect(await request, 'A short summary.');
    await tester.pump();
    expect(progress, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the header button shows progress in place and opens the inspector while running', (tester) async {
    final hold = <Completer<String?>>[];
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method == 'summarize') {
        final c = Completer<String?>();
        hold.add(c);
        return c.future;
      }
      return null;
    };
    await open(tester, choices: {tldrChoice: 'on'});
    await tester.pump();
    final button = find.byKey(const ValueKey('tldr-week'));
    final progress = find.byKey(const ValueKey('tldr-ai-thinking'));
    final counter = find.descendant(of: button, matching: find.textContaining(RegExp(r'^1 of \d+$')));
    expect(find.descendant(of: button, matching: progress), findsOneWidget);
    expect(counter, findsOneWidget);
    expect(find.text('View summary progress'), findsNothing);
    expect(find.byType(TldrSummingCard), findsOneWidget);
    final rect = tester.getRect(button);
    expect(rect, tester.getRect(progress));
    expect(rect.height, lessThanOrEqualTo(44));
    expect(rect.right - tester.getRect(counter).right, inInclusiveRange(4, 16));
    expect(tester.getRect(find.text('TL;DR')).top, lessThan(rect.bottom));
    expect(tester.hasRunningAnimations, isTrue);

    hold.first.complete('A sentence.');
    await _advanceSummary(tester);
    expect(find.descendant(of: button, matching: find.textContaining(RegExp(r'^2 of \d+$'))), findsOneWidget);
    expect(tester.widget<TldrSummingCard>(progress).share, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 400));
    if (autoUpdateGoldenFiles) await expectLater(_dashboard, matchesGoldenFile('shots/tldr-ai-thinking-light.png'));
    await tester.tap(button);
    await settle(tester);
    expect(find.byKey(const ValueKey('week-inspector')), findsNothing);
    await tester.tap(find.text('Start weekly catch-up'));
    await settle(tester);
    expect(find.byKey(const ValueKey('week-inspector')), findsOneWidget);
    // Stop the separate weekly scan. The daily job must keep running.
    await tester.tap(find.byKey(const ValueKey('week-progress')));
    await settle(tester);
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('week-retry')), matching: find.text('Stop')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('week-back')));
    await settle(tester);
    expect(tester.widget<TldrSummingCard>(progress).words, 'Summarizing with ${LocalAi.providerName}');

    // Let the remaining daily summaries finish.
    LocalAi.debugCalls = (method, args) async => method == 'status' ? 'available' : null;
    while (hold.any((c) => !c.isCompleted)) {
      for (final c in hold.where((c) => !c.isCompleted).toList()) {
        c.complete(null);
      }
      await _advanceSummary(tester);
    }
    await settle(tester);
    expect(progress, findsNothing);
    expect(find.descendant(of: button, matching: find.text('Weekly catch-up')), findsOneWidget);
    expect(tester.getRect(button).right, closeTo(rect.right, .01));
    expect(tester.takeException(), isNull);
  });

  for (final direction in TextDirection.values) {
    testWidgets('progress follows the reading direction in the header below the status bar ($direction)', (tester) async {
      final hold = <Completer<String?>>[];
      LocalAi.debugCalls = (method, args) async {
        if (method == 'status') return 'available';
        if (method == 'summarize') {
          final c = Completer<String?>();
          hold.add(c);
          return c.future;
        }
        return null;
      };
      await open(tester, choices: {tldrChoice: 'on'}, direction: direction);
      const status = 32.0;
      tester.view.padding = FakeViewPadding(top: status * tester.view.devicePixelRatio);
      await tester.pump();
      final barFinder = find.byKey(const ValueKey('tldr-ai-thinking'));
      expect(barFinder, findsOneWidget);
      final pane = tester.getRect(_dashboard);
      final bar = tester.getRect(barFinder);
      final words = tester.getRect(find.textContaining(RegExp(r'^Summarizing with ')));
      expect(bar.top, greaterThanOrEqualTo(pane.top + status), reason: 'the card clear of the wifi and battery, the page\'s ground behind them');
      expect(words.top, greaterThanOrEqualTo(pane.top + status), reason: 'its words clear of the wifi and battery');
      final icon = tester.getRect(find.descendant(of: barFinder, matching: find.byType(AppIcon)));
      final count = tester.getRect(find.descendant(of: barFinder, matching: find.textContaining(RegExp(r'^1 of \d+$'))));
      if (direction == TextDirection.rtl) {
        expect(icon.left, greaterThan(words.right));
        expect(count.right, lessThan(words.left));
        expect(bar.left - pane.left, inInclusiveRange(15.99, 32.01));
      } else {
        expect(icon.right, lessThan(words.left));
        expect(count.left, greaterThan(words.right));
        expect(pane.right - bar.right, inInclusiveRange(15.99, 32.01));
      }
      final title = tester.getRect(find.text('TL;DR'));
      expect(title.top, inInclusiveRange(pane.top + status, pane.top + status + 32));
      expect(tester.getRect(find.byKey(const ValueKey('tldr-scroll'))).top, pane.top + status);

      LocalAi.debugCalls = (method, args) async => method == 'status' ? 'available' : null;
      while (hold.any((c) => !c.isCompleted)) {
        for (final c in hold.where((c) => !c.isCompleted).toList()) {
          c.complete(null);
        }
        await _advanceSummary(tester);
      }
      await settle(tester);
      expect(barFinder, findsNothing);
      expect(tester.getRect(find.byKey(const ValueKey('tldr-scroll'))).top, greaterThanOrEqualTo(pane.top + status));
      expect(tester.getRect(find.text('TL;DR')).top, greaterThan(pane.top + status));
      expect(tester.takeException(), isNull);
    });
  }

  // The model's
  // Download and its progress are in Settings › Messages; TL;DR's top says nothing of them.
  testWidgets('where the device can run Qwen and hasn\'t it, or while it comes, nothing is shown at the top', (tester) async {
    if (!Qwen.deviceRunsIt) return;
    Qwen.instance.debugReset(state: QwenState.absent);
    addTearDown(Qwen.instance.debugReset);
    await open(tester, choices: {tldrChoice: 'on'});
    expect(find.byKey(const ValueKey('tldr-ai-thinking')), findsNothing);
    expect(find.textContaining('on-device model'), findsNothing);
    expect(find.text('Download'), findsNothing);

    Qwen.instance.debugReset(state: QwenState.downloading, got: 412 * 1000 * 1000);
    Qwen.instance.notifyListeners();
    await tester.pump();
    expect(find.byKey(const ValueKey('tldr-ai-thinking')), findsNothing);
    expect(find.textContaining('Downloading'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the summarizing card shows only while a sentence is being made: not while idle, making replies, or after one failed', (tester) async {
    final hold = <Completer<String?>>[];
    final replies = <Completer<List<String>?>>[];
    var summing = 0;
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method == 'summarize') {
        summing++;
        final c = Completer<String?>();
        hold.add(c);
        return c.future;
      }
      if (method == 'replies') {
        final c = Completer<List<String>?>();
        replies.add(c);
        return c.future;
      }
      return null;
    };
    await open(tester, choices: {tldrChoice: 'on'});
    await tester.pump();
    final card = find.byKey(const ValueKey('tldr-ai-thinking'));
    expect(card, findsOneWidget, reason: 'a sentence is being made');
    expect(replies, isEmpty, reason: 'every sentence before any replies, so the card holds while they are made');
    // The sentences answered, the first failing outright: the card stays while any is left, and goes with the last.
    var first = true;
    while (hold.any((c) => !c.isCompleted)) {
      expect(card, findsOneWidget);
      for (final c in hold.where((c) => !c.isCompleted).toList()) {
        if (first) {
          c.completeError(StateError('the model fell over'));
          first = false;
        } else {
          c.complete('A sentence.');
        }
      }
      await _advanceSummary(tester);
    }
    expect(summing, greaterThan(1));
    await tester.pump();
    expect(replies, isNotEmpty, reason: 'replies are being made now');
    expect(card, findsNothing, reason: 'making replies is not summing up');
    expect(find.text('Weekly catch-up'), findsOneWidget);
    // The simulated rests can cross a minute tick and start a card transition.
    // It must settle promptly with the reply request still pending.
    await tester.pumpAndSettle(const Duration(milliseconds: 50), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 1));
    expect(tester.hasRunningAnimations, isFalse, reason: 'nothing left moving');
    for (final c in replies) {
      if (!c.isCompleted) c.complete(null);
    }
    await settle(tester);
    expect(card, findsNothing, reason: 'idle');
    expect(tester.takeException(), isNull);
  });

  testWidgets('with nothing to sum up, the card never shows, though replies are made', (tester) async {
    var replied = 0;
    final shown = <bool>[];
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method == 'replies') replied++;
      return null;
    };
    phone.messages.clear();
    for (final c in phone.conversations) {
      phone.messages[c['id'] as int] = [_text(900 + (c['id'] as int), '+15551230001', 'hi', const Duration(minutes: 3), read: false)];
    }
    Inbox.instance = Inbox.of([]);
    await open(tester, choices: {tldrChoice: 'on'});
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      shown.add(find.byKey(const ValueKey('tldr-ai-thinking')).evaluate().isNotEmpty);
    }
    expect(shown, everyElement(isFalse));
    expect(replied, greaterThan(0), reason: 'the model was at work, on replies');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a picture of the summarizing card, and still where the system asks for less motion', (tester) async {
    final sheet = await loadSheet(tester);
    Widget card(bool still) => Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still),
            child: ColoredBox(
              color: context.tokens.color('glacier-bg'),
              child: const Padding(
                padding: EdgeInsets.all(24),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: TldrSummingCard(key: ValueKey('summing-card'), words: 'Summarizing on this device', count: '3 of 8', share: 0.25),
                ),
              ),
            ),
          ),
        );
    await pumpScreen(tester, sheet, card(true), AppState(), size: const Size(520, 140));
    expect(tester.hasRunningAnimations, isFalse, reason: 'still where the system asks for less motion');
    await pumpScreen(tester, sheet, card(false), AppState(), size: const Size(520, 140));
    expect(tester.hasRunningAnimations, isTrue, reason: 'the light sweeping, the brain pulsing');
    await tester.pump(const Duration(milliseconds: 500));
    if (autoUpdateGoldenFiles) await expectLater(find.byKey(const ValueKey('summing-card')), matchesGoldenFile('shots/tldr-summing-card-light.png'));
    await tester.pump(TldrSummingCard.sweep);
    expect(tester.hasRunningAnimations, isFalse, reason: 'the dashboard rests between summary results');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Home keeps an unread snippet when the phone has no message history yet', (tester) async {
    phone.messages.remove(1);
    final day = TldrDay(app: AppState()..set('summaries', 'off'))..start();
    try {
      await tester.pump();
      final card = day.cards.singleWhere((c) => c.key == 'text:1');
      expect(card.lines.single.text, 'Still on for 7?');
      expect(card.unread, 1);
      expect(card.events, isEmpty);
      expect(day.cards.singleWhere((c) => c.key == 'text:2').events, hasLength(4));
    } finally {
      day.dispose();
    }
  });

  testWidgets('a busy Home chat refreshes at the deadline and once after the final message', (tester) async {
    final chat = _BusyChat()..receive();
    Inbox.instance = Inbox.of([chat]);
    final start = tester.binding.clock.now();
    await pumpScreen(
      tester,
      await loadSheet(tester),
      TldrDashboard(clock: () => _now.add(tester.binding.clock.now().difference(start))),
      AppState()..set('summaries', 'off'),
      size: const Size(1280, 860),
      platform: 'desktop',
    );
    const id = 'net:telegram:ana';
    TldrCardView view() => tester.widget<TldrCardView>(find.byKey(const ValueKey(id)));
    final first = view();
    expect(first.card.unread, 1);
    final unrelated = tester.widget(_tile('circle'));
    final direct = find.byKey(const ValueKey('tldr-dms-text:1'));
    final originalDirect = tester.widget(direct);
    // Ten messages 200 ms apart, with no quiet period long enough to settle.
    for (var n = 2; n <= 11; n++) {
      chat.receive();
      await tester.pump(const Duration(milliseconds: 200));
      if (n < 11) expect(view(), same(first));
    }
    expect(view().card.unread, 11);
    expect(find.descendant(of: _card(id), matching: find.textContaining('Dispatch 11')), findsOneWidget);
    final atDeadline = view();
    chat.receive();
    await tester.pump(const Duration(milliseconds: 400));
    chat.receive();
    await tester.pump(const Duration(milliseconds: 500));
    expect(view(), same(atDeadline));
    await tester.pump(const Duration(milliseconds: 100));
    expect(view().card.unread, 13);
    expect(view().card.count, 13);
    expect(find.descendant(of: _card(id), matching: find.textContaining('Dispatch 13')), findsOneWidget);
    expect(tester.widget(_tile('circle')), same(unrelated));
    expect(tester.widget(direct), same(originalDirect));
    final settled = view();
    await tester.pump(const Duration(seconds: 2));
    expect(view(), same(settled));
    chat.receive();
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('launcher snapshots reuse dashboard visibility and keep actions opaque', (tester) async {
    final day = TldrDay(app: AppState(), cacheOnly: true)..start();
    try {
      await tester.pump();
      final data = await HomeWidgets.snapshot(day, {'brief', 'chats', 'map', 'unread'});
      final chats = (data['chats'] as List).cast<Map>();
      expect(chats.map((row) => row['name']), contains('Maya Chen'));
      expect(chats.map((row) => row['name']), isNot(contains('Band')));
      expect(data['map'], isNotEmpty);
      expect(data.containsKey('drafts'), isFalse);
      final maya = chats.firstWhere((row) => row['name'] == 'Maya Chen');
      expect(maya['tap'], matches(RegExp(r'^[0-9a-f]{64}$')));
      final justChats = await HomeWidgets.snapshot(day, {'chats'});
      expect(justChats.keys, ['chats']);
      expect((justChats['chats'] as List).firstWhere((r) => r['name'] == 'Maya Chen')['tap'], maya['tap']);
      final kinds = {'brief','unread','people','replies','mentions','drafts','space','lounge','rewind','changes','next','followups','networks','chats','map'};
      final full = await HomeWidgets.snapshot(day,kinds);
      for (final kind in kinds) {
        expect(full[kind], isA<List>(), reason: kind);
      }
    } finally {
      day.dispose();
    }
  });

  testWidgets('focusing a reply when no model can run does not republish the same dashboard', (tester) async {
    final q = Qwen.instance;
    q.debugReset(state: QwenState.absent);
    addTearDown(q.debugReset);
    LocalAi.debugCalls = (method, args) async => method == 'status' ? 'unavailable' : null;
    final day = TldrDay(app: AppState())..start();
    try {
      await tester.pump();
      final card = day.cards.firstWhere((c) => c.key == 'text:1');
      var updates = 0;
      day.addListener(() => updates++);
      day.focusReplies(card);
      await tester.pump();
      expect(day.thinking, isNull);
      expect(day.repliesOf(card), isNull);
      expect(updates, 0);
    } finally {
      day.dispose();
    }
  });

  testWidgets('a new text comes into a conversation: its card says so', (tester) async {
    await open(tester, choices: {tldrChoice: 'on'});
    expect(_order(tester).first, 'net:telegram:ana');
    phone.messages[2]!.insert(0, _text(25, '+15551230003', 'Leaving now', Duration.zero, read: false));
    final group = phone.conversations.firstWhere((c) => c['id'] == 2);
    group['unread'] = true;
    group['date'] = DateTime.now().millisecondsSinceEpoch;
    group['snippet'] = 'Leaving now';
    Sms.instance.changes.add(2);
    await tester.pump(TldrDay.settle);
    await settle(tester);
    expect(_order(tester).first, 'text:2', reason: 'missed now, and the newest');
    expect(find.byKey(const ValueKey('tldr-unread-text:2')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // GMFB-173: "The summary bot summarizes muted discord servers it should ignore ignored
  // messages". Each is read into a card and summed up until it is muted; then its card and its sentence go, and the
  // model is given none of its words. Unmuted, or its mute run out, it is back.
  testWidgets('what is muted on Discord is left out: a server, a channel, a category, a direct message, a mute for a while', (tester) async {
    final asked = <String>[];
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method == 'summarize') asked.add(args['text'] as String);
      return method == 'summarize' ? 'A sentence.' : null;
    };
    final discord = _Discord()..server = true;
    Inbox.instance = Inbox.of([discord]);
    await open(tester, choices: {tldrChoice: 'on'});
    List<String> shown() => [for (final k in _order(tester)) if (k.startsWith('net:')) k.substring('net:discord:'.length)]..sort();
    Future<void> said() async {
      discord.said();
      await tester.pump(TldrDay.settle);
      await settle(tester);
    }

    // Muted before the dashboard is opened, with unread (a mention among them or not): none of the server's.
    expect(shown(), ['ann']);
    expect(asked.where((t) => t.contains('general') || t.contains('mods')), isEmpty, reason: 'not a word of it given to the model');

    discord.server = false;
    await said();
    expect(shown(), ['ann', 'general', 'mods']);
    expect(find.byKey(const ValueKey('tldr-summary-net:discord:general')), findsOneWidget);

    // Muted after its sentence was made: the card goes, and the sentence with it.
    discord.general = true;
    await said();
    expect(shown(), ['ann', 'mods']);
    expect(find.byKey(const ValueKey('tldr-summary-net:discord:general')), findsNothing);

    // The category muted: the channel as it is listed says so.
    discord.category = true;
    await said();
    expect(shown(), ['ann']);
    discord.dm = true;
    await said();
    expect(shown(), isEmpty);

    // A mute for a while that has run out is none.
    discord
      ..general = discord.category = discord.dm = false
      ..server = true
      ..serverUntil = DateTime.now().add(const Duration(hours: 1));
    await said();
    expect(shown(), ['ann']);
    discord.serverUntil = DateTime.now().subtract(const Duration(seconds: 1));
    await said();
    expect(shown(), ['ann', 'general', 'mods']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a conversation muted while the dashboard is shown: its card goes, and comes back unmuted', (tester) async {
    await open(tester, choices: {tldrChoice: 'on'});
    expect(_card('text:1'), findsOneWidget);
    for (final on in [true, false]) {
      await Sms.instance.threadFlag('muted', 1, on);
      Sms.instance.changes.add(1);
      await tester.pump(TldrDay.settle);
      await settle(tester);
      expect(_card('text:1'), on ? findsNothing : findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('what blocked people wrote is left out: a friend\'s conversation, a space, a circle, a network\'s group', (tester) async {
    final buddies = Buddies(ListedFriends());
    Buddies.instance = buddies;
    addTearDown(() => Buddies.instance = null);
    await _seedSpaces();
    phone.conversations.add(_conversation(6, [ListPhone.person('@kit', 'Kit')], 'Let me back in', const Duration(minutes: 6), unread: true));
    phone.messages[6] = [_text(61, '@kit', 'Let me back in', const Duration(minutes: 6), read: false)];
    final discord = _Discord()..listStore = AppState();
    Inbox.instance = Inbox.of([discord]);
    await open(tester, choices: {tldrChoice: 'on'});
    final hang = 'space:${Voice.instance.own.single.seed}', circle = 'circle:${_circle.seed}';
    expect(_order(tester), containsAll(['text:6', hang, circle, 'net:discord:general']));
    Iterable<String> who(String key) => tester.widgetList<TldrCardView>(find.byType(TldrCardView, skipOffstage: false)).firstWhere((v) => v.card.key == key).card.writers;
    expect(who(hang), ['Sam Rivera']);

    // Kit, Maya (all of #general's) and Sam blocked; on Discord, Cy.
    buddies.all = [
      const Buddy(username: 'Kit', id: 'k', key: '', state: 'blocked'),
      const Buddy(username: 'maya', id: 'a', key: '', state: 'blocked'),
      const Buddy(username: 'sam', id: 'b', key: '', state: 'blocked'),
    ];
    buddies.notifyListeners();
    discord.keepBlocked('cy', name: 'Cy');
    discord.said();
    await tester.pump(TldrDay.settle);
    await settle(tester);
    expect(_card('text:6'), findsNothing);
    expect(_card(circle), findsNothing, reason: 'nobody else wrote in it');
    expect(who(hang), isEmpty, reason: 'only the person\'s own words are left');
    expect(who('net:discord:general'), ['Bo']);
    final general = tester.widgetList<TldrCardView>(find.byType(TldrCardView, skipOffstage: false)).firstWhere((v) => v.card.key == 'net:discord:general').card;
    expect((general.count, general.unread), (1, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('nothing in the day: it says so', (tester) async {
    ListPhone(const []).install();
    Inbox.instance = Inbox.of(const []);
    await open(tester, choices: {tldrChoice: 'on'});
    expect(find.text('Nothing in the last 24 hours'), findsOneWidget);
    expect(find.byType(TldrCardView), findsNothing);
    expect(find.text('0 missed of 0', findRichText: true), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  for (final direction in TextDirection.values) {
    testWidgets('a card reads from its face ($direction)', (tester) async {
      await open(tester, choices: {tldrChoice: 'on'}, direction: direction);
      final card = tester.getRect(_card('text:1'));
      final face = tester.getRect(find.descendant(of: _card('text:1'), matching: find.byType(Avatar)));
      final name = tester.getRect(find.descendant(of: _card('text:1'), matching: find.text('Maya Chen')));
      final edge = tester.element(_card('text:1')).tokens.space(3);
      if (direction == TextDirection.rtl) {
        expect(face.right, closeTo(card.right - edge, 1), reason: 'at its start, which is its right');
        expect(name.right, lessThan(face.left));
      } else {
        expect(face.left, closeTo(card.left + edge, 1));
        expect(name.left, greaterThan(face.right));
      }
      expect(tester.takeException(), isNull);
    });
  }

  test('the missed first, those that mention the person first among them, the newest first within each', () {
    final at = DateTime(2026, 12, 8, 12);
    TldrCard card(String key, {int unread = 0, bool mentioned = false, int minutes = 0}) => TldrCard(
          key: key,
          kind: TldrKind.dm,
          title: key,
          lines: const [],
          count: 1,
          last: at.subtract(Duration(minutes: minutes)),
          opens: key,
          unread: unread,
          mentioned: mentioned,
        );
    final ordered = TldrCard.order([
      card('read new', minutes: 1),
      card('missed old', unread: 1, minutes: 50),
      card('missed new', unread: 2, minutes: 5),
      card('mentioned old', unread: 1, mentioned: true, minutes: 90),
      card('read old', minutes: 60),
    ]);
    expect([for (final c in ordered) c.key], ['mentioned old', 'missed new', 'missed old', 'read new', 'read old']);
  });

  test('a card\'s writers and the lines its model reads', () {
    final at = DateTime(2026, 12, 8, 12);
    final c = TldrCard(
      key: 'k',
      kind: TldrKind.chat,
      title: 'Weekend trip',
      lines: [
        (who: 'Sam', text: 'Who is driving?', at: at, mine: false),
        (who: 'Tú', text: 'I can', at: at, mine: true),
        (who: 'Jo', text: 'Saturday works', at: at, mine: false),
        (who: 'Sam', text: 'Booked', at: at, mine: false),
      ],
      count: 4,
      last: at,
      opens: 'k',
    );
    expect(c.writers, ['Sam', 'Jo'], reason: 'the newest first, each once, not the person');
    expect(c.transcript(), 'Sam: Who is driving?\nYou: I can\nJo: Saturday works\nSam: Booked');
    expect(c.transcript(most: 2), 'Jo: Saturday works\nSam: Booked');
    final long = TldrCard(
      key: 'l',
      kind: TldrKind.chat,
      title: 'Long',
      lines: [for (var i = 1; i <= 30; i++) (who: 'Sam', text: 'm$i', at: at, mine: false)],
      count: 30,
      last: at,
      opens: 'l',
    );
    final read = long.transcript().split('\n');
    expect(read, hasLength(Summaries.most));
    expect(Summaries.most, 20);
    expect(read.first, 'Sam: m11');
    expect(read.last, 'Sam: m30');
    expect(long.transcript(most: 50).split('\n'), hasLength(20), reason: 'never more, whoever asks');
    expect(c.missed, isFalse);
  });
}
