// The Vault plugin's own model: logins, PINs and notes, whom each is shared with, and the password generator.
// lib/vault/device_store.dart writes it to disk and lib/vault/exchange.dart shares from it.
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:uplink_crypto/crypto.dart';

typedef Json = Map<String, dynamic>;
final _id = RegExp(r'^[a-f0-9]{32}$');
bool vaultId(Object? s) => s is String && s.length == 32 && _id.hasMatch(s);
String newVaultId() => NetCrypto.hex(NetCrypto.randomBytes(16));
int nowMs() => DateTime.now().millisecondsSinceEpoch;
Never denied() => throw const VaultUnavailable();

class VaultUnavailable implements Exception {
  const VaultUnavailable();
}

String generatePassword({int length = 24, bool numeric = false}) {
  const digits = '0123456789';
  const chars =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!@#%*-_=+?';
  final alphabet = numeric ? digits : chars;
  if (length < 6 || length > 128) denied();
  final rng = Random.secure();
  return List.generate(
    length,
    (_) => alphabet[rng.nextInt(alphabet.length)],
  ).join();
}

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
  }) : id = id ?? newVaultId() {
    if (!vaultId(this.id) ||
        title.trim().isEmpty ||
        title.length > 80 ||
        user.length > 160 ||
        value.isEmpty ||
        utf8.encode(value).length > 2048 ||
        (folder != null && !vaultId(folder))) {
      denied();
    }
  }
  final String id, title, user, value;
  final SecretKind kind;
  final String? folder;
  Json toJson({bool local = false}) => {
    'id': id,
    'title': title,
    'kind': kind.name,
    'user': user,
    'value': value,
    if (local) 'folder': folder,
  };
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
  short('10 minutes', 600000),
  day('1 day', 86400000),
  forever('Until revoked', 0);

  const Lifetime(this.label, this.ms);
  final String label;
  final int ms;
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
  bool active(int at) => expires == 0 || expires > at;
  Json toJson() => {
    'id': id,
    'peer': peer,
    'target': target,
    'collection': collection,
    'once': once,
    'expires': expires,
  };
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
  Json toJson() => {
    'items': [for (final s in items) s.toJson()],
    'expires': expires,
    'once': once,
  };
  factory DeliveryView.read(Json m) {
    final rows = m['items'] as List;
    if (rows.isEmpty ||
        rows.length > 12 ||
        (m['once'] == true && rows.length != 1)) {
      denied();
    }
    return DeliveryView(
      [for (final r in rows) Secret.read(r)],
      m['expires'],
      m['once'],
    );
  }
}

Uint8List sealJson(Uint8List key, Json value) {
  final clear = Uint8List.fromList(utf8.encode(jsonEncode(value)));
  try {
    return NetCrypto.seal(key, clear);
  } finally {
    clear.fillRange(0, clear.length, 0);
  }
}

Json openJson(Uint8List key, List<int> box) {
  final clear = NetCrypto.open(key, box);
  if (clear == null) denied();
  try {
    return jsonDecode(utf8.decode(clear)) as Json;
  } finally {
    clear.fillRange(0, clear.length, 0);
  }
}

abstract interface class VaultStore {
  Future<Json> load(String account);
  Future<void> commit(Json document);
  Future<void> close();
}

/// One session exclusively owns the backing store. The only durable representation
/// of item keys is inside the authenticated, account-bound document.
class Vault {
  Vault._(this.account, this._store, this._doc, this._now);
  final String account;
  final VaultStore _store;
  final int Function() _now;
  Json _doc;
  bool closed = false;
  Future<void> _tail = Future.value();

  static Future<Vault> unlock(
    String account,
    VaultStore store, {
    int Function() now = nowMs,
  }) async {
    if (!vaultId(account)) denied();
    try {
      final doc = await store.load(account);
      return Vault._(account, store, doc, now);
    } catch (_) {
      await store.close();
      rethrow;
    }
  }

  static Json empty() => {
    'items': <String, dynamic>{},
    'folders': <String, dynamic>{},
    'grants': <String, dynamic>{},
  };
  Map<String, String> get folders => Map<String, String>.from(_doc['folders']);
  List<Grant> get grants => [
    for (final row in (_doc['grants'] as Json).values) Grant.read(row),
  ];
  List<Secret> get items => [
    for (final id in (_doc['items'] as Json).keys) _item(id),
  ];
  Secret _item(String id) {
    final row = _doc['items'][id];
    if (closed || row == null) denied();
    final key = base64Decode(row['key']);
    try {
      final item = Secret.read(openJson(key, base64Decode(row['box'])));
      if (item.id != id) denied();
      return item;
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  // Serialize reads that issue secrets with mutations. A failed durable write
  // invalidates this session, including all queued requests.
  Future<T> _serial<T>(Future<T> Function() action) {
    final op = _tail.then((_) {
      if (closed) denied();
      return action();
    });
    _tail = op.then<void>((_) {}, onError: (Object _) {});
    return op;
  }

  Future<void> _commit(void Function(Json doc) change) async {
    final next = <String, dynamic>{
      for (final k in _doc.keys) k: Map<String, dynamic>.from(_doc[k]),
    };
    change(next);
    try {
      await _store.commit(next);
    } catch (_) {
      unawaited(close());
      denied();
    }
    if (closed) denied();
    _doc = next;
  }

  // A failed write can initiate close before its caller learns of the error.
  // Every caller must wait for the same store cleanup and file lock release.
  Future<void>? _closing;
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    closed = true;
    _doc = empty();
    await _tail;
    await _store.close();
  }

  Future<String> createFolder(String name) => _serial(() async {
    final title = name.trim();
    if (title.isEmpty || title.length > 60 || folders.values.contains(title)) {
      denied();
    }
    final id = newVaultId();
    await _commit((d) => d['folders'][id] = title);
    return id;
  });

  Future<void> save(Secret item) => _serial(() async {
    if (item.folder != null &&
        (!folders.containsKey(item.folder) ||
            items
                    .where((s) => s.folder == item.folder && s.id != item.id)
                    .length >=
                12)) {
      denied();
    }
    final key = NetCrypto.randomBytes(32);
    try {
      final row = {
        'key': base64Encode(key),
        'box': base64Encode(sealJson(key, item.toJson(local: true))),
      };
      await _commit((d) => d['items'][item.id] = row);
    } finally {
      key.fillRange(0, key.length, 0);
    }
  });

  Future<void> delete(String id) => _serial(
    () => _commit((d) {
      d['items'].remove(id);
      (d['grants'] as Json).removeWhere(
        (_, g) => !g['collection'] && g['target'] == id,
      );
    }),
  );

  Future<Grant> share(
    String target,
    String peer,
    Lifetime duration, {
    bool collection = false,
    bool once = false,
  }) => _serial(() async {
    if (!vaultId(peer) ||
        peer == account ||
        !vaultId(target) ||
        (collection && once) ||
        (collection
            ? !folders.containsKey(target) ||
                  !items.any((s) => s.folder == target)
            : _doc['items'][target] == null)) {
      denied();
    }
    final grant = Grant(
      newVaultId(),
      peer,
      target,
      collection,
      once,
      duration.ms == 0 ? 0 : _now() + duration.ms,
    );
    await _commit((d) => d['grants'][grant.id] = grant.toJson());
    return grant;
  });

  Future<void> revoke(String id) =>
      _serial(() => _commit((d) => d['grants'].remove(id)));

  Future<DeliveryView> redeem(
    String id,
    String peer, {
    required bool Function() verified,
  }) => _serial(() async {
    final row = _doc['grants'][id];
    if (row == null || !verified()) denied();
    final grant = Grant.read(row);
    if (grant.peer != peer || !grant.active(_now())) denied();
    final result = grant.collection
        ? items.where((s) => s.folder == grant.target).toList()
        : [_item(grant.target)];
    if (result.isEmpty) denied();
    // Spend before releasing any bytes. A lost response consumes the grant.
    if (grant.once) await _commit((d) => d['grants'].remove(id));
    if (closed || !verified() || !grant.active(_now())) denied();
    return DeliveryView(result, grant.expires, grant.once);
  });
}
