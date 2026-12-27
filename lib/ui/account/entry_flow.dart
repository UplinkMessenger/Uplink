import 'dart:async';

import 'package:uplink_core/uplink_core.dart' as core;

import '../../app_core.dart';
import '../../app_state.dart';

/// One active page in the account flow. A reply that belongs to a closed
/// page or an earlier request cannot advance a newer sign-in.
class EntryFlow {
  EntryFlow(AppState? app)
      : _seat = app == null ? AppCore() : AppCore.of(app),
        _own = app == null;

  final AppCore _seat;
  final bool _own;
  static int _last = 0;
  final int _session = ++_last;
  core.EntryPageStep? step;
  bool _closed = false;

  Future<core.EntryPageStep?> begin(core.EntryPage page, {bool referral = false, bool password = false, bool made = false}) async {
    if (_closed) return null;
    final next = await _seat.running.entryBegin(session: _session, page: page, referral: referral, password: password, made: made);
    if (_closed) return null;
    return step = next;
  }

  Future<core.EntryPageStep?> advance(core.EntryEvent event) async {
    final before = step;
    if (_closed || before == null) return null;
    final next = await _seat.running.entryAdvance(session: _session, ticket: before.ticket, event: event);
    if (_closed || next == null || !identical(step, before)) return null;
    return step = next;
  }

  Future<core.EntryPageStep?> submit(core.EntryPage page, [core.EntryEvent event = core.EntryEvent.submit]) async {
    if (step?.page != page && await begin(page) == null) return null;
    return advance(event);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    step = null;
    _seat.running.entryClosed(_session).whenComplete(() async {
      if (_own) await _seat.end();
    }).ignore();
  }
}
