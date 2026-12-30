// Everything a person can do in a one-to-one or phone group chat (lib/ui/chat/thread.dart): send, edit, retry, react,
// record. Most cases guard against the wrong person, or a private message falling back to a plain text.
import 'dart:async';
import 'dart:convert' show base64Decode;
import 'dart:io';

import 'package:ghost_messaging/net/move_statement.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/signer.dart';
import 'package:clock/clock.dart' as time;
import 'package:flutter/gestures.dart' show kSecondaryButton, PointerDeviceKind;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart' hide group;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/chat/notes_to_self.dart';
import 'package:ghost_messaging/chat/reactions.dart' show reactionSnippet;
import 'package:ghost_messaging/chat/scheduled.dart';
import 'package:ghost_messaging/chat/sending.dart' show sendTo;
import 'package:ghost_messaging/chat/snooze.dart';
import 'package:ghost_messaging/chat/typing.dart';
import 'package:ghost_messaging/chat/effects.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:ghost_messaging/friends/file_card.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/friends/groups.dart' show Group;
import 'package:ghost_messaging/net/moves.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/platform_info.dart';
import 'package:ghost_messaging/sms.dart' show Person, Sms, SmsCalls, VideoPreview, VoicePlayback, gmGroupUnavailable;
import 'package:ghost_messaging/chat/stickers.dart';
import 'package:ghost_messaging/ui/chat/chat_settings.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart';
import 'package:ghost_messaging/ui/common/common.dart' show Avatar, IconTap, RightClick, messageWhen;
import 'package:ghost_messaging/ui/motion/trace.dart' show MessageTicks;
import 'package:ghost_messaging/ui/chat/emoji_picker.dart' show EmojiSheet;
import 'package:ghost_messaging/ui/chat/jump_to_latest.dart' show JumpToLatest, ScrollMemory;
import 'package:ghost_messaging/ui/calls/loud.dart' show ToneBox;
import 'package:ghost_messaging/ui/chat/message_line.dart';
import 'package:ghost_messaging/ui/dialup/bevel.dart' show isDialup;
import 'package:ghost_messaging/ui/chat/picture_overlay.dart' show PictureOverlay;
import 'package:ghost_messaging/ui/chat/report_sheet.dart' show ReportForm;
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart';
import 'package:ghost_messaging/ui/chat/sticker_picker.dart';
import 'package:ghost_messaging/ui/chat/synced_draft.dart';
import 'package:ghost_messaging/ui/chat/text_attachment.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:uplink_core/uplink_core.dart' show Asks, messageLine;
import 'package:ghost_messaging/ui/calls/voice.dart';
import 'package:ghost_messaging/vault/vault_screen.dart' show VaultScreen;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:glacier/glacier.dart' show TokenSheet, GlacierPressable;

import '../../support/chat_group.dart';
import '../../support/chat_vault.dart';
import 'package:ghost_messaging/ui/assistant/mcp_image_panel.dart';
import '../../support/mcp_images.dart';
import '../../support/list_harness.dart';
import 'package:ghost_messaging/plugins/plugin.dart' show DeviceTranslation;
import 'package:ghost_messaging/plugins/registry.dart' show PluginRegistry;
import 'package:ghost_messaging/plugins/shown_store.dart' show ShownStore;
import 'package:ghost_messaging/plugins/translate.dart' show TranslatePlugin;
import '../../plugins/translate_test.dart' show FakeHost;

const _maya = Person(address: _mayaAddress, name: 'Maya Chen');

Map<String, Object?> _line(
  String body, {
  int id = 6,
  bool mine = true,
  String state = 'sent',
  String kind = 'sms',
  String? original,
  String address = _mayaAddress,
  List<String> reactions = const [],
}) => {
  'thread': 9,
  'id': id,
  'date': DateTime(2026, 7, 2, 8, id).millisecondsSinceEpoch,
  'kind': kind,
  'body': body,
  'outgoing': mine,
  'read': true,
  'state': state,
  'address': address,
  'edited': original != null,
  'original': original,
  'reactions': reactions,
};
const _mayaAddress = '+15550100199';

class _Paired implements SmsCalls {
  _Paired(this.phone);
  final SmsCalls phone;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) => phone.invokeMethod<T>(method, arguments);
}

class _Offline extends Fake implements FriendsPort {}

class _Friends extends Friends {
  _Friends() : super(_Offline());
  bool reachable = false;
  bool connected = false;
  final routed = <(String, String)>[];
  bool deliver = true;
  Completer<bool>? checkingRoute;
  @override
  Future<bool> sendText(String address, String words) async {
    if (checkingRoute case final pending?) return pending.future;
    if (!address.startsWith('@')) return false;
    routed.add((address, words));
    return deliver;
  }

  bool refuseChange = false;
  Future<void> change(String kind, String address) async {
    interactions.add('$kind $address');
    if (refuseChange) throw StateError('Friendship unavailable');
  }

  @override
  Future<void> remove(String address) => change('remove', address);
  final typing = <(String, bool)>[];
  @override
  bool isFriend(String address) => connected && address == _mayaAddress;
  @override
  Future<void> sendTyping(String address, bool on) async => typing.add((address, on));
  final interactions = <String>[];
  @override
  bool get available => reachable;
  @override
  Future<void> look() async {}
  @override
  Future<void> accept(String address) => change('accept', address);
  @override
  Future<void> decline(String address) => change('decline', address);
  @override
  Future<void> add(String address) => change('add', address);
}

class _ChangingGroup extends ChatGroup {
  _ChangingGroup() : super(9);
  Group? departed;
  @override
  Group? ofThread(int thread) => thread == 9 && departed != null ? departed : super.ofThread(thread);
  @override
  Group? of(String id) => id == group.id && departed != null ? departed : super.of(id);
  void revoke() {
    departed = Group(
      id: group.id,
      name: group.name,
      v: group.v + 1,
      thread: group.thread,
      members: group.members,
      gone: true,
    );
    notifyListeners();
  }
}

class _Phone {
  final privacy = <String, Object?>{};
  final carrier = <String, Object?>{};
  final copied = <String>[];
  final calls = <MethodCall>[];
  final errors = <String>{};
  final messages = <Map<String, Object?>>[];
  final picks = <String>[];
  final pickedCopies = <String, File>{};
  Uint8List? videoFrame;
  String? kept;
  Completer<bool>? microphone;
  Completer<void>? sending;
  Completer<void>? reading;
  Completer<void>? draftRead;
  bool retryRead = false;
  Iterable<Map> args(String method) =>
      calls.where((c) => c.method == method).map((c) => (c.arguments as Map?) ?? const {});
  void install() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied.add((c.arguments as Map)['text'] as String);
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      final a = (call.arguments as Map?) ?? const {};
      calls.add(call);
      if (call.method == 'send' || call.method == 'sendGmGroup') await sending?.future;
      if (errors.contains(call.method)) throw PlatformException(code: 'failed', message: '${call.method} refused');
      switch (call.method) {
        case 'status':
          return const {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true};
        case 'messages':
          final loading = reading;
          reading = null;
          if (loading != null) {
            await loading.future;
            if (retryRead) throw PlatformException(code: 'failed', message: 'Offline');
          }
          return messages;
        case 'part':
          return switch (a['id']) {
            1601 => File('assets/stickers/mischief/01.png').readAsBytesSync(),
            1602 => Uint8List.fromList([0, 1, 2]),
            _ => null,
          };
        case 'draft':
          if (draftRead case final pending?) await pending.future;
          return kept;
        case 'send':
        case 'sendGmGroup':
        case 'sendSticker':
        case 'sendPictures':
          return 9;
        case 'editMessage':
          final m = messages.singleWhere((m) => m['id'] == a['id']);
          m['edited'] = true;
          m['original'] ??= m['body'];
          m['body'] = a['body'];
          return null;
        case 'deleteMessage':
          messages.removeWhere((m) => m['id'] == a['id']);
          return null;
        case 'mmsStatus':
          return carrier;
        case 'e2eOff':
          privacy.clear();
          return null;
        case 'e2eVerify':
          privacy['verified'] = a['verified'];
          return null;
        case 'e2ePlainSeen':
          privacy['plain'] = 0;
          return null;
        case 'e2eOffer':
          privacy['state'] = privacy['state'] == 'pending' ? 'on' : 'offered';
          return {'address': a['address'], ...privacy};
        case 'e2e':
          return {'address': a['address'], 'state': 'none', 'verified': false, 'changed': false, ...privacy};
        case 'prefs':
          return <String, String>{};
        case 'ghostPeers':
        case 'netSmsAvailable':
          return false;
        case 'voiceStart':
          return {'ok': await microphone?.future ?? true, 'seconds': 30};
        case 'voiceSend':
          return {'thread': 9};
        case 'pickImages':
          return picks;
        case 'videoFrame':
          return videoFrame;
        case 'pickFiles':
          return pickedCopies.keys.toList();
        case 'keepFile':
          final file = pickedCopies[a['uri']]!;
          return {'path': file.path, 'name': file.uri.pathSegments.last, 'size': file.lengthSync()};
      }
      return null;
    });
  }
}

Finder _key(String name) => find.byKey(ValueKey('composer-$name'));
Finder _icon(String label) => find.byWidgetPredicate((w) => w is IconTap && w.label == label, description: label);

Finder _press(String label) =>
    find.byWidgetPredicate((w) => w is GlacierPressable && w.semanticLabel == label, description: label);

void main() {
  late _Phone phone;
  late _Friends friends;
  setUp(() {
    friends = _Friends();
    Friends.instance = friends;
    addTearDown(() => Friends.instance = null);
  });
  Future<void> open(
    WidgetTester t, {
    List<Map<String, Object?>> lines = const [],
    String? draft,
    String? kept,
    Completer<void>? firstRead,
    Completer<void>? draftRead,
    Person person = _maya,
    AppState? app,
    Future<bool> Function()? validate,
    bool transcript = false,
    TextDirection? direction,
    Map<String, Object?> privacy = const {},
    Map<String, Object?> carrier = const {},
  }) async {
    phone = _Phone()
      ..reading = firstRead
      ..draftRead = draftRead
      ..kept = kept
      ..messages.addAll(lines)
      ..privacy.addAll(privacy)
      ..carrier.addAll(carrier)
      ..install();
    final sheet = await loadSheet(t);
    final tokens = transcript
        ? TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules])
        : sheet;
    await pumpScreen(
      t,
      tokens,
      ThreadScreen(thread: 9, people: [person], draft: draft, validateDraft: validate),
      app ?? AppState(),
      size: const Size(460, 992),
      direction: direction,
    );
  }

  Future<void> tap(WidgetTester t, Finder item) async {
    await t.ensureVisible(item);
    await t.tap(item);
    await settle(t);
  }

  Future<void> choose(WidgetTester t, String body, String action, {bool pointer = false}) async {
    if (pointer) {
      await t.tap(find.text(body).first, buttons: kSecondaryButton);
    } else {
      await t.longPress(find.text(body).first);
    }
    await settle(t);
    await tap(t, find.text(action).last);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  String words(WidgetTester t) => t.widget<EditableText>(find.byType(EditableText)).controller.text;
  const groupWriter = Person(address: _mayaAddress, name: 'Maya', gmGroup: 'gm:shortcut:chosen');
  const friend = Person(address: '@maya', name: 'Maya');
  {
    final hold = _key('send-hold'), growing = find.byKey(const ValueKey('loud-words'));
    Future<TestGesture> held(WidgetTester t, int ms) async {
      final g = await t.startGesture(t.getCenter(_key('send')));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(Duration(milliseconds: ms));
      return g;
    }

    void sendsLater() {
      Scheduled.instance.start(AppState());
      addTearDown(Scheduled.instance.reset);
    }

    for (final (ms, said) in [(100, 'We won'), (700, 'We won (sent with Loud effect)'), (1500, 'We won (sent with Slam effect)')]) {
      testWidgets('Send held for $ms ms says it louder or not', (t) async {
        await open(t, person: friend, draft: 'We won');
        final g = await held(t, ms);
        expect(growing, findsOneWidget);
        await g.up();
        await settle(t);
        expect(friends.routed, [('@maya', said)]);
        expect(growing, findsNothing);
        expect(words(t), '');
        await close(t);
      });
    }

    testWidgets('with Reduce motion on, it takes as long to get loud', (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await open(t, person: friend, draft: 'We won');
      final g = await held(t, 100);
      await g.up();
      await settle(t);
      expect(friends.routed, [('@maya', 'We won')]);
      await close(t);
    });

    testWidgets('slid away it is not sent, and slid onto the clock it is sent later', (t) async {
      sendsLater();
      await open(t, person: friend, draft: 'We won');
      var g = await held(t, 700);
      await g.moveBy(const Offset(-220, -260));
      await t.pump();
      await g.up();
      await settle(t);
      expect(friends.routed, isEmpty);
      expect(words(t), 'We won');
      g = await held(t, 200);
      await g.moveTo(t.getCenter(find.byType(ToneBox)));
      await t.pump();
      await g.up();
      await settle(t);
      expect(friends.routed, isEmpty);
      expect(find.text('Send later'), findsOneWidget);
      await close(t);
    });

    testWidgets('a text to a number has Send later alone', (t) async {
      sendsLater();
      await open(t, draft: 'We won');
      await t.longPress(hold);
      await settle(t);
      expect(growing, findsNothing);
      expect(find.text('Send later'), findsOneWidget);
      await close(t);
    });

    testWidgets('it stands large in the chat, and is edited and quoted by its words alone', (t) async {
      final lines = [_line('We won (sent with Slam effect)', id: 1), _line('We won again', id: 2)];
      await open(t, person: friend, lines: lines);
      double size(String of) => t.renderObject<RenderParagraph>(find.descendant(of: find.text(of, findRichText: true), matching: find.byType(RichText), matchRoot: true).first).text.style!.fontSize!;
      expect(size('We won'), greaterThan(size('We won again') * 2.5));
      expect(messageLine('We won (sent with Slam effect)'), 'We won');
      expect(reactionSnippet('Loved “We won (sent with Slam effect)”'), 'Reacted ❤️ to “We won”');
      await choose(t, 'We won', 'Edit');
      expect(words(t), 'We won');
      await close(t);
    });
  }
  for (final accepted in [true, false]) {
    testWidgets('a delayed Google group reply leaves the next draft intact (accepted $accepted)', (t) async {
      await open(t, person: groupWriter, draft: 'First reply');
      final pending = phone.sending = Completer<void>();
      if (!accepted) phone.errors.add('sendGmGroup');
      await tap(t, _key('send'));
      expect(words(t), 'First reply');
      expect(phone.args('sendGmGroup').single, {
        'thread': 9,
        'conv': groupWriter.gmGroup,
        'body': 'First reply',
        'attachments': [],
      });
      await t.enterText(find.byType(EditableText), 'New draft');
      pending.complete();
      await settle(t);
      await t.pump(const Duration(seconds: 1));
      expect(words(t), 'New draft');
      expect(phone.args('setDraft').last['text'], 'New draft');
      expect(phone.args('sendGmGroup'), hasLength(1));
      expect(phone.args('send'), isEmpty);
      if (!accepted) expect(find.textContaining('sendGmGroup refused'), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('an in-place group change keeps the draft when the previous destination accepts it', (t) async {
    await open(t, person: groupWriter, draft: 'New meeting point');
    final pending = phone.sending = Completer<void>();
    await tap(t, _key('send'));
    expect(phone.args('sendGmGroup').single['conv'], groupWriter.gmGroup);
    const other = Person(address: _mayaAddress, name: 'Maya', gmGroup: 'gm:shortcut:other');
    t.widget<ThreadScreen>(find.byType(ThreadScreen)).people[0] = other;
    pending.complete();
    await settle(t);
    expect(words(t), 'New meeting point');
    await tap(t, _key('send'));
    expect(phone.args('sendGmGroup').map((args) => args['conv']), [groupWriter.gmGroup, other.gmGroup]);
    expect(phone.args('send'), isEmpty);
    await close(t);
  });

  testWidgets('a Google group text retry removes the failed copy only after acceptance', (t) async {
    await open(t, person: groupWriter, lines: [_line('Keep this group', state: 'failed')]);
    final pending = phone.sending = Completer<void>();
    await choose(t, 'Keep this group', 'Send again');
    expect(phone.args('sendGmGroup').single['conv'], groupWriter.gmGroup);
    expect(phone.args('sendGmGroup').single['body'], 'Keep this group');
    expect(phone.args('deleteMessage'), isEmpty);
    pending.complete();
    await settle(t);
    expect(phone.args('deleteMessage').single, {'kind': 'sms', 'id': 6, 'address': _mayaAddress});
    expect(phone.args('send'), isEmpty);
    await close(t);
  });

  testWidgets('a Google group retry never sends a caption without its attachment', (t) async {
    await open(t, person: groupWriter, lines: [
      {
        ..._line('Trip notes', kind: 'mms', state: 'failed'),
        'parts': [
          {'id': 20, 'type': 'application/pdf', 'name': 'notes.pdf'},
        ],
      },
    ]);
    await choose(t, 'Trip notes', 'Send again');
    expect(find.textContaining(gmGroupUnavailable), findsOneWidget);
    expect(phone.args('sendGmGroup'), isEmpty);
    expect(phone.args('resendMms'), isEmpty);
    expect(phone.args('send'), isEmpty);
    expect(phone.args('deleteMessage'), isEmpty);
    expect(phone.messages.single['parts'], isNotEmpty);
    await close(t);
  });

  testWidgets('a group attributes typing by member, restores a refused message, and never falls back to SMS', (
    t,
  ) async {
    final groups = ChatGroup(9)..connected = false;
    final group = groups.group;
    await open(t);
    final typing = Typing.instance;
    addTearDown(typing.clear);
    typing.heard(Typing.groupChat(group.id), 'demo-maya', on: true);
    await settle(t);
    expect(find.text('Maya is typing…'), findsOneWidget);
    typing.clear();
    await t.enterText(find.byType(EditableText), 'Meet outside');
    await settle(t);
    await tap(t, _key('send'));
    expect(words(t), 'Meet outside');
    expect(find.textContaining('group of friends needs'), findsOneWidget);
    expect(groups.typing.first, (group.id, true));
    groups.connected = true;
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, _key('send'));
    expect(words(t), isEmpty);
    expect(groups.sent, [(group.id, 'Meet outside'), (group.id, 'Meet outside')]);
    expect(groups.typing.last, (group.id, false));
    expect(phone.args('send'), isEmpty);
    await close(t);
  });

  for (final action in ['Members', 'Join voice', 'Call the group']) {
    testWidgets('the group title offers $action without leaving a call behind when offline', (t) async {
      final group = ChatGroup(9).group;
      expect(Voice.instance.route, isNull);
      await open(
        t,
        app: AppState()
          ..set('look', 'orbit')
          ..set('theme', 'dark'),
      );
      await tap(t, find.text(group.name).first);
      await tap(t, find.text(action).last);
      if (action == 'Members') {
        expect(t.widget<ChatSettingsScreen>(find.byType(ChatSettingsScreen)).thread, group.thread);
      } else {
        expect(find.textContaining("relay server isn't connected"), findsOneWidget);
        expect(Voice.instance.session, isNull);
      }
      expect(phone.args('send'), isEmpty);
      await close(t);
    });
  }

  testWidgets('a separate group share uses the group channel while a draft stays in place', (t) async {
    final groups = ChatGroup(9);
    await open(t, app: chatWithVault(), draft: 'Still writing');
    await tap(t, _key('vault'));
    final page = find.byType(VaultScreen);
    final chat = t.widget<VaultScreen>(page).chat!;
    expect(chat.unencrypted, isFalse);
    expect(chat.destination, contains('group:'));
    await chat.send('Example text');
    Navigator.of(t.element(page)).pop();
    await settle(t);
    expect(groups.sent, [(groups.group.id, 'Example text')]);
    expect(phone.args('send'), isEmpty);
    expect(words(t), 'Still writing');
    await close(t);
  });

  testWidgets('leaving before the phone returns the saved draft keeps its words', (t) async {
    final read = Completer<void>();
    await open(t, kept: 'Earlier words', draftRead: read);
    expect(phone.args('draft'), isNotEmpty);
    expect(words(t), isEmpty);
    await close(t);
    read.complete();
    await t.pump();
    expect(phone.args('setDraft'), isEmpty);
  });

  testWidgets('focusing an empty composer does not erase an unavailable draft', (t) async {
    await open(t);
    await t.tap(find.byType(EditableText));
    await t.pump(const Duration(seconds: 1));
    await close(t);
    expect(phone.args('setDraft'), isEmpty);
  });

  testWidgets('deliberately clearing a saved draft persists even on immediate departure', (t) async {
    await open(t, kept: 'Earlier words');
    expect(words(t), 'Earlier words');
    await t.enterText(find.byType(EditableText), '');
    await close(t);
    expect(phone.args('setDraft').last, {'thread': 9, 'text': ''});
  });

  testWidgets('a late draft cannot replace text deliberately typed then cleared', (t) async {
    final read = Completer<void>();
    await open(t, kept: 'Earlier words', draftRead: read);
    await t.enterText(find.byType(EditableText), 'Changed');
    await t.enterText(find.byType(EditableText), '');
    read.complete();
    await t.pump();
    expect(words(t), isEmpty);
    await close(t);
    expect(phone.args('setDraft').last, {'thread': 9, 'text': ''});
  });

  testWidgets('restoring a local or synced draft stays private until the first actual edit', (t) async {
    friends.connected = true;
    await open(t, kept: 'Local draft', privacy: {'state': 'on'});
    expect(words(t), 'Local draft');
    expect(friends.typing, isEmpty);
    final synced = t.widget<SyncedDraft>(find.byType(SyncedDraft));
    expect(synced.chat, Typing.friendChat(_maya.address));
    synced.restore('Remote draft');
    await settle(t);
    expect(words(t), 'Remote draft');
    expect(friends.typing, isEmpty);
    expect(synced.controller.selection.baseOffset, 'Remote draft'.length);
    await t.enterText(find.byType(EditableText), 'Remote draft edited');
    await settle(t);
    expect(friends.typing, [(_maya.address, true)]);
    await t.enterText(find.byType(EditableText), '');
    await settle(t);
    expect(friends.typing, [(_maya.address, true), (_maya.address, false)]);
    expect(phone.args('send'), isEmpty);
    await close(t);
  });

  testWidgets('typing is attributed to this friend only and disappears when writing stops', (t) async {
    friends.connected = true;
    final typing = Typing.instance;
    addTearDown(typing.clear);
    await open(t, privacy: {'state': 'on'});
    typing.heard(Typing.friendChat('+15550100100'), 'elsewhere', on: true);
    await settle(t);
    expect(find.textContaining('is typing'), findsNothing);
    typing.heard(Typing.friendChat(_maya.address), 'here', on: true);
    await settle(t);
    expect(find.text('Maya Chen is typing…'), findsOneWidget);
    typing.heard(Typing.friendChat(_maya.address), 'here', on: false);
    typing.clear();
    await settle(t);
    expect(find.textContaining('is typing'), findsNothing);
    await close(t);
  });

  testWidgets('only one microphone request is pending and closing before approval discards the late recording', (
    t,
  ) async {
    await open(t);
    final pending = phone.microphone = Completer<bool>();
    await tap(t, _key('mic'));
    await tap(t, _key('mic'));
    await close(t);
    pending.complete(true);
    await settle(t);
    expect(phone.args('voiceStart'), hasLength(1));
    expect(phone.args('voiceCancel'), hasLength(1));
  });

  testWidgets('a microphone refusal can be followed by a fresh recording, discard, and a system interruption', (
    t,
  ) async {
    await open(t);
    phone.microphone = Completer<bool>()..complete(false);
    await tap(t, _key('mic'));
    expect(find.byType(VoiceRecorder), findsNothing);
    phone.microphone = null;
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, _key('mic'));
    await tap(t, _icon('Discard the recording'));
    expect(phone.args('voiceCancel'), hasLength(1));
    await tap(t, _key('mic'));
    Sms.instance.voiceStopped.add(null);
    await settle(t);
    expect(find.byType(VoiceRecorder), findsNothing);
    expect(find.textContaining('thrown away'), findsOneWidget);
    expect(phone.args('voiceSend'), isEmpty);
    await close(t);
  });

  for (final refused in [false, true]) {
    testWidgets('voice send goes to the current recipient and restores the controls (refused $refused)', (t) async {
      await open(t);
      if (refused) phone.errors.add('voiceSend');
      await tap(t, _key('mic'));
      await tap(t, _icon('Send voice message'));
      expect(phone.args('voiceSend').single['addresses'], [_maya.address]);
      expect(find.textContaining('send the voice message'), refused ? findsOneWidget : findsNothing);
      expect(_key('mic'), findsOneWidget);
      await close(t);
    });
  }

  for (final correction in [false, true]) {
    testWidgets('saving an edit preserves the draft, keeps the original and sends only with consent ($correction)', (
      t,
    ) async {
      await open(t, lines: [_line('Half past six')], draft: 'my draft');
      await choose(t, 'Half past six', 'Edit');
      expect(words(t), 'Half past six');
      await t.enterText(find.byType(EditableText), '  Half past five  ');
      await tap(t, _key('send'));
      await tap(t, find.text(correction ? 'Send correction' : 'Change on this phone only'));
      expect(words(t), 'my draft');
      expect(phone.args('editMessage').single, {'id': 6, 'kind': 'sms', 'body': 'Half past five'});
      expect(phone.args('send'), hasLength(correction ? 1 : 0));
      if (correction) expect(phone.args('send').single['body'], contains('Half past five'));
      await choose(t, 'Half past five', 'Show original', pointer: true);
      await tap(t, find.text('Copy original'));
      expect(phone.copied, ['Half past six']);
      await close(t);
    });
  }
  testWidgets('cancelling or saving unchanged text never edits the phone copy', (t) async {
    await open(t, lines: [_line('Dinner')], draft: 'Another thought');
    for (final action in [_icon('Stop editing'), _key('send')]) {
      await choose(t, 'Dinner', 'Edit');
      await tap(t, action);
      expect(words(t), 'Another thought');
    }
    expect(phone.args('editMessage'), isEmpty);
    await close(t);
  });
  testWidgets('a failed edit is shown and does not send a misleading correction', (t) async {
    await open(t, lines: [_line('Dinner')], draft: 'Another thought');
    phone.errors.add('editMessage');
    await choose(t, 'Dinner', 'Edit');
    await t.enterText(find.byType(EditableText), 'Breakfast');
    await tap(t, _key('send'));
    await tap(t, find.text('Send correction'));
    expect(find.textContaining('editMessage refused'), findsOneWidget);
    expect(phone.args('send'), isEmpty);
    expect(words(t), 'Another thought');
    await close(t);
  });

  test('Retrying an MMS by id does not need the thread contacts to have loaded', () async {
    final calls = <String>[];
    await sendTo(Asks.again, const [], '', resend: () async => calls.add('resend'), deleteOld: () async => calls.add('delete'));
    expect(calls, ['resend']);
  });

  for (final kind in ['sms', 'mms']) {
    for (final edit in [false, true]) {
      testWidgets('retrying $kind keeps its transport and original attachments (edit $edit)', (t) async {
        await open(
          t,
          lines: [_line('Try again', kind: kind, state: 'failed')],
        );
        await choose(t, 'Try again', edit ? 'Edit and send again' : 'Send again');
        if (edit) {
          await t.enterText(find.byType(EditableText), 'Changed before retry');
          await tap(t, _key('send'));
        }
        if (kind == 'mms') {
          expect(phone.args('resendMms').single, {'id': 6, 'body': edit ? 'Changed before retry' : null});
          expect(phone.args('deleteMessage'), isEmpty);
          expect(phone.args('send'), isEmpty);
        } else {
          expect(phone.args('deleteMessage').single, {'kind': 'sms', 'id': 6, 'address': _mayaAddress});
          expect(phone.args('send').single['body'], edit ? 'Changed before retry' : 'Try again');
        }
        await close(t);
      });
    }
  }

  testWidgets('a failed image picker leaves the draft intact and the next pick is still accepted', (t) async {
    await open(t, draft: 'Caption');
    phone.errors.add('pickImages');
    await tap(t, _key('plus'));
    expect(t.takeException(), isNull);
    expect(words(t), 'Caption');
    phone.errors.clear();
    phone.picks.addAll([for (int i = 1; i <= 7; i++) 'doc-$i.txt']);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, _key('plus'));
    await tap(t, _key('send'));
    expect(phone.args('send').single['attachments'], phone.picks.take(5));
    await close(t);
  });

  testWidgets('a direct send already in progress cannot be routed by a replacement thread ID', (t) async {
    phone = _Phone()..install();
    final active = ValueNotifier(9);
    addTearDown(active.dispose);
    await pumpScreen(
      t,
      await loadSheet(t),
      ValueListenableBuilder<int>(
        valueListenable: active,
        builder: (_, thread, _) => ThreadScreen(thread: thread, people: const [_maya], draft: 'Earlier reply'),
      ),
      AppState(),
    );
    final route = friends.checkingRoute = Completer<bool>();
    await tap(t, _key('send'));
    expect(phone.args('send'), isEmpty);
    active.value = 12;
    await settle(t);
    expect(t.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, 12);
    route.complete(false);
    await settle(t);
    expect(phone.args('send').single['thread'], 9);
    expect(phone.args('send').single['body'], 'Earlier reply');
    await close(t);
  });

  testWidgets('a direct send already in progress keeps its original thread after the page closes', (t) async {
    await open(t, draft: 'Meet shortly');
    final route = friends.checkingRoute = Completer<bool>();
    await tap(t, _key('send'));
    expect(phone.args('send'), isEmpty);
    await close(t);
    route.complete(false);
    await settle(t);
    expect(phone.args('send').single, {
      'addresses': [_maya.address],
      'body': 'Meet shortly',
      'attachments': [],
      'thread': 9,
    });
    expect(t.takeException(), isNull);
  });

  testWidgets('a delayed refusal preserves a newer draft and offers the unsent text to copy', (t) async {
    await open(t, draft: 'Unsent');
    final pending = phone.sending = Completer<void>();
    phone.errors.add('send');
    await tap(t, _key('send'));
    await t.enterText(find.byType(EditableText), 'Next thought');
    pending.complete();
    await settle(t);
    expect(words(t), 'Next thought');
    await tap(t, find.text('Copy unsent text'));
    expect(phone.copied, ['Unsent']);
    await close(t);
  });

  testWidgets('a failed reply restores the quoted message and draft for retry', (t) async {
    await open(t, lines: [_line('Ready?', mine: false)]);
    await choose(t, 'Ready?', 'Reply');
    await t.enterText(find.byType(EditableText), 'Yes indeed');
    await settle(t);
    phone.errors.add('send');
    await tap(t, _key('send'));
    expect(words(t), 'Yes indeed');
    expect(find.text('Replying to Maya Chen'), findsOneWidget);
    phone.errors.clear();
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, _key('send'));
    final attempts = phone.args('send').map((a) => a['body']);
    expect(attempts, hasLength(2));
    expect(attempts.last, attempts.first);
    expect(attempts.first, contains('Ready?'));
    expect(attempts.first, contains('Yes indeed'));
    expect(find.text('Replying to Maya Chen'), findsNothing);
    await close(t);
  });

  testWidgets('changing the proposal during validation unlocks send without requiring another keystroke', (t) async {
    final validation = Completer<bool>();
    await open(t, draft: 'First draft', validate: () => validation.future);
    await tap(t, _key('send'));
    await t.enterText(find.byType(EditableText), 'A better idea');
    await settle(t);
    validation.complete(true);
    await settle(t);
    expect(phone.args('send'), isEmpty);
    expect(words(t), 'A better idea');
    expect(_key('send').hitTestable(), findsOneWidget);
    await tap(t, _key('send'));
    expect(phone.args('send').single['body'], 'A better idea');
    await close(t);
  });

  testWidgets('draft validation recovers from failure, rejects stale content and permits a later retry', (t) async {
    int checked = 0;
    await open(
      t,
      draft: 'Proposal',
      validate: () async {
        if (++checked == 1) throw StateError('Topic unavailable');
        return checked > 2;
      },
    );
    for (final text in ['check this update', 'out of date']) {
      await tap(t, _key('send'));
      expect(t.takeException(), isNull);
      expect(find.textContaining(text), findsOneWidget);
      expect(phone.args('send'), isEmpty);
      expect(words(t), 'Proposal');
      await t.pump(const Duration(seconds: 6));
      await settle(t);
    }
    await tap(t, _key('send'));
    expect(phone.args('send').single['body'], 'Proposal');
    await close(t);
  });

  testWidgets('reporting a username message selects the right author and keeps the surrounding context in order', (
    t,
  ) async {
    const friend = Person(address: '@maya', name: 'Maya');
    await open(
      t,
      person: friend,
      lines: [
        _line('After', id: 3, address: friend.address),
        _line('Report this', id: 2, address: friend.address, mine: false),
        _line('Before', id: 1, address: friend.address),
      ],
    );
    await choose(t, 'Report this', 'Report');
    final target = t.widget<ReportForm>(find.byType(ReportForm)).target;
    expect(target.username, 'maya');
    expect(target.messages.map((m) => m.text), ['Before', 'Report this', 'After']);
    expect(target.messages.singleWhere((m) => m.reported).text, 'Report this');
    expect(phone.args('send'), isEmpty);
    await close(t);
  });

  for (final direction in TextDirection.values) {
    testWidgets('flat read indicators start under the words and only the author shows the time ($direction)', (t) async {
      await open(t, direction: direction, lines: [{..._line('Good news', state: 'read'), 'via': 'net'}]);
      final time = find.textContaining(messageWhen(DateTime(2026, 7, 2, 8, 6)));
      expect(time, findsOneWidget);
      final words = t.getRect(find.text('Good news'));
      final ticks = t.getRect(find.byType(MessageTicks));
      expect(t.getCenter(time).dy, lessThan(words.top));
      expect(ticks.top, greaterThanOrEqualTo(words.bottom));
      if (direction == TextDirection.rtl) {
        expect(ticks.right, closeTo(words.right, 0.5));
      } else {
        expect(ticks.left, closeTo(words.left, 0.5));
      }
      expect(find.text('Read'), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('a screen reader is told which of a chat\'s messages went by the internet', (t) async {
    final told = find.bySemanticsLabel(RegExp('Sent over the internet, '));
    await open(t, lines: [{..._line('Good news', state: 'delivered'), 'via': 'net'}]);
    expect(t.getSemantics(told).label, contains('Sent over the internet, Delivered'));
    expect(find.text(messageWhen(DateTime(2026, 7, 2, 8, 6))), findsOneWidget);
    await close(t);
    await open(t, lines: [_line('Good news', state: 'delivered')]);
    expect(told, findsNothing);
    expect(find.text(messageWhen(DateTime(2026, 7, 2, 8, 6))), findsOneWidget);
    await close(t);
  });

  testWidgets('image plugin offers carrier pictures and opens a reaction draft without sending', (t) async {
    pictureDirectory();
    await open(t,app: chatWithImagePlugin(),lines: [_line('Good news', mine:false,id:1)]);
    await tap(t,_key('plus'));
    await tap(t,find.text('Create with Art Room'));
    expect(t.widget<McpImagePanel>(find.byType(McpImagePanel)).notice,contains('MMS'));
    await finishImage(t,McpImageKind.image,cancel:true);
    await t.longPress(find.text('Good news'));
    await settle(t);
    await tap(t,_press('More reactions'));
    await tap(t,find.text('Create a reaction image'));
    await finishImage(t,McpImageKind.reaction);
    expect(phone.args('sendPictures'),isEmpty);
    await close(t);
  });

  testWidgets('image plugin offers stickers from carrier picker', (t) async {
    pictureDirectory();
    await t.runAsync(stickerPacks);
    await open(t,app:chatWithImagePlugin());
    await tap(t, _key('stickers'));
    await t.runAsync(stickerPacks);
    await settle(t);
    await tap(t, find.text('Create with Art Room'));
    await finishImage(t,McpImageKind.sticker);
    expect(phone.args('sendPictures'),isEmpty);
    await close(t);
  });

  testWidgets('the reaction picker sends the phone text and removes only our own reaction', (t) async {
    await open(t, lines: [_line('Good news', mine: false, id: 1)]);
    await t.longPress(find.text('Good news'));
    await settle(t);
    await tap(t, _press('React 👍'));
    expect(phone.args('send').single['body'], 'Liked “Good news”');

    phone.messages.insertAll(0, [_line('Loved “Good news”', mine: false, id: 3), _line('Liked “Good news”', id: 2)]);
    Sms.instance.changes.add(9);
    await settle(t);
    expect(find.text('Liked “Good news”'), findsNothing);
    await tap(t, find.text('❤️').first);
    expect(find.text('👍   You'), findsOneWidget);
    expect(find.text('❤️   Maya Chen'), findsOneWidget);
    await tap(t, find.text('👍   You'));
    await t.longPress(find.text('Good news'));
    await settle(t);
    await tap(t, _press('Remove 👍'));
    expect(phone.args('send').last['body'], 'Removed a like from “Good news”');
    await close(t);
  });

  testWidgets('a rejected reaction surfaces the phone error without changing the message', (t) async {
    await open(t, lines: [_line('Good news', mine: false)]);
    phone.errors.add('send');
    await t.tap(find.text('Good news'), buttons: kSecondaryButton);
    await settle(t);
    await tap(t, _press('React 👍'));
    expect(find.textContaining('send the reaction'), findsOneWidget);
    expect(find.text('Good news'), findsOneWidget);
    expect(phone.args('send').single['body'], 'Liked “Good news”');
    await close(t);
  });

  for (final refused in [false, true]) {
    testWidgets('the sticker selected from the grid is sent with its actual bytes (refused $refused)', (t) async {
      final first = (await t.runAsync(stickerPacks))!.first;
      final asset = first.stickers.first;
      final data = (await t.runAsync(() => rootBundle.load(asset)))!;
      await open(t);
      if (refused) phone.errors.add('sendSticker');
      await tap(t, _key('stickers'));
      expect(find.byType(StickerSheet), findsOneWidget);
      await t.runAsync(stickerPacks);
      await settle(t);
      expect(find.byKey(ValueKey(first.id)), findsOneWidget);
      await tap(t, _press('${first.name} sticker 1'));
      for (int i = 0; i < 30 && phone.args('sendSticker').isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await t.pump();
      }
      await settle(t);
      final sent = phone.args('sendSticker').single;
      expect(sent['name'], stickerName(asset));
      expect(sent['picture'], data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      expect(sent['addresses'], [_maya.address]);
      expect(find.textContaining('send the sticker'), refused ? findsOneWidget : findsNothing);
      expect(find.byType(StickerSheet), findsNothing);
      await close(t);
    });
  }

  for (final transcript in [false, true]) {
    testWidgets('an unavailable MMS offers a real download retry and explains the failure (transcript $transcript)', (
      t,
    ) async {
      await open(
        t,
        transcript: transcript,
        lines: [
          _line('Photos', mine: false, kind: 'mms', state: 'pending_download'),
          {..._line('Missed call', mine: false, id: 5), 'notice': 'call'},
          {
            ..._line('Previous words', id: 4, original: 'My words'),
            'parts': [
              {'id': 31, 'type': 'application/pdf', 'name': 'extra.pdf'},
            ],
          },
        ],
      );
      expect(find.textContaining('Missed call', findRichText: true), findsWidgets);
      expect(find.textContaining('extra.pdf'), findsWidgets);
      if (transcript) {
        final rows = t.widgetList<MessageLine>(find.byType(MessageLine));
        expect(rows.map((m) => m.body), containsAll(['Photos', 'Previous words']));
      }
      phone.errors.add('retryDownload');
      await tap(t, find.text('Try again'));
      expect(phone.args('retryDownload').single, {'id': 6});
      expect(find.textContaining('retryDownload refused'), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('a voice message identifies its sender by address when the thread has no contacts', (t) async {
    phone = _Phone()
      ..messages.add({
        ..._line('', mine: false, kind: 'mms'),
        'parts': [
          {'id': 20, 'type': 'audio/aac', 'name': 'audio.aac'},
        ],
      })
      ..install();
    await pumpScreen(t, await loadSheet(t), const ThreadScreen(thread: 9, people: []), AppState());
    final bubble = t.widget<VoiceBubble>(find.byType(VoiceBubble));
    expect(bubble.speaker?.address, _mayaAddress);
    await close(t);
  });

  testWidgets('a transcript presents incoming and sent media in order, with the phone reaction attribution', (t) async {
    await open(
      t,
      transcript: true,
      lines: [
        {
          ..._line('Audio and clip', mine: false, kind: 'mms', reactions: ['😮']),
          'parts': [
            {'id': 20, 'type': 'audio/aac', 'name': 'audio.aac'},
            {'id': 21, 'type': 'video/mp4', 'name': 'test.mp4'},
          ],
        },
        {
          ..._line('Stickers', id: 5, kind: 'mms'),
          'parts': [
            {'id': 18, 'type': 'image/png', 'name': 'ghost-sticker-1.png'},
            {'id': 19, 'type': 'image/png', 'name': 'photograph.png'},
          ],
        },
      ],
    );
    final rows = t.widgetList<MessageLine>(find.byType(MessageLine)).toList();
    expect(rows.firstWhere((r) => r.body == 'Audio and clip').media, hasLength(2));
    expect(rows.firstWhere((r) => r.body == 'Stickers').media, hasLength(2));
    expect(find.byType(VoiceBubble), findsOneWidget);
    await tap(t, find.text('😮'));
    expect(find.text('😮   Someone'), findsOneWidget);
    await close(t);
  });

  test('microphone permission guidance refers to the recording device', () {
    for (final os in {
      'macos': 'System Settings',
      'windows': 'Windows Settings',
      'ios': 'iPhone',
      'android': 'Android',
      'linux': 'microphone input',
      'web': 'browser',
    }.entries) {
      expect(micRefusedWords(operatingSystem: os.key), contains(os.value));
    }
    expect(micRefusedWords(), micRefusedWords(operatingSystem: PlatformInfo.operatingSystem));
  });

  testWidgets('a voice attachment menu copies only its filename, plays the right part and reports missing data', (
    t,
  ) async {
    await open(
      t,
      transcript: true,
      lines: [
        {
          ..._line('Meeting notes', mine: false, kind: 'mms'),
          'parts': [
            {'id': 1609038, 'type': 'audio/aac', 'name': 'mobile/meeting.aac'},
          ],
        },
      ],
    );
    Future<void> menu(String label) async {
      await t.tap(find.byType(VoiceBubble), buttons: kSecondaryButton);
      await settle(t);
      await tap(t, find.text(label));
    }

    await menu('Copy file name');
    expect(phone.copied, ['meeting.aac']);
    await menu('Play');
    expect(phone.args('voicePlay').single['part'], 1609038);
    await t.pump(const Duration(seconds: 6));
    await menu('Save file');
    for (int i = 0; i < 20 && phone.args('part').isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await settle(t);
    }
    expect(find.text('File unavailable'), findsOneWidget);
    expect(phone.args('send'), isEmpty);
    await close(t);
  });

  testWidgets('a paired computer inserts an emoji at the current selection and restores the field focus', (t) async {
    final channel = Sms.calls;
    Sms.calls = _Paired(channel);
    addTearDown(() => Sms.calls = channel);
    await open(t, draft: 'Hello there');
    final field = find.byType(EditableText);
    final box = t.widget<EditableText>(field);
    box.controller.selection = const TextSelection(baseOffset: 6, extentOffset: 11);
    await tap(t, _key('emoji'));
    final picker = find.byType(EmojiSheet);
    t.widget<EmojiSheet>(picker).onPick('🌻');
    Navigator.of(t.element(picker)).pop();
    await settle(t);
    expect(words(t), 'Hello 🌻');
    expect(box.focusNode.hasFocus, isTrue);
    expect(phone.args('send'), isEmpty);
    await close(t);
  });

  for (final denied in [false, true]) {
    testWidgets(
      'a verification choice updates the correct conversation only after the phone accepts (denied $denied)',
      (t) async {
        await open(t, privacy: {'state': 'on', 'plain': 1, 'safety': '00000 11111 22222 33333 44444 55555'});
        if (denied) phone.errors.add('e2eVerify');
        await tap(t, find.textContaining('last text came without encryption'));
        await tap(t, find.text('Verify safety number'));
        expect(find.textContaining('Safety number with Maya Chen'), findsOneWidget);
        await tap(t, find.text('They match: mark as verified'));
        expect(t.takeException(), isNull);
        expect(phone.args('e2eVerify').single, {'address': _maya.address, 'verified': true});
        expect(phone.privacy['verified'] == true, !denied);
        if (denied) {
          expect(find.textContaining('update verification'), findsOneWidget);
        } else {
          await tap(t, find.textContaining('last text came without encryption'));
          expect(find.text('Safety number (verified)'), findsOneWidget);
        }
        await close(t);
      },
    );
  }

  for (final pending in [false, true]) {
    testWidgets('opening the privacy banner gives the right action without sending anything (pending $pending)', (
      t,
    ) async {
      await open(t, privacy: {'state': pending ? 'pending' : 'none', 'hasGhost': true});
      await tap(t, find.textContaining(pending ? 'wants to encrypt' : 'Encrypt this conversation'));
      expect(find.text(pending ? 'Accept and turn on' : 'Send my key'), findsOneWidget);
      expect(phone.args('e2eOffer'), isEmpty);
      await close(t);
    });
  }

  testWidgets('a transcript displays an incoming translation inline', (tester) async {
    const original = 'Hola, ¿cómo estás? ¿Vienes a la fiesta esta noche?';
    const translated = 'Hello, will you come to the party tonight?';
    final host = PluginRegistry.textHost;
    final registry = PluginRegistry.instance;
    final shown = ShownStore.instance;
    addTearDown(() {
      PluginRegistry.textHost = host;
      PluginRegistry.instance = registry;
      ShownStore.instance.dispose();
      ShownStore.instance = shown;
    });
    PluginRegistry.textHost = FakeHost({original: const DeviceTranslation('done', text: translated, from: 'es')});
    PluginRegistry.instance = PluginRegistry([const TranslatePlugin()]);
    ShownStore.instance = ShownStore();
    await open(tester, app: AppState()..set('plugin_translate', 'on'), transcript: true, lines: [_line(original, mine: false)]);
    await settle(tester);
    expect(find.textContaining(translated, findRichText: true), findsWidgets);
    expect(find.textContaining(original, findRichText: true), findsNothing);
    await close(tester);
  });

  testWidgets('a transcript shows the encrypted message notice in place of the unreadable body', (tester) async {
    await open(tester, transcript: true, lines: [
      {..._line('ghost:e1:abc', mine: false), 'encrypted': true, 'notice': 'undecryptable'},
    ]);
    expect(find.textContaining("can't be opened on this phone", findRichText: true), findsOneWidget);
    expect(find.textContaining('ghost:e1:', findRichText: true), findsNothing);
    await close(tester);
  });

  testWidgets('a failed privacy menu action leaves protection on and refreshes the message warning', (t) async {
    await open(t, privacy: {'state': 'on', 'plain': 1});
    phone.errors.add('e2eOff');
    await tap(t, find.textContaining('last text came without encryption'));
    await tap(t, find.text('Turn off encryption'));
    expect(t.takeException(), isNull);
    expect(phone.args('e2eOff').single['address'], _maya.address);
    expect(find.textContaining("Couldn't turn it off"), findsOneWidget);
    expect(find.text('Encrypted message'), findsOneWidget);
    expect(find.textContaining('last text came without encryption'), findsOneWidget);
    await close(t);
  });

  testWidgets(
    'a narrow voice bubble switches parts, follows playback and disables controls when playback is unavailable',
    (t) async {
      phone = _Phone()..install();
      final state = AppState();
      final sheet = await loadSheet(t);
      Future<void> show(int part, {bool playable = true, double width = 134}) => pumpScreen(
        t,
        sheet,
        Center(
          child: SizedBox(
            width: width,
            child: VoiceBubble(
              part: part,
              playable: playable,
              ground: const Color(0xFF003089),
              ink: const Color(0xFFFFFFFF),
              radius: BorderRadius.zero,
            ),
          ),
        ),
        state,
      );
      Future<void> play(int part, {int seconds = 2}) async {
        Sms.instance.voice.add(
          VoicePlayback(
            part: part,
            position: Duration(seconds: seconds),
            length: const Duration(seconds: 12),
            playing: true,
          ),
        );
        await settle(t);
      }

      await show(731);
      expect(find.text('Voice message'), findsOneWidget);
      await tap(t, _press('Play voice message'));
      expect(phone.args('voicePlay').single['part'], 731);
      await play(731);
      expect(find.text('0:02'), findsOneWidget);
      await t.tap(find.byType(VoiceBubble), buttons: kSecondaryButton);
      await settle(t);
      await tap(t, find.text('Pause'));
      expect(phone.args('voicePause'), hasLength(1));
      await play(732);
      expect(find.text('0:12'), findsOneWidget);
      await show(732);
      expect(find.text('0:12'), findsNothing);
      await show(732, playable: false);
      await play(732);
      expect(_press('Pause voice message'), findsNothing);
      expect(find.text('Voice message'), findsOneWidget);
      // A transcript can grow while playing. Its progress bar must follow the
      // active part even after the view switches from compact to full size.
      await show(732, width: 256);
      await play(732);
      await play(732, seconds: 9);
      expect(find.text('0:09'), findsOneWidget);
      expect(_press('Pause voice message'), findsOneWidget);
      await show(733);
      phone.errors.add('voicePlay');
      await tap(t, _press('Play voice message'));
      expect(find.textContaining('play it'), findsOneWidget);
      await close(t);
    },
  );

  for (final mode in ['none', 'pending']) {
    for (final refuse in [false, true]) {
      testWidgets('the privacy banner requests consent from the phone for $mode and reflects refusal ($refuse)', (
        t,
      ) async {
        await open(t, privacy: {'state': mode, 'hasGhost': true});
        if (refuse) phone.errors.add('e2eOffer');
        expect(find.text('Turn on'), findsOneWidget);
        await tap(t, find.text('Turn on'));
        expect(phone.args('e2eOffer').single['address'], _maya.address);
        if (refuse) {
          expect(find.textContaining('send the key'), findsOneWidget);
          expect(find.text('Turn on'), findsOneWidget);
        } else {
          expect(find.textContaining(mode == 'pending' ? 'Encryption is on with' : 'Key sent.'), findsOneWidget);
          expect(find.text('Turn on'), findsNothing);
        }
        await close(t);
      });
    }
  }

  for (final dismiss in [false, true]) {
    testWidgets('the plain text warning distinguishes dismissal from turning protection off ($dismiss)', (t) async {
      await open(t, privacy: {'state': 'on', 'plain': 2});
      expect(find.textContaining('last 2 texts'), findsOneWidget);
      await tap(t, dismiss ? _icon('Not now') : find.text('Turn off'));
      expect(phone.args(dismiss ? 'e2ePlainSeen' : 'e2eOff').single['address'], _maya.address);
      expect(phone.args(dismiss ? 'e2eOff' : 'e2ePlainSeen'), isEmpty);
      expect(find.textContaining('last 2 texts'), findsNothing);
      expect(find.text('Encrypted message'), dismiss ? findsOneWidget : findsNothing);
      await close(t);
    });
  }

  for (final answer in ['accept', 'decline', 'add']) {
    testWidgets('the $answer friend action targets just the person in this thread', (t) async {
      friends.reachable = true;
      await open(t, privacy: {'state': 'on', 'friend': answer == 'add' ? '' : 'invited'});
      if (answer == 'accept') {
        await tap(t, find.textContaining('wants to add you'));
        expect(friends.interactions, isEmpty);
      }
      await tap(t, switch (answer) {
        'decline' => _icon('Not now'),
        'accept' => find.text('Accept'),
        _ => find.text('Add friend'),
      });
      expect(friends.interactions, ['$answer ${_maya.address}']);
      expect(phone.args('send'), isEmpty);
      await close(t);
    });
  }

  for (final encrypted in [false, true]) {
    testWidgets(
      'the locked vault targets the current text recipient and keeps the draft separate (encrypted $encrypted)',
      (t) async {
        await open(t, app: chatWithVault(), draft: 'Held draft', privacy: {'state': encrypted ? 'on' : 'none'});
        await tap(t, _key('vault'));
        final page = find.byType(VaultScreen);
        final chat = t.widget<VaultScreen>(page).chat!;
        expect(chat.destination, _maya.address);
        expect(chat.unencrypted, !encrypted);
        expect(phone.args('send'), isEmpty);
        await chat.send('Example text');
        Navigator.of(t.element(page)).pop();
        await settle(t);
        expect(words(t), 'Held draft');
        expect(phone.args('send').single, {
          'thread': 9,
          'addresses': [_maya.address],
          'body': 'Example text',
          'attachments': [],
        });
        await close(t);
        await expectLater(chat.send('No longer here'), throwsStateError);
        expect(phone.args('send'), hasLength(1));
      },
    );
  }

  for (final encrypted in [false, true]) {
    testWidgets(
      'the multipart count updates for long drafts and submitting the keyboard action sends once (encrypted $encrypted)',
      (t) async {
        final app = AppState()..setFlag('enter_sends', true);
        await open(t, app: app, privacy: {'state': encrypted ? 'on' : 'none'});
        await t.enterText(find.byType(EditableText), 'a' * 161);
        await settle(t);
        expect(find.text(encrypted ? '2 texts once encrypted' : '161 · 2 texts'), findsOneWidget);
        await t.testTextInput.receiveAction(TextInputAction.send);
        await settle(t);
        expect(phone.args('send').single['body'], 'a' * 161);
        expect(find.textContaining('2 texts'), findsNothing);
        await close(t);
      },
    );
  }

  testWidgets('dismissing a suggested friend only clears the prompt in this thread', (t) async {
    final app = AppState();
    friends.reachable = true;
    await open(t, app: app, privacy: {'state': 'on'});
    await tap(t, find.textContaining('has Uplink too'));
    expect(friends.interactions, isEmpty);
    await tap(t, _icon('Not now'));
    expect(app.flag('friend_banner_9'), isFalse);
    expect(app.flag('friend_banner_10'), isTrue);
    expect(find.text('Add friend'), findsNothing);
    expect(friends.interactions, isEmpty);
    await close(t);
  });

  testWidgets('choosing Not now suppresses only the offer for this conversation', (t) async {
    final app = AppState();
    await open(t, app: app, privacy: {'state': 'none', 'hasGhost': true});
    await tap(t, _icon('Not now'));
    expect(app.flag('e2e_banner_9'), isFalse);
    expect(app.flag('e2e_banner_10'), isTrue);
    expect(find.text('Turn on'), findsNothing);
    expect(phone.args('e2eOffer'), isEmpty);
    await close(t);
  });

  testWidgets('waiting for friend approval is distinguished from a request that can be accepted', (t) async {
    await open(t, privacy: {'state': 'offered', 'friend': 'asked'});
    await tap(t, find.textContaining('Waiting for Maya Chen to accept.'));
    expect(friends.interactions, isEmpty);
    expect(find.textContaining('Waiting for Maya Chen to accept.'), findsOneWidget);
    expect(find.text('Accept'), findsNothing);
    await close(t);
  });

  testWidgets('picture attachment exposes both a carrier obstacle and privacy warning before send', (t) async {
    await open(t, privacy: {'state': 'on'}, carrier: {'dataOn': false});
    phone.picks.add('notes.txt');
    await tap(t, _key('plus'));
    expect(find.textContaining('Mobile data is off'), findsOneWidget);
    expect(find.textContaining('ordinary picture message'), findsOneWidget);
    expect(phone.args('send'), isEmpty);
    await tap(t, _press('Remove picture'));
    expect(find.textContaining('Mobile data is off'), findsNothing);
    expect(find.textContaining('ordinary picture message'), findsNothing);
    await close(t);
  });

  for (final reaction in ['👍', '🎈', '🦄']) {
    testWidgets('a desktop reaction ($reaction) affects only the message under the pointer', (t) async {
      final app = AppState()..setEffects(true);
      await open(t, app: app, lines: [_line('First', id: 2, mine: false), _line('Another', id: 1, mine: false)]);
      RightClick.watch();
      await t.tapAt(t.getCenter(find.text('First')), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
      await settle(t);
      if (reaction == '🎈') {
        await tap(t, find.text('Effects').last);
        await tap(t, find.text('Balloons').last);
      } else if (reaction == '🦄') {
        await tap(t, _press('More reactions'));
        final picker = find.byType(EmojiSheet);
        t.widget<EmojiSheet>(picker).onPick(reaction);
        await settle(t);
        expect(picker, findsNothing);
      } else {
        await tap(t, _press('React 👍'));
      }
      expect(phone.args('send').single['body'], reaction == '👍' ? 'Liked “First”' : 'Reacted $reaction to “First”');
      await close(t);
    });
  }

  for (final (status, button, operation, confirm) in [
    ('', 'Add friend', 'add', ''),
    ('invited', 'Accept friend request', 'accept', ''),
    ('asked', 'Take back friend request', 'remove', 'Take back'),
    ('yes', 'Remove friend', 'remove', 'Remove friend'),
  ]) {
    for (final refused in [false, true]) {
      testWidgets('chat settings sends only the confirmed $button action and handles refusal ($refused)', (t) async {
        friends.reachable = true;
        friends.refuseChange = refused;
        await open(t, privacy: {'state': 'on', 'friend': status});
        await tap(t, find.text('Maya Chen').first);
        expect(find.byType(ChatSettingsScreen), findsOneWidget);
        final before = phone.args('e2e').length;
        await t.dragFrom(const Offset(236, 810), const Offset(0, -523));
        await settle(t);
        await tap(t, find.text(button).first);
        if (confirm.isNotEmpty) {
          expect(friends.interactions, isEmpty);
          await tap(t, find.text(confirm).last);
        }
        expect(t.takeException(), isNull);
        expect(friends.interactions, ['$operation ${_maya.address}']);
        expect(phone.args('e2e').length, greaterThan(before));
        expect(find.textContaining('Friendship unavailable'), refused ? findsOneWidget : findsNothing);
        if (refused) expect(find.textContaining('are friends'), findsNothing);
        await close(t);
      });
    }
  }

  for (final (mode, prompt, action, expected) in [
    ('none', 'Encrypt this conversation', 'Send my key', 'e2eOffer'),
    ('pending', 'wants to encrypt', 'Accept and turn on', 'e2eOffer'),
    ('pending', 'wants to encrypt', 'Decline', 'e2eOff'),
    ('changed', 'sent a NEW encryption key', 'Accept the new key', 'e2eOffer'),
    ('offered', 'to accept encryption', 'Cancel', 'e2eOff'),
    ('offered', 'to accept encryption', 'Send the key again', 'e2eOffer'),
  ]) {
    testWidgets('the privacy menu asks the phone to $action for only this recipient', (t) async {
      await open(
        t,
        privacy: {'state': mode == 'changed' ? 'pending' : mode, 'changed': mode == 'changed', 'hasGhost': true},
      );
      if (mode == 'none') phone.errors.add('e2eOffer');
      await tap(t, find.textContaining(prompt).first);
      expect(phone.args(expected), isEmpty);
      await tap(t, find.text(action).last);
      expect(phone.args(expected).single['address'], _maya.address);
      expect(phone.args(expected == 'e2eOffer' ? 'e2eOff' : 'e2eOffer'), isEmpty);
      if (mode == 'none') expect(find.textContaining("Couldn't send the key"), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('the title context menu opens settings for the same person and refreshes on return', (t) async {
    await open(t, lines: [_line('Recent note')]);
    RightClick.watch();
    await t.tapAt(t.getCenter(find.text('Maya Chen').first), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await settle(t);
    await tap(t, find.text('Chat settings'));
    final screen = find.byType(ChatSettingsScreen);
    expect(t.widget<ChatSettingsScreen>(screen).thread, 9);
    final before = phone.args('e2e').length;
    Navigator.of(t.element(screen)).pop();
    await settle(t);
    expect(phone.args('e2e').length, greaterThan(before));
    await close(t);
  });

  testWidgets('send later schedules the current words and recipient without sending a text now', (t) async {
    final app = AppState();
    Scheduled.instance.start(app);
    addTearDown(Scheduled.instance.reset);
    await open(t, draft: '  Later please  ', app: app);
    await t.longPress(_key('send'));
    await settle(t);
    expect(find.text('Send later'), findsOneWidget);
    await tap(t, find.text('In 1 hour'));
    final item = Scheduled.instance.all.single;
    expect(item.target, _maya.address);
    expect(item.text, 'Later please');
    expect(words(t), isEmpty);
    expect(phone.args('send'), isEmpty);
    expect(phone.args('setDraft').last['text'], '');
    await close(t);
    Scheduled.instance.reset();
  });

  testWidgets('a reminder for a missing message targets the active chat only', (t) async {
    Snoozed.instance.reset();
    addTearDown(Snoozed.instance.reset);
    await open(t, lines: [_line('Most recent')]);
    Snoozed.instance.showOnOpen(Snoozed.text(11), 'sms:44');
    await settle(t);
    expect(find.textContaining('here any more'), findsNothing);
    Snoozed.instance.showOnOpen(Snoozed.text(9), 'sms:44');
    await settle(t);
    expect(find.textContaining('here any more'), findsOneWidget);
    await close(t);
  });

  test('the conversation retains recent file cards, evicts the least recently read and refreshes edits', () {
    final file = SpaceFile(
      id: 'ab' * 16,
      name: 'Grocery list.pdf',
      size: 322,
      mime: 'application/pdf',
      sha: 'cd' * 32,
      key: Uint8List(32),
      prefix: Uint8List(8),
      by: 'me',
      byName: 'Demo',
      at: 1795000000000,
    );
    final card = FileCard(seed: 'e1' * 32, files: [file]);
    final cards = ThreadFileCards();
    FileCard? read(int i) => cards.read('message-$i', card.words, 'me', i);
    final first = read(0)!;
    final second = read(1)!;
    for (var i = 2; i < 100; i++) {
      read(i);
    }
    expect(read(0), same(first));
    read(100);
    expect(read(1), isNot(same(second)));
    expect(read(0), same(first));
    expect(cards.read('message-0', 'replaced', 'me', 0), isNull);
    expect(read(0), isNot(same(first)));
  });

  for (final transcript in [false, true]) {
    testWidgets('a file sent by username renders its attachment without exposing card data (transcript $transcript)', (
      t,
    ) async {
      const person = Person(address: '@maya', name: 'Maya');
      final file = SpaceFile(
        id: 'ab' * 16,
        name: 'Grocery list.pdf',
        size: 322,
        mime: 'application/pdf',
        sha: 'cd' * 32,
        key: Uint8List(32),
        prefix: Uint8List(8),
        by: 'me',
        byName: 'Demo',
        at: 1795000000000,
      );
      final card = FileCard(seed: 'e1' * 32, files: [file]);
      await open(
        t,
        transcript: transcript,
        person: person,
        lines: [_line(card.words, address: person.address)],
      );
      expect(find.byType(SpaceChatFiles), findsOneWidget);
      expect(find.textContaining('Grocery list.pdf'), findsWidgets);
      expect(find.textContaining('e1' * 32), findsNothing);
      await t.longPress(find.byType(SpaceChatFiles));
      await settle(t);
      await tap(t, find.text('Copy text'));
      expect(phone.copied, [card.line]);
      if (!transcript) {
        // The PDF chip has its own file menu. A secondary press on the
        // enclosing message should offer only the card's public summary.
        final cardArea = find.byKey(const ValueKey('file-card-sms:6'));
        t.widget<GestureDetector>(cardArea).onSecondaryTap!();
        await settle(t);
        await tap(t, find.text('Copy text'));
        expect(phone.copied, [card.line, card.line]);
      }
      await close(t);
    });
  }

  for (final transcript in [true, false]) {
    testWidgets('tap to reveal uncovers only the selected message (transcript $transcript)', (t) async {
      await open(
        t,
        transcript: transcript,
        lines: [
          _line('Surprise (sent with Invisible Ink)', id: 2, mine: false),
          _line('Older words (sent with Invisible Ink)', id: 1, mine: false),
        ],
      );
      final reveal = find.textContaining('Tap to reveal', findRichText: true);
      expect(reveal, findsNWidgets(2));
      await tap(t, reveal.first);
      expect(reveal, findsOneWidget);
      await tap(t, reveal);
      expect(reveal, findsNothing);
      expect(find.textContaining('Surprise', findRichText: true), findsOneWidget);
      expect(find.textContaining('Older words', findRichText: true), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('a transcript with a missing attachment never loses the sender or the surrounding lines', (t) async {
    await open(
      t,
      transcript: true,
      lines: [
        _line('', mine: false, kind: 'mms'),
        _line('Recent note', id: 5),
      ],
    );
    expect(isDialup(t.element(find.byType(MessageLine).first)), isTrue);
    expect(find.textContaining('Maya Chen:', findRichText: true), findsOneWidget);
    expect(find.textContaining('Recent note', findRichText: true), findsOneWidget);
    await close(t);
  });

  for (final transcript in [true, false]) {
    testWidgets('A call notice supports copying without offering a reply or edit (transcript $transcript)', (t) async {
      await open(
        t,
        transcript: transcript,
        lines: [
          {..._line('Missed audio call', mine: false), 'notice': 'call'},
        ],
      );
      await t.longPress(find.textContaining('Missed audio call', findRichText: true).first);
      await settle(t);
      expect(find.text('Reply'), findsNothing);
      expect(find.text('Edit'), findsNothing);
      await tap(t, find.text('Copy text'));
      expect(phone.copied, ['Missed audio call']);
      expect(phone.args('send'), isEmpty);
      await close(t);
    });
  }

  testWidgets('The sent copy of a text replaces its pending row only once', (t) async {
    const body = 'New time after lunch';
    await open(t, draft: body);
    final sending = phone.sending = Completer<void>();
    await tap(t, _key('send'));
    expect(find.text(body), findsOneWidget);
    phone.messages.add({..._line(body), 'date': time.clock.now().millisecondsSinceEpoch});
    sending.complete();
    await settle(t);
    expect(find.text(body), findsOneWidget);
    await t.longPress(find.text(body));
    await settle(t);
    expect(find.text('Delete message'), findsOneWidget, reason: 'the confirmed row has a stable message ID');
    expect(phone.args('deleteMessage'), isEmpty);
    await close(t);
  });

  testWidgets('A Dial-Up transcript requests older rows once at its top and reveals the start when complete', (
    t,
  ) async {
    ScrollMemory.forget('sms:9');
    addTearDown(() => ScrollMemory.forget('sms:9'));
    await open(t, transcript: true, lines: [for (var i = 120; i > 0; i--) _line('Post $i', id: i)]);
    final shorter = phone.reading = Completer<void>();
    Sms.instance.changes.add(9);
    await settle(t);
    final history = phone.reading = Completer<void>();
    final scroll = t.widget<JumpToLatest>(find.byType(JumpToLatest)).controller;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await settle(t);
    expect(phone.args('messages').last['limit'], 120);
    shorter.complete();
    await settle(t);
    expect(phone.args('messages').last['limit'], 420);
    final count = phone.args('messages').length;
    scroll.jumpTo(scroll.position.maxScrollExtent - 1);
    await settle(t);
    expect(phone.args('messages').length, count);
    phone.messages.add(_line('The first post', id: 0));
    history.complete();
    await settle(t);
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await settle(t);
    expect(find.textContaining('The first post', findRichText: true), findsOneWidget);
    expect(phone.args('messages').length, count);
    await close(t);
  });

  const framePng = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

  testWidgets('Changing the caption reuses the video preview and removing it keeps the caption', (t) async {
    await open(t);
    var frames = 0;
    final bytes = base64Decode(framePng);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_desktop/system'),
      (call) async {
        if (call.method != 'videoFrame') return null;
        frames++;
        return bytes;
      },
    );
    // The native reader on macOS uses a channel. Elsewhere, a missing file
    // exercises the same draft UI without launching a platform player.
    final path = PlatformInfo.isMacOS ? 'test/fixtures/media/true.mp4' : 'missing-video.mp4';
    phone.picks.add(path);
    await tap(t, _key('plus'));
    final play = find.byWidgetPredicate((w) => w is AppIcon && w.icon == Lucide.play);
    if (PlatformInfo.isMacOS) {
      for (var i = 0; i < 100 && play.evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(frames, 1);
      expect(play, findsOneWidget);
    } else {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await settle(t);
      expect(find.text('missing-video.mp4'), findsOneWidget);
      expect(play, findsNothing);
    }
    await t.enterText(find.byType(EditableText), 'Still writing the caption');
    await settle(t);
    expect(frames, PlatformInfo.isMacOS ? 1 : 0);
    await tap(t, _press('Remove video'));
    expect(_press('Remove video'), findsNothing);
    expect(words(t), 'Still writing the caption');
    expect(phone.args('send'), isEmpty);
    await close(t);
  });

  testWidgets('a phone video reuses its thumbnail when the draft becomes a pending message', (t) async {
    final previous = NativeClient.overrideForTest;
    NativeClient.overrideForTest = NativeClient.android;
    addTearDown(() => NativeClient.overrideForTest = previous);
    await open(t);
    const path = 'test/fixtures/media/true.mp4';
    phone.videoFrame = base64Decode(framePng);
    phone.picks.add(path);
    await tap(t, _key('plus'));
    expect(phone.args('videoFrame').single['path'], path);
    final tile = find.byType(FutureBuilder<VideoPreview>);
    final draft = t.widget<FutureBuilder<VideoPreview>>(tile).future!;
    // The codec completes on the engine thread. Drain its callbacks and the
    // test microtasks until the same future the preview uses has resolved.
    VideoPreview? frame;
    unawaited(draft.then<void>((value) {
      frame = value;
    }));
    final watch = Stopwatch()..start();
    while (frame == null && watch.elapsed < const Duration(seconds: 10)) {
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
    }
    expect(frame?.picture, isNotNull);
    await t.pump();
    final play = find.descendant(
      of: tile,
      matching: find.byWidgetPredicate((w) => w is AppIcon && w.icon == Lucide.play),
    );
    expect(play, findsOneWidget);
    expect(find.descendant(of: tile, matching: find.byType(Image)), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'A short clip');
    await settle(t);
    await tap(t, _key('send'));
    expect(phone.args('send').single['attachments'], [path]);
    expect(_press('Remove video'), findsNothing);
    expect(phone.args('videoFrame'), hasLength(1));
    expect(phone.args('videoPreview'), isEmpty);
    expect(phone.args('photo'), isEmpty);
    await close(t);
  });

  testWidgets('a pending text only offers copying and never sends commands for a temporary id', (t) async {
    await open(t, draft: 'Queued words');
    final sending = phone.sending = Completer<void>();
    await tap(t, _key('send'));
    await t.longPress(find.text('Queued words'));
    await settle(t);
    expect(find.text('Edit'), findsNothing);
    expect(find.text('Delete message'), findsNothing);
    await tap(t, find.text('Copy text'));
    expect(phone.copied, ['Queued words']);
    sending.complete();
    await settle(t);
    expect(phone.args('deleteMessage'), isEmpty);
    await close(t);
  });

  testWidgets('a reaction that arrives while reading is folded once and attributed correctly', (t) async {
    await open(t, lines: [_line('Reading', id: 1)]);
    phone.messages.insert(0, {
      ..._line('Reacted ⚡ to “Reading”', mine: false, id: 2),
      'date': DateTime.now().millisecondsSinceEpoch,
    });
    for (int i = 0; i < 2; i++) {
      Sms.instance.changes.add(9);
      await settle(t);
      expect(find.text('Reacted ⚡ to “Reading”'), findsNothing);
      expect(find.text('⚡'), findsOneWidget);
    }
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, find.text('⚡'));
    expect(find.text('⚡   Maya Chen'), findsOneWidget);
    await close(t);
  });

  for (final group in [true, false]) {
    testWidgets('A failed retry keeps the previous copy until delivery succeeds (group $group)', (t) async {
      final members = group ? (ChatGroup(9)..connected = false) : null;
      await open(t, lines: [_line('Keep the draft', state: 'failed')]);
      if (!group) phone.errors.add('send');
      await choose(t, 'Keep the draft', 'Send again');
      expect(phone.args('deleteMessage'), isEmpty);
      expect(find.text('Keep the draft'), findsOneWidget);
      phone.errors.clear();
      members?.connected = true;
      await t.pump(const Duration(seconds: 6));
      await settle(t);
      await choose(t, 'Keep the draft', 'Send again');
      expect(phone.args('deleteMessage').single, {'kind': 'sms', 'id': 6, 'address': _mayaAddress});
      if (group) {
        expect(members!.sent.length, 2);
        expect(phone.args('send'), isEmpty);
      } else {
        expect(phone.args('send').length, 2);
      }
      await close(t);
    });
  }

  testWidgets('Retry waits for a pending send and reports a separate old-copy cleanup failure', (t) async {
    await open(t, lines: [_line('Try once', state: 'failed')]);
    phone.errors.add('deleteMessage');
    final pending = phone.sending = Completer<void>();
    await choose(t, 'Try once', 'Send again');
    expect(phone.args('send').length, 1);
    await choose(t, 'Try once', 'Send again');
    expect(phone.args('send').length, 1);
    pending.complete();
    await settle(t);
    expect(phone.args('deleteMessage').length, 1);
    expect(find.textContaining('Sent, but'), findsOneWidget);
    expect(find.textContaining('Couldn\'t send:'), findsNothing);
    await close(t);
  });

  testWidgets('Losing group membership closes the composer and rejects a retry without deleting it', (t) async {
    final groups = _ChangingGroup();
    await open(t, lines: [_line('Stay here', state: 'failed')]);
    expect(find.byType(EditableText), findsOneWidget);
    groups.revoke();
    await settle(t);
    expect(find.textContaining('no longer in this group'), findsOneWidget);
    await choose(t, 'Stay here', 'Send again');
    expect(phone.args('deleteMessage'), isEmpty);
    expect(phone.args('send'), isEmpty);
    expect(groups.sent, isEmpty);
    await close(t);
  });

  testWidgets('A device update during the first read retries that read and honors a late reminder', (t) async {
    final previous = Moves.instance;
    Moves.instance = Moves();
    addTearDown(() => Moves.instance = previous);
    Snoozed.instance.reset();
    addTearDown(Snoozed.instance.reset);
    final pending = Completer<void>();
    await open(t, firstRead: pending, lines: [_line('Arrived')]);
    expect(find.text('Arrived'), findsNothing);
    phone.retryRead = true;
    Snoozed.instance.showOnOpen(Snoozed.text(9), 'sms:45');
    await Moves.instance.take(await MoveStatement.make(KeysSigner(NetKeys.generate()), KeysSigner(NetKeys.generate())));
    await settle(t);
    pending.complete();
    await settle(t);
    expect(phone.args('messages').length, 2);
    expect(find.text('Arrived'), findsOneWidget);
    expect(find.textContaining('here any more'), findsOneWidget);
    await close(t);
  });

  testWidgets('Changing the reaction preference reloads the original texts while reading', (t) async {
    final app = AppState();
    await open(t, app: app, lines: [_line('Liked “Done”', id: 2, mine: false), _line('Done', id: 1)]);
    expect(find.text('👍'), findsOneWidget);
    app.setFlag('fold_reactions', false);
    await settle(t);
    expect(find.text('Liked “Done”'), findsOneWidget);
    app.setFlag('fold_reactions', true);
    await settle(t);
    expect(find.text('Liked “Done”'), findsNothing);
    expect(find.text('👍'), findsOneWidget);
    await close(t);
  });

  for (final action in ['Add friend', 'Accept', 'Not now']) {
    testWidgets('A refused $action request exposes the failure and leaves the choice available', (t) async {
      friends.reachable = true;
      friends.refuseChange = true;
      await open(t, privacy: {'state': 'on', 'friend': action == 'Add friend' ? '' : 'invited'});
      final button = action == 'Not now' ? _icon('Not now') : find.text(action);
      await tap(t, button);
      expect(friends.interactions, hasLength(1));
      expect(find.textContaining('Friendship unavailable'), findsOneWidget);
      expect(button, findsOneWidget);
      await close(t);
    });
  }

  testWidgets('The banner keeps the protection warning after a rejected turn-off request', (t) async {
    await open(t, privacy: {'state': 'on', 'plain': 2});
    phone.errors.add('e2eOff');
    await tap(t, find.text('Turn off'));
    expect(find.textContaining('e2eOff refused'), findsOneWidget);
    expect(find.textContaining('last 2 texts came without encryption'), findsOneWidget);
    await close(t);
  });

  testWidgets('A microphone exception leaves the composer ready for another attempt', (t) async {
    await open(t);
    phone.errors.add('voiceStart');
    await tap(t, _key('mic'));
    expect(find.text('voiceStart refused'), findsOneWidget);
    phone.errors.clear();
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, _key('mic'));
    expect(find.byType(VoiceRecorder), findsOneWidget);
    await tap(t, _icon('Discard the recording'));
    await close(t);
  });

  for (final action in ['more', 'reply', 'react-👍', 'react-more']) {
    testWidgets('The hover bar applies $action to the correct incoming text', (t) async {
      await open(t, lines: [_line('This one', mine: false), _line('The other one', id: 1)]);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: t.getCenter(find.text('This one')));
      await settle(t);
      await t.pump(const Duration(milliseconds: 210));
      await t.tap(find.byKey(ValueKey('hover-$action')), kind: PointerDeviceKind.mouse);
      await settle(t);
      await mouse.removePointer();
      switch (action) {
        case 'more':
          await tap(t, find.text('Copy text'));
          expect(phone.copied, ['This one']);
        case 'reply':
          expect(find.text('Replying to Maya Chen'), findsOneWidget);
          await tap(t, find.byKey(const ValueKey('thread-replying-stop')));
          expect(find.text('Replying to Maya Chen'), findsNothing);
        case 'react-👍':
          expect(phone.args('send').single['body'], 'Liked “This one”');
        case 'react-more':
          t.widget<EmojiSheet>(find.byType(EmojiSheet)).onPick('🌙');
          await settle(t);
          expect(phone.args('send').single['body'], 'Reacted 🌙 to “This one”');
      }
      await close(t);
    });
  }

  for (final picker in [false, true]) {
    testWidgets('The touch menu sends the selected reaction or screen effect (picker $picker)', (t) async {
      await open(t, app: AppState()..setEffects(true), lines: [_line('This one', mine: false)]);
      await t.longPress(find.text('This one'));
      await settle(t);
      if (picker) {
        await tap(t, _press('More reactions'));
        t.widget<EmojiSheet>(find.byType(EmojiSheet)).onPick('🌙');
        await settle(t);
      } else {
        await tap(t, find.text('Effects').last);
        await tap(t, find.text('Balloons').last);
      }
      expect(phone.args('send').single['body'], picker ? 'Reacted 🌙 to “This one”' : 'Reacted 🎈 to “This one”');
      await close(t);
    });
  }

  testWidgets('Message effects leave readable words without their transport suffix', (t) async {
    await open(t, app: AppState()..setEffects(true), lines: [_line('Hello (sent with Slam)', mine: false)]);
    expect(t.widget<BubbleEntrance>(find.byType(BubbleEntrance)).effect, BubbleEffect.slam);
    expect(find.text('Hello'), findsOneWidget);
    phone.messages.insert(
      0,
      _line('Happy birthday', mine: false, id: 7)..['date'] = DateTime.now().millisecondsSinceEpoch,
    );
    Sms.instance.changes.add(9);
    await settle(t);
    expect(find.text('Happy birthday'), findsOneWidget);
    await close(t);
  });

  for (final readable in [false, true]) {
    testWidgets('An MMS image opens with its own name or falls back to the file (readable $readable)', (t) async {
      await open(
        t,
        lines: [
          {
            ..._line('Picture', kind: 'mms', mine: false),
            'parts': [
              {'id': readable ? 1601 : 1602, 'name': 'memory.png', 'type': 'image/png'},
            ],
          },
        ],
      );
      final rendered = readable
          ? find.byWidgetPredicate((w) => w is RawImage && w.image != null && w.image!.width > 80)
          : find.byType(TextAttachmentPill);
      for (int i = 0; i < 80 && rendered.evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await settle(t);
      }
      expect(rendered, findsWidgets);
      if (readable) {
        await t.tap(rendered.first, buttons: kSecondaryButton);
        await settle(t);
        expect(find.text('memory.png'), findsWidgets);
        await tap(t, find.text('Open'));
        expect(find.byType(PictureOverlay), findsOneWidget);
      } else {
        expect(find.textContaining('memory.png'), findsWidgets);
      }
      await close(t);
    });
  }

  for (final deliver in [false, true]) {
    testWidgets('Username retries use the friend route and never pass private words to SMS (delivered $deliver)', (
      t,
    ) async {
      const friend = Person(address: '@maya', name: 'Maya');
      friends.deliver = deliver;
      await open(
        t,
        person: friend,
        lines: [_line('Private note', address: friend.address, state: 'failed')],
      );
      await choose(t, 'Private note', 'Send again');
      expect(phone.args('send'), isEmpty);
      expect(friends.routed, [(friend.address, 'Private note')]);
      expect(phone.args('deleteMessage').length, deliver ? 1 : 0);
      if (!deliver) {
        expect(find.textContaining('no connection'), findsOneWidget);
        expect(find.text('Private note'), findsOneWidget);
      }
      await close(t);
    });
  }

  testWidgets('A reaction to a username is delivered to the same friend without involving SMS', (t) async {
    const friend = Person(address: '@maya', name: 'Maya');
    await open(
      t,
      person: friend,
      lines: [_line('Only us', address: friend.address, mine: false)],
    );
    await t.longPress(find.text('Only us'));
    await settle(t);
    await tap(t, _press('React 👍'));
    expect(phone.args('send'), isEmpty);
    expect(friends.routed, [(friend.address, 'Liked “Only us”')]);
    await close(t);
  });

  testWidgets('A paired computer without an account cannot send username reactions over SMS', (t) async {
    final original = Sms.calls;
    Sms.calls = _Paired(original);
    addTearDown(() => Sms.calls = original);
    const peer = Person(address: '@maya', name: 'Maya');
    await open(
      t,
      person: peer,
      lines: [_line('Private', address: peer.address, mine: false)],
    );
    await t.longPress(find.text('Private'));
    await settle(t);
    await tap(t, _press('React 👍'));
    expect(phone.args('send'), isEmpty);
    expect(friends.routed, isEmpty);
    expect(find.textContaining('computer with an account of its own'), findsOneWidget);
    await close(t);
  });

  testWidgets('A requested correction follows its original username recipient', (t) async {
    const peer = Person(address: '@maya', name: 'Maya');
    await open(
      t,
      person: peer,
      lines: [_line('Half past six', address: peer.address)],
    );
    await choose(t, 'Half past six', 'Edit');
    await t.enterText(find.byType(EditableText), 'Half past five');
    await tap(t, _key('send'));
    await tap(t, find.text('Send correction'));
    expect(phone.args('send'), isEmpty);
    expect(friends.routed.single.$1, peer.address);
    expect(friends.routed.single.$2, contains('Half past five'));
    await close(t);
  });

  testWidgets('A failed link handoff reports it and replacing the message frees its previous tap target', (t) async {
    phone = _Phone()..install();
    final sheet = await loadSheet(t);
    final state = AppState();
    const link = 'https://a.invalid';
    final content = ValueNotifier(link);
    addTearDown(content.dispose);
    await pumpScreen(
      t,
      sheet,
      Center(
        child: ValueListenableBuilder<String>(
          valueListenable: content,
          builder: (_, value, child) => LinkedText(
            value,
            ink: const Color(0xff223344),
            style: const TextStyle(fontSize: 16),
            before: value == link ? const [] : const [TextSpan(text: 'Maya: ')],
          ),
        ),
      ),
      state,
    );
    await t.tapAt(t.getTopLeft(find.byType(LinkedText)) + const Offset(8, 8));
    await settle(t);
    expect(phone.args('openLink').single['url'], link);
    expect(find.textContaining("Couldn't open that link"), findsOneWidget);
    content.value = '- First\n- Next';
    await settle(t);
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Next'), findsOneWidget);
    expect(t.getCenter(find.text('Maya: ')).dy, lessThan(t.getCenter(find.text('First')).dy));
    await t.tap(find.text('First'));
    await settle(t);
    expect(phone.args('openLink'), hasLength(1));
    await close(t);
  });

  testWidgets('Holding a phone contact title offers the right number and waits for confirmation', (t) async {
    await open(t);
    await t.longPress(find.text('Maya Chen').first);
    await settle(t);
    await tap(t, find.text('Block'));
    expect(find.textContaining('Block Maya Chen?'), findsOneWidget);
    expect(phone.args('setBlocked'), isEmpty);
    await close(t);
  });

  testWidgets('a retry failure leaves the rejected MMS available for another attempt', (t) async {
    await open(
      t,
      lines: [_line('Keep its parts', kind: 'mms', state: 'failed')],
    );
    phone.errors.add('resendMms');
    await choose(t, 'Keep its parts', 'Send again');
    expect(find.textContaining('resendMms refused'), findsOneWidget);
    expect(find.text('Keep its parts'), findsOneWidget);
    expect(phone.args('deleteMessage'), isEmpty);
    await close(t);
  });

  testWidgets('A group uses the known sender avatar and keeps an unknown number separate', (t) async {
    const other = '+15550100198';
    phone = _Phone()
      ..messages.addAll([
        _line('Unknown sender', mine: false, id: 7, address: other),
        _line('Maya here', mine: false, id: 6),
      ])
      ..install();
    await pumpScreen(t, await loadSheet(t), const ThreadScreen(thread: 9, people: [
      _maya, Person(address: '+15550100197', name: 'Chris'),
    ]), AppState());
    await settle(t);
    final face = t.widget<ChatRail>(find.byType(ChatRail)).face!;
    expect((face(_mayaAddress, '', false, 24) as Avatar).people.single.name, 'Maya Chen');
    expect((face(other, '', false, 24) as Avatar).people.single.address, other);
    expect((face('', '', true, 24) as Avatar).people.single.name, 'You');
    final faces = t.widgetList<Avatar>(find.byType(Avatar)).where((a) => a.people.length == 1);
    final people = faces.map((face) => face.people.single).toList();
    expect(people.where((p) => p.address == _mayaAddress).first.name, 'Maya Chen');
    expect(people.where((p) => p.address == other).first.label, other);
    await close(t);
  });

  testWidgets('A failed Android file picker leaves Notes open with the same draft and no phantom attachment', (t) async {
    final previous = NativeClient.overrideForTest;
    NativeClient.overrideForTest = NativeClient.android;
    addTearDown(() => NativeClient.overrideForTest = previous);
    const self = Person(address: notesAddress, name: 'Notes');
    await open(t, person: self, draft: 'Keep this note');
    phone.errors.add('pickFiles');
    await tap(t, _key('plus'));
    await tap(t, find.text('Files'));
    expect(phone.args('pickFiles'), hasLength(1));
    expect(find.textContaining("Couldn't add that:"), findsOneWidget);
    expect(find.textContaining('pickFiles refused'), findsOneWidget);
    expect(t.widget<EditableText>(find.byType(EditableText).first).controller.text, 'Keep this note');
    expect(_press('Remove picture'), findsNothing);
    expect(phone.args('send'), isEmpty);
    await close(t);
  });

  testWidgets('the Android picker keeps five Notes copies and discards only the overflow and removed drafts', (t) async {
    final previous = NativeClient.overrideForTest;
    NativeClient.overrideForTest = NativeClient.android;
    addTearDown(() => NativeClient.overrideForTest = previous);
    final dir = Directory.systemTemp.createTempSync('thread-picks-');
    addTearDown(() => dir.deleteSync(recursive: true));
    const self = Person(address: notesAddress, name: 'Notes');
    await open(t, person: self, draft: 'Keep the draft');
    final copies = [
      for (var i = 0; i < FileCard.mostFiles + 2; i++)
        File('${dir.path}/note-$i.txt')..writeAsStringSync('Local copy $i'),
    ];
    for (final (i, file) in copies.indexed) {
      phone.pickedCopies['content://picked/$i'] = file;
    }
    Future<void> waitForDeletion(Iterable<File> files) async {
      for (var i = 0; i < 100 && files.any((f) => f.existsSync()); i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump();
      }
      expect(files.where((f) => f.existsSync()), isEmpty);
    }
    await tap(t, _key('plus'));
    await tap(t, find.text('Files'));
    expect(phone.args('keepFile'), hasLength(copies.length));
    expect(find.textContaining('Up to 5 files'), findsOneWidget);
    expect(_press('Remove picture'), findsNWidgets(FileCard.mostFiles));
    await waitForDeletion(copies.skip(FileCard.mostFiles));
    final kept = copies.take(FileCard.mostFiles);
    expect(kept.every((file) => file.existsSync()), isTrue);
    await tap(t, _press('Remove picture').first);
    await waitForDeletion([copies.first]);
    expect(kept.skip(1).every((file) => file.existsSync()), isTrue);
    expect(words(t), 'Keep the draft');
    expect(phone.args('send'), isEmpty);
    await close(t);
    await waitForDeletion(kept);
  });

  testWidgets('the file chooser caps Notes attachments even when a desktop picker returns more than five', (t) async {
    const self = Person(address: notesAddress, name: 'Notes');
    await open(t, person: self);
    final paths = [for (int i = 1; i <= 8; i++) 'note-$i.txt'];
    final desktop = PlatformInfo.isMacOS || PlatformInfo.isWindows;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_desktop/system'),
      (c) async => c.method == 'pickFiles' ? paths : null,
    );
    phone.picks.addAll(paths);
    await tap(t, _key('plus'));
    await tap(t, find.text(desktop ? 'Files' : 'Photos'));
    expect(_press('Remove picture'), findsWidgets);
    if (desktop) expect(find.textContaining('Up to 5 files'), findsOneWidget);
    expect(phone.args('send'), isEmpty);
    await close(t);
  });

  testWidgets('a refused deletion restores the message while the phone cannot be read', (t) async {
    await open(t, lines: [_line('Keep this copy')]);
    phone.errors.addAll(['deleteMessage', 'messages']);
    await choose(t, 'Keep this copy', 'Delete message');
    await settle(t);
    expect(phone.args('deleteMessage').length, 1);
    expect(find.text('Keep this copy').hitTestable(), findsOneWidget);
    expect(find.textContaining('deleteMessage refused'), findsOneWidget);
    phone.errors.clear();
    await close(t);
  });

  for (final (denied, transcript) in [(false, false), (true, false), (true, true)]) {
    testWidgets(
      'delete waits for the animation and a refusal restores the message (denied $denied, transcript $transcript)',
      (t) async {
        await open(
          t,
          transcript: transcript,
          lines: [_line('Keep me?', mine: denied)],
        );
        if (denied) phone.errors.add('deleteMessage');
        final message = transcript ? find.byType(MessageLine) : find.text('Keep me?');
        await t.longPress(message);
        await settle(t);
        await tap(t, find.text('Delete message'));
        await settle(t);
        await settle(t);
        expect(phone.args('deleteMessage').single, {'kind': 'sms', 'id': 6, 'address': _mayaAddress});
        expect(message.hitTestable(), denied ? findsOneWidget : findsNothing);
        if (denied) expect(find.textContaining('deleteMessage refused'), findsOneWidget);
        await close(t);
      },
    );
  }
}
