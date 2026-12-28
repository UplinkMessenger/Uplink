import 'dart:async';

import 'package:ghost_messaging/ui/common/boned.dart' show BonedList;
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart' show QrView;
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/people.dart';
import 'package:ghost_messaging/invites/invite_relay.dart';
import 'package:ghost_messaging/invites/invite_seal.dart';
import 'package:ghost_messaging/invites/pending_invites.dart';
import 'package:ghost_messaging/invites/text_invites.dart';
import 'package:ghost_messaging/kit/gradient_fill.dart' show GradientFill;
import 'package:ghost_messaging/kit/semantic_colors.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/people/invite_people.dart';
import 'package:ghost_messaging/ui/spaces/space_invite.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart' show loadSheet, pumpScreen, settle;
import '../../support/listed_friends.dart';

// Adding people to a space or circle (lib/ui/people/invite_people.dart, lib/invites/).
//
// Pictures, with THEME_SHOTS=1: build/invite_people/<look>-<brightness>-<width>-<state>.png.

const _friends = [
  Buddy(username: 'maya', id: 'maya-id', key: 'k', name: 'Maya Chen'),
  Buddy(username: 'sam', id: 'sam-id', key: 'k', name: 'Sam Ortiz'),
  Buddy(username: 'riley', id: 'riley-id', key: 'k', name: 'Riley Fox'),
];

/// The phone's contacts: one a friend by number (on Uplink), the rest not on it.
final _contacts = gather(const [
  PhoneContact(address: '+15550100142', name: 'Alex Rivera', label: 'Mobile'),
  PhoneContact(address: '(555) 010-0177', name: 'Bea Okafor'),
  PhoneContact(address: '+447700900123', name: 'Callum Reid'),
  PhoneContact(address: '+15550100155', name: 'Theo Park', friend: true),
  PhoneContact(address: '+15550100166', name: 'Dana Whit'),
], const []);

final _channel = VoiceChannel(seed: 'a' * 64, name: 'Friday hang');

/// The inviting install's key, which signs each copy left.
final _inviter = NetKeys.generate();

/// The relay's keeper of invites, in memory, as services/relay/lib/invites.dart answers: the install that verified [verified]
/// is the one handed its invites.
class _Relay {
  _Relay({this.verified});
  String? verified;
  final waiting = <String, List<Map<String, Object>>>{};
  final asked = <Map<String, Object?>>[];
  var next = 0;

  Future<Map<String, dynamic>> ask(Map<String, Object?> what) async {
    asked.add(what);
    switch (what['dir']) {
      case 'invite':
        for (final e in what['list'] as List) {
          final m = e as Map;
          final list = waiting[m['h'] as String] ??= [];
          list.removeWhere((x) => m['t'] != null && x['t'] == m['t']);
          list.add({'i': 'i${next++}', 'b': m['b'] as String, 'at': 1763380800000, if (m['t'] != null) 't': m['t'] as String});
        }
        return {'dir': 'invite', 'left': (what['list'] as List).length};
      case 'invites':
        if (verified == null || numberHash(verified!) != what['h']) throw const InviteRelayError('Verify this number first.');
        return {'dir': 'invites', 'h': what['h'], 'list': [for (final e in waiting[what['h']] ?? const <Map<String, Object>>[]) {'i': e['i'], 'b': e['b'], 'at': e['at']}]};
      case 'invites-drop':
        final ids = (what['ids'] as List).toSet();
        waiting[what['h'] as String]?.removeWhere((e) => ids.contains(e['i']));
        return {'dir': 'invites-drop', 'left': waiting[what['h']]?.length ?? 0};
    }
    throw StateError('${what['dir']}');
  }
}

class _Offers implements InviteOffers {
  final offered = <WaitingInvite>[];
  bool holds = true;
  @override
  bool offer(WaitingInvite invite) {
    offered.add(invite);
    return holds;
  }
}

class _Opener extends StatefulWidget {
  const _Opener(this.open);
  final void Function(BuildContext context) open;
  @override
  State<_Opener> createState() => _OpenerState();
}

class _OpenerState extends State<_Opener> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.open(context);
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

/// The page under a sheet drawn on its own, with the scrim its route would lay.
class _Under extends StatelessWidget {
  const _Under(this.child);
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ColoredBox(color: t.color('app-paper'), child: ColoredBox(color: t.sheetScrim, child: child));
  }
}

Future<void> _fonts() async {
  Future<void> family(String name, String file) async {
    final loader = FontLoader(name)..addFont(File(file).readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  }

  await family('Inter Variable', 'assets/fonts/InterVariable-latin.ttf');
  await family('JetBrains Mono Variable', 'assets/fonts/JetBrainsMonoVariable-latin.ttf');
  await family('Arimo', 'assets/fonts/ArimoVariable.ttf');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The slow sealing done in place: a widget test's clock is its own, and another isolate's answer would wait on it.
  setUp(() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    m.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });

  group('the sealed copy', () {
    const hers = '+15550100199';
    final invite = WaitingInvite(kind: 'space', link: _channel.link, name: 'Friday hang', by: 'Matt');

    test('opens for the number it was sealed for, and for no other; the relay\'s hash is not its key', () async {
      final blob = await sealInvite(hers, invite);
      final back = (await openInvite(hers, blob))!;
      expect((back.kind, back.link, back.name, back.by), ('space', _channel.link, 'Friday hang', 'Matt'));
      expect(back.signer, isNull, reason: 'not signed');
      expect(await openInvite('+15550100198', blob), isNull);
      expect(utf8.decode(base64Decode(blob), allowMalformed: true), isNot(contains('Friday')), reason: 'sealed, not encoded');
      final salt = base64Decode(blob).sublist(1, 17);
      expect(NetCrypto.hex(await sealKey(hers, salt)), isNot(numberHash(hers)));
      expect(await sealInvite(hers, invite), isNot(blob), reason: 'a fresh salt each time: one guess at a number opens one blob');
    });

    test('a signature names the install that signed it for this number, and no other number', () async {
      final keys = NetKeys.generate();
      final sig = NetCrypto.sign(keys, inviteSigned(hers, invite));
      final blob = await sealInvite(hers, invite, publicKey: keys.public, signature: sig);
      expect((await openInvite(hers, blob))!.signer, keys.id);
      // The same signature moved to another number's invite does not check out.
      final moved = await sealInvite('+15550100198', invite, publicKey: keys.public, signature: sig);
      expect((await openInvite('+15550100198', moved))!.signer, isNull);
      // A friend's name is shown only where the friend's install signed it.
      final buddies = Buddies(ListedFriends([Buddy(username: 'maya', id: keys.id, key: 'k', name: 'Maya Chen')]));
      expect(inviteFrom((await openInvite(hers, blob))!, buddies: buddies), isNot('Maya Chen'), reason: 'before the friends are read');
      await buddies.start();
      expect(inviteFrom((await openInvite(hers, blob))!, buddies: buddies), 'Maya Chen');
      final forged = await sealInvite(hers, const WaitingInvite(kind: 'space', link: 'https://gogho.st/join/#x', name: 'Family', by: 'Mom'));
      expect(inviteFrom((await openInvite(hers, forged))!, buddies: buddies), 'Someone (not a friend)', reason: 'never the name written in it');
    });

    test('kept by the hash the relay links a verified number by (Handles.keyOf), however the number is written', () {
      expect(numberHash(hers), NetCrypto.hex(NetCrypto.sha256(utf8.encode('ghost-handle v1|phone|$hers'))));
      expect(numberHash(hers), handleKey('phone', hers));
      for (final written in ['(555) 010-0199', '555.010.0199', '1 555 010 0199', '+1 555 010 0199']) {
        expect(inviteNumber(written), hers, reason: written);
      }
      expect(inviteNumber('07700 900123'), isNull, reason: 'a local number abroad has no country to key it by');
      expect(inviteNumber('+447700900123'), '+447700900123');
    });

    test('a contact saved without a country is taken as North American only where the inviter\'s own number is', () {
      expect(copyNumber('+447700900123'), '+447700900123', reason: 'a "+" says its country');
      expect(copyNumber('(555) 010-0177', own: '+15550100100'), '+15550100177');
      expect(copyNumber('(555) 010-0177'), isNull, reason: 'the inviter\'s country unknown');
      expect(copyNumber('98765 43210', own: '+919800000000'), isNull, reason: 'an Indian mobile is not an American number');
      expect(copyNumber('138 1234 5678', own: '+8613800000000'), isNull, reason: 'nor a Chinese one');
    });

    test('only an invite to a place in the app opens: another address is not offered', () async {
      final salt = List.filled(16, 7);
      final odd = base64Encode([2, ...salt, ...NetCrypto.seal(await sealKey(hers, salt), utf8.encode(jsonEncode({'v': 1, 'k': 'space', 'l': 'https://example.com/x', 'n': 'X', 'by': ''})))]);
      expect(await openInvite(hers, odd), isNull);
    });

    test('the text says who invited them, to what, and the link; without a name, nobody\'s', () {
      expect(inviteText(me: 'Matt', name: 'Friday hang', link: 'L'), 'Matt invited you to join Friday hang on Uplink: L');
      expect(inviteText(me: ' ', name: 'Book club', link: 'L'), 'You\'re invited to join Book club on Uplink: L');
    });
  });

  group('texts and copies', () {
    test('no number, signer or relay is consulted without a reached off-app recipient', () async {
      final sent = <String>[];
      final texts = TextInvites(
        sendText: (to, _) async {
          sent.add(to.single);
          if (sent.length == 2) throw Exception('no signal');
          return 1;
        },
        ask: (_) => fail('unexpected relay request'),
        ownNumber: () => fail('unexpected number lookup'),
        signer: () => fail('unexpected signer lookup'),
      );
      final invite = WaitingInvite(kind: 'space', link: _channel.link, name: 'Friday hang', by: 'Matt');
      const onApp = TextInvitee('Theo', '+15550100155', onGhost: true);
      const failed = TextInvitee('Dana', '+15550100166');
      expect(await texts.leave([], invite), 0);
      expect(await texts.leave([onApp], invite), 0);
      expect(await texts.send([onApp, failed], invite, 'words'), [failed]);
      expect(sent, [onApp.number, failed.number]);
      expect(await texts.left, 0);
    });

    test('a malformed relay count stops delivery', () async {
      final texts = TextInvites(
        ask: (_) async => {'left': 'one'},
        ownNumber: () async => null,
        signer: () => null,
      );
      final invite = WaitingInvite(kind: 'space', link: _channel.link, name: 'Friday hang', by: 'Matt');
      await expectLater(texts.leave(const [TextInvitee('Dana', '+15550100166')], invite), throwsFormatException);
    });

    test('one text each, and a copy left for each reached who has a whole number and is not on the app', () async {
      final sent = <(List<String>, String)>[];
      final relay = _Relay();
      final texts = TextInvites(
        sendText: (to, words) async {
          if (to.single == '+15550100166') throw Exception('no signal');
          sent.add((to, words));
          return 1;
        },
        ask: relay.ask,
        ownNumber: () async => '+15550100100',
        signer: () => KeysSigner(_inviter),
      );
      final invite = WaitingInvite(kind: 'circle', link: 'https://gogho.st/join/#c.${'b' * 64}.Qm9vaw', name: 'Book club', by: 'Matt');
      final failed = await texts.send(const [
        TextInvitee('Alex', '+15550100142'),
        TextInvitee('Bea', '(555) 010-0177'),
        TextInvitee('Local', '07700 900123'),
        TextInvitee('Theo', '+15550100155', onGhost: true),
        TextInvitee('Dana', '+15550100166'),
      ], invite, 'words');
      expect(failed.map((f) => f.name), ['Dana']);
      expect(sent.map((s) => s.$1.single), ['+15550100142', '(555) 010-0177', '07700 900123', '+15550100155'], reason: 'never one group text');
      expect(await texts.left, 2, reason: 'Alex and Bea: not the local number, not Theo on the app, not Dana unreached');
      expect(relay.waiting.keys.toSet(), {numberHash('+15550100142'), numberHash('+15550100177')});
      expect(jsonEncode(relay.asked), isNot(contains('5550100142')), reason: 'the relay is told no number');
      // The same invite again replaces the copy before.
      await texts.leave(const [TextInvitee('Alex', '+15550100142')], invite);
      expect(relay.waiting[numberHash('+15550100142')], hasLength(1));
      // Signed by this install for each number.
      expect((await openInvite('+15550100142', relay.waiting[numberHash('+15550100142')]!.single['b'] as String))!.signer, _inviter.id);
      // Where the inviter's own country is not known, the contact saved without one gets no copy.
      final unsure = TextInvites(sendText: (_, _) async => 1, ask: relay.ask, ownNumber: () async => null);
      expect(await unsure.leave(const [TextInvitee('Bea', '(555) 010-0188'), TextInvitee('Alex', '+15550100143')], invite), 1);
    });
  });

  group('taken once the number is verified', () {
    const hers = '+15550100199';
    final space = WaitingInvite(kind: 'space', link: _channel.link, name: 'Friday hang', by: 'Matt');
    final circle = WaitingInvite(kind: 'circle', link: 'https://gogho.st/join/#c.${'b' * 64}.Qm9vaw', name: 'Book club', by: 'Maya');

    test('fetched, opened, offered, and dropped from the relay once held; one not held stays', () async {
      final relay = _Relay(verified: hers);
      await TextInvites(sendText: (_, _) async => 1, ask: relay.ask, ownNumber: () async => null).leave(const [TextInvitee('her', hers)], space);
      await TextInvites(sendText: (_, _) async => 1, ask: relay.ask, ownNumber: () async => null).leave(const [TextInvitee('her', hers)], circle);
      // Something sealed for another number under hers: dropped, never offered.
      relay.waiting[numberHash(hers)]!.add({'i': 'junk', 'b': await sealInvite('+15550100198', space), 'at': 0});
      final offers = _Offers();
      final p = PendingInvites(ask: relay.ask, offers: offers);
      expect(await p.take(hers), 2);
      expect(relay.asked.last['ids'], ['i0', 'i1', 'junk'], reason: 'drop in the order supplied by the relay');
      expect(offers.offered.map((o) => (o.kind, o.name, o.by)), [('space', 'Friday hang', 'Matt'), ('circle', 'Book club', 'Maya')]);
      expect(relay.waiting[numberHash(hers)], isEmpty);

      await TextInvites(sendText: (_, _) async => 1, ask: relay.ask, ownNumber: () async => null).leave(const [TextInvitee('her', hers)], space);
      offers.holds = false;
      expect(await p.take(hers), 0);
      expect(relay.waiting[numberHash(hers)], hasLength(1), reason: 'not held here: asked for again next time');
    });

    test('a space from a waiting invite is offered, not joined: not among the spaces until Join', () async {
      final v = Voice.instance;
      addTearDown(v.clearTestSpaces);
      final c = VoiceChannel(seed: 'c' * 64, name: 'Stranger\'s room', kind: SpaceKind.text);
      final invite = WaitingInvite(kind: 'space', link: c.link, name: c.name, by: 'Mom');
      expect(await const AppInviteOffers().offer(invite), isTrue, reason: 'held here, so the relay\'s copy can go');
      expect(v.own.any((o) => o.seed == c.seed), isFalse, reason: 'nothing joined, named or held before Join');
      expect(v.offers.map((o) => o.channel.seed), [c.seed]);
      expect((v.ringing?.offer, v.ringing?.from), (true, 'Someone (not a friend)'), reason: 'never the name written in it');
      // Not now keeps it, for the next time the app opens; it is still not among the spaces.
      await v.dismissRing();
      expect(v.ringing, isNull);
      expect(v.offers, hasLength(1));
      expect(v.own.any((o) => o.seed == c.seed), isFalse);
      // Join puts it among the spaces.
      await v.acceptOffer(v.offers.single);
      expect(v.own.any((o) => o.seed == c.seed), isTrue);
      expect(v.offers, isEmpty);
    });

    test('asked when the number is verified and the relay met, not before; not again within the hour', () async {
      final relay = _Relay(verified: hers);
      final places = ValueNotifier(0);
      var clock = DateTime(2026, 11, 17, 12);
      // Invites share the profile's running core and its clock once the account has started.
      final me = Me.forTest()..curlNow = () => clock;
      await me.start(MemoryMeStore(), ValueNotifier(0), () => null);
      addTearDown(me.seat.end);
      final p = PendingInvites(me: me, ask: relay.ask, offers: _Offers(), now: () => clock, waitFor: places);
      p.start();
      int asks() => relay.asked.where((a) => a['dir'] == 'invites').length;
      await me.followPhone((_) async => {'ready': true, 'links': const {}});
      expect(me.ready, isTrue);
      expect(me.number, isNull);
      expect(asks(), 0, reason: 'no number verified');
      await me.followPhone((_) async => {'ready': true, 'links': {'phone': hers}});
      expect(me.number, hers);
      expect(asks(), 0, reason: 'the circles and spaces have not started: an offer would be written over');
      places.value++;
      await me.seat.running.settled;
      expect(asks(), 1);
      await me.setProfile(status: 'Back');
      await me.seat.running.settled;
      expect(asks(), 1, reason: 'not again within the hour');
      clock = clock.add(const Duration(minutes: 61));
      await me.setProfile(status: 'Away');
      await me.seat.running.settled;
      expect(asks(), 2);
    });
  });

  group('the sheet', () {
    late Buddies buddies;

    Future<void> open(WidgetTester tester, {List<Buddy> friends = _friends, List<Someone>? contacts, Future<List<Someone>>? loading, TextInvites? texts, bool canText = true, Set<String> inSpace = const {'riley-id'}, List<List<String>>? sent}) async {
      tester.view.physicalSize = const Size(412, 892) * 2.0;
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      buddies = Buddies(ListedFriends(friends));
      await tester.runAsync(buddies.start);
      final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
      installSettingsStyles(sheet);
      final state = AppState();
      await tester.pumpWidget(AppScope(
        state: state,
        child: WidgetsApp(
          color: const Color(0xFF000000),
          pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
          builder: (context, child) => GlacierTheme(sheet: sheet, attrs: ghostAttrs(state, 'mobile'), child: InkOverrides(child: GlacierToastProvider(child: child!))),
          home: _Opener((context) => showSpaceInvite(
                context,
                _channel,
                buddies: buddies,
                inSpace: inSpace,
                contacts: () => loading ?? Future.value(contacts ?? _contacts),
                texts: texts,
                canText: canText,
                send: (c, fs) async {
                  sent?.add([for (final f in fs) f.username]);
                  return const [];
                },
              )),
        ),
      ));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('friends are usable while contacts load and the temporary rows give way to contacts', (tester) async {
      final loading = Completer<List<Someone>>();
      await open(tester, loading: loading.future);
      expect(find.text('Maya Chen'), findsOneWidget);
      expect(find.byType(BonedList), findsOneWidget);
      final search = tester.widget<GlacierSearchField>(find.byKey(const ValueKey('invite-search')));
      await tester.tap(find.text('Maya Chen'));
      await tester.pump();
      expect(tester.widget(find.byKey(const ValueKey('invite-search'))), same(search));
      loading.complete(_contacts);
      await tester.pump();
      await tester.pump();
      expect(find.byType(BonedList), findsNothing);
      expect(find.text('Alex Rivera'), findsOneWidget);
      expect(tester.widget(find.byKey(const ValueKey('invite-search'))), same(search));
      await tester.enterText(find.byType(EditableText), 'alex');
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Maya Chen'), findsNothing);
      expect(find.text('Alex Rivera'), findsOneWidget);
      expect(tester.widget(find.byKey(const ValueKey('invite-search'))), same(search));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an empty phone book arriving after a wait removes the loading rows and preserves the pick', (tester) async {
      final loading = Completer<List<Someone>>();
      await open(tester, loading: loading.future);
      expect(find.byType(BonedList), findsOneWidget);
      await tester.tap(find.text('Maya Chen'));
      await tester.pump();
      loading.complete(const []);
      await tester.pump();
      await tester.pump();
      expect(find.byType(BonedList), findsNothing);
      expect(find.text('Send invite'), findsOneWidget);
      expect(find.text('Maya Chen'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('friends on Uplink first, then the contacts; a search narrows both', (tester) async {
      await open(tester);
      final order = [for (final name in ['Maya Chen', 'Riley Fox', 'Sam Ortiz', 'Theo Park', 'Alex Rivera', 'Bea Okafor', 'Callum Reid', 'Dana Whit']) tester.getTopLeft(find.text(name)).dy];
      expect(order, [...order]..sort(), reason: 'friends (by username and by number) by name, then the contacts');
      expect(find.text('On Uplink'), findsOneWidget);
      expect(find.text('Contacts · invited by text'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Theo Park, on Uplink')), findsOneWidget);
      expect(find.text('In the space'), findsOneWidget, reason: 'Riley is in it');
      await tester.enterText(find.byType(EditableText), 'bea');
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Bea Okafor'), findsOneWidget);
      expect(find.text('Maya Chen'), findsNothing);
      await tester.enterText(find.byType(EditableText), 'Zelda');
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Nobody called "Zelda". Type a whole number to text an invite to it.'), findsOneWidget);
      expect(find.text('Bea Okafor'), findsNothing);
      // A whole number nobody has is offered to text.
      await tester.enterText(find.byType(EditableText), '555 010 0188');
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Not in your contacts · by text'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a friend and two contacts: asked first, then the friend sent it in the app and each contact texted', (tester) async {
      final texted = <(String, String)>[];
      final relay = _Relay();
      final sent = <List<String>>[];
      await open(tester, sent: sent, texts: TextInvites(sendText: (to, words) async {
            texted.add((to.single, words));
            return 1;
          }, ask: relay.ask, ownNumber: () async => '+15550100100'));
      await tester.tap(find.text('Maya Chen'));
      await tester.tap(find.text('Alex Rivera'));
      await tester.tap(find.text('Bea Okafor'));
      await tester.pump();
      expect(find.text('Send 3 invites'), findsOneWidget);
      expect(find.text('1 in the app, 2 by text'), findsOneWidget);
      await tester.tap(find.text('Send 3 invites'));
      await tester.pump();
      expect(find.text('Send 2 invites by text?'), findsOneWidget);
      expect(sent, isEmpty, reason: 'nothing goes before the texts are agreed to');
      expect(texted, isEmpty);
      // Back, then again, and Send.
      await tester.tap(find.text('Back'));
      await tester.pump();
      expect(find.text('Send 2 invites by text?'), findsNothing);
      await tester.tap(find.text('Send 3 invites'));
      await tester.pump();
      await tester.tap(find.text('Send 2 texts'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      expect(sent, [
        ['maya'],
      ]);
      // Under the name this install goes by (none in a test: "You're invited …").
      final words = inviteText(me: inviterName(), name: 'Friday hang', link: _channel.link);
      expect(texted, [('+15550100142', words), ('(555) 010-0177', words)]);
      expect(relay.waiting.keys.toSet(), {numberHash('+15550100142'), numberHash('+15550100177')}, reason: 'waiting for them on the relay');
      expect(find.text('Invited 3'), findsWidgets);
      expect(find.text('Invite people'), findsNothing, reason: 'the sheet goes');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('with no texts here (an iPhone of its own) the share sheet opens with the words', (tester) async {
      final shared = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        if (call.method == 'shareText') shared.add((call.arguments as Map)['text'] as String);
        return null;
      });
      final relay = _Relay();
      await open(tester, canText: false, texts: TextInvites(sendText: (_, _) async => throw StateError('no texts here'), ask: relay.ask));
      await tester.tap(find.text('Alex Rivera'));
      await tester.pump();
      await tester.tap(find.text('Send invite'));
      await tester.pump();
      expect(find.text('Share the invite with Alex Rivera?'), findsOneWidget);
      await tester.tap(find.text('Share invite'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      expect(shared, [inviteText(me: inviterName(), name: 'Friday hang', link: _channel.link)]);
      expect(relay.asked, isEmpty, reason: 'no copies: the share sheet does not say whether it went, or to whom');
      await tester.pumpWidget(const SizedBox());
    });

    /// The sheet drawn on its own, for what the route does not change.
    Future<void> bare(WidgetTester tester, {Buddy? Function(String number)? buddyOf, TextInvites? texts, List<List<String>>? sent}) async {
      tester.view.physicalSize = const Size(412, 892) * 2.0;
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      buddies = Buddies(ListedFriends(_friends));
      await tester.runAsync(buddies.start);
      final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
      installSettingsStyles(sheet);
      final state = AppState();
      final target = InviteTarget.space(_channel, send: (_, fs) async {
        sent?.add([for (final f in fs) f.username]);
        return const [];
      }, words: spaceInviteWords(_channel));
      await tester.pumpWidget(AppScope(
        state: state,
        child: WidgetsApp(
          color: const Color(0xFF000000),
          pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
          builder: (context, child) => GlacierTheme(sheet: sheet, attrs: ghostAttrs(state, 'mobile'), child: InkOverrides(child: GlacierToastProvider(child: child!))),
          home: InvitePeopleSheet(target: target, buddies: buddies, contacts: () async => _contacts, texts: texts, compose: (_) {}, me: '', canText: true, buddyOf: buddyOf),
        ),
      ));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('a friend by number drawn as a friend, saying a text opens in the app; one who is a username friend is listed once', (tester) async {
      await bare(tester, buddyOf: (_) => null);
      expect(find.text('+15550100155 · text, opens in the app'), findsOneWidget);
      expect(find.text('+15550100155'), findsNothing, reason: 'a number alone is for contacts not on the app');
      await tester.pumpWidget(const SizedBox());

      // Theo's number is Maya's install: one row, Maya's, sent it in the app.
      final sent = <List<String>>[];
      await bare(tester, buddyOf: (n) => n == '+15550100155' ? _friends.first : null, sent: sent);
      expect(find.text('Theo Park'), findsNothing);
      await tester.tap(find.text('Maya Chen'));
      await tester.pump();
      await tester.tap(find.text('Send invite'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(sent, [
        ['maya'],
      ]);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a number newly matched to a friend is rechecked before a confirmed text goes out', (tester) async {
      Buddy? matched;
      final sent = <List<String>>[];
      final texted = <String>[];
      await bare(tester, buddyOf: (_) => matched, sent: sent, texts: TextInvites(sendText: (to, _) async {
            texted.add(to.single);
            return 1;
          }, ask: _Relay().ask, ownNumber: () async => null));
      await tester.tap(find.text('Theo Park'));
      await tester.pump();
      await tester.tap(find.text('Send invite'));
      await tester.pump();
      expect(find.byKey(const ValueKey('invite-confirm')), findsOneWidget);
      matched = _friends.first;
      await tester.tap(find.byKey(const ValueKey('invite-confirm')));
      await tester.pump();
      expect(texted, isEmpty);
      expect(sent, isEmpty, reason: 'the username was never selected');
      expect(find.byType(InvitePeopleSheet), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('two presses on Send in one frame send once', (tester) async {
      final texted = <String>[];
      await bare(tester, buddyOf: (_) => null, texts: TextInvites(sendText: (to, _) async {
            texted.add(to.single);
            return 1;
          }, ask: _Relay().ask, ownNumber: () async => null));
      await tester.tap(find.text('Alex Rivera'));
      await tester.pump();
      await tester.tap(find.text('Send invite'));
      await tester.pump();
      // Pressed twice before the button can be built again greyed: the press itself, twice over.
      final press = tester.widget<GlacierPressable>(find.descendant(of: find.byKey(const ValueKey('invite-confirm')), matching: find.byType(GlacierPressable))).onPressed!;
      press();
      press();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(texted, ['+15550100142'], reason: 'one text, not two');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('nobody at all: says so, offers a friend, and no button for nobody', (tester) async {
      await open(tester, friends: const [], contacts: const []);
      expect(find.textContaining('No friends here yet'), findsOneWidget);
      expect(find.text('Add a friend'), findsOneWidget);
      expect(find.text('Send invites'), findsNothing);
      expect(find.text('Copy invite link'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('where it opens', () {
    final panel = find.byKey(const ValueKey('action-popover'));
    final send = find.byKey(const ValueKey('invite-send'));
    final button = find.byKey(const ValueKey('opener'));

    /// A page with one button that opens the invite, at [at], and the button pressed.
    Future<void> page(
      WidgetTester tester, {
      String platform = 'desktop',
      Size size = const Size(1100, 760),
      Alignment at = const Alignment(0.6, -0.9),
      TextDirection direction = TextDirection.ltr,
      List<Someone>? contacts,
      void Function(String words)? compose,
      String theme = 'light',
    }) async {
      RightClick.watch();
      await tester.runAsync(_fonts);
      final buddies = Buddies(ListedFriends(_friends));
      await tester.runAsync(buddies.start);
      final state = AppState()..setTheme(theme);
      await pumpScreen(
        tester,
        await loadSheet(tester),
        Align(
          alignment: at,
          child: Builder(
            builder: (context) => IconTap(
              key: const ValueKey('opener'),
              icon: Lucide.userPlus,
              label: 'Invite people',
              onPressed: () => showSpaceInvite(context, _channel, buddies: buddies, inSpace: const {}, contacts: () async => contacts ?? _contacts, compose: compose ?? (_) {}, canText: true, send: (_, _) async => const []),
            ),
          ),
        ),
        state,
        size: size,
        platform: platform,
        direction: direction,
      );
      await tester.tap(button);
      await settle(tester);
    }

    testWidgets('on a computer under its button, with nothing dimmed; a press outside and Escape close it', (tester) async {
      await page(tester);
      final by = tester.getRect(button), box = tester.getRect(panel);
      expect(box.top, closeTo(by.bottom + 5, 1));
      expect(box.right, closeTo(by.right, 1));
      expect(box.width, lessThanOrEqualTo(400));
      for (final b in tester.widgetList<ModalBarrier>(find.byType(ModalBarrier))) {
        expect(b.color?.a ?? 0, 0, reason: 'the page behind is not dimmed');
      }
      // Typed into at once, and a press on the panel itself leaves it, and who is chosen, as they were.
      expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
      await tester.tap(find.text('Maya Chen'));
      await tester.pump();
      await tester.tapAt(box.topLeft + const Offset(250, 14));
      await settle(tester);
      expect(find.text('Send invite'), findsOneWidget);
      await tester.tapAt(const Offset(20, 700));
      await settle(tester);
      expect(panel, findsNothing);
      await tester.tap(button);
      await settle(tester);
      expect(panel, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(panel, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('its rows are a context menu\'s, in size and weight', (tester) async {
      await page(tester);
      final name = tester.widget<Text>(find.text('Maya Chen')).style!, under = tester.widget<Text>(find.text('@maya')).style!;
      final heading = tester.widget<Text>(find.text('On Uplink')).style!;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      unawaited(showChoices(tester.element(button), title: 'Files', choices: [Choice('Copy link', Lucide.link, () {}, hint: 'For anyone')]));
      await settle(tester);
      TextStyle of(String words) => tester.widget<Text>(find.text(words)).style!;
      expect((name.fontSize, name.fontWeight, name.color), (of('Copy link').fontSize, of('Copy link').fontWeight, of('Copy link').color));
      expect((under.fontSize, under.color), (of('For anyone').fontSize, of('For anyone').color));
      expect((heading.fontSize, heading.color), (of('Files').fontSize, of('Files').color));
      await tester.pumpWidget(const SizedBox());
    });

    // Where the list ends lies between two pixels as often as not. A fade that ended there too covered its last row of
    // them in part, and a slice of what is scrolled under it showed.
    testWidgets('its list fades out at the foot, and the fade goes a point past it', (tester) async {
      await page(tester);
      final list = find.byKey(const ValueKey('invite-list')), end = tester.getRect(list).bottom;
      final shade = find.descendant(of: find.ancestor(of: list, matching: find.byType(Stack)).first, matching: find.byType(GradientFill));
      final box = tester.getRect(shade), gradient = tester.widget<GradientFill>(shade).gradient as LinearGradient;
      expect(box.bottom, closeTo(end + 1, 0.01));
      expect(box.top + box.height * gradient.stops![1], closeTo(end, 0.01), reason: 'the card\'s own colour by the list\'s end');
      expect(gradient.colors.sublist(1), everyElement(gradient.colors.last));
      expect(gradient.colors.first.a, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('stays inside a small window, its list scrolled and Send in reach, the QR code and the question too', (tester) async {
      final many = gather([for (var i = 0; i < 40; i++) PhoneContact(address: '+1555010${'$i'.padLeft(4, '0')}', name: 'Person ${'$i'.padLeft(2, '0')}')], const []);
      for (final (size, at) in [(const Size(1100, 760), const Alignment(0.6, -0.9)), (const Size(480, 420), Alignment.topRight), (const Size(360, 460), Alignment.bottomLeft), (const Size(700, 460), Alignment.center)]) {
        final why = '$size $at';
        final window = Offset.zero & size;
        void inside() {
          expect(tester.takeException(), isNull, reason: why);
          final box = tester.getRect(panel);
          expect(window.contains(box.topLeft) && window.contains(box.bottomRight), isTrue, reason: '$why: $box');
        }

        await page(tester, size: size, at: at, contacts: many);
        inside();
        expect(window.contains(tester.getRect(send).bottomRight), isTrue, reason: why);
        await tester.tap(find.byKey(const ValueKey('invite-qr')));
        await settle(tester);
        expect(find.byType(QrView), findsOneWidget, reason: '$why: shown in the panel, which stays');
        inside();
        await tester.ensureVisible(find.byKey(const ValueKey('invite-qr')));
        await tester.tap(find.byKey(const ValueKey('invite-qr')));
        await settle(tester);
        // A number found by the search, the panel as tall as it was, then asked about.
        final tall = tester.getRect(panel);
        await tester.enterText(find.byType(EditableText), 'person 39');
        await settle(tester);
        expect(tester.getRect(panel), tall, reason: '$why: not moved under the words being typed');
        await tester.ensureVisible(find.text('Person 39'));
        await tester.tap(find.text('Person 39'));
        await settle(tester);
        await tester.tap(send);
        await settle(tester);
        inside();
        expect(tester.getRect(find.byKey(const ValueKey('invite-confirm'))).bottom, lessThan(size.height), reason: why);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('read right to left it opens the other way', (tester) async {
      await page(tester, direction: TextDirection.rtl, at: const Alignment(-0.6, -0.9));
      expect(tester.getRect(panel).left, closeTo(tester.getRect(button).left, 1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('from a menu\'s row, beside where the row was', (tester) async {
      await page(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      final context = tester.element(button);
      unawaited(showChoices(context, anchor: const Offset(200, 200), choices: [Choice('Invite people', Lucide.userPlus, () => showSpaceInvite(context, _channel, inSpace: const {}, contacts: () async => _contacts, canText: true))]));
      await settle(tester);
      final row = tester.getRect(find.byKey(const ValueKey('choice-Invite people')));
      await tester.tap(find.byKey(const ValueKey('choice-Invite people')));
      await settle(tester);
      expect(tester.getRect(panel).top, closeTo(row.bottom + 5, 1));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Text an invite closes it and writes the text', (tester) async {
      final texts = <String>[];
      await page(tester, compose: texts.add);
      await tester.tap(find.byKey(const ValueKey('invite-text')));
      await settle(tester);
      expect(texts, [spaceInviteWords(_channel)]);
      expect(panel, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('on a phone still the sheet at the foot, over a dimmed page, at a finger\'s size', (tester) async {
      await page(tester, platform: 'mobile', size: const Size(412, 892));
      expect(panel, findsNothing);
      expect(tester.widgetList<ModalBarrier>(find.byType(ModalBarrier)).any((b) => (b.color?.a ?? 0) > 0), isTrue);
      expect(tester.getRect(send).bottom, greaterThan(800));
      final t = tester.element(find.byType(InvitePeopleSheet)).tokens;
      expect(tester.widget<Text>(find.text('Maya Chen')).style!.fontSize, t.fontSize('md'));
      await tester.pumpWidget(const SizedBox());
    });

    // Beside a context menu, with THEME_SHOTS=1: build/invite_people/popunder-*.png.
    testWidgets('drawn beside a context menu', (tester) async {
      if (Platform.environment['THEME_SHOTS'] != '1') return;
      for (final (name, theme, size, at, direction) in [
        ('dark', 'dark', const Size(1000, 700), const Alignment(0.8, -0.95), TextDirection.ltr),
        ('light', 'light', const Size(1000, 700), const Alignment(0.8, -0.95), TextDirection.ltr),
        ('rtl-dark', 'dark', const Size(1000, 700), const Alignment(-0.8, -0.95), TextDirection.rtl),
        ('small-dark', 'dark', const Size(480, 420), Alignment.topRight, TextDirection.ltr),
      ]) {
        await page(tester, theme: theme, size: size, at: at, direction: direction);
        await tester.tap(find.text('Maya Chen'));
        Future<void> shoot(String name) => tester.runAsync(() async {
              final image = await captureImage(find.byType(WidgetsApp).evaluate().single);
              final png = await image.toByteData(format: ui.ImageByteFormat.png);
              image.dispose();
              File('build/invite_people/popunder-$name.png')
                ..parent.createSync(recursive: true)
                ..writeAsBytesSync(png!.buffer.asUint8List());
            });
        if (size.width > 900) {
          unawaited(showChoices(tester.element(button), title: 'Friday hang', anchor: Offset(direction == TextDirection.ltr ? 250 : 600, 90), choices: [
            Choice('Invite people', Lucide.userPlus, () {}),
            Choice('Copy link', Lucide.link, () {}, hint: 'For anyone who has it'),
            Choice('Search', Lucide.search, () {}),
            Choice('Leave', Lucide.x, () {}, danger: true),
          ]));
        }
        await settle(tester);
        await shoot(name);
        if (name == 'small-dark' || name == 'dark') {
          if (name == 'dark') {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await settle(tester);
          }
          await tester.tap(find.byKey(const ValueKey('invite-qr')));
          await settle(tester);
          await shoot('$name-qr');
        }
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  // The pictures: friends first, contacts, three chosen, and the question before the texts, in Uplink light and dark,
  // on a phone, a Fold open and a computer's window. Each drawn without an exception (an overflow is one).
  testWidgets('drawn in Uplink light and dark, at a phone\'s, a Fold\'s and a computer\'s width', (tester) async {
    final shots = Platform.environment['THEME_SHOTS'] == '1';
    await tester.runAsync(_fonts);
    final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
    installSettingsStyles(sheet);
    final buddies = Buddies(ListedFriends(_friends));
    await tester.runAsync(buddies.start);
    final target = InviteTarget.space(_channel, send: (_, _) async => const [], inside: () => {'riley-id'}, words: spaceInviteWords(_channel));
    const chosen = {'b:maya-id', 'n:5550100142', 'n:5550100177'};
    final widths = {'phone': const Size(412, 892), 'fold': const Size(884, 1060), 'desktop': const Size(1280, 820)};
    for (final (look, b) in [(Look.ghost, 'light'), (Look.ghost, 'dark')]) {
      for (final w in widths.entries) {
        for (final (name, asking) in [('chosen', false), ('confirm', true)]) {
          tester.view.physicalSize = w.value * 2.0;
          tester.view.devicePixelRatio = 2.0;
          tester.view.padding = const FakeViewPadding(top: 48, bottom: 32);
          final state = AppState()
            ..setTheme(b)
            ..setLook(look);
          final shot = '${look.name}-$b-${w.key}-$name';
          await tester.pumpWidget(AppScope(
            state: state,
            child: WidgetsApp(
              key: ValueKey(shot),
              color: const Color(0xFF000000),
              debugShowCheckedModeBanner: false,
              pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder bb) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => bb(c)),
              builder: (context, child) => GlacierTheme(
                sheet: sheet,
                attrs: ghostAttrs(state, w.key == 'desktop' ? 'desktop' : 'mobile'),
                typography: ghostTypography('noto'),
                child: InkOverrides(child: GlacierToastProvider(child: child!)),
              ),
              home: _Under(Center(child: InvitePeopleSheet(
                target: target,
                buddies: buddies,
                contacts: () async => _contacts,
                compose: (_) {},
                me: 'Matt',
                canText: true,
                chosen: chosen,
                asking: asking,
              ))),
            ),
          ));
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
          expect(tester.takeException(), isNull, reason: shot);
          expect(find.text(asking ? 'Send 2 invites by text?' : 'Send 3 invites'), findsOneWidget, reason: shot);
          if (shots) {
            final element = find.byType(WidgetsApp).evaluate().single;
            await tester.runAsync(() async {
              final image = await captureImage(element);
              final png = await image.toByteData(format: ui.ImageByteFormat.png);
              image.dispose();
              File('build/invite_people/$shot.png')
                ..parent.createSync(recursive: true)
                ..writeAsBytesSync(png!.buffer.asUint8List());
            });
          }
        }
      }
    }
    tester.view.reset();
  });
}
