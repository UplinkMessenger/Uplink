import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/accent.dart' show AccentSheets;
import 'package:ghost_messaging/appearance/looks.dart' show ghostAttrs;
import 'package:ghost_messaging/chat/reaction_usage.dart';
import 'package:ghost_messaging/chat/reactions.dart' show reactionChoices;
import 'package:ghost_messaging/chat/typing.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/paid_circle.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/desktop/main.dart' show DesktopApp;
import 'package:ghost_messaging/desktop/remote.dart' show LinkCalls;
import 'package:ghost_messaging/desktop/store.dart' show DeskStore;
import 'package:ghost_messaging/desktop/ui/desk_title_bar.dart' show DeskTitleBar;
import 'package:ghost_messaging/emoji/emoji_data.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/inbox/td_json.dart' show TdTransport;
import 'package:ghost_messaging/inbox/telegram.dart' show Telegram;
import 'package:ghost_messaging/kit/settings_css.dart' show installSettingsStyles;
import 'package:ghost_messaging/main.dart' show GhostMessagingApp;
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/me/picture_make.dart' show ProfilePicture;
import 'package:ghost_messaging/me/pictures.dart' show ProfilePictures;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/net/net.dart';
import 'package:uplink_crypto/packet.dart' show Envelope;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chat_notice.dart' show ChatNotice;
import 'package:ghost_messaging/standalone/standalone.dart' show StandaloneCalls;
import 'package:ghost_messaging/ui/circles/circle_list.dart' show CircleList, CircleVoicePeople;
import 'package:ghost_messaging/ui/circles/circle_paid.dart';
import 'package:ghost_messaging/ui/circles/circle_view.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart' show CircleMemberFace;
import 'package:ghost_messaging/ui/circles/new_circle.dart' show CirclePerson;
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart' show ConversationsScreen;
import 'package:ghost_messaging/ui/look/cosmetics_ui.dart' show DressedFace;
import 'package:ghost_messaging/ui/chat/emoji_picker.dart' show EmojiSheet;
import 'package:ghost_messaging/files/ui/files_screen.dart' show FilesSpaceScreen;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show HangoutChat;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxChatScreen;
import 'package:ghost_messaging/ui/chat/message_hover_bar.dart';
import 'package:ghost_messaging/ui/look/ripple_avatar.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/shell/sidebar_voice.dart';
import 'package:ghost_messaging/ui/spaces/space_thread.dart' show SpaceThreadView;
import 'package:ghost_messaging/ui/calls/watched.dart' show DrawnFor, Told;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/spotify.dart' show SpotifyMusic;
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:ghost_messaging/web/app.dart' show WebApp;
import 'package:glacier/glacier.dart';

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart';
import '../../support/space_call_harness.dart';
import '../../support/space_store.dart';

// The sixth performance audit's second pass, batch "faces": what drew the whole app, or the whole window, again for
// something that concerned one small part of it or none. Counted, never timed: who is told, widgets built, things
// painted. Each count prints `PERF|<finding>|<what>|<number>|<unit>` and is held to its budget.
//
// - faces1, faces2, faces3: five choices no page draws (the reactions and emoji used most, what a paid circle's posts
//   cost) were written with the call that has the whole app drawn again.
// - faces4: anyone's coming or going drew the marks of every face on the screen.
// - faces5, faces6, faces7: a small animation built its picture at every frame, and the page's LayoutBuilder over it
//   had the whole window painted for it.
// - faces8: the usage watch on the app's navigator forgot which pages were open at every changed choice.
// - faces9: every picture that came drew every member's face.
// - faces10: every loudness reading drew everyone in a call's list.

/// Prints a count and holds it to its budget: [most], and [least] for what must still be there. What misses it is said
/// once its test is through, so that one count does not hide those after it.
void _perf(String finding, String what, num number, String unit, {required num most, num least = 0}) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
  if (number > most || number < least) _missed.add('$finding: $what: $number $unit, not ${least == most ? '$most' : '$least to $most'}');
}

final _missed = <String>[];

/// How many widgets were built while [during] ran, by the names of their classes.
Future<Map<String, int>> _built(Future<void> Function() during) async {
  final out = <String, int>{};
  debugOnRebuildDirtyWidget = (e, _) => out.update('${e.widget.runtimeType}', (n) => n + 1, ifAbsent: () => 1);
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return out;
}

int _all(Map<String, int> built) => built.values.fold(0, (a, b) => a + b);

/// How many things were painted while [during] ran: of those [which] holds for, where given.
Future<int> _painted(Future<void> Function() during, {bool Function(RenderObject thing)? which}) async {
  var n = 0;
  debugOnProfilePaint = (thing) {
    if (which?.call(thing) ?? true) n++;
  };
  try {
    await during();
  } finally {
    debugOnProfilePaint = null;
  }
  return n;
}

/// A second of frames, as a 60 Hz screen draws them.
Future<void> _second(WidgetTester tester) async {
  for (var f = 0; f < 60; f++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// Counts how often what shares its picture with something is painted again.
class _Probe extends CustomPainter {
  int paints = 0;
  @override
  void paint(Canvas canvas, Size size) => paints++;
  @override
  bool shouldRepaint(_Probe old) => false;
}

Finder _key(String key) => find.byKey(ValueKey(key));

/// What says [label] to a screen reader.
Finder _says(String label) => find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label);

/// A network that says who is on, away or busy by its own ids and when the others were last seen, and counts how often
/// it is asked.
class _Net extends InboxNetwork {
  _Net({this.id = 'telegram', this.name = 'Telegram', this.chats = const [], this.said = const []});
  @override
  final String id;
  @override
  final String name;
  @override
  final List<InboxChat> chats;
  List<InboxMessage> said;
  final online = <String>{}, away = <String>{}, busy = <String>{};
  final seen = <String, DateTime>{};
  final reacted = <(String, String)>[];
  int asked = 0;

  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => null;
  @override
  bool get canReact => true;
  @override
  List<InboxMessage> messagesOf(String chatId) => said;
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> react(String chatId, String messageId, String emoji, {bool remove = false}) async => reacted.add((messageId, emoji));
  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
  @override
  InboxPresence? presenceOf(String id) {
    asked++;
    return InboxPresence(network: name, online: online.contains(id), away: away.contains(id), busy: busy.contains(id), lastSeen: seen[id]);
  }

  /// Somebody's presence changed: [change] made, and everyone who listens told.
  void says(void Function() change) {
    change();
    presenceChanges.changed();
  }
}

/// TDLib, saying what the test has it say.
class _Td implements TdTransport {
  final _said = StreamController<Map<String, Object?>>.broadcast();
  void say(Map<String, Object?> m) => _said.add(m);
  @override
  Stream<Map<String, Object?>> get received => _said.stream;
  @override
  void send(Map<String, Object?> request) {}
  @override
  void close() {}
}

/// Friends kept nowhere and sent nowhere: the list is put in by the test ([Buddies.all]).
class _NoPort implements BuddiesPort {
  @override
  Future<({String id, String key})> me() async => (id: 'me', key: '');
  @override
  String? get username => 'me';
  @override
  String get displayName => '';
  @override
  String get bio => '';
  @override
  Future<({String id, String key})?> whois(String username) async => null;
  @override
  Future<void> keep(String json) async {}
  @override
  Future<String> kept() async => '[]';
  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async => true;
  @override
  Stream<({String from, Envelope envelope})> get received => const Stream.empty();
  @override
  Stream<({String from, Envelope envelope})> get greetings => const Stream.empty();
}

/// A wallet that posts are signed for with. It sends nothing.
class _Purse extends Wallet {
  final account = OwnWallet.fromSeed(List.filled(64, 7));
  @override
  OwnWallet? get own => account;
  @override
  bool get usingOwn => false;
  @override
  void hold() {}
  @override
  void release() {}
  @override
  Future<bool> wake() async => false;
  @override
  void cancelConnecting() {}
  @override
  Future<BigInt?> balance(WalletChain chain, {WalletAsset? asset}) async => null;
}

Circle _circle(String digit, String name, List<(String, SpaceKind)> spaces) => Circle(
      seed: digit * 64,
      owner: '',
      manifest: CircleManifest(owner: '', version: 1, name: name, hue: 'indigo', icon: 'sparkles', spaces: [
        for (final (i, (space, kind)) in spaces.indexed) CircleSpace(seed: '$digit$i' * 32, name: space, kind: kind, order: i),
      ]),
    );

/// The app's own window, 1400 by 900: nine conversations and a circle, whose first space is open beside its list and
/// members with thirty messages in it where [inSpace], else Home. [net] is the one network signed in, and has the
/// newest of the conversations.
Future<({AppState app, HangoutRoom room, _Net net})> _window(WidgetTester tester, {required bool inSpace}) async {
  ListPhone([for (var i = 1; i <= 8; i++) ListPhone.conversation(i, '+1555123000$i', 'See you at $i', name: 'Friend $i', minutes: i)]).install();
  final net = _Net(chats: [InboxChat(network: 'telegram', id: '42', title: 'Jo Park', date: DateTime.now(), snippet: 'See you there')]);
  Inbox.instance = Inbox.of([net]);
  final circle = _circle('7', 'Night Owls', [('General', SpaceKind.text), ('Lounge', SpaceKind.text)]);
  await Circles.instance.join(circle);
  Circles.instance.noteSeen(circle, {for (var i = 0; i < 12; i++) 'person-$i': 'Person $i'});
  Voice.instance.testRoute = FakeRoute(FakeHub(), NetKeys.generate().id);
  addTearDown(() async {
    Typing.instance.clear();
    for (final c in circle.channels) {
      await Voice.instance.heldHangout(c)?.close();
    }
    Voice.instance.clearHangouts();
    Voice.instance.testRoute = null;
    await Circles.instance.clear();
    Inbox.instance = null;
  });
  final app = AppState();
  await pumpScreen(tester, await loadSheet(tester), const AppShell(), app, size: const Size(1400, 900), platform: 'desktop');
  final rooms = [for (final c in circle.channels) Voice.instance.hangoutFor(c)!], room = rooms.first;
  await room.holds([
    for (var i = 0; i < 30; i++) HangoutMessage(id: 'm$i', from: 'person-${i % 12}', name: 'Person ${i % 12}', text: 'Message $i', at: 1000000 + i * 1000),
  ]);
  await tester.runAsync(() async {
    for (final r in rooms) {
      await r.open();
    }
  });
  for (var i = 0; i < 200 && rooms.any((r) => r.receivingHistory); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  if (inSpace) AppShellState.live!.openCircle(circle);
  await settle(tester);
  await settle(tester);
  expect(find.byType(HangoutChat), inSpace ? findsOneWidget : findsNothing);
  return (app: app, room: room, net: net);
}

/// The emoji a message's bar offers at once, and whether it has the + after them, as the mouse rests on [message]; with
/// [start] `hover-`, every button of the bar.
Future<List<String>> _offered(WidgetTester tester, TestGesture mouse, Finder message, {String start = 'hover-react-'}) async {
  await mouse.moveTo(tester.getCenter(message));
  await tester.pump();
  await tester.pump(MessageHoverBar.showAfter);
  await tester.pump(const Duration(milliseconds: 200));
  final shown = [
    for (final e in find.descendant(of: _key('message-hover-bar'), matching: find.byType(GlacierPressable)).evaluate())
      if (e.widget.key case ValueKey<String>(:final value) when value.startsWith(start)) value.substring(start.length),
  ];
  await mouse.moveTo(Offset.zero);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(_key('message-hover-bar'), findsNothing);
  return shown;
}

/// [builder]'s widget with a clock that goes round in [lasts], begun with it: what turned each small animation.
class _Clock extends StatefulWidget {
  const _Clock({required this.lasts, required this.builder});
  final Duration lasts;
  final Widget Function(BuildContext context, Animation<double> clock) builder;
  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(vsync: this, duration: widget.lasts)..repeat();
  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _clock);
}

/// The typing quill as it was drawn until 2026-12-21: a new picture built at every frame.
Widget _quillAsItWas(Color color) => _Clock(
      lasts: TypingQuill.beat,
      builder: (context, clock) => RepaintBoundary(
        child: SizedBox(
          width: TypingQuill.width,
          height: context.tokens.fontSize('xs'),
          child: AnimatedBuilder(
            animation: clock,
            builder: (context, _) => CustomPaint(painter: QuillPainter(progress: clock.value, color: color, rtl: Directionality.of(context) == TextDirection.rtl)),
          ),
        ),
      ),
    );

/// The spinner as it was: a still picture turned by the framework.
Widget _spinnerAsItWas(double size) => _Clock(
      lasts: const Duration(milliseconds: 900),
      builder: (context, clock) => RepaintBoundary(
        child: RotationTransition(
          turns: clock,
          child: CustomPaint(size: Size.square(size), painter: _ArcAsItWas(context.tokens.color('app-ink-2'), context.tokens.color('app-rule'))),
        ),
      ),
    );

class _ArcAsItWas extends CustomPainter {
  const _ArcAsItWas(this.ink, this.track);
  final Color ink;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.12;
    final rect = Offset.zero & size;
    final box = rect.deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(box, 0, 6.2832, false, paint..color = track);
    canvas.drawArc(box, -1.5708, 1.9, false, paint..color = ink);
  }

  @override
  bool shouldRepaint(_ArcAsItWas old) => old.ink != ink || old.track != track;
}

/// A decoration's sparks round a face [size] wide as they were: a new picture built at every frame.
Widget _sparksAsTheyWere(Cosmetic piece, double size) => _Clock(
      lasts: const Duration(seconds: 9),
      builder: (context, clock) => SizedBox.square(
        dimension: size,
        child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
          Positioned.fill(
            child: OverflowBox(
              maxWidth: double.infinity,
              maxHeight: double.infinity,
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: clock,
                  builder: (context, _) => CustomPaint(size: Size.square(size * 512 / 360), painter: _SparksAsTheyWere(piece, size, clock.value)),
                ),
              ),
            ),
          ),
        ]),
      ),
    );

class _SparksAsTheyWere extends CustomPainter {
  _SparksAsTheyWere(this.piece, this.face, this.turn);
  final Cosmetic piece;
  final double face;
  final double turn;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = face / 2;
    canvas.drawCircle(
      c,
      r + face * 0.05,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = face * 0.08
        ..color = piece.accent.withValues(alpha: 0.35)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, face * 0.06),
    );
    final dot = Paint()..color = piece.accent;
    const n = 6;
    for (var i = 0; i < n; i++) {
      final a = (i / n + turn) * 2 * math.pi;
      final lift = r + face * (0.13 + 0.04 * math.sin(a * 3));
      canvas.drawCircle(c + Offset(math.cos(a), math.sin(a)) * lift, face * (i.isEven ? 0.035 : 0.022), dot);
    }
  }

  @override
  bool shouldRepaint(_SparksAsTheyWere old) => old.turn != turn || old.piece != piece || old.face != face;
}

/// A page with a name of its own, as the app's pages have for the usage watch.
class _Page extends StatelessWidget implements UsagePage {
  const _Page(this.usagePage);
  @override
  final String usagePage;
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

/// A computer with no phone linked.
class _NoPhone implements LinkStore {
  @override
  Future<PairedPhone?> load() async => null;
  @override
  Future<void> save(PairedPhone phone) async {}
  @override
  Future<void> clear() async {}
}

/// Base64 that differs with [seed]: a profile picture's weight, not its looks.
String _picture(int seed) => base64Encode([for (var i = 0; i < 300; i++) (i * 7 + seed * 31 + 13) & 0xff]);

// Two pictures that can be drawn, each one pixel.
const _pictureA = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
const _pictureB = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(_missed.clear);
  tearDown(() => expect(_missed, isEmpty));
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  });

  group('faces1, faces2: the reactions and emoji used most, which no page draws', () {
    test('twenty of each: who is told, and what is kept', () async {
      final phone = ListPhone(const [])..install();
      final app = AppState();
      var told = 0;
      app.addListener(() => told++);
      for (var i = 0; i < 20; i++) {
        ReactionUsage.note(app, i.isEven ? '🔥' : '🎉', now: DateTime.utc(2026, 12, 21, 12, i));
      }
      _perf('faces1', 'times the whole app was told to draw itself for 20 reactions given', told, 'notices', most: 0);
      told = 0;
      final emoji = EmojiChoices(app);
      for (var i = 0; i < 20; i++) {
        emoji.used(i.isEven ? '🔥' : '🎉');
      }
      _perf('faces1', 'times the whole app was told to draw itself for 20 emoji picked', told, 'notices', most: 0);
      // The hand's tone is drawn, and told of.
      told = 0;
      emoji.tone = 3;
      expect(told, 1);

      // What was given and picked is known at once, and kept as a choice is: the app opened again reads the same.
      await pumpEventQueue();
      const base = ['❤️', '👍', '👎'];
      expect(ReactionUsage.quick(app, base), ['🎉', '🔥', '❤️']);
      expect(emoji.recent, ['🎉', '🔥']);
      for (final key in [ReactionUsage.key, 'emoji_recent']) {
        expect(phone.prefs[key], isNotEmpty);
        expect(phone.prefs[key], app.choice(key, ''));
      }
      final again = AppState();
      await again.load();
      expect(ReactionUsage.quick(again, base), ['🎉', '🔥', '❤️']);
      expect(EmojiChoices(again).recent, ['🎉', '🔥']);
    });

    for (final inSpace in [false, true]) {
      final where = inSpace ? 'a circle\'s space open' : 'Home open';
      testWidgets('one of each in the app\'s own window, $where', (tester) async {
        final w = await _window(tester, inSpace: inSpace);
        for (final (what, give) in [
          ('one reaction given', () => ReactionUsage.note(w.app, '🔥')),
          ('one emoji picked', () => EmojiChoices(w.app).used('🔥')),
        ]) {
          final built = await _built(() async {
            give();
            await tester.pump();
          });
          _perf('faces2', 'widgets built for $what, $where', _all(built), 'widgets', most: 0);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a message\'s bar offers what is given most, over messages nothing has built again', (tester) async {
      final w = await _window(tester, inSpace: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final message = find.descendant(of: find.byType(HangoutChat), matching: find.textContaining('Message 28', findRichText: true)).first;
      expect(await _offered(tester, mouse, message), ['❤️', '👍', '👎', 'more']);
      ReactionUsage.note(w.app, '🔥');
      await tester.pump();
      expect(await _offered(tester, mouse, message), ['🔥', '❤️', '👍', 'more']);
      // Another overtakes it.
      for (var i = 0; i < 2; i++) {
        ReactionUsage.note(w.app, '🎉');
      }
      await tester.pump();
      expect(await _offered(tester, mouse, message), ['🎉', '🔥', '❤️', 'more']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a message held as it was drawn offers what is given most as its bar comes up', (tester) async {
      ListPhone(const []).install();
      final app = AppState(), given = <String>[];
      var drawn = 0;
      await pumpScreen(
        tester,
        await loadSheet(tester),
        Center(
          child: DrawnFor(
            of: const [],
            builder: (context) {
              drawn++;
              return MessageHoverBar(onMore: () {}, quickNow: () => ReactionUsage.quick(app, reactionChoices), onReact: given.add, child: const SizedBox(width: 400, height: 40, child: Text('Hello')));
            },
          ),
        ),
        app,
        platform: 'desktop',
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      expect(await _offered(tester, mouse, find.text('Hello')), ['❤️', '👍', '👎']);
      ReactionUsage.note(app, '🔥');
      await tester.pump();
      expect(await _offered(tester, mouse, find.text('Hello')), ['🔥', '❤️', '👍']);
      // The bar still up as one is given elsewhere: what is pressed is what is seen there.
      await mouse.moveTo(tester.getCenter(find.text('Hello')));
      await tester.pump(MessageHoverBar.showAfter);
      await tester.pump(const Duration(milliseconds: 200));
      ReactionUsage.note(app, '🎉');
      ReactionUsage.note(app, '🎉');
      await tester.pump();
      await tester.tap(_key('hover-react-🔥'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(given, ['🔥']);
      expect(drawn, 1, reason: 'the message is as it was first drawn');
      expect(tester.takeException(), isNull);
    });

    testWidgets('and over a message of another network, among the reactions it takes', (tester) async {
      ListPhone(const []).install();
      final now = DateTime.now();
      final net = _Net(
        chats: [InboxChat(network: 'telegram', id: '42', title: 'Jo Park', date: now)],
        said: [for (var i = 0; i < 6; i++) InboxMessage(id: '$i', text: 'Message $i', date: now.subtract(Duration(minutes: 6 - i)), mine: false)],
      );
      Inbox.instance = Inbox.of([net]);
      addTearDown(() => Inbox.instance = null);
      final app = AppState();
      await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: net, chatId: '42'), app, size: const Size(900, 800), platform: 'desktop');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final message = find.textContaining('Message 3', findRichText: true).first;
      final first = await _offered(tester, mouse, message);
      expect(first.where((e) => e != 'more'), ReactionUsage.quick(app, net.reactionChoices, any: net.anyReaction));
      final last = net.reactionChoices.last;
      expect(first, isNot(contains(last)));
      ReactionUsage.note(app, last);
      await tester.pump();
      expect((await _offered(tester, mouse, message)).first, last);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an emoji just picked stands first in the sheet still open', (tester) async {
      ListPhone(const []).install();
      final app = AppState();
      final data = EmojiData.parse(File('assets/emoji/emoji.tsv').readAsStringSync());
      final picked = <String>[];
      await pumpScreen(tester, await loadSheet(tester), Stack(children: [const SizedBox.expand(), EmojiSheet(onPick: picked.add, data: data)]), app);
      expect(find.text('RECENT'), findsNothing);
      List<String> cells() => [
            for (final e in find.byType(GlacierPressable).evaluate())
              if (e.widget.key case ValueKey<String>(:final value) when value.startsWith('emoji-') && value.runes.any((r) => r > 0x2000)) value.substring('emoji-'.length),
          ];
      final before = cells();
      await tester.tap(_key('emoji-😄').first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(picked, ['😄']);
      expect(find.text('RECENT'), findsOneWidget);
      expect(cells().first, '😄');
      expect(before.first, isNot('😄'));
      await tester.tap(_key('emoji-😁').first);
      await tester.pump(const Duration(milliseconds: 300));
      expect(cells().take(2), ['😁', '😄']);
      expect(tester.takeException(), isNull);
    });
  });

  group('faces3: what a paid circle\'s posts cost, which no page draws from the choices', () {
    final owner = NetKeys.generate(), member = NetKeys.generate();
    final unit = BigInt.from(10).pow(18);
    const now = 1800000000;
    final circles = Circles.instance;
    final priorWallet = Wallet.instance, priorAccess = PaidAccess.instance, priorPosts = PaidPosts.instance;
    late _Purse purse;
    late Circle circle;
    late CirclePay terms;
    late AppState app;
    late ListPhone phone;

    /// Post [n]'s receipt, each a post's price over the one before it.
    SpendReceipt receipt(int n) => SpendReceipt.sign(terms, member.id, 'post-$n', purse.account.address, 1, terms.postPrice * BigInt.from(n), purse.account.signDigest);

    setUp(() async {
      phone = ListPhone(const [])..install();
      purse = _Purse();
      Wallet.instance = purse;
      PaidAccess.instance = PaidAccess(clock: () => now * 1000, call: (_, _, _) async => throw StateError('the chain is not asked'));
      PaidPosts.instance = PaidPosts();
      final draft = CirclePay(
        owner: purse.account.address,
        tag: CirclePay.newTag(),
        chain: OwnChain.chain.id,
        contract: OwnChain.circlePass!,
        price: unit * BigInt.two,
        periodDays: 30,
        postPrice: unit ~/ BigInt.from(4),
      );
      terms = draft.signedWith(NetCrypto.hex(NetCrypto.sign(owner, draft.signedText)));
      final public = NetCrypto.hex(owner.public);
      circle = Circle(seed: 'c4' * 32, owner: public, manifest: CircleManifest(owner: public, name: 'Studio', version: 1, spaces: [CircleSpace(seed: 'c5' * 32, name: 'Showcase', kind: SpaceKind.text, order: 0)], extra: {'pay': terms.toJson()}));
      circle = circle.copyWith(manifest: await circle.manifest.signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b)));
      circles.all = [circle];
      PaidAccess.instance.hold(
        terms,
        member.id,
        until: now + 86400,
        wallet: purse.account.address,
        account: PassAccount(deposited: unit * BigInt.from(8), collected: BigInt.zero, leavingAt: 0, epoch: 1),
        terms: PassTerms(payee: terms.owner, price: terms.price, periodDays: terms.periodDays, postPrice: terms.postPrice),
      );
      // What is paid is written to this app's choices from here on, as it is in the app ([Circles]' own reading of them).
      app = AppState();
      Circles.forTest(app: app);
    });
    tearDown(() async {
      circles.signerOverride = null;
      await circles.clear();
      PaidAccess.instance.dispose();
      PaidAccess.instance = priorAccess;
      PaidPosts.instance = priorPosts;
      Wallet.instance = priorWallet;
      purse.account.forget();
      purse.dispose();
    });

    testWidgets('ten posts that cost, a moment apart: who is told, and what is kept', (tester) async {
      var told = 0;
      app.addListener(() => told++);
      for (final (whose, me) in [('someone\'s', null), ('one\'s own', member.id)]) {
        told = 0;
        for (var i = 1; i <= 10; i++) {
          final n = me == null ? i : 10 + i;
          expect(await PaidPosts.instance.pays(terms, member.id, 'post-$n', receipt(n), me: me), isTrue);
          await tester.pump(const Duration(milliseconds: 1100));
        }
        _perf('faces3', 'times the whole app was told to draw itself for 10 posts that cost, $whose', told, 'notices', most: 0);
      }
      final keys = ['circles_paid_receipts', 'circles_paid_seen', 'circles_paid_spent'];
      for (final key in keys) {
        expect(app.choice(key, ''), isNotEmpty, reason: key);
        expect(phone.prefs[key], app.choice(key, ''));
      }
      // The app opened again knows what is to collect, what was spent, and that none of it pays for another post.
      final again = AppState();
      await again.load();
      final posts = PaidPosts.instance = PaidPosts();
      Circles.forTest(app: again);
      expect(posts.toCollect(terms).single.r.total, terms.postPrice * BigInt.from(20));
      expect(posts.left(terms, member.id, purse.account.address), unit * BigInt.from(3));
      expect(await posts.pays(terms, member.id, 'another', SpendReceipt.sign(terms, member.id, 'another', purse.account.address, 1, terms.postPrice, purse.account.signDigest)), isFalse);
      expect(await posts.pays(terms, member.id, 'post-7', receipt(7)), isTrue, reason: 'heard again, and paid for');
      await tester.pump(const Duration(seconds: 2));
    });

    /// [page] opened in the phone's own app over its first page, as the app opens one: made anew whenever the whole app
    /// is.
    Future<void> open(WidgetTester tester, Widget Function() page) async {
      tester.view.physicalSize = const Size(900, 4400);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(GhostMessagingApp(sheet: await loadSheet(tester), state: app, home: const SizedBox.expand()));
      await settle(tester);
      unawaited(tester.state<NavigatorState>(find.byType(Navigator).first).push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => SingleChildScrollView(child: page()))));
      await settle(tester);
    }

    testWidgets('what may be collected, where it is on the screen as receipts come whose posts are not shown', (tester) async {
      circles.signerOverride = KeysSigner(owner);
      circles.noteSeen(circle, {member.id: 'Kai'});
      await open(tester, () => CirclePaidSection(circle: circle));
      expect(find.text('Nothing to collect yet.'), findsOneWidget);
      var right = 0;
      for (final (n, total) in [(1, '0.25'), (2, '0.5')]) {
        expect(await PaidPosts.instance.pays(terms, member.id, 'post-$n', receipt(n)), isTrue);
        await tester.pump();
        await tester.pump();
        right += find.text('Up to $total Stardust in all').evaluate().length;
      }
      // Collected, and the last one heard again.
      PaidPosts.instance.collected(terms, member.id, purse.account.address);
      await tester.pump();
      await tester.pump();
      expect(find.text('Nothing to collect yet.'), findsOneWidget);
      expect(await PaidPosts.instance.pays(terms, member.id, 'post-2', receipt(2)), isTrue);
      await tester.pump();
      await tester.pump();
      expect(find.text('Up to 0.5 Stardust in all'), findsOneWidget);
      _perf('faces3', 'times of 2 that what may be collected was right on its page two frames after a receipt came', right, 'times', most: 2, least: 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('what a message offers as the last post paid for is made elsewhere, and as more are', (tester) async {
      circles.signerOverride = KeysSigner(member);
      final space = circle.channels.single;
      // All of it was paid for and is kept.
      AppHangoutStore(app).keepMessages(space.chatRoom, [
        for (var i = 0; i < 4; i++) HangoutMessage(id: 'm$i', from: 'person-$i', name: 'Person $i', text: 'Message $i', at: 1000000 + i * 1000),
        HangoutMessage(id: 'r', from: member.id, name: 'Kai', text: 'My reply', thread: 'm3', at: 1009000),
      ]);
      Voice.instance
        ..testApp = app
        ..testRoute = FakeRoute(FakeHub(), member.id);
      late final HangoutRoom room;
      addTearDown(() async {
        await room.close();
        Voice.instance
          ..clearHangouts()
          ..testApp = null
          ..testRoute = null;
      });
      await tester.runAsync(() => (room = Voice.instance.hangoutFor(space)!).open());
      for (var i = 0; i < 200 && room.receivingHistory; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      final beside = Row(children: [Expanded(child: HangoutChat(room: room)), SizedBox(width: 480, child: SpaceThreadView(room: room, root: room.messages[3]))]);
      await pumpScreen(tester, await loadSheet(tester), beside, app, size: const Size(1400, 900), platform: 'desktop');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final message = find.descendant(of: find.byType(HangoutChat), matching: find.textContaining('Message 2', findRichText: true)).first;
      final reply = find.descendant(of: find.byType(SpaceThreadView), matching: find.textContaining('My reply', findRichText: true)).first;
      expect(await _offered(tester, mouse, message, start: 'hover-'), containsAll(['reply', 'thread']));
      expect(await _offered(tester, mouse, reply, start: 'hover-'), contains('edit'));

      // The whole balance, on a post in another space or from another of this person's devices.
      expect(await PaidPosts.instance.pays(terms, member.id, 'post-32', receipt(32), me: member.id), isTrue);
      await tester.pump();
      await tester.pump();
      expect(room.mayWrite, isFalse);
      expect(await _offered(tester, mouse, message, start: 'hover-'), isNot(anyOf(contains('reply'), contains('thread'))));
      expect(await _offered(tester, mouse, reply, start: 'hover-'), isNot(contains('edit')));

      // Filled up.
      PaidAccess.instance.hold(terms, member.id, wallet: purse.account.address, account: PassAccount(deposited: unit * BigInt.from(9), collected: BigInt.zero, leavingAt: 0, epoch: 1));
      await tester.pump();
      await tester.pump();
      expect(await _offered(tester, mouse, message, start: 'hover-'), containsAll(['reply', 'thread']));
      expect(await _offered(tester, mouse, reply, start: 'hover-'), contains('edit'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  });

  group('faces4: who is on', () {
    final people = [for (var i = 0; i < 48; i++) '$i'];
    late _Net net;
    setUp(() {
      net = _Net();
      Inbox.instance = Inbox.of([net]);
      Buddies.instance = Buddies(_NoPort());
    });
    tearDown(() {
      Inbox.instance = null;
      Buddies.instance = null;
    });

    /// A list of [people]'s faces, each with its network's mark, laid out by the room it is given and painted with
    /// what stands beside it, as the list of conversations is.
    Widget faces(_Probe beside) => Row(children: [
          SizedBox(
            width: 300,
            child: LayoutBuilder(
              builder: (context, _) => Wrap(children: [
                for (final id in people) Avatar(key: ValueKey(id), people: [Person(address: 'telegram:$id', name: 'Jo $id')], size: 40, badge: const SizedBox.square(dimension: 14)),
              ]),
            ),
          ),
          CustomPaint(painter: beside, size: const Size(20, 20)),
        ]);

    testWidgets('48 faces as somebody none of them is comes on, and as one of them does', (tester) async {
      final beside = _Probe();
      await pumpScreen(tester, await loadSheet(tester), faces(beside), AppState());
      expect(find.byType(Avatar), findsNWidgets(48));
      expect(find.byType(PresenceDot), findsNothing);
      beside.paints = net.asked = 0;
      late bool frame;
      final built = await _built(() async {
        net.says(() => net.online.add('somebody else'));
        frame = tester.binding.hasScheduledFrame;
        await tester.pump();
      });
      _perf('faces4', 'marks of 48 faces built again as somebody none of them is comes on', built['_FaceMarks'] ?? 0, 'marks', most: 0);
      _perf('faces4', 'widgets built again under 48 faces as somebody none of them is comes on', _all(built), 'widgets', most: 0);
      _perf('faces4', 'times what stands beside the 48 faces was painted again for it', beside.paints, 'paints', most: 0);
      _perf('faces4', 'frames asked for by it', frame ? 1 : 0, 'frames', most: 0);
      _perf('faces4', 'times the 48 faces asked who is on for it (must stay 48)', net.asked, 'asks', most: 48, least: 48);
      expect(net.asked, 48);

      net.asked = 0;
      final one = await _built(() async {
        net.says(() => net.online.add('7'));
        await tester.pump();
      });
      _perf('faces4', 'marks of 48 faces built again as one of them comes on', one['_FaceMarks'] ?? 0, 'marks', most: 1, least: 1);
      expect(net.asked, 48);
      expect(find.descendant(of: _key('7'), matching: _says('Online on Telegram')), findsOneWidget);
      expect(find.byType(PresenceDot), findsOneWidget);
    });

    testWidgets('each change is on the face with the next frame, and one nobody told of with the next news', (tester) async {
      await pumpScreen(tester, await loadSheet(tester), faces(_Probe()), AppState());
      Finder on(String id, String what) => find.descendant(of: _key(id), matching: _key('presence-$what'));
      Future<void> says(void Function() change) async {
        net.says(change);
        await tester.pump();
      }

      await says(() => net.online.add('7'));
      expect(on('7', 'online'), findsOneWidget);
      await says(() => net
        ..online.remove('7')
        ..away.add('7'));
      expect(on('7', 'away'), findsOneWidget);
      await says(() => net.busy.add('7'));
      expect(on('7', 'busy'), findsOneWidget);
      await says(() => net
        ..busy.remove('7')
        ..away.remove('7'));
      expect(find.byType(PresenceDot), findsNothing);
      // When they were last seen is not on a face.
      net.seen['7'] = DateTime(2026, 12, 21, 9);
      final seen = await _built(() => says(() => net.seen['7'] = DateTime(2026, 12, 21, 10)));
      _perf('faces4', 'marks of 48 faces built again as one of them is last seen later', seen['_FaceMarks'] ?? 0, 'marks', most: 0);
      // Two changes in one breath, and one taken back.
      net
        ..says(() => net.online.add('8'))
        ..says(() => net.online.add('9'))
        ..says(() => net.online.remove('8'));
      await tester.pump();
      expect(on('9', 'online'), findsOneWidget);
      expect(on('8', 'online'), findsNothing);
      // Telegram says someone is on for a while, and nobody tells when it is over: the next asking does.
      net.online.remove('9');
      await tester.pump();
      expect(on('9', 'online'), findsOneWidget);
      await says(() => net.online.add('somebody else'));
      expect(on('9', 'online'), findsNothing);
      // The same through our own relay's news, and as the list is drawn again.
      net.online.add('10');
      Net.instance.presence.value++;
      await tester.pump();
      expect(on('10', 'online'), findsOneWidget);
      net.online.remove('10');
      await pumpScreen(tester, await loadSheet(tester), faces(_Probe()), AppState());
      expect(on('10', 'online'), findsNothing);
      // Another list of networks: what the faces listen to is theirs.
      final next = _Net();
      Inbox.instance = Inbox.of([next]);
      await pumpScreen(tester, await loadSheet(tester), faces(_Probe()), AppState());
      next.says(() => next.online.add('3'));
      await tester.pump();
      expect(on('3', 'online'), findsOneWidget);
    });

    testWidgets('somebody Telegram tells of for the first time, on the face of their texts', (tester) async {
      ListPhone(const []).install();
      final td = _Td(), telegram = Telegram(apiId: 1, apiHash: 'test', transport: () async => td), app = AppState();
      Inbox.instance = Inbox.of([telegram]);
      await telegram.start(app);
      await telegram.begin();
      td.say({'@type': 'updateAuthorizationState', 'authorization_state': {'@type': 'authorizationStateReady'}});
      await tester.pump();
      expect(telegram.state, InboxState.ready);
      await pumpScreen(tester, await loadSheet(tester), const Center(child: Avatar(people: [Person(address: '+15551230001', name: 'Jo')], size: 40)), app);
      expect(find.byType(PresenceDot), findsNothing);
      // Their number comes with the first word of them, and with it that they are on; nobody else is told of after them.
      td.say({'@type': 'updateUser', 'user': {'id': 7, 'first_name': 'Jo', 'phone_number': '15551230001', 'status': {'@type': 'userStatusOnline', 'expires': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600}}});
      await tester.pump();
      await tester.pump();
      expect(_key('presence-online'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      telegram.dispose();
      await tester.pump(const Duration(minutes: 5));
    });

    testWidgets('what is told of is asked once at each telling, and drawn only as it changes', (tester) async {
      final a = ValueNotifier(0), b = ValueNotifier(0);
      var asked = 0, drawn = 0;
      String? now = 'one';
      Widget told(Listenable listenable) => Directionality(
            textDirection: TextDirection.ltr,
            child: Told<String?>(
              listenable: listenable,
              of: () {
                asked++;
                return now;
              },
              builder: (_, now) {
                drawn++;
                return Text(now ?? 'nothing');
              },
            ),
          );
      Future<(int, int)> after(void Function() change) async {
        asked = drawn = 0;
        change();
        await tester.pump();
        return (asked, drawn);
      }

      await tester.pumpWidget(told(a));
      expect(await after(() => a.value++), (1, 0));
      expect(await after(() {
        now = 'two';
        a.value++;
      }), (1, 1));
      expect(find.text('two'), findsOneWidget);
      expect(await after(() {
        now = null;
        a.value++;
      }), (1, 1));
      expect(find.text('nothing'), findsOneWidget);
      // Changed with nobody told: as it is next drawn for another reason, or with the next word.
      now = 'three';
      asked = drawn = 0;
      await tester.pumpWidget(told(a));
      expect((asked, drawn), (1, 1));
      expect(find.text('three'), findsOneWidget);
      // Told by another from here on, and by nobody once it is gone.
      await tester.pumpWidget(told(b));
      expect(await after(() => a.value++), (0, 0));
      expect(await after(() {
        now = 'four';
        b.value++;
      }), (1, 1));
      expect(find.text('four'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(await after(() => b.value++), (0, 0));
    });

    testWidgets('an open chat\'s header, as somebody else comes on and as its own person does', (tester) async {
      final now = DateTime.now();
      final net = _Net(
        chats: [InboxChat(network: 'telegram', id: '42', title: 'Jo Park', date: now)],
        said: [for (var i = 0; i < 20; i++) InboxMessage(id: '$i', text: 'Message $i', date: now.subtract(Duration(minutes: 20 - i)), mine: i.isOdd)],
      )..seen['42'] = now.subtract(const Duration(hours: 5, minutes: 10));
      Inbox.instance = Inbox.of([net]);
      ListPhone(const []).install();
      await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: net, chatId: '42'), AppState());
      await settle(tester);
      expect(find.text('Telegram · last seen 5 h ago'), findsOneWidget);
      late Map<String, int> built;
      final painted = await _painted(() async {
        built = await _built(() async {
          net.says(() => net.online.add('somebody else'));
          await tester.pump();
        });
      });
      _perf('faces4', 'widgets built in an open chat of another network as somebody else on it comes on', _all(built), 'widgets', most: 0);
      _perf('faces4', 'things painted in an open chat of another network as somebody else on it comes on', painted, 'render objects', most: 0);
      // As time goes by the words are others: said with anyone's news, as they were.
      net.says(() => net.seen['42'] = now.subtract(const Duration(hours: 6, minutes: 10)));
      await tester.pump();
      expect(find.text('Telegram · last seen 6 h ago'), findsOneWidget);
      net.says(() => net.online.add('42'));
      await tester.pump();
      expect(find.text('Telegram · online'), findsOneWidget);
      net.says(() => net.busy.add('42'));
      await tester.pump();
      expect(find.text('Telegram · busy'), findsOneWidget);
      net.says(() => net
        ..busy.clear()
        ..online.clear()
        ..seen.clear());
      await tester.pump();
      expect(find.text('Telegram'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the header of one person\'s chats put together', (tester) async {
      ListPhone(const []).install();
      final app = AppState();
      ChatLinks.reset(app);
      MergedChats.reset();
      MergedChats.readPart = (id) async => null;
      addTearDown(() {
        ChatLinks.reset();
        MergedChats.reset();
      });
      InboxChat chat(String network, String id) => InboxChat(network: network, id: id, title: 'Kevin Ortiz', date: DateTime.now());
      final telegram = _Net(chats: [chat('telegram', 't-kev')]), discord = _Net(id: 'discord', name: 'Discord', chats: [chat('discord', 'd-kev')]);
      Inbox.instance = Inbox.of([telegram, discord]);
      final person = ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: MergedChats.instance, chatId: person), app);
      await settle(tester);
      expect(find.text('Telegram · Discord'), findsOneWidget);
      telegram.says(() => telegram.online.add('t-kev'));
      await tester.pump();
      _perf('faces4', 'times the header of one person\'s linked chats said they are on, a frame after they came on', find.text('Telegram · Discord · online').evaluate().length, 'headers', most: 1, least: 1);
      expect(tester.takeException(), isNull);
    });

    for (final inSpace in [false, true]) {
      final where = inSpace ? 'a circle\'s space open' : 'Home open';
      testWidgets('somebody the window does not show comes on, $where', (tester) async {
        final w = await _window(tester, inSpace: inSpace);
        late Map<String, int> built;
        final painted = await _painted(() async {
          built = await _built(() async {
            w.net.says(() => w.net.online.add('somebody else'));
            await tester.pump();
          });
        });
        _perf('faces4', 'widgets built in the app\'s own window as somebody it does not show comes on, $where', _all(built), 'widgets', most: 0);
        _perf('faces4', 'things painted in the app\'s own window as somebody it does not show comes on, $where', painted, 'render objects', most: 0);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('faces5, faces6, faces7: a small animation', () {
    setUp(() => CosmeticArt.instance.reset({}));
    tearDown(() => CosmeticArt.instance.reset());
    const sparks = DressedFace(size: 40, face: SizedBox.square(dimension: 40), cosmetics: Cosmetics(decoration: 'space-station'));

    for (final (what, animation) in <(String, Widget)>[
      ('the typing quill', const TypingQuill(color: Color(0xFF3355AA))),
      ('a spinner', const GhostSpinner()),
      ('a decoration\'s sparks', sparks),
    ]) {
      testWidgets('a second of $what, in a pane beside something still', (tester) async {
        final beside = _Probe();
        await pumpScreen(
          tester,
          await loadSheet(tester),
          Row(children: [
            SizedBox(width: 200, height: 200, child: LayoutBuilder(builder: (_, _) => Center(child: animation))),
            CustomPaint(painter: beside, size: const Size(20, 20)),
          ]),
          AppState(),
        );
        beside.paints = 0;
        // The quill's ticker rests between its steps: that it moves is counted below.
        if (animation is! TypingQuill) expect(tester.binding.transientCallbackCount, 1, reason: 'it moves');
        late Map<String, int> built;
        final painted = await _painted(() async => built = await _built(() => _second(tester)));
        _perf('faces7', 'times what stands beside $what was painted again in 60 frames', beside.paints, 'paints', most: 0);
        _perf('faces7', 'widgets built in 60 frames of $what', _all(built), 'widgets', most: 0);
        _perf('faces7', 'things painted in 60 frames of $what', painted, 'render objects', most: 60 * 3, least: 60);
        await tester.pumpWidget(const SizedBox());
      });
    }

    for (final inSpace in [false, true]) {
      final where = inSpace ? 'in the space that is open' : 'in a conversation of the list, Home open';
      testWidgets('the app\'s own window while someone types, $where', (tester) async {
        final w = await _window(tester, inSpace: inSpace);
        Future<({int built, int painted})> aFrame() async {
          late Map<String, int> built;
          final painted = await _painted(() async => built = await _built(() => _second(tester)));
          return (built: (_all(built) / 60).round(), painted: (painted / 60).round());
        }

        final still = await aFrame();
        Typing.instance.heard(inSpace ? w.room.typingChat : Typing.friendChat('+15551230001'), 'person-1', on: true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.byType(TypingQuill), findsWidgets);
        // The first second of it. In the space the line over the box grows into its place meanwhile ([TypingLine.move]),
        // which lays out the messages above it at each frame; from then on only the quills move.
        final typing = await aFrame(), later = await aFrame();
        final id = inSpace ? 'faces6' : 'faces5';
        _perf('faces5', 'things painted a frame while nobody types, $where', still.painted, 'render objects', most: 0);
        _perf(id, 'things painted a frame in the app\'s own window while someone types $where', typing.painted, 'render objects', most: inSpace ? 70 : 4, least: 1);
        _perf(id, 'widgets built a frame in the app\'s own window while someone types $where', typing.built, 'widgets', most: inSpace ? 14 : 0);
        _perf(id, 'things painted a frame in the app\'s own window as someone types on $where', later.painted, 'render objects', most: 10, least: 1);
        _perf(id, 'widgets built a frame in the app\'s own window as someone types on $where', later.built, 'widgets', most: 0);
        Typing.instance.clear();
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('somebody in the list of conversations comes on, in the app\'s own window', (tester) async {
      final w = await _window(tester, inSpace: false);
      final row = _key('inbox-telegram-42');
      expect(row, findsOneWidget);
      final all = await _painted(() async {
        w.net.says(() => w.net.online.add('42'));
        await tester.pump();
      });
      expect(find.descendant(of: row, matching: _key('presence-online')), findsOneWidget);
      _perf('faces7', 'things painted in the app\'s own window as somebody in its list of conversations comes on, Home open', all, 'render objects', most: 257, least: 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a chat of another network beside the list, as what is on it changes', (tester) async {
      final w = await _window(tester, inSpace: false);
      final now = DateTime.now();
      InboxMessage said(int i) => InboxMessage(id: '$i', text: 'Message $i', date: now.subtract(Duration(minutes: 40 - i)), mine: i.isOdd);
      w.net.said = [for (var i = 0; i < 20; i++) said(i)];
      AppShellState.live!.show(InboxChatScreen(network: w.net, chatId: '42'), showing: 'inbox:telegram:42');
      await settle(tester);
      await settle(tester);
      expect(find.textContaining('Message 19', findRichText: true), findsWidgets);
      // The line between the list and the page beside it is painted with the window's own layer, and only with it.
      final line = tester.renderObject(find.descendant(of: _key('shell-rule'), matching: find.byType(ColoredBox)));
      Future<void> count(String what, FutureOr<void> Function() change, {required int most}) async {
        final times = await _painted(() async {
          await change();
          await tester.pump();
        }, which: (thing) => identical(thing, line));
        _perf('faces7', 'times the window\'s own layer was painted again $what, a chat of another network open beside the list', times, 'paints', most: most);
        await settle(tester);
      }

      await count('as a message comes', () {
        w.net.said = [...w.net.said, said(20)];
        w.net.notifyChat('42');
      }, most: 0);
      expect(find.textContaining('Message 20', findRichText: true), findsWidgets);
      await count('as its person comes on', () => w.net.says(() => w.net.online.add('42')), most: 0);
      expect(find.text('Telegram · online'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the panes keep their places at every width', (tester) async {
      await _window(tester, inSpace: true);
      final places = <String>[];
      for (final width in [400.0, 900.0, 1400.0]) {
        tester.view.physicalSize = Size(width, 900) * 2;
        await settle(tester);
        for (final (what, at) in [('conversations', find.byType(ConversationsScreen)), ('circle', find.byType(CircleList)), ('chat', find.byType(HangoutChat))]) {
          if (at.evaluate().isEmpty) continue;
          places.add('${width.round()}|$what|${tester.getRect(at.first)}|${MediaQuery.sizeOf(tester.element(at.first))}');
        }
        // Whether everything fits a window this narrow is not asked here.
        tester.takeException();
      }
      // As they were with no layer of their own.
      expect(places, [
        '400|chat|Rect.fromLTRB(0.0, 57.0, 400.0, 900.0)|Size(400.0, 900.0)',
        '900|circle|Rect.fromLTRB(67.8, 0.0, 380.8, 900.0)|Size(313.0, 900.0)',
        '900|chat|Rect.fromLTRB(381.8, 57.0, 900.0, 900.0)|Size(518.2, 900.0)',
        '1400|circle|Rect.fromLTRB(74.0, 0.0, 387.0, 900.0)|Size(313.0, 900.0)',
        '1400|chat|Rect.fromLTRB(388.0, 57.0, 1131.0, 900.0)|Size(743.0, 900.0)',
      ]);
    });

    /// Both of [forms], begun together, as pictures at each of [moments] from their first frame: the one as it was, and
    /// the one as it is.
    Future<List<(Uint8List, Uint8List)>> pictures(WidgetTester tester, Widget was, Widget now, List<Duration> moments, {TextDirection direction = TextDirection.ltr}) async {
      final sheet = await loadSheet(tester);
      const keys = [ValueKey('was'), ValueKey('now')];
      Widget host(Widget was, Widget now) => Directionality(
            textDirection: direction,
            child: MediaQuery(
              data: const MediaQueryData(devicePixelRatio: 2),
              child: GlacierTheme(
                sheet: sheet,
                attrs: {'theme': 'light', ...ghostAttrs(AppState(), 'desktop')},
                child: Center(
                  child: Row(mainAxisSize: MainAxisSize.min, textDirection: TextDirection.ltr, children: [
                    for (final (i, form) in [was, now].indexed) RepaintBoundary(key: keys[i], child: Padding(padding: const EdgeInsets.all(20), child: form)),
                  ]),
                ),
              ),
            ),
          );
      await tester.pumpWidget(host(was, now));
      final out = <(Uint8List, Uint8List)>[];
      var at = Duration.zero;
      for (final moment in moments) {
        if (moment > at) await tester.pump(moment - at);
        at = moment;
        final two = <Uint8List>[];
        await tester.runAsync(() async {
          for (final key in keys) {
            final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(key)).toImage(pixelRatio: 2);
            two.add((await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List());
            image.dispose();
          }
        });
        out.add((two.first, two.last));
      }
      await tester.pumpWidget(const SizedBox());
      return out;
    }

    void same(List<(Uint8List, Uint8List)> pictures) {
      for (final (i, (was, now)) in pictures.indexed) {
        expect(listEquals(was, now), isTrue, reason: 'picture $i is what it was');
        if (i > 0) expect(listEquals(was, pictures[i - 1].$1), isFalse, reason: 'picture $i is another than the one before');
      }
    }

    // A beat's start, half way through the stroke, the stroke done, and the quill on its way back.
    final beat = [for (final part in [0, .34, .68, .9]) TypingQuill.beat * part];
    for (final direction in TextDirection.values) {
      testWidgets('the quill is drawn as it was at every step (${direction.name})', (tester) async {
        const ink = Color(0xFF3355AA);
        same(await pictures(tester, _quillAsItWas(ink), const TypingQuill(color: ink), beat, direction: direction));
      });
    }

    testWidgets('the spinner is drawn as it was at every step', (tester) async {
      for (final size in [22.0, 17.0, 40.0]) {
        same(await pictures(tester, _spinnerAsItWas(size), GhostSpinner(size: size), const [Duration.zero, Duration(milliseconds: 90), Duration(milliseconds: 333), Duration(milliseconds: 450), Duration(milliseconds: 800)]));
      }
    });

    testWidgets('a decoration\'s sparks are drawn as they were at every step', (tester) async {
      final piece = CosmeticCatalog.find(CosmeticKind.decoration, 'space-station')!;
      same(await pictures(tester, _sparksAsTheyWere(piece, 40), sparks, const [Duration.zero, Duration(milliseconds: 700), Duration(seconds: 3), Duration(milliseconds: 8100)]));
    });

    testWidgets('with motion off each stands still, and is drawn again in another colour', (tester) async {
      final sheet = await loadSheet(tester), app = AppState()..setMotion('off');
      late StateSetter paint;
      var ink = const Color(0xFF3355AA);
      var size = 22.0;
      await pumpScreen(tester, sheet, StatefulBuilder(builder: (context, again) {
        paint = again;
        return Row(children: [RepaintBoundary(key: const ValueKey('shot'), child: TypingQuill(color: ink)), GhostSpinner(size: size), sparks]);
      }), app);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      QuillPainter quill() => tester.widget<CustomPaint>(find.descendant(of: find.byType(TypingQuill), matching: find.byType(CustomPaint))).painter! as QuillPainter;
      expect(quill().progress, QuillPainter.rest);
      Future<Uint8List> shot() async => (await tester.runAsync(() async {
            final image = await tester.renderObject<RenderRepaintBoundary>(_key('shot')).toImage(pixelRatio: 2);
            final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
            image.dispose();
            return bytes;
          }))!;
      final blue = await shot();
      paint(() => ink = const Color(0xFFCC4422));
      await tester.pump();
      expect(quill().color, ink);
      expect(listEquals(await shot(), blue), isFalse);
      paint(() => size = 30);
      await tester.pump();
      expect(tester.getSize(find.byType(GhostSpinner)), const Size.square(30));
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });

  group('faces9: members\' faces', () {
    late Buddies buddies;
    setUp(() {
      buddies = Buddies(_NoPort());
      Buddies.instance = buddies;
    });
    tearDown(() {
      Buddies.instance = null;
      for (var i = 0; i < 40; i++) {
        ProfilePictures.instance.keep('p$i', '');
        ProfilePictures.instance.keep('z$i', '');
      }
    });

    for (final inRoom in [false, true]) {
      testWidgets('30 members ${inRoom ? 'in one of the circle\'s spaces' : 'who are nowhere now'}: others\' pictures, notices, and their own', (tester) async {
        final h = await SpaceHarness.load(tester);
        await tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null));
        addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
        final room = inRoom ? h.room() : null;
        final members = [CirclePerson(id: room?.me ?? 'me', name: 'Me', me: true, room: room), for (var i = 1; i < 30; i++) CirclePerson(id: 'p$i', name: 'Person $i', room: room)];
        await pumpScreen(tester, h.sheet, Wrap(children: [for (final p in members) CircleMemberFace(key: ValueKey(p.id), person: p, size: 32)]), AppState());
        expect(find.byType(CircleMemberFace), findsNWidgets(30));
        final who = inRoom ? 'in a space' : 'who are nowhere now';

        /// How many faces are drawn again for [change] and the two frames after it.
        Future<int> drawn(void Function() change) async => (await _built(() async {
              change();
              await tester.pump();
              await tester.pump();
            }))['RippleAvatar'] ?? 0;
        Finder picture(String id) => find.descendant(of: _key(id), matching: find.byType(Image));

        var faces = 0;
        for (var i = 0; i < 30; i++) {
          faces += await drawn(() => ProfilePictures.instance.keep('z$i', _picture(i)));
        }
        _perf('faces9', 'faces of 30 members $who drawn again as 30 others\' pictures come', faces, 'faces', most: 0);
        faces = 0;
        for (var i = 0; i < 10; i++) {
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          faces += await drawn(buddies.notifyListeners);
          faces += await drawn(() => Me.instance.setPicture(null));
        }
        _perf('faces9', 'faces of 30 members $who drawn again for ten notices each of the friends and of oneself, no picture changed', faces, 'faces', most: 0);

        // Each one's own picture is on their face, another in its place, and gone again.
        faces = await drawn(() => ProfilePictures.instance.keep('p3', _pictureA));
        _perf('faces9', 'faces of 30 members $who drawn again as one of theirs comes', faces, 'faces', most: 1, least: 1);
        expect(picture('p3'), findsOneWidget);
        expect(find.byType(Image), findsOneWidget);
        ImageProvider shown(String id) {
          final image = tester.widget<Image>(picture(id)).image;
          return image is ResizeImage ? image.imageProvider : image;
        }

        final first = (shown('p3') as MemoryImage).bytes;
        await drawn(() => ProfilePictures.instance.keep('p3', _pictureB));
        expect((shown('p3') as MemoryImage).bytes, isNot(equals(first)));
        await drawn(() => ProfilePictures.instance.keep('p3', ''));
        expect(find.byType(Image), findsNothing);
        // A friend's, as they sent it, and as they take it away.
        const maya = Buddy(username: 'maya', id: 'p4', key: 'k', name: 'Maya', picture: _pictureA);
        faces = await drawn(() {
          buddies.all = [maya];
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          buddies.notifyListeners();
        });
        _perf('faces9', 'faces of 30 members $who drawn again as a friend among them sends their picture', faces, 'faces', most: 1, least: 1);
        expect(picture('p4'), findsOneWidget);
        await drawn(() {
          buddies.all = [maya.copyWith(picture: '')];
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          buddies.notifyListeners();
        });
        expect(find.byType(Image), findsNothing);
        // One's own: the picture, and the name its letter is of.
        final me = members.first.id;
        faces = await drawn(() => Me.instance.setPicture(const ProfilePicture(sharp: _pictureA, small: _pictureA)));
        _perf('faces9', 'faces of 30 members $who drawn again as one\'s own picture changes', faces, 'faces', most: 1, least: 1);
        expect(picture(me), findsOneWidget);
        await drawn(() => Me.instance.setPicture(null));
        expect(find.descendant(of: _key(me), matching: find.text('Y')), findsOneWidget, reason: 'You');
        faces = await drawn(() => Me.instance.setProfile(displayName: 'Ada'));
        expect(find.descendant(of: _key(me), matching: find.text('A')), findsOneWidget);
        _perf('faces9', 'faces of 30 members $who drawn again as one\'s own name changes', faces, 'faces', most: 1, least: 1);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a picture they say they have is asked for again at each look until it comes', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = h.room();
      await pumpScreen(tester, h.sheet, Center(child: CircleMemberFace(person: CirclePerson(id: 'p5', name: 'Person 5', room: room), size: 32)), AppState());
      expect(find.byType(Image), findsNothing);
      // They come in and say which picture they have: noticed at the next news of a picture, and drawn as it comes.
      room.present['p5'] = HangoutPerson('p5', name: 'Person 5', pictureHash: ProfilePictures.hashOf(_pictureB));
      ProfilePictures.instance.keep('z1', _picture(1));
      await tester.pump();
      await tester.pump();
      expect(find.byType(Image), findsNothing);
      ProfilePictures.instance.keep('p5', _pictureB);
      await tester.pump();
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);
      // The asking of them is given up after a while.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('30 uploads in a Files space, as others\' pictures come and as one of theirs does', (tester) async {
      ListPhone(const []).install();
      const space = VoiceChannel(seed: '9191919191919191919191919191919191919191919191919191919191919191', name: 'Drop box', kind: SpaceKind.files);
      final dir = Directory.systemTemp.createTempSync('uplink-faces-files');
      final store = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: dir);
      final now = DateTime.now(), noon = DateTime(now.year, now.month, now.day, 12).millisecondsSinceEpoch;
      store.put(space, [
        for (var i = 0; i < 30; i++)
          SpaceFile(id: '$i'.padLeft(32, '0'), name: 'file $i.pdf', size: 24, mime: 'application/pdf', sha: '', key: Uint8List(32), prefix: Uint8List(8), by: 'p$i', byName: 'Person $i', at: noon - i * 1000),
      ]);
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: space, store: store), AppState()..set('files_view', 'activity'), size: const Size(1100, 5200));
      await settle(tester);
      int faces() => find.descendant(of: _key('files-activity'), matching: find.byType(Avatar)).evaluate().length;
      final shown = faces();
      expect(shown, greaterThanOrEqualTo(20));
      Future<int> drawn(void Function() change) async => (await _built(() async {
            change();
            await tester.pump();
            await tester.pump();
          }))['Avatar'] ?? 0;
      var again = 0;
      for (var i = 0; i < 30; i++) {
        again += await drawn(() => ProfilePictures.instance.keep('z$i', _picture(i)));
      }
      _perf('faces9', 'faces beside $shown uploads drawn again as 30 others\' pictures come', again, 'faces', most: 0);
      await drawn(() => ProfilePictures.instance.keep('p3', _pictureA));
      expect(faces(), shown - 1, reason: 'their picture in its place');
      await drawn(() => ProfilePictures.instance.keep('p3', ''));
      expect(faces(), shown);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await store.clear();
      dir.deleteSync(recursive: true);
    });
  });

  group('faces10: who is in a call, listed under its space', () {
    tearDown(() => Voice.instance.session = null);

    /// A call of twelve (this person first, Person 5 muted) listed under its space, with the music played to it.
    Future<({FakeMedia media, void Function(int people) among})> call(WidgetTester tester) async {
      ListPhone(const []).install();
      final circle = _circle('6', 'Night Owls', [('Lounge', SpaceKind.voice)]), channel = circle.channels.single;
      final media = FakeMedia();
      final session = VoiceSession(channel: channel, route: FakeRoute(FakeHub(), NetKeys.generate().id), media: media, name: 'Me');
      for (var i = 1; i < 12; i++) {
        session.members['p$i'] = VoiceMember('p$i', name: 'Person $i', muted: i == 5);
      }
      Voice.instance.session = session;
      late StateSetter again;
      var from = 1;
      await pumpScreen(
        tester,
        await loadSheet(tester),
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 300,
            child: StatefulBuilder(builder: (context, set) {
              again = set;
              return CircleVoicePeople(
                onPress: () {},
                space: CircleSpaceView(
                  space: circle.manifest.spaces.single,
                  channel: channel,
                  here: true,
                  inVoice: [for (var i = from; i < 12; i++) 'Person $i'],
                  people: [const CircleVoicePerson(id: 'me', name: 'Me'), for (var i = from; i < 12; i++) CircleVoicePerson(id: 'p$i', name: 'Person $i')],
                  music: (song: 'Nightcall', cover: null),
                ),
              );
            }),
          ),
        ),
        AppState(),
        platform: 'desktop',
        size: const Size(700, 900),
      );
      return (media: media, among: (int n) => again(() => from = n));
    }

    Color? ink(WidgetTester tester, String name) => tester.widget<Text>(find.text(name)).style!.color;
    double ring(WidgetTester tester, String row) => tester.widget<RippleAvatar>(find.descendant(of: _key(row), matching: find.byType(RippleAvatar))).level;
    const under = 'circle-voice-';

    testWidgets('one of twelve speaks', (tester) async {
      final c = await call(tester);
      expect(find.byType(RippleAvatar), findsNWidgets(13), reason: 'the twelve, and the music');
      c.media.levels.value = const {'p3': .5};
      await tester.pump();
      for (final (what, levels, moved) in [
        ('as one person\'s voice moves', const {'p3': .6}, 1),
        ('for a reading in which nobody\'s voice moved', const {'p3': .6}, 0),
      ]) {
        final built = await _built(() async {
          c.media.levels.value = Map.of(levels);
          await tester.pump();
        });
        _perf('faces10', 'faces built again in the list of a call of 12 $what', built['RippleAvatar'] ?? 0, 'faces', most: moved, least: moved);
        _perf('faces10', 'rows built again in the list of a call of 12 $what', built['MenuTarget'] ?? 0, 'rows', most: 0);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('whoever talks is marked, and nobody else', (tester) async {
      final c = await call(tester);
      final prefix = (tester.widget<SidebarVoicePeople>(find.byType(SidebarVoicePeople))).prefix;
      expect(prefix, startsWith(under));
      final quiet = ink(tester, 'Person 3');
      Future<void> hears(Map<String, double> levels) async {
        c.media.levels.value = levels;
        await tester.pump();
      }

      Finder mark(String id, String label) => find.descendant(of: _key('$prefix-$id'), matching: _says(label));
      await hears(const {'p3': .5, 'p5': .9, SpotifyMusic.levelId: .3});
      expect(ink(tester, 'Person 3'), isNot(quiet));
      expect(ring(tester, '$prefix-p3'), .5);
      expect(ring(tester, '$prefix-p5'), 0, reason: 'muted');
      expect(ink(tester, 'Person 5'), quiet);
      expect(ring(tester, '$prefix-music'), .3);
      expect(ring(tester, '$prefix-me'), 0);
      final speaking = mark('p3', 'Speaking');
      expect(speaking, findsOneWidget);
      final name = tester.getSize(find.text('Person 4'));
      expect(mark('p4', 'Speaking'), findsNothing);
      // Down to just under what counts as talking, and just over it.
      await hears(const {'p3': .039, 'p4': .041});
      expect(ink(tester, 'Person 3'), quiet);
      expect(speaking, findsNothing);
      expect(ink(tester, 'Person 4'), isNot(quiet));
      expect(mark('p4', 'Speaking'), findsOneWidget);
      expect(tester.getSize(find.text('Person 4')), name, reason: 'its room was kept');
      expect(ring(tester, '$prefix-music'), 0);
      await hears(const {'p3': .041, 'p4': .039});
      expect(ink(tester, 'Person 3'), isNot(quiet));
      expect(ink(tester, 'Person 4'), quiet);
      // The two over them gone: each row is still its own person's.
      c.among(3);
      await tester.pump();
      expect(ring(tester, '$prefix-p3'), .041);
      await hears(const {'p4': .7});
      expect(ring(tester, '$prefix-p4'), .7);
      expect(ring(tester, '$prefix-p3'), 0);
      // One's own voice.
      await hears(const {'me': .4});
      expect(ring(tester, '$prefix-me'), .4);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('someone who is said to speak, with no reading of how loud', (tester) async {
      ListPhone(const []).install();
      final media = FakeMedia();
      final session = VoiceSession(channel: VoiceChannel.make('Lounge'), route: FakeRoute(FakeHub(), 'me'), media: media, name: 'Me');
      final sheet = await loadSheet(tester);
      SidebarVoicePerson person(String id, {bool speaking = false, bool muted = false}) =>
          SidebarVoicePerson(id: id, levelId: id, name: 'Name $id', picture: const SizedBox(), speaking: speaking, muted: muted);
      for (final at in [null, session]) {
        await pumpScreen(tester, sheet, SidebarVoicePeople(key: ValueKey(at == null), prefix: 'x', total: 3, session: at, people: [person('a', speaking: true), person('b'), person('c', speaking: true, muted: true)]), AppState(), platform: 'desktop');
        expect([for (final id in ['a', 'b', 'c']) ring(tester, 'x-$id')], [1, 0, 0]);
        expect(ink(tester, 'Name a'), isNot(ink(tester, 'Name b')));
      }
      // A reading there is goes before what is said.
      media.levels.value = const {'a': .02, 'b': .5};
      await tester.pump();
      expect([for (final id in ['a', 'b', 'c']) ring(tester, 'x-$id')], [.02, .5, 0]);
      media.levels.value = const {};
      await tester.pump();
      expect([for (final id in ['a', 'b', 'c']) ring(tester, 'x-$id')], [1, 0, 0]);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('faces8: the usage watch and a changed choice', () {
    final analytics = Analytics.instance;
    final sent = <Map>[];
    late AppState app;
    setUp(() {
      ListPhone(const []).install();
      sent.clear();
      app = AppState()..setFlag(Analytics.shareKey, true);
      analytics.useForTest(app);
      analytics.sendWith = (_, body) async => sent.addAll(((jsonDecode(body) as Map)['batch'] as List).cast<Map>());
    });
    /// Nothing more is counted, and nothing waits to be sent.
    void still() => analytics.useForTest(AppState()..setFlag(Analytics.shareKey, false));
    tearDown(() {
      still();
      analytics.sendWith = null;
    });

    NavigatorState navigator(WidgetTester tester) => tester.state<NavigatorState>(find.byType(Navigator).first);

    /// A choice changed: whether the app's navigator is given other watchers for it.
    Future<int> others(WidgetTester tester, AppState state) async {
      final before = navigator(tester).widget.observers;
      expect(before.whereType<AnalyticsWatch>(), hasLength(1));
      state.set('probe', '${DateTime.now().microsecondsSinceEpoch}');
      await tester.pump();
      return identical(navigator(tester).widget.observers, before) ? 0 : 1;
    }

    for (final early in [false, true]) {
      testWidgets('a menu opened ${early ? 'before' : 'after'} a choice is changed, over an open page, and closed', (tester) async {
        await tester.pumpWidget(GhostMessagingApp(sheet: await loadSheet(tester), state: app, home: const UsageScreen('frame', child: SizedBox.expand())));
        await settle(tester);
        unawaited(navigator(tester).push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const _Page('circle/settings/overview'))));
        await settle(tester);
        expect(analytics.pageOn(UsageLayer.app), 'circle/settings/overview');
        await analytics.flush();
        sent.clear();
        final menu = PageRouteBuilder<void>(opaque: false, pageBuilder: (_, _, _) => const _Page('menu'));
        if (early) {
          unawaited(navigator(tester).push(menu));
          await settle(tester);
        }
        final lists = await others(tester, app);
        if (!early) {
          unawaited(navigator(tester).push(menu));
          await settle(tester);
          _perf('faces8', 'lists of watchers given to the phone app\'s navigator for one changed choice', lists, 'lists', most: 0);
        }
        navigator(tester).pop();
        await settle(tester);
        await analytics.flush();
        final said = [for (final e in sent) if (e['event'] == r'$screen') '${(e['properties'] as Map)[r'$screen_name']}'];
        _perf('faces8', 'pages counted as opened that nobody opened, a menu opened ${early ? 'before' : 'after'} a choice was changed and closed', said.length, 'pages', most: 0);
        _perf('faces8', 'open pages forgotten, a menu opened ${early ? 'before' : 'after'} a choice was changed and closed', analytics.pageOn(UsageLayer.app) == 'circle/settings/overview' ? 0 : 1, 'pages', most: 0);
        // The page itself closed: the app's first page is in front again.
        navigator(tester).pop();
        await settle(tester);
        expect(analytics.pageOn(UsageLayer.app), 'frame');
        await tester.pumpWidget(const SizedBox());
        still();
        await tester.pump(const Duration(seconds: 2));
      });
    }

    testWidgets('on a computer', (tester) async {
      still();
      tester.view.physicalSize = const Size(2200, 1480);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync('uplink-faces');
      final sheet = await loadSheet(tester);
      late final StandaloneCalls own;
      await tester.runAsync(() => (own = StandaloneCalls(Directory('${dir.path}/standalone'), keychain: false)).load());
      final calls = Sms.calls;
      Sms.calls = own;
      Sms.standalone = true;
      await tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null));
      addTearDown(() {
        Sms.calls = calls;
        Sms.standalone = false;
        Sms.phoneTexts = false;
        DeskTitleBar.setup.value = false;
        dir.deleteSync(recursive: true);
      });
      final store = DeskStore(dir, keychain: false), link = PhoneLink(store: _NoPhone(), name: 'Test Mac', app: '0.9.3');
      await tester.pumpWidget(DesktopApp(sheet: sheet, state: app, link: link, calls: LinkCalls(link, store), store: store, relaunch: () async {}));
      await settle(tester);
      _perf('faces8', 'lists of watchers given to the computer app\'s navigator for one changed choice', await others(tester, app), 'lists', most: 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('in a browser', (tester) async {
      still();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/system'), (_) async => null);
      final accents = (await tester.runAsync(AccentSheets.load))!, wasWide = Sms.browserWide;
      installSettingsStyles(accents.base);
      ChatNotice.after = Duration.zero;
      addTearDown(() {
        Sms.browserWide = wasWide;
        ChatNotice.resetTiming();
      });
      await tester.pumpWidget(WebApp(state: app, accents: accents));
      await tester.pump();
      _perf('faces8', 'lists of watchers given to the web app\'s navigator for one changed choice', await others(tester, app), 'lists', most: 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
