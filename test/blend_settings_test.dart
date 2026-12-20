import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/circles/blend_ui.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch;

import 'support/list_harness.dart';

void main() {
  final circles = Circles.instance;
  late Circle host, guest;
  late String seed;
  late BlendInvite invite;
  Finder key(String id) => find.byKey(ValueKey(id));

  Future<void> setupPair(WidgetTester tester) async {
    ListPhone(const []).install();
    BlendKeys.app.clear();
    circles.signerOverride = KeysSigner(NetKeys.generate());
    addTearDown(() async {
      await circles.clear();
      circles.signerOverride = null;
      BlendKeys.app.clear();
    });
    await tester.runAsync(() async {
      host = (await circles.make(name: 'Owls', spaces: [CircleSpace.make('Lounge')]))!;
      seed = host.spaces.single.seed;
      guest = (await circles.make(name: 'Comets'))!;
      expect(await circles.blends.enable(host, seed), isTrue);
      invite = (await circles.blends.invite(circles.bySeed(host.seed)!, seed))!;
      host = circles.bySeed(host.seed)!;
    });
  }

  Future<void> show(WidgetTester tester, Widget child) async {
    await pumpScreen(tester, await loadSheet(tester), SingleChildScrollView(child: child), AppState(), size: const Size(420, 1100));
  }

  testWidgets('only the owner can end a blend or recall an outstanding invitation', (tester) async {
    await setupPair(tester);
    final space = host.space(seed)!;
    final pending = space.blendHost!.waiting.single;
    await show(tester, BlendSection(circle: host, space: space));
    expect(find.text('Host'), findsOneWidget);
    expect(key('blend-invite'), findsOneWidget);
    await tester.tap(key('blend-circle-${pending.id}'));
    await settle(tester);
    expect(find.text('Call it back'), findsOneWidget);
    await tester.tap(find.text('Call it back'));
    await settle(tester);
    expect(circles.bySeed(host.seed)!.space(seed)!.blendHost!.waiting, isEmpty);
    expect(circles.blends.inviteOf(seed, pending.id), isNull);

    final latest = circles.bySeed(host.seed)!;
    circles.signerOverride = KeysSigner(NetKeys.generate());
    await show(tester, BlendSection(circle: latest, space: latest.space(seed)!));
    final toggle = tester.widget<GlacierSwitch>(find.byType(GlacierSwitch));
    expect(toggle.checked, isTrue);
    expect(toggle.disabled, isTrue);
    expect(key('blend-invite'), findsNothing);
  });

  testWidgets('pasted invites show errors and host details before adding a shared space', (tester) async {
    await setupPair(tester);
    var joined = 0;
    await show(tester, JoinBlendSection(circle: guest, section: '  Social  ', onJoined: () => joined++));
    final input = find.descendant(of: key('join-blend-code'), matching: find.byType(EditableText));
    await tester.enterText(input, 'unrelated');
    await settle(tester);
    expect(find.text("That isn't a blend invite."), findsOneWidget);
    expect(key('join-blend-add'), findsNothing);
    await tester.enterText(input, invite.link);
    await settle(tester);
    expect(find.textContaining('hosted by Owls'), findsOneWidget);
    expect(find.text('Lounge'), findsOneWidget);
    expect(circles.bySeed(guest.seed)!.space(seed), isNull);
    await tester.tap(key('join-blend-add'));
    // A device in both circles also reconciles the host's roster. Let the
    // real signing futures complete and the widget process the result.
    for (var i = 0; i < 100 && joined == 0; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await settle(tester);
    expect(joined, 1);
    final current = circles.bySeed(guest.seed)!;
    final space = current.space(seed)!;
    expect(space.section, 'Social');
    expect(space.blendGuest!.hostName, 'Owls');
    await show(tester, BlendSection(circle: current, space: space));
    expect(key('blend-host'), findsOneWidget);
    expect(key('blend-on'), findsNothing);
    await tester.tap(key('blend-leave'));
    await settle(tester);
    expect(find.text('Take Comets out of Lounge?'), findsOneWidget);
    expect(circles.bySeed(guest.seed)!.space(seed), isNotNull);
  });
}
