// Controls in a circle that must not act by themselves or for the wrong person: hosting it on this device
// (lib/ui/circles/local_relay_switch.dart), a space's moderation, and giving an admin's rights to a new identity.
import 'package:glacier/glacier.dart' show GlacierSwitch;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/relay_offers.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/spaces/automod_screens.dart';
import 'package:ghost_messaging/ui/circles/blend_ui.dart';
import 'package:ghost_messaging/ui/circles/circle_paid.dart';
import 'package:ghost_messaging/ui/circles/circle_relays_ui.dart';
import 'package:ghost_messaging/ui/circles/local_relay_switch.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart';
import '../../support/host_support.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

Future<void> _show(WidgetTester tester, Widget child) async {
  ListPhone(const []).install();
  await pumpScreen(tester, await loadSheet(tester), child, AppState());
  await settle(tester);
}

Finder _key(String id) => find.byKey(ValueKey(id));

void main() {
  final circles = Circles.instance;
  final owner = NetKeys.generate();
  final key = NetCrypto.hex(owner.public);
  final circle = Circle(
    seed: 'c3' * 32,
    owner: key,
    manifest: CircleManifest(owner: key, name: 'Book Club', version: 1),
  );
  tearDown(() async {
    circles.adminAsks.value = const [];
    circles.signerOverride = null;
    await circles.clear();
  });
  testWidgets('hosting is unavailable during another switch and never starts on its own', (tester) async {
    final host = makeHost(Kept());
    addTearDown(host.dispose);
    final offers = RelayOffers(circles);
    addTearDown(offers.switching.dispose);
    await _show(
      tester,
      Center(
        child: CircleHostRow(circle: circle, host: host, offers: offers),
      ),
    );
    final toggle = find.descendant(of: find.byType(LocalRelaySwitch), matching: find.byType(GlacierSwitch));
    expect(find.text('Host on this device'), findsOneWidget);
    expect(tester.widget<GlacierSwitch>(toggle).checked, isFalse);
    expect(tester.widget<GlacierSwitch>(toggle).disabled, isFalse);
    offers.switching.value = 'elsewhere';
    await tester.pump();
    expect(tester.widget<GlacierSwitch>(toggle).disabled, isTrue);
    offers.switching.value = null;
    await tester.pump();
    expect(tester.widget<GlacierSwitch>(toggle).disabled, isFalse);
    expect(host.circlesChosen, isEmpty);
  });
  testWidgets('an ordinary free space has no payment or blend prompt, and its visitor cannot edit moderation', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = h.room();
    addTearDown(room.dispose);
    await _show(
      tester,
      SingleChildScrollView(
        child: Column(
          children: [
            PaidCircleCard(circle: circle, reading: false),
            BlendWritingAs(room: room),
            CircleAutomodSection(circle: circle),
          ],
        ),
      ),
    );
    for (final type in [PaidCircleCard, BlendWritingAs]) {
      expect(tester.getSize(find.byType(type)).height, 0);
    }
    expect(tester.widget<AutomodSettings>(find.byType(AutomodSettings)).onChanged, isNull);
  });
  testWidgets('an owner can defer a request to restore admin without granting the new identity any rights', (tester) async {
    ListPhone(const []).install();
    final old = NetKeys.generate().id, next = NetKeys.generate().id;
    final signed = (await tester.runAsync(() => circle.manifest.signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b))))!;
    circles.signerOverride = KeysSigner(owner);
    circles.join(Circle(seed: circle.seed, owner: key, manifest: signed));
    circles.noteSeen(circle, {old: 'Maya'});
    circles.adminAsks.value = [CircleAdminAsk(seed: circle.seed, old: old, now: next)];
    await _show(tester, CircleMembersList(seed: circle.seed));
    expect(_key('circle-admin-ask-$next'), findsOneWidget);
    expect(find.textContaining('Maya started over'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await settle(tester);
    expect(circles.adminAsksIn(circle), isEmpty);
    expect(circles.bySeed(circle.seed)!.manifest.adminGrants.containsKey(next), isFalse);
  });
}
