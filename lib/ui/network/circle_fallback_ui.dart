/// What the app says of falling back to a circle's relays (lib/net/circle_fallback.dart; docs/network/circle-relays.md,
/// section 6): asking first before a circle's only relay up is reached straight from this device, the words on the
/// title bar's pill, and what doesn't work meanwhile.
library;

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' show OnCircle;

import '../../art/app_icon.dart';
import '../../l10n/words.dart';
import '../common/common.dart';

/// "On Book club's relays": the pill's words, and Settings › Routes › Relay server's, while on a circle's relays.
String onCircleRelaysWords(OnCircle on) => 'On {circle}\'s relays'.tf({'circle': on.name});

/// What doesn't work while on a circle's relays, in the language drawn now.
String circleRelaysLimits() =>
    "Circle chats can continue here. Only history and files already copied to this relay may be available. Offline direct messages, signing up, usernames, notifications and calls that need a relay may have to wait for Uplink to reconnect.".t;

/// Asked before reaching a circle's only relay up straight from this device, so its keeper sees this device's address:
/// yes only where the person says so.
Future<bool> askCircleRelayDirect(BuildContext context, String hostName) async {
  var yes = false;
  await showChoices(
    context,
    title: '{host}\'s relay will see your IP address. Go on?'.tf({'host': hostName}),
    choices: [Choice('Go on', Lucide.check, () => yes = true, hint: 'Direct connects to this host while Uplink is offline.')],
  );
  return yes;
}
