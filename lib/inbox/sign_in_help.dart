/// The three helpers share the core's next deadline. Its continuation lives only for this launch.
/// Apply each new state before starting the work it requested, since a device can reply immediately.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart' show AppCore;

typedef HelpHandler = Future<void> Function(core.HelpJob job, core.HelpStep result);

class SignInHelp {
  SignInHelp({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static final app = SignInHelp();

  final DateTime Function() _now;
  Uint8List _memory = Uint8List(0);
  Timer? _timer;
  int? _wake;
  int _floor = 0;
  bool _disposed = false;

  core.HelpTelegram Function()? telegram;
  core.HelpScreen Function()? screen;
  List<String> Function()? networks;

  HelpHandler? approval;
  HelpHandler? computer;
  HelpHandler? connection;
  void Function(List<core.HelpLink> links)? changed;

  Future<void> step(core.HelpEvent event, {String id = '', String body = '', bool yes = false, int number = 0, core.HelpAnswer? answer}) {
    if (_disposed) return Future.value();
    final clock = _now().millisecondsSinceEpoch;
    final now = clock < _floor ? _floor : clock;
    final result = core.signInStep((
      memory: _memory, event: event, now: now, id: id, body: body, yes: yes, number: number, answer: answer,
      telegram: telegram?.call(), screen: screen?.call(), networks: networks?.call(),
    ));
    _memory = result.memory;
    final at = result.wake;
    if (at != _wake) {
      _timer?.cancel();
      _wake = at;
      if (at != null) {
        _timer = AppCore.timersOf(Zone.current)(Duration(milliseconds: at - now), () {
          _wake = null;
          _floor = at;
          unawaited(step(core.HelpEvent.wake));
        });
      }
    }
    if (result.jobs.any((job) => job.task == core.HelpTask.update)) changed?.call(result.links);
    final pending = <Future<void>>[];
    for (final job in result.jobs) {
      final handler = switch (job.task) {
        core.HelpTask.display || core.HelpTask.askComputer || core.HelpTask.tellComputer => computer,
        core.HelpTask.ping || core.HelpTask.slept || core.HelpTask.reconnect => connection,
        core.HelpTask.update => null,
        _ => approval,
      };
      if (handler != null) pending.add(handler(job, result));
    }
    return Future.wait(pending).then<void>((_) {});
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _memory = Uint8List(0);
  }
}
