// What can be done on a space's own page (lib/ui/calls/hangout_screen.dart): threads, mentions, slow mode, author menus,
// pasted pictures and translation. test/ui/shell/hangout_shell_actions_test.dart has the same page inside the desktop shell.

import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/mentions.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/shown_store.dart';
import 'package:ghost_messaging/plugins/translate.dart';
import 'package:ghost_messaging/sms.dart' show Sms, SmsCalls;
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart';
import 'package:ghost_messaging/ui/circles/circle_paid.dart';
import 'package:ghost_messaging/ui/chat/emoji_picker.dart';
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/chat/mention_field.dart';
import 'package:ghost_messaging/ui/chat/message_hover_bar.dart';
import 'package:ghost_messaging/ui/chat/message_line.dart';
import 'package:ghost_messaging/ui/chat/paste_images.dart';
import 'package:ghost_messaging/ui/people/profile_card.dart';
import 'package:ghost_messaging/ui/calls/recording_ui.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart' show SpaceCallPage;
import 'package:ghost_messaging/ui/spaces/space_thread.dart';
import 'package:ghost_messaging/ui/chat/thread.dart' show LinkedText;
import 'package:ghost_messaging/ui/chat/translated_card.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show TokenSheet;
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_routes/carrier.dart' show CarrierError;

import '../../plugins/translate_test.dart' show FakeHost;
import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart';
import '../../support/space_call_harness.dart';
import '../../support/space_store.dart';

class _Computer implements SmsCalls {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => null;
}

class _CountingRoom extends HangoutRoom {
  _CountingRoom({required super.channel, required super.route, required super.name, required super.store});

  int queries = 0;
  bool writable = true;

  void allowPosts(bool allow) {
    writable = allow;
    notifyListeners();
  }

  @override
  bool mayWriteIn(String? thread) => (thread != null || writable) && super.mayWriteIn(thread);

  @override
  core.SpaceActions actionsFor(HangoutMessage message) {
    queries++;
    return super.actionsFor(message);
  }
}

class _DroppedRoute extends FakeRoute {
  _DroppedRoute(String me) : super(FakeHub(), me);

  @override
  Future<List<String>> join(String room, String token) async => throw CarrierError('disconnected');
}

void main() {
  final v = Voice.instance;
  final cs = Circles.instance;
  final owner = NetKeys.generate();

  setUp(() => cs.signerOverride = KeysSigner(owner));
  tearDown(() async {
    v.session = null;
    v.clearHangouts();
    cs.signerOverride = null;
    await cs.clear();
  });
  late SpaceHarness h;
  late HangoutRoom room;

  Future<void> prepare(WidgetTester t, {bool threaded = false, SpaceKind kind = SpaceKind.voice}) async {
    h = await SpaceHarness.load(t);
    room = h.room(threaded: threaded, kind: kind);
    addTearDown(room.close);
  }

  Future<void> show(WidgetTester t, Widget page, {bool bevel = false}) async {
    final tokens = bevel ? TokenSheet.kept([...h.sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]) : h.sheet;
    await pumpScreen(t, tokens, page, AppState(), size: const Size(1130, 940));
  }

  Future<Circle> make(WidgetTester t) async {
    final circle = (await t.runAsync(
      () => cs.make(
        name: 'Club',
        spaces: [CircleSpace.make('General', kind: SpaceKind.text)],
      ),
    ))!;
    room = h.room(of: circle.channels.first, usernames: const {'a': 'maya', 'c': 'maya'});
    addTearDown(room.close);
    return circle;
  }

  testWidgets('a space page and a call hold the same room and only the last release closes it', (t) async {
    await prepare(t, kind: SpaceKind.text);
    v.putHangout(room);
    final page = v.beginHold(room.channel)!;
    expect(page.room, same(room));
    expect(room.opened, isTrue);
    await page.opening;
    expect(room.messages.last.text, 'Saving you a seat');
    expect(await v.hold(room.channel), same(room));
    await v.release(room.channel);
    expect(room.opened, isTrue);
    await v.release(room.channel);
    expect(room.opened, isFalse);
    expect(room.loadingHistory, isFalse);
  });

  testWidgets('a disconnected empty space explains why it cannot load history', (t) async {
    h = await SpaceHarness.load(t);
    final room = HangoutRoom(
      channel: VoiceChannel.make('Meetup', owner: owner.id),
      route: _DroppedRoute(owner.id),
      name: 'Me',
      signer: KeysSigner(owner),
      store: MemoryHangoutStore(),
    );
    addTearDown(room.close);
    await room.open();
    expect(room.historyUnavailable, isTrue);
    await show(t, HangoutChat(room: room));
    expect(find.text('Waiting for the relay server…'), findsOneWidget);
  });

  testWidgets('the composer refreshes posting and attachment access while the same room stays open', (t) async {
    h = await SpaceHarness.load(t);
    final room = _CountingRoom(
      channel: VoiceChannel.make('Meetup', owner: NetCrypto.hex(owner.public)),
      route: OfflineVoiceRoute(owner.id),
      name: 'Me',
      store: MemoryHangoutStore(),
    );
    addTearDown(room.close);
    await room.open();
    await show(t, HangoutChat(room: room));
    final add = find.byKey(const ValueKey('composer-plus'));
    expect(add, findsOneWidget);
    room.allowPosts(false);
    await t.pump();
    expect(add, findsNothing);
    expect(find.byKey(const ValueKey('space-comment-only')), findsOneWidget);
    expect(spaceChatRules(room, thread: 'root').attach, isTrue);
    room.allowPosts(true);
    await t.pump();
    expect(add, findsOneWidget);
    expect(find.byKey(const ValueKey('space-comment-only')), findsNothing);
  });

  testWidgets('the menu asks once for current message actions even when the visible hover bar allowed edits', (t) async {
    h = await SpaceHarness.load(t);
    final room = _CountingRoom(
      channel: VoiceChannel.make('Meetup', owner: NetCrypto.hex(owner.public)),
      route: OfflineVoiceRoute(owner.id),
      name: 'Me',
      store: MemoryHangoutStore(),
    );
    addTearDown(room.close);
    await room.open();
    final message = HangoutMessage(id: 'note', from: room.me, name: 'Me', text: 'Field notes', at: 1, editable: true);
    await show(t, Center(child: SpaceLine(room: room, message: message, onEdit: () {}, onDelete: () {})));
    expect(find.byType(ShownWords), findsNothing, reason: 'a local message has no translation to wait for');
    final hover = t.widget<MessageHoverBar>(find.byType(MessageHoverBar));
    expect(hover.onEdit, isNotNull);
    // Access changed after the last frame, before the menu was opened.
    room.writable = false;
    room.queries = 0;
    hover.onMore();
    expect(room.queries, 1);
    await settle(t);
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Delete for everyone'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
  });

  testWidgets('Reply in thread on the hover bar opens the selected root and its replies', (t) async {
    await prepare(t, threaded: true);
    await pumpScreen(t, h.sheet, HangoutChat(room: room), AppState(), size: const Size(1100, 900), platform: 'desktop');
    final root = find.textContaining('Starting the movie', findRichText: true).first;
    final target = find.ancestor(of: root, matching: find.byType(MessageHoverBar)).first;
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getCenter(target));
    await t.pump();
    await t.pump(MessageHoverBar.showAfter);
    await settle(t);
    await t.tap(find.byKey(const ValueKey('hover-thread')), kind: PointerDeviceKind.mouse);
    await mouse.removePointer();
    await settle(t);
    final thread = t.widget<SpaceThreadView>(find.byType(SpaceThreadView));
    expect(thread.root.id, '1');
    expect(thread.write, isTrue);
    expect(find.textContaining('Which movie?', findRichText: true), findsWidgets);
  });

  testWidgets('the sender sees a moderation notice for a held message, and the composer clears', (t) async {
    h = await SpaceHarness.load(t);
    final writer = NetKeys.generate();
    room = HangoutRoom(
      channel: VoiceChannel.make('Book club', owner: NetCrypto.hex(owner.public)),
      route: OfflineVoiceRoute(writer.id), name: 'Riley', signer: KeysSigner(writer), store: MemoryHangoutStore(),
    );
    addTearDown(room.close);
    await room.open();
    await show(t, Center(child: SpaceComposer(room: room)));
    const words = 'double your eth now';
    final field = find.byType(EditableText);
    await t.enterText(field, words);
    await settle(t);
    await t.tap(find.byKey(const ValueKey('composer-send')));
    await settle(t);
    expect(room.messages.last.text, words);
    expect(room.heldOwn, contains(room.messages.last.id));
    expect(t.widget<EditableText>(field).controller.text, isEmpty);
    expect(find.text('Sent, and held for a moderator: others see it once they let it through.'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('a new request in the same room can reveal a thread after joining a circle', (t) async {
    await prepare(t, threaded: true);
    final requested = ValueNotifier<String?>(null);
    await show(
      t,
      ValueListenableBuilder<String?>(
        valueListenable: requested,
        builder: (_, id, _) => HangoutChat(room: room, circles: id == null ? null : cs, showMessage: id),
      ),
    );
    expect(find.byType(SpaceThreadView), findsNothing);
    requested.value = 't2';
    await settle(t);
    expect(find.byType(SpaceThreadView), findsOneWidget);
    expect(find.textContaining('The new one with the robots', findRichText: true), findsWidgets);
    requested.value = null;
    await settle(t);
    expect(find.byType(SpaceThreadView), findsOneWidget);
  });

  testWidgets('a requested reply whose parent has expired shows an explanation', (t) async {
    await prepare(t);
    await room.says(HangoutMessage(id: 'reply', from: 'c', name: 'Riley', text: 'See you!', thread: 'gone', at: DateTime(2026, 11, 16, 19, 42).millisecondsSinceEpoch));
    await show(t, HangoutChat(room: room, showMessage: 'reply'));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 65));
    }
    expect(find.textContaining('That message is too far back'), findsOneWidget);
  });

  testWidgets('a speaker is listed in People Here until the local call ends', (t) async {
    await prepare(t);
    final media = FakeMedia()..levels.value = {'me': .65};
    v.session = VoiceSession(channel: room.channel, route: FakeRoute(FakeHub(), room.me), media: media, name: 'Me');
    await show(t, HangoutChat(room: room), bevel: true);
    expect(find.bySemanticsLabel('You, in voice'), findsOneWidget);
    media.levels.value = {};
    await settle(t);
    expect(find.bySemanticsLabel('You, in voice'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the Dial-Up transcript greets new members and author names open profiles', (t) async {
    await prepare(t);
    final circle = await make(t);
    cs.heardJoined(circle, NetKeys.generate().id, 'Riley', DateTime.now().millisecondsSinceEpoch + 60000);
    await show(t, HangoutChat(room: room, circles: cs), bevel: true);
    expect(t.widgetList<HostLine>(find.byType(HostLine)).map((e) => e.text), contains('Riley just joined. Say hello!'));
    final line = t.widgetList<MessageLine>(find.byType(MessageLine)).firstWhere((e) => e.name == 'Maya Chen');
    line.onNameTap!();
    await settle(t);
    expect(find.byType(ProfileFace), findsWidgets);
  });

  testWidgets('mention suggestions resolve offline devices by recency and include the assigned assistant just once', (t) async {
    await prepare(t);
    final circle = await make(t);
    expect(await cs.setPlugin(circle, 'claude', on: true, choices: {'h': owner.id, 'ci': 'actor'}), isTrue);
    await room.greets(const HangoutPerson('actor', name: 'Unknown'));
    await show(t, Center(child: SpaceComposer(room: room)));
    await t.enterText(find.byType(EditableText).first, '@');
    await settle(t);
    final people = t.widget<MentionSuggestions>(find.byType(MentionSuggestions)).people;
    expect(people.where((p) => p.username == 'maya').single.id, 'c');
    expect(people.where((p) => p.id == 'actor').single.name, 'Claude');
  });

  testWidgets('dismissing the emoji picker returns typing to the space composer', (t) async {
    final saved = Sms.calls;
    Sms.calls = _Computer();
    addTearDown(() => Sms.calls = saved);
    await prepare(t);
    await show(t, Center(child: SpaceComposer(room: room)));
    await t.tap(find.byKey(const ValueKey('composer-emoji')));
    await settle(t);
    Navigator.of(t.element(find.byType(EmojiSheet))).pop();
    await settle(t);
    expect(t.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
  });

  testWidgets('a missing voice capture is reported and never posted', (t) async {
    await prepare(t);
    final temp = Directory.systemTemp.createTempSync('space-recording-');
    addTearDown(() => temp.deleteSync(recursive: true));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      switch (call.method) {
        case 'voiceStart':
          return {'ok': true, 'seconds': 60};
        case 'voiceLevel':
          return .5;
        case 'voiceFinish':
          return {'path': '${temp.path}/gone.m4a'};
      }
      return null;
    });
    await show(t, Center(child: SpaceComposer(room: room)));
    await t.tap(find.byKey(const ValueKey('composer-mic')));
    await settle(t);
    await t.tap(find.bySemanticsLabel('Send voice message'));
    await settle(t);
    expect(room.messages.where((m) => m.voice), isEmpty);
    expect(find.textContaining("Couldn't send the voice message."), findsOneWidget);
  });

  testWidgets('the composer counts down until the last post ages out of slow mode', (t) async {
    await prepare(t);
    final space = CircleSpace(seed: '7b' * 32, name: 'General', kind: SpaceKind.text, extra: const {'slow': 30});
    final admin = NetCrypto.hex(NetKeys.generate().public);
    final circle = Circle(
      seed: '7' * 64,
      owner: admin,
      manifest: CircleManifest(owner: admin, version: 1, name: 'Club', spaces: [space]),
    );
    await cs.join(circle);
    room = h.room(of: circle.channelOf(space));
    addTearDown(room.close);
    final latest = HangoutMessage(id: 'latest', from: room.me, name: 'Me', text: 'A recent post', at: DateTime.now().millisecondsSinceEpoch);
    await room.holds([latest]);
    await show(t, Center(child: SpaceComposer(room: room)));
    const wait = ValueKey('slow-mode-wait');
    expect(find.byKey(wait), findsOneWidget);
    await room.takesAway(latest);
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(wait), findsNothing);
    expect(find.byKey(const ValueKey('slow-mode-on')), findsOneWidget);
  });

  testWidgets('unverified paid terms keep the composer locked for members', (t) async {
    await prepare(t);
    final space = CircleSpace.make('General', kind: SpaceKind.text);
    final owner = NetKeys.generate(), admin = NetCrypto.hex(owner.public);
    final circle = Circle(
      seed: '7' * 64,
      owner: admin,
      manifest: await CircleManifest(owner: admin, version: 1, name: 'Club', spaces: [space], extra: const {'pay': {}, 'ke': 2}).signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b)),
    );
    await cs.join(circle);
    room = h.room(of: circle.channelOf(space));
    addTearDown(room.close);
    room.circleKeys = cs.keys;
    expect(room.waitingForKey, isTrue);
    v.putHangout(room);
    await show(t, HangoutScreen(channel: room.channel));
    expect(find.textContaining("Waiting for the circle's new key"), findsNothing);
    expect(find.byType(CircleChatAccess), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    expect(find.text(StoreBuild.on ? 'You do not have access to this circle.' : 'Access terms could not be verified.'), findsOneWidget);
  });

  testWidgets('a thread reply mention opens the profile of the referenced person', (t) async {
    await prepare(t);
    const reply = HangoutMessage(id: 'reply', from: 'a', name: 'Maya Chen', text: 'Hey @Riley', mentions: [Mention(4, 6, 'c')], at: 1, thread: '1');
    await show(
      t,
      Center(
        child: SpaceLine(room: room, message: reply),
      ),
    );
    final link = t.widgetList<LinkedText>(find.byType(LinkedText)).firstWhere((e) => e.mentions.isNotEmpty);
    link.onMention!(link.mentions.single);
    await settle(t);
    expect(find.byType(ProfileFace), findsWidgets);
    expect(find.text('Riley'), findsWidgets);
  });

  for (final member in [true, false]) {
    testWidgets('a circle author menu shows ${member ? "member actions" : "the profile for a missing member"}', (t) async {
      await prepare(t);
      final circle = await make(t);
      final author = NetKeys.generate().id;
      if (member) cs.noteSeen(circle, {author: 'Rey'});
      final message = HangoutMessage(id: 'reply', from: author, name: 'Rey', text: 'Vote for a movie', at: 1, thread: '1');
      await show(
        t,
        Center(
          child: SpaceLine(room: room, message: message),
        ),
      );
      t.widget<FlatLine>(find.byType(FlatLine)).onPersonMenu!();
      await settle(t);
      if (member) {
        expect(find.text('Kick from Club'), findsOneWidget);
      } else {
        expect(find.byType(ProfileFace), findsWidgets);
      }
    });
  }

  testWidgets('a pasted picture is a removable attachment and never overwrites a draft', (t) async {
    await prepare(t);
    await show(t, Center(child: SpaceComposer(room: room)));
    final field = find.byType(EditableText);
    await t.enterText(field, 'Draft');
    await settle(t);
    const path = 'test/fixtures/circle-face.png';
    expect(PasteImages.pastedForTest(path), isTrue);
    await settle(t);
    final picked = t.widget<SpacePickedStrip>(find.byType(SpacePickedStrip)).files.single;
    expect(picked.path, path);
    expect(picked.owned, isFalse);
    await t.tap(find.bySemanticsLabel('Take off circle-face.png'));
    await settle(t);
    expect(find.byType(SpacePickedStrip), findsNothing);
    expect(t.widget<EditableText>(field).controller.text, 'Draft');
    expect(File(path).existsSync(), isTrue);
  });

  testWidgets('chat rail resolves the author and local identity separately and handles expired topics', (t) async {
    await prepare(t);
    await show(t, HangoutChat(room: room));
    final rail = t.widget<ChatRail>(find.byType(ChatRail));
    expect((rail.face!('a', 'Maya', false, 27) as SpaceFace).id, 'a');
    expect((rail.face!('me', 'Me', true, 27) as SpaceFace).id, room.me);
    expect(rail.follow!('missing'), isNull);
    expect(rail.follow!('1'), isNull, reason: 'signed-out installs cannot follow topics');
  });

  testWidgets('a flat thread translation can be toggled back to the original message', (t) async {
    await prepare(t);
    final oldHost = PluginRegistry.textHost, oldRegistry = PluginRegistry.instance;
    final store = ShownStore.instance;
    addTearDown(() {
      PluginRegistry.textHost = oldHost;
      PluginRegistry.instance = oldRegistry;
      ShownStore.instance = store;
      TranslatePlugin.asked.clear();
    });
    const hola = 'Hola, ¿cómo estás? ¿Vienes a la fiesta esta noche?', hello = 'Hi, how are you? Are you coming to the party tonight?';
    PluginRegistry.textHost = FakeHost({hola: const DeviceTranslation('done', text: hello, from: 'es')});
    PluginRegistry.instance = PluginRegistry([const TranslatePlugin()]);
    ShownStore.instance = ShownStore();
    const reply = HangoutMessage(id: 'es', from: 'a', name: 'Maya', text: hola, at: 1, thread: '1');
    await pumpScreen(
      t,
      h.sheet,
      Center(
        child: SpaceLine(room: room, message: reply),
      ),
      AppState()..set('plugin_translate', 'on'),
    );
    await settle(t);
    expect(find.textContaining(hello), findsOneWidget);
    await t.tap(find.byType(TranslationMark));
    await settle(t);
    expect(find.textContaining(hola), findsOneWidget);
  });

  testWidgets('the wide call page opens the studio when a participant is already recording', (t) async {
    await prepare(t);
    v.putHangout(room);
    v.session = VoiceSession(channel: room.channel, route: FakeRoute(FakeHub(), room.me), media: FakeMedia(), name: 'Me')..recording = 'rec-1';
    await show(t, HangoutScreen(channel: room.channel));
    expect(find.byType(RecordingStudio), findsOneWidget);
    expect(find.byType(SpaceCallPage), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  for (final kind in [SpaceKind.voice, SpaceKind.open]) {
    testWidgets('joining an already connected ${kind.name} call keeps the active session', (t) async {
      await prepare(t, kind: kind);
      v.putHangout(room);
      await show(t, HangoutScreen(channel: room.channel), bevel: true);
      // The session can arrive after Join was drawn and before that press is handled.
      final live = VoiceSession(channel: room.channel, route: FakeRoute(FakeHub(), room.me), media: FakeMedia(), name: 'Me')..joined = true;
      v.session = live;
      await t.tap(find.text('Join voice'));
      await settle(t);
      expect(v.session, same(live));
      expect(find.byType(SpaceCallPage), kind == SpaceKind.voice ? findsOneWidget : findsNothing);
      expect(find.textContaining("Couldn't join"), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('changing a role from a stale moderation menu is rejected', (t) async {
    await prepare(t);
    // An admin here, until the owner says otherwise.
    final mine = NetKeys.generate(), channel = VoiceChannel.make('Friday hang', owner: NetCrypto.hex(owner.public));
    final grant = NetCrypto.hex(NetCrypto.sign(owner, Roster.grantMessage(channel.owner, mine.id)));
    final before = Roster.first(channel.owner).next(assigned: {mine.id: Role.admin, 'a': Role.moderator}, adminGrants: {mine.id: grant});
    final after = await before.next(assigned: {'a': Role.moderator}, adminGrants: {}).signedBy(owner.id, owner.public, KeysSigner(owner).sign);
    room = HangoutRoom(channel: channel, route: OfflineVoiceRoute(mine.id), name: 'Me', signer: KeysSigner(mine), store: MemoryHangoutStore()..keepRoster(channel.chatRoom, before));
    addTearDown(room.close);
    await show(
      t,
      Center(
        child: HangoutModeration(room: room, id: 'a', name: 'Maya'),
      ),
    );
    await t.tap(find.text('Role'));
    await settle(t);
    expect(find.text("Maya's role"), findsOneWidget);
    await room.debugHear([(owner.id, {'t': 'roster', 'r': after.toJson()})]);
    await t.tap(find.text('Member'));
    await settle(t);
    expect(find.textContaining("Couldn't change their role"), findsOneWidget);
    expect(room.roster.roleOf('a').id, Role.moderator);
  });

  testWidgets('switching rooms closes the outgoing thread in the shell aside', (t) async {
    await prepare(t, threaded: true);
    final next = h.room();
    addTearDown(next.close);
    final current = ValueNotifier(room);
    final phone = ListPhone(const [])..install();
    await show(t, const AppShell());
    phone.install();
    final shell = AppShellState.live!;
    shell.show(
      ValueListenableBuilder<HangoutRoom>(
        valueListenable: current,
        builder: (_, chat, _) => HangoutChat(room: chat),
      ),
      showing: 'space',
    );
    await settle(t);
    await t.tap(find.byKey(const ValueKey('thread-card')));
    await settle(t);
    expect(shell.asideOpen, isNotNull);
    expect(find.byType(SpaceThreadView), findsOneWidget);
    current.value = next;
    await settle(t);
    expect(shell.asideOpen, isNull);
    expect(find.byType(SpaceThreadView), findsNothing);
    await t.pumpWidget(const SizedBox());
    current.dispose();
  });
}
