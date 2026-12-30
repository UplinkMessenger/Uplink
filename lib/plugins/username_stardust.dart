import 'dart:async';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/username_marketplace.dart';

import '../stardust/stardust_here.dart';
import '../store_build.dart';
import '../wallet/username_chain.dart';

enum UsernameStardustScope { discover, open }

/// Bind each grant to one account and reviewed integration. Only the host
/// supplies the deployment pin and presents the native marketplace page.
final class UsernameStardustHost implements UsernameStardustMarket {
  UsernameStardustHost({required this.allowed, required this.present, this.pin = UsernameChain.sponsoredPin});

  final bool Function(UsernameStardustScope) allowed;
  final Future<void> Function(String name, {required bool selling}) present;
  final SponsoredPin pin;
  static bool _showing = false;

  bool _permitted(UsernameStardustScope scope) => !StoreBuild.on && StardustHere.spends && allowed(scope);

  @override
  Future<UsernameStardustCapabilities?> capabilities() async {
    if (!_permitted(UsernameStardustScope.discover)) return null;
    return UsernameStardustCapabilities(
      deploymentConfigured: UsernameChain.validSponsor(pin),
      chainId: UsernameChain.network.chain,
      registrationUnits: UsernameChain.stardustUnits,
      minimumSaleUnits: UsernameChain.stardustUnits,
      saleFeeBps: 300,
    );
  }

  @override
  Future<bool> open(String name, {required bool selling}) async {
    if (_showing || !_permitted(UsernameStardustScope.open)) return false;
    final parsed = name.length > 128 ? null : core.collectibleName(name);
    if (parsed == null || parsed.protected) throw ArgumentError('Expected one unprotected premium username.');
    if (!UsernameChain.validSponsor(pin)) return false;
    _showing = true;
    void close() => _showing = false;
    try {
      // No callback into the caller on dismissal, approval or settlement.
      unawaited(present(parsed.name, selling: selling).then<void>((_) => close(), onError: (Object _) => close()));
      return true;
    } catch (_) {
      close();
      return false;
    }
  }
}
