import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/sms.dart' show E2eState, Person;
import 'package:ghost_messaging/ui/chat/thread.dart';

import '../../tool/l10n.dart' as l10n;
import '../support/fake_friends.dart';
import '../support/list_harness.dart';
import '../support/listed_friends.dart';
import '../support/packets.dart';
import 'forward_secrecy_test.dart' show Account, Bus, Clock, OldPhone, Phone;
import '../support/vouch_world.dart';

/// A friend's account using a device not seen before: a quiet line in their conversation. When it is said is tested with
/// the rules (native/core/src/people/tests.rs).
void main() {
  final phone = '1' * 32, laptop = '2' * 32;

  group('forward secrecy tells it', () {
    late Clock clock;
    late Bus bus;
    late Account matt, maya;
    late Phone mine;
    late Buddies people;
    setUp(() async {
      clock = Clock();
      bus = Bus();
      (matt, maya) = (Account('Matt'), Account('Maya'));
      mine = await (Phone(matt, bus, clock)..befriend(maya)).up();
      people = Buddies(ListedFriends([Buddy(username: 'maya', id: maya.id, key: base64Encode(maya.keys.public), state: 'yes', at: 1)], 'matt', matt.id), seat: mine.board.core);
      await people.start();
    });

    Future<Phone> another({({String device, int at})? replaced}) => (Phone(maya, bus, clock, replaced: replaced)..befriend(matt)).up();

    /// How many new devices of hers were told of, each time.
    Future<List<int>> told() async {
      await pumpEventQueue();
      return [for (final it in await people.newDevicesOf(maya.id).first) it.count];
    }

    test('one that writes after the first day, once; one that may be an old build updated, once the old build writes again', () async {
      final first = await another(), old = OldPhone(maya, bus, clock)..befriend(matt);
      await first.say(matt, 'one');
      clock.pass(const Duration(days: 2));
      expect(await told(), isEmpty);
      final second = await another();
      await second.say(matt, 'two');
      await second.say(matt, 'three');
      expect(await told(), [1], reason: 'the same device again says nothing');
      clock.pass(const Duration(days: 2));
      await old.say(matt, 'from the old build');
      await (await another()).say(matt, 'four');
      expect(await told(), [1], reason: 'it may be the old build, updated');
      await old.say(matt, 'from the old build still');
      expect(await told(), [1, 1]);
    });

    test('one restored from the backup of another says so for 30 days: it is told of once the other writes again', () async {
      final first = await another();
      await first.say(matt, 'one');
      clock.pass(const Duration(days: 2));
      final restored = (device: first.device, at: clock.now().millisecondsSinceEpoch);
      final second = await another(replaced: restored);
      await second.say(matt, 'two');
      expect(await told(), isEmpty);
      await first.say(matt, 'three');
      expect(await told(), [1]);
      clock.pass(const Duration(days: 31));
      await (await another(replaced: restored)).say(matt, 'four');
      expect(await told(), [1, 1], reason: 'the thirty days are over');
      // A word that is no device's is left out; the prekey with it is kept.
      clock.pass(const Duration(days: 2));
      mine.hub.take(offerPacket(from: maya.id, key: mine.peerOf(maya).key!, device: laptop, made: clock.now().millisecondsSinceEpoch, also: {'r': 'nope'}), from: maya.id);
      expect(await told(), [1, 1, 1]);
    });
  });

  group('the line in the conversation', () {
    const maya = Person(address: '@maya', name: 'Maya Chen');
    final mayaId = NetCrypto.hex(NetCrypto.randomBytes(16));

    Future<void> friendsWith({String? safety}) async {
      _safety = safety;
      final port = FakePort('@matt')..twin = FakePort('@matt');
      port.book[maya.address] = E2eState(address: maya.address, state: 'on', friend: 'yes', id: mayaId, safety: safety);
      final friends = Friends(port);
      Friends.instance = friends;
      await friends.start();
    }

    /// Maya wrote from her phone, and two days later from so many new ones.
    Future<void> noted([int devices = 1]) async {
      final world = VouchWorld(), port = VouchPort(world, 'matt'), at = world.clock.now().millisecondsSinceEpoch;
      port.choices['friend_devices'] = jsonEncode({mayaId: {'f': at - const Duration(days: 2).inMilliseconds, 'd': {phone: at}, 'n': [[at, devices]]}});
      await (Buddies.instance = port.open()).start();
    }

    setUp(() {
      _safety = null;
      _phone(const []);
    });
    tearDown(() {
      Buddies.instance = null;
      Friends.instance = null;
      Words.instance.setForTest('en', const {});
    });

    testWidgets('says the new device where it falls, quietly, and opens the safety number where there is one', (tester) async {
      await tester.runAsync(() => friendsWith(safety: '123451234512345123451234512345'));
      await tester.runAsync(noted);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 9, people: [maya]), AppState());
      await settle(tester);
      final line = find.textContaining('Maya Chen\'s account has a new device');
      expect(line, findsOneWidget);
      expect(find.textContaining('Press to compare the safety number'), findsOneWidget);
      await tester.tap(line);
      await settle(tester);
      expect(find.text('Safety number with Maya Chen'), findsOneWidget);
    });

    testWidgets('two devices in a day are one line, and with no safety number it is only words', (tester) async {
      await tester.runAsync(() => friendsWith());
      await tester.runAsync(() => noted(2));
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 9, people: [maya]), AppState());
      await settle(tester);
      expect(find.text('Maya Chen\'s account has 2 new devices'), findsOneWidget);
      expect(find.textContaining('safety number'), findsNothing);
    });

    testWidgets('not in a conversation with someone who isn\'t a friend', (tester) async {
      await tester.runAsync(() async {
        final friends = Friends(FakePort('@matt')..twin = FakePort('@matt'));
        Friends.instance = friends;
        await friends.start();
      });
      await tester.runAsync(noted);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 9, people: [maya]), AppState());
      await settle(tester);
      expect(find.textContaining('new device'), findsNothing);
    });

    for (final lang in ['ar', 'fa', 'he', 'ur']) {
      testWidgets('$lang: drawn right to left, translated, nothing cut off', (tester) async {
        await tester.runAsync(() => friendsWith(safety: '123451234512345123451234512345'));
        await tester.runAsync(noted);
        final en = l10n.readArb(File('assets/l10n/app_en.arb')), there = l10n.readArb(File('assets/l10n/app_$lang.arb'));
        Words.instance.setForTest(lang, {for (final e in there.entries) if (en[e.key] != null) en[e.key]!: e.value});
        final sheet = await loadSheet(tester);
        await pumpScreen(tester, sheet, const Directionality(textDirection: TextDirection.rtl, child: ThreadScreen(thread: 9, people: [maya])), AppState());
        await settle(tester);
        final words = '{name}\'s account has a new device'.tf({'name': 'Maya Chen'});
        expect(words, isNot(contains('account has')));
        final line = find.textContaining(words);
        expect(line, findsOneWidget);
        expect(find.textContaining('Press to compare the safety number'.t), findsOneWidget);
        // Its icon sits on the right of its words, where a line starts in these languages.
        final row = find.ancestor(of: line, matching: find.byType(Row)).first;
        final icon = find.descendant(of: row, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'AppIcon'));
        expect(tester.getCenter(icon.first).dx, greaterThan(tester.getRect(line).right - 1));
        expect(tester.takeException(), isNull);
      });
    }
  });
}

/// The safety number the phone says it has with the person; none where null.
String? _safety;

void _phone(List<Map<String, Object?>> messages) {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
    final a = (call.arguments as Map?) ?? const {};
    switch (call.method) {
      case 'status':
        return const {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true};
      case 'messages':
        return messages;
      case 'e2e':
        return {'address': a['address'], 'state': 'on', 'verified': false, 'changed': false, 'friend': 'yes', 'safety': ?_safety};
      case 'prefs':
        return <String, String>{};
      case 'ghostPeers':
      case 'netSmsAvailable':
        return false;
      default:
        return null;
    }
  });
}
