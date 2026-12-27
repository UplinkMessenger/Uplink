/// Inviting someone not on Uplink by a text from your own phone, and leaving a sealed copy of the invite on
/// the relay for the day they set the app up.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../me/me.dart';
import '../net/hub_carrier.dart' show NetSigner;
import '../net/net.dart';
import '../sms.dart';
import 'invite_relay.dart';
import 'invite_seal.dart';

/// Someone to text: a name to say who, and the number the text goes to.
class TextInvitee {
  const TextInvitee(this.name, this.number, {this.onGhost = false});
  final String name;
  final String number;

  /// A friend by number, on the app already: texted, but no copy is left for them to find on setting up.
  final bool onGhost;
}

/// Sends the texts and leaves the copies. The arguments are for a test; the app's own otherwise: [sendText] texts from
/// the phone, or through it on a paired computer; [ask] leaves the copies over the app's connection to the relay;
/// [signer] signs each copy with this install's key; [ownNumber] is the inviter's own number, which says what country
/// a contact saved without one is in; [viaPhone] has the phone leave the copies, on a paired computer.
class TextInvites {
  TextInvites({
    Future<int> Function(List<String> to, String words)? sendText,
    InviteAsk? ask,
    NetSigner? Function()? signer,
    Future<String?> Function()? ownNumber,
    Future<int> Function(List<String> numbers, WaitingInvite invite)? viaPhone,
  }) : _sendText = sendText ?? ((to, words) => Sms.instance.send(to, words)),
       _ask = ask ?? askAnyHub,
       _signer = signer ?? (() => Net.instance.hub?.signer),
       _ownNumber = ownNumber ?? _appOwnNumber,
       _viaPhone = viaPhone ?? (ask == null ? _phoneLeaves : null);

  final Future<int> Function(List<String> to, String words) _sendText;
  final InviteAsk _ask;
  final NetSigner? Function() _signer;
  final Future<String?> Function() _ownNumber;
  final Future<int> Function(List<String> numbers, WaitingInvite invite)? _viaPhone;

  /// The number this phone verified in Settings › Me, else the one its SIM says.
  static Future<String?> _appOwnNumber() async {
    final verified = Me.instance.links['phone'];
    if (verified != null) return verified;
    try {
      return await Sms.instance.ownNumber();
    } catch (_) {
      return null;
    }
  }

  /// On a paired computer the phone leaves them, signed with its key and over its connection (Me.forComputer's
  /// `invite-leave`): the computer has no connection of its own the relay would take them from.
  static Future<int> _phoneLeaves(List<String> numbers, WaitingInvite invite) async {
    final got = await Sms.instance.me({'dir': 'invite-leave', 'who': numbers, 'invite': invite.toJson()});
    return _receipt(0, got);
  }

  static int _receipt(int kept, Map<String, dynamic> reply) {
    return core.inviteReceipt(kept, jsonEncode(reply)) ?? (throw const FormatException('Invalid invitation receipt'));
  }

  static core.InviteTextReport _delivery(List<TextInvitee> who, List<bool>? sent) {
    return core.inviteTextReport([for (final w in who) (number: w.number, onApp: w.onGhost)], sent);
  }

  /// Texts [invite]'s words to each of [who], one text each (never a group text: they don't know each other), and
  /// gives back those it could not text. The copies for the relay are left after, for those reached, without
  /// waiting: the text has the link whether or not they are kept ([left] says how that went, for a test).
  Future<List<TextInvitee>> send(List<TextInvitee> who, WaitingInvite invite, String words) async {
    final people = List<TextInvitee>.of(who, growable: false);
    final sent = <bool>[];
    for (final to in core.inviteTexts([for (final w in people) w.number])) {
      try {
        await _sendText(to, words);
        sent.add(true);
      } catch (_) {
        sent.add(false);
      }
    }
    final delivery = _delivery(people, sent);
    left = _leave(delivery.copies, invite);
    unawaited(
      left!.catchError((Object e) {
        // Nothing to tell the person: their text went, with the link in it.
        Sms.instance.devLog('invites', 'not left on the relay: $e');
        return 0;
      }),
    );
    return [for (final i in delivery.failed) people[i]];
  }

  /// The last copies being left ([send]): how many the relay kept.
  Future<int>? left;

  /// Leaves a sealed copy of [invite] for each of [who] whose number's country is known ([copyNumber]), each signed
  /// by this install; gives back how many the relay kept.
  Future<int> leave(List<TextInvitee> who, WaitingInvite invite) async {
    return _leave(_delivery(who, null).copies, invite);
  }

  Future<int> _leave(List<String> wanted, WaitingInvite invite) async {
    if (wanted.isEmpty) return 0;
    final phone = _viaPhone;
    final paired = phone != null && Sms.paired;
    final text = invite.record;
    final plan = core.invitePlan(wanted: wanted, text: text, own: paired ? null : await _ownNumber(), paired: paired);
    if (plan == null) return 0;
    if (plan.phone case final request?) {
      final numbers = ((jsonDecode(request) as Map)['who'] as List).cast<String>();
      return phone!(numbers, invite);
    }
    final signer = _signer();
    final to = <core.InviteTo>[];
    for (final ask in plan.sign) {
      Uint8List? signature;
      try {
        signature = await signer?.sign(ask.words);
      } catch (_) {
        // It still opens unsigned, without attributing it to a friend.
      }
      to.add((number: ask.number, key: signature == null ? null : signer?.publicKey, signature: signature));
    }
    var kept = 0;
    for (final question in await core.invitesLeave(text, to)) {
      final got = await _ask((jsonDecode(question) as Map).cast<String, Object?>());
      kept = _receipt(kept, got);
    }
    return kept;
  }
}
