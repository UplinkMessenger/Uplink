/// Reporting a person or a message (GMFB-40, from the Uplink gap review: "Report a user or message"; Matt approved the
/// reporting half, and no scanning of anyone's messages, which end-to-end encryption promises nobody does).
///
/// - **What a report holds** ([AbuseReport]): why (a [ReportReason]), the reporter's own words, who is reported, where,
///   and for a message, that message with a little of what was said round it. The relay can't read chats, so the
///   messages go only because the reporter chooses to hand them over.
/// - **Signed** by the reporter's hub key over the report's bytes, so the reviewer knows whose report it is and that
///   nobody changed it on the way.
/// - **Sealed to the review keys** ([sealReport]): the keys the Marketplace's approvals are made with, pinned in the app
///   (packages/uplink_plugin_kit/lib/review_keys.dart), Matt's. A fresh key pair each time; for each review key, ECDH with it makes the
///   key that wraps the report's own random key; AES-256-GCM over the signed report. The relay keeps the envelope
///   (services/relay/lib/market.dart route 23) and can open nothing in it.
/// - **Opened** only on a device holding a review key ([openReport]): Marketplace › Review queue › Reports of people, on Matt's
///   phone or a computer that is the same him.
///
/// Pure Dart, no Flutter: the relay's tests and the app's share none of this, but test/safety/abuse_report_test.dart holds it.
library;

import 'dart:convert';
import 'dart:typed_data';
import 'package:uplink_core/uplink_core.dart' as core;

import 'package:uplink_crypto/crypto.dart';
import '../net/hub_carrier.dart' show NetSigner;

/// Why someone is reported, as the report names it.
enum ReportReason {
  spam('spam', 'Spam', 'Unwanted ads, scams or the same message again and again'),
  harassment('harassment', 'Harassment', 'Threats, bullying or hateful words'),
  impersonation('impersonation', 'Impersonation', 'Pretending to be someone they aren\'t'),
  illegal('illegal', 'Illegal content', 'Something against the law'),
  other('other', 'Something else', 'Say what in the note');

  const ReportReason(this.wire, this.label, this.hint);

  /// Its name in a report, what the person picks it by, and the line under that.
  final String wire;
  final String label;
  final String hint;

  /// The reason a report names as [wire]; null where it is none of them.
  static ReportReason? of(Object? wire) => values.where((r) => r.wire == wire).firstOrNull;
}

/// One message in a report: who sent it (an Uplink id, or a username chat's `@name`), their name as shown, when, its
/// words, and whether it is the one reported (the rest are what was said round it).
class ReportedMessage {
  const ReportedMessage({required this.from, required this.name, required this.at, required this.text, this.reported = false, this.mine = false});
  final String from;
  final String name;
  final int at;
  final String text;
  final bool reported;

  /// Sent by the reporter themselves.
  final bool mine;

  core.ReportLine get _line => (from: from, name: name, at: at, text: text, reported: reported, mine: mine);
  static ReportedMessage _read(core.ReportLine m) =>
      ReportedMessage(from: m.from, name: m.name, at: m.at, text: m.text, reported: m.reported, mine: m.mine);
  Map<String, Object> toJson() => (jsonDecode(core.reportLineText(_line)) as Map).cast<String, Object>();
  static ReportedMessage? fromJson(Object? j) => switch (core.reportLine(_raw(j))) {
    final m? => _read(m),
    _ => null,
  };
}

/// A report, before it is signed and sealed.
class AbuseReport {
  const AbuseReport({
    required this.kind,
    required this.reason,
    this.note = '',
    required this.subjectId,
    this.subjectUsername = '',
    this.subjectName = '',
    required this.place,
    this.placeName = '',
    this.messages = const [],
    this.reporterUsername = '',
    required this.at,
    this.platform = '',
    this.version = '',
  });

  /// 'message' or 'person'.
  final String kind;
  final ReportReason reason;
  final String note;

  /// Who is reported: their Uplink id where it is known ('' where only their username is), their username, their name
  /// as the reporter sees it.
  final String subjectId, subjectUsername, subjectName;

  /// Where: 'chat' (a username chat or a group of friends), 'space', or 'profile' (a profile card).
  final String place;
  final String placeName;
  final List<ReportedMessage> messages;

  /// The reporter's username, where they have one; their id and key are the signature's.
  final String reporterUsername;
  final int at;
  final String platform, version;

  bool get isMessage => kind == 'message';

  AbuseReport copyWith({String? note, List<ReportedMessage>? messages}) => AbuseReport(
        kind: kind,
        reason: reason,
        note: note ?? this.note,
        subjectId: subjectId,
        subjectUsername: subjectUsername,
        subjectName: subjectName,
        place: place,
        placeName: placeName,
        messages: messages ?? this.messages,
        reporterUsername: reporterUsername,
        at: at,
        platform: platform,
        version: version,
      );

  /// The app's limits; a report is fitted to [reportBytesMost] as well before it is sealed.
  static const noteMost = 1000, textMost = 1000, messagesMost = 11, contextEachSide = 5;

  String get _text => core.reportDraftText((
    kind: kind, reason: reason.wire, note: note, id: subjectId, username: subjectUsername, name: subjectName,
    place: place, placeName: placeName, messages: [for (final m in messages) m._line],
    by: reporterUsername, at: at, platform: platform, version: version,
  ));
  Map<String, Object> toJson() => (jsonDecode(_text) as Map).cast<String, Object>();
  static AbuseReport? fromJson(Object? j) => _read(_raw(j));
  static AbuseReport? _read(String text) {
    final d = core.reportDraft(text);
    if (d == null) return null;
    return AbuseReport(
      kind: d.kind, reason: ReportReason.of(d.reason)!, note: d.note, subjectId: d.id,
      subjectUsername: d.username, subjectName: d.name, place: d.place, placeName: d.placeName,
      messages: d.messages.map(ReportedMessage._read).toList(), reporterUsername: d.by, at: d.at, platform: d.platform, version: d.version,
    );
  }
}

/// [s], no longer than [most].
String _raw(Object? data) {
  try {
    return jsonEncode(data);
  } on JsonUnsupportedObjectError {
    return '';
  }
}

/// [all] as a report hands them over: the one at [index] marked reported, with up to [AbuseReport.contextEachSide]
/// before and after it, each cut to [AbuseReport.textMost].
List<ReportedMessage> withContext(List<ReportedMessage> all, int index) {
  final lines = <core.ReportLine>[for (final m in all) (from: m.from, name: m.name, at: m.at, text: m.text, reported: m.reported, mine: m.mine)];
  return [for (final m in core.reportContext(lines, index)) ReportedMessage(from: m.from, name: m.name, at: m.at, text: m.text, reported: m.reported, mine: m.mine)];
}

String reportSignedWords(List<int> reportBytes) => utf8.decode(core.reportWords(Uint8List.fromList(reportBytes)));

/// The most of a report's JSON bytes that is sealed: its envelope's base64 then stays under the relay's most
/// (Market.abuseSealedMost, 48,000 characters). [fitReport] drops what was said round the message to fit.
const reportBytesMost = 34000;

/// [report], made to fit [reportBytesMost]: the messages said furthest from the one reported dropped first, then the
/// note cut, then the reported message's own words.
AbuseReport fitReport(AbuseReport report) {
  final text = core.reportText(report._text, true);
  if (text == null) throw StateError('The report is too large.');
  return AbuseReport._read(text)!;
}

/// The key stays with the device. The core packages the exact words that were approved.
Future<String> sealReport(AbuseReport report, {required NetSigner signer, required List<String> reviewKeys}) async {
  final text = core.reportText(report._text, true);
  if (text == null) throw StateError('The report is too large.');
  final sig = await signer.sign(core.reportWords(utf8.encode(text)));
  final result = await core.reportSeal(text: text, key: signer.publicKey, signature: Uint8List.fromList(sig), reviewers: reviewKeys);
  if (result == null) throw StateError('The report could not be sealed.');
  return result;
}

class OpenedReport {
  const OpenedReport({required this.report, required this.reporterKey, required this.verified});
  final AbuseReport report;
  final Uint8List reporterKey;
  final bool verified;

  /// The reporter's Uplink id (NetCrypto.idOf their key).
  String get reporterId => NetCrypto.idOf(reporterKey);
}

/// [sealed] (as [sealReport] made it) opened with [mine], a review key's pair; null where it isn't sealed to that key,
/// was changed on the way, or doesn't read as a report.
OpenedReport? openReport(String sealed, NetKeys mine) {
  final value = core.reportOpen(sealed, mine.scalar);
  if (value == null) return null;
  final report = AbuseReport._read(value.text);
  return report == null ? null : OpenedReport(report: report, reporterKey: value.key, verified: value.verified);
}

class MadeReport {
  const MadeReport({required this.id, required this.kind, required this.reason, required this.who, required this.where, required this.at, this.blocked = false});
  final String id;
  final String kind;
  final ReportReason reason;
  final String who;
  final String where;
  final int at;

  /// They were blocked with the report.
  final bool blocked;

  core.ReportMade get _row => (id: id, kind: kind, reason: reason.wire, who: who, place: where, at: at, blocked: blocked);
  Map<String, Object> toJson() => ((jsonDecode(withAdded('[]', this)) as List).single as Map).cast<String, Object>();
  static MadeReport? fromJson(Object? j) => readAll(_raw([j])).firstOrNull;

  static const most = 100;
  static List<MadeReport> readAll(String raw) => [
    for (final it in core.reportsMade(raw)) MadeReport(id: it.id, kind: it.kind, reason: ReportReason.of(it.reason)!, who: it.who, where: it.place, at: it.at, blocked: it.blocked),
  ];
  static String withAdded(String raw, MadeReport added) => core.reportAdd(raw, added._row);
}
