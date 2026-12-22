import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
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
  List<String> get _tools => [provider.profile.tool, ...provider.profile.statusTools];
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

  final _pending = <int, Completer<Map>>{};
  final _login = Completer<Map>();
  int _id = 0;
  Process? _process;
  bool _closed = false;
  late String _thread;
  late String _name;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _process?.kill();
    if (!_login.isCompleted) _login.complete({});
    for (final reply in _pending.values) {
      if (!reply.isCompleted) reply.completeError(McpImageProblem.expired);
    }
    _pending.clear();
  }

  void _send(Map message) {
    if (_closed) throw McpImageProblem.expired;
    _process!.stdin.writeln(jsonEncode(message));
  }

  void _receive(String line) {
    if (_closed) return;
    try {
      final data = jsonDecode(line) as Map;
      final id = data['id'];
      if (data['method'] != null) {
        // No user data requests, command execution, or write approvals.
        if (id != null) {
          _send({
            'id': id,
            'error': {'code': -32601, 'message': 'Unsupported request'},
          });
        } else if (data['method'] == 'mcpServer/oauthLogin/completed' && !_login.isCompleted && data['params']?['name'] == _name) {
          _login.complete(data['params']);
        }
        return;
      }
      final reply = _pending.remove(id);
      if (reply == null) return;
      if (data['result'] is Map) {
        reply.complete(data['result']);
      } else {
        reply.completeError(McpImageProblem.codex);
      }
    } catch (_) {
      close();
    }
  }

  Future<Map> _rpc(String method, Map params) async {
    final id = ++_id;
    final reply = Completer<Map>();
    _send({'id': id, 'method': method, 'params': params});
    _pending[id] = reply;
    try {
      return await reply.future.timeout(const Duration(seconds: 100));
    } finally {
      _pending.remove(id);
    }
  }

  Future<void> _start() async {
    final scope = sha256.convert(utf8.encode('${owner.toLowerCase()}:${provider.identity}')).toString().substring(0, 20);
    _name = 'uplink_${provider.name}_$scope';
    final dir = _testHome ?? Directory('${(await getApplicationSupportDirectory()).path}/mcp-images/${provider.name}/$scope');
    await dir.create(recursive: true);
    if (_closed) throw McpImageProblem.expired;
    final args = [
      'app-server',
      '--stdio',
      '-c',
      'mcp_oauth_credentials_store="keyring"',
      '-c',
      'mcp_servers.$_name={url=${jsonEncode(_endpoint.toString())}, oauth={client_id=${jsonEncode(provider.codexClient)}}, enabled_tools=${jsonEncode(_tools)}}',
    ];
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
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_receive, onDone: close, onError: (Object _) => close());
    await _rpc('initialize', {
      'clientInfo': {'name': 'uplink', 'version': '1.0'},
      'capabilities': {'experimentalApi': true, 'requestAttestation': false},
    });
    _send({'method': 'initialized', 'params': {}});
    final start = await _rpc('thread/start', {
      'cwd': dir.path,
      'ephemeral': true,
      'sandbox': 'read-only',
      'approvalPolicy': 'never',
    });
    _thread = start['thread']['id'];
  }

  Future<Map> _status() async {
    final list = await _rpc('mcpServerStatus/list', {'serverName': _name, 'threadId': _thread});
    final server = (list['data'] as List).whereType<Map>().where((s) => s['name'] == _name).firstOrNull;
    if (server == null || server['httpUrl'] != _endpoint.toString()) throw McpImageProblem.codex;
    return server;
  }

  Future<void> login(Future<bool> Function(String) open) async {
    if (provider.codexClient.isEmpty) throw McpImageProblem.login;
    await _start();
    final before = await _status();
    if (before['runtimeStatus'] == 'connected' && before['tools']?[provider.profile.tool] != null) return;
    final auth = await _rpc('mcpServer/oauth/login', {'name': _name, 'threadId': _thread, 'timeoutSecs': 240});
    final uri = Uri.parse(auth['authorizationUrl']);
    final authorize = Uri.parse('${provider.issuer}/oauth/authorize');
    if (uri.scheme != 'https' ||
        uri.host != authorize.host ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.path != authorize.path ||
        uri.queryParameters['client_id'] != provider.codexClient ||
        !await open(uri.toString())) {
      throw McpImageProblem.login;
    }
    final done = await _login.future.timeout(const Duration(minutes: 4));
    if (done['success'] != true || auth['loginId'] != done['loginId']) throw McpImageProblem.login;
  }

  @override
  Future<Map<String, Map>> discover() async {
    await _start();
    final status = await _status();
    if (status['authStatus'] == 'notLoggedIn' || status['runtimeStatus'] == 'authenticationRequired') throw McpImageProblem.auth;
    final tools = status['tools'] as Map;
    return {
      for (final name in _tools)
        if (tools[name] is Map) name: tools[name] as Map,
    };
  }

  @override
  Future<Map> call(String name, Map<String, Object> args) async {
    if (!_tools.contains(name)) throw McpImageProblem.missing;
    return _rpc('mcpServer/tool/call', {'threadId': _thread, 'server': _name, 'tool': name, 'arguments': args});
  }
}
