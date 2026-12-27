/// Someone's add-me link, `https://uplinkmessenger.com/add/USERNAME#KEY@RELAY`, shown with its QR code in Profile and
/// shared from there. Opened, the app asks whether to send that person a friend request (lib/main.dart); the site's page
/// does the same for someone without the app. What such a link says, and which are believed, is the core's
/// (native/core/src/signed/add_link.rs).
library;

import 'package:uplink_core/uplink_core.dart' as core;

/// [username]'s add-me link, with [id] (their whole account name) where given, and the [relay] the username is on where
/// that is not Uplink's own.
String addMeLink(String username, {String? id, String? relay}) => core.addLink(username: username, id: id, relay: relay);

/// The same, with the code of whoever invites.
String referralLink(String username, String code, {String? id, String? relay}) =>
    core.addLink(username: username, id: id, relay: relay, referral: code);

core.AddLink? _read(String? text) => text == null ? null : core.addLinkRead(text);

/// The username an add-me link names; null for anything else.
String? addLinkUsername(String? text) => _read(text)?.username;

/// The account name an add-me link carries, or the start of it; null where it carries none.
String? addLinkKey(String? text) => _read(text)?.key;

/// The relay an add-me link says its username is on; null for Uplink's.
String? addLinkRelay(String? text) => _read(text)?.relay;

/// The code of whoever invited.
String? addLinkReferral(String? link) => _read(link)?.referral;
