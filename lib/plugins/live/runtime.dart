import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'network.dart';
import 'provider.dart';
import 'space.dart';

/// Storage is supplied by the host and isolated by account, plugin and device.
/// Serialize writes so a late refresh cannot restore credentials after removal.
class LiveStorage {
  LiveStorage(this.readValue, this.writeValue);
  final Future<String?> Function() readValue;
  final Future<void> Function(String) writeValue;
  Future<void> _tail = Future.value();
  Future<String?> read() => _tail.then((_) => readValue());
  Future<void> write(String value) {
    final next = _tail.then((_) => writeValue(value));
    _tail = next.catchError((Object _) {});
    return next;
  }
}

class LiveRuntime extends ChangeNotifier {
  LiveRuntime({
    required this.provider,
    required this.delivery,
    required this.storage,
    required this.enabled,
    required this.alert,
    required this.open,
    required this.desktop,
    required this.owner,
    required this.digest,
    this.auth,
    this.android = false,
    this.networkFactory = LiveNetwork.new,
  });

  final LiveProvider provider;
  final LiveOAuth? auth;
  final bool desktop, android;
  final String owner, digest;
  final LiveDelivery delivery;
  final LiveStorage storage;
  final bool Function() enabled;
  final void Function(String) alert;
  final Future<bool> Function(String) open;
  final LiveNetwork Function(Set<String>) networkFactory;
  final _sent = <String>{};
  _Run? _run;
  bool _disposed = false;
  bool ready = false, connecting = false, forgetting = false;
  String? error;
  bool get active => !_disposed && enabled();
  bool get connected => _run != null && !connecting;
  LiveView? get view => _run?.view;
  LiveGrant? get grant => _run?.grant;
  bool get working => _run?.working ?? false;
  DeviceAuthorization? get deviceAuth => android ? auth?.android : null;
  String get configuredClient => deviceAuth?.clientId ?? auth?.clientId ?? '';
  bool get canSignIn => auth != null && (deviceAuth != null || desktop || !auth!.desktopOnly);
  bool _awake = true;
  void changed() {
    if (!_disposed) notifyListeners();
  }

  void recheck() {
    final run = _run;
    if (run == null || !ready || connecting || run.grant == null || run.valid) return;
    unawaited(
      disconnect().then((_) {
        error = 'Access to this Space changed. Choose another Space.';
        changed();
      }),
    );
  }

  void visibility(bool awake) {
    if (_awake == awake) return;
    _awake = awake;
    if (!awake) {
      _run?.timer?.cancel();
    } else {
      unawaited(_run?.tick());
    }
  }

  String _record(_Run? run) => jsonEncode({
    'owner': owner,
    'digest': digest,
    'events': _sent.toList(),
    if (run != null) ...{'fields': run.fields, 'client': run.clientId, 'token': run.credentials?.encode(), 'grant': run.grant?.encode()},
  });

  Future<void> restore() async {
    if (ready || !active) return;
    try {
      final raw = await storage.read();
      if (!active || raw == null || raw.isEmpty) return;
      final record = jsonDecode(raw) as Map;
      if (record['owner'] != owner || record['digest'] != digest) return;
      _sent.addAll((record['events'] as List).cast<String>().take(128));
      if (record['fields'] == null) return;
      final fields = (record['fields'] as Map).cast<String, String>();
      final run = _run = _Run(this, fields, record['client'] as String);
      if (record['grant'] case final Map grant) run.grant = LiveGrant.read(grant);
      if (record['token'] case final Map token) run.credentials = LiveToken.read(token);
      if (provider.validate(fields) != null ||
          !run.valid ||
          (auth?.needed(fields) == true && (!canSignIn || run.credentials == null || (configuredClient.isNotEmpty && configuredClient != run.clientId)))) {
        await disconnect();
        error = 'Check your account and Space permissions before reconnecting.';
        return;
      }
      unawaited(run.tick());
    } catch (_) {
      error = 'Could not restore this connection. Disconnect and try again.';
    } finally {
      ready = true;
      changed();
    }
  }

  Future<void> connect(Map<String, String> fields, {String clientId = '', LiveDestination? target, Set<String> moderators = const {}}) async {
    if (!active || !ready || forgetting || _run != null) return;
    error = provider.validate(fields);
    final oauth = auth;
    if (oauth != null && oauth.needed(fields)) {
      if (configuredClient.isNotEmpty) clientId = configuredClient;
      if (!canSignIn) {
        error = 'Enter an API key on this device.';
      } else if (clientId.trim().isEmpty) {
        error = 'Enter the registered public client ID.';
      }
    }
    if (provider.access == LiveAccess.post && target == null) error = 'Choose a Space for announcements.';
    if (target != null && (provider.access == LiveAccess.local || !delivery.options.contains(target))) error = 'This Space is unavailable.';
    if (error != null) {
      changed();
      return;
    }
    final run = _run = _Run(this, Map.unmodifiable(fields), clientId.trim());
    connecting = true;
    changed();
    try {
      if (oauth != null && oauth.needed(fields)) {
        if (deviceAuth case final device?) {
          run.credentials = await device.authorize(interactive: true);
        } else {
          final login = run.login = LiveSignIn(oauth, run.clientId, run.network);
          run.credentials = await login.connect(open);
        }
        if (!run.active) return;
      }
      if (target != null) {
        final grant = await delivery.grant(target, moderators);
        if (!run.active) {
          await delivery.revoke(grant);
          return;
        }
        run.grant = grant;
      }
      if (!run.valid) throw const LiveFailure('Check your Space permissions.');
      await storage.write(_record(run));
      if (!run.active) return;
      connecting = false;
      changed();
      unawaited(run.tick());
    } catch (failure) {
      if (!run.active) return;
      await disconnect();
      error = failure is LiveFailure ? failure.message : 'Could not save the connection on this device.';
      changed();
    }
  }

  Future<void> act(String id) async {
    final run = _run;
    if (run == null || !run.valid || connecting) return;
    // A tap during an HTTP read must apply to the same row after it finishes.
    // Recheck the action against the new view and the same session.
    if (run.working) await run.finished?.future;
    if (!run.valid || run.working) return;
    final actions = [...?run.view?.actions, for (final row in run.view?.rows ?? const <LiveRow>[]) ...row.actions];
    if (actions.any((a) => a.id == id)) await run.tick(action: id);
  }

  Future<void> disconnect({bool forget = false}) async {
    final old = _run;
    _run = null;
    connecting = false;
    forgetting = true;
    error = null;
    old?.cancel();
    changed();
    try {
      await storage.write(forget || _sent.isEmpty ? '' : _record(null));
    } catch (_) {
      error = 'Could not clear the saved connection on this device.';
    }
    try {
      if (old?.grant case final grant?) await delivery.revoke(grant);
    } catch (_) {
      error = 'Revoke the old agent in Settings.';
    }
    forgetting = false;
    changed();
  }

  @override
  void dispose() {
    _disposed = true;
    _run?.cancel();
    _run = null;
    super.dispose();
  }
}

class _Run implements LiveContext {
  _Run(this.runtime, this.fields, this.clientId) : session = runtime.provider.create(), network = runtime.networkFactory(runtime.provider.hosts);
  final LiveRuntime runtime;
  final LiveSession session;
  final LiveNetwork network;
  final Map<String, String> fields;
  @override
  final String clientId;
  LiveToken? credentials;
  LiveSignIn? login;
  LiveGrant? grant;
  LiveView? view;
  Timer? timer;
  DateTime? due;
  bool working = false;
  Completer<void>? finished;
  @override
  String field(String key) => fields[key] ?? '';
  @override
  bool get active => identical(runtime._run, this) && runtime.active;
  bool get valid => active && (grant == null ? runtime.provider.access != LiveAccess.post : runtime.delivery.allowed(grant!));
  @override
  DateTime get now => DateTime.now();
  @override
  void alert(String message) {
    if (active) runtime.alert(message);
  }

  void cancel() {
    timer?.cancel();
    login?.cancel();
    network.close();
    unawaited(session.close().catchError((Object _) {}));
  }

  @override
  Future<String> token({bool refresh = false}) async {
    final token = credentials;
    final auth = runtime.auth;
    if (!active || token == null || auth == null) throw const LiveFailure('Sign in to continue.');
    if (!refresh && !token.stale) return token.access;
    final LiveToken next;
    if (runtime.deviceAuth case final device?) {
      next = await device.authorize(interactive: false, invalidToken: refresh ? token.access : null);
    } else {
      final secret = token.refresh;
      if (secret == null || secret.isEmpty) throw const LiveFailure('Sign in again to reconnect.');
      next = await network.exchange(auth, clientId, {'grant_type': 'refresh_token', 'refresh_token': secret}, refresh: secret);
    }
    if (!active) throw const LiveFailure('Disconnected.');
    credentials = next;
    await runtime.storage.write(runtime._record(this));
    if (!active) throw const LiveFailure('Disconnected.');
    return next.access;
  }

  @override
  Future<LiveResponse> getJson(Uri url, {Map<String, String> headers = const {}}) async {
    if (!active) throw const LiveFailure('Disconnected.');
    return network.getJson(url, headers: headers);
  }

  @override
  Future<PostResult> postOnce(String event, String text) async {
    final target = grant;
    if (target == null || runtime.provider.access != LiveAccess.post || !valid) throw const LiveFailure('Check your Space permissions.');
    final key = sha256.convert(utf8.encode(jsonEncode([target.circle, target.space, event]))).toString();
    if (!runtime._sent.add(key)) return PostResult.duplicate;
    if (runtime._sent.length > 128) runtime._sent.remove(runtime._sent.first);
    // Reserve before attempting delivery. Lost acknowledgments must not
    // duplicate an announcement when the desktop reconnects.
    try {
      await runtime.storage.write(runtime._record(this));
    } catch (_) {
      runtime._sent.remove(key);
      throw const LiveFailure('Could not save the announcement.');
    }
    if (!valid) return PostResult.uncertain;
    try {
      final sent = await runtime.delivery.send(target, text, () => active);
      return sent ? PostResult.sent : PostResult.uncertain;
    } catch (_) {
      return PostResult.uncertain;
    }
  }

  Future<void> tick({String? action}) async {
    if (!active || runtime.connecting || working || !runtime._awake) return;
    timer?.cancel();
    working = true;
    finished = Completer<void>();
    final moderated = grant != null && runtime.provider.access == LiveAccess.moderate;
    try {
      if (!valid) throw const LiveFailure('Access to this Space changed. Disconnect and choose another Space.');
      if (action != null || due == null || !now.isBefore(due!)) {
        final updated = await (action == null ? session.poll(this) : session.act(this, action));
        if (!active) return;
        view = updated;
        due = now.add(updated.next);
        runtime.error = null;
      }
      if (moderated && valid) {
        final commands = runtime.delivery.commands(grant!);
        var dirty = false;
        for (final command in commands) {
          if (!valid) return;
          final response = await session.command(this, command.text);
          if (response == null) continue;
          dirty = true;
          if (!valid) return;
          final delivered = await runtime.delivery.send(grant!, response, () => active, reply: command);
          if (!delivered) runtime.error = 'Could not deliver a moderator reply.';
        }
        if (dirty && active) {
          view = await session.poll(this);
          due = now.add(view!.next);
        }
      }
    } catch (e) {
      if (!active) return;
      final failure = e is LiveFailure ? e : const LiveFailure('Connection interrupted. Retrying shortly.', retry: Duration(seconds: 30));
      runtime.error = failure.message;
      due = failure.retry == null ? null : now.add(failure.retry!);
      if (due == null) view = null;
    } finally {
      working = false;
      finished?.complete();
      finished = null;
      if (active) {
        if (due != null && runtime._awake) {
          final delay = due!.difference(now).inMilliseconds.clamp(1000, moderated ? 3000 : 86400000);
          timer = Timer(Duration(milliseconds: delay), () => unawaited(tick()));
        }
        runtime.changed();
      }
    }
  }
}
