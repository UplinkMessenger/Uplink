/// A bot's post in Slack or Discord, as the thing it is about: what an app's own words, fields and links say of a page,
/// an issue or a build, laid out as if the app had been asked.
///
/// It is what a chat shows until an account that can open the thing has answered, and all it shows where none is
/// connected. Nothing is made up: what a post doesn't say is left out.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import '../inbox/inbox_models.dart';
import '../l10n/words.dart';
import 'work_item.dart';
import 'work_link.dart';

core.LinkedCard _card(InboxCard c) => (
  color: c.color,
  pretext: c.pretext,
  author: c.author,
  title: c.title,
  link: c.link,
  source: c.source,
  images: [for (final i in c.images) (url: i.url, text: i.alt)],
  text: c.text,
  fields: [for (final f in c.fields) (title: f.title, value: f.value, short: f.short)],
  footer: c.footer,
  at: c.date?.millisecondsSinceEpoch,
  buttons: c.buttons,
);

WorkTone workToneOf(String stage) => WorkTone.values.byName(core.workTone(stage));

WorkLink? workLinkOf(InboxCard c) {
  final link = core.workSubject(_card(c));
  return link == null ? null : WorkLink.fromCore(link);
}

WorkItem? workFromCard(InboxCard c, {String said = '', DateTime? at}) =>
    _item(c, core.workPost(card: _card(c), said: said, at: at?.millisecondsSinceEpoch, context: null));

WorkItem? workPostOf(InboxMessage m) {
  final c = m.cards.firstOrNull;
  if (c == null) return null;
  return _item(c, core.workPost(
    card: _card(c),
    said: m.shownText,
    at: m.date.millisecondsSinceEpoch,
    context: (
      mine: m.mine, event: m.event, cards: m.cards.length, media: m.media.isNotEmpty, reactions: m.reactions.isNotEmpty,
      replies: m.replyCount, thread: m.thread != null, reply: m.replyTo != null, mentioned: m.mentioned,
      pinned: m.pinned, edited: m.edited, versions: m.versions.isNotEmpty,
    ),
  ));
}

WorkItem? _item(InboxCard c, core.WorkPost? post) {
  if (post == null) return null;
  final counted = switch (post.edits) { 0 => '', 1 => '1 edit'.t, final n => '{n} edits'.tf({'n': n}) };
  WorkState? state(String? value, String? tone, {bool translated = false}) {
    if (tone == null || value == null) return null;
    final color = WorkTone.values.byName(tone);
    return translated ? WorkState(value, color) : WorkState.theirs(value, color);
  }
  return WorkItem(
    link: WorkLink.fromCore(post.link),
    title: post.title,
    where: post.place,
    note: [if (post.place.isNotEmpty) post.place, if (counted.isNotEmpty) counted].join(', '),
    words: post.words,
    state: state(post.state, post.tone, translated: post.translated),
    fields: [for (final f in post.fields) WorkField.theirs(f.name, f.value, state: state(f.value, f.tone))],
    facts: [if (counted.isNotEmpty) counted],
    pictures: [if (post.picture case final url?) WorkPicture(url, name: c.images.first.alt)],
    owner: post.owner == null ? null : WorkPerson(post.owner!),
    ownable: post.ownable,
    at: post.at == null ? null : DateTime.fromMillisecondsSinceEpoch(post.at!),
    copied: true,
    needs: post.needs,
  );
}
