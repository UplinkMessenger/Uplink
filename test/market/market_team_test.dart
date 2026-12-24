// Marketplace approvals signed by a team wallet (lib/market/team_uplink.dart), with the list of reviewers read from the
// chain. It also checks that lib/market/team_protocol.dart is the same as the relay's copy.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/market/market_models.dart';
import 'package:ghost_messaging/market/team_protocol.dart';
import 'package:ghost_messaging/market/team_uplink.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart' show appVersion;
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import '../support/market_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final wallet = OwnWallet.fromSeed(List.filled(64, 6));
  final address = wallet.address.toLowerCase();
  String roster(int chain) => '0x${[chain, 64, 1].map((n) => n.toRadixString(16).padLeft(64, '0')).join()}${address.substring(2).padLeft(64, '0')}';

  test('registry wire format matches relay and fails closed on another chain or malformed result', () async {
    final relay = File('services/relay/lib/market_team_protocol.dart');
    if (relay.existsSync()) expect(relay.readAsStringSync(), File('lib/market/team_protocol.dart').readAsStringSync());
    expect(TeamProtocol.decode(roster(10143)), [address]);
    for (final answer in ['0x', roster(143), '${roster(10143)}00', roster(10143).substring(0, 209)]) {
      expect(() => TeamProtocol.decode(answer), throwsFormatException);
    }
  });

  test('wallet-signed listing installs, reloads, and is withdrawn, with no trust in a changed file or a missing roster', () async {
    final dir = Directory.systemTemp.createTempSync('market-team-');
    addTearDown(() => dir.deleteSync(recursive: true));
    var rpc = roster(10143);
    final team = TeamRoster(read: () async => rpc);
    final signer = TeamReviewer(address, team, current: () => address, sign: (s) async => wallet.signText(s));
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
