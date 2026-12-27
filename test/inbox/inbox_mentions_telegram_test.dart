import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/inbox.dart';

import 'inbox_telegram_test.dart' show FakeTd, settle, signedInTo;
import 'map_helper.dart';

/// Telegram's @mentions: TDLib's entities, as places in the words the app shows.
Map<String, Object?> textMessage(String text, List<Map<String, Object?>> entities) => {
      '@type': 'message',
      'content': {
        '@type': 'messageText',
        'text': {'@type': 'formattedText', 'text': text, 'entities': entities},
      },
    };

Map<String, Object?> entity(int offset, int length, Map<String, Object?> type) => {'@type': 'textEntity', 'offset': offset, 'length': length, 'type': type};

/// [messages] of Jo's as they show in their chat.
Future<List<InboxMessage>> shown(List<Map<String, Object?>> messages) async {
  final td = FakeTd(), tg = await signedInTo(td);
  await tg.opened('42');
  for (final (i, m) in messages.indexed) {
    td.say({'@type': 'updateNewMessage', 'message': {'id': i + 1, 'chat_id': 42, 'sender_id': {'@type': 'messageSenderUser', 'user_id': 42}, 'date': 1763200000 + i, ...m}});
  }
  await settle();
  return tg.messagesOf('42');
}

void main() {
  test('a typed @username and a person named without one', () async {
    const text = 'hi @esther and Bo!';
    final m = textMessage(text, [
      entity(3, 7, {'@type': 'textEntityTypeMention'}),
      entity(0, 2, {'@type': 'textEntityTypeBold'}),
      entity(15, 2, {'@type': 'textEntityTypeMentionName', 'user_id': 42}),
    ]);
    final got = (await shown([m])).single.mentions;
    expect(got, const [InboxMention(start: 3, length: 7, username: 'esther'), InboxMention(start: 15, length: 2, user: '42')]);
    expect(text.substring(got[0].start, got[0].start + got[0].length), '@esther');
    expect(text.substring(got[1].start, got[1].start + got[1].length), 'Bo');
  });

  test('offsets are UTF-16, as Dart counts them', () async {
    const text = '😀 @zed';
    final got = (await shown([textMessage(text, [entity(3, 4, {'@type': 'textEntityTypeMention'})])])).single.mentions;
    expect(got.single.start, 3);
    expect(text.substring(3, 7), '@zed');
  });

  test('a caption shown trimmed moves the places to match', () async {
    final m = (await shown([
      {
        'content': {
          '@type': 'messageAudio',
          'audio': {'audio': {'id': 5}, 'mime_type': 'audio/mpeg', 'file_name': 'a.mp3'},
          'caption': {'text': '  for @amy', 'entities': [entity(6, 4, {'@type': 'textEntityTypeMention'})]},
        },
      },
    ])).single;
    final it = m.mentions.single;
    expect((m.text.substring(it.start, it.start + it.length), it.username), ('@amy', 'amy'));
  });

  test('nothing where there are no entities, or a range runs past the end', () async {
    final all = await shown([
      textMessage('plain', const []),
      {'content': {'@type': 'messageText', 'text': {'text': 'x'}}},
      textMessage('hi @a', [entity(3, 9, {'@type': 'textEntityTypeMention'})]),
    ]);
    expect([for (final m in all) (m.text, m.mentions.length)], [('plain', 0), ('x', 0), ('hi @a', 0)]);
  });
}
