import 'dart:async';
import 'dart:convert';

import 'package:uplink_core/uplink_core.dart';

import 'claude_dm.dart';

/// Delivery is the device's. The chat chooses what goes and what needs another try.
mixin AssistantHost implements Host {
  Core get running;
  Future<void> Function(TaskJob)? separateTask;
  final assistants = <Assistant, ClaudeDm>{};

  @override
  Future<bool> assistantSend({required Assistant who, required String kind, required String body, required TaskWay way}) async {
    final dm = assistants[who];
    if (dm == null || who == Assistant.local) return false;
    return dm.port.send(kind, jsonDecode(body) as Map<String, Object?>, way);
  }

  @override
  void assistantLocal(int number, String? body) => unawaited(assistants[Assistant.local]?.onLocal?.call(number, body));

  @override
  void assistantJob(Assistant who, TaskJob job) => unawaited((separateTask ?? assistants[who]?.onJob)?.call(job));

  Future<void> keepOldAssistants() => running.assistantsKeep();
}
