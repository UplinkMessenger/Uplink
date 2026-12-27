import 'dart:convert';
import 'package:uplink_core/uplink_core.dart' as core;

/// Pairing Google Messages by the person's Google account. The helper (native/bridges/gmessages, `pair_google`)
/// needs the cookies of a browser signed in to that account at
/// messages.google.com/web/config; the person signs in there in a private window (so the browser does not go on
/// changing them) and copies that request from the browser's developer tools ("Copy as cURL").

/// Where to sign in: Google's account chooser, coming back to messages.google.com's config, which signs the browser
/// in to the account without pairing it.
const googleSignInUrl = 'https://accounts.google.com/AccountChooser?continue=https://messages.google.com/web/config';

/// The cookies the helper needs; `__Secure-1PSIDTS` is taken too where it is there.
const googleCookieNames = ['SID', 'HSID', 'SSID', 'OSID', 'APISID', 'SAPISID', '__Secure-1PSIDTS'];
const googleCookiesNeeded = ['SID', 'HSID', 'SSID', 'OSID', 'APISID', 'SAPISID'];

/// What was pasted, read as Google's cookies: a "Copy as cURL" (bash or Windows cmd), a `Cookie:` header, a JSON
/// object of names and values, or `name=value; …`. Only the ones the helper needs are kept.
Map<String, String> googleCookiesIn(String pasted) =>
    (jsonDecode(core.gmCookies(pasted)) as Map).cast<String,String>();

/// The ones still missing from [cookies], for saying what to copy again.
List<String> googleCookiesMissing(Map<String, String> cookies) => core.gmMissing(jsonEncode(cookies));
