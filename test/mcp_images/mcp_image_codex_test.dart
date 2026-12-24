// Image plugins through the real Codex app (lib/mcp_images/codex.dart). Each test is skipped unless its --dart-define
// is given, TEST_MCP_PACKAGE for the first and TEST_LOCAL_CODEX for the second.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/mcp_images/codex.dart';
import 'package:ghost_messaging/mcp_images/mcp.dart';
import 'package:ghost_messaging/mcp_images/provider.dart';
import 'package:uplink_plugin_kit/sdk.dart';
import '../support/mcp_images.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Support extends PathProviderPlatform {
  _Support(this.dir);
  final Directory dir;
  @override
  Future<String> getApplicationSupportPath() async => dir.path;
}

void main() {
  test(
    'Image provider returns an authorization link through Codex, stop before opening the browser',
    () async {
      final dir = await Directory.systemTemp.createTemp('uplink-image-handshake-');
      final previous = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Support(dir);
      final file = File(const String.fromEnvironment('TEST_MCP_PACKAGE'));
      final result = parsePack(await file.readAsBytes(), appVersion: '0.15.19', submission: true);
      expect(result.errors, isEmpty);
      final provider = McpImageProvider(result.pack!);
      final bridge = McpImageCodex(provider, dir.path);
      addTearDown(() async {
        bridge.close();
        PathProviderPlatform.instance = previous;
        await dir.delete(recursive: true);
      });
      var offered = false;
      await expectLater(
        bridge.login((value) async {
          final url = Uri.parse(value);
          offered =
              url.host == Uri.parse(provider.issuer).host &&
              url.queryParameters['client_id'] == provider.codexClient &&
              url.queryParameters['code_challenge_method'] == 'S256';
          return false;
        }),
        throwsA(McpImageProblem.login),
      );
      expect(offered, isTrue);
    },
    skip: const String.fromEnvironment('TEST_MCP_PACKAGE').isEmpty,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'Codex app server can discover and invoke the local MCP fixture without a model turn',
    () async {
      final dir = await Directory.systemTemp.createTemp('uplink-codex-test-');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final methods = <String>[];
      final bridge = McpImageCodex.loopback(fixtureProvider, server.port, dir);
      addTearDown(() async {
        bridge.close();
        await server.close(force: true);
        await dir.delete(recursive: true);
      });
      server.listen((req) async {
        final res = req.response;
        if (req.method != 'POST') {
          res.statusCode = 405;
          await res.close();
          return;
        }
        final data = jsonDecode(await utf8.decoder.bind(req).join());
        final name = data['method'];
        methods.add(name);
        final result = switch (name) {
          'initialize' => {
            'protocolVersion': data['params']['protocolVersion'],
            'capabilities': {'tools': {}},
            'serverInfo': {'name': 'test', 'version': '0'},
          },
          'tools/list' => {
            'tools': [
              for (final n in ['generate_image', 'delete_project'])
                {
                  'name': n,
                  'description': 'fixture',
                  'inputSchema': {
                    'type': 'object',
                    'properties': {
                      'prompt': {'type': 'string'},
                    },
                  },
                },
            ],
          },
          'tools/call' => {
            'content': [
              {'type': 'text', 'text': data['params']['arguments']['prompt']},
            ],
          },
          _ => {},
        };
        if (data['id'] == null) {
          res.statusCode = 202;
        } else {
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode({'jsonrpc': '2.0', 'id': data['id'], 'result': result}));
        }
        await res.close();
      });
      final tools = await bridge.discover();
      expect(tools.keys, ['generate_image']);
      final result = await bridge.call('generate_image', {'prompt': 'a test whale'});
      expect(result['content'].first['text'], 'a test whale');
      await expectLater(bridge.call('delete_project', {}), throwsA(McpImageProblem.missing));
      expect(methods.where((m) => m == 'tools/call'), hasLength(1));
    },
    skip: !const bool.fromEnvironment('TEST_LOCAL_CODEX'),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
