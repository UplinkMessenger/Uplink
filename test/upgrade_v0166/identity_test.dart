import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/agents/agents.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/net/move_statement.dart';
import 'package:ghost_messaging/net/moves.dart';
import 'package:ghost_relay/moves.dart' as relay;
import '../app_lock/totp.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart' show Circles;
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, NetSigner;
import 'package:ghost_messaging/standalone/store_files.dart';
import 'package:ghost_messaging/vault/device_store.dart';
import 'package:ghost_messaging/vault/vault.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:ghost_relay/accounts.dart';
import 'package:ghost_relay/handles.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/stores.dart' show FsStore;

import '../account/account_flow_test.dart' show Device, FakeTexts;
import '../app_lock/app_lock_second_step_test.dart' show FakeKey;
import '../app_lock/app_lock_test.dart' show FakeDevice;
import '../support/wallet_harness.dart';

final _root = Directory('test/upgrade_v0166/recording/identity');

class _Secrets implements FsStore {
  _Secrets(this.files);
  final StandaloneFiles files;
  @override
  Future<String?> read(String name) => files.readSecret(name);
  @override
  Future<void> write(String name, String value) => value.isEmpty ? files.deleteSecret(name) : files.writeSecret(name, value);
}

class _WalletStore implements WalletVault {
  _WalletStore(this.files);
  final StandaloneFiles files;
  @override
  Future<String?> read() => files.readSecret('wallet');
  @override
  Future<void> write(String value) => files.writeSecret('wallet', value);
}

class _State extends AppState {
  final prefs = <String, String>{};
  @override
  String choice(String key, String fallback) => prefs[key] ?? fallback;
  @override
  void set(String key, String value) => prefs[key] = value;
  @override
  void keep(String key, String value) => set(key, value);
}

class _Phone extends Device {
  _Phone(super.relayAccounts, super.handles, this.files, this.moves, NetKeys keys) : super(keys: keys, hasFriends: true, username: 'maya');
  final StandaloneFiles files;
  final relay.Moves moves;
  Future<void> Function(String where)? snapshot;
  bool full = false;
  int refused = 0;

  Future<void> _write(String where, Future<void> Function() write) async {
    await snapshot?.call('before $where');
    if (full) {
      refused++;
      throw _full;
    }
    await write();
    await snapshot?.call('after $where');
  }

  @override
  Future<String?> secretRead(String name) => files.readSecret(name);
  @override
  Future<void> secretKeep(String name, String value) => _write(name, () => value.isEmpty ? files.deleteSecret(name) : files.writeSecret(name, value));
  @override
  Future<void> identityImport(List<int> scalar, List<int> public) async {
    await _write('identity', () => files.writeIdentity(NetCrypto.hex(scalar), imported: true));
    await super.identityImport(scalar, public);
  }

  @override
  Future<Map<String, dynamic>> ask(Map<String, Object?> what) async {
    if (what['dir'] != 'move') return super.ask(what);
    final m = MoveStatement.check(what['move']);
    if (m == null) return {'dir': 'move', 'ok': false, 'err': 'bad'};
    if (m.n != connection) return {'dir': 'move', 'ok': false, 'err': 'not yours'};
    final took = moves.take(m.toJson(), listed: relayAccounts.listedMove(m.o, m.it.device, ''));
    final e = took.entry;
    if (e == null || took.take == relay.MoveTake.late || took.take == relay.MoveTake.taken || took.take == relay.MoveTake.bad) {
      return {'dir': 'move', 'ok': false, 'err': took.take == relay.MoveTake.bad ? 'bad' : took.take.name};
    }
    return {'dir': 'move', 'ok': true, 'o': m.o, 'n': m.n, 'listed': e.move.n == m.n ? e.listed : e.contestListed, 'contested': e.contested};
  }
}

class _World implements RecoveryWorld {
  _World({this.friends = 0, this.circles = 0});
  final int friends, circles;
  int reach = 1 << 30;
  int wiped = 0, friendsTold = 0, circlesTold = 0;

  @override
  Future<bool> ready() async => true;
  @override
  Future<void> wipeIdentityKeys() async => wiped++;
  @override
  Future<({int told, int of})> tellFriends(MoveStatement mv, Set<String> done) async {
    for (var i = 0; i < friends && done.length < reach; i++) {
      done.add('f$i');
    }
    friendsTold = done.length;
    return (told: done.length, of: friends);
  }

  @override
  Future<({int told, int of})> tellCircles(NetSigner old, MoveStatement mv, Set<String> done) async {
    expect(old.id, mv.o);
    for (var i = 0; i < circles; i++) {
      done.add('c$i');
    }
    circlesTold = done.length;
    return (told: done.length, of: circles);
  }

  @override
  Future<bool> forgetComputers() async => true;
  @override
  Future<bool> copyDrive(List<int> oldMine, List<int> newMine, Map<String, Object?> kept) async => true;
}

// All writes, even the relay's, go to this test's disposable copy.
Directory _copy([Directory? from]) {
  final source = from ?? _root;
  final copy = _root.parent.createTempSync('open-');
  addTearDown(() => copy.deleteSync(recursive: true));
  for (final f in source.listSync(recursive: true, followLinks: false).whereType<File>()) {
    final to = File(copy.path + f.path.substring(source.path.length));
    to.parent.createSync(recursive: true);
    f.copySync(to.path);
  }
  return copy;
}

class _Disk {
  _Disk(this.root, {this.age = Duration.zero});
  final Duration age;
  final Directory root;
  Directory folder(String name) => Directory('${root.path}/$name');
  Map<String, dynamic> read(String name) => jsonDecode(File('${root.path}/$name.json').readAsStringSync()) as Map<String, dynamic>;
  late final proof = read('expected');
  late final maya = read('maya');
  late final clock = DateTime.fromMillisecondsSinceEpoch(proof['time']).add(age);
  late final files = StandaloneFiles(folder('device'), keychain: false);
  late final prefs = DeskStore(folder('preferences'), keychain: false);
  late final handles = Handles(dataDir: folder('relay'), texts: FakeTexts(), now: AppCore.clock)..load();
  late final moves = relay.Moves(dataDir: folder('relay'), now: AppCore.clock)..load();
  late final accounts = Accounts(dataDir: folder('relay'), handles: handles, moves: moves, now: AppCore.clock)..load();
  String get identity => proof['identity'];
  List<String> get words => (maya['words'] as List).cast<String>();

  Future<_Phone> openPhone() async {
    final key = NetKeys.fromScalar(NetCrypto.unhex((await files.readIdentity())!));
    final phone = _Phone(accounts, handles, files, moves, key);
    phone.store.kept.addAll(await prefs.prefs());
    return phone;
  }

  Future<void> flush(_Phone d) async {
    await prefs.savePrefs(Map.of(d.store.kept));
    await prefs.flushPrefs();
    await flushRelay();
  }

  Future<void> flushRelay() async {
    moves.save();
    accounts.save();
    handles.save();
    await accounts.settled();
  }

  Future<void> close() async {
    await flushRelay();
    moves.flush();
    files.close();
  }

  DeviceStore vaultStore() => DeviceStore(root: folder('vault'), readKey: files.readSecret, writeKey: files.writeSecret);
  Future<void> checkVault({Secret? added}) async {
    final vault = await Vault.unlock(identity, vaultStore());
    try {
      expect(vault.folders, {proof['folder']: 'Maya travel'});
      expect(vault.items.map(_item), unorderedEquals([...proof['items'], if (added != null) _item(added)]));
      expect([
        for (final g in vault.grants) {'id': g.id, 'peer': g.peer, 'target': g.target, 'collection': g.collection, 'once': g.once, 'expires': g.expires},
      ], unorderedEquals(proof['grants']));
    } finally {
      await vault.close();
    }
  }

  Map<String, Object?> _item(Secret s) => {'id': s.id, 'title': s.title, 'kind': s.kind.name, 'user': s.user, 'value': s.value, 'folder': s.folder};

  Future<void> checkLock(int pass) async {
    // Never replay the code consumed on enrollment or on the first start.
    final now = clock.add(Duration(minutes: pass + 1));
    final lock = AppLock(
      store: FolderLockStore(folder('lock'), keychain: false),
      platform: FakeDevice(),
      keyPlatform: FakeKey(can: false),
      now: () => now,
      timers: false,
      desktop: false,
    );
    try {
      await lock.load();
      expect((lock.isSet, lock.locked, lock.biometric, lock.after), (true, true, true, 300));
      expect(lock.keys.single.id, proof['key']);
      expect(lock.hasCode, isTrue);
      expect(await lock.unlockWith('482915'), isTrue);
      expect((lock.locked, lock.second), (true, true));
      final code = Totp.code(Totp.unbase32(proof['code'])!, Totp.stepAt(now));
      expect(await lock.unlockWithCode(code), isTrue);
      expect(lock.locked, isFalse);
    } finally {
      lock.dispose();
    }
  }

  Future<void> checkAgents(_Phone d) async {
    final agents = AgentsManager.forTest(
      secrets: _Secrets(files),
      circles: Circles.forTest(signer: KeysSigner(d.keys)),
      now: () => clock,
    );
    final state = _State()..prefs.addAll(await prefs.prefs());
    try {
      await agents.start(state);
      expect(agents.all.length, 2);
      final live = agents.active.single;
      expect(live.id, proof['agent']);
      expect(live.delegation.toJson(), proof['delegation']);
      expect(live.delegation.verify(at: clock.millisecondsSinceEpoch), isTrue);
      expect((await agents.byToken(proof['token']))?.id, live.id);
      expect((await agents.keysFor(live.id))?.id, live.id);
      final revoked = agents.revocations.single;
      expect(revoked.agentId, proof['retired']);
      expect(revoked.principalId, identity);
      expect(revoked.verify(), isTrue);
      expect(agents.byId(revoked.agentId)?.revoked, isTrue);
      expect(await agents.keysFor(revoked.agentId), isNull);
    } finally {
      agents.dispose();
    }
  }

  Future<void> checkWallet(_Phone d) async {
    final seat = AppCore(now: () => clock);
    final wallet = Wallet(
      seat: seat,
      config: testConfig,
      vault: _WalletStore(files),
      dial: FakeWcRelay().dial,
      post: FakeChain().post,
      open: (_) async => false,
      write: (_, _) async => false,
      words: d.account.walletWords,
    );
    try {
      await wallet.load();
      await seat.running.settled;
      expect(wallet.own?.address, proof['wallet']);
      expect(wallet.usingOwn, isTrue);
      if (age > const Duration(days: 7)) {
        // The recorded WalletConnect approval expires after one week.
        expect(wallet.session, isNull);
        return;
      }
      expect(wallet.session?.name, proof['peer']);
      await wallet.useOwn(false);
      await seat.running.settled;
      expect(wallet.addressOn(WalletChain.monad), proof['peerAddress']);
      await wallet.useOwn(true);
      await seat.running.settled;
      expect(wallet.usingOwn, isTrue);
    } finally {
      await wallet.shut();
      await seat.end();
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  _faults();
  _recoveryCuts();
  test('released account, saved device and encrypted backup on two starts', () async {
    final root = _copy();
    for (var pass = 0; pass < 2; pass++) {
      final disk = _Disk(root);
      try {
        final d = await disk.openPhone();
        expect(d.keys.scalar, disk.maya['scalar']);
        expect(d.keys.id, disk.identity);
        expect(d.account.signedIn, isTrue);
        expect(d.account.address, disk.maya['address']);
        expect(d.account.device, disk.maya['device']);
        expect(d.account.mode, disk.proof['mode']);
        expect(await d.account.wordsForNewDevice(), disk.words);
        expect(await d.account.walletWords(), disk.words);
        expect(await d.account.revealWords('Maya test fixture 0166'), disk.words);
        await d.account.check();
        expect(d.wipes, isEmpty);
        expect(d.account.unknownHere, isFalse);
        final roster = await d.account.devices();
        expect(roster.single.here, isTrue);
        expect(roster.single.name, disk.proof['roster']);
      } finally {
        await disk.close();
      }
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('six weeks later the same records open and the peer session is expired', () async {
    final root = _copy();
    final previous = AppCore.clock;
    addTearDown(() => AppCore.clock = previous);
    for (var pass = 0; pass < 2; pass++) {
      final disk = _Disk(root, age: const Duration(days: 42));
      AppCore.clock = () => disk.clock;
      try {
        final d = await disk.openPhone();
        expect(d.keys.id, disk.identity);
        expect(d.account.address, disk.maya['address']);
        expect(d.account.device, disk.maya['device']);
        expect(await d.account.wordsForNewDevice(), disk.words);
        await d.account.check();
        expect(d.wipes, isEmpty);
        expect((await d.account.devices()).single.here, isTrue);
        await disk.checkLock(pass);
        await disk.checkVault();
        await disk.checkAgents(d);
        await disk.checkWallet(d);
      } finally {
        await disk.close();
      }
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a second install can join the account left by 0.16.6', () async {
    final disk = _Disk(_copy());
    try {
      final fresh = Device(disk.accounts, disk.handles);
      final words = await fresh.account.signInWithWords(disk.words);
      expect(words.address, disk.maya['address']);
      final kept = await fresh.account.signInWithPassword('maya', 'Maya test fixture 0166');
      expect(kept.address, words.address);
      expect(await fresh.account.finish(kept), isTrue);
      expect(fresh.keys.id, disk.identity);
      expect(fresh.applied!.username, 'maya');
      expect(fresh.applied!.displayName, 'Maya Chen');
      expect(fresh.applied!.friends, [
        {'u': 'sam'},
      ]);
      expect(fresh.account.device, isNot(disk.maya['device']));
      expect(await fresh.account.devices(), hasLength(2));
    } finally {
      await disk.close();
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  for (final kind in ['lock', 'vault', 'agents', 'wallet']) {
    test('released $kind survives two starts', () async {
      final root = _copy();
      for (var pass = 0; pass < 2; pass++) {
        final disk = _Disk(root);
        try {
          switch (kind) {
            case 'lock':
              await disk.checkLock(pass);
            case 'vault':
              await disk.checkVault();
            case 'agents':
              await disk.checkAgents(await disk.openPhone());
            case 'wallet':
              await disk.checkWallet(await disk.openPhone());
          }
        } finally {
          await disk.close();
        }
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  test('the released recovery checkpoint completes once and stays complete', () async {
    final root = _copy();
    final disk = _Disk(root);
    Moves.instance = Moves();
    addTearDown(() => Moves.instance = Moves());
    final d = await disk.openPhone();
    final world = _World(friends: 1, circles: 1);
    final r = Recovery(d.account, world: world);
    try {
      await r.start();
      for (var i = 0; i < 3 && !r.progress!.done; i++) {
        await r.run();
      }
      expect(r.progress!.done, isTrue);
      expect(r.progress!.relay, 'ok');
      expect(disk.moves.retired(disk.identity), isTrue);
      expect(d.account.address, disk.proof['replacement']);
      expect(d.keys.id, isNot(disk.identity));
      expect((world.friendsTold, world.circlesTold), (1, 1));
      await disk.prefs.savePrefs(d.store.kept);
      await disk.prefs.flushPrefs();
    } finally {
      r.dispose();
      await disk.close();
    }
    final restart = _Disk(root);
    final next = await restart.openPhone();
    final again = Recovery(next.account, world: world);
    try {
      await again.start();
      expect(again.progress!.done, isTrue);
      expect(next.account.address, disk.proof['replacement']);
      expect(next.keys.id, d.keys.id);
      expect(next.restarts, 0);
      expect(await next.account.wordsForNewDevice(), await d.account.wordsForNewDevice());
    } finally {
      again.dispose();
      await restart.close();
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}

const _full = FileSystemException('test volume', '', OSError('No space left on device', 28));

class _FullLock extends FolderLockStore {
  _FullLock(super.dir) : super(keychain: false);
  int attempts = 0;
  @override
  Future<void> write(String value) async {
    attempts++;
    throw _full;
  }
}

enum _Cut { noSpace, partial, beforeKey, afterKey, confirmation }

class _StopVault extends DeviceStore {
  _StopVault(this.disk, this.cut)
    : super(
        root: disk.folder('vault'),
        readKey: disk.files.readSecret,
        writeKey: (name, value) async {
          if (cut == _Cut.beforeKey) throw _full;
          await disk.files.writeSecret(name, value);
          if (cut == _Cut.afterKey) throw const FileSystemException('interrupted');
        },
      );

  final _Disk disk;
  final _Cut cut;
  int attempts = 0;

  @override
  Future<void> commit(int slot, Uint8List sealed, String record) async {
    attempts++;
    if (cut == _Cut.noSpace) throw _full;
    if (cut == _Cut.partial) {
      // A torn staging file beside the last complete generation.
      final partial = File('${root.path}/vault1-${disk.identity}.$slot.${newVaultId()}');
      await partial.writeAsBytes(sealed.sublist(0, sealed.length ~/ 2), flush: true);
      throw _full;
    }
    await super.commit(slot, sealed, record);
  }

  @override
  Future<String?> read() async {
    if (cut == _Cut.confirmation) throw const FileSystemException('interrupted');
    return super.read();
  }
}

void _faults() {
  test('a refused lock settings change preserves both steps at restart', () async {
    final disk = _Disk(_copy());
    final store = _FullLock(disk.folder('lock'));
    final before = await store.read();
    final lock = AppLock(store: store, platform: FakeDevice(), keyPlatform: FakeKey(can: false), now: () => disk.clock, timers: false, desktop: false);
    try {
      await lock.load();
      await expectLater(lock.setAfter(3600), throwsA(isA<FileSystemException>()));
      expect(store.attempts, 1);
      expect(lock.after, 300);
      expect(await store.read(), before);
    } finally {
      lock.dispose();
    }
    for (var pass = 0; pass < 2; pass++) {
      await _Disk(disk.root).checkLock(pass);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  for (final cut in _Cut.values) {
    test('released vault after an interrupted first change at ${cut.name}', () async {
      final disk = _Disk(_copy());
      final store = _StopVault(disk, cut);
      final vault = await Vault.unlock(disk.identity, store);
      final item = Secret('Arrival note', SecretKind.note, 'Maya', 'Synthetic note after update');
      try {
        await expectLater(vault.save(item), throwsA(isA<VaultUnavailable>()));
        expect(store.attempts, 1);
      } finally {
        await vault.close();
      }
      final committed = cut == _Cut.afterKey || cut == _Cut.confirmation;
      final again = _Disk(disk.root);
      await again.checkVault(added: committed ? item : null);
      if (!committed) {
        final retry = await Vault.unlock(again.identity, again.vaultStore());
        try {
          await retry.save(item);
        } finally {
          await retry.close();
        }
      }
      await _Disk(disk.root).checkVault(added: item);
    });
  }

  test('a damaged vault stays intact for repair and the other records still open', () async {
    final disk = _Disk(_copy());
    final name = 'vault1-${disk.identity}';
    final record = (await disk.files.readSecret(name))!;
    final file = File('${disk.folder('vault').path}/$name.${record.split('.').first}');
    final original = await file.readAsBytes();
    final damaged = Uint8List.fromList(original);
    damaged[damaged.length ~/ 2] ^= 1;
    await file.writeAsBytes(damaged, flush: true);
    for (var i = 0; i < 2; i++) {
      final again = _Disk(disk.root);
      await expectLater(Vault.unlock(again.identity, again.vaultStore()), throwsA(isA<VaultUnavailable>()));
      expect(await file.readAsBytes(), damaged);
      expect(await again.files.readSecret(name), record);
      final d = await again.openPhone();
      expect(await d.account.wordsForNewDevice(), again.words);
      await again.checkAgents(d);
      await again.checkWallet(d);
      await again.close();
    }
    // Repair explicitly from our intact recording. Never auto-select an old generation.
    await file.writeAsBytes(original, flush: true);
    await _Disk(disk.root).checkVault();
  });
}

// A copy at the boundary is what another process would see after a stop.
// Finish that copy with fresh stores, a new core and a reopened local relay.
void _recoveryCuts() {
  test('reopen before and after every secure recovery write', () async {
    final disk = _Disk(_copy());
    Moves.instance = Moves();
    addTearDown(() => Moves.instance = Moves());
    final d = await disk.openPhone();
    final r = Recovery(d.account, world: _World(friends: 1, circles: 1));
    final cuts = <({String at, Directory root})>[];
    d.snapshot = (at) async {
      await disk.flush(d);
      cuts.add((at: at, root: _copy(disk.root)));
    };
    try {
      await r.start();
      for (var i = 0; i < 4 && r.underway; i++) {
        await r.run();
      }
      expect(r.progress?.done, isTrue);
      expect(cuts.map((c) => c.at), containsAll(['before identity', 'after identity', 'before recovery', 'after recovery']));
    } finally {
      r.dispose();
      await disk.close();
    }
    for (var i = 0; i < cuts.length; i++) {
      await _resume(cuts[i].root, '$i ${cuts[i].at}');
    }
  }, timeout: const Timeout(Duration(minutes: 6)));

  test('recovery remains resumable when the device store is full', () async {
    final disk = _Disk(_copy());
    Moves.instance = Moves();
    addTearDown(() => Moves.instance = Moves());
    final d = await disk.openPhone()
      ..full = true;
    final r = Recovery(d.account, world: _World(friends: 1));
    final before = await d.secretRead(Recovery.secretName);
    try {
      try {
        await r.start();
        await r.run();
      } on FileSystemException catch (e) {
        expect(e.osError?.errorCode, 28);
      }
      expect(d.refused, greaterThan(0));
      expect(await d.secretRead(Recovery.secretName), before);
      expect(d.keys.id, disk.identity);
      expect(d.wipes, isEmpty);
      await disk.flush(d);
    } finally {
      r.dispose();
      await disk.close();
    }
    await _resume(disk.root, 'free space restored');
  }, timeout: const Timeout(Duration(minutes: 2)));
}

Future<void> _resume(Directory root, String at) async {
  Moves.instance = Moves();
  final disk = _Disk(root);
  final d = await disk.openPhone();
  final r = Recovery(d.account, world: _World(friends: 1, circles: 1));
  try {
    await d.account.check();
    await r.start();
    for (var i = 0; i < 4 && r.underway; i++) {
      await r.run();
      await d.account.check();
    }
    if (r.underway) {
      await d.restart();
      await r.run();
    }
    expect(d.wipes, isEmpty, reason: at);
    expect(r.progress?.done, isTrue, reason: at);
    expect(d.account.address, disk.proof['replacement'], reason: at);
    expect(disk.moves.retired(disk.identity), isTrue, reason: at);
    expect((await d.account.devices()).single.here, isTrue, reason: at);
    final words = await d.account.wordsForNewDevice();
    expect(words, hasLength(disk.words.length), reason: at);
    expect(words, isNot(disk.words), reason: at);
    expect((await d.account.signInWithWords(words!)).address, d.account.address, reason: at);
    await disk.flush(d);
  } finally {
    r.dispose();
    await disk.close();
  }
  final reopened = _Disk(root);
  try {
    final same = await reopened.openPhone();
    expect(same.keys.id, d.keys.id, reason: at);
    expect(same.account.address, disk.proof['replacement'], reason: at);
    expect(await same.account.wordsForNewDevice(), isNotEmpty, reason: at);
  } finally {
    await reopened.close();
  }
}
