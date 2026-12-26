import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/api/seal.dart';
import 'package:ghost_messaging/circles/blend.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/invite_word.dart';
import 'package:ghost_messaging/desktop/link/crypto.dart';
import 'package:ghost_messaging/files/deal_link.dart';
import 'package:ghost_messaging/files/drive.dart';
import 'package:ghost_messaging/invites/invite_seal.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/hub_pass.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/eth_tx.dart';
import 'package:ghost_messaging/wallet/wc/wc_crypto.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/account_crypto.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/file_seal.dart';
import 'package:uplink_crypto/forward_secrecy.dart';
import 'package:uplink_crypto/signer.dart';

import 'chunk_seal.dart';

/// Everything the app seals, signs or works a key out for, made once from the same keys ([recordForms]), and read back
/// ([checkForms]). What one version of the app made another has to open, so native/core/vectors/seals_v1.json keeps what
/// 0.16.6 made, when all of it was still worked out in Dart.
///
/// Where the same thing is made each time ([_same]) the two have to be equal. Where chance is in it, it has to open.
Uint8List _key(String name) => NetCrypto.sha256(utf8.encode('sealed forms: $name'));
Uint8List _utf8(String s) => Uint8List.fromList(utf8.encode(s));

const _words = 'legal winner thank year wave sausage worth useful legal winner thank yellow';
const _clear = 'Tea at four? 🫖 "quoted" \\ and a line\nbreak';
const _device = '00112233445566778899aabbccddeeff', _other = 'ffeeddccbbaa99887766554433221100', _third = '0123456789abcdef0123456789abcdef';
const _seed = 'a0a1a2a3a4a5a6a7a8a9aaabacadaeafb0b1b2b3b4b5b6b7b8b9babbbcbdbebf';
final _at = DateTime.utc(2026, 12, 25, 12);

final NetKeys _me = NetKeys.fromScalar(_key('me')), _them = NetKeys.fromScalar(_key('them'));
final Uint8List _kem = Uint8List.fromList([..._key('d'), ..._key('z')]);
final Uint8List _pair = NetCrypto.conversationKey(_me, _them.public)!;

/// What is the same each time it is made.
Future<Map<String, Object?>> _same() async {
  final seed = AccountCrypto.seedOf(_words.split(' '));
  final eth = AccountCrypto.derive(seed, AccountCrypto.ethPath);
  final address = AccountCrypto.addressOf(AccountCrypto.publicOf(eth));
  final desk = NetKeys.fromScalar(_key('desk')), phone = NetKeys.fromScalar(_key('phone'));
  final link = DeskCrypto.pairKey(desk, phone.public, _key('secret').sublist(0, 16))!;
  final session = DeskCrypto.sessionKeys(link, _key('n1').sublist(0, 16), _key('n2').sublist(0, 16), desk, phone.public)!;
  final tx = Eip1559Tx(chainId: 10143, nonce: BigInt.from(7), maxPriorityFeePerGas: BigInt.from(2000000000), maxFeePerGas: BigInt.from(52000000000), gasLimit: BigInt.from(21000), to: address, value: BigInt.parse('1234500000000000000'), data: utf8.encode('hi'));
  final api = ApiSeal(_key('api'));
  final channel = DeskChannel(sendKey: session.desk, receiveKey: session.phone);
  String hex(List<int> b) => NetCrypto.hex(b);
  return {
    'public': hex(_me.public),
    'id': _me.id,
    'agree': hex(NetCrypto.agree(_me, _them.public)!),
    'agree with no key': NetCrypto.agree(_me, Uint8List.fromList([2, ...List.filled(32, 0xff)])),
    'conversation key': hex(_pair),
    'net key': hex(NetCrypto.netKey(_pair)),
    'directed key': hex(NetCrypto.directedKey(_pair, from: _me.id, to: _them.id)),
    'hkdf': hex(NetCrypto.hkdf(salt: _key('salt'), ikm: _key('ikm'), info: utf8.encode('info'))),
    'hmac': hex(NetCrypto.hmac(_key('long').followedBy(_key('er')).followedBy(_key('than')).toList(), _utf8(_clear))),
    'signature': hex(NetCrypto.sign(_me, _utf8(_clear))),
    'signature over nothing': hex(NetCrypto.sign(_them, const [])),
    'words': AccountCrypto.wordsOf(_key('words').sublist(0, 16)).join(' '),
    'seed': hex(seed),
    'seed with a passphrase': hex(AccountCrypto.seedOf(_words.split(' '), passphrase: 'TREZOR')),
    'address': address,
    'chain key': hex(eth),
    'chain signature': hex(AccountCrypto.sign(eth, _utf8(_clear))),
    'identity': hex(AccountCrypto.identityOf(seed).scalar),
    'seed seal key': hex(AccountCrypto.seedSealKey(seed)),
    'curl key': hex(Me.curlKeyOf(_words.split(' '))),
    'mine key': hex(Me.mineKeyOf(_words.split(' '))),
    'bind proof': hex(AccountCrypto.bindProof(_me, address)),
    'password key': hex(await AccountCrypto.passwordKey('correct horse', _key('salt').sublist(0, 16), memoryKiB: 256, passes: 2)),
    'password proof': PasswordKey(_key('password'), _key('salt')).verifier,
    'drive': [Drive.seedOf(_key('mine')), hex(Drive.keysOf(_seed).public)],
    'hub pass': hex(await HubPass.keyOf('open sesame', 'k1')),
    'invite word': [inviteWordHash('blue-otter-42'), hex(await inviteWordKey('blue-otter-42'))],
    'invite': hex(await sealKey('+15551234567', _key('salt').sublist(0, 16))),
    'desk': [hex(desk.public), hex(link), hex(session.desk), hex(session.phone), hex(session.next), DeskCrypto.code(link), DeskCrypto.id(link), DeskCrypto.relayChannel(link), DeskCrypto.relayToken(link)],
    'desk frames': [hex(channel.seal(_clear)), hex(channel.seal(''))],
    'api': [api.channel, api.token, hex(api.key)],
    'ml-kem': [hex(NetCrypto.sha256(core.kemPublic(_kem)))],
    'keccak': hex(keccak256(_utf8(_clear))),
    'transaction': hexOf(tx.signedWith(eth)),
    'wallet key': hex(WcCrypto.deriveSymKey(_key('x1'), _key('x2'))),
    'wallet envelope': WcCrypto.seal(_key('topic'), _clear, nonce: _key('nonce').sublist(0, 12)),
    'files': [hex(FileSeal.filesKey(_seed)), FileSeal.filesRoom(_seed), FileSeal.filesToken(_seed)],
    'file chunk': hex(sealChunk(_key('file'), _key('prefix').sublist(0, 8), _device, 3, true, _utf8(_clear))),
  };
}

final _stores = <String, MemoryFsStore>{};
ForwardSecrecy _secrecy(String device, Map<String, Object?> kept) => ForwardSecrecy(device: device, secrets: _stores[device] = MemoryFsStore()..kept[ForwardSecrecy.secretsName] = kept[device] as String, plain: MemoryFsStore(), now: () => _at);

Circle _circle(Map<String, Object?> j) => Circle.fromJson(j['circle'] as Map<String, dynamic>)!;

/// Everything, made now.
Future<Map<String, Object?>> recordForms() async {
  final secrets = <String, Object?>{};
  final bundles = <FsBundle>[];
  for (final device in [_device, _other, _third]) {
    final store = MemoryFsStore();
    final fs = ForwardSecrecy(device: device, secrets: store, plain: MemoryFsStore(), now: () => _at);
    await fs.load();
    await fs.refresh();
    bundles.add(fs.bundle!);
    secrets[device] = store.kept[ForwardSecrecy.secretsName];
  }
  Uint8List packet(int devices, {bool pq = false, bool bound = false}) =>
      ForwardSecrecy.seal(from: _me.id, to: _them.id, pairKey: _pair, clear: _utf8(_clear), targets: bundles.take(devices).toList(), pq: pq, bound: bound);

  final circles = Circles.forTest(signer: KeysSigner(_me));
  final circle = (await circles.make(name: 'Book club'))!;
  final mine = CircleKeys.fresh(device: _device), kept = MemoryFsStore();
  final theirs = CircleKeys(secrets: kept, device: _other);
  await theirs.load();
  Future<List<Map<String, Object?>>?> newKey({required bool pq}) async {
    CircleKeys.postQuantum = pq;
    final inbox = CircleKeys.inboxOf(circle.seed, _them.id, await theirs.inboxSaid(circle.seed, KeysSigner(_them)))!;
    return mine.rotate(circle, KeysSigner(_me), [inbox]);
  }

  final circleKeys = [await newKey(pq: false), await newKey(pq: true)];
  final seed = AccountCrypto.seedOf(_words.split(' '));
  final backup = AccountBackup(words: _words.split(' '), identity: NetCrypto.hex(_me.scalar), username: 'maya', displayName: 'Maya 🌙', at: _at);
  final password = PasswordKey(await AccountCrypto.passwordKey('correct horse', _key('salt').sublist(0, 16), memoryKiB: 256, passes: 2), _key('salt').sublist(0, 16), memoryKiB: 256, passes: 2);
  final wrapped = core.kemWrap(core.kemPublic(_kem))!;
  return {
    'same': await _same(),
    'sealed': NetCrypto.hex(NetCrypto.seal(_pair, _utf8(_clear))),
    'sealed, nothing in it': NetCrypto.hex(NetCrypto.seal(_pair, const [])),
    'sealed one way': NetCrypto.hex(NetCrypto.sealFrom(_pair, _utf8(_clear), from: _me.id, to: _them.id)),
    'prekeys': secrets,
    'packets': {
      'for one': NetCrypto.hex(packet(1)),
      'for three': NetCrypto.hex(packet(3)),
      'post-quantum': NetCrypto.hex(packet(3, pq: true)),
      'post-quantum, bound': NetCrypto.hex(packet(3, pq: true, bound: true)),
    },
    'circle': jsonDecode(jsonEncode(circle.toJson())),
    'circle inbox': kept.kept.values.single,
    'circle keys': circleKeys,
    'circle words': base64Encode(mine.seal(circle.seed, circle.key, 'circle', _utf8(_clear))!),
    'blend box': BlendRoster.box(_seed, 4, NetCrypto.hex(_key('guest')), _key('blend')),
    'backup by password': AccountCrypto.sealWithPasswordKey(backup, password, '0xAbC0000000000000000000000000000000000001'),
    'backup by words': AccountCrypto.sealWithSeed(backup, seed, '0xAbC0000000000000000000000000000000000001'),
    'invite word': await sealInviteWord('blue-otter-42', circle.link),
    'invite': await sealInvite('+15551234567', const WaitingInvite(kind: 'circle', link: 'https://satellite.im/join/#abc', name: 'Book club', by: 'Maya')),
    'deal': [dealSeal(_key('deal'), _utf8(_clear)), dealSeal(_key('deal'), _utf8(_clear), view: true)],
    'at rest': NetCrypto.hex(DeskCrypto.sealAtRest(_key('rest'), _utf8(_clear))),
    'api': NetCrypto.hex(ApiSeal(_key('api')).seal(_utf8(_clear))),
    'ml-kem': [base64Encode(wrapped.sent), NetCrypto.hex(wrapped.secret)],
  };
}

/// Whether everything in [made] opens, and is what is made now where that is the same each time.
Future<void> checkForms(Map<String, Object?> made) async {
  final now = await _same();
  final then = made['same'] as Map;
  for (final name in now.keys) {
    expect(now[name], then[name], reason: name);
  }
  expect(then.length, now.length);

  void opens(String name, List<int>? clear, [String want = _clear]) => expect(clear == null ? null : utf8.decode(clear), want, reason: name);
  Uint8List hex(String name) => NetCrypto.unhex(made[name] as String);
  opens('sealed', NetCrypto.open(_pair, hex('sealed')));
  opens('sealed, nothing in it', NetCrypto.open(_pair, hex('sealed, nothing in it')), '');
  opens('sealed one way', NetCrypto.openFrom(_pair, hex('sealed one way'), from: _me.id, to: _them.id));
  expect(NetCrypto.openFrom(_pair, hex('sealed one way'), from: _them.id, to: _me.id), isNull);
  expect(NetCrypto.open(_pair, hex('sealed')..[20] ^= 1), isNull);

  final prekeys = (made['prekeys'] as Map).cast<String, Object?>();
  for (final MapEntry(key: String name, value: Object? packet) in (made['packets'] as Map).cast<String, Object?>().entries) {
    final bytes = NetCrypto.unhex(packet as String);
    for (final device in name == 'for one' ? [_device] : [_device, _other, _third]) {
      final fs = _secrecy(device, prekeys);
      await fs.load();
      FsOpened open(Uint8List b) => fs.open(from: _me.id, to: _them.id, pairKey: _pair, payload: b);
      final changed = open(Uint8List.fromList(bytes)..[bytes.length - 1] ^= 1);
      expect(changed.result, FsResult.bad, reason: '$name, changed');
      final opened = open(bytes);
      expect(opened.result, FsResult.opened, reason: '$name, on $device');
      opens(name, opened.clear);
      expect((open(bytes)).result, FsResult.replay, reason: '$name, again');
      fs.close().ignore();
    }
  }

  final circle = _circle(made);
  final keys = CircleKeys(secrets: MemoryFsStore()..kept[CircleKeys.secretsName] = made['circle inbox'] as String, device: _other);
  await keys.load();
  for (final said in made['circle keys'] as List) {
    for (final m in said as List) {
      expect(keys.take(circle, _them.id, m as Map), isTrue, reason: 'a circle\'s key');
    }
  }
  opens('circle words', keys.open(circle.seed, circle.key, 'circle', base64Decode(made['circle words'] as String)).clear);
  expect(BlendRoster.unbox(_seed, 4, NetCrypto.hex(_key('guest')), made['blend box'] as String), _key('blend'));

  const address = '0xAbC0000000000000000000000000000000000001';
  PasswordKey.leastMemoryKiB = 8;
  PasswordKey.leastPasses = 1;
  final byPassword = await AccountCrypto.openWithPassword(made['backup by password'] as String, 'correct horse', address);
  final byWords = AccountCrypto.openWithSeed(made['backup by words'] as String, AccountCrypto.seedOf(_words.split(' ')), address);
  for (final b in [byPassword, byWords]) {
    expect((b?.words.join(' '), b?.identity, b?.displayName), (_words, NetCrypto.hex(_me.scalar), 'Maya 🌙'));
  }
  expect(await AccountCrypto.openWithPassword(made['backup by password'] as String, 'correct hors', address), isNull);
  expect(await openInviteWord('blue-otter-42', made['invite word'] as String), circle.link);
  expect((await openInvite('+15551234567', made['invite'] as String))?.name, 'Book club');
  final [deal as String, view as String] = made['deal'] as List;
  opens('deal', dealOpen(_key('deal'), deal));
  opens('deal, seen', dealOpen(_key('deal'), view, view: true));
  opens('at rest', DeskCrypto.openAtRest(_key('rest'), hex('at rest')));
  opens('api', ApiSeal(_key('api')).open(hex('api')));
  final [sent as String, secret as String] = made['ml-kem'] as List;
  expect(NetCrypto.hex(core.kemUnwrap(_kem, base64Decode(sent))!), secret);
  expect(NetCrypto.verify(_me.public, _utf8(_clear), NetCrypto.unhex(then['signature'] as String)), isTrue);
  expect(NetCrypto.verify(_them.public, _utf8(_clear), NetCrypto.unhex(then['signature'] as String)), isFalse);
  expect(AccountCrypto.signer(_utf8(_clear), NetCrypto.unhex(then['chain signature'] as String)), then['address']);
  expect(WcCrypto.open(then['wallet envelope'] as String, symKey: _key('topic')), _clear);
}
