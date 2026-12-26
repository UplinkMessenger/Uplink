/// A circle's invite word: satellite.im/c/bookclub in place of its long link, for every circle and for nothing. The
/// relay keeps the link sealed under the word, and never hears the word (native/core/src/circles/invites.rs). A word is
/// meant to be shared: anyone who knows it can join, as anyone with the link can.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import '../invites/invite_relay.dart';
import '../site.dart';
import 'circles.dart';

/// [raw] as a word ("Book Club!" is "book-club"), or null where it can't be one.
String? tidyInviteWord(String raw) => core.circleWordTidy(raw);

/// Why [raw] can't be had, or null where it can be asked for.
String? inviteWordProblem(String raw) => switch (core.circleWordProblem(raw)) {
  null => null,
  core.WordProblem.shape => 'A word is 3 to 32 letters, numbers or hyphens.',
  core.WordProblem.reserved => '"${tidyInviteWord(raw)}" is kept for Uplink itself. Try another.',
};

/// satellite.im/c/[word].
String inviteWordLink(String word) => '$siteUrl/c/$word';

/// The word in [text] where it holds a word's link.
String? inviteWordIn(String? text) => text == null ? null : core.circleWordIn(text);

/// How the relay is asked about words.
class InviteWords {
  InviteWords({InviteAsk? ask}) : ask = ask ?? askAnyHub;
  final InviteAsk ask;

  /// The circle's link that [word] stands for, or null where no circle has it.
  Future<String?> resolve(String word, {Circles? circles}) => (circles ?? Circles.instance).linkOfWord(word, words: this);
}
