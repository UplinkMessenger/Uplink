// Desktop updates that fetch only the changed parts of a file (lib/desktop/update_chunks.dart), with every way back to
// a full download. The native engine's tests run only with UPLINK_UPDATE_TEST_LIBRARY defined, as pr-ci.yml does.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/update_chunks.dart';
import 'package:ghost_messaging/desktop/updates.dart';
import 'package:ghost_messaging/desktop/update_native.dart';
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:pointycastle/digests/sha256.dart';

Uint8List _deterministicBytes(int length, [int seed = 0x12345678]) {
  final out = Uint8List(length);
  var s = seed & 0xffffffff;
  for (var i = 0; i < length; i++) {
    s = ((s * 1664525) + 1013904223) & 0xffffffff;
    out[i] = (s >> 24) & 0xff;
  }
  return out;
}

String _sha256(Uint8List bytes) {
  final d = SHA256Digest();
  final out = Uint8List(d.digestSize);
  d.update(bytes, 0, bytes.length);
  d.doFinal(out, 0);
  return out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

class _FakeHost implements UpdateHost {
  _FakeHost(this.here);
  final InstalledMac here;
  final handed = <(String, String, int, int)>[];

  @override
  Future<InstalledMac?> installed() async => here;

  @override
  Future<String> install(String path, {required String sha256, required int bytes}) async {
    final file = File(path);
    if (!file.existsSync() || file.lengthSync() != bytes) return 'size mismatch';
    if (await fileSha256(file) != sha256.toLowerCase()) return 'hash mismatch';
    handed.add((path, sha256, bytes, file.lengthSync()));
    return 'ready';
  }

  @override
  Future<String> restart() async => 'restarting';
}

void main() {
  test('FastCDC-32 and UCMAP01 match the shared Node and Kotlin golden vector', () {
    final data = _deterministicBytes(200000);
    final map = UpdateChunkMap.fromBytes(data);
    final encoded = map.encode();

    expect(FastCdc32.gearTable[0], 5797898);
    expect(FastCdc32.gearTable[255], 3360335779);
    expect(map.fileSha256, '963f21c518dd9b178077d6e9124a0a716d9b3b7115f994ee8eaf2c5f18c16652');
    expect(map.chunks.map((c) => c.length).toList(), [72931, 39793, 68919, 18357]);
    expect(encoded.length, 208);
    expect(_sha256(encoded), '1c3ec3f7479a8838d7ad41d960a4558c365d6ee06f29243449dbe5df53e119db');

    final parsed = UpdateChunkMap.parse(encoded, expectedSize: data.length, expectedSha256: map.fileSha256);
    expect(parsed.chunks.length, 4);
    expect(parsed.fileSize, data.length);
    expect(parsed.fileSha256, map.fileSha256);
  });

  test('the native engine stages all matching chunks and hashes the result', () async {
    final dir = Directory.systemTemp.createTempSync('ucm-native');
    addTearDown(() => dir.deleteSync(recursive: true));
    final data = _deterministicBytes(1200000);
    final map = UpdateChunkMap.fromBytes(data);
    final base = File('${dir.path}/old ü.zip')..writeAsBytesSync(data);
    final partial = File('${dir.path}/new.zip.part');
    final paths = [partial.path, base.path];
    final flags = await stageUpdate(paths, map.encode(), map.chunks.length);
    expect(flags, List.filled(map.chunks.length, 1));
    expect(await nativeUpdateDigest(partial.path), map.fileSha256);
    expect(await stageUpdate(paths, map.encode(), map.chunks.length), isNull, reason: 'never overwrite an existing file');
  }, skip: !const bool.hasEnvironment('UPLINK_UPDATE_TEST_LIBRARY'));

  test('a network\'s helper is checked by the native engine on Windows and Linux before every start', () async {
    final root = Directory.systemTemp.createTempSync('helper-native');
    addTearDown(() => root.deleteSync(recursive: true));
    final helper = _deterministicBytes(3 << 20), sha = NetCrypto.hex(SHA256Digest().process(helper));
    var fetched = 0;
    HelperStore on(String platform) => HelperStore(
          pins: {'$platform/discord': HelperPin(file: 'discord-sidecar', version: 'abc1234', sha256: sha, bytes: helper.length)},
          root: Directory('${root.path}/$platform'),
          platform: platform,
          fetch: (url, path, {most, required got, required stop}) async {
            fetched++;
            (File('$path.part')..parent.createSync(recursive: true)).writeAsBytesSync(helper);
          },
        );
    final before = HelperStore.hashedInDart;
    for (final platform in ['linux-x64', 'windows-arm64']) {
      final store = on(platform);
      fetched = 0;
      final path = (await store.ensure('discord'))!;
      expect(await store.ensure('discord'), path);
      expect(fetched, 1);
      File(path).writeAsBytesSync(Uint8List.fromList(helper)..[helper.length ~/ 2] ^= 1);
      expect(await store.ensure('discord'), path);
      expect(fetched, 2, reason: 'changed, it is thrown away and fetched again');
      expect(listEquals(File(path).readAsBytesSync(), helper), isTrue);
    }
    expect(HelperStore.hashedInDart, before);
    expect(await on('android-arm64').ensure('discord'), isNotNull);
    expect(HelperStore.hashedInDart, before + 1, reason: 'a phone has no such library to ask yet');
  }, skip: !const bool.hasEnvironment('UPLINK_UPDATE_TEST_LIBRARY'));

  test('ChunkMapRef.tryParse enforces same-origin, size bounds, and hex digest', () {
    final feed = Uri.parse('https://satellite.im/linux.json');
    final sha = 'a' * 64;
    final ok = ChunkMapRef.tryParse({'url': 'chunks/$sha.ucm', 'bytes': 208, 'sha256': sha.toUpperCase()}, feed);
    expect(ok, isNotNull);
    expect(ok!.url, Uri.parse('https://satellite.im/chunks/$sha.ucm'));
    expect(ok.sha256, sha);

    // Cross-origin, scheme downgrade, bad size, bad hash -> safely ignored (null).
    expect(ChunkMapRef.tryParse({'url': 'https://evil.example/chunks/$sha.ucm', 'bytes': 208, 'sha256': sha}, feed), isNull);
    expect(ChunkMapRef.tryParse({'url': 'http://satellite.im/chunks/$sha.ucm', 'bytes': 208, 'sha256': sha}, feed), isNull);
    expect(ChunkMapRef.tryParse({'url': 'chunks/$sha.ucm', 'bytes': 10, 'sha256': sha}, feed), isNull);
    expect(ChunkMapRef.tryParse({'url': 'chunks/$sha.ucm', 'bytes': (5 << 20), 'sha256': sha}, feed), isNull);
    expect(ChunkMapRef.tryParse({'url': 'chunks/$sha.ucm', 'bytes': 208, 'sha256': 'xyz'}, feed), isNull);
    expect(ChunkMapRef.tryParse('not-a-map', feed), isNull);
  });

  group('incremental reconstruction, savings, and fallbacks', () {
    late Directory dir;
    late HttpServer server;
    late Uint8List v1Bytes;
    late Uint8List v2Bytes;
    late Uint8List v2MapBytes;
    late String v2Sha;
    late String v2MapSha;
    late Uri baseUri;

    var artifactGets = 0;
    var rangeGets = 0;
    var fullGets = 0;
    var chunkMapGets = 0;
    var artifactBytesServed = 0;
    var chunkMapStatus = 200;
    var corruptChunkMap = false;
    var ignoreRanges = false;
    var badContentRange = false;
    var corruptRangeOnce = false;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('desk-inc-update');
      // Build ~2.1 MiB v1 and v2 with an insertion in the middle (~80% content shared, shifted offsets).
      final head = _deterministicBytes(900 * 1024, 0x10101010);
      final mid1 = _deterministicBytes(150 * 1024, 0x20202020);
      final mid2 = _deterministicBytes(220 * 1024, 0x30303030);
      final tail = _deterministicBytes(1000 * 1024, 0x40404040);
      v1Bytes = Uint8List.fromList([...head, ...mid1, ...tail]);
      v2Bytes = Uint8List.fromList([...head, ...mid2, ...tail]);
      final v2Map = UpdateChunkMap.fromBytes(v2Bytes);
      v2MapBytes = v2Map.encode();
      v2Sha = v2Map.fileSha256;
      v2MapSha = _sha256(v2MapBytes);

      artifactGets = 0;
      rangeGets = 0;
      fullGets = 0;
      chunkMapGets = 0;
      artifactBytesServed = 0;
      chunkMapStatus = 200;
      corruptChunkMap = false;
      ignoreRanges = false;
      badContentRange = false;
      corruptRangeOnce = false;

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUri = Uri.parse('http://127.0.0.1:${server.port}');
      server.listen((req) async {
        final path = req.uri.path;
        if (path == '/chunks/$v2Sha.ucm') {
          chunkMapGets++;
          if (chunkMapStatus != 200) {
            req.response.statusCode = chunkMapStatus;
          } else if (corruptChunkMap) {
            final mutated = Uint8List.fromList(v2MapBytes)..[0] = 0x00;
            req.response.add(mutated);
          } else {
            req.response.add(v2MapBytes);
          }
        } else if (path == '/artifact.bin') {
          artifactGets++;
          final range = req.headers.value(HttpHeaders.rangeHeader);
          if (range == null || ignoreRanges) {
            fullGets++;
            artifactBytesServed += v2Bytes.length;
            req.response.add(v2Bytes);
          } else {
            rangeGets++;
            final parts = range.substring('bytes='.length).split('-').map(int.parse).toList();
            final start = parts[0], end = parts[1];
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(HttpHeaders.etagHeader, '"v2"');
            if (badContentRange) {
              req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes ${start + 1}-$end/${v2Bytes.length}');
            } else {
              req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/${v2Bytes.length}');
            }
            final slice = Uint8List.fromList(Uint8List.sublistView(v2Bytes, start, end + 1));
            if (corruptRangeOnce) {
              corruptRangeOnce = false;
              slice[0] ^= 0xff;
            }
            artifactBytesServed += slice.length;
            req.response.add(slice);
          }
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      dir.deleteSync(recursive: true);
    });

    test('reconstructs v2 byte-for-byte from cached v1 with >65% download savings and monotonic progress', () async {
      final baseFile = File('${dir.path}/v1.bin')..writeAsBytesSync(v1Bytes);
      final outFile = File('${dir.path}/v2.bin.part');
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final progress = <int>[];
      final outcome = await downloadIncrementalUpdate(
        client: client,
        artifactUrl: baseUri.resolve('/artifact.bin'),
        bytes: v2Bytes.length,
        sha256: v2Sha,
        chunks: ChunkMapRef(url: baseUri.resolve('/chunks/$v2Sha.ucm'), bytes: v2MapBytes.length, sha256: v2MapSha),
        baseFiles: [baseFile],
        outFile: outFile,
        onProgress: progress.add,
      );

      expect(outcome.usedIncremental, isTrue, reason: outcome.fallbackReason);
      expect(chunkMapGets, 1);
      expect(rangeGets, greaterThan(0));
      expect(artifactGets, rangeGets);
      expect(fullGets, 0);
      expect(artifactBytesServed, lessThan((v2Bytes.length * 0.35).floor()), reason: 'must save >65% bandwidth');
      expect(outcome.reusedBytes + outcome.downloadedBytes, v2Bytes.length);
      expect(listEquals(outFile.readAsBytesSync(), v2Bytes), isTrue);
      expect(progress, isNotEmpty);
      expect(progress.last, v2Bytes.length);
      for (var i = 1; i < progress.length; i++) {
        expect(progress[i], greaterThanOrEqualTo(progress[i - 1]));
      }
    });

    test('falls back cleanly on 404 chunk map, corrupt map, ignored Range, bad Content-Range, wrong base, or tampered range', () async {
      final baseFile = File('${dir.path}/v1.bin')..writeAsBytesSync(v1Bytes);
      final wrongBase = File('${dir.path}/wrong.bin')..writeAsBytesSync(_deterministicBytes(v1Bytes.length, 0x99999999));

      Future<IncrementalOutcome> runCase({List<File>? bases}) async {
        final outFile = File('${dir.path}/out-${DateTime.now().microsecondsSinceEpoch}.part');
        final client = HttpClient();
        try {
          return await downloadIncrementalUpdate(
            client: client,
            artifactUrl: baseUri.resolve('/artifact.bin'),
            bytes: v2Bytes.length,
            sha256: v2Sha,
            chunks: ChunkMapRef(url: baseUri.resolve('/chunks/$v2Sha.ucm'), bytes: v2MapBytes.length, sha256: v2MapSha),
            baseFiles: bases ?? [baseFile],
            outFile: outFile,
            onProgress: (_) {},
          );
        } finally {
          client.close(force: true);
          if (outFile.existsSync()) outFile.deleteSync();
        }
      }

      // 1. 404 chunk map
      chunkMapStatus = 404;
      expect((await runCase()).usedIncremental, isFalse);
      chunkMapStatus = 200;

      // 2. Corrupt chunk map bytes (fails map SHA-256)
      corruptChunkMap = true;
      expect((await runCase()).usedIncremental, isFalse);
      corruptChunkMap = false;

      // 3. Server ignores Range (returns 200 OK)
      ignoreRanges = true;
      expect((await runCase()).usedIncremental, isFalse);
      ignoreRanges = false;

      // 4. Server returns wrong Content-Range
      badContentRange = true;
      expect((await runCase()).usedIncremental, isFalse);
      badContentRange = false;

      // 5. Completely unrelated base file (0% reuse)
      expect((await runCase(bases: [wrongBase])).usedIncremental, isFalse);

      // 6. Tampered range response fails full assembled SHA-256 check
      corruptRangeOnce = true;
      expect((await runCase()).usedIncremental, isFalse);
    });
  });

  group('MacUpdates end-to-end multi-release incremental updates', () {
    late Directory dir;
    late HttpServer server;
    late Uri feedUri;
    late Map<String, Uint8List> files;
    late Map<String, Object?> currentFeed;
    var rangeRequests = 0;
    var fullRequests = 0;
    var totalArtifactBytes = 0;
    var chunkMapRequests = 0;
    var failChunkMaps = false;
    var wrongContentRange = false;
    var corruptRangeOnce = false;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('desk-e2e-inc');
      files = {};
      currentFeed = {};
      rangeRequests = 0;
      fullRequests = 0;
      totalArtifactBytes = 0;
      chunkMapRequests = 0;
      failChunkMaps = false;
      wrongContentRange = false;
      corruptRangeOnce = false;

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      feedUri = Uri.parse('http://127.0.0.1:${server.port}/feed.json');
      server.listen((req) async {
        final path = req.uri.path;
        if (path == '/feed.json') {
          req.response.write(jsonEncode(currentFeed));
        } else if (path.startsWith('/chunks/')) {
          chunkMapRequests++;
          final body = files[path];
          if (failChunkMaps || body == null) {
            req.response.statusCode = 404;
          } else {
            req.response.add(body);
          }
        } else if (files.containsKey(path)) {
          final body = files[path]!;
          final range = req.headers.value(HttpHeaders.rangeHeader);
          if (range == null) {
            fullRequests++;
            totalArtifactBytes += body.length;
            req.response.add(body);
          } else {
            rangeRequests++;
            final parts = range.substring('bytes='.length).split('-').map(int.parse).toList();
            final start = parts[0], end = parts[1];
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(HttpHeaders.etagHeader, '"rel"');
            req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes ${wrongContentRange ? start + 1 : start}-$end/${body.length}');
            final slice = Uint8List.fromList(Uint8List.sublistView(body, start, end + 1));
            if (corruptRangeOnce) {
              corruptRangeOnce = false;
              slice[0] ^= 0xff;
            }
            totalArtifactBytes += slice.length;
            req.response.add(slice);
          }
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      dir.deleteSync(recursive: true);
    });

    Map<String, Object?> publishArtifact(String urlPath, Uint8List data, {required String version, required int build, NetKeys? signKey, String? signedAs}) {
      final map = UpdateChunkMap.fromBytes(data);
      final encodedMap = map.encode();
      final mapSha = _sha256(encodedMap);
      final mapUrl = 'chunks/${map.fileSha256}.ucm';
      files['/$urlPath'] = data;
      files['/$mapUrl'] = encodedMap;
      final entry = <String, Object?>{
        'version': version,
        'versionCode': build,
        'url': urlPath,
        'bytes': data.length,
        'sha256': map.fileSha256,
        'chunks': {'url': mapUrl, 'bytes': encodedMap.length, 'sha256': mapSha},
      };
      if (signKey != null && signedAs != null) {
        final parsed = MacRelease.parse(jsonEncode(entry), feedUri)!;
        entry['sig'] = NetCrypto.hex(NetCrypto.sign(signKey, UpdateSignature.statement(signedAs, parsed)));
      }
      return entry;
    }

    test('macOS v1 -> v2 -> v3 caches v2 and reuses it incrementally for v3, pruning old cache afterwards', () async {
      final shared1 = _deterministicBytes(900 * 1024, 0x55555555);
      final shared2 = _deterministicBytes(900 * 1024, 0x66666666);
      final v2 = Uint8List.fromList([...shared1, ..._deterministicBytes(150 * 1024, 0x1111), ...shared2]);
      final v3 = Uint8List.fromList([...shared1, ..._deterministicBytes(180 * 1024, 0x2222), ...shared2]);
      final cacheDir = '${dir.path}/mac-updates';

      // v1 -> v2 (no prior cached package: full download, zero chunk map requests).
      currentFeed = publishArtifact('ghost-messaging-mac.zip', v2, version: '0.15.13', build: 500);
      final host1 = _FakeHost(InstalledMac(version: '0.15.12', build: 499, dir: cacheDir));
      final u1 = MacUpdates(feed: feedUri, host: host1, every: const Duration(days: 1));
      addTearDown(u1.dispose);
      await u1.startChecking();
      expect(u1.phase, MacUpdatePhase.ready);
      expect(chunkMapRequests, 0, reason: 'do not fetch chunk map when no local base package exists');
      expect(fullRequests, 1);
      expect(File('$cacheDir/ghost-messaging-mac-500.zip').existsSync(), isTrue);

      // v2 -> v3 (reuses cached v2 zip incrementally, then deletes v2 zip).
      fullRequests = 0;
      rangeRequests = 0;
      totalArtifactBytes = 0;
      currentFeed = publishArtifact('ghost-messaging-mac.zip', v3, version: '0.15.14', build: 501);
      final host2 = _FakeHost(InstalledMac(version: '0.15.13', build: 500, dir: cacheDir));
      final u2 = MacUpdates(feed: feedUri, host: host2, every: const Duration(days: 1));
      addTearDown(u2.dispose);
      await u2.startChecking();
      expect(u2.phase, MacUpdatePhase.ready, reason: u2.problem);
      expect(chunkMapRequests, 1);
      expect(rangeRequests, greaterThan(0));
      expect(fullRequests, 0);
      expect(totalArtifactBytes, lessThan((v3.length * 0.35).floor()));
      expect(listEquals(File('$cacheDir/ghost-messaging-mac-501.zip').readAsBytesSync(), v3), isTrue);
      expect(File('$cacheDir/ghost-messaging-mac-500.zip').existsSync(), isFalse, reason: 'old cached archive pruned after verified upgrade');
    });

    test('Windows signed feed with chunks works incrementally, and unsigned feed with chunks is still refused', () async {
      final key = NetKeys.generate();
      final keys = [NetCrypto.hex(key.public)];
      final local = '${dir.path}/win-local';
      final shared = _deterministicBytes(1600 * 1024, 0x77777777);
      final v2 = Uint8List.fromList([...shared, ..._deterministicBytes(200 * 1024, 0xaaaa)]);
      final v3 = Uint8List.fromList([...shared, ..._deterministicBytes(210 * 1024, 0xbbbb)]);

      // Unsigned feed WITH chunks must still be refused before any chunk map or artifact request.
      currentFeed = publishArtifact('ghost-messaging-setup.exe', v2, version: '0.15.13', build: 500);
      final unsignedHost = WindowsUpdateHost(env: {'LOCALAPPDATA': local}, exe: '$local\\Programs\\Ghost Messaging\\ghost_messaging.exe', build: 499, version: '0.15.12', launch: (_) async {}, quit: () {});
      final uUnsigned = MacUpdates(feed: feedUri, host: unsignedHost, every: const Duration(days: 1), keys: keys);
      addTearDown(uUnsigned.dispose);
      await uUnsigned.startChecking();
      expect(uUnsigned.phase, MacUpdatePhase.manual);
      expect(chunkMapRequests, 0);
      expect(fullRequests, 0);
      expect(rangeRequests, 0);

      // Signed v1 -> v2 -> v3.
      currentFeed = publishArtifact('ghost-messaging-setup.exe', v2, version: '0.15.13', build: 500, signKey: key, signedAs: UpdateSignature.windows);
      final h1 = WindowsUpdateHost(env: {'LOCALAPPDATA': local}, exe: '$local\\Programs\\Ghost Messaging\\ghost_messaging.exe', build: 499, version: '0.15.12', launch: (_) async {}, quit: () {});
      final u1 = MacUpdates(feed: feedUri, host: h1, every: const Duration(days: 1), keys: keys);
      addTearDown(u1.dispose);
      await u1.startChecking();
      expect(u1.phase, MacUpdatePhase.ready, reason: u1.problem);

      fullRequests = 0;
      rangeRequests = 0;
      totalArtifactBytes = 0;
      currentFeed = publishArtifact('ghost-messaging-setup.exe', v3, version: '0.15.14', build: 501, signKey: key, signedAs: UpdateSignature.windows);
      final h2 = WindowsUpdateHost(env: {'LOCALAPPDATA': local}, exe: '$local\\Programs\\Ghost Messaging\\ghost_messaging.exe', build: 500, version: '0.15.13', launch: (_) async {}, quit: () {});
      final u2 = MacUpdates(feed: feedUri, host: h2, every: const Duration(days: 1), keys: keys);
      addTearDown(u2.dispose);
      await u2.startChecking();
      expect(u2.phase, MacUpdatePhase.ready, reason: u2.problem);
      expect(rangeRequests, greaterThan(0));
      expect(fullRequests, 0);
      expect(totalArtifactBytes, lessThan((v3.length * 0.30).floor()));
    });

    test('Linux folder (.tar.gz) keeps verified archive in cache and reuses it incrementally on next release', () async {
      final key = NetKeys.generate();
      final keys = [NetCrypto.hex(key.public)];
      final app = Directory('${dir.path}/apps/ghost-messaging')..createSync(recursive: true);
      File('${app.path}/ghost-messaging').writeAsStringSync('v1');

      // Create two real rsyncable tar.gz bundles sharing a large unchanged binary blob.
      final sharedLib = _deterministicBytes(1800 * 1024, 0x31415926);
      Uint8List makeTar(String tag, Uint8List changed) {
        final stage = Directory('${dir.path}/stage-$tag/ghost-messaging')..createSync(recursive: true);
        File('${stage.path}/ghost-messaging').writeAsBytesSync(changed);
        File('${stage.path}/libshared.so').writeAsBytesSync(sharedLib);
        final out = File('${dir.path}/bundle-$tag.tar.gz');
        final res = Process.runSync('sh', [
          '-c',
          'tar -C "${dir.path}/stage-$tag" --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -cf - ghost-messaging | gzip -n --rsyncable > "${out.path}"',
        ]);
        expect(res.exitCode, 0, reason: '${res.stderr}');
        return out.readAsBytesSync();
      }

      final tarV2 = makeTar('v2', _deterministicBytes(120 * 1024, 0x11));
      final tarV3 = makeTar('v3', _deterministicBytes(120 * 1024, 0x22));

      Map<String, Object?> linuxFeedFor(Uint8List tarBytes, String version, int build) {
        final tarEntry = publishArtifact('ghost-messaging-linux-x64.tar.gz', tarBytes, version: version, build: build);
        final debDummy = _deterministicBytes(1100 * 1024, 0x99);
        final root = publishArtifact('ghost-messaging-linux.deb', debDummy, version: version, build: build, signKey: key, signedAs: UpdateSignature.linuxDeb);
        final tarMap = <String, Object?>{
          'url': tarEntry['url'],
          'bytes': tarEntry['bytes'],
          'sha256': tarEntry['sha256'],
          'chunks': tarEntry['chunks'],
        };
        final full = {...root, 'tar': tarMap};
        final parsedTar = MacRelease.parse(jsonEncode(full), feedUri, part: 'tar')!;
        tarMap['sig'] = NetCrypto.hex(NetCrypto.sign(key, UpdateSignature.statement(UpdateSignature.linuxTar, parsedTar)));
        return full;
      }

      final env = {'XDG_CACHE_HOME': '${dir.path}/xdg-cache'};
      // v1 -> v2
      currentFeed = linuxFeedFor(tarV2, '0.15.13', 500);
      final h1 = LinuxUpdateHost(env: env, exe: '${app.path}/ghost-messaging', build: 499, version: '0.15.12', launch: (_) async {}, quit: () {});
      final u1 = MacUpdates(feed: feedUri, host: h1, part: h1.part, every: const Duration(days: 1), keys: keys);
      addTearDown(u1.dispose);
      await u1.startChecking();
      expect(u1.phase, MacUpdatePhase.ready, reason: u1.problem);
      expect(await h1.restart(), 'restarting');

      // v2 -> v3: verified v2 tar.gz was kept in cache and is reused incrementally.
      fullRequests = 0;
      rangeRequests = 0;
      totalArtifactBytes = 0;
      currentFeed = linuxFeedFor(tarV3, '0.15.14', 501);
      final h2 = LinuxUpdateHost(env: env, exe: '${app.path}/ghost-messaging', build: 500, version: '0.15.13', launch: (_) async {}, quit: () {});
      final u2 = MacUpdates(feed: feedUri, host: h2, part: h2.part, every: const Duration(days: 1), keys: keys);
      addTearDown(u2.dispose);
      await u2.startChecking();
      expect(u2.phase, MacUpdatePhase.ready, reason: u2.problem);
      expect(rangeRequests, greaterThan(0));
      expect(fullRequests, 0);
      expect(totalArtifactBytes, lessThan((tarV3.length * 0.35).floor()), reason: 'rsyncable tar.gz should reuse >65%');
    }, skip: !Platform.isLinux);

    for (final hasBase in [true, false]) {
      test('a bad Content-Range on a large update falls back to one plain GET (cached base: $hasBase)', () async {
        final cache = Directory('${dir.path}/range-cache')..createSync();
        final data = _deterministicBytes(9 << 20);
        if (hasBase) File('${cache.path}/app-500.zip').writeAsBytesSync(Uint8List.sublistView(data, 0, 6 << 20));
        currentFeed = publishArtifact('app.zip', data, version: '0.15.14', build: 501);
        wrongContentRange = true;
        final host = _FakeHost(InstalledMac(version: '0.15.13', build: 500, dir: cache.path));
        final updates = MacUpdates(feed: feedUri, host: host, every: const Duration(days: 1));
        addTearDown(updates.dispose);
        await updates.startChecking();
        expect(updates.phase, MacUpdatePhase.ready, reason: updates.problem);
        expect(chunkMapRequests, hasBase ? 1 : 0);
        expect(rangeRequests, 1);
        expect(fullRequests, 1);
        expect(host.handed, hasLength(1));
      });
    }

    test('a rejected full download leaves the prior base available for retry', () async {
      final cache = Directory('${dir.path}/retry-cache')..createSync();
      final previous = File('${cache.path}/app-500.zip')..writeAsBytesSync(_deterministicBytes(1200 * 1024));
      final newData = _deterministicBytes(1300 * 1024);
      currentFeed = publishArtifact('app.zip', newData, version: '0.15.14', build: 501);
      failChunkMaps = true;
      newData[0] ^= 1;
      final host = _FakeHost(InstalledMac(version: '0.15.13', build: 500, dir: cache.path));
      final updates = MacUpdates(feed: feedUri, host: host, every: const Duration(days: 1));
      addTearDown(updates.dispose);
      await updates.startChecking();
      expect(updates.phase, MacUpdatePhase.failed);
      expect(previous.existsSync(), isTrue);
      expect(host.handed, isEmpty);
    });

    test('automatic fallback to full download when chunk map 404s or range bytes fail SHA-256', () async {
      final shared = _deterministicBytes(1400 * 1024, 0x88888888);
      final v2 = Uint8List.fromList([...shared, ..._deterministicBytes(150 * 1024, 0x12)]);
      final v3 = Uint8List.fromList([...shared, ..._deterministicBytes(150 * 1024, 0x34)]);
      final cacheDir = '${dir.path}/fallback-cache';
      Directory(cacheDir).createSync(recursive: true);
      File('$cacheDir/ghost-messaging-mac-500.zip').writeAsBytesSync(v2);

      // Case A: chunk map returns 404 -> falls back seamlessly to full download.
      failChunkMaps = true;
      currentFeed = publishArtifact('ghost-messaging-mac.zip', v3, version: '0.15.14', build: 501);
      final hostA = _FakeHost(InstalledMac(version: '0.15.13', build: 500, dir: cacheDir));
      final uA = MacUpdates(feed: feedUri, host: hostA, every: const Duration(days: 1));
      addTearDown(uA.dispose);
      await uA.startChecking();
      expect(uA.phase, MacUpdatePhase.ready, reason: uA.problem);
      expect(chunkMapRequests, 1);
      expect(fullRequests, 1);
      expect(listEquals(File(hostA.handed.single.$1).readAsBytesSync(), v3), isTrue);

      // Case B: tampered range causes assembled SHA-256 failure -> falls back seamlessly to full download.
      failChunkMaps = false;
      corruptRangeOnce = true;
      fullRequests = 0;
      rangeRequests = 0;
      final cacheDirB = '${dir.path}/fallback-cache-b';
      Directory(cacheDirB).createSync(recursive: true);
      File('$cacheDirB/ghost-messaging-mac-500.zip').writeAsBytesSync(v2);
      final hostB = _FakeHost(InstalledMac(version: '0.15.13', build: 500, dir: cacheDirB));
      final uB = MacUpdates(feed: feedUri, host: hostB, every: const Duration(days: 1));
      addTearDown(uB.dispose);
      await uB.startChecking();
      expect(uB.phase, MacUpdatePhase.ready, reason: uB.problem);
      expect(rangeRequests, greaterThan(0));
      expect(fullRequests, 1);
      expect(listEquals(File(hostB.handed.single.$1).readAsBytesSync(), v3), isTrue);
    });
  });
}
