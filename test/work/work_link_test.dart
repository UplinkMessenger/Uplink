// Which addresses name something in a work app (lib/work/work_link.dart), and what Slack's copy of an app's post is about
// (lib/work/work_from_card.dart).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/work/work_from_card.dart';
import 'package:ghost_messaging/work/work_item.dart';
import 'package:ghost_messaging/work/work_link.dart';

import '../inbox/cards.dart';

const _page = 'https://app.notion.com/p/The-map-page-0123456789abcdef0123456789abcdef?pvs=6&n=slack';
final _hexB = 'b' * 32, _hexC = 'c' * 32;

/// Notion's post in Slack, as the helper gives it: the page a named link in the words, the properties as fields, the picture
/// Notion's own mark, and the database in small under it with its emoji by name.
InboxCard notionPost() => cardOf({
      'text': 'The map page ($_page)',
      'fields': [
        {'title': 'User Device Type', 'value': 'Mobile: Android', 'short': true},
        {'title': 'Priority', 'value': 'High', 'short': true},
        {'title': 'Attachments', 'value': 'Screenshot_1.jpg, Screenshot_2.jpg', 'short': true},
        {'title': 'Platform', 'value': 'Mobile app', 'short': true},
        {'title': '', 'value': 'Show 5 more edits… ($_page)', 'short': false},
      ],
      'images': [{'url': 'https://www.notion.so/images/logo-for-slack-integration.png', 'alt': 'Notion'}],
      'buttons': [{'text': 'Open in Notion', 'url': _page}],
      'footer': 'Anonymous added in :speech_balloon: User Feedback (https://app.notion.com/ds/$_hexB/$_hexC?db=$_hexC&pvs=6&n=slack) ·',
    });

InboxMessage post(String id, InboxCard card, {String text = 'Anonymous added in 💬 User Feedback ·', DateTime? at, bool mine = false}) =>
    InboxMessage(id: id, text: text, date: at ?? DateTime(2026, 12, 25, 17, 10), mine: mine, sender: 'Notion', cards: [card]);

void main() {
  test('the same bot card produces the same work item in both readers', () {
    final cases = jsonDecode(File('native/core/vectors/work_cards_v1.json').readAsStringSync()) as List;
    for (final row in cases.cast<List>()) {
      final item = workFromCard(cardOf(row[0] as Map<String, Object?>));
      expect(item == null ? null : [
        item.link.key, item.title, item.where, item.words, item.state?.tone.name, item.owner?.name,
        item.ownable, item.needs, [for (final field in item.fields) field.name],
      ], row[1], reason: row[0].toString());
    }
  });

  test('work addresses and message order match the shared examples', () {
    final examples = jsonDecode(File('native/core/vectors/work_v1.json').readAsStringSync()) as Map;
    for (final row in (examples['addresses'] as List).cast<List>()) {
      final url = row[0] as String;
      final l = WorkLink.parse(url);
      expect(l == null ? null : [l.service.name, l.kind.name, l.id, l.place, l.part, l.unsure, l.key], row[1], reason: url);
      if (l != null) expect(l.url, url.trim());
    }
    for (final row in (examples['messages'] as List).cast<List>()) {
      final text = row[0] as String;
      expect(WorkLink.allIn(text, most: row[1] as int).map((l) => l.key).toList(), row[2], reason: text);
    }
  });

  test('an address is read as the thing it names', () {
    const right = {
      _page: 'notion:01234567-89ab-cdef-0123-456789abcdef page ',
      'https://www.notion.so/harbor/The-map-page-0123456789abcdef0123456789abcdef': 'notion:01234567-89ab-cdef-0123-456789abcdef page harbor',
      'https://acme.notion.site/Plan-0123456789abcdef0123456789abcdef?v=1': 'notion:01234567-89ab-cdef-0123-456789abcdef board acme',
      'https://harbor.sentry.io/issues/4509/?project=1': 'sentry:4509 issue harbor',
      'https://sentry.io/organizations/Harbor/issues/MOBILE-4KD/': 'sentry:mobile-4kd issue harbor',
      'https://vercel.com/harbor/web/7Hk2mQpXv9TzRb4LnWc8JdYf3s': 'vercel:dpl_7hk2mqpxv9tzrb4lnwc8jdyf3s deployment harbor',
      'https://vercel.com/harbor/web': 'vercel:harbor/web project harbor',
      'https://web-git-main-harbor.vercel.app/pricing': 'vercel:web-git-main-harbor.vercel.app deployment ',
      'https://expo.dev/accounts/harbor/projects/mobile/builds/0a1b2c3d-0000-4000-8000-000000000001': 'expo:0a1b2c3d-0000-4000-8000-000000000001 build harbor',
      'https://linear.app/harbor/issue/mob-412/anything': 'linear:mob-412 issue harbor',
      'https://linear.app/harbor/project/the-switch-1f2e3d4c5b6a/overview': 'linear:1f2e3d4c5b6a project harbor',
      'https://www.figma.com/design/AbCdEfGhIjKlMnOp/Map?node-id=12-345': 'figma:abcdefghijklmnop#12:345 file ',
    };
    for (final MapEntry(key: url, value: said) in right.entries) {
      final l = WorkLink.parse(url);
      expect(l == null ? null : '${l.key} ${l.kind.name} ${l.place}', said, reason: url);
    }
    for (final wrong in const [
      'https://sentry.io/pricing', 'https://docs.sentry.io/issues/4509', 'https://sentry.io.evil.example/issues/1', 'https://vercel.com/docs/functions', 'https://vercel.app',
      'https://www.notion.so/pricing', 'https://expo.dev/blog', 'https://linear.app/changelog', 'https://www.figma.com/community', 'http://harbor.sentry.io/issues/4509',
      'https://me:secret@linear.app/harbor/issue/MOB-1', 'https://example.com/a',
    ]) {
      expect(WorkLink.parse(wrong), isNull, reason: wrong);
    }
  });

  test('the links in a message are each found once, without the sentence round them', () {
    final found = WorkLink.allIn('See $_page, then (https://linear.app/harbor/issue/MOB-1). Again: $_page and https://example.com.');
    expect([for (final l in found) l.key], ['notion:01234567-89ab-cdef-0123-456789abcdef', 'linear:mob-1']);
  });

  test('Notion\'s own post in Slack is the page, with none of the addresses, logos or shortcodes', () {
    final item = workFromCard(notionPost(), said: 'Anonymous added in 💬 User Feedback ·')!;
    expect(item.title, 'The map page');
    expect(item.where, 'User Feedback');
    expect(item.note, 'User Feedback, 5 edits');
    expect(item.state, WorkState.theirs('High', WorkTone.attention));
    expect(item.owner, isNull);
    expect(item.needs, isTrue);
    expect(item.pictures, isEmpty);
    expect(item.facts, ['5 edits']);
    expect(item.copied, isTrue);
    expect([for (final f in item.fields) '${f.name}: ${f.value}'], ['User Device Type: Mobile: Android', 'Priority: High', 'Platform: Mobile app']);
    final all = '${item.title} ${item.note} ${item.words} ${[for (final f in item.fields) f.value]}';
    expect(all, isNot(contains('http')));
    expect(all, isNot(contains(':speech')));
  });

  test('nobody having it is not a priority, though both are written None', () {
    final item = workFromCard(const InboxCard(title: 'A', link: _page, fields: [InboxCardField('Priority', 'High'), InboxCardField('Assignee', 'None')]))!;
    expect([for (final f in item.fields) f.state?.name], ['High', null]);
    expect((item.ownable, item.owner), (true, null));
  });

  test('a post about two things, or about none of the apps, stays the app\'s own card', () {
    expect(workFromCard(const InboxCard(text: 'Two: https://linear.app/a/issue/MOB-1 and https://linear.app/a/issue/MOB-2')), isNull);
    expect(workFromCard(const InboxCard(title: 'Disk full', link: 'https://grafana.example/d/1', text: 'web-1')), isNull);
  });

  test('only a bot\'s post, unanswered and about one thing, is one of a run', () {
    expect(workPostOf(post('1', notionPost())), isNotNull);
    expect(workPostOf(post('1', notionPost(), mine: true)), isNull);
    // Someone pasted the link, and Slack drew a card under it.
    expect(workPostOf(post('1', InboxCard(title: 'The map page', link: _page, source: _page), text: 'look at $_page')), isNull);
    expect(workPostOf(InboxMessage(id: '2', text: '', date: DateTime(2026), mine: false, sender: 'Notion', cards: [notionPost()], replyCount: 2)), isNull);
    expect(workPostOf(post('1', const InboxCard(title: 'Disk full'))), isNull);
  });
}
