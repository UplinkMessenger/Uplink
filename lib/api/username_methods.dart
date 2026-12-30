import 'package:flutter/widgets.dart';
import 'package:uplink_plugin_sdk/username_marketplace.dart';

import '../account/account.dart';
import '../app_state.dart';
import '../app_lock/app_lock.dart';
import '../me/me.dart';
import '../net/net.dart';
import '../plugins/username_registrations.dart';
import '../plugins/username_stardust.dart';
import '../stardust/stardust_chain.dart';
import '../ui/common/common.dart' show push;
import '../ui/wallet/wallet_entry.dart';
import '../ui/wallet/wallet_username_market.dart';
import '../wallet/username_purchase.dart';
import 'api.dart';
import 'server.dart';

/// Local API only. The core denies delegated, LAN and relay requests. No
/// bearer, wallet address, account id or transaction flows back to the SDK.
List<ApiMethod> usernameMethods(AppState app, BuildContext Function() context) {
  bool Function()? bind() {
    final token = app.choice('api_token', '');
    if (!ApiServer.on(app) || token.isEmpty) return null;
    final account = Account.instance.address;
    final signer = Net.instance.hub?.signer;
    return () =>
        !AppLock.instance.locked &&
        ApiServer.on(app) &&
        app.choice('api_token', '') == token &&
        account == Account.instance.address &&
        identical(signer, Net.instance.hub?.signer);
  }

  BuildContext currentPage() {
    final lock = AppLock.instance;
    final account = Account.instance;
    final state = WidgetsBinding.instance.lifecycleState;
    if (account.address == null ||
        Net.instance.hub?.signer == null ||
        lock.locked ||
        (state != AppLifecycleState.resumed && !(lock.desktop && state == AppLifecycleState.inactive))) {
      throw const ApiError('failed', 'Unlock Uplink and sign in before requesting a review.');
    }
    final target = context();
    if (ModalRoute.of(target)?.isCurrent != true) throw const ApiError('failed', 'Finish the open dialog first.');
    return target;
  }

  final market = UsernameStardustHost(
    allowed: (_) => bind()?.call() == true,
    present: (name, {required selling}) {
      final page = currentPage();
      final purchase = UsernamePurchase.current(() => bind()?.call() == true);
      if (purchase == null || purchase.external || !purchase.allowed() || StardustChain.current(Me.instance.chain)?.wallet?.toLowerCase() != purchase.buyer) {
        throw const ApiError('failed', 'The native marketplace is unavailable.');
      }
      return showStardustMarket(page, name: name, selling: selling);
    },
  );

  final service = UsernameRegistrationHost(
    bind: bind,
    present: (review) {
      final lock = AppLock.instance;
      final account = Account.instance;
      final target = currentPage();
      final route = push<void>(target, (_) => WalletEntry(registration: review));
      // Observe revocation even when a setting is turned off and back on
      // between two await points in the wallet.
      void revalidate() => review.revalidate();
      for (final source in [app, account, lock]) {
        source.addListener(revalidate);
      }
      return route.whenComplete(() {
        for (final source in [app, account, lock]) {
          source.removeListener(revalidate);
        }
      });
    },
  );

  Never denied() => throw const ApiError('failed', 'Registration unavailable. Check the local API, signed-in account and any open reviews.');
  Future<T> withNames<T>(Map<String, Object?> p, Future<T?> Function(List<String>) run) async {
    final names = p['names'];
    if (p.length != 1 || names is! List || names.length > 32 || names.any((name) => name is! String)) {
      throw const ApiError('bad_params', 'Provide only a list of up to 32 username strings.');
    }
    try {
      return await run(names.cast<String>()) ?? denied();
    } on ArgumentError catch (error) {
      throw ApiError('bad_params', error.message.toString());
    }
  }

  Map<String, Object> snapshot(UsernameRegistrationProgress result) => {
    'ticket': result.ticket,
    'closed': result.closed,
    'states': result.states.map((key, state) => MapEntry(key, state.name)),
  };

  return [
    apiMethod(
      'usernames.stardust',
      run: (p) async {
        if (p.isNotEmpty) throw const ApiError('bad_params', 'Provide no parameters for discovery.');
        final policy = await market.capabilities();
        if (policy == null) throw const ApiError('failed', 'Stardust discovery is unavailable.');
        return {
          'deploymentConfigured': policy.deploymentConfigured,
          'requiresLiveCheck': policy.requiresLiveCheck,
          'chainId': policy.chainId,
          'currency': policy.currency,
          'decimals': policy.decimals,
          'registrationUnits': policy.registrationUnits.toString(),
          'minimumSaleUnits': policy.minimumSaleUnits.toString(),
          'saleFeeBps': policy.saleFeeBps,
          'sponsoredGas': policy.sponsoredGas,
        };
      },
    ),
    apiMethod(
      'usernames.market',
      run: (p) async {
        final name = p['name'];
        final selling = p['selling'];
        if (p.length != 2 || name is! String || selling is! bool) {
          throw const ApiError('bad_params', 'Provide only one username and a selling flag.');
        }
        try {
          if (!await market.open(name, selling: selling)) throw const ApiError('failed', 'The native marketplace is unavailable.');
          return {'opened': true};
        } on ArgumentError catch (error) {
          throw ApiError('bad_params', error.message.toString());
        }
      },
    ),
    apiMethod(
      'usernames.prepare',
      run: (p) async {
        final plan = await withNames(p, service.prepare);
        return {'names': plan.names, 'duplicates': plan.duplicates, 'totalWei': plan.totalWei.toString()};
      },
    ),
    apiMethod('usernames.register', run: (p) async => snapshot(await withNames(p, service.register))),
    apiMethod(
      'usernames.progress',
      run: (p) async {
        final result = await service.progress(p['ticket'] as String);
        if (result == null) throw const ApiError('not_found', 'This registration request is unavailable.');
        return snapshot(result);
      },
    ),
  ];
}
