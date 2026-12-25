import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/effects.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/actions.dart';
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart' show CirclePerson;
import 'package:ghost_messaging/ui/chat/conversations.dart' show ChatsSeen;
import 'package:ghost_messaging/ui/calls/recording_float.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/recording_playback.dart';
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../support/list_harness.dart';
import '../support/space_call_harness.dart';

/// What the sixth performance audit keeps in memory, at its limits: the oldest go first, what is equal is one, and
/// what could not be read whole is let go of.
void main() {
  testWidgets('what was found in messages\' words is kept for the 500 newest', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(Builder(builder: (c) {
      context = c;
      return const SizedBox();
    }));
    final under = ActionsPlugin(now: () => DateTime(2026, 12, 22, 9, 30)).slots.whereType<WidgetFill<MessagePlace>>().single;
    List<Widget> actions(int i) => under.build(context, MessagePlace(MessageFacts(thread: 1, senders: const ['+15551230001'], text: 'Your code is ${100000 + i}', contact: true), TagSet.none), PluginPrefs.none);
    List<String> links(int i) => linksForCards('see https://example.com/limits/$i');
    for (var i = 0; i < 500; i++) {
      actions(i);
      expect(links(i), ['https://example.com/limits/$i']);
    }
    int scans(void Function() ask) {
      final before = ActionsPlugin.debugScans + EmbedsPlugin.debugScans;
      ask();
      return ActionsPlugin.debugScans + EmbedsPlugin.debugScans - before;
    }

    expect(scans(() => actions(499)), 0);
    expect(scans(() => links(499)), 0);
    // One more, and the oldest is read again when it is next asked for.
    expect(scans(() => actions(500)), 1);
    expect(scans(() => links(500)), 1);
    expect(scans(() => actions(0)), 1);
    expect(scans(() => links(0)), 1);
    expect(scans(() => actions(499)), 0);
    expect(scans(() => links(499)), 0);
  });

  test('someone in a circle, and a network\'s chats, are one with an equal of theirs in a set too', () {
    CirclePerson maya({String status = ''}) => CirclePerson(id: 'maya', name: 'Maya', here: true, status: status);
    expect({maya(), maya()}, hasLength(1));
    expect({maya(), maya(status: 'Away')}, hasLength(2));

    InboxChat chat({int unread = 0}) => InboxChat(network: 'signal', id: 'a', title: 'Maya', snippet: 'Hi', date: DateTime(2026, 12, 22), unread: unread);
    expect({ChatsSeen([chat()]), ChatsSeen([chat()])}, hasLength(1));
    expect({ChatsSeen([chat()]), ChatsSeen([chat(unread: 1)])}, hasLength(2));
  });

  testWidgets('a recording\'s drawer given anew makes its timeline again, and goes on where it was', (tester) async {
    final playback = _Playback();
    addTearDown(playback.dispose);
    final h = await SpaceHarness.load(tester);
    Future<void> show(VoidCallback? plain) => pumpScreen(tester, h.sheet, RecordingPlaybackDrawer(recording: _clip, playback: playback, plain: plain), AppState(), size: const Size(1060, 720));
    await show(null);
    final drawer = tester.state(find.byType(RecordingPlaybackDrawer));
    await show(() {});
    expect(tester.state(find.byType(RecordingPlaybackDrawer)), same(drawer));
    expect(playback.opened, 0, reason: 'given open already');
    await tester.pump(const Duration(seconds: 7));
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('an effect one of whose pictures can\'t be read has none, and the ones read are let go of', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final assets = Platform.environment['UNIT_TEST_ASSETS']!;
    var pictures = 0;
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      final key = Uri.decodeFull(String.fromCharCodes(Uint8List.sublistView(message!)));
      if (key.startsWith('assets/effects/') && ++pictures > 1) return ByteData.sublistView(Uint8List.fromList('not a picture'.codeUnits));
      return ByteData.sublistView(File('$assets/$key').readAsBytesSync());
    });
    addTearDown(() => messenger.setMockMessageHandler('flutter/assets', null));
    rootBundle.clear();
    final made = <ui.Image>[], gone = <ui.Image>[];
    final onCreate = ui.Image.onCreate, onDispose = ui.Image.onDispose;
    ui.Image.onCreate = made.add;
    ui.Image.onDispose = gone.add;
    addTearDown(() {
      ui.Image.onCreate = onCreate;
      ui.Image.onDispose = onDispose;
    });
    expect(await tester.runAsync(() => EffectSprites.of(ScreenEffect.balloons)), isNull);
    expect(pictures, 2);
    expect(made, hasLength(1));
    expect(gone, made);
  });
}

final _clip = Recording(id: 'limits', path: 'sample.mp4', space: 'Film club', at: DateTime(2026, 12, 22), seconds: 30, people: const ['Maya']);

class _Playback extends RecordingPlayback {
  _Playback() : super.standing(_clip, levels: {'v1': List.generate(300, (i) => 0.15 + 0.06 * (i % 10))});
  int opened = 0;
  @override
  Future<void> open() async => opened++;
}
