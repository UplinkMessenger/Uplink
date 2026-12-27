import 'package:uplink_core/uplink_core.dart';

/// Which relay an invite link's circle or space is on (GMFB-25: "The app works fully against a self-hosted hub";
/// checked against the code on 2026-11-25: "add-me and invite links know only gogho.st"). A circle and a space are
/// rooms on one relay, and their links named none: opened by someone whose app used another relay, the app joined the
/// same rooms there, where nobody was, and said nothing.
///
/// A link made while the app uses a relay other than Uplink's own ends with that relay's host after an `@`:
///
///     https://satellite.im/join/#c.<seed>.<name>.<owner>@relay.example.com
///     https://satellite.im/join/#<seed>.<name>.<owner>.text@relay.example.com:8443
///
/// Still after `#`, so no server is told it, and still under satellite.im's address, whose page reads it (website/public/join). A
/// link made on Uplink's relay names none, as every link did before, so an older build reads those as it
/// always has; one that names a relay is no link at all to a build from before, which would only have joined an empty
/// room with it.
abstract final class LinkRelay {
  /// The relay the links this app makes name: its host (and port, where it has one of its own) while the app uses a
  /// relay other than Uplink's; null on ours, for a relay no link can name (lib/net/relay_choice.dart,
  /// relayForLinks), and where nothing set this (a test). Set as the routes start (lib/net/net.dart).
  static String? Function()? here;

  /// [link], naming the relay this app is on where that is not Uplink's own.
  static String mark(String link) => inviteMark(link, here?.call());

  /// Only a valid relay suffix after the fragment names another relay.
  static ({String link, String? relay}) split(String link) => inviteAddress(link);

  /// Where [link] names a relay other than the one this app uses, that relay's host; null where it names none (it is
  /// taken to be here, as every link from before is) or names this one. [mine]: this app's relay as a link names it,
  /// null on Uplink's own; [isHere]: whether a host is this app's relay under another of its names.
  static String? elsewhere(String link, {required String? mine, bool Function(String host)? isHere}) {
    final theirs = inviteOther(link, mine);
    if (theirs != null && (isHere?.call(theirs) ?? false)) return null;
    return theirs;
  }

  /// What is said in place of joining, where an invite's circle or space is on another relay ([theirs]) than this
  /// app's ([mine], as Settings › Routes names it).
  static String elsewhereWords(String theirs, {required String mine, bool space = false}) =>
      'This ${space ? 'space' : 'circle'} is on the relay $theirs, and you use $mine. A circle and its spaces are on the relay they were made on: to join, use that relay first (Settings › Routes › Relay server).';
}
