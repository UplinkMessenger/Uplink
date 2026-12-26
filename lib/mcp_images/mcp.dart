// Asks an image plugin's service for a picture, sticker or reaction over MCP, and checks what comes back.
// The panel is lib/ui/assistant/mcp_image_panel.dart. No chat is sent with a request, and none is repeated by itself.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import '../app_core.dart';
import 'provider.dart';
import 'package:uplink_core/uplink_core.dart' as core;

enum McpImageKind {
  reaction('Reaction'),
  image('Image'),
  sticker('Sticker');

  const McpImageKind(this.label);
  final String label;
  core.PictureKind get kind => core.PictureKind.values.byName(name);
  String get direction => core.pictureDirection(kind);
  int get side => core.pictureSide(kind);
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
  McpImageClient(this.provider, this._token, {this.bridge, http.Client? client, this.pollInterval}) : _http = client ?? http.Client();

  final McpImageProvider provider;
  static const _limit = 16 << 20;
  final McpImageTools? bridge;
  final String _token;
  final http.Client _http;
  final Duration? pollInterval;
  String? _tools;
  final _closed = Completer<void>();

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
    if (core.pictureRefusal(r.statusCode) case final problem?) throw McpImageProblem.values.byName(problem.name);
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

  Future<core.PictureStep> _post(core.Core running, int id, core.PictureStep step) async {
    final headers = step.headers;
    final req = http.Request('POST', provider.endpoint)
      ..followRedirects = false
      ..headers.addAll({'Authorization': 'Bearer $_token', for (int i = 0; i < headers.length; i += 2) headers[i]: headers[i + 1]})
      ..body = step.text;
    final response = await _http.send(req).timeout(const Duration(seconds: 90));
    _check();
    _checkResponse(response);
    if (step.action == core.PictureAction.notify) {
      await _bounded(response).drain<void>().timeout(const Duration(seconds: 10));
      return running.pictureNext(id, '{}');
    }
    // SSE may stay open after the answer.
    Future<core.PictureStep> read() async {
      Future<core.PictureStep?> part(Uint8List bytes, bool done) => running.pictureRead(
        id: id,
        contentType: _header(response, 'content-type') ?? '',
        session: _header(response, 'mcp-session-id'),
        bytes: bytes,
        done: done,
      );
      await for (final chunk in _bounded(response)) {
        _check();
        if (await part(chunk is Uint8List ? chunk : Uint8List.fromList(chunk), false) case final next?) return next;
      }
      return (await part(Uint8List(0), true))!;
    }

    return read().timeout(const Duration(seconds: 90));
  }

  Future<void> connect() async {
    await _run(null, '');
  }

  Future<Uint8List> generate(McpImageKind kind, String prompt) async => (await _run(kind, prompt))!;

  Future<Uint8List?> _run(McpImageKind? kind, String prompt) => AppCore.use((app) async {
    _check();
    if (bridge case final backend?) {
      _tools ??= jsonEncode(await backend.discover());
      _check();
    } else if (!core.pictureToken(_token)) {
      throw McpImageProblem.auth;
    }
    final running = app.running, id = provider.open();
    try {
      var step = await running.pictureStart(id: id, service: provider.service(), kind: kind?.kind, prompt: prompt, tools: _tools);
      while (true) {
        _check();
        switch (step.action) {
          case core.PictureAction.post:
          case core.PictureAction.notify:
            step = await _post(running, id, step);
          case core.PictureAction.tool:
            final call = jsonDecode(step.text) as Map;
            final result = await bridge!.call(call['name'], Map<String, Object>.from(call['arguments']));
            _check();
            step = await running.pictureNext(id, jsonEncode(result));
          case core.PictureAction.wait:
            await Future.any([Future<void>.delayed(pollInterval ?? Duration(milliseconds: step.delay)), _closed.future]);
            _check();
            step = await running.pictureNext(id, null);
          case core.PictureAction.fetch:
            // No bearer token or session headers go to the media host.
            final download = await _http
                .send(http.Request('GET', Uri.parse(step.text))..followRedirects = false)
                .timeout(const Duration(seconds: 30));
            _checkResponse(download);
            final bytes = BytesBuilder(copy: false);
            await _bounded(download).forEach(bytes.add).timeout(const Duration(seconds: 40));
            _check();
            return await normalizeImage(bytes.takeBytes(), kind!);
          case core.PictureAction.show:
            return await normalizeImage(step.bytes, kind!);
          case core.PictureAction.ready:
            return null;
          case core.PictureAction.failed:
            throw McpImageProblem.values.byName(step.problem!.name);
        }
      }
    } finally {
      await running.pictureClose(id);
    }
  });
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
              final sticker = await core.stickerCutout(
                rgba: Uint8List.sublistView(pixels),
                width: frame.image.width,
                height: frame.image.height,
              );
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
