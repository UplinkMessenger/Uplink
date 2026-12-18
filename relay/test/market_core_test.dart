import 'dart:convert';
import 'dart:io';
import 'package:ghost_relay/market_pack.dart';
import 'package:test/test.dart';

void main() {
  for (final id in ['drop', 'sharelocation']) {
    test('only the exact $id core permission passes review', () {
      final pack =
          jsonDecode(File('../plugins/$id/$id.uplinkplugin').readAsStringSync())
              as Map;
      expect(checkPackTop(pack).top!.permissions, ['core.$id']);
      for (final change in [
        {
          'permissions': ['core.vault'],
        },
        {
          'rules': {'core': id, 'action': 'read'},
        },
        {'name': 'Vault'},
        {'links': []},
        {'minApp': '0.14.5'},
        {'format': 'ghost-plugin/1'},
      ]) {
        expect(checkPackTop({...pack, ...change}).issues, isNotEmpty);
      }
    });
  }
  final raw = File('../plugins/vault/vault.uplinkplugin').readAsStringSync();
  final pack = jsonDecode(raw) as Map;
  test('the author kit and relay agree on the native boundary', () {
    expect(
      File('lib/market_core.dart').readAsStringSync(),
      File(
        '../packages/uplink_plugin_kit/lib/core_feature.dart',
      ).readAsStringSync(),
    );
    final parsed = checkPackTop(pack);
    expect(parsed.issues, isEmpty);
    expect(parsed.top!.permissions, ['core.vault']);
    for (final change in [
      {
        'rules': {'core': 'vault', 'script': 'anything'},
      },
      {
        'rules': {'core': 'unknown'},
      },
      {'permissions': []},
      {'links': []},
      {'settings': []},
      {
        'permissions': ['core.vault', 'write'],
      },
      {'id': 'other'},
      {'format': 'ghost-plugin/1'},
    ]) {
      expect(checkPackTop({...pack, ...change}).issues, isNotEmpty);
    }
  });
}
