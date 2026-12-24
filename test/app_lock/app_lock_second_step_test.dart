import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as hash;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/app_lock/security_key.dart';
import 'package:ghost_messaging/app_lock/totp.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides;
import 'package:ghost_messaging/ui/account/app_lock_ui.dart';
import 'package:glacier/glacier.dart';
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';

import 'app_lock_test.dart' show MemoryStore, FakeDevice;

/// The app lock's optional second step (lib/app_lock/totp.dart, lib/app_lock/security_key.dart,
/// lib/app_lock/app_lock.dart): an authenticator's code checked
/// against RFC 6238's own vectors, a step either side taken and a step used never taken again; a security key played
/// by a real P-256 key made here, whose good signature opens the lock and whose bad one, wrong relying party, untouched
/// key or counter gone back does not; and the lock screen's second page after the PIN, and Settings' Second step.

/// A security key: a P-256 key made in the test, answering the channel as the systems do.
class FakeKey extends SecurityKeyPlatform {
  FakeKey({bool can = true, this.viaAuthData = false}) : reaches = can {
    final gen = ECKeyGenerator()..init(ParametersWithRandom(ECKeyGeneratorParameters(ECCurve_secp256r1()), _random()));
    final pair = gen.generateKeyPair();
    priv = pair.privateKey;
    pub = pair.publicKey;
  }

  bool reaches;

  /// Answers make with authData alone, its key in the attested credential data, as some systems do.
  final bool viaAuthData;
  late final ECPrivateKey priv;
  late final ECPublicKey pub;
  final id = Uint8List.fromList(List.generate(16, (_) => Random.secure().nextInt(256)));

  /// The counter the next signature carries; 0 for a key that keeps none.
  int counter = 0;
  bool step = true;

  /// What goes wrong with the next answer.
  bool badSig = false, wrongRp = false, noUp = false, systemClientData = false;
  String? error;
  bool cancel = false;
  int asked = 0;

  static FortunaRandom _random() {
    final rnd = Random.secure();
    return FortunaRandom()..seed(KeyParameter(Uint8List.fromList(List.generate(32, (_) => rnd.nextInt(256)))));
  }

  static Uint8List _int32(BigInt v) {
    final hex = v.toRadixString(16).padLeft(64, '0');
    return Uint8List.fromList([for (var i = 0; i < 64; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]);
  }

  Uint8List get x => _int32(pub.Q!.x!.toBigInteger()!);
  Uint8List get y => _int32(pub.Q!.y!.toBigInteger()!);

  /// The key as a COSE_Key: {1: 2, 3: -7, -1: 1, -2: x, -3: y}.
  Uint8List get cose => Uint8List.fromList([0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20, ...x, 0x22, 0x58, 0x20, ...y]);

  Uint8List auth({required int flags, int n = 0, List<int> extra = const []}) {
    final rp = hash.sha256.convert(utf8.encode(wrongRp ? 'evil.example' : SecurityKey.rpId)).bytes;
    return Uint8List.fromList([...rp, flags, (n >> 24) & 255, (n >> 16) & 255, (n >> 8) & 255, n & 255, ...extra]);
  }

  Uint8List sign(Uint8List message) {
    final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))..init(true, PrivateKeyParameter<ECPrivateKey>(priv));
    final s = signer.generateSignature(message) as ECSignature;
    return ASN1Sequence(elements: [ASN1Integer(s.r), ASN1Integer(s.s)]).encode();
  }

  @override
  Future<bool> can() async => reaches;

  @override
  Future<Map<String, Object?>?> make({required Uint8List userId, required String userName, required Uint8List challenge}) async {
    if (cancel) return null;
    if (error != null) return {'error': error};
    if (!viaAuthData) return {'id': SecurityKey.b64(id), 'pub': SecurityKey.b64(cose)};
    final attested = [...List.filled(16, 0), 0, id.length, ...id, ...cose];
    return {'id': SecurityKey.b64(id), 'pub': null, 'authData': SecurityKey.b64(auth(flags: 0x41, n: counter, extra: attested))};
  }

  @override
  Future<Map<String, Object?>?> ask({required Uint8List challenge, required List<String> ids}) async {
    asked++;
    if (cancel) return null;
    if (error != null) return {'error': error};
    if (step && counter > 0) counter++;
    final a = auth(flags: noUp ? 0x00 : 0x01, n: counter);
    Uint8List? client;
    Uint8List cdh;
    if (systemClientData) {
      client = Uint8List.fromList(utf8.encode(jsonEncode({'type': 'webauthn.get', 'challenge': SecurityKey.b64(challenge), 'origin': 'https://${SecurityKey.rpId}'})));
      cdh = Uint8List.fromList(hash.sha256.convert(client).bytes);
    } else {
      cdh = SecurityKey.clientDataHashFor(challenge);
    }
    final sig = sign(Uint8List.fromList([...a, ...cdh]));
    if (badSig) sig[sig.length - 3] ^= 0x01;
    return {'id': SecurityKey.b64(id), 'authData': SecurityKey.b64(a), 'sig': SecurityKey.b64(sig), 'clientData': client == null ? null : SecurityKey.b64(client)};
  }
}

class _RemovalStore extends MemoryStore {
  bool readOnly = false;

  @override
  Future<void> write(String next) async {
    if (readOnly) throw StateError('Storage unavailable');
    await super.write(next);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var now = DateTime.utc(2026, 12, 16, 12);
  setUp(() => now = DateTime.utc(2026, 12, 16, 12));

  AppLock lockOn(MemoryStore store, {FakeKey? key, FakeDevice? device}) =>
      AppLock(store: store, platform: device ?? FakeDevice(), keyPlatform: key ?? FakeKey(can: false), now: () => now, hasher: PinHash.here, memoryKiB: 16, passes: 1, timers: false, desktop: false);

  String codeNow(String secret, {int off = 0}) => Totp.code(Totp.unbase32(secret)!, Totp.stepAt(now) + off);

  group('the authenticator\'s code', () {
    test('is RFC 6238\'s, by its own test vectors (SHA-1)', () {
      final secret = Uint8List.fromList(utf8.encode('12345678901234567890'));
      final vectors = {59: '94287082', 1111111109: '07081804', 1111111111: '14050471', 1234567890: '89005924', 2000000000: '69279037', 20000000000: '65353130'};
      for (final v in vectors.entries) {
        final step = Totp.stepAt(DateTime.fromMillisecondsSinceEpoch(v.key * 1000, isUtc: true));
        expect(Totp.code(secret, step, length: 8), v.value, reason: '${v.key}');
        // Six digits are the last six of the eight.
        expect(Totp.code(secret, step), v.value.substring(2), reason: '${v.key}');
      }
    });

    test('base 32 both ways, and the link an authenticator reads', () {
      expect(Totp.base32(utf8.encode('foobar')), 'MZXW6YTBOI');
      expect(utf8.decode(Totp.unbase32('mzxw 6ytb oi==')!), 'foobar');
      expect(Totp.unbase32('not base32!'), isNull);
      final s = Totp.newSecret();
      expect(s.length, 20);
      expect(Totp.unbase32(Totp.base32(s)), s);
      final link = Uri.parse(Totp.link(s, 'matt'));
      expect([link.scheme, link.host, Uri.decodeComponent(link.path)], ['otpauth', 'totp', '/Uplink:matt']);
      expect([link.queryParameters['secret'], link.queryParameters['issuer']], [Totp.base32(s), 'Uplink']);
    });

    test('takes the step now and one either side, and none already used', () {
      final secret = Totp.newSecret();
      final at = Totp.stepAt(now);
      for (final off in [-1, 0, 1]) {
        expect(Totp.match(secret, Totp.code(secret, at + off), now), at + off, reason: '$off');
      }
      expect(Totp.match(secret, Totp.code(secret, at + 2), now), isNull);
      expect(Totp.match(secret, Totp.code(secret, at - 2), now), isNull);
      expect(Totp.match(secret, Totp.code(secret, at), now, after: at), isNull, reason: 'used');
      expect(Totp.match(secret, Totp.code(secret, at + 1), now, after: at), at + 1);
      expect(Totp.match(secret, '12345', now), isNull);
    });

    test('opens the lock after the PIN; a wrong one counts toward the PIN\'s wait, and a used one is refused', () async {
      final store = MemoryStore();
      final lock = lockOn(store);
      await lock.load();
      final secret = lock.newCodeSecret();
      await expectLater(lock.turnOnCode(secret, codeNow(secret)), throwsStateError, reason: 'no PIN yet');
      await lock.setPin('2468');
      expect(await lock.turnOnCode(secret, '000000') && codeNow(secret) != '000000', isFalse);
      expect(lock.hasCode, isFalse);
      expect(await lock.turnOnCode(secret, codeNow(secret)), isTrue);
      expect(lock.hasCode, isTrue);
      expect(store.value, contains(secret));

      lock.lockNow();
      expect(await lock.unlockWithCode(codeNow(secret)), isFalse, reason: 'not before the PIN');
      expect(await lock.unlockWith('2468'), isTrue);
      expect([lock.locked, lock.second], [true, true]);
      // The code typed to turn it on is spent.
      expect(await lock.unlockWithCode(codeNow(secret)), isFalse);
      expect(lock.fails, 1);
      now = now.add(const Duration(seconds: 30));
      expect(await lock.unlockWithCode(codeNow(secret)), isTrue);
      expect([lock.locked, lock.fails], [false, 0]);

      // The same code again, a moment later: refused.
      lock.lockNow();
      await lock.unlockWith('2468');
      expect(await lock.unlockWithCode(codeNow(secret)), isFalse);

      // Wrong codes and the right PIN between them earn the wait all the same.
      for (var i = 0; i < 4; i++) {
        lock.lockNow();
        expect(await lock.unlockWith('2468'), isTrue, reason: 'try ${i + 2}');
        expect(await lock.unlockWithCode(codeNow(secret) == '000001' ? '000002' : '000001'), isFalse);
      }
      expect(lock.fails, 5);
      expect(lock.wait, const Duration(seconds: 30));
      now = now.add(const Duration(seconds: 30));
      expect(await lock.unlockWithCode(codeNow(secret)), isTrue);
      expect(lock.fails, 0);

      await lock.turnOffCode();
      expect(lock.hasCode, isFalse);
      lock.lockNow();
      expect(await lock.unlockWith('2468'), isTrue);
      expect(lock.locked, isFalse, reason: 'no second step left');
    });

    test('follows the fingerprint as it follows the PIN', () async {
      final device = FakeDevice(can: true, gives: true);
      final lock = lockOn(MemoryStore(), device: device);
      await lock.load();
      await lock.setPin('2468');
      await lock.setBiometric(true);
      await lock.askCanBiometric();
      final secret = lock.newCodeSecret();
      await lock.turnOnCode(secret, codeNow(secret));
      lock.lockNow();
      expect(await lock.unlockWithBiometric(), isTrue);
      expect(lock.second, isTrue);
      now = now.add(const Duration(seconds: 30));
      expect(await lock.unlockWithCode(codeNow(secret)), isTrue);
      expect(lock.locked, isFalse);
    });
  });

  group('a security key', () {
    test('its COSE key read directly and from authenticator data, and SecurityKey.verify', () {
      final key = FakeKey();
      expect(SecurityKey.coseToXY(key.cose), [...key.x, ...key.y]);
      expect(SecurityKey.coseToXY(Uint8List.fromList([0xa1, 0x01, 0x01])), isNull, reason: 'not EC2');
      final attested = [...List.filled(16, 0), 0, key.id.length, ...key.id, ...key.cose];
      final auth = key.auth(flags: 0x41, n: 5, extra: attested);
      expect(SecurityKey.coseFromAuthData(auth), key.cose);
      expect(SecurityKey.coseFromAuthData(key.auth(flags: 0x01)), isNull, reason: 'no attested data');
      expect(SecurityKey.counterOf(auth), 5);

      final xy = Uint8List.fromList([...key.x, ...key.y]);
      final challenge = Uint8List.fromList(List.generate(32, (i) => i));
      final cdh = SecurityKey.clientDataHashFor(challenge);
      final a = key.auth(flags: 0x01, n: 1);
      final sig = key.sign(Uint8List.fromList([...a, ...cdh]));
      expect(SecurityKey.verify(xy: xy, authData: a, sig: sig, challenge: challenge, clientDataHash: cdh), isTrue);
      expect(SecurityKey.verify(xy: xy, authData: a, sig: sig, challenge: challenge, clientDataHash: SecurityKey.clientDataHashFor(Uint8List(32))), isFalse, reason: 'another challenge');
      expect(SecurityKey.verify(xy: xy, authData: a, sig: sig, challenge: challenge), isFalse, reason: 'nothing signed over');
      final other = FakeKey();
      expect(SecurityKey.verify(xy: Uint8List.fromList([...other.x, ...other.y]), authData: a, sig: sig, challenge: challenge, clientDataHash: cdh), isFalse, reason: 'another key');
      final client = Uint8List.fromList(utf8.encode(jsonEncode({'type': 'webauthn.get', 'challenge': SecurityKey.b64(challenge)})));
      final sig2 = key.sign(Uint8List.fromList([...a, ...hash.sha256.convert(client).bytes]));
      expect(SecurityKey.verify(xy: xy, authData: a, sig: sig2, challenge: challenge, clientData: client), isTrue);
      expect(SecurityKey.verify(xy: xy, authData: a, sig: sig2, challenge: Uint8List(32), clientData: client), isFalse);
    });

    Future<(AppLock, FakeKey, MemoryStore)> withKey({bool viaAuthData = false, int counter = 0}) async {
      final key = FakeKey(viaAuthData: viaAuthData)..counter = counter;
      final store = MemoryStore();
      final lock = lockOn(store, key: key);
      await lock.load();
      await expectLater(lock.addKey('Blue'), throwsStateError, reason: 'no PIN yet');
      await lock.setPin('1357');
      final added = await lock.addKey('Blue');
      expect(added, isNotNull);
      expect(added!.xy.length, 128);
      lock.lockNow();
      expect(await lock.unlockWith('1357'), isTrue);
      expect(lock.second, isTrue);
      return (lock, key, store);
    }

    test('a good signature opens the lock, the key found by its id', () async {
      final (lock, key, store) = await withKey();
      expect(lock.canKey, isTrue);
      expect(await lock.unlockWithKey(), isTrue);
      expect(lock.locked, isFalse);
      // Read back by a lock opened again, from the authenticator data's key and with the system's own client data.
      final (lock2, key2, _) = await withKey(viaAuthData: true);
      key2.systemClientData = true;
      expect(await lock2.unlockWithKey(), isTrue);
      expect(store.value, contains('"keys"'));
    });

    test('a bad signature, another relying party or an untouched key is refused, and counted', () async {
      final (lock, key, _) = await withKey();
      key.badSig = true;
      expect(await lock.unlockWithKey(), isFalse);
      expect([lock.keyError, lock.fails, lock.locked], ['bad', 1, true]);
      key
        ..badSig = false
        ..wrongRp = true;
      expect(await lock.unlockWithKey(), isFalse);
      key
        ..wrongRp = false
        ..noUp = true;
      expect(await lock.unlockWithKey(), isFalse);
      expect(lock.fails, 3);
      key.noUp = false;
      expect(await lock.unlockWithKey(), isTrue);
      expect(lock.fails, 0);
    });

    test('a counter that didn\'t go up is refused where the key keeps one', () async {
      final (lock, key, store) = await withKey(counter: 10);
      expect(await lock.unlockWithKey(), isTrue);
      expect(LockRecord.tryParse(store.value)!.keys.single.counter, 11);
      lock.lockNow();
      await lock.unlockWith('1357');
      key.step = false;
      expect(await lock.unlockWithKey(), isFalse, reason: 'replayed: the same counter');
      key.counter = 0;
      expect(await lock.unlockWithKey(), isFalse, reason: 'a key that counted gone to none');
      key
        ..counter = 20
        ..step = true;
      expect(await lock.unlockWithKey(), isTrue);
    });

    test('put away, or the system\'s own refusal, is told and not counted', () async {
      final (lock, key, _) = await withKey();
      key.cancel = true;
      expect(await lock.unlockWithKey(), isFalse);
      expect([lock.keyError, lock.fails], [null, 0]);
      key.cancel = false;
      for (final e in ['pin', 'noKey', 'otherKey']) {
        key.error = e;
        expect(await lock.unlockWithKey(), isFalse);
        expect([lock.keyError, lock.fails], [e, 0]);
      }
      key.error = 'something new';
      expect(await lock.unlockWithKey(), isFalse);
      expect(lock.keyError, 'noKey');
      key.error = 'pin';
      lock.lockNow();
      expect(await lock.addKey('Other'), isNull);
      expect(lock.keyError, 'pin');
    });

    test('several kept, renamed and removed; the last gone, the lock asks for none; kept where keys can\'t be reached', () async {
      final (lock, key, store) = await withKey();
      final second = FakeKey();
      final other = lockOn(store, key: second);
      await other.load();
      await other.unlockWith('1357');
      // A device that can't reach a key keeps it all the same, and says so.
      second.reaches = false;
      await other.askCanKey();
      expect([other.keys.length, other.canKey, other.second], [1, false, true]);
      second.reaches = true;
      await other.askCanKey();
      expect(await other.unlockWithKey(), isFalse, reason: 'not the key added');
      expect(await other.unlockWithKey() || true, isTrue);
      await other.addKey('Green');
      expect([for (final k in other.keys) k.name], ['Blue', 'Green']);
      await other.renameKey(other.keys.first.id, 'Navy');
      expect(other.keys.first.name, 'Navy');
      await other.removeKey(other.keys.first.id);
      expect(other.keys.single.name, 'Green');
      await other.removeKey(other.keys.single.id);
      expect([other.keys, other.hasSecond], [isEmpty, false]);
      other.lockNow();
      expect(await other.unlockWith('1357'), isTrue);
      expect(other.locked, isFalse);
    });
  });

  // --- the screens ----------------------------------------------------------------------------------------------------

  Future<void> pump(WidgetTester tester, Widget Function(AppState state) home, {AppLock? gate, TextDirection? direction}) async {
    tester.view.physicalSize = const Size(412, 1400) * 2.0;
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final state = AppState();
    final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
    installSettingsStyles(sheet);
    Widget wrap(Widget child) => direction == null ? child : Directionality(textDirection: direction, child: child);
    await tester.pumpWidget(AppScope(
      state: state,
      child: WidgetsApp(
        color: const Color(0xFF000000),
        pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => wrap(b(c))),
        builder: (context, child) => wrap(GlacierTheme(
            sheet: sheet,
            attrs: ghostAttrs(state, 'mobile'),
            child: InkOverrides(child: gate == null ? GlacierToastProvider(child: child!) : AppLockGate(lock: gate, child: GlacierToastProvider(child: child!))))),
        home: home(state),
      ),
    ));
    await tester.pump();
  }

  Future<void> type(WidgetTester tester, String digits) async {
    for (final d in digits.split('')) {
      await tester.tap(find.byKey(ValueKey('pin-key-$d')).last);
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('pin-submit')).last);
    await tester.pump();
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  String line(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('lock-line'))).data!;

  for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
    testWidgets('the lock screen asks the PIN, then the code or the key, with a way between them (${direction.name})', (tester) async {
      final key = FakeKey()..cancel = true;
      final lock = lockOn(MemoryStore(), key: key);
      await lock.load();
      await lock.setPin('1357');
      final secret = lock.newCodeSecret();
      await lock.turnOnCode(secret, codeNow(secret));
      now = now.add(const Duration(seconds: 30));
      lock.lockNow();
      await pump(tester, (_) => const Center(child: Text('A secret conversation')), gate: lock, direction: direction);
      expect(line(tester), 'Enter your PIN');
      await type(tester, '1357');
      await settle(tester);
      expect(find.byKey(const ValueKey('lock-second')), findsOneWidget);
      expect(line(tester), 'Enter the 6-digit code from your authenticator app');
      expect(find.byKey(const ValueKey('lock-forgot')), findsOneWidget, reason: '"Forgot your PIN?" on the second page too');
      expect(find.byKey(const ValueKey('lock-second-switch')), findsNothing, reason: 'no key yet');
      await type(tester, '000000' == codeNow(secret) ? '000001' : '000000');
      expect(line(tester), 'Wrong code. Try again.');
      expect(lock.fails, 1);
      await type(tester, codeNow(secret));
      await settle(tester);
      expect(lock.locked, isFalse);
      expect(find.byKey(const ValueKey('lock-second')), findsNothing);

      // A key added too: the key first, asked at once, and the code a press away.
      key.cancel = false;
      expect(await lock.addKey('Blue'), isNotNull);
      key.cancel = true;
      lock.lockNow();
      await tester.pump();
      await type(tester, '1357');
      await settle(tester);
      expect(key.asked, 1, reason: 'asked as the page came up');
      expect(line(tester), 'Touch your security key');
      key
        ..cancel = false
        ..error = 'noKey';
      await tester.tap(find.byKey(const ValueKey('lock-key-again')));
      await settle(tester);
      expect(line(tester), 'No security key found. Plug it in and try again');
      expect(lock.fails, 0, reason: 'the system\'s refusal is not a wrong try');
      await tester.tap(find.byKey(const ValueKey('lock-second-switch')));
      await settle(tester);
      expect(line(tester), 'Enter the 6-digit code from your authenticator app');
      await tester.tap(find.byKey(const ValueKey('lock-second-switch')));
      await settle(tester);
      key.error = null;
      await tester.tap(find.byKey(const ValueKey('lock-key-again')));
      await settle(tester);
      expect(lock.locked, isFalse);
      expect(tester.takeException(), isNull);
      key.cancel = true;
      lock.lockNow();
      await tester.pump();
      await type(tester, '1357');
      await settle(tester);
      // "Forgot your PIN?" from the second page.
      await tester.tap(find.byKey(const ValueKey('lock-forgot')));
      await settle(tester);
      expect(find.byKey(const ValueKey('lock-forgot-page')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('device approval is required to enable biometrics and the choice survives reopening settings', (tester) async {
    final device = FakeDevice(can: true);
    final store = MemoryStore();
    final lock = lockOn(store, device: device);
    await lock.load();
    await lock.setPin('1357');
    final pane = AppLockPane(lock: lock);
    await pump(tester, (_) => SingleChildScrollView(child: pane));
    await settle(tester);
    final names = pane.findable.map((item) => item.$1);
    expect(names, containsAll(['Lock after', 'Change PIN', appLockBioLabel(), 'Second step', 'Authenticator app']));
    expect([0, 60, 300, 3600].map(appLockAfterWords), ['Locks at once', 'Locks after 1 minute', 'Locks after 5 minutes', 'Locks after 1 hour']);
    final toggle = find.byWidgetPredicate((w) => w is GlacierSwitch && w.ariaLabel == appLockBioLabel());
    for (final accepted in [false, true]) {
      device.gives = accepted;
      await tester.tap(toggle);
      await settle(tester);
      expect(lock.biometric, accepted);
      expect(LockRecord.tryParse(store.value)!.bio, accepted);
    }
    expect(device.asked, 2);
    await tester.tap(toggle);
    await settle(tester);
    expect(device.asked, 2, reason: 'turning this feature off does not need the device prompt');
    await tester.pumpWidget(const SizedBox());
    final reopened = lockOn(store, device: device);
    await reopened.load();
    expect(reopened.biometric, isFalse);
    expect(reopened.isSet, isTrue);
  });

  testWidgets('Settings › Second step: the authenticator set up from its QR code\'s key, and a key added, each after the PIN', (tester) async {
    final key = FakeKey();
    final store = _RemovalStore();
    final lock = lockOn(store, key: key);
    await lock.load();
    await lock.setPin('1357');
    await pump(tester, (_) => SingleChildScrollView(child: AppLockPane(lock: lock)));
    await settle(tester);
    expect(find.text('SECOND STEP'), findsOneWidget);
    expect(find.text('Authenticator app'), findsOneWidget);
    expect(find.text('Add a security key'), findsOneWidget);

    await tester.tap(find.descendant(of: find.byKey(const ValueKey('lock-code')), matching: find.byType(GlacierSwitch)));
    await settle(tester);
    expect(tester.widget<Text>(find.byKey(const ValueKey('pin-set-line'))).data, 'Enter your PIN now');
    await type(tester, '1357');
    await settle(tester);
    expect(find.byKey(const ValueKey('lock-code-qr')), findsOneWidget);
    final secret = tester.widget<Text>(find.byKey(const ValueKey('lock-code-secret'))).data!.replaceAll(' ', '');
    expect(Totp.unbase32(secret)!.length, 20);
    await type(tester, codeNow(secret) == '000000' ? '000001' : '000000');
    expect(tester.widget<Text>(find.byKey(const ValueKey('lock-code-line'))).data, contains('isn\'t right'));
    expect(lock.hasCode, isFalse);
    await type(tester, codeNow(secret));
    await settle(tester);
    expect(lock.hasCode, isTrue);
    expect(find.byKey(const ValueKey('lock-code-qr')), findsNothing);

    await tester.tap(find.text('Add a security key'));
    await settle(tester);
    await type(tester, '1357');
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('lock-key-name')), 'Blue YubiKey');
    await tester.tap(find.byKey(const ValueKey('lock-key-go')));
    await settle(tester);
    expect([for (final k in lock.keys) k.name], ['Blue YubiKey']);
    expect(find.text('Blue YubiKey'), findsOneWidget);
    expect(find.text('Add another security key'), findsOneWidget);

    final id = lock.keys.single.id;
    Future<void> chooseKeyAction(String action) async {
      await tester.tap(find.byKey(ValueKey('lock-key-$id')));
      await settle(tester);
      await tester.tap(find.text(action).last);
      await settle(tester);
      expect(tester.widget<Text>(find.byKey(const ValueKey('pin-set-line'))).data, 'Enter your PIN now');
      expect(lock.keys.single.id, id);
      await type(tester, '1357');
      await settle(tester);
    }

    await chooseKeyAction('Rename');
    await tester.enterText(find.byKey(const ValueKey('lock-key-name')), 'Spare key');
    await tester.tap(find.byKey(const ValueKey('lock-key-go')));
    await settle(tester);
    expect(lock.keys.single.id, id);
    expect(LockRecord.tryParse(store.value)!.keys.single.name, 'Spare key');
    expect(find.text('Spare key'), findsOneWidget);
    // The success toast covers the bottom action of the next sheet until it leaves.
    expect(find.text('The security key is renamed'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    store.readOnly = true;
    await chooseKeyAction('Remove');
    expect(find.text("That couldn't be kept on this device. Nothing changed."), findsOneWidget);
    expect(lock.keys.single.id, id);
    expect(LockRecord.tryParse(store.value)!.keys.single.id, id);
    store.readOnly = false;
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    await chooseKeyAction('Remove');
    expect(find.text('Spare key'), findsNothing);
    expect(LockRecord.tryParse(store.value)!.keys, isEmpty);
    expect(lock.hasCode, isTrue, reason: 'removing a key must leave the authenticator in place');

    // A failed settings write must also preserve the authenticator.
    store.readOnly = true;
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('lock-code')), matching: find.byType(GlacierSwitch)));
    await settle(tester);
    await type(tester, '1357');
    await settle(tester);
    expect(find.text("That couldn't be kept on this device. Nothing changed."), findsOneWidget);
    expect(lock.hasCode, isTrue);
    expect(LockRecord.tryParse(store.value)!.code, isNotNull);
    store.readOnly = false;
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);

    // Turned off after the PIN too.
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('lock-code')), matching: find.byType(GlacierSwitch)));
    await settle(tester);
    await type(tester, '1357');
    await settle(tester);
    expect(lock.hasCode, isFalse);
    expect(LockRecord.tryParse(store.value)!.code, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a device that can\'t reach a security key offers none to add', (tester) async {
    final lock = lockOn(MemoryStore(), key: FakeKey(can: false));
    await lock.load();
    await lock.setPin('1357');
    await pump(tester, (_) => SingleChildScrollView(child: AppLockPane(lock: lock)));
    await settle(tester);
    expect(find.text('Authenticator app'), findsOneWidget);
    expect(find.text('Add a security key'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('SecurityKey.errorOf reads the three errors, and anything else as no key', () {
    expect(SecurityKey.errorOf({'id': 'x'}), isNull);
    expect(SecurityKey.errorOf(null), isNull);
    expect([for (final e in ['pin', 'noKey', 'otherKey', 'odd']) SecurityKey.errorOf({'error': e})], ['pin', 'noKey', 'otherKey', 'noKey']);
  });

  // Not a channel call in any of these: the fakes answer for the system.
  setUpAll(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));
}
