// A chat with a friend on Uplink (lib/ui/chat/thread.dart), as opposed to a phone number: files, calls, tips, logins and
// reports. The friend or the account can change while something waits, and it must then not be sent.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, FileSystemException, ProcessResult;

import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/assistant/mcp_image_panel.dart';
import '../../support/mcp_images.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/effects.dart' show EffectSprites;
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/file_card.dart';
import 'package:ghost_messaging/friends/friend_files.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/friends/safety_number.dart';
import 'package:uplink_core/uplink_core.dart' show NewDevices, tipText;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/platform_info.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/wallet.dart';
import 'package:ghost_messaging/souls/souls_send.dart' show SoulsCard;
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/moves.dart' show Moves;
import 'package:ghost_messaging/stardust/pay_to_dm.dart';
import 'package:ghost_messaging/sms.dart' show Message, Person;
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/stardust/stardust_bridge_api.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/stardust/tips.dart';
import 'package:ghost_messaging/ui/common/common.dart' show RightClick;
import 'package:ghost_messaging/ui/chat/report_sheet.dart' show ReportForm;
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/people/souls_send.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/ui/wallet/tips_ui.dart';
import 'package:ghost_messaging/ui/calls/voice_screen.dart';
import 'package:ghost_messaging/ui/wallet/wallet_cards.dart' show WalletRequestCard;
import 'package:ghost_messaging/ui/wallet/wallet_panel.dart' show WalletPanelScreen;
import 'package:ghost_messaging/vault/exchange.dart' show VaultCard;
import 'package:ghost_messaging/vault/vault_screen.dart' show VaultScreen;
import 'package:ghost_messaging/voice/friend_calls.dart';
import 'package:ghost_messaging/files/chat_uploads.dart' show OutgoingFile;
import 'package:ghost_messaging/voice/voice.dart' show VoiceChannel;
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/pay_card.dart';
import 'package:ghost_messaging/wallet/wallet.dart' show Wallet;
import 'package:glacier/glacier.dart' show TokenSheet;

import '../../support/chat_vault.dart';
import '../../support/chat_words.dart';
import '../../support/list_harness.dart';
import '../../support/profile_actions.dart';
import '../../support/wallet_harness.dart' show mayaAddress;

const _person = Person(address: '@maya', name: 'Maya');
final _recipient = NetKeys.generate();
final _maya = Buddy(username: 'maya', id: _recipient.id, key: base64Encode(_recipient.public), name: 'Maya');
final _me = 'd4' * 16;

class _Directory extends ProfileFriends {
  List<NewDevices> devices = const [];
  @override
  Stream<List<NewDevices>> newDevicesOf(String id) => Stream.value(devices);

  String localId = _me;
  @override
  ({String id, String key}) get me => (id: localId, key: 'local');

  bool elsewhereNow = false;
  @override
  bool apart(Buddy b) => elsewhereNow;
  @override
  bool beyond(Buddy b) => elsewhereNow;
  @override
  String relayOf(Buddy b) => 'other.invalid';
}

class _Port extends Fake implements FriendsPort {}

class _Uploads extends Fake implements FilesStore {
  final sent = <OutgoingFile>[];
  int? failAt;
  VoidCallback? uploaded;

  @override
  Future<SpaceFile> uploadForChat(
    VoiceChannel c,
    OutgoingFile f, {
    required String byName,
    required int thumbMost,
    required void Function() moved,
    Object? source,
  }) async {
    sent.add(f);
    uploaded?.call();
    if (sent.length == failAt) throw StateError('Upload interrupted');
    return SpaceFile(
      id: '15' * 16,
      name: f.name,
      size: f.size,
      mime: f.mime,
      sha: '',
      key: Uint8List(32),
      prefix: Uint8List(8),
      by: 'tester',
      byName: byName,
      at: 1,
    );
  }
}

class _Messages extends Friends {
  _Messages() : super(_Port());
  final sent = <(String, String)>[];
  int? refuseAt;
  Completer<bool>? waiting;
  @override
  Future<bool> sendText(String address, String words) async {
    sent.add((address, words));
    if (waiting != null) return waiting!.future;
    return sent.length != refuseAt;
  }

  @override
  Future<void> look() async {}
  @override
  Future<void> sendTyping(String address, bool on) async {}
  @override
  bool get available => true;
  @override
  bool isFriend(String address) => address == _person.address;
}

class _ConversationHistory extends _Messages {
  @override
  String? idOf(String address) => address == _person.address ? _maya.id : null;
}

class _MoveHistory extends Moves {
  _MoveHistory(this.at);
  final DateTime at;
  @override
  DateTime? heardAt(String old) => old == 'older' ? at.subtract(const Duration(days: 30)) : at;
}

class _Calls extends FriendCalls {
  final rang = <(String, bool)>[];
  bool fail = false;
  @override
  Future<bool> call(Buddy buddy, {bool video = false, Future<void> Function(VoiceChannel c, bool video)? join}) async {
    rang.add((buddy.id, video));
    if (fail) throw StateError('No microphone');
    return true;
  }
}

class _OfflineWallet extends Wallet {
  @override
  Future<bool> wake() async => false;
}

class _NoBridge extends Fake implements StardustBridgeApi {
  @override
  String get me => _me;
}

class _Dust extends StardustV2 {
  _Dust() : super(api: _NoBridge.new);
  @override
  bool get on => true;
  final attempts = <({String id, String to, int amount, String hash})>[];
  Completer<StardustSpent>? pending;
  String? failure;
  @override
  Future<StardustHoldInfo?> holdInfo() async =>
      const StardustHoldInfo(wallet: '', feeBps: 500, refundDays: 7, tipMin: 1, tipMax: 1000, dmMin: 5, dmMax: 1000);
  @override
  Future<StardustSpent> tip(String to, int n, String id, String m) async {
    attempts.add((id: id, to: to, amount: n, hash: m));
    if (failure case final code?) throw StardustSpendError(code, 'Tip unavailable');
    return await pending?.future ?? const StardustSpent(state: 'done');
  }
}

class _Price extends PayToDm {
  @override
  bool get priceRead => true;
  @override
  int get price => 25;
  @override
  Future<int> setPrice(int n) async => throw StateError('Offline');
}

Map<String, Object?> _line(int id, String body, {bool mine = false}) => {
  'address': _person.address,
  'thread': 9,
  'id': id,
  'body': body,
  'kind': 'sms',
  'outgoing': mine,
  'state': mine ? 'sent' : 'received',
  'date': DateTime(2026, 12, 12, 10, id).millisecondsSinceEpoch,
};

void main() {
  late _Directory directory;
  late _Calls calls;
  late _Messages messages;
  late TipBook book;
  late _Dust dust;
  setUp(() {
    directory = _Directory()..all = [_maya];
    messages = _Messages();
    calls = _Calls();
    final previous = FriendCalls.instance;
    final oldDust = StardustV2.instance;
    final oldBook = TipBook.instance;
    book = TipBook(api: _NoBridge.new);
    TipBook.instance = book;
    StardustV2.instance = dust = _Dust();
    Buddies.instance = directory;
    Friends.instance = messages;
    FriendCalls.instance = calls;
    addTearDown(() {
      FriendCalls.instance = previous;
      Friends.instance = null;
      Buddies.instance = null;
      StardustV2.instance.dispose();
      StardustV2.instance = oldDust;
      TipBook.instance = oldBook;
      book.dispose();
    });
  });

  Future<void> open(
    WidgetTester t, {
    List<Map<String, Object?>>? lines,
    AppState? app,
    bool flat = false,
    Future<bool> Function()? validate,
    int thread = 9,
  }) async {
    final phone = ListPhone([ListPhone.conversation(thread, _person.address, 'See you', name: 'Maya')]);
    phone.messages[thread] = lines ?? [_line(1, 'See you')];
    phone.install();
    final sheet = await loadSheet(t);
    final tokens = flat
        ? TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules])
        : sheet;
    await pumpScreen(
      t,
      tokens,
      ThreadScreen(thread: thread, people: const [_person], validateDraft: validate),
      app ?? AppState(),
      size: const Size(540, 1000),
    );
    expect(callableFriend([_person]), same(directory.all.single));
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.tap(target);
    await settle(t);
  }

  Finder key(String name) => find.byKey(ValueKey(name));
  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('A friend call started in a desktop conversation opens the voice pane', (t) async {
    final phone = ListPhone([ListPhone.conversation(9, _person.address, 'Hello', name: 'Maya')]);
    phone.messages[9] = [_line(1, 'Hello')];
    phone.install();
    Inbox.instance = Inbox.of([]);
    addTearDown(() => Inbox.instance = null);
    await pumpScreen(
      t,
      await loadSheet(t),
      const AppShell(),
      classicListState(),
      size: const Size(1420, 970),
      platform: 'desktop',
    );
    final shell = t.state<AppShellState>(find.byType(AppShell));
    shell.openThread(9, [_person]);
    await settle(t);
    await tap(t, key('call-friend'));
    expect(calls.rang, [(_maya.id, false)]);
    expect(shell.paneShowing, 'voice');
    expect(messages.sent, isEmpty);
    await close(t);
  });

  for (final source in ['title', 'mention']) {
    testWidgets('Opening a friend profile from a $source shows the current friend and sends no message', (t) async {
      await open(t, lines: [_line(1, '@maya')]);
      if (source == 'title') {
        RightClick.watch();
        await t.tapAt(t.getCenter(find.text('Maya').first), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
        await settle(t);
        await tap(t, find.text('View profile'));
      } else {
        await t.tapAt(t.getTopLeft(find.byType(LinkedText).first) + const Offset(8, 8));
        await settle(t);
      }
      expect(key('profile-dm'), findsOneWidget);
      expect(find.textContaining('Maya'), findsWidgets);
      expect(messages.sent, isEmpty);
      await close(t);
    });
  }

  testWidgets('Reporting a known username identifies the current friend without submitting the form', (t) async {
    await open(t, lines: [_line(1, 'Suspicious message')]);
    await t.longPress(find.text('Suspicious message').first);
    await settle(t);
    await tap(t, find.text('Report').last);
    final target = t.widget<ReportForm>(find.byType(ReportForm)).target;
    expect(target.id, _maya.id);
    expect(target.username, _maya.username);
    expect(target.messages.single.reported, isTrue);
    expect(messages.sent, isEmpty);
    await close(t);
  });

  for (final transcript in [false, true]) {
    testWidgets(
      'The friend wallet panel shows a request and routes its reply to the same chat (transcript $transcript)',
      (t) async {
        final oldWallet = Wallet.instance;
        final oldPlugins = PluginRegistry.instance;
        Wallet.instance = _OfflineWallet();
        const plugin = WalletPlugin();
        PluginRegistry.instance = PluginRegistry([plugin]);
        addTearDown(() {
          Wallet.instance.dispose();
          Wallet.instance = oldWallet;
          PluginRegistry.instance = oldPlugins;
        });
        final app = AppState()..setFlag(PluginRegistry.switchKey(plugin), true);
        final request = WalletRequest(
          asset: WalletAsset.usdcMonad,
          value: BigInt.from(12000000),
          to: mayaAddress,
          id: '0011223344556677',
          note: 'Lunch',
        );
        await open(t, app: app, flat: transcript, lines: [_line(1, request.words)]);
        final card = t.widget<WalletRequestCard>(find.byType(WalletRequestCard));
        expect(card.friend.id, _maya.id);
        expect(card.mine, isFalse);
        expect(card.paid, isFalse);
        expect(messages.sent, isEmpty);
        await tap(t, key('composer-wallet'));
        final panel = t.widget<WalletPanelScreen>(find.byType(WalletPanelScreen));
        expect(panel.payments, isEmpty);
        expect(panel.requests.single.card.id, request.id);
        expect(panel.requests.single.paid, isFalse);
        expect(await panel.friend.write('Checking the lunch receipt'), isTrue);
        await settle(t);
        expect(messages.sent, [(_person.address, 'Checking the lunch receipt')]);
        await close(t);
        // Let the disconnected test wallet finish its idle release timer.
        await t.pump(const Duration(seconds: 45));
      },
    );
  }

  testWidgets('A chat whose messages the core has loses one that is deleted, and gives back words that were refused', (t) async {
    final chats = UsernameChats.app = UsernameChats(buddies: () => [_maya])..sendBy = (_, _) async => false;
    addTearDown(() => UsernameChats.app = null);
    await chats.open();
    await chats.send(_person.address, 'Hi');
    await open(t, thread: await chats.send(_person.address, 'See you'));
    await t.longPress(find.text('See you'));
    await settle(t);
    await tap(t, find.text('Delete message'));
    await settle(t);
    await settle(t);
    expect([find.text('See you').evaluate().length, find.text('Hi').evaluate().length], [0, 1]);
    messages.refuseAt = 1;
    final field = find.byType(EditableText);
    await t.enterText(field, 'Tomorrow?');
    await settle(t);
    await tap(t, key('composer-send'));
    expect(t.widget<EditableText>(field).controller.text, 'Tomorrow?');
    expect(find.text('Tomorrow?'), findsOneWidget, reason: 'in the box, and no longer in the chat');
    await close(t);
  });

  testWidgets('What comes sets off its effect over the chat, unless effects are off', (t) async {
    final chats = UsernameChats.app = UsernameChats(buddies: () => [_maya])..sendBy = (_, _) async => false;
    addTearDown(() => UsernameChats.app = null);
    await chats.open();
    final thread = await chats.send(_person.address, 'Hi');
    final app = AppState()..setEffects(false);
    await open(t, app: app, thread: thread);
    for (final on in [false, true]) {
      app.setEffects(on);
      await chats.textIn(_person.address, 'pew pew', DateTime.now().millisecondsSinceEpoch);
      await settle(t);
      expect(EffectSprites.held, on ? 1 : 0, reason: 'the pictures of an effect are fetched as it is to play');
    }
    await close(t);
  });

  testWidgets('A partial thread places recent account notices above the latest message', (t) async {
    final previousMoves = Moves.instance;
    final seen = DateTime(2026, 12, 12, 12, 1);
    final moves = _MoveHistory(DateTime(2026, 12, 12, 12, 2));
    Moves.instance = moves;
    addTearDown(() {
      Moves.instance = previousMoves;
      moves.dispose();
    });
    Friends.instance = messages = _ConversationHistory();
    directory
      ..all = [
        _maya.copyWith(was: ['older', 'recent']),
      ]
      ..devices = [
        (at: seen.subtract(const Duration(days: 30)).millisecondsSinceEpoch, count: 2),
        (at: seen.millisecondsSinceEpoch, count: 1),
      ];
    await open(t, lines: [for (var i = 120; i > 0; i--) _line(i, 'Update $i')]);
    final device = key('device-line-${seen.millisecondsSinceEpoch}');
    final move = key('moved-line-${moves.at.millisecondsSinceEpoch}');
    expect(device, findsOneWidget);
    expect(move, findsOneWidget);
    expect(t.getCenter(device).dy, lessThan(t.getCenter(move).dy));
    expect(find.textContaining('2 new devices'), findsNothing);
    expect(messages.sent, isEmpty);
    await close(t);
  });

  testWidgets('image plugin adds a private picture draft to a friend chat', (t) async {
    final dir = pictureDirectory();
    await open(t, app: chatWithImagePlugin());
    await tap(t, key('composer-plus'));
    await tap(t, find.text('Create with Art Room'));
    await finishImage(t, McpImageKind.image);
    expect(dir.listSync(), hasLength(1));
    expect(messages.sent, isEmpty);
    await close(t);
  });

  for (final name in ['drop', 'sharelocation']) {
    testWidgets('A $name shortcut requires a signed-in host before sharing with the friend', (t) async {
      final app = chatWithPlugin(name);
      await open(t, app: app);
      if (name == 'drop') {
        await tap(t, key('composer-plus'));
        await tap(t, find.text('Drop'));
      } else {
        await tap(t, key('composer-share-location'));
      }
      expect(find.text('Sign in and enable the plugin on this device.'), findsOneWidget);
      expect(messages.sent, isEmpty);
      await close(t);
    });
  }

  for (final flat in [false, true]) {
    testWidgets('A message receipt opens its own menu and stays unconfirmed while offline (flat $flat)', (t) async {
      expect(Net.instance.hub, isNull);
      final card = SoulsCard(souls: 20, id: 'ab' * 16);
      await open(t, flat: flat, lines: [_line(1, card.words)]);
      expect(find.textContaining('Stardust receipt:'), findsNothing);
      await t.longPress(find.byType(SoulsSentCard));
      await settle(t);
      expect(find.text('Copy text'), findsOneWidget);
      expect(messages.sent, isEmpty);
      await close(t);
    });
  }

  testWidgets('A topic draft approved after a friend changed stays unsent', (t) async {
    final ready = Completer<bool>();
    await open(t, validate: () => ready.future);
    final field = find.byType(EditableText);
    await t.enterText(field, 'Local appointment details');
    await settle(t);
    await tap(t, key('composer-send'));
    expect(messages.sent, isEmpty);
    directory.all = [Buddy(username: 'maya', id: '40' * 16, key: 'different', name: 'Another Maya')];
    ready.complete(true);
    await settle(t);
    expect(messages.sent, isEmpty);
    expect(find.textContaining('The destination changed'), findsOneWidget);
    expect(t.widget<EditableText>(field).controller.text, 'Local appointment details');
    await close(t);
  });

  for (final change in ['account', 'recipient', 'recipient after file', 'account during upload']) {
    testWidgets('A delayed username send cannot cross a changed $change', (t) async {
      final withFile = change != 'recipient';
      final uploads = _Uploads();
      final previous = FilesStore.instance;
      FilesStore.instance = uploads;
      addTearDown(() => FilesStore.instance = previous);
      final during = change == 'account during upload';
      if (during) uploads.uploaded = () => directory.localId = 'a7' * 16;
      messages.waiting = Completer<bool>();
      await open(t);
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final asked = <String>[];
      final copied = <String>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') copied.add(c.arguments['text'] as String);
        return null;
      });
      messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (c) async {
        asked.add(c.method);
        return switch (c.method) {
          'pickImages' => ['content://photos/private-$change/note.txt'],
          'keepFile' => {'path': 'temporary/note.txt', 'name': 'note.txt', 'size': 5},
          'secretRead' when c.arguments['name'] == Me.mineSecret => '52' * 32,
          'messages' => [_line(1, 'See you')],
          _ => null,
        };
      });
      if (withFile) {
        await tap(t, key('composer-plus'));
        await tap(t, find.text('Photos'));
        expect(find.text('note.txt'), findsOneWidget);
      }
      final field = find.byType(EditableText);
      const words = 'Private plan';
      await t.enterText(field, words);
      await settle(t);
      await tap(t, key('composer-send'));
      if (!during) {
        expect(messages.sent, hasLength(1));
        if (change == 'account') {
          directory.localId = 'a9' * 16;
        } else {
          directory.all = [Buddy(username: 'maya', id: '40' * 16, key: 'different', name: 'Another Maya')];
        }
        messages.waiting!.complete(change == 'recipient after file');
        await settle(t);
      }
      expect(messages.sent, hasLength(during ? 0 : 1));
      expect(find.text('note.txt'), findsNothing);
      expect(t.widget<EditableText>(field).controller.text, isEmpty);
      await tap(t, find.text('Copy unsent text'));
      expect(copied, [words]);
      expect(asked, isNot(contains('send')));
      await close(t);
    });
  }

  test('A friend draft owns temporary picks only until they are no longer needed', () async {
    final root = await Directory.systemTemp.createTemp('uplink-private-picks-');
    addTearDown(() => root.delete(recursive: true));
    final original = await File('${root.path}/original.txt').writeAsString('user file');
    final kept = await File('${root.path}/kept.txt').writeAsString('private copy');
    final extra = await File('${root.path}/overflow.txt').writeAsString('overflow');
    final copies = FriendFileCopies()
      ..track([(path: original.path, owned: false), (path: kept.path, owned: true), (path: extra.path, owned: true)]);
    await copies.discard([extra.path]);
    expect(await extra.exists(), isFalse);
    expect(await kept.readAsString(), 'private copy');
    await copies.discard([original.path, kept.path]);
    expect(await original.readAsString(), 'user file');
    expect(await kept.exists(), isFalse);
    await kept.writeAsString('reused by someone else');
    await copies.discard([kept.path]);
    expect(await kept.readAsString(), 'reused by someone else');
  });

  for (final source in ['Photos', 'Files']) {
    testWidgets('A late $source selection cannot attach to a replacement account', (t) async {
      await open(t);
      final delayed = Completer<void>();
      final root = Directory.systemTemp.createTempSync('uplink-pick-');
      addTearDown(() => root.deleteSync(recursive: true));
      final original = File('${root.path}/workshop.txt')..writeAsStringSync('copy me');
      final asked = <String>[];
      final previous = FilePlatform.runPicker;
      addTearDown(() => FilePlatform.runPicker = previous);
      FilePlatform.runPicker = (tool, args) async {
        asked.add('Files');
        await delayed.future;
        return ProcessResult(1, 0, original.path, '');
      };
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/system'), (c) async {
        if (c.method != 'pickFiles') return null;
        asked.add('Files');
        await delayed.future;
        return [original.path];
      });
      messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (c) async {
        if (c.method == 'messages') return [_line(1, 'See you')];
        if (c.method != 'pickImages') return null;
        asked.add('Photos');
        await delayed.future;
        return [original.path];
      });
      await tap(t, key('composer-plus'));
      await tap(t, find.text(source));
      expect(asked, [source]);
      directory.localId = '33' * 16;
      delayed.complete();
      await settle(t);
      expect(find.textContaining('The destination changed.'), findsOneWidget);
      expect(find.text('workshop.txt'), findsNothing);
      expect(original.readAsStringSync(), 'copy me');
      expect(messages.sent, isEmpty);
      await close(t);
    });
  }

  testWidgets('A refused clipboard copy never reports copied message text', (t) async {
    await open(t);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') throw PlatformException(code: 'blocked');
      return null;
    });
    await t.longPress(find.text('See you'));
    await settle(t);
    await tap(t, find.text('Copy text'));
    expect(find.textContaining("Couldn't copy to the clipboard"), findsOneWidget);
    expect(find.text('Copied'), findsNothing);
    await close(t);
  });

  for (final failure in ['copy', 'size', 'upload', 'switch', 'already removed']) {
    test('Friend files discard only unclaimed temporary copies after $failure', () async {
      final root = await Directory.systemTemp.createTemp('uplink-friend-uploads-');
      addTearDown(() => root.delete(recursive: true));
      final first = await File('${root.path}/first.txt').writeAsString('first');
      final original = await File('${root.path}/original.txt').writeAsString('original');
      final next = File('${root.path}/next.txt');
      final uploads = _Uploads();
      final previous = FilesStore.instance;
      FilesStore.instance = uploads;
      addTearDown(() => FilesStore.instance = previous);
      if (failure == 'upload') uploads.failAt = 1;
      if (failure == 'switch') uploads.uploaded = () => directory.localId = 'a7' * 16;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_messaging/sms'),
        (c) async {
          if (c.method == 'secretRead' && c.arguments['name'] == Me.mineSecret) return '52' * 32;
          if (c.method != 'keepFile') return null;
          if (c.arguments['uri'] == 'content:first') {
            return {'path': first.path, 'name': 'first.txt', 'size': 5};
          }
          if (failure == 'already removed') await first.delete();
          if (failure == 'copy' || failure == 'already removed') throw PlatformException(code: 'copy');
          await next.writeAsString('second');
          return {'path': next.path, 'name': 'next.txt', 'size': 6};
        },
      );

      final sent = sendFilesToFriend(_person.address, [
        'content:first',
        original.path,
        failure == 'size' ? '${root.path}/missing.txt' : 'content:next',
      ]);
      await expectLater(
        sent,
        throwsA(switch (failure) {
          'size' => isA<FileSystemException>(),
          'upload' => isA<StateError>(),
          'switch' => isA<FriendFilesRefused>(),
          _ => isA<PlatformException>().having((e) => e.code, 'reason', 'copy'),
        }),
      );
      final handedOff = failure == 'upload' || failure == 'switch';
      expect(uploads.sent.map((f) => f.path), [if (handedOff) first.path]);
      expect(await first.exists(), handedOff);
      expect(await next.exists(), isFalse);
      expect(await original.readAsString(), 'original');
      expect(messages.sent, isEmpty);
    });
  }

  for (final failure in ['overflow', 'second upload']) {
    testWidgets('A file card never reports partial delivery after $failure', (t) async {
      final uploads = _Uploads();
      final previous = FilesStore.instance;
      FilesStore.instance = uploads;
      addTearDown(() => FilesStore.instance = previous);
      final overflow = failure == 'overflow';
      if (!overflow) uploads.failAt = 2;
      await open(t);
      final files = List.generate(
        overflow ? FileCard.mostFiles + 1 : 2,
        (i) => 'content://photos/${overflow ? 'many' : 'pair'}/$i.txt',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_messaging/sms'),
        (c) async {
          if (c.method == 'keepFile') {
            final name = Uri.parse(c.arguments['uri'] as String).pathSegments.last;
            return {'path': 'temporary/$name', 'name': name, 'size': 5};
          }
          if (c.method == 'secretRead' && c.arguments['name'] == Me.mineSecret) return '52' * 32;
          if (c.method == 'pickImages') return files;
          if (c.method == 'messages') return [_line(1, 'See you')];
          return null;
        },
      );
      if (overflow) {
        await expectLater(
          sendFilesToFriend(_person.address, files),
          throwsA(isA<FriendFilesRefused>().having((e) => e.why, 'reason', contains('5 files'))),
        );
        expect(uploads.sent, isEmpty);
        expect(messages.sent, isEmpty);
      } else {
        await tap(t, key('composer-plus'));
        await tap(t, find.text('Photos'));
        await t.enterText(find.byType(EditableText), 'Here are the plans');
        await settle(t);
        await tap(t, key('composer-send'));
        expect(uploads.sent.map((f) => f.name), ['0.txt', '1.txt']);
        expect(messages.sent, isEmpty);
        expect(find.text('0.txt'), findsOneWidget);
        expect(find.text('1.txt'), findsOneWidget);
        expect(t.widget<EditableText>(find.byType(EditableText)).controller.text, 'Here are the plans');
        await tap(t, key('composer-send'));
        expect(messages.sent, hasLength(2));
        expect(FileCard.of(messages.sent.first.$2)!.files.map((f) => f.name), ['0.txt', '1.txt']);
        expect(messages.sent.last.$2, 'Here are the plans');
      }
      await close(t);
    });
  }

  for (final refusal in ['caption', 'card', 'none']) {
    testWidgets('Sending a file and caption retries only the undelivered part (refused $refusal)', (t) async {
      final uploads = _Uploads();
      final previous = FilesStore.instance;
      FilesStore.instance = uploads;
      addTearDown(() => FilesStore.instance = previous);
      messages.refuseAt = switch (refusal) {
        'card' => 1,
        'caption' => 2,
        _ => null,
      };
      await open(t);
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (c) async {
        calls.add(c.method);
        return switch (c.method) {
          'pickImages' => ['content://photos/$refusal/diagram.txt'],
          'keepFile' => {'path': 'temporary/diagram.txt', 'name': 'diagram.txt', 'size': 10},
          'secretRead' when c.arguments['name'] == Me.mineSecret => '52' * 32,
          'messages' => [_line(1, 'See you')],
          _ => null,
        };
      });
      await tap(t, key('composer-plus'));
      await tap(t, find.text('Photos'));
      expect(find.text('diagram.txt'), findsOneWidget);
      final field = find.byType(EditableText);
      const caption = 'Here is the plan';
      await t.enterText(field, caption);
      await settle(t);
      await tap(t, key('composer-send'));
      expect(uploads.sent.single.name, 'diagram.txt');
      expect(FileCard.of(messages.sent.first.$2)!.files.single.name, 'diagram.txt');
      if (refusal != 'none') {
        expect(t.widget<EditableText>(field).controller.text, caption);
        if (refusal == 'caption') {
          expect(find.textContaining('the files went, the words did not'), findsWidgets);
          expect(find.text('diagram.txt'), findsNothing, reason: 'The friend already received this file.');
        } else {
          expect(find.text('diagram.txt'), findsOneWidget);
          expect(messages.sent, hasLength(1), reason: 'The caption must wait for the file.');
        }
        await tap(t, key('composer-send'));
      }
      expect(uploads.sent.length, refusal == 'card' ? 2 : 1);
      expect(messages.sent.where((entry) => FileCard.of(entry.$2) != null).length, uploads.sent.length);
      expect(messages.sent.last, (_person.address, caption));
      expect(calls, isNot(contains('send')));
      expect(t.widget<EditableText>(field).controller.text, isEmpty);
      expect(find.text('diagram.txt'), findsNothing);
      await close(t);
    });
  }

  testWidgets('Refusing files to a friend on a different relay keeps the caption and attachments off SMS', (t) async {
    directory.elsewhereNow = true;
    await open(t);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final files = [for (int i = 1; i <= 8; i++) 'plan-$i.txt'];
    final desktop = PlatformInfo.isMacOS || PlatformInfo.isWindows;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(
      const MethodChannel('ghost_desktop/system'),
      (c) async => c.method == 'pickFiles' ? files : null,
    );
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (c) async {
      calls.add(c.method);
      return switch (c.method) {
        'pickImages' => files,
        'messages' => [_line(1, 'See you')],
        _ => null,
      };
    });
    await tap(t, key('composer-plus'));
    await tap(t, find.text(desktop ? 'Files' : 'Photos'));
    if (desktop) {
      expect(find.textContaining('files go with one message'), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
      await settle(t);
    }
    final field = find.byType(EditableText);
    await t.enterText(field, 'Meeting notes');
    await settle(t);
    await tap(t, key('composer-send'));
    expect(find.textContaining('Pictures and files can only be sent to friends on yours'), findsOneWidget);
    expect(t.widget<EditableText>(field).controller.text, 'Meeting notes');
    expect(find.text('plan-1.txt'), findsOneWidget);
    expect(calls, isNot(contains('send')));
    expect(messages.sent, isEmpty);
    await close(t);
  });

  for (final mode in ['video', 'failed', 'elsewhere']) {
    testWidgets('Friend call respects the selected mode, route and result ($mode)', (t) async {
      calls.fail = mode == 'failed';
      directory.elsewhereNow = mode == 'elsewhere';
      await open(t);
      await tap(t, key(mode == 'video' ? 'video-call-friend' : 'call-friend'));
      switch (mode) {
        case 'video':
          expect(calls.rang, [(_maya.id, true)]);
          expect(find.byType(VoiceScreen), findsOneWidget);
        case 'failed':
          expect(calls.rang, [(_maya.id, false)]);
          expect(find.textContaining('No microphone'), findsOneWidget);
        case 'elsewhere':
          expect(calls.rang, isEmpty);
          expect(find.textContaining('other.invalid'), findsOneWidget);
      }
      await close(t);
    });
  }

  for (final flat in [true, false]) {
    testWidgets('Shared logins remain cards with a separate Vault action (flat $flat)', (t) async {
      final card = VaultCard('aa' * 16, true, 0);
      final app = chatWithVault();
      SafetyNumber.setVerified(app, id: _maya.id, key: _maya.key, on: true);
      await open(t, flat: flat, app: app, lines: [_line(1, card.text)]);
      expect(find.textContaining('From @maya'), findsOneWidget);
      expect(find.textContaining('vault:1:'), findsNothing);
      if (flat) {
        await tap(t, key('composer-plus'));
        await tap(t, find.text('Share secret'));
      } else {
        await tap(t, key('composer-vault'));
      }
      final vault = t.widget<VaultScreen>(find.byType(VaultScreen));
      expect(vault.friend, same(_maya));
      expect(vault.chat, isNull);
      expect(messages.sent, isEmpty);
      await close(t);
    });
  }

  for (final elsewhere in [true, false]) {
    testWidgets('Stardust opens only for a friend on this relay (elsewhere $elsewhere)', (t) async {
      directory.elsewhereNow = elsewhere;
      await open(t);
      await tap(t, key('composer-plus'));
      await tap(t, find.text('Send stardust'));
      final page = find.byType(SendSoulsScreen);
      if (elsewhere) {
        expect(page, findsNothing);
        expect(find.textContaining('Stardust can only be sent to friends on yours.'), findsOneWidget);
      } else {
        expect(t.widget<SendSoulsScreen>(page).to, _maya.id);
        Navigator.of(t.element(page)).pop();
        await settle(t);
      }
      expect(messages.sent, isEmpty);
      await close(t);
    });
  }

  for (final secondary in [true, false]) {
    testWidgets('A tip from the message menu names the author and chat (secondary $secondary)', (t) async {
      await open(t);
      final body = find.text('See you');
      if (secondary) {
        RightClick.watch();
        await t.tapAt(t.getCenter(body), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
      } else {
        await t.longPress(body);
      }
      await settle(t);
      await tap(t, find.text('Tip stardust'));
      final page = find.byType(TipScreen);
      final tip = t.widget<TipScreen>(page);
      expect(tip.to, _maya.id);
      final id = 'e4' * 16;
      expect(tip.hashFor(id), tipHashInChat(_me, _maya.id, id));
      expect(await tip.said(25, id), isTrue);
      expect(messages.sent.single, (_person.address, tipText(amount: 25, on: 'See you', id: id)));
      Navigator.of(t.element(page)).pop();
      await settle(t);
      await close(t);
    });
  }

  Future<void> openTip(WidgetTester t) async {
    final account = Me.instance;
    final before = account.souls;
    addTearDown(() => account.seedSouls(before));
    account.seedSouls(900);
    await open(t);
    await t.longPress(find.text('See you'));
    await settle(t);
    await tap(t, find.text('Tip stardust'));
    expect(find.text('Tip 25 to Maya'), findsOneWidget);
  }

  for (final result in ['done', 'sent']) {
    testWidgets('A tip is announced only after final confirmation ($result)', (t) async {
      final approval = dust.pending = Completer<StardustSpent>();
      await openTip(t);
      await tap(t, key('tip-send'));
      expect(messages.sent, isEmpty);
      expect(find.text('Tipping…'), findsOneWidget);
      final attempt = dust.attempts.single;
      expect(attempt.to, _maya.id);
      expect(attempt.hash, tipHashInChat(_me, _maya.id, attempt.id));
      final confirmed = result == 'done';
      if (confirmed) {
        Navigator.of(t.element(find.byType(TipScreen))).pop();
        await settle(t);
        await t.pump(const Duration(seconds: 2));
        expect(find.byType(TipScreen, skipOffstage: false), findsNothing);
      }
      approval.complete(StardustSpent(state: result));
      await settle(t);
      if (confirmed) {
        expect(book.paid(attempt.id)?.n, 25);
        expect(messages.sent.single, (_person.address, tipText(amount: 25, on: 'See you', id: attempt.id)));
      } else {
        expect(book.paid(attempt.id), isNull);
        expect(messages.sent, isEmpty);
        expect(find.textContaining('Still waiting for confirmation'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      await close(t);
    });
  }

  for (final failure in ['unreachable', 'failed']) {
    testWidgets('A tip retry keeps the receipt id only for an uncertain result ($failure)', (t) async {
      dust.failure = failure;
      await openTip(t);
      await tap(t, key('tip-send'));
      expect(messages.sent, isEmpty);
      expect(
        find.textContaining(failure == 'unreachable' ? 'nothing is tipped twice' : 'Tip unavailable'),
        findsOneWidget,
      );
      dust.failure = null;
      await tap(t, key('tip-send'));
      expect(dust.attempts.length, 2);
      final id = dust.attempts.last.id;
      expect(id == dust.attempts.first.id, failure == 'unreachable');
      expect(book.paid(id)?.n, 25);
      expect(messages.sent.single.$2, contains(id));
      expect(find.byType(TipScreen), findsNothing);
      await close(t);
    });
  }

  for (final option in ['Off', '100']) {
    testWidgets('A declined request price update retains the saved price ($option)', (t) async {
      final price = _Price();
      addTearDown(price.dispose);
      await pumpScreen(t, await loadSheet(t), Center(child: PayToDmPane(pay: price)), AppState());
      await tap(t, find.text(option));
      expect(price.price, 25);
      expect(
        find.text(option == 'Off' ? "Couldn't turn it off. Try again." : "Couldn't set the price. Try again."),
        findsOneWidget,
      );
      await close(t);
    });
  }

  testWidgets('Tip details agree with the badge when another receipt belongs to a different chat', (t) async {
    final good = 'a1' * 16, elsewhere = 'b2' * 16;
    final source = _line(1, 'See you');
    final target = Message.from(source);
    await open(
      t,
      lines: [
        _line(3, tipText(amount: 500, on: target.body, id: elsewhere), mine: true),
        _line(2, tipText(amount: 25, on: target.body, id: good), mine: true),
        source,
      ],
    );
    expect(find.byType(TipBadge), findsNothing);
    book.madeHere(StardustTipPaid(id: good, from: _me, to: _maya.id, n: 25, m: tipHashInChat(_me, _maya.id, good)));
    book.madeHere(
      StardustTipPaid(id: elsewhere, from: _me, to: 'elsewhere', n: 500, m: tipHashInChat(_me, 'elsewhere', elsewhere)),
    );
    await settle(t);
    final badge = find.byType(TipBadge);
    expect(t.widget<TipBadge>(badge).tally.n, 25);
    await tap(t, badge);
    expect(find.textContaining('525 stardust'), findsNothing);
    expect(find.text('You · 25 stardust'), findsOneWidget);
    await close(t);
  });
}
