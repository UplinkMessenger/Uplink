import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

import '../app_state.dart';
import 'username_chain.dart';
import 'username_purchase.dart';

/// The contract stores hashes, never spellings. This device remembers
/// candidates, never ownership or authorization. Recheck each on opening.
class UsernameBook {
  UsernameBook(this._app, String identity, String wallet)
    : _buyer = wallet.toLowerCase(),
      _key = 'username_book_${NetCrypto.hex(NetCrypto.sha256(utf8.encode('v1/$identity/${wallet.toLowerCase()}')))}' {
    try {
      final data = jsonDecode(_app.choice(_key, '{}')) as Map;
      Iterable<String> read(String field) => (data[field] as List? ?? const []).whereType<String>().where(_canonical);
      known.addAll(read('known').take(256));
      queue.addAll(read('queue').take(32));
      if (data['destinations'] case final Map saved) {
        for (final name in queue) {
          if (saved[name] case final String address) destinations[name] = address;
        }
      }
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
  final String _key, _buyer;
  final known = <String>{}, queue = <String>{};
  final destinations = <String, String>{};
  final pending = <String, String>{};
  static final _hash = RegExp(r'^0x[0-9a-f]{64}$');
  static bool _canonical(String name) => core.collectibleRequest(name, 'lookup') != null && core.collectibleName(name)?.name == name;

  void save() => _app.set(
    _key,
    jsonEncode({
      'known': known.take(256).toList(),
      'queue': queue.toList(),
      'pending': pending,
      'destinations': {for (final name in queue) name: ?destinations[name]},
    }),
  );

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

  /// Keep only the public hash and the projection needed by the receipt
  /// verifier. No signatures, calldata, account key or reusable approval.
  String get _batchKey => '${_key}_registration';
  bool get batchPending => _app.choice(_batchKey, '').isNotEmpty;

  void trackBatch(core.BatchOrder order, String hash) {
    if (batchPending ||
        !_hash.hasMatch(hash) ||
        order.payer.toLowerCase() != _buyer ||
        order.helper.toLowerCase() != UsernameChain.batchPin.helper ||
        order.collection.toLowerCase() != UsernameChain.collection) {
      throw const FormatException('Unexpected registration');
    }
    _app.set(
      _batchKey,
      jsonEncode({
        'tx': hash,
        'helper': order.helper,
        'rows': [
          for (final row in order.rows) [row.name, row.recipient],
        ],
      }),
    );
  }

  ({String hash, core.BatchOrder order})? readBatch() {
    if (!batchPending) return null;
    try {
      final saved = jsonDecode(_app.choice(_batchKey, '')) as Map;
      final hash = saved['tx'] as String;
      final items = (saved['rows'] as List).cast<List>();
      if (!_hash.hasMatch(hash) ||
          (saved['helper'] as String).toLowerCase() != UsernameChain.batchPin.helper ||
          items.isEmpty ||
          items.length > UsernameChain.batchLimit) {
        return null;
      }
      final rows = <core.BatchRecipient>[];
      for (final pair in items) {
        final name = pair.first as String, recipient = pair.last as String;
        if (pair.length != 2 || !_canonical(name) || core.walletAddress(recipient) == null) return null;
        rows.add((name: name, recipient: core.walletAddress(recipient)!));
      }
      final plan = core.collectibleRegistration([for (final row in rows) row.name]);
      if (plan == null || plan.duplicates != 0 || plan.rejected.isNotEmpty) return null;
      return (
        hash: hash,
        order: (
          // Restore the same checksummed identities as Rust's approved order.
          helper: core.walletAddress(UsernameChain.batchPin.helper)!,
          payer: core.walletAddress(_buyer)!,
          collection: core.walletAddress(UsernameChain.collection)!,
          rows: rows,
          value: plan.total.units,
          deadline: 0,
          data: '',
        ),
      );
    } on Object {
      return null;
    }
  }

  void finishBatch(String hash, BatchConfirmation confirmation) {
    final entry = readBatch();
    if (entry == null || entry.hash != hash) throw const FormatException('Unknown registration');
    if (!confirmation.reverted) {
      final rows = entry.order.rows;
      final outcomes = confirmation.settlement!.outcomes;
      if (outcomes.length != rows.length) throw const FormatException('Incomplete registration');
      for (var i = 0; i < rows.length; i++) {
        final name = rows[i].name;
        if (outcomes[i] == 'minted' && rows[i].recipient.toLowerCase() == _buyer) {
          remember(name);
        } else if (outcomes[i] == 'gifted') {
          queue.remove(name);
        }
      }
      save();
    }
    _app.set(_batchKey, '');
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
