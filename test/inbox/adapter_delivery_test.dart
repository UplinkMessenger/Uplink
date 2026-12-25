// How a chat network's adapter is fetched, checked and started (lib/inbox/helper_store.dart), and only once it is
// turned on. The tests on the compiled Teams and Google Chat adapters run only with
// --dart-define=CHECK_ADAPTER_BINARIES=true.
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/office_bridge.dart';
import 'package:ghost_messaging/inbox/office_wire.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => null,
    );
    dir = Directory.systemTemp.createTempSync('adapter-delivery');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('all eleven connections have a separate named runtime', () {
    final names = Inbox.instance.plugins.where((n) => !n.soon).map((n) => n.helperName);
    expect(names, hasLength(11));
    expect(names.toSet(), hasLength(11));
    expect(names, isNot(contains(null)));
  });
  test('disabling in flight cancels verification, cleans partial files and permits a retry', () async {
    final began = Completer<void>(), resume = Completer<void>();
    var attempts = 0;
    const bytes = [1, 2, 3];
    final pin = HelperPin(file: 'test', version: 'test', bytes: 3, sha256: sha256.convert(bytes).toString());
    final store = HelperStore(
      root: dir,
      platform: 'test',
      pins: {'test/slack': pin},
      fetch: (url, path, {most, required got, required stop}) async {
        final file = File('$path.part');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes);
        if (++attempts == 1) {
          began.complete();
          await resume.future;
          expect(stop(), isTrue);
        }
      },
    );
    final result = store.ensure('slack');
    await began.future;
    final removed = store.forget('slack');
    resume.complete();
    expect(await result, isNull);
    await removed;
    expect(dir.listSync(), isEmpty);
    expect(await store.ensure('slack'), isNotNull);
    expect(attempts, 2);
  });

  test('offline clients reject writes and a disconnect clears an old session without a configured ID', () async {
    final before = HelperStore.instance;
    addTearDown(() => HelperStore.instance = before);
    HelperStore.instance = HelperStore(root: dir, platform: 'test', pins: const {});
    for (final n in <OfficeBridge>[TeamsBridge(clientId: ''), GoogleChatBridge(clientId: '')]) {
      addTearDown(n.dispose);
      final inbox = Inbox.of([n]);
      final app = AppState();
      final key = '${n.id}_session';
      app.set(key, 'previous');
      await inbox.start(app);
      expect(n.state, InboxState.unavailable);
      expect(await InboxNetwork.accepted(() => n.send('chat', 'still drafting')), isFalse);
      expect(await InboxNetwork.accepted(() => n.reply('chat', 'message', 'still drafting')), isFalse);
      await inbox.disable(n);
      expect(app.choice(key, ''), isEmpty);
      expect(n.enabled, isFalse);
    }
  });

  test('the adapter contract carries replies, media, revisions and reactions', () {
    final m = InboxMessage(
      id: 'a-1',
      text: 'Hello',
      date: DateTime.now(),
      mine: false,
      senderId: 'user',
      thread: 't',
      edited: true,
      versions: const ['original'],
      reactions: const [InboxReaction(emoji: '👍', count: 2)],
      media: const [InboxMedia(kind: 'photo', fileId: 9, name: 'Picture')],
    );
    expect(OfficeWire.encode(OfficeWire.decode(OfficeWire.encode(m))), OfficeWire.encode(m));
  });

  for (final name in ['teams', 'googlechat']) {
    test('compiled $name adapter starts only when enabled and reopens offline', () async {
      final file = File('build/adapters/$name-sidecar');
      final pin = HelperPin(
        file: '$name-sidecar',
        version: 'test',
        bytes: file.lengthSync(),
        sha256: (await sha256.bind(file.openRead()).first).toString(),
      );
      final before = HelperStore.instance;
      addTearDown(() => HelperStore.instance = before);
      final fetched = <String>[];
      final store = HelperStore.instance = HelperStore(
        root: dir,
        platform: 'test',
        pins: {'test/$name': pin},
        fetch: (url, path, {most, required got, required stop}) async {
          fetched.add(url);
          await File(path).parent.create(recursive: true);
          await file.copy('$path.part');
        },
      );
      final OfficeBridge n = name == 'teams' ? TeamsBridge(clientId: 'local-test') : GoogleChatBridge(clientId: 'local-test');
      addTearDown(n.dispose);
      final inbox = Inbox.of([n]);
      final app = AppState();
      await inbox.start(app);
      expect(fetched, isEmpty);
      expect(n.enabled, isFalse);
      await Future.wait([inbox.enable(n), inbox.enable(n)]);
      expect(n.state, InboxState.signedOut, reason: n.error);
      expect(fetched.single, contains('/$name/'));
      n.disconnect();
      await inbox.start(app);
      expect(fetched, hasLength(1));
      expect(n.state, InboxState.signedOut);
      await inbox.disable(n);
      expect(n.enabled, isFalse);
      expect(n.state, InboxState.unavailable);
      expect(store.kept(name), isNull);
    }, skip: !const bool.fromEnvironment('CHECK_ADAPTER_BINARIES'));
  }
}
