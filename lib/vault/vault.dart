import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import 'exchange.dart';

typedef Json = Map<String, dynamic>;
bool vaultId(Object? s) => s is String && core.vaultName(s) != null;
String newVaultId() => core.vaultId();
int nowMs() => AppCore.clock().millisecondsSinceEpoch;
Never denied() => throw const VaultUnavailable();

class VaultUnavailable implements Exception {
  const VaultUnavailable();
}

String generatePassword({int length = 24, bool numeric = false}) =>
    core.vaultPassword(length, numeric) ?? denied();

enum SecretKind {
  login('Login'),
  pin('PIN'),
  wifi('Wi-Fi'),
  note('Secure note');

  const SecretKind(this.title);
  final String title;
}

class Secret {
  Secret(
    this.title,
    this.kind,
    this.user,
    this.value, {
    String? id,
    this.folder,
  }) : id = id ?? newVaultId();
  final String id, title, user, value;
  final SecretKind kind;
  final String? folder;
  factory Secret.read(Json m) => Secret(
    m['title'],
    SecretKind.values.byName(m['kind']),
    m['user'],
    m['value'],
    id: m['id'] as String,
    folder: m['folder'],
  );
}

enum Lifetime {
  short('10 minutes'),
  day('1 day'),
  forever('Until revoked');

  const Lifetime(this.label);
  final String label;
  static final _durations = core.vaultLifetimes();
  int get ms => _durations[index];
}

class Grant {
  Grant(
    this.id,
    this.peer,
    this.target,
    this.collection,
    this.once,
    this.expires,
  );
  final String id, peer, target;
  final bool collection, once;
  final int expires;
  bool active(int at) => core.vaultActive(expires, at);
  factory Grant.read(Json m) => Grant(
    m['id'],
    m['peer'],
    m['target'],
    m['collection'],
    m['once'],
    m['expires'],
  );
}

class DeliveryView {
  DeliveryView(this.items, this.expires, this.once);
  final List<Secret> items;
  final int expires;
  final bool once;
  factory DeliveryView.read(Json m) {
    final rows = m['items'] as List;
    return DeliveryView(
      [for (final r in rows) Secret.read(r)],
      m['expires'],
      m['once'],
    );
  }
}

typedef VaultKept = ({String? record, Uint8List? file});

abstract interface class VaultStore {
  Future<VaultKept> load(String account);
  Future<void> commit(int slot, Uint8List sealed, String record);
  Future<String?> read();
  Future<void> delete(int slot);
  Future<void> close();
}

mixin VaultDevice implements core.Host {
  Vault? openVault;

  @override
  void vaultWrite({
    required int slot,
    required Uint8List sealed,
    required String record,
  }) => openVault?._write(slot, sealed, record);
  @override
  void vaultDeleteFile(int slot) => openVault?._delete(slot);
  @override
  Future<bool> vaultSend({
    required String to,
    required String kind,
    required String body,
  }) async {
    final exchange = openVault?.exchange;
    if (exchange == null) return false;
    return exchange.deliver(to, jsonDecode(body) as Json);
  }

  @override
  void vaultDone({required int number, required bool went, String? made}) =>
      openVault?._done(number, went, made);
  @override
  void vaultShut(String why) => openVault?._shut(why);
}

/// A mirror of one open vault. The file lock is held until the last write and its receipt are done.
class Vault {
  Vault._(this.account, this._store, this._app, this._own);

  final String account;
  final VaultStore _store;
  final AppCore _app;
  final bool _own;
  core.Core get running => _app.running;
  bool closed = false;
  VaultExchange? exchange;
  Map<String, String> folders = const {};
  List<Grant> grants = const [];
  List<Secret> items = const [];

  static Future<Vault> unlock(
    String account,
    VaultStore store, {
    int Function() now = nowMs,
    AppCore? app,
  }) async {
    if (!core.vaultAvailable(account, app?.openVault != null)) denied();
    final it = Vault._(
      account,
      store,
      app ?? AppCore(now: () => DateTime.fromMillisecondsSinceEpoch(now())),
      app == null,
    );
    try {
      final held = await store.load(account);
      if (it._app.openVault != null) denied();
      it._app.openVault = it;
      it.running.add(it._part);
      it._items = it.running.vaultItems().listen(it._show);
      if (!await it.running.vaultOpen(
        account: account,
        record: held.record,
        file: held.file,
      )) {
        denied();
      }
      return it;
    } catch (_) {
      await it.close();
      rethrow;
    }
  }

  bool _begun = false;
  late final _part = core.CorePart(
    begin: (_) {
      if (_begun) scheduleMicrotask(() => _shut('left'));
      _begun = true;
    },
  );
  StreamSubscription<String>? _items;

  void _show(String text) {
    if (closed || text.isEmpty) return;
    final data = jsonDecode(text) as Json;
    folders = Map<String, String>.from(data['folders']);
    items = [for (final row in data['items']) Secret.read(row)];
    grants = [for (final row in data['grants']) Grant.read(row)];
    exchange?.onSpent?.call();
  }

  Future<void> _writing = Future.value();

  Future<void> get settled async {
    Future<void> write;
    do {
      write = _writing;
      await write;
    } while (write != _writing);
  }

  void _write(int slot, Uint8List sealed, String record) {
    _writing = _writing.then((_) async {
      var went = false, read = false;
      String? receipt;
      try {
        await _store.commit(slot, sealed, record);
        went = true;
      } catch (_) {}
      try {
        receipt = await _store.read();
        read = true;
      } catch (_) {}
      await running.vaultSaved(went: went, read: read, record: receipt);
    });
  }

  void _delete(int slot) {
    _writing = _writing
        .then((_) => _store.delete(slot))
        .catchError((Object _) {});
  }

  final _pending = <int, Completer<({bool went, Grant? grant})>>{};
  void _done(int number, bool went, String? made) {
    if (closed) return;
    final result = _pending.putIfAbsent(number, Completer.new);
    if (!result.isCompleted) {
      result.complete((
        went: went,
        grant: made == null ? null : Grant.read(jsonDecode(made)),
      ));
    }
  }

  Future<Grant?> _act(Future<int> Function() begin) async {
    if (closed || !identical(_app.openVault, this)) denied();
    final number = await begin();
    if (number == 0 || closed) denied();
    final result = await _pending.putIfAbsent(number, Completer.new).future;
    _pending.remove(number);
    if (!result.went || closed) denied();
    return result.grant;
  }

  Future<String> createFolder(String name) async {
    late final core.VaultCollection collection;
    await _act(() async {
      collection = await running.vaultCollect(name);
      return collection.number;
    });
    return collection.id;
  }

  Future<void> save(Secret item) async {
    await _act(
      () => running.vaultSave(
        id: item.id,
        title: item.title,
        kind: item.kind.name,
        user: item.user,
        value: item.value,
        folder: item.folder,
      ),
    );
  }

  Future<Grant> share(
    String target,
    String peer,
    Lifetime duration, {
    bool collection = false,
    bool once = false,
  }) async {
    return await _act(
          () => running.vaultShare(
            target: target,
            friend: peer,
            lasts: duration.ms,
            collection: collection,
            once: once,
          ),
        ) ??
        denied();
  }

  Future<void> delete(String id) async {
    await _act(() => running.vaultDelete(id));
  }

  Future<void> revoke(String id) async {
    await _act(() => running.vaultRevoke(id));
  }

  void touch() {
    if (!closed) unawaited(running.vaultTouch());
  }

  void _shut(String why) {
    if (closed) return;
    final notify = exchange?.onShut;
    unawaited(close());
    notify?.call(why);
  }

  Future<void>? _closing;
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    closed = true;
    exchange?.close();
    items = const [];
    folders = const {};
    grants = const [];
    for (final done in _pending.values) {
      if (!done.isCompleted) done.complete((went: false, grant: null));
    }
    _pending.clear();
    try {
      if (identical(_app.openVault, this)) {
        running.remove(_part);
        await _items?.cancel();
        await running.vaultClose();
        await settled;
      }
    } finally {
      if (identical(_app.openVault, this)) _app.openVault = null;
      try {
        if (_own) await _app.end();
      } finally {
        await _store.close();
      }
    }
  }
}
