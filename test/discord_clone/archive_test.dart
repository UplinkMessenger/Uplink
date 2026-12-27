import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circle.dart';
import 'package:ghost_messaging/discord_clone/archive.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/archive_fake.dart';
import '../support/circle_records.dart';

// The Discord archive (lib/discord_clone/archive.dart): written as sealed chunks and an index into one file store,
// named in the circle's manifest, and read back a chunk at a time from the newest.

Circle circleWith(Map<String, Object?> plugin) {
  const owner = '02bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
  final base = CircleManifest(owner: owner, version: 1, name: 'Ghost Club', spaces: [CircleSpace(seed: 'a' * 64, name: 'general', kind: SpaceKind.text)]);
  return Circle(seed: 'c' * 64, owner: owner, manifest: base.next(extra: base.withPlugin(discordClonerId, on: true, choices: plugin)));
}

void main() {
  test('the stored archive chunk and index keep the shared field order and bytes', () async {
    final example = jsonDecode(File('native/core/vectors/clone_archive_v1.json').readAsStringSync()) as Map;
    final files = SealingArchiveFiles();
    final seed = 'd' * 64;
    final store = archiveStoreOf(circleWith({'s': seed}), seed);
    final index = ArchiveIndex.fromJson(example['emptyIndex'], by: '')!;
    expect(jsonEncode(index.toJson()), jsonEncode(example['emptyIndex']));
    final writer = ArchiveWriter(files: files, store: store, index: index, byName: 'Test');
    final expected = example['chunk'] as Map;
    for (final row in (expected['m'] as List).reversed) {
      await writer.add('a', 'general', ArchivedMessage.fromJson(row, by: '')!);
    }
    final entry = await writer.finish();
    final chunk = index.spaces['a']!.chunks.single;
    expect(chunk.name, 'discord-0.json');
    expect(entry.name, 'discord-index.json');
    expect(await files.get(store, chunk), utf8.encode(jsonEncode(expected)));
    expect(await files.get(store, entry), utf8.encode(jsonEncode(index.toJson())));
  });

  test('written sealed, in chunks, and read back newest first', () async {
    final files = SealingArchiveFiles();
    final seed = 'd' * 64;
    final c = circleWith({'s': seed});
    final store = archiveStoreOf(c, seed);
    final index = ArchiveIndex(server: 'Ghost Club', from: 0, at: 1);
    final w = ArchiveWriter(files: files, store: store, index: index, byName: 'Matt');
    // Discord pages newest first: the newest 600 come, then 600 older, then a thread's that sits between.
    for (var i = 1199; i >= 0; i--) {
      if (i == 599) await w.flush('a' * 64);
      await w.add('a' * 64, 'general', ArchivedMessage(id: 'm$i', at: 1000 + i * 10, from: 'u1', text: 'message number $i', reactions: i == 5 ? const [(emoji: '🔥', count: 2)] : const []));
    }
    await w.add('a' * 64, 'general', const ArchivedMessage(id: 't1', at: 1000 + 300 * 10 + 5, from: 'u2', text: 'in a thread', thread: 'Show your art'));
    index.people['u1'] = const ArchivedPerson(id: 'u1', name: 'Wumpus', handle: 'wumpus');
    final ix = await w.finish();

    // Nothing the relay holds reads as what was written.
    for (final blob in files.relay[seed]!.values) {
      expect(latin1.decode(blob, allowInvalid: true), isNot(contains('message number')));
      expect(latin1.decode(blob, allowInvalid: true), isNot(contains('Wumpus')));
    }
    expect(files.relay.keys, [seed], reason: 'one store for the whole archive');

    // The circle names the store and the index, and nothing of the messages.
    final named = circleWith({'s': seed, 'ix': ix.toJson(), 'n': index.count});
    expect(jsonEncode(named.manifest.plugins[discordClonerId]), isNot(contains('message number')));
    final found = archiveOf(named)!;
    expect(found.seed, seed);

    final r = ArchiveReader(files: files, store: archiveStoreOf(named, found.seed), indexFile: found.index, by: named.manifest.ownerId);
    final back = await r.index();
    expect(back!.server, 'Ghost Club');
    expect(back.spaces['a' * 64]!.count, 1201);
    expect(back.people['u1']!.name, 'Wumpus');
    expect(r.chunksOf('a' * 64), 4, reason: '500 a chunk: 500 + 100 of the newest, then 500 + 100 older and the thread');
    final newest = await r.page('a' * 64, 0);
    expect(newest.last.id, 'm1199');
    expect([for (final m in newest) m.at], orderedEquals([...newest.map((m) => m.at)]..sort()));
    final oldest = await r.page('a' * 64, 3);
    expect(oldest.first.id, 'm0');
    expect(oldest.firstWhere((m) => m.id == 'm5').reactions.single, (emoji: '🔥', count: 2));
    final all = [for (var p = 0; p < 4; p++) ...await r.page('a' * 64, p)];
    expect(all, hasLength(1201));
    expect(all.firstWhere((m) => m.id == 't1').thread, 'Show your art');
    expect(await r.page('a' * 64, 4), isEmpty);
    expect(await r.page('b' * 64, 0), isEmpty);
  });

  test('a circle without an archive, or with a seed that isn\'t one, has none', () {
    expect(archiveOf(circleWith({})), isNull);
    expect(archiveOf(circleWith({'s': 'not a seed', 'ix': {}})), isNull);
  });

  test('a message keeps its reply, files, edit and pin through JSON', () {
    const m = ArchivedMessage(
      id: '1',
      at: 5,
      from: 'u',
      text: 'hi',
      edited: 9,
      reply: ArchivedReply(id: '0', from: 'v', name: 'Nelly', text: 'yo'),
      files: [ArchivedFile(name: 'a.png', size: 3, mime: 'image/png', width: 2, height: 2)],
      reactions: [(emoji: '👍', count: 1)],
      pinned: true,
      thread: 'T',
    );
    final back = ArchivedMessage.fromJson(jsonDecode(jsonEncode(m.toJson())), by: '')!;
    expect(back.edited, 9);
    expect(back.reply!.name, 'Nelly');
    expect(back.files.single.picture, isTrue);
    expect(back.files.single.file, isNull);
    expect(back.pinned, isTrue);
    expect(back.thread, 'T');
    expect(back.automodText, contains('a.png'));
  });
}
