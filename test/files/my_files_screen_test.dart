// My files on the screen (GMFB-37, @matt: "A private file drive for each account, not tied to any space"): its row
// under the search for an account signed in to, the drive shown by the Files space's own page with no chat, invite or
// roles, what is said where there is no account to make it from, and a file of it sent into a space's chat.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:uplink_crypto/account_crypto.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/desktop/own_calls.dart';
import 'package:ghost_messaging/desktop/remote.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/files/drive.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/file_card.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/files/ui/files_screen.dart';
import 'package:ghost_messaging/files/ui/my_files.dart';
import 'package:ghost_messaging/files/ui/send_to_chat.dart';
import 'package:ghost_messaging/ui/shell/nav_bar.dart' show NavRing;
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/files/chat_uploads.dart' show ChatUploads, OutgoingFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';

import 'package:glacier/glacier.dart' show GlacierContext;

import '../support/hover.dart';
import '../support/list_harness.dart';
import '../support/space_store.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

class _NoStore implements LinkStore {
  @override
  Future<PairedPhone?> load() async => null;
  @override
  Future<void> save(PairedPhone phone) async {}
  @override
  Future<void> clear() async {}
}

/// The phone across the link, answering nothing.
class _Phone extends LinkCalls {
  _Phone(Directory dir) : super(PhoneLink(store: _NoStore(), name: 'Test Mac', app: '0.13.61'), DeskStore(dir, keychain: false));
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final drive = Drive.channelOf(Me.mineKeyOf(AccountCrypto.newWords()));

  group('the drive\'s page', () {
    late Directory dir;
    late FilesStore store;
    SpaceFile file(int n, String name, int size, {String? folder}) =>
        SpaceFile(id: n.toRadixString(16).padLeft(32, '0'), name: name, size: size, mime: FileKind.mimeOf(name), sha: '', key: Uint8List(32), prefix: Uint8List(8), by: Drive.signerOf(drive)!.id, byName: 'Matt', at: n, folder: folder);

    setUp(() {
      ListPhone([]).install();
      dir = Directory.systemTemp.createTempSync('ghost-my-files-screen');
      // The device's own hub key is not the drive's: what it may do there is the drive's key's to say.
      store = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: dir);
    });
    tearDown(() async {
      await store.clear();
      dir.deleteSync(recursive: true);
    });

    testWidgets('shows the account\'s files under My files, with room used, and no chat, invite or roles', (tester) async {
      store.put(drive, [file(1, 'passport.pdf', 900), file(2, 'lease.pdf', 300)], info: const FilesInfo(used: 1200, quota: 1 << 30));
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, MyFilesScreen(drive: () async => drive, store: store), AppState());
      expect(find.text('My files'), findsWidgets);
      expect([for (final e in find.byType(FileRow).evaluate()) (e.widget as FileRow).file.name], ['lease.pdf', 'passport.pdf']);
      expect(_key('files-quota'), findsOneWidget);
      expect(_key('files-upload'), findsOneWidget);
      expect(_key('files-chat'), findsNothing);
      expect(find.bySemanticsLabel('Invite people'), findsNothing);
      expect(find.bySemanticsLabel('Space settings'), findsNothing);
      // A file's menu: it may be changed from any device of the account, and sent into a chat.
      await tester.longPress(_key('file-${file(1, '', 0).id}'));
      await settle(tester);
      expect(find.text('Send to a chat'), findsOneWidget);
      expect(find.text('Rename'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(find.textContaining('It goes from every device of your account.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the three views share the personal drive, phone search and file actions', (tester) async {
      store.put(drive, [file(1, 'passport.pdf', 900), file(2, 'lease.pdf', 300)]);
      final state = AppState();
      await pumpScreen(tester, await loadSheet(tester), MyFilesScreen(drive: () async => drive, store: store), state, size: const Size(320, 568));
      final at = tester.getTopLeft(_key('files-view'));
      await tester.tap(_key('files-search-open'));
      await settle(tester);
      await tester.enterText(find.byType(EditableText), 'pass');
      for (final mode in ['Grid', 'Activity', 'Column']) {
        await tester.tap(find.bySemanticsLabel(mode));
        await settle(tester);
        expect(tester.getTopLeft(_key('files-view')), at);
        expect(find.text('passport.pdf'), findsWidgets);
        expect(find.text('lease.pdf'), findsNothing);
        expect(_key('files-chat'), findsNothing);
        if (mode == 'Activity') {
          expect(find.text('You added 1 file to My files', findRichText: true), findsOneWidget);
        }
      }
      await tester.tap(_key('files-search-close'));
      await settle(tester);
      expect(find.byType(FileRow), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a host can route the drive, supply a sidebar and scope search without AppShell', (t) async {
      store.put(drive, [file(1, 'travel.zip', 300)]);
      final sidebar = ValueNotifier<Widget?>(null);
      addTearDown(sidebar.dispose);
      var opens = 0;
      final searches = <(VoiceChannel, FilesStore)>[];
      await pumpScreen(
        t,
        await loadSheet(t),
        FilesHost(
          openDrive: () => opens++,
          openShared: (_, _) => fail('a drive is not a shared space'),
          sidebarOf: (_) => sidebar,
          search: (_, channel, source, _, _, _) => searches.add((channel, source)),
          child: MyFilesScreen(drive: () async => drive, store: store),
        ),
        AppState(),
        size: const Size(1290, 880),
        platform: 'desktop',
      );
      openMyFiles(t.element(find.byType(MyFilesScreen)));
      expect(opens, 1);
      expect(t.widget<FilesSpaceScreen>(find.byType(FilesSpaceScreen)).sidebar, same(sidebar));
      expect(sidebar.value, isNotNull);
      await t.tap(_key('files-search-open'));
      await settle(t);
      expect(searches, [(drive, store)]);
      expect(t.takeException(), isNull);
    });

    testWidgets('the desktop sidebar opens shared links, returns to the drive and manages folders', (t) async {
      store.put(drive, [file(1, 'travel.zip', 300)]);
      final app = AppState()..set(NavStyle.pref, NavStyle.rail.name);
      final shell = GlobalKey<AppShellState>();
      await pumpScreen(
        t,
        await loadSheet(t),
        AppShell(key: shell),
        app,
        size: const Size(1290, 880),
        platform: 'desktop',
      );
      shell.currentState!.show(
        MyFilesScreen(drive: () async => drive, store: store),
        showing: 'files:mine',
      );
      await settle(t);
      final sidebar = _key('drive-sidebar');
      Finder button(String id) => find.descendant(of: sidebar, matching: _key(id));
      expect(find.descendant(of: sidebar, matching: find.text('No folders yet')), findsOneWidget);
      await t.tap(button('files-deal-links'));
      await settle(t);
      expect(_key('deal-links'), findsOneWidget);
      expect(find.text('Not connected to the relay yet.'), findsOneWidget);
      await t.tap(button('drive-new-folder'));
      await settle(t);
      expect(_key('deal-links'), findsNothing);
      expect(find.text('At the top of the space.'), findsOneWidget);
      Navigator.of(t.element(_key('file-words-save'))).pop();
      await settle(t);
      store.put(drive, [file(2, 'budget.pdf', 40, folder: 'Work')]);
      await settle(t);
      final folder = button('drive-folder-Work');
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(t.getCenter(folder));
      await settle(t);
      final menu = find.byWidgetPredicate((w) => w is IconTap && w.label == 'More for Work');
      expect(find.descendant(of: folder, matching: menu), findsOneWidget);
      await mouse.removePointer();
      final hold = await t.startGesture(t.getCenter(folder));
      await t.pump(const Duration(milliseconds: 120));
      await hold.cancel();
      await t.pump();
      await t.longPress(folder);
      await settle(t);
      expect(find.text('New folder in it'), findsOneWidget);
      expect(find.text('Rename'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('the shell sidebar navigates the drive, filters every view and gives way on a phone', (tester) async {
      store.put(drive, [
        file(1, 'receipt.pdf', 900, folder: 'Work/Bills'),
        file(2, 'travel.zip', 300),
        file(3, 'draft.md', 150, folder: 'Work'),
      ], info: const FilesInfo(used: 1350, quota: 1 << 30));
      final state = AppState()..set(NavStyle.pref, NavStyle.rail.name);
      final shell = GlobalKey<AppShellState>();
      await pumpScreen(tester, await loadSheet(tester), AppShell(key: shell), state, size: const Size(1290, 880), platform: 'desktop');
      shell.currentState!.show(MyFilesScreen(drive: () async => drive, store: store), showing: 'files:mine');
      await settle(tester);
      final sidebar = _key('drive-sidebar');
      expect(find.descendant(of: _key('shell-side'), matching: sidebar), findsOneWidget);
      expect(find.descendant(of: sidebar, matching: _key('files-quota')), findsOneWidget);
      expect(find.descendant(of: sidebar, matching: _key('files-deal-links')), findsOneWidget);
      expect(find.byType(FileRow), findsNWidgets(3), reason: 'All files includes nested files');
      expect(_key('drive-folder-Work/Bills'), findsNothing);
      await tester.tap(_key('drive-toggle-Work'));
      await settle(tester);
      await tester.tap(_key('drive-folder-Work/Bills'));
      await settle(tester);
      expect(_key('crumb-Work/Bills'), findsOneWidget);
      expect(find.text('receipt.pdf'), findsWidgets);
      expect(find.text('travel.zip'), findsNothing);
      final held = tester.element(sidebar).tokens.color('app-paper-3');
      expect(fills(_key('drive-type-archive')), isNot(contains(held)));
      expect(await heldFills(tester, _key('drive-type-archive')), contains(held));
      await tester.tap(_key('drive-type-archive'));
      await settle(tester);
      for (final mode in ['Grid', 'Activity', 'Column']) {
        await tester.tap(find.bySemanticsLabel(mode));
        await settle(tester);
        expect(find.text('travel.zip'), findsWidgets);
        expect(find.text('receipt.pdf'), findsNothing);
        expect(find.text('draft.md'), findsNothing);
      }
      expect(shell.currentState!.toggleSide(), isTrue);
      await settle(tester);
      expect(sidebar, findsNothing);
      expect(_key('files-quota'), findsOneWidget);
      await tester.tap(_key('files-type-clear'));
      await settle(tester);
      expect(_key('folder-Work'), findsOneWidget);
      shell.currentState!.toggleSide();
      await settle(tester);
      expect(sidebar, findsOneWidget);
      await tester.tap(_key('drive-folder-Work'));
      await settle(tester);
      tester.view.physicalSize = const Size(412, 892) * 2;
      await settle(tester);
      expect(sidebar, findsNothing);
      expect(_key('crumb-Work'), findsOneWidget);
      expect(find.text('draft.md'), findsWidgets);
      tester.view.physicalSize = const Size(1290, 880) * 2;
      await settle(tester);
      expect(sidebar, findsOneWidget);
      expect(_key('drive-folder-Work/Bills'), findsOneWidget);
      await tester.tap(_key('drive-root'));
      await settle(tester);
      expect(_key('crumb-Work'), findsNothing);
      expect(find.byType(FileRow), findsNWidgets(3));
      store.put(drive, [file(4, 'new.pdf', 100, folder: 'Inbox')]);
      await settle(tester);
      expect(_key('drive-type-archive'), findsNothing);
      expect(_key('drive-folder-Inbox'), findsOneWidget);
      expect(find.text('new.pdf'), findsWidgets);
      shell.currentState!.close();
      await settle(tester);
      expect(sidebar, findsNothing);
      expect(find.byType(MyFilesScreen), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an empty drive says whose devices see what is put in it', (tester) async {
      store.put(drive, const []);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, MyFilesScreen(drive: () async => drive, store: store), AppState());
      expect(find.text('No files yet'), findsWidgets);
      expect(find.textContaining('every device signed in to your account'), findsOneWidget);
      expect(find.textContaining('Everyone in the space'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('My files opens as a page outside a shell and returns to the caller', (t) async {
      await pumpScreen(t, await loadSheet(t), const SizedBox(key: ValueKey('entry')), AppState());
      openMyFiles(t.element(_key('entry')));
      await settle(t);
      expect(_key('my-files'), findsOneWidget);
      expect(find.byType(MyFilesScreen), findsOneWidget);
      await t.binding.handlePopRoute();
      await settle(t);
      expect(_key('entry'), findsOneWidget);
      expect(find.byType(MyFilesScreen), findsNothing);
    });

    testWidgets('a device with no account to make it from says so, and shows no files page', (tester) async {
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, MyFilesScreen(drive: () async => null, store: store), AppState());
      expect(_key('my-files-says'), findsOneWidget);
      expect(find.textContaining('Sign in to your account on this device'), findsOneWidget);
      expect(find.byType(FilesSpaceScreen), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('the row under the search', () {
    setUp(() => ListPhone([ListPhone.conversation(1, '+15551230001', 'See you at eight', name: 'Maya Lindqvist')]).install());

    Account account({String address = ''}) => Account(relay: HubAccountRelay(), port: SmsAccountPort(), store: MemoryMeStore()..kept['acct_address'] = address, profiles: AppAccountProfiles());

    // Under the pill's navigations; beside the rail it is a folder on the rail instead (the group after this one).
    for (final (size, at) in [('phone', const Size(412, 892)), ('wide', const Size(1000, 760))]) {
      testWidgets('on a $size: there with an account signed in to, and it opens My files; not there without one', (tester) async {
        final was = Account.instance;
        addTearDown(() => Account.instance = was);
        Account.instance = account();
        final sheet = await loadSheet(tester);
        AppState state() => AppState()..set(NavStyle.pref, NavStyle.dock.name);
        await pumpScreen(tester, sheet, const AppShell(), state(), size: at);
        await settle(tester);
        expect(_key('quick-mark-read'), findsOneWidget);
        expect(_key('my-files'), findsNothing);

        Account.instance = account(address: '0x52908400098527886E0F7030069857D2E4169EE7');
        await pumpScreen(tester, sheet, const AppShell(key: ValueKey('again')), state(), size: at);
        await settle(tester);
        expect(_key('my-files'), findsOneWidget);
        expect(_key('rail-files'), findsNothing);
        expect(tester.getTopLeft(_key('my-files')).dy, greaterThan(tester.getTopLeft(_key('quick-mark-read')).dy));
        await tester.tap(_key('my-files'));
        await settle(tester);
        // This test's device keeps no recovery words, so the page says why there is no drive here.
        expect(find.byType(MyFilesScreen), findsOneWidget);
        expect(_key('my-files-says'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  // Matt, 2026-12-10: "Move the \"your files\" to a file folder under the friends icon in the navigation rail instead of
  // in the sidebar, also move the + button to the very bottom of the list of items in the navigation rail".
  group('on the rail', () {
    setUp(() => ListPhone([ListPhone.conversation(1, '+15551230001', 'See you at eight', name: 'Maya Lindqvist')]).install());

    Account account({String address = ''}) => Account(relay: HubAccountRelay(), port: SmsAccountPort(), store: MemoryMeStore()..kept['acct_address'] = address, profiles: AppAccountProfiles());

    for (final direction in TextDirection.values) {
      testWidgets('a folder in More, the plus under More, and no row under the search (${direction.name})', (tester) async {
        final was = Account.instance;
        addTearDown(() => Account.instance = was);
        Account.instance = account();
        final sheet = await loadSheet(tester);
        AppState state() => AppState()..set(NavStyle.pref, NavStyle.rail.name);
        await pumpScreen(tester, sheet, const AppShell(), state(), size: const Size(1000, 760), platform: 'desktop', direction: direction);
        await settle(tester);
        expect(tester.getRect(_key('rail-new')).top, greaterThan(tester.getRect(_key('rail-more')).bottom - 1));
        await tester.tap(_key('rail-more'));
        await settle(tester);
        expect(_key('rail-contacts'), findsOneWidget);
        expect(_key('rail-files'), findsNothing);
        await tester.tap(_key('rail-more'));
        await settle(tester);

        Account.instance = account(address: '0x52908400098527886E0F7030069857D2E4169EE7');
        await pumpScreen(tester, sheet, const AppShell(key: ValueKey('again')), state(), size: const Size(1000, 760), platform: 'desktop', direction: direction);
        await settle(tester);
        expect(_key('my-files'), findsNothing, reason: 'not under the search beside the rail');
        expect(tester.widget<NavRing>(_key('rail-more')).shown, isFalse);
        await tester.tap(_key('rail-more'));
        await settle(tester);
        final contacts = tester.getRect(_key('rail-contacts')), files = tester.getRect(_key('rail-files'));
        expect(files.top, greaterThan(contacts.bottom - 1));
        expect((files.center.dx - contacts.center.dx).abs(), lessThan(1));
        expect(tester.widget<AppIcon>(find.descendant(of: _key('rail-files'), matching: find.byType(AppIcon))).icon, Lucide.folder);
        expect(find.descendant(of: _key('rail-files'), matching: find.text(Drive.name)), findsOneWidget);
        await tester.tap(_key('rail-files'));
        await settle(tester);
        expect(find.byType(MyFilesScreen), findsOneWidget);
        expect(tester.widget<NavRing>(_key('rail-more')).shown, isTrue, reason: 'lit while My files is open');
        expect(tester.takeException(), isNull);
      });
    }
  });

  // Matt, 2026-12-11: "the \"my files\" circle isn't showing up on this mac but is on others": a computer paired with a
  // phone keeps no account of its own; the phone's is its account, and the phone hands it the key the drive is made from.
  group('choosing where a file goes', () {
    final file = SpaceFile(
      id: '8' * 32,
      name: 'notes.txt',
      size: 10,
      mime: 'text/plain',
      sha: '',
      key: Uint8List(32),
      prefix: Uint8List(8),
      by: 'me',
      byName: 'Me',
      at: 1,
    );
    const maya = Buddy(username: 'maya', id: 'first', key: '', name: 'Maya');
    final chat = VoiceChannel.make('Books', kind: SpaceKind.text);

    Future<_Reader> choose(
      WidgetTester t, {
      List<Buddy> friends = const [],
      List<VoiceChannel> spaces = const [],
    }) async {
      final store = _Reader();
      ListPhone([]).install();
      await pumpScreen(t, await loadSheet(t), const Text('Drive'), AppState());
      sendFileToChat(t.element(find.text('Drive')), drive, file, store: store, friends: friends, spaces: spaces);
      await settle(t);
      return store;
    }

    Future<void> finish(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
    }

    testWidgets('there is no transfer when there are no destinations', (t) async {
      final store = await choose(t);
      expect(find.textContaining('There is no space or friend'), findsOneWidget);
      expect(store.fetches, 0);
      await finish(t);
    });

    for (final friend in [false, true]) {
      testWidgets('a changed destination cancels the transfer during download (friend $friend)', (t) async {
        final friends = [maya];
        final spaces = [chat];
        final store = await choose(t, friends: friends, spaces: spaces);
        await t.tap(find.text(friend ? 'Maya' : 'Books'));
        await settle(t);
        expect(store.fetches, 1);
        expect(find.text('Getting notes.txt…'), findsOneWidget);
        friends[0] = const Buddy(username: 'maya', id: 'second', key: '', name: 'Maya');
        spaces.clear();
        store.result.complete('local-file.txt');
        await settle(t);
        expect(find.text('The destination changed. Choose a chat again.'), findsOneWidget);
        expect(find.textContaining('Sending notes.txt'), findsNothing);
        await finish(t);
      });

      for (final error in [FilesError(403, 'No access'), FilesError(-1, 'Cancelled'), StateError('offline')]) {
        testWidgets('source download error is handled for friend $friend ($error)', (t) async {
          final store = await choose(t, friends: [maya], spaces: [chat]);
          await t.tap(find.text(friend ? 'Maya' : 'Books'));
          await settle(t);
          store.result.completeError(error);
          await settle(t);
          expect(store.fetches, 1);
          if (error is FilesError) {
            expect(find.text(error.message), error.status == -1 ? findsNothing : findsOneWidget);
          } else {
            expect(find.textContaining("Couldn't send it:"), findsOneWidget);
          }
          expect(find.textContaining('sent to'), findsNothing);
          await finish(t);
        });
      }
    }

    testWidgets('the file chooser hands the selected file to an open room and releases the room after sending', (
      t,
    ) async {
      final room = _room();
      Voice.instance.putHangout(room);
      addTearDown(Voice.instance.clearHangouts);
      final dir = Directory.systemTemp.createTempSync('uplink-drive-room-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final notes = File('${dir.path}/notes.txt')..writeAsStringSync('Test notes');
      final store = await choose(t, spaces: [room.channel]);
      await t.tap(find.text(room.channel.name));
      await settle(t);
      store.result.complete(notes.path);
      await settle(t);
      expect(store.uploads.into, room.channel.seed);
      expect(room.messages.single.files.single.name, 'notes.txt');
      expect(find.text('notes.txt sent to Lounge'), findsOneWidget);
      expect(room.opened, isFalse);
      expect(notes.readAsStringSync(), 'Test notes');
      await finish(t);
    });

    testWidgets('a file forwarded to a friend without a signed-in account stays unsent', (t) async {
      final store = await choose(t, friends: [maya]);
      await t.tap(find.text('Maya'));
      await settle(t);
      store.result.complete('local-file.txt');
      await settle(t);
      expect(find.textContaining('Files to a friend need an Uplink account'), findsOneWidget);
      expect(find.textContaining('sent to Maya'), findsNothing);
      expect(store.uploads.asked, 0);
      await finish(t);
    });

    testWidgets('an offline room gives a connection error instead of reporting delivery', (t) async {
      final store = await choose(t, spaces: [chat]);
      await t.tap(find.text('Books'));
      await settle(t);
      store.result.complete('local-file.txt');
      await settle(t);
      expect(find.textContaining('Not connected to the relay yet'), findsOneWidget);
      expect(find.textContaining('sent to Books'), findsNothing);
      await finish(t);
    });
  });

  group('a computer paired with a phone', () {
    test('has My files where the phone is in an account, and not where it is in none', () async {
      final root = Directory.systemTemp.createTempSync('ghost-my-files-paired');
      final wasCalls = Sms.calls, wasAccount = Account.instance;
      addTearDown(() {
        Sms.calls = wasCalls;
        Account.instance = wasAccount;
        root.deleteSync(recursive: true);
      });
      Account.instance = Account(relay: HubAccountRelay(), port: SmsAccountPort(), store: MemoryMeStore(), profiles: AppAccountProfiles());
      final dir = Directory('${root.path}/own')..createSync();
      final own = DeskOwnCalls(_Phone(root), dir, keychain: false);
      Sms.calls = own;
      expect(Account.instance.signedIn, isFalse, reason: 'the computer keeps no account of its own');
      expect(myFilesHere(), isFalse, reason: 'a phone that has said nothing of an account');
      own.takePhoneAccount({'a': '0x52908400098527886E0F7030069857D2E4169EE7', 'u': 'matt'});
      expect(myFilesHere(), isTrue);
      own.takePhoneAccount({'a': '', 'u': ''});
      expect(myFilesHere(), isFalse, reason: 'the phone signed out');
    });
  });

  group('a file sent into a space\'s chat', () {
    test('discarding a pending file cannot report that it was sent', () async {
      final room = _room();
      final up = _Uploads();
      final f = File('${Directory.systemTemp.createTempSync('send-cancel-').path}/notes.txt')
        ..writeAsStringSync('hello');
      addTearDown(() => f.parent.deleteSync(recursive: true));
      final result = sendPathToRoom(room, f.path, up);
      room.discard(room.outgoing.single, up);
      expect(await result, 'Sending cancelled.');
      expect(room.messages, isEmpty);
      expect(up.dropped, 1);
      expect(f.existsSync(), isTrue);
    });

    test('missing source files stop before the room queues a message', () async {
      final room = _room();
      final up = _Uploads();
      final dir = Directory.systemTemp.createTempSync('send-missing-');
      addTearDown(() => dir.deleteSync(recursive: true));
      expect(await sendPathToRoom(room, '${dir.path}/missing.txt', up), "It couldn't be read to send.");
      expect(up.asked, 0);
      expect(room.outgoing, isEmpty);
    });

    test('only spaces with a chat are offered, this device\'s own before a circle\'s', () {
      const lounge = VoiceChannel(seed: '1111111111111111111111111111111111111111111111111111111111111111', name: 'Lounge', kind: SpaceKind.text);
      const box = VoiceChannel(seed: '2222222222222222222222222222222222222222222222222222222222222222', name: 'Drop box', kind: SpaceKind.files);
      final call = VoiceChannel.ofGroup('g1', 'Family');
      expect([for (final c in chatsForFiles(from: [call, lounge, box])) c.name], ['Lounge', 'Drop box']);
    });

    test('it goes up through the space\'s own storage and the message is sent; one that stops says where it waits', () async {
      final room = _room();
      final up = _Uploads();
      final f = File('${Directory.systemTemp.createTempSync('ghost-send').path}/passport.pdf')..writeAsBytesSync(List.filled(4000, 7));
      addTearDown(() => f.parent.deleteSync(recursive: true));
      expect(await sendPathToRoom(room, f.path, up), isNull);
      expect(up.asked, 1);
      expect(up.into, room.channel.seed, reason: 'sealed again under the space it goes to, not the drive');
      expect(room.outgoing, isEmpty);
      expect(room.messages.last.files.single.name, 'passport.pdf');

      up.failing = true;
      final why = await sendPathToRoom(room, f.path, up);
      expect(why, contains('Can\'t reach the files server.'));
      expect(why, contains('It waits in Lounge\'s chat, with Try again.'));
      expect(room.outgoing, hasLength(1));
    });
  });

  // GMFB-37, "Send a file from the drive into any chat": a friend's chat carries files too.
  group('a file sent to a friend', () {
    Buddy friend(String username, {String name = '', String state = 'yes', int at = 0}) => Buddy(username: username, id: 'id-$username-$at', key: '', name: name, state: state, at: at);

    test('friends on this relay are offered, one of each, by the name shown; none where the phone does the sending', () {
      final all = [friend('zed'), friend('maya', name: 'Maya'), friend('away'), friend('asked', state: 'asked'), friend('maya', name: 'Maya', at: 5)];
      bool elsewhere(Buddy b) => b.username == 'away';
      expect([for (final b in friendsForFiles(from: all, elsewhere: elsewhere, ownNetwork: true)) b.shown], ['Maya', 'zed']);
      expect(friendsForFiles(from: all, elsewhere: elsewhere, ownNetwork: false), isEmpty);
      expect(friendsForFiles(from: const [], ownNetwork: true), isEmpty);
      expect(friendsForFiles(from: const []), isEmpty);
    });

    for (final removedDuringUpload in [false, true]) {
      test(
        'recheck a file recipient before upload and before delivering the card (during upload $removedDuringUpload)',
        () async {
          final up = _Uploads();
          final dir = Directory.systemTemp.createTempSync('send-selection-');
          addTearDown(() => dir.deleteSync(recursive: true));
          final file = File('${dir.path}/notes.txt')..writeAsStringSync('notes');
          final sent = <String>[];
          final result = await sendPathToFriend(
            friend('maya'),
            file.path,
            up,
            mineKey: () async => List.filled(32, 17),
            byName: 'Me',
            canSend: () => removedDuringUpload && up.asked == 0,
            send: (to, words) async {
              sent.add(to);
              return true;
            },
          );
          expect(result, 'The destination changed. Choose a chat again.');
          expect(sent, isEmpty);
          expect(up.asked, removedDuringUpload ? 1 : 0);
          expect(file.readAsStringSync(), 'notes');
        },
      );
    }

    test('it goes up into the account\'s "sent to friends" space and the friend is sent its card; a stop says why', () async {
      final up = _Uploads();
      final f = File('${Directory.systemTemp.createTempSync('ghost-send-friend').path}/lease.pdf')..writeAsBytesSync(List.filled(3000, 7));
      addTearDown(() => f.parent.deleteSync(recursive: true));
      final mineKey = Me.mineKeyOf(AccountCrypto.newWords());
      final sent = <(String, String)>[];
      var taken = true;
      Future<String?> go() => sendPathToFriend(friend('maya'), f.path, up, byName: 'matt', mineKey: () async => mineKey, send: (to, words) async {
            if (taken) sent.add((to, words));
            return taken;
          }, refusal: () => null);

      expect(await go(), isNull);
      expect(up.into, FileCard.seedOf(mineKey), reason: 'sealed again for the friend, never the drive\'s own seed');
      expect(up.into, isNot(drive.seed));
      expect(sent.single.$1, '@maya');
      final card = FileCard.of(sent.single.$2)!;
      expect(card.seed, FileCard.seedOf(mineKey));
      expect(card.files.single.name, 'lease.pdf');
      expect(card.files.single.size, 3000);
      expect(card.line, startsWith('📎 lease.pdf'));

      taken = false;
      expect(await go(), contains('No connection'));
      up.failing = true;
      expect(await go(), 'Can\'t reach the files server.');
      up.crash = true;
      expect(await go(), contains("It didn't go up"));
      expect(up.dropped, 2);
      expect(await sendPathToFriend(friend('maya'), f.path, up, mineKey: () async => null, send: (_, _) async => true, byName: 'matt'), contains('need an Uplink account'));
      expect(sent, hasLength(1));
    });
  });
}

/// A space someone else owns, this device a member in it.
HangoutRoom _room() {
  final keys = NetKeys.generate(), owner = NetKeys.generate();
  final channel = VoiceChannel.make('Lounge', owner: NetCrypto.hex(owner.public));
  final store = MemoryHangoutStore();
  store.keepRoster(channel.chatRoom, Roster.first(channel.owner));
  return HangoutRoom(channel: channel, route: _NoRoute(keys.id), name: 'Me', signer: KeysSigner(keys), store: store);
}

class _Reader extends Fake implements FilesStore {
  final result = Completer<String>();
  int fetches = 0;
  final uploads = _Uploads();

  @override
  Future<SpaceFile> uploadForChat(VoiceChannel c, OutgoingFile f, {required String byName, required int thumbMost, required void Function() moved, FileSource? source}) =>
      uploads.uploadForChat(c, f, byName: byName, thumbMost: thumbMost, moved: moved);

  @override
  String? cached(SpaceFile f) => null;
  @override
  Future<String> fetch(VoiceChannel c, SpaceFile f) {
    fetches++;
    return result.future;
  }
}

class _Uploads implements ChatUploads {
  int dropped = 0;
  bool failing = false;
  bool crash = false;
  int asked = 0;
  String? into;

  @override
  Future<SpaceFile> uploadForChat(VoiceChannel c, OutgoingFile f, {required String byName, required int thumbMost, required void Function() moved}) async {
    asked++;
    into = c.seed;
    if (crash) throw StateError('Provider unavailable');
    if (failing) throw FilesError(0, 'Can\'t reach the files server.');
    return SpaceFile(id: NetCrypto.hex(NetCrypto.randomBytes(16)), name: f.name, size: f.size, mime: f.mime, sha: '', key: NetCrypto.randomBytes(32), prefix: NetCrypto.randomBytes(8), by: 'me', byName: byName, at: 0);
  }

  @override
  void drop(OutgoingFile f) => dropped++;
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
