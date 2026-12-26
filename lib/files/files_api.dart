import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart' show NetCrypto;
import '../net/hub_carrier.dart' show NetSigner;
import 'files_http.dart';

/// What goes up in one piece, with its checksum where the core that sealed it gave it.
class UploadBody {
  UploadBody(this.bytes, [this._sha]);

  final Uint8List bytes;
  final String? _sha;

  UploadBody skipping(int count) => count == 0 ? this : UploadBody(Uint8List.sublistView(bytes, count));

  Future<String> get checksum async => _sha ?? await FilesApi.bodySha(bytes);
}

/// Why the files server said no: its words, and what it answered (a 409 says where an upload has got to in [have]).
class FilesError implements Exception {
  FilesError(this.status, this.message, {this.have, this.seq, this.pause});
  final int? pause;
  final int status;
  final String message;
  final int? have;

  /// Where the log has got to, said with a 409 to an entry sent with `?after=` that the log has moved past.
  final int? seq;

  /// The server could not be reached at all.
  bool get offline => status == 0;
  @override
  String toString() => message;
}

/// A Files space's files on the relay (services/relay/lib/files.dart), spoken to over plain HTTPS: its token on every request,
/// and every write signed with this install's hub key ([NetSigner], the key it is known by in the space's roster).
class FilesApi {
  FilesApi({required this.base, required this.space, required this.token, required this.signer, FilesHttp? http}) : _http = http ?? defaultFilesHttp();

  /// Where the files are served: `https://satellite.im/files` for the relay at `wss://satellite.im/hub`.
  final Uri base;

  /// The relay's name for the space's files, and its token (both from the seed: FileSeal.filesRoom / filesToken).
  final String space;
  final String token;
  final NetSigner signer;

  /// How requests go (lib/files/files_http.dart): dart:io's HttpClient in the app, the page's fetch in a browser.
  final FilesHttp _http;

  /// Where the files of the relay at [hubUrl] are: the same server, `/files` in place of `/hub`.
  static Uri baseFor(String hubUrl) {
    final u = Uri.parse(hubUrl.trim());
    final segments = [...u.pathSegments.where((s) => s.isNotEmpty)];
    if (segments.isNotEmpty && segments.last == 'hub') segments.removeLast();
    return u.replace(scheme: u.scheme == 'ws' ? 'http' : (u.scheme == 'wss' ? 'https' : u.scheme), pathSegments: [...segments, 'files'], query: null, fragment: null);
  }

  /// The hex SHA-256 of a body to sign: a blob's piece is 4 MB.
  static Future<String> bodySha(List<int> body) async => NetCrypto.hex(await core.sha256Large(body is Uint8List ? body : Uint8List.fromList(body)));

  String _path(String rest) => '${base.path.endsWith('/') ? base.path.substring(0, base.path.length - 1) : base.path}/$space$rest';

  /// The headers of a request carrying the space's token; with [signBody], signed by this install's hub key too.
  Future<Map<String, String>> _headers(String method, String path, {List<int>? signBody, String? preparedHash, bool sayHash = false}) async {
    final headers = {'authorization': 'Ghost $token'};
    if (signBody != null) {
      // Signed over what the relay sees: the method, the path with its query, the time and the body's hash.
      final time = DateTime.now().millisecondsSinceEpoch;
      final sha = preparedHash ?? await bodySha(signBody);
      final words = core.fileWords(method: method, path: path, time: time, sha: sha);
      final sig = await signer.sign(words);
      headers
        ..['x-ghost-key'] = base64Encode(signer.publicKey)
        ..['x-ghost-time'] = '$time'
        ..['x-ghost-sig'] = base64Encode(sig);
      // A blob's piece says its hash and length up front, so the relay checks the signature before it reads the body.
      // The words signed are the same as ever, so
      // a relay from before this reads the headers as nothing and checks the signature at the end, as it did.
      if (sayHash) {
        headers
          ..['x-ghost-body-sha256'] = sha
          ..['x-ghost-body-length'] = '${signBody.length}';
      }
    }
    return headers;
  }

  /// The address of [path] (which may carry a query) on the relay.
  Uri _url(String path) => base.replace(path: path.split('?').first, query: path.contains('?') ? path.substring(path.indexOf('?') + 1) : null);

  /// Bound each wait and the whole reply. A timeout on the stream itself
  /// can hold up its done event waiting for cancellation in another zone.
  static Future<Uint8List> readBody(FilesAnswer answer, int most, {String tooLarge = 'Incomplete files log.'}) async {
    final bytes = BytesBuilder(copy: false);
    final input = StreamIterator(answer.body);
    try {
      while (await input.moveNext().timeout(filesIdle)) {
        final piece = input.current;
        if (piece.length > most - bytes.length) throw FilesError(0, tooLarge);
        bytes.add(piece);
      }
    } catch (_) {
      input.cancel().ignore();
      rethrow;
    }
    return bytes.takeBytes();
  }

  /// The answer as JSON; a status of 300 or more is thrown as a [FilesError] with the relay's words.
  Map<String, dynamic> _json(core.FileAnswer res) {
    final text = utf8.decode(res.body, allowMalformed: true);
    Map<String, dynamic> m;
    try {
      m = (jsonDecode(text) as Map).cast<String, dynamic>();
    } catch (_) {
      m = {};
    }
    if (res.status >= 300) {
      int? number(String key) => switch (m[key]) {
        num n when n.isFinite => n.toInt(),
        _ => null,
      };
      throw FilesError(
        res.status,
        m['err'] is String ? m['err'] as String : 'The files server said ${res.status}.',
        pause: res.pause,
        have: number('have'),
        seq: number('seq'),
      );
    }
    return m;
  }

  Future<Map<String, dynamic>> _call(core.FileRequest ask, {UploadBody? piece}) async => _json(await request(ask, piece: piece));

  /// A request from the running file log. Never accumulate more than it asked for.
  Future<core.FileAnswer> request(core.FileRequest request, {UploadBody? piece}) async {
    final path = _path(request.path);
    final body = piece?.bytes ?? request.body;
    final headers = await _headers(request.method, path,
        signBody: request.method == 'GET' ? null : body ?? const [], preparedHash: await piece?.checksum, sayHash: piece != null);
    try {
      final answer = await _http.send(request.method, _url(path), headers, body).timeout(Duration(milliseconds: request.wait));
      return (status: answer.status, body: await readBody(answer, request.most), pause: FilesWait.of(answer));
    } on TimeoutException {
      throw FilesError(0, 'Not connected to the relay yet.');
    }
  }

  /// Makes the space on the relay, or finds it: [owner] (the space owner's public key, hex) may remove anyone's file.
  /// [rv], from the owner's or an admin's device, says the space's newest roster revision (FilesStore._statement), so the
  /// relay refuses an older roster shown to it later; signed with the rest of the request. [circle], the hash of the
  /// space's circle's room (services/relay/lib/circle_relays.dart's roomHashOf), lets the relay add the room the circle's own
  /// relays give it to the space's limit and place its files' chunks on them; the relay takes it from the owner only.
  Future<FilesInfo> ensure({String owner = '', Map<String, Object?>? rv, String? circle}) async =>
      FilesInfo.from(await _call(core.filesEnsure(owner: owner, roster: rv == null ? null : jsonEncode(rv), circle: circle)));

  /// What the relay says of the space now.
  Future<FilesInfo> info() async => FilesInfo.from(await _call(core.filesInfo()));

  /// The log's entries after [after]: each `{s, by, at, o}` with `o` the sealed operation in base64.
  Future<({List<Map<String, dynamic>> ops, int seq, bool more, FilesInfo? info})> log({int after = 0}) async {
    final m = await _call(core.filesLog(after));
    if (m['ops'] is! List || m['seq'] is! int) throw FilesError(0, 'Incomplete files log.');
    return (
      ops: [for (final o in m['ops'] as List) (o as Map).cast<String, dynamic>()],
      seq: m['seq'] as int,
      more: m['more'] == true,
      info: m['info'] is Map ? FilesInfo.from((m['info'] as Map).cast<String, dynamic>()) : null,
    );
  }

  /// Adds a sealed operation to the log: its number. With [after] (the last entry this device has read, which the
  /// entry is signed with), it goes right after that one or the relay answers 409 with where the log has got to.
  Future<int> append(Uint8List sealed, {int? after}) async => ((await _call(core.filesAppend(sealed, after)))['seq'] as num).toInt();

  /// Room for a sealed file of [size] bytes: its blob's id. `pre` says every piece of it will say its hash up front
  /// ([put]), so the relay refuses one that doesn't before reading it; a relay from before reads past it.
  Future<String> newBlob(int size) async => (await _call(core.filesReserve(size)))['id'] as String;

  /// How many sealed bytes of [blob] the relay has, how many it is to be, and whether it was finished ([done]).
  Future<({int have, int size, bool done})> state(String blob) async {
    final m = await _call(core.filesState(blob));
    return (have: (m['have'] as num).toInt(), size: (m['size'] as num).toInt(), done: m['done'] == true);
  }

  /// A piece of a blob at [offset] (where it has got to): what it has after.
  Future<int> put(String blob, int offset, Uint8List bytes) => putPrepared(blob, offset, UploadBody(bytes));

  Future<int> putPrepared(String blob, int offset, UploadBody piece) async {
    final response = await _call(core.filesPiece(blob: blob, offset: offset, length: piece.bytes.length), piece: piece);
    return (response['have'] as num).toInt();
  }

  /// Tells the relay [blob] is all there.
  Future<void> done(String blob) => _call(core.filesFinish(blob));

  /// Lets [blob] go on the relay: this device's own, or the owner's; or anyone's, as a moderator or admin, with the
  /// space's [roster] (as for [ensure]) that says so.
  Future<void> deleteBlob(String blob, {Map<String, Object?>? roster}) => _call(core.filesRemove(blob, roster == null ? null : jsonEncode(roster)));

  /// The blob from [start] on (to [end], inclusive, where given), as it streams in. Throws a [FilesError] for a refusal.
  Future<Stream<List<int>>> read(String blob, {int start = 0, int? end}) async {
    final range = core.filesRange(blob: blob, start: start, end: end);
    final path = _path(range.path);
    final headers = await _headers('GET', path);
    if (range.header case final text?) headers['range'] = text;
    final FilesAnswer res;
    try {
      res = await _http.send('GET', _url(path), headers, null).timeout(Duration(milliseconds: range.wait));
    } on TimeoutException {
      throw FilesError(0, 'Not connected to the relay yet.');
    }
    if (res.status != 200 && res.status != 206) {
      _json((status: res.status, body: await readBody(res, core.filesInfo().most), pause: FilesWait.of(res)));
      throw FilesError(res.status, 'Incomplete files log.');
    }
    return _range(res.body, res.status == 200 ? range.skipIfWhole : 0, range.length);
  }

  Stream<List<int>> _range(Stream<List<int>> body, int skip, int? left) async* {
    await for (final piece in body.timeout(filesIdle)) {
      if (skip >= piece.length) {
        skip -= piece.length;
        continue;
      }
      final available = piece.length - skip;
      final n = left != null && left < available ? left : available;
      if (n > 0) yield skip == 0 && n == piece.length ? piece : piece.sublist(skip, skip + n);
      skip = 0;
      if (left != null) {
        left -= n;
        if (left <= 0) break;
      }
    }
  }

  /// Drops its connections at once, whatever is under way on them.
  void close() => _http.close(force: true);

  /// Lets its connections go once what is under way on them is done (a client replaced, not stopped).
  void closeIdle() => _http.close();
}

/// What the relay says of a space: how much it holds and may hold, the largest file, and the log's last number.
/// An upload the relay holds part of and is not finished (services/relay/lib/files.dart `_info`'s `parts`): its blob's id, the
/// install that started it, its sealed size, how much is there, and when it last moved. Its room is held until it is
/// finished, removed, or let go by the relay a day after its last piece.
@immutable
class FilesPart {
  const FilesPart({required this.id, required this.by, required this.size, required this.have, required this.at});
  final String id, by;
  final int size, have;
  final DateTime at;

  /// One as the relay lists it; null where [j] isn't one.
  static FilesPart? from(Object? j) {
    if (j is! Map || j['id'] is! String || j['by'] is! String || j['z'] is! num) return null;
    return FilesPart(id: j['id'] as String, by: j['by'] as String, size: (j['z'] as num).toInt(), have: (j['h'] as num?)?.toInt() ?? 0, at: DateTime.fromMillisecondsSinceEpoch((j['at'] as num?)?.toInt() ?? 0));
  }

  Map<String, Object?> toJson() => {'id': id, 'by': by, 'z': size, 'h': have, 'at': at.millisecondsSinceEpoch};
}

class FilesInfo {
  const FilesInfo({this.seq = 0, this.used = 0, this.quota = 0, this.maxFile = 0, this.files = 0, this.owner = '', this.rv = 0, this.cas = false, this.parts = const []});

  /// Uploads not finished on the relay (a relay from before 2026-11-21 says none).
  final List<FilesPart> parts;
  final int seq, used, quota, maxFile, files;
  final String owner;

  /// The newest roster revision the relay has believed for the space (0 from a relay from before rosters).
  final int rv;

  /// Whether the relay puts an entry sent with `?after=` only right there (services/relay/lib/files.dart): then a signed entry
  /// out of its place was moved by the relay (FilesList.read).
  final bool cas;
  factory FilesInfo.from(Map<String, dynamic> m) => FilesInfo(
        seq: (m['seq'] as num?)?.toInt() ?? 0,
        used: (m['used'] as num?)?.toInt() ?? 0,
        quota: (m['quota'] as num?)?.toInt() ?? 0,
        maxFile: (m['maxFile'] as num?)?.toInt() ?? 0,
        files: (m['files'] as num?)?.toInt() ?? 0,
        owner: m['owner'] is String ? m['owner'] as String : '',
        rv: (m['rv'] as num?)?.toInt() ?? 0,
        cas: m['cas'] == 1,
        parts: [for (final p in (m['parts'] is List ? m['parts'] as List : const [])) ?FilesPart.from(p)],
      );
  /// As the relay says it ([FilesInfo.from] reads it back): the owner, the roster's revision and `cas` with the rest,
  /// so a space loaded from disk knows them before the relay is next asked.
  Map<String, Object?> toJson() => {'seq': seq, 'used': used, 'quota': quota, 'maxFile': maxFile, 'files': files, if (owner.isNotEmpty) 'owner': owner, if (rv != 0) 'rv': rv, if (cas) 'cas': 1, if (parts.isNotEmpty) 'parts': [for (final p in parts) p.toJson()]};
}
