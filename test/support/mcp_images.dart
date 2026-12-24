// A made-up picture-making plugin and its pictures, for tests of chats that offer one (lib/ui/assistant/mcp_image_panel.dart).
// finishImage closes the panel as if the picture had been made.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/assistant/mcp_image_panel.dart';
import 'package:http/testing.dart' show MockClient;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'list_harness.dart' show settle;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/mcp_images/provider.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:uplink_plugin_kit/sdk.dart' show McpImagesBuilder;

import 'plugin_modules.dart';

PackPlugin imagePack({
  String id = 'artroom',
  String name = 'Art Room',
  String domain = 'example.org',
  String tool = 'generate_image',
  bool paused = false,
  bool approved = true,
  PluginSource source = PluginSource.reviewed,
  String? digest,
}) {
  final result = McpImagesBuilder(
    domain: domain,
    endpoint: 'https://images.$domain/mcp',
    issuer: 'https://api.$domain/api/www',
    codexClient: 'example-public-client',
    tool: tool,
    statusTools: ['get_task_status', 'get_task'],
    cover: sampleModule(id)['icon'] as String,
  ).check({...sampleModule(id), 'name': name, 'minApp': '0.15.19'}, appVersion: '0.15.19', submission: true);
  expect(result.errors, isEmpty);
  return PackPlugin(
    result.pack!,
    source: source,
    paused: paused,
    approval: !approved
        ? null
        : PackApproval(plugin: id, version: '1.0.0', sha256: digest ?? result.sha256!, key: 'fixture', sig: 'fixture', at: 0),
  );
}

McpImageProvider get fixtureProvider => McpImageProvider(imagePack().pack);

AppState chatWithImagePlugin() {
  final previous = PluginRegistry.instance;
  addTearDown(() => PluginRegistry.instance = previous);
  final plugin = imagePack();
  PluginRegistry.instance = PluginRegistry([plugin]);
  return AppState()..set(PluginRegistry.switchKey(plugin), 'on');
}

class _Temp extends PathProviderPlatform {
  _Temp(this.directory);
  final Directory directory;
  @override
  Future<String> getTemporaryPath() async => directory.path;
}

Directory pictureDirectory() {
  final original = PathProviderPlatform.instance;
  final dir = Directory.systemTemp.createTempSync('plugin-image');
  PathProviderPlatform.instance = _Temp(dir);
  addTearDown(() {
    PathProviderPlatform.instance = original;
    dir.deleteSync(recursive: true);
  });
  return dir;
}

Future<void> finishImage(WidgetTester t, McpImageKind kind, {bool cancel = false}) async {
  await settle(t);
  final panel = find.byType(McpImagePanel);
  expect(t.widget<McpImagePanel>(panel).initial, kind);
  final nav = Navigator.of(t.element(panel));
  await t.runAsync(() async {
    nav.pop(cancel ? null : McpImageMedia(kind, MockClient.pngResponse().bodyBytes));
  });
  for (var i = 0; i < 16 && !cancel; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 30));
  }
  await settle(t);
}
