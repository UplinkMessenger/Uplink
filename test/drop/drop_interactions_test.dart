// The Drop and Share Location panel (lib/drop/screen.dart) as it is pressed. The clipboard and GPS are used only when
// asked, and nothing leaves before it is confirmed. test/drop/drop_test.dart has the sealed transfer behind it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/drop/host.dart';
import 'package:ghost_messaging/drop/screen.dart';
import 'package:ghost_messaging/drop/street_map.dart';
import 'package:ghost_messaging/drop/wire.dart';
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/file_card.dart';
import 'package:ghost_messaging/friends/safety_number.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show PaneSection;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/market/marketplace_screen.dart';
import 'package:ghost_messaging/voice/voice.dart' show VoiceChannel;
import 'package:ghost_messaging/files/chat_uploads.dart' show OutgoingFile;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'drop_map_test.dart' show TestLocation;
import '../support/list_harness.dart';
import '../support/listed_friends.dart';
import '../support/plugin_modules.dart';

class _Account extends Fake with ChangeNotifier implements Account {
  @override
  bool get signedIn => true;
  int deviceReads = 0;
  @override
  String get device {
    deviceReads++;
    return 'ab' * 16;
  }
  @override
  String get address => 'demo';
}

class _Friends extends Buddies {
  _Friends() : super(ListedFriends()) {
    all = [maya];
  }
  final key = NetKeys.generate(), own = NetKeys.generate();
  @override
  ({String id, String key}) get me =>
      (id: own.id, key: base64Encode(own.public));
  late final maya = Buddy(
    username: 'maya',
    name: 'Maya',
    id: key.id,
    key: base64Encode(key.public),
  );
  bool remote = false;
  @override
  bool beyond(Buddy b) => remote;
}

class _Host extends Fake with ChangeNotifier implements Transfers {
  @override
  final app = AppState();
  @override
  String get me => 'local';
  @override
  Future<String?> Function()? armed;
  final items = <Parcel>[];
  final sent = <(String, Json?)>[];
  bool enabled = true, fail = false;
  Completer<bool>? pending;
  @override
  Permit grant(bool pin) =>
      () => enabled;
  @override
  bool allowed(String peer, bool pin) => enabled;
  @override
  Future<bool> offer(
    String peer,
    Json? data,
    Permit current, {
    bool pin = false,
  }) async {
    expect(current(), isTrue);
    sent.add((peer, data));
    if (fail) throw StateError('disconnected');
    return pending == null ? true : await pending!.future;
  }

  @override
  Iterable<Parcel> inbox(bool pin) =>
      items.where((item) => item.location == pin && item.active);
  @override
  void forget(Parcel item) {
    items.remove(item);
    notifyListeners();
  }
}

class _LargeFile extends Fake implements File {
  @override
  Future<int> length() async => 512 * 1024 * 1024 + 1;
}

final class _Oversized extends IOOverrides {
  _Oversized(this.path);
  final String path;

  @override
  File createFile(String path) =>
      this.path == path ? _LargeFile() : super.createFile(path);
}

class _Store extends Fake implements FilesStore {
  _Store(this.path);
  final String path;
  final uploaded = <OutgoingFile>[];
  @override
  Future<SpaceFile> uploadForChat(
    VoiceChannel c,
    OutgoingFile f, {
    required String byName,
    required int thumbMost,
    required void Function() moved,
    FileSource? source,
  }) async {
    uploaded.add(f);
    moved();
    return attachment(f.name);
  }

  @override
  Future<String> fetch(VoiceChannel c, SpaceFile f) async => path;
}

SpaceFile attachment(String name, {String? sha}) => SpaceFile(
  id: randomId(),
  name: name,
  size: 3,
  at: 1,
  by: 'aa' * 32,
  byName: '',
  mime: 'image/png',
  sha: sha ?? 'ab' * 32,
  key: Uint8List(32),
  prefix: Uint8List(8),
);

void main() {
  late _Host host;
  late _Friends friends;
  late TestDefaultBinaryMessenger messenger;
  setUp(() {
    ListPhone(const []).install();
    host = _Host();
    friends = _Friends();
    final account = Account.instance, buddies = Buddies.instance;
    Account.instance = _Account();
    Buddies.instance = friends;
    messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    SafetyNumber.setVerified(
      host.app,
      id: friends.maya.id,
      key: friends.maya.key,
      on: true,
    );
    addTearDown(() {
      Account.instance = account;
      Buddies.instance = buddies;
      host.dispose();
      friends.dispose();
    });
  });

  Future<void> mount(WidgetTester tester, {bool pin = false}) async {
    await pumpScreen(
      tester,
      await loadSheet(tester),
      TransferPanel(host: host, permit: host.grant(pin), pin: pin),
      host.app,
      size: const Size(610, 1450),
    );
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final hit = find.text(label);
    await tester.ensureVisible(hit);
    await tester.tap(hit);
    await tester.pump();
    await tester.pump();
  }

  const enable = 'Allow one clipboard request';

  testWidgets('cancel, timeout and leaving revoke clipboard access', (
    tester,
  ) async {
    await mount(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tap(tester, enable);
    final old = host.armed!;
    await tap(tester, 'Cancel clipboard access');
    expect(host.armed, isNull);
    expect(await old(), isNull);
    await tap(tester, enable);
    await tester.pump(const Duration(minutes: 2));
    expect(host.armed, isNull);
    await tap(tester, enable);
    await tester.pumpWidget(const SizedBox());
    expect(host.armed, isNull);
  });

  testWidgets(
    'Receive coalesces requests and consumes only local text after successful copy',
    (tester) async {
      final other = Parcel(
        friends.maya.id,
        {'text': 'theirs'},
        false,
        () => true,
      );
      final mine = Parcel(host.me, {'text': 'mine'}, false, () => true);
      host.items.add(other);
      host.pending = Completer<bool>();
      var denied = true;
      final copied = <String>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') {
          if (denied) throw PlatformException(code: 'blocked');
          copied.add((c.arguments as Map)['text'] as String);
        }
        return null;
      });
      await mount(tester);
      await tap(tester, 'Receive Drop');
      await tap(tester, 'Receive Drop');
      expect(host.sent, [(host.me, null)]);
      host.pending!.complete(false);
      await tester.pump();
      host.fail = true;
      await tap(tester, 'Receive Drop');
      expect(host.sent, hasLength(2));
      host.items.add(mine);
      await tap(tester, 'Receive Drop');
      expect(host.items, [other, mine]);
      denied = false;
      await tap(tester, 'Receive Drop');
      expect(host.items, [other]);
      expect(copied, ['mine']);
      expect(host.sent, hasLength(2));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'editing disables the previous pin and areas send only rounded coordinates',
    (tester) async {
      await mount(tester, pin: true);
      await tap(tester, 'Maya');
      final editor = find.byType(EditableText).first;
      await tester.enterText(editor, '41.01429, 15.01782');
      await tap(tester, 'Set');
      await tester.enterText(editor, 'not a coordinate');
      await tester.pump();
      await tap(tester, 'Send pin to @maya');
      expect(host.sent, isEmpty);
      await tap(tester, 'Set');
      expect(find.textContaining('Use latitude, longitude'), findsOneWidget);
      await tester.enterText(editor, '41.01429, 15.01782');
      await tap(tester, 'Set');
      await tap(tester, 'Area');
      await tap(tester, 'Send area to @maya');
      expect(host.sent.single.$1, friends.maya.id);
      expect(host.sent.single.$2, const Pin(41.01, 15.02, area: true).json);
      expect(tester.widget<EditableText>(editor).controller.text, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a received map stays hidden until requested and expires with its parcel',
    (tester) async {
      final item = Parcel(
        friends.maya.id,
        const Pin(89, 15).json,
        true,
        () => true,
      );
      host.items.add(item);
      await mount(tester, pin: true);
      expect(find.byType(StreetMap), findsNothing);
      await tap(tester, 'Load map');
      expect(find.byType(StreetMap), findsOneWidget);
      final map = tester.widget<StreetMap>(find.byType(StreetMap));
      expect(map.current(), isTrue);
      host.enabled = false;
      expect(map.current(), isFalse);
      host.enabled = true;
      await tap(tester, 'Hide map');
      await tap(tester, 'Load map');
      host.forget(item);
      await tester.pump();
      expect(find.byType(StreetMap), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  Future<void> finishIO(WidgetTester tester) async {
    for (
      var i = 0;
      i < 100 && find.text('Working…').evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(find.text('Working…'), findsNothing);
  }

  testWidgets(
    'paste stages a picture, clears it, and keeps it after a failed send',
    (tester) async {
      String? image;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (c) async => null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('ghost_desktop/system'),
        (c) async => c.method == 'pasteImage' ? image : null,
      );
      await mount(tester);
      await tap(tester, 'Paste');
      expect(find.textContaining('Copy text, a link'), findsOneWidget);
      image = '/nonexistent/drop/sample.png';
      await tap(tester, 'Paste');
      expect(find.text('sample.png'), findsOneWidget);
      await tap(tester, 'Clear files');
      expect(find.text('sample.png'), findsNothing);
      await tap(tester, 'Paste');
      await tap(tester, 'Maya');
      friends.remote = true;
      await tap(tester, 'Send to @maya');
      expect(find.textContaining('compatible relay'), findsOneWidget);
      await tap(tester, 'My devices');
      await tap(tester, 'Send to My devices');
      await finishIO(tester);
      expect(
        find.textContaining('Could not complete this action'),
        findsOneWidget,
      );
      expect(find.text('sample.png'), findsOneWidget);
      expect(host.sent, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  _Store withFile() {
    final dir = Directory.systemTemp.createTempSync('drop-check-');
    final image = File('${dir.path}/hello.png')..writeAsBytesSync([1, 2, 3]);
    final old = FilesStore.instance, store = _Store(image.path);
    FilesStore.instance = store;
    addTearDown(() {
      FilesStore.instance = old;
      dir.deleteSync(recursive: true);
    });
    return store;
  }

  testWidgets(
    'the reviewed file is uploaded once and sent with its name and MIME type',
    (tester) async {
      final store = withFile();
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (c) async => null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('ghost_desktop/system'),
        (c) async => c.method == 'pasteImage' ? store.path : null,
      );
      await mount(tester);
      await tap(tester, 'Paste');
      await tap(tester, 'Send to My devices');
      await finishIO(tester);
      expect(store.uploaded.single.mime, 'image/png');
      expect(store.uploaded.single.size, 3);
      final card = FileCard.fromJson(host.sent.single.$2!['files'])!;
      expect(card.files.single.name, 'hello.png');
      expect(find.text('Clear files'), findsNothing);
      expect(File(store.path).existsSync(), isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'failed file verification stops export before any platform save',
    (tester) async {
      withFile();
      final card = FileCard(seed: 'ef' * 32, files: [attachment('sample.png')]);
      host.items.add(
        Parcel(friends.maya.id, {'files': card.toJson()}, false, () => true),
      );
      final exports = <String>[];
      messenger.setMockMethodCallHandler(
        const MethodChannel('ghost_desktop/system'),
        (call) async {
          if (['saveFile', 'shareFile', 'copyImage'].contains(call.method)) {
            exports.add(call.method);
          }
          return null;
        },
      );
      await mount(tester);
      for (final action in [
        'Save',
        if (FilePlatform.canShare) 'Share',
        if (FilePlatform.canCopyPicture) 'Copy picture',
      ]) {
        await tap(tester, action);
        await finishIO(tester);
        expect(
          find.text('File expired or could not be verified.'),
          findsOneWidget,
        );
        expect(exports, isEmpty);
      }
      expect(host.items, hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'entry points require access, open the correct panel and close without reading the clipboard',
    (tester) async {
      final initial = PluginRegistry.instance, identity = Net.instance.id;
      Net.instance.id = friends.own.id;
      final app = host.app;
      final home = GlobalKey();
      await pumpScreen(
        tester,
        await loadSheet(tester),
        SizedBox(key: home),
        app,
        size: const Size(600, 1000),
      );
      final context = home.currentContext!;
      expect(receiveDrop(context), isFalse);
      await openTransfer(context);
      await tester.pump();
      expect(find.byType(TransferPanel), findsNothing);
      final plugins = [
        for (final id in ['drop', 'sharelocation'])
          () {
            final p = parsePack(
              coreBytes(id),
              appVersion: '0.14.6',
              submission: true,
            );
            return PackPlugin(
              p.pack!,
              source: PluginSource.reviewed,
              approval: PackApproval(
                plugin: id,
                version: '1.0.0',
                sha256: p.sha256!,
                key: 'test',
                sig: 'test',
                at: 0,
              ),
            );
          }(),
      ];
      PluginRegistry.instance = PluginRegistry(plugins);
      for (final p in plugins) {
        app.set(PluginRegistry.switchKey(p), 'on');
      }
      final transfers = Transfers.bind(app, (_) {});
      try {
        final drop = openTransfer(context);
        await tester.pumpAndSettle();
        expect(find.byType(TransferPanel), findsOneWidget);
        expect(find.text('Send to My devices'), findsOneWidget);
        Navigator.of(context).pop();
        await tester.pumpAndSettle();
        await drop;
        SafetyNumber.setVerified(
          app,
          id: friends.maya.id,
          key: friends.maya.key,
          on: false,
        );
        final unverified = openTransfer(
          context,
          pin: true,
          friend: friends.maya,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('friend-safety-digits')),
          findsOneWidget,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await unverified;
        expect(find.byType(TransferPanel), findsNothing);
        SafetyNumber.setVerified(
          app,
          id: friends.maya.id,
          key: friends.maya.key,
          on: true,
        );
        final dialog = openTransfer(context, pin: true, friend: friends.maya);
        await tester.pumpAndSettle();
        expect(find.text('To @maya'), findsOneWidget);
        expect(find.text('One-time pin'), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('Close'));
        await tester.pumpAndSettle();
        await dialog;
        expect(find.byType(TransferPanel), findsNothing);

        await pumpScreen(
          tester,
          await loadSheet(tester),
          const MarketplaceScreen(),
          app,
          size: const Size(1060, 1200),
        );
        await tester.tap(find.byKey(const ValueKey('market-tools')));
        await settle(tester);
        final section = find.byWidgetPredicate(
          (w) => w is PaneSection && w.title == 'Your plugins',
        );
        expect(section, findsOneWidget);
        for (final location in [false, true]) {
          await tap(tester, location ? 'Share Location' : 'Drop');
          await settle(tester);
          final panel = tester.widget<TransferPanel>(
            find.byType(TransferPanel),
          );
          expect(panel.host, same(transfers));
          expect(panel.pin, location);
          expect(panel.friend, isNull);
          expect(panel.permit(), isTrue);
          expect(
            find.text(location ? 'Load street map' : 'Send to My devices'),
            findsOneWidget,
          );
          await tester.binding.handlePopRoute();
          await settle(tester);
          expect(find.byType(TransferPanel), findsNothing);
          expect(section, findsOneWidget);
        }
        final permit = transfers.grant(false)!;
        final account = Account.instance as _Account;
        expect(permit(), isTrue);
        Net.instance.id = friends.maya.id;
        final reads = account.deviceReads;
        expect(permit(), isFalse);
        expect(account.deviceReads, reads, reason: 'an old grant must not create a device ID');
      } finally {
        await tester.pumpWidget(const SizedBox());
        transfers.dispose();
        Net.instance.id = identity;
        PluginRegistry.instance = initial;
      }
    },
  );

  if (Platform.isMacOS) {
    testWidgets(
      'file and picture pickers and avatar drops only stage files and never send automatically',
      (tester) async {
        final store = withFile();
        var count = 6;
        messenger.setMockMethodCallHandler(
          const MethodChannel('ghost_desktop/system'),
          (c) async => switch (c.method) {
            'pickFiles' => List.filled(count, store.path),
            'pickPictures' => [store.path],
            _ => null,
          },
        );
        await mount(tester);
        await tap(tester, 'Files');
        expect(find.text('Choose up to five files.'), findsOneWidget);
        count = 0;
        await tap(tester, 'Files');
        expect(find.text('Clear files'), findsNothing);
        await tap(tester, 'Photos');
        expect(find.text('hello.png'), findsOneWidget);
        await tap(tester, 'Clear files');
        final drop = FilePlatform.recipientDrop!;
        drop([store.path], -100, -100);
        await tester.pump();
        expect(
          find.textContaining('Drop files on a recipient'),
          findsOneWidget,
        );
        final target = tester.getCenter(find.text('Maya'));
        drop([store.path], target.dx, target.dy);
        await tester.pump();
        await tester.pump();
        expect(find.text('Send to @maya'), findsOneWidget);
        expect(find.text('hello.png'), findsOneWidget);
        expect(host.sent, isEmpty);
        expect(store.uploaded, isEmpty);
        await tester.pumpWidget(const SizedBox());
        expect(FilePlatform.recipientDrop, isNull);
      },
    );
  }

  testWidgets('multibyte text above the byte limit stays local', (
    tester,
  ) async {
    await mount(tester);
    await tester.enterText(find.byType(EditableText), 'é' * 8300);
    await tester.pump();
    await tap(tester, 'Send to My devices');
    expect(host.sent, isEmpty);
    expect(find.text('Enter text or a link up to 16 KB.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  if (Platform.isMacOS) {
    testWidgets('verified image bytes reach Save, Share and Copy picture', (
      tester,
    ) async {
      final store = withFile();
      final digest = sha256
          .convert(File(store.path).readAsBytesSync())
          .toString();
      final card = FileCard(
        seed: 'ef' * 32,
        files: [attachment('copy.png', sha: digest)],
      );
      host.items.add(
        Parcel(friends.maya.id, {'files': card.toJson()}, false, () => true),
      );
      final target = File('${store.path}.copy');
      String? copied, shared;
      messenger.setMockMethodCallHandler(
        const MethodChannel('ghost_desktop/system'),
        (c) async {
          if (c.method == 'saveFile') return target.path;
          if (c.method == 'shareFile') {
            shared = (c.arguments as Map)['path'] as String;
          }
          if (c.method == 'copyImage') {
            copied = (c.arguments as Map)['path'] as String;
            return true;
          }
          return null;
        },
      );
      await mount(tester);
      await tap(tester, 'Save');
      await finishIO(tester);
      expect(target.readAsBytesSync(), [1, 2, 3]);
      expect(shared, isNull);
      await tap(tester, 'Share');
      await finishIO(tester);
      expect(shared, store.path);
      expect(copied, isNull);
      await tap(tester, 'Copy picture');
      await finishIO(tester);
      expect(copied, store.path);
      expect(find.text('Picture copied'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'denied GPS leaves manual entry available and a new fix still needs confirmation',
      (tester) async {
        final gps = TestLocation()..blocked = true;
        final old = GeolocatorPlatform.instance;
        GeolocatorPlatform.instance = gps;
        addTearDown(() => GeolocatorPlatform.instance = old);
        await mount(tester, pin: true);
        await tap(tester, 'Maya');
        await tap(tester, 'Use current location');
        expect(find.textContaining('Position unavailable.'), findsOneWidget);
        gps.blocked = false;
        await tap(tester, 'Use current location');
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText).first)
              .controller
              .text,
          '42.00000, -71.00000',
        );
        expect(host.sent, isEmpty);
        await tap(tester, 'Send pin to @maya');
        expect(host.sent.single.$2, const Pin(42, -71).json);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'cancelling safety verification leaves the previous recipient selected',
    (tester) async {
      SafetyNumber.setVerified(
        host.app,
        id: friends.maya.id,
        key: friends.maya.key,
        on: false,
      );
      await mount(tester);
      await tap(tester, 'Maya');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('friend-safety-digits')),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Send to My devices'), findsOneWidget);
      expect(host.sent, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a late clipboard read cannot use a new permission after backgrounding',
    (tester) async {
      final read = Completer<Map<String, String>>();
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (c) async => c.method == 'Clipboard.getData' ? read.future : null,
      );
      await mount(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tap(tester, enable);
      final answer = host.armed!;
      host.armed =
          null; // The wire takes the one-shot reply before awaiting it.
      final pending = answer();
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tap(tester, enable);
      read.complete({'text': 'private fixture'});
      await tester.pump();
      expect(await pending, isNull);
      expect(host.armed, isNotNull);
      expect(await host.armed!(), 'private fixture');
      await tester.pump();
      expect(host.armed, isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'A fixed recipient pin closes after confirmation, with the exact location shown in the review',
    (tester) async {
      await pumpScreen(
        tester,
        await loadSheet(tester),
        Builder(
          builder: (ctx) => GestureDetector(
            onTap: () {
              Navigator.of(ctx).push(
                PageRouteBuilder<void>(
                  pageBuilder: (_, _, _) => TransferPanel(
                    host: host,
                    permit: host.grant(true),
                    pin: true,
                    friend: friends.maya,
                  ),
                ),
              );
            },
            child: const Text('Pin to friend'),
          ),
        ),
        host.app,
        size: const Size(610, 1450),
      );
      await tap(tester, 'Pin to friend');
      await settle(tester);
      await tester.enterText(find.byType(EditableText).first, '89, 15');
      await tap(tester, 'Set');
      await http.runWithClient(
        () => tap(tester, 'Load street map'),
        () => MockClient((_) async => http.Response('Offline', 503)),
      );
      final map = tester.widget<StreetMap>(find.byType(StreetMap));
      expect(map.current(), isTrue);
      await tap(tester, 'Hide map');
      expect(map.current(), isFalse);
      host.pending = Completer<bool>();
      await tap(tester, 'Send pin to @maya');
      expect(host.sent.single.$1, friends.maya.id);
      expect(host.sent.single.$2, const Pin(89, 15).json);
      expect(find.byType(TransferPanel), findsOneWidget);
      host.pending!.complete(true);
      await tester.pump();
      await settle(tester);
      expect(find.byType(TransferPanel), findsNothing);
      expect(find.text('Pin delivered to @maya'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    },
  );

  testWidgets(
    'A local file received via Drop opens the review flow without reading the clipboard',
    (tester) async {
      final card = FileCard(seed: 'ef' * 32, files: [attachment('sample.png')]);
      host.items.add(
        Parcel(host.me, {'files': card.toJson()}, false, () => true),
      );
      await mount(tester);
      await tap(tester, 'Receive Drop');
      await settle(tester);
      expect(host.sent, isEmpty);
      expect(host.items, hasLength(1));
      expect(find.textContaining('sample.png'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'An oversized second attachment blocks the entire Drop before any upload',
    (tester) async {
      final store = withFile();
      final other = File('${store.path}.large')..writeAsBytesSync([4, 5, 6]);
      final paths = [store.path, other.path];
      final old = FilePlatform.runPicker;
      FilePlatform.runPicker = (_, _) async =>
          ProcessResult(1, 0, paths.join('\n'), '');
      addTearDown(() => FilePlatform.runPicker = old);
      messenger.setMockMethodCallHandler(
        const MethodChannel('ghost_desktop/system'),
        (c) async => c.method == 'pickFiles' ? paths : null,
      );
      await mount(tester);
      await tap(tester, 'Files');
      expect(find.text('hello.png'), findsOneWidget);
      expect(find.text('hello.png.large'), findsOneWidget);
      final previous = IOOverrides.current;
      IOOverrides.global = _Oversized(other.path);
      try {
        await tap(tester, 'Send to My devices');
        await finishIO(tester);
      } finally {
        IOOverrides.global = previous;
      }
      expect(find.text('Choose files up to 512 MB each.'), findsOneWidget);
      expect(host.sent, isEmpty);
      expect(store.uploaded, isEmpty);
      expect(find.text('Clear files'), findsOneWidget);
      expect(other.readAsBytesSync(), [4, 5, 6]);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Android Drop rejects an oversized photo selection before copying and only discards owned copies',
    (tester) async {
      final store = withFile();
      final original = File(store.path);
      final copies = <File>[];
      var count = 6;
      messenger.setMockMethodCallHandler(
        const MethodChannel('ghost_messaging/sms'),
        (call) async {
          if (call.method == 'pickImages') {
            return [for (var i = 0; i < count; i++) 'content://photo/$i'];
          }
          if (call.method != 'keepFile') return null;
          final uri = call.arguments['uri'] as String;
          final name = 'copied-${uri.split('/').last}.png';
          final file = original.copySync('${original.parent.path}/$name');
          copies.add(file);
          return {'path': file.path, 'name': name, 'size': file.lengthSync()};
        },
      );
      await pumpScreen(
        tester,
        await loadSheet(tester),
        TransferPanel(
          host: host,
          permit: host.grant(false),
          pin: false,
          photoPlatform: 'android',
        ),
        host.app,
        size: const Size(610, 1450),
      );
      await tap(tester, 'Photos');
      expect(find.text('Choose up to five files.'), findsOneWidget);
      expect(copies, isEmpty);
      count = 2;
      await tap(tester, 'Photos');
      await finishIO(tester);
      expect(find.text('copied-0.png'), findsOneWidget);
      expect(find.text('copied-1.png'), findsOneWidget);
      expect(copies.every((file) => file.existsSync()), isTrue);
      await tap(tester, 'Clear files');
      for (var i = 0; i < 100 && copies.any((file) => file.existsSync()); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(copies.where((file) => file.existsSync()), isEmpty);
      expect(original.readAsBytesSync(), [1, 2, 3]);
      expect(host.sent, isEmpty);
      expect(store.uploaded, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
