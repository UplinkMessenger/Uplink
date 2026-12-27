/// The model's file on a phone or a computer (lib/ai/qwen.dart): fetched in pieces it can go on from, checked whole
/// against its SHA-256, and put in place only then.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../files/file_digest.dart' show shaOfFile;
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
  final choice = File(core.recapChoiceFile(directory, summaries).path);
  return await choice.exists() ? (await choice.readAsString()).trim() : null;
}

Future<void> selectFile(String directory, String name, {bool summaries = false}) async {
  final choice = core.recapChoiceFile(directory, summaries);
  final temp = File(choice.temp);
  await temp.parent.create(recursive: true);
  await temp.writeAsString(name, flush: true);
  await temp.rename(choice.path);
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
  final part = File(core.recapPart(path));
  await part.parent.create(recursive: true);
  var have = await part.exists() ? await part.length() : 0;
  // The app was quit after the last of it came and before it was checked: asked for the bytes after its end, a server
  // refuses (416), every time.
  core.ModelTransfer transfer([HttpClientResponse? reply]) =>
      core.modelTransfer(have: have, most: most, status: reply?.statusCode, length: reply?.contentLength ?? -1);
  final first = transfer();
  if (first.action == 'verify') return;
  if (first.action == 'restart') {
    await part.delete();
    have = first.offset;
  }
  final client = HttpClient()..connectionTimeout = Duration(milliseconds: core.recapLocalSettings().timeout);
  try {
    Future<HttpClientResponse> ask() async {
      final request = await client.getUrl(Uri.parse(url));
      if (transfer().range case final range?) request.headers.set(HttpHeaders.rangeHeader, range);
      return request.close();
    }

    var response = await ask();
    var plan = transfer(response);
    if (plan.action == 'restart') {
      // Nothing after what is here, and it is not the whole file: begun again.
      await response.drain<void>();
      await part.delete();
      have = plan.offset;
      response = await ask();
      plan = transfer(response);
    }
    final goesOn = plan.action == 'append';
    if (plan.action == 'refuse') {
      await response.drain<void>();
      throw HttpException('The model\'s server answered ${response.statusCode}', uri: Uri.parse(url));
    }
    var done = plan.offset;
    final whole = plan.whole;
    final sink = part.openWrite(mode: goesOn ? FileMode.append : FileMode.write);
    try {
      await for (final chunk in response) {
        sink.add(chunk);
        done += chunk.length;
        got(done, whole);
        if (core.recapEndTransfer(done: done, most: most, stopped: stop())) break;
      }
    } finally {
      await sink.close();
    }
  } finally {
    client.close(force: true);
  }
}

/// The SHA-256 of [path]`.part`, in lower-case hex.
Future<String> partSha256(String path) => shaOfFile(core.recapPart(path));

/// Puts [path]`.part` in place as [path].
Future<void> keepPart(String path) async => File(core.recapPart(path)).rename(path);

/// Deletes [path] and its part, where they are.
Future<void> deleteModel(String path) async {
  for (final f in [File(path), File(core.recapPart(path))]) {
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
