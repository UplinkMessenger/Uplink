import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/art/stardust_icon.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/desktop/remote.dart' show LinkCalls;
import 'package:ghost_messaging/desktop/store.dart' show DeskStore;
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/standalone.dart' show StandaloneCalls;
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage;
import 'package:ghost_messaging/ui/common/skeleton.dart';
import 'package:ghost_messaging/ui/look/cosmetics_ui.dart' show NameEffectText;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show HangoutChat;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/people/photo_stack.dart';
import 'package:ghost_messaging/ui/chat/picture_overlay.dart';
import 'package:ghost_messaging/ui/wallet/stardust_pass.dart';
import 'package:ghost_messaging/ui/chat/text_attachment.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/files/chat_uploads.dart' show OutgoingFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:glacier/glacier.dart';

import 'inbox_account_helper_test.dart' show FakeHelper, msg;
import '../support/chat_saves.dart';
import '../support/list_harness.dart';
import '../support/space_call_harness.dart';
import '../support/space_store.dart';

// The front-end performance audit of 2026-12-21, second pass, batch "pics2": what goes on drawing with nothing to show
// for it, and the picture files that stay in memory. Counted (frames drawn, widgets built, objects painted, files read
// and held), never timed. Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`.

void _perf(String id, String what, num n, String unit) => debugPrint('PERF|$id|$what|$n|$unit');

/// Frames really drawn: a pump draws one only where something asked for it.
int _frames = 0;
bool _countingFrames = false;
void _countFrames(WidgetTester t) {
  if (_countingFrames) return;
  _countingFrames = true;
  t.binding.addPersistentFrameCallback((_) => _frames++);
}

/// [seconds] of steps of sixteen milliseconds with nothing touched: the frames drawn in them, the widgets built and the
/// objects painted.
Future<({int frames, int built, int painted})> _idle(WidgetTester t, double seconds) async {
  final from = _frames;
  var built = 0, painted = 0;
  debugOnRebuildDirtyWidget = (_, _) => built++;
  debugOnProfilePaint = (_) => painted++;
  try {
    for (var i = (seconds * 1000 / 16).round(); i > 0; i--) {
      await t.pump(const Duration(milliseconds: 16));
    }
  } finally {
    debugOnRebuildDirtyWidget = null;
    debugOnProfilePaint = null;
  }
  return (frames: _frames - from, built: built, painted: painted);
}

/// Lets files be read and pictures decode, which they do off the test's own clock.
Future<void> _real(WidgetTester t, {int turns = 8}) async {
  for (var i = 0; i < turns; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 60));
  }
}

/// [_real] again and again until [done], which a busy machine takes longer to come to.
Future<void> _until(WidgetTester t, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await _real(t, turns: 2);
  }
}

/// Another window goes in front of Uplink's ([on] false: Uplink's comes back in front).
Future<void> _behind(WidgetTester t, {bool on = true}) async {
  t.binding.handleAppLifecycleStateChanged(on ? AppLifecycleState.inactive : AppLifecycleState.resumed);
  await t.pump(const Duration(milliseconds: 100));
}

/// [page] as a computer's app draws it.
Future<void> _put(WidgetTester t, SpaceHarness h, Widget page) async {
  t.view.physicalSize = const Size(1000, 800) * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  final state = AppState()..setTheme('dark');
  await t.pumpWidget(AppScope(
    state: state,
    child: WidgetsApp(
      color: const Color(0xFF4F5BD5),
      debugShowCheckedModeBanner: false,
      pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
      builder: (context, child) => GlacierTheme(
        sheet: h.sheet,
        attrs: ghostAttrs(state, 'desktop'),
        typography: ghostTypography('noto'),
        child: InkOverrides(child: GlacierToastProvider(child: child!)),
      ),
      home: page,
    ),
  ));
  await _real(t, turns: 6);
}

Future<void> _away(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 6));
}

final _png = File('test/fixtures/circle-face.png').readAsBytesSync();

void main() {
  setUp(() {
    AppSeen.follow();
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
  // Both are the app's own, one for every test here.
  tearDown(() => TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed));

  // pics21: a picture its network could not bring down kept its place with a light crossing it for ever, so the whole
  // window was drawn at the screen's rate for as long as it was on the screen.
  group('pics21: a picture that cannot be brought down', () {
    final pointer = {'url': 'https://example.invalid/36'};
    // As AccountHelper numbers a file, and names it on this device.
    final file = jsonEncode(pointer).hashCode & 0x3fffffff;
    final waiting = find.descendant(of: find.byType(InboxMediaView), matching: find.byType(SkeletonPicture));
    Finder drawn(Directory dir) => find.byWidgetPredicate((w) => w is Image && w.image is ResizeImage && (w.image as ResizeImage).imageProvider == FileImage(File('${dir.path}/files/$file.jpg')));

    /// The real chat over the real AccountHelper (Discord): forty messages, a picture under the 37th.
    Future<({AccountHelper net, _Helper helper, Directory dir})> chat(WidgetTester t, _Helper helper, {bool here = false}) async {
      _countFrames(t);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
      final dir = Directory.systemTemp.createTempSync('perf-pics2');
      addTearDown(() => dir.deleteSync(recursive: true));
      if (here) {
        File('${dir.path}/files/$file.jpg')
          ..createSync(recursive: true)
          ..writeAsBytesSync(_png);
      }
      late AccountHelper net;
      await t.runAsync(() async {
        net = AccountHelper(discordService, link: () async => helper.lines, folder: dir.path);
        await net.start(AppState());
        await Future<void>.delayed(const Duration(milliseconds: 30));
        for (var i = 0; i < 40; i++) {
          helper.event(msg('t1', 'm$i', 'Line $i of the chat, long enough to be read', name: 'Jo', ts: 1763200000000 + i * 600000, media: [
            if (i == 36) {'pointer': pointer, 'mime': 'image/jpeg', 'name': 'photo-36.jpg', 'width': 1600, 'height': 1200, 'size': 400000},
          ]));
        }
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await pumpScreen(t, await loadSheet(t), InboxChatScreen(network: net, chatId: 't1'), AppState(), size: const Size(900, 832), platform: 'desktop');
      await _real(t, turns: 12);
      return (net: net, helper: helper, dir: dir);
    }

    testWidgets('refused by its network: at rest, in front and behind another window, and asked for no oftener', (t) async {
      final c = await chat(t, _Helper());
      expect(c.helper.downloads, greaterThan(0));
      expect(waiting, findsOneWidget, reason: 'its place is kept');
      _perf('pics21', 'times the picture was asked for by the time the chat had settled', c.helper.downloads, 'requests');
      final front = await _idle(t, 10);
      await _behind(t);
      final behind = await _idle(t, 4);
      await _behind(t, on: false);
      _perf('pics21', 'frames in 10 s, a picture that cannot be had in the chat on the screen', front.frames, 'frames');
      _perf('pics21', 'frames in 4 s, the same behind another window', behind.frames, 'frames');
      expect(front.frames, 0, reason: 'nothing is on its way, so nothing moves');
      expect(behind.frames, 0);
      final asked = c.helper.downloads;
      expect(asked, lessThanOrEqualTo(1), reason: 'asked for no oftener than it was');
      // A message more, and the picture's own changed: the rows drawn again ask again.
      await t.runAsync(() async {
        c.helper.event(msg('t1', 'm40', 'One more', name: 'Jo', ts: 1763200000000 + 41 * 600000));
        c.helper.event({'ev': 'reaction', 'chat': 't1', 'from': 'jo-1', 'target': 'm36', 'emoji': '👍'});
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await _real(t);
      expect(find.text('One more'), findsOneWidget);
      _perf('pics21', 'times it was asked for after two changes to the chat', c.helper.downloads, 'requests');
      expect(c.helper.downloads, inInclusiveRange(asked + 1, 2), reason: 'again as its row is drawn again, and no oftener than it was');
      expect(t.takeException(), isNull);
      await _away(t);
    });

    testWidgets('still on its way: the light goes on crossing it, and the picture takes its place', (t) async {
      final c = await chat(t, _Helper(holds: true));
      expect(c.helper.waiting, hasLength(1));
      expect(waiting, findsOneWidget);
      final coming = await _idle(t, 10);
      _perf('pics21', 'frames in 10 s, a picture still on its way', coming.frames, 'frames');
      expect(coming.frames, 625);
      c.helper.finish();
      await _until(t, () => drawn(c.dir).evaluate().isNotEmpty && waiting.evaluate().isEmpty);
      expect(drawn(c.dir), findsOneWidget);
      expect(waiting, findsNothing);
      await _idle(t, 1);
      expect((await _idle(t, 1)).frames, 0);
      expect(c.helper.downloads, 1, reason: 'asked for once, however often it was drawn meanwhile');
      await _away(t);
    });

    testWidgets('refused, and had when it is asked for again', (t) async {
      final c = await chat(t, _Helper());
      expect(waiting, findsOneWidget);
      c.helper.refuses = false;
      await t.runAsync(() async {
        c.helper.event({'ev': 'reaction', 'chat': 't1', 'from': 'jo-1', 'target': 'm36', 'emoji': '👍'});
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await _until(t, () => drawn(c.dir).evaluate().isNotEmpty && waiting.evaluate().isEmpty);
      expect(drawn(c.dir), findsOneWidget);
      expect(waiting, findsNothing);
      await _away(t);
    });

    testWidgets('on this device already as the app starts', (t) async {
      final c = await chat(t, _Helper(), here: true);
      final front = await _idle(t, 10);
      _perf('pics21', 'frames in 10 s after a restart, the picture already on this device', front.frames, 'frames');
      _perf('pics21', 'pictures shown for that one already on this device', drawn(c.dir).evaluate().length, 'pictures');
      expect(front.frames, 0);
      expect(drawn(c.dir), findsOneWidget);
      expect(c.helper.downloads, 0);
      await _away(t);
    });

    testWidgets('a sticker, the small picture of a video, and another file in the same place', (t) async {
      _countFrames(t);
      final dir = Directory.systemTemp.createTempSync('perf-pics2');
      addTearDown(() => dir.deleteSync(recursive: true));
      final first = File('${dir.path}/1.png')..writeAsBytesSync(_png), second = File('${dir.path}/2.png')..writeAsBytesSync(_png);
      final net = _Shelf();
      final shown = ValueNotifier(const InboxMedia(kind: 'sticker', fileId: 1, width: 300, height: 300));
      await pumpScreen(t, await loadSheet(t), Center(child: ValueListenableBuilder(
        valueListenable: shown,
        builder: (_, media, _) => InboxMediaView(network: net, media: media, ink: const Color(0xFF000000)),
      )), AppState(), size: const Size(900, 832), platform: 'desktop');
      Finder picture(File file) => find.byWidgetPredicate((w) => w is Image && w.image is ResizeImage && (w.image as ResizeImage).imageProvider == FileImage(file));
      Future<int> frames() async => (await _idle(t, 1)).frames;

      expect(net.asked.map((a) => a.$1), [1]);
      expect(await frames(), 63, reason: 'on its way');
      net.asked.last.$2.complete(null);
      await frames();
      expect(await frames(), 0, reason: 'not to be had');
      expect(waiting, findsOneWidget, reason: 'its place is kept');

      shown.value = const InboxMedia(kind: 'video', fileId: 2, thumbId: 3, width: 1600, height: 1200);
      expect(await frames(), 63);
      expect(net.asked.map((a) => a.$1), [1, 3]);
      net.asked.last.$2.complete(null);
      await frames();
      expect(await frames(), 0);

      // A photo, and another in its place before it has come: the first's answer is not the second's.
      shown.value = const InboxMedia(kind: 'photo', fileId: 4, width: 300, height: 300);
      await t.pump();
      shown.value = const InboxMedia(kind: 'photo', fileId: 5, width: 300, height: 300);
      await t.pump();
      expect(net.asked.map((a) => a.$1), [1, 3, 4, 5]);
      net.asked[2].$2.complete(first.path);
      await frames();
      expect(find.byType(Image), findsNothing);
      expect(await frames(), 63, reason: 'the second is still on its way');
      net.asked[3].$2.complete(second.path);
      await _until(t, () => waiting.evaluate().isEmpty);
      expect(picture(second), findsOneWidget);
      expect(waiting, findsNothing);
      // Its message says where it is now, and it is asked for no more.
      shown.value = InboxMedia(kind: 'photo', fileId: 5, width: 300, height: 300, path: second.path);
      await t.pump();
      expect(net.asked, hasLength(4));
      expect(picture(second), findsOneWidget);
      await _away(t);
    });

    test('in a chat linked from several: a text\'s picture is read once for all who ask, another network\'s asked of it', () async {
      const part = 987650056;
      final kept = Directory('${Directory.systemTemp.path}/ghost-text-files/$part');
      void clear() => kept.existsSync() ? kept.deleteSync(recursive: true) : null;
      clear();
      final readPart = MergedChats.readPart;
      ChatLinks.reset(AppState());
      MergedChats.reset();
      final net = _Shelf();
      net.held['t-kev'] = [InboxMessage(id: '1', text: '', date: DateTime.now(), mine: false, media: const [InboxMedia(kind: 'photo', fileId: 8)])];
      Inbox.instance = Inbox.of([net]);
      addTearDown(() {
        clear();
        MergedChats.readPart = readPart;
        Inbox.instance = null;
        ChatLinks.reset();
        MergedChats.reset();
      });
      ListPhone(const [])
        ..messages[7] = [
          {'id': 2, 'kind': 'mms', 'address': '@kevin', 'body': '', 'date': DateTime.now().millisecondsSinceEpoch, 'outgoing': false, 'parts': [{'id': part, 'type': 'image/jpeg', 'name': 'beach.jpg'}]},
        ]
        ..install();
      var reads = 0;
      Uint8List? answer;
      MergedChats.readPart = (id) async {
        reads++;
        return answer;
      };
      final merged = MergedChats.instance;
      final p = ChatLinks.instance.link('text:@kevin', 'telegram:t-kev');
      merged.noteTexts([Conversation.from(ListPhone.conversation(7, '@kevin', 'later', name: 'Kevin'))]);
      await merged.load(p);
      InboxMedia media({required bool text}) => merged.messagesOf(p).singleWhere((m) => (m.via != 'telegram') == text).media.single;

      final id = media(text: true).fileId;
      expect(await Future.wait([merged.bring(id)!, merged.bring(id)!]), [null, null], reason: 'both are told it can\'t be had');
      expect(reads, 1);
      answer = _png;
      final path = await merged.bring(id);
      expect(File(path!).readAsBytesSync(), _png);
      expect(media(text: true).path, path);
      expect(await merged.bring(id), path);
      expect(reads, 2);

      final coming = merged.bring(media(text: false).fileId)!;
      expect(net.asked.single.$1, 8);
      net.asked.single.$2.complete('/somewhere/8.jpg');
      expect(await coming, '/somewhere/8.jpg');
    });
  });

  // The free name effects and Crystal Valley artwork pause when the window loses focus.
  // The Stardust pass still uses its own clock while the window is visible (pics22).
  group('moving pieces in a window beside the one in use', () {
    Future<void> space(WidgetTester t, {required Cosmetics maya, Cosmetics riley = Cosmetics.none}) async {
      _countFrames(t);
      final h = await SpaceHarness.load(t);
      final room = h.room();
      await room.open();
      await room.greets(HangoutPerson('a', name: 'Maya Chen', cosmetics: maya));
      await room.greets(HangoutPerson('c', name: 'Riley', cosmetics: riley));
      await _put(t, h, GhostPage(title: '# Friday hang', body: HangoutChat(room: room)));
    }

    double shimmer(WidgetTester t) {
      final painted = find.ancestor(of: find.byKey(const ValueKey('name-shimmer')), matching: find.byType(CustomPaint)).first;
      return ((t.widget<CustomPaint>(painted).painter as dynamic).move as Animation<double>).value;
    }

    testWidgets('names in Rainbow and Shimmer', (t) async {
      await space(t, maya: const Cosmetics(name: 'rainbow'), riley: const Cosmetics(name: 'shimmer'));
      expect((await _idle(t, 1)).frames, inInclusiveRange(28, 34));
      await _behind(t);
      final held = shimmer(t);
      // Sample between whole four-second cycles so a running shimmer cannot look stationary.
      expect((await _idle(t, 3)).frames, 0);
      expect(shimmer(t), held);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await t.pump(const Duration(milliseconds: 100));
      expect((await _idle(t, 1)).frames, 0, reason: 'nothing is drawn for a window nobody can see');
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await _behind(t, on: false);
      final resumed = shimmer(t);
      expect((await _idle(t, 1)).frames, inInclusiveRange(28, 34));
      expect((shimmer(t) - resumed) % 1, closeTo(0.25, 0.02), reason: 'one turn in four seconds after regaining focus');
      await _away(t);
    });

    testWidgets('faces and nameplates in Crystal Valley', (t) async {
      await space(t, maya: const Cosmetics(decoration: 'crystal-valley', nameplate: 'crystal-valley'));
      /// Five seconds in twenty steps a second, the art's frames decoded between them.
      Future<int> five() async {
        final from = _frames;
        for (var i = 0; i < 100; i++) {
          await t.pump(const Duration(milliseconds: 50));
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 6)));
        }
        return _frames - from;
      }

      final art = find.byWidgetPredicate((w) => w is Image && '${w.image}'.contains('crystal-valley'));
      expect(art, findsWidgets);
      expect(await five(), greaterThan(30));
      await _behind(t);
      // A frame already being decoded can finish as the image listeners are muted.
      expect(await five(), lessThanOrEqualTo(1));
      expect(art, findsWidgets);
      await _behind(t, on: false);
      expect(await five(), greaterThan(30));
      await _away(t);
    });

    testWidgets('the Stardust pass', (t) async {
      _countFrames(t);
      final h = await SpaceHarness.load(t);
      await _put(t, h, const GhostPage(title: 'Friends', body: Center(child: SizedBox(width: 360, child: StardustPass(headline: 'Earn up to', reward: '100 Stardust', detail: 'For each friend')))));
      Animation<double> drift() => t.widgetList<StardustIcon>(find.byType(StardustIcon)).map((i) => i.drift).whereType<Animation<double>>().single;
      expect((await _idle(t, 1)).frames, inInclusiveRange(28, 34));
      await _behind(t);
      final held = drift().value;
      expect((await _idle(t, 4)).frames, inInclusiveRange(116, 134), reason: 'it goes on in a window that is in sight');
      expect((drift().value - held) % 1, closeTo(4 / 36, 0.01));
      await _behind(t, on: false);
      expect((await _idle(t, 1)).frames, inInclusiveRange(28, 34));
      await _away(t);
    });
  });

  testWidgets('an effect put on, changed, stilled and taken off, in the window in use and beside it', (t) async {
    _countFrames(t);
    final sheet = await loadSheet(t);
    Future<int> wear(String id, {bool still = false}) async {
      await t.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: GlacierTheme(
            sheet: sheet,
            attrs: ghostAttrs(AppState(), 'desktop'),
            child: Center(child: NameEffectText('Maya Chen', id: id, style: const TextStyle(fontSize: 14))),
          ),
        ),
      ));
      await _idle(t, .1);
      return (await _idle(t, 1)).frames;
    }

    expect(await wear(''), 0);
    await _behind(t);
    expect(await wear('rainbow'), 0, reason: 'an effect added without focus starts muted');
    await _behind(t, on: false);
    expect((await _idle(t, 1)).frames, inInclusiveRange(28, 34), reason: 'regaining focus starts the existing effect');
    expect(await wear('rainbow', still: true), 0);
    await _behind(t);
    await _behind(t, on: false);
    expect(await wear('rainbow', still: true), 0, reason: 'still under "Remove animations", back in front too');
    expect(await wear('shimmer'), inInclusiveRange(28, 34));
    expect(await wear(''), 0);
    await _behind(t);
    await _behind(t, on: false);
    expect(await wear(''), 0);
    expect(await wear('shimmer'), inInclusiveRange(28, 34));
    await t.pumpWidget(const SizedBox());
    await _behind(t);
    await _behind(t, on: false);
    expect(t.takeException(), isNull);
  });

  // pics23: a bar of unknown length was built anew at every tick, and in a space's chat, where it stands under a
  // LayoutBuilder, each build had the whole list laid out and its viewport painted.
  group('pics23: a file waiting for the relay in a space', () {
    testWidgets('its bar moves with nothing round it built, laid out or painted', (t) async {
      _countFrames(t);
      final h = await SpaceHarness.load(t);
      final room = h.room();
      await room.greets(const HangoutPerson('a', name: 'Maya Chen'));
      final now = DateTime.now();
      for (var i = 0; i < 20; i++) {
        await room.says(HangoutMessage(id: 'm$i', from: 'a', name: 'Maya Chen', text: 'Line $i, said a while ago', at: now.subtract(Duration(minutes: 60 - i)).millisecondsSinceEpoch));
      }
      room.outgoing.add(OutgoingMessage(
        id: 'out',
        text: 'The plan',
        files: [OutgoingFile(path: '/nowhere/plan.pdf', name: 'plan.pdf', size: 120000, mime: 'application/pdf')..waiting = 'the relay server is away'],
        at: now.millisecondsSinceEpoch,
      ));
      room.opened = true;
      await _put(t, h, GhostPage(title: '# Friday hang', body: HangoutChat(room: room)));
      expect(find.byType(GlacierProgressBar), findsOneWidget);
      // The day over the messages opens once, the first time it is seen (DayChapter).
      await _idle(t, 1);
      final i = await _idle(t, 10);
      _perf('pics23', 'frames in 10 s with a file waiting for the relay', i.frames, 'frames');
      _perf('pics23', 'widgets built in them', i.built, 'widgets');
      _perf('pics23', 'objects painted in them', i.painted, 'objects');
      // What the ticks lay out: the framework says each by name.
      final laid = <String>[];
      final print = debugPrint;
      debugPrint = (line, {wrapWidth}) => laid.add('$line');
      debugPrintLayouts = true;
      try {
        for (var i = 0; i < 20; i++) {
          await t.pump(const Duration(milliseconds: 16));
        }
      } finally {
        debugPrintLayouts = false;
        debugPrint = print;
      }
      final lists = laid.where((l) => RegExp(r'^Laying out .*Render\w*Viewport').hasMatch(l)).length;
      _perf('pics23', 'times the list was laid out in 20 frames', lists, 'times');
      expect(i.frames, 625, reason: 'it still moves at every frame');
      expect(i.built, 0);
      expect(i.painted, lessThanOrEqualTo(5 * 625), reason: 'the bar itself, five objects, at each frame');
      expect(lists, 0);
      expect(t.takeException(), isNull);
      room.outgoing.clear();
      await _away(t);
    });

    testWidgets('a bar told how far it is, and then not', (t) async {
      _countFrames(t);
      final sheet = await loadSheet(t);
      Future<int> told(double? value) async {
        await t.pumpWidget(Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(),
            child: GlacierTheme(
              sheet: sheet,
              attrs: ghostAttrs(AppState(), 'desktop'),
              child: Center(child: SizedBox(width: 163, child: GlacierProgressBar(value: value, ariaLabel: 'Sending'))),
            ),
          ),
        ));
        await _idle(t, 1);
        return (await _idle(t, 1)).frames;
      }

      final fill = find.descendant(of: find.byType(AnimatedFractionallySizedBox), matching: find.byType(DecoratedBox));
      expect(await told(null), 63);
      expect(await told(40), 0);
      expect(t.getSize(fill).width, closeTo(163 * .4, .01));
      expect(await told(60), 0);
      expect(t.getSize(fill).width, closeTo(163 * .6, .01));
      expect(await told(null), 63);
      expect(fill, findsNothing);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the bar is drawn as it was, pixel for pixel', (t) async {
      final sheet = await loadSheet(t);
      final now = GlobalKey(), was = GlobalKey();
      Future<Uint8List> shot(GlobalKey key) async {
        final box = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        return (await t.runAsync(() async {
          final image = await box.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
          image.dispose();
          return bytes!.buffer.asUint8List();
        }))!;
      }

      Widget framed(GlobalKey key, Widget bar) => RepaintBoundary(key: key, child: ColoredBox(color: const Color(0xFFF4F4F6), child: Padding(padding: const EdgeInsets.all(3), child: SizedBox(width: 163, child: bar))));
      var compared = 0, most = 0;
      for (final (name, direction, still) in [('left to right', TextDirection.ltr, false), ('right to left', TextDirection.rtl, false), ('reduced motion', TextDirection.ltr, true)]) {
        for (final (size, tone) in [(GlacierProgressBarSize.md, GlacierProgressBarTone.accent), (GlacierProgressBarSize.sm, GlacierProgressBarTone.danger)]) {
          await t.pumpWidget(Directionality(
            key: ValueKey((name, size)),
            textDirection: direction,
            child: MediaQuery(
              data: MediaQueryData(devicePixelRatio: 2, disableAnimations: still),
              child: GlacierTheme(
                sheet: sheet,
                attrs: ghostAttrs(AppState(), 'desktop'),
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    framed(now, GlacierProgressBar(size: size, tone: tone, ariaLabel: 'Sending')),
                    framed(was, _BarAsItWas(size: size, tone: tone)),
                  ]),
                ),
              ),
            ),
          ));
          final seen = <String>{};
          // The turn is 1.4 seconds: at its start, a quarter, a half and three quarters of the way, and once round again.
          for (final wait in [0, 350, 350, 350, 420]) {
            await t.pump(Duration(milliseconds: wait));
            final a = await shot(now), b = await shot(was);
            expect(a.length, b.length);
            for (var i = 0; i < a.length; i++) {
              most = math.max(most, (a[i] - b[i]).abs());
            }
            seen.add(base64Encode(a));
            compared++;
          }
          expect(seen.length, greaterThan(2), reason: '$name, $size: it moves, so the pictures compared differ');
        }
      }
      _perf('pics23', 'pictures of the bar compared with how it was drawn before', compared, 'pictures');
      _perf('pics23', 'most that any colour of any pixel in them differs, of 255', most, 'levels');
      expect(most, lessThanOrEqualTo(1));
      await t.pumpWidget(const SizedBox());
    });
  });

  // pics25, pics26: Send read every file that is no video whole into memory, whatever drew it, and it and every picture
  // attached stayed there until the app quit; so did the decoded pictures, whose place in the picture cache holds the
  // whole file.
  group('files attached to a direct message', () {
    const mb = 1024 * 1024;
    const maya = Person(address: '+15551230042', name: 'Maya Chen');

    /// A picture's file of [size] bytes: the fixture's, which reads as one whatever follows it.
    Uint8List picture(int size) => Uint8List(size)..setAll(0, _png);

    /// A file of [size] bytes that starts as [start] and is no picture.
    Uint8List other(int size, List<int> start) => Uint8List(size)
      ..fillRange(0, size, 0x55)
      ..setAll(0, start);

    late int files, bytes;

    /// The files held in memory now that were not as the test began.
    Future<({int files, int bytes})> held() async {
      final now = await Sms.instance.heldForTest();
      return (files: now.files - files, bytes: now.bytes - bytes);
    }

    Future<void> open(WidgetTester t, _Phone phone, {int thread = 9, Person who = maya}) async {
      phone.install(t);
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      final now = await Sms.instance.heldForTest();
      (files, bytes) = (now.files, now.bytes);
      await pumpScreen(t, await loadSheet(t), ThreadScreen(thread: thread, people: [who]), AppState(), size: const Size(900, 832), platform: 'desktop');
    }

    // Each file attached has one, whatever kind it is.
    final cross = find.byWidgetPredicate((w) => w is GlacierPressable && w.semanticLabel == 'Remove picture');

    Future<void> attach(WidgetTester t, _Phone phone, List<String> picks) async {
      phone.picks = picks;
      await t.tap(find.byKey(const ValueKey('composer-plus')));
      await _real(t);
      expect(cross, findsNWidgets(picks.length));
    }

    /// A message's photo area with a picture decoded in it.
    bool draws(WidgetTester t) => t.widgetList<RawImage>(find.descendant(of: find.byType(PhotoStack), matching: find.byType(RawImage))).any((i) => i.image != null);

    Future<void> send(WidgetTester t, String words) async {
      await t.showKeyboard(find.byType(EditableText));
      t.testTextInput.updateEditingValue(TextEditingValue(text: words, selection: TextSelection.collapsed(offset: words.length)));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('composer-send')));
      await _real(t);
    }

    /// The phone has the message sent last, with its own copies of the files.
    Future<void> confirm(WidgetTester t, _Phone phone, String words, List<String> paths) async {
      final id = phone.messages.length + 1;
      phone.messages.insert(0, {
        'id': id, 'kind': 'mms', 'address': maya.address, 'body': words, 'date': DateTime.now().millisecondsSinceEpoch, //
        'outgoing': true, 'state': 'sent', 'read': true, 'thread': 9,
        'parts': [for (final (i, p) in paths.indexed) {'id': id * 100 + i, 'type': 'image/jpeg', 'name': p.split('/').last}],
      });
      Sms.instance.changes.add(9);
      await _real(t);
    }

    /// The pictures drawn now from files held whole, by their places in the picture cache.
    Future<Set<Object>> keys(WidgetTester t) async => {
          for (final image in t.widgetList<Image>(find.byType(Image)))
            if (image.image case final ResizeImage sized when sized.imageProvider is MemoryImage) await sized.obtainKey(ImageConfiguration.empty),
        };

    int cached(Set<Object> keys) => keys.where(PaintingBinding.instance.imageCache.containsKey).length;

    testWidgets('pics26: a PDF, a disk image and a photo sent together', (t) async {
      const paths = ['/files/report.pdf', '/files/disk.dmg', '/files/photo.jpg'];
      final phone = _Phone({
        paths[0]: other(5 * mb, ascii.encode('%PDF-1.7')),
        paths[1]: other(5 * mb, const [0x78, 0x01, 0x73, 0x0d]),
        paths[2]: picture(5 * mb),
      });
      await open(t, phone);
      await attach(t, phone, paths);
      expect(phone.read, [(paths[2], 5 * mb)], reason: 'the tiles read the picture alone');
      await send(t, 'All three');
      expect(phone.sent, [paths]);
      // As each is drawn while it is on its way: the PDF a file's row, the other two a stack, the disk image first and
      // drawn as its file.
      final pills = find.byType(TextAttachmentPill);
      await _until(t, () => pills.evaluate().length == 2);
      expect(find.descendant(of: pills, matching: find.text('report.pdf')), findsOneWidget);
      expect(find.descendant(of: pills, matching: find.text('disk.dmg')), findsOneWidget);
      expect(find.text('1 / 2'), findsOneWidget);
      final whole = phone.read.where((r) => r.$2 == 5 * mb).length, total = phone.read.fold<int>(0, (n, r) => n + r.$2), sent = await held();
      _perf('pics26', 'files read whole to send a PDF, a disk image and a photo', whole, 'files');
      _perf('pics26', 'bytes read to send them, 5 MB each', total, 'bytes');
      _perf('pics26', 'bytes held in memory once they are sent, before the message is confirmed', sent.bytes, 'bytes');
      expect(whole, 1, reason: 'the photo, for its tile');
      expect(total, 5 * mb + 64, reason: 'and the start of the disk image, whose row asks whether it is a picture');
      expect(sent.bytes, 5 * mb + 64);
      // The disk image's row still has the whole file to give.
      final row = t.widgetList<TextAttachmentPill>(pills).map((p) => p.attachment).singleWhere((a) => a.name == 'disk.dmg');
      expect((await Sms.instance.part(row.id))?.length, 5 * mb);
      await confirm(t, phone, 'All three', paths);
      expect(pills, findsNothing, reason: 'the phone has it: the row drawn meanwhile is gone');
      final after = await held();
      _perf('pics26', 'files still held once the message is confirmed', after.files, 'files');
      _perf('pics26', 'bytes still held once the message is confirmed', after.bytes, 'bytes');
      expect(after, (files: 0, bytes: 0));
      expect(t.takeException(), isNull);
      await _away(t);
    });

    testWidgets('pics26: such a row opens and saves the whole file', (t) async {
      final saves = ChatSaves()..install();
      const path = '/files/tools.dmg';
      final phone = _Phone({path: other(3 * mb, const [0x78, 0x01, 0x73, 0x0d])});
      await open(t, phone);
      await attach(t, phone, const [path]);
      await send(t, 'The disk');
      final pill = find.byType(TextAttachmentPill);
      await _until(t, () => pill.evaluate().isNotEmpty);
      // The menu of the picture it is not, round its own.
      final round = t.widgetList<GestureDetector>(find.ancestor(of: pill, matching: find.byWidgetPredicate((w) => w is GestureDetector && w.onSecondaryTap != null))).first;
      round.onSecondaryTap!();
      await settle(t);
      await t.tap(find.byKey(const ValueKey('choice-Open')));
      await _real(t);
      expect(t.widget<PictureOverlay>(find.byType(PictureOverlay)).bytes?.length, 3 * mb);
      Navigator.of(t.element(find.byType(PictureOverlay)), rootNavigator: true).pop();
      await settle(t);
      expect(find.byType(PictureOverlay), findsNothing);
      round.onSecondaryTap!();
      await settle(t);
      await t.tap(find.byKey(const ValueKey('choice-Save image')));
      final said = find.textContaining('Saved to');
      await _until(t, () => saves.files.isNotEmpty && said.evaluate().isNotEmpty);
      expect(saves.files.single.lengthSync(), 3 * mb, reason: 'the whole file, not the start it was drawn from');
      saves.files.single.deleteSync();
      // And its own.
      await t.tap(pill);
      await settle(t);
      await t.tap(find.byKey(const ValueKey('choice-Save')));
      await _until(t, () => saves.files.isNotEmpty);
      expect(said, findsWidgets);
      expect(saves.files.single.path, endsWith('/tools.dmg'));
      expect(saves.files.single.lengthSync(), 3 * mb);
      await _away(t);
    });

    testWidgets('pics26: a picture whose name does not say so is drawn while it is sent', (t) async {
      for (final path in const ['/files/no-ending', '/files/really-a-picture.rar']) {
        final phone = _Phone({path: picture(mb)});
        await open(t, phone);
        await attach(t, phone, [path]);
        await send(t, 'Look');
        await _until(t, () => draws(t));
        expect(draws(t), isTrue, reason: path);
        expect(find.byType(TextAttachmentPill), findsNothing, reason: path);
        await _away(t);
      }
    });

    testWidgets('pics25: two messages of five pictures, sent and confirmed', (t) async {
      final paths = [for (var i = 0; i < 10; i++) '/pictures/$i.jpg'];
      final phone = _Phone({for (final p in paths) p: picture(mb)});
      // A contact's face is asked for the same way and is no part of this: it stays.
      phone.install(t);
      final face = Sms.instance.photo('content://contacts/7');
      await t.pump();
      await open(t, phone);
      final drawn = <Object>{};
      for (final (n, some) in [paths.sublist(0, 5), paths.sublist(5)].indexed) {
        await attach(t, phone, some);
        drawn.addAll(await keys(t));
        final asked = phone.read.length;
        await t.showKeyboard(find.byType(EditableText));
        for (var i = 1; i <= 20; i++) {
          t.testTextInput.updateEditingValue(TextEditingValue(text: 'x' * i, selection: TextSelection.collapsed(offset: i)));
          await t.pump();
        }
        expect(phone.read.length, asked, reason: 'the words are written over the same pictures, read once');
        await send(t, 'Five of them, $n');
        await _until(t, () => draws(t));
        expect(phone.read.length, asked, reason: 'and the message on its way draws the same ones');
        expect(draws(t), isTrue);
        drawn.addAll(await keys(t));
        await confirm(t, phone, 'Five of them, $n', some);
      }
      expect(phone.read.where((r) => r.$1.startsWith('/')), hasLength(10));
      final after = await held();
      _perf('pics25', 'whole pictures still held after two messages of five were sent and confirmed', after.files, 'files');
      _perf('pics25', 'bytes still held after them, 1 MB each', after.bytes, 'bytes');
      _perf('pics25', 'decoded pictures of theirs still in the picture cache, each holding its whole file', cached(drawn), 'pictures');
      expect(after, (files: 0, bytes: 0));
      expect(drawn, hasLength(greaterThanOrEqualTo(12)), reason: 'the ten tiles, and what the two messages showed');
      expect(cached(drawn), 0);
      expect(identical(Sms.instance.photo('content://contacts/7'), face), isTrue);
      expect(phone.read.where((r) => r.$1 == 'content://contacts/7'), hasLength(1));
      expect(t.takeException(), isNull);
      await _away(t);
    });

    testWidgets('pics25: removed again, left behind in a closed chat, or sent to a group on Google Messages', (t) async {
      final paths = [for (var i = 0; i < 6; i++) '/pictures/left-$i.jpg'];
      final phone = _Phone({for (final p in paths) p: picture(mb)});
      await open(t, phone);
      await attach(t, phone, paths.sublist(5));
      await t.tap(cross);
      await _real(t);
      expect(cross, findsNothing);
      final removed = await held();
      _perf('pics25', 'whole pictures held after one was attached and removed', removed.files, 'files');
      expect(removed.files, 0);

      await open(t, phone);
      await attach(t, phone, paths.sublist(0, 5));
      await _away(t);
      final closed = await held();
      _perf('pics25', 'whole pictures held after a chat was closed with five attached', closed.files, 'files');
      expect(closed.files, 0);

      phone.files.addAll({'/pictures/group-1.jpg': picture(mb), '/pictures/group-2.jpg': picture(mb)});
      await open(t, phone, thread: -42, who: const Person(address: '+15551230042', name: 'Maya', gmGroup: 'chosen'));
      await attach(t, phone, const ['/pictures/group-1.jpg', '/pictures/group-2.jpg']);
      await send(t, 'To the group');
      expect(phone.sent.last, ['/pictures/group-1.jpg', '/pictures/group-2.jpg']);
      expect(cross, findsNothing);
      final group = await held();
      _perf('pics25', 'whole pictures held after two were sent to a group on Google Messages', group.files, 'files');
      expect(group.files, 0);
      await _away(t);
    });

    testWidgets('pics25: a picture that cannot be read, attached and removed', (t) async {
      final phone = _Phone({'/pictures/gone.jpg': picture(mb)})..unreadable.add('/pictures/gone.jpg');
      await open(t, phone);
      await attach(t, phone, const ['/pictures/gone.jpg']);
      await t.tap(cross);
      await _real(t);
      expect(cross, findsNothing);
      expect((await held()).files, 0);
      expect(t.takeException(), isNull);
      await _away(t);
    });

    testWidgets('pics25: one picture attached twice, and a chat closed while its message is on its way', (t) async {
      final phone = _Phone({'/pictures/twice.jpg': picture(mb), '/pictures/going.jpg': picture(mb)});
      await open(t, phone);
      await attach(t, phone, const ['/pictures/twice.jpg', '/pictures/twice.jpg']);
      await t.tap(cross.first);
      await _real(t);
      expect(cross, findsOneWidget);
      expect((await held()).files, 1, reason: 'the other tile shows it');
      expect(phone.read, hasLength(1));
      await t.tap(cross);
      await _real(t);
      expect((await held()).files, 0);

      await attach(t, phone, const ['/pictures/going.jpg']);
      phone.holding = Completer<void>();
      await send(t, 'On its way');
      expect(draws(t), isTrue);
      expect((await held()).files, 1);
      await _away(t);
      phone.holding!.complete();
      await t.pump();
      expect(phone.sent, [const ['/pictures/going.jpg']]);
      expect((await held()).files, 0);
      expect(t.takeException(), isNull);
    });

    testWidgets('pics25: a picture on its way to one person, and over the composer to the next', (t) async {
      const path = '/pictures/both.jpg';
      final phone = _Phone({path: picture(mb)})..holding = Completer<void>();
      await open(t, phone);
      final before = (files: files, bytes: bytes);
      await attach(t, phone, const [path]);
      await send(t, 'To Maya');
      await _away(t);
      await open(t, phone, thread: 10, who: const Person(address: '+15551230043', name: 'Jo Park'));
      await attach(t, phone, const [path]);
      final tile = find.byWidgetPredicate((w) => w is Image && w.width == 72);
      expect(tile, findsOneWidget);
      phone.holding!.complete();
      await t.pump();
      expect(phone.sent, [const [path]]);
      await t.showKeyboard(find.byType(EditableText));
      t.testTextInput.updateEditingValue(const TextEditingValue(text: 'To Jo', selection: TextSelection.collapsed(offset: 5)));
      await t.pump();
      expect(tile, findsOneWidget, reason: 'the first message gone takes nothing from under the second');
      expect(phone.read, hasLength(1));
      await t.tap(cross);
      await _real(t);
      expect(await Sms.instance.heldForTest(), before);
      expect(t.takeException(), isNull);
      await _away(t);
    });

    testWidgets('a file on its way: what the composer read of it, or read as it is asked for, until its row goes', (t) async {
      final phone = _Phone({'/a.jpg': picture(5000), '/b.dmg': other(5000, const [0x78, 0x01]), '/c.rar': picture(5000)})..install(t);
      final sms = Sms.instance;
      final before = await sms.heldForTest();
      // The composer's own reading, which is the row's however soon the composer lets go of it.
      final read = sms.photo('/a.jpg');
      sms.holdDraft(-1, '/a.jpg');
      expect(identical(sms.dropPhoto('/a.jpg'), read), isTrue);
      expect(identical(sms.partToDraw(-1), read), isTrue);
      expect(identical(sms.part(-1), read), isTrue);
      expect((await read)?.length, 5000);
      expect(sms.drewStart(-1), isFalse);
      // No picture by its name: nothing of it until it is drawn, then its start alone, and all of it where it is asked for.
      sms.holdDraft(-2, '/b.dmg', notPicture: true);
      expect(phone.read, [('/a.jpg', 5000)]);
      expect((await sms.partToDraw(-2))?.length, 64);
      expect(sms.drewStart(-2), isTrue);
      expect((await sms.part(-2))?.length, 5000);
      expect((await sms.partToDraw(-2))?.length, 64);
      expect(phone.read.skip(1), [('/b.dmg', 64), ('/b.dmg', 5000)]);
      // A picture whose name says otherwise: all of it.
      sms.holdDraft(-3, '/c.rar', notPicture: true);
      final whole = await sms.partToDraw(-3);
      expect(whole?.length, 5000);
      expect(identical(whole, await sms.part(-3)), isTrue);
      expect(phone.read.skip(3), [('/c.rar', 64), ('/c.rar', 5000)]);
      // Pushed out by forty others, it is read again from where it is.
      for (var i = 1; i <= 40; i++) {
        sms.holdPart(-100 - i, Future.value(Uint8List(1)));
        await sms.part(-100 - i);
      }
      expect((await sms.part(-1))?.length, 5000);
      for (var i = 1; i <= 40; i++) {
        await sms.dropPart(-100 - i);
      }
      expect(await sms.dropPart(-1), isNotNull);
      expect((await sms.dropPart(-2))?.length, 64, reason: 'what its row was drawn from');
      expect(identical(await sms.dropPart(-3), whole), isTrue);
      expect(await sms.heldForTest(), before);
      // A menu that was open on the row as it went still has the whole file to give.
      expect(sms.drewStart(-2), isTrue);
      expect((await sms.part(-2))?.length, 5000);
      await sms.dropPart(-2);
      expect(await sms.heldForTest(), before);
    });

    test('pics26: a picture is known by how its file starts', () {
      bool begins(List<int> start) => Sms.beginsPicture(Uint8List.fromList([...start, for (var i = 0; i < 40; i++) 0x55]));
      for (final start in [
        _png.sublist(0, 24), const [0xFF, 0xD8, 0xFF, 0xE0], ascii.encode('GIF89a'), ascii.encode('RIFF1234WEBP'), ascii.encode('BM'), //
        const [0, 0, 1, 0, 1, 0], const [0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63], const [0x49, 0x49, 0x2A, 0], const [0x4D, 0x4D, 0, 0x2A],
      ]) {
        expect(begins(start), isTrue, reason: '$start');
      }
      for (final start in [
        ascii.encode('PK\x03\x04'), ascii.encode('Rar!'), ascii.encode('7z'), ascii.encode('xar!'), ascii.encode('BZh9'), ascii.encode('MThd'), ascii.encode('{\\rtf1'), ascii.encode('RIFF1234WAVE'), //
        const [0x1F, 0x8B, 8], const [0x78, 0x01, 0x73], const [0xFD, 0x37, 0x7A], List.filled(20, 0),
      ]) {
        expect(begins(start), isFalse, reason: '$start');
      }
      expect(Sms.beginsPicture(Uint8List(0)), isFalse);
      expect(Sms.beginsPicture(Uint8List.fromList(const [0xFF])), isFalse);
    });

    test('pics26: a computer answers the start of a file alone, where no more is asked for', () async {
      final dir = Directory.systemTemp.createTempSync('perf-pics2');
      addTearDown(() => dir.deleteSync(recursive: true));
      final long = File('${dir.path}/disk.dmg')..writeAsBytesSync([for (var i = 0; i < 1000; i++) i % 251]);
      final short = File('${dir.path}/note.log')..writeAsBytesSync(const [1, 2, 3]), empty = File('${dir.path}/nothing.log')..createSync();
      for (final SmsCalls calls in [
        StandaloneCalls(dir, keychain: false),
        LinkCalls(PhoneLink(store: _NoPhone(), name: 'A Mac', app: '0.13.63'), DeskStore(dir, keychain: false)),
      ]) {
        Future<Uint8List?> photo(File file, [int? head]) => calls.invokeMethod<Uint8List>('photo', {'uri': file.path, 'head': ?head});
        expect(await photo(long), long.readAsBytesSync());
        expect(await photo(long, 64), long.readAsBytesSync().sublist(0, 64));
        expect(await photo(short, 64), const [1, 2, 3]);
        expect(await photo(empty, 64), isEmpty);
        expect(await photo(File('${dir.path}/gone.dmg'), 64), isNull);
      }
    });

    testWidgets('pics25: a send that fails puts the pictures back, read no more than they were', (t) async {
      final paths = [for (var i = 0; i < 3; i++) '/pictures/back-$i.jpg'];
      final phone = _Phone({for (final p in paths) p: picture(mb)})..refuses = true;
      await open(t, phone);
      await attach(t, phone, paths);
      await send(t, 'These');
      expect(phone.sent, isEmpty);
      expect(t.widget<EditableText>(find.byType(EditableText)).controller.text, 'These');
      expect(cross, findsNWidgets(3));
      expect(find.byType(PhotoStack), findsNothing);
      expect(phone.read, hasLength(3));
      expect((await held()).files, 3, reason: 'they are on the screen');
      await _away(t);
    });
  });
}

/// A computer paired with no phone.
class _NoPhone implements LinkStore {
  @override
  Future<PairedPhone?> load() async => null;
  @override
  Future<void> save(PairedPhone phone) async {}
  @override
  Future<void> clear() async {}
}

/// A network asked for files one at a time, each answered as the test says, with the messages [held] in its chats.
class _Shelf extends InboxNetwork {
  final asked = <(int, Completer<String?>)>[];
  final held = <String, List<InboxMessage>>{};

  @override
  Future<String?>? bring(int fileId) {
    asked.add((fileId, Completer<String?>()));
    return asked.last.$2.future;
  }

  @override
  String get id => 'telegram';
  @override
  String get name => 'Telegram';
  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => '@matt';
  @override
  List<InboxChat> get chats => [for (final id in held.keys) InboxChat(network: 'telegram', id: id, title: 'Kevin', date: DateTime.now())];
  @override
  List<InboxMessage> messagesOf(String chatId) => held[chatId] ?? const [];
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
}

/// A helper asked for one picture: refused, or ([holds]) kept waiting until [finish].
class _Helper extends FakeHelper {
  _Helper({this.holds = false}) {
    linked = true;
    answer = (r) {
      if (r['op'] != 'download') return null;
      if (refuses) throw StateError('403: this file is no longer there');
      File('${r['path']}').writeAsBytesSync(_png);
      return null;
    };
  }

  final bool holds;
  bool refuses = true;
  final waiting = <Map<String, Object?>>[];

  int get downloads => asked.where((r) => r['op'] == 'download').length;

  @override
  void say(Map<String, Object?> line) {
    if (!holds || line['op'] != 'download') return super.say(line);
    asked.add(line);
    waiting.add(line);
  }

  void finish() {
    for (final line in waiting) {
      File('${line['path']}').writeAsBytesSync(_png);
      event({'id': line['id'], 'ok': true, 'result': null});
    }
    waiting.clear();
  }
}

/// A device with [files] on it, answering at the channel the app asks; what was read of each is kept in [read], as
/// where it is and how many bytes were answered.
class _Phone {
  _Phone(this.files);
  final Map<String, Uint8List> files;
  List<String> picks = const [];
  final messages = <Map<String, Object?>>[];
  final read = <(String, int)>[];
  final sent = <List<String>>[];
  bool refuses = false;

  /// The files that are there and cannot be read.
  final unreadable = <String>{};

  /// A send waits for this, where there is one.
  Completer<void>? holding;

  void install(WidgetTester t) {
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      final a = (call.arguments as Map?) ?? const {};
      switch (call.method) {
        case 'pickImages':
          return picks;
        case 'photo':
          if (unreadable.contains(a['uri'])) throw PlatformException(code: 'photo', message: 'It is gone');
          final whole = files[a['uri']] ?? Uint8List.fromList(const [1, 2, 3]);
          // Its first bytes, where no more is asked for, as the app's own answers (lib/standalone/standalone.dart).
          final head = (a['head'] as num?)?.toInt();
          final answer = head == null ? whole : Uint8List.sublistView(whole, 0, math.min(head, whole.length));
          read.add((a['uri'] as String, answer.length));
          return answer;
        case 'status':
          return const {'isDefault': false, 'contacts': true, 'notifications': true, 'phone': true};
        case 'messages':
          return messages;
        case 'send' || 'sendGmGroup':
          await holding?.future;
          if (refuses) throw PlatformException(code: 'send', message: 'no');
          sent.add([for (final f in a['attachments'] as List) '$f']);
          return a['thread'];
        case 'e2e':
          return {'address': a['address'], 'state': 'none', 'verified': false, 'changed': false};
        case 'prefs':
          return <String, String>{};
        case 'ghostPeers' || 'netSmsAvailable':
          return false;
        default:
          return null;
      }
    });
  }
}

/// The bar of unknown length as it was drawn before pics23, a widget built at every tick
/// (packages/glacier/lib/src/components/progress_bar.dart at 485fe5ef3): kept here to be compared with.
class _BarAsItWas extends StatefulWidget {
  const _BarAsItWas({required this.size, required this.tone});
  final GlacierProgressBarSize size;
  final GlacierProgressBarTone tone;

  @override
  State<_BarAsItWas> createState() => _BarAsItWasState();
}

class _BarAsItWasState extends State<_BarAsItWas> with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void initState() {
    super.initState();
    _loop;
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = GlacierTheme.of(context);
    final radius = BorderRadius.circular(t.radius('full'));
    final color = t.color(widget.tone == GlacierProgressBarTone.danger ? 'glacier-danger-solid' : 'glacier-accent-solid');
    final Widget fill;
    if (t.reducedMotion) {
      final ease = evalCurve('ease-in-out');
      fill = AnimatedBuilder(
        animation: _loop,
        builder: (context, child) {
          final there = _loop.value < 0.5 ? _loop.value * 2 : (1 - _loop.value) * 2;
          final opacity = 0.3 + 0.4 * ease.transform(there);
          return SizedBox.expand(
            child: DecoratedBox(decoration: BoxDecoration(color: color.withValues(alpha: color.a * opacity), borderRadius: radius)),
          );
        },
      );
    } else {
      final ease = t.curve('glacier-ease-in-out');
      final rtl = Directionality.maybeOf(context) == TextDirection.rtl;
      fill = FractionallySizedBox(
        alignment: AlignmentDirectional.centerStart,
        widthFactor: 0.4,
        heightFactor: 1,
        child: AnimatedBuilder(
          animation: _loop,
          builder: (context, child) {
            final start = -0.4 + 1.4 * ease.transform(_loop.value);
            return FractionalTranslation(translation: Offset((rtl ? -1 : 1) * start / 0.4, 0), child: child);
          },
          child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: radius)),
        ),
      );
    }
    return Container(
      width: double.infinity,
      height: t.lenOf(widget.size == GlacierProgressBarSize.sm ? '0.375rem' : '0.625rem'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: t.color('glacier-segment-track'), borderRadius: radius),
      child: fill,
    );
  }
}
