import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/foundation.dart';

/// A link someone typed on their own profile (GMFB-34: "Linked accounts shown on the profile (self-declared links)"):
/// what they call it ("Website", "GitHub") and an https address. Nothing checks that the place is theirs, so a card
/// says "says" beside it, and it is opened only on a press, with the whole address shown first.
///
/// Sent to friends with the profile (`ol`, lib/friends/buddies.dart) as `[{"l": label, "u": address}]`, [most] at
/// most; a build from before passes it over. What comes is read by the same rules as what is typed ([problemOf]), so a
/// link that could not be typed here is never shown here.
@immutable
class OwnLink {
  const OwnLink(this.label, this.address);
  final String label;
  final String address;

  /// How many a profile has at most, and how long a label and an address may be.
  static const most = 5;
  static const labelMost = 24;
  static const addressMost = 200;

  /// The address without its "https://" and a lone "/" at its end: what a card shows in a row.
  String get short {
    final s = address.substring('https://'.length);
    return s.endsWith('/') && s.indexOf('/') == s.length - 1 ? s.substring(0, s.length - 1) : s;
  }

  /// Where the address goes: its host, as the press says it first ("github.com").
  String get host => Uri.parse(address).host;

  Map<String, String> toJson() => {'l': label, 'u': address};

  /// A label as typed, made one line with no spaces at its ends.
  static String tidyLabel(String label) => core.profileLinkLabel(label);
  static String tidyAddress(String address) => core.profileLinkAddress(address);
  static String? problemOf(String label, String address) => switch (core.profileLinkProblem(label, address)) {
    null => null,
    'NoName' => 'Give the link a name, like Website.',
    'LongName' => "A link's name is $labelMost characters at most.",
    'UnseenName' => "That name has a character that can't be shown.",
    'NoAddress' => "Type the link's address.",
    'LongAddress' => 'An address is $addressMost characters at most.',
    'Gaps' => 'An address has no spaces in it.',
    'NotSecure' => 'Only https:// addresses can be added.',
    'NoSite' => "An address needs a site's name, like example.com.",
    _ => "That isn't an address.",
  };

  static List<OwnLink>? listOf(Object? j) {
    if (j is! List) return null;
    try {
      return core.profileLinks(jsonEncode(j))?.map((it) => OwnLink(it.name, it.address)).toList();
    } on JsonUnsupportedObjectError {
      return null;
    }
  }

  @override
  bool operator ==(Object other) => other is OwnLink && other.label == label && other.address == address;

  @override
  int get hashCode => Object.hash(label, address);
}
