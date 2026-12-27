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
import 'dart:math';

import 'package:flutter/foundation.dart';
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
  TelegramApproval(this._telegram, this._port, {String? me}) : _me = me ?? _name() {
    _telegram.addListener(_changed);
    _changed();
  }

  static TelegramApproval? instance;

  /// The app's own, once.
  static void startApp(AppState app) {
    final telegram = Inbox.instance.networks.whereType<Telegram>().firstOrNull;
    if (instance != null || telegram == null || StoreBuild.on) return;
    final port = AppTelegramApprovalPort(app, telegram);
    final approval = instance = TelegramApproval(telegram, port);
    port.listen(approval);
    unawaited(approval.say());
  }

  /// What a message about it is sent as.
  static const kind = 'telegram-mine';

  /// How soon what could not be sent (the network not up yet, as the app starts) is tried again, and how many times.
  static const retry = Duration(seconds: 5);
  static const tries = 24;

  /// How long Telegram has, once it runs, to ask for the person's number.
  static const patience = Duration(seconds: 20);

  final Telegram _telegram;
  final TelegramApprovalPort _port;

  /// This run of the app among the account's devices, so that a link is approved by one of them.
  final String _me;
  static String _name() {
    final r = Random.secure();
    return [for (var i = 0; i < 4; i++) r.nextInt(0x100000000).toRadixString(36)].join();
  }

  bool _in = false, _asked = false, _signingIn = false;
  Timer? _later;
  int _failed = 0;

  bool get _ready => _telegram.state == InboxState.ready;

  /// Whether another device should sign this one in. Not once the person is giving Telegram a code or a password.
  bool get _wants =>
      !_ready &&
      !_port.wasIn &&
      _port.wanted &&
      switch (_telegram.step) { InboxStep.none || InboxStep.phone || InboxStep.elsewhere => true, _ => false };

  void _changed() {
    if (_ready == _in) return;
    _in = _ready;
    _port.nowIn();
    // Asked for again, should the person sign in to it on another device later ([read]).
    if (!_in) _asked = false;
    if (_in) unawaited(say());
  }

  /// Says that this device is signed in, or asks who is where it would be; nothing where neither is so. Tried again
  /// where it did not go.
  Future<void> say() async {
    _later?.cancel();
    final body = _ready ? {'dir': 'here', 'from': _me} : (_wants ? {'dir': 'who'} : null);
    if (body == null) return;
    _asked = true;
    if (await _port.send(body)) {
      _failed = 0;
    } else if (_failed < tries) {
      _failed++;
      _later?.cancel();
      _later = Timer(retry, () => unawaited(say()));
    }
  }

  /// What the account keeps was read (CurlSync.pull): asks, once, where Telegram has come to be wanted here since.
  void read() {
    if (!_asked && _wants) unawaited(say());
  }

  /// What another device of this account said.
  Future<void> heard(Map<String, Object?> body) async {
    final from = body['from'], link = body['link'];
    switch (body['dir']) {
      case 'who' when _ready:
        await say();
      case 'here' when from is String && _wants:
        await _signIn(from);
      case 'link' when link is String && body['to'] == _me && _ready:
        final why = await _telegram.approveLogin(link);
        if (why != null) debugPrint('telegram: a phone was not signed in');
    }
  }

  /// On the phone: fetches what Telegram runs on where it isn't here, asks Telegram for a login link, and has the device
  /// [by] approve it.
  Future<void> _signIn(String by) async {
    if (_signingIn) return;
    _signingIn = true;
    try {
      await _port.switchOn();
      await _telegram.begin();
      await _asksForNumber();
      if (!_wants) return;
      final link = await _telegram.askLoginLink();
      if (_wants) await _port.send({'dir': 'link', 'to': by, 'link': link});
    } catch (e) {
      // Asked again as the app next starts or comes to the front. Until then the person can give their number.
      debugPrint('telegram: no link for another device: ${e.runtimeType}');
    } finally {
      _signingIn = false;
    }
  }

  /// Waits until Telegram asks who this is, which is when it gives a link.
  Future<void> _asksForNumber() async {
    bool there() => _telegram.step != InboxStep.none || _telegram.state != InboxState.signingIn;
    if (there()) return;
    final done = Completer<void>();
    void look() {
      if (there() && !done.isCompleted) done.complete();
    }

    _telegram.addListener(look);
    try {
      await done.future.timeout(patience);
    } finally {
      _telegram.removeListener(look);
    }
  }

  void dispose() {
    _later?.cancel();
    _telegram.removeListener(_changed);
  }
}

/// The app's own: the account's own room (Net.sendMine), and the choices kept on this device.
class AppTelegramApprovalPort implements TelegramApprovalPort {
  AppTelegramApprovalPort(this._app, this._telegram);
  final AppState _app;
  final Telegram _telegram;

  @override
  bool get wanted =>
      PlatformInfo.isAndroid &&
      _telegram.configured &&
      _telegram.canConnect &&
      // Switched on since it was switched off here, or never switched off.
      (_app.choice(Inbox.offByHandKey(_telegram.id), '') != 'hand' || _on > PluginSync.onBefore) &&
      _on > 0;

  /// When the person last switched it on, or signed in to it, on any of their devices; 0 where they switched it off since.
  int get _on => PluginSync.instance.saidOnAt('net${_telegram.id}');

  /// [_on] as it was when Telegram was last signed in to here.
  static const _onKey = 'tg_in_on';

  @override
  bool get wasIn {
    if (!_app.flag('tg_was_in', fallback: false)) return false;
    final then = int.tryParse(_app.choice(_onKey, ''));
    // By a build that didn't note it: from now on.
    if (then == null) _note();
    return then == null || _on <= then;
  }

  @override
  void nowIn() {
    if (!_app.flag('tg_was_in', fallback: false)) _app.setFlag('tg_was_in', true);
    _note();
  }

  void _note() => unawaited(
    PluginSync.instance.known.then((_) {
      if (PluginSync.instance.enabled && _app.choice(_onKey, '') != '$_on') _app.set(_onKey, '$_on');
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
    if (!Sms.ownNetwork) return false;
    try {
      return (await Net.instance.sendMine(Envelope(kind: TelegramApproval.kind, body: body, ack: false), room: 'live', relay: false)).sent;
    } catch (_) {
      return false;
    }
  }

  /// What the account's other devices say of Telegram, and their saying they are here.
  void listen(TelegramApproval approval) {
    Net.instance.listen((r) {
      if (!r.sealed || !Sms.ownNetwork) return;
      final me = Buddies.instance.me?.id;
      if (me == null || r.peer.id != me) return;
      if (r.envelope.kind == TelegramApproval.kind) {
        unawaited(approval.heard(r.envelope.body));
      } else if (r.envelope.kind == OwnRoom.helloKind) {
        unawaited(approval.say());
      }
    });
  }
}
