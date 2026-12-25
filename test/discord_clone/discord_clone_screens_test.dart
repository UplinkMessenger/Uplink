import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/automod/automod.dart';
import 'package:ghost_messaging/circles/circle.dart';
import 'package:ghost_messaging/discord_clone/archive.dart';
import 'package:ghost_messaging/plugins/discord_cloner.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/inbox/discord_archive_view.dart';
import 'package:ghost_messaging/ui/inbox/discord_cloner_screen.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/archive_fake.dart';
import '../support/clone_fakes.dart';
import '../support/list_harness.dart';

// The Discord cloner's screens: the cloner (lib/ui/inbox/discord_cloner_screen.dart) and a space's archive
// (lib/ui/inbox/discord_archive_view.dart), each against stand-ins.

final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC');

void main() {
  test('a plugin shipped off, left out of the App Store build', () {
    const p = DiscordClonerPlugin();
    expect(p.onByDefault, isFalse);
    expect(PluginRegistry.shippedIds, contains(DiscordClonerPlugin.pluginId));
    expect(StoreBuild.pluginsLeftOut, contains(DiscordClonerPlugin.pluginId));
    expect(DiscordClonerPlugin.pluginId, discordClonerId);
  });

  group('the cloner', () {
    Future<void> show(WidgetTester tester, FakeCloneHelper helper, FakeCloneCircles circles, SealingArchiveFiles files, Directory temp) async {
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, DiscordClonerScreen(helper: helper, circles: circles, files: files, temp: temp), AppState(), size: const Size(520, 1400), platform: 'desktop');
    }

    testWidgets('not signed in to Discord, it says so', (tester) async {
      final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('clone-screen')))!;
      await show(tester, FakeCloneHelper(signedIn: false), FakeCloneCircles(), SealingArchiveFiles(), temp);
      expect(find.byKey(const ValueKey('discord-cloner-sign-in')), findsOneWidget);
      expect(find.textContaining('Sign in to Discord first'), findsOneWidget);
      expect(find.byKey(const ValueKey('discord-cloner-server-100')), findsNothing);
    });

    testWidgets('pick a server, see its channels with the private one off, clone it and read the report', (tester) async {
      final temp = (await tester.runAsync(() => Directory.systemTemp.createTemp('clone-screen')))!;
      final helper = FakeCloneHelper(), circles = FakeCloneCircles(), files = SealingArchiveFiles();
      await show(tester, helper, circles, files, temp);
      expect(find.text('Ghost Club'), findsOneWidget);
      expect(find.text('Other server'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('discord-cloner-server-100')));
      await settle(tester);
      for (final id in ['general', 'news', 'art', 'staff', 'lounge']) {
        expect(find.byKey(ValueKey('discord-cloner-channel-$id')), findsOneWidget, reason: id);
      }
      expect(find.textContaining('Closed to @everyone in Discord', findRichText: true), findsOneWidget);
      expect(find.byKey(const ValueKey('discord-cloner-span-month')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('discord-cloner-span-everything')));
      await settle(tester);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('discord-cloner-start')), 300, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('4 spaces, 2 roles', findRichText: true), findsOneWidget);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('discord-cloner-start')));
      for (var i = 0; i < 200 && circles.circle?.manifest.plugins[discordClonerId]?['ix'] == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 500));
      }
      await settle(tester);
      expect(find.textContaining('The circle is in your circles.', findRichText: true), findsOneWidget);
      expect(find.textContaining('6 messages, 1 files', findRichText: true), findsOneWidget);
      for (final id in ['general', 'news', 'art', 'lounge']) {
        expect(find.byKey(ValueKey('discord-cloner-progress-$id')), findsOneWidget, reason: id);
      }
      expect(find.byKey(const ValueKey('discord-cloner-cancel')), findsNothing);
      expect(find.byKey(const ValueKey('discord-cloner-report')), findsOneWidget);
      expect(find.textContaining('Kick members', findRichText: true), findsOneWidget);
      expect(find.textContaining('Left out, closed to @everyone: staff', findRichText: true), findsOneWidget);
      await tester.runAsync(() => temp.delete(recursive: true));
    });
  });

  group('the archive', () {
    Future<(ArchiveReader, String)> written() async {
      final files = SealingArchiveFiles();
      const owner = '02aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      final c = Circle(seed: 'c' * 64, owner: owner, manifest: CircleManifest(owner: owner, version: 1, name: 'Ghost Club', spaces: const []));
      final store = archiveStoreOf(c, 'd' * 64);
      final ix = ArchiveIndex(server: 'Ghost Club', at: 0);
      final w = ArchiveWriter(files: files, store: store, index: ix, byName: 'Matt');
      final pic = await files.put(store, 'cat.png', 'image/png', _png, byName: 'Matt');
      final t = DateTime(2024, 3, 1, 10).millisecondsSinceEpoch;
      ix.spaces['s' * 64] = ArchiveSpace(channel: 'general', topic: 'Say hi.');
      ix.people['u1'] = const ArchivedPerson(id: 'u1', name: 'Wumpus');
      ix.people['u2'] = const ArchivedPerson(id: 'u2', name: 'Nelly');
      // 600 old ones, so a second chunk is there to page back to.
      for (var i = 0; i < 600; i++) {
        await w.add('s' * 64, 'general', ArchivedMessage(id: 'old$i', at: t - 10 * 86400000 + i, from: 'u1', text: 'old message $i'));
      }
      await w.add('s' * 64, 'general', ArchivedMessage(id: 'a', at: t, from: 'u1', text: 'the first'));
      await w.add('s' * 64, 'general', ArchivedMessage(id: 'b', at: t + 60000, from: 'u2', text: 'a reply', reply: const ArchivedReply(id: 'a', from: 'u1', name: 'Wumpus', text: 'the first'), reactions: const [(emoji: '👍', count: 3)]));
      await w.add('s' * 64, 'general', ArchivedMessage(id: 'c', at: t + 120000, from: 'u1', text: 'a picture', files: [ArchivedFile(name: 'cat.png', size: _png.length, mime: 'image/png', width: 1, height: 1, file: pic)]));
      await w.add('s' * 64, 'general', ArchivedMessage(id: 'd', at: t + 180000, from: 'u2', text: 'i will kill you'));
      await w.add('s' * 64, 'general', ArchivedMessage(id: 'e', at: t + 240000, from: 'u1', text: 'too big', files: const [ArchivedFile(name: 'film.mov', size: 900 << 20, mime: 'video/quicktime')], pinned: true));
      final f = await w.finish();
      return (ArchiveReader(files: files, store: store, indexFile: f, by: c.manifest.ownerId), 's' * 64);
    }

    testWidgets('read-only, the app\'s own lines marked from Discord, with replies, reactions and pictures; the automod\'s hidden', (tester) async {
      final (reader, seed) = (await tester.runAsync(written))!;
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, DiscordArchiveView(reader: reader, seed: seed, name: 'general', rules: AutomodRules.defaults), AppState(), size: const Size(520, 900), platform: 'desktop');
      await settle(tester);
      expect(find.textContaining('Read-only: these came from #general on Ghost Club.'), findsOneWidget);
      expect(find.textContaining('Say hi.'), findsOneWidget);
      expect(find.textContaining('1 hidden by the automod'), findsOneWidget);
      expect(find.text('i will kill you'), findsNothing);
      expect(find.byKey(const ValueKey('discord-archive-b')), findsOneWidget);
      expect(find.text('Nelly'), findsWidgets);
      expect(find.text('3'), findsOneWidget, reason: 'the reaction\'s count');
      expect(find.textContaining('film.mov'), findsOneWidget);
      expect(find.text('(not brought over)'), findsOneWidget);
      expect(find.text('Pinned in Discord'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'From Discord'), findsWidgets);
      expect(find.byType(Image), findsWidgets);
      expect(find.text('old message 499'), findsNothing);
      // Back to the older chunk.
      await tester.scrollUntilVisible(find.byKey(const ValueKey('discord-archive-more')), 400, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.byKey(const ValueKey('discord-archive-more')));
      await settle(tester);
      expect(find.byKey(const ValueKey('discord-archive-old499')), findsOneWidget);
    });

    testWidgets('the space\'s row says how many, and opens the archive', (tester) async {
      final (reader, seed) = (await tester.runAsync(written))!;
      await tester.runAsync(reader.index);
      final sheet = await loadSheet(tester);
      final ch = VoiceChannel(seed: seed, name: 'general', kind: SpaceKind.text, owner: '02', circle: 'c' * 64);
      await pumpScreen(tester, sheet, Column(children: [DiscordArchiveBar(channel: ch, reader: reader), const Expanded(child: SizedBox())]), AppState(), size: const Size(520, 900), platform: 'desktop');
      expect(find.text('Earlier, from Discord'), findsOneWidget);
      expect(find.text('605 messages'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('discord-archive-bar')));
      await settle(tester);
      expect(find.byType(DiscordArchiveView), findsOneWidget);
    });

    testWidgets('no row where the space has no archive', (tester) async {
      final sheet = await loadSheet(tester);
      final ch = VoiceChannel(seed: 'e' * 64, name: 'general', kind: SpaceKind.text, owner: '02');
      await pumpScreen(tester, sheet, Column(children: [DiscordArchiveBar(channel: ch), const Expanded(child: SizedBox())]), AppState());
      expect(find.byKey(const ValueKey('discord-archive-bar')), findsNothing);
    });
  });
}
