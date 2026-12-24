// Plugins that make images may name one service and nothing else: no script, secret, extra permission or odd address.
import 'package:test/test.dart';
import 'package:uplink_plugin_kit/sdk.dart';

void main() {
  test('MCP images are inert data with one consent, provider and tool', () {
    final metadata = {...starterTool('artroom'), 'minApp': '0.15.19'};
    const builder = McpImagesBuilder(
      domain: 'example.org',
      endpoint: 'https://images.example.org/mcp',
    );
    final source = builder.manifest(metadata);
    PackParse parse(
      Map<String, dynamic> fields, [
      String version = '0.15.19',
    ]) => parsePackJson({...source, ...fields}, appVersion: version);
    final spec = (source['rules'] as Map)['mcp'] as Map;
    for (final bad in [
      {'endpoint': 'http://images.example.org/mcp'},
      {'endpoint': 'https://images.example.org.invalid/mcp'},
      {'endpoint': 'https://a.example.org/path?token=secret'},
      {'endpoint': 'https://a.example.org/../admin'},
      {'endpoint': 'https://127.0.0.1/mcp', 'domain': '127.0.0.1'},
      {'issuer': 'https://other.org', 'clientId': 'public'},
      {'issuer': 'https://auth.example.org', 'codexClient': 'unwanted"'},
      {'issuer': 'https://auth.example.org', 'codexClient': null},
      {'clientId': 'missing-issuer'},
      {
        'statusTools': ['other_command'],
      },
      {'cover': 'broken'},
      {'secret': 'never'},
      {'tool': 'run'},
    ]) {
      expect(
        parse({
          'rules': {
            'mcp': {...spec, ...bad},
          },
        }).ok,
        isFalse,
        reason: bad.toString(),
      );
    }
    final result = builder.check(metadata);
    expect(result.errors, isEmpty);
    final p = result.pack!;
    expect(p.mcp?.provider, 'artroom');
    expect(p.permissions, {PackPermission.mcpImages});
    expect(p.readsMessages, isFalse);
    expect(p.portable, isTrue);
    expect(p.tool, isNull);
    expect(parse({}, '0.15.18').ok, isFalse);
    expect(
      parsePack(result.canonical!, appVersion: '0.15.19').sha256,
      result.sha256,
    );
    for (final change in <Map<String, dynamic>>[
      {'id': 'copycat'},
      {'format': 'ghost-plugin/1'},
      {'minApp': '0.14.6'},
      {'links': []},
      {'settings': []},
      {'permissions': []},
      {
        'permissions': ['mcp.images', 'write'],
      },
      {
        'permissions': ['sms.read'],
      },
      {
        'rules': {
          'mcp': {'tool': 'shell', 'provider': 'artroom'},
        },
      },
      {
        'rules': {
          'mcp': {
            'tool': 'generate_image',
            'provider': 'artroom',
            'url': 'https://example.org/',
          },
        },
      },
      {
        'rules': {...source['rules'] as Map, 'messages': {}},
      },
    ]) {
      expect(parse(change).ok, isFalse, reason: change.toString());
    }
  });
}
