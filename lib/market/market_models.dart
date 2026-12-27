/// What the Marketplace on the relay (services/relay/lib/market.dart) says and is sent, as Dart.
/// A fresh answer was read by the core already. Files and independent maps use
/// the same Rust readers through `fromJson`. The adapters below copy the fields.
///
/// Nothing the catalog says is ever drawn: a listing's name, icon and permissions come from its package once the app
/// has checked it (market_state.dart). The submission shapes are the developer's own words back to them.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../plugins/pack/pack.dart' show PackApproval, PackRevocation;

Map<String, Object?> marketPayload(core.MarketOp op, [Map<String, Object?> fields = const {}]) =>
    (jsonDecode(core.marketPayload(op, jsonEncode(fields))) as Map).cast<String, Object?>();

Map? _model(core.MarketModel kind, Object? input) {
  final text = core.marketModel(kind, jsonEncode(input));
  return text == null ? null : jsonDecode(text) as Map;
}

List<String> _strings(Object? value) => (value as List).cast<String>();
List<Map> _rows(Object? value) => (value as List).cast<Map>();

// --- words the Marketplace holds to a plugin's rule -----------------------------------------------------------------

/// How long, in UTF-16 code units, the Marketplace takes each of the words a person types for it (SPEC C.5, C.7): a
/// submission's notes, a report's words, a reviewer's note on a decision, and the note a listing or a block takes.
abstract final class MarketMost {
  static const int notes = 1000, report = 1000, decisionNote = 2000, listingNote = 500;
}

/// What the person typed as the Marketplace takes it (a submission's notes, a report's words, a reviewer's note): its
/// line ends one kind, as a Windows paste's \r\n are not, and its ends trimmed.
String marketWords(String typed) => core.marketWords(typed);

String? marketWordsProblem(String words, int most) => switch (core.marketProblem(words, most)) {
  'too_long' => "That's ${words.length} characters, and at most $most go: an emoji counts as two or more.",
  'bad_text' => "Emoji made of several (like 👩\u200D💻), tabs and invisible characters can't be sent: take them out.",
  _ => null,
};

String marketCut(String words, int most) => core.marketCut(words, most);

/// What the Marketplace is (route 1): its version, the format it takes, whether it is open, its limits and words.
class MarketInfo {
  const MarketInfo({this.market = 1, this.format = '', this.formats = const [], this.open = false, this.limits = const {}, this.labels = const [], this.shelves = const [], this.hues = const [], this.permissions = const []});
  final int market;
  final String format;
  final bool open;
  final Map<String, int> limits;
  final List<String> labels, shelves, hues, permissions, formats;

  bool supports(String version) => core.marketSupports(version: version, format: format, formats: formats);

  factory MarketInfo.fromJson(Map j) => MarketInfo.fromCore(_model(core.MarketModel.info, j)!);

  factory MarketInfo.fromCore(Map j) => MarketInfo(
        market: j['market'] as int,
        format: j['format'] as String,
        formats: (j['formats'] as List?)?.cast<String>() ?? const [],
        open: j['open'] as bool,
        limits: (j['limits'] as Map).cast<String, int>(),
        labels: _strings(j['labels']),
        shelves: _strings(j['shelves']),
        hues: _strings(j['hues']),
        permissions: _strings(j['permissions']),
      );

  Map<String, Object?> toJson() => _model(core.MarketModel.info, {
    'market': market, 'format': format, 'formats': formats, 'open': open, 'limits': limits,
    'labels': labels, 'shelves': shelves, 'hues': hues, 'permissions': permissions,
  })!.cast<String, Object?>();
}

/// One listed plugin, its current version: only what its approval covers, or what nobody draws.
class CatalogEntry {
  const CatalogEntry({required this.id, required this.version, required this.sha256, this.size = 0, required this.approval, this.listedAt, this.updatedAt = 0});
  final String id, version, sha256;
  final int size;
  final PackApproval approval;
  final int? listedAt;
  final int updatedAt;

  /// FormatException where it isn't an entry with an approval.
  factory CatalogEntry.fromJson(Map j) {
    final row = _model(core.MarketModel.entry, j);
    if (row == null) throw const FormatException('Not a catalog entry');
    return CatalogEntry.fromCore(row);
  }

  factory CatalogEntry.fromCore(Map j) {
    final a = j['approval'] as Map;
    return CatalogEntry(
      id: j['id'] as String, version: j['version'] as String, sha256: j['sha256'] as String,
      size: j['size'] as int, listedAt: j['listedAt'] as int?, updatedAt: j['updatedAt'] as int,
      approval: PackApproval(
        v: a['v'] as int, plugin: a['plugin'] as String, version: a['version'] as String, sha256: a['sha256'] as String,
        key: a['key'] as String, sig: a['sig'] as String, at: a['at'] as int,
      ),
    );
  }

  Map<String, Object?> toJson() => {'id': id, 'version': version, 'sha256': sha256, 'size': size, 'approval': approval.toJson(), 'listedAt': listedAt, 'updatedAt': updatedAt};
}

/// The catalog (route 2): every listed plugin, newest change first, and the ETag it came with.
class Catalog {
  const Catalog({this.v = 1, this.at = 0, this.plugins = const [], this.etag});
  final int v;
  final int at;
  final List<CatalogEntry> plugins;

  /// The relay's ETag for these bytes, to ask with If-None-Match next time.
  final String? etag;

  /// Entries that don't read are left out, so one broken entry can't hide the rest.
  factory Catalog.fromJson(Map j, {String? etag}) => Catalog.fromCore(_model(core.MarketModel.catalog, j)!, etag: etag);

  factory Catalog.fromCore(Map j, {String? etag}) => Catalog(
    v: j['v'] as int,
    at: j['at'] as int,
    plugins: [for (final entry in _rows(j['plugins'])) CatalogEntry.fromCore(entry)],
    etag: etag,
  );

  Map<String, Object?> toJson() => {'v': v, 'at': at, 'plugins': [for (final p in plugins) p.toJson()]};
}

/// The withdrawals and retirements (route 3), kept as they came: InstalledPlugins.takeRevocations verifies each entry
/// itself, so nothing here is trusted.
class RevokedList {
  const RevokedList(this.json, {this.etag});
  final Map<String, Object?> json;
  final String? etag;

  List<Map> get revoked => _rows(_model(core.MarketModel.withdrawals, json)!['revoked']);
  List<Map> get retired => _rows(_model(core.MarketModel.withdrawals, json)!['retired']);
}

/// A screenshot going with a submission: new bytes (always a PNG the app made again, market_files.dart
/// shrinkScreenshot), or one of an earlier submission of the plugin kept by its SHA-256.
class ShotUpload {
  const ShotUpload.png(Uint8List this.bytes) : keep = null;
  const ShotUpload.kept(String this.keep) : bytes = null;
  final Uint8List? bytes;
  final String? keep;

  Map<String, Object?> toJson() => (jsonDecode(core.marketUpload(keep, bytes)) as Map).cast<String, Object?>();
}

/// One version of one plugin sent for review (route 8).
class SubmissionRequest {
  const SubmissionRequest({required this.package, this.shots = const [], this.notes = '', this.list = true, this.agree = true});

  /// Base64 of the package's canonical bytes.
  final String package;
  final List<ShotUpload> shots;
  final String notes;

  /// Listed once it is approved ("now"), or approved and left unlisted until the developer lists it ("later").
  final bool list;
  final bool agree;

  Map<String, Object?> toJson() => {'package': package, 'shots': [for (final s in shots) s.toJson()], 'notes': notes, 'list': core.marketListingTime(list), 'agree': agree};
}

/// A note on a submission: the developer's for the reviewer (the first), or the reviewer's, with the status it set.
class SubmissionNote {
  const SubmissionNote({required this.at, required this.by, required this.text, this.status});
  final int at;
  final String by;                 // 'developer' or 'reviewer'
  final String text;
  final String? status;

  factory SubmissionNote.fromJson(Map j) => SubmissionNote.fromCore(_model(core.MarketModel.note, j)!);

  factory SubmissionNote.fromCore(Map j) => SubmissionNote(at: j['at'] as int, by: j['by'] as String, text: j['text'] as String, status: j['status'] as String?);
  Map<String, Object?> toJson() => {'at': at, 'by': by, 'text': text, 'status': status};
}

/// Everything the developer may see of their own submission.
class SubmissionView {
  const SubmissionView({required this.sid, required this.plugin, required this.version, this.sha256 = '', this.size = 0, required this.status, this.name = '', this.tagline = '', this.description = '', this.symbol = 'puzzle', this.hue = 'slate', this.shelf = 'tools', this.labels = const [], this.permissions = const [], this.links = const [], this.developer, this.support, this.whatsNew, this.minApp, this.submittedAt = 0, this.updatedAt = 0, this.notes = const [], this.shots = const [], this.list = 'now', this.listing, this.revokedAt, this.revokedWhy});
  final String sid, plugin, version, sha256;
  final int size;

  /// 'submitted', 'in_review', 'changes_requested', 'approved', 'rejected', 'withdrawn' or 'superseded'.
  final String status;
  final String name, tagline, description, symbol, hue, shelf;
  final List<String> labels, permissions, links;
  final String? developer, support, whatsNew, minApp;
  final int submittedAt, updatedAt;
  final List<SubmissionNote> notes;

  /// The screenshots' SHA-256s, in order.
  final List<String> shots;
  final String list;

  /// 'listed' or 'unlisted' where this is the plugin's current approved version; null otherwise.
  final String? listing;

  /// Set where review withdrew this approved version, with its reason.
  final int? revokedAt;
  final String? revokedWhy;

  /// Still waiting on someone: the reviewer, or the developer's changes.
  bool get open => core.marketOpenSubmission(status);

  factory SubmissionView.fromJson(Map j) => SubmissionView.fromCore(_model(core.MarketModel.submission, j)!);

  factory SubmissionView.fromCore(Map j) {
    final revoked = j['revoked'] as Map?;
    return SubmissionView(
      sid: j['sid'] as String,
      plugin: j['plugin'] as String,
      version: j['version'] as String,
      sha256: j['sha256'] as String,
      size: j['size'] as int,
      status: j['status'] as String,
      name: j['name'] as String,
      tagline: j['tagline'] as String,
      description: j['description'] as String,
      symbol: j['symbol'] as String,
      hue: j['hue'] as String,
      shelf: j['shelf'] as String,
      labels: _strings(j['labels']),
      permissions: _strings(j['permissions']),
      links: _strings(j['links']),
      developer: j['developer'] as String?,
      support: j['support'] as String?,
      whatsNew: j['whatsNew'] as String?,
      minApp: j['minApp'] as String?,
      submittedAt: j['submittedAt'] as int,
      updatedAt: j['updatedAt'] as int,
      notes: [for (final n in _rows(j['notes'])) SubmissionNote.fromCore(n)],
      shots: [for (final s in _rows(j['shots'])) s['sha256'] as String],
      list: j['list'] as String,
      listing: j['listing'] as String?,
      revokedAt: revoked?['at'] as int?,
      revokedWhy: revoked?['why'] as String?,
    );
  }

  Map<String, Object?> toJson() => {
        'sid': sid, 'plugin': plugin, 'version': version, 'sha256': sha256, 'size': size, 'status': status,
        'name': name, 'tagline': tagline, 'description': description, 'symbol': symbol, 'hue': hue, 'shelf': shelf,
        'labels': labels, 'permissions': permissions, 'links': links, 'developer': developer, 'support': support, 'whatsNew': whatsNew, 'minApp': minApp,
        'submittedAt': submittedAt, 'updatedAt': updatedAt, 'notes': [for (final n in notes) n.toJson()],
        'shots': [for (final s in shots) {'sha256': s, 'mime': 'image/png'}], 'list': list, 'listing': listing,
        'revoked': revokedAt == null ? null : {'at': revokedAt, 'why': revokedWhy},
      };
}

/// A plugin's place in the Marketplace, as its developer sees it.
class PluginState {
  const PluginState({required this.id, this.listing = 'none', this.current, this.by, this.note, this.noteAt});
  final String id;

  /// 'none' until its first approval, then 'listed' or 'unlisted'.
  final String listing;
  final String? current;

  /// Who last unlisted it: 'owner' or 'admin'.
  final String? by;
  final String? note;
  final int? noteAt;

  factory PluginState.fromJson(Map j) => PluginState.fromCore(_model(core.MarketModel.plugin, j)!);

  factory PluginState.fromCore(Map j) => PluginState(id: j['id'] as String, listing: j['listing'] as String, current: j['current'] as String?, by: j['by'] as String?, note: j['note'] as String?, noteAt: j['noteAt'] as int?);
  Map<String, Object?> toJson() => {'id': id, 'listing': listing, 'current': current, 'by': by, 'note': note, 'noteAt': noteAt};
}

/// What route 9 says of this developer: whether they may submit, their submissions newest first, their plugins.
class MyMarket {
  const MyMarket({this.blocked = false, this.submissions = const [], this.plugins = const []});
  final bool blocked;
  final List<SubmissionView> submissions;
  final List<PluginState> plugins;

  factory MyMarket.fromJson(Map j) => MyMarket.fromCore(_model(core.MarketModel.mine, j)!);

  factory MyMarket.fromCore(Map j) => MyMarket(
        blocked: j['blocked'] as bool,
        submissions: [for (final s in _rows(j['submissions'])) SubmissionView.fromCore(s)],
        plugins: [for (final p in _rows(j['plugins'])) PluginState.fromCore(p)],
      );

  Map<String, Object?> toJson() => {'blocked': blocked, 'submissions': [for (final s in submissions) s.toJson()], 'plugins': [for (final p in plugins) p.toJson()]};
}

/// Why someone reports a plugin, as the relay names it, and the words the sheet offers (D.5).
enum ReportReason {
  misleading('misleading', 'It\'s misleading'),
  harmful('harmful', 'It\'s harmful or abusive'),
  spam('spam', 'It\'s spam'),
  privacy('privacy', 'It asks too much of my texts'),
  broken('broken', 'It doesn\'t work'),
  other('other', 'Something else');

  const ReportReason(this.wire, this.label);
  final String wire;
  final String label;
}

/// A report of a plugin (route 7). The username goes only where the person chose to send it.
class PluginReport {
  const PluginReport({required this.plugin, required this.version, required this.reason, this.text = '', this.username});
  final String plugin, version;
  final ReportReason reason;
  final String text;
  final String? username;

  Map<String, Object?> toJson() => marketPayload(core.MarketOp.report, {
    'plugin': plugin, 'version': version, 'reason': reason.wire, 'text': text, 'username': username,
  });
}

/// One screenshot of a draft: a kept one of an earlier submission (its SHA-256), or new bytes, with where they were put
/// on disk once the draft was saved.
class DraftShot {
  const DraftShot({this.keep, this.bytes, this.path});
  final String? keep;
  final Uint8List? bytes;
  final String? path;

  Map<String, Object?> toJson() => _model(core.MarketModel.draftShot, {'keep': keep, 'path': path})!.cast<String, Object?>();
  factory DraftShot.fromJson(Map j) => DraftShot.fromCore(_model(core.MarketModel.draftShot, j)!);

  factory DraftShot.fromCore(Map j) => DraftShot(keep: j['keep'] as String?, path: j['path'] as String?);
}

/// The submission form's values for one pack id, kept while the person leaves the Marketplace and comes back (D.8):
/// the form's fields, which of them the person changed (a corrected copy of the pack loaded again keeps those and takes
/// the rest from the file), and the screenshots.
class SubmitDraft {
  const SubmitDraft({required this.packId, this.name, this.tagline, this.description, this.icon, this.hue, this.shelf, this.labels, this.version, this.whatsNew, this.support, this.shots = const [], this.notes = '', this.list = true, this.agree = false, this.changed = const {}, this.at = 0});
  final String packId;
  final String? name, tagline, description;

  /// The icon as base64, as the pack holds it.
  final String? icon;
  final String? hue, shelf;
  final List<String>? labels;
  final String? version, whatsNew, support;
  final List<DraftShot> shots;
  final String notes;
  final bool list;
  final bool agree;

  /// The fields the person changed in the form, by name ('name', 'icon', 'labels', 'shots', ...).
  final Set<String> changed;
  final int at;

  SubmitDraft copyWith({List<DraftShot>? shots, int? at}) => SubmitDraft(packId: packId, name: name, tagline: tagline, description: description, icon: icon, hue: hue, shelf: shelf, labels: labels, version: version, whatsNew: whatsNew, support: support, shots: shots ?? this.shots, notes: notes, list: list, agree: agree, changed: changed, at: at ?? this.at);

  Map<String, Object?> toJson() => _model(core.MarketModel.draft, {
        'packId': packId, 'name': name, 'tagline': tagline, 'description': description, 'icon': icon, 'hue': hue, 'shelf': shelf,
        'labels': labels, 'version': version, 'whatsNew': whatsNew, 'support': support, 'shots': [for (final s in shots) s.toJson()],
        'notes': notes, 'list': list, 'agree': agree, 'changed': changed.toList(), 'at': at,
      })!.cast<String, Object?>();

  factory SubmitDraft.fromJson(Map j) => SubmitDraft.fromCore(_model(core.MarketModel.draft, j)!);

  factory SubmitDraft.fromCore(Map j) => SubmitDraft(
        packId: j['packId'] as String,
        name: j['name'] as String?,
        tagline: j['tagline'] as String?,
        description: j['description'] as String?,
        icon: j['icon'] as String?,
        hue: j['hue'] as String?,
        shelf: j['shelf'] as String?,
        labels: (j['labels'] as List?)?.cast<String>(),
        version: j['version'] as String?,
        whatsNew: j['whatsNew'] as String?,
        support: j['support'] as String?,
        shots: [for (final s in _rows(j['shots'])) DraftShot.fromCore(s)],
        notes: j['notes'] as String,
        list: j['list'] as bool,
        agree: j['agree'] as bool,
        changed: _strings(j['changed']).toSet(),
        at: j['at'] as int,
      );
}

// --- the review (routes 14 to 21)

/// A submission as the reviewer sees it: everything its developer sees, and who sent it (their id, never their number),
/// whether the plugin is listed already, what this version may do that the listed one may not, and whether it was
/// sent again after a reviewer's note.
class ReviewRow {
  const ReviewRow({required this.view, this.developerId = '', this.verified = false, this.blocked = false, this.isUpdate = false, this.newPermissions = const [], this.again = false});
  final SubmissionView view;
  final String developerId;

  /// The developer's number is verified (the relay's whoOf knows them).
  final bool verified;
  final bool blocked;

  /// The plugin has a current approved version: this one would replace it.
  final bool isUpdate;

  /// The permissions this version has that the current one hasn't.
  final List<String> newPermissions;

  /// An earlier submission of this plugin carries a reviewer's note (changes asked for, or rejected).
  final bool again;

  String get sid => view.sid;
  String get plugin => view.plugin;
  String get version => view.version;
  String get status => view.status;
  String get name => view.name;
  String? get developer => view.developer;

  factory ReviewRow.fromJson(Map j) => ReviewRow.fromCore(_model(core.MarketModel.review, j)!);

  factory ReviewRow.fromCore(Map j) => ReviewRow(
        view: SubmissionView.fromCore(j),
        developerId: j['developerId'] as String,
        verified: j['verified'] as bool,
        blocked: j['blocked'] as bool,
        isUpdate: j['isUpdate'] as bool,
        newPermissions: _strings(j['newPermissions']),
        again: j['again'] as bool,
      );

  Map<String, Object?> toJson() => {...view.toJson(), 'developerId': developerId, 'verified': verified, 'blocked': blocked, 'isUpdate': isUpdate, 'newPermissions': newPermissions, 'again': again};
}

/// The review queue (route 14): what waits (oldest first), the last decided (newest first), and how many of each.
class ReviewQueue {
  const ReviewQueue({this.open = const [], this.recent = const [], this.counts = const {}});
  final List<ReviewRow> open, recent;

  /// 'submitted', 'in_review', 'changes_requested', 'reports' and 'abuse' (reports of people, GMFB-40), those not yet
  /// done.
  final Map<String, int> counts;

  /// Waiting on the reviewer: sent, or being reviewed. Changes asked for wait on the developer.
  core.MarketCounts get _totals => core.marketCounts(jsonEncode(counts));
  int get waiting => _totals.waiting;
  int get reports => _totals.reports;
  int get abuse => _totals.abuse;

  factory ReviewQueue.fromJson(Map j) => ReviewQueue.fromCore(_model(core.MarketModel.queue, j)!);

  factory ReviewQueue.fromCore(Map j) => ReviewQueue(
        open: [for (final r in _rows(j['open'])) ReviewRow.fromCore(r)],
        recent: [for (final r in _rows(j['recent'])) ReviewRow.fromCore(r)],
        counts: (j['counts'] as Map).cast<String, int>(),
      );

  Map<String, Object?> toJson() => {'open': [for (final r in open) r.toJson()], 'recent': [for (final r in recent) r.toJson()], 'counts': counts};
}

/// The plugin's current approved version, beside a submission that would replace it: its package to compare with.
class PreviousVersion {
  const PreviousVersion({required this.version, required this.sha256, required this.package});
  final String version, sha256;

  /// Base64 of its canonical bytes.
  final String package;

  static PreviousVersion? fromJson(Object? j) => fromCore(_model(core.MarketModel.previous, j));

  static PreviousVersion? fromCore(Map? j) => j == null ? null : PreviousVersion(
    version: j['version'] as String, sha256: j['sha256'] as String, package: j['package'] as String,
  );

  Map<String, Object?> toJson() => {'version': version, 'sha256': sha256, 'package': package};
}

/// The newest earlier submission of this plugin that carries a reviewer's note, with that note: what the reviewer
/// asked, to see what changed since.
class AskedBefore {
  const AskedBefore({required this.sid, required this.version, required this.sha256, required this.package, required this.note, required this.status});
  final String sid, version, sha256, package, note;

  /// 'changes_requested' or 'rejected'.
  final String status;

  /// Null where [j] isn't one: it must carry the earlier package at least.
  static AskedBefore? fromJson(Object? j) => fromCore(_model(core.MarketModel.asked, j));

  static AskedBefore? fromCore(Map? j) => j == null ? null : AskedBefore(
    sid: j['sid'] as String, version: j['version'] as String, sha256: j['sha256'] as String,
    package: j['package'] as String, note: j['note'] as String, status: j['status'] as String,
  );

  Map<String, Object?> toJson() => {'sid': sid, 'version': version, 'sha256': sha256, 'package': package, 'note': note, 'status': status};
}

/// Who sent a submission, as the reviewer sees them: their id, the username they submit under, whether they are
/// blocked, how many plugins and submissions they have, and since when.
class DeveloperView {
  const DeveloperView({required this.id, this.username, this.blocked = false, this.plugins = 0, this.submissions = 0, this.firstAt = 0});
  final String id;
  final String? username;
  final bool blocked;
  final int plugins, submissions, firstAt;

  factory DeveloperView.fromJson(Map j) => DeveloperView.fromCore(_model(core.MarketModel.developer, j)!);

  factory DeveloperView.fromCore(Map j) => DeveloperView(id: j['id'] as String, username: j['username'] as String?, blocked: j['blocked'] as bool, plugins: j['plugins'] as int, submissions: j['submissions'] as int, firstAt: j['firstAt'] as int);
  Map<String, Object?> toJson() => {'id': id, 'username': username, 'blocked': blocked, 'plugins': plugins, 'submissions': submissions, 'firstAt': firstAt};
}

/// One submission for review (route 15): its row, its package, the version it would replace, what the reviewer asked
/// last time, its other submissions and who sent it.
class ReviewItem {
  const ReviewItem({required this.submission, required this.package, this.previous, this.asked, this.history = const [], required this.developer});
  final ReviewRow submission;

  /// Base64 of the package as sent: the screen works out its SHA-256 itself.
  final String package;
  final PreviousVersion? previous;
  final AskedBefore? asked;
  final List<SubmissionView> history;
  final DeveloperView developer;

  factory ReviewItem.fromJson(Map j) => ReviewItem.fromCore(_model(core.MarketModel.item, j)!);

  factory ReviewItem.fromCore(Map j) => ReviewItem(
        submission: ReviewRow.fromCore(j['submission'] as Map),
        package: j['package'] as String,
        previous: PreviousVersion.fromCore(j['previous'] as Map?),
        asked: AskedBefore.fromCore(j['asked'] as Map?),
        history: [for (final s in _rows(j['history'])) SubmissionView.fromCore(s)],
        developer: DeveloperView.fromCore(j['developer'] as Map),
      );

  Map<String, Object?> toJson() => {'submission': submission.toJson(), 'package': package, 'previous': previous?.toJson(), 'asked': asked?.toJson(), 'history': [for (final h in history) h.toJson()], 'developer': developer.toJson()};
}

/// What the reviewer decides (route 16): start, approve (with the approval this device signed, and any earlier
/// versions withdrawn in the same step), ask for changes or reject (each with a note).
class ReviewDecision {
  const ReviewDecision(this.decision, {this.note, this.approval, this.revokes = const []});
  const ReviewDecision.start() : this('start');

  /// 'start', 'approve', 'changes' or 'reject'.
  final String decision;
  final String? note;
  final PackApproval? approval;
  final List<PackRevocation> revokes;

  Map<String, Object?> toJson() => marketPayload(core.MarketOp.decide, {
    'decision': decision, 'note': note, 'approval': approval?.toJson(), 'revokes': [for (final r in revokes) r.toJson()],
  });
}

/// A report of a plugin as the reviewer reads it (route 19): what, why, the reporter's words, their username where
/// they chose to send it (and whether it is theirs), when, and whether it was dealt with.
class ReportView {
  const ReportView({required this.rid, required this.plugin, this.version = '', this.reason = 'other', this.text = '', this.username, this.verified = false, this.at = 0, this.done = false, this.doneAt});
  final String rid, plugin, version, reason, text;
  final String? username;
  final bool verified;
  final int at;
  final bool done;
  final int? doneAt;

  factory ReportView.fromJson(Map j) => ReportView.fromCore(_model(core.MarketModel.report, j)!);

  factory ReportView.fromCore(Map j) => ReportView(rid: j['rid'] as String, plugin: j['plugin'] as String, version: j['version'] as String, reason: j['reason'] as String, text: j['text'] as String, username: j['username'] as String?, verified: j['verified'] as bool, at: j['at'] as int, done: j['done'] as bool, doneAt: j['doneAt'] as int?);
  Map<String, Object?> toJson() => {'rid': rid, 'plugin': plugin, 'version': version, 'reason': reason, 'text': text, 'username': username, 'verified': verified, 'at': at, 'done': done, 'doneAt': doneAt};

  /// The reason in the words the report sheet offered.
  String get reasonWords => ReportReason.values.where((r) => r.wire == reason).firstOrNull?.label ?? reason;
}

/// A report of a person or a message as the relay keeps it (GMFB-40): sealed to the review keys, opened on the
/// reviewer's device (lib/safety/abuse_report.dart openReport).
class SealedReportRow {
  const SealedReportRow({required this.rid, required this.sealed, required this.at, this.done = false, this.doneAt});
  final String rid;
  final String sealed;
  final int at;
  final bool done;
  final int? doneAt;

  static SealedReportRow? fromJson(Map j) {
    final row = _model(core.MarketModel.sealedReport, j);
    return row == null ? null : SealedReportRow.fromCore(row);
  }

  factory SealedReportRow.fromCore(Map j) => SealedReportRow(
    rid: j['rid'] as String, sealed: j['sealed'] as String, at: j['at'] as int, done: j['done'] as bool, doneAt: j['doneAt'] as int?,
  );
}
