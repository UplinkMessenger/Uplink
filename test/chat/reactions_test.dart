// Reactions that arrive as ordinary texts, such as "Liked ..." from an iPhone (lib/chat/reactions.dart). Each is hung
// on the message it quotes and its own bubble is hidden, or left alone where no message matches.
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/chat/reactions.dart';
import 'package:ghost_messaging/sms.dart';

import '../support/open_chat.dart';

Message _m(int id, String body, {bool out = false, String from = '+15550001111', int minute = 0, bool picture = false}) => Message(
      id: id,
      kind: picture ? 'mms' : 'sms',
      address: out ? '' : from,
      body: body,
      date: DateTime(2026, 11, 13, 12, minute),
      outgoing: out,
      state: out ? 'sent' : 'received',
      attachments: picture ? const [Attachment(id: 1, type: 'image/jpeg')] : const [],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a reaction as a text is read', () {
    void reads(Map<String, String?> texts) => texts.forEach((text, line) => expect(reactionSnippet(text), line, reason: text));

    test('from Google Messages', () => reads({
      '❤️ to "See you at 7"': 'Reacted ❤️ to “See you at 7”',
      '👍🏽 to “ok”': 'Reacted 👍🏽 to “ok”',
      'Reacted 😂 to “lol what”': 'Reacted 😂 to “lol what”',
      'Removed ❤️ from “See you at 7”': 'Removed ❤️ from “See you at 7”',
    }));

    test('from an iPhone', () => reads({
      'Loved “See you at 7”': 'Reacted ❤️ to “See you at 7”',
      'Liked "ok"': 'Reacted 👍 to “ok”',
      'Disliked “no”': 'Reacted 👎 to “no”',
      'Laughed at “lol”': 'Reacted 😂 to “lol”',
      'Emphasized “now”': 'Reacted ‼️ to “now”',
      'Questioned “why”': 'Reacted ❓ to “why”',
      'Reacted 🎉 to “we did it”': 'Reacted 🎉 to “we did it”',
      'Loved an image': 'Reacted ❤️ to a picture',
      'Removed a heart from “See you at 7”': 'Removed ❤️ from “See you at 7”',
    }));

    test('and no ordinary message', () => reads({
      'Loved it': null,
      'I loved "Dune"': null,
      'Going to "the park"': null,
      '5 to "go"': null,
      'Liked "a" and "b"\nmore': null,
      '': null,
      'hello': null,
    }));
  });

  // Google Messages quotes a message without its emoji.
  test('the RCS reaction from the screenshot hangs on its message', () async {
    final f = await drawn([
      _m(3, '😂 to “Lmao i knew we had two!”', minute: 3),
      _m(2, 'Lmao i knew we had two! 😂', out: true, minute: 2),
    ]);
    expect(f.map((it) => it.message.body), ['Lmao i knew we had two! 😂']);
    expect(f.single.look.reactions.single.emoji, '😂');
  });

  test('a reaction hangs on its message and its bubble goes', () async {
    final msgs = [
      _m(3, '❤️ to “See you at 7”', minute: 3),
      _m(2, 'See you at 7', out: true, minute: 2),
      _m(1, 'Dinner?', minute: 1),
    ];
    final f = await drawn(msgs);
    expect(f.map((it) => it.message.id), [2, 1]);
    expect(f.first.look.reactions.single.emoji, '❤️');
    expect(f.first.look.reactions.single.by, '+15550001111');
  });

  test('a reaction Google Messages keeps on a message and its reaction text are one reaction, not two', () async {
    final mine = Message(id: 1, kind: 'rcs', address: '', body: 'Damn we were going to have a party', date: DateTime(2026, 11, 13, 12, 8), outgoing: true, state: 'delivered', reactions: const ['😂']);
    final text = _m(2, 'Laughed at “Damn we were going to have a party”', minute: 9);
    final f = await drawn([text, mine]);
    expect(f.single.message.body, 'Damn we were going to have a party', reason: 'the words alone, no emoji in them');
    expect(f.single.look.reactions.map((r) => r.emoji), ['😂']);
    // Kept on the message alone, with no reaction text: still shown once, by no one in particular.
    final alone = await drawn([mine]);
    expect(alone.single.look.reactions.single.by, '?');
    expect(Message.from({'id': 3, 'kind': 'rcs', 'body': 'hi', 'date': 0, 'outgoing': true, 'reactions': ['❤️', '👍']}).reactions, ['❤️', '👍']);
  });
}
