import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

import '../app_state.dart';
import 'username_purchase.dart';

/// The contract stores hashes, never spellings. This device remembers
/// candidates, never ownership or authorization. Recheck each on opening.
class UsernameBook {
  UsernameBook(this._app, String identity, String wallet)
    : _key = 'username_book_${NetCrypto.hex(NetCrypto.sha256(utf8.encode('v1/$identity/${wallet.toLowerCase()}')))}' {
    try {
      final data = jsonDecode(_app.choice(_key, '{}')) as Map;
      Iterable<String> read(String field) => (data[field] as List? ?? const []).whereType<String>().where(_canonical);
      known.addAll(read('known').take(256));
      queue.addAll(read('queue').take(32));
      if (data['pending'] case final Map saved) {
        for (final entry in saved.entries) {
          if (entry.key is String && _canonical(entry.key) && entry.value is String && _hash.hasMatch(entry.value)) {
            pending[entry.key] = entry.value;
          }
        }
      }
    } on Object {
      // A stale or unreadable cache is never a reason to sign anything.
    }
  }

  final AppState _app;
  final String _key;
  final known = <String>{}, queue = <String>{};
  final pending = <String, String>{};
  static final _hash = RegExp(r'^0x[0-9a-f]{64}$');
  static bool _canonical(String name) => core.collectibleRequest(name, 'lookup') != null && core.collectibleName(name)?.name == name;

  void save() => _app.set(_key, jsonEncode({'known': known.take(256).toList(), 'queue': queue.toList(), 'pending': pending}));

  void remember(String name, {bool confirmed = true}) {
    if (!_canonical(name)) return;
    final saved = [name, ...known.where((n) => n != name).take(255)];
    known
      ..clear()
      ..addAll(saved);
    if (confirmed) queue.remove(name);
    save();
  }

  void sent(String name, String hash) {
    if (!_hash.hasMatch(hash) || !_canonical(name)) return;
    pending[name] = hash;
    remember(name);
  }

  void transferred(String name) {
    known.remove(name);
    pending.remove(name);
    queue.remove(name);
    save();
  }

  Set<String> candidates(Iterable<String> linked) => {...pending.keys, ...known, ...linked.where(_canonical)};

  Future<core.CollectibleStatus> check(UsernamePurchase purchase, String name) async {
    final request = core.collectibleRequest(name, 'lookup');
    String reply = '';
    if (request != null && purchase.allowed()) {
      try {
        reply = await purchase.request(request, 'collectible');
      } catch (_) {
        // A failed lookup is never permission to reserve.
      }
    }
    return core.collectibleStatus(typed: name, op: 'lookup', reply: reply, now: DateTime.now().millisecondsSinceEpoch);
  }
}
