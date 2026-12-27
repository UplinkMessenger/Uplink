/// What the front page of TL;DR leads with (lib/ui/tldr/tldr_front_page.dart): the day's conversations put in order by
/// how much there is to each, and a headline for each out of what is already on this device: the sentence the device's
/// own model made of it, or else what someone said.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import '../sms.dart' show Conversation;
import 'tldr.dart';

/// One of them: [headline] in large type, [line] under it where there is more to say.
class FrontStory {
  const FrontStory({required this.card, required this.headline, this.line = '', this.by, this.picture});
  final TldrCard card;
  final String headline, line;

  /// Whose words the headline is, where it is a message; null where it is the summary's.
  final TldrLine? by;

  /// The newest photo in it, from people the person knows.
  final TldrAsset? picture;
}

/// The stories of [cards], the first of them the lead. [lead] is the key of the one that led before: it stays while it
/// is still among the first few, so the page does not change under whoever is reading it.
List<FrontStory> frontPage(List<TldrCard> cards, String? Function(TldrCard) summaryOf, DateTime now, {String? lead, int? most}) {
  final stories = core.recapFront(
    rows: [
      for (final c in cards) (
        card: c.inCore(summary: summaryOf(c)),
        contacts: switch (c.opens) {
          final Conversation t => [for (final p in t.people) (named: p.name != null, business: p.business != null)],
          _ => null,
        },
      ),
    ],
    now: now.millisecondsSinceEpoch,
    lead: lead,
    most: most == null ? null : RangeError.checkNotNegative(most, 'most'),
  );
  return [
    for (final story in stories)
      FrontStory(
        card: cards[story.row],
        headline: story.headline,
        line: story.line,
        by: story.by == null ? null : cards[story.row].lines[story.by!],
        picture: switch (story.picture) {
          final photo? => cards[story.row].events[photo.event].assets[photo.file],
          null => null,
        },
      ),
  ];
}

/// Whether [words] may appear in large type, with at least [least] letters.
bool quotable(String words, {int least = 6}) => core.recapQuotable(words, least);

/// [words] a sentence at a time. A stop inside a number, an address or an initial ends none.
List<String> sentencesOf(String words) => core.recapSentences(words);
