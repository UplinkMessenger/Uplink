// Installing a resource pack from the hub page (lib/ui/look/resource_packs_ui.dart): trying again after a failure, and
// leaving the page while the download runs.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/packs/resource_pack.dart';
import 'package:ghost_messaging/ui/look/resource_packs_ui.dart';

import '../../support/list_harness.dart';
import '../../support/settings_actions.dart';

const _amber = PackEntry(id: 'pack-amber', name: 'Amber', author: 'Alice', commit: '0123456789abcdef0123456789abcdef01234567');
const _jade = PackEntry(id: 'pack-jade', name: 'Jade', author: 'Sam', commit: '1234567890abcdef0123456789abcdef01234567');

class _Hub extends Fake implements ResourcePacks {
  int requests = 0;
  bool offline = false;
  final installs = <String>[];
  late Completer<void> pending = Completer();
  @override
  List<PackEntry> installed() => [_jade];
  @override
  Future<List<PackEntry>> hub() async {
    requests++;
    if (offline) throw StateError('offline');
    return [_amber, _jade];
  }

  @override
  Future<void> install(AppState app, PackEntry entry) async {
    installs.add(entry.id);
    await pending.future;
  }
}

void main() {
  late _Hub hub;
  late AppState app;
  setUp(() {
    ListPhone([]).install();
    hub = _Hub();
    app = AppState();
  });
  Future<NavigatorState> enter(WidgetTester tester) async {
    await drawSettings(tester, const Text('Textures'), app: app);
    final nav = Navigator.of(tester.element(find.text('Textures')));
    unawaited(
      nav.push<void>(
        PageRouteBuilder(
          pageBuilder: (_, _, _) => ResourcePackHubScreen(app: app, packs: hub),
        ),
      ),
    );
    await settle(tester);
    return nav;
  }

  testWidgets('a failed pack list can be retried, and a failed install releases the selection', (tester) async {
    hub.offline = true;
    await enter(tester);
    expect(find.text('Not fetched'), findsOneWidget);
    hub.offline = false;
    await selectText(tester, 'Try again');
    expect(hub.requests, 2);
    expect(find.text('Get'), findsOneWidget);
    expect(find.text('Use'), findsOneWidget);
    await press(tester, keyed('hub-pack-amber'));
    expect(find.text('Fetching'), findsOneWidget);
    await press(tester, keyed('hub-pack-amber'));
    expect(hub.installs, ['pack-amber']);
    hub.pending.completeError(StateError('full disk'));
    await settle(tester);
    expect(find.textContaining("couldn't be fetched"), findsWidgets);
    hub.pending = Completer();
    await press(tester, keyed('hub-pack-jade'));
    expect(hub.installs, ['pack-amber', 'pack-jade']);
    hub.pending.complete();
    await settle(tester);
    expect(find.text('Textures'), findsOneWidget);
  });
  testWidgets('a completed install never closes a page opened while the download was in flight', (tester) async {
    final nav = await enter(tester);
    await press(tester, keyed('hub-pack-amber'));
    unawaited(nav.push<void>(PageRouteBuilder(pageBuilder: (_, _, _) => const Text('Account settings'))));
    await settle(tester);
    hub.pending.complete();
    await settle(tester);
    expect(find.text('Account settings'), findsOneWidget);
    expect(hub.installs, ['pack-amber']);
  });
}
