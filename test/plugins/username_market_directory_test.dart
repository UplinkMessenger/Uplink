import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/username_feed.dart';
import 'package:ghost_messaging/plugins/username_market_directory.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/username_marketplace.dart';

final _official = core.relaysOfficial().first.hub;
final _head = '0x${'a' * 64}';
final _other = '0x${'b' * 64}';
final _alice = core.collectibleName('alice')!.key;
final _maya = core.collectibleName('maya')!.key;

typedef _Row = Map<String, Object?>;

class _Feed {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  String? relay = _official;
  final grants = {for (final scope in UsernameFeedScope.values) scope: Object()};
  final calls = <_Row>[];
  final rpc = <_Row>[];
  final localCalls = <UsernameFeedScope>[];
  final shared = <String>[];
  int age = 12;
  void Function()? onCheckpoint;
  int finalized = 103;
  String chainId = '0x8f';
  String secondHash = _head;
  final overrides = <String, Object?>{};
  Completer<void>? waiting;
  final started = Completer<void>();
  int inflight = 0;
  int peak = 0;
  late final offer = <String, Object?>{
    'key': _alice,
    'name': 'alice',
    'currency': 'MON',
    'units': '1000000000000000123',
    'revision': '9007199254740993',
    'expires': now + 300,
  };
  final minted = <String, Object?>{'key': _maya, 'kind': 'minted', 'transactionHash': _other, 'blockNumber': '97', 'logIndex': 2};
  late final sold = <String, Object?>{
    ...minted,
    'key': _alice,
    'name': 'alice',
    'kind': 'sold',
    'currency': 'USDC',
    'units': '100000000',
    'revision': '9007199254740993',
    'logIndex': 9,
  };

  late final client = usernameDirectoryFeed(
    generation: (scope) => grants[scope],
    relay: () => relay,
    sharedNames: (scope) {
      localCalls.add(scope);
      return shared;
    },
    chain: UsernameChain(
      now: () => now * 1000,
      direct: (node, text) async {
        final request = jsonDecode(text) as _Row;
        rpc.add(request);
        onCheckpoint?.call();
        final params = request['params'] as List;
        final answer = switch (request['method']) {
          'eth_chainId' => chainId,
          'eth_getBlockByNumber' => {
            'number': params.first == 'finalized' ? '0x${finalized.toRadixString(16)}' : params.first,
            'timestamp': '0x${(now - age).toRadixString(16)}',
            'hash': node.host == 'rpc3.monad.xyz' ? secondHash : _head,
          },
          _ => throw StateError('Unexpected call'),
        };
        return (status: 200, passed: null, body: utf8.encode(jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': answer})));
      },
      via: (_, _) => throw StateError('Unexpected route'),
    ),
    directory: (frame, reply) async {
      final request = jsonDecode(frame) as _Row;
      calls.add(request);
      if (reply != 'premiumMarket') throw StateError('Unexpected operation');
      inflight++;
      if (peak < inflight) peak = inflight;
      if (!started.isCompleted) started.complete();
      await waiting?.future;
      inflight--;
      return jsonEncode({
        'dir': reply,
        'kind': request['kind'],
        'ok': true,
        'chain': 143,
        'collection': UsernameChain.collection,
        'finalizedBlock': '100',
        'blockHash': _head,
        'items': request['kind'] == 'events' ? [minted, sold] : [offer],
        if (request['cursor'] == null) 'nextCursor': 'page_2',
        ...overrides,
      });
    },
  );
}

void main() {
  late _Feed data;
  late UsernameTokenFeed feed;
  setUp(() {
    data = _Feed();
    feed = data.client;
  });

  test('the live factory cannot reach either service without an explicit grant', () async {
    final live = usernameMarketFeed(generation: (_) => null);
    expect(await live.listings(), isNull);
    expect(await live.events(), isNull);
    expect(await live.tokenEvents(), isNull);
  });

  test('public listings keep exact terms and the page checkpoint is checked by both nodes', () async {
    final page = (await feed.listings(limit: 1))!;
    final listing = page.items.single;
    expect(listing.name, 'alice');
    expect(listing.revision.toString(), '9007199254740993');
    expect(listing.price.units.toString(), '1000000000000000123');
    expect(listing.price.currency, UsernameCurrency.mon);
    expect(listing.expiresAt.millisecondsSinceEpoch, (data.now + 300) * 1000);
    expect(data.calls.single, {'dir': 'premiumMarket', 'kind': 'listings', 'limit': 1});
    expect(data.rpc.where((r) => r['method'] == 'eth_chainId'), hasLength(2));
    expect(
      data.rpc.where((r) => r['method'] == 'eth_getBlockByNumber').map((r) => (r['params'] as List).first),
      unorderedEquals(['finalized', 'finalized', '0x64', '0x64']),
    );
    expect(jsonEncode(data.rpc), isNot(contains(_alice)));
    data.overrides['finalizedBlock'] = '101';
    expect((await feed.listings(cursor: page.nextCursor))!.nextCursor, isNull);
    expect(data.calls.last['cursor'], 'page_2');
  });

  test('unknown token rows keep the next cursor and never guess a spelling', () async {
    data.overrides['items'] = [data.minted];
    final first = (await feed.events())!;
    expect(first.items, isEmpty);
    expect(first.nextCursor, 'page_2');
    data.shared.addAll(['@maya', 'maya#1234', 'Maya']);
    expect((await feed.events())!.items, isEmpty);
    data.shared.add('maya');
    expect((await feed.events())!.items.single.name, 'maya');
    expect(jsonEncode(data.calls), isNot(contains('maya')));
    expect(jsonEncode(data.calls), isNot(contains(_maya)));
    expect(jsonEncode(data.rpc), isNot(contains('maya')));
    data.overrides['items'] = [
      {...data.offer, 'name': null, 'key': _maya},
    ];
    expect((await feed.listings())!.items.single.name, 'maya');
  });

  test('token activity does not read the local shortlist or require the named event grant', () async {
    data.grants.remove(UsernameFeedScope.events);
    expect(await feed.events(), isNull);
    final page = (await feed.tokenEvents())!;
    expect(page.items.map((event) => event.key), [_maya, _alice]);
    expect(page.items.first.kind, UsernameMarketEventKind.minted);
    expect(page.items.last.kind, UsernameMarketEventKind.sold);
    expect(page.items.last.price!.currency, UsernameCurrency.usdc);
    expect(data.localCalls, isEmpty);
    expect(data.calls.single, {'dir': 'premiumMarket', 'kind': 'events', 'limit': 20});
    data.grants.remove(UsernameFeedScope.tokenEvents);
    expect(await feed.tokenEvents(cursor: page.nextCursor), isNull);
  });

  test('official relay and live grant are required during reads and requests are serialized', () async {
    data.relay = 'wss://custom.invalid/';
    expect(await feed.listings(), isNull);
    expect(data.calls, isEmpty);
    data.relay = _official;
    data.waiting = Completer<void>();
    final first = feed.listings();
    final second = feed.events();
    await data.started.future;
    data.grants[UsernameFeedScope.listings] = Object();
    data.waiting!.complete();
    expect(await first, isNull);
    expect((await second)!.items.single.name, 'alice');
    expect(data.peak, 1);
    expect(data.calls.map((r) => r['kind']), ['listings', 'events']);
  });

  test('losing the grant during finality verification prevents even local resolution', () async {
    data.onCheckpoint = () => data.grants.remove(UsernameFeedScope.events);
    data.shared.add('maya');
    expect(await feed.events(), isNull);
    expect(data.localCalls, isEmpty);
    expect(data.rpc, isNotEmpty);
  });

  test('a relay rejection invalidates the cursor before retry', () async {
    final cursor = (await feed.events())!.nextCursor;
    data.overrides['ok'] = false;
    expect(await feed.events(cursor: cursor), isNull);
    data.overrides.clear();
    expect(await feed.events(cursor: cursor), isNull);
    expect(data.calls, hasLength(2));
    expect(await feed.events(), isNotNull);
  });

  test('invalid relay pin, frame, bounds and checkpoints never display a result', () async {
    for (final override in <_Row>[
      {'dir': 'premiumMarketPublish'},
      {'kind': 'events'},
      {'ok': false},
      {'chain': '143'},
      {'chain': 10143},
      {'collection': UsernameChain.directory},
      {'finalizedBlock': '0001'},
      {'finalizedBlock': '104'},
      {'blockHash': _other},
      {'blockHash': 'bad'},
      {'items': List.filled(21, data.offer)},
      {'nextCursor': 'padded='},
      {'extra': 'a' * 65537},
    ]) {
      data.overrides
        ..clear()
        ..addAll(override);
      expect(await feed.listings(), isNull, reason: override.keys.first);
    }
    data.overrides.clear();
    data.age = 300;
    expect(await feed.listings(), isNotNull);
    data.age = 301;
    expect(await feed.listings(), isNull);
    data.age = -4;
    expect(await feed.listings(), isNull);
    data.age = 1;
    data.secondHash = _other;
    expect(await feed.listings(), isNull);
    data.secondHash = _head;
    data.chainId = '0x1';
    expect(await feed.listings(), isNull);
  });

  test('verify advertised name keys, exact decimal units, expiry and event metadata', () async {
    for (final change in <_Row>[
      {'key': _maya},
      {'key': '0x$_alice'},
      {'name': 'alice#0100'},
      {'name': 'Alice'},
      {'revision': '001'},
      {'units': 100},
      {'units': '0x123'},
      {'units': '33'},
      {'units': (BigInt.one << 256).toString()},
      {'currency': 'ETH'},
      {'expires': data.now - 1},
      {'expires': '300'},
    ]) {
      data.overrides['items'] = [
        {...data.offer, ...change},
      ];
      expect(await feed.listings(), isNull, reason: change.toString());
    }
    for (final change in <_Row>[
      {'key': _maya},
      {'logIndex': -1},
      {'transactionHash': '0x${'0' * 64}'},
      {'revision': null},
      {'kind': 'minted'},
      {'kind': 'gifted'},
      {'units': null},
      {'blockNumber': '101'},
    ]) {
      data.overrides['items'] = [
        {...data.sold, ...change},
      ];
      expect(await feed.events(), isNull, reason: change.toString());
      expect(await feed.tokenEvents(), isNull, reason: change.toString());
    }
  });

  group('host-only public spelling', () {
    final identity = 'a' * 32;
    late Object? generation;
    late List<_Row> posts;
    late bool confirmed;
    late bool revoke;
    late String? bound;
    late String hub;
    late int prompts;
    setUp(() {
      generation = Object();
      posts = [];
      confirmed = true;
      revoke = false;
      bound = identity;
      hub = _official;
      prompts = 0;
    });
    Future<bool> setVisibility(bool publish, {String name = 'alice'}) => publishDirectorySpelling(
      name: name,
      publish: publish,
      session: () => generation == null ? null : (identity: identity, generation: generation!, relay: hub),
      confirm: (label, visible) async {
        prompts++;
        return label == name && visible == publish && confirmed;
      },
      ownership: (label) async {
        if (revoke) generation = Object();
        return (name: label, identity: bound, owner: '0x${'a' * 40}', epoch: '1', revision: '1', offer: null);
      },
      directory: (frame, reply) async {
        posts.add(jsonDecode(frame) as _Row);
        return jsonEncode({'dir': reply, 'ok': true});
      },
    );

    test('only explicit approval and verified binding can publish and withdraw', () async {
      expect(await setVisibility(true), isTrue);
      expect(await setVisibility(false), isTrue);
      expect(posts, [
        {'dir': 'premiumMarketPublish', 'name': 'alice', 'publish': true},
        {'dir': 'premiumMarketPublish', 'name': 'alice', 'publish': false},
      ]);
      expect(prompts, 2);
    });

    test('decline, invalid spelling, transfer and a changed account send nothing', () async {
      expect(await setVisibility(true, name: 'alice#0100'), isFalse);
      hub = 'wss://custom.invalid/';
      expect(await setVisibility(true), isFalse);
      expect(prompts, 0);
      hub = _official;
      confirmed = false;
      expect(await setVisibility(true), isFalse);
      confirmed = true;
      bound = null;
      expect(await setVisibility(true), isFalse);
      bound = 'b' * 32;
      expect(await setVisibility(false), isFalse);
      bound = identity;
      revoke = true;
      expect(await setVisibility(true), isFalse);
      expect(posts, isEmpty);
    });
  });
}
