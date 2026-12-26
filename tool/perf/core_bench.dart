// How long the core (native/core) takes over what the app asks of it, as the app asks: writing the request, the
// answer, and reading it. Made-up data of the sizes a busy account has. The middle of many goes, in microseconds.
//
//   dart build cli --target=tool/perf/core_bench.dart --output=build/core_bench
//   build/core_bench/bundle/bin/core_bench [part of a name]
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

/// An app with 250 chats of 200 messages in another network, all of which it hands over to be searched.
class _Chats implements core.Host {
  _Chats(this._line);
  final String Function() _line;
  late final running = core.Core(this);
  late final _answers = running.searchAnswer().asBroadcastStream();
  int _asked = 0;

  /// The answer once all of it was gone through.
  Future<core.SearchAnswer> find(String typed) {
    final number = ++_asked;
    final found = _answers.firstWhere((it) => it.ask == number && it.whole);
    final spec = (text: typed, filters: const <core.SearchFilter>[], kind: core.SearchKind.all, deep: false, scope: null);
    running.searchAsk(number, (spec: spec, only: null, picking: null, needle: '', trying: null, again: false, rows: const [])).ignore();
    return found;
  }

  late final _places = [
    for (var i = 0; i < 250; i++)
      (
        name: '$i', title: _line(), chat: null, room: null, me: '', seed: '', network: 'telegram', networkName: 'Telegram', account: 'me',
        isConversation: false, isGroup: true, group: null, people: const <core.SearchPerson>[], tag: null, readTo: 0, unread: false,
        isApart: false, isAside: false,
      ),
  ];
  late final _said = [
    for (final it in _places)
      (
        place: it.name,
        messages: [
          for (var i = 0; i < 200; i++)
            (key: '$i', at: i, who: '${i % 20}', name: 'Someone ${i % 20}', text: _line(), files: const <String>[], hasImage: false, unread: false, isApart: false, isFile: false),
        ],
      ),
  ];

  @override
  Future<bool> searchFill({required bool anew, required bool deep, String? scope, required bool files}) async {
    await running.searchPlaces(you: 'You', blocked: const [], places: _places);
    for (var at = 0; at < _said.length; at += 10) {
      await running.searchHand(_said.sublist(at, at + 10));
    }
    return true;
  }

  /// Nothing else is asked here.
  @override
  dynamic noSuchMethod(Invocation asked) => throw UnsupportedError('${asked.memberName}');
}

const _words = ['harbor', 'invoice', 'lunch', 'train', 'maybe', 'the', 'and', 'tomorrow', 'photos', 'résumé', 'ok', 'really'];

Future<void> main(List<String> args) async {
  final chance = Random(7), folder = Directory.systemTemp.createTempSync('core_bench');
  Uint8List noise(int length) => Uint8List.fromList([for (var i = 0; i < length; i++) chance.nextInt(256)]);
  String line(int words) => [for (var i = 0; i < words; i++) _words[chance.nextInt(_words.length)]].join(' ');
  String file(String name, List<int> bytes) => (File('${folder.path}/$name')..writeAsBytesSync(bytes)).path;

  // Goes on for half a second, and says the middle.
  Future<void> time(String what, Object? Function() go) async {
    if (args.isNotEmpty && !what.contains(args.first)) return;
    final took = <int>[], whole = Stopwatch()..start(), one = Stopwatch();
    while (took.length < 5 || (whole.elapsedMilliseconds < 500 && took.length < 20000)) {
      one
        ..reset()
        ..start();
      final said = go();
      if (said is Future) await said;
      took.add(one.elapsedTicks);
    }
    took.sort();
    final middle = took[took.length ~/ 2] * 1e6 / one.frequency;
    stdout.writeln('${middle.toStringAsFixed(middle < 100 ? 2 : 0).padLeft(12)} µs  $what');
  }

  final tiny = file('tiny', [1]);
  await time('a call that does next to nothing, at once', () => core.oldestFirst(const []));
  await time('a call that does next to nothing, on the core\'s thread', () => core.checksum(path: tiny, most: 1));

  final times = [for (var i = 0; i < 50000; i++) chance.nextInt(1 << 40)];
  await time('50,000 dates put in order', () => core.oldestFirst(times));

  final marks = [
    for (var i = 0; i < 10000; i++)
      (at: i * 90000, turn: i % 3 == 0, mine: i.isEven, asks: i % 11 == 0, day: i % 300 == 0, bookmark: i % 997 == 0, fold: 0),
  ];
  final words = [for (var i = 0; i < 405; i++) [for (var j = 0; j < 8; j++) chance.nextInt(300)]];
  const rules = (fewest: 6, most: 60, reach: 400, turns: false);
  await time('a chat of 10,000 messages cut into topics', () => core.topicSections(rules: rules, marks: marks, words: words));
  final week = [for (var i = 0; i < 2000; i++) (text: line(14), room: 900)];
  await time('2,000 lines cut for a summary', () => core.recapPieces(week));

  final rows = [for (var i = 0; i < 1000; i++) (group: i % 4, at: i, title: line(3), text: line(14), about: line(2))];
  await time('1,000 rows searched for two words', () => core.searchRows(rows: rows, matching: core.Matching.ranked, query: 'harbor train', words: ['harbor', 'train'], limit: 60));
  final chats = _Chats(() => line(12))..running.searchBegin('me', const []).ignore();
  await time('50,000 messages handed over, and two words found in them', () async {
    await chats.running.searchEnd();
    return chats.find('harbor train');
  });
  await time('50,000 messages searched for two words', () => chats.find('harbor train'));

  final picture = Uint8List(2048 * 2048 * 4);
  for (var i = 0; i < picture.length; i++) {
    picture[i] = i % 4 == 3 ? 255 : (i >> 6) ^ (i >> 14);
  }
  final photo = (await core.jpegWhole(rgba: picture, width: 2048, height: 2048, quality: 85))!;
  await time('a small picture of a photo of 2048 × 2048', () => core.thumbnail(photo, 320));
  await time('a photo of 2048 × 2048 written as a JPEG', () => core.jpegWhole(rgba: picture, width: 2048, height: 2048, quality: 85));
  await time('a profile picture at its three sizes', () => core.profileSizes(Uint8List.sublistView(picture, 0, 800 * 800 * 4), 800));

  const piece = 4 << 20;
  final bytes = noise(piece), path = file('piece', bytes);
  final space = (key: noise(32), prefix: noise(8), id: 'ab', size: piece, chunk: piece);
  final sealed = (await core.sealPiece(file: space, path: path, first: 0, count: 1))!;
  await time('4 MiB of a file sealed, with its checksum', () => core.sealPiece(file: space, path: path, first: 0, count: 1));
  await time('4 MiB of a file opened', () => core.openChunks(file: space, first: 0, sealed: sealed.bytes));
  await time('4 MiB of a file, its checksum', () => core.checksum(path: path, most: piece));

  final own = core.newKey(), peer = core.publicKey(core.newKey())!, short = noise(300), long = noise(64 << 10), key = noise(32), tag = noise(16);
  final signature = core.sign(own, short)!, by = core.publicKey(own)!;
  await time('a new key', core.newKey);
  await time('a key agreed on with someone', () => core.agree(own, peer));
  await time('300 bytes signed', () => core.sign(own, short));
  await time('a signature checked', () => core.verify(by: by, message: short, signature: signature));
  await time('256 signatures checked', () => core.verifyAll([for (var i = 0; i < 256; i++) (by: by, message: short, signature: signature)]));
  for (final (what, clear) in [('300 bytes', short), ('64 KiB', long)]) {
    final sealed = core.seal(key: key, bound: tag, clear: clear);
    await time('$what, their checksum', () => core.sha256(clear));
    await time('$what sealed', () => core.seal(key: key, bound: tag, clear: clear));
    await time('$what opened', () => core.unseal(key: key, bound: tag, sealed: sealed));
  }
  final kemSeed = noise(64), kem = core.kemPublic(kemSeed), wrapped = core.kemWrap(kem)!;
  await time('a post-quantum key', () => core.kemPublic(kemSeed));
  await time('a secret wrapped for it', () => core.kemWrap(kem));
  await time('and unwrapped', () => core.kemUnwrap(kemSeed, wrapped.sent));
  final readers = [for (var i = 0; i < 3; i++) (device: noise(16), prekey: noise(4), key: core.publicKey(core.newKey())!, kem: core.kemPublic(noise(64)))];
  Uint8List? packet() => core.packetSeal(from: noise(16), to: noise(16), pair: key, clear: short, readers: readers, bound: true);
  await time('a message sealed for three devices, post-quantum', packet);
  final inboxes = [for (var i = 0; i < 1000; i++) (key: peer, kem: kem, about: 'someone')];
  await time('a circle\'s key put in 1,000 boxes', () => core.boxAll(circle: key, key: key, inboxes: inboxes));
  await time('the seed of twelve words', () => core.wordsSeed('legal winner thank year wave sausage worth useful legal winner thank yellow', ''));
  await time('a password stretched, 64 MiB three times', () => core.argon2id(password: short, salt: tag, memory: 64 << 10, passes: 3, lanes: 1));

  final voice = file('voice', noise(48000 * 2 * 60 * 10)), wav = '${folder.path}/wav';
  await time('ten minutes of a voice, its waveform', () => core.waveform(path: voice, header: 0, step: 4800));
  await time('ten minutes of a voice, as a WAV', () => core.voiceWav(raw: voice, rate: 48000, channels: 1, wav: wav));
  await time('three voices of ten minutes mixed', () => core.mixVoices(voices: [for (var i = 0; i < 3; i++) (path: voice, gains: const [], alone: null)], header: 0, out: '${folder.path}/mix'));

  await chats.running.end();
  folder.deleteSync(recursive: true);
}
