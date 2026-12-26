// The third round, on film: what happens in a chat.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/chat/scheduled.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/kit/settings_type.dart';
import 'package:ghost_messaging/notion/notion.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/shown_store.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/messages.dart' show NewMessagesDivider;
import 'package:ghost_messaging/ui/common/skeleton.dart' show SkeletonPicture;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:ghost_messaging/ui/work/work_card.dart';
import 'package:ghost_messaging/ui/work/work_source.dart';
import 'package:ghost_messaging/ui/work/work_watch.dart';
import 'package:ghost_messaging/work/work_link.dart';
import 'package:ghost_messaging/ui/chat/schedule_ui.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show SpaceComposer;
import 'package:ghost_messaging/ui/calls/voice.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart' show HangoutMessage;
import 'package:glacier/glacier.dart';

import '../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../plugins/translate_test.dart' show FakeHost;
import '../studio/fixtures.dart';
import 'film.dart';
import 'more_film.dart' show Stage, StageState;

/// A translator that takes as long as the film says.
class _SlowHost extends FakeHost {
  _SlowHost(super.answers);
  final go = Completer<void>();
  @override
  Future<DeviceTranslation> translate(String text, {required String to, List<String> known = const [], bool fetch = true, bool wifiOnly = true}) async {
    await go.future;
    return super.translate(text, to: to, known: known, fetch: fetch, wifiOnly: wifiOnly);
  }
}

/// A picture that lands when the film says.
class _Late extends ImageProvider<_Late> {
  _Late(this.image);
  final ImageInfo image;
  final _gate = Completer<ImageInfo>();
  void land() => _gate.complete(image);
  @override
  Future<_Late> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);
  @override
  ImageStreamCompleter loadImage(_Late key, ImageDecoderCallback decode) => OneFrameImageStreamCompleter(_gate.future);
}

class _Reader extends Notion {
  _Reader() : super('secret', send: (_, _, _, _) async => throw StateError('offline'));
  final gate = Completer<NotionCard>();
  @override
  NotionCard? kept(NotionLink link) => null;
  @override
  Future<NotionCard> card(NotionLink link, {bool fresh = false}) => gate.future;
}

void main() {
  late StudioData data;
  setUpAll(() async => data = await filmSet());
  Finder key(String k) => find.byKey(ValueKey(k));

  film('new-line', 'Trace: where the new messages begin', (f) async {
    final at = GlobalKey<StageState>();
    var chat = 'T1-C0';
    // The same people's faces are there before the camera rolls, and the chat is not yet read.
    await f.open(size: const Size(820, 720), screen: Stage(key: at, child: (_) => InboxChatScreen(
      key: ValueKey(chat), network: data.slack, chatId: chat,
      fallback: InboxChat(network: 'slack', id: chat, title: chat == 'T1-C4' ? '#Engineering' : '#General', date: DateTime.now(), group: true, unread: chat == 'T1-C4' ? 3 : 0),
    )));
    await f.rest();
    NewMessagesDivider.forget();
    f.hideHand();
    await f.shoot('new-line', const Rect.fromLTWH(0, 310, 820, 350), () async {
      await f.roll(250);
      at.currentState!.say(() => chat = 'T1-C4');
      await f.roll(1500);
      });
  }, () => data);

  film('picture-in', 'Pictures come up out of their places', (f) async {
    final pictures = <_Late>[];
    await f.open(size: const Size(640, 420), screen: Stage(child: (context) {
      final t = context.tokens;
      return Center(child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final p in pictures) Padding(
          padding: const EdgeInsets.all(5),
          child: ClipRRect(borderRadius: BorderRadius.circular(t.radius('lg')), child: SizedBox(width: 180, height: 240, child: Image(image: p, fit: BoxFit.cover, frameBuilder: SkeletonPicture.frame))),
        ),
      ]));
    }));
    await f.tester.runAsync(() async {
      for (final i in [1, 4, 6]) {
        final got = Completer<ImageInfo>();
        FileImage(File('tool/design-studio/faces/$i.jpg')).resolve(ImageConfiguration.empty).addListener(ImageStreamListener((info, _) => got.isCompleted ? null : got.complete(info)));
        pictures.add(_Late(await got.future));
      }
    });
    f.tester.state<StageState>(find.byType(Stage)).say(() {});
    f.hideHand();
    await f.shoot('picture-in', const Rect.fromLTWH(20, 70, 600, 280), () async {
      await f.roll(500);
      for (final p in pictures) {
        p.land();
        await f.roll(180);
      }
      await f.roll(800);
    });
  }, () => data);

  film('translated', 'Light: a message in your language', (f) async {
    final (oldHost, oldStore) = (PluginRegistry.textHost, ShownStore.instance);
    final host = _SlowHost({
      'Buenos días. ¿Has visto ya las fotos nuevas?': const DeviceTranslation('done', text: 'Good morning. Have you seen the new photos yet?', from: 'es'),
      'Creo que la segunda es la mejor para la portada.': const DeviceTranslation('done', text: 'I think the second one is best for the cover.', from: 'es'),
    });
    PluginRegistry.textHost = host;
    ShownStore.instance = ShownStore();
    final now = DateTime.now();
    final network = FakeNetwork('telegram', 'Telegram', [InboxChat(network: 'telegram', id: '10', title: names[1], avatar: photo(1), date: now, snippet: '')], {
      '10': [
        InboxMessage(id: '3', text: 'Creo que la segunda es la mejor para la portada.', date: now, mine: false),
        InboxMessage(id: '2', text: 'Buenos días. ¿Has visto ya las fotos nuevas?', date: now.subtract(const Duration(minutes: 1)), mine: false),
        InboxMessage(id: '1', text: 'Morning!', date: now.subtract(const Duration(minutes: 3)), mine: true),
      ],
    });
    f.state.set('plugin_translate', 'on');
    await f.open(size: const Size(700, 520), screen: InboxChatScreen(network: network, chatId: '10'));
    f.hideHand();
    await f.shoot('translated', const Rect.fromLTWH(0, 230, 620, 220), () async {
      await f.roll(500);
      host.go.complete();
      await f.roll(1700);
    });
    f.state.set('plugin_translate', 'off');
    PluginRegistry.textHost = oldHost;
    ShownStore.instance = oldStore;
  }, () => data);

  film('first-reply', 'Unfold and roll: a thread begins', (f) async {
    await f.open(size: const Size(1010, 760));
    f.app.openSpace(Circles.instance.bySeed(data.circle.seed)!.channels.firstWhere((c) => c.name == 'General'));
    await f.rest();
    final room = Voice.instance.heldHangout(data.circle.channels.firstWhere((c) => c.name == 'General'))!;
    final about = room.messages.lastWhere((m) => m.thread == null && m.text.isNotEmpty && room.threadOf(m.id).isEmpty);
    void say(String id, int who, String text) {
      room.messages = [...room.messages, HangoutMessage(id: id, thread: about.id, from: 'p$who', name: names[who], text: text, at: DateTime.now().millisecondsSinceEpoch)];
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      room.notifyListeners();
    }

    f.hideHand();
    await f.shoot('first-reply', const Rect.fromLTWH(386, 300, 624, 340), () async {
      await f.roll(300);
      say('r1', 5, 'Same here, any time after ten.');
      await f.roll(1000);
      say('r2', 1, 'Then ten it is.');
      await f.roll(1000);
    });
  }, () => data);

  film('voice-send', 'The recorder closes toward Send, or the bin', (f) async {
    data.phone.caps.add('sendVoice');
    await f.open();
    f.app.openThread(1, [Person.from(person(0))]);
    await f.rest();
    f.place(const Offset(900, 640));
    await f.shoot('voice-send', const Rect.fromLTWH(386, 670, 794, 90), () async {
      await f.roll(200);
      await f.click(key('composer-mic'), ms: 300);
      await f.roll(1300);
      await f.click(find.bySemanticsLabel('Send voice message'), ms: 300);
      await f.roll(700);
      await f.click(key('composer-mic'), ms: 300);
      await f.roll(1100);
      await f.click(find.bySemanticsLabel('Discard the recording'), ms: 360);
      await f.roll(700);
    });
    data.phone.caps.remove('sendVoice');
  }, () => data);

  film('voice-play', 'Trace: play, pause, and back to the start', (f) async {
    await f.open(size: const Size(460, 240), screen: Stage(child: (context) => Center(child: VoiceBubble(
      part: 71, ground: context.tokens.color('app-paper-3'), ink: context.tokens.color('app-ink'), radius: BorderRadius.circular(20),
    ))));
    void at(int ms, {bool playing = true}) => Sms.instance.voice.add(VoicePlayback(part: 71, playing: playing, position: Duration(milliseconds: ms), length: const Duration(milliseconds: 4200)));
    at(0, playing: false);
    await f.tester.pump();
    f.place(const Offset(300, 190));
    await f.shoot('voice-play', const Rect.fromLTWH(60, 60, 340, 130), () async {
      await f.roll(200);
      await f.click(find.byType(IconChange), ms: 300);
      for (var ms = 0; ms <= 2600; ms += 200) {
        at(ms);
        await f.roll(200);
      }
      await f.press();
      at(2600, playing: false);
      await f.roll(600);
      at(0, playing: false);
      await f.roll(700);
    });
  }, () => data);

  film('link-card', 'A link becomes its page', (f) async {
    final reader = _Reader();
    final link = WorkLink.parse('https://www.notion.so/Launch-1429989fe8ac4effbc8f57f56486db54')!;
    await f.open(size: const Size(560, 340), screen: Stage(child: (context) => Center(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('The plan for Thursday is here.', style: pageText(context.tokens, 15, color: context.tokens.color('app-ink'))),
      const SizedBox(height: 8),
      SizedBox(width: 420, child: WorkCard(entry: WorkEntry(link, from: CircleWork(reader, null)))),
    ]))));
    f.hideHand();
    await f.shoot('link-card', const Rect.fromLTWH(50, 60, 460, 230), () async {
      await f.roll(700);
      reader.gate.complete(const NotionCard(title: 'Launch day', url: '', excerpt: 'Who does what on Thursday, hour by hour, and who to call when something is late.', facts: [NotionFact('Status', 'In progress'), NotionFact('Owner', 'Maya Chen')]));
      await f.roll(1200);
    });
  }, () => data);

  film('send-later', 'Unfold: a message waits its turn', (f) async {
    const to = (kind: 'space', target: 'film', who: 'General');
    final list = Scheduled.instance..reset()..start(f.state);
    await f.open(size: const Size(700, 300), screen: Stage(child: (_) => Align(alignment: Alignment.bottomCenter, child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [const ScheduledStrip(to: to), SpaceComposer(room: data.room)]),
    ))));
    f.hideHand();
    final day = DateTime.now().add(const Duration(days: 1));
    await f.shoot('send-later', const Rect.fromLTWH(0, 60, 700, 240), () async {
      await f.roll(250);
      final first = await list.add(to, 'Good morning, everyone. Doors open at nine.', DateTime(day.year, day.month, day.day, 9));
      await f.roll(800);
      await list.add(to, 'Last call for the photo.', DateTime(day.year, day.month, day.day, 17, 30));
      await f.roll(800);
      await list.cancel(first);
      await f.roll(800);
    });
    list.reset();
  }, () => data);
}
