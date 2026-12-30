import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/invites/invite_relay.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/plugins/username_market_directory.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_routes/carrier.dart';

import 'live_kit.dart' show unlessLive;

/// Read-only production check using a fresh install and the official account hub.
/// No holds, wallet access, payments or publication. Never print spelling or identity data.
/// Run explicitly with UPLINK_LIVE=1 flutter test --no-pub test/live/username_market_live_test.dart.
void main() {
  test(
    'signed username feed and deployed batch checkout on Monad 143',
    () async {
      final url = core.relaysOfficial().first.hub;
      final hub = HubCarrier(url: url, signer: KeysSigner(NetKeys.generate()));
      addTearDown(hub.dispose);
      await hub.start();
      for (var i = 0; i < 400 && hub.state.value != CarrierState.up; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(hub.state.value, CarrierState.up, reason: hub.problem);

      final grant = Object();
      final chain = UsernameChain();
      final feed = usernameDirectoryFeed(
        generation: (_) => hub.state.value == CarrierState.up ? grant : null,
        relay: () => hub.url,
        chain: chain,
        directory: (frame, reply) async {
          final request = jsonDecode(frame) as Map<String, dynamic>;
          expect(request['dir'], 'premiumMarket');
          final page = await askHub(hub, request);
          expect(page['dir'], reply);
          for (final row in (page['items'] as List).cast<Map>()) {
            expect(
              row.keys.any(
                const {'owner', 'id', 'wallet', 'buyer', 'seller'}.contains,
              ),
              isFalse,
            );
          }
          return jsonEncode(page);
        },
      );
      final tokens = await feed.tokenEvents(limit: 50);
      expect(tokens, isNotNull);
      expect(
        tokens!.items.length,
        greaterThanOrEqualTo(3),
        reason: 'The pre-deployment baseline includes three mints.',
      );
      final listings = await feed.listings(limit: 50);
      final events = await feed.events(limit: 50);
      expect(listings, isNotNull);
      expect(events, isNotNull);
      debugPrint(
        'First pages returned ${tokens.items.length} token events, ${listings!.items.length} listings and ${events!.items.length} named events.',
      );

      const probe = 'uplinkprobe143';
      final preview = await askHub(hub, {
        'dir': 'premiumBatchLookup',
        'names': [probe],
      });
      expect(preview['ok'], true);
      expect(preview['limit'], inInclusiveRange(0, UsernameChain.batchLimit));
      expect((preview['rows'] as List).length, 1);
      final states = await chain.batchStates(UsernameChain.batchPin, [probe]);
      expect(states.length, 1);
      debugPrint(
        'Verified batch helper, collection, directory and price. Issuer limit ${preview['limit']}.',
      );
    },
    skip: unlessLive,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
