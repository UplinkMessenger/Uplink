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
  static bool get supported => PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux;
  static String get _binary {
    if (PlatformInfo.isMacOS) {
      for (final path in const [
        '/opt/homebrew/bin/codex',
        '/usr/local/bin/codex',
        '/Applications/Codex.app/Contents/Resources/codex',
        '/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex',
      ]) {
        if (File(path).existsSync()) return path;
      }
    }
    return PlatformInfo.isWindows ? 'codex.exe' : 'codex';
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
    final request = core.pictureCommand((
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
    _send(request);
    if (command == core.PictureCommand.initialized) return '{}';
    final reply = _pending[id] = Completer<String>();
    try {
      return await reply.future.timeout(Duration(seconds: imageLimits.rpc));
    } finally {
      _pending.remove(id);
    }
  }

  Future<void> _start() async {
    _name = core.pictureCodexName(provider.service(), owner);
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
    await _rpc(core.PictureCommand.initialize);
    await _rpc(core.PictureCommand.initialized);
    _thread = core.pictureThread(await _rpc(core.PictureCommand.thread, dir: dir.path)) ?? (throw McpImageProblem.codex);
  }

  Future<core.PictureServer> _status() async =>
      core.pictureServer(raw: await _rpc(core.PictureCommand.status), service: provider.service(), server: _name, endpoint: _endpoint.toString()) ??
      (throw McpImageProblem.codex);

  Future<void> login(Future<bool> Function(String) open) async {
    if (provider.codexClient.isEmpty) throw McpImageProblem.login;
    await _start();
    if ((await _status()).ready) return;
    final auth = await _rpc(core.PictureCommand.login);
    final url = core.pictureLoginPage(provider.service(), auth);
    if (url == null || !await open(url)) throw McpImageProblem.login;
    final done = await _login.future.timeout(Duration(seconds: imageLimits.login));
    if (!core.pictureLoggedIn(auth, done)) throw McpImageProblem.login;
  }

  @override
  Future<Map<String, Map>> discover() async {
    await _start();
    final status = await _status();
    if (status.authorize) throw McpImageProblem.auth;
    return Map<String, Map>.from(jsonDecode(status.tools));
  }

  @override
  Future<Map> call(String name, Map<String, Object> args) async =>
      jsonDecode(await _rpc(core.PictureCommand.call, tool: name, args: jsonEncode(args)));
}
