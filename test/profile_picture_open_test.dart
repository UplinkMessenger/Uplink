import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/games/game_activity.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/packet.dart' show Envelope;
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/ui/chat_settings.dart';
import 'package:ghost_messaging/ui/contacts.dart';
import 'package:ghost_messaging/ui/inbox_ui.dart';
import 'package:ghost_messaging/ui/profile_card.dart';
import 'package:ghost_messaging/ui/thread.dart';
import 'package:ghost_messaging/voice/hangout.dart' show HangoutRoom;
import 'package:glacier/glacier.dart' show GlacierContext;
import 'package:image/image.dart' as img;

import 'support/list_harness.dart';
import 'support/space_call_harness.dart' show SpaceHarness;

/// A press on someone's picture opens their profile, with what they are doing, and a press on the picture there shows it
/// large (GMFB-170, @davidb, 0.13.59 in a browser: "When clicking on a users profile picture, would be nice to view their
/// activity and expand their profile picture. (i.e. how discord does.)").
/// Pictures: build/profile-picture/*.png (--update-goldens).

/// Friends kept nowhere and reached by nothing: the test says who they are.
class _NoBuddies implements BuddiesPort {
  @override
  Future<({String id, String key})> me() async => (id: 'me', key: '');
  @override
  String? get username => 'me';
  @override
  String get displayName => 'Me';
  @override
  String get bio => '';
  @override
  Future<({String id, String key})?> whois(String username) async => null;
  @override
  Future<void> keep(String json) async {}
  @override
  Future<String> kept() async => '[]';
  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async => false;
  @override
  Stream<({String from, Envelope envelope})> get received => const Stream.empty();
  @override
  Stream<({String from, Envelope envelope})> get greetings => const Stream.empty();
}

/// A network that says something of its people, with a chat with one person and a group.
class _Net extends InboxNetwork {
  _Net(this.avatar);
  final String? avatar;
  @override
  String get id => 'telegram';
  @override
  String get name => 'Telegram';
  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => '@matt';
  @override
  List<InboxChat> get chats => [
        InboxChat(network: id, id: '7', title: 'Theo Park', date: DateTime(2026, 12, 1), avatar: avatar),
        InboxChat(network: id, id: '-8', title: 'Climbing', date: DateTime(2026, 12, 1), group: true),
      ];
  @override
  List<InboxMessage> messagesOf(String chatId) => [InboxMessage(id: '1', text: 'Hello', date: DateTime(2026, 12, 1), mine: false, sender: 'Theo Park', senderId: '7')];
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  bool get hasProfiles => true;
  @override
  Future<InboxProfile?> profileOf({String user = '', String username = ''}) async => InboxProfile(network: id, id: user, name: 'Theo Park', bio: 'On the wall', avatar: avatar);
  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
}

Finder _key(String k) => find.byKey(ValueKey(k));
final _card = _key('profile-face'), _press = _key('profile-face-open'), _large = _key('picture-overlay');

/// A picture as Uplink keeps one: a square JPEG in base64.
String _picture() {
  final p = img.Image(width: 128, height: 128);
  for (final x in p) {
    x.setRgb(220 - x.y, 90 + x.x ~/ 2, 60 + x.y);
  }
  img.fillCircle(p, x: 64, y: 54, radius: 26, color: img.ColorRgb8(250, 230, 200));
  img.fillCircle(p, x: 64, y: 130, radius: 46, color: img.ColorRgb8(40, 60, 120));
  return base64Encode(img.encodeJpg(p, quality: 90));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final maya = KeysSigner(NetKeys.generate());
  final picture = _picture();
  late SpaceHarness h;

  Buddy someone({String state = 'yes', bool pictured = true}) => Buddy(username: 'maya', id: maya.id, key: base64Encode(maya.publicKey), name: 'Maya Chen', state: state, status: 'Back at four', picture: pictured ? picture : '');
  void friends(List<Buddy> all) => Buddies.instance = Buddies(_NoBuddies())..all = all;

  setUp(() {
    ListPhone(const []).install();
    GameActivities.instance = GameActivities()..heard(maya.id, GameActivity('Hades', DateTime.now().subtract(const Duration(minutes: 25))).toJson());
  });
  tearDown(() {
    Buddies.instance = null;
    Inbox.instance = null;
    GameActivities.instance = GameActivities();
  });

  Future<void> show(WidgetTester tester, Widget page, {Size size = const Size(412, 892), TextDirection? direction}) async {
    h = await SpaceHarness.load(tester);
    ListPhone(const []).install();
    await pumpScreen(tester, h.sheet, page, AppState(), size: size, direction: direction);
    await settle(tester);
  }

  /// A page with a button that opens [who]'s card.
  Widget opens(ProfileSubject Function() who) => Builder(builder: (context) => GestureDetector(onTap: () => showProfile(context, who()), child: const Text('open')));

  const thread = ThreadScreen(thread: 51, people: [Person(address: '@maya', name: 'Maya Chen')]);

  testWidgets('Graphite keeps the face on the panorama, the chat above the DM and secondary actions in More', (tester) async {
    friends([Buddy(username: 'maya', id: maya.id, key: '', name: 'Maya Chen', picture: picture,
        bio: 'Designing the desktop app. Usually out on a trail on Sundays.')]);
    GameActivities.instance = GameActivities();
    var mentioned = false;
    await pumpScreen(tester, (await SpaceHarness.load(tester)).sheet,
        Center(child: opens(() => ProfileSubject.ghost(id: maya.id, onMention: () => mentioned = true))),
        AppState(), size: const Size(600, 520), platform: 'desktop', theme: 'dark');
    await tester.tap(find.text('open'));
    await settle(tester);
    final banner = tester.getRect(_key('profile-banner'));
    final face = tester.getRect(_card);
    expect(banner.contains(face.topLeft) && banner.contains(face.bottomRight), isTrue);
    expect(banner.contains(tester.getCenter(_key('profile-name'))), isTrue);
    // Cut to the corners of its border, a popover's own (Matt, 2026-12-18: "rounded too much").
    final corners = BorderRadius.circular(tester.element(_card).tokens.radius('lg'));
    expect(tester.widget<ClipRRect>(find.ancestor(of: _key('profile-content'), matching: find.byType(ClipRRect)).first).borderRadius, corners);
    expect(find.ancestor(of: _key('profile-content'), matching: find.byWidgetPredicate((w) => w is Container && switch (w.foregroundDecoration) {
      BoxDecoration(:final border?, :final borderRadius) => border.top.width > 0 && borderRadius == corners,
      _ => false,
    })), findsOneWidget);
    expect(_key('profile-copy'), findsOneWidget);
    expect(find.text('Open chat'), findsOneWidget);
    final primary = tester.getRect(_key('profile-primary')), dm = tester.getRect(_key('profile-dm'));
    expect(primary.bottom, lessThan(dm.top));
    expect(primary.width, closeTo(dm.width, 1));
    expect(find.text('Mention Maya Chen'), findsNothing);
    if (autoUpdateGoldenFiles) {
      await tester.runAsync(() => precacheImage(const ResizeImage(AssetImage('assets/art/profile-panorama.webp'), width: 960), tester.element(_card)));
      await settle(tester);
      await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/profile_study/panorama.png'));
    }
    await tester.tap(_key('profile-more'));
    await settle(tester);
    expect(find.text('Report @maya'), findsOneWidget);
    expect(find.text('Block'), findsOneWidget);
    await tester.tap(find.text('Mention Maya Chen'));
    await settle(tester);
    expect(mentioned, isTrue);
    expect(_card, findsNothing);
  });

  testWidgets('Graphite fits the equipped plate and custom banner in a short window without offering a blocked DM', (tester) async {
    friends([Buddy(username: 'maya', id: maya.id, key: '', name: 'Maya Chen', state: 'blocked', banner: picture,
        cosmetics: const Cosmetics(nameplate: 'galaxy-5-prismatic-uplink'))]);
    await pumpScreen(tester, (await SpaceHarness.load(tester)).sheet, Center(child: opens(() => ProfileSubject.ghost(id: maya.id))),
        AppState(), size: const Size(325, 300), platform: 'desktop', theme: 'dark', direction: TextDirection.rtl);
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(_key('profile-plate'), findsOneWidget);
    expect(_key('banner-own'), findsOneWidget);
    expect(_key('profile-primary'), findsNothing);
    expect(_key('profile-dm'), findsNothing);
    expect(_press, findsNothing);
    await tester.tap(_key('profile-more'));
    await settle(tester);
    expect(find.text('Unblock'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(_card, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(_card, findsNothing);
  });

  testWidgets('in a chat with a friend: their face opens their card with what they play, their picture there opens large, and Escape closes one at a time', (tester) async {
    friends([someone()]);
    await show(tester, thread);
    await tester.tap(_key('face-@maya'));
    await settle(tester);
    expect(_card, findsOneWidget);
    expect(find.text('Playing Hades · 25 min'), findsOneWidget);
    expect(find.text('Back at four'), findsOneWidget);
    await tester.runAsync(() => precacheImage(MemoryImage(base64Decode(picture)), tester.element(_card)));
    await settle(tester);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/profile-picture/card.png'));

    await tester.tap(_press);
    await settle(tester);
    expect(_large, findsOneWidget);
    expect(find.descendant(of: find.byType(Navigator).first, matching: find.text('Maya Chen')), findsWidgets);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(tester);
    final big = tester.getSize(find.descendant(of: _large, matching: find.byType(Image)));
    expect(big.shortestSide, greaterThan(300), reason: 'a picture kept at 128 across is drawn large all the same');
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/profile-picture/large.png'));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(_large, findsNothing);
    expect(_card, findsOneWidget, reason: 'the card is still there under the picture');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(_card, findsNothing);
    expect(find.byType(ThreadScreen), findsOneWidget);
  });

  testWidgets('a press outside closes the picture, then the card; so does back', (tester) async {
    friends([someone()]);
    await show(tester, opens(() => ProfileSubject.ghost(id: maya.id)));
    for (final back in [false, true]) {
      Future<void> close() async {
        back ? await tester.binding.handlePopRoute() : await tester.tapAt(const Offset(200, 60));
        await settle(tester);
      }

      await tester.tap(find.text('open'));
      await settle(tester);
      await tester.tap(_press);
      await settle(tester);
      expect(_large, findsOneWidget);
      await close();
      expect(_large, findsNothing);
      expect(_card, findsOneWidget);
      await close();
      expect(_card, findsNothing);
    }
  });

  testWidgets('what they are doing follows along while the card is open', (tester) async {
    friends([someone()]);
    await show(tester, opens(() => ProfileSubject.ghost(id: maya.id)));
    await tester.tap(find.text('open'));
    await settle(tester);
    GameActivities.instance.heard(maya.id, GameActivity.song('Teardrop', artist: 'Massive Attack').toJson());
    await settle(tester);
    expect(find.textContaining('Hades'), findsNothing);
    expect(_key('activity-song'), findsOneWidget);
    GameActivities.instance.heard(maya.id, null);
    await settle(tester);
    expect(_key('activity-song'), findsNothing);
  });

  testWidgets('with no picture the card opens and its letter is no button', (tester) async {
    friends([someone(pictured: false)]);
    await show(tester, thread);
    await tester.tap(_key('face-@maya'));
    await settle(tester);
    expect(_card, findsOneWidget);
    expect(_press, findsNothing);
    await tester.tap(_card);
    await settle(tester);
    expect(_large, findsNothing);
  });

  testWidgets('someone blocked, or who only asked to be friends: their picture is no larger than before, and their face opens nothing new', (tester) async {
    for (final state in ['blocked', 'invited', 'asked']) {
      friends([someone(state: state)]);
      expect(subjectOfAddress('@maya'), isNull);
      await show(tester, opens(() => ProfileSubject.ghost(id: maya.id)));
      await tester.tap(find.text('open'));
      await settle(tester);
      expect(_card, findsOneWidget);
      expect(_press, findsNothing, reason: state);
      await tester.tapAt(const Offset(200, 10));
      await settle(tester);
    }
    // In a space they share, whose chat draws the picture already, one who only asked opens as anyone there does; one
    // blocked still doesn't.
    for (final (state, may) in [('invited', true), ('blocked', false)]) {
      friends([someone(state: state)]);
      HangoutRoom? room;
      await show(tester, opens(() => ProfileSubject.ghost(id: maya.id, room: room ??= h.room())));
      await tester.tap(find.text('open'));
      await settle(tester);
      expect(_press, may ? findsOneWidget : findsNothing, reason: state);
      await tester.tapAt(const Offset(200, 10));
      await settle(tester);
    }
  });

  testWidgets('in Contacts and the conversation\'s settings a friend\'s face opens their card', (tester) async {
    friends([someone()]);
    for (final page in [const ContactsScreen(), const ChatSettingsScreen(thread: 51, people: [Person(address: '@maya', name: 'Maya Chen')])]) {
      await show(tester, page);
      await tester.tap(_key('face-@maya'));
      await settle(tester);
      expect(_card, findsOneWidget, reason: '$page');
      expect(find.text('Playing Hades · 25 min'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
    }
  });

  testWidgets('a number\'s face, with no profile to open, is the header\'s own press as before', (tester) async {
    friends([someone()]);
    expect(subjectOfAddress('+15551230042'), isNull);
    expect(subjectOfAddress(''), isNull);
    await show(tester, const ThreadScreen(thread: 52, people: [Person(address: '+15551230042', name: 'Dad')]));
    expect(_key('face-+15551230042'), findsNothing);
  });

  testWidgets('a Telegram chat with one person: their face opens their card and the picture Telegram gave opens large; a group\'s does not', (tester) async {
    final file = File('${Directory.systemTemp.createTempSync('face-').path}/theo.jpg')..writeAsBytesSync(base64Decode(picture));
    addTearDown(() => file.parent.deleteSync(recursive: true));
    final n = _Net(file.path);
    Inbox.instance = Inbox.of([n]);
    expect(subjectOfAddress('telegram:-8'), isNull);
    await show(tester, InboxChatScreen(network: n, chatId: '7'));
    await tester.tap(_key('face-telegram:7'));
    await settle(tester);
    expect(find.text('On the wall'), findsOneWidget);
    await tester.tap(_press);
    await settle(tester);
    expect(_large, findsOneWidget);
  });
}
