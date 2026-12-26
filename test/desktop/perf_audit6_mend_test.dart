import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/conversation_feed.dart';
import 'package:ghost_messaging/desktop/link/link.dart' show LinkStore, PairedPhone, PhoneLink;
import 'package:ghost_messaging/desktop/main.dart' show DesktopApp;
import 'package:ghost_messaging/desktop/remote.dart' show LinkCalls;
import 'package:ghost_messaging/desktop/store.dart' show DeskStore;
import 'package:ghost_messaging/desktop/ui/wizard.dart' show LinkStatus;
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_core/uplink_core.dart' show Turns;
import 'package:uplink_crypto/crypto.dart' show NetCrypto, NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, RoomEvent;
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/plugins/cleaner.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/ui.dart' show SectionTabs;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/friend_directory.dart';
import 'package:ghost_messaging/standalone/standalone.dart' show StandaloneCalls;
import 'package:ghost_messaging/ai/summaries.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart' show ChatRail, RailMark;
import 'package:ghost_messaging/ui/common/common.dart' show Avatar, GhostPage, PresenceDot;
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show HangoutChat;
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/spaces/space_thread.dart' show SpaceThreadView;
import 'package:ghost_messaging/ui/chat/thread_aside.dart' show ThreadList;
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart' show tldrChoice;
import 'package:ghost_messaging/ui/calls/voice_screen.dart' show NewChannelScreen, showPerson;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/space_history.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/list_harness.dart';
import '../support/relay_app.dart';
import '../support/relay_net.dart';
import '../support/space_call_harness.dart';
import '../support/test_plugins.dart' show TicketsPlugin;

/// What the sixth performance audit's own work no longer brought to the screen, or brought late (batch "mend"): each
/// test does what the finding's steps say and looks at what is drawn. Each number is printed as
/// `PERF|<finding>|<what>|<number>|<unit>`.
void _perf(String id, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$id|$what|$n|$unit');
}

/// An iPhone's own calls, as far as a test on a computer can have them (Sms.computer), kept in a folder.
class _IPhone extends StandaloneCalls implements PhoneSide {
  _IPhone(super.dir) : super(keychain: false);
}

/// How often the list of conversations, and its rows, were built while [during] ran.
Future<({int list, int rows})> _built(WidgetTester tester, Future<void> Function() during) async {
  var list = 0, rows = 0;
  debugOnRebuildDirtyWidget = (e, once) {
    if (e.widget is ConversationsScreen) list++;
    if (e.widget is ConversationRow) rows++;
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return (list: list, rows: rows);
}

/// The two frames in which what was told is drawn: one for whoever compares it in a microtask, one for the drawing.
Future<void> _drawn(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

/// Two seconds: a page's slide, the feed's wait after a run of changes, and the drawing after it.
Future<void> _twoSeconds(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// How many of the next [n] frames of a screen that draws sixty a second were asked for.
Future<int> _frames(WidgetTester tester, {int n = 60}) async {
  var asked = 0;
  for (var i = 0; i < n; i++) {
    if (tester.binding.hasScheduledFrame) asked++;
    await tester.pump(const Duration(milliseconds: 16));
  }
  return asked;
}

/// The page put away, and what it left waiting let go.
Future<void> _shut(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

// --- the phone a computer is linked with ------------------------------------------------------------------------------

class _Store implements LinkStore {
  @override
  Future<PairedPhone?> load() async => null;
  @override
  Future<void> save(PairedPhone phone) async {}
  @override
  Future<void> clear() async {}
}

/// A computer's link to its phone, which stands as the test says.
class _Link extends PhoneLink {
  _Link() : super(store: _Store(), name: 'Computer', app: '0.15.15') {
    phone = PairedPhone(id: 'd387c0690aec58b7', name: 'Phone', key: NetCrypto.randomBytes(32), mode: 'both', relay: 'wss://satellite.im/relay', since: DateTime(2026, 12, 1));
  }

  /// The phone reached by [via], or lost.
  void connectedBy(String? via) {
    shownVia = via;
    notifyListeners();
  }
}

/// What the frame is handed while the phone can't be reached (lib/desktop/ui/shell.dart), its wheel turning.
Widget _away() => LinkStatus(link: _Link());

final Finder _line = find.textContaining('Waiting for your phone');

/// Eight conversations, a minute apart.
List<Map<String, Object?>> _eight() => [for (var i = 1; i <= 8; i++) ListPhone.conversation(i, '+1555123000$i', 'See you at $i', name: 'Friend $i', minutes: i)];

/// A computer's calls over its link: the conversations from here, its choices kept here, anything else as the app has it.
class _DeskCalls extends LinkCalls {
  _DeskCalls(super.link, super.store);
  final conversations = _eight();
  final _prefs = <String, String>{'enter_sends': 'on'};

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    final a = (arguments as Map?) ?? const {};
    final Object? answer = switch (method) {
      'conversationsPage' => {'items': a['archived'] == true ? const [] : conversations, 'next': null},
      'conversation' => conversations.where((c) => c['id'] == a['thread']).firstOrNull,
      'archivedCount' => 0,
      'messages' || 'searchContacts' => const [],
      'draft' || 'markRead' || 'setDraft' || 'photo' || 'part' => null,
      'prefs' => Map<String, String>.of(_prefs),
      'setPref' => _prefs['${a['key']}'] = '${a['value']}',
      _ => await super.invokeMethod<Object>(method, arguments),
    };
    return answer as T?;
  }
}

/// A computer's phone, which says what it does for one ([caps]) once it is reached.
class _Paired implements SmsCalls, CapableCalls {
  _Paired(this.phone);
  final SmsCalls phone;
  @override
  Set<String> caps = {};
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) => phone.invokeMethod<T>(method, arguments);
}

// --- plugins ----------------------------------------------------------------------------------------------------------

/// A plugin that takes as long over each conversation as a slice of sorting may (TagStore): exactly sixty-four are sorted
/// as a lot is handed over, and one at a time between frames, however fast the machine.
class _SlowTickets extends TicketsPlugin {
  @override
  List<Classifier> get classifiers => [
        for (final classify in super.classifiers)
          (facts) {
            for (final taken = Stopwatch()..start(); taken.elapsedMilliseconds < 2;) {}
            return classify(facts);
          },
      ];
}

/// The phone behind the list: [of] conversations, a minute apart, the newest first; number [ticket] says a ticket's
/// number and is with someone unknown, which gives it to [TicketsPlugin]'s section.
ListPhone _withTicket(int ticket, {required int of}) => ListPhone([
      for (var i = 1; i <= of; i++)
        i == ticket ? ListPhone.conversation(i, '70001', 'Your ticket 4411 is ready', minutes: i) : ListPhone.conversation(i, '+1555123${'$i'.padLeft(4, '0')}', 'See you at $i', name: 'Friend $i', minutes: i),
    ])
      ..install();

/// The Tickets section's chip over the list.
final Finder _tickets = find.descendant(
  of: find.byType(SectionTabs),
  matching: find.byWidgetPredicate((w) => w is Semantics && (w.properties.label == 'Tickets' || (w.properties.label ?? '').startsWith('Tickets, '))),
);

// --- friends ----------------------------------------------------------------------------------------------------------

const _pictureA = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
const _pictureB = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

/// Friends that are kept nowhere and written to nobody.
class _NoPort extends Fake implements BuddiesPort {
  @override
  Future<void> keep(String json) async {}
}

/// The friends, as the test says they are; and how often one was asked to be one.
class _Friends extends Buddies {
  _Friends([List<Buddy> friends = const []]) : super(_NoPort()) {
    all = friends;
  }

  /// The friends are [friends] now, and whoever follows them is told.
  void are(List<Buddy> friends) {
    all = friends;
    notifyListeners();
  }

  int asks = 0;
  @override
  Future<Buddy> add(String username, {String? keyPrefix, String? pay}) async {
    asks++;
    final b = Buddy(username: username, id: '$username-id', key: 'k', state: 'asked');
    are([for (final o in all) if (o.id != b.id) o, b]);
    return b;
  }
}

/// The picture on [address]'s face, as their profile gave it; null where their letters are drawn.
String? _faceOf(WidgetTester tester, String address) {
  final face = find.byWidgetPredicate((w) => w is Avatar && w.people.any((p) => p.address == address));
  expect(face, findsOneWidget);
  final image = find.descendant(of: face, matching: find.byType(Image));
  if (image.evaluate().isEmpty) return null;
  final given = tester.widget<Image>(image).image;
  return base64Encode(((given is ResizeImage ? given.imageProvider : given) as MemoryImage).bytes);
}

// --- a space ----------------------------------------------------------------------------------------------------------

/// A space's room with nobody else in it.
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

class _NoMedia implements VoiceMedia {
  @override
  final ValueNotifier<Map<String, double>> levels = ValueNotifier(const {});
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  set muted(bool on) {}
  @override
  set deafened(bool on) {}
  @override
  Future<void> setVideo(bool on) async {}
  @override
  VoicePeer peer(String id, {required void Function(Map<String, dynamic> candidate) onCandidate}) => throw UnimplementedError();
  @override
  void setPeerVolume(String id, double volume) {}
  @override
  void setPeerMuted(String id, bool muted) {}
}

/// Twelve people who are nobody's friends, by the ids they write under.
String _writer(int i) => 'writer${'${i % 12}'.padLeft(2, '0')}'.padRight(32, 'e');

/// [n] messages a minute apart, the newest a minute ago, written in turn by the twelve; with [thread], in answer to it.
List<HangoutMessage> _said(int n, {String? thread}) {
  final end = DateTime.now().millisecondsSinceEpoch - 60000;
  return [
    for (var i = 0; i < n; i++)
      HangoutMessage(id: '${thread ?? 'm'}-${'$i'.padLeft(4, '0')}', from: _writer(i), name: 'Writer ${i % 12}', text: 'Message number $i', at: end - (n - i) * 60000, thread: thread),
  ];
}

/// A space of texts with [messages] in it, open.
Future<HangoutRoom> _space(WidgetTester tester, List<HangoutMessage> messages) async {
  final keys = NetKeys.generate(), owner = NetKeys.generate();
  final channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'general', owner: NetCrypto.hex(owner.public), kind: SpaceKind.text);
  final store = MemoryHangoutStore()
    ..keepRoster(channel.chatRoom, Roster.first(channel.owner))
    ..keepMessages(channel.chatRoom, messages);
  final room = HangoutRoom(channel: channel, route: _NoRoute(keys.id), name: 'Me', signer: KeysSigner(keys), store: store);
  addTearDown(room.close);
  await tester.runAsync(room.open);
  return room;
}

// --- requests to be friends -------------------------------------------------------------------------------------------

/// When a request without an answer is sent again after the app started, and how often it may be from then on.
const _soon = Duration(seconds: 15), _turn = Duration(minutes: 5);

/// Friends by username over a relay that keeps what it is given for someone who isn't there.
class _Keeper implements BuddiesPort, BuddiesHeld {
  final keys = NetKeys.generate(), theirs = NetKeys.generate();
  final sent = <Envelope>[];
  int get asks => sent.where((e) => e.body['buddy'] == 'ask').length;

  /// Whether the one asked is connected at this moment.
  bool there = false;
  @override
  bool hereNow(String id) => there;

  /// Kept for whoever is away, and handed to whoever is there.
  @override
  bool heldFor(String id) => !there;
  @override
  ({String relay, int since}) get holder => (relay: 'wss://relay.test/hub', since: 1000000);
  @override
  Future<({String id, String key})> me() async => (id: keys.id, key: base64Encode(keys.public));
  @override
  String? get username => 'alex';
  @override
  String get displayName => 'Alex';
  @override
  String get bio => '';
  @override
  Future<({String id, String key})?> whois(String username) async => (id: theirs.id, key: base64Encode(theirs.public));
  @override
  Future<void> keep(String json) async {}
  @override
  Future<String> kept() async => '[]';
  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async {
    sent.add(envelope);
    return true;
  }

  @override
  Stream<({String from, Envelope envelope})> get received => const Stream.empty();
  @override
  Stream<({String from, Envelope envelope})> get greetings => const Stream.empty();
}

/// An install over real relays in memory (test/support/relay_app.dart) that says what the relay did with what it was
/// given, and who is there, as the app's own port does.
class _HeldApp extends RelayApp implements BuddiesHeld {
  _HeldApp(super.net, super.name, super.relay, {super.keys, super.device});
  final _held = <String>{};

  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async {
    final d = await board!.send(byId(id) ?? Peer(id: id), envelope, sealed: sealed, only: const {'hub'});
    d.handed == Handed.held ? _held.add(id) : _held.remove(id);
    if (envelope.body['buddy'] == 'ask') asks++;
    return d.sent;
  }

  /// How often it asked somebody to be friends.
  int asks = 0;

  @override
  bool heldFor(String id) => _held.contains(id);
  @override
  ({String relay, int since}) get holder => (relay: hub.url, since: hub.relayStartedAt);
  @override
  bool hereNow(String id) => hub.here.value.contains(id);
}

/// [app]'s connection to its relay ended, and the relay has heard of it.
Future<void> _leaves(RelayApp app) async {
  await app.hub.stop();
  await until(() => !(app.pair?.isOpen ?? false), '${app.name} never left');
  await Future<void>.delayed(const Duration(milliseconds: 30));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SmsCalls calls;
  setUp(() {
    calls = Sms.calls;
    final now = DateTime.now();
    ConversationFeed.clock = () => now;
    for (final name in ['ghost/voicefx', 'ghost/sound']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (call) async => null);
    }
    Inbox.instance = Inbox.of(const []);
  });
  tearDown(() {
    ConversationFeed.clock = DateTime.now;
    Sms.calls = calls;
    Sms.standalone = false;
    Sms.textsOff = false;
    Buddies.instance = null;
    Inbox.instance = null;
    Voice.instance.session = null;
  });

  group('mend1, mend2, mend3: what is under the search while a linked phone is away', () {
    /// The app's window at a computer's size over eight conversations, its frame handed what [status] says.
    Future<void> window(WidgetTester tester, ValueNotifier<Widget?> status) async {
      ListPhone(_eight()).install();
      addTearDown(status.dispose);
      await pumpScreen(tester, await loadSheet(tester), ValueListenableBuilder<Widget?>(valueListenable: status, builder: (_, line, _) => AppShell(status: line)),
          AppState()..setFlag(tldrChoice, false),
          size: const Size(1400, 900), platform: 'desktop');
      await _twoSeconds(tester);
    }

    testWidgets('goes as the phone is back with nothing new, and the window rests again', (tester) async {
      final status = ValueNotifier<Widget?>(_away());
      await window(tester, status);
      expect(_line, findsOneWidget);
      // The phone is reached: the frame is told, and the app says that anything may have changed (lib/desktop/remote.dart).
      // Nothing has.
      final built = await _built(tester, () async {
        status.value = null;
        await tester.pump();
        Sms.instance.changes.add(-1);
        await _twoSeconds(tester);
      });
      final left = _line.evaluate().length, frames = await _frames(tester);
      _perf('mend1', 'lines still saying that a phone is awaited, two seconds after it is back with nothing new', left, 'lines');
      _perf('mend1', 'frames asked for by the resting window in the second after that', frames, 'frames');
      _perf('mend1', 'times the list of conversations was built for the phone being back', built.list, 'widget builds');
      expect(left, 0);
      expect(frames, lessThan(10));
      expect(built.list, 0);
      await _shut(tester);
    });

    testWidgets('comes and goes by itself, in Messages and in the archive, neither list being drawn for it', (tester) async {
      final status = ValueNotifier<Widget?>(null);
      await window(tester, status);
      expect(_line, findsNothing);
      var built = await _built(tester, () async {
        status.value = _away();
        await _drawn(tester);
      });
      _perf('mend3', 'lines saying that the phone is awaited, once the frame is told and nothing else is', _line.evaluate().length, 'lines');
      _perf('mend3', 'times the list of conversations was built for that', built.list, 'widget builds');
      expect(_line, findsOneWidget);
      expect(built.list, 0);
      // A conversation pressed, which draws the list: it is there in any case.
      await tester.tap(find.text('Friend 3'));
      await _twoSeconds(tester);
      expect(_line, findsOneWidget);
      built = await _built(tester, () async {
        status.value = null;
        await _drawn(tester);
        Sms.instance.changes.add(-1);
        await _twoSeconds(tester);
      });
      _perf('mend3', 'lines left two seconds after the phone is back, a conversation having been opened meanwhile', _line.evaluate().length, 'lines');
      expect(_line, findsNothing);
      expect(built.list, 0);

      // The archive, a page of its own over the list.
      AppShellState.live!.go('archive');
      await _twoSeconds(tester);
      final line = find.descendant(of: find.byWidgetPredicate((w) => w is ConversationsScreen && w.archived), matching: _line);
      expect(find.text('Nothing archived'), findsOneWidget);
      expect(line, findsNothing);
      built = await _built(tester, () async {
        status.value = _away();
        await _drawn(tester);
      });
      _perf('mend2', 'lines in the archive saying that the phone is awaited, once the frame is told', line.evaluate().length, 'lines');
      _perf('mend2', 'times a list was built for that, the archive\'s or the one under it', built.list, 'widget builds');
      expect(built.list, 0);
      expect(line, findsOneWidget);
      status.value = null;
      await _drawn(tester);
      expect(_line, findsNothing);
      await _shut(tester);
    });

    testWidgets('goes in the computer\'s own window as its phone is reached', (tester) async {
      final dir = Directory.systemTemp.createTempSync('perf-mend-desk');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = DeskStore(dir, keychain: false), link = _Link();
      final desk = _DeskCalls(link, store);
      Sms.calls = desk;
      final sheet = await loadSheet(tester);
      tester.view.physicalSize = const Size(1100, 740) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(DesktopApp(sheet: sheet, state: AppState()..setFlag(tldrChoice, false), link: link, calls: desk, store: store));
      for (var i = 0; i < 40 && find.byType(ConversationsScreen).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(_line, findsOneWidget, reason: 'away as the window opens: said in the first frame that has the list in it');
      await _twoSeconds(tester);
      expect(_line, findsOneWidget);
      expect(find.text('Friend 3'), findsOneWidget);
      link.connectedBy('local');
      await tester.pump();
      Sms.instance.changes.add(-1);
      await _twoSeconds(tester);
      _perf('mend1', 'the same in the computer\'s own window, two seconds after its phone is reached', _line.evaluate().length, 'lines');
      expect(_line, findsNothing);

      final built = await _built(tester, () async {
        // Lost for less than a second, as most of the time: the list stays where it is.
        link.connectedBy(null);
        for (var i = 1; i <= 9; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          expect(_line, findsNothing, reason: '${i * 100} ms after it was lost');
        }
        link.connectedBy('relay');
        await _twoSeconds(tester);
        expect(_line, findsNothing);
        // For longer: said after that second, and gone in the first frame with the phone back.
        link.connectedBy(null);
        await tester.pump(const Duration(milliseconds: 900));
        expect(_line, findsNothing);
        await tester.pump(const Duration(milliseconds: 100));
        expect(_line, findsOneWidget);
        link.connectedBy('local');
        await tester.pump();
        expect(_line, findsNothing);
        // Turned away by a phone that has the pairing no longer: said at once.
        link.refused = true;
        link.connectedBy(null);
        await tester.pump();
        expect(find.text('Your phone no longer has this pairing'), findsOneWidget);
      });
      _perf('mend1', 'times the list was built for a phone lost three times and found twice', built.list, 'widget builds');
      expect(built.list, 0);
      await _shut(tester);
    });

    testWidgets('and Clean up is there once the phone has said that it deletes', (tester) async {
      final shipped = PluginRegistry.instance;
      addTearDown(() => PluginRegistry.instance = shipped);
      PluginRegistry.instance = PluginRegistry([TicketsPlugin(), const CleanerPlugin()]);
      _withTicket(2, of: 3);
      final paired = _Paired(calls);
      Sms.calls = paired;
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), classicListState());
      final cleaner = find.byKey(const ValueKey('quick-Clean up'));
      expect(cleaner, findsNothing);
      paired.caps = {'deleteThreads'};
      Sms.instance.changes.add(-1);
      await _twoSeconds(tester);
      _perf('mend2', 'rows offering Clean up, once a paired phone has said that it deletes for the computer', cleaner.evaluate().length, 'rows');
      expect(cleaner, findsOneWidget);
      await _shut(tester);
    });

    testWidgets('an empty list stops saying that texts are off once they are on', (tester) async {
      ListPhone(const []).install();
      Sms.textsOff = true;
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), classicListState());
      expect(find.text('Turn on texts'), findsOneWidget);
      // Settings › Texts, and the next word of the phone's.
      Sms.textsOff = false;
      Sms.instance.changes.add(-1);
      await _twoSeconds(tester);
      _perf('mend3', 'buttons still offering to turn on texts that are on', find.text('Turn on texts').evaluate().length, 'buttons');
      expect(find.text('Turn on texts'), findsNothing);
      expect(find.text('No conversations yet'), findsOneWidget);
      await _shut(tester);
    });
  });

  group('mend4, mend5, mend6, mend7, mend8: a friend\'s picture on their face', () {
    final keys = NetKeys.generate();
    Buddy maya(String picture, {String status = ''}) => Buddy(username: 'maya', id: keys.id, key: base64Encode(keys.public), name: 'Maya', picture: picture, status: status);
    final photo = '${FriendDirectory.photoPrefix}${keys.id}';
    final person = Person(address: '@maya', name: 'Maya', photo: photo);

    testWidgets('another, and none, on their row of Messages where the app keeps its own friends, as on an iPhone', (tester) async {
      ListPhone(const []).install();
      final dir = Directory.systemTemp.createTempSync('perf-mend');
      late final _IPhone own;
      await tester.runAsync(() => (own = _IPhone(dir)).load());
      Sms.calls = own;
      Sms.standalone = true;
      final state = classicListState();
      // As lib/main.dart has it on an iPhone.
      var reloads = 0;
      final heard = Sms.instance.prefsChanged.stream.listen((_) {
        reloads++;
        state.reload();
      });
      addTearDown(() async {
        await heard.cancel();
        own.close();
        dir.deleteSync(recursive: true);
      });
      final seat = AppCore();
      Buddies.instance.sitIn(seat);
      Future<void> says(String picture) async {
        await tester.runAsync(() async {
          await seat.running.personSaid(from: keys.id, kind: 'buddy', body: jsonEncode({'s': 'me', 'p': picture}), sealed: true);
          await pumpEventQueue();
        });
        await _drawn(tester);
      }

      await tester.runAsync(() => Buddies.instance.join(jsonEncode([maya(_pictureA).toJson()])));
      await _drawn(tester);
      await tester.runAsync(() => own.invokeMethod<Object>('netTextIn', {'address': '@maya', 'body': 'See you at eight', 'at': DateTime.now().millisecondsSinceEpoch - 60000, 'fresh': false}));
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), state);
      expect(find.text('See you at eight'), findsOneWidget);
      expect(_faceOf(tester, '@maya'), _pictureA);
      reloads = 0;
      late String? another, none;
      final built = await _built(tester, () async {
        await says(_pictureB);
        another = _faceOf(tester, '@maya');
        await says('');
        none = _faceOf(tester, '@maya');
      });
      _perf('mend4', 'old pictures on a friend\'s row of Messages after they sent another, where the app keeps its own friends', another == _pictureB ? 0 : 1, 'faces');
      _perf('mend7', 'pictures still on a friend\'s row of Messages after they took theirs away', none == null ? 0 : 1, 'faces');
      _perf('mend8', 'times every screen was drawn again for those two', reloads, 'times');
      _perf('mend8', 'times the list or a row of it was built for those two', built.list + built.rows, 'widget builds');
      expect(another, _pictureB);
      expect(none, isNull);
      expect((reloads, built.list, built.rows), (0, 0, 0));
      await _shut(tester);
    });

    testWidgets('and the green dot goes from the face of someone who ended the friendship, with no word of who is here', (tester) async {
      // The app's own route to a relay, which nobody wants yet, so it dials nobody: the test says who is here.
      final me = NetKeys.generate();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'),
          (call) async => call.method == 'netIdentity' ? {'id': me.id, 'key': base64Encode(me.public)} : null);
      await tester.runAsync(() => Net.instance.start(AppState()..set('net_hub', 'ws://127.0.0.1:9')));
      addTearDown(() => tester.runAsync(Net.instance.shutdown));
      Net.instance.hub!.here.value = {keys.id};
      ListPhone([
        {...ListPhone.conversation(1, '@maya', 'See you at eight'), 'people': [{'address': '@maya', 'name': 'Maya', 'photo': photo}]},
      ]).install();
      final friends = _Friends([maya(_pictureA), const Buddy(username: 'jo', id: 'jo-id', key: 'k', name: 'Jo')]);
      Buddies.instance = friends;
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), classicListState());
      expect(find.byType(PresenceDot), findsOneWidget);
      expect(_faceOf(tester, '@maya'), _pictureA);
      final built = await _built(tester, () async {
        friends.are([friends.all.last]);
        await _drawn(tester);
      });
      expect(find.byType(PresenceDot), findsNothing);
      expect(_faceOf(tester, '@maya'), isNull);
      expect(built, (list: 0, rows: 0), reason: 'the face alone');
      await _shut(tester);
    });

    testWidgets('another, once the list has been read again with nothing new, as on a computer and the web', (tester) async {
      final phone = ListPhone([
        {...ListPhone.conversation(1, '@maya', 'See you at eight'), 'people': [{'address': '@maya', 'name': 'Maya', 'photo': photo}]},
        ListPhone.conversation(2, '+15551230002', 'See you at nine', name: 'Sam', minutes: 2),
      ])
        ..install();
      final friends = _Friends([maya(_pictureA)]);
      Buddies.instance = friends;
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), classicListState());
      expect(_faceOf(tester, '@maya'), _pictureA);
      friends.are([maya(_pictureB)]);
      final lots = phone.lots.length;
      Sms.instance.changes.add(-1);
      await _twoSeconds(tester);
      expect(phone.lots.length, greaterThan(lots), reason: 'read again');
      final shown = _faceOf(tester, '@maya');
      _perf('mend5', 'old pictures on a friend\'s row after the list was read again with nothing new in it', shown == _pictureB ? 0 : 1, 'faces');
      expect(shown, _pictureB);
      await _shut(tester);
    });

    testWidgets('that face alone, of thirty, and none of them for another word of someone', (tester) async {
      Buddy pal(int i, {String status = ''}) => Buddy(username: 'pal$i', id: 'pal-$i', key: 'k', name: 'Pal $i', picture: _pictureA, status: status);
      final friends = _Friends([for (var i = 0; i < 29; i++) pal(i), maya(_pictureA)]);
      Buddies.instance = friends;
      await pumpScreen(tester, await loadSheet(tester), Wrap(children: [
        for (var i = 0; i < 29; i++) Avatar(people: [Person(address: '@pal$i', name: 'Pal $i', photo: '${FriendDirectory.photoPrefix}pal-$i')], size: 24),
        Avatar(people: [person], size: 24),
      ]), AppState());
      List<Image> faces() => tester.widgetList<Image>(find.byType(Image)).toList();
      int again(List<Image> before) => [for (final (i, f) in faces().indexed) if (!identical(f, before[i])) f].length;
      final before = faces();
      expect(before, hasLength(30));
      // One of them is out now: nothing that a face shows.
      friends.are([for (final b in friends.all) b.id == 'pal-3' ? pal(3, status: 'Out') : b]);
      await _drawn(tester);
      final idle = again(before);
      _perf('mend8', 'faces drawn again, of thirty, for a friend\'s word that no face shows', idle, 'faces');
      expect(idle, 0);
      friends.are([for (final b in friends.all) b.id == keys.id ? maya(_pictureB) : b]);
      await _drawn(tester);
      final shown = _faceOf(tester, '@maya'), moved = again(before);
      _perf('mend6', 'old pictures on a friend\'s face, the friends alone having told of another', shown == _pictureB ? 0 : 1, 'faces');
      _perf('mend6', 'faces drawn again for it, of thirty', moved, 'faces');
      expect(shown, _pictureB);
      expect(moved, 1);
      await _shut(tester);
    });
  });

  group('mend9: someone blocked, or no longer,', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('perf-mend-space');
      SpaceHistory.instance.dirForTest = dir;
    });
    tearDown(() {
      SpaceHistory.instance.dirForTest = null;
      dir.deleteSync(recursive: true);
    });

    const spam = Buddy(username: 'spam', id: 'spam-id', key: 'k', name: 'Spam', state: 'blocked');
    final third = Buddy(username: 'third', id: _writer(3), key: 'k', name: 'Writer 3', state: 'blocked');

    testWidgets('is out of an open space\'s map, and in it again', (tester) async {
      final friends = _Friends([spam]);
      Buddies.instance = friends;
      final h = await SpaceHarness.load(tester);
      final room = await _space(tester, _said(60));
      await h.shoot(tester, GhostPage(title: '# general', body: HangoutChat(room: room)), 'perf-mend', size: SpaceHarness.computer);
      List<RailMark> marks() => tester.widget<ChatRail>(find.byType(ChatRail)).marks;
      int quoted() => marks().where((m) => m.who == _writer(3) && m.summarize).length;
      expect(marks(), hasLength(60));
      expect(quoted(), 5);
      HangoutChat.rowPasses = 0;
      friends.are([spam, third]);
      await _drawn(tester);
      final after = quoted();
      _perf('mend9', 'messages of someone just blocked that an open space\'s map goes on quoting and summing up, of their five', after, 'messages');
      _perf('mend9', 'times the chat went through its rows for the block', HangoutChat.rowPasses, 'passes');
      expect(HangoutChat.rowPasses, 0);
      expect(after, 0);
      friends.are([spam]);
      await _drawn(tester);
      expect(quoted(), 5);
      // Another word of the friends': nothing of the map's, which is not made again, nor the chat's rows gone through.
      final had = marks();
      HangoutChat.rowPasses = 0;
      friends.are([spam, const Buddy(username: 'sam', id: 'sam-id', key: 'k')]);
      await _drawn(tester);
      _perf('mend9', 'times the chat went through its rows for a friend\'s word that is no block', HangoutChat.rowPasses, 'passes');
      expect(identical(marks(), had), isTrue);
      expect(HangoutChat.rowPasses, 0);
      await _shut(tester);
    });

    testWidgets('is out of an open thread\'s map', (tester) async {
      final friends = _Friends([spam]);
      Buddies.instance = friends;
      final h = await SpaceHarness.load(tester);
      final root = _said(1).single;
      final room = await _space(tester, [root, ..._said(24, thread: root.id)]);
      await h.shoot(tester, GhostPage(title: 'Thread', body: SpaceThreadView(room: room, root: root)), 'perf-mend', size: SpaceHarness.computer);
      int quoted() => tester.widget<ThreadList>(find.byType(ThreadList)).marks.where((m) => m.who == _writer(3) && m.summarize).length;
      expect(quoted(), 2);
      friends.are([spam, third]);
      await _drawn(tester);
      final after = quoted();
      _perf('mend9', 'the same in an open thread of the space\'s, of their two', after, 'messages');
      expect(after, 0);
      friends.are([spam]);
      await _drawn(tester);
      expect(quoted(), 2);
      await _shut(tester);
    });

    testWidgets('has no summary of their words on their row, and has it again', (tester) async {
      final friends = _Friends([spam]);
      Buddies.instance = friends;
      final phone = ListPhone([
        ListPhone.conversation(1, '@maya', 'Dinner is at eight now', name: 'Maya', unread: true),
        ListPhone.conversation(2, '+15551230002', 'See you at nine', name: 'Sam', minutes: 2),
      ])
        ..install();
      final state = classicListState()..set('summary_1', '${phone.conversations.first['date']}\tShe moved dinner to eight');
      await Summaries.instance.start(state);
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), state);
      final summary = find.textContaining('She moved dinner to eight', findRichText: true);
      expect(summary, findsOneWidget);
      const maya = Buddy(username: 'maya', id: 'maya-id', key: 'k', name: 'Maya', state: 'blocked');
      friends.are([spam, maya]);
      await _drawn(tester);
      final after = summary.evaluate().length;
      _perf('mend9', 'summaries of someone just blocked still on their row of Messages', after, 'lines');
      expect(after, 0);
      friends.are([spam]);
      await _drawn(tester);
      expect(summary, findsOneWidget);
      // Another word of the friends' draws nothing of the list.
      final built = await _built(tester, () async {
        friends.are([spam, maya.copyWith(state: 'yes')]);
        await _drawn(tester);
      });
      _perf('mend9', 'times the list was built for a friend\'s word that is no block', built.list, 'widget builds');
      expect(built.list, 0);
      await _shut(tester);
    });
  });

  group('mend10: a friend asked, or made, while a page says who they are', () {
    testWidgets('asked from a call: said so, and not asked again by the next press', (tester) async {
      ListPhone(const []).install();
      final friends = _Friends();
      Buddies.instance = friends;
      final state = AppState();
      final session = VoiceSession(channel: VoiceChannel.make('Friday hang'), route: _NoRoute('me'), media: _NoMedia(), name: 'Me')..members['c'] = const VoiceMember('c', name: 'Riley', username: 'riley');
      Voice.instance.session = session;
      Voice.instance.testApp = state;
      late BuildContext page;
      await pumpScreen(tester, await loadSheet(tester), Builder(builder: (context) {
        page = context;
        return const SizedBox.expand();
      }), state);
      showPerson(page, session, 'c', 'Riley');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final add = tester.getCenter(find.text('Add @riley as a friend'));
      await tester.tapAt(add);
      await _drawn(tester);
      final said = find.text('Friend request sent').evaluate().length;
      await tester.tapAt(add);
      await _drawn(tester);
      _perf('mend10', 'requests sent to someone in a call by two presses of the row that adds them', friends.asks, 'requests');
      _perf('mend10', 'rows saying that the request is sent, after the first', said, 'rows');
      expect(friends.asks, 1);
      expect(said, 1);
      Navigator.of(page, rootNavigator: true).pop();
      await _shut(tester);
    });

    testWidgets('made while a new space is being made: among those to share it with, what is typed left as it is', (tester) async {
      ListPhone(const []).install();
      final friends = _Friends();
      Buddies.instance = friends;
      await pumpScreen(tester, await loadSheet(tester), const NewChannelScreen(), AppState(), size: const Size(412, 1800));
      await tester.enterText(find.byType(EditableText), 'Friday hang');
      await tester.pump();
      friends.are(const [Buddy(username: 'maya', id: 'maya-id', key: 'k', name: 'Maya')]);
      await _drawn(tester);
      final offered = find.text('Maya').evaluate().length;
      _perf('mend10', 'friends made while New space is open that it offers to share with, of one', offered, 'friends');
      expect(offered, 1);
      expect(find.text('Friday hang'), findsOneWidget);
      await _shut(tester);
    });
  });

  group('mend11, mend12: what a reading sorted that found nothing new', () {
    late PluginRegistry shipped;
    setUp(() => shipped = PluginRegistry.instance);
    tearDown(() => PluginRegistry.instance = shipped);

    testWidgets('a plugin having just been switched on, is in its section', (tester) async {
      final plugin = _SlowTickets();
      PluginRegistry.instance = PluginRegistry([plugin]);
      final phone = _withTicket(80, of: 100);
      final state = classicListState()..setFlag(PluginRegistry.switchKey(plugin), false);
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), state);
      phone.held.add('conversationsPage');
      Sms.instance.changes.add(1);
      await settle(tester);
      // Sixty-four are sorted as the list is drawn with the plugin on, and the rest as the phone's answer is handed over.
      state.setFlag(PluginRegistry.switchKey(plugin), true);
      await tester.pump();
      expect(_tickets, findsNothing);
      phone.release();
      await tester.pump();
      await settle(tester);
      final there = _tickets.evaluate().length;
      _perf('mend11', 'tabs of a section one was sorted into by a reading with nothing new, a plugin just switched on', there, 'tabs');
      expect(there, 1);
      await _shut(tester);
    });

    testWidgets('far down a long list just opened, is in its section', (tester) async {
      PluginRegistry.instance = PluginRegistry([_SlowTickets()]);
      final phone = _withTicket(140, of: 200)..held.add('conversationsPage');
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), classicListState());
      // A text comes while the app is opening: the newest are read again as the whole list has been.
      Sms.instance.changes.add(1);
      await settle(tester);
      phone.release();
      await _drawn(tester);
      expect(find.text('See you at 1'), findsOneWidget);
      expect(_tickets, findsNothing);
      await _twoSeconds(tester);
      final there = _tickets.evaluate().length;
      _perf('mend12', 'the same far down a list of two hundred, a text having come while the app opened', there, 'tabs');
      expect(there, 1);
      // And nothing is drawn for a reading that neither finds nor sorts anything.
      final was = ConversationsScreen.searchChanges.value;
      Sms.instance.changes.add(1);
      await _twoSeconds(tester);
      _perf('mend12', 'times the list is told of a reading that neither finds nor sorts anything', ConversationsScreen.searchChanges.value - was, 'times');
      expect(ConversationsScreen.searchChanges.value, was);
      await _shut(tester);
    });
  });

  group('mend13: a friend request the relay keeps', () {
    test('answered while the device that asked was away: the yes comes as the one asked is found there', () async {
      final net = RelayNet(), relay = net.relay('a.test'), keys = NetKeys.generate();
      // One account on two devices, each signed in by itself: the phone last, so the relay keeps the phone's word of where
      // the account lives, and hands it no newer one as it comes back. With that to say, the request would go at once.
      final mac = RelayApp(net, 'alex', relay, keys: keys, device: 'mac'), phone = _HeldApp(net, 'alex', relay, keys: keys, device: 'phone');
      final maya = RelayApp(net, 'maya', relay);
      for (final x in [mac, phone, maya]) {
        addTearDown(x.stop);
        await x.start();
      }
      await _leaves(maya);
      await phone.buddies.add('maya');
      phone.hub.watch([maya.id]);
      await phone.time.pass(_soon);
      Future<int> turn() async {
        phone.asks = 0;
        await phone.time.pass(_turn);
        return phone.asks;
      }

      expect([for (var i = 0; i < 8; i++) await turn()], [1, 0, 1, 0, 0, 0, 1, 0], reason: 'less and less, while she is away');
      final lives = phone.homes.mine!.n;
      await _leaves(phone);
      await maya.back();
      await until(() => maya.buddies.requests.isNotEmpty, 'the request never reached Maya');
      await maya.buddies.accept(maya.buddies.requests.single);
      // Her yes goes to the one device that is there, which never asked and holds no key of hers.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect([...mac.buddies.friends, ...phone.buddies.friends], isEmpty);
      await phone.back();
      await until(() => phone.hub.here.value.contains(maya.id), 'the phone never heard that Maya is there');
      expect(phone.homes.mine!.n, lives, reason: 'it has nothing new to say');
      var turns = 1;
      while (turns < 20 && await turn() == 0) {
        turns++;
      }
      await until(() => phone.buddies.friends.isNotEmpty, 'her yes never came');
      _perf('mend13', 'turns of five minutes until someone who said yes is a friend on the device that asked, both there', turns, 'turns');
      expect(turns, 1);
    });

    /// Someone asked over [port], and the asking again of an app just started: what the timer sends from here is what is
    /// counted.
    Buddies asked(FakeAsync async, _Keeper port) {
      final b = Buddies(port, seat: AppCore(now: async.getClock(DateTime(2026)).now));
      unawaited(b.start());
      async.flushMicrotasks();
      unawaited(b.add('sam'));
      async.elapse(_soon);
      port.sent.clear();
      return b;
    }

    test('goes less and less while they are away, and at the next turn as they are there', () {
      fakeAsync((async) {
        final port = _Keeper(), b = asked(async, port);
        // Lets [turns] of the timer go by: how many minutes in the request went.
        List<int> minutes(int turns) {
          final at = <int>[];
          for (var i = 1; i <= turns; i++) {
            port.sent.clear();
            async.elapse(_turn);
            if (port.asks > 0) at.add(i * _turn.inMinutes);
          }
          return at;
        }

        expect(minutes(41), [5, 15, 35, 75, 135, 195]);
        // There for a moment, nine turns before it would go again.
        port.there = true;
        final there = minutes(1).length;
        port.there = false;
        _perf('mend13', 'requests sent again at the turn at which the one asked is there, the relay keeping one for them', there, 'requests');
        expect(there, 1);
        // Gone again without an answer: the next is kept for them no sooner for that.
        expect(minutes(24), [45, 105]);
        b.dispose();
      });
    });

    test('goes twenty-six times in a day to someone who is away all of it', () {
      fakeAsync((async) {
        final port = _Keeper(), b = asked(async, port);
        async.elapse(const Duration(hours: 24));
        _perf('mend13', 'requests sent again in a day to someone who is away all of it', port.asks, 'requests');
        expect(port.asks, 26);
        b.dispose();
      });
    });

    test('is kept as seldom for someone who looks in for a moment each hour and does not answer', () {
      fakeAsync((async) {
        final port = _Keeper(), b = asked(async, port);
        var kept = 0, handed = 0;
        for (var turn = 1; turn <= 288; turn++) {
          port.there = turn % 12 == 0;
          port.sent.clear();
          async.elapse(_turn);
          if (port.there) {
            handed += port.asks;
          } else {
            kept += port.asks;
          }
        }
        _perf('mend13', 'requests that the relay keeps in a day for someone who looks in for a moment each hour and does not answer', kept, 'requests');
        _perf('mend13', 'requests handed to them on that day, while they are there', handed, 'requests');
        expect(kept, 26);
        expect(handed, 24);
        b.dispose();
      });
    });
  });
}
