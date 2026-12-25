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
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:uplink_crypto/packet.dart';

import '../account/account.dart';
import '../friends/buddies.dart';
import '../app/native_client.dart';
import '../net/net.dart';
import '../sms.dart';
import '../store_build.dart';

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
  CodeOnComputer(this._port);
  final CodeOnComputerPort _port;

  static CodeOnComputer? instance;

  /// Told once [instance] is there: the computer's window may be up before the account's network is started, or after.
  static void Function()? started;

  /// The app's own, once.
  static void startApp() {
    if (instance != null || StoreBuild.on) return;
    final port = AppCodeOnComputerPort();
    port.listen(instance = CodeOnComputer(port));
    started?.call();
  }

  /// What a message about it is sent as.
  static const kind = 'code-mine';

  /// How long a code stays on a computer that hears no more of it (the phone lost its connection): well past the time
  /// the services renew theirs in.
  static const forgottenAfter = Duration(minutes: 3);

  /// What each service's code looks like. Anything else is not drawn: a code is scanned by an app that then acts on it.
  static const _codes = {'signal': 'sgnl://linkdevice?', 'whatsapp': 'https://wa.me/settings/linked_devices#'};
  static bool _isCode(String service, String code) => code.length <= 1024 && (_codes[service] is String && code.startsWith(_codes[service]!));

  /// On a computer: the phone's code to draw now (lib/ui/inbox/phone_code_window.dart); null where there is none.
  final shown = ValueNotifier<PhoneCode?>(null);
  Timer? _forget;

  /// The linkings whose code the person closed here: not opened again as the code is renewed.
  final _closed = <String>{};

  /// On the phone: the linking under way.
  CodeForComputer? _mine;

  /// What another device of this account said.
  void heard(Map<String, Object?> body) {
    final id = body['id'];
    if (id is! String || id.isEmpty || id.length > 64) return;
    switch (body['dir']) {
      case 'show' when _port.draws:
        final service = body['service'], code = body['code'], from = body['from'];
        if (service is! String || code is! String || !_isCode(service, code) || _closed.contains(id)) return;
        final first = shown.value?.id != id;
        shown.value = PhoneCode(id: id, service: service, code: code, from: _named(from));
        _forget?.cancel();
        _forget = Timer(forgottenAfter, () => _drop(id));
        if (first) unawaited(_port.send({'dir': 'shown', 'id': id, 'name': _port.name}));
      case 'end':
        _drop(id);
      case 'shown' when _mine?._id == id:
        _mine!._heardShown(_named(body['name']));
      case 'closed' when _mine?._id == id:
        _mine!._heardClosed();
    }
  }

  static String _named(Object? name) => name is String && name.length <= 80 ? name.trim() : '';

  void _drop(String id) {
    if (shown.value?.id != id) return;
    _forget?.cancel();
    shown.value = null;
  }

  /// The person closed the code on this computer.
  void putAway() {
    final id = shown.value?.id;
    if (id == null) return;
    _closed.add(id);
    _drop(id);
    unawaited(_port.send({'dir': 'closed', 'id': id}));
  }

  void dispose() {
    _forget?.cancel();
    shown.dispose();
  }
}

/// On a phone: the code of one linking to [service], on the person's computer once they press for it ([show]).
class CodeForComputer extends ChangeNotifier {
  CodeForComputer(this._all, this.service);
  final CodeOnComputer _all;
  final String service;

  /// How long a computer has to say that it draws the code.
  static const patience = Duration(seconds: 6);

  String? _id;
  String? _said;
  Completer<bool>? _answer;

  /// The computer the code is on, as it calls itself ('' where it doesn't say); null while on none.
  String? get on => _on;
  String? _on;

  /// A computer was asked and has not answered yet.
  bool get asking => _answer != null;

  static String _name() {
    final r = Random.secure();
    return [for (var i = 0; i < 4; i++) r.nextInt(0x100000000).toRadixString(36)].join();
  }

  /// Puts [code] on the person's computer. False where none answers. One that answers late is heard all the same ([on]).
  Future<bool> show(String code) async {
    if (_answer != null) return _answer!.future;
    // Asked anew: a linking closed on the computer is not opened there again under its old name.
    _id = _name();
    _on = null;
    _all._mine = this;
    final answer = _answer = Completer<bool>();
    notifyListeners();
    Timer? late;
    if (await _say(code)) {
      late = Timer(patience, () => _settle(false));
    } else {
      _settle(false);
    }
    final ok = await answer.future;
    late?.cancel();
    return ok;
  }

  Future<bool> _say(String code) {
    _said = code;
    return _all._port.send({'dir': 'show', 'id': _id, 'service': service, 'code': code, 'from': _all._port.name});
  }

  /// The service renewed the code: the computer's is too. Nothing where the code is on none.
  void refresh(String code) {
    if (_id == null || code == _said) return;
    unawaited(_say(code));
  }

  void _heardShown(String name) {
    _on = name;
    _settle(true);
    notifyListeners();
  }

  void _heardClosed() {
    _on = null;
    _id = null;
    notifyListeners();
  }

  void _settle(bool ok) {
    final answer = _answer;
    _answer = null;
    if (answer == null) return;
    answer.complete(ok);
    if (!_gone) notifyListeners();
  }

  /// Takes the code off the computer: the phone is linked, has left the screen, or shows the code another way.
  void end() {
    final id = _id;
    if (identical(_all._mine, this)) _all._mine = null;
    _id = null;
    _on = null;
    _settle(false);
    if (id != null) unawaited(_all._port.send({'dir': 'end', 'id': id}));
    if (!_gone) notifyListeners();
  }

  bool _gone = false;
  @override
  void dispose() {
    _gone = true;
    end();
    super.dispose();
  }
}

/// The app's own: the account's own room (Net.sendMine).
class AppCodeOnComputerPort implements CodeOnComputerPort {
  @override
  bool get draws => NativeClient.current == NativeClient.desktop;

  @override
  String get name => Account.instance.profiles.deviceName;

  /// Only where this install runs the account's own network: a computer that follows its phone has none.
  @override
  Future<bool> send(Map<String, Object?> body) async {
    if (!Sms.ownNetwork) return false;
    try {
      return (await Net.instance.sendMine(Envelope(kind: CodeOnComputer.kind, body: body, ack: false), room: 'live', relay: false)).sent;
    } catch (_) {
      return false;
    }
  }

  void listen(CodeOnComputer codes) {
    Net.instance.listen((r) {
      if (!r.sealed || !Sms.ownNetwork || r.envelope.kind != CodeOnComputer.kind) return;
      final me = Buddies.instance.me?.id;
      if (me != null && r.peer.id == me) codes.heard(r.envelope.body);
    });
  }
}
