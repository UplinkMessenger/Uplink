import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';

import '../platform_info.dart';
import 'mcp.dart';
import 'provider.dart';

/// Codex itself authenticates and calls the MCP server. No tokens, config files or
/// conversations from a user's regular Codex profile are read by Uplink.
/// A private stdio channel is used, never a listening TCP proxy or a model turn.
class McpImageCodex implements McpImageTools {
  McpImageCodex(this.provider, this.owner) : _endpoint = provider.endpoint, _testHome = null;
  @visibleForTesting
  McpImageCodex.loopback(this.provider, int port, Directory home)
    : owner = 'fixture',
      _testHome = home,
      _endpoint = Uri.parse('http://127.0.0.1:$port/test');

  final McpImageProvider provider;
  final String owner;
  final Directory? _testHome;
  final Uri _endpoint;
  static core.PictureProgram get _program => core.pictureProgram(PlatformInfo.operatingSystem);
  static bool get supported => _program.supported;
  static String get _binary {
    final program = _program;
    return core.pictureExecutable(PlatformInfo.operatingSystem, [
      for (final path in program.locations) File(path).existsSync(),
    ]);
  }

  final _pending = <int, Completer<String>>{};
  final _login = Completer<String>();
  int _id = 0;
  Process? _process;
  bool _closed = false;
  String _thread = '';
  late String _name;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _process?.kill();
    if (!_login.isCompleted) _login.complete('{}');
    for (final reply in _pending.values) {
      if (!reply.isCompleted) reply.completeError(McpImageProblem.expired);
    }
    _pending.clear();
  }

  void _send(String message) {
    if (_closed) throw McpImageProblem.expired;
    _process!.stdin.writeln(message);
  }

  void _receive(String line) {
    if (_closed) return;
    try {
      final frame = core.pictureFrame(line, _name);
      switch (frame.kind) {
        case core.PictureFrameKind.ignore:
          return;
        case core.PictureFrameKind.close:
          close();
        case core.PictureFrameKind.reject:
          _send(frame.text);
        case core.PictureFrameKind.login:
          if (!_login.isCompleted) _login.complete(frame.text);
        case core.PictureFrameKind.answer:
          _pending.remove(frame.id)?.complete(frame.text);
        case core.PictureFrameKind.error:
          _pending.remove(frame.id)?.completeError(McpImageProblem.codex);
      }
    } catch (_) {
      close();
    }
  }

  Future<String> _rpc(core.PictureCommand command, {String dir = '', String tool = '', String args = '{}'}) async {
    final id = ++_id;
    final request = core.pictureRpc((
      command: command,
      id: id,
      service: provider.service(),
      server: _name,
      thread: _thread,
      dir: dir,
      tool: tool,
      args: args,
    ));
    if (request == null) throw McpImageProblem.missing;
    _send(request.text);
    if (!request.wait) return '{}';
    final reply = _pending[id] = Completer<String>();
    try {
      return await reply.future.timeout(Duration(seconds: imageLimits.rpc));
    } finally {
      _pending.remove(id);
    }
  }

  Future<String> _start() async {
    final home = core.pictureHome(provider.service(), owner);
    final dir = _testHome ?? Directory('${(await getApplicationSupportDirectory()).path}/$home');
    await dir.create(recursive: true);
    if (_closed) throw McpImageProblem.expired;
    final args = core.pictureSettings(service: provider.service(), owner: owner, testPort: _testHome == null ? null : _endpoint.port);
    final Process process;
    try {
      process = await Process.start(_binary, args, workingDirectory: dir.path, environment: {'CODEX_HOME': dir.path});
    } on ProcessException {
      throw McpImageProblem.codex;
    }
    if (_closed) {
      process.kill();
      throw McpImageProblem.expired;
    }
    _process = process;
    process.stderr.drain<void>().ignore();
    process.stdin.done.ignore();
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(_receive, onDone: close, onError: (Object _) => close());
    return dir.path;
  }

  // One command per reply. The core chooses the next operation and validates
  // the endpoint and authorization URL before asking the platform to open it.
  Future<String> _visit(Future<bool> Function(String)? open) async {
    final service = provider.service();
    _name = core.pictureCodexName(service, owner);
    core.PictureVisit next(core.PictureVisit? previous, String reply) => core.pictureVisit(
      service: service,
      server: _name,
      endpoint: _endpoint.toString(),
      login: open != null,
      previous: previous,
      reply: reply,
    );
    var visit = next(null, ''), dir = '';
    while (true) {
      _thread = visit.thread;
      switch (visit.phase) {
        case core.PicturePhase.start:
          dir = await _start();
          visit = next(visit, '');
        case core.PicturePhase.rpc:
          visit = next(visit, await _rpc(visit.command, dir: dir));
        case core.PicturePhase.browse:
          visit = next(visit, (await open!(visit.text)).toString());
        case core.PicturePhase.waiting:
          visit = next(visit, await _login.future.timeout(Duration(seconds: imageLimits.login)));
        case core.PicturePhase.done:
          return visit.text;
        case core.PicturePhase.auth:
          throw McpImageProblem.auth;
        case core.PicturePhase.codex:
          throw McpImageProblem.codex;
        case core.PicturePhase.login:
          throw McpImageProblem.login;
      }
    }
  }

  Future<void> login(Future<bool> Function(String) open) async {
    await _visit(open);
  }

  @override
  Future<Map<String, Map>> discover() async => Map<String, Map>.from(jsonDecode(await _visit(null)));

  @override
  Future<Map> call(String name, Map<String, Object> args) async =>
      jsonDecode(await _rpc(core.PictureCommand.call, tool: name, args: jsonEncode(args)));
}
