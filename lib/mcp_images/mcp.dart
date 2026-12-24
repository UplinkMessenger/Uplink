// Asks an image plugin's service for a picture, sticker or reaction over MCP, and checks what comes back.
// The panel is lib/ui/assistant/mcp_image_panel.dart. No chat is sent with a request, and none is repeated by itself.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:http/http.dart' as http;

import 'provider.dart';
import 'sticker.dart';

enum McpImageKind {
  reaction(
    'Reaction',
    'One expressive reaction icon, bold silhouette, readable at 48 pixels. Center on a transparent square, no lettering.',
    192,
  ),
  image('Image', 'One finished standalone image, without a mockup or frame.', 2048),
  sticker(
    'Sticker',
    'One centered die-cut sticker with a continuous white outline and generous margins on a square canvas. '
        'Return a transparent PNG with real alpha outside the outline. Never draw a checkerboard, grid or shadow. '
        'If alpha is unavailable, use a completely solid white background.',
    512,
  );

  const McpImageKind(this.label, this.direction, this.side);
  final String label, direction;
  final int side;
}

enum McpImageProblem implements Exception {
  auth('Connect the image service again to continue.'),
  codex('Couldn’t start the image service through Codex. Check that the latest Codex CLI is installed.'),
  access('The image service denied access. Check the account permissions.'),
  limit('The image service is busy or out of credits. Check your account before retrying.'),
  missing('This account doesn’t offer image generation.'),
  invalid('The image service returned an unsupported image or message.'),
  refused('The image service couldn’t generate that image. Check your prompt and credits.'),
  timeout('Still waiting for the image service. Check your project before trying again.'),
  network('Couldn’t reach the image service. Check your project before retrying.'),
  expired('The plugin or account changed. Open the image service again.'),
  storage('Couldn’t access the device vault.'),
  login('Couldn’t complete sign-in. Try again or connect with a token.');

  const McpImageProblem(this.message);
  final String message;
}

abstract interface class McpImageTools {
  Future<Map<String, Map>> discover();
  Future<Map> call(String name, Map<String, Object> args);
  void close();
}

/// A single MCP session. No chat or sender data enters the request.
/// Never retry a generation automatically as it can spend credits.
class McpImageClient {
  McpImageClient(this.provider, this._token, {this.bridge, http.Client? client, this.pollInterval = const Duration(seconds: 3)})
    : _http = client ?? http.Client();

  final McpImageProvider provider;
  static const _limit = 16 << 20;
  static const _protocols = {'2025-11-25', '2025-06-18', '2025-03-26'};
  final McpImageTools? bridge;
  final String _token;
  final http.Client _http;
  final Duration pollInterval;
  final _tools = <String, Map>{};
  final _closed = Completer<void>();
  int _next = 0;
  String? _session, _protocol;

  void close() {
    if (_closed.isCompleted) return;
    _closed.complete();
    _http.close();
    bridge?.close();
  }

  void _check() {
    if (_closed.isCompleted) throw McpImageProblem.expired;
  }

  static void _checkResponse(http.StreamedResponse r) {
    if (r.statusCode == 401) throw McpImageProblem.auth;
    if (r.statusCode == 403) throw McpImageProblem.access;
    if (r.statusCode == 429 || r.statusCode == 402) throw McpImageProblem.limit;
    if (r.statusCode < 200 || r.statusCode >= 300) throw McpImageProblem.network;
    if ((r.contentLength ?? 0) > _limit) throw McpImageProblem.invalid;
  }

  static Stream<List<int>> _bounded(http.StreamedResponse r) async* {
    var size = 0;
    await for (final part in r.stream) {
      size += part.length;
      if (size > _limit) throw McpImageProblem.invalid;
      yield part;
    }
  }

  static String? _header(http.StreamedResponse response, String name) =>
      response.headers[name] ?? response.headers.entries.where((e) => e.key.toLowerCase() == name).firstOrNull?.value;

  // A stream can stay open after our response and include progress events.
  Future<Map> _reply(http.StreamedResponse response, int id) async {
    final source = _bounded(response).transform(utf8.decoder);
    if (_header(response, 'content-type')?.toLowerCase().startsWith('text/event-stream') == true) {
      final data = <String>[];
      await for (final line in source.transform(const LineSplitter())) {
        if (line.startsWith('data:')) data.add(line.substring(5).trimLeft());
        if (line.isNotEmpty || data.isEmpty) continue;
        final item = jsonDecode(data.join('\n'));
        data.clear();
        if (item is Map && item['id'] == id) return item;
      }
    } else {
      final item = jsonDecode(await source.join());
      if (item is Map && item['id'] == id) return item;
    }
    throw McpImageProblem.invalid;
  }

  Future<Map> _request(String method, Map params, {bool notify = false}) async {
    _check();
    final id = ++_next;
    final req = http.Request('POST', provider.endpoint)
      ..followRedirects = false
      ..headers.addAll({
        'Authorization': 'Bearer $_token',
        'Accept': 'application/json, text/event-stream',
        'Content-Type': 'application/json',
        'Mcp-Session-Id': ?_session,
        'MCP-Protocol-Version': ?_protocol,
      })
      ..body = jsonEncode({'jsonrpc': '2.0', if (!notify) 'id': id, 'method': method, 'params': params});
    final response = await _http.send(req).timeout(const Duration(seconds: 90));
    _check();
    _checkResponse(response);
    if (notify) {
      await _bounded(response).drain<void>().timeout(const Duration(seconds: 10));
      return const {};
    }
    final data = await _reply(response, id).timeout(const Duration(seconds: 90));
    _check();
    if (data['error'] != null || data['result'] is! Map) throw McpImageProblem.invalid;
    if (method == 'initialize') _session = _header(response, 'mcp-session-id');
    final result = data['result'] as Map;
    if (result['isError'] == true) throw McpImageProblem.refused;
    return result;
  }

  Future<void> connect() async {
    _check();
    if (_tools.containsKey(provider.profile.tool)) return;
    if (bridge case final backend?) {
      _tools.addAll(await backend.discover());
      _check();
      if (!_tools.containsKey(provider.profile.tool)) throw McpImageProblem.missing;
      return;
    }
    if (_token.trim().isEmpty || _token.contains(RegExp(r'\s'))) throw McpImageProblem.auth;
    final init = await _request('initialize', {
      'protocolVersion': _protocols.first,
      'clientInfo': {'name': 'Uplink', 'version': '1.0.0'},
      'capabilities': <String, Object>{},
    });
    if (!_protocols.contains(init['protocolVersion'])) throw McpImageProblem.invalid;
    _protocol = init['protocolVersion'] as String;
    await _request('notifications/initialized', const {}, notify: true);
    String? cursor;
    for (var page = 0; page < 8; page++) {
      final list = await _request('tools/list', {'cursor': ?cursor});
      if (list['tools'] case List tools) {
        for (final tool in tools.whereType<Map>()) {
          if (tool['name'] case final String name) _tools[name] = tool;
        }
      }
      if (list['nextCursor'] is! String || list['nextCursor'] == '') break;
      cursor = list['nextCursor'] as String;
    }
    if (!_tools.containsKey(provider.profile.tool)) throw McpImageProblem.missing;
  }

  bool _has(String name, String key) {
    final schema = _tools[name]?['inputSchema'];
    return schema is Map && schema['properties'] is Map && schema['properties'].containsKey(key);
  }

  // Only send options explicitly supported by this tool. Retrying a rejected
  // generation with a different set of arguments could charge the user twice.
  Map<String, Object> _stickerOptions(String name) {
    final schema = _tools[name]?['inputSchema'];
    if (schema is! Map || schema['properties'] is! Map) return const {};
    final fields = schema['properties'] as Map;
    bool offers(String field, String value) {
      final spec = fields[field];
      return spec is Map && spec['enum'] is List && (spec['enum'] as List).contains(value);
    }

    return {
      if (offers('background', 'transparent'))
        'background': 'transparent'
      else if (fields['transparent_background'] case {'type': 'boolean'})
        'transparent_background': true,
      if (offers('output_format', 'png')) 'output_format': 'png',
    };
  }

  Future<Map> _call(String tool, Map<String, Object> args) async {
    _check();
    final result = await (bridge?.call(tool, args) ?? _request('tools/call', {'name': tool, 'arguments': args}));
    _check();
    if (result['isError'] == true) throw McpImageProblem.refused;
    return result;
  }

  Future<Uint8List> generate(McpImageKind kind, String prompt) async {
    final text = prompt.trim();
    if (text.isEmpty || text.length > 1500) throw McpImageProblem.invalid;
    await connect();
    final generate = provider.profile.tool;
    var result = await _call(generate, {
      'prompt': '${kind.direction}\n$text',
      if (_has(generate, 'include_images')) 'include_images': true,
      if (_has(generate, 'aspect_ratio') && kind != McpImageKind.image) 'aspect_ratio': '1:1',
      if (kind == McpImageKind.sticker) ..._stickerOptions(generate),
    });
    final status = provider.profile.statusTools.where(_tools.containsKey).firstOrNull;
    String? task, project;
    for (var attempt = 0; attempt <= 60; attempt++) {
      _check();
      final parts = _parts(result).toList();
      for (final part in parts) {
        if (const {
          'failed',
          'error',
          'rejected',
          'cancelled',
          'canceled',
          'blocked',
        }.contains(part['status']?.toString().toLowerCase())) {
          throw McpImageProblem.refused;
        }
        if (part['project_id'] case String id) project ??= id;
        if (part['task_id'] case String id) task ??= id;
        if (part['task_ids'] case [String id, ...]) task ??= id;
      }
      for (final part in parts) {
        if (part['type'] == 'image' && part['data'] is String) {
          return _decode(part['data'], kind);
        }
        if (part['b64_json'] case String bytes) return _decode(bytes, kind);
      }
      for (final part in parts) {
        final url = part['image_url'] ?? part['artifact_url'] ?? part['url'];
        if (url is! String) continue;
        final uri = Uri.tryParse(url);
        if (uri == null ||
            uri.scheme != 'https' ||
            uri.userInfo.isNotEmpty ||
            uri.port != 443 ||
            !(uri.host == provider.mediaDomain || uri.host.endsWith('.${provider.mediaDomain}'))) {
          continue;
        }
        // No bearer token or session headers go to the media host.
        final download = await _http.send(http.Request('GET', uri)..followRedirects = false).timeout(const Duration(seconds: 30));
        _checkResponse(download);
        final bytes = BytesBuilder(copy: false);
        await _bounded(download).forEach(bytes.add).timeout(const Duration(seconds: 40));
        _check();
        return normalizeImage(bytes.takeBytes(), kind);
      }
      if (task == null || task.isEmpty || status == null) throw McpImageProblem.invalid;
      if (attempt == 60) throw McpImageProblem.timeout;
      await Future.any([Future<void>.delayed(pollInterval), _closed.future]);
      _check();
      result = await _call(status, {
        if (_has(status, 'task_id') && !_has(status, 'task_ids')) 'task_id': task else 'task_ids': [task],
        if (_has(status, 'project_id')) 'project_id': ?project,
        if (_has(status, 'include_images')) 'include_images': true,
      });
    }
    throw McpImageProblem.timeout;
  }

  static Future<Uint8List> _decode(String encoded, McpImageKind kind) {
    try {
      if (encoded.length > _limit) throw McpImageProblem.invalid;
      return normalizeImage(base64Decode(encoded), kind);
    } on FormatException {
      throw McpImageProblem.invalid;
    }
  }

  static Iterable<Map> _parts(dynamic data, [int depth = 0]) sync* {
    if (depth > 8) return;
    if (data is List) {
      for (final item in data) {
        yield* _parts(item, depth + 1);
      }
    } else if (data is Map) {
      if (data['type'] == 'text' && data['text'] is String) {
        try {
          yield* _parts(jsonDecode(data['text']), depth + 1);
        } on FormatException {
          // Never take task ids or links out of arbitrary prose.
        }
      }
      for (final key in const [
        'structuredContent',
        'content',
        'tasks',
        'task',
        'artifacts',
        'artifact',
        'output',
        'image',
        'images',
        'outputs',
        'result',
        'data',
      ]) {
        if (data[key] is List || data[key] is Map) yield* _parts(data[key], depth + 1);
      }
      yield data;
    }
  }
}

/// Decode once, bound the pixel count before allocating a frame, and strip
/// metadata. The bytes previewed are exactly the PNG attached to the chat.
Future<Uint8List> normalizeImage(Uint8List bytes, McpImageKind kind) async {
  if (bytes.isEmpty || bytes.length > 16 << 20) throw McpImageProblem.invalid;
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final info = await ui.ImageDescriptor.encoded(buffer);
    try {
      final longest = info.width > info.height ? info.width : info.height;
      if (longest > 8192 || info.width * info.height > 24000000) throw McpImageProblem.invalid;
      final codec = await info.instantiateCodec(
        targetWidth: longest > kind.side && info.width >= info.height ? kind.side : null,
        targetHeight: longest > kind.side && info.height > info.width ? kind.side : null,
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          if (kind == McpImageKind.sticker) {
            final pixels = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
            if (pixels != null) {
              final sticker = await compute(stickerCutout, (
                rgba: Uint8List.sublistView(pixels),
                width: frame.image.width,
                height: frame.image.height,
              ));
              if (sticker != null) return sticker;
            }
          }
          final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
          if (png == null || png.lengthInBytes > 16 << 20) throw McpImageProblem.invalid;
          return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } finally {
      info.dispose();
    }
  } catch (_) {
    throw McpImageProblem.invalid;
  } finally {
    buffer.dispose();
  }
}
