import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/pack/portable_ui.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:uplink_plugin_kit/sdk.dart' show starterUsernames;
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../support/list_harness.dart';

class _Host extends Fake implements PluginHost {
  WidgetBuilder? builder;

  @override
  void present(WidgetBuilder page) => builder = page;
}

PluginPack _finder() => parsePackJson(starterUsernames('namefinder'), appVersion: '').pack!;

void main() {
  test('Rust validation grants only the exact field and discloses the native destination', () {
    final pack = _finder();
    expect(pack.permissions, {PackPermission.tool, PackPermission.usernames});
    expect(pack.tool!.usernameInput, 'name');
    expect(packReaches(pack, here: 'phone').single.label, 'Open the Uplink username directory');
    expect(packAdds(pack, here: 'phone'), contains('Username lookup in Uplink'));
    final source = starterUsernames('namefinder')..['permissions'] = ['ui.tool'];
    expect(parsePackJson(source, appVersion: '').ok, isFalse);
  });

  testWidgets('an enabled developer tool can only preview the username field', (tester) async {
    final phone = ListPhone([])..install();
    final plugin = PackPlugin(_finder(), source: PluginSource.dev);
    final registry = PluginRegistry([plugin]);
    final store = MemoryStore({'plugin_xnamefinder': 'on'});
    final host = _Host();
    await registry.actions(Slots.listHeader, const ListPlace(), store).single.action.run(host);
    await pumpScreen(tester, await loadSheet(tester), Builder(builder: host.builder!), AppState());
    await tester.enterText(find.byType(EditableText), '@alice');
    await tester.pump();
    expect(find.text('Preview only. Username lookup requires an approved plugin.'), findsOneWidget);
    expect(find.byKey(const ValueKey('tool-username-open')), findsNothing);
    expect(phone.copied, isEmpty);
  });

  testWidgets('the user opens Uplink with exactly the typed field, and sign-out cancels the grant', (tester) async {
    ListPhone([]).install();
    final app = AppState()..set('acct_address', 'account-one');
    final opened = <String>[];
    late bool Function() grant;
    final page = PortableToolPage(
      pack: _finder(),
      active: () => true,
      openUsernames: (name, stillAllowed) {
        grant = stillAllowed;
        opened.add(name);
        return const Text('Uplink directory');
      },
    );
    await pumpScreen(tester, await loadSheet(tester), page, app);
    await tester.enterText(find.byType(EditableText), ' @Alice ');
    await tester.pump();
    expect(opened, isEmpty);
    final button = find.byKey(const ValueKey('tool-username-open'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    expect(opened, [' @Alice ']);
    expect(grant(), isTrue);
    expect(find.text('Uplink directory'), findsOneWidget);
    app.set('acct_address', 'account-two');
    await tester.pump();
    expect(grant(), isFalse);
    expect(find.text('Uplink directory'), findsNothing);
    app.set('acct_address', 'account-one');
    await tester.pump();
    expect(grant(), isFalse);
  });
}
