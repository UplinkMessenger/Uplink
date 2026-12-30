/// Uplink's read-only public marketplace connection for reviewed Flutter code.
/// A page never asks for a wallet, an account identifier or a signature.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/username_marketplace.dart';

import '../account/account.dart';
import '../me/me.dart';
import '../net/net.dart';
import '../wallet/username_chain.dart';
import 'username_feed.dart';

/// Build one service for each reviewed client. Return null from [generation]
/// to revoke a scope. Rotate the generation on account and grant changes.
UsernameTokenFeed usernameMarketFeed({
  required Object? Function(UsernameFeedScope scope) generation,
  Iterable<String> Function(UsernameFeedScope scope)? sharedNames,
}) {
  final me = Me.instance;
  return usernameDirectoryFeed(
    generation: generation,
    sharedNames: sharedNames,
    directory: me.moneyDirectory,
    relay: _officialDirectory,
    chain: UsernameChain(),
  );
}

final _official = {for (final relay in core.relaysOfficial()) relay.hub};

String? _officialDirectory() {
  final me = Me.instance;
  if (!me.reachable || me.asking != null) return null;
  final hub = me.shopHub;
  return _official.contains(hub) ? hub : null;
}

typedef _Entry = Map<String, dynamic>;
typedef _VerifiedPage = ({BigInt finalizedBlock, String? next, List<_Entry> items});

/// Keep transport injection out of the SDK. Tests supply a directory and two
/// independently simulated RPC nodes instead of contacting public services.
@visibleForTesting
UsernameTokenFeed usernameDirectoryFeed({
  required Object? Function(UsernameFeedScope scope) generation,
  required Future<String> Function(String frame, String reply) directory,
  required String? Function() relay,
  required UsernameChain chain,
  Iterable<String> Function(UsernameFeedScope scope)? sharedNames,
}) {
  Object? session(UsernameFeedScope scope) {
    final grant = generation(scope);
    if (grant == null) return null;
    final hub = relay();
    return _official.contains(hub) ? (grant, hub) : null;
  }

  // The account transport correlates by reply name. Serialize just that
  // exchange so the two feeds can start concurrently without losing a page.
  var waiting = Future<void>.value();
  Future<_VerifiedPage?> read(UsernameFeedScope scope, String? cursor, int limit) async {
    final grant = session(scope);
    if (grant == null) return null;
    final kind = scope == UsernameFeedScope.listings ? 'listings' : 'events';
    try {
      final previous = waiting;
      final released = Completer<void>();
      waiting = released.future;
      final String reply;
      try {
        await previous;
        if (grant != session(scope)) return null;
        final frame = jsonEncode({'dir': 'premiumMarket', 'kind': kind, 'cursor': ?cursor, 'limit': limit});
        reply = await directory(frame, 'premiumMarket');
      } finally {
        released.complete();
      }
      if (grant != session(scope) || reply.length > 65536) return null;
      final body = jsonDecode(reply) as _Entry;
      if (body['dir'] != 'premiumMarket' ||
          body['ok'] != true ||
          body['kind'] != kind ||
          body['chain'] is! int ||
          body['chain'] != UsernameChain.network.chain ||
          body['collection'] != UsernameChain.collection) {
        return null;
      }
      final height = _positive(body['finalizedBlock'], bits: 53);
      final hash = body['blockHash'] as String;
      final items = (body['items'] as List).cast<_Entry>();
      final next = body['nextCursor'] as String?;
      if (items.length > limit || next != null && (next.length > 256 || next == cursor || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(next))) return null;
      // Confirm the checkpoint without sending the names, cursor or any
      // wallet information to either RPC provider. The official relay indexes
      // the events. A purchase always rechecks the listing on chain.
      await chain.verifyMarketHead(height.toInt(), hash);
      if (grant != session(scope)) return null;
      final rows = _resolve(items, scope, sharedNames);
      return (finalizedBlock: height, items: rows, next: next);
    } catch (_) {
      // Preserve the SDK's unavailable result for denied, stale and failed
      // reads. Provider and directory error bodies never cross the boundary.
      return null;
    }
  }

  return UsernameMarketFeedHost(
    generation: session,
    listings: (cursor, limit) async {
      final page = await read(UsernameFeedScope.listings, cursor, limit);
      if (page == null) return null;
      try {
        return UsernamePage([
          for (final row in page.items)
            if (row['name'] != null) _listing(row),
        ], nextCursor: page.next);
      } catch (_) {
        return null;
      }
    },
    events: (cursor, limit) async {
      final page = await read(UsernameFeedScope.events, cursor, limit);
      if (page == null) return null;
      try {
        return (
          finalizedBlock: page.finalizedBlock,
          page: UsernamePage([
            for (final row in page.items)
              if (row['name'] != null) _namedEvent(row),
          ], nextCursor: page.next),
        );
      } catch (_) {
        return null;
      }
    },
    tokenEvents: (cursor, limit) async {
      final page = await read(UsernameFeedScope.tokenEvents, cursor, limit);
      if (page == null) return null;
      try {
        return (finalizedBlock: page.finalizedBlock, page: UsernamePage([for (final row in page.items) _tokenEvent(row)], nextCursor: page.next));
      } catch (_) {
        return null;
      }
    },
  );
}

// A token's key is public. Never resolve it from the account's private
// address book. This callback is only for names explicitly shared with the
// reviewed client. Key-only activity never invokes it.
List<_Entry> _resolve(List<_Entry> items, UsernameFeedScope scope, Iterable<String> Function(UsernameFeedScope)? sharedNames) {
  final local = <String, String>{};
  if (scope != UsernameFeedScope.tokenEvents && sharedNames != null && items.any((row) => row['name'] == null)) {
    for (final name in sharedNames(scope).take(256)) {
      final label = core.collectibleName(name);
      if (label != null && label.name == name) local[label.key] = name;
    }
  }
  for (final row in items) {
    final key = row['key'] as String;
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) throw const FormatException();
    final name = row['name'] as String?;
    if (name == null) {
      if (local.containsKey(key)) row['name'] = local[key];
    } else {
      final label = core.collectibleName(name);
      if (label == null || label.name != name || label.key != key) throw const FormatException();
    }
  }
  return items;
}

BigInt _positive(Object? input, {int bits = 256}) {
  if (input is! String || input.length > 78 || !RegExp(r'^[1-9][0-9]*$').hasMatch(input)) throw const FormatException();
  final value = BigInt.parse(input);
  if (value.bitLength > bits) throw const FormatException();
  return value;
}

UsernamePrice _price(_Entry row) => UsernamePrice(switch (row['currency']) {
  'MON' => UsernameCurrency.mon,
  'USDC' => UsernameCurrency.usdc,
  _ => throw const FormatException(),
}, _positive(row['units']));

UsernameListing _listing(_Entry row) {
  final expiry = row['expires'] as int;
  if (expiry <= 0 || expiry > 8640000000000) throw const FormatException();
  return UsernameListing(
    name: row['name'] as String,
    revision: _positive(row['revision']),
    price: _price(row),
    expiresAt: DateTime.fromMillisecondsSinceEpoch(expiry * 1000, isUtc: true),
  );
}

UsernameMarketEvent _namedEvent(_Entry row) {
  final token = _tokenEvent(row);
  return UsernameMarketEvent(
    name: row['name'] as String,
    kind: token.kind,
    blockNumber: token.blockNumber,
    transactionHash: token.transactionHash,
    logIndex: token.logIndex,
    revision: token.revision,
    price: token.price,
  );
}

UsernameTokenEvent _tokenEvent(_Entry row) {
  final kind = UsernameMarketEventKind.values.byName(row['kind'] as String);
  final hasPrice = kind == UsernameMarketEventKind.listed || kind == UsernameMarketEventKind.sold;
  final hasRevision = kind != UsernameMarketEventKind.minted;
  if (hasPrice != row.containsKey('units') || hasPrice != row.containsKey('currency') || hasRevision != row.containsKey('revision')) {
    throw const FormatException();
  }
  final index = row['logIndex'] as int;
  if (index < 0 || index > 0xffffffff) throw const FormatException();
  return UsernameTokenEvent(
    key: row['key'] as String,
    kind: kind,
    blockNumber: _positive(row['blockNumber'], bits: 53),
    transactionHash: row['transactionHash'] as String,
    logIndex: index,
    revision: hasRevision ? _positive(row['revision']) : null,
    price: hasPrice ? _price(row) : null,
  );
}

/// Native host only. Confirm the exact spelling and explain that observers
/// can retain it even after the holder withdraws the public association.
/// The relay authenticates the signer and rechecks the live binding.
Future<bool> publishUsernameSpelling({
  required String name,
  required bool publish,
  required Object? Function() generation,
  required Future<bool> Function(String name, bool publish) confirm,
}) {
  final chain = UsernameChain();
  return publishDirectorySpelling(
    name: name,
    publish: publish,
    session: () {
      final signer = Net.instance.hub?.signer;
      final account = Account.instance.address;
      final relay = _officialDirectory();
      final grant = generation();
      if (signer == null || account == null || relay == null || grant == null) return null;
      return (identity: signer.id, generation: (grant, signer, account), relay: relay);
    },
    confirm: confirm,
    ownership: (label) async => (await chain.portfolio([label])).single,
    directory: Me.instance.moneyDirectory,
  );
}

@visibleForTesting
Future<bool> publishDirectorySpelling({
  required String name,
  required bool publish,
  required ({String identity, Object generation, String relay})? Function() session,
  required Future<bool> Function(String name, bool publish) confirm,
  required Future<core.CollectibleView> Function(String name) ownership,
  required Future<String> Function(String frame, String reply) directory,
}) async {
  final bound = session();
  if (bound == null || bound.identity.isEmpty || !_official.contains(bound.relay) || core.collectibleName(name)?.name != name) return false;
  try {
    if (!await confirm(name, publish) || session() != bound) return false;
    final view = await ownership(name);
    if (session() != bound || view.name != name || view.owner == null || view.identity != bound.identity) return false;
    const operation = 'premiumMarketPublish';
    final reply = await directory(jsonEncode({'dir': operation, 'name': name, 'publish': publish}), operation);
    if (session() != bound || reply.length > 2048) return false;
    final data = jsonDecode(reply) as _Entry;
    return data['dir'] == operation && data['ok'] == true;
  } catch (_) {
    return false;
  }
}
