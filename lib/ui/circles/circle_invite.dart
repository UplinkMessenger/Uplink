/// Inviting people into a circle: the link it is shared by, and the drawer that sends it (lib/ui/people/invite_people.dart).
library;

import 'package:flutter/widgets.dart';

import '../../circles/circles.dart';
import '../../circles/invite_word.dart';
import '../../friends/buddies.dart';
import '../people/invite_people.dart' show showCircleInvitePeople;

/// The link to share for [c]: its invite word's (satellite.im/c/…) where it has one, else its own long link.
String circleInviteLink(Circle c) => c.inviteWord == null ? c.link : inviteWordLink(c.inviteWord!);

/// Raises the invite drawer for [c] over everything: the one a space has (lib/ui/people/invite_people.dart), friends sent the
/// circle in the app, contacts texted its link with a copy waiting on the relay, the link and its QR code. Circles
/// and spaces invite the same way. [send], [compose] and [buddies] are for a test; the app's own otherwise.
Future<void> showCircleInvite(
  BuildContext context,
  Circle c, {
  Future<List<Buddy>> Function(Circle circle, List<Buddy> friends)? send,
  void Function(String words)? compose,
  Buddies? buddies,
}) =>
    showCircleInvitePeople(context, c, send: send, compose: compose, buddies: buddies);
