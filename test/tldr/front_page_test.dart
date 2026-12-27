import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/tldr/dashboard.dart';
import 'package:ghost_messaging/tldr/front_page.dart';

/// What TL;DR's front page leads with, and what it says of it (lib/tldr/front_page.dart).
void main() {
  final now = DateTime(2026, 12, 22, 20);
  TldrLine line(String who, String text, {int ago = 30, bool mine = false}) => (who: who, text: text, at: now.subtract(Duration(minutes: ago)), mine: mine);
  TldrCard card(String key, List<TldrLine> lines, {int unread = 0, bool mentioned = false, TldrAsset? photo, List<Person>? people, Object? opens}) {
    final who = people ?? [Person(address: '+1$key', name: 'Friend $key')];
    return TldrCard(
      key: key, kind: TldrKind.dm, title: who.first.label, lines: lines, count: lines.length, unread: unread, mentioned: mentioned, last: lines.last.at, people: who,
      opens: opens ?? Conversation.from({'id': key.hashCode, 'people': [for (final p in who) {'address': p.address, 'name': p.name}], 'snippet': '', 'date': lines.last.at.millisecondsSinceEpoch, 'outgoing': false, 'unread': unread}),
      events: [for (final (i, l) in lines.indexed) TldrEvent(l, id: '$key-$i', assets: [if (photo != null && i == 0) photo])],
    );
  }

  group('sentences', () {
    test('a stop ends one, and one inside a name, a number or an address does not', () {
      expect(sentencesOf('The cabin is booked from Friday. Sam has the keys.'), ['The cabin is booked from Friday.', 'Sam has the keys.']);
      expect(sentencesOf('Dr. Osei moved it to 10.30. Bring the forms!'), ['Dr. Osei moved it to 10.30.', 'Bring the forms!']);
      expect(sentencesOf('Look at uplink.app for it'), ['Look at uplink.app for it']);
      expect(sentencesOf('金曜日に集合します。鍵はサムが持っています。'), ['金曜日に集合します。', '鍵はサムが持っています。']);
      expect(sentencesOf('  '), isEmpty);
    });
  });

  group('the lead', () {
    test('is where the most was said by the most people, and a mention or a picture lifts it', () {
      final quiet = card('a', [line('Ana', 'Are we still on for dinner tonight?')]);
      final busy = card('b', [for (var i = 0; i < 12; i++) line(['Sam', 'Zoe', 'Maya'][i % 3], 'I can bring the wood and the speaker, number ${'x' * (i % 3)}', ago: 40 - i)]);
      expect([for (final s in frontPage([quiet, busy], (_) => null, now)) s.card.key], ['b', 'a']);
      final asked = card('c', [line('Kim', 'Can you sign this off before nine?')], unread: 1, mentioned: true, photo: const TldrAsset('photo', 'x.jpg', path: '/x.jpg'));
      expect(frontPage([quiet, asked], (_) => null, now).first.card.key, 'c');
    });

    test('limits precede retention and identical keys keep their own stories and assets', () {
      final rows = [
        for (var i = 0; i < 9; i++)
          card(i == 0 ? 'first' : i == 1 ? '' : 'same', [line('Kim', 'What time are we meeting?', ago: i)],
              photo: TldrAsset('photo', 'view.jpg', part: 100 + i)),
      ];
      String summary(TldrCard card) => 'Summary ${rows.indexOf(card)}';
      expect(frontPage(rows, summary, now), hasLength(7));
      expect(frontPage(rows, summary, now, most: 0), isEmpty);
      expect(frontPage(rows, summary, now, lead: '', most: 1).single.card, same(rows.first));
      expect(frontPage(rows, summary, now, lead: '', most: 2).first.card, same(rows[1]));
      final stories = frontPage(rows, summary, now, lead: 'same', most: 9);
      expect(stories.map((s) => s.card), [rows[2], rows[0], rows[1], ...rows.skip(3)]);
      for (final story in stories) {
        expect(story.headline, summary(story.card));
        expect(story.picture, same(story.card.events.single.assets.single));
      }
    });

    test('stays while it is still among the first, and goes when it is not', () {
      final cards = [for (final (i, k) in ['a', 'b', 'c', 'd', 'e'].indexed) card(k, [for (var n = 0; n < 12 - i * 2; n++) line('Sam', 'Something long enough to be said', ago: 20 + n)])];
      expect(frontPage(cards, (_) => null, now).first.card.key, 'a');
      expect(frontPage(cards, (_) => null, now, lead: 'c').first.card.key, 'c');
      expect(frontPage(cards, (_) => null, now, lead: 'e').first.card.key, 'a');
      expect(frontPage(cards, (_) => null, now, lead: 'gone'), hasLength(5));
    });
  });

  group('the headline', () {
    test('is the summary\'s first sentence with the rest under it', () {
      final s = frontPage([card('a', [line('Sam', 'I have the keys')])], (_) => 'The cabin is yours from Friday. Sam has the keys.', now).single;
      expect((s.headline, s.line, s.by), ('The cabin is yours from Friday.', 'Sam has the keys.', null));
    });

    test('is the words a photo came with, before anything longer said after it', () {
      final s = frontPage([card('a', [line('Zoe', 'The cabin is ours from Friday', ago: 9), line('Sam', 'I have the keys. Who can bring wood for the fire?', ago: 8)], photo: const TldrAsset('photo', 'a.jpg', part: 4))], (_) => null, now).single;
      expect(s.headline, 'The cabin is ours from Friday');
      expect(s.line, 'Sam: I have the keys. Who can bring wood for the fire?');
    });

    test('without one is what somebody else said, whose it is, and what came after', () {
      final s = frontPage([card('a', [line('Sam', 'ok', ago: 9), line('Zoe', 'The room is booked for Friday at ten', ago: 8), line('You', 'I will be late but I am coming', ago: 7, mine: true), line('Sam', '👍', ago: 6)])], (_) => null, now).single;
      expect(s.headline, 'The room is booked for Friday at ten');
      expect(s.by!.who, 'Zoe');
      expect(s.line, 'You: I will be late but I am coming');
    });

    test('is never a code to sign in with, a link or a face, nor from someone unknown', () {
      for (final words in ['Your code is 482 913. Don\'t share it.', 'G-482913 is your verification code', '🔐 Shared login for the office', 'https://uplink.app/a/very/long/link/to/something', '😂😂😂', '482913']) {
        expect(quotable(words), isFalse, reason: words);
        expect(frontPage([card('a', [line('Sam', words)])], (_) => null, now), isEmpty, reason: words);
      }
      expect(quotable('See you at 7 at gate 14, bring the forms'), isTrue);
      expect(quotable('Mobile crop', least: 14), isFalse);
      final stranger = card('s', [line('+15550100', 'You have won something wonderful today', ago: 1)], people: const [Person(address: '+15550100')]);
      expect(frontPage([stranger], (_) => 'They say you won a prize.', now), isEmpty);
    });

    test('a sticker, a file or an empty picture is not its picture', () {
      TldrAsset? of(TldrAsset a) => frontPage([card('a', [line('Sam', 'Here is the view from the window')], photo: a)], (_) => null, now).single.picture;
      expect(of(const TldrAsset('photo', 'a.jpg')), isNull);
      expect(of(const TldrAsset('file', 'a.pdf', path: '/a.pdf')), isNull);
      expect(of(const TldrAsset('photo', 'a.jpg', part: 4))!.part, 4);
    });
  });
}
