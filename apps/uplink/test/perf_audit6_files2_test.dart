// A loaded machine takes its time over some hundreds of signatures and a thousand pictures.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_http.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/files/kept_log.dart';
import 'package:ghost_messaging/inbox/kept_writer.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/file_seal.dart';
import 'package:ghost_messaging/net/file_seal_async.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, NetSigner;
import 'package:ghost_messaging/ui/common/skeleton.dart' show SkeletonPicture;
import 'package:ghost_messaging/ui/files_space/files_screen.dart';
import 'package:ghost_messaging/ui/space_chat_files.dart' show autoFetchMost;
import 'package:ghost_messaging/voice/seal_check.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:image/image.dart' as img;

import 'support/list_harness.dart';
import 'support/open_space_fakes.dart';

/// What one new entry costs a Files space, and what reading a space's list costs a browser (the sixth performance
/// audit, batch "files2"). Each number is printed as `PERF|<finding>|<what>|<number>|<unit>`.
void _perf(String finding, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$n|$unit');
}

const _space = VoiceChannel(seed: '6262626262626262626262626262626262626262626262626262626262626262', name: 'Photos', kind: SpaceKind.files);
final _room = FileSeal.filesRoom(_space.seed);
final _maya = KeysSigner(NetKeys.generate()), _sam = KeysSigner(NetKeys.generate());

/// The files relay, as far as one space needs it: a log that already had [start] entries (whoever has read them asks for
/// none of them), and takes what is added.
class _Relay implements FilesHttp {
  int start = 0;
  String last = '';
  final _ops = <Map<String, Object?>>[];
  int get seq => start + _ops.length;
  FilesInfo get info => FilesInfo(seq: seq, used: seq * 1000, quota: 1 << 30, files: seq, cas: true);

  /// [op] signed by [who] and sealed, right after what is there.
  Future<void> add(KeysSigner who, Map<String, Object?> op) async =>
      put(who.id, FileOp.seal(FileSeal.filesKey(_space.seed), await FileOp.sign(op, space: _room, prev: seq, prevHash: last, rv: 0, publicKey: who.publicKey, sign: who.sign)));

  /// [sealed], whatever it is, said to be [by]'s.
  void put(String by, Uint8List sealed) {
    _ops.add({'s': seq + 1, 'by': by, 'at': 1700000000000 + seq, 'o': base64Encode(sealed), 'c': 1});
    last = FileOp.sealedHash(sealed);
  }

  @override
  Future<FilesAnswer> send(String method, Uri url, Map<String, String> headers, List<int>? body) async {
    Object said = info.toJson();
    if (method == 'POST' && url.path.endsWith('/log')) {
      // Right after the entry it names, or not at all.
      if (int.parse(url.queryParameters['after']!) != seq) return (status: 409, body: Stream<List<int>>.value(utf8.encode(jsonEncode({'err': 'moved on', 'seq': seq}))));
      put(NetCrypto.idOf(base64Decode(headers['x-ghost-key']!)), Uint8List.fromList(body!));
      said = {'seq': seq};
    } else if (url.path.endsWith('/log')) {
      final after = int.parse(url.queryParameters['after'] ?? '0');
      said = {'seq': seq, 'ops': [for (final o in _ops) if ((o['s'] as int) > after) o], 'info': said};
    }
    return (status: 200, body: Stream<List<int>>.value(utf8.encode(jsonEncode(said))));
  }

  @override
  void close({bool force = false}) {}
}

final _random = Random(62);
Uint8List _bytes(int n) => Uint8List.fromList(List.generate(n, (_) => _random.nextInt(256)));

/// A photo's small picture is 13.4 KB of PNG on average (the audit's count over the photos macOS ships): as many bytes,
/// no two alike.
final Uint8List _photo = _bytes(13400);
Uint8List _small(int n) => Uint8List.fromList(_photo)..buffer.asByteData().setUint32(0, n);

/// The [n]th picture of a space, too big to be brought down by itself as it is drawn.
SpaceFile _picture(int n, {Uint8List? thumb, String by = 'maya'}) => SpaceFile(
    id: n.toRadixString(16).padLeft(32, '0'), name: 'Photo $n.jpg', size: autoFetchMost + n, mime: 'image/jpeg', sha: 'ab' * 32, key: _bytes(32), prefix: _bytes(8),
    by: by, byName: 'Maya', at: 1700000000000 + n * 60000, thumb: thumb ?? _small(n), width: 4032, height: 3024);

/// All a list says, to hold two readings to each other: each file with everything it has, in their order; the folders
/// and what each holds; the roster it was read under.
String _said(FilesList l) => jsonEncode([
      [for (final f in l.files.values) {...f.toJson(), 'by': f.by, 'verified': f.verified}],
      [for (final p in l.folders) '$p ${l.countsUnder(p)}'],
      l.rosterVersion,
      l.bytes,
    ]);

/// Everyone but [banned] may add and make folders; [mods] may change anyone's.
class _Rules implements FilesRules {
  const _Rules({this.mods = const {}, this.banned = const {}});
  final Set<String> mods, banned;
  @override
  bool mayAdd(String by) => !banned.contains(by);
  @override
  bool mayChange(String by, SpaceFile file) => !banned.contains(by) && (by == file.by || mods.contains(by));
  @override
  bool mayFolder(String by) => !banned.contains(by);
}

BelievedRoster? _roster(Object? j, BelievedRoster? previous) => j is Map && j['v'] is int
    ? (version: j['v'] as int, rules: _Rules(mods: {...(j['mods'] as List).cast<String>()}, banned: {...(j['banned'] as List).cast<String>()}), held: null)
    : null;

/// Signs as [who], with [meanwhile] let through first: Safari's signing gives way to whatever else comes, as a phone's
/// keystore does.
class _GivesWay implements NetSigner {
  _GivesWay(this.who, this.meanwhile);
  final KeysSigner who;
  final Future<void> Function(String words) meanwhile;
  @override
  String get id => who.id;
  @override
  Uint8List get publicKey => who.publicKey;
  @override
  Future<Uint8List> sign(List<int> message) async {
    await meanwhile(utf8.decode(message));
    return who.sign(message);
  }
}

/// A disk on which a tail is there to be asked for, and gone or shut as it is read.
final class _TailGone extends IOOverrides {
  @override
  File createFile(String path) => path.endsWith('.tail') ? _Gone(path) : super.createFile(path);
}

class _Gone extends Fake implements File {
  _Gone(this.path);
  @override
  final String path;
  @override
  bool existsSync() => true;
  @override
  Uint8List readAsBytesSync() => throw FileSystemException('Cannot open file', path);
}

void main() {
  late Directory dir;
  late _Relay relay;
  late FilesStore store;
  final stores = <FilesStore>[];

  /// The store of a device whose folder is [dir], or of a page in a [browser], which keeps nothing.
  FilesStore device({bool browser = false, NetSigner? as}) {
    final s = FilesStore.forTest(base: Uri.parse('https://files.test/files'), signer: as ?? _maya, data: dir, http: () => relay, browser: browser);
    stores.add(s);
    return s;
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('uplink-perf-files2');
    relay = _Relay();
    store = device();
  });

  tearDown(() async {
    for (final s in stores) {
      // What a test that failed left under way ends with nothing: its clock has stopped.
      await s.clear().timeout(const Duration(seconds: 20), onTimeout: () {});
    }
    stores.clear();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// [files] added one after another, each entry signed, all of them read and kept by this device, and nothing newer on
  /// the relay.
  void keep(List<SpaceFile> files) {
    final hashes = [for (final _ in files) NetCrypto.hex(_bytes(16))];
    final log = [
      for (final (i, f) in files.indexed)
        {
          's': i + 1,
          'by': _maya.id,
          'at': f.at,
          'op': {
            ...FileOp.add(f),
            'g': {'sp': _room, 'pr': i, 'rv': 0, 'k': NetCrypto.hex(_maya.publicKey), 'ph': i == 0 ? '' : hashes[i - 1]},
            'gs': base64Encode(_bytes(64)),
          },
          'tr': 's',
          'rv': 0,
          'sh': hashes[i],
          'c': 1,
        },
    ];
    relay
      ..start = files.length
      ..last = hashes.last;
    File('${dir.path}/spaces/$_room.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'seq': files.length, 'log': log, 'sa': 0, 'info': relay.info.toJson()}));
  }

  /// How many of the files in [before] have another small picture in [after] than the very one they had.
  int madeAgain(Map<String, SpaceFile> before, Map<String, SpaceFile> after) => before.values.where((f) => !identical(f.thumb, after[f.id]!.thumb)).length;

  test('files22: a space of 1,000 pictures, opened, and fifty more coming one at a time', () async {
    keep([for (var i = 1; i <= 1000; i++) _picture(i)]);
    SpaceFile.reads = 0;
    final s = store.of(_space);
    _perf('files22', 'entries read into files as a kept list of 1,000 pictures is opened', SpaceFile.reads, 'entries');
    expect(SpaceFile.reads, 1000);
    expect(s.files.length, 1000);

    var pictures = 0, reads = 0;
    for (var i = 1; i <= 50; i++) {
      final had = s.files;
      await relay.add(_sam, FileOp.add(_picture(1000 + i)));
      SpaceFile.reads = 0;
      await s.refresh();
      expect(s.files.length, 1000 + i);
      reads += SpaceFile.reads;
      final again = madeAgain(had, s.files);
      pictures += again;
      if (i == 1) {
        _perf('files22', 'entries read into files as one more comes to a space of 1,000 pictures', SpaceFile.reads, 'entries');
        _perf('files22', 'small pictures made again as one more comes to a space of 1,000 pictures', again, 'pictures');
        expect((SpaceFile.reads, again), (1, 0));
      }
    }
    _perf('files22', 'entries read into files as fifty more come one at a time to a space of 1,000 pictures', reads, 'entries');
    _perf('files22', 'small pictures made again as fifty more come one at a time to a space of 1,000 pictures', pictures, 'pictures');
    expect((reads, pictures), (50, 0));

    final times = <int>[];
    for (var i = 0; i < 21; i++) {
      final clock = Stopwatch()..start();
      FilesList.read(s.log, const OwnerRules(null));
      times.add(clock.elapsedMicroseconds);
    }
    _perf('files22', 'the list of 1,050 pictures read once more, on the thread that draws, median of 21 (a noisy timing)', (times..sort())[10] / 1000, 'ms');
  });

  test('files21: twenty pictures added one at a time to a space of 300, each written as it comes', () async {
    keep([for (var i = 1; i < 300; i++) _picture(i)]);
    final s = store.of(_space);
    var pictures = 0;
    // The first of these makes three hundred, and is not counted.
    for (var i = 0; i <= 20; i++) {
      final had = s.files, written = KeptWriter.written;
      await relay.add(_sam, FileOp.add(_picture(300 + i)));
      await s.refresh();
      pictures += madeAgain(had, s.files);
      // The list is written a moment after it changes, by another isolate.
      for (var k = 0; k < 1000 && KeptWriter.written == written; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(KeptWriter.written, greaterThan(written));
      if (i == 0) SpaceFile.reads = KeptWriter.written = pictures = 0;
    }
    _perf('files21', 'entries read into files as 20 pictures are added one at a time to a space of 300', SpaceFile.reads, 'entries');
    _perf('files21', 'small pictures made again as 20 are added one at a time to a space of 300', pictures, 'pictures');
    expect((SpaceFile.reads, pictures), (20, 0));
    _perf('files21', 'the kept list written as 20 pictures are added one at a time to a space of 300', KeptWriter.written, 'characters');
    expect(KeptWriter.written, lessThan(400000));
    final again = device().of(_space);
    expect(again.seq, 320);
    expect(_said(FilesList.read(again.log, const OwnerRules(null))), _said(FilesList.read(s.log, const OwnerRules(null))));
  });

  group('files21: what comes to a long list is kept in a tail beside it', () {
    File whole() => File('${dir.path}/spaces/$_room.json');
    File tail() => File('${dir.path}/spaces/$_room.tail');
    List<String> entries(FilesSpace s) => [for (final e in s.log) jsonEncode(e.toJson())];

    /// [op] added to the space by someone else, read by [s], and written here and now.
    Future<void> comes(FilesSpace s, Map<String, Object?> op) async {
      await relay.add(_sam, op);
      await s.refresh();
      s.flushKept();
    }

    /// Five pictures kept by a build from before, long enough for a tail: what comes next has all six written, and then
    /// come [more], a line each.
    Future<FilesSpace> space(int more) async {
      keep([for (var i = 1; i <= 5; i++) _picture(i)]);
      final s = store.of(_space);
      await comes(s, FileOp.folder('Trips'));
      expect(tail().existsSync(), isFalse);
      final written = whole().readAsStringSync();
      for (var i = 0; i < more; i++) {
        await comes(s, FileOp.rename(_picture(1 + i % 5).id, 'Caf\u00e9 $i \u{1F33F}.jpg'));
      }
      expect((whole().readAsStringSync() == written, s.log.length, entries(device().of(_space)).join() == entries(s).join()), (true, 6 + more, true));
      return s;
    }

    test('a line cut short anywhere: the log is read up to some entry, and the relay hands over the rest', () async {
      final s = await space(4), all = entries(s), written = whole().readAsStringSync(), lines = tail().readAsBytesSync();
      final ends = [for (var i = 1; i < lines.length; i++) if (lines[i] == 10 && lines[i - 1] != 10) i];
      expect((all.length, ends.length), (10, 4));
      for (var n = 0; n <= lines.length; n++) {
        // Where a line ends, and here and there in it.
        final near = ends.any((e) => (n - e).abs() < 3);
        if (!near && n % 13 != 0) continue;
        whole().writeAsStringSync(written);
        tail().writeAsBytesSync(lines.sublist(0, n));
        final again = device().of(_space);
        expect(entries(again), all.take(6 + ends.where((e) => n >= e).length), reason: 'cut at $n');
        if (!near && n % 65 != 0) continue;
        await again.refresh();
        again.flushKept();
        expect(entries(again), all);
        expect(entries(device().of(_space)), all, reason: 'cut at $n, and written again');
      }
    });

    test('a line that landed, but was taken for one that failed and written once more: each entry is read once', () async {
      final s = await space(2), before = tail().readAsBytesSync();
      await relay.add(_sam, FileOp.add(_picture(6)));
      await comes(s, FileOp.delete(_picture(6).id));
      final all = entries(s), line = tail().readAsBytesSync().sublist(before.length);
      expect((all.length, s.files.length), (10, 5));
      // What had landed of it before the disk refused: nothing, some, all but the line's end, or all of it.
      for (final n in [0, 1, line.length ~/ 2, line.length - 2, line.length - 1, line.length]) {
        tail().writeAsBytesSync([...before, ...line.take(n), ...line]);
        final again = device().of(_space);
        expect(again.files.keys, s.files.keys, reason: '$n of ${line.length} bytes the first time');
        expect(entries(again), all, reason: '$n of ${line.length} bytes the first time');
      }
      final again = device().of(_space), had = tail().lengthSync();
      await comes(again, FileOp.unfolder('Trips'));
      expect(tail().lengthSync(), greaterThan(had), reason: 'a line more, and not all of it again');
      expect((again.log.length, entries(device().of(_space)).join()), (11, entries(again).join()));
    });

    test('a tail left beside a whole that was written after it counts for nothing', () async {
      final s = await space(3), left = tail().readAsBytesSync();
      for (var i = 6; tail().existsSync(); i++) {
        expect(i, lessThan(20), reason: 'it goes into the whole once it is long');
        await comes(s, FileOp.add(_picture(i)));
      }
      final all = entries(s);
      expect(entries(device().of(_space)), all);
      // Stopped before it was deleted.
      tail().writeAsBytesSync(left);
      final again = device().of(_space);
      expect(entries(again), all);
      await comes(again, FileOp.unfolder('Trips'));
      expect(tail().lengthSync(), greaterThan(left.length));
      expect(entries(device().of(_space)), entries(again));
      expect(again.log.length, all.length + 1);
    });

    test('a build from before reads the same folder, and what it writes is read after', () async {
      final s = await space(3), all = entries(s);
      // It knows the one file: these are all the words it reads there (FilesSpace._load as it was).
      final its = jsonDecode(whole().readAsStringSync()) as Map;
      expect([for (final e in its['log'] as List) jsonEncode(LoggedOp.fromJson(e)!.toJson())], all.take(6));
      expect((its['seq'], its['sa'], FilesInfo.from((its['info'] as Map).cast()).seq), (6, 0, 6));
      // The relay hands it the rest, and one more, and it writes all of them.
      await comes(s, FileOp.unfolder('Trips'));
      whole().writeAsStringSync(jsonEncode({'seq': 10, 'log': [for (final e in s.log) e.toJson()], 'sa': 0, 'info': relay.info.toJson()}));
      final again = device().of(_space);
      expect((again.seq, entries(again).join()), (10, entries(s).join()));
      await comes(again, FileOp.folder('Later'));
      expect((tail().existsSync(), entries(device().of(_space)).join()), (false, entries(again).join()));
    });

    test('a log the relay began again is written whole, and a line that could not be written made good by the whole', () async {
      final s = await space(2);
      relay
        ..start = 0
        ..last = ''
        .._ops.clear();
      await comes(s, FileOp.add(_picture(50)));
      expect((s.seq, tail().existsSync(), entries(device().of(_space)).join()), (1, false, entries(s).join()));
      // Until it is long enough for a tail.
      for (var i = 51; i <= 53; i++) {
        await comes(s, FileOp.add(_picture(i)));
      }
      expect((whole().lengthSync() >= KeptLog.tailFrom, tail().existsSync()), (true, false));
      // Something in the tail's place that nothing can be added to.
      Directory(tail().path).createSync();
      await comes(s, FileOp.unfolder('Trips'));
      expect(s.keptWaiting, isTrue, reason: 'to be written again, all of it');
      s.flushKept();
      expect(s.keptWaiting, isFalse);
      Directory(tail().path).deleteSync();
      expect(entries(device().of(_space)), entries(s));
      expect(s.log.length, 5);
    });

    test('a tail that can\'t be read, or is gone as it is: what the whole says is shown, and all is written next', () async {
      final s = await space(3), all = entries(s);
      final again = IOOverrides.runWithIOOverrides(() => device().of(_space), _TailGone());
      expect(entries(again), all.take(6));
      await comes(again, FileOp.unfolder('Trips'));
      expect((again.log.length, tail().existsSync()), (all.length + 1, false));
      expect(entries(device().of(_space)), entries(again));
    });

    test('a whole that went from here while the app runs is written again with what comes next', () async {
      final s = await space(2);
      whole().deleteSync();
      await comes(s, FileOp.unfolder('Trips'));
      expect(s.keptWaiting, isTrue, reason: 'a line alone would say nothing');
      s.flushKept();
      expect((s.keptWaiting, tail().existsSync()), (false, false));
      expect(entries(device().of(_space)), entries(s));
      expect(s.log.length, 9);
    });

    test('a line under way as everything here is deleted is not written after', () async {
      final s = await space(1), held = Completer<void>();
      KeptWriter.holdForTest = () => held.future;
      addTearDown(() => KeptWriter.holdForTest = null);
      await relay.add(_sam, FileOp.unfolder('Trips'));
      await s.refresh();
      expect(s.keptWaiting, isTrue);
      while (s.keptWaiting) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final gone = store.wipe();
      held.complete();
      await gone;
      expect(dir.existsSync(), isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect((dir.existsSync(), s.keptWaiting), (false, false));
    });
  });

  // A picture's bytes are what the image cache knows it by, so a small picture made again is decoded again, and its
  // place is held by a skeleton meanwhile.
  for (final grid in [false, true]) {
    final view = grid ? 'grid' : 'columns';
    testWidgets('files21: twelve pictures showing in the $view, and one more added', (tester) async {
      Uint8List png(int n) => Uint8List.fromList(img.encodePng(img.fill(img.Image(width: 160, height: 120), color: img.ColorRgb8(n * 9, 90, 255 - n * 9))));
      Future<void> until(bool Function() so) async {
        for (var i = 0; i < 1000 && !so(); i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 3)));
          await tester.pump(const Duration(milliseconds: 3));
        }
        expect(so(), isTrue, reason: 'waited three seconds and more');
      }

      final files = [for (var i = 1; i <= 12; i++) _picture(i, thumb: png(i))];
      Finder shown(SpaceFile f) => find.byWidgetPredicate((w) => w is FileRow && w.file.id == f.id || w is FileTile && w.file.id == f.id);
      int waiting() => files.where((f) => find.descendant(of: shown(f), matching: find.byType(SkeletonPicture)).evaluate().isNotEmpty).length;
      int decoded() => imageCache.currentSize + imageCache.pendingImageCount;

      keep(files);
      imageCache.clear();
      imageCache.clearLiveImages();
      await pumpScreen(tester, await loadSheet(tester), FilesSpaceScreen(channel: _space, store: store), AppState()..set('files_view', view), size: const Size(1440, 900), platform: 'desktop');
      expect([for (final f in files) shown(f).evaluate().length], everyElement(1), reason: 'all twelve are on the page');
      await until(() => waiting() == 0 && imageCache.pendingImageCount == 0);

      final had = decoded(), more = _picture(13, thumb: png(13));
      await relay.add(_sam, FileOp.add(more));
      unawaited(store.of(_space).refresh());
      for (var i = 0; i < 20 && shown(more).evaluate().isEmpty; i++) {
        await tester.pump();
      }
      expect(shown(more), findsOneWidget);
      final back = waiting();
      _perf('files21', 'pictures of the twelve showing that go back to a skeleton as one more is added, $view', back, 'pictures');
      await until(() => waiting() == 0 && imageCache.pendingImageCount == 0);
      final again = decoded() - had;
      _perf('files21', 'small pictures decoded as one more is added to twelve showing, $view', again, 'pictures');
      // Beside the columns the newest file shows large, too.
      expect((back, again), (0, grid ? 1 : 2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }

  test('files21: a file renamed and moved keeps the very small picture it had; a deleted one\'s is let go of, and read again only where the file is listed again', () {
    final file = _picture(1, by: 'ann');
    LoggedOp e(int seq, String by, Map<String, Object?> op) => LoggedOp(seq: seq, by: by, at: seq, op: op);
    final add = e(1, 'ann', FileOp.add(file));
    final log = [add, e(2, 'ann', FileOp.rename(file.id, 'Harbour.jpg')), e(3, 'ann', FileOp.move(file.id, 'Trips'))];
    // Bob may delete Ann's file under the first of these, and may not under the second.
    const bobs = OwnerRules('bob'), anns = OwnerRules('ann');
    SpaceFile.reads = 0;
    final first = FilesList.read([add], anns).files.values.single, moved = FilesList.read(log, anns).files.values.single;
    expect((moved.name, moved.folder), ('Harbour.jpg', 'Trips'));
    expect(moved.thumb, file.thumb);
    expect(identical(moved.thumb, first.thumb), isTrue);

    log.add(e(4, 'bob', FileOp.delete(file.id)));
    for (var i = 0; i < 3; i++) {
      expect(FilesList.read(log, bobs).files, isEmpty);
      expect(add.kept!.thumb, isNull, reason: 'no list shows it');
    }
    expect(SpaceFile.reads, 1);
    final back = FilesList.read(log, anns).files.values.single;
    expect((back.name, back.folder), ('Harbour.jpg', 'Trips'));
    expect(back.thumb, file.thumb);
    expect(identical(FilesList.read(log, anns).files.values.single.thumb, back.thumb), isTrue);
    expect(SpaceFile.reads, 2);
  });

  test('files21: an entry checked is read anew, as good as it was found', () async {
    final op = await FileOp.sign(FileOp.add(_picture(1)), space: _room, prev: 0, rv: 0, publicKey: _sam.publicKey, sign: _sam.sign);
    final kept = LoggedOp(seq: 1, by: _sam.id, at: 1, op: op, trust: OpTrust.unchecked);
    FilesList read(LoggedOp e) => FilesList.read([e], const OwnerRules(null));
    final before = read(kept).files.values.any((f) => f.verified), checked = kept.checked(_room);
    expect(checked.kept, isNull, reason: 'nothing read yet');
    expect((before, read(checked).files.values.single.verified), (false, true));
  });

  // The store reads the same entries again at each arrival, under whatever rules hold by then.
  test('files21, files22: a log read again gives what one read for the first time does, whatever came and whoever may what by then', () {
    final r = Random(21);
    T one<T>(List<T> of) => of[r.nextInt(of.length)];
    const people = ['ann', 'bob', 'cat', 'dan'];
    final ids = [for (var i = 0; i < 8; i++) '$i' * 32];
    const names = ['plan.txt', 'CON', '', '..', 'a/b\u202E.png', 'IMG 1.jpg', 'trailing. '];
    const folders = [null, 'A', 'A/B', 'A/B/C', ' ', '../x', 'D/ E ', 'a/b/c/d/e/f/g/h/i/j', 7];
    const thumbs = ['', '***', 'iVBORw0KGgo='];
    var listed = 0, gone = 0;
    for (var round = 0; round < 150; round++) {
      final log = <LoggedOp>[];
      while (log.length < 60) {
        for (var n = 1 + r.nextInt(8); n > 0; n--) {
          final seq = log.length + 1, id = one(ids);
          final said = switch (r.nextInt(13)) {
            0 || 1 || 2 || 3 => {
                't': 'add',
                'f': {
                  ..._picture(r.nextInt(8), thumb: Uint8List(8)).toJson(), 'id': one([id, id, id, 'short']), 'n': one(names), 'd': one(folders), 'c': one([null, 4096, 5]),
                  'th': one([...thumbs, base64Encode(_small(seq)), base64Encode(Uint8List(SpaceFile.maxThumb + 1))]),
                },
              },
            4 => {'t': 'ren', 'id': id, 'n': one([...names, 3])},
            5 || 6 => {'t': 'mv', 'id': id, 'd': one(folders)},
            7 || 8 => {'t': 'del', 'id': id},
            9 => {'t': one(['dir', 'rmdir']), 'd': one(folders)},
            10 || 11 => {'t': 'mvdir', 'd': one(folders), 'to': one(folders)},
            _ => {'t': 'roster', 'r': {'v': one([1, 2, 3, 'x']), 'mods': [one(people)], 'banned': [if (r.nextInt(3) == 0) one(people)]}},
          };
          final trust = one([OpTrust.signed, OpTrust.signed, OpTrust.signed, OpTrust.signed, OpTrust.unsigned, OpTrust.unsigned, OpTrust.moved, OpTrust.bad, OpTrust.unchecked]);
          final signed = trust != OpTrust.unsigned;
          // One in ten is an entry from before, played again.
          final before = log.isNotEmpty && r.nextInt(10) == 0 ? one(log).op : null;
          log.add(LoggedOp(
            seq: seq,
            by: one(people),
            at: seq,
            op: r.nextInt(20) == 0
                ? null
                : before != null && (!signed || before['g'] is Map)
                    ? before
                    : {
                        ...said,
                        if (signed) 'g': {'sp': _room, 'pr': one([seq - 1, seq - 1, seq + 1]), 'rv': 0, 'k': one(['k1', 'k2']), 'ph': one(['', '', 'h${seq - 1}', 'other', null])},
                        if (signed) 'gs': one([base64Encode(_bytes(64)), base64Encode(_bytes(64)), base64Encode(_bytes(64)), '!', 'AAAA']),
                      },
            trust: trust,
            rv: signed ? r.nextInt(4) : null,
            relayRv: one([null, 1, 2]),
            sh: one([null, 'h$seq']),
            cas: r.nextInt(4) == 0,
          ));
        }
        final rules = one(<FilesRules>[const OwnerRules(null), const OwnerRules('ann'), const _Rules(mods: {'bob'}), const _Rules(mods: {'ann', 'cat'}, banned: {'dan'})]);
        final version = r.nextInt(3), strict = one([null, 5, 30]);
        FilesList read(List<LoggedOp> log) => FilesList.read(log, rules, rosters: _roster, rulesVersion: version, strictAfter: strict);
        final again = read(log), first = read([for (final e in log) LoggedOp.fromJson(jsonDecode(jsonEncode(e.toJson())))!]);
        expect(_said(again), _said(first), reason: 'round $round, ${log.length} entries');
        listed += first.files.length;
        gone += ids.length - first.files.length;
      }
    }
    // Both kinds came up: files listed, and files let go or refused.
    expect((listed > 1000, gone > 1000), (true, true));
  });

  group('files23: a list read in a browser', () {
    /// How many signatures the browser was asked of, each time it was.
    final asked = <int>[];
    setUp(asked.clear);

    /// A log's entries checked as a browser checks them.
    Future<List<LoggedOp>> checked(List<LoggedOp> log) => checkAllBy(log, _room, checker: (jobs) {
          asked.add(jobs.length);
          return checkSeals(jobs);
        });

    Future<Map<String, Object?>> signed(Map<String, Object?> op, int prev) => FileOp.sign(op, space: _room, prev: prev, rv: 3, publicKey: _sam.publicKey, sign: _sam.sign);

    /// 200 good entries, then one each of unsigned, under another's key, changed, moved, and played again.
    Future<List<LoggedOp>> log() async {
      final log = <LoggedOp>[];
      void add(Map<String, Object?> op, {String? by}) => log.add(LoggedOp(seq: log.length + 1, by: by ?? _sam.id, at: 1, op: op));
      for (var i = 0; i < 200; i++) {
        add(await signed(FileOp.rename('a' * 32, 'Plan $i.txt'), i));
      }
      add(FileOp.rename('a' * 32, 'unsigned.txt'));
      add(await signed(FileOp.rename('a' * 32, 'theirs.txt'), log.length), by: _maya.id);
      add({...await signed(FileOp.rename('a' * 32, 'said.txt'), log.length), 'n': 'changed.txt'});
      add(await signed(FileOp.rename('a' * 32, 'moved.txt'), 3));
      add(log[9].op!);
      return log;
    }

    List<Object> told(List<LoggedOp> log) => [for (final e in log) (e.seq, e.trust, e.rv)];

    test('205 entries checked at once', () async {
      final entries = await log(), before = NetCrypto.verifications;
      final got = await checked(entries);
      _perf('files23', 'signatures checked in Dart in one go, the page held still, for a list of 205 entries', NetCrypto.verifications - before, 'signatures');
      expect((NetCrypto.verifications - before, asked.join(' ')), (0, '203'), reason: 'all but the unsigned one and the one under another\'s key, at once');
      expect(told(got), told(checkAll(entries, _room)));
      expect([for (final e in got.skip(199)) e.trust], [OpTrust.signed, OpTrust.unsigned, OpTrust.bad, OpTrust.bad, OpTrust.moved, OpTrust.moved]);
    });

    test('a long list is checked a lot at a time: 256 entries, or half a megabyte of photos', () async {
      final entries = await log(), long = [for (var i = 0; i < 600; i++) entries[i % 200]];
      expect(told(await checked(long)), told(long.map((e) => e.checked(_room)).toList()));
      expect(asked, [256, 256, 88]);
      asked.clear();
      final photos = [for (var i = 0; i < 40; i++) LoggedOp(seq: i + 1, by: _sam.id, at: 1, op: await signed(FileOp.add(_picture(i)), i))];
      expect([for (final e in await checked(photos)) e.trust], List.filled(40, OpTrust.signed));
      expect(asked, [29, 11]);
    });

    test('an entry is good only where its signature was found to hold, and bad only where it was found not to', () async {
      final entries = (await log()).skip(190).toList(), right = told(checkAll(entries, _room)), before = NetCrypto.verifications;
      // No answer, or one that isn't one: checked here, in Dart.
      for (final checker in <Future<List<bool>> Function(List<SealJob>)>[
        (jobs) => throw StateError('none here'),
        (jobs) async => throw StateError('gone'),
        (jobs) async => const [],
        (jobs) async => List.filled(jobs.length + 1, true),
      ]) {
        expect(told(await checkAllBy(entries, _room, checker: checker)), right);
      }
      expect(NetCrypto.verifications - before, 4 * 13);
      final no = await checkAllBy(entries, _room, checker: (jobs) async => List.filled(jobs.length, false));
      expect([for (final e in no) (e.trust, e.rv)], [for (var i = 0; i < 15; i++) (i == 10 ? OpTrust.unsigned : OpTrust.bad, null)]);
    });

    test('a page in a browser has the very list a computer has', () async {
      final page = device(browser: true).of(_space), computer = store.of(_space), files = [for (var i = 1; i <= 12; i++) _picture(i)];
      Future<void> same() async {
        await page.refresh();
        await computer.refresh();
        expect((page.seq, page.error, told(page.log).join(' ')), (relay.seq, null, told(computer.log).join(' ')));
        expect(_said(FilesList.read(page.log, const OwnerRules(null))), _said(FilesList.read(computer.log, const OwnerRules(null))));
        expect((page.files.keys.join(' '), page.folders.join('|')), (computer.files.keys.join(' '), computer.folders.join('|')));
      }

      for (final (i, f) in files.indexed) {
        await relay.add(i.isEven ? _maya : _sam, FileOp.add(f));
      }
      await relay.add(_sam, FileOp.folder('Trips/2026'));
      await relay.add(_maya, FileOp.move(files[0].id, 'Trips/2026'));
      await relay.add(_sam, FileOp.rename(files[1].id, 'Harbour.jpg'));
      await relay.add(_sam, FileOp.delete(files[3].id));
      // What is not to be believed: unsigned, by one who signs; under another's name; changed; and no entry at all.
      final key = FileSeal.filesKey(_space.seed), next = relay.seq;
      final theirs = await signed(FileOp.rename(files[1].id, 'theirs.jpg'), next + 1);
      final changed = {...await signed(FileOp.rename(files[1].id, 'said.jpg'), next + 2), 'n': 'changed.jpg'};
      relay
        ..put(_sam.id, FileOp.seal(key, FileOp.rename(files[1].id, 'unsigned.jpg')))
        ..put(_maya.id, FileOp.seal(key, theirs))
        ..put(_sam.id, FileOp.seal(key, changed))
        ..put(_sam.id, _bytes(40))
        ..put(_sam.id, NetCrypto.seal(key, utf8.encode('[]')))
        ..put(_sam.id, Uint8List(0));
      await same();
      expect(page.files.values.map((f) => f.name), containsAll(['Photo 1.jpg', 'Harbour.jpg']));
      expect(page.files.length, 11);
      expect(page.folders, containsAll(['Trips', 'Trips/2026']));
      // One at a time after that.
      for (final op in [FileOp.add(_picture(13)), FileOp.unfolder('Trips/2026'), FileOp.rename(files[5].id, 'Bridge.jpg')]) {
        await relay.add(_sam, op);
        await same();
      }
    });

    test('a space of sixty pictures opened, and eight more coming to it', () async {
      final s = device(browser: true).of(_space);
      for (final (more, what) in [(60, 'a space of 60 pictures is opened in a browser'), (8, '8 more come to a space open in a browser')]) {
        for (var i = 1; i <= more; i++) {
          await relay.add(_sam, FileOp.add(_picture(relay.seq + 1)));
        }
        final checked = NetCrypto.verifications, opened = NetCrypto.openings;
        await s.refresh();
        // More than eight were checked on another isolate here, whose count is its own: the test above has a browser's way.
        if (more <= 8) _perf('files23', 'signatures checked in Dart, the page held still, as $what', NetCrypto.verifications - checked, 'signatures');
        expect(NetCrypto.verifications - checked, 0);
        _perf('files23', 'entries opened in Dart, the page held still, as $what', NetCrypto.openings - opened, 'entries');
        expect(NetCrypto.openings - opened, 0);
      }
      expect(s.files.length, 68);
      expect([for (final e in s.log) e.trust], everyElement(OpTrust.signed));
    });

    test('an entry is put where it says it is, or signed again, as the list is read on while it is signed', () async {
      var came = 0;
      late final FilesStore page;
      page = device(browser: true, as: _GivesWay(_maya, (words) async {
        if (!words.startsWith(FileOp.signedWords) || came == 3) return;
        await relay.add(_sam, FileOp.folder('Sam ${++came}'));
        await page.of(_space).refresh();
      }));
      expect(await page.newFolder(_space, 'Mine'), isTrue);
      final s = page.of(_space);
      expect([for (final e in s.log) (e.by, e.trust)], [for (final who in [_sam, _sam, _sam, _maya]) (who.id, OpTrust.signed)]);
      expect(s.folders, {'Sam 1', 'Sam 2', 'Sam 3', 'Mine'});
    });

    test('what is opened a page at a time is what is opened one by one', () async {
      final key = _bytes(32), sealed = [for (final n in [0, 1, 700, 18000]) NetCrypto.seal(key, _bytes(n))];
      final all = [
        for (final s in sealed) ...[s, Uint8List.fromList(s)..[s.length - 1] ^= 1, Uint8List.fromList(s)..[3] ^= 1, Uint8List.sublistView(s, 0, 27)],
        Uint8List(0),
      ];
      for (final k in [key, _bytes(32)]) {
        expect(await SealAsync.openEach([for (final s in all) NetCrypto.boxOf(k, s)]), [for (final s in all) NetCrypto.open(k, s)]);
      }
    });

    // D10, as files_space_test.dart has it of a computer.
    test('under a circle\'s keys, a page reads as far as a computer does while one is not here yet, and on once it is', () async {
      final circles = Circles.forTest(signer: _maya, route: FakeRoute(FakeHub(), _maya.id)), mayas = CircleKeys.fresh(), sams = CircleKeys.fresh();
      addTearDown(circles.clear);
      final c = (await circles.make(name: 'Book club'))!, space = VoiceChannel(seed: _space.seed, name: 'Photos', kind: SpaceKind.files, circle: c.seed), key = FileSeal.filesKey(_space.seed);
      Future<Map<String, Object?>> handed() async => (await mayas.rotate(c, _maya, [CircleKeys.inboxOf(c.seed, _sam.id, await sams.inboxSaid(c.seed, _sam))!]))!.single;
      Uint8List entry(int n) => utf8.encode(jsonEncode(FileOp.add(_picture(n))));
      void under(int n) => relay.put(_maya.id, mayas.seal(c.seed, key, 'files', entry(n))!);

      relay.put(_maya.id, NetCrypto.seal(key, entry(1))); // the old way
      final first = await handed();
      under(2);
      final second = await handed();
      under(3);
      relay.put(_maya.id, NetCrypto.seal(key, entry(4)));
      under(5);
      expect(sams.take(c, _sam.id, first), isTrue);
      expect(sams.hint(c.seed, 2), isTrue, reason: 'told of the second key, not handed it yet');

      final page = (device(browser: true)..circleKeys = sams).of(space), computer = (store..circleKeys = sams).of(space);
      List<String> names(FilesSpace s) => [for (final f in s.files.values) f.name]..sort();
      final opened = NetCrypto.openings;
      await page.refresh();
      expect(NetCrypto.openings - opened, 1, reason: 'the first that waits for its key, asked of in Dart');
      await computer.refresh();
      for (final s in [page, computer]) {
        expect((s.seq, s.waitingForKey, names(s).join(' ')), (2, true, 'Photo 1.jpg Photo 2.jpg'));
      }
      // The key comes: both read on by themselves.
      expect(sams.take(c, _sam.id, second), isTrue);
      for (var i = 0; i < 500 && (page.seq < 5 || computer.seq < 5); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      for (final s in [page, computer]) {
        expect((s.seq, s.waitingForKey, names(s).join(' ')), (5, false, 'Photo 1.jpg Photo 2.jpg Photo 3.jpg Photo 4.jpg Photo 5.jpg'));
      }
    });
  });
}
