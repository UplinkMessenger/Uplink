import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:uplink_crypto/crypto.dart' show NetCrypto, NetKeys;
import 'package:uplink_crypto/file_seal.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/files/chat_uploads.dart' show OutgoingFile;
import 'package:ghost_messaging/voice/voice.dart' show VoiceChannel;

/// A relay that takes uploads, and answers [odd] of its own requests with something no relay says.
class _Relay {
  _Relay(this.http);
  final HttpServer http;
  String? odd;
  final blobs = <String, BytesBuilder>{};

  static Future<_Relay> start() async {
    final r = _Relay(await HttpServer.bind('127.0.0.1', 0));
    r.http.listen((q) async {
      final body = Uint8List.fromList([await for (final part in q) ...part]);
      final path = q.uri.pathSegments;
      final String step;
      Object answer;
      if (q.method == 'POST' && path.last == 'blobs') {
        step = 'room';
        final id = '${r.blobs.length}'.padLeft(32, '0');
        r.blobs[id] = BytesBuilder();
        answer = {'id': id};
      } else if (q.method == 'PUT' && path.contains('blobs')) {
        step = 'piece';
        final blob = r.blobs[path.last]!;
        if (r.odd != step) blob.add(body);
        answer = {'have': blob.length};
      } else if (q.method == 'GET' && path.contains('blobs')) {
        step = 'state';
        answer = {'have': r.blobs[path[path.length - 2]]!.length, 'size': 1 << 30, 'done': false};
      } else if (path.last == 'done') {
        step = 'done';
        answer = <String, Object>{};
      } else {
        step = 'space';
        answer = {'seq': 0, 'used': 0, 'quota': 0, 'maxFile': 0, 'files': 0};
      }
      if (r.odd == step) answer = {'id': 7, 'have': 'some', 'seq': <int>[], 'used': 'much'};
      q.response.headers.contentType = ContentType.json;
      q.response.write(jsonEncode(answer));
      await q.response.close();
    });
    return r;
  }
}

void main() {
  late Directory tmp;
  late _Relay relay;
  late FilesStore store;
  late VoiceChannel space;

  setUp(() async {
    HttpOverrides.global = null;
    tmp = Directory.systemTemp.createTempSync('upload-faults');
    relay = await _Relay.start();
    final me = KeysSigner(NetKeys.generate());
    store = FilesStore.forTest(base: Uri.parse('http://127.0.0.1:${relay.http.port}/files'), signer: me, data: Directory('${tmp.path}/data'));
    space = VoiceChannel.make('Trip', owner: NetCrypto.hex(me.publicKey));
  });
  tearDown(() async {
    await relay.http.close(force: true);
    tmp.deleteSync(recursive: true);
  });

  OutgoingFile file(String name, int size) {
    final f = File('${tmp.path}/$name')..writeAsBytesSync(Uint8List(size)..fillRange(0, size, 7));
    return OutgoingFile(path: f.path, name: name, size: size, mime: 'application/octet-stream');
  }

  Future<SpaceFile> send(OutgoingFile f) =>
      store.uploadForChat(space, f, byName: 'Me', thumbMost: 0, moved: () {}).timeout(const Duration(seconds: 10));

  for (final step in ['space', 'room', 'piece']) {
    test('an answer to "$step" that no relay gives stops the upload with Try again, and trying again sends it', () async {
      relay.odd = step;
      final f = file('photo.bin', 300 * 1024), after = file('after.bin', 10);
      final first = send(f), second = send(after);
      // The message waiting on it is told, rather than never.
      await expectLater(first, throwsA(isA<FilesError>().having((e) => e.message, 'why', 'It didn\'t go up. Try again.')));
      expect(f.retryable, isTrue);
      // Neither is the one behind it left standing.
      await expectLater(second, throwsA(isA<FilesError>()));
      expect(store.transfers.map((t) => t.state), everyElement(TransferState.failed));

      relay.odd = null;
      for (final again in [f, after]) {
        final got = await send(again);
        final plain = FileSeal.openRun(OpenRun(key: got.key, prefix: got.prefix, fileId: got.id, size: got.size, first: 0, sealed: relay.blobs[got.id]!.toBytes()));
        expect(plain, orderedEquals(File(again.path).readAsBytesSync()));
      }
    });
  }
}
