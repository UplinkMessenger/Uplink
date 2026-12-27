import 'dart:async';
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
  Future<String> _grants() async {
    final raw = await _read();
    _check();
    return raw ?? '';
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
      if (core.pictureRetire(owner: owner, other: session.owner)) session.close();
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
  McpImageClient _bridge() => McpImageClient(provider, '', bridge: McpImageCodex(provider, owner));

  Future<void> connectCodex(Future<bool> Function(String) open) async {
    _check();
    final codex = _codex = McpImageCodex(provider, owner);
    try {
      await codex.login(open);
    } finally {
      codex.close();
    }
    _check();
    final grant = McpImageGrant(core.pictureBridgeMarker());
    final client = _mcp = _bridge();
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

  Future<core.PictureAccess> _load() async {
    _check();
    await _saving;
    _check();
    try {
      final access = core.pictureAccess(raw: await _grants(), identity: provider.identity, now: DateTime.now().millisecondsSinceEpoch);
      if (access == null) throw McpImageProblem.storage;
      return access;
    } on McpImageProblem {
      rethrow;
    } catch (_) {
      throw McpImageProblem.storage;
    }
  }

  Future<bool> connected() async => (await _load()).grant != null;

  Future<void> _save(McpImageGrant? grant) {
    final result = _saving.then((_) async {
      _check();
      try {
        final saved = core.pictureSave(raw: await _grants(), identity: provider.identity, grant: grant?.data);
        if (saved == null) throw McpImageProblem.storage;
        await _write(saved);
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
      if (other != this && core.pictureRetire(owner: owner, other: other.owner, identity: provider.identity, peer: other.provider.identity)) {
        other.close();
      }
    }
    return _save(null);
  }

  Future<void> connect({String? token, Future<bool> Function(String)? browser}) async {
    _check();
    final auth = _auth = McpImageAuth(provider);
    try {
      final grant = browser == null ? McpImageGrant(core.pictureDirect(token ?? '') ?? (throw McpImageProblem.auth)) : await auth.authorize(browser);
      _check();
      if (core.pictureDirect(grant.access) == null) throw McpImageProblem.auth;
      final client = _mcp = _client(grant.access);
      await client.connect().timeout(Duration(seconds: imageLimits.connect));
      await _save(grant);
    } finally {
      _mcp?.close();
      auth.close();
    }
  }

  Future<Uint8List> generate(McpImageKind kind, String prompt) async {
    final saved = await _load();
    try {
      final McpImageClient client;
      switch (saved.mode) {
        case core.PictureUse.reconnect:
          throw McpImageProblem.auth;
        case core.PictureUse.refresh:
          final auth = _auth = McpImageAuth(provider);
          final grant = await auth.refresh(saved.grant!.refresh!);
          await _save(grant);
          _check();
          client = _client(grant.access);
        case core.PictureUse.codex:
          client = _bridge();
        case core.PictureUse.direct:
          client = _client(saved.grant!.access);
      }
      _mcp = client;
      _check();
      final result = await client.generate(kind, prompt).timeout(Duration(seconds: imageLimits.generate));
      _check();
      return result;
    } finally {
      _mcp?.close();
      _auth?.close();
    }
  }
}
