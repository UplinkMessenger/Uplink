// Writing in a space: attachments, voice clips, replies, mentions, stickers, drafts and sending later.
// The space, the thread or the right to post can change midway, and nothing may then go to the wrong place.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_relay/automod/automod.dart';
import 'package:ghost_messaging/chat/composer_handoff.dart';
import 'package:ghost_messaging/chat/mentions.dart';
import 'package:ghost_messaging/chat/scheduled.dart';
import 'package:ghost_messaging/chat/typing.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/plugins/portable_sync.dart';
import 'package:ghost_messaging/chat/stickers.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/chat/mention_field.dart';
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart' show SpacePickedStrip;
import 'package:ghost_messaging/ui/spaces/space_thread.dart';
import 'package:ghost_messaging/ui/calls/voice.dart';
import 'package:ghost_messaging/files/chat_uploads.dart' show ChatUploads, OutgoingFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show GlacierPressable;

import '../support/list_harness.dart';
import '../support/space_call_harness.dart';
import '../support/space_store.dart';

class _FailingRoom extends HangoutRoom {
  _FailingRoom(NetKeys keys, {this.immediate = false})
      : super(
          channel: VoiceChannel.make('Friday hang', owner: NetCrypto.hex(keys.public)),
          route: OfflineVoiceRoute(keys.id),
          name: 'Me',
          signer: KeysSigner(keys),
          store: MemoryHangoutStore(),
        );

  final bool immediate;
  final result = Completer<bool>();

  @override
  Future<bool> send(String text, {List<Mention> mentions = const [], SpaceReply? reply, String? thread}) {
    if (immediate) throw StateError('offline');
    return result.future;
  }
}

/// No signer or open room. Only the first completion is delayed.
class _DeferredRoom extends HangoutRoom {
  _DeferredRoom()
      : super(
          channel: VoiceChannel(seed: 'ab' * 32, name: 'Drafts'),
          route: OfflineVoiceRoute('me'),
          name: 'Me',
          store: MemoryHangoutStore(),
        );

  final first = Completer<bool>();
  final submitted = <String>[];

  @override
  bool mayWriteIn(String? thread) => true;

  @override
  void sayTyping(bool on) {}

  @override
  Future<bool> send(String text, {List<Mention> mentions = const [], SpaceReply? reply, String? thread}) {
    submitted.add(text);
    return submitted.length == 1 ? first.future : Future.value(true);
  }
}

class _Uploads implements ChatUploads {
  final sent = <String>[];

  @override
  Future<SpaceFile> uploadForChat(
    VoiceChannel c,
    OutgoingFile f, {
    required String byName,
    required int thumbMost,
    required void Function() moved,
  }) async {
    sent.add(f.name);
    return SpaceFile(
      id: NetCrypto.hex(NetCrypto.randomBytes(16)),
      name: f.name,
      size: f.size,
      mime: f.mime,
      sha: '',
      key: NetCrypto.randomBytes(32),
      prefix: NetCrypto.randomBytes(8),
      by: 'me',
      byName: byName,
      at: 0,
    );
  }

  @override
  void drop(OutgoingFile f) {}
}

Finder _button(String name) => find.byKey(ValueKey('composer-$name'));

void main() {
  const sms = MethodChannel('ghost_messaging/sms');
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('space-composer-');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  File sample(String name) => File('${tmp.path}/$name')..writeAsStringSync('test file');

  Future<HangoutRoom> show(WidgetTester tester, {_Uploads? uploads, Future<List<PickedFile>> Function({int most}) picker = FilePlatform.pick, VoiceChannel? of}) async {
    final h = await SpaceHarness.load(tester);
    final room = h.room(of: of);
    addTearDown(room.close);
    await pumpScreen(
      tester,
      h.sheet,
      Center(
        child: SpaceComposer(room: room, uploads: uploads, pickFiles: picker),
      ),
      AppState(),
      size: const Size(800, 640),
    );
    return room;
  }

  Future<void> add(WidgetTester tester) async {
    await tester.tap(_button('plus'));
    await settle(tester);
    final files = find.text('Photos and files');
    if (files.evaluate().isNotEmpty) {
      await tester.tap(files);
      await settle(tester);
    }
  }

  testWidgets('a stale file menu cannot open the picker after posting access is revoked', (tester) async {
    var calls = 0;
    final room = await show(
      tester,
      uploads: _Uploads(),
      picker: ({int most = 50}) async {
        calls++;
        return [];
      },
    );
    await tester.tap(_button('plus'));
    await settle(tester);
    expect(find.text('Photos and files'), findsOneWidget);
    room.knows(factsOf(open: false));
    await settle(tester);
    expect(spaceMayAttach(room), isFalse);
    await tester.tap(find.text('Photos and files'));
    await settle(tester);
    expect(calls, 0);
    expect(find.textContaining("Your role here can't send files"), findsOneWidget);
    expect(find.byType(SpacePickedStrip), findsNothing);
    room.knows(factsOf());
    await settle(tester);
    await add(tester);
    expect(calls, 1);
  });

  testWidgets('accepted attachments count once, overflow is explained, and only the previewed files are sent', (tester) async {
    final uploads = _Uploads();
    final asked = <int>[];
    final room = await show(
      tester,
      uploads: uploads,
      picker: ({int most = 50}) async {
        asked.add(most);
        return [for (var i = 0; i < 6; i++) (path: sample('part-${asked.length}-$i.pdf').path, owned: false)];
      },
    );
    await add(tester);
    final limit = find.textContaining('files go with one message');
    expect(tester.widget<SpacePickedStrip>(find.byType(SpacePickedStrip)).files, hasLength(6));
    expect(limit, findsNothing, reason: 'All six fit within the ten-file allowance');
    await tester.tap(find.bySemanticsLabel('Take off part-1-0.pdf'));
    await settle(tester);
    await add(tester);
    expect(asked, [10, 5]);
    expect(limit, findsOneWidget);
    expect(tester.widget<SpacePickedStrip>(find.byType(SpacePickedStrip)).files, hasLength(10));
    await tester.enterText(find.byType(EditableText).first, 'Plans');
    await tester.tap(_button('send'));
    await settle(tester);
    expect(uploads.sent, unorderedEquals([for (var i = 1; i < 6; i++) 'part-1-$i.pdf', for (var i = 0; i < 5; i++) 'part-2-$i.pdf']));
    expect(room.messages.last.text, 'Plans');
    expect(room.messages.last.files, hasLength(10));
    expect(find.byType(SpacePickedStrip), findsNothing);
  });

  testWidgets('leaving a space while recording releases the microphone', (tester) async {
    await show(tester);
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(sms, (call) async {
      if (call.method == 'voiceStart') {
        calls.add('start');
        expect(call.arguments, {'file': true});
        return {'ok': true, 'seconds': 30};
      }
      if (call.method == 'voiceCancel') calls.add('cancel');
      return null;
    });
    await tester.tap(_button('mic'));
    await settle(tester);
    expect(find.byType(VoiceRecorder), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(calls, ['start', 'cancel']);
  });

  testWidgets('changing spaces does not carry a quoted message into the next composer', (tester) async {
    final h = await SpaceHarness.load(tester);
    final one = h.room(), two = h.room();
    addTearDown(one.close);
    addTearDown(two.close);
    final room = ValueNotifier(one);
    addTearDown(room.dispose);
    await pumpScreen(
      tester,
      h.sheet,
      ValueListenableBuilder<HangoutRoom>(
        valueListenable: room,
        builder: (_, value, _) => HangoutChat(room: value),
      ),
      AppState(),
    );
    tester.state<SpaceComposerState>(find.byType(SpaceComposer)).reply(one.messages.first);
    await settle(tester);
    await tester.enterText(find.byType(EditableText).first, 'For the first space');
    room.value = two;
    await settle(tester);
    expect(find.text('For the first space'), findsNothing);
    await tester.enterText(find.byType(EditableText).first, 'For the new space');
    await settle(tester);
    await tester.tap(_button('send'));
    await settle(tester);
    final sent = two.messages.singleWhere((m) => m.text == 'For the new space');
    expect(sent.reply, isNull);
    expect(one.messages.map((m) => m.text), isNot(contains(sent.text)));
  });

  testWidgets('changing the selected thread drops the earlier draft and uses the selected root', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = h.room(threaded: true);
    addTearDown(room.close);
    var current = room;
    await tester.pump();
    final root = ValueNotifier(room.messages.first);
    addTearDown(root.dispose);
    await pumpScreen(
      tester,
      h.sheet,
      ValueListenableBuilder<HangoutMessage>(
        valueListenable: root,
        builder: (_, value, _) => SpaceThreadView(room: current, root: value),
      ),
      AppState(),
    );
    final field = find.byType(EditableText).first;
    await tester.enterText(field, 'First draft');
    root.value = room.messages.firstWhere((m) => m.id == '3');
    await settle(tester);
    expect(find.text('First draft'), findsNothing);
    await tester.enterText(field, 'Next reply');
    await settle(tester);
    await tester.tap(_button('send'));
    await settle(tester);
    expect(room.threadOf('3').single.text, 'Next reply');
    expect(room.threadOf('1'), hasLength(2));
    await tester.enterText(field, 'Keep this in the first space');
    current = h.room(threaded: true);
    addTearDown(current.close);
    await tester.pump();
    root.value = current.messages.firstWhere((m) => m.id == '3');
    await settle(tester);
    expect(find.text('Keep this in the first space'), findsNothing);
    await tester.enterText(field, 'A separate space');
    await settle(tester);
    await tester.tap(_button('send'));
    await settle(tester);
    expect(current.threadOf('3').single.text, 'A separate space');
    expect(room.threadOf('3').single.text, 'Next reply');
  });

  testWidgets('the microphone handles refusal, failure, a full clip, discard and send', (tester) async {
    final uploads = _Uploads();
    final room = await show(tester, uploads: uploads);
    final file = sample('voice.m4a');
    int starts = 0, cancels = 0, finishes = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(sms, (call) async {
      switch (call.method) {
        case 'voiceStart':
          if (++starts == 1) return null;
          if (starts == 2) throw PlatformException(code: 'missing', message: 'No audio device');
          return {'ok': true, 'seconds': 1};
        case 'voiceLevel':
          return 0.6;
        case 'voiceCancel':
          cancels++;
        case 'voiceFinish':
          if (++finishes == 1) throw PlatformException(code: 'empty', message: 'No samples');
          return {'path': file.path};
      }
      return null;
    });
    Future<void> record() async {
      await tester.tap(_button('mic'));
      await settle(tester);
    }

    for (var i = 0; i < 2; i++) {
      await record();
      expect(find.byType(VoiceRecorder), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    }
    await record();
    await settle(tester);
    expect(find.text("That's as long as a voice message can be."), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Discard the recording'));
    await settle(tester);
    expect(cancels, 1);
    await record();
    final send = find.bySemanticsLabel('Send voice message');
    await tester.tap(send);
    await settle(tester);
    expect(find.textContaining("Couldn't send the voice message"), findsOneWidget);
    expect(uploads.sent, isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await record();
    await tester.tap(send);
    await settle(tester);
    expect(uploads.sent, ['voice.m4a']);
    expect(room.messages.singleWhere((m) => m.voice).files.single.name, 'voice.m4a');
    expect(find.byType(VoiceRecorder), findsNothing);
  });

  testWidgets('a voice permission reply after dismissal releases the microphone', (tester) async {
    await show(tester);
    final answer = Completer<Object?>();
    int cancels = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(sms, (call) async {
      if (call.method == 'voiceStart') return answer.future;
      if (call.method == 'voiceCancel') cancels++;
      return null;
    });
    await tester.tap(_button('mic'));
    await tester.pumpWidget(const SizedBox());
    answer.complete({'ok': true});
    await tester.pump();
    expect(cancels, 1);
  });

  for (final next in ['untouched', 'sent', 'erased']) {
    testWidgets('late space refusal respects a draft left $next', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = _DeferredRoom();
      addTearDown(room.dispose);
      await pumpScreen(tester, h.sheet, Center(child: SpaceComposer(room: room)), AppState());
      final editor = find.byType(EditableText).first;
      String draft() => tester.widget<EditableText>(editor).controller.text;
      await tester.enterText(editor, 'Original');
      await settle(tester);
      await tester.tap(_button('send'));
      await tester.pump();
      expect(draft(), isEmpty);
      if (next != 'untouched') {
        await tester.enterText(editor, 'Next');
        await settle(tester);
        if (next == 'sent') {
          await tester.tap(_button('send'));
        } else {
          await tester.enterText(editor, '');
        }
        await settle(tester);
      }
      expect(room.submitted, ['Original', if (next == 'sent') 'Next']);
      expect(draft(), isEmpty);
      room.first.complete(false);
      await settle(tester);
      expect(draft(), next == 'untouched' ? 'Original' : '');
    });
  }

  for (final (immediate, edited) in [(true, false), (false, false), (false, true)]) {
    testWidgets('a send error preserves the right space draft (immediate $immediate, edited $edited)', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = _FailingRoom(NetKeys.generate(), immediate: immediate);
      addTearDown(room.close);
      await pumpScreen(tester, h.sheet, Center(child: SpaceComposer(room: room)), AppState());
      final editor = find.byType(EditableText).first;
      await tester.enterText(editor, 'Original');
      await settle(tester);
      await tester.tap(_button('send'));
      await tester.pump();
      if (!immediate) {
        expect(tester.widget<EditableText>(editor).controller.text, isEmpty);
        if (edited) await tester.enterText(editor, 'Next');
        room.result.completeError(StateError('offline'));
      }
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(tester.widget<EditableText>(editor).controller.text, edited ? 'Next' : 'Original');
    });
  }

  testWidgets('picker errors and cancellation preserve the draft', (tester) async {
    var count = 0;
    final room = await show(
      tester,
      picker: ({int most = 50}) async {
        if (++count == 1) throw StateError('Missing drive');
        return [];
      },
    );
    await tester.enterText(find.byType(EditableText).first, 'Keep this draft');
    await settle(tester);
    await add(tester);
    expect(find.textContaining('Missing drive'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await add(tester);
    expect(count, 2);
    expect(find.byType(SpacePickedStrip), findsNothing);
    expect(find.text('Keep this draft'), findsOneWidget);
    await tester.tap(_button('send'));
    await settle(tester);
    expect(room.messages.map((m) => m.text), contains('Keep this draft'));
  });

  testWidgets('suggested replies are editable and can be scheduled for this space exactly once', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = h.room();
    Scheduled.instance.start(AppState());
    addTearDown(room.close);
    final key = 'space:${room.channel.seed}';
    ComposerHandoff.put(key, 'Suggested reply');
    await pumpScreen(tester, h.sheet, Center(child: SpaceComposer(room: room)), AppState());
    expect(find.text('Suggested reply'), findsOneWidget);
    expect(ComposerHandoff.take(key), isNull);
    final editor = find.byType(EditableText).first;
    expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
    await tester.enterText(editor, '  Agreed, see you tomorrow  ');
    await settle(tester);
    await tester.longPress(_button('send'));
    await settle(tester);
    expect(find.text('Send later'), findsOneWidget);
    await tester.tap(find.text('In 1 hour'));
    await settle(tester);
    final pending = Scheduled.instance.forConversation('space', room.channel.seed).single;
    expect(pending.text, 'Agreed, see you tomorrow');
    expect(room.messages.map((m) => m.text), isNot(contains(pending.text)));
    expect(tester.widget<EditableText>(editor).controller.text, isEmpty);
    Scheduled.instance.reset();
  });

  testWidgets('stopping an edit and a reply preserves the draft and its mention', (tester) async {
    final room = await show(tester);
    final box = tester.state<SpaceComposerState>(find.byType(SpaceComposer));
    final editor = find.byType(EditableText).first;
    await tester.enterText(editor, 'Hello ');
    const id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    box.mention(const MentionPerson(id: id, name: 'Maya Chen'));
    await settle(tester);
    expect(tester.widget<EditableText>(editor).controller.text, contains('@Maya Chen'));
    final mine = room.messages.firstWhere((m) => m.from == room.me);
    box.edit(mine);
    await settle(tester);
    expect(tester.widget<EditableText>(editor).controller.text, mine.text);
    box.stopEditing();
    box.reply(room.messages.first);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('space-replying-stop')));
    await settle(tester);
    await tester.tap(_button('send'));
    await settle(tester);
    final sent = room.messages.last;
    expect(sent.reply, isNull);
    expect(sent.mentions.single.id, id);
    expect(sent.text, 'Hello @Maya Chen');
  });

  testWidgets('mention suggestions choose the active device for duplicate usernames and hide the local account', (tester) async {
    final room = await show(tester);
    room.username = 'me';
    room.usernames.addAll({'a': 'maya', 'c': 'maya'});
    room.present['other'] = const HangoutPerson('other', name: 'My desktop', username: 'me');
    room.present['c'] = const HangoutPerson('c', name: 'Maya on phone', username: 'maya');
    await tester.enterText(find.byType(EditableText).first, '@');
    await settle(tester);
    final suggestions = tester.widget<MentionSuggestions>(find.byType(MentionSuggestions));
    expect(suggestions.people.where((p) => p.username == 'maya').single.id, 'c');
    expect(suggestions.people.where((p) => p.username == 'me'), isEmpty);
    Typing.instance.heard(room.typingChat, 'c', on: true);
    await settle(tester);
    expect(find.textContaining('Maya on phone is typing'), findsOneWidget);
    Typing.instance.heard(room.typingChat, 'c', on: false);
    await settle(tester);
    expect(find.byKey(const ValueKey('typing-words')), findsNothing);
  });

  testWidgets('choosing a sticker sends the selected bundled asset directly to the room', (tester) async {
    final room = await show(tester);
    final packs = (await tester.runAsync(stickerPacks))!;
    final count = room.messages.length;
    await tester.tap(_button('stickers'));
    await settle(tester);
    // Deliver the cached plug-in response back to the sheet.
    await tester.runAsync(() async => Future<void>.value());
    await settle(tester);
    final selected = find.descendant(of: find.byKey(ValueKey(packs.first.id)), matching: find.byType(GlacierPressable)).at(1);
    await tester.tap(selected);
    await settle(tester);
    expect(room.messages, hasLength(count + 1));
    expect(room.messages.last.sticker, stickerName(packs.first.stickers[1]));
    expect(room.messages.last.files, isEmpty);
  });

  group('space composer checks', () {
    testWidgets('a local rule refuses a blocked message and keeps the text for correction', (tester) async {
      final room = await show(tester, of: VoiceChannel.make('Friday hang', owner: NetCrypto.hex(NetKeys.generate().public)));
      room.knows(factsOf(automod: const AutomodRules(level: AutomodLevel.strict, block: ['mixtape'])));
      await settle(tester);
      const draft = 'buy my MIXTAPES';
      expect(room.automodRefuses(draft), isNotNull);
      final field = find.byType(EditableText).first;
      await tester.enterText(field, draft);
      await settle(tester);
      await tester.tap(_button('send'));
      await settle(tester);
      expect(find.textContaining('the automod blocks this here'), findsOneWidget);
      expect(tester.widget<EditableText>(field).controller.text, draft);
      expect(room.messages.where((m) => m.text == draft), isEmpty);
      await tester.enterText(field, 'hello');
      await settle(tester);
      await tester.tap(_button('send'));
      await settle(tester);
      expect(room.messages.last.text, 'hello');
    });

    testWidgets('the uploaded file is kept local if permission changes while choosing it', (tester) async {
      final h = await SpaceHarness.load(tester);
      final cs = Circles.instance;
      final owner = NetKeys.generate();
      cs.signerOverride = KeysSigner(owner);
      addTearDown(() async {
        cs.signerOverride = null;
        await cs.clear();
      });
      final space = CircleSpace.make('Read me', kind: SpaceKind.text);
      final c = (await tester.runAsync(() => cs.make(name: 'Team', spaces: [space])))!;
      expect(await cs.setOverride(c, space.seed, CircleManifest.everyoneId, CirclePerm.files, PermOverride.deny), isTrue);
      final current = cs.bySeed(c.seed)!;
      final room = h.room(of: current.channelOf(current.space(space.seed)!));
      addTearDown(room.close);
      final uploads = _Uploads();
      await pumpScreen(
        tester,
        h.sheet,
        Center(
          child: SpaceComposer(
            room: room,
            uploads: uploads,
            pickFiles: ({int most = 50}) async {
              cs.signerOverride = KeysSigner(NetKeys.generate());
              return [(path: sample('local.pdf').path, owned: false)];
            },
          ),
        ),
        AppState(),
      );
      await add(tester);
      expect(find.byType(SpacePickedStrip), findsOneWidget);
      expect(spaceMayAttach(room), isFalse);
      await tester.tap(_button('send'));
      await settle(tester);
      expect(find.textContaining("Your role here can't send files"), findsOneWidget);
      expect(uploads.sent, isEmpty);
      expect(find.byType(SpacePickedStrip), findsOneWidget);
    });

    testWidgets('draft restoration is explicit and keeps the original chat destination', (tester) async {
      final h = await SpaceHarness.load(tester);
      final room = h.room();
      addTearDown(room.close);
      final app = AppState()..set('acct_address', 'offline');
      final sync = PortableSync.instance
        ..start(app)
        ..setEnabled(PortableTopic.drafts, true);
      const draft = 'Continue planning';
      sync.saveDraft('space:${room.channel.chatRoom}:', draft);
      await pumpScreen(tester, h.sheet, Center(child: SpaceComposer(room: room)), app);
      final field = find.byType(EditableText).first;
      expect(tester.widget<EditableText>(field).controller.text, isEmpty);
      await tester.tap(find.text('Resume a synced draft'));
      await settle(tester);
      await tester.tap(find.text(draft));
      await settle(tester);
      expect(tester.widget<EditableText>(field).controller.text, draft);
      expect(room.messages.where((m) => m.text == draft), isEmpty);
      await tester.tap(_button('send'));
      await settle(tester);
      expect(room.messages.last.text, draft);
      await tester.pumpWidget(const SizedBox());
      sync.setEnabled(PortableTopic.drafts, false);
      await tester.pump(const Duration(seconds: 2));
    });
  });

  testWidgets('a completed recording is not uploaded after the role loses file access', (tester) async {
    final h = await SpaceHarness.load(tester);
    final cs = Circles.instance;
    cs.signerOverride = KeysSigner(NetKeys.generate());
    addTearDown(() async {
      cs.signerOverride = null;
      await cs.clear();
    });
    final space = CircleSpace.make('Plans', kind: SpaceKind.text);
    final circle = (await tester.runAsync(() => cs.make(name: 'Team', spaces: [space])))!;
    expect(await cs.setOverride(circle, space.seed, CircleManifest.everyoneId, CirclePerm.files, PermOverride.deny), isTrue);
    final now = cs.bySeed(circle.seed)!;
    final room = h.room(of: now.channelOf(now.space(space.seed)!));
    addTearDown(room.close);
    final uploads = _Uploads();
    final audio = sample('unsent.m4a');
    final finishing = Completer<Map<String, dynamic>>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(sms, (call) async {
      switch (call.method) {
        case 'voiceStart':
          return {'ok': true, 'seconds': 60};
        case 'voiceLevel':
          return .5;
        case 'voiceFinish':
          return finishing.future;
      }
      return null;
    });
    await pumpScreen(
      tester,
      h.sheet,
      Center(
        child: SpaceComposer(room: room, uploads: uploads),
      ),
      AppState(),
    );
    await tester.tap(_button('mic'));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('Send voice message'));
    await tester.pump();
    cs.signerOverride = KeysSigner(NetKeys.generate());
    expect(spaceMayAttach(room), isFalse);
    finishing.complete({'path': audio.path});
    await settle(tester);
    expect(uploads.sent, isEmpty);
    expect(room.messages.where((m) => m.voice), isEmpty);
    expect(find.textContaining("Your role here can't send files"), findsOneWidget);
    expect(audio.existsSync(), isFalse);
  });

  testWidgets('a recording finalized after the chat closes is released without an upload', (tester) async {
    final uploads = _Uploads();
    final room = await show(tester, uploads: uploads);
    final finishing = Completer<Map<String, dynamic>>();
    final audio = sample('closed.m4a');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(sms, (call) async {
      switch (call.method) {
        case 'voiceStart':
          return {'ok': true, 'seconds': 60};
        case 'voiceLevel':
          return .5;
        case 'voiceFinish':
          return finishing.future;
      }
      return null;
    });
    await tester.tap(_button('mic'));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('Send voice message'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    finishing.complete({'path': audio.path});
    await settle(tester);
    expect(room.messages.where((m) => m.voice), isEmpty);
    expect(uploads.sent, isEmpty);
    expect(audio.existsSync(), isFalse);
  });

  testWidgets('removing files and leaving a draft release only the copies made by the picker', (tester) async {
    final first = sample('first.pdf'), second = sample('second.pdf'), original = sample('source.pdf');
    await show(
      tester,
      picker: ({int most = 50}) async => [
        (path: first.path, owned: true),
        (path: '${tmp.path}/already-gone.pdf', owned: true),
        (path: second.path, owned: true),
        (path: original.path, owned: false),
      ],
    );
    await add(tester);
    await tester.tap(find.bySemanticsLabel('Take off first.pdf'));
    await settle(tester);
    expect(first.existsSync(), isFalse);
    expect(second.existsSync(), isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(second.existsSync(), isFalse);
    expect(original.readAsStringSync(), 'test file');
  });

  testWidgets('closing a composer while choosing files releases late private copies', (tester) async {
    final copy = sample('copy.pdf'), original = sample('source.pdf');
    final result = Completer<List<PickedFile>>();
    final uploads = _Uploads();
    await show(tester, uploads: uploads, picker: ({int most = 50}) => result.future);
    await add(tester);
    await tester.pumpWidget(const SizedBox());
    result.complete([(path: copy.path, owned: true), (path: original.path, owned: false)]);
    await settle(tester);
    expect(copy.existsSync(), isFalse);
    expect(original.readAsStringSync(), 'test file');
    expect(uploads.sent, isEmpty);
  });

  testWidgets('overflow releases only unused copies and submitted files belong to the uploader', (tester) async {
    final uploads = _Uploads();
    final chosen = [for (var i = 0; i < HangoutMessage.mostFiles; i++) sample('copy-$i.pdf')];
    final overflow = sample('overflow.pdf'), original = sample('source.pdf');
    await show(
      tester,
      uploads: uploads,
      picker: ({int most = 50}) async => [
        for (final file in chosen) (path: file.path, owned: true),
        (path: overflow.path, owned: true),
        (path: chosen.first.path, owned: true),
        (path: original.path, owned: false),
      ],
    );
    await add(tester);
    expect(overflow.existsSync(), isFalse);
    expect(original.existsSync(), isTrue);
    expect(chosen.every((file) => file.existsSync()), isTrue);
    await tester.tap(_button('send'));
    await settle(tester);
    expect(uploads.sent, hasLength(HangoutMessage.mostFiles));
    await tester.pumpWidget(const SizedBox());
    expect(chosen.every((file) => file.existsSync()), isTrue);
  });
}
