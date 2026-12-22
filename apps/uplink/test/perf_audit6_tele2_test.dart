import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/telegram.dart';

import 'inbox_telegram_test.dart' show FakeTd, settle;

/// The sixth performance audit, batch "tele2" (lib/inbox/telegram.dart): what stays in memory of each message and each
/// person TDLib tells of, beside what is shown of them. Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`.
///
/// What is read again of what stays (by an edit, a followed topic, a profile card, a search, the contacts, a group's
/// people) is held here field by field, as it was while the whole of each message and person stayed.
void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

typedef Json = Map<String, Object?>;

/// How much of TDLib's JSON [kept] is.
int _bytes(Iterable<Object?> kept) => kept.fold(0, (n, x) => n + utf8.encode(jsonEncode(x)).length);

// --- what TDLib says, with the fields its JSON carries (td_api.tl), those nothing here reads too: what is kept is then
// the size it is in the app ------------------------------------------------------------------------------------------

/// A moment of 2026-12-21, in seconds as Telegram dates things.
const _t0 = 1797836000;

/// A file: whole on this device where [path] is given.
Json _file(int id, {String path = ''}) => {
      '@type': 'file',
      'id': id,
      'size': 60000,
      'expected_size': 60000,
      'local': {
        '@type': 'localFile', 'path': path, 'can_be_downloaded': true, 'can_be_deleted': path.isNotEmpty, 'is_downloading_active': false,
        'is_downloading_completed': path.isNotEmpty, 'download_offset': 0, 'downloaded_prefix_size': 0, 'downloaded_size': 0,
      },
      'remote': {
        '@type': 'remoteFile', 'id': 'AgACAgIAAxkBAAIB${'$id'.padLeft(60, 'Q')}', 'unique_id': 'AQAD${'$id'.padLeft(12, 'x')}',
        'is_uploading_active': false, 'is_uploading_completed': true, 'uploaded_size': 60000,
      },
    };

/// The tiny blurred picture a picture comes with, [size] bytes of it.
Json _tiny(int id, int size) => {'@type': 'minithumbnail', 'width': 40, 'height': 40, 'data': base64Encode([for (var k = 0; k < size; k++) (k * 31 + id * 7) & 255])};

Json _formatted(String text, [List<Json> entities = const []]) => {'@type': 'formattedText', 'text': text, 'entities': entities};
Json _at(int offset, int length) => {'@type': 'textEntity', 'offset': offset, 'length': length, 'type': {'@type': 'textEntityTypeMention'}};
Json _words(String text, [List<Json> entities = const []]) => {'@type': 'messageText', 'text': _formatted(text, entities)};

/// A picture in its three sizes, the files [file] to [file] + 2: the last is the one shown.
Json _picture(int file, {String caption = '', List<Json> entities = const []}) => {
      '@type': 'messagePhoto',
      'photo': {
        '@type': 'photo',
        'has_stickers': false,
        'minithumbnail': _tiny(file, 900),
        'sizes': [
          for (final (i, (type, width, height)) in const [('m', 320, 240), ('x', 800, 600), ('y', 1280, 960)].indexed)
            {'@type': 'photoSize', 'type': type, 'photo': _file(file + i), 'width': width, 'height': height, 'progressive_sizes': i == 2 ? [12000, 30000, 60000, 90000, 180000] : <Object?>[]},
        ],
      },
      'caption': _formatted(caption, entities),
      'show_caption_above_media': false,
      'has_spoiler': false,
      'is_secret': false,
    };

/// A message's reactions and views.
Json _seen({int likes = 0}) => {
      '@type': 'messageInteractionInfo',
      'view_count': 0,
      'forward_count': 0,
      if (likes > 0)
        'reactions': {
          '@type': 'messageReactions',
          'reactions': [
            {
              '@type': 'messageReaction', 'type': {'@type': 'reactionTypeEmoji', 'emoji': '👍'}, 'total_count': likes, 'is_chosen': false,
              'recent_sender_ids': [{'@type': 'messageSenderUser', 'user_id': 500000001}],
            },
          ],
          'are_tags': false, 'paid_reactors': <Object?>[], 'can_get_added_reactions': true,
        },
    };

/// The message [id] of [chat], [at] seconds after [_t0]: written by [from] (this account's own where that is [_me]), or
/// posted by the chat [as].
Json _message(int id, int chat, {int? from, int? as, int at = 0, Json? content, Json? seen, Json? reply, int edited = 0, Json more = const {}}) => {
      '@type': 'message',
      'id': id,
      'sender_id': as == null ? {'@type': 'messageSenderUser', 'user_id': from} : {'@type': 'messageSenderChat', 'chat_id': as},
      'chat_id': chat,
      'is_outgoing': from == _me,
      'is_pinned': false,
      'is_from_offline': false,
      'can_be_saved': true,
      'has_timestamped_media': true,
      'is_channel_post': false,
      'is_paid_star_suggested_post': false,
      'is_paid_ton_suggested_post': false,
      'contains_unread_mention': false,
      'date': _t0 + at,
      'edit_date': edited,
      'interaction_info': seen ?? _seen(),
      'unread_reactions': <Object?>[],
      'reply_to': ?reply,
      'self_destruct_in': 0.0,
      'auto_delete_in': 0.0,
      'via_bot_user_id': 0,
      'sender_business_bot_user_id': 0,
      'sender_boost_count': 0,
      'paid_message_star_count': 0,
      'author_signature': '',
      'media_album_id': '0',
      'effect_id': '0',
      'content': content ?? _words('hello'),
      ...more,
    };

Json _answering(int chat, int message, {String? quote}) => {
      '@type': 'messageReplyToMessage',
      'chat_id': chat,
      'message_id': message,
      if (quote != null) 'quote': {'@type': 'textQuote', 'text': _formatted(quote), 'position': 0, 'is_manual': true},
      'checklist_task_id': 0,
      'origin_send_date': 0,
      // A message of another chat is answered with its whole content there.
      'content': _picture(990000 + message, caption: 'what is answered'),
    };

Json _user(int id, {String first = 'Person', String last = '', List<String> names = const [], String phone = '', Json? status, int? photo, String path = '', bool contact = false, String type = 'userTypeRegular', Json more = const {}}) => {
      '@type': 'user',
      'id': id,
      'first_name': first,
      'last_name': last,
      if (names.isNotEmpty) 'usernames': {'@type': 'usernames', 'active_usernames': names, 'disabled_usernames': <Object?>[], 'editable_username': names.first, 'collectible_usernames': <Object?>[]},
      'phone_number': phone,
      'status': status ?? {'@type': 'userStatusRecently', 'by_my_privacy_settings': false},
      if (photo != null)
        'profile_photo': {
          '@type': 'profilePhoto', 'id': '${2191234567890000000 + id}', 'small': _file(photo, path: path), 'big': _file(photo + 1), 'minithumbnail': _tiny(photo, 700),
          'has_animation': false, 'is_personal': false,
        },
      'accent_color_id': 3,
      'background_custom_emoji_id': '0',
      'profile_accent_color_id': -1,
      'profile_background_custom_emoji_id': '0',
      'is_contact': contact,
      'is_mutual_contact': contact,
      'is_close_friend': false,
      'is_premium': false,
      'is_support': false,
      'restricts_new_chats': false,
      'paid_message_star_count': 0,
      'have_access': true,
      'type': {'@type': type, if (type == 'userTypeBot') 'can_join_groups': true},
      'language_code': '',
      'added_to_attachment_menu': false,
      ...more,
    };

/// The emoji a person wears beside their name, as TDLib has said it since 1.8.40 and before.
Json _wears(String emoji) => {'emoji_status': {'@type': 'emojiStatus', 'type': {'@type': 'emojiStatusTypeCustomEmoji', 'custom_emoji_id': emoji}, 'expiration_date': 0}};
Json _wore(String emoji) => {'emoji_status': {'@type': 'emojiStatus', 'custom_emoji_id': emoji, 'expiration_date': 0}};

Json _chat(int id, String title, Json type) => {
      '@type': 'chat', 'id': id, 'type': type, 'title': title, 'has_protected_content': false, 'message_auto_delete_time': 0, 'unread_count': 0,
      'positions': [{'@type': 'chatPosition', 'list': {'@type': 'chatListMain'}, 'order': '${_t0 + id.abs()}', 'is_pinned': false}],
    };
Json _private(int user) => {'@type': 'chatTypePrivate', 'user_id': user};
Json _supergroup(int id) => {'@type': 'chatTypeSupergroup', 'supergroup_id': id.abs(), 'is_channel': false};

// Everyone and everywhere here: a person's chat has their own id, as Telegram has it, and a group's is below zero.
const _me = 1, _ann = 1001, _bo = 1002, _group = -2001, _busy = -3001;

Json _comes(Json message) => {'@type': 'updateNewMessage', 'message': message};
Json _tells(Json user) => {'@type': 'updateUser', 'user': user};
Json _down(int file, String path) => {'@type': 'updateFile', 'file': _file(file, path: path)};
Json _reads(int chat, int message, Json content) => {'@type': 'updateMessageContent', 'chat_id': chat, 'message_id': message, 'new_content': content};
Json _dated(int chat, int message, int date) => {'@type': 'updateMessageEdited', 'chat_id': chat, 'message_id': message, 'edit_date': date};
Json _liked(int chat, int message, int likes) => {'@type': 'updateMessageInteractionInfo', 'chat_id': chat, 'message_id': message, 'interaction_info': _seen(likes: likes)};

/// A message of each kind that Uplink words or draws in a way of its own, its files from [file] on.
Map<String, Json> _everyKind(int file) {
  Json thumb(int id) => {'@type': 'thumbnail', 'format': {'@type': 'thumbnailFormatJpeg'}, 'width': 320, 'height': 180, 'file': _file(id)};
  Json sticker(int id, String format) => {'@type': 'messageSticker', 'sticker': {'@type': 'sticker', 'width': 512, 'height': 512, 'emoji': '😂', 'format': {'@type': format}, 'sticker': _file(id)}, 'is_premium': false};
  return {
    'words': _words('see @amy at eight', [_at(4, 4)]),
    'a picture': _picture(file, caption: 'the view, @amy', entities: [_at(10, 4)]),
    'a picture with no words': _picture(file + 10),
    'a video': {
      '@type': 'messageVideo',
      'video': {'@type': 'video', 'duration': 12, 'width': 640, 'height': 360, 'file_name': 'clip.mp4', 'mime_type': 'video/mp4', 'thumbnail': thumb(file + 21), 'video': _file(file + 20)},
      'caption': _formatted('  from @bo ', [_at(7, 3)]),
    },
    'a GIF': {
      '@type': 'messageAnimation',
      'animation': {'@type': 'animation', 'duration': 3, 'width': 200, 'height': 100, 'file_name': 'wave.mp4', 'thumbnail': thumb(file + 31), 'animation': _file(file + 30)},
      'caption': _formatted(''),
    },
    'a round video': {'@type': 'messageVideoNote', 'video_note': {'@type': 'videoNote', 'duration': 5, 'length': 240, 'thumbnail': thumb(file + 41), 'video': _file(file + 40)}},
    'a sticker': sticker(file + 50, 'stickerFormatWebp'),
    'a moving sticker': sticker(file + 51, 'stickerFormatTgs'),
    'a file': {'@type': 'messageDocument', 'document': {'@type': 'document', 'file_name': 'menu.pdf', 'thumbnail': thumb(file + 61), 'document': _file(file + 60)}, 'caption': _formatted('the menu')},
    'a song': {'@type': 'messageAudio', 'audio': {'@type': 'audio', 'duration': 200, 'title': 'Our song', 'file_name': 's.mp3', 'audio': _file(file + 70)}, 'caption': _formatted('for @amy', [_at(4, 4)])},
    'a voice message': {'@type': 'messageVoiceNote', 'voice_note': {'@type': 'voiceNote', 'duration': 7, 'voice': _file(file + 80)}, 'caption': _formatted('')},
    'a place': {'@type': 'messageLocation'},
    'a poll': {'@type': 'messagePoll'},
    'dice': {'@type': 'messageDice', 'emoji': '🎯', 'value': 3},
    'a game': {'@type': 'messageGame', 'game': {'title': 'Chess'}},
    'an invoice': {'@type': 'messageInvoice', 'product_info': {'title': 'Tea'}},
    'a paid picture': {'@type': 'messagePaidMedia', 'caption': _formatted('ask @amy', [_at(4, 4)])},
    'a picture that is gone': {'@type': 'messageExpiredPhoto'},
    'something newer than Uplink': {'@type': 'messageSomethingNew'},
    'someone joined': {'@type': 'messageChatJoinByLink'},
    'someone added': {'@type': 'messageChatAddMembers', 'member_user_ids': [_ann]},
    'a new name': {'@type': 'messageChatChangeTitle', 'title': 'The crew'},
    'a gift': {'@type': 'messageGift'},
  };
}

/// Every field of a message as the screens have it, by name: two alike here are drawn alike.
Map<String, Object?> _all(InboxMessage m) => {
      'id': m.id,
      'localId': m.localId,
      'text': m.text,
      'date': m.date,
      'mine': m.mine,
      'sender': m.sender,
      'senderId': m.senderId,
      'state': m.state,
      'media': [for (final x in m.media) (x.kind, x.fileId, x.mime, x.path, x.name, x.size, x.width, x.height, x.duration, x.thumbId, x.thumbPath)],
      'reactions': [for (final r in m.reactions) (r.emoji, r.count, r.mine)],
      'replyTo': m.replyTo,
      'replyText': m.replyText,
      'replySender': m.replySender,
      'event': m.event,
      'edited': m.edited,
      'versions': m.versions,
      'mentions': m.mentions,
      'thread': (m.thread, m.replyCount, m.replyUsers.length, m.lastReply, m.replyAuthor, m.broadcast, m.unreadReply),
      'mentioned': m.mentioned,
      'pinned': m.pinned,
      'cards': (m.cards.length, m.cardsOnly),
      'via': m.via,
    };

/// A map of TDLib's that notes each field read of it by its path, within its own maps too ("reply_to.quote.text.text").
class _Noted extends MapView<String, Object?> {
  _Noted(super.map, this.read, [this.at = '']);
  final Set<String> read;
  final String at;

  @override
  Object? operator [](Object? key) {
    final v = super[key];
    if (v != null) read.add('$at$key');
    return v is Json ? _Noted(v, read, '$at$key.') : v;
  }

  @override
  Map<K, V> cast<K, V>() => Map.castFrom<String, Object?, K, V>(this);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    dir = Directory.systemTemp.createTempSync('perf-audit6-tele2');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Telegram signed in, TDLib stood in for: it answers by [answers] first, and has told of Ann, Bo and a group. Its
  /// folder is [as]'s own, so that two in one test keep their edits' earlier words apart.
  Future<(Telegram, FakeTd)> signedIn({Json? Function(Json request)? answers, String as = 'tg'}) async {
    final td = FakeTd();
    td.answer = (r) =>
        answers?.call(r) ??
        switch (r['@type']) {
          'getMe' => {'@type': 'user', 'id': _me, 'first_name': 'Matt'},
          'loadChats' => {'@type': 'error', 'code': 404, 'message': 'Not Found'},
          _ => {'@type': 'ok'},
        };
    final tg = Telegram(apiId: 1, apiHash: 'h', folder: '${dir.path}/$as', transport: () async => td)..listStore = AppState();
    addTearDown(tg.dispose);
    await tg.start(AppState());
    await tg.begin();
    td.auth('authorizationStateReady');
    for (var i = 0; i < 8; i++) {
      await settle();
    }
    expect(tg.state, InboxState.ready);
    for (final e in [
      _tells(_user(_ann, first: 'Ann')),
      _tells(_user(_bo, first: 'Bo')),
      {'@type': 'updateNewChat', 'chat': _chat(_ann, 'Ann', _private(_ann))},
      {'@type': 'updateNewChat', 'chat': _chat(_group, 'The group', _supergroup(_group))},
    ]) {
      td.say(e);
    }
    await settle();
    return (tg, td);
  }

  InboxMessage held(Telegram tg, int chat, int id) => tg.messagesOf('$chat').singleWhere((m) => m.id == '$id');

  group('tele21: what stays of each message beside what is shown of it', () {
    test('100 messages with a picture, and 100 of words', () async {
      final (tg, td) = await signedIn();
      for (final (what, chat, content) in <(String, int, Json Function(int))>[
        ('with a picture', _group, (i) => _picture(10000 + i * 10, caption: 'the view number $i, from the roof of the old mill')),
        ('of words', _ann, (i) => _words('the words of message $i, about as many as most have')),
      ]) {
        for (var i = 0; i < 100; i++) {
          td.say(_comes(_message(10 + i, chat, from: _ann, at: i, content: content(i), seen: _seen(likes: i % 4 == 0 ? 3 : 0))));
        }
        await settle();
        final kept = [for (final MapEntry(key: id, value: m) in tg.debugRaw.entries) if (id.startsWith('$chat/')) m];
        expect((kept.length, tg.messagesOf('$chat').length), (100, 100));
        final whole = kept.where((m) => m.containsKey('content')).length, bytes = _bytes(kept) / 100;
        perf('tele21', 'messages $what, of 100, whose whole content stays beside what is shown of it', whole, 'messages');
        perf('tele21', 'TDLib\'s JSON that stays of each message $what, beside what is shown of it', bytes, 'bytes');
        expect(whole, 0);
        expect(bytes, lessThan(250));
      }
    });

    test('a busy day: 5,000 messages in 40 groups, three in ten with a picture, from 1,000 people', () async {
      final (tg, td) = await signedIn();
      for (var i = 0; i < 1000; i++) {
        td.say(_tells(_user(5001 + i, first: 'Person $i', last: 'Of the crowd', names: ['person_$i'], photo: 100000 + i * 10)));
      }
      for (var i = 0; i < 5000; i++) {
        final chat = _busy - i % 40;
        td.say(_comes(_message(1 + i, chat,
            from: 5001 + i % 1000,
            at: i,
            content: i % 10 < 3 ? _picture(200000 + i * 10, caption: 'picture $i') : _words('the words of message $i, about as many as most have'),
            seen: _seen(likes: i % 4 == 0 ? 3 : 0),
            reply: i % 5 == 1 && i > 40 ? _answering(chat, i - 39) : null)));
      }
      await settle();
      expect([for (var c = 0; c < 40; c++) tg.messagesOf('${_busy - c}').length], everyElement(125));
      expect(tg.debugRaw, hasLength(5000));
      final messages = _bytes(tg.debugRaw.values), people = _bytes([for (var i = 0; i < 1000; i++) tg.debugPeople[5001 + i]]);
      perf('tele21', 'TDLib\'s JSON that stays of a busy day\'s 5,000 messages, 1,500 of them pictures, beside what is shown of them', messages, 'bytes');
      perf('tele21', 'TDLib\'s JSON that stays of the 1,000 people who wrote them', people, 'bytes');
      expect(messages, lessThan(1200000));
      expect(people, lessThan(450000));
    });

    // Whatever is read of a message as it comes is read again when it is edited: each field must still be there, in full.
    // Not so its content, which an edit brings or leaves as it is shown, nor its reactions, which it leaves.
    test('every field read of a message as it comes is there for its edit', () async {
      final (tg, td) = await signedIn();
      final read = <String>{};
      for (final (i, content) in _everyKind(1000).values.indexed) {
        final whole = _message(100 + i, _group,
            from: i % 3 == 0 ? _me : _bo,
            as: i % 3 == 1 ? _group : null,
            content: content,
            seen: _seen(likes: 1),
            reply: _answering(_group, 100, quote: i.isEven ? 'a part' : null),
            edited: i.isEven ? _t0 : 0,
            more: {'sending_state': {'@type': 'messageSendingStatePending', 'sending_id': 1}, 'can_be_deleted_for_all_users': true, 'self_destruct_in': 9.0});
        final these = <String>{};
        td.say(_comes(_Noted(whole, these)));
        await settle();
        read.addAll(these);
        final kept = tg.debugRaw['$_group/${100 + i}']!;
        for (final path in [...these]) {
          if (path == 'interaction_info' || path == 'content' || path.startsWith('interaction_info.') || path.startsWith('content.')) continue;
          Object? at(Json m) => path.split('.').fold<Object?>(m, (in_, k) => (in_ as Map?)?[k]);
          final was = at(whole), now = at(kept);
          expect(now, was is Map ? isA<Map>() : was, reason: '$path of message ${100 + i}');
        }
      }
      expect(read, containsAll(['id', 'chat_id', 'sender_id.user_id', 'sender_id.chat_id', 'is_outgoing', 'date', 'edit_date', 'sending_state.@type', 'can_be_deleted_for_all_users', 'reply_to.@type', 'reply_to.message_id', 'reply_to.quote.text.text']),
          reason: 'what this looks at is read at all');
    });
  });

  // An edit makes the message again as it would have been had it come so: it is held against the same message, come to
  // another Telegram that has heard the same of everyone.
  group('tele21: an edited message has every field it should', () {
    late (Telegram, FakeTd) here, there;
    setUp(() async => (here, there) = (await signedIn(as: 'here'), await signedIn(as: 'there')));

    /// [came], then all [since] and [edits]; against [as], come after all [since]. Answers the edited one, whose earlier
    /// words must be [versions].
    Future<InboxMessage> alike(String what, Json came, List<Json> edits, Json as, {List<Json> since = const [], List<String> versions = const []}) async {
      here.$2.say(_comes(came));
      await settle();
      [...since, ...edits].forEach(here.$2.say);
      [...since, _comes(as)].forEach(there.$2.say);
      await settle();
      final chat = came['chat_id']! as int, id = came['id']! as int;
      final got = held(here.$1, chat, id), want = held(there.$1, chat, id);
      expect(_all(got), {..._all(want), 'versions': versions, 'edited': !want.event && (want.edited || versions.isNotEmpty)}, reason: what);
      return got;
    }

    Future<void> both(List<Json> said) async {
      for (final (_, td) in [here, there]) {
        said.forEach(td.say);
      }
      await settle();
    }

    test('its date alone said, whatever kind it is', () async {
      await both([_comes(_message(5, _group, from: _bo, content: _words('what is answered')))]);
      for (final (i, MapEntry(key: what, value: content)) in _everyKind(1000).entries.indexed) {
        Json message({int edited = 0, int likes = 2}) => _message(100 + i, _group, from: _ann, at: i, content: content, edited: edited, seen: _seen(likes: likes), reply: _answering(_group, 5));
        final got = await alike(what, message(), [_dated(_group, 100 + i, _t0 + 60)], message(edited: _t0 + 60, likes: 3), since: [_liked(_group, 100 + i, 3)]);
        expect((got.edited, got.reactions.single.count), (!got.event, 3), reason: what);
      }
    });

    test('its content said, from words to every kind and from every kind to words', () async {
      final kinds = _everyKind(1000).entries.toList();
      for (final (i, MapEntry(key: what, value: content)) in kinds.indexed) {
        for (final (id, before, after) in [(100 + i, _words('as it was'), content), (200 + i, content, _words('as it is'))]) {
          Json message(Json content, {int edited = 0, int likes = 2}) => _message(id, _group, from: _ann, at: i, content: content, edited: edited, seen: _seen(likes: likes));
          // What it said first, as it is shown: something that happened was not said, and has no earlier words.
          there.$2.say(_comes(message(before)));
          await settle();
          final first = held(there.$1, _group, id);
          await alike('$what (${id < 200 ? 'words to it' : 'it to words'})', message(before), [_reads(_group, id, after), _dated(_group, id, _t0 + 60)], message(after, edited: _t0 + 60, likes: 3),
              since: [_liked(_group, id, 3)], versions: first.event ? const [] : [first.text]);
        }
      }
    });

    test('its picture brought down since, its caption edited and then its date', () async {
      Json message(String caption, {int edited = 0}) => _message(10, _group, from: _ann, content: _picture(500, caption: caption, entities: [_at(0, 4)]), edited: edited);
      final got = await alike('a caption', message('@amy look'), [_reads(_group, 10, _picture(500, caption: '@amy, look here', entities: [_at(0, 4)])), _dated(_group, 10, _t0 + 60), _dated(_group, 10, _t0 + 90)],
          message('@amy, look here', edited: _t0 + 90),
          since: [_down(502, '/tg/photos/502.jpg')], versions: ['@amy look']);
      expect(got.media.single.path, '/tg/photos/502.jpg');
      expect(got.mentions, const [InboxMention(start: 0, length: 4, username: 'amy')]);
      // And brought down only after: the edited message takes it as any does.
      await alike('a video', _message(11, _group, from: _ann, content: _everyKind(1000)['a video']), [_dated(_group, 11, _t0 + 60)], _message(11, _group, from: _ann, content: _everyKind(1000)['a video'], edited: _t0 + 60));
      await both([_down(1020, '/tg/videos/1020.mp4'), _down(1021, '/tg/thumbnails/1021.jpg')]);
      expect((held(here.$1, _group, 11).media.single.path, held(here.$1, _group, 11).media.single.thumbPath), ('/tg/videos/1020.mp4', '/tg/thumbnails/1021.jpg'));
      expect(_all(held(here.$1, _group, 11)), _all(held(there.$1, _group, 11)));
    });

    test('a picture that goes by itself, gone', () async {
      final timed = {'self_destruct_type': {'@type': 'messageSelfDestructTypeTimer', 'self_destruct_time': 9}, 'self_destruct_in': 9.0};
      final got = await alike('gone', _message(10, _ann, from: _ann, content: _picture(500, caption: 'be quick'), more: timed), [_reads(_ann, 10, {'@type': 'messageExpiredPhoto'})],
          _message(10, _ann, from: _ann, content: {'@type': 'messageExpiredPhoto'}, more: timed),
          versions: ['be quick']);
      expect((got.text, got.media.length), ('Photo (no longer available)', 0));
      expect(here.$1.topicAccountFor('$_ann', '10'), isNull, reason: 'what goes by itself is followed in no topic, gone or not');
    });

    test('whoever wrote it renamed since, a person or a chat', () async {
      for (final (i, edits) in [
        [_dated(_group, 0, _t0 + 60)],
        [_reads(_group, 0, _words('other words')), _dated(_group, 0, _t0 + 60)],
      ].indexed) {
        final words = i == 0 ? 'hello' : 'other words', versions = i == 0 ? const <String>[] : ['hello'];
        List<Json> to(int id) => [for (final e in edits) {...e, 'message_id': id}];
        final person = await alike('a person', _message(10 + i, _group, from: _ann), to(10 + i), _message(10 + i, _group, from: _ann, content: _words(words), edited: _t0 + 60),
            since: [_tells(_user(_ann, first: 'Anna$i', last: 'Lee'))], versions: versions);
        expect((person.sender, person.senderId, person.text), ('Anna$i Lee', '$_ann', words));
        final chat = await alike('a chat', _message(20 + i, _group, as: _group), to(20 + i), _message(20 + i, _group, as: _group, content: _words(words), edited: _t0 + 60),
            since: [{'@type': 'updateChatTitle', 'chat_id': _group, 'title': 'Renamed $i'}], versions: versions);
        expect((chat.sender, chat.senderId, chat.text), ('Renamed $i', '', words));
      }
    });

    test('an answer, once what it answers was edited and its writer renamed', () async {
      await both([_comes(_message(5, _group, from: _bo, content: _words('at seven'))), _comes(_message(6, _group, from: _me, content: _words('mine')))]);
      for (final (i, (what, reply)) in [
        ('to a message here', _answering(_group, 5)),
        ('to some words of it', _answering(_group, 5, quote: 'at sev')),
        ('to one of this account\'s own', _answering(_group, 6)),
        ('to one not here', _answering(_group, 99)),
        ('to some words of one not here', _answering(_group, 99, quote: 'long ago')),
        ('to a story', {'@type': 'messageReplyToStory', 'story_poster_chat_id': _bo, 'story_id': 5}),
      ].indexed) {
        for (final (id, words, edits, versions) in [
          (100 + i, 'hello', [_dated(_group, 100 + i, _t0 + 60)], const <String>[]),
          (200 + i, 'hello you', [_reads(_group, 200 + i, _words('hello you')), _dated(_group, 200 + i, _t0 + 60)], const ['hello']),
        ]) {
          final got = await alike('$what (${id < 200 ? 'its date' : 'its words'})', _message(id, _group, from: _ann, reply: reply), edits, _message(id, _group, from: _ann, content: _words(words), reply: reply, edited: _t0 + 60),
              since: [_tells(_user(_bo, first: 'Bob$id')), _reads(_group, 5, _words('at $id'))], versions: versions);
          expect((got.replyTo, got.replyText, got.replySender),
              [('5', 'at $id', 'Bob$id'), ('5', 'at sev', 'Bob$id'), ('6', 'mine', 'You'), ('99', null, null), ('99', 'long ago', null), (null, null, null)][i], reason: what);
        }
      }
    });

    test('something that happened, said otherwise, with the names as they now are', () async {
      final added = _everyKind(0)['someone added']!, gift = _everyKind(0)['a gift']!;
      const renamed = {'@type': 'messageChatChangeTitle', 'title': 'Another'};
      for (final (i, (now, words)) in [(added, 'Bo added Ann'), (renamed, 'Bob renamed the group "Another"'), (gift, 'Bob sent a gift')].indexed) {
        // The first has its date alone said; the others say something else, once Bo is Bob.
        final got = await alike(words, _message(10 + i, _group, from: _bo, content: added), [if (i > 0) _reads(_group, 10 + i, now), _dated(_group, 10 + i, _t0 + 60)],
            _message(10 + i, _group, from: _bo, content: now, edited: _t0 + 60),
            since: [if (i > 0) _tells(_user(_bo, first: 'Bob'))]);
        expect((got.event, got.edited, got.versions.length, got.text), (true, false, 0, words));
      }
    });

    test('this account\'s own, still on its way or not', () async {
      const going = {'sending_state': {'@type': 'messageSendingStatePending', 'sending_id': 1}};
      for (final (i, more) in <Json>[going, {'sending_state': {'@type': 'messageSendingStateFailed', 'can_retry': true}}, const {}].indexed) {
        final id = 10 + i;
        final dated = await alike('date $i', _message(id, _ann, from: _me, more: more), [_dated(_ann, id, _t0 + 60)], _message(id, _ann, from: _me, edited: _t0 + 60, more: more));
        final read = await alike('words $i', _message(20 + i, _ann, from: _me, more: more), [_reads(_ann, 20 + i, _words('other'))], _message(20 + i, _ann, from: _me, content: _words('other'), more: more), versions: ['hello']);
        for (final m in [dated, read]) {
          expect((m.mine, m.state), (true, ['sending', 'failed', 'sent'][i]));
        }
      }
    });

    test('edited before it came, edited again, and an edit that Telegram takes back', () async {
      // The same words said again (a link's preview come): still edited, and nothing earlier to show.
      Json message(int id, {required int edited, String words = 'hello'}) => _message(id, _group, from: _ann, content: _words(words), edited: edited);
      await alike('the same words', message(10, edited: _t0 + 5), [_reads(_group, 10, _words('hello'))], message(10, edited: _t0 + 5));
      final twice = await alike('twice', message(11, edited: _t0 + 5), [_reads(_group, 11, _words('one')), _dated(_group, 11, _t0 + 6), _reads(_group, 11, _words('two')), _dated(_group, 11, _t0 + 7)], message(11, words: 'two', edited: _t0 + 7),
          versions: ['hello', 'one']);
      expect(twice.edited, isTrue);
      final back = await alike('taken back', message(12, edited: _t0 + 5), [_dated(_group, 12, 0)], message(12, edited: 0));
      expect(back.edited, isFalse);
      // Its words are remembered though the date is taken back.
      final said = await alike('taken back, its words kept', message(13, edited: 0), [_reads(_group, 13, _words('one')), _dated(_group, 13, _t0 + 6), _dated(_group, 13, 0)], message(13, words: 'one', edited: 0), versions: ['hello']);
      expect(said.edited, isTrue);
    });

    test('the same by its values', () async {
      final (tg, td) = here;
      final came = _message(10, _group, from: _ann, at: 7, content: _picture(500, caption: 'with @amy', entities: [_at(5, 4)]), seen: _seen(likes: 2), reply: _answering(_group, 5, quote: 'come along'));
      for (final e in [
        _comes(came),
        _liked(_group, 10, 3),
        _down(502, '/tg/photos/502.jpg'),
        _reads(_group, 10, _picture(500, caption: 'here with @amy', entities: [_at(10, 4)])),
        _tells(_user(_ann, first: 'Anna')),
        _dated(_group, 10, _t0 + 60),
      ]) {
        td.say(e);
      }
      await settle();
      expect(_all(held(tg, _group, 10)), {
        'id': '10', 'localId': null, 'text': 'here with @amy', 'date': DateTime.fromMillisecondsSinceEpoch((_t0 + 7) * 1000), 'mine': false,
        'sender': 'Anna', 'senderId': '$_ann', 'state': 'sent',
        'media': [('photo', 502, null, '/tg/photos/502.jpg', null, 60000, 1280, 960, 0, null, null)],
        'reactions': [('👍', 3, false)],
        'replyTo': '5', 'replyText': 'come along', 'replySender': null,
        'event': false, 'edited': true, 'versions': ['with @amy'],
        'mentions': const [InboxMention(start: 10, length: 4, username: 'amy')],
        'thread': (null, 0, 0, null, null, false, false), 'mentioned': false, 'pinned': false, 'cards': (0, false), 'via': null,
      });
    });

    test('one that is not here changes nothing', () async {
      final (tg, td) = here;
      td.say(_comes(_message(10, _group, from: _ann)));
      await settle();
      final was = held(tg, _group, 10);
      for (final e in [_reads(_group, 11, _words('x')), _dated(_group, 11, 5), _reads(_ann, 10, _words('x')), _dated(_ann, 10, 5)]) {
        td.say(e);
      }
      await settle();
      expect((held(tg, _group, 10), tg.messagesOf('$_group').length, tg.messagesOf('$_ann').length, tg.debugRaw.length), (was, 1, 0, 1));
    });

    test('followed in a topic after an edit as before it', () async {
      final (tg, td) = here;
      for (final (i, (field, followed)) in <(Json, bool)>[
        (const {}, true),
        ({'self_destruct_type': {'@type': 'messageSelfDestructTypeImmediately'}}, false),
        ({'self_destruct_in': 9.0}, false),
        ({'auto_delete_in': 9.0}, false),
        ({'ttl': 9}, false),
        ({'has_protected_content': true}, false),
      ].indexed) {
        for (final (id, edit) in [(100 + i, null), (200 + i, _reads(_group, 200 + i, _words('other'))), (300 + i, _dated(_group, 300 + i, _t0 + 60))]) {
          td.say(_comes(_message(id, _group, from: _ann, more: field)));
          if (edit != null) td.say(edit);
          await settle();
          expect(tg.topicAccountFor('$_group', '$id'), followed ? '$_me' : null, reason: '$field, message $id');
        }
      }
    });
  });

  group('tele22: what stays of a message that is gone', () {
    Json message(int id, {int chat = _group, Json more = const {}}) => _message(id, chat, from: _me, at: id, more: {'can_be_deleted_for_all_users': true, ...more});

    test('deleted, sent under its real id, gone with its chat, or with the account', () async {
      final (tg, td) = await signedIn();
      Future<List<InboxMessage>> come() async {
        for (var i = 0; i < 40; i++) {
          td.say(_comes(message(10 + i)));
        }
        await settle();
        expect(tg.messagesOf('$_group'), hasLength(40));
        return [...tg.messagesOf('$_group')];
      }

      final all = await come();
      int noted(Iterable<InboxMessage> gone) => gone.where((m) => tg.canDeleteForEveryone('$_group', m)).length;
      int kept(Iterable<InboxMessage> gone) => gone.where((m) => tg.debugRaw.containsKey('$_group/${m.id}')).length;
      expect((noted(all), kept(all)), (40, 40));
      // Ten deleted here, of which TDLib then says so too; ten elsewhere; ten sent.
      for (var i = 0; i < 10; i++) {
        await tg.deleteMessage('$_group', '${10 + i}', forEveryone: true);
      }
      perf('tele22', 'messages of TDLib\'s still kept once 10 are deleted here, before TDLib says so too', kept(all.take(10)), 'messages');
      expect((kept(all.take(10)), noted(all.take(10))), (0, 0));
      for (var i = 0; i < 20; i++) {
        td.say({'@type': 'updateDeleteMessages', 'chat_id': _group, 'message_ids': [10 + i], 'is_permanent': true, 'from_cache': false});
      }
      for (var i = 20; i < 30; i++) {
        td.say({'@type': 'updateMessageSendSucceeded', 'old_message_id': 10 + i, 'message': message(1000 + i)});
      }
      // Only forgotten by TDLib, not deleted: it stays as it is.
      td.say({'@type': 'updateDeleteMessages', 'chat_id': _group, 'message_ids': [49], 'is_permanent': false, 'from_cache': true});
      await settle();
      final gone = all.take(30);
      perf('tele22', 'messages gone, of 30 deleted or sent under their real id, still noted as ones to delete for everyone', noted(gone), 'messages');
      expect((kept(gone), noted(gone)), (0, 0));
      final still = [...tg.messagesOf('$_group')];
      expect((still.length, noted(still), kept(still)), (20, 20, 20), reason: 'those that are here have all they had');

      // Another chat, whose id begins as this one's does, keeps its own.
      const like = _group * 10 - 1;
      td.say(_comes(message(10, chat: like)));
      await settle();
      await tg.deleteChat('$_group');
      perf('tele22', 'messages gone with their chat, of 20, still noted as ones to delete for everyone', noted(still), 'messages');
      expect((tg.messagesOf('$_group').length, kept([...all, ...still]), noted([...all, ...still])), (0, 0, 0));
      expect((tg.canDeleteForEveryone('$like', tg.messagesOf('$like').single), tg.debugRaw.keys.join()), (true, '$like/10'));

      final again = await come();
      expect((noted(again), kept(again)), (40, 40), reason: 'the chat back, and its messages');
      await tg.signOut();
      perf('tele22', 'messages of an account signed out of, of 40, still noted as ones to delete for everyone', noted(again), 'messages');
      expect((tg.debugRaw.length, noted(again)), (0, 0));
    });

    test('not sent, or not to be deleted: here, so with all it had', () async {
      const refused = {'@type': 'error', 'code': 400, 'message': 'Message can\'t be deleted'};
      final (tg, td) = await signedIn(answers: (r) => '${r['message_ids']}' == '[11]' || r['@type'] == 'deleteChatHistory' ? refused : null);
      td.say(_comes(message(10, more: const {'sending_state': {'@type': 'messageSendingStatePending', 'sending_id': 1}})));
      td.say(_comes(message(11)));
      td.say({'@type': 'updateMessageSendFailed', 'old_message_id': 10, 'message': message(12), 'error': {'@type': 'error', 'code': 400, 'message': 'PEER_FLOOD'}});
      await settle();
      expect(held(tg, _group, 10).state, 'failed');
      await tg.deleteMessage('$_group', '11');
      await tg.deleteChat('$_group');
      for (final id in [10, 11]) {
        expect((tg.canDeleteForEveryone('$_group', held(tg, _group, id)), tg.topicAccountFor('$_group', '$id')), (true, '$_me'), reason: 'message $id');
      }
      // The one not sent can still be deleted, and edited while it is here.
      td.say(_reads(_group, 11, _words('other words')));
      await settle();
      expect((held(tg, _group, 11).text, held(tg, _group, 11).versions.single), ('other words', 'hello'));
      await tg.deleteMessage('$_group', '10');
      expect((tg.messagesOf('$_group').single.id, tg.topicAccountFor('$_group', '11')), ('11', '$_me'));
    });
  });

  group('tele21: what stays of each person', () {
    /// A Telegram that answers with these people where they are asked for, their bios, and the emoji of an emoji status.
    Future<(Telegram, FakeTd)> knowing(List<Json> people, {Json? Function(Json r)? answers}) => signedIn(
        answers: (r) => answers?.call(r) ?? switch (r['@type']) {
              'getUser' => people.where((u) => u['id'] == r['user_id']).firstOrNull ?? {'@type': 'error', 'code': 404, 'message': 'User not found'},
              'getUserFullInfo' => {'@type': 'userFullInfo', 'bio': {'text': 'Climber.'}, 'bot_info': {'short_description': 'Forecasts'}},
              'getCustomEmojiStickers' => {'@type': 'stickers', 'stickers': [{'emoji': '🎄${(r['custom_emoji_ids'] as List).single}'}]},
              'downloadFile' when r['synchronous'] == true => _file(r['file_id']! as int, path: '/tg/profile_photos/${r['file_id']}.jpg'),
              _ => null,
            });
    List<Object?> card(InboxProfile? p) => [p?.network, p?.id, p?.name, p?.username, p?.bio, p?.status, p?.avatar, p?.number, p?.bot, p?.seen];
    int asked(FakeTd td, String type) => td.types.where((t) => t == type).length;

    /// However each person came, none is kept whole: neither what is read of them nowhere here nor the rest of their
    /// picture.
    void trimmed(Telegram tg) {
      expect(tg.debugPeople.values.expand((u) => u.keys), isNot(contains('language_code')));
      expect(tg.debugPeople.values.expand((u) => (u['profile_photo'] as Json? ?? const {}).keys), everyElement('small'));
    }

    test('1,000 people with a picture', () async {
      final (tg, td) = await signedIn();
      for (var i = 0; i < 1000; i++) {
        td.say(_tells(_user(5001 + i, first: 'Person $i', last: 'Of the crowd', names: ['person_$i'], photo: 100000 + i * 10)));
      }
      await settle();
      double each() => _bytes([for (var i = 0; i < 1000; i++) tg.debugPeople[5001 + i]]) / 1000;
      perf('tele21', 'TDLib\'s JSON that stays of each of 1,000 people with a picture', each(), 'bytes');
      expect(each(), lessThan(450));
      for (var i = 0; i < 1000; i++) {
        td.say(_down(100000 + i * 10, '/tg/profile_photos/$i.jpg'));
      }
      await settle();
      perf('tele21', 'TDLib\'s JSON that stays of each of them once their picture has come down', each(), 'bytes');
      expect(each(), lessThan(450));
      expect([for (var i = 0; i < 1000; i++) tg.faceOf('${5001 + i}')], [for (var i = 0; i < 1000; i++) '/tg/profile_photos/$i.jpg']);
    });

    test('100 updates of someone in what nothing here reads', () async {
      final (tg, td) = await signedIn();
      expect(tg.chats, hasLength(2));
      final row = tg.chatById('$_ann')!;
      var told = 0;
      tg.addListener(() => told++);
      Telegram.debugRows = 0;
      for (var i = 0; i < 100; i++) {
        td.say(_tells(_user(_ann, first: 'Ann', more: switch (i % 5) {
          0 => {'accent_color_id': 100 + i},
          1 => {'is_premium': true},
          2 => {'paid_message_star_count': i},
          3 => {'restricts_new_chats': true, 'is_close_friend': true},
          _ => {'language_code': 'en-$i'},
        })));
        await settle();
        tg.chats;
      }
      perf('tele21', 'tellings of the whole network for 100 updates of a person in what is read nowhere here (colours, premium, stars)', told, 'notifications');
      perf('tele21', 'chats\' rows made for them, the list read after each', Telegram.debugRows, 'rows');
      expect((told, Telegram.debugRows), (0, 0));
      final now = tg.chatById('$_ann')!;
      expect((now.title, now.stranger, now.flag, now.service, now.avatar), (row.title, row.stranger, row.flag, row.service, row.avatar));
    });

    test('each thing the list shows of someone is told as it changes', () async {
      final (tg, td) = await signedIn();
      var told = 0;
      tg.addListener(() => told++);
      InboxChat row() => tg.chatById('$_ann')!;
      InboxContact contact() => tg.contacts.single;
      Json scam(String field) => {'verification_status': {'@type': 'verificationStatus', 'is_verified': false, 'is_scam': false, 'is_fake': false, field: true}};
      Json lee({String phone = '15551230001', int? photo, String path = '', String type = 'userTypeRegular'}) => _user(_ann, first: 'Anna', last: 'Lee', names: ['anna'], phone: phone, contact: true, photo: photo, path: path, type: type);
      for (final (what, user, there) in <(String, Json, bool Function())>[
        ('a scam, as TDLib says it', _user(_ann, first: 'Ann', more: scam('is_scam')), () => row().flag == 'Telegram marks this account as a scam'),
        ('a fake, as TDLib says it', _user(_ann, first: 'Ann', more: scam('is_fake')), () => row().flag == 'Telegram marks this account as a fake'),
        ('a scam, as it said it before', _user(_ann, first: 'Ann', more: const {'is_scam': true}), () => row().flag == 'Telegram marks this account as a scam'),
        ('a fake, as it said it before', _user(_ann, first: 'Ann', more: const {'is_fake': true}), () => row().flag == 'Telegram marks this account as a fake'),
        ('neither', _user(_ann, first: 'Ann'), () => row().flag == null && row().stranger && tg.contacts.isEmpty),
        ('a contact', _user(_ann, first: 'Ann', contact: true), () => !row().stranger && contact().name == 'Ann'),
        ('another name', _user(_ann, first: 'Anna', contact: true), () => contact().name == 'Anna'),
        ('a last name', _user(_ann, first: 'Anna', last: 'Lee', contact: true), () => contact().name == 'Anna Lee' && tg.directContact(row())!.handle == null),
        ('a username', lee(phone: ''), () => tg.directContact(row())!.handle == '@anna' && contact().handle == '@anna' && contact().number == null),
        ('a number', lee(), () => tg.directContact(row())!.number == '+15551230001' && contact().number == '+15551230001'),
        ('a picture', lee(photo: 700), () => tg.faceOf('$_ann') == null && contact().avatar == null && td.sent.last['file_id'] == 700),
        ('it brought down', lee(photo: 700, path: '/tg/700.jpg'), () => tg.faceOf('$_ann') == '/tg/700.jpg' && contact().avatar == '/tg/700.jpg'),
        ('another picture', lee(photo: 710), () => tg.faceOf('$_ann') == null && td.sent.last['file_id'] == 710),
        ('none', lee(), () => tg.faceOf('$_ann') == null && contact().avatar == null),
        ('a bot', lee(type: 'userTypeBot'), () => row().service && tg.contacts.isEmpty),
      ]) {
        told = 0;
        td.say(_tells(user));
        await settle();
        expect((told, there()), (1, true), reason: what);
        // The same said again, but for when they were on: told to nobody.
        td.say(_tells({...user, 'status': {'@type': 'userStatusOffline', 'was_online': _t0}}));
        await settle();
        expect((told, there()), (1, true), reason: '$what, said again');
      }
    });

    test('said again once their picture has come down, whoever asked for it: told to nobody', () async {
      final people = [_user(_ann, first: 'Ann', photo: 700), _user(_bo, first: 'Bo', photo: 710)];
      final (tg, td) = await knowing(people);
      people.map(_tells).forEach(td.say);
      await settle();
      // Ann's face is asked for by the list and comes down; Bo's is asked for, and waited for, by his card.
      expect((tg.faceOf('$_ann'), td.sent.last['file_id']), (null, 700));
      td.say(_down(700, '/tg/profile_photos/700.jpg'));
      expect((await tg.profileOf(user: '$_bo'))!.avatar, '/tg/profile_photos/710.jpg');
      await settle();
      expect((tg.faceOf('$_ann'), tg.faceOf('$_bo')), ('/tg/profile_photos/700.jpg', '/tg/profile_photos/710.jpg'));
      var told = 0;
      tg.addListener(() => told++);
      td.say(_down(700, '/tg/profile_photos/700.jpg'));
      td.say(_tells(_user(_ann, first: 'Ann', photo: 700, path: '/tg/profile_photos/700.jpg')));
      await settle();
      expect(told, 0);
      td.say(_tells(_user(_bo, first: 'Bo', photo: 710, path: '/tg/profile_photos/710.jpg')));
      await settle();
      perf('tele21', 'tellings of the whole network for a person said again once their picture came down for their card', told, 'notifications');
      expect(told, 0);
      expect((tg.faceOf('$_ann'), tg.faceOf('$_bo')), ('/tg/profile_photos/700.jpg', '/tg/profile_photos/710.jpg'));
    });

    test('the card of someone known already, and of someone asked for', () async {
      const online = {'@type': 'userStatusOnline', 'expires': _t0 * 2}, week = {'@type': 'userStatusLastWeek', 'by_my_privacy_settings': false};
      final people = [
        _user(11, first: 'Jo', last: 'Park', names: ['jopark', 'jo2'], phone: '1 555 000 1111', status: online, photo: 720, more: _wears('5368')),
        _user(12, first: 'Kim', names: ['kim'], status: week, photo: 730, path: '/tg/profile_photos/kim.jpg', more: _wore('5369')),
        _user(13, first: 'Weather', type: 'userTypeBot', status: const {'@type': 'userStatusEmpty'}),
        _user(14, first: 'Lee', status: week, more: const {'emoji_status': {'@type': 'emojiStatus', 'type': {'@type': 'emojiStatusTypeUpgradedGift', 'upgraded_gift_id': '1', 'model_custom_emoji_id': '5370'}, 'expiration_date': 0}}),
      ];
      final cards = [
        ['telegram', '11', 'Jo Park', 'jopark', 'Climber.', '🎄5368', '/tg/profile_photos/720.jpg', '+15550001111', false, 'online'],
        ['telegram', '12', 'Kim', 'kim', 'Climber.', '🎄5369', '/tg/profile_photos/kim.jpg', '', false, 'last seen within a week'],
        ['telegram', '13', 'Weather', '', 'Climber.', '', null, '', true, ''],
        ['telegram', '14', 'Lee', '', 'Climber.', '', null, '', false, 'last seen within a week'],
      ];
      // Told of by TDLib before: asked for by no card.
      final (known, said) = await knowing(people);
      people.map(_tells).forEach(said.say);
      await settle();
      expect([for (final u in people) card(await known.profileOf(user: '${u['id']}'))], cards);
      expect(asked(said, 'getUser'), 0);
      // Not told of: asked for once, by the card or by a group's drawer before it, and then known.
      final (tg, td) = await knowing(people,
          answers: (r) => switch (r['@type']) {
                'getChat' => _chat(_group, 'The group', {'@type': 'chatTypeBasicGroup', 'basic_group_id': 1}),
                'getBasicGroupFullInfo' => {'@type': 'basicGroupFullInfo', 'members': [for (final id in [12, 11, 14]) {'member_id': {'@type': 'messageSenderUser', 'user_id': id}, 'status': {'@type': 'chatMemberStatusMember'}}]},
                _ => null,
              });
      expect(card(await tg.profileOf(user: '11')), cards.first);
      expect(asked(td, 'getUser'), 1);
      expect([for (final p in (await tg.groupDetails('$_group'))!.people) (p.id, p.name, p.number)], [('12', 'Kim', null), ('11', 'Jo Park', '+1 555 000 1111'), ('14', 'Lee', null)]);
      expect(asked(td, 'getUser'), 3, reason: 'those not known yet');
      expect([for (final u in people) card(await tg.profileOf(user: '${u['id']}'))], cards);
      expect([for (final u in people) tg.faceOf('${u['id']}')], ['/tg/profile_photos/720.jpg', '/tg/profile_photos/kim.jpg', null, null]);
      expect(asked(td, 'getUser'), 4);
      trimmed(tg);
    });

    test('a search finds someone known already, and asks for the rest', () async {
      final people = [_user(11, first: 'Jo', last: 'Park', names: ['jopark']), _user(12, first: 'Jo', last: 'Bot', type: 'userTypeBot'), _user(13, first: 'Jo', last: 'Ann', names: ['joann'])];
      final (tg, td) = await knowing(people, answers: (r) => r['@type'] == 'searchPublicChats' ? {'@type': 'chats', 'chat_ids': [11, 12, 13]} : null);
      people.take(2).map(_tells).forEach(td.say);
      await settle();
      expect([for (final c in await tg.lookupPeople('@jop')) (c.id, c.name, c.handle, c.fromLookup)], [('11', 'Jo Park', '@jopark', true), ('13', 'Jo Ann', '@joann', true)]);
      expect(asked(td, 'getUser'), 1, reason: 'the third alone');
    });

    test('the contacts, told of or asked for', () async {
      final people = [
        _user(11, first: 'Jo', last: 'Park', names: ['jopark'], phone: '15551230001', contact: true, photo: 720, path: '/tg/profile_photos/720.jpg'),
        _user(12, first: '', names: ['kim'], contact: true, photo: 730),
      ];
      final (tg, td) = await knowing(people, answers: (r) => r['@type'] == 'getContacts' ? {'@type': 'users', 'user_ids': [11, 12]} : null);
      List<Object?> all() => [for (final c in tg.contacts) (c.network, c.id, c.name, c.number, c.avatar, c.handle)];
      const there = [('telegram', '12', '@kim', null, null, '@kim'), ('telegram', '11', 'Jo Park', '+15551230001', '/tg/profile_photos/720.jpg', '@jopark')];
      expect(all(), there);
      expect(asked(td, 'getUser'), 2);
      trimmed(tg);
      expect(td.sent.where((r) => r['@type'] == 'downloadFile').map((r) => r['file_id']), [730], reason: 'the picture not here yet, once');
      people.map(_tells).forEach(td.say);
      await settle();
      expect(all(), there);
      td.say(_down(730, '/tg/profile_photos/730.jpg'));
      await settle();
      expect(tg.contacts.first.avatar, '/tg/profile_photos/730.jpg');
    });
  });
}
