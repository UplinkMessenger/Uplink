import 'package:flutter/services.dart';

import 'network.dart';
import 'provider.dart';

/// Play services selects the OAuth client from the package and signing
/// certificate. The public ID here binds a saved Uplink grant to that client.
class GoogleAuthorization implements DeviceAuthorization {
  const GoogleAuthorization({required this.clientId, required this.scope});

  static const _channel = MethodChannel('ghost_messaging/google_authorization');
  @override
  final String clientId;
  final String scope;

  @override
  Future<LiveToken> authorize({required bool interactive, String? invalidToken}) async {
    try {
      final token = await _channel
          .invokeMethod<String>('authorize', {'scope': scope, 'interactive': interactive, 'invalidToken': ?invalidToken})
          .timeout(Duration(seconds: interactive ? 180 : 20));
      if (token != null && token.isNotEmpty) {
        // Play services caches access tokens. Renew silently before the hour
        // and evict a cached token immediately if the API returns a 401.
        return LiveToken(token, null, DateTime.now().add(const Duration(minutes: 50)).millisecondsSinceEpoch);
      }
    } catch (_) {
      // Never surface platform errors, account details or provider responses.
    }
    throw LiveFailure(interactive ? 'Sign in to continue.' : 'Sign in again to reconnect.');
  }
}
