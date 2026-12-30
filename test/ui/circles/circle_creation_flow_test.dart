import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/inbox.dart' show InboxContact;
import 'package:ghost_messaging/inbox/people.dart';
import 'package:ghost_messaging/invites/invite_seal.dart';
import 'package:ghost_messaging/invites/text_invites.dart';
import 'package:ghost_messaging/ui/circles/circle_device.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart';
import 'package:ghost_messaging/ui/circles/circle_paid.dart';

import '../../support/list_harness.dart';
import '../../support/listed_friends.dart';

class _NoPayments extends CircleDevice {
  const _NoPayments();

  @override
  bool get paidCircles => false;
  @override
  bool get restrictPayments => true;
}

class _LocalWallet extends NewCirclePricing {
  @override
  String get wallet => '0x7E5F4552091A69125d5DfCb7b8C2659029395Bdf';
}

class _FakeTexts extends Fake implements TextInvites {
  final calls = <List<String>>[];
  @override
  Future<List<TextInvitee>> send(List<TextInvitee> who, WaitingInvite invite, String words) async {
    expect(words, contains(invite.link));
    calls.add(who.map((x) => x.number).toList());
    return calls.length == 1 ? [who.last] : [];
  }
}

void main() {
  setUpAll(() async {
    final font = FontLoader('Inter Variable')
      ..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)));
    await font.load();
  });
  setUp(() => ListPhone(const []).install());

  Finder key(String name) => find.byKey(ValueKey(name));
  Future<void> tap(WidgetTester t, String id) async {
    final target = key(id);
    await t.ensureVisible(target);
    await settle(t);
    await t.tap(target);
    await settle(t);
  }

  Future<void> preview(WidgetTester t, String name) async {
    if (!const bool.fromEnvironment('CIRCLE_PREVIEW')) return;
    final image = await captureImage(find.byType(NewCircleScreen).first.evaluate().first);
    final bytes = (await t.runAsync(() => image.toByteData(format: ui.ImageByteFormat.png)))!;
    File('build/username-release/circle-$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
    image.dispose();
  }

  for (final wide in [false, true]) {
    testWidgets('grouped sources preserve choices and ask before texting (${wide ? 'desktop' : 'phone'})', (t) async {
      final people = Buddies(ListedFriends())
        ..all = [
          const Buddy(username: 'mira.chen', id: 'mira', key: '1', name: 'Mira Chen'),
          const Buddy(username: 'theo.grant', id: 'theo', key: '2', name: 'Theo Grant'),
          const Buddy(username: 'jules.ortiz', id: 'jules', key: '3', name: 'Jules Ortiz'),
          for (var i = 0; i < 250; i++) Buddy(username: 'studio$i', id: 'u$i', key: 'k$i', name: 'Studio $i'),
        ];
      final texts = _FakeTexts();
      final shared = <String>[];
      var made = 0;
      final page = NewCircleScreen(
        buddies: people,
        canText: true,
        texts: texts,
        pricing: _LocalWallet(),
        contacts: () async => gather(
          const [PhoneContact(address: '+14155550125', name: 'Daniel Lee'), PhoneContact(address: '+14155550126', name: 'Elena Rose')],
          const [
            InboxContact(network: 'telegram', id: '1', name: 'Hana Cho', number: '+14155550128'),
            InboxContact(network: 'telegram', id: '2', name: 'Tess Blake', number: '+14155550129'),
          ],
        ),
        make: ({required String name, String? hue, String icon = 'users', String? picture, List<CircleSpace>? spaces}) async {
          made++;
          return Circle(
            seed: 'a' * 64,
            owner: '',
            manifest: CircleManifest(owner: '', name: name, hue: hue ?? 'blue'),
          );
        },
        share: (_, picked) async {
          shared.addAll(picked.map((b) => b.id));
          return [];
        },
      );
      await pumpScreen(
        t,
        await loadSheet(t),
        page,
        AppState(),
        size: wide ? const Size(1140, 870) : const Size(390, 844),
        theme: 'dark',
        platform: wide ? 'desktop' : 'mobile',
      );
      final layout = wide ? 'desktop' : 'phone';
      await t.enterText(find.byType(EditableText).first, 'Night Owls');
      await settle(t);
      await preview(t, '$layout-details');
      await tap(t, 'circle-make');
      await t.tap(find.text('Paid').first);
      await settle(t);
      await t.enterText(find.descendant(of: key('new-circle-price'), matching: find.byType(EditableText)), '25');
      await settle(t);
      await preview(t, '$layout-paid');
      await t.tap(find.text('Free').first);
      await settle(t);
      expect(key('new-circle-price'), findsNothing);
      await tap(t, 'circle-make');
      expect(key('new-circle-friend-u89'), findsNothing, reason: 'The default view is a short list');
      await tap(t, 'new-circle-friend-mira');
      await preview(t, '$layout-directory');
      await tap(t, 'circle-source-friends');
      final search = find.descendant(of: key('new-circle-search'), matching: find.byType(EditableText));
      await t.enterText(search, '@studio89');
      await settle(t);
      await tap(t, 'new-circle-friend-u89');
      await t.enterText(search, '');
      await settle(t);
      await tap(t, 'circle-filter-all');
      await tap(t, 'circle-source-connections');
      expect(find.text('Hana Cho'), findsWidgets);
      expect(find.text('Daniel Lee'), findsNothing);
      await tap(t, 'new-circle-contact-n:4155550128');
      await tap(t, 'circle-filter-contacts');
      expect(find.text('Daniel Lee'), findsWidgets);
      await tap(t, 'new-circle-contact-n:4155550125');
      await tap(t, 'circle-unpick-b:mira');
      await tap(t, 'circle-filter-all');
      await tap(t, 'circle-source-selected');
      expect(key('new-circle-friend-u89'), findsOneWidget);
      expect(key('new-circle-friend-mira'), findsNothing);
      await tap(t, 'circle-make');
      await preview(t, '$layout-review');
      expect(made, 0);
      expect(texts.calls, isEmpty);
      await tap(t, 'circle-make');
      expect(made, 1);
      expect(shared, ['u89']);
      expect(texts.calls, isEmpty);
      expect(key('circle-skip-texts'), findsOneWidget);
      await tap(t, 'circle-send-texts');
      expect(texts.calls.single, ['+14155550128', '+14155550125']);
      await tap(t, 'circle-send-texts');
      expect(texts.calls.last, ['+14155550125'], reason: 'Retry only failed texts');
      expect(made, 1);
      expect(shared, ['u89']);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 8));
    });
  }

  testWidgets('a typed number persists through search and skipping its separate review sends nothing', (t) async {
    final texts = _FakeTexts();
    var created = 0;
    final page = NewCircleScreen(
      buddies: Buddies(ListedFriends()),
      contacts: () async => const [],
      canText: true,
      texts: texts,
      make: ({required String name, String? hue, String icon = 'users', String? picture, List<CircleSpace>? spaces}) async {
        created++;
        return Circle(
          seed: 'b' * 64,
          owner: '',
          manifest: CircleManifest(owner: '', name: name, hue: hue ?? 'blue'),
        );
      },
    );
    await pumpScreen(t, await loadSheet(t), page, AppState(), size: const Size(390, 844));
    await t.enterText(find.byType(EditableText).first, 'Friday');
    await settle(t);
    await tap(t, 'circle-make');
    await tap(t, 'circle-make');
    final search = find.descendant(of: key('new-circle-search'), matching: find.byType(EditableText));
    await t.enterText(search, '+14155550127');
    await settle(t);
    await tap(t, 'new-circle-contact-n:4155550127');
    await t.enterText(search, 'Someone else');
    await settle(t);
    await tap(t, 'circle-make');
    await tap(t, 'circle-make');
    expect(created, 1);
    expect(texts.calls, isEmpty);
    expect(find.textContaining('+14155550127'), findsWidgets);
    await tap(t, 'circle-skip-texts');
    expect(key('circle-send-texts'), findsNothing);
    expect(texts.calls, isEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('restricted devices cannot offer paid access or paid posts', (t) async {
    await pumpScreen(t, await loadSheet(t), const NewCircleScreen(device: _NoPayments()), AppState(), size: const Size(320, 640));
    await t.enterText(find.byType(EditableText).first, 'Films');
    await settle(t);
    await tap(t, 'circle-make');
    expect(key('new-circle-membership'), findsNothing);
    expect(key('new-circle-posting'), findsNothing);
    expect(find.text('Make a circle paid from Uplink on Android or a computer.'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
