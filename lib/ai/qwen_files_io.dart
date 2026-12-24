/// The model's file on a phone or a computer (lib/ai/qwen.dart): fetched in pieces it can go on from, checked whole
/// against its SHA-256, and put in place only then.
library;

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:uplink_crypto/aside.dart';
import '../compute/native_compute.dart' show useNativeCompute;
import '../files/file_digest.dart' show shaOfFileAside;
import '../platform_info.dart';
import '../claude/local_models.dart' show Ollama;
import 'qwen.dart' show Qwen;

/// Whether files can be kept here: yes, on a phone or a computer.
const bool filesHere = true;

/// The app's own folder where no start set one: an Android phone's files folder (the parent of its cache, as
/// lib/files/files_store.dart finds it). A computer's start sets its store's folder (lib/desktop/main.dart).
String? defaultFolder() => PlatformInfo.isAndroid ? '${Directory.systemTemp.parent.path}/files' : null;

/// The size of the file at [path], or null where there is none.
Future<int?> sizeOf(String path) async {
  final f = File(path);
  return await f.exists() ? f.length() : null;
}

/// Keep the choice beside the downloads. A paired device may have a different
/// model, and a model can be used before the rest of the app has started.
Future<String?> selectedFile(String directory, {bool summaries = false}) async {
  final choice = File('$directory/${summaries ? 'summaries' : 'selected'}');
  return await choice.exists() ? (await choice.readAsString()).trim() : null;
}

Future<void> selectFile(String directory, String name, {bool summaries = false}) async {
  final path = '$directory/${summaries ? 'summaries' : 'selected'}';
  final temp = File('$path.tmp');
  await temp.parent.create(recursive: true);
  await temp.writeAsString(name, flush: true);
  await temp.rename(path);
}

/// Fetches [url] into [path], going on from the [path]`.part` an earlier try left; [got] is told the bytes in hand as
/// they come, and [stop] ends it early (the part is kept, to go on from). Throws where the server or the disk fails.
/// [most] is the size the file must be: a part already that long is left to be checked, with nothing asked of the
/// server, and no more than it is written (a chunk over, which tells the check that it is not the file).
/// The fetch goes the way every request of the app goes: through the relay where the person masks their address
/// (lib/net/tunnel/tunnel.dart's overrides).
Future<void> fetchInto(
  String url,
  String path, {
  int? most,
  required void Function(int got, int? whole) got,
  required bool Function() stop,
}) async {
  final part = File('$path.part');
  await part.parent.create(recursive: true);
  var have = await part.exists() ? await part.length() : 0;
  // The app was quit after the last of it came and before it was checked: asked for the bytes after its end, a server
  // refuses (416), every time.
  if (most != null && have == most) return;
  if (most != null && have > most) {
    await part.delete();
    have = 0;
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  try {
    Future<HttpClientResponse> ask() async {
      final request = await client.getUrl(Uri.parse(url));
      if (have > 0) request.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
      return request.close();
    }

    var response = await ask();
    if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable && have > 0) {
      // Nothing after what is here, and it is not the whole file: begun again.
      await response.drain<void>();
      await part.delete();
      have = 0;
      response = await ask();
    }
    final goesOn = response.statusCode == HttpStatus.partialContent;
    if (response.statusCode != HttpStatus.ok && !goesOn) {
      await response.drain<void>();
      throw HttpException('The model\'s server answered ${response.statusCode}', uri: Uri.parse(url));
    }
    var done = goesOn ? have : 0;
    final whole = response.contentLength < 0 ? null : response.contentLength + done;
    final sink = part.openWrite(mode: goesOn ? FileMode.append : FileMode.write);
    try {
      await for (final chunk in response) {
        sink.add(chunk);
        done += chunk.length;
        got(done, whole);
        if (stop() || (most != null && done > most)) break;
      }
    } finally {
      await sink.close();
    }
  } finally {
    client.close(force: true);
  }
}

/// The SHA-256 of [path]`.part`, in lower-case hex.
// Even the streamed digest of the 16.7 GB weights would keep the UI isolate busy.
Future<String> partSha256(String path) => useNativeCompute
    ? shaOfFileAside('$path.part')
    : runAside(() async => (await sha256.bind(File('$path.part').openRead()).first).toString());

/// Puts [path]`.part` in place as [path].
Future<void> keepPart(String path) async => File('$path.part').rename(path);

/// Deletes [path] and its part, where they are.
Future<void> deleteModel(String path) async {
  for (final f in [File(path), File('$path.part')]) {
    if (await f.exists()) await f.delete();
  }
}

Ollama? _summaryOllama;

@visibleForTesting
Ollama Function()? debugOllamaFactory;

Ollama _ollama() {
  final existing = _summaryOllama;
  if (existing != null) return existing;
  final created = debugOllamaFactory?.call() ?? Ollama(metadataTtl: Ollama.defaultMetadataTtl);
  _summaryOllama = created;
  Qwen.registerOllamaHooks(cancel: () => _summaryOllama?.cancel(), reset: resetOllama);
  return created;
}

@visibleForTesting
void resetOllama() {
  final existing = _summaryOllama;
  _summaryOllama = null;
  existing?.close(force: true);
}

Future<bool> hasOllamaModel() async {
  try {
    return (await _ollama().installed()).contains(Ollama.summaryTag);
  } catch (_) {
    return false;
  }
}

Future<String> ollamaSummary(String system, String user, {int? threads}) =>
    _ollama().summarize(system, user, threads: threads, wanted: Qwen.isActiveWanted);
