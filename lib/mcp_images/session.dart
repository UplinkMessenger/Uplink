import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../sms.dart';
import 'auth.dart';
import 'codex.dart';
import 'mcp.dart';
import 'provider.dart';

/// An open settings or generation panel owns a session. The token is scoped
/// to this Uplink account, never to a chat or a synced plugin preference.
class McpImageSession {
  McpImageSession(
    this.provider,
    this.owner,
    this.active, {
    Future<String?> Function()? read,
    Future<void> Function(String)? write,
    McpImageClient Function(String)? client,
  }) : _read = read ?? (() => Sms.instance.secretRead(vaultKey(owner))),
       _write = write ?? ((value) => Sms.instance.secretKeep(vaultKey(owner), value)),
       _client = client ?? ((token) => McpImageClient(provider, token)) {
    _open.add(this);
  }

  static final _open = <McpImageSession>{};
  // One vault entry per account allows sign-out to clear even removed plugins.
  static String vaultKey(String owner) => core.pictureVault(owner);
  Future<Map<String, String>> _grants() async {
    final raw = await _read();
    _check();
    if (raw == null || raw.isEmpty) return {};
    return Map<String, String>.from(jsonDecode(raw) as Map);
  }

  static Future<void> _saving = Future.value();

  /// A pack can be replaced or withdrawn outside its own settings screen.
  static void closeProvider(String id) {
    for (final session in _open.toList()) {
      if (session.provider.name == id) session.close();
    }
  }

  static Future<void> leave(String owner) {
    for (final session in _open.toList()) {
      if (owner.toLowerCase() == session.owner.toLowerCase()) session.close();
    }
    return _saving;
  }

  final McpImageProvider provider;
  final String owner;
  final bool Function() active;
  final Future<String?> Function() _read;
  final Future<void> Function(String) _write;
  final McpImageClient Function(String) _client;
  McpImageClient? _mcp;
  McpImageAuth? _auth;
  McpImageCodex? _codex;
  static const _codexMarker = 'via-codex';
  McpImageClient _openClient(McpImageGrant grant) =>
      grant.access == _codexMarker ? McpImageClient(provider, '', bridge: McpImageCodex(provider, owner)) : _client(grant.access);
  Future<void> connectCodex(Future<bool> Function(String) open) async {
    _check();
    final codex = _codex = McpImageCodex(provider, owner);
    try {
      await codex.login(open);
    } finally {
      codex.close();
    }
    _check();
    const grant = McpImageGrant(_codexMarker);
    final client = _mcp = _openClient(grant);
    try {
      await client.connect();
      await _save(grant);
    } finally {
      client.close();
    }
  }

  bool get current => _open.contains(this) && active();
  void _check() {
    if (!current) throw McpImageProblem.expired;
  }

  void close() {
    _open.remove(this);
    _codex?.close();
    _auth?.close();
    _mcp?.close();
  }

  Future<McpImageGrant?> _load() async {
    _check();
    await _saving;
    _check();
    try {
      final raw = (await _grants())[provider.identity];
      return raw == null || raw.isEmpty ? null : McpImageGrant.decode(raw);
    } on McpImageProblem {
      rethrow;
    } catch (_) {
      throw McpImageProblem.storage;
    }
  }

  Future<bool> connected() async => await _load() != null;

  Future<void> _save(McpImageGrant? grant) {
    final result = _saving.then((_) async {
      _check();
      try {
        final saved = await _grants();
        if (grant == null) {
          saved.remove(provider.identity);
        } else {
          saved[provider.identity] = grant.encode();
        }
        await _write(saved.isEmpty ? '' : jsonEncode(saved));
      } on McpImageProblem {
        rethrow;
      } catch (_) {
        throw McpImageProblem.storage;
      }
    });
    _saving = result.catchError((_) {});
    return result;
  }

  Future<void> disconnect() {
    _check();
    for (final other in _open.toList()) {
      if (other != this && vaultKey(owner) == vaultKey(other.owner) && provider.identity == other.provider.identity) other.close();
    }
    return _save(null);
  }

  Future<void> connect({String? token, Future<bool> Function(String)? browser}) async {
    _check();
    final auth = _auth = McpImageAuth(provider);
    try {
      final grant = browser == null ? McpImageGrant(token?.trim() ?? '') : await auth.authorize(browser);
      _check();
      if (grant.access == _codexMarker) throw McpImageProblem.auth;
      final client = _mcp = _client(grant.access);
      await client.connect().timeout(const Duration(seconds: 45));
      await _save(grant);
    } finally {
      _mcp?.close();
      auth.close();
    }
  }

  Future<Uint8List> generate(McpImageKind kind, String prompt) async {
    final saved = await _load();
    if (saved == null) throw McpImageProblem.auth;
    var grant = saved;
    try {
      if (saved.stale) {
        if (saved.refresh == null) throw McpImageProblem.auth;
        final auth = _auth = McpImageAuth(provider);
        grant = await auth.refresh(saved.refresh!);
        await _save(grant);
      }
      _check();
      final client = _mcp = _openClient(grant);
      final result = await client.generate(kind, prompt).timeout(const Duration(minutes: 4));
      _check();
      return result;
    } finally {
      _mcp?.close();
      _auth?.close();
    }
  }
}
