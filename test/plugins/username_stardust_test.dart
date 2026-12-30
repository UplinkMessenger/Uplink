import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/username_stardust.dart';
import 'package:ghost_messaging/stardust/stardust_here.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:uplink_plugin_sdk/username_marketplace.dart';

void main() {
  final pin = (helper: '0x${'31' * 20}', codeHash: '0x${'48' * 32}', linkGasCredit: '50000000000000000');
  final grants = <UsernameStardustScope>{};
  final shown = <(String, bool)>[];
  late Completer<void> route;

  UsernameStardustMarket client({SponsoredPin? deployment}) => UsernameStardustHost(
    pin: deployment ?? pin,
    allowed: grants.contains,
    present: (name, {required selling}) {
      shown.add((name, selling));
      return route.future;
    },
  );

  setUp(() {
    grants
      ..clear()
      ..addAll(UsernameStardustScope.values);
    shown.clear();
    route = Completer<void>();
  });

  tearDown(() async {
    StoreBuild.testAs(null);
    StardustHere.testAsIPhone(null);
    if (!route.isCompleted) route.complete();
    await Future<void>.delayed(Duration.zero);
  });

  test('configuration is separate from live eligibility and an incomplete pin disables the handoff', () async {
    final policy = (await client().capabilities())!;
    expect(policy.deploymentConfigured, isTrue);
    expect(policy.requiresLiveCheck, isTrue);
    expect(policy.chainId, 143);
    expect(policy.registrationUnits.toString(), '5000000000000000000000');
    expect(policy.minimumSaleUnits, policy.registrationUnits);
    expect(policy.saleFeeBps, 300);
    final unconfigured = client(deployment: (helper: pin.helper, codeHash: '', linkGasCredit: pin.linkGasCredit));
    expect((await unconfigured.capabilities())!.deploymentConfigured, isFalse);
    expect(await unconfigured.open('maya', selling: true), isFalse);
    expect(shown, isEmpty);
  });

  test('independent grants and platform restrictions are rechecked at each handoff', () async {
    final host = client();
    grants.remove(UsernameStardustScope.open);
    expect(await host.capabilities(), isNotNull);
    expect(await host.open('maya', selling: false), isFalse);
    grants.remove(UsernameStardustScope.discover);
    expect(await host.capabilities(), isNull);
    grants.addAll(UsernameStardustScope.values);
    StoreBuild.testAs(true);
    expect(await host.capabilities(), isNull);
    expect(await host.open('maya', selling: true), isFalse);
    StoreBuild.testAs(false);
    StardustHere.testAsIPhone(true);
    expect(await host.capabilities(), isNull);
    expect(await host.open('maya', selling: true), isFalse);
    expect(shown, isEmpty);
  });

  test('only a canonical name and side reach a single native view across hosts', () async {
    final host = client();
    for (final bad in ['', 'maya,luna', 'admin', 'maya#1234', 'mаya', 'maya\nluna', 'a' * 129]) {
      await expectLater(host.open(bad, selling: true), throwsArgumentError);
    }
    expect(await host.open('@Maya', selling: true), isTrue);
    expect(await client().open('luna', selling: false), isFalse);
    expect(shown, [('maya', true)]);
    route.completeError(StateError('native page closed'));
    await Future<void>.delayed(Duration.zero);
    route = Completer<void>();
    expect(await client().open('Luna', selling: false), isTrue);
    expect(shown.last, ('luna', false));
  });
}
