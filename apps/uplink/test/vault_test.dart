import 'dart:convert';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/vault/device_store.dart';
import 'package:ghost_messaging/vault/exchange.dart';
import 'package:ghost_messaging/vault/host.dart';
import 'package:ghost_messaging/vault/vault.dart';
import 'package:ghost_messaging/vault/vault_screen.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/desktop/platform.dart';
import 'package:ghost_messaging/desktop/system_vault.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'app_lock_test.dart' as locks show MemoryStore;
import 'support/plugin_modules.dart';
import 'support/list_harness.dart';

class _Buddies extends Fake implements Buddies {
  _Buddies(this.id);
  final String id;
  @override
  ({String id, String key}) get me => (id: id, key: 'fake');
}

class _Biometrics extends AppLockPlatform {
  bool accepts = false;
  VoidCallback? onPrompt;
  @override
  Future<bool> canBiometric() async => true;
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
      Future<DeliveryView> read() => v.redeem(g.id, bob, verified: () => true);
      await expectLater(
        v.redeem(g.id, eve, verified: () => true),
        deniedAccess,
      );
      await expectLater(
        v.redeem(g.id, bob, verified: () => false),
        deniedAccess,
      );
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
    await expectLater(v.redeem(g.id, bob, verified: () => true), deniedAccess);
    expect(v.closed, isTrue);
    expect(v.items, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 10));
  });

  test(
    'collection membership follows edits and independent shares expire or revoke',
    () async {
      final v = await open(owner);
      final folder = await v.createFolder('House');
      await v.save(secret);
      final a = Secret('Guest', SecretKind.pin, '', '111111', folder: folder);
      await v.save(a);
      final g = await v.share(folder, bob, Lifetime.short, collection: true);
      final e = await v.share(folder, eve, Lifetime.forever, collection: true);
      Future<DeliveryView> read(Grant g) =>
          v.redeem(g.id, g.peer, verified: () => true);
      expect((await read(g)).items.single.value, '111111');
      await v.save(
        Secret('Guest', SecretKind.pin, '', '222222', id: a.id, folder: folder),
      );
      expect((await read(g)).items.single.value, '222222');
      now += 600000;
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
      final bobWire = VaultExchange(other, (id) => id == owner, (
        peer,
        packet,
      ) async {
        traffic.add(packet);
      });
      final result = bobWire.request(owner, grant.id);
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
      final replay = bobWire.request(owner, grant.id);
      await bobWire.receive(owner, reply);
      await bobWire.receive(owner, {
        ...reply,
        'request': traffic.last['request'],
      });
      await v.revoke(grant.id);
      await aliceWire.receive(bob, traffic.last);
      expect(traffic, hasLength(3));
      final done = expectLater(replay, deniedAccess);
      bobWire.close();
      await done;
      aliceWire.close();
      await v.close();
      await other.close();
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

  testWidgets('biometric rejection, local edit and background redaction', (
    tester,
  ) async {
    final previous = PluginRegistry.instance,
        installed = InstalledPlugins.instance,
        lock = AppLock.instance;
    final friends = Buddies.instance, id = Net.instance.id;
    final device = _Biometrics();
    final account = newVaultId();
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
      hasher: PinHash.here,
      memoryKiB: 16,
      passes: 1,
      timers: false,
    );
    Net.instance.id = account;
    Buddies.instance = _Buddies(account);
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
    final sheet = await loadSheet(tester);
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
    Future<void> until(String text) async {
      for (int i = 0; i < 45; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (find.text(text).evaluate().isNotEmpty) return;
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
}
