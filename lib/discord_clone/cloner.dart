/// The Discord cloner's run: a server the person is in, read through the Discord helper (native/bridges/discord, clone.go),
/// made a circle they own (mapping.dart), and its messages in the range chosen kept as the circle's archive
/// (archive.dart).
///
/// One channel at a time, a page of a hundred messages at a time, oldest of the range last: each channel says how far
/// it has got, and that Discord asked it to wait where it did. One channel failing is said and the next goes on;
/// cancelled, what came is kept and the archive is written with it. Pictures and files are brought over where chosen,
/// each up to a size, as files of the archive's own store.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import '../circles/circle.dart';
import '../voice/voice.dart' show VoiceChannel;
import 'archive.dart';
import 'mapping.dart';

/// What the cloner asks of the Discord helper (the app's: app_side.dart; a test's stand-in).
abstract interface class CloneHelper {
  /// Signed in to Discord and connected.
  bool get ready;

  /// The servers the person is in: their ids, names and pictures (a file on this device, or null).
  List<({String id, String name, String? icon})> get servers;

  /// `clone_layout`.
  Future<Map<String, Object?>> layout(String server);

  /// One page of `clone_messages`.
  Future<({List<Map<String, Object?>> messages, bool more, String next})> page(String chat, {int? after, int? before, String? cursor});

  /// `download`: [pointer] written to [path].
  Future<void> download(Map<String, Object?> pointer, String path);

  /// `clone_wait`: Discord asking the helper to wait.
  Stream<Map<String, Object?>> get waits;
}

/// What the cloner asks of the app's circles (the app's: app_side.dart; a test's stand-in).
abstract interface class CloneCircles {
  /// The circle, owned by this person, its first manifest carrying [extra]; null where it couldn't be made.
  Future<Circle?> make({required String name, String? picture, required List<CircleSpace> spaces, required Map<String, Object?> extra});

  /// The plugin's choices in [c]'s manifest.
  Future<bool> setPlugin(Circle c, String id, {required bool on, Map<String, Object?> choices});

  /// [topic] as the description of [space]'s chat; false where it couldn't be said.
  Future<bool> setTopic(Circle c, CircleSpace space, String topic);

  /// A server's picture as a circle's ([circlePictureMax]); null where it can't be.
  Future<String?> pictureOf(Uint8List bytes);

  /// The person's name, for the archive's files.
  String get myName;
}

/// The range of time to bring messages from, in ms; null at either end for no bound.
@immutable
class CloneRange {
  const CloneRange(this.from, this.to);
  final int? from, to;

  static const everything = CloneRange(null, null);

  /// The last [days] up to now.
  static CloneRange last(int days, {DateTime? now}) => CloneRange(core.cloneLast((now ?? DateTime.now()).millisecondsSinceEpoch, days), null);

  /// From the start of [first]'s day to the end of [last]'s, on this device's clock.
  static CloneRange between(DateTime first, DateTime last) {
    // Give both local midnights to the core. A day here can be 23 or 25 hours.
    int midnight(DateTime d, int offset) => DateTime(d.year, d.month, d.day + offset).millisecondsSinceEpoch;
    final dates = core.cloneDates(a: midnight(first, 0), aEnd: midnight(first, 1), b: midnight(last, 0), bEnd: midnight(last, 1));
    return CloneRange(dates.after, dates.before);
  }

  bool holds(int at) => core.cloneHolds(at: at, after: from, before: to);
}

/// What the person chose on the cloner's screen.
@immutable
class CloneChoices {
  const CloneChoices({required this.server, this.range = CloneRange.everything, this.picked, this.files = true, this.fileMost = defaultFileMost, this.threads = true});
  final String server;
  final CloneRange range;

  /// The channels to bring, by their ids; null for those [DiscordLayout.pickedByDefault] picks.
  final Set<String>? picked;

  /// Whether pictures and files come over, each up to [fileMost] bytes.
  final bool files;
  final int fileMost;

  /// Whether open threads' messages come into their channel's archive.
  final bool threads;

  /// The sizes a file may be, and the one chosen where the person hasn't.
  static const fileMosts = [10 << 20, 25 << 20, 100 << 20, 500 << 20];
  static const defaultFileMost = 25 << 20;
}

enum CloneStep { reading, making, messages, finishing, done, cancelled, failed }

enum ChannelState { waiting, running, done, failed, cancelled }

/// How one channel is going.
class ChannelProgress {
  ChannelProgress({required this.id, required this.name, required this.seed});
  final String id, name, seed;
  ChannelState state = ChannelState.waiting;
  int messages = 0, files = 0;

  /// Seconds Discord asked to wait, while it waits.
  double? waiting;
  String? error;
}

class ClonerRun extends ChangeNotifier {
  ClonerRun({required this.helper, required this.circles, required this.files, required this.temp, DateTime Function()? now}) : _now = now ?? DateTime.now;

  final CloneHelper helper;
  final CloneCircles circles;
  final ArchiveFiles files;

  /// Where a file brought down waits for its turn to go up.
  final Directory temp;
  final DateTime Function() _now;

  CloneStep step = CloneStep.reading;
  String? error;
  ClonePlan? plan;
  Circle? circle;
  final List<ChannelProgress> channels = [];

  /// Files left behind: over the size chosen, failed to come, or past what the store holds; faces that didn't come.
  int filesTooBig = 0, filesFailed = 0, filesOverStore = 0;

  /// Topics that couldn't be made a space's description.
  int topicsMissed = 0;

  static int _next = 0;
  void Function()? _cancel;
  bool _stopped = false, _over = false;
  bool get cancelled => _stopped;
  bool get over => _over;
  String? _picture;
  late VoiceChannel _store;

  /// The device finishes the job in flight. The core seals what came and publishes the partial archive.
  void cancel() {
    if (over || _stopped) return;
    _stopped = true;
    _cancel?.call();
    notifyListeners();
  }

  void _show(core.CloneProgress state) {
    step = CloneStep.values.byName(state.stage.name);
    _over = state.over;
    _stopped |= state.stopped;
    filesTooBig = state.tooBig;
    filesFailed = state.failed;
    filesOverStore = state.overStore;
    topicsMissed = state.missed;
    error = switch (state.fault) {
      core.CloneFault.offline => 'Sign in to Discord first.',
      core.CloneFault.empty => "None of the server's channels can come over.",
      core.CloneFault.make => "The circle couldn't be made.",
      core.CloneFault.publish => "The archive was kept, but the circle couldn't be told where.",
      null => state.error,
    };
    for (final (i, row) in state.channels.indexed) {
      if (channels.length == i) channels.add(ChannelProgress(id: row.id, name: row.name, seed: row.seed));
      channels[i]
        ..state = ChannelState.values.byName(row.state.name)
        ..messages = row.messages
        ..files = row.files
        ..waiting = row.waiting
        ..error = row.error;
    }
    notifyListeners();
  }

  Future<void> run(CloneChoices choices) async {
    try {
      await AppCore.use((app) async {
        final id = ++_next;
        final running = app.running;
        final finished = Completer<void>();
        void failed(Object e, StackTrace trace) {
          if (!finished.isCompleted) finished.completeError(e, trace);
        }

        final progress = running.cloneProgress(id).listen((state) {
          if (state == null || finished.isCompleted) return;
          _show(state);
          if (state.over) finished.complete();
        }, onError: failed);
        final waits = helper.waits.listen((event) {
          running.cloneWait(run: id, channel: '${event['channel'] ?? ''}', seconds: (event['seconds'] as num?)?.toDouble()).ignore();
        });
        app.cloneJobs[id] = (task) async {
          String? value, reason;
          try {
            value = await _perform(task);
          } catch (e) {
            reason = _why(e);
          }
          try {
            await running.cloneResult(run: id, number: task.number, value: value, error: reason, at: _now().millisecondsSinceEpoch);
          } catch (e, trace) {
            failed(e, trace);
          }
        };
        try {
          final begin = running.cloneBegin(id, (
            server: choices.server,
            ready: helper.ready,
            picked: choices.picked?.toList(),
            files: choices.files,
            threads: choices.threads,
            fileMost: choices.fileMost,
            after: choices.range.from,
            before: choices.range.to,
          ));
          _cancel = () => running.cloneCancel(id).ignore();
          if (_stopped) _cancel!();
          await begin;
          await finished.future;
        } finally {
          _cancel = null;
          app.cloneJobs.remove(id);
          unawaited(waits.cancel());
          unawaited(progress.cancel());
          await running.cloneForget(id);
        }
      });
    } catch (e) {
      error = _why(e);
      step = CloneStep.failed;
      _over = true;
      notifyListeners();
    }
  }

  /// One request from the core. The number returned with the result distinguishes successive downloads and pages.
  Future<String?> _perform(core.CloneTask task) async {
    Map<String, Object?> data() => jsonDecode(task.body) as Map<String, Object?>;
    switch (task.action) {
      case core.CloneAction.layout:
        return jsonEncode(await helper.layout(task.target));
      case core.CloneAction.icon:
        final path = _tempPath('icon.png');
        try {
          await helper.download({'url': task.target}, path);
          _picture = await circles.pictureOf(await File(path).readAsBytes());
          return 'ok';
        } finally {
          _forget(path);
        }
      case core.CloneAction.make:
        final args = data();
        final p = plan = ClonePlan.fromJson(args['plan'] as Map<String, Object?>);
        final c = circle = await circles.make(
          name: args['name'] as String,
          picture: _picture,
          spaces: p.spaces,
          extra: p.extra(more: {'pl': args['pl']}),
        );
        if (c == null) return null;
        _store = archiveStoreOf(c, task.target);
        return 'ok';
      case core.CloneAction.page:
        final args = data();
        final page = await helper.page(task.target, after: args['after'] as int?, before: args['before'] as int?, cursor: args['cursor'] as String?);
        return jsonEncode({'messages': page.messages, 'more': page.more, 'next': page.next});
      case core.CloneAction.download:
        final path = _tempPath(task.target);
        try {
          await helper.download(data(), path);
          final file = await files.putFile(_store, path, task.target, task.mime, byName: circles.myName);
          return jsonEncode(file.toJson());
        } finally {
          _forget(path);
        }
      case core.CloneAction.chunk:
      case core.CloneAction.contents:
        final file = await files.put(_store, task.target, 'application/json', utf8.encode(task.body), byName: circles.myName);
        return jsonEncode(file.toJson());
      case core.CloneAction.topic:
        final space = plan!.spaces.firstWhere((s) => s.seed == task.target);
        return await circles.setTopic(circle!, space, task.body) ? 'ok' : null;
      case core.CloneAction.publish:
        return await circles.setPlugin(circle!, task.target, on: true, choices: data()) ? 'ok' : null;
    }
  }

  int _temps = 0;
  String _tempPath(String name) {
    final clean = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return '${temp.path}/${++_temps}-${clean.length > 60 ? clean.substring(clean.length - 60) : clean}';
  }

  void _forget(String path) {
    try {
      File(path).deleteSync();
    } catch (_) {}
  }

  static String _why(Object e) => e is StateError ? e.message : '$e';
}
