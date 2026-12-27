/// An invite to a space or circle, kept on the relay for someone not on Uplink yet, sealed so the relay holds
/// what it can't read.
///
/// The text the inviter's phone sends has the link in it; this is the copy that waits on the relay
/// (services/relay/lib/invites.dart) for the day the person verifies their number in the app (Settings › Me), so the space or
/// circle is offered to them whether or not the text's link was ever tapped.
///
/// - Kept by [numberHash]: the hash a verified number is linked by on the relay (lib/me/me.dart's handleKey, the relay's
///   `Handles.keyOf`), so the relay can hand it only to the install that proved the number. It has to be that hash,
///   which also means the relay, or anyone with its file, can tell which numbers have invites waiting: there are few
///   enough numbers to hash them all.
/// - Sealed with [sealKey], made from the number by a slow, salted derivation (scrypt), a fresh salt for each invite.
///   A guess at a number is then a fraction of a second's work for each blob, rather than nothing, so reading the
///   whole file would take years, not seconds; the person it is for opens their few at once.
/// - Signed by the inviter's install key and checked as it is opened ([WaitingInvite.signer]): anyone who knows a
///   number can leave an invite for it, so the name written in it is only shown as a friend's where the key that
///   signed it is that friend's (lib/invites/pending_invites.dart).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

/// What is sealed: which kind of place, its link, its name as the inviter saw it, and who invited.
class WaitingInvite {
  const WaitingInvite({required this.kind, required this.link, required this.name, required this.by, this.at, this.signer});

  /// 'space' or 'circle'.
  final String kind;

  /// The satellite.im/join link (gogho.st/join, made before the move), as the text had it.
  final String link;
  final String name;

  /// The inviter's name as they wrote it; empty where they have none. Nobody checks it: show it as a friend's only
  /// where [signer] is that friend.
  final String by;

  /// When the relay kept it, as it says; null before.
  final DateTime? at;

  /// The install that signed it (NetCrypto.idOf its key), where the signature checks out for the number it was
  /// opened with; null where it was not signed, or the signature does not fit.
  final String? signer;

  bool get circle => kind == 'circle';

  /// The same, as the relay dated it.
  WaitingInvite keptAt(DateTime? when) => WaitingInvite(kind: kind, link: link, name: name, by: by, at: when, signer: signer);

  /// What is sealed: the kind, the link, the place's name and the inviter's. Its date and its signer are not in it.
  String get record => core.inviteRecord(kind: kind, link: link, name: name, by: by);
  Map<String, Object> toJson() => (jsonDecode(record) as Map).cast<String, Object>();

  static WaitingInvite? fromJson(Object? j, {DateTime? at, String? signer}) {
    if (j is! Map) return null;
    final read = core.inviteRead(jsonEncode(j));
    if (read == null) return null;
    final it = jsonDecode(read) as Map;
    return WaitingInvite(kind: it['k'] as String, link: it['l'] as String, name: it['n'] as String, by: it['by'] as String, at: at, signer: signer);
  }

  static WaitingInvite opened(core.InviteOffered it) => fromJson(jsonDecode(it.invite), signer: it.signer, at: it.at == null ? null : DateTime.fromMillisecondsSinceEpoch(it.at!))!;
}

String? inviteNumber(String number) => core.inviteNumber(number);
String? copyNumber(String raw, {String? own}) => core.inviteNumbers([raw], own).firstOrNull;
String numberHash(String e164) => core.inviteHash(e164);

Future<Uint8List> sealKey(String e164, List<int> salt) => core.inviteKey(e164, Uint8List.fromList(salt));

Uint8List inviteSigned(String e164, WaitingInvite invite) => core.inviteWords(e164, invite.record)!;

Future<String> sealInvite(String e164, WaitingInvite invite, {List<int>? publicKey, List<int>? signature}) async {
  final to = (number: e164, key: publicKey == null ? null : Uint8List.fromList(publicKey), signature: signature == null ? null : Uint8List.fromList(signature));
  return (await core.inviteSeal(invite.record, to))!;
}

Future<WaitingInvite?> openInvite(String e164, String blob, {DateTime? at}) async {
  final got = await core.invitesOpen(
    e164,
    jsonEncode({
      'list': [
        {'i': '', 'b': blob, 'at': at?.millisecondsSinceEpoch},
      ],
    }),
  );
  return got.offer.isEmpty ? null : WaitingInvite.opened(got.offer.first);
}

/// The words of the text an invite goes as. [me] is the inviter's name; without one the text says nobody's.
String inviteText({required String me, required String name, required String link}) =>
    me.trim().isEmpty ? 'You\'re invited to join $name on Uplink: $link' : '${me.trim()} invited you to join $name on Uplink: $link';
