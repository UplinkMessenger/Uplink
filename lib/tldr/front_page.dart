/// What the front page of TL;DR leads with (lib/ui/tldr/tldr_front_page.dart): the day's conversations put in order by
/// how much there is to each, and a headline for each out of what is already on this device: the sentence the device's
/// own model made of it, or else what someone said.
library;

import 'dart:math' as math;

import '../inbox/inbox.dart' show InboxChat;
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
List<FrontStory> frontPage(List<TldrCard> cards, String? Function(TldrCard) summaryOf, DateTime now, {String? lead, int most = 7}) {
  final told = <(double, FrontStory)>[];
  for (final c in cards) {
    final story = _storyOf(c, summaryOf(c));
    if (story == null) continue;
    final hours = now.difference(c.last).inMinutes / 60;
    told.add((
      2 * math.log(1 + math.min(c.count, 24)) + math.min(c.writers.length, 4) + (c.missed ? 2 : 0) + (c.mentioned && c.missed ? 3 : 0) + (story.picture != null ? 5 : 0) + (story.by == null ? 1.5 : 0) - math.max(0, hours) / 8,
      story,
    ));
  }
  told.sort((a, b) => a.$1 == b.$1 ? b.$2.card.last.compareTo(a.$2.card.last) : b.$1.compareTo(a.$1));
  final out = [for (final (_, s) in told.take(most)) s];
  final led = out.indexWhere((s) => s.card.key == lead);
  if (led > 0 && led < 3) out.insert(0, out.removeAt(led));
  return out;
}

/// Whether the people of [c] are ones the person knows: a circle's, a friend's, a contact's. A stranger's picture or
/// words are not put up large.
bool _known(TldrCard c) => switch (c.opens) {
  final Conversation t => t.people.any((p) => p.name != null && p.business == null),
  final InboxChat t => !t.stranger,
  _ => true,
};

FrontStory? _storyOf(TldrCard c, String? summary) {
  if (!_known(c)) return null;
  TldrAsset? picture;
  TldrLine? caption;
  for (final e in c.events.reversed) {
    picture = e.assets.where((a) => a.kind == 'photo' && a.shows).firstOrNull;
    if (picture == null) continue;
    caption = e.line;
    break;
  }
  final sentences = summary == null ? const <String>[] : sentencesOf(summary);
  if (sentences.isNotEmpty) {
    return FrontStory(card: c, headline: sentences.first, line: sentences.skip(1).join(' '), picture: picture);
  }
  // Without the model: the most that anyone else said in one message, the words with the picture first, and what came after it.
  final said = [for (final l in c.lines) if (!l.mine && quotable(l.text)) l];
  if (said.isEmpty) return null;
  var best = said.last, most = -1.0;
  for (final (i, l) in said.indexed) {
    final words = _plain(l.text).length;
    final fit = words < 18 ? words / 18 : words > 110 ? 110 / words : 1.0;
    final worth = 2 * fit + (i + 1) / said.length + (l == caption ? 1 : 0);
    if (worth >= most) (best, most) = (l, worth);
  }
  final after = c.lines.where((l) => l.at.isAfter(best.at) && quotable(l.text, least: 14)).firstOrNull;
  return FrontStory(card: c, headline: _plain(best.text), by: best, line: after == null || after.who.isEmpty ? '' : '${after.who}: ${_plain(after.text)}', picture: picture);
}

final _link = RegExp(r'\b\w+://\S+|\bwww\.\S+');

/// A code to sign in with: never in large type, for whoever is looking over a shoulder.
final _code = RegExp(r'(?<!\d)\d{3}[ -]?\d{1,5}(?!\d)');

String _plain(String words) => words.replaceAll(_link, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Whether [words] can stand as a headline or under one: at least [least] letters, more than a link or a face, and no
/// code.
bool quotable(String words, {int least = 6}) {
  final plain = _plain(words);
  if (plain.startsWith('🔐') || plain.startsWith('🔒') || _code.hasMatch(plain) && plain.length < 160) return false;
  return RegExp(r'\p{L}', unicode: true).allMatches(plain).length >= least;
}

/// [words] a sentence at a time. A stop inside a number, an address or an initial ends none.
List<String> sentencesOf(String words) {
  final text = words.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.isEmpty) return const [];
  final out = <String>[];
  var from = 0;
  for (final m in RegExp(r'[.!?…][”"’)]?(?=\s+[\p{Lu}\p{Lo}“"\p{N}])|[。！？](?=.)', unicode: true).allMatches(text)) {
    // "Dr. Osei", "J. Park", "vs. Leeds": too short a word before the stop to be the end of anything.
    final before = text.substring(from, m.start);
    if (text[m.start] == '.' && before.split(' ').last.length <= 2) continue;
    out.add(text.substring(from, m.end).trim());
    from = m.end;
  }
  out.add(text.substring(from).trim());
  return [for (final s in out) if (s.isNotEmpty) s];
}
