/// The Discord cloner's run (Matt, 2026-12-13: "add a 'discord cloner' plugin as well that allows us to quickly clone
/// a discord into uplink and port over all messages within a selected time range, setup the same roles and
/// permissions etc"): a server the person is in, read through the Discord helper (sidecar/discord, clone.go), made a
/// circle they own (mapping.dart), and its messages in the range chosen kept as the circle's archive (archive.dart).
///
/// One channel at a time, a page of a hundred messages at a time, oldest of the range last: each channel says how far
/// it has got, and that Discord asked it to wait where it did. One channel failing is said and the next goes on;
/// cancelled, what came is kept and the archive is written with it. Pictures and files are brought over where chosen,
/// each up to a size, as files of the archive's own store.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../circles/circle.dart';
import '../files/file_kinds.dart' show FileKind;
import '../files/files_model.dart';
import '../net/crypto.dart';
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
  static CloneRange last(int days, {DateTime? now}) => CloneRange((now ?? DateTime.now()).subtract(Duration(days: days)).millisecondsSinceEpoch, null);

  /// From the start of [first]'s day to the end of [last]'s, on this device's clock.
  static CloneRange between(DateTime first, DateTime last) {
    final a = DateTime(first.year, first.month, first.day), b = DateTime(last.year, last.month, last.day).add(const Duration(days: 1));
    return a.isBefore(b) ? CloneRange(a.millisecondsSinceEpoch, b.millisecondsSinceEpoch) : CloneRange(b.millisecondsSinceEpoch - const Duration(days: 1).inMilliseconds, a.millisecondsSinceEpoch + const Duration(days: 1).inMilliseconds);
  }

  bool holds(int at) => (from == null || at >= from!) && (to == null || at < to!);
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

/// The relay keeps at most 10,000 files a store (relay/lib/files.dart maxBlobs): files stop coming before that, so
/// the chunks and the index still have room.
const archiveFilesMost = 9000;

/// The most writers' faces brought over.
const archiveFacesMost = 2000;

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
  DiscordLayout? layout;
  ClonePlan? plan;
  Circle? circle;
  final List<ChannelProgress> channels = [];

  /// Files left behind: over the size chosen, failed to come, or past what the store holds; faces that didn't come.
  int filesTooBig = 0, filesFailed = 0, filesOverStore = 0;

  /// Topics that couldn't be made a space's description.
  int topicsMissed = 0;

  bool _cancelled = false;
  bool get cancelled => _cancelled;

  /// Stops after what is under way: what came is kept.
  void cancel() {
    if (step == CloneStep.done || step == CloneStep.failed || step == CloneStep.cancelled) return;
    _cancelled = true;
    for (final c in channels) {
      if (c.state == ChannelState.waiting) c.state = ChannelState.cancelled;
    }
    notifyListeners();
  }

  /// Whether it has ended.
  bool get over => step == CloneStep.done || step == CloneStep.failed || step == CloneStep.cancelled;

  /// The whole clone: the layout, the circle, then each channel's messages, then the archive's index.
  Future<void> run(CloneChoices choices) async {
    StreamSubscription<Map<String, Object?>>? waits;
    try {
      if (!helper.ready) throw StateError('Sign in to Discord first.');
      final l = layout = DiscordLayout.fromJson(await helper.layout(choices.server));
      final p = plan = mapLayout(l, picked: choices.picked, threads: choices.threads);
      if (p.spaces.isEmpty) throw StateError('None of the server\'s channels can come over.');
      if (_cancelled) return _end(CloneStep.cancelled);
      step = CloneStep.making;
      notifyListeners();

      String? picture;
      if (l.icon.isNotEmpty) {
        try {
          final at = _tempPath('icon.png');
          await helper.download({'url': l.icon}, at);
          picture = await circles.pictureOf(await File(at).readAsBytes());
          _forget(at);
        } catch (_) {}
      }
      final seed = NetCrypto.hex(NetCrypto.randomBytes(32));
      final c = circle = await circles.make(
        name: l.name.trim().isEmpty ? 'Discord' : l.name,
        picture: picture,
        spaces: p.spaces,
        extra: p.extra(more: {
          'pl': {
            discordClonerId: {'on': true, 's': seed, 'g': l.name},
          },
        }),
      );
      if (c == null) throw StateError('The circle couldn\'t be made.');

      final index = ArchiveIndex(server: l.name, from: choices.range.from, to: choices.range.to, at: _now().millisecondsSinceEpoch);
      final writer = ArchiveWriter(files: files, store: archiveStoreOf(c, seed), index: index, byName: circles.myName);
      for (final ch in l.spaceChannels) {
        final s = p.spaceOf[ch.id];
        if (s != null) channels.add(ChannelProgress(id: ch.id, name: ch.name, seed: s));
      }
      step = CloneStep.messages;
      notifyListeners();

      ChannelProgress? current;
      waits = helper.waits.listen((e) {
        final now = current;
        if (now == null) return;
        final on = '${e['channel'] ?? ''}';
        if (on.isEmpty || on == now.id || l.threadsOf(now.id).any((t) => t.id == on)) {
          now.waiting = (e['seconds'] as num?)?.toDouble();
          notifyListeners();
        }
      });

      for (final cp in channels) {
        if (_cancelled) break;
        current = cp;
        cp.state = ChannelState.running;
        notifyListeners();
        try {
          final ch = l.channel(cp.id)!;
          index.spaces.putIfAbsent(cp.seed, () => ArchiveSpace(channel: ch.name, topic: ch.topic.trim()));
          await _channel(ch.chat, cp, writer, choices, null);
          if (choices.threads) {
            for (final t in l.threadsOf(cp.id)) {
              if (_cancelled || t.archived) continue;
              await _channel(t.chat, cp, writer, choices, t.name);
            }
          }
          await writer.flush(cp.seed);
          cp.state = _cancelled ? ChannelState.cancelled : ChannelState.done;
        } catch (e) {
          cp.state = ChannelState.failed;
          cp.error = _why(e);
          try {
            await writer.flush(cp.seed);
          } catch (_) {}
        }
        cp.waiting = null;
        notifyListeners();
      }
      current = null;

      step = CloneStep.finishing;
      notifyListeners();
      for (final e in p.topics.entries) {
        final space = p.spaces.where((s) => s.seed == e.key).firstOrNull;
        if (space == null) continue;
        try {
          if (!await circles.setTopic(c, space, e.value)) topicsMissed++;
        } catch (_) {
          topicsMissed++;
        }
      }
      final ix = await writer.finish();
      if (!await circles.setPlugin(c, discordClonerId, on: true, choices: {'s': seed, 'g': l.name, 'ix': ix.toJson(), 'n': index.count})) {
        throw StateError('The archive was kept, but the circle couldn\'t be told where.');
      }
      _end(_cancelled ? CloneStep.cancelled : CloneStep.done);
    } catch (e) {
      error = _why(e);
      _end(CloneStep.failed);
    } finally {
      await waits?.cancel();
    }
  }

  void _end(CloneStep s) {
    step = s;
    notifyListeners();
  }

  /// One chat's messages (a channel's, or one of its threads' as [thread]) into [cp]'s space, page by page.
  Future<void> _channel(String chat, ChannelProgress cp, ArchiveWriter writer, CloneChoices choices, String? thread) async {
    String? cursor;
    while (!_cancelled) {
      final page = await helper.page(chat, after: choices.range.from, before: choices.range.to, cursor: cursor);
      cp.waiting = null;
      for (final j in page.messages) {
        if (_cancelled) break;
        final m = await _message(j, writer, choices, thread);
        if (m == null) continue;
        await writer.add(cp.seed, cp.name, m);
        cp.messages++;
        cp.files += m.files.where((f) => f.file != null).length;
      }
      notifyListeners();
      if (!page.more || page.next.isEmpty || page.next == cursor) break;
      cursor = page.next;
    }
  }

  /// One message as the helper gave it, as the archive keeps it: its files brought over where chosen, and its writer
  /// noted (with their face) the first time they are met.
  Future<ArchivedMessage?> _message(Map<String, Object?> j, ArchiveWriter writer, CloneChoices choices, String? thread) async {
    final id = j['id'], ts = j['ts'];
    if (id is! String || ts is! num) return null;
    final author = j['author'] is Map ? (j['author'] as Map).cast<String, Object?>() : const <String, Object?>{};
    final from = '${author['id'] ?? ''}';
    final people = writer.index.people;
    if (from.isNotEmpty && !people.containsKey(from)) {
      SpaceFile? face;
      final pic = '${author['avatar'] ?? ''}';
      if (choices.files && pic.isNotEmpty && people.length < archiveFacesMost && writer.filesPut < archiveFilesMost) {
        face = await _bring({'url': pic}, 'face.png', 'image/png', writer);
      }
      people[from] = ArchivedPerson(id: from, name: '${author['name'] ?? author['handle'] ?? ''}', handle: '${author['handle'] ?? ''}', bot: author['bot'] == true, face: face);
    }
    final out = <ArchivedFile>[];
    for (final a in (j['attachments'] is List ? j['attachments'] as List : const [])) {
      if (a is! Map) continue;
      final name = '${a['name'] ?? 'file'}', mime = '${a['mime'] ?? ''}';
      final size = (a['size'] as num?)?.toInt() ?? 0;
      SpaceFile? file;
      if (choices.files && !_cancelled) {
        if (size > choices.fileMost) {
          filesTooBig++;
        } else if (writer.filesPut >= archiveFilesMost) {
          filesOverStore++;
        } else if (a['pointer'] is Map) {
          file = await _bring((a['pointer'] as Map).cast<String, Object?>(), name, mime.isEmpty ? FileKind.mimeOf(name) : mime, writer);
          if (file == null) filesFailed++;
        }
      }
      out.add(ArchivedFile(name: name, size: size, mime: mime, width: (a['width'] as num?)?.toInt() ?? 0, height: (a['height'] as num?)?.toInt() ?? 0, file: file));
    }
    final r = j['reply'] is Map ? (j['reply'] as Map).cast<String, Object?>() : null;
    final replyTo = '${j['reply_to'] ?? ''}';
    return ArchivedMessage(
      id: id,
      at: ts.toInt(),
      from: from,
      text: '${j['text'] ?? ''}',
      edited: (j['edited'] as num?)?.toInt(),
      reply: replyTo.isEmpty ? null : ArchivedReply(id: replyTo, from: '${r?['from'] ?? ''}', name: '${r?['name'] ?? ''}', text: '${r?['text'] ?? ''}'),
      files: out,
      reactions: [
        for (final x in (j['reactions'] is List ? j['reactions'] as List : const []))
          if (x is Map && x['emoji'] is String && x['count'] is num) (emoji: x['emoji'] as String, count: (x['count'] as num).toInt()),
      ],
      pinned: j['pinned'] == true,
      thread: thread,
    );
  }

  /// A file of Discord's brought down and sealed into the archive's store; null where either failed.
  Future<SpaceFile?> _bring(Map<String, Object?> pointer, String name, String mime, ArchiveWriter writer) async {
    final at = _tempPath(name);
    try {
      await helper.download(pointer, at);
      final f = await files.putFile(writer.store, at, name, mime, byName: circles.myName);
      writer.filesPut++;
      return f;
    } catch (_) {
      return null;
    } finally {
      _forget(at);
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
