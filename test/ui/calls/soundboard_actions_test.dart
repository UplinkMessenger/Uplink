// Renaming, removing and playing a circle's sounds (lib/ui/calls/soundboard_screen.dart).
// Mostly about old menus and screens left open while someone else changes the board.
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/ui/calls/soundboard_screen.dart';
import 'package:ghost_messaging/voice/soundboard.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart';

BoardSound _pad(String id, String name) => BoardSound(
  id: id,
  name: name,
  emoji: '💥',
  file: SpaceFile(
    id: id,
    name: 'sound.mp3',
    size: 1131,
    mime: 'audio/mpeg',
    sha: 'ab' * 32,
    key: Uint8List(32),
    prefix: Uint8List(8),
    by: 'test',
    byName: 'Host',
    at: 1,
  ),
);

void main() {
  final circles = Circles.instance;
  final board = Soundboard.instance;
  final drum = _pad('1' * 32, 'Drum');
  final bell = _pad('2' * 32, 'Bell');
  late Circle circle;
  final drumPad = find.byKey(ValueKey('pad-${drum.id}'));

  Circle now() => circles.bySeed(circle.seed)!;
  List<String> sounds() => circleSounds(now()).map((s) => s.name).toList();

  Future<void> prepare(WidgetTester t) async {
    final signer = KeysSigner(NetKeys.generate());
    final owner = NetCrypto.hex(signer.publicKey);
    final manifest = CircleManifest(owner: owner, name: 'Study room', version: 1, spaces: [CircleSpace.make('Games')]);
    final initial = manifest.next(
      extra: manifest.withPlugin(
        'soundboard',
        on: true,
        choices: {
          'snd': [drum.toJson(), bell.toJson()],
        },
      ),
    );
    final signed = (await t.runAsync(() => initial.signedBy(signer.id, signer.publicKey, signer.sign)))!;
    circle = Circle(seed: '5' * 64, owner: owner, manifest: signed, mine: true);
    circles.signerOverride = signer;
    await circles.join(circle);
    addTearDown(() async {
      circles.signerOverride = null;
      await circles.clear();
    });
    await pumpScreen(t, await loadSheet(t), SoundboardScreen(circle: circle), AppState(), size: const Size(940, 1320));
    expect(t.widget<SoundboardScreen>(find.byType(SoundboardScreen)).usagePage, 'soundboard');
  }

  Future<void> choose(WidgetTester t, String choice) async {
    await t.ensureVisible(drumPad);
    await settle(t);
    await t.longPress(drumPad);
    await settle(t);
    await t.tap(find.text(choice));
    await settle(t);
  }

  Future<void> waitUntil(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 40));
    }
    await settle(t);
    expect(done(), isTrue);
  }

  testWidgets('renaming a pad keeps other edits made while the name screen was open', (t) async {
    await prepare(t);
    await choose(t, 'Name it again');
    expect(find.text('Everyone in Study room sees the change.'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'Bass drum');
    await settle(t);
    expect(await t.runAsync(() => board.rename(now(), bell, name: 'Chime')), isTrue);
    expect(sounds(), ['Drum', 'Chime']);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await waitUntil(t, () => find.byType(SoundNameScreen).evaluate().isEmpty);
    expect(sounds(), ['Bass drum', 'Chime']);
    await t.pump(const Duration(seconds: 7));
    await choose(t, 'Take it away');
    await waitUntil(t, () => sounds().length == 1);
    expect(sounds(), ['Chime']);
    expect(find.textContaining('Bass drum is gone'), findsOneWidget);
    expect(drumPad, findsNothing);
  });

  testWidgets('a blank name submitted from the keyboard keeps the current pad and the editor open', (t) async {
    await prepare(t);
    await choose(t, 'Name it again');
    await t.enterText(find.byType(EditableText), '   ');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(find.text('Give it a name.'), findsOneWidget);
    expect(find.byType(SoundNameScreen), findsOneWidget);
    expect(sounds(), ['Drum', 'Bell']);
    await t.pump(const Duration(seconds: 7));
  });

  testWidgets('a deleted sound cannot be restored through a stale name screen', (t) async {
    await prepare(t);
    await choose(t, 'Name it again');
    await t.enterText(find.byType(EditableText), 'Drum roll');
    expect(await t.runAsync(() => board.remove(now(), drum)), isTrue);
    expect(sounds(), ['Bell']);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await waitUntil(t, () => find.text("Couldn't change it.").evaluate().isNotEmpty || find.byType(SoundNameScreen).evaluate().isEmpty);
    expect(sounds(), ['Bell']);
    expect(find.text("Couldn't change it."), findsOneWidget);
    expect(find.byType(SoundNameScreen), findsOneWidget);
  });

  testWidgets('removing a pad from an old menu keeps the current names of other pads', (t) async {
    await prepare(t);
    await t.longPress(drumPad);
    await settle(t);
    expect(await t.runAsync(() => board.rename(now(), bell, name: 'Doorbell')), isTrue);
    await t.tap(find.text('Take it away'));
    await waitUntil(t, () => sounds().length == 1);
    expect(sounds(), ['Doorbell']);
  });

  testWidgets('a burst of soundboard presses is limited and the reason is shown', (t) async {
    final session = VoiceSession(channel: VoiceChannel.make('Games'), route: FakeRoute(FakeHub(), 'test'), media: FakeMedia(), name: 'Host');
    final player = board.player, locate = board.locate;
    final played = <String>[];
    board
      ..player = ((path, volume) async {
        played.add(path);
      })
      ..locate = ((s, space) async => s.id)
      ..followSession(session);
    addTearDown(() async {
      board
        ..followSession(null)
        ..player = player
        ..locate = locate;
      await session.leave();
    });
    await pumpScreen(t, await loadSheet(t), SoundboardScreen(space: session.channel), AppState(), size: const Size(940, 1320));
    for (var i = 0; i < boardBurst + 1; i++) {
      await t.tap(find.byKey(const ValueKey('pad-ding')));
      await t.pump(const Duration(milliseconds: 30));
    }
    await settle(t);
    expect(played, List.filled(boardBurst, 'ding'));
    expect(find.text('Give it a moment.'), findsOneWidget);
    board.followSession(null);
    await t.pump(const Duration(seconds: 7));
  });
}
