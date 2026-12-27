/// A linking code that a phone can't scan off its own screen (Signal's Link new device), drawn by the person's own
/// computer instead: they press for it on the phone, and it is on the computer. Nothing is typed or sent about.
///
/// The code goes by the account's own room, sealed to the account's own key (lib/net/own_room.dart), to the devices
/// that are there now; nothing is kept for one that is away, as a code is good for a minute or two. In words:
///
/// - `show`: the phone's code for a service, and again each time the service renews it.
/// - `shown`: a computer has it on its screen, and what that computer is called.
/// - `closed`: the person closed it on the computer.
/// - `end`: the phone is linked, or has given up.
///
/// An older Uplink on the computer doesn't know the words and says nothing: the phone then offers a link to share
/// (lib/net/pair_room.dart), as it does where there is no computer.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/packet.dart';

import '../account/account.dart';
import '../friends/buddies.dart';
import '../app/native_client.dart';
import '../net/net.dart';
import '../sms.dart';
import '../store_build.dart';
import 'sign_in_help.dart';

/// How [CodeOnComputer] reaches the account's other devices, and what it knows of this one. The app's is
/// [AppCodeOnComputerPort]; a test's is its own.
abstract class CodeOnComputerPort {
  /// Sends [body] to the account's other devices that are there now. Whether it went.
  Future<bool> send(Map<String, Object?> body);

  /// Whether this device draws the codes of the account's phones: a computer.
  bool get draws;

  /// What this device is called.
  String get name;
}

/// A phone's code, for this computer to draw.
@immutable
class PhoneCode {
  const PhoneCode({required this.id, required this.service, required this.code, required this.from});

  /// The one linking it is of: a service renews its code meanwhile.
  final String id;
  final String service, code;

  /// The phone, as it calls itself.
  final String from;
}

class CodeOnComputer {
  CodeOnComputer(this._port, {SignInHelp? help}) : _help = help ?? SignInHelp() {
    _help.screen = () => (draws: _port.draws, name: _port.name);
    _help.computer = _handle;
  }

  final SignInHelp _help;
  final CodeOnComputerPort _port;

  static CodeOnComputer? instance;

  /// Told once [instance] is there: the computer's window may be up before the account's network is started, or after.
  static void Function()? started;

  /// The app's own, once.
  static void startApp() {
    if (instance != null || StoreBuild.on) return;
    final port = AppCodeOnComputerPort();
    port.listen(instance = CodeOnComputer(port, help: SignInHelp.app));
    started?.call();
  }

  /// What a message about it is sent as.
  static final _exchange = core.helpComputer();
  static String get kind => _exchange.kind;

  /// How long a code stays on a computer that hears no more of it (the phone lost its connection): well past the time
  /// the services renew theirs in.
  static final forgottenAfter = Duration(milliseconds: _exchange.forgotten);

  final shown = ValueNotifier<PhoneCode?>(null);
  CodeForComputer? _mine;

  void heard(Map<String, Object?> body) => unawaited(_help.step(core.HelpEvent.codeHeard, body: jsonEncode(body)));
  void putAway() => unawaited(_help.step(core.HelpEvent.codeClose));

  Future<void> _handle(core.HelpJob job, core.HelpStep result) async {
    if (job.task == core.HelpTask.display) {
      final code = result.shown;
      shown.value = code == null ? null : PhoneCode(id: code.id, service: code.service, code: code.code, from: code.from);
      _mine?._show(result);
      return;
    }
    final sent = await _port.send(jsonDecode(job.body) as Map<String, Object?>);
    if (job.task == core.HelpTask.askComputer) {
      await _help.step(core.HelpEvent.codeSent, id: job.id, yes: sent);
    }
  }

  void dispose() {
    _help.screen = null;
    _help.computer = null;
    if (!identical(_help, SignInHelp.app)) _help.dispose();
    shown.dispose();
  }
}

/// A single phone sign-in screen, updated when the computer answers, closes the window or times out.
class CodeForComputer extends ChangeNotifier {
  CodeForComputer(this._all, this.service);
  final CodeOnComputer _all;
  final String service;
  static final patience = Duration(milliseconds: CodeOnComputer._exchange.patience);

  Completer<bool>? _answer;
  String? get on => _on;
  String? _on;
  bool get asking => _answer != null;
  bool _gone = false;

  Future<bool> show(String code) {
    if (_answer case final answer?) return answer.future;
    if (!identical(_all._mine, this)) _all._mine?.end();
    _all._mine = this;
    final answer = _answer = Completer<bool>();
    unawaited(_all._help.step(core.HelpEvent.codeShow, id: service, body: code));
    return answer.future;
  }

  void refresh(String code) {
    if (identical(_all._mine, this)) unawaited(_all._help.step(core.HelpEvent.codeRefresh, body: code));
  }

  void _show(core.HelpStep result) {
    _on = result.on;
    if (!result.asking) {
      _answer?.complete(_on != null);
      _answer = null;
    }
    if (!_gone) notifyListeners();
  }

  void end() {
    if (!identical(_all._mine, this)) return;
    _all._mine = null;
    _on = null;
    _answer?.complete(false);
    _answer = null;
    unawaited(_all._help.step(core.HelpEvent.codeEnd));
    if (!_gone) notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    end();
    super.dispose();
  }
}

class AppCodeOnComputerPort implements CodeOnComputerPort {
  @override
  bool get draws => core.loginDevice(NativeClient.current.name, null).scan;

  @override
  String get name => Account.instance.profiles.deviceName;

  /// Only where this install runs the account's own network: a computer that follows its phone has none.
  @override
  Future<bool> send(Map<String, Object?> body) async {
    final route = core.helpRoute(Sms.ownNetwork, true);
    if (route == null) return false;
    try {
      final request = Envelope(kind: route.kind, body: body, ack: route.ack);
      return (await Net.instance.sendMine(request, room: route.room, relay: route.relay)).sent;
    } catch (_) {
      return false;
    }
  }

  void listen(CodeOnComputer codes) {
    Net.instance.listen((r) {
      final accepted = core.helpCodeFrom(
        sealed: r.sealed, own: Sms.ownNetwork, me: Buddies.instance.me?.id, peer: r.peer.id, kind: r.envelope.kind,
      );
      if (accepted) codes.heard(r.envelope.body);
    });
  }
}
