/// A bot's post in Slack or Discord, as the thing it is about: what an app's own words, fields and links say of a page,
/// an issue or a build, laid out as if the app had been asked.
///
/// It is what a chat shows until an account that can open the thing has answered, and all it shows where none is
/// connected. Nothing is made up: what a post doesn't say is left out.
library;

import '../inbox/inbox_models.dart';
import '../l10n/words.dart';
import 'readers/notion.dart';
import 'work_item.dart';
import 'work_link.dart';

final _url = RegExp(r'https?://[^\s<>()\[\]"]+', caseSensitive: false);

/// "The map page (https://…)": how a link in a card's words comes from the helper, its name before it.
final _named = RegExp(r'([^\n()]*?)\s*\((https?://[^\s<>()\[\]"]+)\)', caseSensitive: false);
final _shortcode = RegExp(r':[a-z0-9_+-]{2,40}:', caseSensitive: false);
final _edits = RegExp(r'(\d{1,4})\s+(?:more\s+)?edits?', caseSensitive: false);
final _files = RegExp(r'^(?:attachments?|files?|images?|screenshots?|media)$', caseSensitive: false);

/// Words with the links in them taken out, and the names of emoji Slack left as names.
String _clean(String s) => s.replaceAllMapped(_named, (m) => m[1]!).replaceAll(_url, '').replaceAll(_shortcode, '').replaceAll(RegExp(r'[*`]+'), '').replaceAll(RegExp(r'[ \t]+'), ' ').replaceAll(RegExp(r'^[\s·|]+|[\s·|]+$'), '').trim();

/// How it went, by the word a bot has for it. A colour alone says nothing sure.
WorkState? _wentBy(String words) {
  for (final (said, state) in _wents) {
    if (said.hasMatch(words)) return state;
  }
  return null;
}

final _wents = [
  (RegExp(r'\b(?:failed|failure|errored|crashed)\b', caseSensitive: false), const WorkState('Failed', WorkTone.bad)),
  (RegExp(r'\b(?:cancell?ed)\b', caseSensitive: false), const WorkState('Canceled', WorkTone.quiet)),
  (RegExp(r'\b(?:resolved)\b', caseSensitive: false), const WorkState('Resolved', WorkTone.good)),
  (RegExp(r'\b(?:merged)\b', caseSensitive: false), const WorkState('Merged', WorkTone.good)),
  (RegExp(r'\b(?:in progress|building|deploying)\b', caseSensitive: false), const WorkState('Building', WorkTone.going)),
  (RegExp(r'\b(?:queued)\b', caseSensitive: false), const WorkState('Queued', WorkTone.quiet)),
  (RegExp(r'\b(?:deployed|succeeded|successfully|finished|completed|ready)\b', caseSensitive: false), const WorkState('Ready', WorkTone.good)),
];

/// The tone of a team's own word for how far something is, where only the word is known.
WorkTone workToneOf(String stage) {
  final s = stage.toLowerCase();
  bool any(List<String> words) => words.any(s.contains);
  if (any(const ['fail', 'error', 'blocked', 'broken', 'down'])) return WorkTone.bad;
  if (any(const ['not started', 'to do', 'todo', 'backlog', 'cancel', 'archiv', 'draft', "won't"])) return WorkTone.quiet;
  if (any(const ['done', 'complete', 'resolved', 'shipped', 'closed', 'merged', 'ready', 'live', 'fixed'])) return WorkTone.good;
  if (any(const ['progress', 'review', 'doing', 'started', 'building', 'testing'])) return WorkTone.going;
  if (any(const ['new', 'triage', 'open', 'unresolved', 'wait'])) return WorkTone.attention;
  return WorkTone.quiet;
}

/// What a card is mostly about: a page before the board it is on, an issue or a pull request before its project.
bool _whole(WorkLink l) => l.kind == WorkKind.board || l.kind == WorkKind.project || l.kind == WorkKind.repository;

/// The one thing [c] is about; null where it is about none, or about several.
WorkLink? workLinkOf(InboxCard c) {
  final links = <WorkLink>[];
  void add(Iterable<WorkLink?> some) {
    for (final l in some) {
      if (l != null && !links.any((x) => x.key == l.key)) links.add(l);
    }
  }

  add([if (c.link != null) WorkLink.parse(c.link!), if (c.source != null) WorkLink.parse(c.source!)]);
  final title = links.where((l) => !_whole(l)).firstOrNull;
  // Its title says which it is; without, whatever its words, fields and buttons lead to must be one thing.
  if (title != null) return title;
  for (final words in [c.title, c.pretext, c.author, c.text, for (final f in c.fields) f.value]) {
    add(WorkLink.allIn(words));
  }
  add([for (final b in c.buttons) WorkLink.parse(b.url)]);
  final things = links.where((l) => !_whole(l) && !l.unsure).toList();
  if (things.length > 1) return null;
  if (things.isNotEmpty) return things.first;
  final sites = links.where((l) => l.unsure).toList();
  if (sites.length == 1) return sites.first;
  return links.length == 1 ? links.first : null;
}

/// [c] as a [WorkItem]; null where it is about none of the apps, or about several things at once.
WorkItem? workFromCard(InboxCard c, {String said = '', DateTime? at}) {
  final link = workLinkOf(c);
  if (link == null) return null;

  final lines = [for (final l in c.text.split('\n')) if (l.trim().isNotEmpty) l.trim(), for (final f in c.fields) if (f.title.isEmpty && f.value.trim().isNotEmpty) f.value.trim()];
  var edits = 0;
  lines.removeWhere((l) {
    final m = _edits.firstMatch(_clean(l));
    if (m == null || _clean(l).length > 40) return false;
    edits = int.parse(m[1]!);
    return true;
  });

  // Its name: the card's title, else the words its own link stands behind, else how it begins.
  var title = _clean(c.title);
  if (title.isEmpty || title == link.service.label || _url.hasMatch(c.title)) {
    title = '';
    for (final (i, l) in lines.indexed) {
      final m = _named.allMatches(l).where((m) => WorkLink.parse(m[2]!)?.key == link.key).firstOrNull;
      final name = m == null ? '' : _clean(m[1]!);
      if (name.isEmpty) continue;
      title = name;
      // The line was only its name: not said twice.
      if (_clean(l) == name) lines.removeAt(i);
      break;
    }
    if (title.isEmpty) {
      final i = lines.indexWhere((l) => _clean(l).isNotEmpty);
      if (i >= 0) title = _clean(lines.removeAt(i));
    }
  }
  if (title.isEmpty) title = _clean(c.pretext);
  // "MOB-412 The toggle…": the number is said beside it.
  if (link.service == WorkService.linear && link.kind == WorkKind.issue) title = title.replaceFirst(RegExp('^${RegExp.escape(link.id)}[\\s:·–-]+', caseSensitive: false), '');
  if (title.isEmpty) return null;
  if (title.length > 200) title = '${title.substring(0, 199).trimRight()}…';

  WorkState? stage, priority;
  WorkPerson? owner;
  var ownable = false;
  final fields = <WorkField>[];
  for (final f in c.fields) {
    final name = _clean(f.title).replaceFirst(RegExp(r':$'), ''), value = _clean(f.value.replaceAll('\n', ', '));
    if (name.isEmpty || value.isEmpty || _files.hasMatch(name)) continue;
    WorkState? as;
    final nobody = RegExp(r'^(?:none|nobody|unassigned|-|—)$', caseSensitive: false).hasMatch(value);
    if (NotionReader.isPriority(name)) {
      as = WorkState.theirs(value, NotionReader.toneOfPriority(value));
      priority ??= as;
    } else if (NotionReader.isStage(name)) {
      as = WorkState.theirs(value, workToneOf(value));
      stage ??= as;
    } else if (NotionReader.isOwner(name)) {
      ownable = true;
      if (!nobody) owner ??= WorkPerson(value);
    } else if (!nobody && value.length < 16 && NotionReader.saysPriority(value)) {
      // "Impact: High": a priority under another name.
      as = WorkState.theirs(value, NotionReader.toneOfPriority(value));
      priority ??= as;
    }
    fields.add(WorkField.theirs(name, value.length > 120 ? '${value.substring(0, 119)}…' : value, state: as));
  }
  final went = link.service == WorkService.notion || link.service == WorkService.figma || link.service == WorkService.linear ? null : _wentBy('${_clean(c.title)}\n${_clean(said)}\n${_clean(c.pretext)}');
  final state = stage ?? went ?? priority;
  final place = _placeOf(c, said, link);
  final loud = priority != null && priority.tone != WorkTone.quiet && stage?.tone != WorkTone.good;
  final counted = edits == 0 ? '' : edits == 1 ? '1 edit'.t : '{n} edits'.tf({'n': edits});
  final words = lines.map(_clean).where((l) => l.isNotEmpty && l != title && l.toLowerCase() != 'open in ${link.service.label}'.toLowerCase()).join(' ');
  return WorkItem(
    link: link,
    title: title,
    where: place,
    note: [if (place.isNotEmpty) place, if (counted.isNotEmpty) counted].join(', '),
    words: words.length > 280 ? '${words.substring(0, 279).trimRight()}…' : words,
    state: state,
    fields: fields.take(8).toList(),
    facts: [if (counted.isNotEmpty) counted],
    // A page's own picture where the link is to a design. The rest are apps' logos and the faces of whoever wrote.
    pictures: [if (link.service == WorkService.figma) for (final i in c.images.take(1)) WorkPicture(i.url, name: i.alt)],
    owner: owner,
    ownable: ownable || loud,
    at: c.date ?? at,
    copied: true,
    needs: owner == null && (loud || state?.tone == WorkTone.bad),
  );
}

/// Where it is kept, by what the post says of it.
String _placeOf(InboxCard c, String said, WorkLink link) {
  switch (link.service) {
    case WorkService.notion:
      // "Anonymous added in 💬 User Feedback ·", "Ana edited a page in Roadmap".
      for (final words in [said, c.pretext, c.footer]) {
        final m = RegExp(r'\bin\s+(.{2,60}?)\s*$', caseSensitive: false).firstMatch(_clean(words.split('\n').first));
        final place = m == null ? '' : m[1]!.replaceAll(RegExp(r'^[^\p{L}\p{N}]+', unicode: true), '').trim();
        if (place.isNotEmpty) return place;
      }
      return '';
    case WorkService.vercel:
      return link.part;
    case WorkService.expo:
      return link.part;
    case WorkService.linear:
      return link.kind == WorkKind.issue ? link.id : '';
    case WorkService.github:
      return link.github?.repo ?? '';
    case WorkService.sentry:
      // "HARBOR-MOBILE-4KD via Alert": the project is the name less its last part.
      final m = RegExp(r'\b([A-Z][A-Z0-9_-]{1,60})-[A-Z0-9]{1,8}\b').firstMatch(c.footer);
      return m == null ? '' : m[1]!.toLowerCase();
    case WorkService.figma:
      return '';
  }
}

/// The one thing an app's post [m] is about, where the post is nothing but that and nobody has answered it: what a run of
/// such posts is folded into a list by. Null for anything a person wrote.
WorkItem? workPostOf(InboxMessage m) {
  if (m.mine || m.event || m.cards.length != 1 || m.media.isNotEmpty || m.reactions.isNotEmpty || m.replyCount > 0 || m.thread != null || m.replyTo != null || m.mentioned || m.pinned || m.edited && m.versions.isNotEmpty) return null;
  final c = m.cards.first, words = m.shownText.trim();
  if (words.length > 160 || words.split('\n').length > 2) return null;
  // A link someone wrote, which Slack drew a card for, is that person's message.
  if (c.source != null && (words.contains(c.source!) || WorkLink.allIn(words).isNotEmpty)) return null;
  return workFromCard(c, said: words, at: m.date);
}
