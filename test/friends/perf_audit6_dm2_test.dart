// The sixth front-end performance audit, second pass, batch "dm2": a direct message's page. The cards of files a friend
// sends, upright pictures, the replies the device's model suggests, and the composer under them.
//
// Each measurement prints one line, `PERF|<finding>|<what was counted>|<number>|<unit>`. Every number is a count of
// what was made, read, asked for or drawn; none is a timing.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderImage, RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart' show Qwen;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/file_card.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/kit/picture_decode.dart' show fittedPicture;
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:ghost_messaging/plugins/conversation.dart' show PluginThread;
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/replies.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/tldr/tldr.dart' show TldrDay;
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/common/skeleton.dart';
import 'package:ghost_messaging/ui/chat/composer_box.dart';
import 'package:ghost_messaging/ui/inbox/inbox_cards.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/people/photo_stack.dart';
import 'package:ghost_messaging/ui/spaces/space_chat_files.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/ui/calls/voice.dart';
import 'package:ghost_messaging/files/chat_uploads.dart' show OutgoingFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show TokenSheet;
import 'package:image/image.dart' as img;

import '../support/list_harness.dart';

void _perf(String id, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$id|$what|$number|$unit');
}

/// A friend by username, and somebody by number.
const _maya = Person(address: '@maya', name: 'Maya'), _number = Person(address: '+15550100199', name: 'Maya Chen');

Map<String, Object?> _line(String body, {required int id, required String from, bool mine = false, DateTime? at, List<Map<String, Object?>>? parts}) => {
      'thread': 9, 'id': id, 'date': (at ?? DateTime(2026, 7, 2, 8, id)).millisecondsSinceEpoch, 'kind': parts == null ? 'sms' : 'mms', //
      'body': body, 'outgoing': mine, 'read': true, 'state': 'sent', 'address': from, 'parts': ?parts,
    };

/// A phone's texts, made up: one conversation's, newest first, each change of them told as Android tells of one.
class _Phone {
  final messages = <Map<String, Object?>>[];

  /// What the first reading of them waits for, where it is held.
  Completer<void>? reading;

  void install() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      switch (call.method) {
        case 'status':
          return const {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true};
        case 'messages':
          final wait = reading;
          reading = null;
          await wait?.future;
          return [...messages];
        case 'e2e':
          return {'address': (call.arguments as Map)['address'], 'state': 'none', 'verified': false, 'changed': false};
        case 'mmsStatus' || 'prefs':
          return const <String, String>{};
        case 'ghostPeers' || 'netSmsAvailable':
          return false;
        case 'voiceStart':
          return const {'ok': true, 'seconds': 30};
      }
      return null;
    });
  }

  /// A message of theirs comes.
  void arrives(String body, Person from) {
    messages.insert(0, _line(body, id: messages.length + 1, from: from.address, at: DateTime.now()));
    Sms.instance.changes.add(9);
  }
}

class _NoPort extends Fake implements FriendsPort {}

/// Friends with no route behind them.
class _Friends extends Friends {
  _Friends() : super(_NoPort());
  @override
  bool get available => false;
  @override
  Future<void> look() async {}
  @override
  Future<void> sendTyping(String address, bool on) async {}
}

Future<void> _open(WidgetTester t, _Phone phone, Person who, {bool transcript = false, Size size = const Size(460, 992), String platform = 'mobile'}) async {
  Friends.instance = _Friends();
  addTearDown(() => Friends.instance = null);
  phone.install();
  final sheet = await loadSheet(t);
  final tokens = transcript ? TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]) : sheet;
  await pumpScreen(t, tokens, ThreadScreen(thread: 9, people: [who]), AppState(), size: size, platform: platform);
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 6));
}

/// Real time for pictures to be read and unpacked in, a frame at a time, until [done].
Future<void> _until(WidgetTester t, bool Function() done, String what) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 16));
  }
  expect(done(), isTrue, reason: 'waited five seconds for $what');
}

/// Frames, and no real time, until [words] are drawn: what is unpacked meanwhile is not there yet.
Future<void> _said(WidgetTester t, String words) async {
  final said = find.textContaining(words, findRichText: true);
  for (var i = 0; i < 40 && said.evaluate().isEmpty; i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
  expect(said, findsWidgets);
}

final _flats = <(int, int, int), Uint8List>{};

/// A PNG of one flat colour, [shade] of it.
Uint8List _flat(int w, int h, [int shade = 0]) => _flats[(w, h, shade)] ??= () {
      final im = img.Image(width: w, height: h);
      img.fill(im, color: img.ColorRgb8(0x33, 0x66 + shade * 20, 0x99));
      return img.encodePng(im, level: 1);
    }();

void main() {
  // --- dm21 and dm22, one fault read twice: the card of files a friend sent was read from its words again at every
  // build of the page, and its small pictures were new pictures each time.
  group('dm21, dm22: files a friend sent, as their chat is drawn again', () {
    /// A file as such a card has it, larger than is brought down as it is drawn: its small picture is what is shown.
    SpaceFile file(String name, int n) => SpaceFile(
        id: n.toRadixString(16).padLeft(32, '0'), name: name, size: autoFetchMost + 1, mime: '', sha: 'cd' * 32, key: Uint8List(32), prefix: Uint8List(8), //
        by: 'me', byName: 'Maya', at: 1795000000000, width: 1600, height: 1200, thumb: _flat(160, 120, n));
    String card(List<SpaceFile> files) => FileCard(seed: 'e1' * 32, files: files).words;

    final row = find.byType(SpaceChatFiles);
    final grey = find.descendant(of: row, matching: find.byType(SkeletonPicture));
    final drawn = find.descendant(of: row, matching: find.byType(RawImage));
    bool there() => drawn.evaluate().isNotEmpty && grey.evaluate().isEmpty;

    for (final (look, transcript) in [('bubbles', false), ('a transcript', true)]) {
      testWidgets('a video, ten messages arriving under it, in $look', (t) async {
        final phone = _Phone()..messages.add(_line(card([file('walk.mp4', 1)]), id: 1, from: _maya.address));
        await _open(t, phone, _maya, transcript: transcript);
        await _until(t, there, 'the video\'s picture');
        final cache = PaintingBinding.instance.imageCache;
        final cached = cache.currentSize, read = FileCard.reads;
        var went = 0;
        for (var n = 1; n <= 10; n++) {
          phone.arrives('Text $n', _maya);
          await _said(t, 'Text $n');
          went += grey.evaluate().length;
          await _until(t, there, 'the video\'s picture again');
        }
        _perf('dm21', 'times a video\'s picture in a chat went grey as ten messages arrived, in $look', went, 'times');
        _perf('dm21', 'pictures it was unpacked to anew meanwhile, each kept in the picture cache, in $look', cache.currentSize - cached, 'pictures');
        _perf('dm22', 'times its card was read from its words meanwhile, in $look', FileCard.reads - read, 'times');
        expect(went, 0, reason: 'it is the picture it was');
        expect(cache.currentSize, cached);
        expect(FileCard.reads, read);
        await _close(t);
      });

      testWidgets('an album, a message arriving under it, in $look', (t) async {
        final phone = _Phone()..messages.add(_line(card([for (var n = 1; n <= 3; n++) file('photo $n.jpg', n)]), id: 1, from: _maya.address));
        await _open(t, phone, _maya, transcript: transcript);
        await _until(t, there, 'the album');
        // The sheets behind the front one.
        List<ImageProvider> sheets() => [
              for (final box in t.widgetList<DecoratedBox>(find.descendant(of: find.byType(PhotoStack), matching: find.byType(DecoratedBox))))
                if (box.decoration case BoxDecoration(image: DecorationImage(:final image))) image,
            ];
        final before = sheets(), read = FileCard.reads;
        expect(before, hasLength(2));
        phone.arrives('One more', _maya);
        await _said(t, 'One more');
        final now = sheets();
        expect(now, hasLength(2));
        _perf('dm22', 'sheets behind an album dropped, to be unpacked anew, as a message arrived, in $look', [for (final (i, s) in now.indexed) if (s != before[i]) s].length, 'sheets');
        _perf('dm22', 'times its front picture went grey as it did, in $look', grey.evaluate().length, 'times');
        _perf('dm22', 'times its card was read from its words as it did, in $look', FileCard.reads - read, 'times');
        expect(now, before, reason: 'the very pictures they were');
        expect(grey, findsNothing);
        expect(FileCard.reads, read);
        await _close(t);
      });
    }

    testWidgets('a card that changes is drawn as it is in the same frame, and one is read anew in a chat opened again', (t) async {
      final phone = _Phone()..messages.add(_line(card([file('walk.mp4', 1)]), id: 1, from: _maya.address));
      await _open(t, phone, _maya);
      SpaceFile shown() => t.widget<SpaceChatFiles>(row).message.files.single;
      // The card's message is changed, and another arrives with it: both are in the frame the other is first in.
      Future<void> becomes(Map<String, Object?> what, String words) async {
        phone.messages.last.addAll(what);
        phone.arrives(words, _maya);
        await _said(t, words);
      }

      expect((shown().name, shown().by), ('walk.mp4', '@maya'));
      final small = shown().thumb;
      await becomes(const {}, 'Nothing of it changed');
      expect(shown().thumb, same(small));
      await becomes({'body': card([file('run.mp4', 2)])}, 'Other words');
      expect(shown().name, 'run.mp4');
      expect(shown().thumb, _flat(160, 120, 2));
      final at = DateTime(2026, 7, 1, 9).millisecondsSinceEpoch;
      await becomes({'date': at}, 'Another time');
      expect(shown().at, at);
      await becomes({'outgoing': true}, 'Another sender');
      expect(shown().by, 'me');
      await becomes({'body': '📎 only words'}, 'No card');
      expect(row, findsNothing);
      await becomes({'body': card([file('back.mp4', 3)])}, 'A card again');
      expect(shown().name, 'back.mp4');
      await _close(t);
      final read = FileCard.reads;
      await _open(t, phone, _maya);
      expect(shown().name, 'back.mp4');
      expect(FileCard.reads, greaterThan(read), reason: 'the page kept nothing of it: it has the files\' keys');
      await _close(t);
    });
  });

  // --- dm23: an upright picture was unpacked as wide as its place, where the place's height is what limits it.
  group('dm23: how large pictures are unpacked', () {
    /// A computer's window, two pixels a point.
    const window = Size(1512, 982);
    late Directory dir;
    late _Store store;
    var next = 1000;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('perf-dm2-');
      store = _Store();
      ListPhone([]).install();
      final (plugins, hub) = (PluginRegistry.instance, Embeds.relayHub);
      PluginRegistry.instance = PluginRegistry(const [EmbedsPlugin()]);
      Embeds.relayHub = () => 'wss://relay.invalid/hub';
      PaintingBinding.instance.imageCache.clear();
      addTearDown(() {
        PluginRegistry.instance = plugins;
        Embeds.relayHub = hub;
        store.dispose();
        dir.deleteSync(recursive: true);
      });
    });

    /// [bytes] as a text's picture has them: the number it is asked for by.
    int part(Uint8List bytes) {
      Sms.instance.holdPart(++next, Future.value(bytes));
      return next;
    }

    /// One picture in a text, in the place the conversation gives it.
    Widget text(Uint8List bytes) {
      final id = part(bytes);
      return PhotoStack(naturalSingle: true, photos: [ChatPhoto(build: (size, _) => threadPictureForTest(id: id, maxWidth: size.width))]);
    }

    String address(int w, int h) => 'https://example.invalid/${w}x$h.png';
    Widget link(int w, int h) => EmbedView(embed: Embed(url: address(w, h), image: address(w, h), picture: true));
    Widget networkCard(int w, int h) => InboxCardView(card: InboxCard(images: [(url: address(w, h), alt: 'Plan')]));
    String onDisk(int w, int h) => (File('${dir.path}/${w}x$h.png')..writeAsBytesSync(_flat(w, h))).path;
    SpaceFile spaceFile(int w, int h, int n) {
      final f = SpaceFile(
          id: n.toRadixString(16).padLeft(32, '0'), name: 'photo $n.png', size: 256, mime: 'image/png', sha: '', key: Uint8List(32), prefix: Uint8List(8), //
          by: 'a', byName: 'Maya', at: 0, width: w, height: h);
      store.local[f.id] = onDisk(w, h);
      return f;
    }

    Widget friendsFiles(List<SpaceFile> files) => SpaceChatFiles(
        channel: VoiceChannel(seed: '92' * 32, name: 'Trip', kind: SpaceKind.files), message: HangoutMessage(id: 'one', from: 'a', name: 'Maya', text: '', files: files, at: 0), //
        maxWidth: 736, ground: const Color(0xffeaeaea), ink: const Color(0xff151515), store: store);
    Widget goingUp(int w, int h) => SpaceOutgoing(
        message: OutgoingMessage(id: 'out', text: '', at: 0, files: [OutgoingFile(path: onDisk(w, h), name: 'photo.png', mime: 'image/png', size: 256)]), //
        maxWidth: 736, ground: const Color(0xffeaeaea), ink: const Color(0xff151515), onRetry: () {}, onDiscard: () {});

    /// A page of one of a network's albums, in the place an album of three has in this window.
    Widget networkPage(int w, int h, {BoxFit fit = BoxFit.contain}) => InboxMediaView(
        network: _Network(), media: InboxMedia(kind: 'photo', fileId: 1, path: onDisk(w, h), width: w, height: h), //
        ink: const Color(0xff151515), photoSize: const Size(678, 471), fit: fit);

    /// Draws [pictures] one under another, all of them unpacked however far down they are.
    Future<void> show(WidgetTester t, List<Widget> pictures, {double ratio = 2}) async {
      await pumpScreen(t, await loadSheet(t), SingleChildScrollView(key: UniqueKey(), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: pictures)), AppState(),
          size: window, platform: 'desktop');
      t.view.devicePixelRatio = ratio;
      t.view.physicalSize = window * ratio;
      await t.pump();
    }

    /// The pictures drawn, not the small ones an icon may be.
    final raw = find.byWidgetPredicate((w) => w is RawImage && (w.image?.width ?? 0) >= 100);
    List<RenderImage> renders(WidgetTester t) => [for (final e in raw.evaluate()) e.renderObject! as RenderImage];

    /// With the relay's pictures answered here, which are asked for by the engine's own client.
    Future<void> online(Future<void> Function() body) async {
      debugNetworkImageHttpClientProvider = _Relay.new;
      try {
        await body();
      } finally {
        debugNetworkImageHttpClientProvider = null;
      }
    }

    /// Prints what the picture [w] by [h] in [where], the only one drawn, is unpacked to, once it is.
    Future<ui.Image> unpacked(WidgetTester t, String where, int w, int h) async {
      await _until(t, () => raw.evaluate().isNotEmpty, 'the picture');
      final image = renders(t).single.image!;
      _perf('dm23', 'bytes a $w by $h picture in $where is unpacked to, in a window of 1512 by 982 points at 2 pixels a point', image.width * image.height * 4, 'bytes');
      return image;
    }

    testWidgets('in a text, by itself and in an album', (t) async {
      // The largest as a phone's camera has it, a JPEG.
      final photograph = img.encodeJpg(img.Image(width: 3024, height: 4032)..clear(img.ColorRgb8(0x33, 0x66, 0x99)), quality: 80);
      for (final (w, h, album, to) in [
        (1200, 1600, false, (750, 1000)), (1179, 2556, false, (590, 1278)), (3024, 4032, false, (756, 1008)), (1600, 1200, false, (1400, 1050)), //
        (1600, 900, false, (1444, 812)), (1200, 1600, true, (750, 1000)),
      ]) {
        final phone = _Phone()
          ..messages.add(_line('', id: 1, from: _number.address, parts: [
            for (var i = 0; i < (album ? 3 : 1); i++) {'id': part(w == 3024 ? photograph : _flat(w, h)), 'name': 'photo $i', 'type': w == 3024 ? 'image/jpeg' : 'image/png'},
          ]));
        await _open(t, phone, _number, size: window, platform: 'desktop');
        final image = await unpacked(t, album ? 'an album in a text' : 'a text', w, h);
        expect((image.width, image.height), to);
        await _close(t);
      }
    });

    testWidgets('of a friend\'s files, on their way to a space, in a network\'s album, by a link and on a card', (t) async {
      Future<void> one(String where, int w, int h, Widget picture, (int, int) to) async {
        await show(t, [picture]);
        final image = await unpacked(t, where, w, h);
        expect((image.width, image.height), to, reason: where);
      }

      await online(() async {
        await one('an album of a friend\'s files', 1200, 1600, friendsFiles([for (var n = 1; n <= 3; n++) spaceFile(1200, 1600, n)]), (750, 1000));
        // One whose size its message tells was unpacked as it is drawn already.
        await one('a friend\'s card by itself', 1200, 1600, friendsFiles([spaceFile(1200, 1600, 4)]), (707, 942));
        await one('a message on its way to a space', 1200, 1600, goingUp(1200, 1600), (750, 1000));
        await one('a network\'s album', 1200, 1600, networkPage(1200, 1600), (750, 1000));
        await one('a link to a picture', 1200, 1600, link(1200, 1600), (750, 1000));
        await one('a network\'s card', 1200, 1600, networkCard(1200, 1600), (600, 800));
        // Cropped to fill its place, it needs all of its width.
        await one('the page of all an album\'s pictures', 1200, 1600, networkPage(1200, 1600, fit: BoxFit.cover), (1200, 1600));
        await show(t, [const SizedBox()]);
      });
    });

    test('none is unpacked so small that it would be seen', () async {
      final jpeg = MemoryImage(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])), other = MemoryImage(_flat(200, 300)), internet = NetworkImage(Embeds.pictureAt(address(20, 30))!);
      ImageProvider file(String name) => FileImage(File('${dir.path}/$name')..writeAsBytesSync([1, 2, 3, 4]));

      /// What is asked for of [picture], one of [w] by [h], for a place [across] wide and [tall] high.
      Future<(int, int)> asked(ImageProvider picture, int w, int h, int across, int tall) async {
        final asked = Completer<ui.TargetImageSize>(), fitted = fittedPicture(picture, across, tall);
        fitted.loadImage(await fitted.obtainKey(ImageConfiguration.empty), (buffer, {getTargetSize}) {
          asked.complete(getTargetSize!(w, h));
          return Completer<ui.Codec>().future;
        });
        final size = await asked.future;
        return (size.width!, size.height ?? size.width! ~/ (w / h));
      }

      // A camera's photographs of 12, 24 and 48 megapixels in a text of a computer's window: at two eighths of their size
      // and at one, the first with a pixel for each they are drawn with ...
      expect(await asked(jpeg, 3024, 4032, 1444, 960), (756, 1008));
      expect(await asked(jpeg, 4284, 5712, 1444, 960), (1071, 1428));
      expect(await asked(jpeg, 6048, 8064, 1444, 960), (756, 1008));
      expect(await asked(file('IMG_0001.JPG'), 3024, 4032, 1444, 960), (756, 1008));
      // ... and what is no JPEG never under half its size, or as it was.
      expect(await asked(other, 1290, 2796, 1444, 960), (645, 1398));
      expect(await asked(file('IMG_0002.heic'), 1290, 2796, 1444, 960), (645, 1398));
      expect(await asked(other, 3024, 4032, 1444, 960), (1444, 1925));
      // One from the internet, or in a file that doesn't say what it is, may be a JPEG: of a size it is read at as well.
      debugNetworkImageHttpClientProvider = _Relay.new;
      addTearDown(() => debugNetworkImageHttpClientProvider = null);
      expect(await asked(internet, 1059, 1412, 1472, 960), (795, 1059));
      expect(await asked(file('330240540'), 1059, 1412, 1472, 960), (795, 1059));
      expect(await asked(internet, 3024, 4032, 1472, 960), (1472, 1962));
      for (final picture in <ImageProvider>[jpeg, other, internet]) {
        for (final (w, h) in [(1179, 2556), (1200, 1600), (1080, 1920), (2448, 3264), (3024, 4032), (4284, 5712), (4000, 6000), (6048, 8064), (3000, 3000), (4032, 3024), (500, 600), (300, 200)]) {
          for (final (across, tall) in [(722, 480), (1444, 960), (1545, 1008), (920, 1440)]) {
            final (a, b) = await asked(picture, w, h, across, tall);
            final reason = '$w by $h in $across by $tall, ${picture == jpeg ? 'a JPEG' : picture == other ? 'no JPEG' : 'from the internet'}: $a by $b';
            final was = math.min(w, across);
            expect(a, lessThanOrEqualTo(was), reason: reason);
            if (a == was) continue;
            expect(a / b, closeTo(w / h, 0.005), reason: reason);
            expect(b, greaterThanOrEqualTo(tall), reason: reason);
            // As the engine reads a JPEG, which is not made smaller after it, and nothing larger than need be.
            expect([for (var n = picture == jpeg ? 1 : 4; n <= 8; n++) if (h * n / 8 >= tall) ((w * n / 8).ceil(), (h * n / 8).ceil())].first, (a, b), reason: reason);
          }
        }
      }
    });

    const shapes = [(1200, 1600), (1179, 2556), (1600, 1200), (1400, 1400), (200, 300)];

    testWidgets('each is laid out as large as it was, at every density, and none is made larger than it is', (t) async {
      await online(() async {
        for (final ratio in [1.0, 1.5, 2.0, 3.0]) {
          await show(t, [
            for (final (w, h) in shapes) ...[text(_flat(w, h)), link(w, h), networkCard(w, h)],
          ], ratio: ratio);
          await _until(t, () => renders(t).length == shapes.length * 3, 'every picture');
          for (final (i, picture) in renders(t).indexed) {
            final (w, h) = shapes[i ~/ 3];
            final where = '${['a text', 'a link', 'a card'][i % 3]}, $w by $h at $ratio';
            final box = picture.constraints, image = picture.image!;
            expect(image.width, lessThanOrEqualTo(w), reason: where);
            expect(image.height, lessThanOrEqualTo(h), reason: where);
            // As it was unpacked before, by the width of its place alone, and laid out from those pixels.
            final across = math.min(w, i % 3 == 2 ? 880 : (box.maxWidth * ratio).round().clamp(1, 2048));
            final was = box.constrainSizeAndAttemptToPreserveAspectRatio(Size(across.toDouble(), (across * h / w).floorToDouble()));
            expect(picture.size.width, closeTo(was.width, 1), reason: where);
            expect(picture.size.height, closeTo(was.height, 1), reason: where);
            expect(image.width / image.height, closeTo(w / h, 0.01), reason: where);
            // A pixel for each it covers, or as many as it had.
            expect(image.height, greaterThanOrEqualTo(math.min((across * h / w).floor(), (picture.size.height * ratio).floor()) - 1), reason: '$where, ${picture.size}');
          }
        }
        await show(t, [const SizedBox()]);
      });
    });

    testWidgets('a window made taller or shorter unpacks nothing again', (t) async {
      await online(() async {
        await show(t, [
          text(_flat(1200, 1600)), link(1200, 1600), networkCard(1200, 1600), friendsFiles([for (var n = 1; n <= 3; n++) spaceFile(1200, 1600, n)]), //
          // A whole page's screenshot by itself: its place is as wide however tall it is.
          friendsFiles([spaceFile(240, 2400, 4)]),
        ]);
        await _until(t, () => renders(t).length == 5, 'the pictures');
        List<ImageProvider> pictures() => [for (final e in raw.evaluate()) e.findAncestorWidgetOfExactType<Image>()!.image];
        final before = pictures();
        for (final height in [700.0, 420.0, 982.0, 1400.0]) {
          t.view.physicalSize = Size(window.width, height) * 2;
          await t.pump();
          expect(pictures(), before, reason: '$height points high');
          expect(find.byKey(const ValueKey('picture-waiting')), findsNothing);
          expect(find.byType(SkeletonPicture), findsNothing);
        }
        await show(t, [const SizedBox()]);
      });
    });

    testWidgets('a photograph turned by its camera stands upright, and a moving picture moves', (t) async {
      final lying = img.Image(width: 1600, height: 1200);
      img.fill(lying, color: img.ColorRgb8(0x33, 0x66, 0x99));
      lying.exif.imageIfd.orientation = 6;
      img.Image frame(img.Color color) => img.Image(width: 750, height: 1000)
        ..clear(color)
        ..frameDuration = 100;
      final gif = frame(img.ColorRgb8(0x33, 0x66, 0x99))..addFrame(frame(img.ColorRgb8(0x99, 0x33, 0x66)));
      await show(t, [text(img.encodeJpg(lying, quality: 80)), text(img.encodeGif(gif))]);
      await _until(t, () => renders(t).length == 2, 'both');
      final [photo, moving] = renders(t);
      expect(photo.image!.width / photo.image!.height, closeTo(3 / 4, 0.01));
      expect(photo.size.height, closeTo(982 * .48, 1));
      expect(photo.size.aspectRatio, closeTo(3 / 4, 0.01));
      expect((moving.image!.width, moving.image!.height), (750, 1000), reason: 'a picture that moves is never unpacked smaller');
      expect(moving.size.height, closeTo(982 * .48, 1));
      final first = moving.image!.clone();
      await _until(t, () => !renders(t)[1].image!.isCloneOf(first), 'its second frame');
      first.dispose();
      await _close(t);
    });

    testWidgets('drawn as they were, at one, two and three pixels a point', (t) async {
      final now = GlobalKey(), was = GlobalKey();
      Future<ui.Image> shot(GlobalKey key, double ratio) async => (await t.runAsync(() => (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: ratio)))!;
      Future<ByteData> pixels(ui.Image image) async => (await t.runAsync(() => image.toByteData()))!;

      /// How far apart two of them are, a mean over their colours, of 255.
      Future<double> apart(ui.Image a, ui.Image b) async {
        final (left, right) = (await pixels(a), await pixels(b));
        final w = math.min(a.width, b.width) - 1, h = math.min(a.height, b.height) - 1;
        var sum = 0;
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final i = (y * a.width + x) * 4, k = (y * b.width + x) * 4;
            for (var c = 0; c < 3; c++) {
              sum += (left.getUint8(i + c) - right.getUint8(k + c)).abs();
            }
          }
        }
        return (sum / (w * h * 3) * 100).round() / 100;
      }

      /// How sharp one is: the mean step from each of its pixels to the next, across and down, of 255. A picture drawn
      /// from too few pixels has less of it, and words with some of theirs left out have more.
      Future<double> sharp(ui.Image image) async {
        final at = await pixels(image);
        final w = image.width - 1, h = image.height - 1, down = image.width * 4;
        var sum = 0;
        for (var y = 0; y < h; y++) {
          for (var i = y * down; i < y * down + w * 4; i++) {
            if (i % 4 != 3) sum += (at.getUint8(i) - at.getUint8(i + 4)).abs() + (at.getUint8(i) - at.getUint8(i + down)).abs();
          }
        }
        return sum / (w * h * 3);
      }

      Widget framed(GlobalKey key, Widget Function(BuildContext context) picture) => Align(
          alignment: Alignment.topLeft, heightFactor: 1, //
          child: RepaintBoundary(key: key, child: Builder(builder: (context) => ConstrainedBox(constraints: BoxConstraints(maxHeight: PhotoStack.maxHeight(context)), child: picture(context)))));

      Uint8List png(img.Image scene) => img.encodePng(scene, level: 1);
      Uint8List jpeg(img.Image scene) => img.encodeJpg(scene, quality: 92);
      final looks = <(String, double, double)>[];
      debugNetworkImageHttpClientProvider = _Relay.new;
      for (final (name, scene, kept, byLink) in [
        ('an upright photograph', _photograph(1200, 1600), png, false), ('a lying photograph', _photograph(1600, 1200), png, false), //
        ('a square photograph', _photograph(1400, 1400), png, false), ('a screenshot of words', _words(1179, 2556), png, false),
        // A JPEG is read at the nearest eighth of its size, which can be fewer pixels than are asked for.
        ('a page a camera took', _words(2142, 2856), jpeg, false), ('a page by a link', _words(1059, 1412), jpeg, true),
      ]) {
        final bytes = kept(scene), id = part(bytes), wide = byLink ? 736.0 : 722.0;
        if (byLink) _Relay.given[address(scene.width, scene.height)] = bytes;
        for (final ratio in byLink ? [1.5, 2.0] : [1.0, 2.0, 3.0]) {
          await show(t, [
            framed(now, (_) => byLink ? link(scene.width, scene.height) : threadPictureForTest(id: id, maxWidth: wide)),
            framed(was, (context) => ConstrainedBox(
                constraints: BoxConstraints(maxWidth: wide, maxHeight: wide * 1.3), //
                child: Image.memory(bytes, fit: BoxFit.contain, cacheWidth: (wide * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 2048)))),
          ], ratio: ratio);
          await _until(t, () => renders(t).length == 2, '$name at $ratio');
          // One that was waited for comes in.
          await t.pump();
          await t.pump(const Duration(milliseconds: 600));
          final isNow = await shot(now, ratio), itWas = await shot(was, ratio), at = '$name at ${ratio == 1.5 ? ratio : ratio.toInt()} pixels a point';
          final moved = await apart(isNow, itWas), asSharp = await sharp(isNow) / await sharp(itWas);
          looks.add((at, moved, asSharp));
          _perf('dm23', 'mean difference of $at from how it was drawn', moved, 'of 255');
          _perf('dm23', 'sharpness of $at, of what it had', (asSharp * 100).round(), 'percent');
          isNow.dispose();
          itWas.dispose();
        }
      }
      debugNetworkImageHttpClientProvider = null;
      // Unpacked by their places alone, the words of the screenshot frayed, 10.4 from how they were drawn, and those of the
      // camera's page were two thirds as sharp; and so were those of the page by a link, while it was not known for a JPEG.
      // (The smallest words drawn as well from other pixels are some 6 from what they were.)
      for (final (at, moved, asSharp) in looks) {
        expect(moved, lessThan(7), reason: '$at, of 255 from how it was drawn');
        expect(asSharp, inInclusiveRange(0.75, 1.25), reason: '$at, as sharp as it was');
      }
      await _close(t);
    }, timeout: const Timeout(Duration(minutes: 5)));
  });

  // --- dm24: a chat that was left still had its replies worked out, before those of the chat on the screen.
  group('dm24: replies suggested for chats already left', () {
    final asked = <String>[];
    late Completer<void> first;

    /// A Mac's or an iPhone's own model, which has one turn at a time: what it is asked for is kept in [asked], by the
    /// newest words of it, and its first answer waits for [first]. The texts are on [phone].
    void model([ListPhone? phone]) {
      (phone ?? ListPhone([])).install();
      final had = Sms.calls;
      Sms.calls = _Computer();
      Qwen.debugInference = false;
      LocalAi.instance.debugReset();
      asked.clear();
      first = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost/local_ai'), (call) async {
        if (call.method != 'replies') return call.method == 'status' ? 'available' : null;
        final words = (((call.arguments as Map)['messages'] as List).last as Map)['text'] as String;
        asked.add(words);
        if (asked.length == 1) await first.future;
        return ['Yes to $words'];
      });
      addTearDown(() {
        Sms.calls = had;
        Qwen.debugInference = null;
        LocalAi.instance.debugReset();
      });
    }

    /// The replies over the composer of the chat [chat] says is open; none where it says none is.
    Future<void> open(WidgetTester t, ValueNotifier<int?> chat) async {
      await pumpScreen(t, await loadSheet(t), ValueListenableBuilder(
        valueListenable: chat,
        builder: (_, n, _) => PluginThread(
          write: (_) {},
          child: Align(
            alignment: Alignment.bottomCenter,
            child: n == null ? const SizedBox() : SmartReplyChips(key: ValueKey(n), rules: const ['Okay'], recent: [(mine: false, who: 'Ana', text: 'question $n', at: 1)]),
          ),
        ),
      ), AppState());
    }

    testWidgets('ten chats gone through while the first is answered', (t) async {
      model();
      final chat = ValueNotifier<int?>(1);
      addTearDown(chat.dispose);
      await open(t, chat);
      for (var n = 2; n <= 10; n++) {
        chat.value = n;
        await t.pump();
      }
      expect(asked, ['question 1'], reason: 'one at a time');
      expect(find.text('Okay'), findsOneWidget, reason: 'the reply worked out from the words stands meanwhile');
      first.complete();
      await settle(t);
      expect(find.text('Yes to question 10'), findsOneWidget);
      expect(asked, ['question 1', 'question 10']);
      _perf('dm24', 'times the device\'s model was run as ten chats were gone through while it answered the first', asked.length, 'runs');
      _perf('dm24', 'the turn the chat on the screen had among them', asked.indexOf('question 10') + 1, 'th');
    });

    testWidgets('a chat left and opened again before its turn has its replies', (t) async {
      model();
      final chat = ValueNotifier<int?>(1);
      addTearDown(chat.dispose);
      await open(t, chat);
      for (final n in [2, 3, 2]) {
        chat.value = n;
        await t.pump();
      }
      first.complete();
      await settle(t);
      expect(find.text('Yes to question 2'), findsOneWidget);
      expect(asked, ['question 1', 'question 2'], reason: 'one run for both times it was open');
    });

    testWidgets('one answer for all who ask: it is worked out while any of them wants it, and asked for anew once none did', (t) async {
      model();
      Future<List<String>?> replies(int n, [bool Function()? wanted]) => LocalAi.instance.replies([(mine: false, who: 'Ana', text: 'question $n', at: 1)], wanted: wanted);
      var here = true;
      unawaited(replies(1));
      final one = replies(2, () => here), other = replies(2, () => true);
      expect(other, same(one));
      final left = replies(3, () => here), always = replies(4);
      here = false;
      first.complete();
      expect(await other, ['Yes to question 2']);
      expect(await left, isNull, reason: 'nobody wanted it when its turn came');
      expect(await always, ['Yes to question 4'], reason: 'whoever does not say wants it');
      expect(asked, ['question 1', 'question 2', 'question 4']);
      expect(await replies(3, () => true), ['Yes to question 3']);
      expect(await replies(2, () => false), ['Yes to question 2'], reason: 'an answer that is there is had, wanted or not');
      expect(asked, ['question 1', 'question 2', 'question 4', 'question 3']);
    });

    testWidgets('ten cards of the dashboard gone past while a chat is answered', (t) async {
      final phone = ListPhone([for (var n = 1; n <= 10; n++) ListPhone.conversation(n, '+1555010${200 + n}', 'question $n', name: 'Friend $n', minutes: n, unread: true)]);
      for (var n = 1; n <= 10; n++) {
        phone.messages[n] = [_line('question $n', id: n, from: '+1555010${200 + n}', at: DateTime.now())];
      }
      model(phone);
      Inbox.instance = Inbox.of(const []);
      addTearDown(() => Inbox.instance = null);
      final day = TldrDay(app: AppState())..start();
      try {
        await settle(t);
        expect(day.cards, hasLength(10));
        unawaited(LocalAi.instance.replies(const [(mine: false, who: 'Ana', text: 'a chat', at: 1)]));
        for (final card in day.cards) {
          day.focusReplies(card);
          await t.pump();
        }
        expect(asked, ['a chat']);
        first.complete();
        await settle(t);
        expect(day.repliesOf(day.cards.last), ['Yes to ${day.cards.last.lines.last.text}']);
        _perf('dm24', 'times the device\'s model was run for the dashboard as ten of its cards were gone past while it answered a chat', asked.length - 1, 'runs');
        expect(asked, ['a chat', day.cards.last.lines.last.text]);
        // One gone past before its turn is answered once it is come back to.
        day.focusReplies(day.cards.first);
        await settle(t);
        expect(day.repliesOf(day.cards.first), ['Yes to ${day.cards.first.lines.last.text}']);
      } finally {
        day.dispose();
      }
    });
  }, skip: LocalAi.appleDevice ? false : 'only a Mac\'s and an iPhone\'s model has one turn at a time here');

  // --- dm25: the composer was thrown away and made again whenever replies to choose from came or went over it.
  group('dm25: the composer, as replies to choose from come and go over it', () {
    final box = find.byType(ComposerBox), replies = find.byType(ReplyChips);

    testWidgets('from a chat opened to a first letter typed and taken back', (t) async {
      final held = Completer<void>();
      final phone = _Phone()
        ..reading = held
        ..messages.add(_line('On my way', id: 1, from: _number.address, mine: true));
      await _open(t, phone, _number);
      final made = <State>{};
      final places = <Rect>{};
      void look({required bool over}) {
        expect(replies, over ? findsOneWidget : findsNothing);
        made.add(t.state(box));
        places.add(t.getRect(box));
      }

      look(over: true); // Their place, kept while the messages are read.
      held.complete();
      await settle(t);
      look(over: false); // The newest is one's own.
      phone.arrives('Are you close?', _number);
      await settle(t);
      look(over: true);
      await t.enterText(find.byType(EditableText), 'Y');
      await settle(t);
      look(over: false);
      await t.enterText(find.byType(EditableText), '');
      await settle(t);
      look(over: true);
      _perf('dm25', 'composers made from a chat opened to a first letter typed and taken back', made.length, 'composers');
      expect(places, hasLength(1), reason: 'it stands in the same place with and without them');
      expect(made, hasLength(1));
      // ignore: avoid_print
      print('PLACE|${places.single}');
      await _close(t);
    });

    testWidgets('a link to GitHub pasted into the empty box under a message of theirs', (t) async {
      const link = 'https://github.com/octo/client/pull/12';
      final phone = _Phone()..messages.add(_line('Which one was it?', id: 1, from: _number.address));
      await _open(t, phone, _number);
      expect(replies, findsOneWidget);
      await t.showKeyboard(find.byType(EditableText));
      t.testTextInput.updateEditingValue(const TextEditingValue(text: link, selection: TextSelection.collapsed(offset: link.length)));
      await settle(t);
      expect(t.widget<EditableText>(find.byType(EditableText)).controller.text, link);
      _perf('dm25', 'offers of the GitHub plugin over a link to it pasted under a message of theirs', find.byKey(const ValueKey('github-suggestion')).evaluate().length, 'offers');
      expect(find.byKey(const ValueKey('github-suggestion')), findsOneWidget);
      await _close(t);
    });

    testWidgets('a message of theirs arriving while a voice message is recorded', (t) async {
      final phone = _Phone()..messages.add(_line('On my way', id: 1, from: _number.address, mine: true));
      await _open(t, phone, _number);
      expect(replies, findsNothing);
      await t.tap(find.byKey(const ValueKey('composer-mic')));
      await settle(t);
      for (var i = 0; i < 26; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      // How long it has run; the most it may run stands after it.
      int seconds() => [
            for (final text in t.widgetList<Text>(find.descendant(of: find.byType(VoiceRecorder), matching: find.byType(Text))))
              if (RegExp(r'^0:(\d\d)$').firstMatch(text.data ?? '') case final clock?) int.parse(clock[1]!),
          ].first;
      expect(seconds(), greaterThanOrEqualTo(3));
      phone.arrives('Are you close?', _number);
      await _said(t, 'Are you close?');
      expect(replies, findsOneWidget);
      _perf('dm25', 'seconds on the clock of a recording three seconds long as a message of theirs arrives', seconds(), 'seconds');
      expect(seconds(), greaterThanOrEqualTo(3));
      await t.tap(find.byWidgetPredicate((w) => w is IconTap && w.label == 'Discard the recording'));
      await settle(t);
      await _close(t);
    });
  });
}

/// The files a space's chat has on this device; none is ever brought down.
class _Store extends Fake with ChangeNotifier implements FilesStore {
  final local = <String, String>{};
  @override
  bool get browser => false;
  @override
  String? cached(SpaceFile f) => local[f.id];
  @override
  Transfer? downloading(SpaceFile f) => null;
}

class _Network extends Fake implements InboxNetwork {}

/// A computer, whose texts are on a phone it is linked to: these are asked of the phone made up here.
class _Computer implements SmsCalls {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) => const MethodChannel('ghost_messaging/sms').invokeMethod<T>(method, arguments);
}

/// The relay's pictures, for whoever asks for one: those [given], and else flat ones, as large as their address says.
class _Relay extends Fake implements HttpClient {
  static final given = <String, Uint8List>{};
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    final address = url.queryParameters['u']!, size = RegExp(r'/(\d+)x(\d+)\.png$').firstMatch(address)!;
    return _Asked(given[address] ?? _flat(int.parse(size[1]!), int.parse(size[2]!)));
  }
}

class _Asked extends Fake implements HttpClientRequest {
  _Asked(this.bytes);
  final Uint8List bytes;
  @override
  Future<HttpClientResponse> close() async => _Answer(bytes);
}

class _Answer extends Fake implements HttpClientResponse {
  _Answer(this.bytes);
  final Uint8List bytes;
  @override
  int get statusCode => HttpStatus.ok;
  @override
  int get contentLength => bytes.length;
  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;
  @override
  StreamSubscription<List<int>> listen(void Function(List<int> event)? onData, {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      Stream<List<int>>.value(bytes).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
}

/// Something like a photograph: colours that change slowly across it, a fine grain, and round edges.
img.Image _photograph(int w, int h) {
  final im = img.Image(width: w, height: h);
  for (final p in im) {
    final slow = math.sin(p.x / 90) * math.cos(p.y / 130), grain = math.sin(p.x * .9 + p.y * .4) * math.sin(p.y * .7) * 14;
    final away = math.sqrt((p.x - w / 2) * (p.x - w / 2) + (p.y - h / 2) * (p.y - h / 2)), ring = (away / 85).floor().isEven ? 28 : -28;
    p.setRgb((128 + slow * 70 + grain + ring).clamp(0, 255), (120 - slow * 60 + grain).clamp(0, 255), (140 + ring * 1.5 + grain).clamp(0, 255));
  }
  return im;
}

/// Something like a phone's screenshot: lines of small words on white, and rules between them.
img.Image _words(int w, int h) {
  final im = img.Image(width: w, height: h)..clear(img.ColorRgb8(255, 255, 255));
  for (var y = 24, n = 0; y < h - 40; y += 44, n++) {
    img.drawString(im, 'Line $n of a page of words, small ones and long ones, as a phone writes them $y', font: n.isEven ? img.arial24 : img.arial14, x: 30, y: y, color: img.ColorRgb8(20, 20, 24));
    img.drawLine(im, x1: 30, y1: y + 36, x2: w - 30, y2: y + 36, color: img.ColorRgb8(200, 200, 205));
  }
  return im;
}
