/// A deal room's links: files of a Files space shared as a link anyone can
/// open in a browser (satellite.im/d/), which can run out or be turned off, with a list of who opened what.
///
/// - **The link** is `https://satellite.im/d/#<id>.<key>` (with `@<host>` for a relay other than satellite.im's). `<key>`, 32
///   random bytes in base64url, is after the `#`, which a browser never sends: the relay (services/relay/lib/shares.dart) keeps
///   what the link names and when it runs out, and can open none of it.
/// - **What it says** ([DealManifest]) is sealed with that key: a title, who shared it, whether a viewer is asked who
///   they are and has that drawn across every file (watermark), whether downloads are offered, and each file's name,
///   size, kind, blob and the key and nonce prefix it was sealed with in the space (packages/crypto/lib/file_seal.dart). The files
///   themselves are the space's own sealed bytes: nothing is sealed or uploaded again.
/// - **Each view** is written by the viewer's browser, sealed with the same key ([DealView]): their name and email
///   where asked, which file, and their browser.
/// - **The keys** are kept on this device ([DealRooms], in the install's vault), so its links can be copied again and
///   their views read. The relay knows a link's maker by this install's hub key, which alone may turn it off.
///
/// The viewer (website/public/d/deal.js) opens what this seals: the words each seal is bound to, and the file's chunks, must stay
/// the same on both sides.
library;

import 'dart:async';
import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/foundation.dart';

import 'package:uplink_crypto/crypto.dart' show NetCrypto;
import '../net/hub_carrier.dart' show NetSigner;
import 'files_api.dart' show FilesApi, FilesError;
import 'files_http.dart';
import 'files_model.dart';

/// The viewer and the relay use distinct bindings for a description and a view.
String dealSeal(List<int> key, List<int> plain, {bool view = false}) =>
    core.dealSeal(key: Uint8List.fromList(key), plain: Uint8List.fromList(plain), view: view);

Uint8List? dealOpen(List<int> key, String sealed, {bool view = false}) =>
    core.dealOpen(key: Uint8List.fromList(key), sealed: sealed, view: view);

/// How long a link stays open: [never] has no end.
enum DealLife {
  day('A day'),
  week('A week'),
  month('A month'),
  never('Until I turn it off');

  const DealLife(this.words);
  Duration? get length {
    final ms = core.dealEnd(name, 0);
    return ms == null || ms == 0 ? null : Duration(milliseconds: ms);
  }
  final String words;
}

/// A link's sealed description: see the library's words.
@immutable
class DealManifest {
  const DealManifest({required this.title, required this.from, required this.files, this.watermark = true, this.downloads = false});
  final String title, from;
  final List<SpaceFile> files;

  /// Whether a viewer is asked their name and email, which is drawn across every file and shown to whoever shared it.
  final bool watermark;

  /// Whether the viewer offers each file to download.
  final bool downloads;

  core.LinkDetails get _details => (
    title: title, from: from,
    files: [for (final file in files) file.encoded(includeThumb: false)],
    watermark: watermark, downloads: downloads,
  );

  Map<String, Object?> toJson() => jsonDecode(core.dealManifest(_details)!) as Map<String, Object?>;

  /// What a link said, read back for the list of links: the files by name and size alone (no file's key is needed here).
  static ({String title, List<({String name, int size})> files, bool watermark, bool downloads})? read(Map j) {
    final description = core.dealDescription(jsonEncode(j));
    if (description == null) return null;
    return (
      title: description.title,
      files: description.files,
      watermark: description.watermark,
      downloads: description.downloads,
    );
  }
}

/// One opening of a link, as its viewer's browser wrote it: who (where asked), which file (null: the link itself),
/// what browser, and when the relay took it.
@immutable
class DealView {
  const DealView({required this.at, this.name = '', this.email = '', this.file, this.browser = ''});
  final DateTime at;
  final String name, email, browser;
  final int? file;

  /// One record as the relay keeps it, opened with the link's [key]; null where it doesn't open.
  static DealView? open(List<int> key, Map j) {
    final opened = core.dealVisit(jsonEncode(j), Uint8List.fromList(key));
    return opened == null ? null : _from(opened);
  }

  static DealView _from(core.LinkVisit v) => DealView(at: DateTime.fromMillisecondsSinceEpoch(v.at), name: v.name, email: v.email, file: v.file, browser: v.browser);

  /// Who, in words: their name and email, or "Someone" where the link didn't ask.
  String get who => [if (name.isNotEmpty) name, if (email.isNotEmpty) email].join(' · ').ifEmptyThen('Someone');
}

extension on String {
  String ifEmptyThen(String other) => isEmpty ? other : this;
}

/// One of this device's links, as the relay says it is and with its key from this device.
@immutable
class DealLink {
  const DealLink({required this.id, required this.key, required this.host, required this.created, this.expires, this.revoked = false, this.views = 0, this.last, this.title = '', this.files = const [], this.watermark = false, this.downloads = false, this.gone});
  final String id;
  final Uint8List key;

  /// The relay's host where it isn't satellite.im's ('' for satellite.im).
  final String host;
  final DateTime created;
  final DateTime? expires, last;
  final bool revoked, watermark, downloads;
  final int views;
  final String title;
  final List<({String name, int size})> files;

  /// Why it can't be opened now, as the relay says: 'expired', 'revoked', or null.
  final String? gone;

  bool get open => gone == null;

  /// The link to send: the viewer on satellite.im, the link's id and key after the `#`.
  String get url => dealUrl(id, key, host);
}

/// The link for [id] and [key] on the relay at [host] ('' for satellite.im's).
String dealUrl(String id, List<int> key, String host) => core.dealUrl(id: id, key: Uint8List.fromList(key), host: host);

/// The relay's links routes for [filesBase] (`https://satellite.im/files` → `https://satellite.im/share`).
Uri dealBase(Uri filesBase) {
  final service = core.filesService(scheme: filesBase.scheme, segments: filesBase.pathSegments, share: true);
  return filesBase.replace(pathSegments: service.segments);
}

/// The relay's host as a link names it: '' for satellite.im's own (and its old name).
String dealHost(Uri base) => core.dealHost(base.host, base.hasPort ? base.port : null);

/// Where this device keeps its links' keys: the install's vault (the Keychain, Android's), as one line of JSON.
abstract interface class DealKeyVault {
  Future<String?> read();
  Future<void> write(String value);
}

/// This device's links: made, listed, their views read, turned off and on, removed.
class DealRooms extends ChangeNotifier {
  DealRooms({required this.vault, FilesHttp Function()? http, DateTime Function()? now}) : _httpOf = http ?? defaultFilesHttp, _now = now ?? DateTime.now;

  final DealKeyVault vault;
  final FilesHttp Function() _httpOf;
  final DateTime Function() _now;
  FilesHttp? _http;
  FilesHttp get _client => _http ??= _httpOf();

  // Keep the vault payload opaque and serialize writes to this device's single vault entry.
  String? _keys;
  // Start the queue in the first writer's zone, even if this handle was
  // constructed during startup before the UI event loop took over.
  late Future<void> _writing = Future.value();

  Future<String> _loadKeys() async {
    if (_keys case final keys?) return keys;
    String? text;
    try {
      text = await vault.read();
    } catch (_) {}
    return _keys ??= core.dealKeys(text);
  }

  Future<void> _keep(String id, [Uint8List? key]) {
    final write = _writing.then((_) async {
      final next = core.dealKeyChanged(keys: await _loadKeys(), id: id, key: key);
      _keys = next;
      await vault.write(next);
    });
    _writing = write.catchError((_) {});
    return write;
  }

  Future<Map<String, String>> _signed(NetSigner signer, String method, String path, List<int> body, {String? token}) async {
    final time = _now().millisecondsSinceEpoch;
    final words = core.fileWords(method: method, path: path, time: time, sha: NetCrypto.hex(await core.sha256Large(Uint8List.fromList(body))));
    final sig = await signer.sign(words);
    final headers = core.dealHeaders(key: signer.publicKey, time: time, signature: sig, token: token);
    return {for (final header in headers) header.name: header.value};
  }

  Future<core.DealAnswer> _call(Uri base, NetSigner signer, core.FileRequest request, {String? token}) async {
    final url = base.replace(path: '${base.path}${request.path}');
    final headers = await _signed(signer, request.method, url.path, request.body ?? const [], token: token);
    final res = await _client.send(request.method, url, headers, request.body).timeout(Duration(milliseconds: request.wait));
    final bytes = await FilesApi.readBody(res, request.most, tooLarge: 'The relay sent too much data.');
    final answer = core.dealAnswer(res.status, utf8.decode(bytes));
    if (answer.error case final message?) throw FilesError(res.status, message);
    return answer;
  }

  /// Makes a link to [files] of the space at [space] (the relay's name for its files) with its [token], signed by
  /// [signer]: the link, its key kept on this device.
  Future<DealLink> make({
    required Uri filesBase,
    required String space,
    required String token,
    required NetSigner signer,
    required DealManifest manifest,
    required DealLife life,
  }) async {
    final key = NetCrypto.randomBytes(32);
    final expires = core.dealEnd(life.name, _now().millisecondsSinceEpoch)!;
    final base = dealBase(filesBase);
    final request = core.dealMake(room: space, key: key, end: expires, details: manifest._details);
    if (request == null) throw FilesError(-2, 'Invalid file.');
    final m = await _call(base, signer, request, token: token);
    final id = m.id;
    if (id == null) throw FilesError(0, 'Incomplete link response.');
    await _keep(id, key);
    final link = DealLink(id: id, key: key, host: dealHost(base), created: _now(), expires: expires == 0 ? null : DateTime.fromMillisecondsSinceEpoch(expires), title: manifest.title, files: [for (final f in manifest.files) (name: f.name, size: f.size)], watermark: manifest.watermark, downloads: manifest.downloads);
    _links = [link, ...?_links];
    notifyListeners();
    return link;
  }

  List<DealLink>? _links;

  /// This device's links as last read ([refresh]): newest first; null until read.
  List<DealLink>? get links => _links;

  /// Reads this device's links from the relay: those it has a key for.
  Future<List<DealLink>> refresh({required Uri filesBase, required NetSigner signer}) async {
    final base = dealBase(filesBase);
    final m = await _call(base, signer, core.dealList());
    final rows = await core.dealLinks(m.text, await _loadKeys());
    DateTime? date(int? when) => when == null ? null : DateTime.fromMillisecondsSinceEpoch(when);
    final out = [
      for (final row in rows) DealLink(
        id: row.id, key: row.key, host: dealHost(base), created: date(row.created)!, expires: date(row.expires),
        revoked: row.revoked, views: row.views, last: date(row.last), title: row.title, files: row.files,
        watermark: row.watermark, downloads: row.downloads, gone: row.gone,
      ),
    ];
    _links = out;
    notifyListeners();
    return out;
  }

  /// Who opened [link], newest first.
  Future<List<DealView>> views(DealLink link, {required Uri filesBase, required NetSigner signer}) async {
    final m = await _call(dealBase(filesBase), signer, core.dealLooks(link.id));
    return (await core.dealViews(m.text, link.key)).map(DealView._from).toList();
  }

  /// Turns [link] off ([on] false) or back on; with [life], gives it a new end, counted from now.
  Future<void> change(DealLink link, {required Uri filesBase, required NetSigner signer, bool? on, DealLife? life}) async {
    final end = core.dealEnd(life?.name, _now().millisecondsSinceEpoch);
    await _call(dealBase(filesBase), signer, core.dealChange(id: link.id, on: on, end: end));
    await refresh(filesBase: filesBase, signer: signer);
  }

  /// Removes [link] from the relay and its key from this device.
  Future<void> remove(DealLink link, {required Uri filesBase, required NetSigner signer}) async {
    await _call(dealBase(filesBase), signer, core.dealRemove(link.id));
    await _keep(link.id);
    _links = [...?_links?.where((l) => l.id != link.id)];
    notifyListeners();
  }
}
