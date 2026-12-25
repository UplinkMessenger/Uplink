// The client that talks to an image service over MCP (lib/mcp_images/mcp.dart) and its saved sign-in
// (lib/mcp_images/session.dart). The token goes only to the service, never along with the picture's download.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/mcp_images/auth.dart';
import 'package:ghost_messaging/mcp_images/mcp.dart';
import 'package:ghost_messaging/mcp_images/provider.dart';
import 'package:ghost_messaging/mcp_images/session.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;

import '../support/mcp_images.dart';

class _Mock implements McpImageTools {
  _Mock(this.result, {this.tool = 'generate_image', this.schema = const {}});
  final String tool;
  final Map result, schema;
  final List<String> calls = [];
  final arguments = <Map<String, Object>>[];
  bool closed = false;
  @override
  Future<Map<String, Map>> discover() async => {tool: schema, 'get_task_status': {}};
  @override
  Future<Map> call(String name, Map<String, Object> args) async {
    calls.add(name);
    arguments.add(args);
    return result;
  }

  @override
  void close() {
    closed = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final png = img.encodePng(img.Image(width: 640, height: 320, numChannels: 4));
  test('handshake, SSE and paginated discovery, one request and task status with a credential-free image download', () async {
    final tools = <String>[];
    final client = McpImageClient(
      fixtureProvider,
      'fixture',
      pollInterval: Duration.zero,
      client: MockClient((req) async {
        expect(req.followRedirects, isFalse);
        if (req.method == 'GET') {
          expect(req.url.toString(), 'https://cdn.example.org/result.png');
          expect(req.headers.containsKey('Authorization'), isFalse);
          expect(req.headers.containsKey('mcp-session-id'), isFalse);
          return http.Response.bytes(png, 200);
        }
        expect(req.url, fixtureProvider.endpoint);
        expect(req.headers['authorization'], 'Bearer fixture');
        final body = jsonDecode(req.body) as Map;
        final params = body['params'];
        http.Response reply(Map result, {bool sse = false}) {
          final data = jsonEncode({'jsonrpc': '2.0', 'id': body['id'], 'result': result});
          return sse
              ? http.Response('data: {"method":"progress"}\n\ndata: $data\n\n', 200, headers: {'Content-Type': 'text/event-stream'})
              : http.Response(data, 200, headers: {'mcp-session-id': 'mock-session'});
        }

        Map tool(String name, List<String> keys) => {
          'name': name,
          'inputSchema': {
            'properties': {for (final k in keys) k: {}},
          },
        };
        if (body['method'] == 'initialize') return reply({'protocolVersion': '2025-06-18'});
        expect(req.headers['mcp-session-id'], 'mock-session');
        expect(req.headers['mcp-protocol-version'], '2025-06-18');
        if (body['method'] == 'notifications/initialized') {
          expect(body.containsKey('id'), isFalse);
          return http.Response('', 202);
        }
        if (body['method'] == 'tools/list') {
          if (params['cursor'] == null) {
            return reply({
              'tools': [
                tool('get_task_status', ['task_ids', 'project_id', 'include_images']),
              ],
              'nextCursor': 'more',
            });
          }
          expect(params['cursor'], 'more');
          return reply({
            'tools': [
              tool('generate_image', ['prompt', 'aspect_ratio']),
            ],
          }, sse: true);
        }
        expect(body['method'], 'tools/call');
        tools.add(params['name']);
        if (params['name'] == 'generate_image') {
          expect(params['arguments'], {'prompt': '${McpImageKind.sticker.direction}\nA whale', 'aspect_ratio': '1:1'});
          return reply({
            'content': [
              {
                'type': 'text',
                'text': jsonEncode({
                  'project_id': 'p',
                  'task_ids': ['t'],
                }),
              },
            ],
          });
        }
        expect(params['arguments'], {
          'task_ids': ['t'],
          'project_id': 'p',
          'include_images': true,
        });
        return reply({
          'structuredContent': {
            'tasks': [
              {
                'status': 'complete',
                'artifacts': [
                  {'url': 'https://cdn.example.org/result.png'},
                ],
              },
            ],
          },
        });
      }),
    );
    addTearDown(client.close);
    final result = img.decodePng(await client.generate(McpImageKind.sticker, ' A whale '))!;
    expect((result.width, result.height), (512, 256));
    expect(tools, ['generate_image', 'get_task_status']);
  });

  test('only stickers ask for supported transparency and PNG options, once per generation', () async {
    final result = {'type': 'image', 'data': base64Encode(png)};
    for (final (fields, expected) in <(Map, Map)>[
      (
        {
          'background': {
            'enum': ['auto', 'transparent'],
          },
          'transparent_background': {'type': 'boolean'},
          'output_format': {
            'enum': ['jpeg', 'png'],
          },
        },
        {'background': 'transparent', 'output_format': 'png'},
      ),
      (
        {
          'transparent_background': {'type': 'boolean'},
        },
        {'transparent_background': true},
      ),
      (
        {
          'background': {
            'enum': ['opaque'],
          },
          'transparent_background': {'type': 'string'},
          'output_format': {
            'enum': ['jpeg'],
          },
        },
        {},
      ),
    ]) {
      final bridge = _Mock(
        result,
        schema: {
          'inputSchema': {'properties': fields},
        },
      );
      final client = McpImageClient(fixtureProvider, '', bridge: bridge);
      addTearDown(client.close);
      for (final kind in McpImageKind.values) {
        await client.generate(kind, 'A moon');
        expect(bridge.arguments.last, {'prompt': '${kind.direction}\nA moon', if (kind == McpImageKind.sticker) ...expected});
      }
      expect(bridge.calls, List.filled(McpImageKind.values.length, 'generate_image'));
    }
  });

  test('a different image tool works through the same client and an endpoint change gets no saved token', () async {
    final other = McpImageProvider(imagePack(domain: 'example.com', tool: 'create_image').pack);
    final bridge = _Mock({
      'content': [
        {'type': 'image', 'data': base64Encode(png)},
      ],
    }, tool: 'create_image');
    final client = McpImageClient(other, '', bridge: bridge);
    addTearDown(client.close);
    await client.generate(McpImageKind.image, 'draw a tree');
    expect(bridge.calls, ['create_image']);
    final session = McpImageSession(
      other,
      'account',
      () => true,
      read: () async => jsonEncode({fixtureProvider.identity: const McpImageGrant('previous').encode()}),
    );
    addTearDown(session.close);
    expect(await session.connected(), isFalse);
  });

  test('inline MCP images normalize to PNG at each format’s size', () async {
    for (final kind in McpImageKind.values) {
      final bridge = _Mock({
        'content': [
          {'type': 'image', 'data': base64Encode(png)},
        ],
      });
      final client = McpImageClient(fixtureProvider, '', bridge: bridge);
      addTearDown(client.close);
      final result = img.decodePng(await client.generate(kind, 'A moon'))!;
      expect(result.width, kind == McpImageKind.image ? 640 : kind.side);
      expect(result.height, result.width ~/ 2);
      expect(bridge.calls, ['generate_image']);
    }
  });

  test('fail closed on a rejected job, malformed data, or an unexpected media host without repeating generation', () async {
    for (final (response, problem) in <(Map, McpImageProblem)>[
      ({'isError': true}, McpImageProblem.refused),
      (
        {
          'task': {'status': 'failed', 'task_id': 'oops'},
        },
        McpImageProblem.refused,
      ),
      ({'type': 'image', 'data': 'invalid!'}, McpImageProblem.invalid),
      ({'image_url': 'https://example.org.invalid/result'}, McpImageProblem.invalid),
      ({'url': 'http://example.org/result'}, McpImageProblem.invalid),
      ({'url': 'https://other@example.org/result'}, McpImageProblem.invalid),
      ({'url': 'https://127.0.0.1/result'}, McpImageProblem.invalid),
    ]) {
      final bridge = _Mock(response);
      final client = McpImageClient(
        fixtureProvider,
        '',
        bridge: bridge,
        client: MockClient((_) async => fail('unexpected HTTP request')),
      );
      addTearDown(client.close);
      await expectLater(client.generate(McpImageKind.image, 'hello'), throwsA(problem));
      expect(bridge.calls, ['generate_image']);
    }
  });

  test('closing while waiting cancels polling', () async {
    final bridge = _Mock({'task_id': 'pending'});
    final client = McpImageClient(fixtureProvider, '', bridge: bridge);
    final pending = expectLater(client.generate(McpImageKind.image, 'hello'), throwsA(McpImageProblem.expired));
    await Future<void>.delayed(Duration.zero);
    client.close();
    await pending;
    expect(bridge.calls, ['generate_image']);
    expect(bridge.closed, isTrue);
  });

  test('only verified grants reach the device vault, disconnect invalidates other open panels', () async {
    String? stored;
    final good = _Mock({});
    McpImageSession create() => McpImageSession(
      fixtureProvider,
      'owner',
      () => true,
      read: () async => stored,
      write: (v) async {
        stored = v;
      },
      client: (value) => value == 'valid'
          ? McpImageClient(fixtureProvider, '', bridge: good)
          : McpImageClient(fixtureProvider, value, client: MockClient((_) async => http.Response('', 401))),
    );
    addTearDown(() => McpImageSession.leave('owner'));
    final active = create();
    await expectLater(active.connect(token: 'bad'), throwsA(McpImageProblem.auth));
    expect(stored, isNull);
    await active.connect(token: 'valid');
    expect(McpImageGrant.decode(jsonDecode(stored!)[fixtureProvider.identity]).access, 'valid');
    final other = create();
    expect(await other.connected(), isTrue);
    await active.disconnect();
    expect(await active.connected(), isFalse);
    expect(other.current, isFalse);
    expect(McpImageSession.vaultKey('one'), isNot(McpImageSession.vaultKey('two')));
  });

  test('a disabled plugin cannot start work after a delayed vault read', () async {
    var enabled = true;
    final read = Completer<String?>();
    final session = McpImageSession(
      fixtureProvider,
      'owner',
      () => enabled,
      read: () => read.future,
      client: (_) => fail('no invocation'),
    );
    addTearDown(session.close);
    final check = expectLater(session.generate(McpImageKind.sticker, 'cat'), throwsA(McpImageProblem.expired));
    await Future<void>.delayed(Duration.zero);
    enabled = false;
    read.complete(const McpImageGrant('valid').encode());
    await check;
  });

  test('direct OAuth uses Uplink’s own client id and retains a non-rotating refresh token', () async {
    final auth = McpImageAuth(
      fixtureProvider,
      id: 'uplink-fixture',
      client: MockClient((req) async {
        expect(req.followRedirects, isFalse);
        expect(req.url.toString(), 'https://api.example.org/api/www/oauth/token');
        expect(req.bodyFields, {
          'client_id': 'uplink-fixture',
          'resource': fixtureProvider.endpoint.toString(),
          'grant_type': 'refresh_token',
          'refresh_token': 'old',
        });
        return http.Response(jsonEncode({'access_token': 'new', 'expires_in': 3600}), 200);
      }),
    );
    addTearDown(auth.close);
    final grant = await auth.refresh('old');
    expect(grant.refresh, 'old');
    expect(grant.access, 'new');
    expect(grant.stale, isFalse);
  });

  test('invalid input is rejected before image decoding', () async {
    await expectLater(normalizeImage(Uint8List(0), McpImageKind.image), throwsA(McpImageProblem.invalid));
    await expectLater(normalizeImage(Uint8List((16 << 20) + 1), McpImageKind.image), throwsA(McpImageProblem.invalid));
  });
}
