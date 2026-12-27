/// Invites that waited on the relay for this phone's number, taken once the number is verified and offered here.
///
/// Someone texted an invite to a space or circle (lib/invites/text_invites.dart) left a sealed copy on the relay, kept
/// by a hash of this number. When the number is verified in Settings › Me (a code texted to it, services/relay/lib/handles.dart),
/// and whenever the app meets the relay again with one verified, those copies are fetched (the relay gives them only
/// to the install that verified that number), opened with a key made from the number, and offered: a circle among the
/// Circles tab's invites with its banner, a space on the "invited you" ring. Neither is joined until Join is pressed:
/// anyone who knows a number can leave an invite for it, so a space waits among Voice.offers, apart from the spaces,
/// as a circle waits among the circle invites. Who it says invited you is a friend's name only where the friend's
/// install signed it; otherwise it says someone who is not a friend. Each is dropped from the relay once it is held
/// here.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import '../circles/circles.dart';
import '../friends/buddies.dart';
import '../me/me.dart';
import '../net/hub_carrier.dart';
import '../net/net.dart';
import '../sms.dart';
import '../voice/channels.dart';
import '../voice/voice.dart';
import 'invite_relay.dart';
import 'invite_seal.dart';

/// Where an opened invite goes: the app's circles and spaces, or a test's.
abstract class InviteOffers {
  /// Offers [invite]; true once it is held here (offered, or the place already joined), so the relay's copy can go.
  FutureOr<bool> offer(WaitingInvite invite);
}

/// Who an opened invite is said to be from: a friend's name where that friend's install signed it, never the name
/// written in it otherwise, since anyone who knows a number can write any name, and a stranger must not pass as a
/// friend.
String inviteFrom(WaitingInvite invite, {Buddies? buddies}) {
  final id = invite.signer;
  final friend = id == null ? null : (buddies ?? Buddies.instance).byId(id);
  return core.inviteSender(signer: id, id: friend?.id, state: friend?.state, name: friend?.shown) ?? 'Someone (not a friend)';
}

/// The app's: a circle as an invite to Join or put off (Circles.offerLink), a space as an offer on the ring (Voice
/// .offerSpace), neither joined before Join is pressed.
class AppInviteOffers implements InviteOffers {
  const AppInviteOffers();

  @override
  Future<bool> offer(WaitingInvite invite) async {
    final from = inviteFrom(invite);
    if (invite.circle) {
      final got = await Circles.instance.offerLink(invite.link, from: from);
      return got == null || got.held != null || got.invite != null;
    }
    final c = VoiceChannel.fromLink(invite.link);
    if (c == null) return true;
    return Voice.instance.offerSpace(c, from);
  }
}

class PendingInvites {
  PendingInvites({Me? me, InviteAsk? ask, InviteOffers? offers, DateTime Function()? now, Listenable? waitFor})
    : _me = me,
      _askOverride = ask,
      _offers = offers ?? const AppInviteOffers(),
      _now = now ?? DateTime.now,
      _waitFor = waitFor;

  /// The app's: nothing is offered before the circles have started (their first change, Circles.start, which comes
  /// after the spaces'), since an invite offered before would be written over as they read what was kept.
  static final PendingInvites instance = PendingInvites(waitFor: Circles.instance);

  final Me? _me;
  final InviteAsk? _askOverride;
  final InviteOffers _offers;
  final DateTime Function() _now;
  Listenable? _waitFor;

  Me get me => _me ?? Me.instance;

  /// Asked on the app's own connection: the install that verified the number is the one the relay hands them to.
  Future<Map<String, dynamic>> _ask(Map<String, Object?> what) {
    final ask = _askOverride;
    if (ask != null) return ask(what);
    final HubCarrier? hub = Net.instance.hub;
    if (hub == null) return Future.error(const InviteRelayError('The relay server can\'t be reached right now.'));
    return askHub(hub, what);
  }

  bool _started = false;
  core.Core? _engine;
  StreamSubscription<core.InviteJob>? _jobs;

  /// Listens for the number's verification, and for the relay being met with one verified. Once, as the app opens.
  void start() {
    if (_started) return;
    _started = true;
    me.addListener(_check);
    _waitFor?.addListener(_placesReady);
    _check();
  }

  /// What was waited for has changed for the first time (the circles have started): invites may be offered now.
  void _placesReady() {
    _waitFor?.removeListener(_placesReady);
    _waitFor = null;
    _check();
  }

  void _check() {
    if (_waitFor != null) return;
    final engine = _engine ??= (me.started ? me.seat : AppCore(now: _now)).running;
    _jobs ??= engine.inviteJobs().listen(
      (job) => unawaited(
        _handle(engine, job).catchError((Object e) {
          if (kDebugMode) debugPrint('invites: not taken: $e');
        }),
      ),
    );
    unawaited(engine.invitesCheck(verified: me.number, ready: me.ready, paired: Sms.paired));
  }

  Future<void> _handle(core.Core engine, core.InviteJob job, {void Function(int)? offered}) async {
    if (job.ask case final text?) {
      final reply = await _ask((jsonDecode(text) as Map).cast<String, Object?>());
      await engine.invitesHeard(job.ticket, jsonEncode(reply));
    } else if (job.number case final number?) {
      final opened = await core.inviteOpen(number, job.copies);
      await engine.invitesOpened(job.ticket, opened);
    } else {
      final held = <String>[];
      for (final one in job.offers) {
        final at = one.at == null ? null : DateTime.fromMillisecondsSinceEpoch(one.at!);
        final invite = WaitingInvite.fromJson(jsonDecode(one.invite), at: at, signer: one.signer)!;
        if (await _offers.offer(invite)) held.add(one.id);
      }
      offered?.call(held.length);
      await engine.invitesConfirmed(job.ticket, held);
    }
  }

  /// Runs one fetch in isolation, without affecting the phone's hourly check.
  @visibleForTesting
  Future<int> take(String number) async {
    final engine = AppCore(now: _now).running;
    core.InviteJob? pending;
    final jobs = engine.inviteJobs().listen((job) => pending = job);
    var offered = 0;
    try {
      await engine.invitesCheck(verified: number, ready: true, paired: false);
      while (pending != null) {
        final job = pending!;
        pending = null;
        await _handle(engine, job, offered: (count) => offered = count);
      }
      return offered;
    } finally {
      await jobs.cancel();
      await engine.end();
    }
  }
}
