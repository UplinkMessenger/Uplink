/// Telegram on a phone, signed in to by a device of the same Uplink account that already is: nothing to scan or type.
///
/// Telegram gives each device a session of its own, so none is handed over (lib/inbox/curl_sync.dart does that for the
/// services with cookies). It has a way for one signed-in device to let another in instead: the new one asks for a login
/// link, and the other approves it, as when Telegram's own app scans a computer's code (Telegram.askLoginLink,
/// Telegram.approveLogin). A two-step password is still typed on the phone.
///
/// The link goes by the account's own room, sealed to the account's own key (lib/net/own_room.dart), to the devices that
/// are there now; nothing is kept for one that is away, as a link is good for half a minute. In words:
///
/// - `who`: a phone that would be signed in asks who is.
/// - `here`: a device signed in to Telegram says so, as it starts, as it is signed in, and to a `who`.
/// - `link`: the phone's login link, for the one device that said `here`.
///
/// A phone does this by itself where the last the person did with Telegram's switch, on any of their devices, was to turn
/// it on (PluginSync.saidOn), and only until it has been signed in once: signed out of afterwards, it stays signed out
/// until they sign in to Telegram on another device again.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/packet.dart';

import '../app_state.dart';
import '../friends/buddies.dart';
import '../net/net.dart';
import '../net/own_room.dart';
import '../platform_info.dart';
import '../plugins/plugin_sync.dart';
import '../sms.dart';
import '../store_build.dart';
import 'inbox.dart';
import 'telegram.dart';
import 'sign_in_help.dart';

/// How [TelegramApproval] reaches the account's other devices, and what it knows of this one. The app's is
/// [AppTelegramApprovalPort]; a test's is its own.
abstract class TelegramApprovalPort {
  /// Sends [body] to the account's other devices that are there now. Whether it went.
  Future<bool> send(Map<String, Object?> body);

  /// A phone, on which the person would have Telegram: on here or on another of their devices, and not switched off here.
  bool get wanted;

  /// Whether Telegram was signed in to here since the person last switched it on, or signed in to it, anywhere.
  bool get wasIn;

  /// It is signed in to here, or was until now.
  void nowIn();

  /// Switches Telegram on here, so that it can be signed in to.
  Future<void> switchOn();
}

class TelegramApproval {
  TelegramApproval(this._telegram, this._port, {String? me, SignInHelp? help}) : _help = help ?? SignInHelp() {
    _help.telegram = () => (
      ready: _telegram.state == InboxState.ready, signingIn: _telegram.state == InboxState.signingIn,
      step: _telegram.step.name, wanted: _port.wanted, previous: _port.wasIn, name: me,
    );
    _help.approval = _handle;
    _telegram.addListener(_changed);
    _changed();
  }

  static TelegramApproval? instance;

  /// The app's own, once.
  static void startApp(AppState app) {
    final telegram = Inbox.instance.networks.whereType<Telegram>().firstOrNull;
    if (instance != null || telegram == null || StoreBuild.on) return;
    final port = AppTelegramApprovalPort(app, telegram);
    final approval = instance = TelegramApproval(telegram, port, help: SignInHelp.app);
    port.listen(approval);
    unawaited(approval.say());
  }

  /// What a message about it is sent as.
  static final _td = core.tdSettings();
  static String get kind => _td.kind;

  /// How soon what could not be sent (the network not up yet, as the app starts) is tried again, and how many times.
  static final retry = Duration(milliseconds: _td.retry);
  static int get tries => _td.tries;

  /// How long Telegram has, once it runs, to ask for the person's number.
  static final patience = Duration(milliseconds: _td.patience);

  final Telegram _telegram;
  final TelegramApprovalPort _port;

  final SignInHelp _help;

  void _changed() => unawaited(_help.step(core.HelpEvent.telegramChanged));

  Future<void> say() => _help.step(core.HelpEvent.telegramSay);
  void read() => unawaited(_help.step(core.HelpEvent.telegramRead));
  Future<void> heard(Map<String, Object?> body) => _help.step(core.HelpEvent.telegramHeard, body: jsonEncode(body));

  Future<void> _handle(core.HelpJob job, core.HelpStep result) async {
    switch (job.task) {
      case core.HelpTask.remember:
        _port.nowIn();
      case core.HelpTask.say:
        final sent = await _port.send(jsonDecode(job.body) as Map<String, Object?>);
        await _help.step(core.HelpEvent.telegramSent, yes: sent);
      case core.HelpTask.sayLink:
        await _port.send(jsonDecode(job.body) as Map<String, Object?>);
      case core.HelpTask.switchOn:
        var begun = false;
        try {
          await _port.switchOn();
          await _telegram.begin();
          begun = true;
        } catch (e) {
          debugPrint('telegram: no link for another device: ${e.runtimeType}');
        }
        await _help.step(core.HelpEvent.telegramBegun, yes: begun);
      case core.HelpTask.askLink:
        String? link;
        try {
          link = await _telegram.askLoginLink();
        } catch (e) {
          debugPrint('telegram: no link for another device: ${e.runtimeType}');
        }
        await _help.step(core.HelpEvent.telegramLink, yes: link != null, body: link ?? '');
      case core.HelpTask.approve:
        if (await _telegram.approveLogin(job.body) != null) debugPrint('telegram: a phone was not signed in');
      default:
        break;
    }
  }

  void dispose() {
    _telegram.removeListener(_changed);
    _help.telegram = null;
    _help.approval = null;
    if (!identical(_help, SignInHelp.app)) _help.dispose();
  }
}

/// The app's own: the account's own room (Net.sendMine), and the choices kept on this device.
class AppTelegramApprovalPort implements TelegramApprovalPort {
  AppTelegramApprovalPort(this._app, this._telegram);
  final AppState _app;
  final Telegram _telegram;

  static String get _onKey => TelegramApproval._td.saved;

  core.HelpChoice _choice({bool remember = false}) => core.tdChoice((
    android: PlatformInfo.isAndroid, configured: _telegram.configured, connect: _telegram.canConnect,
    off: _app.choice(Inbox.offByHandKey(_telegram.id), ''),
    on: PluginSync.instance.saidOnAt('net${_telegram.id}'),
    syncing: PluginSync.instance.enabled,
    was: _app.flag(TelegramApproval._td.was, fallback: false),
    saved: _app.choice(_onKey, ''),
    remember: remember,
  ));

  @override
  bool get wanted => _choice().wanted;

  @override
  bool get wasIn {
    final choice = _choice();
    if (choice.keep != null) _note();
    return choice.wasIn;
  }

  @override
  void nowIn() {
    if (!_app.flag(TelegramApproval._td.was, fallback: false)) _app.setFlag(TelegramApproval._td.was, true);
    _note();
  }

  void _note() => unawaited(
    PluginSync.instance.known.then((_) {
      if (_choice(remember: true).keep case final stamp?) _app.set(_onKey, stamp);
    }),
  );

  @override
  Future<void> switchOn() async {
    if (!_telegram.enabled) await Inbox.instance.enable(_telegram);
  }

  /// Only where this install runs the account's own network: a computer that follows its phone has none, and asks the
  /// phone across their link instead (Telegram.answerComputer).
  @override
  Future<bool> send(Map<String, Object?> body) async {
    final route = core.helpRoute(Sms.ownNetwork, false);
    if (route == null) return false;
    try {
      final request = Envelope(kind: route.kind, body: body, ack: route.ack);
      return (await Net.instance.sendMine(request, room: route.room, relay: route.relay)).sent;
    } catch (_) {
      return false;
    }
  }

  /// What the account's other devices say of Telegram, and their saying they are here.
  void listen(TelegramApproval approval) {
    Net.instance.listen((r) {
      final action = core.tdApproval(
        sealed: r.sealed, own: Sms.ownNetwork, me: Buddies.instance.me?.id,
        peer: r.peer.id, kind: r.envelope.kind, hello: OwnRoom.helloKind,
      );
      switch (action) {
        case .ignore:
          return;
        case .heard:
          unawaited(approval.heard(r.envelope.body));
        case .say:
          unawaited(approval.say());
      }
    });
  }
}
