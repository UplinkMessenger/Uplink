/// The relay's own address for plain HTTP beside its hub: what the app asks of the relay itself (a link preview's page,
/// services/relay/lib/peek.dart) and what it has the relay pass on to others so they see the relay's address and not this
/// device's (usage events to PostHog, services/relay/lib/usage_pass.dart; a wallet's questions to a chain,
/// services/relay/lib/chain_pass.dart).
library;

import 'package:uplink_core/uplink_core.dart' show relayHttpTarget;

/// The header a relay's passed-on answer carries, naming what passed it on (services/relay/lib/pass_on.dart, passHeader): a
/// relay from before answers a plain request it has no route for with 200 and its own name, which this tells apart.
const relayPassHeader = 'x-relay-pass';

/// [route] (`/peek`, `/usage`, `/chain`) on the relay whose hub is at [hubUrl] (`wss://satellite.im/hub` gives
/// `https://satellite.im<route>`), with [query]. Null where the hub isn't reached the way a page is (a relay hosted in an
/// app, or an address that isn't ws or wss).
Uri? relayHttpAt(String hubUrl, String route, {Map<String, String>? query}) {
  final hub = Uri.tryParse(hubUrl.trim());
  if (hub == null) return null;
  final target = relayHttpTarget(scheme: hub.scheme, host: hub.host, path: hub.path, route: route);
  if (target == null) return null;
  return Uri(scheme: target.scheme, host: hub.host, port: hub.hasPort ? hub.port : null, path: target.path, queryParameters: query);
}
