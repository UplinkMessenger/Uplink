import 'dart:async';

import 'package:uplink_core/uplink_core.dart';

import 'summary_sync.dart';

/// Inference may take minutes. The running core receives the result in a separate turn.
mixin RecapHost implements Host {
  Core get running;
  SummarySync? recaps;

  @override
  void recapModel(RecapJob job) {
    final service = recaps;
    if (service == null) {
      unawaited(running.recapAnswer(session: job.session, ticket: job.ticket));
      return;
    }
    unawaited(service.generate(job));
  }

  @override
  void recapStop(int session, int ticket) => recaps?.interrupt(session, ticket);

  @override
  void recapResult({required int session, required int id, String? answer}) => recaps?.finish(session, id, answer);

  @override
  Future<bool> recapSend(int session, String body) async => await recaps?.send(session, body) ?? false;
}
