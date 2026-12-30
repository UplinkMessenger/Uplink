// Marketplace approvals signed by a team wallet (lib/market/team_uplink.dart), with the list of reviewers read from the
// chain.

import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' show CoreFault;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/market/market_models.dart';
import 'package:ghost_relay/market_team_protocol.dart';
import 'package:ghost_messaging/market/team_uplink.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart' show appVersion;
import 'package:ghost_messaging/wallet/wallet.dart';
import '../support/wallet_harness.dart' show ownWallet, signedText;
import '../support/market_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final wallet = ownWallet(6);
  final address = wallet.address.toLowerCase();
  String roster(int chain) => '0x${[chain, 64, 1].map((n) => n.toRadixString(16).padLeft(64, '0')).join()}${address.substring(2).padLeft(64, '0')}';

  test('the registry\'s roster is read, and fails closed on another chain or malformed result', () async {
    expect(TeamProtocol.chain, 143);
    final good = roster(143);
    expect(TeamProtocol.decode(good), [address]);
    var answer = good;
    final team = TeamRoster(read: () async => answer);
    addTearDown(team.dispose);
    for (final broken in ['0x', roster(10143), '${good}00', good.substring(0, 209)]) {
      expect(() => TeamProtocol.decode(broken), throwsFormatException);
      answer = good;
      await team.refresh(force: true);
      expect(team.admins, [address]);
      answer = broken;
      await team.refresh(force: true);
      expect(team.admins, isEmpty);
    }
  });

  test('pre-migration public releases still require the same file and a current team member', () {
    final snapshot = jsonDecode(File('native/core/vectors/team_cutover.json').readAsStringSync()) as Map;
    final rows = (snapshot['approvals'] as List).cast<Map>();
    expect(rows, hasLength(10));
    for (final row in rows) {
      final a = PackApproval.fromJson(row);
      bool accepts(List<String> team, String sha) =>
          verifyMarketApproval(a, plugin: a.plugin, version: a.version, sha256: sha, keys: team);
      expect(accepts([a.key], a.sha256), isTrue, reason: a.plugin);
      expect(accepts([], a.sha256), isFalse);
      expect(accepts([a.key], '0' * 64), isFalse);
    }
  });

  test('running copies survive a core restart after the roster cache expires', () async {
    final dir = Directory.systemTemp.createTempSync('market-restart-');
    addTearDown(() => dir.deleteSync(recursive: true));
    var now = DateTime(2026);
    var reads = 0;
    final team = TeamRoster(age: Clock(() => now).stopwatch(), read: () async {
      reads++;
      return roster(TeamProtocol.chain);
    });
    final signer = TeamReviewer(address, team, current: () => address, sign: (s) async => signedText(wallet, s));
    final pack = billsPack(), bytes = packBytes(pack);
    Future<InstalledPlugins> load() async {
      final installed = InstalledPlugins(root: dir, registry: PluginRegistry([]), team: team);
      addTearDown(installed.dispose);
      await installed.load(AppState(), appVersion: appVersion);
      return installed;
    }

    Future<void> restart(InstalledPlugins installed) async {
      final before = reads;
      now = now.add(const Duration(seconds: 61));
      expect(team.admins, isEmpty);
      await expectLater(installed.running.debugFail(), throwsA(isA<CoreFault>()));
      await installed.running.settled;
      expect(installed.store.single.running, isTrue);
      expect(installed.store.single.problem, isNull);
      expect(installed.trustedReviewers, isNot(contains(address)));
      expect(reads, before);
    }

    final installed = await load();
    final approval = await signer.approve(pack.id, pack.version, sha256Hex(bytes));
    expect((await installed.installReviewed(bytes, approval)).ok, isTrue);
    await restart(installed);
    await restart(await load());
  });

  test('wallet-signed listing installs, reloads, and is withdrawn, with no trust in a changed file or a missing roster', () async {
    final dir = Directory.systemTemp.createTempSync('market-team-');
    addTearDown(() => dir.deleteSync(recursive: true));
    var rpc = roster(143);
    final team = TeamRoster(read: () async => rpc);
    final signer = TeamReviewer(address, team, current: () => address, sign: (s) async => signedText(wallet, s));
    final pack = billsPack(), bytes = packBytes(pack);
    final sha = sha256Hex(bytes);
    final approval = await signer.approve(pack.id, pack.version, sha);
    expect(verifyMarketApproval(approval, plugin: pack.id, version: pack.version, sha256: '0' * 64, keys: [address]), isFalse);
    expect(verifyMarketApproval(approval, plugin: pack.id, version: pack.version, sha256: sha, keys: []), isFalse);
    Future<InstalledPlugins> load() async {
      final plugins = InstalledPlugins(root: Directory('${dir.path}/installed'), registry: PluginRegistry([]), team: team);
      await plugins.load(AppState(), appVersion: appVersion);
      return plugins;
    }

    final installed = await load();
    final relay = FakeRelay();
    await relay.list(
      pack,
      entry: CatalogEntry(id: pack.id, version: pack.version, sha256: sha, approval: approval),
    );
    final market = marketOver(relay, Directory('${dir.path}/market'), installed: installed);
    await market.refresh(force: true);
    expect(market.listings.single.pack.id, pack.id);
    expect((await installed.installReviewed(bytes, approval, listing: {}, on: true)).ok, isTrue);
    expect((await load()).store.single.running, isTrue);
    final withdrawal = await signer.revoke(pack.id, sha, 'Replaced');
    expect(
      await installed.takeRevocations({
        'revoked': [withdrawal.toJson()],
      }),
      1,
    );
    rpc = '0x';
    await team.refresh(force: true);
    expect(signer.active, isFalse);
    await expectLater(signer.approve(pack.id, pack.version, sha), throwsA(isA<WalletError>()));
    await market.refresh(force: true);
    expect(market.listings, isEmpty);
  });
}
