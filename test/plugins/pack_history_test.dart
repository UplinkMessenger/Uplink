import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/market/team_uplink.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_relay/market_team_protocol.dart';

import '../support/wallet_harness.dart' show ownWallet, signedText;

String _answer(List<String> team) {
  final result = StringBuffer('0x');
  for (final value in [TeamProtocol.chain, 64, team.length]) {
    result.write(value.toRadixString(16).padLeft(64, '0'));
  }
  for (final wallet in team) {
    result.write(wallet.substring(2).padLeft(64, '0'));
  }
  return result.toString();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the plugin list follows roster changes while open', () async {
    final fixture = jsonDecode(File('native/core/vectors/packs_run_v1.json').readAsStringSync()) as Map;
    final review = fixture['review'] as Map;
    final rows = (review['revocations'] as List).cast<List>();
    final recorded = rows.firstWhere((row) => row[1] == true && (row[0] as Map)['v'] == 2).first as Map;
    final id = recorded['plugin'] as String, sha = recorded['sha256'] as String;
    // Repeat the recorded withdrawal under the current registry's domain.
    final wallet = ownWallet(6);
    final address = wallet.address.toLowerCase();
    final words = TeamProtocol.revoke(id, sha, recorded['at'] as int, recorded['why'] as String);
    final signed = {...recorded, 'key': address, 'sig': signedText(wallet, words)};
    final root = Directory.systemTemp.createTempSync('pack-history-');
    addTearDown(() => root.deleteSync(recursive: true));
    final saved = File('${root.path}/revoked.json');
    saved.writeAsStringSync(jsonEncode({'v': 1, 'at': 1, 'revoked': [signed], 'retired': const []}));
    var answer = 'offline';
    final team = TeamRoster(read: () async => answer);
    addTearDown(team.dispose);
    final plugins = InstalledPlugins(root: root, team: team, registry: PluginRegistry([]));
    addTearDown(plugins.dispose);
    await plugins.load(AppState(), appVersion: '0.16.6', within: const Duration(minutes: 1));
    await plugins.withdrawalsDue;
    expect(team.current, isNull);
    expect(plugins.isRevoked(id, sha), isFalse);
    expect((jsonDecode(saved.readAsStringSync()) as Map)['revoked'], [signed]);

    Future<void> change(List<String> roster, bool withdrawn) async {
      final done = Completer<void>();
      void changed() {
        if (!done.isCompleted && plugins.isRevoked(id, sha) == withdrawn) done.complete();
      }

      plugins.addListener(changed);
      try {
        answer = _answer(roster);
        await team.refresh(force: true);
        expect(team.current, roster);
        changed();
        await done.future.timeout(const Duration(seconds: 10));
      } finally {
        plugins.removeListener(changed);
      }
    }

    await change([address], true);
    answer = 'offline';
    await team.refresh(force: true);
    expect(team.current, isNull);
    expect(plugins.isRevoked(id, sha), isTrue);
    await change(const [], false);
    expect((jsonDecode(saved.readAsStringSync()) as Map)['revoked'], isEmpty);
  });
}
