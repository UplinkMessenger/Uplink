import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/wallet/money_host.dart' show Approve, MoneyFault;
import 'package:ghost_messaging/wallet/wallet.dart' show Wallet;
import 'package:ghost_messaging/stardust/stardust_bridge_api.dart';
import 'package:uplink_core/uplink_core.dart' show Core, MoneyNo;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/souls/souls_send.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/people/souls_send.dart';
import '../../support/gift_doubles.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';

import '../../support/card_says.dart';
import '../../support/list_harness.dart';
import '../../support/listed_friends.dart';
import '../../support/space_call_harness.dart';
import '../../support/wallet_harness.dart' show FakeWcRelay, MemoryVault, testConfig;

/// Souls sent to a friend from a chat (GMFB-39, "Payments between friends"):
/// the card as words an older build can read, the sending against a stand-in relay (it goes, there aren't enough, the
/// relay is one from before this), and when a card may say souls were sent.
///
/// The relay's own rules are tested in services/relay/test/souls_send_test.dart; this stand-in keeps counts and receipts the
/// same way, and answers as it does.
class _Relay {
  _Relay(this.souls);

  /// Souls by Uplink id, and the receipts by their names.
  final Map<String, int> souls;
  final Map<String, Map<String, Object?>> receipts = {};

  /// A relay from before the routes: every address it doesn't know is 200 and a line of text.
  bool old = false;

  /// How many of the next requests are taken and never answered (the answer lost on the way).
  int lose = 0;
  final asked = <String>[];

  Future<({int status, Map<String, String> headers, Uint8List body})> call(String method, Uri url, Map<String, String> headers, List<int> body, {required int most}) async {
    asked.add(url.path);
    ({int status, Map<String, String> headers, Uint8List body}) say(int status, Object body) =>
        (status: status, headers: const <String, String>{}, body: Uint8List.fromList(utf8.encode(body is String ? body : jsonEncode(body))));
    if (old) return say(200, 'Ghost Messaging relay\n');
    final asker = NetCrypto.idOf(base64Decode(headers['x-ghost-key']!));
    final j = jsonDecode(utf8.decode(body)) as Map;
    final id = j['id'] as String;
    if (url.path.endsWith('/souls/receipt')) {
      final r = receipts[id];
      return say(200, {'ok': true, 'receipt': r != null && (r['from'] == asker || r['to'] == asker) ? r : null});
    }
    final to = j['to'] as String, n = j['souls'] as int;
    var again = false;
    if (receipts[id] != null) {
      again = true;
    } else {
      if ((souls[asker] ?? 0) < n) return say(409, {'ok': false, 'error': 'not_enough', 'message': 'You don\'t have that many souls.'});
      souls[asker] = souls[asker]! - n;
      souls[to] = (souls[to] ?? 0) + n;
      receipts[id] = {'id': id, 'at': 1764000000000, 'from': asker, 'to': to, 'souls': n};
    }
    if (lose > 0) {
      lose--;
      throw StateError('the answer never came');
    }
    return say(200, {'ok': true, 'receipt': receipts[id], 'n': souls[asker], if (again) 'again': true});
  }
}

class _LostReply extends SoulsApi {
  _LostReply({required super.hubUrl, required super.signer, required super.transport});
  bool lose = true;

  @override
  Future<({SoulsReceipt receipt, int n})> send({required String to, required int souls, required String id}) async {
    final sent = await super.send(to: to, souls: souls, id: id);
    if (lose) {
      lose = false;
      throw StateError('Reply could not be read');
    }
    return sent;
  }
}

class _ReceiptStore extends SoulsReceipts {
  _ReceiptStore() : super(app: AppState());
  @override
  void keep(SoulsReceipt r) => throw StateError('Local storage unavailable');
}

/// A signed gift can reach the chain before a final answer comes back.
class _GiftHost extends AppCore {
  String? pending;
  int offers = 0;
  @override
  Future<T> money<T>(Future<void> Function(Core, int) ask, {Approve? approve}) async {
    offers++;
    if (pending case final receipt?) throw MoneyFault(MoneyNo.underway, receipt);
    return super.money<T>(ask, approve: approve);
  }
}

class _Chain extends Fake implements StardustV2 {
  final calls = <({String to, int n, String id, String? wallet})>[];
  Object? failure;
  Completer<StardustSpent>? pending;
  @override
  bool on = true;
  @override
  Future<StardustSpent> send(String to, int n, String id, {String? wallet}) async {
    calls.add((to: to, n: n, id: id, wallet: wallet));
    if (failure case final error?) throw error;
    return pending == null ? const StardustSpent(done: true) : await pending!.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const hub = 'wss://relay.example/hub';
  final me = KeysSigner(NetKeys.generate()), maya = KeysSigner(NetKeys.generate()), other = KeysSigner(NetKeys.generate());
  const id = '0123456789abcdef0123456789abcdef';

  test('a card is carried as words an older build shows as a message, and read back whole', () {
    const card = SoulsCard(souls: 20, id: id, note: 'Thanks for the fix');
    expect(card.words, 'I sent you 20 stardust.\nThanks for the fix\nStardust receipt: $id');
    final back = SoulsCard.of(card.words)!;
    expect((back.souls, back.note, back.id), (20, 'Thanks for the fix', id));
    expect(const SoulsCard(souls: 1, id: id).words, 'I sent you 1 stardust.\nStardust receipt: $id');
    expect(SoulsCard.of('I sent you 1 stardust.\nStardust receipt: $id')!.souls, 1);
    // A card sent before souls were stardust (2026-11-30) is still read, and its receipt line still left out of a preview.
    expect(SoulsCard.of('I sent you 20 souls.\nThanks\nSouls receipt: $id')!.souls, 20);
    expect(SoulsCard.of('I sent you 1 soul.\nSouls receipt: $id')!.souls, 1);
    expect(SoulsCard.preview('I sent you 20 souls.\nSouls receipt: $id'), 'I sent you 20 souls.');
    // Never a word or a mark that says souls are anything but souls.
    for (final w in ['\$', '€', '£', 'pay', 'money', 'cash', 'coin', 'buy', 'worth', 'price', 'credit']) {
      expect(card.words.toLowerCase().contains(w), isFalse, reason: w);
    }
    // A note is one line, and short.
    expect(SoulsCard.tidyNote('  two\nlines  '), 'two lines');
    expect(SoulsCard.tidyNote('x' * 200).length, soulsNoteMost);
    expect(SoulsCard.of(SoulsCard(souls: 5, id: id, note: 'a\nStardust receipt: ${'f' * 32}').words)!.id, id, reason: 'a note can\'t carry a receipt of its own');
  });

  test('a list\'s preview of a card leaves its receipt line out, whole or cut short; other words are left alone', () {
    final words = SoulsCard(souls: 20, id: 'ab' * 16, note: 'thanks').words;
    expect(SoulsCard.preview(words), 'I sent you 20 stardust.\nthanks');
    expect(SoulsCard.preview(words.substring(0, words.length - 20)), 'I sent you 20 stardust.\nthanks');
    expect(SoulsCard.preview('Stardust receipt: abc is what it said'), 'Stardust receipt: abc is what it said');
    expect(SoulsCard.preview('I sent you the file'), 'I sent you the file');
  });

  test('other words are a message and no card', () {
    expect(SoulsCard.of('I sent you 20 stardust.'), isNull, reason: 'no receipt');
    expect(SoulsCard.of('I sent you 20 stardust.\nStardust receipt: abc'), isNull);
    expect(SoulsCard.of('I sent you 0 stardust.\nStardust receipt: $id'), isNull);
    expect(SoulsCard.of('I sent you 500 stardust.\nStardust receipt: $id'), isNull, reason: 'more than a sending moves');
    expect(SoulsCard.of('Look: I sent you 20 stardust.\nStardust receipt: $id'), isNull, reason: 'the whole message, or none of it');
    expect(SoulsCard.of('I sent you 20 stardust.\nStardust receipt: $id\nand more'), isNull);
    expect(SoulsCard.of('I sent you 20 stardust.\none\ntwo\nStardust receipt: $id'), isNull);
  });

  test('where the relay takes it', () {
    expect('${soulsUrlFor(hub, 'send')}', 'https://relay.example/souls/send');
    expect('${soulsUrlFor('ws://127.0.0.1:8787/hub', 'receipt')}', 'http://127.0.0.1:8787/souls/receipt');
  });

  group('sending', () {
    late _Relay relay;
    late SoulsApi api;
    late SoulsReceipts receipts;
    late List<String> written;

    setUp(() {
      relay = _Relay({me.id: 100});
      api = SoulsApi(hubUrl: hub, signer: me, transport: relay.call);
      receipts = SoulsReceipts(app: AppState());
      written = [];
    });

    Future<bool> write(String words) async {
      written.add(words);
      return true;
    }

    test('the souls go, then the card is written, and the sender\'s card is true at once', () async {
      final done = await sendSoulsCard(api: api, to: maya.id, souls: 20, id: id, note: ' Thanks ', write: write, receipts: receipts);
      expect(done.n, 80);
      expect(done.written, isTrue);
      expect(relay.souls, {me.id: 80, maya.id: 20});
      expect(written.single, 'I sent you 20 stardust.\nThanks\nStardust receipt: $id');
      expect(receipts.stateOf(done.card, from: me.id, to: maya.id), SoulsCardState.confirmed);
      expect(relay.asked, ['/souls/send'], reason: 'no asking about a receipt this device was given');
    });

    test('not enough souls: said, nothing sent, no card', () async {
      await expectLater(
        sendSoulsCard(api: api, to: maya.id, souls: 100 + 1, id: id, write: write, receipts: receipts),
        throwsA(isA<SoulsSendError>().having((e) => e.code, 'code', 'not_enough').having((e) => e.message, 'message', 'You don\'t have that many souls.')),
      );
      expect(relay.souls, {me.id: 100});
      expect(written, isEmpty);
    });

    test('a relay from before this: "not available yet", nothing sent, no card', () async {
      relay.old = true;
      await expectLater(
        sendSoulsCard(api: api, to: maya.id, souls: 20, id: id, write: write, receipts: receipts),
        throwsA(isA<SoulsSendError>().having((e) => e.code, 'code', 'not_here').having((e) => e.message, 'message', contains('isn\'t available yet'))),
      );
      expect(relay.souls, {me.id: 100});
      expect(written, isEmpty);
      expect(receipts.stateOf(const SoulsCard(souls: 20, id: id), from: me.id, to: maya.id), SoulsCardState.unknown);
    });

    test('an answer lost on the way: asked again under the same name, and sent once', () async {
      relay.lose = 1;
      final done = await sendSoulsCard(api: api, to: maya.id, souls: 20, id: id, write: write, receipts: receipts);
      expect(relay.asked, ['/souls/send', '/souls/send']);
      expect(relay.souls, {me.id: 80, maya.id: 20}, reason: 'once');
      expect(done.n, 80);
      expect(written, hasLength(1));
    });

    test('the relay never reached: nothing known to be sent, and no card', () async {
      relay.lose = 2;
      await expectLater(sendSoulsCard(api: api, to: maya.id, souls: 20, id: id, write: write, receipts: receipts), throwsA(isA<SoulsSendError>().having((e) => e.code, 'code', 'unreachable')));
      expect(written, isEmpty);
      // Send pressed again asks for the same sending: still once.
      await sendSoulsCard(api: api, to: maya.id, souls: 20, id: id, write: write, receipts: receipts);
      expect(relay.souls, {me.id: 80, maya.id: 20});
    });

    test('the souls went and the message didn\'t: said so, not sent again', () async {
      final done = await sendSoulsCard(api: api, to: maya.id, souls: 20, id: id, write: (_) async => false, receipts: receipts);
      expect(done.written, isFalse);
      expect(relay.souls[maya.id], 20);
    });

    test('an answer that says ok and is no receipt for what was asked is not taken', () async {
      final lying = SoulsApi(
        hubUrl: hub,
        signer: me,
        transport: (m, u, h, b, {required most}) async =>
            (status: 200, headers: const <String, String>{}, body: Uint8List.fromList(utf8.encode(jsonEncode({'ok': true, 'n': 80, 'receipt': {'id': id, 'at': 1, 'from': me.id, 'to': other.id, 'souls': 20}})))),
      );
      await expectLater(sendSoulsCard(api: lying, to: maya.id, souls: 20, id: id, write: write, receipts: receipts), throwsA(isA<SoulsSendError>()));
      expect(written, isEmpty);
    });
  });

  group('a card is true only where the relay\'s receipt agrees', () {
    late _Relay relay;
    late AppState app;
    late SoulsReceipts receipts;
    // This device is Maya's friend, who is sent souls: it asks the relay as itself.
    late SoulsApi mine;

    setUp(() async {
      relay = _Relay({maya.id: 100, other.id: 100});
      app = AppState();
      receipts = SoulsReceipts(app: app);
      mine = SoulsApi(hubUrl: hub, signer: me, transport: relay.call);
      // Maya really sent 20.
      await SoulsApi(hubUrl: hub, signer: maya, transport: relay.call).send(to: me.id, souls: 20, id: id);
    });

    test('what she sent: unknown until asked, then true, and kept', () async {
      const card = SoulsCard(souls: 20, id: id);
      expect(receipts.stateOf(card, from: maya.id, to: me.id), SoulsCardState.unknown);
      expect(await receipts.check(card, from: maya.id, to: me.id, api: mine), isTrue);
      expect(receipts.stateOf(card, from: maya.id, to: me.id), SoulsCardState.confirmed);
      // Kept with the app's choices: not asked again, on this run or the next.
      final asked = relay.asked.length;
      final next = SoulsReceipts(app: app);
      expect(await next.check(card, from: maya.id, to: me.id, api: mine), isTrue);
      expect(relay.asked.length, asked);
    });

    test('words anyone could write are not souls: a made-up receipt, a bigger number, someone else\'s sending', () async {
      // A receipt the relay never gave.
      final made = SoulsCard(souls: 20, id: 'f' * 32);
      expect(await receipts.check(made, from: maya.id, to: me.id, api: mine), isFalse);
      expect(receipts.stateOf(made, from: maya.id, to: me.id), SoulsCardState.refused);
      // A real receipt with a bigger number written over it.
      const more = SoulsCard(souls: 90, id: id);
      expect(await receipts.check(more, from: maya.id, to: me.id, api: mine), isFalse);
      expect(receipts.stateOf(more, from: maya.id, to: me.id), SoulsCardState.refused);
      // Maya's real card, pasted into a chat by someone else: it is from whoever wrote the message.
      const hers = SoulsCard(souls: 20, id: id);
      expect(await SoulsReceipts(app: AppState()).check(hers, from: other.id, to: me.id, api: mine), isFalse);
      // A sending between two other people: the relay gives this account no receipt of it.
      await SoulsApi(hubUrl: hub, signer: other, transport: relay.call).send(to: maya.id, souls: 30, id: 'a' * 32);
      final theirs = SoulsCard(souls: 30, id: 'a' * 32);
      expect(await receipts.check(theirs, from: other.id, to: me.id, api: mine), isFalse);
      // And the true one, once confirmed, is not true of anyone else, or of another number.
      expect(await receipts.check(hers, from: maya.id, to: me.id, api: mine), isTrue);
      expect(receipts.stateOf(hers, from: other.id, to: me.id), SoulsCardState.refused);
      expect(receipts.stateOf(more, from: maya.id, to: me.id), SoulsCardState.refused);
    });

    test('a relay that can\'t be asked, or is from before this: not confirmed, and asked again later', () async {
      var now = DateTime(2026, 11, 23, 12);
      final r = SoulsReceipts(app: app, now: () => now);
      const card = SoulsCard(souls: 20, id: id);
      relay.old = true;
      expect(await r.check(card, from: maya.id, to: me.id, api: mine), isFalse);
      expect(r.stateOf(card, from: maya.id, to: me.id), SoulsCardState.unknown, reason: 'not refused: nobody answered');
      relay.old = false;
      final asked = relay.asked.length;
      expect(await r.check(card, from: maya.id, to: me.id, api: mine), isFalse);
      expect(relay.asked.length, asked, reason: 'not again within a minute');
      now = now.add(const Duration(minutes: 2));
      expect(await r.check(card, from: maya.id, to: me.id, api: mine), isTrue);
    });
  });

  test('what a card says, by where it stands', () {
    const card = SoulsCard(souls: 20, id: id, note: 'Thanks');
    expect(soulsCardWords(card, SoulsCardState.confirmed, mine: false, name: 'Maya'), (title: 'Maya sent you 20 stardust', line: 'Thanks'));
    expect(soulsCardWords(card, SoulsCardState.confirmed, mine: true, name: 'Maya').title, 'You sent Maya 20 stardust');
    expect(soulsCardWords(const SoulsCard(souls: 1, id: id), SoulsCardState.confirmed, mine: false, name: 'Maya'), (title: 'Maya sent you 1 stardust', line: null));
    expect(soulsCardWords(card, SoulsCardState.unknown, mine: false, name: 'Maya').line, contains('Not confirmed yet'));
    expect(soulsCardWords(card, SoulsCardState.refused, mine: false, name: 'Maya').title, 'Not confirmed');
    expect(soulsCardWords(card, SoulsCardState.confirmed, mine: false, name: 'Maya', repeat: true).line, contains('Nothing more was sent'));
  });

  testWidgets('the card in a chat: not confirmed until the relay agrees, then who sent how many, with the note', (tester) async {
    final h = await SpaceHarness.load(tester);
    final relay = _Relay({maya.id: 100});
    final receipts = SoulsReceipts(app: AppState());
    final mine = SoulsApi(hubUrl: hub, signer: me, transport: relay.call);
    await SoulsApi(hubUrl: hub, signer: maya, transport: relay.call).send(to: me.id, souls: 20, id: id);
    await h.shoot(
      tester,
      Column(children: [
        SoulsSentCard(card: const SoulsCard(souls: 20, id: id, note: 'Thanks for the fix'), mine: false, name: 'Maya', from: maya.id, to: me.id, api: mine, receipts: receipts),
        // The same words again further down, and a card nobody's relay knows of.
        SoulsSentCard(card: const SoulsCard(souls: 20, id: id), mine: false, name: 'Maya', from: maya.id, to: me.id, repeat: true, api: mine, receipts: receipts),
        SoulsSentCard(card: SoulsCard(souls: 90, id: 'e' * 32), mine: false, name: 'Maya', from: maya.id, to: me.id, api: mine, receipts: receipts),
      ]),
      'souls-cards',
    );
    expect(cardSays('Maya sent you 20 stardust'), findsOneWidget);
    expect(find.text('Thanks for the fix'), findsOneWidget);
    expect(find.text('Stardust card, repeated'), findsOneWidget);
    expect(find.text('Not confirmed'), findsOneWidget);
    expect(find.textContaining('90 stardust, but the relay has no record of it'), findsOneWidget);
    expect(find.textContaining('sent you 90'), findsOneWidget, reason: 'only inside "This says ..."');
  });

  group('Stardust transfers', () {
    late _Chain chain;
    late List<String> written;
    String? destination;
    Future<void> open(WidgetTester t, {bool writeFails = false}) async {
      chain = _Chain();
      written = [];
      destination = 'test destination';
      Me.instance.seedSouls(50);
      addTearDown(() => Me.instance.seedSouls(0));
      final h = await SpaceHarness.load(t);
      await h.shoot(
        t,
        testGiftScreen(
          to: maya.id,
          name: 'Maya',
          stardust: chain,
          wallet: () => destination,
          write: (words) async {
            written.add(words);
            if (writeFails) throw StateError('offline');
            return true;
          },
        ),
        'stardust-send',
      );
      await t.enterText(find.byKey(const ValueKey('send-souls-amount')), '20');
      await t.enterText(find.byKey(const ValueKey('send-souls-note')), 'Thanks');
      await settle(t);
    }

    Future<void> ask(WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey('send-souls-send')));
      await settle(t);
      expect(find.textContaining('Send 20 stardust to Maya?'), findsOneWidget);
    }

    Future<void> confirm(WidgetTester t) async {
      await t.tap(find.text('Send 20 stardust'));
      await settle(t);
    }

    for (final mode in ['classic', 'chain', 'refused']) {
      testWidgets('changing recipients while a $mode send finishes cannot overwrite the new form', (t) async {
        final relay = _Relay({me.id: 100});
        final link = _Chain()..on = mode != 'classic';
        final pending = Completer<StardustSpent>();
        if (link.on) link.pending = pending;
        final saved = Completer<bool>();
        final cards = <String>[];
        final to = ValueNotifier(maya.id);
        addTearDown(to.dispose);
        Me.instance.seedSouls(100);
        addTearDown(() => Me.instance.seedSouls(0));
        final api = SoulsApi(hubUrl: hub, signer: me, transport: relay.call);
        final receipts = SoulsReceipts(app: AppState());
        await pumpScreen(
          t,
          await loadSheet(t),
          ValueListenableBuilder(
            valueListenable: to,
            builder: (_, id, _) => testGiftScreen(
              to: id,
              name: id == maya.id ? 'Maya' : 'Theo',
              wallet: () => 'fixture',
              stardust: link,
              api: api,
              receipts: receipts,
              write: (words) async {
                cards.add(id);
                return saved.future;
              },
            ),
          ),
          AppState(),
        );
        final amount = find.byKey(const ValueKey('send-souls-amount'));
        await t.enterText(amount, '20');
        await t.enterText(find.byKey(const ValueKey('send-souls-note')), 'Just Maya');
        await settle(t);
        await ask(t);
        await confirm(t);
        if (link.on) expect(link.calls.single.to, maya.id);
        to.value = other.id;
        await settle(t);
        if (mode == 'refused') {
          pending.completeError(const StardustSpendError('declined', 'Declined for Maya'));
        } else if (link.on) {
          pending.complete(const StardustSpent(done: true));
        }
        saved.complete(true);
        await settle(t);
        expect(cards, mode == 'refused' ? isEmpty : equals([maya.id]));
        expect(find.byType(SendSoulsScreen), findsOneWidget);
        expect(find.textContaining('Declined for Maya'), findsNothing);
        expect(find.textContaining('Just Maya'), findsNothing);
        expect(find.text('20'), findsNothing);
        await t.enterText(amount, '4');
        await settle(t);
        await t.tap(find.byKey(const ValueKey('send-souls-send')));
        await settle(t);
        expect(find.textContaining('Send 4 stardust to Theo?'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 6));
      });
    }

    testWidgets('a lost transfer result followed by failed receipt storage never causes a second debit', (t) async {
      final relay = _Relay({me.id: 100});
      final cache = _ReceiptStore();
      final written = <String>[];
      Me.instance.seedSouls(100);
      addTearDown(() => Me.instance.seedSouls(0));
      await pumpScreen(
        t,
        await loadSheet(t),
        testGiftScreen(
          to: maya.id,
          name: 'Maya',
          stardust: _Chain()..on = false,
          api: _LostReply(hubUrl: hub, signer: me, transport: relay.call),
          receipts: cache,
          write: (words) async {
            written.add(words);
            return true;
          },
        ),
        AppState(),
      );
      await t.enterText(find.byKey(const ValueKey('send-souls-amount')), '20');
      await settle(t);
      await ask(t);
      await confirm(t);
      expect(relay.souls[me.id], 80);
      expect(find.textContaining('Nothing was sent'), findsNothing);
      expect(find.textContaining("Couldn't confirm the transfer"), findsOneWidget);
      expect(written, isEmpty);
      await ask(t);
      await confirm(t);
      expect(relay.souls[me.id], 80);
      expect(relay.souls[maya.id], 20);
      expect(relay.receipts, hasLength(1));
      expect(SoulsCard.of(written.single)!.id, relay.receipts.keys.single);
      await t.pump(const Duration(seconds: 8));
    });

    testWidgets('a repeat becoming the only card checks its receipt and updates for a replacement store', (t) async {
      final relay = _Relay({maya.id: 100});
      final receipt = SoulsApi(hubUrl: hub, signer: me, transport: relay.call);
      await SoulsApi(hubUrl: hub, signer: maya, transport: relay.call).send(to: me.id, souls: 20, id: id);
      final cache = SoulsReceipts(app: AppState());
      final stage = ValueNotifier(0);
      addTearDown(stage.dispose);
      await pumpScreen(
        t,
        await loadSheet(t),
        ValueListenableBuilder(
          valueListenable: stage,
          builder: (_, i, _) => SoulsSentCard(
            card: const SoulsCard(souls: 20, id: id),
            mine: false,
            name: 'Maya',
            from: maya.id,
            to: me.id,
            repeat: i == 0,
            api: receipt,
            receipts: i == 2 ? SoulsReceipts(app: AppState()) : cache,
          ),
        ),
        AppState(),
      );
      await settle(t);
      expect(find.text('Stardust card, repeated'), findsOneWidget);
      for (final i in [1, 2]) {
        stage.value = i;
        await settle(t);
        expect(cardSays('Maya sent you 20 stardust'), findsOneWidget);
        expect(relay.asked.where((path) => path.endsWith('/receipt')), hasLength(i));
      }
    });

    testWidgets('a provider switching to on-chain before delivery uses the confirmed destination once', (t) async {
      final v2 = _Chain()..on = false;
      final api = SoulsApi(
        hubUrl: hub,
        signer: me,
        transport: (method, url, headers, body, {required most}) async => (
          status: 409,
          headers: const <String, String>{},
          body: Uint8List.fromList(utf8.encode('{"ok":false,"error":"chain","message":"Changed"}')),
        ),
      );
      Me.instance.seedSouls(50);
      addTearDown(() => Me.instance.seedSouls(0));
      final cards = <String>[];
      await pumpScreen(
        t,
        await loadSheet(t),
        testGiftScreen(
          to: maya.id,
          name: 'Maya',
          api: api,
          stardust: v2,
          wallet: () => 'fixture',
          write: (words) async {
            cards.add(words);
            return true;
          },
        ),
        AppState(),
      );
      await t.enterText(find.byKey(const ValueKey('send-souls-amount')), '20');
      await settle(t);
      await ask(t);
      await confirm(t);
      expect(v2.calls.single.to, maya.id);
      expect(v2.calls.single.wallet, 'fixture');
      expect(SoulsCard.of(cards.single)!.id, v2.calls.single.id);
      await t.pump(const Duration(seconds: 8));
    });

    testWidgets('changes to the destination after confirmation opened need a new decision', (t) async {
      await open(t);
      await ask(t);
      destination = null;
      await confirm(t);
      expect(chain.calls, isEmpty);
      expect(written, isEmpty);
      await ask(t);
      expect(find.textContaining("hasn't confirmed"), findsOneWidget);
      await confirm(t);
      expect(chain.calls.single.wallet, isNull);
      expect(SoulsCard.of(written.single)!.note, 'Thanks');
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('a balance change before approval prevents a stale request', (t) async {
      await open(t);
      await ask(t);
      Me.instance.seedSouls(5);
      await confirm(t);
      expect(chain.calls, isEmpty);
      expect(written, isEmpty);
      expect(find.text('You have 5 stardust.'), findsOneWidget);
    });

    testWidgets('a lost reply keeps its receipt ID and a refusal starts a fresh one', (t) async {
      await open(t);
      chain.failure = const StardustSpendError('unreachable', 'offline');
      await ask(t);
      await confirm(t);
      expect(find.textContaining('nothing is sent twice'), findsOneWidget);
      expect(chain.calls, hasLength(1));
      expect(written, isEmpty);
      // The running core reports the same lost wallet reply via the money host.
      chain.failure = const MoneyFault(MoneyNo.stardust, 'unreachable');
      await ask(t);
      await confirm(t);
      expect(find.textContaining('nothing is sent twice'), findsOneWidget);
      expect(chain.calls, hasLength(2));
      expect(chain.calls.last.id, chain.calls.first.id);
      expect(written, isEmpty);
      chain.failure = const StardustSpendError('refused', 'Declined by the test provider.');
      await ask(t);
      await confirm(t);
      expect(chain.calls.last.id, chain.calls.first.id);
      expect(written, isEmpty);
      chain.failure = null;
      await ask(t);
      await confirm(t);
      expect(chain.calls.last.id, isNot(chain.calls.first.id));
      expect(chain.calls.last.wallet, destination);
      expect(SoulsCard.of(written.single)!.id, chain.calls.last.id);
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('an unexpected provider failure leaves the form usable without duplicating a payment', (t) async {
      await open(t);
      chain.failure = StateError('provider failed');
      await ask(t);
      await confirm(t);
      expect(find.byType(SendSoulsScreen), findsOneWidget);
      expect(written, isEmpty);
      chain.failure = null;
      await ask(t);
      await confirm(t);
      expect(chain.calls.last.id, chain.calls.first.id);
      expect(written, hasLength(1));
      await t.pump(const Duration(seconds: 6));
    });

    for (final pending in [false, true]) {
      testWidgets('the wallet handles ${pending ? "a pending receipt" : "a signed-out sender"} without reporting a settled payment', (t) async {
        final h = await SpaceHarness.load(t);
        written = [];
        Me.instance.seedSouls(50);
        addTearDown(() => Me.instance.seedSouls(0));
        final previous = StardustV2.instance;
        final host = _GiftHost();
        final wallet = Wallet(seat: host, vault: MemoryVault(), config: testConfig, dial: FakeWcRelay().dial, words: () async => null);
        final relay = _Relay({me.id: 50});
        final api = StardustBridgeApi(hubUrl: hub, signer: pending ? me : null, transport: relay.call);
        final service = StardustV2.instance = StardustV2(wallet: wallet, api: api);
        addTearDown(() async {
          StardustV2.instance = previous;
          service.dispose();
          await wallet.shut();
          await host.running.end();
        });
        if (pending) host.pending = const SoulsCard(souls: 20, id: id, note: 'Thanks').words;
        await h.shoot(t, SendSoulsScreen(to: maya.id, name: 'Maya', write: (words) async {
          written.add(words);
          return true;
        }), 'gift-wallet');
        await t.enterText(find.byKey(const ValueKey('send-souls-amount')), '20');
        await t.enterText(find.byKey(const ValueKey('send-souls-note')), 'Thanks');
        await settle(t);
        await ask(t);
        expect(host.offers, 0);
        await confirm(t);
        expect(host.offers, 1);
        expect(relay.asked, isEmpty);
        if (pending) {
          expect(written, [host.pending]);
          expect(find.text('Signed and on its way to Maya.'), findsOneWidget);
          expect(find.byType(SendSoulsScreen), findsNothing);
        } else {
          expect(written, isEmpty);
          expect(find.textContaining('Review them and confirm again'), findsOneWidget);
          expect(find.byType(SendSoulsScreen), findsOneWidget);
        }
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 6));
      });
    }

    testWidgets('a pending result with a failed chat write never claims the funds arrived', (t) async {
      await open(t, writeFails: true);
      chain.pending = Completer<StardustSpent>();
      await ask(t);
      await confirm(t);
      expect(written, isEmpty);
      chain.pending!.complete(const StardustSpent(done: false));
      await settle(t);
      expect(written, hasLength(1));
      expect(find.textContaining('Maya got'), findsNothing);
      expect(find.textContaining('on its way'), findsOneWidget);
      expect(find.byType(SendSoulsScreen), findsNothing);
      await t.pump(const Duration(seconds: 6));
    });
  });

  testWidgets('the page: a number within what you have, asked once more, sent, and your souls updated', (tester) async {
    final h = await SpaceHarness.load(tester);
    Me.instance.seedSouls(50);
    final relay = _Relay({me.id: 50});
    final written = <String>[];
    final receipts = SoulsReceipts(app: AppState());
    await h.shoot(
      tester,
      testGiftScreen(
        to: maya.id,
        name: 'Maya',
        api: SoulsApi(hubUrl: hub, signer: me, transport: relay.call),
        receipts: receipts,
        write: (words) async {
          written.add(words);
          return true;
        },
      ),
      'souls-send',
    );
    SettingRow send() => tester.widget<SettingRow>(find.byKey(const ValueKey('send-souls-send')));
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    expect(find.textContaining('You have 50 stardust'), findsOneWidget);
    expect(send().onPress, isNull, reason: 'no number yet');
    await tester.enterText(find.byKey(const ValueKey('send-souls-amount')), '80');
    await settle();
    expect(send().onPress, isNull);
    expect(find.text('You have 50 stardust.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('send-souls-amount')), '20');
    await tester.enterText(find.byKey(const ValueKey('send-souls-note')), 'Thanks');
    await settle();
    expect(send().label, 'Send 20 stardust to Maya');
    send().onPress!();
    await settle();
    expect(find.textContaining('Send 20 stardust to Maya? They can\'t be taken back.'), findsOneWidget);
    expect(relay.asked, isEmpty, reason: 'nothing goes before the second yes');
    await tester.tap(find.text('Send 20 stardust'));
    await settle();
    expect(relay.souls, {me.id: 30, maya.id: 20});
    expect(written.single, startsWith('I sent you 20 stardust.\nThanks\n'));
    expect(Me.instance.souls, 30);
    expect(find.byType(SendSoulsScreen), findsNothing, reason: 'back in the chat');
    await tester.pump(const Duration(seconds: 5));
    Me.instance.seedSouls(0);
  });

  testWidgets('the page against a relay from before this: says it isn\'t available yet, and nothing is sent', (tester) async {
    final h = await SpaceHarness.load(tester);
    Me.instance.seedSouls(50);
    final relay = _Relay({me.id: 50})..old = true;
    final written = <String>[];
    await h.shoot(
      tester,
      testGiftScreen(
        to: maya.id,
        name: 'Maya',
        api: SoulsApi(hubUrl: hub, signer: me, transport: relay.call),
        receipts: SoulsReceipts(app: AppState()),
        write: (words) async {
          written.add(words);
          return true;
        },
      ),
      'souls-send-old',
    );
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.enterText(find.byKey(const ValueKey('send-souls-amount')), '20');
    await settle();
    tester.widget<SettingRow>(find.byKey(const ValueKey('send-souls-send'))).onPress!();
    await settle();
    await tester.tap(find.text('Send 20 stardust'));
    await settle();
    expect(find.text('Sending stardust isn\'t available yet. Try again later.'), findsOneWidget);
    expect(find.byType(SendSoulsScreen), findsOneWidget);
    expect(written, isEmpty);
    expect(relay.souls, {me.id: 50});
    expect(Me.instance.souls, 50);
    Me.instance.seedSouls(0);
  });

  group('in a conversation', () {
    const receipt = '0123456789abcdef0123456789abcdef';
    late List<Map<String, Object?>> messages;

    setUp(() {
      messages = [];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
      messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        switch (call.method) {
          case 'status':
            return const {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true};
          case 'messages':
            return messages;
          case 'e2e':
            return {'address': (call.arguments as Map)['address'], 'state': 'none', 'verified': false, 'changed': false};
          case 'prefs':
            return <String, String>{};
          case 'ghostPeers' || 'netSmsAvailable':
            return false;
          default:
            return null;
        }
      });
      Buddies.instance = Buddies(ListedFriends())..all = [Buddy(username: 'maya', id: maya.id, key: base64Encode(maya.publicKey), name: 'Maya')];
    });
    tearDown(() => Buddies.instance = null);

    Map<String, Object?> message(int id, String body, {bool outgoing = false}) =>
        {'id': id, 'kind': 'sms', 'address': '@maya', 'body': body, 'date': DateTime(2026, 11, 23, 12, id).millisecondsSinceEpoch, 'outgoing': outgoing, 'state': outgoing ? 'sent' : 'received', 'read': true};

    testWidgets('with a friend by username the + offers Send souls, and a souls message is a card that isn\'t taken on its word', (tester) async {
      final sheet = await loadSheet(tester);
      messages = [message(2, 'I sent you 20 stardust.\nStardust receipt: $receipt'), message(1, 'Hello')];
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 51, people: [Person(address: '@maya', name: 'Maya')]), AppState());
      await settle(tester);
      // No relay in a test answers: the card stands as not confirmed, and never says souls were sent.
      expect(find.byKey(const ValueKey('souls-card-$receipt')), findsOneWidget);
      expect(cardSays('20 stardust from Maya'), findsOneWidget);
      expect(find.textContaining('Not confirmed yet'), findsOneWidget);
      expect(cardSays('Maya sent you 20 stardust'), findsNothing);
      expect(find.textContaining('Stardust receipt'), findsNothing, reason: 'the card, not its words');
      final plus = tester.widget<IconTap>(find.byKey(const ValueKey('composer-plus')));
      expect(plus.onPressed, isNotNull);
      plus.onPressed!();
      await settle(tester);
      expect(find.text('Send stardust'), findsOneWidget);
      await tester.tap(find.text('Send stardust'));
      await settle(tester);
      expect(find.byType(SendSoulsScreen), findsOneWidget);
    });

    // The App Store build has no Stardust (lib/store_build.dart). Its + holds only pictures and files, and where the
    // device chooses neither (an iPhone or iPad, a device of its own) there is no + at all, not an empty sheet.
    testWidgets('in the App Store build the + to a friend has no Send stardust', (tester) async {
      final sheet = await loadSheet(tester);
      addTearDown(() => StoreBuild.testAs(null));
      StoreBuild.testAs(true);
      messages = [message(1, 'Hello')];
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 53, people: [Person(address: '@maya', name: 'Maya')]), AppState());
      await settle(tester);
      final plus = tester.widget<IconTap>(find.byKey(const ValueKey('composer-plus')));
      expect(plus.onPressed, isNotNull, reason: 'this Mac chooses files');
      plus.onPressed!();
      await settle(tester);
      expect(find.text('Send stardust'), findsNothing);
      expect(find.text('Files'), findsOneWidget);
    });

    testWidgets('someone who is no friend by username: the same words are a message, and there is nothing to send souls from', (tester) async {
      final sheet = await loadSheet(tester);
      messages = [
        {...message(1, 'I sent you 20 stardust.\nStardust receipt: $receipt'), 'address': '+15551230042'},
      ];
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 52, people: [Person(address: '+15551230042', name: 'Dad')]), AppState());
      await settle(tester);
      expect(find.byKey(const ValueKey('souls-card-$receipt')), findsNothing);
      expect(find.textContaining('Stardust receipt', findRichText: true), findsOneWidget);
    });
  });
}
