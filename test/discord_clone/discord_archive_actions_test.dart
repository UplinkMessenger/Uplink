// Reading the old messages of a cloned Discord server (lib/ui/inbox/discord_archive_view.dart): parts that overlap, files
// that are missing, and the circle's own automod over what is shown.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_relay/automod/automod.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/discord_clone/archive.dart';
import 'package:ghost_messaging/ui/inbox/discord_archive_view.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/archive_fake.dart';
import '../support/circle_records.dart';
import '../support/list_harness.dart';

final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final seed = '8' * 64;
  final channel = VoiceChannel(seed: seed, name: 'general', kind: SpaceKind.text, owner: '02', circle: 'c' * 64);
  Future<ArchiveReader> archive({bool missingIndex = false, bool corrupt = false}) async {
    final files = SealingArchiveFiles();
    const owner = '02aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final circle = Circle(
      seed: 'c' * 64,
      owner: owner,
      manifest: CircleManifest(owner: owner, version: 1, name: 'Club'),
    );
    final store = archiveStoreOf(circle, 'e' * 64);
    final index = ArchiveIndex(server: 'Garden', at: 0);
    final writer = ArchiveWriter(files: files, store: store, index: index, byName: 'Ada');
    final photo = await files.put(store, 'portrait.png', 'image/png', _png, byName: 'Ada');
    final missing = await files.put(store, 'lost.png', 'image/png', corrupt ? base64Decode('AQID') : _png, byName: 'Ada');
    index.people['a'] = ArchivedPerson(id: 'a', name: 'Ada', face: photo);
    index.people['b'] = ArchivedPerson(id: 'b', name: 'Lee', face: missing);
    final time = DateTime(2025, 2, 14, 15).millisecondsSinceEpoch;
    await writer.add(seed, 'general', ArchivedMessage(id: 'first', at: time, from: 'a', text: 'Opening'));
    await writer.add(
      seed,
      'general',
      ArchivedMessage(
        id: 'last',
        at: time + 600000,
        from: 'b',
        text: 'The last post',
        files: [
          ArchivedFile(name: 'lost.png', size: _png.length, mime: 'image/png', file: missing, width: 160, height: 80),
          const ArchivedFile(name: 'film.mp4', size: 3 << 29, mime: 'video/mp4'),
        ],
      ),
    );
    // A thread fetched after its parent overlaps the first archive chunk.
    await writer.flush(seed);
    await writer.add(
      seed,
      'general',
      ArchivedMessage(id: 'middle', at: time + 300000, from: 'a', text: 'The middle post', thread: 'Planning'),
    );
    final file = await writer.finish();
    if (!corrupt) files.relay[store.seed]!.remove(missing.id);
    if (missingIndex) files.relay[store.seed]!.remove(file.id);
    return ArchiveReader(files: files, store: store, indexFile: file, by: circle.manifest.ownerId);
  }

  Future<void> show(WidgetTester t, ArchiveReader reader) async {
    final bar = DiscordArchiveBar(channel: channel, reader: reader);
    await pumpScreen(
      t,
      await loadSheet(t),
      Column(
        children: [
          bar,
          const Expanded(child: SizedBox()),
        ],
      ),
      AppState(),
      size: const Size(640, 1230),
      platform: 'desktop',
    );
    await settle(t);
  }

  testWidgets('a missing archive index removes the disabled loading row', (t) async {
    final reader = (await t.runAsync(() => archive(missingIndex: true)))!;
    expect(reader.loaded, isNull);
    await show(t, reader);
    expect(find.byKey(const ValueKey('discord-archive-bar')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('a circle applies its own moderation to archives and invalid pictures fall back to text', (t) async {
    const rules = AutomodRules(block: ['opening']);
    await Circles.instance.join(
      Circle(
        seed: 'c' * 64,
        owner: '',
        manifest: CircleManifest(owner: '', version: 1, name: 'Club', extra: {'am': rules.toJson()}),
      ),
    );
    addTearDown(() => Circles.instance.clear());
    final reader = (await t.runAsync(() => archive(corrupt: true)))!;
    await show(t, reader);
    await t.tap(find.byKey(const ValueKey('discord-archive-bar')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('discord-archive-more')));
    await settle(t);
    for (var i = 0; i < 20 && find.text('lost.png').evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    expect(find.text('Opening'), findsNothing);
    expect(find.textContaining('1 hidden by the automod'), findsOneWidget);
    expect(find.text('lost.png'), findsOneWidget);
    expect(find.text('Lee'), findsWidgets);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a cold archive loads its count, sorts overlapping chunks and falls back for missing files', (t) async {
    final reader = (await t.runAsync(archive))!;
    expect(reader.loaded, isNull);
    await show(t, reader);
    expect(find.text('3 messages'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('discord-archive-bar')));
    await settle(t);
    expect(find.text('In the thread Planning'), findsOneWidget);
    expect(find.byKey(const ValueKey('discord-archive-first')), findsNothing);
    await t.tap(find.byKey(const ValueKey('discord-archive-more')));
    await settle(t);
    expect(find.text('The start of what came from Discord'), findsOneWidget);
    double top(String id) => t.getTopLeft(find.byKey(ValueKey('discord-archive-$id'))).dy;
    expect(top('first'), lessThan(top('middle')));
    expect(top('middle'), lessThan(top('last')));
    expect(find.text('lost.png'), findsOneWidget);
    expect(find.textContaining('1.5 GB'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is Image && w.image is ResizeImage), findsWidgets);
    expect(t.takeException(), isNull);
  });
}
