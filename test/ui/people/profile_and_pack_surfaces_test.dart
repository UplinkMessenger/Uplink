// Smaller screens around the profile: an empty friends page, the watch list, the resource pack shelf, a payment request
// card and the profile frames.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/packs/resource_pack.dart';
import 'package:ghost_messaging/ui/people/me.dart';
import 'package:ghost_messaging/ui/name_tags/name_tags.dart';
import 'package:ghost_messaging/ui/people/profile.dart';
import 'package:ghost_messaging/ui/look/resource_packs_ui.dart';
import 'package:ghost_messaging/ui/wallet/wallet_cards.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/pay_card.dart';
import '../../support/list_harness.dart';
import '../../support/wallet_harness.dart' show mayaAddress;

Future<void> _show(WidgetTester tester, Widget child) async {
  ListPhone(const []).install();
  await pumpScreen(tester, await loadSheet(tester), child, AppState());
  await settle(tester);
}

Finder _key(String id) => find.byKey(ValueKey(id));

class _Catalog extends ResourcePacks {
  _Catalog(Directory directory) : super(root: directory);
  @override
  Future<List<PackEntry>> hub() async => const [
    PackEntry(id: 'lake', name: 'Lake', author: 'Alice', commit: '123', tags: ['evening']),
    PackEntry(id: 'sunrise', name: 'Sunrise', author: 'Bo', commit: '456'),
  ];
}

void main() {
  testWidgets('a profile without a username explains why a buddy request cannot be sent', (tester) async {
    await _show(tester, const BuddiesScreen());
    expect(find.textContaining('Choose a username first'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
  });
  testWidgets('a new watch list explains where to add handles', (tester) async {
    await _show(tester, WatchListScreen(network: networks.first));
    expect(find.text('Nobody'), findsOneWidget);
    expect(find.text('Add handles from Friends joining.'), findsOneWidget);
  });
  testWidgets('resource packs filter by tag, author and name without fetching an archive', (tester) async {
    final catalog = _Catalog(Directory.systemTemp);
    addTearDown(catalog.dispose);
    await _show(tester, ResourcePackHubScreen(app: AppState(), packs: catalog));
    for (final (term, ids) in [
      ('evening', ['lake']),
      ('BO', ['sunrise']),
      ('Lake', ['lake']),
      ('zzz', <String>[]),
      ('', ['lake', 'sunrise']),
    ]) {
      await tester.enterText(_key('pack-find'), term);
      await settle(tester);
      for (final id in ['lake', 'sunrise']) {
        expect(_key('hub-$id'), ids.contains(id) ? findsOneWidget : findsNothing, reason: term);
      }
      expect(find.text('No pack by that name'), ids.isEmpty ? findsOneWidget : findsNothing);
    }
  });
  testWidgets('a payment request distinguishes the sender, disabled wallet and payment receipt', (tester) async {
    final card = WalletRequest(
      asset: WalletAsset.usdcMonad,
      value: BigInt.from(25000000),
      to: mayaAddress,
      id: 'a1b2c3d4e5f60718',
      note: 'concert tickets',
    );
    final friend = (id: 'maya', name: 'Maya', address: '@maya', write: (String words) async => throw StateError('should not send'));
    await _show(
      tester,
      Column(
        children: [
          WalletRequestCard(card: card, friend: friend, mine: true),
          WalletRequestCard(card: card, friend: friend, mine: false, on: false),
          WalletRequestCard(card: card, friend: friend, mine: false, paid: true),
        ],
      ),
    );
    expect(find.text('concert tickets'), findsNWidgets(3));
    for (final text in ['You asked Maya', 'Add the Wallet plugin', 'Check your payment status']) {
      final target = find.textContaining(text);
      expect(target, findsOneWidget);
      await tester.tap(target, warnIfMissed: false);
      await settle(tester);
      expect(find.text('concert tickets'), findsNWidgets(3));
    }
  });
  test('all profile frames draw both layers without moving the card or leaking canvas state', () {
    const size = Size(304, 404);
    final rect = ProfileFramePainter.cardIn(size);
    expect(rect.center, size.center(Offset.zero));
    expect(rect.width, closeTo(200, 0.001));
    expect(profileFrames, isNotEmpty);
    for (final frame in profileFrames) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final count = canvas.getSaveCount();
      for (final behind in [true, false]) {
        final painter = ProfileFramePainter(frame, behind: behind);
        painter.paint(canvas, size);
        expect(canvas.getSaveCount(), count, reason: frame.id);
        expect(painter.shouldRepaint(ProfileFramePainter(frame, behind: !behind)), isTrue);
      }
      final picture = recorder.endRecording();
      expect(picture.approximateBytesUsed, greaterThan(0), reason: frame.id);
      picture.dispose();
    }
  });
}
