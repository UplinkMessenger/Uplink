/// Sends a report, feedback or a same-origin chain request from a browser. A page has no dart:io HttpClient.
/// The browser implementation lives in http_web.dart. Other platforms use their native clients.
///
/// Across addresses, as from app.satellite.im to satellite.im, the page's policy must name the address (tool/lib/web_site.mjs)
/// and the relay must let that page read the answer (services/relay/lib/relay.dart, GHOST_APP_ORIGIN): a browser enforces both.
library;

export 'http_none.dart' if (dart.library.js_interop) 'http_web.dart';
