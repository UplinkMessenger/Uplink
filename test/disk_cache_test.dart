// The sweep of downloaded and streamed files (lib/files/disk_cache.dart): what is counted, and what age and size limits
// remove. It deletes only names it knows, never follows a link, and leaves files in use alone.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/disk_cache.dart';

String _hexId(int n) => n.toRadixString(16).padLeft(32, '0');

File _putDownload(
  Directory root,
  String id,
  String filename,
  int size, {
  DateTime? mtime,
}) {
  final dir = Directory('${root.path}/$id')..createSync(recursive: true);
  final file = File('${dir.path}/$filename')
    ..writeAsBytesSync(List<int>.filled(size, 0x41));
  if (mtime != null) file.setLastModifiedSync(mtime);
  return file;
}

({File stream, File chunks}) _putStreamPair(
  Directory root,
  String id, {
  required int streamSize,
  required int chunksSize,
  DateTime? streamMtime,
  DateTime? chunksMtime,
}) {
  root.createSync(recursive: true);
  final stream = File('${root.path}/$id.stream')
    ..writeAsBytesSync(List<int>.filled(streamSize, 0x53));
  final chunks = File('${root.path}/$id.chunks')
    ..writeAsBytesSync(List<int>.filled(chunksSize, 0x43));
  if (streamMtime != null) stream.setLastModifiedSync(streamMtime);
  if (chunksMtime != null) chunks.setLastModifiedSync(chunksMtime);
  return (stream: stream, chunks: chunks);
}

void main() {
  late Directory sandbox;
  late Directory root;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('disk_cache_test_');
    root = Directory('${sandbox.path}/cache')..createSync();
  });

  tearDown(() {
    if (sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  });

  group('root validation', () {
    test('missing root returns zero usage and does not create directory',
        () async {
      final missing = Directory('${sandbox.path}/does-not-exist');
      final usage = await sweepDiskCache(
        missing,
        busy: (_) => false,
        clear: DiskGroup.downloads,
      );
      expect(usage, const DiskUsage());
      expect(usage.total, 0);
      expect(missing.existsSync(), isFalse);
    });

    test('missing immediate parent returns zero usage without creating',
        () async {
      final missingParent = Directory('${sandbox.path}/nope/cache');
      final usage = await sweepDiskCache(
        missingParent,
        busy: (_) => false,
        limitBytes: 0,
      );
      expect(usage, const DiskUsage());
      expect(missingParent.parent.existsSync(), isFalse);
      expect(missingParent.existsSync(), isFalse);
    });

    test('regular file as root returns error and leaves file untouched',
        () async {
      final file = File('${sandbox.path}/not-a-dir')..writeAsStringSync('ok');
      final usage = await sweepDiskCache(
        Directory(file.path),
        busy: (_) => false,
        clear: DiskGroup.downloads,
      );
      expect(usage.downloads, 0);
      expect(usage.streams, 0);
      expect(usage.removed, 0);
      expect(usage.errors, 1);
      expect(file.readAsStringSync(), 'ok');
    });

    test('handles trailing separator in root path', () async {
      final id = _hexId(1);
      _putDownload(root, id, 'doc.pdf', 120);
      final usage = await sweepDiskCache(
        Directory('${root.path}/'),
        busy: (_) => false,
      );
      expect(usage, const DiskUsage(downloads: 120));
    });
  });

  group('inventory-only mode', () {
    test('counts allowlisted downloads, streams, orphans, and busy bytes without deleting',
        () async {
      final d1 = _hexId(1);
      final d2 = _hexId(2);
      final s1 = _hexId(3);
      final sOrphanChunks = _hexId(4);
      final sOrphanStream = _hexId(5);
      final emptyId = _hexId(6);

      final f1 = _putDownload(root, d1, 'a.bin', 100);
      final f2 = _putDownload(root, d2, 'b.bin', 250);
      final pair = _putStreamPair(root, s1, streamSize: 400, chunksSize: 16);
      final oChunks = File('${root.path}/$sOrphanChunks.chunks')
        ..writeAsBytesSync(List<int>.filled(12, 1));
      final oStream = File('${root.path}/$sOrphanStream.stream')
        ..writeAsBytesSync(List<int>.filled(80, 2));
      final emptyDir = Directory('${root.path}/$emptyId')..createSync();

      // Non-allowlisted files that must be ignored.
      final part = File('${root.path}/$d1.part')
        ..writeAsBytesSync(List<int>.filled(500, 9));
      final thumb = File('${root.path}/$d1.thumb.png')
        ..writeAsBytesSync(List<int>.filled(60, 8));

      final usage = await sweepDiskCache(
        root,
        busy: (id) => id == d1 || id == s1,
      );

      expect(usage.downloads, 350);
      expect(usage.streams, 400 + 16 + 12 + 80);
      expect(usage.total, 350 + 508);
      expect(usage.removed, 0);
      expect(usage.errors, 0);

      // Nothing deleted in inventory-only mode.
      expect(f1.existsSync(), isTrue);
      expect(f2.existsSync(), isTrue);
      expect(pair.stream.existsSync(), isTrue);
      expect(pair.chunks.existsSync(), isTrue);
      expect(oChunks.existsSync(), isTrue);
      expect(oStream.existsSync(), isTrue);
      expect(emptyDir.existsSync(), isTrue);
      expect(part.existsSync(), isTrue);
      expect(thumb.existsSync(), isTrue);
    });
  });

  group('clear group mode', () {
    test('clear downloads removes only non-busy downloads and empty download dirs',
        () async {
      final busyId = _hexId(1);
      final idleId = _hexId(2);
      final emptyBusyId = _hexId(3);
      final emptyIdleId = _hexId(4);
      final streamId = _hexId(5);
      final orphanStreamId = _hexId(6);

      final busyFile = _putDownload(root, busyId, 'keep.bin', 100);
      final idleFile = _putDownload(root, idleId, 'drop.bin', 220);
      final emptyBusy = Directory('${root.path}/$emptyBusyId')..createSync();
      final emptyIdle = Directory('${root.path}/$emptyIdleId')..createSync();
      final pair =
          _putStreamPair(root, streamId, streamSize: 300, chunksSize: 20);
      final orphan = File('${root.path}/$orphanStreamId.chunks')
        ..writeAsBytesSync(List<int>.filled(16, 1));

      // Even if limitBytes/maxAge are passed, clear only clears that group.
      final usage = await sweepDiskCache(
        root,
        busy: (id) => id == busyId || id == emptyBusyId,
        clear: DiskGroup.downloads,
        limitBytes: 0,
        maxAge: Duration.zero,
      );

      expect(usage.downloads, 100);
      expect(usage.streams, 336);
      expect(usage.removed, 220);
      expect(usage.errors, 0);

      expect(busyFile.existsSync(), isTrue);
      expect(idleFile.existsSync(), isFalse);
      expect(Directory('${root.path}/$idleId').existsSync(), isFalse);
      expect(emptyBusy.existsSync(), isTrue);
      expect(emptyIdle.existsSync(), isFalse);
      expect(pair.stream.existsSync(), isTrue);
      expect(pair.chunks.existsSync(), isTrue);
      expect(orphan.existsSync(), isTrue);
    });

    test('clear streams removes only non-busy stream pairs and stream orphans',
        () async {
      final dlId = _hexId(1);
      final emptyDlId = _hexId(2);
      final busyStreamId = _hexId(3);
      final idleStreamId = _hexId(4);
      final busyOrphanId = _hexId(5);
      final idleOrphanChunksId = _hexId(6);
      final idleOrphanStreamId = _hexId(7);

      final dlFile = _putDownload(root, dlId, 'doc.pdf', 150);
      final emptyDl = Directory('${root.path}/$emptyDlId')..createSync();
      final busyPair =
          _putStreamPair(root, busyStreamId, streamSize: 200, chunksSize: 16);
      final idlePair =
          _putStreamPair(root, idleStreamId, streamSize: 300, chunksSize: 24);
      final busyOrphan = File('${root.path}/$busyOrphanId.stream')
        ..writeAsBytesSync(List<int>.filled(50, 1));
      final idleOrphanChunks = File('${root.path}/$idleOrphanChunksId.chunks')
        ..writeAsBytesSync(List<int>.filled(12, 1));
      final idleOrphanStream = File('${root.path}/$idleOrphanStreamId.stream')
        ..writeAsBytesSync(List<int>.filled(40, 1));

      final usage = await sweepDiskCache(
        root,
        busy: (id) => id == busyStreamId || id == busyOrphanId,
        clear: DiskGroup.streams,
        limitBytes: 0,
      );

      expect(usage.downloads, 150);
      expect(usage.streams, 216 + 50);
      expect(usage.removed, 324 + 12 + 40);
      expect(usage.errors, 0);

      expect(dlFile.existsSync(), isTrue);
      expect(emptyDl.existsSync(), isTrue);
      expect(busyPair.stream.existsSync(), isTrue);
      expect(busyPair.chunks.existsSync(), isTrue);
      expect(busyOrphan.existsSync(), isTrue);
      expect(idlePair.stream.existsSync(), isFalse);
      expect(idlePair.chunks.existsSync(), isFalse);
      expect(idleOrphanChunks.existsSync(), isFalse);
      expect(idleOrphanStream.existsSync(), isFalse);
    });
  });

  group('age and aggregate quota enforcement', () {
    test('maxAge evicts expired downloads and streams, respects newer pair mtime and busy IDs',
        () async {
      final now = DateTime(2026, 12, 23, 12, 0, 0);
      final oldDl = _hexId(1);
      final boundaryDl = _hexId(2);
      final busyOldDl = _hexId(3);
      final oldStream = _hexId(4);
      final touchedStream = _hexId(5);

      final fOld = _putDownload(root, oldDl, 'old.bin', 100,
          mtime: now.subtract(const Duration(days: 8)));
      final fBoundary = _putDownload(root, boundaryDl, 'edge.bin', 110,
          mtime: now.subtract(const Duration(days: 7)));
      final fBusyOld = _putDownload(root, busyOldDl, 'busy.bin', 120,
          mtime: now.subtract(const Duration(days: 30)));
      final sOld = _putStreamPair(
        root,
        oldStream,
        streamSize: 200,
        chunksSize: 16,
        streamMtime: now.subtract(const Duration(days: 10)),
        chunksMtime: now.subtract(const Duration(days: 10)),
      );
      // .chunks is old, but .stream was touched recently: pair mtime is recent.
      final sTouched = _putStreamPair(
        root,
        touchedStream,
        streamSize: 300,
        chunksSize: 20,
        streamMtime: now.subtract(const Duration(days: 1)),
        chunksMtime: now.subtract(const Duration(days: 20)),
      );

      final usage = await sweepDiskCache(
        root,
        busy: (id) => id == busyOldDl,
        maxAge: const Duration(days: 7),
        now: now,
      );

      expect(usage.downloads, 110 + 120);
      expect(usage.streams, 320);
      expect(usage.removed, 100 + 216);
      expect(usage.errors, 0);

      expect(fOld.existsSync(), isFalse);
      expect(Directory('${root.path}/$oldDl').existsSync(), isFalse);
      expect(fBoundary.existsSync(), isTrue);
      expect(fBusyOld.existsSync(), isTrue);
      expect(sOld.stream.existsSync(), isFalse);
      expect(sOld.chunks.existsSync(), isFalse);
      expect(sTouched.stream.existsSync(), isTrue);
      expect(sTouched.chunks.existsSync(), isTrue);
    });

    test('aggregate limitBytes evicts oldest first across downloads and streams and stops once under quota',
        () async {
      final base = DateTime(2026, 12, 20, 12, 0, 0);
      final id1 = _hexId(1); // oldest download: 100
      final id2 = _hexId(2); // 2nd oldest stream: 100 + 20 = 120
      final id3 = _hexId(3); // 3rd oldest download: 100
      final id4 = _hexId(4); // newest stream: 80 + 10 = 90
      // Total = 410, limit = 200 -> evict id1 (310), evict id2 (190 <= 200) -> stop!

      final f1 = _putDownload(root, id1, '1.bin', 100, mtime: base);
      final s2 = _putStreamPair(
        root,
        id2,
        streamSize: 100,
        chunksSize: 20,
        streamMtime: base.add(const Duration(hours: 1)),
        chunksMtime: base.add(const Duration(hours: 1)),
      );
      final f3 = _putDownload(root, id3, '3.bin', 100,
          mtime: base.add(const Duration(hours: 2)));
      final s4 = _putStreamPair(
        root,
        id4,
        streamSize: 80,
        chunksSize: 10,
        streamMtime: base.add(const Duration(hours: 3)),
        chunksMtime: base.add(const Duration(hours: 3)),
      );

      final usage = await sweepDiskCache(
        root,
        busy: (_) => false,
        limitBytes: 200,
        now: base.add(const Duration(hours: 4)),
      );

      expect(usage.downloads, 100);
      expect(usage.streams, 90);
      expect(usage.total, 190);
      expect(usage.removed, 220);
      expect(usage.errors, 0);

      expect(f1.existsSync(), isFalse);
      expect(s2.stream.existsSync(), isFalse);
      expect(s2.chunks.existsSync(), isFalse);
      expect(f3.existsSync(), isTrue);
      expect(s4.stream.existsSync(), isTrue);
      expect(s4.chunks.existsSync(), isTrue);
    });

    test('busy bytes count toward quota and stops without overdeleting when quota met',
        () async {
      final base = DateTime(2026, 12, 20, 12, 0, 0);
      final busyId = _hexId(1); // oldest, busy: 80
      final idleOld = _hexId(2); // idle: 50
      final idleNew = _hexId(3); // idle: 20
      // Total = 150, limit = 100 -> skip busyId, evict idleOld (remaining 100 <= 100) -> keep idleNew!

      final fBusy = _putDownload(root, busyId, 'busy.bin', 80, mtime: base);
      final fOld = _putDownload(root, idleOld, 'old.bin', 50,
          mtime: base.add(const Duration(hours: 1)));
      final fNew = _putDownload(root, idleNew, 'new.bin', 20,
          mtime: base.add(const Duration(hours: 2)));

      final usage = await sweepDiskCache(
        root,
        busy: (id) => id == busyId,
        limitBytes: 100,
      );

      expect(usage.downloads, 100);
      expect(usage.removed, 50);
      expect(usage.errors, 0);
      expect(fBusy.existsSync(), isTrue);
      expect(fOld.existsSync(), isFalse);
      expect(fNew.existsSync(), isTrue);
    });

    test('when quota is impossible due to busy files, never deletes busy files or non-allowlisted content',
        () async {
      final base = DateTime(2026, 12, 20, 12, 0, 0);
      final busyDl = _hexId(1);
      final busyStream = _hexId(2);
      final idleDl = _hexId(3);

      final fBusy = _putDownload(root, busyDl, 'busy.bin', 150, mtime: base);
      final sBusy = _putStreamPair(
        root,
        busyStream,
        streamSize: 120,
        chunksSize: 10,
        streamMtime: base,
        chunksMtime: base,
      );
      final fIdle = _putDownload(root, idleDl, 'idle.bin', 40,
          mtime: base.add(const Duration(hours: 1)));
      final part = File('${root.path}/$idleDl.part')
        ..writeAsBytesSync(List<int>.filled(90, 7));

      final usage = await sweepDiskCache(
        root,
        busy: (id) => id == busyDl || id == busyStream,
        limitBytes: 100,
      );

      expect(usage.downloads, 150);
      expect(usage.streams, 130);
      expect(usage.total, 280);
      expect(usage.removed, 40);
      expect(usage.errors, 0);
      expect(fBusy.existsSync(), isTrue);
      expect(sBusy.stream.existsSync(), isTrue);
      expect(sBusy.chunks.existsSync(), isTrue);
      expect(fIdle.existsSync(), isFalse);
      expect(part.existsSync(), isTrue);
    });

    test('combined maxAge and limitBytes does not evict newer files if age pass satisfied quota',
        () async {
      final now = DateTime(2026, 12, 23, 12, 0, 0);
      final oldId = _hexId(1);
      final freshId = _hexId(2);

      final fOld = _putDownload(root, oldId, 'old.bin', 100,
          mtime: now.subtract(const Duration(days: 10)));
      final fFresh = _putDownload(root, freshId, 'fresh.bin', 80,
          mtime: now.subtract(const Duration(days: 1)));

      final usage = await sweepDiskCache(
        root,
        busy: (_) => false,
        maxAge: const Duration(days: 7),
        limitBytes: 100,
        now: now,
      );

      expect(usage.downloads, 80);
      expect(usage.removed, 100);
      expect(usage.errors, 0);
      expect(fOld.existsSync(), isFalse);
      expect(fFresh.existsSync(), isTrue);
    });

    test('same ID holding both download and stream respects busy for both',
        () async {
      final id = _hexId(9);
      final dl = _putDownload(root, id, 'video.mp4', 100);
      final pair = _putStreamPair(root, id, streamSize: 50, chunksSize: 8);

      final busyUsage = await sweepDiskCache(
        root,
        busy: (x) => x == id,
        limitBytes: 0,
      );
      expect(busyUsage.downloads, 100);
      expect(busyUsage.streams, 58);
      expect(busyUsage.removed, 0);
      expect(dl.existsSync(), isTrue);
      expect(pair.stream.existsSync(), isTrue);
      expect(pair.chunks.existsSync(), isTrue);

      final idleUsage = await sweepDiskCache(
        root,
        busy: (_) => false,
        limitBytes: 0,
      );
      expect(idleUsage.downloads, 0);
      expect(idleUsage.streams, 0);
      expect(idleUsage.removed, 158);
      expect(dl.existsSync(), isFalse);
      expect(pair.stream.existsSync(), isFalse);
      expect(pair.chunks.existsSync(), isFalse);
    });
  });

  group('negative cases and unexpected structures', () {
    test('never touches .part, invalid IDs, unexpected dirs, or arbitrary files',
        () async {
      final validId = _hexId(1);
      final multiFileId = _hexId(2);
      final nestedDirId = _hexId(3);
      final plainFileId = _hexId(4);
      final streamDirId = _hexId(5);
      final upperId = '0123456789ABCDEF0123456789ABCDEF';
      final shortId = '0123456789abcdef0123456789abcde';
      final longId = '0123456789abcdef0123456789abcdef0';
      final nonHexId = '0123456789abcdef0123456789abcdeg';

      // One valid download that SHOULD be removed.
      final validFile = _putDownload(root, validId, 'ok.bin', 50);

      // .part and other top-level files.
      final partFile = File('${root.path}/$validId.part')
        ..writeAsBytesSync(List<int>.filled(70, 1));
      final thumbFile = File('${root.path}/$validId.thumb.png')
        ..writeAsBytesSync(List<int>.filled(30, 1));
      final randomFile = File('${root.path}/queue.json')
        ..writeAsStringSync('[]');
      final otherDir = Directory('${root.path}/misc')..createSync();
      final otherDirFile = File('${otherDir.path}/note.txt')
        ..writeAsStringSync('hi');

      // Invalid IDs (uppercase, wrong length, non-hex).
      final upperFile = _putDownload(root, upperId, 'u.bin', 40);
      final shortFile = _putDownload(root, shortId, 's.bin', 40);
      final longFile = _putDownload(root, longId, 'l.bin', 40);
      final nonHexFile = _putDownload(root, nonHexId, 'g.bin', 40);
      final upperStream = File('${root.path}/$upperId.stream')
        ..writeAsBytesSync(List<int>.filled(40, 2));

      // Valid ID dir with 2 files (unexpected structure).
      final multiDir = Directory('${root.path}/$multiFileId')..createSync();
      final multiA = File('${multiDir.path}/a.txt')..writeAsStringSync('aaa');
      final multiB = File('${multiDir.path}/b.txt')..writeAsStringSync('bbb');

      // Valid ID dir with a nested subdirectory (must never recurse delete).
      final nestedParent = Directory('${root.path}/$nestedDirId')..createSync();
      final nestedSub = Directory('${nestedParent.path}/sub')..createSync();
      final nestedFile = File('${nestedSub.path}/deep.txt')
        ..writeAsStringSync('deep');

      // Valid ID as a top-level plain file (not a directory).
      final plainAtId = File('${root.path}/$plainFileId')
        ..writeAsStringSync('plain');

      // Directory named <id>.stream (unexpected type).
      final streamAsDir = Directory('${root.path}/$streamDirId.stream')
        ..createSync();
      final streamDirChild = File('${streamAsDir.path}/inside.txt')
        ..writeAsStringSync('x');
      final partnerChunks = File('${root.path}/$streamDirId.chunks')
        ..writeAsBytesSync(List<int>.filled(16, 1));

      final usage = await sweepDiskCache(
        root,
        busy: (_) => false,
        limitBytes: 0,
      );

      expect(usage, const DiskUsage(removed: 50));
      expect(validFile.existsSync(), isFalse);
      expect(Directory('${root.path}/$validId').existsSync(), isFalse);

      // Every single non-allowlisted / unexpected entry must remain untouched.
      expect(partFile.existsSync(), isTrue);
      expect(thumbFile.existsSync(), isTrue);
      expect(randomFile.existsSync(), isTrue);
      expect(otherDirFile.existsSync(), isTrue);
      expect(upperFile.existsSync(), isTrue);
      expect(shortFile.existsSync(), isTrue);
      expect(longFile.existsSync(), isTrue);
      expect(nonHexFile.existsSync(), isTrue);
      expect(upperStream.existsSync(), isTrue);
      expect(multiA.existsSync(), isTrue);
      expect(multiB.existsSync(), isTrue);
      expect(nestedFile.existsSync(), isTrue);
      expect(plainAtId.existsSync(), isTrue);
      expect(streamDirChild.existsSync(), isTrue);
      expect(partnerChunks.existsSync(), isTrue);
    });

    test('removes non-busy stream orphans and empty download dirs safely in sweep mode',
        () async {
      final orphanChunksId = _hexId(10);
      final orphanStreamId = _hexId(11);
      final busyOrphanId = _hexId(12);
      final emptyDirId = _hexId(13);

      final oChunks = File('${root.path}/$orphanChunksId.chunks')
        ..writeAsBytesSync(List<int>.filled(16, 1));
      final oStream = File('${root.path}/$orphanStreamId.stream')
        ..writeAsBytesSync(List<int>.filled(64, 2));
      final bOrphan = File('${root.path}/$busyOrphanId.chunks')
        ..writeAsBytesSync(List<int>.filled(8, 3));
      final emptyDir = Directory('${root.path}/$emptyDirId')..createSync();

      // Even with a large quota, non-busy orphans are safely cleaned up.
      final usage = await sweepDiskCache(
        root,
        busy: (id) => id == busyOrphanId,
        limitBytes: 1024 * 1024,
      );

      expect(usage.downloads, 0);
      expect(usage.streams, 8);
      expect(usage.removed, 80);
      expect(usage.errors, 0);
      expect(oChunks.existsSync(), isFalse);
      expect(oStream.existsSync(), isFalse);
      expect(bOrphan.existsSync(), isTrue);
      expect(emptyDir.existsSync(), isFalse);
    });
  });

  group('symlink safety', () {
    test('refuses to follow symlink at root', () async {
      final target = Directory('${sandbox.path}/real-target')..createSync();
      final id = _hexId(1);
      final f = _putDownload(target, id, 'secret.bin', 128);
      final linkRoot = Link('${sandbox.path}/link-root')
        ..createSync(target.path);

      final usage = await sweepDiskCache(
        Directory(linkRoot.path),
        busy: (_) => false,
        clear: DiskGroup.downloads,
      );

      expect(usage, const DiskUsage(errors: 1));
      expect(f.existsSync(), isTrue);
      expect(linkRoot.existsSync(), isTrue);
    });

    test('refuses to follow broken symlink at root without creating target',
        () async {
      final missingTarget = '${sandbox.path}/broken-target';
      final linkRoot = Link('${sandbox.path}/broken-root')
        ..createSync(missingTarget);

      final usage = await sweepDiskCache(
        Directory(linkRoot.path),
        busy: (_) => false,
        limitBytes: 0,
      );

      expect(usage, const DiskUsage(errors: 1));
      expect(Directory(missingTarget).existsSync(), isFalse);
    });

    test('refuses to follow symlink at immediate parent of root', () async {
      final realParent = Directory('${sandbox.path}/real-parent')..createSync();
      final realCache = Directory('${realParent.path}/cache')..createSync();
      final id = _hexId(1);
      final f = _putDownload(realCache, id, 'keep.bin', 200);
      final linkParent = Link('${sandbox.path}/link-parent')
        ..createSync(realParent.path);

      final usage = await sweepDiskCache(
        Directory('${linkParent.path}/cache'),
        busy: (_) => false,
        clear: DiskGroup.downloads,
      );

      expect(usage, const DiskUsage(errors: 1));
      expect(f.existsSync(), isTrue);
    });

    test('never follows or deletes symlinks inside root (download dir, download file, stream, chunks)',
        () async {
      final outside = Directory('${sandbox.path}/outside')..createSync();
      final outsideFile = File('${outside.path}/precious.txt')
        ..writeAsStringSync('do-not-delete');
      final outsideDir = Directory('${outside.path}/ext-dir')..createSync();
      final outsideDirFile = File('${outsideDir.path}/inside.txt')
        ..writeAsStringSync('keep');

      final symlinkDirId = _hexId(1);
      final symlinkChildId = _hexId(2);
      final symlinkStreamId = _hexId(3);
      final symlinkChunksId = _hexId(4);
      final validId = _hexId(5);

      // root/<id> is a symlink to an external dir.
      final dirLink = Link('${root.path}/$symlinkDirId')
        ..createSync(outsideDir.path);

      // root/<id>/file is a symlink to an external file.
      final childDir = Directory('${root.path}/$symlinkChildId')..createSync();
      final childLink = Link('${childDir.path}/linked.txt')
        ..createSync(outsideFile.path);

      // root/<id>.stream is a symlink, paired with real .chunks -> neither touched!
      final streamLink = Link('${root.path}/$symlinkStreamId.stream')
        ..createSync(outsideFile.path);
      final pairedRealChunks = File('${root.path}/$symlinkStreamId.chunks')
        ..writeAsBytesSync(List<int>.filled(16, 1));

      // root/<id>.chunks is a symlink, paired with real .stream -> neither touched!
      final pairedRealStream = File('${root.path}/$symlinkChunksId.stream')
        ..writeAsBytesSync(List<int>.filled(64, 2));
      final chunksLink = Link('${root.path}/$symlinkChunksId.chunks')
        ..createSync(outsideFile.path);

      // Valid download alongside symlinks IS still swept normally.
      final validFile = _putDownload(root, validId, 'clean.bin', 33);

      final usage = await sweepDiskCache(
        root,
        busy: (_) => false,
        limitBytes: 0,
      );

      expect(usage, const DiskUsage(removed: 33));
      expect(validFile.existsSync(), isFalse);

      expect(dirLink.existsSync(), isTrue);
      expect(outsideDirFile.existsSync(), isTrue);
      expect(childLink.existsSync(), isTrue);
      expect(outsideFile.existsSync(), isTrue);
      expect(streamLink.existsSync(), isTrue);
      expect(pairedRealChunks.existsSync(), isTrue);
      expect(pairedRealStream.existsSync(), isTrue);
      expect(chunksLink.existsSync(), isTrue);
    });
  });

  group('race conditions and pre-delete rechecks', () {
    test('async busy flip before enumeration finishes prevents deletion',
        () async {
      final id = _hexId(1);
      final file = _putDownload(root, id, 'race.bin', 120);
      final busyIds = <String>{};

      final future = sweepDiskCache(
        root,
        busy: busyIds.contains,
        clear: DiskGroup.downloads,
      );
      // Mark busy synchronously before async enumeration completes.
      busyIds.add(id);

      final usage = await future;
      expect(usage.downloads, 120);
      expect(usage.removed, 0);
      expect(usage.errors, 0);
      expect(file.existsSync(), isTrue);
    });

    test('busy flip between inventory scan and final pre-delete check prevents deletion',
        () async {
      final id = _hexId(1);
      final file = _putDownload(root, id, 'race2.bin', 140);
      var calls = 0;

      final usage = await sweepDiskCache(
        root,
        busy: (checked) {
          if (checked != id) return false;
          calls++;
          // Idle during initial scan, busy on final check right before delete.
          return calls >= 2;
        },
        clear: DiskGroup.downloads,
      );

      expect(calls, greaterThanOrEqualTo(2));
      expect(usage.downloads, 140);
      expect(usage.removed, 0);
      expect(usage.errors, 0);
      expect(file.existsSync(), isTrue);
    });

    test('mtime updated to recent before age deletion spares the file',
        () async {
      final now = DateTime(2026, 12, 23, 12, 0, 0);
      final id = _hexId(1);
      final file = _putDownload(root, id, 'touched.bin', 100,
          mtime: now.subtract(const Duration(days: 10)));
      var calls = 0;

      final usage = await sweepDiskCache(
        root,
        busy: (checked) {
          if (checked == id) {
            calls++;
            // Simulate concurrent touch right before deletion recheck.
            if (calls == 2) file.setLastModifiedSync(now);
          }
          return false;
        },
        maxAge: const Duration(days: 7),
        now: now,
      );

      expect(usage.downloads, 100);
      expect(usage.removed, 0);
      expect(usage.errors, 0);
      expect(file.existsSync(), isTrue);
    });

    test('mtime updated to newest before quota deletion defers file and evicts older one instead',
        () async {
      final base = DateTime(2026, 12, 20, 12, 0, 0);
      final idA = _hexId(1); // initially oldest: 60 bytes
      final idB = _hexId(2); // initially newer: 60 bytes
      final fA = _putDownload(root, idA, 'a.bin', 60, mtime: base);
      final fB = _putDownload(root, idB, 'b.bin', 60,
          mtime: base.add(const Duration(hours: 1)));

      var aCalls = 0;
      final usage = await sweepDiskCache(
        root,
        busy: (id) {
          if (id == idA) {
            aCalls++;
            // Before idA is deleted, touch idA so it becomes newer than idB.
            if (aCalls == 2) {
              fA.setLastModifiedSync(base.add(const Duration(hours: 5)));
            }
          }
          return false;
        },
        limitBytes: 70,
        now: base.add(const Duration(hours: 6)),
      );

      expect(usage.downloads, 60);
      expect(usage.removed, 60);
      expect(usage.errors, 0);
      expect(fA.existsSync(), isTrue);
      expect(fB.existsSync(), isFalse);
    });

    test('concurrent replacement with symlink or extra file before delete aborts deleting that entry',
        () async {
      final outside = File('${sandbox.path}/ext.txt')
        ..writeAsStringSync('keep');
      final symlinkSwapId = _hexId(1);
      final extraFileId = _hexId(2);

      final fSwap = _putDownload(root, symlinkSwapId, 'swap.bin', 80);
      final fExtra = _putDownload(root, extraFileId, 'one.bin', 90);
      final calls = <String, int>{};

      final usage = await sweepDiskCache(
        root,
        busy: (id) {
          final count = (calls[id] ?? 0) + 1;
          calls[id] = count;
          if (count == 2 && id == symlinkSwapId) {
            fSwap.deleteSync();
            Link(fSwap.path).createSync(outside.path);
          } else if (count == 2 && id == extraFileId) {
            File('${root.path}/$extraFileId/two.bin').writeAsStringSync('2');
          }
          return false;
        },
        clear: DiskGroup.downloads,
      );

      expect(usage.downloads, 0);
      expect(usage.removed, 0);
      expect(usage.errors, 0);
      expect(Link(fSwap.path).existsSync(), isTrue);
      expect(outside.existsSync(), isTrue);
      expect(fExtra.existsSync(), isTrue);
      expect(File('${root.path}/$extraFileId/two.bin').existsSync(), isTrue);
    });

    test('concurrent partner creation on stream orphan prevents orphan deletion',
        () async {
      final id = _hexId(1);
      final chunks = File('${root.path}/$id.chunks')
        ..writeAsBytesSync(List<int>.filled(16, 1));
      var calls = 0;

      final usage = await sweepDiskCache(
        root,
        busy: (checked) {
          if (checked == id) {
            calls++;
            if (calls == 2) {
              File('${root.path}/$id.stream')
                  .writeAsBytesSync(List<int>.filled(128, 2));
            }
          }
          return false;
        },
        limitBytes: 1024,
      );

      expect(usage.removed, 0);
      expect(usage.errors, 0);
      expect(chunks.existsSync(), isTrue);
      expect(File('${root.path}/$id.stream').existsSync(), isTrue);
    });

    test('size shrink before quota deletion avoids deleting once within limit',
        () async {
      final base = DateTime(2026, 12, 20, 12, 0, 0);
      final id = _hexId(1);
      final file = _putDownload(root, id, 'shrink.bin', 200, mtime: base);
      var calls = 0;

      final usage = await sweepDiskCache(
        root,
        busy: (checked) {
          if (checked == id) {
            calls++;
            if (calls == 2) {
              file.writeAsBytesSync(List<int>.filled(50, 0x42));
            }
          }
          return false;
        },
        limitBytes: 100,
      );

      expect(usage.downloads, 50);
      expect(usage.removed, 0);
      expect(usage.errors, 0);
      expect(file.existsSync(), isTrue);
    });

    test('stream pair busy flip and mtime touch before delete protect the pair',
        () async {
      final now = DateTime(2026, 12, 23, 12, 0, 0);
      final busyRaceId = _hexId(1);
      final touchRaceId = _hexId(2);
      final oldMtime = now.subtract(const Duration(days: 10));

      final busyPair = _putStreamPair(
        root,
        busyRaceId,
        streamSize: 100,
        chunksSize: 16,
        streamMtime: oldMtime,
        chunksMtime: oldMtime,
      );
      final touchPair = _putStreamPair(
        root,
        touchRaceId,
        streamSize: 200,
        chunksSize: 20,
        streamMtime: oldMtime,
        chunksMtime: oldMtime,
      );

      final calls = <String, int>{};
      final usage = await sweepDiskCache(
        root,
        busy: (id) {
          final n = (calls[id] ?? 0) + 1;
          calls[id] = n;
          if (id == busyRaceId && n >= 2) return true;
          if (id == touchRaceId && n == 2) {
            touchPair.stream.setLastModifiedSync(now);
          }
          return false;
        },
        maxAge: const Duration(days: 7),
        now: now,
      );

      expect(usage.streams, 116 + 220);
      expect(usage.removed, 0);
      expect(usage.errors, 0);
      expect(busyPair.stream.existsSync(), isTrue);
      expect(busyPair.chunks.existsSync(), isTrue);
      expect(touchPair.stream.existsSync(), isTrue);
      expect(touchPair.chunks.existsSync(), isTrue);
    });

    test('root replaced with symlink mid-sweep aborts without touching symlink target',
        () async {
      final id = _hexId(1);
      _putDownload(root, id, 'a.bin', 64);

      final victim = Directory('${sandbox.path}/victim')..createSync();
      final victimFile = _putDownload(victim, id, 'a.bin', 64);

      var calls = 0;
      final usage = await sweepDiskCache(
        root,
        busy: (checked) {
          if (checked == id) {
            calls++;
            if (calls == 1) {
              // Swap root with a symlink to victim before deletion phase runs.
              final moved = '${sandbox.path}/moved-root';
              root.renameSync(moved);
              Link(root.path).createSync(victim.path);
            }
          }
          return false;
        },
        clear: DiskGroup.downloads,
      );

      expect(usage.removed, 0);
      expect(usage.errors, greaterThanOrEqualTo(1));
      expect(victimFile.existsSync(), isTrue);
    });

    test('sweeps larger batches cleanly across event-loop yields', () async {
      final base = DateTime(2026, 12, 20, 0, 0, 0);
      for (var i = 0; i < 40; i++) {
        _putDownload(
          root,
          _hexId(i + 1),
          'f$i.bin',
          100,
          mtime: base.add(Duration(minutes: i)),
        );
      }

      final usage = await sweepDiskCache(
        root,
        busy: (_) => false,
        limitBytes: 1000,
      );

      expect(usage.downloads, 1000);
      expect(usage.removed, 3000);
      expect(usage.errors, 0);
      // Oldest 30 evicted, newest 10 kept.
      expect(Directory('${root.path}/${_hexId(1)}').existsSync(), isFalse);
      expect(Directory('${root.path}/${_hexId(30)}').existsSync(), isFalse);
      expect(Directory('${root.path}/${_hexId(31)}').existsSync(), isTrue);
      expect(Directory('${root.path}/${_hexId(40)}').existsSync(), isTrue);
    });
  });

  group('I/O error tolerance', () {
    bool isNonRootPosix() {
      if (!(Platform.isLinux || Platform.isMacOS)) return false;
      final res = Process.runSync('id', ['-u']);
      return res.exitCode == 0 && res.stdout.toString().trim() != '0';
    }

    test('unreadable root returns error without throwing', () async {
      if (!isNonRootPosix()) return;
      Process.runSync('chmod', ['000', root.path]);
      addTearDown(() => Process.runSync('chmod', ['700', root.path]));

      final usage = await sweepDiskCache(
        root,
        busy: (_) => false,
        clear: DiskGroup.downloads,
      );

      expect(usage.downloads, 0);
      expect(usage.streams, 0);
      expect(usage.removed, 0);
      expect(usage.errors, 1);
    });

    test('read-only download directory records delete failure and continues sweeping others',
        () async {
      if (!isNonRootPosix()) return;
      final lockedId = _hexId(1);
      final okId = _hexId(2);
      final lockedFile = _putDownload(root, lockedId, 'locked.bin', 120);
      final okFile = _putDownload(root, okId, 'ok.bin', 80);
      final lockedDir = Directory('${root.path}/$lockedId');

      Process.runSync('chmod', ['500', lockedDir.path]);
      addTearDown(() => Process.runSync('chmod', ['700', lockedDir.path]));

      final usage = await sweepDiskCache(
        root,
        busy: (_) => false,
        clear: DiskGroup.downloads,
      );

      expect(usage.downloads, 120);
      expect(usage.removed, 80);
      expect(usage.errors, 1);
      expect(lockedFile.existsSync(), isTrue);
      expect(okFile.existsSync(), isFalse);
    });
  });
}
