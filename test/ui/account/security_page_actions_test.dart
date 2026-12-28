// Settings' Security page (lib/ui/account/security_page.dart) where nothing should happen: Tor missing from this build, and the
// encryption method that is already in use chosen again.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/tunnel/tunnel.dart';
import 'package:ghost_messaging/ui/motion/motion.dart' show RollText;
import 'package:ghost_messaging/ui/account/post_quantum.dart';
import 'package:ghost_messaging/ui/account/security_page.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch;

import '../../support/list_harness.dart';

void main() {
  final opened = <(String, String?)>[];
  Finder row(String name) => find.byKey(ValueKey('security-$name'));
  GlacierSwitch toggle(WidgetTester t, String name) =>
      t.widget<GlacierSwitch>(find.descendant(of: row(name), matching: find.byType(GlacierSwitch)));

  Future<void> overview(WidgetTester t) async {
    opened.clear();
    final previous = Tunnel.torLoaderForTest;
    Tunnel.torLoaderForTest = () => null;
    addTearDown(() => Tunnel.torLoaderForTest = previous);
    await pumpScreen(
      t,
      await loadSheet(t),
      Builder(
        builder: (context) => SingleChildScrollView(
          child: Column(children: securityPage(context, open: (id, {seek}) => opened.add((id, seek)))),
        ),
      ),
      AppState(),
      size: const Size(520, 1200),
    );
  }

  testWidgets('a missing Tor component disables its switch and keeps route details available', (t) async {
    await overview(t);
    expect(find.descendant(of: row('tor'), matching: find.text('Not in Uplink on this device yet.')), findsOneWidget);
    expect(toggle(t, 'tor').checked, isFalse);
    expect(toggle(t, 'tor').onCheckedChange, isNull);
    expect(toggle(t, 'hop').onCheckedChange, isNotNull);
    await t.tap(row('tor'));
    await settle(t);
    expect(opened, [('ip-mask', 'Through Tor')]);
    expect(Tunnel.instance.way, TunnelWay.off);
  });

  testWidgets('reapplying the displayed device method is silent and leaves the protection count unchanged', (t) async {
    await overview(t);
    final net = Net.instance;
    final checked = toggle(t, 'pq').checked == true;
    expect(checked, isTrue);
    expect(protections(net: net), [checked, net.masked, false, toggle(t, 'lock').checked]);
    String? count() => t.widget<RollText>(find.byKey(const ValueKey('security-count'))).text;
    final initial = count();
    var changes = 0;
    void changed() => changes++;
    net.addListener(changed);
    addTearDown(() => net.removeListener(changed));

    chooseEncryptionMethod(t.element(row('pq')), checked);
    await settle(t);
    expect(changes, 0);
    expect(toggle(t, 'pq').checked, checked);
    expect(count(), initial);
    expect(find.textContaining('Messages are sealed'), findsNothing);
    await t.tap(row('pq'));
    await settle(t);
    expect(opened, [('encryption-method', null)]);
  });
}
