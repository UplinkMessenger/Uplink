import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;

import '../account/account.dart';
import '../app_core.dart';
import '../app_state.dart';
import '../chat/kept_lists.dart';
import '../me/me.dart';
import '../platform_info.dart';
import '../sms.dart';
import '../store_build.dart';
import 'account_helper.dart';
import 'inbox.dart';
import 'synced_sign_in.dart';
import 'telegram_approval.dart';

/// What the core asks for the networks of this device.
mixin SignInsHost implements core.Host {
  CurlSync? signIns;
  CurlSync get _signIns => signIns ?? (throw const core.CoreRefusal('Not started'));

  @override
  Future<core.NetworksHere> networksHere() => _signIns.here();

  /// On a computer that follows its phone: tells the phone of the sign-ins here and asks for its own. Nothing where it is
  /// away or too old to say.
  @override
  Future<String?> phoneAsk(String held) async {
    try {
      return jsonEncode(await Sms.instance.signInsOfPhone(held: (jsonDecode(held) as Map).cast()));
    } catch (_) {
      return null;
    }
  }

  @override
  void networkStart(String id) => unawaited(_signIns.start(id));
  @override
  void passcodeAsk(String id) => _signIns.named(id)?.waitsForPasscode = true;
  @override
  void networkSignIn(String id, String signIn) => unawaited(_signIns.signIn(id, signIn));
}

/// The sign-ins to other services ("cURL entries"), synced through the Uplink account so a service signed in to once is
/// signed in to everywhere.
///
/// They come from a sign-in made in the app ([share]) and from the browser extension, which captures those of a signed-in
/// browser. The core keeps them in the account's sealed blob on the relay, which can't read it, and says which of them this
/// device is to sign in with (native/core/src/sign_ins/kept.rs). The networks themselves are started and signed in to here.
///
/// **On a phone** nothing has to be done by hand: a network the person switched on on another device, and that has a sign-in
/// here, is switched on, what it runs on is fetched, and it is signed in to. One the person switched off is left off, until
/// they sign in to it somewhere again. X is made ready and asks for its passcode, which is never kept. A computer signs in
/// by itself only to what is switched on there, and to Discord.
class CurlSync {
  CurlSync._() : phone = PlatformInfo.isAndroid, _networks = (() => Inbox.instance.networks) {
    AccountHelper.onShare = share;
    AccountHelper.onUnshare = unshare;
  }
  static final CurlSync instance = CurlSync._();

  /// One with its own networks (a test).
  @visibleForTesting
  CurlSync.forTest({required Iterable<InboxNetwork> Function() networks, this.phone = false}) : _networks = networks;

  /// A phone, which is signed in to what the account's other devices are without being asked.
  final bool phone;
  final Iterable<InboxNetwork> Function() _networks;

  AppState? _app;
  AppCore? _seat;
  Timer? _links;

  /// Nothing is read or shared before this. In the App Store build, which has none of the networks these sign-ins are for
  /// (lib/store_build.dart), what the account keeps is left as it is for its other devices.
  void begin(AppState app, {AppCore? seat}) {
    _app = app;
    final it = _seat = seat ?? AppCore.of(app);
    if (!StoreBuild.on) {
      it
        ..signIns = this
        ..running.add(core.CorePart(begin: (core) => core.signInsBegin().ignore()));
    }
    // A computer's window stays open for days: the linked chats are read again while the app runs, too.
    _links?.cancel();
    var ticks = 0;
    _links = Timer.periodic(const Duration(minutes: 2), (_) {
      if ((!Me.instance.syncV2 || ++ticks % 5 == 0) && identical(KeptLists.instance.app, app)) unawaited(KeptLists.instance.syncLinks());
    });
  }

  /// Brings this device and the account's others into step: every service kept for the account that this device isn't signed
  /// in to is signed in here, and every one it is signed in to that the account doesn't keep yet is kept for it. As the relay
  /// is reached and the app comes to the front; by itself it is done again every few minutes.
  Future<void> pull() async {
    if (StoreBuild.on) return;
    try {
      await _seat?.forAccount((core, work) => core.signInsPull(work));
    } catch (_) {
      // Whatever went wrong is tried again at the next pull.
    }
    TelegramApproval.instance?.read();
  }

  /// Keeps the sign-in to [serviceId] just made on this device for the account's other devices. It is what the network now
  /// holds, or [cookies] where that can't be read.
  void share(String serviceId, Map<String, String> cookies) => _seat?.running.signInShare(serviceId, jsonEncode(SyncedSignIn(cookies).toJson())).ignore();

  /// Signed out of [serviceId] on this device: its sign-in is removed from what the account keeps. The account's other
  /// devices stay signed in, and do not put it back; a sign-in made after this one is kept as any.
  void unshare(String serviceId) => _seat?.running.signInUnshare(serviceId).ignore();

  /// This device was signed in to [serviceId] with [one], which the account keeps, by the person.
  void took(String serviceId, SyncedSignIn one) => _seat?.running.signInTook(serviceId, jsonEncode(one.toJson())).ignore();

  /// The sign-in to [serviceId] the account keeps, for the person to sign in with; null where there is none. Google
  /// Messages' ('gmessages', GMFB-10) are read here rather than applied: pairing makes Google ask for an emoji on the
  /// phone, so it is started by the person, from Google Messages' setup (lib/gm/google_signin_flow.dart).
  Future<SyncedSignIn?> entryOf(String serviceId) async {
    try {
      final said = await _seat?.forAccount((core, work) => core.signInKept(work, serviceId));
      return said == null ? null : SyncedSignIn.read(jsonDecode(said));
    } catch (_) {
      return null;
    }
  }

  /// On the phone, for a paired computer that asks ('signins' across the link): the sign-ins this phone holds, and those the
  /// account keeps where this phone can read them. Only a computer paired with this phone can ask, and the link is sealed end
  /// to end (docs/app/desktop.md). The computer says which it holds itself as it asks (`held`), and this phone signs in with
  /// those.
  Future<Map<String, Object?>> forComputer(Map<String, Object?> args) async {
    try {
      final said = await _seat?.forAccount((core, work) => core.signInsAsked(work, jsonEncode(args)));
      if (said != null) return (jsonDecode(said) as Map).cast();
    } catch (_) {}
    return const {'entries': <String, Object?>{}};
  }

  // --- how the networks stand on this device, for the core

  AccountHelper? named(String id) => _networks().whereType<AccountHelper>().where((n) => n.id == id).firstOrNull;

  Future<core.NetworksHere> here() async {
    final app = _app!;
    return (
      phone: phone,
      follows: Sms.remote,
      name: Account.instance.profiles.deviceName,
      told: (_seat!.keeper ?? Me.instance).syncV2,
      networks: [
        for (final n in _networks())
          if (n is AccountHelper)
            (
              id: n.id,
              state: switch (n.state) {
                InboxState.unavailable => core.NetworkState.unavailable,
                InboxState.signedOut => core.NetworkState.signedOut,
                InboxState.signingIn => core.NetworkState.signingIn,
                InboxState.ready => core.NetworkState.ready,
              },
              on: n.enabled,
              // Every network a device finds no session of at its first start is settled off (Inbox._startOne), which is not
              // the person's choice.
              off: app.choice('inbox_on_${n.id}', '') != 'off'
                  ? core.NetworkOff.no
                  : app.choice(Inbox.offByHandKey(n.id), '') == 'hand'
                  ? core.NetworkOff.byHand
                  : core.NetworkOff.settled,
              canConnect: n.canConnect,
              passcode: n.service.passcode,
              held: switch (await n.heldSignIn()) {
                final held? => jsonEncode(held.toJson()),
                null => null,
              },
            ),
      ],
    );
  }

  /// Switches a network on, fetches what it runs on where that isn't here, and starts it. Its helper takes a moment to say
  /// that it is up, which the core is told of.
  Future<void> start(String id) async {
    final n = named(id), running = _seat!.running;
    try {
      if (n != null && n.state == InboxState.unavailable) await Inbox.instance.enable(n);
    } catch (_) {
      // One that can't be fetched now is tried again at a later pull.
    }
    if (n != null && n.state == InboxState.unavailable) {
      late final Timer patience;
      void up() {
        if (n.state == InboxState.unavailable && patience.isActive) return;
        patience.cancel();
        n.removeListener(up);
        running.networksChanged().ignore();
      }

      patience = Timer(const Duration(seconds: 10), up);
      n.addListener(up);
    }
    running.networkStarted(id).ignore();
  }

  Future<void> signIn(String id, String signIn) async {
    var went = false;
    try {
      if (SyncedSignIn.read(jsonDecode(signIn)) case final one?) went = await named(id)?.signInSynced(one) ?? false;
    } catch (_) {}
    _seat!.running.networkSignedIn(id, went).ignore();
  }
}
