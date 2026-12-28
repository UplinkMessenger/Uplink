import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_api.dart' show FilesError;
import 'package:ghost_messaging/files/file_kinds.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys, NetCrypto;
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent, KeysSigner;
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart';
import 'package:ghost_messaging/ui/spaces/space_thread.dart' show SpaceThreadView;
import 'package:ghost_messaging/files/chat_uploads.dart' show ChatUploads, OutgoingFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';

import 'package:ghost_messaging/ui/assistant/mcp_image_panel.dart';
import 'package:ghost_messaging/chat/stickers.dart' show stickerPacks;
import 'package:ghost_messaging/ui/chat/message_hover_bar.dart';
import '../../support/mcp_images.dart';
import '../../support/list_harness.dart';
import '../../support/solid_png.dart';
import '../../support/space_store.dart';

/// A space's chat with files, stickers and voice messages: the composer's buttons for someone who may write,
/// and what a message with files, a sticker or a voice message, and one on its way, look like.
void main() {
  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => call.method == 'prefs' ? <String, String>{} : null);
  });

  IconTap button(WidgetTester tester, String key) => tester.widget<IconTap>(find.byKey(ValueKey(key)));

  testWidgets('a member who may write has Add an attachment, Stickers and the microphone; a role without writing has none', (tester) async {
    final sheet = await loadSheet(tester);
    final room = _room();
    await pumpScreen(tester, sheet, HangoutChat(room: room, uploads: _Uploads()), AppState());
    expect(button(tester, 'composer-plus').onPressed, isNotNull);
    expect(button(tester, 'composer-stickers').onPressed, isNotNull);
    expect(button(tester, 'composer-mic').onPressed, isNotNull, reason: 'the phone itself records voice messages');

    final reader = _room(const [], (first) => first.next(roles: [for (final r in first.ranked) r.id == Role.member ? r.copyWith(perms: {...r.perms}..remove(Perm.chat)) : r]));
    await pumpScreen(tester, sheet, HangoutChat(room: reader, uploads: _Uploads()), AppState());
    expect(find.byKey(const ValueKey('composer-plus')), findsNothing);
    expect(find.text('Your role can\'t send messages here.'), findsOneWidget);
  });

  testWidgets('a feed\'s member (Comment, not Send messages): the chat\'s box says they reply in threads, and a post\'s thread has the box', (tester) async {
    // Matt, 2026-12-10, for a trading app built on the SDK whose leaders post and whose members talk under each post:
    // "yes" to a comment permission (Perm.comment).
    final sheet = await loadSheet(tester);
    final post = HangoutMessage(id: 'post', from: 'maya', name: 'Maya', text: 'Long BTC at 64k', at: DateTime(2026, 12, 10).millisecondsSinceEpoch);
    final room = _room([post], (first) => first.next(roles: [for (final r in first.ranked) r.id == Role.member ? r.copyWith(perms: ({...r.perms}..remove(Perm.chat))..add(Perm.comment)) : r]));
    await pumpScreen(tester, sheet, HangoutChat(room: room, uploads: _Uploads()), AppState());
    expect(find.byKey(const ValueKey('space-comment-only')), findsOneWidget);
    expect(find.text('You can reply in threads here, not post.'), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-plus')), findsNothing);

    await pumpScreen(tester, sheet, SpaceThreadView(room: room, root: post, uploads: _Uploads()), AppState());
    expect(find.byKey(const ValueKey('space-comment-only')), findsNothing);
    expect(button(tester, 'composer-plus').onPressed, isNotNull, reason: 'files go in a comment too');
    expect(button(tester, 'composer-stickers').onPressed, isNotNull);
  });

  testWidgets('a role\'s page: Comment is on and fixed where Send messages is, and a switch of its own where it is not', (tester) async {
    final sheet = await loadSheet(tester);
    // This device the owner, so the page changes roles.
    final keys = NetKeys.generate();
    final channel = VoiceChannel.make('Trades', owner: NetCrypto.hex(keys.public));
    final room = HangoutRoom(channel: channel, route: _NoRoute(keys.id), name: 'Me', signer: KeysSigner(keys), store: MemoryHangoutStore());
    await pumpScreen(tester, sheet, RoleScreen(room: room, roleId: Role.member), AppState());
    final row = find.byKey(const ValueKey('role-perm-comment'));
    await tester.scrollUntilVisible(row, 200);
    GlacierSwitch toggle() => tester.widget<GlacierSwitch>(find.descendant(of: row, matching: find.byType(GlacierSwitch)));
    expect(toggle().checked, isTrue);
    expect(toggle().disabled, isTrue);
    expect(find.text('Covered by Send messages'), findsOneWidget);

    final member = room.roster.roleById(Role.member)!;
    await tester.runAsync(() => room.saveRole(member.copyWith(perms: {...member.perms}..remove(Perm.chat))));
    await settle(tester);
    expect(toggle().checked, isFalse);
    expect(toggle().disabled, isFalse);
    toggle().onCheckedChange!(true);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);
    expect(room.roster.roleById(Role.member)!.perms, {Perm.speak, Perm.video, Perm.invite, Perm.comment});
    expect(toggle().checked, isTrue);
  });

  testWidgets('image plugin lets a member preview stickers and prepare a reaction in a space', (t) async {
    pictureDirectory();
    await t.runAsync(stickerPacks);
    final room = _room([
      HangoutMessage(
        id: 'note',
        from: 'maya',
        name: 'Maya',
        text: 'Meet here',
        at: DateTime(2026, 11, 19).millisecondsSinceEpoch - 1000,
      ),
      HangoutMessage(
        id: 'img',
        from: 'maya',
        name: 'Maya',
        text: '',
        at: DateTime(2026, 11, 19).millisecondsSinceEpoch,
        files: [_file('ghost-sticker-mcp-reaction-123456789012345678901234.png', 1000)],
      ),
    ]);
    await pumpScreen(t, await loadSheet(t), HangoutChat(room: room, uploads: _Uploads()), chatWithImagePlugin());
    await t.tap(find.byKey(const ValueKey('composer-plus')));
    await settle(t);
    await t.tap(find.text('Create with Art Room'));
    await finishImage(t, McpImageKind.image, cancel: true);
    await t.tap(find.byKey(const ValueKey('composer-stickers')));
    await settle(t);
    await t.runAsync(stickerPacks);
    await settle(t);
    await t.tap(find.text('Create with Art Room'));
    await finishImage(t, McpImageKind.sticker, cancel: true);
    final target = find.ancestor(of: find.text('Meet here').first, matching: find.byType(MessageHoverBar)).first;
    final bar = t.widget<MessageHoverBar>(target);
    expect(bar.onMoreReactions, isNotNull);
    bar.onMoreReactions!();
    await settle(t);
    await t.tap(find.text('Create a reaction image'));
    await finishImage(t, McpImageKind.reaction);
    expect(room.messages.length, 2);
  });

  testWidgets('the chat rail keeps the first thumbnail at its message index among text and files', (tester) async {
    final sheet = await loadSheet(tester);
    final first = solidPng(0x336699);
    final room = _room([
      HangoutMessage(id: 'f', from: 'maya', name: 'Maya', text: '', at: 1, files: [_file('agenda.pdf', 120000)]),
      HangoutMessage(id: 'p', from: 'maya', name: 'Maya', text: 'Maps', at: 2, files: [
        _file('notes.pdf', 1200),
        _file('path.png', 9000000, thumb: first),
        _file('bridge.png', 9000000, thumb: solidPng(0x774411)),
      ]),
      const HangoutMessage(id: 't', from: 'maya', name: 'Maya', text: 'Meet here', at: 3),
    ]);
    await pumpScreen(tester, sheet, HangoutChat(room: room, uploads: _Uploads()), AppState());
    final photos = tester.widget<ChatRail>(find.byType(ChatRail)).photos!();
    expect(photos.keys, [1]);
    expect(await photos[1]!(), first);
  });

  testWidgets('a picture pressed opens full screen over the chat; Escape or the cross takes it away', (tester) async {
    final sheet = await loadSheet(tester);
    final room = _room([
      HangoutMessage(id: 'p', from: 'maya', name: 'Maya', text: '', at: DateTime(2026, 11, 19).millisecondsSinceEpoch, files: [_file('beach.jpg', 9000000)]),
    ]);
    await pumpScreen(tester, sheet, HangoutChat(room: room, uploads: _Uploads()), AppState());
    final picture = find.bySemanticsLabel(RegExp(r'^Picture beach\.jpg'));
    expect(picture, findsOneWidget);
    await tester.tap(picture);
    await settle(tester);
    expect(find.byKey(const ValueKey('picture-overlay')), findsOneWidget);
    expect(find.text('beach.jpg'), findsOneWidget, reason: 'its name over it');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byKey(const ValueKey('picture-overlay')), findsNothing);
    await tester.tap(picture);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('picture-overlay-close')));
    await settle(tester);
    expect(find.byKey(const ValueKey('picture-overlay')), findsNothing);
  });

  testWidgets('a file, a voice message and a sticker are drawn in place of words; one on its way shows why it stopped, and Try again', (tester) async {
    final sheet = await loadSheet(tester);
    final up = _Uploads()..failing = true;
    final at = DateTime(2026, 11, 18, 10).millisecondsSinceEpoch;
    final room = _room([
      HangoutMessage(id: 'f', from: 'maya', name: 'Maya', text: 'The agenda', at: at, files: [_file('agenda.pdf', 120000)]),
      HangoutMessage(id: 'v', from: 'maya', name: 'Maya', text: '', at: at + 1000, files: [_file('voice.m4a', 30000)], voice: true),
      HangoutMessage(id: 's', from: 'maya', name: 'Maya', text: '', at: at + 2000, sticker: 'nopack-01'),
    ]);
    await pumpScreen(tester, sheet, HangoutChat(room: room, uploads: up), AppState());
    expect(find.text('agenda.pdf'), findsOneWidget);
    expect(find.text('The agenda'), findsOneWidget);
    expect(find.text('Voice message'), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await settle(tester);
    expect(find.text('Sticker'), findsOneWidget, reason: 'a sticker this app doesn\'t carry says so');

    room.outgoing.add(OutgoingMessage(id: 'o', text: 'Here', at: at + 3000, files: [OutgoingFile(path: '/nowhere/plan.pdf', name: 'plan.pdf', size: 10, mime: 'application/pdf')..error = 'Can\'t reach the files server.']));
    room.updateChannel(room.channel);
    await settle(tester);
    expect(find.textContaining('Not sent: Can\'t reach the files server.'), findsOneWidget);
    up.failing = false;
    await tester.tap(find.byKey(const ValueKey('space-outgoing-retry')));
    await settle(tester);
    expect(up.asked, 1);
    expect(room.outgoing, isEmpty);
    expect(room.messages.last.files.single.name, 'plan.pdf');
    expect(room.messages.last.text, 'Here');
  });

  // GMFB-60 (Matt, Android, 0.12.25): ".heic files don't render an image preview". A HEIC was a file's chip on every
  // device; it is a picture where the device reads one (an Android phone, an iPhone, a Mac) and still a chip elsewhere.
  for (final reads in [true, false]) {
    testWidgets('a HEIC in a chat is ${reads ? 'a picture where the device reads one' : 'a file\'s chip where it reads none'}', (tester) async {
      final had = readsHeic;
      readsHeic = () => reads;
      addTearDown(() => readsHeic = had);
      final sheet = await loadSheet(tester);
      final room = _room([
        HangoutMessage(id: 'h', from: 'maya', name: 'Maya', text: '', at: DateTime(2026, 11, 25).millisecondsSinceEpoch, files: [_file('IMG_0042.HEIC', 9000000)]),
      ]);
      await pumpScreen(tester, sheet, HangoutChat(room: room, uploads: _Uploads()), AppState());
      expect(find.bySemanticsLabel(RegExp(r'^Picture IMG_0042\.HEIC')), reads ? findsOneWidget : findsNothing);
      expect(find.text('IMG_0042.HEIC'), reads ? findsNothing : findsOneWidget, reason: 'the chip names the file');
    });
  }
}

SpaceFile _file(String name, int size, {Uint8List? thumb}) => SpaceFile(id: NetCrypto.hex(NetCrypto.randomBytes(16)), name: name, size: size, mime: '', sha: '', key: NetCrypto.randomBytes(32), prefix: NetCrypto.randomBytes(8), by: 'maya', byName: 'Maya', at: 0, thumb: thumb);

/// A space someone else owns, this device a member in it.
HangoutRoom _room([List<HangoutMessage> messages = const [], Roster Function(Roster first)? changed]) {
  final keys = NetKeys.generate(), owner = NetKeys.generate();
  final channel = VoiceChannel.make('Lounge', owner: NetCrypto.hex(owner.public));
  final store = MemoryHangoutStore();
  final first = Roster.first(channel.owner);
  store.keepRoster(channel.chatRoom, changed?.call(first) ?? first);
  store.keepMessages(channel.chatRoom, messages);
  return HangoutRoom(channel: channel, route: _NoRoute(keys.id), name: 'Me', signer: KeysSigner(keys), store: store);
}

class _Uploads implements ChatUploads {
  bool failing = false;
  int asked = 0;

  @override
  Future<SpaceFile> uploadForChat(VoiceChannel c, OutgoingFile f, {required String byName, required int thumbMost, required void Function() moved}) async {
    asked++;
    if (failing) throw FilesError(0, 'Can\'t reach the files server.');
    return _file(f.name, f.size);
  }

  @override
  void drop(OutgoingFile f) {}
}

class _NoRoute implements VoiceRoute {
  _NoRoute(this.me);
  @override
  final String me;
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}
