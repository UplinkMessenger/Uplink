// The password vault (lib/vault/vault.dart), from its sealed file and one-time shares to its screens and locks.
// Whenever a save, a key or a permission is in doubt, it must stay locked and reveal nothing.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/market/marketplace_screen.dart';
import 'package:ghost_messaging/vault/device_store.dart';
import 'package:ghost_messaging/vault/exchange.dart';
import 'package:ghost_messaging/vault/host.dart';
import 'package:ghost_messaging/vault/vault.dart';
import 'package:ghost_messaging/vault/vault_screen.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/desktop/platform.dart';
import 'package:ghost_messaging/desktop/system_vault.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/friends/safety_number.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import '../app_lock/app_lock_test.dart' as locks show MemoryStore;
import '../net/net_test.dart' show Book;
import '../support/direct_world.dart' show PlainCarrier;
import '../support/listed_friends.dart';
import '../support/plugin_modules.dart';
import '../support/list_harness.dart';
import '../support/space_call_harness.dart' show SpaceHarness;

class _RemoteStore implements VaultStore {
  VaultKept data = (record: null, file: null);
  @override
  Future<VaultKept> load(String account) async => data;
  @override
  Future<void> commit(int slot, Uint8List sealed, String record) async {
    data = (file: sealed, record: record);
  }

  @override
  Future<String?> read() async => data.record;

  @override
  Future<void> delete(int slot) async {}

  @override
  Future<void> close() async {}
}

class _ClosingStore extends _RemoteStore {
  final released = Completer<void>();
  int closes = 0;

  @override
  Future<void> commit(int slot, Uint8List sealed, String record) async =>
      throw const FileSystemException();

  @override
  Future<void> close() {
    closes++;
    return released.future;
  }
}

class _Buddies extends Buddies {
  _Buddies(this.id, [this.key = 'fake']) : super(ListedFriends(const [], null));
  final String key;
  final String id;
  @override
  ({String id, String key}) get me => (id: id, key: key);
}

class _Messages extends Fake implements Friends {
  final deliveries = <(String, String)>[];
  @override
  bool online = true;
  VoidCallback? onSend;
  @override
  Future<bool> sendText(String address, String words) async {
    onSend?.call();
    if (online) deliveries.add((address, words));
    return online;
  }
}

class _Biometrics extends AppLockPlatform {
  bool accepts = false;
  bool available = true;
  VoidCallback? onPrompt;
  @override
  Future<bool> canBiometric() async => available;
  @override
  Future<bool> askBiometric(String reason) async {
    onPrompt?.call();
    return accepts;
  }
}

void main() {
  final owner = newVaultId(), bob = newVaultId(), eve = newVaultId();
  const password = 'Blue-sample-only-7265';
  final secret = Secret('Example router', SecretKind.wifi, 'MyWifi', password);
  final deniedAccess = throwsA(isA<VaultUnavailable>());
  late Directory root;
  late Map<String, String> secure;
  late int now;
  late bool fail;
  DeviceStore store() => DeviceStore(
    root: root,
    readKey: (key) async => secure[key],
    writeKey: (key, value) async {
      if (fail) throw const FileSystemException();
      secure[key] = value;
    },
  );
  Future<Vault> open(String id) => Vault.unlock(id, store(), now: () => now);

  // Two running devices. Hand over only the packets they actually sent on the link.
  final replies = <String, Json>{};
  Future<DeliveryView> readShare(
    Vault owner,
    String grant,
    String peer, {
    bool verified = true,
  }) async {
    final viewer = await Vault.unlock(peer, _RemoteStore(), now: () => now);
    final outgoing = Completer<Json>();
    final client = VaultExchange(
      viewer,
      (_) => true,
      (_, packet) async => outgoing.complete(packet),
    );
    final host =
        owner.exchange ??
        VaultExchange(owner, (_) => true, (_, packet) async {
          if (packet['op'] == 'reply') replies[packet['request']] = packet;
        });
    try {
      final result = client.request(owner.account, grant);
      result.ignore();
      final request = await outgoing.future;
      if (verified) await host.receive(peer, request);
      await owner.settled;
      final reply = replies.remove(request['request']);
      if (reply == null) client.close();
      if (reply != null) await client.receive(owner.account, reply);
      return await result;
    } finally {
      await viewer.close();
    }
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('vault-test-');
    secure = {};
    fail = false;
    now = nowMs();
  });
  tearDown(() {
    root.deleteSync(recursive: true);
  });

  test(
    'a canonical core declaration is inert, reviewed-only and version-gated',
    () {
      final bytes = coreBytes('vault');
      final parsed = parsePack(bytes, appVersion: '0.14.5', submission: true);
      expect(parsed.errors.map((i) => i.message), isEmpty);
      expect(parsed.canonical, bytes);
      expect(parsed.pack!.developer, 'matt');
      expect(parsed.pack!.core, CoreFeature.vault);
      expect(parsed.pack!.permissions, isEmpty);
      expect(parsed.pack!.sortsTexts, false);
      final plugin = PackPlugin(parsed.pack!, source: PluginSource.dev);
      expect(plugin.tuned, isEmpty);
      expect(canHostVault(plugin), isFalse);
      expect(
        canHostVault(PackPlugin(parsed.pack!, source: PluginSource.reviewed)),
        isFalse,
      );
      expect(packReaches(parsed.pack!).first.label, contains('Vault'));
      expect(parsePack(bytes, appVersion: '0.14.4').ok, isFalse);
      final source = jsonDecode(utf8.decode(bytes)) as Map;
      for (final change in [
        {
          'rules': {'core': 'vault', 'callback': 'http'},
        },
        {'id': 'other'},
        {'permissions': []},
        {'links': []},
        {'settings': []},
        {'format': 'ghost-plugin/1'},
      ]) {
        expect(
          parsePackJson({...source, ...change}, appVersion: '0.14.5').ok,
          isFalse,
        );
      }
    },
  );

  test(
    'generation keys rotate, data remains private, missing keys and tampering fail closed',
    () async {
      var v = await open(owner);
      await v.save(secret);
      final key = secure.values.single;
      await v.save(secret);
      expect(secure.values.single, isNot(key));
      await expectLater(open(owner), deniedAccess);
      await v.close();
      v = await open(owner);
      expect(v.items.single.value, password);
      await v.close();
      for (final f in root.listSync().whereType<File>()) {
        final bytes = f.readAsBytesSync();
        final disk = latin1.decode(bytes);
        for (final word in [password, secret.user, secret.title, secret.id]) {
          expect(disk, isNot(contains(word)));
        }
      }
      final record = secure.remove('vault1-$owner')!;
      await expectLater(open(owner), deniedAccess);
      secure['vault1-$owner'] = record;
      final f = File('${root.path}/vault1-$owner.${record[0]}');
      final data = f.readAsBytesSync();
      data.last ^= 1;
      f.writeAsBytesSync(data);
      await expectLater(open(owner), deniedAccess);
    },
  );

  test(
    'one-time access is serialized and spent before returning, even across relaunch',
    () async {
      var v = await open(owner);
      await v.save(secret);
      final g = await v.share(secret.id, bob, Lifetime.day, once: true);
      Future<DeliveryView> read() => readShare(v, g.id, bob);
      await expectLater(readShare(v, g.id, eve), deniedAccess);
      await expectLater(readShare(v, g.id, bob, verified: false), deniedAccess);
      final both = await Future.wait(
        List.generate(2, (_) async {
          try {
            return (await read()).items.single.value;
          } on VaultUnavailable {
            return null;
          }
        }),
      );
      expect(both, [password, null]);
      await v.close();
      v = await open(owner);
      await expectLater(read(), deniedAccess);
      await v.close();
    },
  );

  test('commit failure releases nothing and locks the session', () async {
    final v = await open(owner);
    await v.save(secret);
    final g = await v.share(secret.id, bob, Lifetime.short, once: true);
    fail = true;
    await expectLater(readShare(v, g.id, bob), deniedAccess);
    expect(v.closed, isTrue);
    expect(v.items, isEmpty);
    await v.close();
    final reopened = await open(owner);
    expect(reopened.items.single.title, secret.title);
    await reopened.close();
  });

  test(
    'collection membership follows edits and independent shares expire or revoke',
    () async {
      var v = await open(owner);
      final folder = await v.createFolder('House');
      await v.save(secret);
      final a = Secret('Guest', SecretKind.pin, '', '111111', folder: folder);
      await v.save(a);
      final g = await v.share(folder, bob, Lifetime.short, collection: true);
      final e = await v.share(folder, eve, Lifetime.forever, collection: true);
      Future<DeliveryView> read(Grant g) => readShare(v, g.id, g.peer);
      expect((await read(g)).items.single.value, '111111');
      await v.save(
        Secret('Guest', SecretKind.pin, '', '222222', id: a.id, folder: folder),
      );
      expect((await read(g)).items.single.value, '222222');
      await v.close();
      now += 600000;
      v = await open(owner);
      await expectLater(read(g), deniedAccess);
      expect((await read(e)).items.single.value, '222222');
      await v.revoke(e.id);
      await expectLater(read(e), deniedAccess);
      final direct = await v.share(a.id, bob, Lifetime.forever);
      await v.delete(a.id);
      await expectLater(read(direct), deniedAccess);
      await v.close();
    },
  );

  test(
    'only the intended pending request opens a reply, on verified channels',
    () async {
      final v = await open(owner), other = await open(bob);
      await v.save(secret);
      final grant = await v.share(secret.id, bob, Lifetime.day);
      final card = VaultCard(grant.id, false, grant.expires);
      expect(VaultCard.parse(card.text)!.id, grant.id);
      expect(VaultCard.parse('${card.text} extra'), isNull);
      final traffic = <Json>[];
      var verified = true;
      final aliceWire = VaultExchange(v, (id) => id == bob && verified, (
        peer,
        packet,
      ) async {
        traffic.add(packet);
      });
      final sent = Completer<void>();
      final bobWire = VaultExchange(other, (id) => id == owner, (
        peer,
        packet,
      ) async {
        traffic.add(packet);
        sent.complete();
      });
      final result = bobWire.request(owner, grant.id);
      await sent.future;
      final request = traffic.single;
      await aliceWire.receive(eve, request);
      verified = false;
      await aliceWire.receive(bob, request);
      verified = true;
      await aliceWire.receive(bob, {
        ...request,
        'key': base64Encode(List.filled(33, 0)),
      });
      expect(traffic, hasLength(1));
      await aliceWire.receive(bob, request);
      final reply = traffic.last;
      for (final word in [password, secret.title, secret.user, secret.id]) {
        expect(card.text + jsonEncode(traffic), isNot(contains(word)));
      }
      final box = base64Decode(reply['box']);
      box.last ^= 1;
      await bobWire.receive(owner, {...reply, 'box': base64Encode(box)});
      await bobWire.receive(eve, reply);
      await bobWire.receive(owner, reply);
      expect((await result).items.single.value, password);
      bobWire.close();
      await other.close();
      final fresh = await open(bob);
      final sentAgain = Completer<void>();
      final again = VaultExchange(
        fresh,
        (id) => id == owner,
        (_, packet) async {
          traffic.add(packet);
          sentAgain.complete();
        },
      );
      final replay = again.request(owner, grant.id);
      await sentAgain.future;
      await again.receive(owner, reply);
      await again.receive(owner, {
        ...reply,
        'request': traffic.last['request'],
      });
      final asked = traffic.last;
      await v.revoke(grant.id);
      await aliceWire.receive(bob, asked);
      expect(traffic.where((it) => it['op'] != 'changed'), hasLength(3));
      final done = expectLater(replay, deniedAccess);
      again.close();
      await done;
      aliceWire.close();
      await v.close();
      await fresh.close();
    },
  );

  test('password and PIN generation', () {
    expect(generatePassword(), hasLength(24));
    expect(generatePassword(), isNot(generatePassword()));
    expect(
      generatePassword(length: 6, numeric: true),
      matches(RegExp(r'^[0-9]{6}$')),
    );
  });

  Future<({AppState app, _Biometrics device, String account, PackPlugin p})>
  installVault({NetKeys? local}) async {
    final previous = PluginRegistry.instance,
        installed = InstalledPlugins.instance,
        lock = AppLock.instance;
    final friends = Buddies.instance, id = Net.instance.id;
    final device = _Biometrics();
    final account = local?.id ?? newVaultId();
    final bytes = coreBytes('vault');
    final package = parsePack(bytes, appVersion: '0.14.5', submission: true);
    final p = PackPlugin(
      package.pack!,
      source: PluginSource.reviewed,
      approval: PackApproval(
        plugin: 'vault',
        version: '1.0.0',
        sha256: package.sha256!,
        key: 'test',
        sig: 'test',
        at: 0,
      ),
    );
    PluginRegistry.instance = PluginRegistry([p]);
    InstalledPlugins.instance = InstalledPlugins(
      root: Directory('${root.path}/plugins'),
    );
    AppLock.instance = AppLock(
      platform: device,
      store: locks.MemoryStore(),
      memoryKiB: 16,
      passes: 1,
      timers: false,
    );
    Net.instance.id = account;
    Buddies.instance = _Buddies(account, local == null ? 'fake' : base64Encode(local.public));
    MacPlatform.useSystemVaultForTest = true;
    SystemVault.readForTest = (k) async => secure[k];
    SystemVault.writeForTest = (k, v) async {
      secure[k] = v;
      return true;
    };
    addTearDown(() {
      SystemVault.resetForTest();
      MacPlatform.useSystemVaultForTest = null;
      Net.instance.id = id;
      Buddies.instance = friends;
      PluginRegistry.instance = previous;
      InstalledPlugins.instance = installed;
      AppLock.instance = lock;
    });
    ListPhone(const []).install();
    final app = AppState()..set(PluginRegistry.switchKey(p), 'on');
    return (app: app, device: device, account: account, p: p);
  }

  Future<void> waitForEntry(WidgetTester tester, String text) async {
    for (int i = 0; i < 160; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (find.text(text).evaluate().isNotEmpty) {
        // A row opens as it comes: pressed once it has.
        await tester.pump(const Duration(milliseconds: 300));
        return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    expect(
      find.text(text),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .join(' | '),
    );
  }

  testWidgets('biometric rejection, local edit and background redaction', (
    tester,
  ) async {
    final (:app, :device, :account, :p) = await installVault();
    final sheet = await loadSheet(tester);
    Future<void> until(String text) => waitForEntry(tester, text);
    await pumpScreen(
      tester,
      sheet,
      VaultScreen(grant: () => true),
      app,
      size: const Size(390, 960),
      theme: 'dark',
    );
    await tester.tap(find.text('Unlock Vault'));
    await tester.pump();
    expect(find.text('Vault locked'), findsOneWidget);
    expect(secure, isEmpty);
    expect(vaultAccount(), account);
    expect(vaultPlugin(app), same(p));
    device.accepts = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    device.onPrompt = () => tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.inactive,
    );
    await tester.tap(find.text('Unlock Vault'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Checking…'), findsOneWidget);
    expect(find.text('Add an item'), findsNothing);
    device.onPrompt = null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await until('Add an item');
    await tester.tap(find.text('Manage access'));
    await until('No outstanding shares');
    await tester.tap(find.bySemanticsLabel('Back').first);
    await until('New collection');
    await tester.tap(find.text('New collection'));
    await until('Create collection');
    await tester.enterText(find.byType(EditableText), 'Work');
    await tester.tap(find.text('Create collection'));
    await until('0 items · Share collection');
    expect(find.text('Work'), findsOneWidget);
    await tester.tap(find.text('Add an item'));
    await until('Save item');
    final fields = find.byType(EditableText);
    expect(tester.widget<EditableText>(fields.last).obscureText, isTrue);
    expect(
      tester.widget<EditableText>(fields.last).enableIMEPersonalizedLearning,
      isFalse,
    );
    await tester.ensureVisible(find.text('Save item'));
    await tester.tap(find.text('Save item'));
    await until('Enter a title and a secret.');
    await tester.ensureVisible(find.text('Work'));
    await tester.tap(find.text('Work'));
    await tester.pump();
    await tester.enterText(fields.first, 'My vault sample');
    await tester.enterText(fields.last, password);
    await tester.pump();
    await tester.ensureVisible(find.text('Save item'));
    await tester.tap(find.text('Save item'));
    await until('Reveal secret');
    expect(find.text(password), findsNothing);
    await tester.tap(find.text('Edit item'));
    await until('Save item');
    expect(
      tester.widget<EditableText>(fields.first).controller.text,
      'My vault sample',
    );
    expect(tester.widget<EditableText>(fields.last).obscureText, isTrue);
    await tester.enterText(fields.at(1), 'test-user');
    await tester.ensureVisible(find.text('Save item'));
    await tester.tap(find.text('Save item'));
    await until('Reveal secret');
    expect(find.text('test-user'), findsOneWidget);
    await tester.tap(find.text('Reveal secret'));
    await tester.pump();
    expect(find.text(password), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text(password), findsNothing);
    expect(find.text('Vault locked'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());

    // Exercise a real route and grant. The confirmation never renders the value.
    final sent = <String>[];
    await pumpScreen(
      tester,
      sheet,
      Builder(
        builder: (context) => GestureDetector(
          onTap: () => openVault(
            context,
            chat: (
              destination: 'Test SMS',
              unencrypted: true,
              send: (value) async {
                sent.add(value);
              },
            ),
          ),
          child: const Text('Open sharing'),
        ),
      ),
      app,
      size: const Size(390, 960),
      theme: 'dark',
    );
    await tester.tap(find.text('Open sharing'));
    await settle(tester);
    await tester.tap(find.text('Unlock Vault'));
    await until('My vault sample');
    await tester.tap(find.text('My vault sample'));
    await tester.pump();
    expect(find.textContaining('unencrypted chat'), findsOneWidget);
    expect(find.textContaining('Test SMS'), findsOneWidget);
    expect(find.text(password), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(sent, isEmpty);
    await tester.tap(find.text('My vault sample'));
    await tester.pump();
    await tester.tap(find.text('Send anyway'));
    await settle(tester);
    expect(sent, [password]);
    expect(find.text('Open sharing'), findsOneWidget);

    // A configured PIN remains usable even when the biometric prompt fails.
    await AppLock.instance.setPin('4829');
    device.accepts = false;
    await tester.tap(find.text('Open sharing'));
    await settle(tester);
    await tester.tap(find.text('Unlock Vault'));
    await tester.pump();
    await tester.tap(find.text('Use Uplink PIN'));
    await settle(tester);
    for (final digit in '4829'.split('')) {
      await tester.tap(find.byKey(ValueKey('pin-key-$digit')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('pin-submit')));
    await settle(tester);
    await until('My vault sample');
    await tester.tap(find.text('My vault sample'));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text('Send anyway'), findsNothing);
    expect(sent, [password]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> waitForCleanup(WidgetTester tester, Future<void> pending) async {
    var closed = false;
    pending.then((_) => closed = true);
    for (var i = 0; i < 160 && !closed; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(closed, isTrue);
  }

  Future<void> closeScreen(WidgetTester tester, String account) async {
    await tester.pumpWidget(const SizedBox());
    await waitForCleanup(tester, VaultHost.waitForClose(account));
  }

  test('vault peer refresh checks a repeated peer once per turn', () async {
    final v = await Vault.unlock(owner, _RemoteStore());
    try {
      final checks = <String>[];
      final client = VaultExchange(v, (id) {
        checks.add(id);
        return id == bob;
      }, (_, _) async {});
      await client.friends([bob, bob]);
      expect(checks, [bob]);
      checks.clear();
      await client.friends([bob, bob]);
      expect(checks, [bob]);
    } finally {
      await v.close();
    }
  });

  test('vault peer refresh failures leave the next request available', () async {
    final v = await Vault.unlock(owner, _RemoteStore());
    try {
      var checked = 0;
      var sent = 0;
      final client = VaultExchange(v, (id) {
        if (++checked == 2) throw StateError('unavailable');
        return id == bob;
      }, (_, _) async {
        sent++;
      });
      await expectLater(client.request(bob, 'invalid'), throwsStateError);
      final before = checked;
      await expectLater(client.request(bob, 'invalid'), deniedAccess);
      expect(checked, greaterThan(before));
      await client.receive(bob, {'op': Object()});
      expect(sent, 0);
    } finally {
      await v.close();
    }
  });

  test('a successful first save survives a temporarily unavailable confirmation read', () async {
    var unavailable = false;
    final initial = DeviceStore(
      root: root,
      readKey: (k) async => unavailable ? null : secure[k],
      writeKey: (k, v) async {
        secure[k] = v;
        unavailable = true;
      },
    );
    final v = await Vault.unlock(owner, initial);
    await expectLater(v.createFolder('Example'), deniedAccess);
    await v.close();
    final reopened = await open(owner);
    expect(reopened.folders.values.single, 'Example');
    await reopened.close();
  });

  test('an interrupted first save keeps the data when the device actually committed it', () async {
    final initial = DeviceStore(
      root: root,
      readKey: (k) async => secure[k],
      writeKey: (k, v) async {
        secure[k] = v;
        throw const FileSystemException();
      },
    );
    final v = await Vault.unlock(owner, initial);
    await expectLater(v.createFolder('Example'), deniedAccess);
    await v.close();
    final reopened = await open(owner);
    expect(reopened.folders.values.single, 'Example');
    await reopened.close();
  });

  test('host shutdown waits for the existing file close after a failed save', () async {
    final store = _ClosingStore();
    final account = newVaultId();
    final vault = await Vault.unlock(account, store);
    final host = VaultHost(AppState(), vault, () => true, (_) {}, () {});
    await expectLater(vault.createFolder('Example'), deniedAccess);
    expect(vault.closed, isTrue);
    host.close();
    host.close();
    var closed = false;
    final pending = VaultHost.waitForClose(account).then((_) => closed = true);
    await Future<void>.delayed(Duration.zero);
    expect(closed, isFalse);
    expect(store.closes, 1);
    store.released.complete();
    await pending;
    expect(closed, isTrue);
  });

  testWidgets('Vault stays closed until a newly configured PIN is used to authenticate', (t) async {
    final fixture = await installVault();
    fixture.device.available = false;
    await pumpScreen(t, await loadSheet(t), VaultScreen(grant: () => true), fixture.app, size: const Size(560, 1060));
    await t.tap(find.text('Unlock Vault'));
    await waitForEntry(t, 'Set up App lock PIN');
    await t.tap(find.text('Set up App lock PIN'));
    await settle(t);
    Future<void> submit() async {
      for (final label in ['1', '2', '3', '4']) {
        await t.tap(find.byKey(ValueKey('pin-key-$label')));
        await t.pump();
      }
      await t.tap(find.byKey(const ValueKey('pin-submit')));
      await settle(t);
    }

    await submit();
    expect(find.text('Type it again'), findsOneWidget);
    await submit();
    await waitForEntry(t, 'Vault locked');
    expect(AppLock.instance.isSet, isTrue);
    expect(find.text('Set up App lock PIN'), findsNothing);
    expect(find.text('Add an item'), findsNothing);
    expect(secure, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Vault stays locked when the biometric dialog does not return focus', (t) async {
    final fixture = await installVault();
    fixture.device.accepts = true;
    fixture.device.onPrompt = () => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    await pumpScreen(t, await loadSheet(t), VaultScreen(grant: () => true), fixture.app);
    await t.tap(find.text('Unlock Vault'));
    await t.pump();
    await t.pump(const Duration(seconds: 6));
    expect(find.text('Return to Uplink and try again.'), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t);
    expect(find.text('Vault locked'), findsOneWidget);
    expect(secure, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Vault relocks when the sharing destination is replaced during an edit', (t) async {
    final fixture = await installVault();
    fixture.device.accepts = true;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final destination = ValueNotifier('First thread');
    addTearDown(destination.dispose);
    final sent = <String>[];
    await pumpScreen(
      t,
      await loadSheet(t),
      ValueListenableBuilder(
        valueListenable: destination,
        builder: (_, name, _) => VaultScreen(
          grant: () => true,
          chat: (destination: name, unencrypted: false, send: (value) async => sent.add(value)),
        ),
      ),
      fixture.app,
      size: const Size(520, 1050),
    );
    await t.tap(find.text('Unlock Vault'));
    await waitForEntry(t, 'Save your first secret');
    await t.tap(find.text('Save your first secret'));
    await waitForEntry(t, 'Save item');
    await t.enterText(find.byType(EditableText).first, 'Example entry');
    destination.value = 'Second thread';
    await settle(t);
    expect(find.text('Vault locked'), findsOneWidget);
    expect(find.text('Example entry'), findsNothing);
    expect(sent, isEmpty);
    await closeScreen(t, fixture.account);
  });

  testWidgets('a withdrawn Vault grant closes the open page at the next activity check', (t) async {
    final fixture = await installVault();
    fixture.device.accepts = true;
    var allowed = true;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpScreen(t, await loadSheet(t), VaultScreen(grant: () => allowed), fixture.app, size: const Size(480, 820));
    await t.tap(find.text('Unlock Vault'));
    await waitForEntry(t, 'Add an item');
    await t.sendEventToBinding(
      PointerScrollEvent(position: t.getCenter(find.text('Add an item')), scrollDelta: const Offset(0, 4)),
    );
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    allowed = false;
    await t.pump(const Duration(seconds: 2));
    expect(find.text('Vault locked'), findsOneWidget);
    expect(find.text('Add an item'), findsNothing);
    await t.tap(find.bySemanticsLabel('Back').first);
    await settle(t);
    await closeScreen(t, fixture.account);
  });

  testWidgets('Plugin settings opens a locked Vault and reports unavailable storage without opening an editor', (
    t,
  ) async {
    final fixture = await installVault();
    fixture.device.accepts = true;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpScreen(t, await loadSheet(t), const MarketplaceScreen(), fixture.app, size: const Size(520, 1050));
    await t.tap(find.byKey(const ValueKey('market-tools')));
    await settle(t);
    await t.tap(find.text('Uplink Vault').first);
    await settle(t);
    expect(find.text('Vault locked'), findsOneWidget);
    SystemVault.readForTest = (_) async => throw StateError('Storage offline');
    await t.tap(find.text('Unlock Vault'));
    await waitForEntry(t, 'Could not unlock the vault. Check device key storage and try again.');
    expect(find.text('Add an item'), findsNothing);
    SystemVault.readForTest = (_) async => null;
    await t.tap(find.text('Unlock Vault'));
    await waitForEntry(t, 'Add an item');
    await closeScreen(t, fixture.account);
  });

  testWidgets('A storage permission change during Vault startup releases the local store for a later unlock', (
    t,
  ) async {
    final fixture = await installVault();
    fixture.device.accepts = true;
    var allowed = true;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpScreen(t, await loadSheet(t), VaultScreen(grant: () => allowed), fixture.app);
    SystemVault.readForTest = (_) async {
      allowed = false;
      return null;
    };
    await t.tap(find.text('Unlock Vault'));
    await t.pump();
    await waitForEntry(t, 'Unlock Vault');
    expect(allowed, isFalse);
    expect(find.text('Vault locked'), findsOneWidget);
    allowed = true;
    SystemVault.readForTest = (_) async => null;
    await t.tap(find.text('Unlock Vault'));
    await waitForEntry(t, 'Add an item');
    await t.tap(find.text('Add an item'));
    await waitForEntry(t, 'Save item');
    await t.tap(find.byType(EditableText).first);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(find.text('Save item'), findsOneWidget);
    await closeScreen(t, fixture.account);
  });

  testWidgets('An unverified contact cannot open the shared Vault from a profile', (t) async {
    final fixture = await installVault();
    const friend = Buddy(username: 'maya', id: 'unknown', key: 'unverified');
    await pumpScreen(t, await loadSheet(t), const Text('Profile'), fixture.app);
    await openVault(t.element(find.text('Profile')), friend: friend);
    await settle(t);
    expect(find.byType(VaultScreen), findsNothing);
    expect(find.text('Profile'), findsOneWidget);
    await closeScreen(t, fixture.account);
  });

  testWidgets('A changed friend label updates in place and changing contacts relocks the Vault', (t) async {
    final fixture = await installVault();
    fixture.device.accepts = true;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final friend = ValueNotifier(Buddy(username: 'maya', id: newVaultId(), key: 'first'));
    addTearDown(friend.dispose);
    await pumpScreen(
      t,
      await loadSheet(t),
      ValueListenableBuilder(
        valueListenable: friend,
        builder: (_, value, _) => VaultScreen(friend: value, grant: () => true),
      ),
      fixture.app,
      size: const Size(480, 900),
    );
    await t.tap(find.text('Unlock Vault'));
    await waitForEntry(t, 'Share with @maya');
    friend.value = friend.value.copyWith(username: 'may');
    await settle(t);
    expect(find.text('Share with @may'), findsOneWidget);
    friend.value = Buddy(username: 'ben', id: newVaultId(), key: 'second');
    await settle(t);
    expect(find.text('Vault locked'), findsOneWidget);
    expect(find.text('Share with @ben'), findsNothing);
    await closeScreen(t, fixture.account);
  });

  testWidgets('a disabled Vault extension sends the user to the Marketplace before opening a page', (t) async {
    final fixture = await installVault();
    fixture.app.set(PluginRegistry.switchKey(fixture.p), 'off');
    await pumpScreen(t, await loadSheet(t), const Text('Open'), fixture.app);
    await openVault(t.element(find.text('Open')));
    await settle(t);
    expect(find.textContaining('Add Vault from the Marketplace'), findsOneWidget);
    expect(find.byType(VaultScreen), findsNothing);
    expect(secure, isEmpty);
  });

  Future<void> tapEntry(WidgetTester tester, String label) async {
    await waitForEntry(tester, label);
    final entry = find.text(label).last;
    await tester.ensureVisible(entry);
    await tester.pump();
    await tester.tap(entry);
    await settle(tester);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('Back').first);
    await settle(tester);
  }

  testWidgets(
    'generated secrets stay masked, clear only their own clipboard and can be deleted',
    (tester) async {
      final (:app, :device, :account, p: _) = await installVault();
      device.accepts = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      String? clipboard;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = call.arguments['text'];
        }
        if (call.method == 'Clipboard.getData') return {'text': clipboard};
        return null;
      });
      await pumpScreen(
        tester,
        await loadSheet(tester),
        VaultScreen(grant: () => true),
        app,
        size: const Size(390, 960),
        theme: 'dark',
      );
      Future<void> tap(String label) => tapEntry(tester, label);
      await tap('Unlock Vault');
      await tap('Save your first secret');
      final fields = find.byType(EditableText);
      String generated() =>
          tester.widget<EditableText>(fields.last).controller.text;
      await tap('Generate 24-character password');
      expect(generated(), hasLength(24));
      await tap('Type');
      await tap('Wi-Fi');
      expect(find.text('Network name'), findsOneWidget);
      await tap('Type');
      await tap('Secure note');
      expect(find.text('Secure note'), findsOneWidget);
      expect(generated(), hasLength(24));
      expect(find.textContaining('Generate '), findsNothing);
      await tap('Type');
      await tap('PIN');
      await tap('Generate 6-digit PIN');
      final pin = generated();
      expect(pin, matches(RegExp(r'^[0-9]{6}$')));
      expect(tester.widget<EditableText>(fields.last).obscureText, isTrue);
      await tester.enterText(fields.first, 'Door code');
      await tap('Save item');
      await tap('Reveal secret');
      expect(find.text(pin), findsOneWidget);
      await tap('Hide secret');
      expect(find.text(pin), findsNothing);
      await tap('Copy secret');
      expect(clipboard, pin);
      await tester.pump(const Duration(seconds: 31));
      expect(clipboard, '');
      await tap('Copy secret');
      expect(clipboard, pin);
      clipboard = 'later copy';
      await tester.pump(const Duration(seconds: 31));
      expect(clipboard, 'later copy');
      await tap('Share secret');
      expect(find.text('Add a friend first'), findsOneWidget);
      await back(tester);
      await tap('Door code');
      await tap('Delete item');
      expect(find.text('Delete this item and end its shares?'), findsOneWidget);
      await tap('Delete item');
      await waitForEntry(tester, 'Save your first secret');
      expect(find.text('Door code'), findsNothing);
      await tester.tap(find.bySemanticsLabel('Lock now').first);
      await settle(tester);
      expect(find.text('Vault locked'), findsOneWidget);
      await closeScreen(tester, account);
    },
  );

  Future<({AppState app, Buddy friend, Peer viewer, PlainCarrier inbound})>
  connect(WidgetTester tester) async {
    final local = NetKeys.generate(), remote = NetKeys.generate();
    final (:app, :device, :account, p: _) = await installVault(local: local);
    final (outbound, inbound) = PlainCarrier.pair('hub');
    final shared = NetCrypto.netKey(
      NetCrypto.conversationKey(local, remote.public)!,
    );
    device.accepts = true;
    final friend = Buddy(
      username: 'maya',
      id: remote.id,
      key: base64Encode(remote.public),
    );
    Buddies.instance.all = [friend];
    SafetyNumber.setVerified(app, id: friend.id, key: friend.key, on: true);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        switch (call.method) {
          case 'netIdentity':
            return {'id': account, 'key': base64Encode(local.public)};
          case 'netPeers':
            return [
              {'id': friend.id, 'key': shared, 'address': '@maya'},
            ];
          case 'netSmsDrain':
            return const <Object>[];
        }
        return null;
      },
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    // The network and the Vault use the same core. Give its refresh and expiry
    // alarms the widget clock before the network starts on the host clock.
    final previousClock = AppCore.clock;
    final start = previousClock(), clock = tester.binding.clock;
    final origin = clock.now();
    AppCore.clock = () => start.add(clock.now().difference(origin));
    addTearDown(() => AppCore.clock = previousClock);
    await AppCore.beforeStart(app).running.settled;
    addTearDown(() async {
      // A failed expectation must not leave the next contact on this route.
      if (Net.instance.board != null && identical(Net.instance.app, app)) {
        await Net.instance.shutdown();
      }
    });
    await tester.runAsync(() => Net.instance.start(app, carriers: [outbound]));

    expect(Net.instance.byId(friend.id)?.key, shared);
    expect(verifiedBuddy(app, friend.id), isTrue);

    return (
      app: app,
      friend: friend,
      viewer: Peer(id: account, key: shared),
      inbound: inbound,
    );
  }

  testWidgets('an incoming card from a no longer verified contact relocks without reading it', (t) async {
    final (:app, :friend, :viewer, inbound: _) = await connect(t);
    try {
      SafetyNumber.setVerified(app, id: friend.id, key: friend.key, on: false);
      final card = VaultCard('ab' * 16, false, nowMs() + 600000);
      await pumpScreen(
        t,
        await loadSheet(t),
        VaultScreen(grant: () => true, friend: friend, card: card),
        app,
        size: const Size(390, 980),
      );
      await tapEntry(t, 'Unlock Vault');
      await waitForEntry(t, 'Unavailable. Both friends must verify safety numbers and keep Vault open. The share may have expired or been used.');
      expect(find.text('Vault locked'), findsOneWidget);
      expect(find.text('Reveal secret'), findsNothing);
    } finally {
      await closeScreen(t, viewer.id);
      await waitForCleanup(t, Net.instance.shutdown());
    }
  });

  testWidgets('a former recipient cannot be sent a card and losing permission during a failed send relocks Vault', (t) async {
    final (:app, :friend, :viewer, inbound: _) = await connect(t);
    try {
      final old = Friends.instance;
      final messages = _Messages();
      Friends.instance = messages;
      addTearDown(() => Friends.instance = old);
      await t.runAsync(() async {
        final vault = await Vault.unlock(viewer.id, DeviceStore());
        await vault.save(Secret('Router', SecretKind.wifi, 'Home', password));
        await vault.close();
      });
      var granted = true;
      await pumpScreen(t, await loadSheet(t), VaultScreen(grant: () => granted), app, size: const Size(390, 1050));
      await tapEntry(t, 'Unlock Vault');
      await tapEntry(t, 'Router');
      await tapEntry(t, 'Share secret');
      await tapEntry(t, '@maya');
      final send = find.text('Share with @maya');
      await t.ensureVisible(send);
      await t.pump();
      Buddies.instance.all = [];
      await t.tap(send);
      await waitForEntry(t, 'Could not complete that action. Check the details and connection.');
      expect(messages.deliveries, isEmpty);
      Buddies.instance.all = [friend];
      messages
        ..online = false
        ..onSend = () => granted = false;
      await back(t);
      await tapEntry(t, 'Router');
      await tapEntry(t, 'Share secret');
      await tapEntry(t, '@maya');
      await t.ensureVisible(send);
      await t.pump();
      await t.tap(send);
      // Let the failed send and its revocation finish before the independent
      // periodic permission check can lock the screen.
      final warning = find.text('Secure storage unavailable. No secret was released.');
      for (var i = 0; i < 160 && warning.evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump();
      }
      expect(granted, isFalse);
      expect(warning, findsOneWidget);
      expect(find.text('Vault locked'), findsOneWidget);
      expect(find.text('Router'), findsNothing);
      expect(messages.deliveries, isEmpty);
    } finally {
      await closeScreen(t, viewer.id);
      await waitForCleanup(t, Net.instance.shutdown());
    }
  });

  testWidgets('a failed device write closes the editor and releases the store for a later unlock', (t) async {
    final f = await installVault();
    f.device.accepts = true;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpScreen(t, await loadSheet(t), VaultScreen(grant: () => true), f.app, size: const Size(500, 1000));
    await tapEntry(t, 'Unlock Vault');
    await tapEntry(t, 'Save your first secret');
    final fields = find.byType(EditableText);
    await t.enterText(fields.first, 'Example draft');
    await t.enterText(fields.last, 'temporary sample');
    SystemVault.writeForTest = (_, _) async => false;
    await tapEntry(t, 'Save item');
    await waitForEntry(t, 'Vault locked');
    expect(find.textContaining('Secure storage unavailable.'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    await waitForCleanup(t, VaultHost.waitForClose(f.account));
    SystemVault.writeForTest = (k, v) async {
      secure[k] = v;
      return true;
    };
    await tapEntry(t, 'Unlock Vault');
    await waitForEntry(t, 'Save your first secret');
    expect(find.text('Example draft'), findsNothing);
    await closeScreen(t, f.account);
  });

  testWidgets(
    'a shared collection refresh must not reveal another secret automatically',
    (tester) async {
      final (:app, :friend, :viewer, :inbound) = await connect(tester);
      final board = Switchboard(
        me: friend.id,
        peers: Book()..all[viewer.id] = viewer,
        carriers: [inbound],
      );
      await board.start();
      final owner = await Vault.unlock(friend.id, _RemoteStore());
      var dropNotices = true;
      final exchange = VaultExchange(owner, (id) => id == viewer.id, (
        id,
        data,
      ) async {
        if (data['op'] == 'changed' && dropNotices) return;
        await board.send(
          viewer,
          Envelope(kind: 'vault.v1', body: data, ack: false),
        );
      });
      final subscription = board.received.listen((message) {
        if (message.sealed && message.envelope.kind == 'vault.v1') {
          exchange.receive(message.peer.id, message.envelope.body);
        }
      });
      final Secret first, second;
      final Grant grant;
      final folder = await owner.createFolder('Family');
      first = Secret(
        'Router',
        SecretKind.wifi,
        'Home',
        password,
        folder: folder,
      );
      second = Secret(
        'Side door',
        SecretKind.pin,
        '',
        '234567',
        folder: folder,
      );
      await owner.save(first);
      await owner.save(second);
      grant = await owner.share(
        folder,
        viewer.id,
        Lifetime.day,
        collection: true,
      );
      final card = VaultCard(grant.id, grant.once, grant.expires);
      await pumpScreen(
        tester,
        await loadSheet(tester),
        Builder(
          builder: (context) =>
              vaultMessage(context, card.text, friend, false)!,
        ),
        app,
        size: const Size(390, 960),
        theme: 'dark',
      );
      expect(find.textContaining('From @maya'), findsOneWidget);
      Future<void> tap(String label) => tapEntry(tester, label);
      await tap('Unlock in Vault');
      await tap('Unlock Vault');
      await tap('Side door');
      expect(find.text(second.value), findsNothing);
      await back(tester);
      await tap('Router');
      await tap('Reveal secret');
      expect(find.text(first.value), findsOneWidget);
      // The change notice is lost. The next refresh returns only the other item.
      await owner.delete(first.id);
      await tester.pump(const Duration(seconds: 11));
      await waitForEntry(tester, 'Side door');
      expect(find.text(second.value), findsNothing);
      await tap('Reveal secret');
      expect(find.text(second.value), findsOneWidget);
      // A periodic refresh must conceal an edit even if the item ID did not change.
      await owner.save(
        Secret('Side door', SecretKind.pin, '', '456789', id: second.id, folder: folder),
      );
      await tester.pump(const Duration(seconds: 11));
      await waitForEntry(tester, 'Reveal secret');
      expect(find.text(second.value), findsNothing);
      expect(find.text('456789'), findsNothing);
      await tap('Reveal secret');
      expect(find.text('456789'), findsOneWidget);
      // An edit notification must clear an open preview immediately.
      dropNotices = false;
      await owner.save(
        Secret(
          'Side door',
          SecretKind.pin,
          '',
          '555555',
          id: second.id,
          folder: folder,
        ),
      );
      await waitForEntry(tester, 'Reveal secret');
      expect(find.text('456789'), findsNothing);
      expect(find.text(second.value), findsNothing);
      expect(find.text('555555'), findsNothing);
      // Two notices before the next response invalidate the open preview.
      subscription.pause();
      await exchange.deliver(viewer.id, {'op': 'changed', 'grant': grant.id});
      await tester.pump();
      await exchange.deliver(viewer.id, {'op': 'changed', 'grant': grant.id});
      await waitForEntry(tester, 'Access changed. Unlock to check again.');
      expect(find.text('Reveal secret'), findsNothing);
      subscription.resume();
      await waitForCleanup(tester, VaultHost.waitForClose(viewer.id));
      await tap('Unlock Vault');
      await waitForEntry(tester, 'Reveal secret');
      dropNotices = true;
      await owner.revoke(grant.id);
      // Simulate a lost revocation notification and subsequent request timeout.
      await tester.pump(const Duration(seconds: 11));
      await tester.pump(const Duration(seconds: 16));
      await waitForEntry(tester, 'Vault locked');
      expect(find.textContaining('Unavailable.'), findsOneWidget);
      await waitForCleanup(tester, subscription.cancel());
      exchange.close();
      await waitForCleanup(tester, board.dispose());
      await waitForCleanup(tester, owner.close());
      await closeScreen(tester, viewer.id);
      await waitForCleanup(tester, Net.instance.shutdown());
    },
  );

  for (final consume in [true, false]) {
    testWidgets('a verified contact receives only the requested grant (consume one-use card: $consume)', (
      tester,
    ) async {
      final (:app, :friend, :viewer, :inbound) = await connect(tester);
      final account = viewer.id;
      final previous = Friends.instance;
      final messages = _Messages();
      Friends.instance = messages;
      addTearDown(() => Friends.instance = previous);
      await tester.runAsync(() async {
        final v = await Vault.unlock(account, DeviceStore());
        final folder = await v.createFolder('Home');
        await v.createFolder('Empty');
        await v.save(Secret('Router', SecretKind.wifi, 'MyWifi', password, folder: folder));
        await v.close();
      });
      await pumpScreen(
        tester,
        await loadSheet(tester),
        VaultScreen(grant: () => true),
        app,
        size: const Size(390, 1050),
        theme: 'dark',
      );
      Future<void> tap(String label) => tapEntry(tester, label);
      await tap('Unlock Vault');
      SafetyNumber.setVerified(app, id: friend.id, key: friend.key, on: false);
      await tap('Empty');
      expect(find.text('Add an item to this collection before sharing.'), findsOneWidget);
      await tap('@maya');
      expect(find.textContaining('Safety number with'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(verifiedBuddy(app, friend.id), isFalse);
      expect(find.text('Recipient'), findsNothing);
      SafetyNumber.setVerified(app, id: friend.id, key: friend.key, on: true);
      expect(find.text('Send a locked card'), findsNothing);
      await back(tester);
      await tap('Home');
      expect(find.text('This includes current and future items in the collection.'), findsOneWidget);
      await tap('@maya');
      expect(find.byType(GlacierSwitch), findsNothing);
      await tap('Expires');
      await tap('Until revoked');
      await tap('Share with @maya');
      await waitForEntry(tester, 'Home · Until revoked · Revoke');
      final first = messages.deliveries.single;
      expect(first.$1, '@maya');
      expect(first.$2, isNot(contains(password)));
      final card = VaultCard.parse(first.$2)!;
      expect(card.expires, 0);
      expect(card.once, isFalse);
      await back(tester);
      await tap('Router');
      await tap('Edit item');
      expect(find.textContaining('Saving shares this version with @maya'), findsOneWidget);
      await tap('No collection');
      expect(find.textContaining('Saving shares'), findsNothing);
      await tap('Save item');
      await tap('Share secret');
      await tap('@maya');
      await tap('Recipient');
      await tap('@maya');
      await tap('Expires');
      await tap('10 minutes');
      await tester.tap(find.byType(GlacierSwitch));
      await tester.pump();
      messages.online = false;
      await tap('Share with @maya');
      await waitForEntry(tester, 'Could not complete that action. Check the details and connection.');
      expect(messages.deliveries, hasLength(1));
      messages.online = true;
      await tap('Share with @maya');
      await waitForEntry(tester, 'Home · Until revoked · Revoke');
      expect(messages.deliveries, hasLength(2));
      final single = VaultCard.parse(messages.deliveries.last.$2)!;
      expect(single.id, isNot(card.id));
      expect(single.once, isTrue);
      expect(single.expires - nowMs(), inInclusiveRange(540000, 600000));
      expect(find.textContaining(' · Revoke'), findsNWidgets(2));
      const collectionGrant = 'Home · Until revoked · Revoke';
      await tap(collectionGrant);
      for (var i = 0; i < 160 && find.text(collectionGrant).evaluate().isNotEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(find.text(collectionGrant), findsNothing);
      if (consume) {
        // A one-use card consumed on a second in-memory device updates the
        // owner's access list without requiring a navigation or manual refresh.
        final board = Switchboard(me: friend.id, peers: Book()..all[viewer.id] = viewer, carriers: [inbound]);
        await board.start();
        final recipient = await Vault.unlock(friend.id, _RemoteStore());
        final exchange = VaultExchange(recipient, (id) => id == viewer.id, (id, data) async {
          await board.send(viewer, Envelope(kind: 'vault.v1', body: data, ack: false));
        });
        final subscription = board.received.listen((message) {
          if (message.sealed && message.envelope.kind == 'vault.v1') {
            unawaited(exchange.receive(message.peer.id, message.envelope.body));
          }
        });
        final received = exchange.request(viewer.id, single.id);
        await waitForCleanup(tester, received.then<void>((_) {}));
        final value = await received;
        expect(value.once, isTrue);
        expect(value.items.single.title, 'Router');
        await waitForCleanup(tester, subscription.cancel());
        exchange.close();
        await waitForCleanup(tester, board.dispose());
        await waitForCleanup(tester, recipient.close());
      } else {
        await tap('Router · One use · 10 min left · Revoke');
      }
      await waitForEntry(tester, 'No outstanding shares');
      // Flush the switchboard's delayed receipt write for the change notices.
      await tester.pump(const Duration(seconds: 3));
      await closeScreen(tester, account);
      await waitForCleanup(tester, Net.instance.shutdown());
    });
  }

  testWidgets('removing an item also removes access for a former friend', (t) async {
    final (:app, :friend, :viewer, inbound: _) = await connect(t);
    await t.runAsync(() async {
      final local = await Vault.unlock(viewer.id, DeviceStore());
      final item = Secret('Guest code', SecretKind.pin, '', '123456');
      await local.save(item);
      await local.share(item.id, friend.id, Lifetime.day);
      await local.close();
    });
    Buddies.instance.all = [];
    await pumpScreen(t, await loadSheet(t), VaultScreen(grant: () => true), app, size: const Size(490, 1120));
    await tapEntry(t, 'Unlock Vault');
    await tapEntry(t, 'Manage access');
    expect(find.text('Former friend · ${friend.id.substring(0, 6)}'), findsOneWidget);
    await back(t);
    await tapEntry(t, 'Guest code');
    await tapEntry(t, 'Delete item');
    await tapEntry(t, 'Delete item');
    await waitForEntry(t, 'Save your first secret');
    await tapEntry(t, 'Manage access');
    expect(find.text('No outstanding shares'), findsOneWidget);
    await closeScreen(t, viewer.id);
    await waitForCleanup(t, Net.instance.shutdown());
  });

  testWidgets('locked screen never opens through a disabled grant', (
    tester,
  ) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(
      tester,
      sheet,
      VaultScreen(grant: () => false),
      AppState(),
      size: const Size(340, 660),
    );
    expect(find.text('Vault locked'), findsOneWidget);
    await tester.tap(find.text('Unlock Vault'));
    await tester.pump();
    expect(find.text('Add an item'), findsNothing);
    expect(find.textContaining('Sign in on this device'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a Vault share stays in the thread where it was opened', (
    tester,
  ) async {
    final harness = await SpaceHarness.load(tester);
    final setup = await installVault();
    final room = harness.room(threaded: true);
    addTearDown(room.close);
    final thread = ValueNotifier<String>('1');
    addTearDown(thread.dispose);
    await pumpScreen(
      tester,
      harness.sheet,
      Center(
        child: ValueListenableBuilder<String>(
          valueListenable: thread,
          builder: (_, root, _) => SpaceComposer(room: room, thread: root),
        ),
      ),
      setup.app,
      size: const Size(800, 900),
    );
    await tester.tap(find.byKey(const ValueKey('composer-vault')));
    await settle(tester);
    final target = tester.widget<VaultScreen>(find.byType(VaultScreen)).chat!;
    expect(target.destination, 'everyone in ${room.channel.name}');
    expect(target.unencrypted, isFalse);
    // Exercise the handoff with test data. Unlock and confirmation have
    // their own tests above.
    await target.send('example value');
    expect(room.messages.last.text, 'example value');
    expect(room.messages.last.thread, '1');
    thread.value = '2';
    await settle(tester);
    await expectLater(target.send('wrong audience'), throwsStateError);
    expect(room.messages.map((m) => m.text), isNot(contains('wrong audience')));
  });
}
