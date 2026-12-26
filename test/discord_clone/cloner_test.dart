import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circle.dart';
import 'package:ghost_messaging/discord_clone/archive.dart';
import 'package:ghost_messaging/discord_clone/cloner.dart';
import 'package:ghost_messaging/ui/inbox/discord_cloner_screen.dart' show cloneReportLines;

import '../support/archive_fake.dart';
import '../support/circle_records.dart';
import '../support/clone_fakes.dart';

// The Discord cloner end to end (lib/discord_clone/cloner.dart) against a stand-in helper, circles and file store:
// the circle made, each channel's messages in the range brought into the archive, and what didn't come said.

Future<(ClonerRun, FakeCloneHelper, FakeCloneCircles, SealingArchiveFiles)> clone(CloneChoices choices, {FakeCloneHelper? helper}) async {
  final h = helper ?? FakeCloneHelper();
  final circles = FakeCloneCircles();
  final files = SealingArchiveFiles();
  final temp = Directory.systemTemp.createTempSync('clone-test');
  addTearDown(() => temp.deleteSync(recursive: true));
  final run = ClonerRun(helper: h, circles: circles, files: files, temp: temp, now: () => cloneNow);
  await run.run(choices);
  return (run, h, circles, files);
}

Future<List<ArchivedMessage>> archived(FakeCloneCircles circles, SealingArchiveFiles files, String channel) async {
  final c = circles.circle!;
  final a = archiveOf(c)!;
  final r = ArchiveReader(files: files, store: archiveStoreOf(c, a.seed), indexFile: a.index, by: c.manifest.ownerId);
  final ix = (await r.index())!;
  final seed = ix.spaces.entries.firstWhere((e) => e.value.channel == channel).key;
  return [for (var p = r.chunksOf(seed) - 1; p >= 0; p--) ...await r.page(seed, p)];
}

void main() {
  final month = CloneRange(cloneNow.millisecondsSinceEpoch - 30 * day, null);

  test('a server becomes a circle with its roles, and the month\'s messages its archive', () async {
    final (run, helper, circles, files) = await clone(CloneChoices(server: '100', range: month));
    expect(run.step, CloneStep.done, reason: run.error);
    final c = circles.circle!;
    expect(c.manifest.name, 'Ghost Club');
    expect([for (final s in c.manifest.spaces) s.name], ['Lounge', 'general', 'news', 'art'], reason: 'those in no category first, as Discord lists them; staff is closed to @everyone: not picked');
    expect([for (final s in c.manifest.spaces) s.section], [null, 'Text Channels', 'Text Channels', 'Text Channels']);
    expect([for (final r in c.manifest.roles) r.name], ['Admin', 'Mods']);
    expect(c.manifest.plugins[discordClonerId]!['on'], isTrue);
    expect(circles.topics, {'general': 'Say hi.'});

    final general = await archived(circles, files, 'general');
    expect([for (final m in general) m.id], ['g2', 'g3', 'g4', 'g5', 'g6'], reason: 'g1 is older than the month');
    expect(general[1].reply!.id, 'g2');
    expect(general[1].reactions.single.count, 3);
    expect(general[2].files.single.file, isNotNull, reason: 'the picture was brought over');
    expect(general[3].files.single.file, isNull, reason: 'over the 25 MB chosen');
    expect(general[3].pinned, isTrue);
    expect(run.filesTooBig, 1);

    final art = await archived(circles, files, 'art');
    expect([for (final m in art) (m.id, m.thread)], [('a1', null), ('t1', 'Show your art')]);

    // Paged: the helper was asked again from where each page ended.
    expect(helper.asked.where((a) => a.startsWith('page general')).length, greaterThan(1));
    expect(helper.downloads, contains('https://cdn.discordapp.com/attachments/1/cat.png'));
    expect(helper.downloads, isNot(contains('https://cdn.discordapp.com/attachments/1/film.mov')));
    // Each writer's face once.
    expect(helper.downloads.where((d) => d.contains('/avatars/u1/')).length, 1);

    final lines = cloneReportLines(run);
    expect(lines.join('\n'), contains('Kick members'));
    expect(lines.join('\n'), contains('staff'));
    expect(lines.join('\n'), contains('Nobody has a role yet'));
  });

  test('Discord asking to wait is shown on the channel it is for', () async {
    final h = FakeCloneHelper()
      ..hold = Completer<void>()
      ..holdOn = 'general';
    final circles = FakeCloneCircles();
    final temp = Directory.systemTemp.createTempSync('clone-test');
    addTearDown(() => temp.deleteSync(recursive: true));
    final run = ClonerRun(helper: h, circles: circles, files: SealingArchiveFiles(), temp: temp, now: () => cloneNow);
    final going = run.run(CloneChoices(server: '100', range: month));
    // The first page clears any previous wait. Send the events while the
    // fake is holding the next page, even when setup is slow.
    await h.pageHeld.future;
    final general = run.channels.firstWhere((c) => c.name == 'general');
    expect(general.state, ChannelState.running);
    h.waitsOut.add({'seconds': 2.5, 'channel': 'general'});
    await pumpEventQueue();
    expect(general.waiting, 2.5);
    h.waitsOut.add({'seconds': 9, 'channel': 'somewhere else'});
    await pumpEventQueue();
    expect(general.waiting, 2.5);
    h.hold!.complete();
    await going;
    expect(general.waiting, isNull);
  });

  test('one channel failing is said and the rest go on', () async {
    final (run, _, circles, files) = await clone(CloneChoices(server: '100', range: month), helper: FakeCloneHelper(failChat: 'news'));
    expect(run.step, CloneStep.done);
    final news = run.channels.firstWhere((c) => c.name == 'news');
    expect(news.state, ChannelState.failed);
    expect(news.error, contains('Missing Access'));
    expect(run.channels.firstWhere((c) => c.name == 'art').state, ChannelState.done);
    expect(await archived(circles, files, 'art'), hasLength(2));
    expect(cloneReportLines(run).join('\n'), contains('#news failed'));
  });

  test('stopped part way, what came is kept and the archive still written', () async {
    final h = FakeCloneHelper()
      ..hold = Completer<void>()
      ..holdOn = 'general';
    final circles = FakeCloneCircles();
    final files = SealingArchiveFiles();
    final temp = Directory.systemTemp.createTempSync('clone-test');
    addTearDown(() => temp.deleteSync(recursive: true));
    final run = ClonerRun(helper: h, circles: circles, files: files, temp: temp, now: () => cloneNow);
    final going = run.run(CloneChoices(server: '100', range: month));
    // Stopped while general's second page is on its way, its first kept.
    await h.pageHeld.future;
    expect(h.asked.last, startsWith('page general g'));
    run.cancel();
    h.hold!.complete();
    await going;
    expect(run.step, CloneStep.cancelled);
    expect([for (final c in run.channels) (c.name, c.state)], [('Lounge', ChannelState.done), ('general', ChannelState.cancelled), ('news', ChannelState.cancelled), ('art', ChannelState.cancelled)]);
    expect(archiveOf(circles.circle!), isNotNull, reason: 'the archive is named even when stopped');
    expect(await archived(circles, files, 'general'), hasLength(2), reason: 'the first page came');
  });

  test('pictures and files left out where not chosen; everything with no range', () async {
    final (run, helper, circles, files) = await clone(const CloneChoices(server: '100', files: false));
    expect(run.step, CloneStep.done);
    final general = await archived(circles, files, 'general');
    expect(general.first.id, 'g1');
    expect(general.every((m) => m.files.every((f) => f.file == null)), isTrue);
    expect(helper.downloads.where((d) => d.contains('attachments')), isEmpty);
    expect(circles.circle!.manifest.plugins[discordClonerId]!['n'], 9);
  });

  test('not signed in, it says so and makes nothing', () async {
    final (run, _, circles, _) = await clone(const CloneChoices(server: '100'), helper: FakeCloneHelper(signedIn: false));
    expect(run.step, CloneStep.failed);
    expect(run.error, contains('Sign in to Discord'));
    expect(circles.circle, isNull);
  });

  test('two days run from the start of the first to the end of the last', () {
    final r = CloneRange.between(DateTime(2026, 3, 5, 15), DateTime(2026, 3, 1, 9));
    expect(r.from, DateTime(2026, 3, 1).millisecondsSinceEpoch);
    expect(r.to, DateTime(2026, 3, 6).millisecondsSinceEpoch);
    expect(r.holds(DateTime(2026, 3, 5, 23, 59).millisecondsSinceEpoch), isTrue);
    expect(r.holds(DateTime(2026, 3, 6).millisecondsSinceEpoch), isFalse);
  });

  test('the spaces\' manifest is one a circle can send', () async {
    final (_, _, circles, _) = await clone(CloneChoices(server: '100', range: month));
    final m = circles.circle!.manifest;
    expect(CircleManifest(owner: m.owner, version: 1, name: m.name, spaces: m.spaces, extra: m.extra).body.length, lessThan(60000));
  });
}
