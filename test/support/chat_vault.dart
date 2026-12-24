import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';

import 'plugin_modules.dart';

/// The chat owns the recipient and send callback. Only enable the test plugin
/// here, keeping the vault locked and avoiding any device account or storage.
AppState chatWithVault() => chatWithPlugin('vault');

AppState chatWithPlugin(String id) {
  final previous = PluginRegistry.instance;
  addTearDown(() => PluginRegistry.instance = previous);
  final pack = parsePack(coreBytes(id), appVersion: '0.14.6', submission: true);
  final plugin = PackPlugin(
    pack.pack!,
    source: PluginSource.reviewed,
    approval: PackApproval(plugin: id, version: '1.0.0', sha256: pack.sha256!, key: 'fixture', sig: 'fixture', at: 0),
  );
  PluginRegistry.instance = PluginRegistry([plugin]);
  return AppState()..set(PluginRegistry.switchKey(plugin), 'on');
}
