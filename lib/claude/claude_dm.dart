/// The messages and tasks shown in a private assistant chat.
library;

import 'dart:async';
import 'dart:convert';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import 'assistant.dart';

import 'package:flutter/foundation.dart';

/// Who wrote a message in the Claude chat.
enum ClaudeBy { me, claude }

/// One message in the chat: a task (no [root]), or a message in a task's thread ([root] the task's id).
@immutable
class ClaudeMessage {
  const ClaudeMessage({
    required this.id,
    required this.by,
    required this.text,
    required this.at,
    this.root,
    this.progress = false,
    this.files,
    this.model = '',
    this.effort = '',
  });

  final String id;
  final ClaudeBy by;
  final String text;
  final int at;

  /// The task this is in the thread of; null for a task itself.
  final String? root;

  /// Claude's word on how a task is going, said while it works: not its answer, so not counted as unread.
  final bool progress;

  /// Pictures and files with it: a card of where they are and their keys (lib/friends/file_card.dart's
  /// FileCard.toJson), the files put up sealed as a friend's are; null where it has none.
  final Map<String, Object?>? files;

  /// The model and effort the person chose over the box as they wrote it: words of ClaudeDeskSetup.models and
  /// .efforts; '' for the computer's own choice in Settings › Claude. The newest a task has, of the person's, is the
  /// one it works with.
  final String model, effort;

  bool get isTask => root == null;

  Map<String, Object?> toJson() => {
    'i': id,
    'b': by.name,
    't': text,
    'at': at,
    if (root != null) 'r': root,
    if (progress) 'p': 1,
    'f': ?files,
    if (model.isNotEmpty) 'mo': model,
    if (effort.isNotEmpty) 'ef': effort,
  };

  static ClaudeMessage? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['i'], t = j['t'], at = j['at'];
    if (id is! String || t is! String || at is! int) return null;
    final f = j['f'];
    return ClaudeMessage(
      id: id,
      by: j['b'] == 'claude' ? ClaudeBy.claude : ClaudeBy.me,
      text: t,
      at: at,
      root: j['r'] is String ? j['r'] as String : null,
      progress: j['p'] == 1,
      files: f is Map ? f.cast<String, Object?>() : null,
      model: j['mo'] is String ? j['mo'] as String : '',
      effort: j['ef'] is String ? j['ef'] as String : '',
    );
  }
}

/// Where a task stands.
enum ClaudeTaskStatus {
  /// Written, and no computer has taken it yet (none is running tasks, or they are all busy).
  waiting,

  /// A computer is working on it.
  running,

  /// Claude asked something and waits for the person's answer in the thread.
  asking,
  done,
  failed,
  stopped;

  bool get open => this == waiting || this == running;
}

/// What is known of one task: its status, the computer working on it, Claude Code's session for it, what it has cost.
@immutable
class ClaudeTaskState {
  const ClaudeTaskState({
    required this.task,
    required this.status,
    required this.at,
    this.runner = '',
    this.session = '',
    this.cost = 0,
    this.doing = '',
    this.heard = 0,
  });

  /// The task's id: its message's.
  final String task;
  final ClaudeTaskStatus status;
  core.TaskStatus get kind => core.TaskStatus.values[status.index];

  /// When this was said: the newest saying wins.
  final int at;

  /// The name of the device working on it (HubCarrier.device), and what it calls itself to people.
  final String runner;

  /// Claude Code's session id, to carry the task on (claude --resume).
  final String session;

  /// US dollars spent on it so far.
  final double cost;

  /// What it is doing now, in a few words ("Running flutter test"), while [ClaudeTaskStatus.running].
  final String doing;

  /// When the newest of the person's messages Claude has been handed was written ([ClaudeMessage.at]): those after it
  /// are what it hasn't heard yet. 0 where none was counted (a task from before this was kept).
  final int heard;

  ClaudeTaskState copyWith({ClaudeTaskStatus? status, int? at, String? runner, String? session, double? cost, String? doing, int? heard}) =>
      ClaudeTaskState(
        task: task,
        status: status ?? this.status,
        at: at ?? this.at,
        runner: runner ?? this.runner,
        session: session ?? this.session,
        cost: cost ?? this.cost,
        doing: doing ?? this.doing,
        heard: heard ?? this.heard,
      );

  Map<String, Object?> toJson() => {
    'k': task,
    's': status.name,
    'at': at,
    if (runner.isNotEmpty) 'w': runner,
    if (session.isNotEmpty) 'x': session,
    if (cost > 0) 'c': cost,
    if (doing.isNotEmpty) 'd': doing,
    if (heard > 0) 'h': heard,
  };
}

/// How the chat reaches the account's other devices and is kept here. The app's is lib/claude/claude_network.dart's;
/// tests hand their own.
abstract class ClaudeDmPort {
  /// What was kept ([write]), or empty.
  String read();
  void write(String json);

  /// Delivers a packet by the route the chat selected.
  Future<bool> send(String packetKind, Map<String, Object?> body, core.TaskWay way);
  int now();
}

/// A mirror of one of the three chats in the core. Tests give each device a port and a clock of its own.
class ClaudeDm extends ChangeNotifier {
  ClaudeDm(
    this.port, {
    Assistant assistant = Assistant.claude,
    AppCore? app,
    String owner = '',
    String read = '',
    void Function(String)? keepRead,
  }) : who = assistant.who,
       seat = app ?? AppCore(now: () => DateTime.fromMillisecondsSinceEpoch(port.now())),
       _own = app == null {
    final name = '${assistant.name}_dm';
    seat.assistants[who] = this;
    running.add(
      _part = core.CorePart(
        kept: {name: port.read(), '${name}_read': read},
        keep: (key, value) {
          if (key == name) {
            port.write(value);
          } else {
            keepRead?.call(value);
          }
        },
        begin: (it) {
          it.assistantBegin(who, owner).ignore();
          restart?.call();
        },
      ),
    );
    _subscriptions.addAll([
      running.assistantRows(who).listen(_show),
      running.assistantPresence(who).listen((it) {
        readyComputers = it.computers;
        lastReady = it.last == null ? null : DateTime.fromMillisecondsSinceEpoch(it.last!);
        notifyListeners();
      }),
      running.assistantOwed(who).listen((n) => owed = n),
    ]);
  }

  final ClaudeDmPort port;
  final AppCore seat;
  final bool _own;
  final core.Assistant who;
  core.Core get running => seat.running;
  late final core.CorePart _part;
  final _subscriptions = <StreamSubscription<Object>>[];
  bool closed = false;
  Future<void> Function(core.TaskJob)? onJob;
  Future<void> Function(int, String?)? onLocal;
  VoidCallback? restart;

  @override
  void dispose() {
    closed = true;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    running.remove(_part);
    if (seat.assistants[who] == this) seat.assistants.remove(who);
    if (_own) unawaited(seat.end());
    super.dispose();
  }

  final _messages = <String, ClaudeMessage>{};
  List<ClaudeMessage> _ordered = const [];
  List<int> _waiting = const [];
  final _states = <String, ClaudeTaskState>{};
  final _views = <String, core.TaskView>{};
  int asking = 0, working = 0, unread = 0;
  core.AssistantStats? stats;
  String? said;
  final _seenAt = <String, int>{};
  List<String> readyComputers = const [];
  DateTime? lastReady;
  bool get ready => readyComputers.isNotEmpty;
  int owed = 0;

  void _show(core.AssistantRows change) {
    if (change.reset) {
      _messages.clear();
      _states.clear();
      _views.clear();
      _seenAt.clear();
    }
    for (final row in change.rows) {
      final id = row.id, m = row.message, s = row.state;
      if (row.removed) {
        _messages.remove(id);
      } else if (m != null) {
        _messages.putIfAbsent(
          id,
          () => ClaudeMessage(
            id: id,
            by: m.mine ? ClaudeBy.me : ClaudeBy.claude,
            text: m.text,
            at: m.at,
            root: m.root,
            progress: m.progress,
            model: m.model,
            effort: m.effort,
            files: m.files == null ? null : jsonDecode(m.files!) as Map<String, Object?>,
          ),
        );
      }
      if (s == null) {
        _states.remove(id);
      } else {
        _states[id] = ClaudeTaskState(
          task: id,
          status: ClaudeTaskStatus.values[s.status.index],
          at: s.at,
          runner: s.runner,
          session: s.session,
          cost: s.cost,
          doing: s.doing,
          heard: s.heard,
        );
      }
      if (s?.seen case final at?) {
        _seenAt[id] = at;
      } else {
        _seenAt.remove(id);
      }
      if (!_messages.containsKey(id) && s == null && row.view != core.TaskView.archived) {
        _views.remove(id);
      } else {
        _views[id] = row.view;
      }
    }
    if (change.order case final order?) {
      _ordered = List.unmodifiable([for (final id in order) ?_messages[id]]);
    }
    _waiting = change.waiting;
    stats = change.stats;
    asking = change.asking;
    working = change.working;
    unread = change.unread;
    said = change.said;
    notifyListeners();
  }

  bool archived(String task) => _views[task] == core.TaskView.archived;
  bool inView(String task, String view) => core.assistantInView(_views[task], view);
  Future<void> markRead() => running.assistantMark(who);

  Future<void> readElsewhere(int at) => running.changed(_part, '${who.name}_dm_read', '$at');

  /// Put this part after the reopened conversations, including on the next core restart.
  void reopen() {
    running.remove(_part);
    running.add(_part);
  }

  Future<void> reply(String at, String text, {required String model, required String effort}) =>
      running.assistantReply(who: who, at: at, text: text, model: model, effort: effort);
  Future<void> archive(String task, {bool on = true}) => running.assistantArchive(who: who, task: task, away: on);
  Future<void> stop(String task) => running.assistantStop(who, task);
  Future<void> here(String? device) => running.assistantHere(who, device);
  Future<void> clear() => running.assistantClear(who);
  Future<void> sayRunning() => running.assistantRunning(who);
  Future<void> ask() => running.assistantAsk(who);
  Future<void> retryOwed() => running.assistantRetry(who);
  Future<void> heard(Map<String, Object?> body) => running.assistantHeard(who, jsonEncode(body));
  Future<void> say(ClaudeTaskState s, {bool live = false}) => running.assistantSay(who: who, state: jsonEncode(s.toJson()), live: live);
  Future<String> write(
    String text, {
    String? root,
    ClaudeBy by = ClaudeBy.me,
    bool progress = false,
    Map<String, Object?>? files,
    String model = '',
    String effort = '',
  }) => running.assistantWrite(who, (
    text: text,
    root: root,
    isIts: by == ClaudeBy.claude,
    progress: progress,
    files: files == null ? null : jsonEncode(files),
    model: model,
    effort: effort,
  ));

  static const mostTextWithFiles = 8000;
  static const readyFor = Duration(seconds: 75);
  static const readyEvery = Duration(seconds: 30);

  /// How long a running task's computer may say nothing before it is taken for gone ([quietFor]): several of its beats.
  static const quietAfter = Duration(seconds: 90);

  /// How long nothing has been heard of a running task, where that is longer than [quietAfter]; null where it is not
  /// running, or its computer is heard from.
  Duration? quietFor(String task) {
    final quiet = core.assistantQuiet(status: stateOf(task).kind, seen: _seenAt[task], now: port.now());
    return quiet == null ? null : Duration(milliseconds: quiet);
  }

  /// How many tasks written before [task] wait for a computer too, or run: those ahead of it, while it waits.
  int aheadOf(String task) {
    final message = _messages[task];
    return core.assistantAhead(waiting: _waiting, at: message?.at ?? 0, own: message?.isTask == true && stateOf(task).status == ClaudeTaskStatus.waiting);
  }

  /// How many tasks run now, anywhere.
  int get runningCount => stats?.running ?? 0;

  /// Every message, oldest first.
  List<ClaudeMessage> get messages => _ordered;

  /// The tasks, oldest first.
  List<ClaudeMessage> get tasks => messages.where((m) => m.isTask).toList();

  /// The messages in [task]'s thread, oldest first.
  List<ClaudeMessage> threadOf(String task) => messages.where((m) => m.root == task).toList();

  ClaudeMessage? message(String id) => _messages[id];

  /// Where [task] stands: waiting where nothing has been said of it.
  ClaudeTaskState stateOf(String task) =>
      _states[task] ?? ClaudeTaskState(task: task, status: ClaudeTaskStatus.waiting, at: _messages[task]?.at ?? 0);

  /// The tasks a computer is on now, or that wait for one.
  List<ClaudeMessage> get openTasks => tasks.where((t) => stateOf(t.id).status.open).toList();
}
