import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/file_card.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/friends/safety_number.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/platform_info.dart';
import 'package:ghost_messaging/souls/souls_send.dart' show SoulsCard;
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/stardust/pay_to_dm.dart';
import 'package:ghost_messaging/sms.dart' show Message, Person;
import 'package:ghost_messaging/stardust/stardust_bridge_api.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/stardust/tips.dart';
import 'package:ghost_messaging/ui/souls_send.dart';
import 'package:ghost_messaging/ui/thread.dart';
import 'package:ghost_messaging/ui/tips_ui.dart';
import 'package:ghost_messaging/ui/voice_screen.dart';
import 'package:ghost_messaging/vault/exchange.dart' show VaultCard;
import 'package:ghost_messaging/vault/vault_screen.dart' show VaultScreen;
import 'package:ghost_messaging/voice/friend_calls.dart';
import 'package:ghost_messaging/voice/hangout.dart' show OutgoingFile;
import 'package:ghost_messaging/voice/voice.dart' show VoiceChannel;
import 'package:glacier/glacier.dart' show TokenSheet;

import 'support/chat_vault.dart';
import 'support/list_harness.dart';
import 'support/profile_actions.dart';

const _person = Person(address: '@maya', name: 'Maya');
final _recipient = NetKeys.generate();
final _maya = Buddy(username: 'maya', id: _recipient.id, key: base64Encode(_recipient.public), name: 'Maya');
final _me = 'd4' * 16;

class _Directory extends ProfileFriends {
  bool elsewhereNow = false;
  @override
  bool apart(Buddy b) => elsewhereNow;
  @override
  bool beyond(Buddy b) => elsewhereNow;
  @override
  String relayOf(Buddy b) => 'other.invalid';
}

class _Port extends Fake implements FriendsPort {}

class _Uploads extends Fake implements FilesStore {
  final sent = <OutgoingFile>[];

  @override
  Future<SpaceFile> uploadForChat(
    VoiceChannel c,
    OutgoingFile f, {
    required String byName,
    required int thumbMost,
    required void Function() moved,
    Object? source,
  }) async {
    sent.add(f);
    return SpaceFile(
      id: '15' * 16,
      name: f.name,
      size: f.size,
      mime: f.mime,
      sha: '',
      key: Uint8List(32),
      prefix: Uint8List(8),
      by: 'tester',
      byName: byName,
      at: 1,
    );
  }
}

class _Messages extends Friends {
  _Messages() : super(_Port());
  final sent = <(String, String)>[];
  int? refuseAt;
  @override
  Future<bool> sendText(String address, String words) async {
    sent.add((address, words));
    return sent.length != refuseAt;
  }

  @override
  Future<void> look() async {}
  @override
  Future<void> sendTyping(String address, bool on) async {}
  @override
  bool get available => true;
  @override
  bool isFriend(String address) => address == _person.address;
}

class _Calls extends FriendCalls {
  final rang = <(String, bool)>[];
  bool fail = false;
  @override
  Future<bool> call(Buddy buddy, {bool video = false, Future<void> Function(VoiceChannel c, bool video)? join}) async {
    rang.add((buddy.id, video));
    if (fail) throw StateError('No microphone');
    return true;
  }
}

class _NoBridge extends Fake implements StardustBridgeApi {
  @override
  String get me => _me;
}

class _Dust extends StardustV2 {
  _Dust() : super(api: _NoBridge.new);
  @override
  bool get on => true;
  final attempts = <({String id, String to, int amount, String hash})>[];
  Completer<StardustSpent>? pending;
  String? failure;
  @override
  Future<StardustHoldInfo?> holdInfo() async =>
      const StardustHoldInfo(wallet: '', feeBps: 500, refundDays: 7, tipMin: 1, tipMax: 1000, dmMin: 5, dmMax: 1000);
  @override
  Future<StardustSpent> tip(String to, int n, String id, String m) async {
    attempts.add((id: id, to: to, amount: n, hash: m));
    if (failure case final code?) throw StardustSpendError(code, 'Tip unavailable');
    return await pending?.future ?? const StardustSpent(state: 'done');
  }
}

class _Price extends PayToDm {
  @override
  bool get priceRead => true;
  @override
  int get price => 25;
  @override
  Future<int> setPrice(int n) async => throw StateError('Offline');
}

Map<String, Object?> _line(int id, String body, {bool mine = false}) => {
  'address': _person.address,
  'thread': 9,
  'id': id,
  'body': body,
  'kind': 'sms',
  'outgoing': mine,
  'state': mine ? 'sent' : 'received',
  'date': DateTime(2026, 12, 12, 10, id).millisecondsSinceEpoch,
};

void main() {
  late _Directory directory;
  late _Calls calls;
  late _Messages messages;
  late TipBook book;
  late _Dust dust;
  setUp(() {
    directory = _Directory()..all = [_maya];
    messages = _Messages();
    calls = _Calls();
    final previous = FriendCalls.instance;
    final oldDust = StardustV2.instance;
    final oldBook = TipBook.instance;
    book = TipBook(api: _NoBridge.new);
    TipBook.instance = book;
    StardustV2.instance = dust = _Dust();
    Buddies.instance = directory;
    Friends.instance = messages;
    FriendCalls.instance = calls;
    addTearDown(() {
      FriendCalls.instance = previous;
      Friends.instance = null;
      Buddies.instance = null;
      StardustV2.instance.dispose();
      StardustV2.instance = oldDust;
      TipBook.instance = oldBook;
      book.dispose();
    });
  });

  Future<void> open(WidgetTester t, {List<Map<String, Object?>>? lines, AppState? app, bool flat = false}) async {
    final phone = ListPhone([ListPhone.conversation(9, _person.address, 'See you', name: 'Maya')]);
    phone.messages[9] = lines ?? [_line(1, 'See you')];
    phone.install();
    final sheet = await loadSheet(t);
    final tokens = flat
        ? TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules])
        : sheet;
    await pumpScreen(
      t,
      tokens,
      const ThreadScreen(thread: 9, people: [_person]),
      app ?? AppState(),
      size: const Size(540, 1000),
    );
    expect(callableFriend([_person]), same(_maya));
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.tap(target);
    await settle(t);
  }

  Finder key(String name) => find.byKey(ValueKey(name));
  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  for (final name in ['drop', 'sharelocation']) {
    testWidgets('A $name shortcut requires a signed-in host before sharing with the friend', (t) async {
      final app = chatWithPlugin(name);
      await open(t, app: app);
      if (name == 'drop') {
        await tap(t, key('composer-plus'));
        await tap(t, find.text('Drop'));
      } else {
        await tap(t, key('composer-share-location'));
      }
      expect(find.text('Sign in and enable the plugin on this device.'), findsOneWidget);
      expect(messages.sent, isEmpty);
      await close(t);
    });
  }

  for (final flat in [false, true]) {
    testWidgets('A message receipt opens its own menu and stays unconfirmed while offline (flat $flat)', (t) async {
      expect(Net.instance.hub, isNull);
      final card = SoulsCard(souls: 20, id: 'ab' * 16);
      await open(t, flat: flat, lines: [_line(1, card.words)]);
      expect(find.textContaining('Stardust receipt:'), findsNothing);
      await t.longPress(find.byType(SoulsSentCard));
      await settle(t);
      expect(find.text('Copy text'), findsOneWidget);
      expect(messages.sent, isEmpty);
      await close(t);
    });
  }

  for (final refusal in ['caption', 'card', 'none']) {
    testWidgets('Sending a file and caption retries only the undelivered part (refused $refusal)', (t) async {
      final uploads = _Uploads();
      final previous = FilesStore.instance;
      FilesStore.instance = uploads;
      addTearDown(() => FilesStore.instance = previous);
      messages.refuseAt = switch (refusal) {
        'card' => 1,
        'caption' => 2,
        _ => null,
      };
      await open(t);
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (c) async {
        calls.add(c.method);
        return switch (c.method) {
          'pickImages' => ['content://photos/$refusal/diagram.txt'],
          'keepFile' => {'path': 'temporary/diagram.txt', 'name': 'diagram.txt', 'size': 10},
          'secretRead' when c.arguments['name'] == Me.mineSecret => '52' * 32,
          'messages' => [_line(1, 'See you')],
          _ => null,
        };
      });
      await tap(t, key('composer-plus'));
      await tap(t, find.text('Photos'));
      expect(find.text('diagram.txt'), findsOneWidget);
      final field = find.byType(EditableText);
      const caption = 'Here is the plan';
      await t.enterText(field, caption);
      await settle(t);
      await tap(t, key('composer-send'));
      expect(uploads.sent.single.name, 'diagram.txt');
      expect(FileCard.of(messages.sent.first.$2)!.files.single.name, 'diagram.txt');
      if (refusal != 'none') {
        expect(t.widget<EditableText>(field).controller.text, caption);
        if (refusal == 'caption') {
          expect(find.textContaining('the files went, the words did not'), findsWidgets);
          expect(find.text('diagram.txt'), findsNothing, reason: 'The friend already received this file.');
        } else {
          expect(find.text('diagram.txt'), findsOneWidget);
          expect(messages.sent, hasLength(1), reason: 'The caption must wait for the file.');
        }
        await tap(t, key('composer-send'));
      }
      expect(uploads.sent.length, refusal == 'card' ? 2 : 1);
      expect(messages.sent.where((entry) => FileCard.of(entry.$2) != null).length, uploads.sent.length);
      expect(messages.sent.last, (_person.address, caption));
      expect(calls, isNot(contains('send')));
      expect(t.widget<EditableText>(field).controller.text, isEmpty);
      expect(find.text('diagram.txt'), findsNothing);
      await close(t);
    });
  }

  testWidgets('Refusing files to a friend on a different relay keeps the caption and attachments off SMS', (t) async {
    directory.elsewhereNow = true;
    await open(t);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final files = [for (int i = 1; i <= 8; i++) 'plan-$i.txt'];
    final desktop = PlatformInfo.isMacOS || PlatformInfo.isWindows;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(
      const MethodChannel('ghost_desktop/system'),
      (c) async => c.method == 'pickFiles' ? files : null,
    );
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (c) async {
      calls.add(c.method);
      return switch (c.method) {
        'pickImages' => files,
        'messages' => [_line(1, 'See you')],
        _ => null,
      };
    });
    await tap(t, key('composer-plus'));
    await tap(t, find.text(desktop ? 'Files' : 'Photos'));
    if (desktop) {
      expect(find.textContaining('files go with one message'), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
      await settle(t);
    }
    final field = find.byType(EditableText);
    await t.enterText(field, 'Meeting notes');
    await settle(t);
    await tap(t, key('composer-send'));
    expect(find.textContaining('Pictures and files can only be sent to friends on yours'), findsOneWidget);
    expect(t.widget<EditableText>(field).controller.text, 'Meeting notes');
    expect(find.text('plan-1.txt'), findsOneWidget);
    expect(calls, isNot(contains('send')));
    expect(messages.sent, isEmpty);
    await close(t);
  });

  for (final mode in ['video', 'failed', 'elsewhere']) {
    testWidgets('Friend call respects the selected mode, route and result ($mode)', (t) async {
      calls.fail = mode == 'failed';
      directory.elsewhereNow = mode == 'elsewhere';
      await open(t);
      await tap(t, key(mode == 'video' ? 'video-call-friend' : 'call-friend'));
      switch (mode) {
        case 'video':
          expect(calls.rang, [(_maya.id, true)]);
          expect(find.byType(VoiceScreen), findsOneWidget);
        case 'failed':
          expect(calls.rang, [(_maya.id, false)]);
          expect(find.textContaining('No microphone'), findsOneWidget);
        case 'elsewhere':
          expect(calls.rang, isEmpty);
          expect(find.textContaining('other.invalid'), findsOneWidget);
      }
      await close(t);
    });
  }

  for (final flat in [true, false]) {
    testWidgets('Shared logins remain cards with a separate Vault action (flat $flat)', (t) async {
      final card = VaultCard('aa' * 16, true, 0);
      final app = chatWithVault();
      SafetyNumber.setVerified(app, id: _maya.id, key: _maya.key, on: true);
      await open(t, flat: flat, app: app, lines: [_line(1, card.text)]);
      expect(find.textContaining('From @maya'), findsOneWidget);
      expect(find.textContaining('vault:1:'), findsNothing);
      if (flat) {
        await tap(t, key('composer-plus'));
        await tap(t, find.text('Share secret'));
      } else {
        await tap(t, key('composer-vault'));
      }
      final vault = t.widget<VaultScreen>(find.byType(VaultScreen));
      expect(vault.friend, same(_maya));
      expect(vault.chat, isNull);
      expect(messages.sent, isEmpty);
      await close(t);
    });
  }

  for (final elsewhere in [true, false]) {
    testWidgets('Stardust opens only for a friend on this relay (elsewhere $elsewhere)', (t) async {
      directory.elsewhereNow = elsewhere;
      await open(t);
      await tap(t, key('composer-plus'));
      await tap(t, find.text('Send stardust'));
      final page = find.byType(SendSoulsScreen);
      if (elsewhere) {
        expect(page, findsNothing);
        expect(find.textContaining('Stardust can only be sent to friends on yours.'), findsOneWidget);
      } else {
        expect(t.widget<SendSoulsScreen>(page).to, _maya.id);
        Navigator.of(t.element(page)).pop();
        await settle(t);
      }
      expect(messages.sent, isEmpty);
      await close(t);
    });
  }

  for (final secondary in [true, false]) {
    testWidgets('A tip from the message menu names the author and chat (secondary $secondary)', (t) async {
      await open(t);
      final body = find.text('See you');
      if (secondary) {
        await t.tap(body, buttons: kSecondaryButton);
      } else {
        await t.longPress(body);
      }
      await settle(t);
      await tap(t, find.text('Tip stardust'));
      final page = find.byType(TipScreen);
      final tip = t.widget<TipScreen>(page);
      expect(tip.to, _maya.id);
      final id = 'e4' * 16;
      expect(tip.hashFor(id), tipHashInChat(_me, _maya.id, id));
      expect(await tip.said(25, id), isTrue);
      expect(messages.sent.single, (_person.address, tipText(25, Message.from(_line(1, 'See you')), id)));
      Navigator.of(t.element(page)).pop();
      await settle(t);
      await close(t);
    });
  }

  Future<void> openTip(WidgetTester t) async {
    final account = Me.instance;
    final before = account.souls;
    addTearDown(() => account.seedSouls(before));
    account.seedSouls(900);
    await open(t);
    await t.longPress(find.text('See you'));
    await settle(t);
    await tap(t, find.text('Tip stardust'));
    expect(find.text('Tip 25 to Maya'), findsOneWidget);
  }

  for (final result in ['done', 'sent']) {
    testWidgets('A tip is announced only after final confirmation ($result)', (t) async {
      final approval = dust.pending = Completer<StardustSpent>();
      await openTip(t);
      await tap(t, key('tip-send'));
      expect(messages.sent, isEmpty);
      expect(find.text('Tipping…'), findsOneWidget);
      final attempt = dust.attempts.single;
      expect(attempt.to, _maya.id);
      expect(attempt.hash, tipHashInChat(_me, _maya.id, attempt.id));
      final confirmed = result == 'done';
      if (confirmed) {
        Navigator.of(t.element(find.byType(TipScreen))).pop();
        await settle(t);
        await t.pump(const Duration(seconds: 2));
        expect(find.byType(TipScreen, skipOffstage: false), findsNothing);
      }
      approval.complete(StardustSpent(state: result));
      await settle(t);
      if (confirmed) {
        expect(book.paid(attempt.id)?.n, 25);
        expect(messages.sent.single, (_person.address, tipText(25, Message.from(_line(1, 'See you')), attempt.id)));
      } else {
        expect(book.paid(attempt.id), isNull);
        expect(messages.sent, isEmpty);
        expect(find.textContaining('Still waiting for confirmation'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      await close(t);
    });
  }

  for (final failure in ['unreachable', 'failed']) {
    testWidgets('A tip retry keeps the receipt id only for an uncertain result ($failure)', (t) async {
      dust.failure = failure;
      await openTip(t);
      await tap(t, key('tip-send'));
      expect(messages.sent, isEmpty);
      expect(
        find.textContaining(failure == 'unreachable' ? 'nothing is tipped twice' : 'Tip unavailable'),
        findsOneWidget,
      );
      dust.failure = null;
      await tap(t, key('tip-send'));
      expect(dust.attempts.length, 2);
      final id = dust.attempts.last.id;
      expect(id == dust.attempts.first.id, failure == 'unreachable');
      expect(book.paid(id)?.n, 25);
      expect(messages.sent.single.$2, contains(id));
      expect(find.byType(TipScreen), findsNothing);
      await close(t);
    });
  }

  for (final option in ['Off', '100']) {
    testWidgets('A declined request price update retains the saved price ($option)', (t) async {
      final price = _Price();
      addTearDown(price.dispose);
      await pumpScreen(t, await loadSheet(t), Center(child: PayToDmPane(pay: price)), AppState());
      await tap(t, find.text(option));
      expect(price.price, 25);
      expect(
        find.text(option == 'Off' ? "Couldn't turn it off. Try again." : "Couldn't set the price. Try again."),
        findsOneWidget,
      );
      await close(t);
    });
  }

  testWidgets('Tip details agree with the badge when another receipt belongs to a different chat', (t) async {
    final good = 'a1' * 16, elsewhere = 'b2' * 16;
    final source = _line(1, 'See you');
    final target = Message.from(source);
    await open(
      t,
      lines: [
        _line(3, tipText(500, target, elsewhere), mine: true),
        _line(2, tipText(25, target, good), mine: true),
        source,
      ],
    );
    expect(find.byType(TipBadge), findsNothing);
    book.madeHere(StardustTipPaid(id: good, from: _me, to: _maya.id, n: 25, m: tipHashInChat(_me, _maya.id, good)));
    book.madeHere(
      StardustTipPaid(id: elsewhere, from: _me, to: 'elsewhere', n: 500, m: tipHashInChat(_me, 'elsewhere', elsewhere)),
    );
    await settle(t);
    final badge = find.byType(TipBadge);
    expect(t.widget<TipBadge>(badge).tally.n, 25);
    await tap(t, badge);
    expect(find.textContaining('525 stardust'), findsNothing);
    expect(find.text('You · 25 stardust'), findsOneWidget);
    await close(t);
  });
}
