// Settings inside the app's shell (lib/ui/shell/shell.dart): a section that goes away closes its page, a profile opened there
// leads to its chat, and the relay already in use is not asked to move again.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/app/keys.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:ghost_messaging/relay_host/address.dart';
import 'package:ghost_messaging/ui/people/profile_card.dart';
import 'package:ghost_messaging/ui/network/relay_host_section.dart';
import 'package:ghost_messaging/ui/network/relay_pill.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';

import '../../support/list_harness.dart';
import '../../support/profile_actions.dart';
import '../../support/settings_actions.dart';

void main() {
  late AppState app;
  late ListPhone phone;
  late ProfileFriends friends;
  const marker = 'Relay configuration';
  List<SettingsSection> configured() => [
    SettingsSection(
      id: 'routes-relay',
      label: 'Relay server',
      icon: const SizedBox(),
      hue: 'blue',
      group: 'app',
      when: (model) => model.app.flag('show_test_settings'),
      page: (_, _) => const [],
      screen: (_, _) => const Center(child: Text(marker)),
    ),
  ];
  setUp(() async {
    phone = ListPhone([])..install();
    friends = ProfileFriends()..all = const [Buddy(username: 'maya', id: 'maya-id', name: 'Maya', key: '', state: 'yes')];
    await startProfile(friends);
    app = AppState()
      ..setTheme('light')
      ..setFlag('show_test_settings', true);
    Keys.instance.start(app);
    SettingsSources.add(configured);
  });
  tearDown(() => SettingsSources.remove(configured));
  Future<AppShellState> open(WidgetTester tester, {bool wide = true}) async {
    await drawSettings(tester, const AppShell(), app: app, desktop: wide, size: wide ? const Size(1200, 880) : const Size(510, 940));
    openRelaySettings(tester.element(find.byType(AppShell)));
    await settle(tester);
    final shell = AppShellState.live!;
    expect(shell.settingsSection.value, 'routes-relay');
    expect(find.text(marker), findsOneWidget);
    return shell;
  }

  for (final wide in [true, false]) {
    testWidgets('the selected settings section closes when it is withdrawn (wide: $wide)', (tester) async {
      final shell = await open(tester, wide: wide);
      app.setFlag('show_test_settings', false);
      await settle(tester);
      expect(find.text(marker), findsNothing);
      expect(shell.settingsSection.value, isNot('routes-relay'));
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('a profile opened inside settings starts the selected conversation in the existing shell', (tester) async {
    final shell = await open(tester);
    final context = tester.element(find.text(marker));
    expect(AppShell.maybeOf(context), same(shell));
    final opened = showProfile(context, const ProfileSubject.ghost(username: 'maya', name: 'Maya'));
    await settle(tester);
    await selectText(tester, 'Open chat');
    await opened;
    expect(phone.threads, ['@maya']);
    expect(shell.thread, 901);
    expect(find.byType(ThreadScreen), findsOneWidget);
  });
  testWidgets('the active default relay does not request another move, and a declined LAN invitation leaves it selected', (tester) async {
    await open(tester);
    final context = tester.element(find.text(marker));
    expect(Net.instance.board, isNull);
    expect(Net.instance.onDefaultHub, isTrue);
    await pickRelay(context, officialRelays.firstWhere((r) => r.home));
    await settle(tester);
    expect(find.text(marker), findsOneWidget);
    final attempt = askToUseRelay(context, relayLink('ws://192.168.1.9:7787/hub'));
    await settle(tester);
    expect(find.text('Check this relay?'), findsOneWidget);
    await popPage(tester);
    await attempt;
    expect(Net.instance.onDefaultHub, isTrue);
    expect(find.text('Check this relay?'), findsNothing);
  });
}
