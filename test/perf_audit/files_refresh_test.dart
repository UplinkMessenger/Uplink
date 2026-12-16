// flutter test --no-pub -r expanded test/perf_audit/files_refresh_test.dart
// Two independent local readers and a writer on an ephemeral loopback relay.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/files_http.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_relay/files.dart';
import 'package:ghost_relay/relay.dart';

class _Trace implements FilesHttp {
  final http = IoFilesHttp();
  final calls = <String>[];
  var failNextInfo = false, splitPage = false, interruptPage = false;

  @override
  Future<FilesAnswer> send(String method, Uri url, Map<String, String> headers, List<int>? body) async {
    final log = url.path.endsWith('/log');
    calls.add(log ? '$method log?${url.query}' : '$method space');
    if (failNextInfo && !log && method == 'GET') {
      failNextInfo = false;
      throw FilesError(0, 'Simulated interruption during metadata refresh');
    }
    if (log && failNextInfo) url = url.replace(queryParameters: {'after': url.queryParameters['after']!});
    if (log && interruptPage) {
      interruptPage = false;
      throw FilesError(0, 'Interrupted second page');
    }
    final result = await http.send(method, url, headers, body);
    if (!log || !splitPage) return result;
    splitPage = false;
    interruptPage = true;
    final page = jsonDecode(await result.body.transform(utf8.decoder).join()) as Map;
    page['ops'] = [(page['ops'] as List).first];
    page['more'] = true;
    page.remove('info');
    return (status: result.status, body: Stream<List<int>>.value(utf8.encode(jsonEncode(page))));
  }

  @override
  void close({bool force = false}) => http.close(force: force);
}

void main() {
  test('refresh round trips and recovery after a missed Files metadata response', () async {
    final dir = await Directory.systemTemp.createTemp('uplink-files-audit-');
    final relay = Relay(files: Files(dir: Directory('${dir.path}/relay')));
    final stores = <FilesStore>[];
    addTearDown(() async {
      for (final store in stores) {
        await store.clear();
      }
      await relay.stop();
      await dir.delete(recursive: true);
    });
    final base = Uri.parse('http://127.0.0.1:${await relay.start(port: 0)}/files');
    final owner = KeysSigner(NetKeys.generate());
    final space = VoiceChannel(
      seed: NetCrypto.hex(NetCrypto.randomBytes(32)),
      name: 'Files',
      kind: SpaceKind.files,
      owner: NetCrypto.hex(owner.publicKey),
    );
    FilesStore device(String name, {KeysSigner? signer, _Trace? trace}) {
      final s = FilesStore.forTest(
        base: base,
        signer: signer ?? KeysSigner(NetKeys.generate()),
        data: Directory('${dir.path}/$name'),
        http: trace == null ? null : () => trace,
      );
      stores.add(s);
      return s;
    }

    final trace = _Trace();
    final writer = device('writer', signer: owner);
    final readerKey = KeysSigner(NetKeys.generate());
    final reader = device('reader', signer: readerKey, trace: trace).of(space);
    await reader.refresh();
    expect(reader.error, isNull);
    stdout.writeln('cold empty refresh ${trace.calls}');
    trace.calls.clear();
    reader.flushKept();
    final before = reader.files;
    await reader.refresh();
    expect(reader.keptWaiting, isFalse);
    expect(identical(reader.files, before), isTrue);
    stdout.writeln('unchanged refresh ${trace.calls}');
    expect(trace.calls, hasLength(1));
    expect(await writer.newFolder(space, 'Photos'), isTrue);
    final control = device('control').of(space);
    await control.refresh();
    expect(control.folders, contains('Photos'));
    trace.calls.clear();
    trace.failNextInfo = true;
    await reader.refresh();
    expect(reader.error, isNotNull);
    expect(reader.seq, 0);
    stdout.writeln('interrupted ${trace.calls} seq=${reader.seq} folders=${reader.folders}');
    trace.calls.clear();
    await reader.refresh();
    expect(reader.error, isNull);
    stdout.writeln('retry ${trace.calls} seq=${reader.seq} folders=${reader.folders} control=${control.folders}');
    expect(reader.folders, control.folders);
    expect(reader.log, hasLength(1));
    reader.flushKept();
    final reopened = device('reader', signer: readerKey).of(space);
    stdout.writeln('from disk seq=${reopened.seq} folders=${reopened.folders}');
    expect(reopened.folders, control.folders);
    await reopened.refresh();
    expect(reopened.error, isNull);
    expect(reopened.folders, control.folders);
    final cache = Directory('${dir.path}/reader/spaces').listSync().whereType<File>().single;
    final saved = jsonDecode(cache.readAsStringSync()) as Map;
    saved['log'] = [];
    cache.writeAsStringSync(jsonEncode(saved));
    final repaired = device('reader', signer: readerKey).of(space);
    expect(repaired.seq, 0);
    await repaired.refresh();
    expect(repaired.folders, control.folders);
    repaired.flushKept();
    expect(await writer.newFolder(space, 'Inbox'), isTrue);
    expect(await writer.newFolder(space, 'New'), isTrue);
    trace.splitPage = true;
    await reader.refresh();
    expect(reader.error, isNotNull);
    expect(reader.seq, 1);
    expect(reader.folders, {'Photos'});
    await reader.refresh();
    expect(reader.error, isNull);
    expect(reader.log.map((op) => op.seq), [1, 2, 3]);
    expect(reader.folders, {'Photos', 'Inbox', 'New'});
    reader.flushKept();
    final gap = jsonDecode(cache.readAsStringSync()) as Map;
    (gap['log'] as List).removeAt(1);
    cache.writeAsStringSync(jsonEncode(gap));
    final truncated = device('reader', signer: readerKey).of(space);
    expect(truncated.seq, 1);
    await truncated.refresh();
    expect(truncated.folders, reader.folders);
    expect(truncated.log.map((op) => op.seq), [1, 2, 3]);
    stdout.writeln('after reopen and refresh seq=${reopened.seq} folders=${reopened.folders}');
  });
}
