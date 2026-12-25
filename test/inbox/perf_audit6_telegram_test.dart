// A loaded machine takes its time over 200 chats; a test cut short would go on counting under the ones after it.
@Timeout(Duration(minutes: 10))
library;

import 'dart:collection';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/alerts.dart';
import 'package:ghost_messaging/inbox/human_check.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/telegram.dart';

import 'inbox_telegram_test.dart' show FakeTd, settle;

/// The sixth performance audit, batch "telegram" (lib/inbox/telegram.dart): what one thing TDLib says costs, in tellings
/// of the listeners, in chats' rows made, and in what is kept of it. Each measurement prints
/// `PERF|<finding>|<what>|<number>|<unit>`.
void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

typedef Json = Map<String, Object?>;

// --- what TDLib says, with the fields its JSON carries (td_api.tl), those nothing here reads too, so what is compared
// and what is kept is the size it is in the app ---------------------------------------------------------------------------

/// A minute of 2026-12-21, in seconds as Telegram dates things.
const _t0 = 1766300000;

/// A file: whole on this device where [path] is given, else with [got] bytes of it come.
Json _file(int id, {String path = '', int got = 0}) => {
      '@type': 'file',
      'id': id,
      'size': 84211,
      'expected_size': 84211,
      'local': {
        '@type': 'localFile', 'path': path, 'can_be_downloaded': true, 'can_be_deleted': path.isNotEmpty, 'is_downloading_active': path.isEmpty && got > 0,
        'is_downloading_completed': path.isNotEmpty, 'download_offset': 0, 'downloaded_prefix_size': got, 'downloaded_size': got,
      },
      'remote': {'@type': 'remoteFile', 'id': 'AgACAgQAAx0EbqKpZQACAxhpR3Zb$id', 'unique_id': 'AQADb7gxG7$id', 'is_uploading_active': false, 'is_uploading_completed': true, 'uploaded_size': 84211},
    };

Json _recently() => {'@type': 'userStatusRecently', 'by_my_privacy_settings': false};

Json _user(int id, {String? name, bool contact = false, bool bot = false, bool scam = false, Json? status, int? photo, String path = ''}) => {
      '@type': 'user',
      'id': id,
      'first_name': name ?? 'Person',
      'last_name': name == null ? '$id' : '',
      'usernames': {'@type': 'usernames', 'active_usernames': ['person$id'], 'disabled_usernames': <Object?>[], 'editable_username': 'person$id'},
      'phone_number': '',
      'status': status ?? _recently(),
      if (photo != null) 'profile_photo': {'@type': 'profilePhoto', 'id': '${photo}00', 'small': _file(photo, path: path), 'big': _file(photo + 1), 'has_animation': false, 'is_personal': false},
      'accent_color_id': 3,
      'background_custom_emoji_id': '0',
      'profile_accent_color_id': -1,
      'profile_background_custom_emoji_id': '0',
      'is_contact': contact,
      'is_mutual_contact': contact,
      'is_close_friend': false,
      if (scam) 'verification_status': {'@type': 'verificationStatus', 'is_verified': false, 'is_scam': true, 'is_fake': false, 'bot_verification_icon_custom_emoji_id': '0'},
      'is_premium': false,
      'is_support': false,
      'restricts_new_chats': false,
      'paid_message_star_count': 0,
      'have_access': true,
      'type': {'@type': bot ? 'userTypeBot' : 'userTypeRegular'},
      'language_code': '',
      'added_to_attachment_menu': false,
    };

Json _words(String text) => {'@type': 'messageText', 'text': {'@type': 'formattedText', 'text': text, 'entities': <Object?>[]}};

Json _picture(int file, {String path = ''}) => {
      '@type': 'messagePhoto',
      'photo': {
        '@type': 'photo',
        'has_stickers': false,
        'sizes': [
          {'@type': 'photoSize', 'type': 'm', 'photo': _file(file + 1), 'width': 320, 'height': 240, 'progressive_sizes': <Object?>[]},
          {'@type': 'photoSize', 'type': 'x', 'photo': _file(file, path: path), 'width': 800, 'height': 600, 'progressive_sizes': <Object?>[]},
        ],
      },
      'caption': {'@type': 'formattedText', 'text': '', 'entities': <Object?>[]},
      'show_caption_above_media': false,
      'has_spoiler': false,
      'is_secret': false,
    };

/// A message's reactions and views.
Json _seen({int likes = 0, int views = 0}) => {
      '@type': 'messageInteractionInfo',
      'view_count': views,
      'forward_count': 0,
      'reactions': {
        '@type': 'messageReactions',
        'reactions': [
          if (likes > 0) {'@type': 'messageReaction', 'type': {'@type': 'reactionTypeEmoji', 'emoji': '👍'}, 'total_count': likes, 'is_chosen': false, 'recent_sender_ids': <Object?>[]},
        ],
        'are_tags': false, 'paid_reactors': <Object?>[], 'can_get_added_reactions': true,
      },
    };

/// The message [id] of [chat], written by [from] (0: this account's own, posted by [chat] itself where null), [at]
/// seconds after [_t0].
Json _message(int id, int chat, {int? from, String text = 'hello', int at = 0, Json? content, Json? seen}) => {
      '@type': 'message',
      'id': id,
      'sender_id': from == null ? {'@type': 'messageSenderChat', 'chat_id': chat} : {'@type': 'messageSenderUser', 'user_id': from == 0 ? 1 : from},
      'chat_id': chat,
      'is_outgoing': from == 0,
      'is_pinned': false,
      'is_from_offline': false,
      'can_be_saved': true,
      'has_timestamped_media': true,
      'is_channel_post': from == null,
      'is_paid_star_suggested_post': false,
      'is_paid_ton_suggested_post': false,
      'contains_unread_mention': false,
      'date': _t0 + at,
      'edit_date': 0,
      'interaction_info': ?seen,
      'unread_reactions': <Object?>[],
      'self_destruct_in': 0.0,
      'auto_delete_in': 0.0,
      'via_bot_user_id': 0,
      'sender_business_bot_user_id': 0,
      'sender_boost_count': 0,
      'paid_message_star_count': 0,
      'author_signature': '',
      'media_album_id': '0',
      'effect_id': '0',
      'summary_language_code': '',
      'content': content ?? _words(text),
    };

const _main = 'chatListMain', _archive = 'chatListArchive';

Json _place(int order, {String list = _main, bool pinned = false}) => {
      '@type': 'chatPosition',
      'list': {'@type': list, if (list == 'chatListFolder') 'chat_folder_id': 2},
      'order': '$order',
      'is_pinned': pinned,
    };

Json _settings({int mute = 0}) => {
      '@type': 'chatNotificationSettings', 'use_default_mute_for': mute == 0, 'mute_for': mute, 'use_default_sound': true, 'sound_id': '0', 'use_default_show_preview': true,
      'show_preview': true, 'use_default_mute_stories': true, 'mute_stories': false, 'use_default_story_sound': true, 'story_sound_id': '0', 'use_default_show_story_poster': true,
      'show_story_poster': true, 'use_default_disable_pinned_message_notifications': true, 'disable_pinned_message_notifications': false,
      'use_default_disable_mention_notifications': true, 'disable_mention_notifications': false,
    };

Json _photoOf(int file, {String path = ''}) => {'@type': 'chatPhotoInfo', 'small': _file(file, path: path), 'big': _file(file + 1), 'has_animation': false, 'is_personal': false};

Json _private(int user) => {'@type': 'chatTypePrivate', 'user_id': user};
Json _group(int id) => {'@type': 'chatTypeSupergroup', 'supergroup_id': id.abs(), 'is_channel': false};
Json _channel(int id) => {'@type': 'chatTypeSupergroup', 'supergroup_id': id.abs(), 'is_channel': true};

Json _chat(int id, String title, Json type, {Json? last, List<Json> places = const [], int unread = 0, int? photo}) => {
      '@type': 'chat',
      'id': id,
      'type': type,
      'title': title,
      if (photo != null) 'photo': _photoOf(photo),
      'accent_color_id': 3,
      'background_custom_emoji_id': '0',
      'profile_accent_color_id': -1,
      'profile_background_custom_emoji_id': '0',
      'permissions': {
        '@type': 'chatPermissions', 'can_send_basic_messages': true, 'can_send_audios': true, 'can_send_documents': true, 'can_send_photos': true, 'can_send_videos': true,
        'can_send_video_notes': true, 'can_send_voice_notes': true, 'can_send_polls': true, 'can_send_other_messages': true, 'can_add_link_previews': true, 'can_change_info': false,
        'can_invite_users': true, 'can_pin_messages': false, 'can_create_topics': false,
      },
      'last_message': ?last,
      'positions': places,
      'chat_lists': <Object?>[],
      'has_protected_content': false,
      'is_translatable': false,
      'is_marked_as_unread': false,
      'view_as_topics': false,
      'has_scheduled_messages': false,
      'can_be_deleted_only_for_self': true,
      'can_be_deleted_for_all_users': false,
      'can_be_reported': false,
      'default_disable_notification': false,
      'unread_count': unread,
      'last_read_inbox_message_id': 0,
      'last_read_outbox_message_id': 0,
      'unread_mention_count': 0,
      'unread_reaction_count': 0,
      'notification_settings': _settings(),
      'available_reactions': {'@type': 'chatAvailableReactionsAll', 'max_reaction_count': 11},
      'message_auto_delete_time': 0,
      'reply_markup_message_id': 0,
      'client_data': '',
    };

/// One message come in, as TDLib tells of it: the message, the chat's last message with its places, and its count.
List<Json> _incoming(int chat, int id, {int? from, required int at, required int unread, String text = 'hello', Json? content}) => [
      {'@type': 'updateNewMessage', 'message': _message(id, chat, from: from, at: at, text: text, content: content)},
      {'@type': 'updateChatLastMessage', 'chat_id': chat, 'last_message': _message(id, chat, from: from, at: at, text: text, content: content), 'positions': [_place(_t0 * 4 + at)]},
      {'@type': 'updateChatReadInbox', 'chat_id': chat, 'last_read_inbox_message_id': id - 1, 'unread_count': unread},
    ];

// The ids: a person's chat has their own id, as Telegram has it; groups and channels are below zero.
int _person(int i) => 1001 + i;
int _groupAt(int i) => -(2001 + i);
int _archivedAt(int i) => -(3001 + i);
int _channelAt(int i) => -(1000000000001 + i);

/// What TDLib says as an account's chats come: the people, then each chat, then its last message with its place.
Iterable<Json> _arriving({int people = 120, int groups = 80, int archived = 0, int channels = 0}) sync* {
  var n = 0;
  Iterable<Json> chat(int id, String title, Json type, {int? from, String list = _main}) sync* {
    final at = n++ * 60;
    yield {'@type': 'updateNewChat', 'chat': _chat(id, title, type)};
    yield {'@type': 'updateChatLastMessage', 'chat_id': id, 'last_message': _message(1, id, from: from, at: at, text: 'the last of $title'), 'positions': [_place(_t0 * 4 + at, list: list)]};
  }

  for (var i = 0; i < people; i++) {
    yield {'@type': 'updateUser', 'user': _user(_person(i), contact: i.isEven)};
    yield* chat(_person(i), 'Person ${_person(i)}', _private(_person(i)), from: _person(i));
  }
  for (var i = 0; i < groups; i++) {
    yield* chat(_groupAt(i), 'Group $i', _group(_groupAt(i)), from: _person(i % (people == 0 ? 1 : people)));
  }
  for (var i = 0; i < archived; i++) {
    yield* chat(_archivedAt(i), 'Old group $i', _group(_archivedAt(i)), from: _person(0), list: _archive);
  }
  for (var i = 0; i < channels; i++) {
    yield* chat(_channelAt(i), 'Channel $i', _channel(_channelAt(i)));
  }
}

/// A message that notes which of its fields are read.
class _Read extends MapView<String, Object?> {
  _Read(super.map);
  final read = <String>{};

  @override
  Object? operator [](Object? key) {
    read.add('$key');
    return super[key];
  }

  @override
  Map<K, V> cast<K, V>() => Map.castFrom<String, Object?, K, V>(this);
}

/// Everything a row says, to be compared.
Object _shown(InboxChat c) => (c.id, c.title, c.date, c.snippet, c.unread, c.group, c.lastFromMe, c.avatar, c.pinned, c.stranger, c.cold, c.flag, c.muted, c.service);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    dir = Directory.systemTemp.createTempSync('perf-audit6-telegram');
  });
  tearDown(() {
    HumanCheck.instance = null;
    InboxNetwork.holding = null;
    dir.deleteSync(recursive: true);
  });

  /// Telegram signed in, TDLib stood in for, with these chats come and read once.
  Future<(Telegram, FakeTd)> signedIn({int people = 120, int groups = 80, int archived = 0, int channels = 0}) async {
    final td = FakeTd();
    td.answer = (r) => switch (r['@type']) {
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Matt'},
          'loadChats' => {'@type': 'error', 'code': 404, 'message': 'Not Found'},
          _ => {'@type': 'ok'},
        };
    final tg = Telegram(apiId: 1, apiHash: 'h', folder: dir.path, transport: () async => td)..listStore = AppState();
    addTearDown(tg.dispose);
    await tg.start(AppState());
    await tg.begin();
    td.auth('authorizationStateReady');
    for (var i = 0; i < 8; i++) {
      await settle();
    }
    expect(tg.state, InboxState.ready);
    _arriving(people: people, groups: groups, archived: archived, channels: channels).forEach(td.say);
    await settle();
    expect(tg.chats, hasLength(people + groups));
    expect(tg.archivedChats, hasLength(archived));
    return (tg, td);
  }

  /// The notifications and the Human check watching [tg], as the app has them: what was told, by its key.
  List<InboxAlert> watched(Telegram tg) {
    final kept = <String, String>{}, told = <InboxAlert>[];
    final inbox = Inbox.of([tg]);
    HumanCheck.instance = HumanCheck(choices: () => const HumanCheckChoices(networks: {'telegram'}), read: (k) => kept[k] ?? '', write: (k, v) => kept[k] = v, now: () => DateTime.fromMillisecondsSinceEpoch(_t0 * 1000 + 40000000))
      ..watch(inbox);
    InboxAlerts(notify: told.add, cancel: (_) {}, keepAlive: (_) {}, inFront: () => false, now: () => DateTime.fromMillisecondsSinceEpoch(_t0 * 1000 + 40000000)).watch(inbox);
    return told;
  }

  /// Later than everything there as [watched] begins, so it is news.
  const soon = 50000;

  void counted() => Telegram.debugRows = Telegram.debugLists = Telegram.debugFileLooks = 0;

  group('tg1: how often the listeners are told', () {
    test('100 messages come in, three things said of each', () async {
      final (tg, td) = await signedIn();
      var told = 0;
      tg.addListener(() => told++);
      for (var i = 0; i < 100; i++) {
        for (final e in _incoming(_person(i), 10, from: _person(i), at: soon + i, unread: 1)) {
          td.say(e);
          await settle();
        }
      }
      perf('tg1', 'tellings of the whole network for 100 messages come in, each said by TDLib in 3 updates', told, 'notifications');
      expect(told, 300, reason: 'once for each update: the last message and its place were told of apart');
      expect(tg.chats.first.id, '${_person(99)}');
      expect(tg.unreadChats, 100);
    });

    test('what says only what is held already, 100 times each', () async {
      final (tg, td) = await signedIn();
      final who = _person(3), last = _message(7, _person(3), from: _person(3), at: soon, text: 'one with a picture', content: _picture(501));
      // First the state itself, each a change: its photo, a message with a picture, its place, and the rest.
      final person = _user(who, contact: false, photo: 700, status: {'@type': 'userStatusOnline', 'expires': _t0 + 300});
      for (final e in <Json>[
        {'@type': 'updateUser', 'user': person},
        {'@type': 'updateChatPhoto', 'chat_id': who, 'photo': _photoOf(700)},
        {'@type': 'updateNewMessage', 'message': last},
        {'@type': 'updateChatLastMessage', 'chat_id': who, 'last_message': last, 'positions': [_place(_t0 * 4 + soon, pinned: true)]},
        {'@type': 'updateChatReadInbox', 'chat_id': who, 'last_read_inbox_message_id': 6, 'unread_count': 1},
        {'@type': 'updateChatActionBar', 'chat_id': who, 'action_bar': {'@type': 'chatActionBarReportAddBlock', 'can_unarchive': false}},
        {'@type': 'updateChatNotificationSettings', 'chat_id': who, 'notification_settings': _settings(mute: 3600)},
        {'@type': 'updateMessageInteractionInfo', 'chat_id': who, 'message_id': 7, 'interaction_info': _seen(likes: 2, views: 1)},
        {'@type': 'updateFile', 'file': _file(501, path: '/tg/photos/501.jpg')},
        {'@type': 'updateFile', 'file': _file(700, path: '/tg/photos/700.jpg')},
      ]) {
        td.say(e);
        await settle();
      }
      // Then the same said again: afresh each time, as TDLib's JSON is read afresh.
      final again = <String, Json Function(int i)>{
        'updateChatReadInbox, the count held': (i) => {'@type': 'updateChatReadInbox', 'chat_id': who, 'last_read_inbox_message_id': 6 + i, 'unread_count': 1},
        'updateChatPosition, the place held': (i) => {'@type': 'updateChatPosition', 'chat_id': who, 'position': _place(_t0 * 4 + soon, pinned: true)},
        'updateChatPosition, in a folder': (i) => {'@type': 'updateChatPosition', 'chat_id': who, 'position': _place(_t0 * 4 + i, list: 'chatListFolder')},
        'updateChatLastMessage, the message and place held': (i) => {'@type': 'updateChatLastMessage', 'chat_id': who, 'last_message': _message(7, who, from: who, at: soon, content: _picture(501)), 'positions': [_place(_t0 * 4 + soon, pinned: true)]},
        'updateChatLastMessage, the message held with one view more': (i) => {'@type': 'updateChatLastMessage', 'chat_id': who, 'last_message': _message(7, who, from: who, at: soon, content: _picture(501), seen: _seen(likes: 2, views: 2 + i)), 'positions': [_place(_t0 * 4 + soon, pinned: true)]},
        'updateChatTitle, the title held': (i) => {'@type': 'updateChatTitle', 'chat_id': who, 'title': 'Person $who'},
        'updateChatPhoto, the photo held': (i) => {'@type': 'updateChatPhoto', 'chat_id': who, 'photo': _photoOf(700, path: '/tg/photos/700.jpg')},
        'updateChatActionBar, the bar held': (i) => {'@type': 'updateChatActionBar', 'chat_id': who, 'action_bar': {'@type': 'chatActionBarReportAddBlock', 'can_unarchive': false}},
        'updateChatNotificationSettings, the settings held': (i) => {'@type': 'updateChatNotificationSettings', 'chat_id': who, 'notification_settings': _settings(mute: 3600)},
        'updateChatMessageAutoDeleteTime, the time held': (i) => {'@type': 'updateChatMessageAutoDeleteTime', 'chat_id': who, 'message_auto_delete_time': 0},
        'updateChatHasProtectedContent, as held': (i) => {'@type': 'updateChatHasProtectedContent', 'chat_id': who, 'has_protected_content': false},
        'updateUser, as known': (i) => {'@type': 'updateUser', 'user': _user(who, contact: false, photo: 700, path: '/tg/photos/700.jpg', status: {'@type': 'userStatusOnline', 'expires': _t0 + 300})},
        'updateUser, as known but for when they were on': (i) => {'@type': 'updateUser', 'user': _user(who, contact: false, photo: 700, path: '/tg/photos/700.jpg', status: {'@type': 'userStatusOffline', 'was_online': _t0 + i})},
        'updateUserStatus, online already': (i) => {'@type': 'updateUserStatus', 'user_id': who, 'status': {'@type': 'userStatusOnline', 'expires': _t0 + 300 + i}},
        'updateMessageInteractionInfo, the reactions held with one view more': (i) => {'@type': 'updateMessageInteractionInfo', 'chat_id': who, 'message_id': 7, 'interaction_info': _seen(likes: 2, views: 2 + i)},
        'updateFile, a picture here already': (i) => {'@type': 'updateFile', 'file': _file(501, path: '/tg/photos/501.jpg')},
        'updateFile, a face here already': (i) => {'@type': 'updateFile', 'file': _file(700, path: '/tg/photos/700.jpg')},
        'updateDeleteMessages, none of them held': (i) => {'@type': 'updateDeleteMessages', 'chat_id': who, 'message_ids': [90000 + i], 'is_permanent': true, 'from_cache': false},
      };
      final row = tg.chatById('$who')!, message = tg.messagesOf('$who').single;
      var told = 0, all = 0;
      tg.addListener(() => told++);
      for (final MapEntry(key: what, value: event) in again.entries) {
        told = 0;
        for (var i = 0; i < 100; i++) {
          td.say(event(i));
          await settle();
        }
        perf('tg1', 'tellings of the whole network for 100 × $what', told, 'notifications');
        expect(told, 0, reason: '$what: nothing to tell');
        all += told;
      }
      perf('tg1', 'tellings of the whole network for ${again.length * 100} updates that say only what is held (${again.length} kinds)', all, 'notifications');
      // Nothing of the chat or its message is other than it was.
      final now = tg.chatById('$who')!, still = tg.messagesOf('$who').single;
      expect((now.title, now.snippet, now.unread, now.pinned, now.muted, now.cold, now.stranger, now.date), (row.title, row.snippet, row.unread, row.pinned, row.muted, row.cold, row.stranger, row.date));
      expect((now.snippet, now.unread, now.pinned, now.muted, now.cold, now.avatar), ('Photo', 1, true, true, true, '/tg/photos/700.jpg'));
      expect((still.id, still.media.single.path, still.reactions.single.count), (message.id, '/tg/photos/501.jpg', 2));
    });

    test('a person heard of by another way first is told of when Telegram says them', () async {
      final (tg, td) = await signedIn();
      // getUser's answer, for a profile card: kept, and nothing told of it.
      final before = td.answer;
      td.answer = (r) => r['@type'] == 'getUser' ? _user(9001, name: 'Ann') : before(r);
      expect((await tg.profileOf(user: '9001'))!.name, 'Ann');
      final id = _groupAt(3);
      td.say({'@type': 'updateChatLastMessage', 'chat_id': id, 'last_message': _message(20, id, from: 9001, at: soon, content: {'@type': 'messageChatJoinByLink'}), 'positions': [_place(_t0 * 4 + soon)]});
      await settle();
      expect(tg.chats.first.snippet, 'Someone joined with an invite link');
      var told = 0;
      tg.addListener(() => told++);
      // The same words as the answer's: the line in the list has the name now.
      td.say({'@type': 'updateUser', 'user': _user(9001, name: 'Ann')});
      await settle();
      expect((told, tg.chats.first.snippet), (1, 'Ann joined with an invite link'));
    });

    test('100 people made contacts', () async {
      final (tg, td) = await signedIn();
      var told = 0;
      tg.addListener(() => told++);
      for (var i = 0; i < 100; i++) {
        td.say({'@type': 'updateUser', 'user': _user(5001 + i, name: 'New $i', contact: true)});
        await settle();
      }
      perf('tg1', 'tellings of the whole network for 100 people made contacts', told, 'notifications');
      expect(told, 100);
      expect(tg.contacts, hasLength(60 + 100));
    });
  });

  group('tg2: the list made for one chat changed', () {
    test('200 chats, 100 updates each changing one of them, the list read after each', () async {
      final (tg, td) = await signedIn();
      counted();
      for (var i = 0; i < 100; i++) {
        final id = i.isEven ? _person(i) : _groupAt(i ~/ 2);
        td.say(switch (i % 5) {
          0 => {'@type': 'updateChatReadInbox', 'chat_id': id, 'last_read_inbox_message_id': 1, 'unread_count': 2 + i},
          1 => {'@type': 'updateChatTitle', 'chat_id': id, 'title': 'Now called $i'},
          2 => {'@type': 'updateChatLastMessage', 'chat_id': id, 'last_message': _message(20, id, from: _person(0), at: soon + i, text: 'news $i'), 'positions': [_place(_t0 * 4 + soon + i)]},
          3 => {'@type': 'updateChatNotificationSettings', 'chat_id': id, 'notification_settings': _settings(mute: 60 + i)},
          _ => {'@type': 'updateChatPosition', 'chat_id': id, 'position': _place(_t0 * 5 + i, pinned: true)},
        });
        await settle();
        final now = tg.chats.firstWhere((c) => c.id == '$id');
        expect(switch (i % 5) { 0 => now.unread == 2 + i, 1 => now.title == 'Now called $i', 2 => now.snippet == 'news $i', 3 => now.muted, _ => now.pinned }, isTrue, reason: 'update $i');
        expect(tg.archivedChats, isEmpty);
      }
      perf('tg2', 'chats\' rows made for 100 updates each changing one chat of 200, the list read after each', Telegram.debugRows, 'rows');
      expect(Telegram.debugRows, 100, reason: 'the changed chat\'s alone');
      perf('tg2', 'times the list was made for those 100 updates', Telegram.debugLists, 'lists');
    });

    test('100 messages come in with the notifications and the Human check watching, as in the app', () async {
      final (tg, td) = await signedIn(archived: 20);
      final alerts = watched(tg);
      counted();
      for (var i = 0; i < 100; i++) {
        for (final e in _incoming(_groupAt(i % 80), 10 + i, from: _person(i), at: soon + i, unread: 1 + i ~/ 80, text: 'word $i')) {
          td.say(e);
          await settle();
        }
      }
      perf('tg2', 'chats\' rows made for 100 messages come in to 200 chats and 20 archived, notifications and Human check watching', Telegram.debugRows, 'rows');
      expect(Telegram.debugRows, lessThanOrEqualTo(200), reason: 'its last message, then its count');
      perf('tg2', 'times the list was made for those 100 messages', Telegram.debugLists, 'lists');
      expect(alerts.map((a) => a.body), [for (var i = 0; i < 100; i++) 'word $i'], reason: 'each told once');
    });

    test('every other chat keeps the very row it had', () async {
      final (tg, td) = await signedIn(archived: 5);
      final before = {for (final c in [...tg.chats, ...tg.archivedChats]) c.id: c};
      final id = _groupAt(3);
      td.say({'@type': 'updateChatLastMessage', 'chat_id': id, 'last_message': _message(20, id, from: _person(0), at: soon, text: 'news'), 'positions': [_place(_t0 * 4 + soon)]});
      await settle();
      final other = [for (final c in [...tg.chats, ...tg.archivedChats]) if (!identical(c, before[c.id])) c.id];
      expect(other, ['$id']);
      expect(tg.chats.first.id, '$id');
    });

    test('a noisy timing: the list read after a chat changed', () async {
      final (tg, td) = await signedIn();
      final took = <int>[];
      for (var i = 0; i < 400; i++) {
        td.say({'@type': 'updateChatReadInbox', 'chat_id': _person(i % 120), 'last_read_inbox_message_id': 1, 'unread_count': 2 + i});
        await settle();
        final w = Stopwatch()..start();
        final n = tg.chats.length;
        took.add(w.elapsedMicroseconds);
        expect(n, 200);
      }
      took.sort();
      perf('tg2', 'NOISY median time (JIT, asserts on) to read the list of 200 chats after one changed', took[took.length ~/ 2], 'µs');
    });
  });

  // What a chat's row is made from, each changed in turn: the row is right as the listeners are told, and after.
  group('tg2: each thing a row shows is there at once when it changes', () {
    late Telegram tg;
    late FakeTd td;

    /// [id]'s row once TDLib has said [event]: as its listeners find it when they are told, which must be what it is
    /// afterwards. The lists are read first, so a row kept from before would show.
    Future<InboxChat> after(Json event, int id) async {
      InboxChat? row() => tg.chatById('$id') ?? tg.archivedChats.where((c) => c.id == '$id').firstOrNull;
      row();
      InboxChat? then;
      var told = 0;
      void look() {
        told++;
        then = row();
      }

      tg.addListener(look);
      td.say(event);
      await settle();
      tg.removeListener(look);
      expect(told, greaterThan(0), reason: '${event['@type']} is told');
      final now = row()!;
      expect(then, isNotNull);
      expect(_shown(then!), _shown(now), reason: 'as the listeners were told, and after');
      return now;
    }

    setUp(() async => (tg, td) = await signedIn(people: 40, groups: 20, archived: 5));

    test('pinned, and no longer', () async {
      final id = _groupAt(3);
      expect((await after({'@type': 'updateChatPosition', 'chat_id': id, 'position': _place(_t0 * 5, pinned: true)}, id)).pinned, isTrue);
      expect((await after({'@type': 'updateChatPosition', 'chat_id': id, 'position': _place(_t0 * 5)}, id)).pinned, isFalse);
    });

    test('its person made a contact, and no longer', () async {
      final id = _person(3);
      expect(tg.chatById('$id')!.stranger, isTrue);
      expect((await after({'@type': 'updateUser', 'user': _user(id, contact: true)}, id)).stranger, isFalse);
      expect((await after({'@type': 'updateUser', 'user': _user(id)}, id)).stranger, isTrue);
    });

    test('its person marked a scam by Telegram', () async {
      final id = _person(3);
      expect(tg.chatById('$id')!.flag, isNull);
      expect((await after({'@type': 'updateUser', 'user': _user(id, scam: true)}, id)).flag, 'Telegram marks this account as a scam');
      expect((await after({'@type': 'updateUser', 'user': _user(id)}, id)).flag, isNull);
    });

    test('the bar that offers to report who wrote first', () async {
      final id = _person(4);
      expect((tg.chatById('$id')!.stranger, tg.chatById('$id')!.cold), (false, false));
      final barred = await after({'@type': 'updateChatActionBar', 'chat_id': id, 'action_bar': {'@type': 'chatActionBarReportAddBlock', 'can_unarchive': false}}, id);
      expect((barred.stranger, barred.cold), (true, true));
      final cleared = await after({'@type': 'updateChatActionBar', 'chat_id': id}, id);
      expect((cleared.stranger, cleared.cold), (false, false));
    });

    test('a photo set, then brought down', () async {
      final id = _groupAt(3);
      expect((await after({'@type': 'updateChatPhoto', 'chat_id': id, 'photo': _photoOf(700)}, id)).avatar, isNull);
      expect(td.sent.where((r) => r['@type'] == 'downloadFile' && r['file_id'] == 700), hasLength(1), reason: 'asked for once');
      expect((await after({'@type': 'updateFile', 'file': _file(700, path: '/tg/photos/700.jpg')}, id)).avatar, '/tg/photos/700.jpg');
      expect((await after({'@type': 'updateChatPhoto', 'chat_id': id}, id)).avatar, isNull);
    });

    test('muted, and no longer', () async {
      final id = _groupAt(3);
      expect((await after({'@type': 'updateChatNotificationSettings', 'chat_id': id, 'notification_settings': _settings(mute: 3600)}, id)).muted, isTrue);
      expect((await after({'@type': 'updateChatNotificationSettings', 'chat_id': id, 'notification_settings': _settings()}, id)).muted, isFalse);
    });

    test('its title', () async {
      final id = _groupAt(3);
      expect((await after({'@type': 'updateChatTitle', 'chat_id': id, 'title': 'Renamed'}, id)).title, 'Renamed');
    });

    test('unread, then read on another device, then unread again and read here', () async {
      final id = _groupAt(3);
      Json unread(int n) => {'@type': 'updateChatReadInbox', 'chat_id': id, 'last_read_inbox_message_id': 1, 'unread_count': n};
      expect((await after(unread(4), id)).unread, 4);
      expect((await after(unread(0), id)).unread, 0);
      expect((await after(unread(2), id)).unread, 2);
      int? then;
      void look() => then = tg.chatById('$id')!.unread;
      tg.addListener(look);
      await tg.markRead('$id');
      tg.removeListener(look);
      expect((then, tg.chatById('$id')!.unread), (0, 0));
    });

    test('a new last message, edited, then one of this account\'s own', () async {
      final id = _groupAt(3);
      Json last(Json message) => {'@type': 'updateChatLastMessage', 'chat_id': id, 'last_message': message, 'positions': [_place(_t0 * 4 + soon)]};
      final came = await after(last(_message(20, id, from: _person(1), at: soon, text: 'first words')), id);
      expect((came.snippet, came.lastFromMe, came.date), ('first words', false, DateTime.fromMillisecondsSinceEpoch((_t0 + soon) * 1000)));
      expect(tg.chats.first.id, '$id', reason: 'the newest is first');
      expect((await after(last(_message(20, id, from: _person(1), at: soon, text: 'other words')), id)).snippet, 'other words');
      final mine = await after(last(_message(21, id, from: 0, at: soon + 1, text: 'my answer')), id);
      expect((mine.snippet, mine.lastFromMe), ('my answer', true));
      // The last one deleted: none is held, and the chat stands at the list's foot.
      final none = await after({'@type': 'updateChatLastMessage', 'chat_id': id, 'positions': [_place(_t0 * 4 + soon)]}, id);
      expect((none.snippet, none.date), ('', DateTime.fromMillisecondsSinceEpoch(0)));
      expect(tg.chats.last.id, '$id');
    });

    test('into the archive, and out of it', () async {
      final id = _groupAt(3);
      expect(tg.archivedChats, hasLength(5));
      await after({'@type': 'updateChatPosition', 'chat_id': id, 'position': _place(0)}, _groupAt(4));
      expect(tg.chatById('$id'), isNull);
      await after({'@type': 'updateChatPosition', 'chat_id': id, 'position': _place(_t0 * 5, list: _archive)}, id);
      expect((tg.chats.length, tg.archivedChats.length), (59, 6));
      await after({'@type': 'updateChatPosition', 'chat_id': id, 'position': _place(0, list: _archive)}, _groupAt(4));
      await after({'@type': 'updateChatPosition', 'chat_id': id, 'position': _place(_t0 * 5)}, id);
      expect((tg.chats.length, tg.archivedChats.length), (60, 5));
      expect(tg.chatById('$id')!.title, 'Group 3');
    });

    test('a chat never seen before', () async {
      final id = _groupAt(50);
      final c = await after({'@type': 'updateNewChat', 'chat': _chat(id, 'A new one', _group(id), last: _message(1, id, from: _person(1), at: soon, text: 'hi all'), places: [_place(_t0 * 5)], unread: 1)}, id);
      expect((c.title, c.snippet, c.unread, c.group), ('A new one', 'hi all', 1, true));
    });

    test('its person known as a bot', () async {
      final id = _person(3);
      expect(tg.chatById('$id')!.service, isFalse);
      expect((await after({'@type': 'updateUser', 'user': _user(id, bot: true)}, id)).service, isTrue);
    });

    test('the names in the line of something that happened', () async {
      final id = _groupAt(3);
      final joined = await after({
        '@type': 'updateChatLastMessage', 'chat_id': id,
        'last_message': _message(20, id, from: 9001, at: soon, content: {'@type': 'messageChatAddMembers', 'member_user_ids': [9002, 9003]}),
        'positions': [_place(_t0 * 4 + soon)],
      }, id);
      expect(joined.snippet, 'Someone added Someone, Someone');
      expect((await after({'@type': 'updateUser', 'user': _user(9001, name: 'Ann')}, id)).snippet, 'Ann added Someone, Someone');
      expect((await after({'@type': 'updateUser', 'user': _user(9003, name: 'Bo')}, id)).snippet, 'Ann added Someone, Bo');
      expect((await after({'@type': 'updateUser', 'user': _user(9001, name: 'Anna')}, id)).snippet, 'Anna added Someone, Bo');
    });

    // Read as something else is told, before this change is (the avatars hear of a status in the middle of
    // updateUser), the list is what it was; told of the change, it is what it now is.
    test('read in the middle of a change', () async {
      final id = _person(3);
      final read = <bool>[];
      void look() => read.add(tg.chatById('$id')!.stranger);
      tg.presenceChanges.addListener(look);
      tg.addListener(look);
      td.say({'@type': 'updateUser', 'user': _user(id, contact: true, status: {'@type': 'userStatusOnline', 'expires': _t0 + 300})});
      await settle();
      tg.presenceChanges.removeListener(look);
      tg.removeListener(look);
      expect(read, hasLength(greaterThan(1)));
      expect((read.first, read.last), (true, false));
      expect(tg.chatById('$id')!.stranger, isFalse);
    });

    test('signed out, nothing of it is left; signed in to another account, the same chats are that account\'s', () async {
      await tg.signOut();
      expect(tg.chats, isEmpty);
      td.auth('authorizationStateReady');
      for (var i = 0; i < 8; i++) {
        await settle();
      }
      final id = _groupAt(3);
      final c = await after({'@type': 'updateNewChat', 'chat': _chat(id, 'As the other account has it', _group(id), last: _message(1, id, from: _person(1), at: 1, text: 'theirs'), places: [_place(_t0 * 5)])}, id);
      expect((c.title, c.snippet, tg.chats.length), ('As the other account has it', 'theirs', 1));
    });

    // The next account's first chats may be channels, and its only ones: they are told to no one and make no list again
    // (tg3), which used to be what took the account before's archive away.
    test('signed out, its archive goes too, though the next account\'s chats are all channels', () async {
      expect(tg.archivedChats, hasLength(5));
      await tg.signOut();
      expect(tg.archivedChats, isEmpty);
      td.auth('authorizationStateReady');
      for (var i = 0; i < 8; i++) {
        await settle();
      }
      _arriving(people: 0, groups: 0, channels: 2).forEach(td.say);
      await settle();
      expect(tg.chats, isEmpty);
      expect(tg.archivedChats, isEmpty);
    });
  });

  // While the first pages come the listeners are told every 40 ms: a direct read in between sees every change.
  testWidgets('tg2: a row read between a change and its telling', (tester) async {
    final td = FakeTd();
    td.answer = (r) => switch (r['@type']) { 'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Matt'}, 'loadChats' => null, _ => {'@type': 'ok'} };
    final tg = Telegram(apiId: 1, apiHash: 'h', folder: dir.path, transport: () async => td)..listStore = AppState();
    addTearDown(tg.dispose);
    await tg.start(AppState());
    await tg.begin();
    td.auth('authorizationStateReady');
    await tester.pump();
    _arriving(people: 10, groups: 5).forEach(td.say);
    await tester.pump(const Duration(milliseconds: 40));
    final id = _person(3);
    var told = 0;
    tg.addListener(() => told++);
    InboxChat row() => tg.chatById('$id')!;
    for (final (event, there) in <(Json, bool Function())>[
      ({'@type': 'updateChatTitle', 'chat_id': id, 'title': 'Renamed'}, () => row().title == 'Renamed'),
      ({'@type': 'updateChatPosition', 'chat_id': id, 'position': _place(_t0 * 5, pinned: true)}, () => row().pinned),
      ({'@type': 'updateChatReadInbox', 'chat_id': id, 'last_read_inbox_message_id': 1, 'unread_count': 3}, () => row().unread == 3),
      ({'@type': 'updateUser', 'user': _user(id, scam: true)}, () => row().flag != null),
      ({'@type': 'updateChatNotificationSettings', 'chat_id': id, 'notification_settings': _settings(mute: 60)}, () => row().muted),
    ]) {
      row();
      td.say(event);
      await tester.pump();
      expect((told, there()), (0, true), reason: '${event['@type']}, before its telling');
      await tester.pump(const Duration(milliseconds: 40));
      expect((told, there()), (1, true), reason: '${event['@type']}, once told');
      told = 0;
    }
    for (var page = 0; page < 2; page++) {
      td.say({'@type': 'error', 'code': 404, '@extra': td.sent.lastWhere((r) => r['@type'] == 'loadChats')['@extra']});
      await tester.pump();
    }
  });

  group('tg3: files, the start, statuses, and what is kept', () {
    test('a file coming down in 1,000 steps, then whole', () async {
      final (tg, td) = await signedIn();
      td.say({'@type': 'updateNewMessage', 'message': _message(7, _groupAt(0), from: _person(0), at: soon, content: _picture(501))});
      await settle();
      var told = 0;
      tg.addListener(() => told++);
      counted();
      for (var i = 0; i < 1000; i++) {
        td.say({'@type': 'updateFile', 'file': _file(501, got: i * 84)});
      }
      await settle();
      perf('tg3', 'tellings of the whole network for the 1,000 steps of a file coming down', told, 'notifications');
      perf('tg3', 'chats and people walked through for those steps', Telegram.debugFileLooks, 'looks');
      expect((told, Telegram.debugFileLooks), (0, 0));
      td.say({'@type': 'updateFile', 'file': _file(501, path: '/tg/photos/501.jpg')});
      await settle();
      perf('tg3', 'tellings of the whole network for the file whole', told, 'notifications');
      perf('tg3', 'chats and people walked through for the file whole (200 chats, 120 people)', Telegram.debugFileLooks, 'looks');
      expect(told, 1);
      expect(tg.messagesOf('${_groupAt(0)}').single.media.single.path, '/tg/photos/501.jpg');
    });

    test('5,000 people\'s statuses', () async {
      final (tg, td) = await signedIn();
      var told = 0, faces = 0;
      tg.addListener(() => told++);
      tg.presenceChanges.addListener(() => faces++);
      for (var i = 0; i < 5000; i++) {
        td.say({'@type': 'updateUserStatus', 'user_id': _person(i % 1000), 'status': {'@type': 'userStatusOffline', 'was_online': _t0 + i}});
      }
      await settle();
      perf('tg3', 'tellings of the whole network for 5,000 statuses', told, 'notifications');
      perf('tg3', 'tellings of the presence listeners for them', faces, 'notifications');
      expect(told, 0);
    });

    // Said once the first pages are in (the account had no chats): each thing is told at once.
    test('200 chats, 60 channels and 120 people come to an account that had none, told as each comes', () async {
      final (tg, td) = await signedIn(people: 0, groups: 0);
      watched(tg);
      var told = 0;
      tg.addListener(() => told++);
      counted();
      for (final e in _arriving(channels: 60)) {
        td.say(e);
      }
      await settle();
      perf('tg3', 'tellings of the whole network as 200 chats, 60 channels and 120 people come once the first pages are in, told one by one', told, 'notifications');
      perf('tg3', 'chats\' rows made for them', Telegram.debugRows, 'rows');
      perf('tg3', 'times the list was made for them', Telegram.debugLists, 'lists');
      expect(told, lessThanOrEqualTo(520), reason: 'a person, a chat and its last message, once each; a channel, never');
      expect(Telegram.debugRows, lessThanOrEqualTo(200), reason: 'each chat\'s once');
      expect(tg.chats, hasLength(200));
    });

    // The same at a start: what comes with the first pages is told together, at most once in 40 ms. Four things are said
    // in each millisecond, by the test's own clock.
    testWidgets('the same at a start, told together while the first pages come', (tester) async {
      final td = FakeTd();
      td.answer = (r) => switch (r['@type']) { 'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Matt'}, 'loadChats' => null, _ => {'@type': 'ok'} };
      final tg = Telegram(apiId: 1, apiHash: 'h', folder: dir.path, transport: () async => td)..listStore = AppState();
      addTearDown(tg.dispose);
      await tg.start(AppState());
      await tg.begin();
      td.auth('authorizationStateReady');
      await tester.pump();
      watched(tg);
      var told = 0;
      tg.addListener(() => told++);
      counted();
      for (final (i, e) in _arriving(channels: 60).indexed) {
        td.say(e);
        if (i % 4 == 3) await tester.pump(const Duration(milliseconds: 1));
      }
      await tester.pump(const Duration(milliseconds: 40));
      perf('tg3', 'tellings of the whole network as they come with the first pages, told together', told, 'notifications');
      perf('tg3', 'chats\' rows made as they come with the first pages', Telegram.debugRows, 'rows');
      perf('tg3', 'times the list was made as they come with the first pages', Telegram.debugLists, 'lists');
      expect(told, lessThan(20));
      expect(Telegram.debugLists, lessThan(20));
      expect(Telegram.debugRows, lessThanOrEqualTo(200), reason: 'each chat\'s once');
      for (var page = 0; page < 2; page++) {
        td.say({'@type': 'error', 'code': 404, '@extra': td.sent.lastWhere((r) => r['@type'] == 'loadChats')['@extra']});
        await tester.pump();
      }
      expect(tg.chats, hasLength(200));
    });

    test('100 posts in channels, which no list of Uplink\'s shows', () async {
      final (tg, td) = await signedIn(channels: 60);
      watched(tg);
      var told = 0;
      tg.addListener(() => told++);
      counted();
      for (var i = 0; i < 100; i++) {
        for (final e in _incoming(_channelAt(i % 60), 10 + i, at: soon + i, unread: 1 + i ~/ 60, text: 'post $i')) {
          td.say(e);
          await settle();
        }
      }
      perf('tg3', 'tellings of the whole network for 100 posts in channels, each said in 3 updates', told, 'notifications');
      perf('tg3', 'chats\' rows made for those posts', Telegram.debugRows, 'rows');
      perf('tg3', 'posts kept as TDLib gave them, though nothing shows them', tg.debugRaw.length, 'messages');
      expect((told, Telegram.debugRows, tg.debugRaw.length), (0, 0, 0));
      expect(tg.chats, hasLength(200));
      expect(tg.chats.map((c) => c.title), isNot(contains(startsWith('Channel'))));
    });

    test('an open chat, while 100 messages come to another', () async {
      final (tg, td) = await signedIn();
      final open = _person(5);
      var page = 0;
      tg.changesFor('$open').addListener(() => page++);
      for (var i = 0; i < 100; i++) {
        for (final e in _incoming(_groupAt(1), 10 + i, from: _person(i), at: soon + i, unread: 1 + i)) {
          td.say(e);
          await settle();
        }
      }
      perf('tg3', 'tellings of an open chat\'s page (InboxNetwork.changesFor) for 100 messages come to another chat, each said in 3 updates', page, 'notifications');
      expect(page, 0);
      // What changes in the open chat itself still reaches its page, and what is said of a person does: a face there
      // may be theirs.
      for (final e in <Json>[
        ..._incoming(open, 10, from: open, at: soon + 200, unread: 1),
        {'@type': 'updateChatTitle', 'chat_id': open, 'title': 'Renamed'},
        {'@type': 'updateUser', 'user': _user(_person(7), name: 'Renamed too')},
      ]) {
        page = 0;
        td.say(e);
        await settle();
        expect(page, greaterThan(0), reason: '${e['@type']}');
      }
      expect(tg.chatById('$open')!.title, 'Renamed');
    });

    test('what is kept of 200 messages, and of 100 of them deleted', () async {
      final (tg, td) = await signedIn();
      for (var i = 0; i < 200; i++) {
        td.say({'@type': 'updateNewMessage', 'message': _message(10 + i, _groupAt(0), from: _person(i % 100), at: soon + i, text: 'word $i')});
      }
      await settle();
      expect(tg.messagesOf('${_groupAt(0)}'), hasLength(200));
      perf('tg3', 'fields kept of each message as TDLib gave it', tg.debugRaw.values.map((m) => m.length).reduce((a, b) => a + b) / tg.debugRaw.length, 'fields');
      expect(tg.debugRaw.values.first.length, lessThanOrEqualTo(10));
      td.say({'@type': 'updateDeleteMessages', 'chat_id': _groupAt(0), 'message_ids': [for (var i = 0; i < 100; i++) 10 + i], 'is_permanent': true, 'from_cache': false});
      await settle();
      expect(tg.messagesOf('${_groupAt(0)}'), hasLength(100));
      perf('tg3', 'messages still kept as TDLib gave them once 100 of 200 are deleted', tg.debugRaw.length, 'messages');
      expect(tg.debugRaw, hasLength(100));
    });

    // A channel is in no list here, and can still be opened (a profile card's, the API's): from then on its posts are
    // kept and told of as they come, are edited and go.
    test('a channel opened hears of its posts as any chat does', () async {
      final (tg, td) = await signedIn(channels: 2);
      final id = _channelAt(0), other = _channelAt(1);
      final before = td.answer;
      td.answer = (r) => r['@type'] == 'getChatHistory' && r['from_message_id'] == 0 ? {'@type': 'messages', 'messages': [_message(5, id, at: soon, text: 'there before')]} : before(r);
      await tg.load('$id');
      expect(tg.messagesOf('$id').map((m) => m.text), ['there before']);
      var page = 0;
      tg.changesFor('$id').addListener(() => page++);
      for (final chat in [id, other]) {
        td.say({'@type': 'updateNewMessage', 'message': _message(6, chat, at: soon + 1, text: 'come since')});
        td.say({'@type': 'updateMessageContent', 'chat_id': chat, 'message_id': 6, 'new_content': _words('come since, edited')});
      }
      await settle();
      expect(tg.messagesOf('$id').map((m) => m.text), ['there before', 'come since, edited']);
      expect(tg.messagesOf('$other'), isEmpty);
      expect(page, 2);
      td.say({'@type': 'updateDeleteMessages', 'chat_id': id, 'message_ids': [6], 'is_permanent': true, 'from_cache': false});
      await settle();
      expect((page, tg.messagesOf('$id').length), (3, 1));
    });

    // Whatever is read of a message as it comes is read again when it is edited: every field read must be one kept
    // (Telegram._readAgain), or an edit would lose it. All but its content, which an edit brings or leaves as it is
    // shown, and its reactions, which it leaves (test/inbox/perf_audit6_tele2_test.dart).
    test('every field read of a message is kept for its edit', () async {
      final (tg, td) = await signedIn();
      final chat = _groupAt(0);
      final said = <Json>[
        _words('words'),
        _picture(501),
        {'@type': 'messageDocument', 'document': {'@type': 'document', 'file_name': 'a.pdf', 'document': _file(503)}, 'caption': {'@type': 'formattedText', 'text': 'a file', 'entities': <Object?>[]}},
        {'@type': 'messageChatAddMembers', 'member_user_ids': [_person(1)]},
        {'@type': 'messagePoll'},
      ];
      final missed = <String>{};
      for (final (i, content) in said.indexed) {
        final message = _Read({
          ..._message(100 + i, chat, from: i.isEven ? _person(2) : null, at: soon + i, content: content, seen: _seen(likes: 1)),
          'reply_to': {'@type': 'messageReplyToMessage', 'chat_id': chat, 'message_id': 100},
          'sending_state': {'@type': 'messageSendingStatePending', 'sending_id': 1},
          'can_be_deleted_for_all_users': true,
          'edit_date': 5,
        });
        td.say({'@type': 'updateNewMessage', 'message': message});
        await settle();
        missed.addAll({for (final k in message.read) if (message.containsKey(k)) k}.difference(tg.debugRaw['$chat/${100 + i}']!.keys.toSet()));
      }
      expect(missed, {'content', 'interaction_info'});
      expect(tg.messagesOf('$chat'), hasLength(said.length));
    });

    test('a message edited, answered, reacted to, sent and followed is as it was', () async {
      final (tg, td) = await signedIn();
      final chat = _groupAt(0);
      InboxMessage held(int id) => tg.messagesOf('$chat').singleWhere((m) => m.id == '$id');
      td.say({'@type': 'updateUser', 'user': _user(_person(1), name: 'Ann', contact: true)});
      td.say({'@type': 'updateNewMessage', 'message': _message(10, chat, from: _person(1), at: soon, text: 'as first said', seen: _seen(likes: 2))});
      td.say({'@type': 'updateNewMessage', 'message': {..._message(11, chat, from: _person(1), at: soon + 1, content: _picture(501)), 'reply_to': {'@type': 'messageReplyToMessage', 'chat_id': chat, 'message_id': 10}}});
      td.say({'@type': 'updateMessageInteractionInfo', 'chat_id': chat, 'message_id': 10, 'interaction_info': _seen(likes: 3)});
      td.say({'@type': 'updateMessageContent', 'chat_id': chat, 'message_id': 10, 'new_content': _words('as said since')});
      td.say({'@type': 'updateMessageEdited', 'chat_id': chat, 'message_id': 10, 'edit_date': _t0 + soon + 60});
      td.say({'@type': 'updateFile', 'file': _file(501, path: '/tg/photos/501.jpg')});
      td.say({'@type': 'updateMessageEdited', 'chat_id': chat, 'message_id': 11, 'edit_date': _t0 + soon + 60});
      await settle();
      final words = held(10), picture = held(11);
      expect((words.text, words.edited, words.sender, words.senderId, words.reactions.single.count, words.mine), ('as said since', true, 'Ann', '${_person(1)}', 3, false));
      expect(words.versions, ['as first said']);
      expect(words.date, DateTime.fromMillisecondsSinceEpoch((_t0 + soon) * 1000));
      expect((picture.media.single.path, picture.edited, picture.replyTo, picture.replyText, picture.replySender), ('/tg/photos/501.jpg', true, '10', 'as said since', 'Ann'));
      // A message of this account's own, under the id it is sent with and then its real one.
      td.say({'@type': 'updateNewMessage', 'message': {..._message(20, chat, from: 0, at: soon + 2, text: 'my answer'), 'sending_state': {'@type': 'messageSendingStatePending', 'sending_id': 1}}});
      td.say({'@type': 'updateMessageSendSucceeded', 'old_message_id': 20, 'message': _message(21, chat, from: 0, at: soon + 2, text: 'my answer')});
      await settle();
      expect((held(21).text, held(21).mine, held(21).state), ('my answer', true, 'sent'));
      expect(tg.debugRaw.keys, unorderedEquals(['$chat/10', '$chat/11', '$chat/21']), reason: 'what is held, and nothing else');
      // Followed in a topic, but not one that goes by itself or may not be copied.
      expect(tg.topicAccountFor('$chat', '10'), '1');
      for (final (i, field) in <Json>[
        {'self_destruct_type': {'@type': 'messageSelfDestructTypeTimer', 'self_destruct_time': 9}},
        {'self_destruct_in': 9.0},
        {'auto_delete_in': 9.0},
        {'ttl': 9},
        {'has_protected_content': true},
      ].indexed) {
        td.say({'@type': 'updateNewMessage', 'message': {..._message(30 + i, chat, from: _person(1), at: soon + 3), ...field}});
        await settle();
        expect(tg.topicAccountFor('$chat', '${30 + i}'), isNull, reason: '$field');
      }
      // The chat deleted, nothing of it is left.
      await tg.deleteChat('$chat');
      expect(tg.messagesOf('$chat'), isEmpty);
      expect(tg.debugRaw, isEmpty);
    });

    test('a noisy timing: one message more in a chat that holds 1,000', () async {
      final (tg, td) = await signedIn(people: 10, groups: 5);
      final chat = _groupAt(0);
      Json message(int i) => {'@type': 'updateNewMessage', 'message': _message(10 + i, chat, from: _person(i % 10), at: soon + i, text: 'word $i')};
      for (var i = 0; i < 1000; i++) {
        td.say(message(i));
      }
      await settle();
      final took = <int>[];
      for (var i = 1000; i < 1200; i++) {
        final next = message(i);
        final w = Stopwatch()..start();
        td.say(next);
        await settle();
        took.add(w.elapsedMicroseconds);
      }
      took.sort();
      perf('tg3', 'NOISY median time (JIT, asserts on) to take one message more into a chat that holds 1,000', took[took.length ~/ 2], 'µs');
      expect(tg.messagesOf('$chat'), hasLength(1200));
    });
  });
}
