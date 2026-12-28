// Explicit desktop integration probe. Run with UPLINK_TORRENTS_BIN pointing
// at the debug helper. No magnet lookup, tracker, peer or upload is involved.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/profile.dart';
import 'package:ghost_messaging/torrents/transfers.dart';
import 'package:ghost_messaging/torrents/worker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the packaged desktop protocol reviews, saves, reopens and checks a snapshot offline', () async {
    final binary = Platform.environment['UPLINK_TORRENTS_BIN'];
    expect(binary, isNotNull, reason: 'Set UPLINK_TORRENTS_BIN to the absolute path of the debug helper.');
    expect(File(binary!).isAbsolute && File(binary).existsSync(), isTrue);
    final original = DeskProfile.active;
    final root = Directory.systemTemp.createTempSync('torrent-probe-');
    final profile = Directory('${root.path}/profile')..createSync();
    DeskProfile.activate(DeskProfile(dataDir: profile, cacheDir: profile, stateDir: profile, isolated: true));
    final source = Directory('${root.path}/source')..createSync();
    final to = Directory('${root.path}/output')..createSync();
    File('${source.path}/first.txt').writeAsStringSync('day one');
    File('${source.path}/second.txt').writeAsStringSync('day two');
    File('${source.path}/.hidden').writeAsStringSync('private');
    final worker = DesktopTorrentWorker('probe');
    final session = TorrentTransfers(worker, allowed: () => true, watch: const []);
    final reopened = DesktopTorrentWorker('probe');
    try {
      final preview = await session.snapshot(source: source.path, name: 'Workshop');
      expect(preview.name, 'Workshop');
      expect(preview.files.map((f) => f.path), unorderedEquals(['first.txt', 'second.txt']));
      expect(preview.magnet, startsWith('magnet:?'));
      final torrent = File('${to.path}/workshop.torrent');
      await session.save(preview, torrent.path);
      await session.discard(preview);
      expect(torrent.lengthSync(), greaterThan(0));
      final read = await session.inspect(torrent.path);
      expect(read.magnet, isNull);
      expect(read.files, preview.files);
      final id = read.files.first.index;
      final check = await session.preflight(read, [id], directory: to.path, saveAs: 'session.txt');
      expect(check.fits, isTrue);
      expect(check.bytes, 7);
      final untouched = File('${to.path}/session.txt')..writeAsStringSync('other file');
      final conflict = await session.preflight(read, [id], directory: to.path, saveAs: 'session.txt');
      expect(conflict.conflicts, ['session.txt']);
      expect(untouched.readAsStringSync(), 'other file');
      await expectLater(session.preflight(read, [id], directory: to.path, saveAs: '../bad.txt'),
        throwsA(isA<TorrentFailure>().having((e) => e.code, 'code', 'unsafePath')));
      await session.refresh();
      expect(session.jobs, isEmpty);
      await worker.close();
      final reply = await reopened.request('jobs', {});
      expect(reply['jobs'], isEmpty);
    } finally {
      await worker.close();
      await reopened.close();
      session.dispose();
      DeskProfile.activate(original);
      root.deleteSync(recursive: true);
    }
  });
}
