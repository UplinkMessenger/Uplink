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
import 'package:uplink_crypto/forward_secrecy.dart';
import 'package:ghost_messaging/sms.dart' show E2eState, Person;
import 'package:ghost_messaging/ui/chat/thread.dart';

import '../../tool/l10n.dart' as l10n;
import '../support/fake_friends.dart';
import '../support/list_harness.dart';
import '../support/vouch_world.dart';

/// A friend's account using a device not seen before: a quiet line in their conversation. When it is said is tested with
/// the rules (native/core/src/people/tests.rs).
void main() {
  final ann = 'a' * 32, phone = '1' * 32, laptop = '2' * 32, thief = '3' * 32, other = '4' * 32;

  group('forward secrecy tells it', () {
    late DateTime now;
    late ForwardSecrecy mine, theirs;
    setUp(() async {
      now = DateTime.now();
      mine = ForwardSecrecy(device: '6' * 32, secrets: MemoryFsStore(), plain: MemoryFsStore(), now: () => now);
      theirs = ForwardSecrecy(device: laptop, secrets: MemoryFsStore(), plain: MemoryFsStore(), now: () => now);
      await mine.load();
      await theirs.load();
    });

    test('each newer prekey of another account\'s device, with whether an unnamed old build was there, once each', () {
      final told = <(String, String, bool)>[];
      mine.onDevice = (peer, b, {required unnamedOld}) => told.add((peer, b.device, unnamedOld));
      final unnamed = <String>[];
      mine.onUnnamedOld = unnamed.add;
      mine.sawOld(ann);
      expect(unnamed, [ann]);
      expect(mine.heard(ann, theirs.bundle!.toJson()), isTrue);
      expect(told, [(ann, laptop, true)]);
      expect(mine.heard(ann, theirs.bundle!.toJson()), isFalse);
      expect(told, hasLength(1), reason: 'the same prekey again says nothing');
      // A device named as it said it couldn't yet ('nofs') is not an unnamed one.
      mine.sawOld(other, device: phone);
      expect(unnamed, [ann]);
    });

    test('a device restored from another\'s backup says which for 30 days, in every prekey it offers', () async {
      theirs
        ..replaced = phone
        ..replacedAt = now.millisecondsSinceEpoch;
      final said = FsBundle.fromJson(jsonDecode(jsonEncode(theirs.bundleFor(ann, me: other)!.toJson())));
      expect(said!.replaces, phone);
      expect(theirs.bundle!.replaces, phone);
      now = now.add(ForwardSecrecy.replacedFor);
      expect(theirs.bundleFor(ann, me: other)!.replaces, isNull);
      // A word that names itself, or no device, is left out; the prekey with it is kept.
      final j = theirs.bundle!.toJson()..['r'] = laptop;
      expect(FsBundle.fromJson(j)!.replaces, isNull);
      expect(FsBundle.fromJson({...theirs.bundle!.toJson(), 'r': 'nope'})!.prekey, theirs.bundle!.prekey);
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
      await friends.refresh();
    }

    /// Maya wrote from her phone, and two days later from [devices].
    Future<void> noted([List<String>? devices]) async {
      final world = VouchWorld(), b = Buddies.instance = VouchPort(world, 'matt').open();
      await b.start();
      await b.heardDevice(mayaId, phone);
      await world.clock.jump(const Duration(days: 2));
      for (final device in devices ?? [thief]) {
        await b.heardDevice(mayaId, device);
      }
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
      await tester.runAsync(() => noted([thief, other]));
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
        await friends.refresh();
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
