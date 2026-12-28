import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:ghost_messaging/files/file_source.dart' show BytesSource;
import 'package:ghost_messaging/files/files_store.dart' show FileSource, FilesStore, HeldFiles;
import 'package:ghost_messaging/me/picture_make.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/circles/circle_face.dart' show CircleFace, CircleFulls, SpaceKindBadge, circleIconOf, pictureWidthOf;
import 'package:ghost_messaging/ui/circles/circle_list.dart' show CircleBanner;
import 'package:ghost_messaging/ui/circles/circle_picture.dart';
import 'package:ghost_messaging/files/ui/held_picture.dart';
import 'package:ghost_messaging/files/chat_uploads.dart' show OutgoingFile;
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind, VoiceChannel;
import 'package:glacier/glacier.dart' show TokenSheet;
import 'package:image/image.dart' as img;

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';

// Keep a shared view of the picked bytes, so the image cache and the
// encoder refer to the same in-memory file.
class _SharedPhoto extends BytesSource {
  _SharedPhoto(super.name, super.bytes);

  @override
  Future<Uint8List> read(int from, int length) async =>
      from == 0 && length == bytes.length ? bytes : super.read(from, length);
}

class _PictureUploads with ChangeNotifier implements FilesStore {
  bool offline = false;
  @override
  bool browser = false;
  String? path;
  String? fetched;
  final requests = <String>[];

  @override
  String? cached(SpaceFile file) => path;

  @override
  Future<String> fetch(VoiceChannel channel, SpaceFile file) async {
    requests.add(file.id);
    if (fetched == null) throw StateError('Offline');
    return fetched!;
  }

  final sent = <OutgoingFile>[];
  final contents = <List<int>>[];
  final dropped = <OutgoingFile>[];
  @override
  Future<SpaceFile> uploadForChat(
    VoiceChannel c,
    OutgoingFile file, {
    required String byName,
    required int thumbMost,
    required void Function() moved,
    FileSource? source,
  }) async {
    sent.add(file);
    contents.add(source == null ? File(file.path).readAsBytesSync() : await source.read(0, source.size));
    if (offline) {
      file.waiting = 'Circle is offline';
      return Completer<SpaceFile>().future;
    }
    return SpaceFile(
      id: 'af' * 16,
      name: file.name,
      size: file.size,
      mime: file.mime,
      sha: '',
      key: Uint8List(32),
      prefix: Uint8List(8),
      by: 'author',
      byName: byName,
      at: 1,
    );
  }

  @override
  void drop(OutgoingFile f) => dropped.add(f);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A circle's picture and banner (lib/ui/circles/circle_picture.dart): positioned under a window, kept as a stand-in
/// sharp enough to draw and as the part chosen cut at
/// the picture's own resolution, sent from a copy of the app's own, and said plainly where one can't be used.
/// Every picture here is made in the test.

/// Grain on a gradient with stars: detail everywhere, as a photo or a piece of art has, which is what a PNG can't
/// make small.
Uint8List art(int w, int h, {int seed = 3}) {
  final r = Random(seed);
  final im = img.Image(width: w, height: h);
  for (final p in im) {
    final g = (p.x / w * 90 + p.y / h * 60).round(), n = r.nextInt(28) - 14;
    p
      ..r = (20 + g + n).clamp(0, 255)
      ..g = (10 + g ~/ 2 + n).clamp(0, 255)
      ..b = (60 + g + n).clamp(0, 255);
    if (r.nextInt(180) == 0) {
      p
        ..r = 255
        ..g = 255
        ..b = 255;
    }
  }
  return Uint8List.fromList(img.encodeJpg(im, quality: 92));
}

/// Its left half red and its right half blue.
Uint8List halves(int w, int h) {
  final im = img.Image(width: w, height: h);
  for (final p in im) {
    p
      ..r = p.x < w ~/ 2 ? 220 : 10
      ..g = 10
      ..b = p.x < w ~/ 2 ? 10 : 220;
  }
  return Uint8List.fromList(img.encodePng(im));
}

/// A white disc on no ground at all: a logo.
Uint8List logo(int side) {
  final im = img.Image(width: side, height: side, numChannels: 4);
  for (final p in im) {
    final dx = p.x - side / 2, dy = p.y - side / 2;
    final inside = dx * dx + dy * dy < side * side / 9;
    p
      ..r = 255
      ..g = 255
      ..b = 255
      ..a = inside ? 255 : 0;
  }
  return Uint8List.fromList(img.encodePng(im));
}

/// A round badge that fills its square: grain on a dark disc with a gold rim, and nothing at all outside the disc, as
/// a round logo is saved (its corners clear). [inset] leaves that much of the square's half clear inside the round too.
Uint8List badge(int side, {double inset = 0}) {
  final r = Random(7);
  final im = img.Image(width: side, height: side, numChannels: 4);
  final most = side / 2 * (1 - inset);
  for (final p in im) {
    final dx = p.x + 0.5 - side / 2, dy = p.y + 0.5 - side / 2;
    final d = sqrt(dx * dx + dy * dy);
    final n = 30 + r.nextInt(40);
    final rim = d > most * 0.93;
    p
      ..r = rim ? 200 + r.nextInt(40) : n
      ..g = rim ? 140 + r.nextInt(30) : n
      ..b = rim ? 30 : n
      ..a = d <= most ? 255 : 0;
  }
  return Uint8List.fromList(img.encodePng(im));
}

img.Image shown(String b64) => img.decodeImage(base64.decode(b64))!;
bool isJpeg(List<int> b) => b.length > 2 && b[0] == 0xFF && b[1] == 0xD8;
bool isPng(List<int> b) => b.length > 3 && b[0] == 0x89 && b[1] == 0x50;

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  test('a circle icon and its wide banner keep their manifest dimensions', () {
    expect(circleFaceSide, 256);
    expect(circleBannerSide, 480);
    expect(circleBannerShape, 3);
    expect(circleBannerSide / circleBannerShape, 160);
  });

  test('a held picture is the same one by its address', () {
    HeldPicture at(int n) => HeldPicture('blob:$n');
    final one = at(1), again = at(1), other = at(2);
    expect({one, again, other}, hasLength(2));
    expect(one, again);
    expect(one, isNot(other));
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  for (final whole in [false, true]) {
    test('photo encoders release all drawings after success and retries, opensWhole=$whole', () async {
      final previous = opensWhole;
      final created = ui.Picture.onCreate, disposed = ui.Picture.onDispose;
      final living = <ui.Picture>{};
      var count = 0;
      addTearDown(() {
        opensWhole = previous;
        ui.Picture.onCreate = created;
        ui.Picture.onDispose = disposed;
      });
      ui.Picture.onCreate = (picture) {
        created?.call(picture);
        count++;
        living.add(picture);
      };
      ui.Picture.onDispose = (picture) {
        disposed?.call(picture);
        living.remove(picture);
      };
      opensWhole = whole;
      final bytes = halves(600, 540);
      expect(await pictureSizeOf(Uint8List.fromList([0, 1, 2])), isNull);
      expect(await profilePictureOf(bytes), isNotNull);
      expect(await bannerPictureOf(bytes, most: 1), isNull);
      expect(await circlePictureOf(bytes), isNotEmpty);
      expect(await cutPictureOf(bytes, shape: 1, mostAcross: 64), isNotNull);
      expect(count, greaterThan(4));
      expect(living, isEmpty);
    });
  }

  group('the stand-in the circle carries', () {
    test('a picture full of detail is still sharp: a face 256 across and a banner 300 or more, where a PNG gave 96 and 192', () async {
      final square = art(1200, 1200), wide = art(3000, 1000);
      final face = (await circlePictureOf(square))!;
      expect(face.length, lessThanOrEqualTo(circlePictureMax));
      expect(isJpeg(base64.decode(face)), isTrue);
      expect([shown(face).width, shown(face).height], [256, 256]);
      final banner = (await circleBannerOf(wide))!;
      expect(banner.length, lessThanOrEqualTo(circleBannerMax));
      expect(isJpeg(base64.decode(banner)), isTrue);
      expect(shown(banner).width, greaterThanOrEqualTo(300));
      expect(shown(banner).width, shown(banner).height * 3, reason: 'three wide to one high');
    });

    test('the part chosen is the part kept', () async {
      final bytes = halves(1200, 600);
      // The right half, whole: all blue.
      final right = shown((await circlePictureOf(bytes, crop: const ui.Rect.fromLTWH(0.5, 0, 0.5, 1)))!);
      final a = right.getPixel(right.width ~/ 2, right.height ~/ 2);
      expect(a.b > 180 && a.r < 60, isTrue, reason: 'blue, the half chosen: r${a.r} b${a.b}');
      // A band of the left half as a banner: all red.
      final left = shown((await circleBannerOf(bytes, crop: const ui.Rect.fromLTWH(0, 0.25, 0.5, 1 / 3)))!);
      final b = left.getPixel(left.width - 2, left.height ~/ 2);
      expect(b.r > 180 && b.b < 60, isTrue, reason: 'red to its far edge: r${b.r} b${b.b}');
      // None chosen: the middle, which holds both.
      final middle = shown((await circleBannerOf(bytes))!);
      expect(middle.getPixel(2, 2).r > 180 && middle.getPixel(middle.width - 3, 2).b > 180, isTrue);
    });

    test('a logo on no ground keeps it (a PNG), and a small one is not blown up', () async {
      final face = (await circlePictureOf(logo(600)))!;
      expect(isPng(base64.decode(face)), isTrue, reason: 'a JPEG would put it on black');
      final d = shown(face);
      expect(d.getPixel(1, 1).a, 0, reason: 'its corner is still clear');
      expect(d.getPixel(d.width ~/ 2, d.height ~/ 2).a, 255);
      final small = shown((await circlePictureOf(art(100, 100)))!);
      expect([small.width, small.height], [100, 100], reason: 'no larger than it is');
    });

    test('a round logo with clear corners is as sharp as a photo: 256 across, where its PNG fitted at 128 or 72', () async {
      // A face is round wherever it is drawn,
      // so what is clear outside the round is never seen, and is no reason to keep the picture as a PNG.
      final face = (await circlePictureOf(badge(1024)))!;
      expect(isJpeg(base64.decode(face)), isTrue, reason: 'its corners are not seen: a photo, as far as a face goes');
      expect([shown(face).width, shown(face).height], [256, 256]);
      expect(face.length, lessThanOrEqualTo(circlePictureMax));
      final light = (await circlePictureOf(badge(1024), most: circlePictureMax ~/ 3))!;
      expect(isJpeg(base64.decode(light)), isTrue);
      expect(shown(light).width, greaterThanOrEqualTo(160), reason: 'and in a third of the room, where the PNG was 72 across');
      // Its middle is the badge's grain, not the black a clear corner becomes.
      final mid = shown(face).getPixel(128, 128);
      expect(mid.r > 15 && mid.r < 90, isTrue, reason: 'r${mid.r}');

      // Clear inside the round too (a badge smaller than the window): seen through there, so its ground is kept.
      final small = (await circlePictureOf(badge(1024, inset: 0.25)))!;
      expect(isPng(base64.decode(small)), isTrue, reason: 'a JPEG would put a black ring round it');
      // A banner is not round: what is clear at its corners is seen, and kept.
      final wide = img.Image(width: 900, height: 300, numChannels: 4);
      for (final p in wide) {
        p
          ..r = 40
          ..g = 90
          ..b = 160
          ..a = (p.x < 30 && p.y < 30) ? 0 : 255;
      }
      expect(isPng(base64.decode((await circleBannerOf(Uint8List.fromList(img.encodePng(wide))))!)), isTrue);
    });

    test('a face is drawn from the full picture wherever its stand-in has fewer pixels than it is drawn with', () async {
      // A stand-in says how wide it is in its first bytes, PNG or JPEG.
      // A badge with a clear ring inside the round, in the little room a full circle has left: a small PNG.
      final jpeg = (await circlePictureOf(art(1200, 1200)))!, png = (await circlePictureOf(badge(1024, inset: 0.25), most: circlePictureMax ~/ 3))!;
      expect(pictureWidthOf(base64.decode(jpeg)), 256);
      expect(isPng(base64.decode(png)), isTrue);
      expect(pictureWidthOf(base64.decode(png)), shown(png).width);
      expect(shown(png).width, lessThan(152), reason: 'grain can\'t be made small as a PNG');
      expect(pictureWidthOf(Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8])), isNull);

      // A circle's settings on a computer draw its face 76 points across: 152 pixels. That was always the stand-in
      // (under 160), however small the stand-in was.
      expect(CircleFace.sharpTo(jpeg), 256);
      expect(152 <= CircleFace.sharpTo(jpeg), isTrue, reason: 'sharp from a stand-in of 256');
      expect(152 <= CircleFace.sharpTo(png), isFalse, reason: 'not from one of ${shown(png).width}: the full picture is asked for');
      expect(88 <= CircleFace.sharpTo(png), shown(png).width >= 88, reason: 'nor a list\'s 44 points, where it has fewer than 88');
      expect(CircleFace.sharpTo('not a picture'), CircleFulls.fullFrom, reason: 'unread, the old rule stands');
    });

    test('a lighter one, for a circle with little room left, is the same part in a third of the characters', () async {
      final wide = art(3000, 1000);
      final light = (await circleBannerOf(wide, most: circleBannerMax ~/ 3))!;
      expect(light.length, lessThanOrEqualTo(circleBannerMax ~/ 3));
      expect(shown(light).width, greaterThanOrEqualTo(150));
    });

    test('what is no picture is said to be none, and makes nothing', () async {
      final words = Uint8List.fromList(utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"/>'));
      expect(await pictureSizeOf(words), isNull);
      expect(await circleBannerOf(words), isNull);
      expect(await circlePictureOf(words), isNull);
      expect(await cutPictureOf(words, shape: 3, mostAcross: 100), isNull);
      expect(await pictureSizeOf(art(320, 200)), const ui.Size(320, 200));
    });
  });

  group('the part chosen, cut at the picture\'s own resolution', () {
    test('every pixel it has there: a band of 1800 by 600 out of 3000 by 2000', () async {
      final cut = (await cutPictureOf(art(3000, 2000), crop: const ui.Rect.fromLTWH(0.1, 0.2, 0.6, 0.3), shape: 3, mostAcross: circleBannerMost))!;
      expect([cut.width, cut.height, cut.kind], [1800, 600, 'jpg']);
      expect(isJpeg(cut.bytes), isTrue);
      final d = img.decodeJpg(cut.bytes)!;
      expect([d.width, d.height], [1800, 600]);
    });

    test('no larger than the picture is, and brought down only past the most a screen shows', () async {
      final small = (await cutPictureOf(art(900, 300), shape: 3, mostAcross: circleBannerMost))!;
      expect([small.width, small.height], [900, 300], reason: 'not made larger');
      final large = (await cutPictureOf(art(3000, 1000), shape: 3, mostAcross: 1200))!;
      expect([large.width, large.height], [1200, 400]);
      final face = (await cutPictureOf(art(1500, 1000), crop: const ui.Rect.fromLTWH(0, 0, 0.5, 0.75), shape: 1, mostAcross: circleFaceMost))!;
      expect([face.width, face.height], [750, 750], reason: 'the square chosen');
    });

    test('a logo on no ground goes up as a PNG, its ground still clear', () async {
      final cut = (await cutPictureOf(logo(600), shape: 1, mostAcross: circleFaceMost))!;
      expect([cut.kind, cut.width, cut.height], ['png', 600, 600]);
      final d = img.decodePng(cut.bytes)!;
      expect(d.getPixel(2, 2).a, 0);
    });
  });

  group('how the circle names its picture at full size', () {
    final file = SpaceFile.fromJson({'id': 'cd' * 16, 'n': 'picture.jpg', 'z': 310000, 'm': 'image/jpeg', 'k': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=', 'p': 'AAAAAAAAAAA=', 'u': 'Book Club', 'at': 1}, by: 'x')!;
    final banner = SpaceFile.fromJson({'id': 'ab' * 16, 'n': 'banner.jpg', 'z': 900000, 'm': 'image/jpeg', 'k': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=', 'p': 'AAAAAAAAAAA=', 'u': 'Book Club', 'at': 1}, by: 'x')!;

    test('beside its stand-in, kept through other changes, and gone with the picture', () async {
      final circles = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
      addTearDown(circles.clear);
      var c = (await circles.make(name: 'Book Club'))!;
      Circle now() => circles.bySeed(c.seed)!;
      expect(now().pictureFile, isNull);
      expect(await circles.edit(c, picture: 'c21hbGw=', pictureFile: file.withoutThumb().toJson()), isTrue);
      expect(now().picture, 'c21hbGw=');
      expect(SpaceFile.fromJson(now().pictureFile, by: '')!.name, 'picture.jpg');
      // A banner set and the circle renamed: the picture's file is still named.
      expect(await circles.edit(now(), banner: 'YmFubmVy', bannerFile: banner.withoutThumb().toJson()), isTrue);
      expect(await circles.edit(now(), name: 'Book Club 2'), isTrue);
      expect(SpaceFile.fromJson(now().pictureFile, by: '')!.id, file.id);
      expect(SpaceFile.fromJson(now().manifest.bannerFile, by: '')!.id, banner.id);
      // Read again from what goes round: the same.
      final again = recordOf(now().manifest.toJson())!;
      expect(SpaceFile.fromJson(again.pictureFile, by: '')!.size, 310000);
      // Another picture with no file of its own (its upload failed): the old picture's file does not stand in for it.
      expect(await circles.edit(now(), picture: 'bmV3'), isTrue);
      expect([now().picture, now().pictureFile], ['bmV3', isNull]);
      expect(now().manifest.bannerFile, isNotNull, reason: 'the banner is another matter');
      // And the icon instead: nothing of a picture is left.
      expect(await circles.edit(now(), picture: 'c21hbGw=', pictureFile: file.withoutThumb().toJson()), isTrue);
      expect(await circles.edit(now(), clearPicture: true), isTrue);
      expect([now().picture, now().pictureFile, now().manifest.extra.containsKey('pf')], [isNull, isNull, isFalse]);
    });

    test('a build from before this changes the picture and passes the old file on: it is not drawn for the new one', () {
      final m = CircleManifest(owner: '02${'ab' * 32}', name: 'Book Club', version: 2, picture: 'c21hbGw=');
      final set = m.next(extra: {...m.extra, 'pf': {...file.withoutThumb().toJson(), 'of': markOf('c21hbGw=')}});
      expect(set.pictureFile, isNotNull);
      // The older build: a new picture, and every field it doesn't know kept as it was.
      final older = set.next(picture: 'b3RoZXI=');
      expect(older.extra.containsKey('pf'), isTrue, reason: 'passed on, as any field it does not know');
      expect(older.pictureFile, isNull, reason: 'it is the whole of another picture');
      expect(set.next(name: 'Other').pictureFile, isNotNull);
    });
  });

  // The whole of it, as a computer does it: the picture is the person's own file, read where it lies.
  group('choosing one on a computer', () {
    test('a cropped animation keeps its timing, loop and only the selected pixels', () async {
      final frames = img.Image(width: 60, height: 40, numChannels: 4)..frameDuration = 100;
      frames.clear(img.ColorRgba8(255, 0, 0, 255));
      final second = frames.addFrame()..frameDuration = 200;
      second.clear(img.ColorRgba8(0, 0, 255, 255));
      for (final frame in frames.frames) {
        img.fillRect(frame, x1: 0, y1: 0, x2: 59, y2: 9, color: img.ColorRgba8(0, 255, 0, 255));
      }
      final bytes = img.encodePng(frames);
      final cut = await cutPictureOf(bytes, crop: const Rect.fromLTWH(0, .25, 1, .5), shape: 3, mostAcross: 960, animate: true);
      expect([cut!.kind, cut.width, cut.height], ['apng', 60, 20]);
      final codec = await ui.instantiateImageCodec(cut.bytes);
      addTearDown(codec.dispose);
      expect([codec.frameCount, codec.repetitionCount], [2, -1]);
      for (final ms in [100, 200]) {
        final frame = await codec.getNextFrame();
        expect(frame.duration.inMilliseconds, ms);
        final data = await frame.image.toByteData();
        frame.image.dispose();
        expect(data!.getUint32(0), ms == 100 ? 0xff0000ff : 0x0000ffff);
      }
    });

    final circle = Circle(seed: '7' * 64, owner: '', manifest: CircleManifest(owner: '', name: 'Book Club'));

    /// Real time and frames by turns, until [done]: a picture is read and squeezed off the page's own clock.
    Future<void> until(WidgetTester tester, bool Function() done, String what) async {
      for (var i = 0; i < 400 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(done(), isTrue, reason: 'still waiting for $what');
    }

    Future<void> ask(WidgetTester tester, Future<void> Function(BuildContext context) flow) async {
      final sheet = await loadSheet(tester);
      await pumpScreen(
        tester,
        sheet,
        Builder(
          builder: (context) => Center(
            child: GestureDetector(key: const ValueKey('ask'), onTap: () => flow(context), child: const SizedBox(width: 40, height: 40, child: ColoredBox(color: Color(0xFF888888)))),
          ),
        ),
        AppState(),
        size: const Size(900, 760),
        platform: 'desktop',
      );
      await tester.tap(_key('ask'));
    }

    group('circle media controls', () {
      late _PictureUploads uploads;
      final old = FilesStore.instance;
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const sms = MethodChannel('ghost_messaging/sms');

      setUp(() {
        uploads = _PictureUploads();
        FilesStore.instance = uploads;
      });

      tearDown(() {
        Sms.browser = false;
        FilesStore.instance = old;
        messenger.setMockMethodCallHandler(sms, null);
      });

      test('legacy icons, stacked JPEG markers and a rotating picture cache keep the correct fallback', () {
        expect(circleIconOf('message-circle'), isNot(circleIconOf('unknown-icon')));
        final jpeg = Uint8List.fromList([255, 216, 0, 255, 255, 208, 255, 192, 0, 11, 8, 0, 15, 1, 4, 3, 0, 0, 0]);
        expect(pictureWidthOf(jpeg), 260);
        final first = base64Encode(logo(19));
        expect(CircleFace.sharpTo(first), 19);
        for (var side = 20; side < 54; side++) {
          expect(CircleFace.sharpTo(base64Encode(logo(side))), side.toDouble());
        }
        expect(CircleFace.sharpTo(first), 19);
      });

      testWidgets('a square badge keeps a large stand-in and does not request the full static image', (tester) async {
        final sheet = await loadSheet(tester);
        final square = TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-face-shape: square; }').rules]);
        final picture = base64Encode(logo(140));
        final withPicture = circle.copyWith(
          manifest: circle.manifest.next(
            picture: picture,
            extra: {
              'pf': {
                'id': 'be' * 16,
                'n': 'badge.png',
                'z': 500,
                'm': 'image/png',
                'k': base64Encode(Uint8List(32)),
                'p': base64Encode(Uint8List(8)),
                'u': 'Someone',
                'at': 1,
                'of': markOf(picture),
              },
            },
          ),
        );
        await pumpScreen(tester, square, Center(child: CircleFace.of(withPicture, selected: true)), AppState());
        final face = find.byType(CircleFace);
        expect(find.descendant(of: face, matching: find.byType(ClipRect)), findsOneWidget);
        expect(tester.widget<Image>(find.descendant(of: face, matching: find.byType(Image))).image, isA<MemoryImage>());
        expect(uploads.sent, isEmpty);
      });

      testWidgets('the beveled theme keeps distinct badges for all four space types', (tester) async {
        final sheet = await loadSheet(tester);
        final bevel = TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
        await pumpScreen(tester, bevel, Row(children: [for (final kind in SpaceKind.values) SpaceKindBadge(kind: kind)]), AppState());
        expect(find.byType(SpaceKindBadge), findsNWidgets(SpaceKind.values.length));
        for (final badge in tester.widgetList<SpaceKindBadge>(find.byType(SpaceKindBadge))) {
          expect(tester.getSize(find.byWidget(badge)), Size.square(badge.size));
        }
      });

      for (final browser in [false, true]) {
        testWidgets('the uploader sends only the prepared cut and releases temporary data, browser=$browser', (tester) async {
          Sms.browser = browser;
          final bytes = logo(14);
          final pick = CirclePick(
            small: base64Encode(bytes),
            cut: CutPicture(bytes: bytes, kind: 'png', width: 14, height: 14),
          );
          Map<String, Object?>? file;
          bool? ok;
          await ask(tester, (context) async {
            ok = await sendCirclePicture(
              context,
              circle,
              pick,
              change: (c, {picture, pictureFile, banner, bannerFile}) async {
                file = pictureFile;
                return picture == pick.small;
              },
            );
          });
          await settle(tester);
          expect(ok, isTrue);
          expect(uploads.contents.single, orderedEquals(bytes));
          expect(uploads.sent.single.owned, !browser);
          expect(file?['n'], 'picture.png');
          expect(file?['z'], bytes.length);
          if (!browser) expect(File(uploads.sent.single.path).parent.existsSync(), isFalse);
          expect(find.text('Picture set'), findsOneWidget);
          await tester.pump(const Duration(seconds: 7));
        });
      }

      testWidgets('timed out uploads are dropped and identify the failed full copy without losing the preview', (tester) async {
        uploads.offline = true;
        final bytes = logo(12);
        final pick = CirclePick(
          small: base64Encode(bytes),
          cut: CutPicture(bytes: bytes, kind: 'png', width: 12, height: 12),
        );
        bool? saved;
        await ask(tester, (context) async {
          saved = await sendCirclePicture(
            context,
            circle,
            pick,
            change: (c, {picture, pictureFile, banner, bannerFile}) async => pictureFile == null && picture == pick.small,
          );
        });
        await settle(tester);
        expect(saved, isNull);
        await tester.pump(const Duration(minutes: 2));
        await settle(tester);
        expect(saved, isTrue);
        expect(uploads.dropped.single, same(uploads.sent.single));
        expect(find.textContaining('Circle is offline'), findsOneWidget);
        expect(File(uploads.sent.single.path).parent.existsSync(), isFalse);
        await tester.pump(const Duration(seconds: 7));
      });

      testWidgets('a rejected picture edit reports insufficient permission and sends no file', (tester) async {
        bool? result;
        await ask(tester, (context) async {
          result = await sendCirclePicture(context, circle, CirclePick(small: base64Encode(logo(20))));
        });
        await settle(tester);
        expect(result, isFalse);
        expect(find.textContaining("your role in Book Club can't change it"), findsOneWidget);
        expect(uploads.sent, isEmpty);
        await tester.pump(const Duration(seconds: 7));
      });

      testWidgets('file and picker failures explain the problem and do not upload', (tester) async {
        await ask(tester, (context) async {
          await pickCirclePicture(context, choose: () async => throw StateError('Picker offline.'));
        });
        await settle(tester);
        expect(find.textContaining("pictures couldn't be opened: Picker offline"), findsOneWidget);
        await tester.pump(const Duration(seconds: 7));
        final missing = Directory.systemTemp.createTempSync('circle-missing-');
        addTearDown(() => missing.deleteSync(recursive: true));
        await ask(tester, (context) async {
          await pickCirclePicture(context, choose: () async => ['${missing.path}/gone.jpg']);
        });
        await until(tester, () => find.textContaining("picture couldn't be opened").evaluate().isNotEmpty, 'open failure');
        expect(uploads.sent, isEmpty);
        await tester.pump(const Duration(seconds: 7));
      });

      Circle richBanner({String name = 'cover.png', int size = 412}) => circle.copyWith(
        manifest: circle.manifest.next(
          extra: {
            'bn': base64Encode(halves(54, 18)),
            'bf': {
              'id': 'ce' * 16,
              'n': name,
              'z': size,
              'm': 'image/png',
              'k': base64Encode(Uint8List(32)),
              'p': base64Encode(Uint8List(8)),
              'u': circle.name,
              'at': 1,
            },
          },
        ),
      );

      Future<void> banner(WidgetTester tester, Circle c) async {
        await pumpScreen(tester, await loadSheet(tester), SizedBox(width: 360, height: 140, child: CircleBanner(circle: c)), AppState());
      }

      List<ImageProvider> providers(WidgetTester tester) => [
        for (final image in tester.widgetList<Image>(find.descendant(of: find.byType(CircleBanner), matching: find.byType(Image))))
          if (image.image case ResizeImage(:final imageProvider)) imageProvider else image.image,
      ];

      testWidgets('a corrupted full banner falls back to the embedded preview without downloading again', (tester) async {
        final folder = Directory.systemTemp.createTempSync('circle-broken-banner-');
        addTearDown(() => folder.deleteSync(recursive: true));
        final full = File('${folder.path}/broken.png')..writeAsBytesSync([1, 2, 3]);
        uploads.path = full.path;
        await banner(tester, richBanner());
        final pictures = find.descendant(of: find.byType(CircleBanner), matching: find.byType(Image));
        final provider = tester.widget<Image>(pictures.first).image;
        final stream = provider.resolve(ImageConfiguration.empty);
        Object? failure;
        final listener = ImageStreamListener((_, _) => fail('a corrupt image must fail decoding'), onError: (e, _) => failure = e);
        stream.addListener(listener);
        addTearDown(() => stream.removeListener(listener));
        await until(tester, () => failure != null, 'broken full banner');
        await settle(tester);
        expect(providers(tester).whereType<MemoryImage>().map((image) => image.bytes), contains(orderedEquals(halves(54, 18))));
        expect(uploads.requests, isEmpty);
        expect(tester.takeException(), isNull);
      });

      testWidgets('browser banners use tab bytes and recover when an expired URL gets replaced', (tester) async {
        final c = richBanner(name: 'cover.apng');
        uploads.browser = true;
        uploads.fetched = 'held:expired';
        await banner(tester, c);
        expect(uploads.requests, ['ce' * 16]);
        expect(providers(tester).whereType<MemoryImage>().first.bytes, halves(54, 18));
        await banner(tester, c);
        expect(uploads.requests, hasLength(1), reason: 'no repeated downloads while offline');
        final full = halves(420, 140);
        final url = (HeldFiles.sink()..add(full)).finish('image/png');
        addTearDown(() => HeldFiles.release(url));
        uploads.path = url;
        await banner(tester, c);
        expect(providers(tester), contains(HeldPicture(url)));
      });

      testWidgets('removing a failed banner allows the same file to be fetched when it returns', (tester) async {
        final c = richBanner();
        uploads.browser = true;
        await banner(tester, c);
        expect(uploads.requests, hasLength(1));
        await banner(tester, circle);
        expect(_key('circle-banner-plain'), findsOneWidget);
        final url = (HeldFiles.sink()..add(halves(360, 120))).finish('image/png');
        addTearDown(() => HeldFiles.release(url));
        uploads.fetched = url;
        await banner(tester, c);
        expect(uploads.requests, hasLength(2));
        await banner(tester, c);
        expect(uploads.requests, hasLength(2));
      });

      for (final cached in [true, false]) {
        testWidgets('full native banners use a file provider and respect the size limit, cached=$cached', (tester) async {
          final folder = Directory.systemTemp.createTempSync('circle-full-banner-');
          addTearDown(() => folder.deleteSync(recursive: true));
          final file = File('${folder.path}/full.png')..writeAsBytesSync(halves(360, 120));
          uploads.path = cached ? file.path : null;
          uploads.fetched = file.path;
          await banner(tester, richBanner(size: 33 * 1024 * 1024));
          expect(uploads.requests, isEmpty);
          expect(providers(tester).whereType<FileImage>(), isEmpty);
          await banner(tester, richBanner());
          expect(uploads.requests.length, cached ? 0 : 1);
          expect(providers(tester).whereType<FileImage>().first.file.path, file.path);
          await banner(tester, richBanner());
          expect(uploads.requests.length, cached ? 0 : 1);
        });
      }

      testWidgets('a missing full picture in a browser tab reports a useful image error', (tester) async {
        uploads.browser = true;
        uploads.fetched = 'held:missing';
        final f = SpaceFile.fromJson(richBanner().manifest.bannerFile, by: 'owner')!;
        final provider = CircleFulls(circle, f);
        Object? failure;
        final stream = provider.resolve(ImageConfiguration.empty);
        final listener = ImageStreamListener((_, _) => fail('unexpected image'), onError: (e, _) => failure = e);
        stream.addListener(listener);
        await settle(tester);
        stream.removeListener(listener);
        expect('$failure', contains('no longer in the tab'));
      });

      testWidgets('a browser circle crop reads the chosen picture once without using native paths', (tester) async {
        Sms.browser = true;
        final photo = BytesSource('logo.png', logo(64), mime: 'image/png');
        final extra = BytesSource('other.png', logo(40), mime: 'image/png');
        final native = <String>[];
        messenger.setMockMethodCallHandler(sms, (call) async {
          if (call.method == 'pickImages' || call.method == 'cacheCopy') native.add(call.method);
          return null;
        });
        CirclePick? pick;
        await ask(tester, (context) async {
          pick = await pickCirclePicture(context, pickSources: () async => [photo, extra]);
        });
        await until(tester, () => _key('picture-crop').evaluate().isNotEmpty, 'browser crop');
        await tester.tap(_key('picture-crop-use'));
        await until(tester, () => pick != null, 'browser circle icon');
        expect(pick!.cut!.width, 64);
        expect(pick!.small, isNotEmpty);
        expect(photo.reads, 1);
        expect(extra.reads, 0);
        expect(native, isEmpty);
        expect(uploads.sent, isEmpty);
      });

      for (final target in ['profile', 'banner', 'circle']) {
        testWidgets('accepting a $target crop while damaged pixels are still loading reports the failure', (tester) async {
          final bytes = halves(96, 96);
          final data = latin1.decode(bytes).indexOf('IDAT');
          expect(data, greaterThan(0));
          bytes[data + 4] = 0;
          // The header is valid. Hold the preview frame to reproduce accepting
          // the crop before Flutter finishes decoding the damaged pixels.
          final image = MemoryImage(bytes);
          final cache = PaintingBinding.instance.imageCache;
          final pending = Completer<ImageInfo>();
          cache.putIfAbsent(image, () => OneFrameImageStreamCompleter(pending.future));
          addTearDown(() => cache.evict(image));
          Future<ChosenPicture> choose() async => (name: 'damaged.png', bytes: bytes);
          bool? saved;
          await ask(tester, (context) async {
            if (target == 'circle') {
              Sms.browser = true;
              final source = _SharedPhoto('damaged.png', bytes);
              saved = await pickCirclePicture(context, pickSources: () async => [source]) != null;
            } else if (target == 'profile') {
              saved = await pickProfilePicture(context, choose: choose) != null;
            } else {
              saved = await pickBannerPicture(context, choose: choose) != null;
            }
          });
          await until(tester, () => _key('picture-crop-use').evaluate().isNotEmpty, 'cropper');
          await settle(tester);
          expect(cache.statusForKey(image).pending, isTrue);
          await tester.tap(_key('picture-crop-use'));
          await until(tester, () => saved != null, 'failed image encoding');
          await settle(tester);
          expect(saved, isFalse);
          expect(find.textContaining(target == 'circle' ? "couldn't be made ready" : "Couldn't use that picture."), findsWidgets);
          expect(uploads.sent, isEmpty);
          expect(tester.takeException(), isNull);
          await tester.pump(const Duration(seconds: 7));
        });
      }

      testWidgets('a cancelled browser chooser and an empty native chooser leave the picture untouched', (tester) async {
        Sms.browser = true;
        bool? done;
        await ask(tester, (context) async {
          done = await pickCirclePicture(context) == null;
        });
        await settle(tester);
        expect(done, isTrue);
        Sms.browser = false;
        messenger.setMockMethodCallHandler(sms, (call) async => call.method == 'pickImages' ? <String>[] : null);
        await ask(tester, (context) async {
          done = await pickBannerPicture(context) == null;
        });
        await settle(tester);
        expect(done, isTrue);
        expect(uploads.sent, isEmpty);
      });

      testWidgets('banner and profile picker errors remain visible', (tester) async {
        for (final banner in [false, true]) {
          await ask(tester, (context) async {
            Future<ChosenPicture?> unavailable() async => throw PlatformException(code: 'picker-offline');
            if (banner) {
              await pickBannerPicture(context, choose: unavailable);
            } else {
              await pickProfilePicture(context, choose: unavailable);
            }
          });
          await settle(tester);
          expect(find.textContaining('picker-offline'), findsOneWidget);
          await tester.pump(const Duration(seconds: 7));
          await settle(tester);
        }
      });

      testWidgets('an evicted temporary photo reports the read failure and can be selected again', (tester) async {
        final folder = Directory.systemTemp.createTempSync('circle-evicted-');
        addTearDown(() => folder.deleteSync(recursive: true));
        final cached = File('${folder.path}/photo.png');
        messenger.setMockMethodCallHandler(
          sms,
          (call) async => switch (call.method) {
            'pickImages' => ['content://camera/photo.png'],
            'cacheCopy' => cached.path,
            _ => null,
          },
        );
        var failed = false;
        await ask(tester, (context) async {
          failed = await pickProfilePicture(context) == null;
        });
        await until(tester, () => failed, 'evicted photo');
        await settle(tester);
        expect(find.textContaining("Couldn't use that picture"), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(seconds: 7));
        cached.writeAsBytesSync(halves(100, 100));
        await ask(tester, (context) async {
          await pickProfilePicture(context);
        });
        await until(tester, () => _key('picture-crop').evaluate().isNotEmpty, 'retry after eviction');
        expect(cached.existsSync(), isFalse);
        Navigator.of(tester.element(_key('picture-crop'))).pop();
        await settle(tester);
      });

      testWidgets('a native content URI releases its temporary cache copy when the image cannot be read', (tester) async {
        final folder = Directory.systemTemp.createTempSync('circle-banner-copy-');
        addTearDown(() => folder.deleteSync(recursive: true));
        final cached = File('${folder.path}/banner.png')..writeAsBytesSync([1, 2, 3]);
        messenger.setMockMethodCallHandler(
          sms,
          (call) async => switch (call.method) {
            'pickImages' => ['content://camera/banner.png'],
            'cacheCopy' => cached.path,
            _ => null,
          },
        );
        await ask(tester, (context) async {
          await pickBannerPicture(context);
        });
        await until(tester, () => find.textContaining("banner.png isn't a picture").evaluate().isNotEmpty, 'invalid banner');
        expect(cached.existsSync(), isFalse);
        await tester.pump(const Duration(seconds: 7));
      });

      testWidgets('the profile banner is made from the chosen band and leaves the source untouched', (tester) async {
        final folder = Directory.systemTemp.createTempSync('circle-banner-own-');
        addTearDown(() => folder.deleteSync(recursive: true));
        final bytes = halves(480, 320);
        final own = File('${folder.path}/banner.png')..writeAsBytesSync(bytes);
        messenger.setMockMethodCallHandler(sms, (call) async => call.method == 'pickImages' ? [own.path] : null);
        String? made;
        await ask(tester, (context) async {
          made = await pickBannerPicture(context);
        });
        await until(tester, () => _key('picture-crop').evaluate().isNotEmpty, 'banner crop');
        await tester.tap(_key('picture-crop-use'));
        await until(tester, () => made != null, 'banner');
        final out = img.decodeImage(base64Decode(made!))!;
        expect(out.width, 3 * out.height);
        expect(own.readAsBytesSync(), orderedEquals(bytes));
      });
    });

    testWidgets('a picture with a valid header and damaged pixels never saves a blank profile image', (tester) async {
      final bytes = halves(96, 96);
      final data = latin1.decode(bytes).indexOf('IDAT');
      expect(data, greaterThan(0));
      // Preserve the dimensions, corrupt the compressed image payload.
      bytes[data + 4] = 0;
      bool? saved;
      await ask(tester, (context) async {
        final made = await pickProfilePicture(context, choose: () async => (name: 'damaged.png', bytes: bytes));
        saved = made != null;
      });
      await until(tester, () => saved != null || _key('picture-crop').evaluate().isNotEmpty, 'read the header');
      if (saved == null) {
        await until(tester, () => find.textContaining("couldn't be displayed").evaluate().isNotEmpty, 'decode error');
        expect(_key('picture-crop-use'), findsNothing);
        await tester.tap(_key('picture-crop-cancel'));
        await until(tester, () => saved != null, 'closing the cropper');
      }
      expect(saved, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a 601-frame picture explains the animation limit and leaves the original intact', (tester) async {
      final folder = Directory.systemTemp.createTempSync('circle-animation-limit-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final frames = img.Image(width: 8, height: 8, numChannels: 4)..frameDuration = 100;
      frames.clear(img.ColorRgba8(255, 8, 10, 255));
      for (var i = 1; i <= 600; i++) {
        final next = frames.addFrame()..frameDuration = 100;
        next.clear(img.ColorRgba8(i % 255, 30, 255, 255));
      }
      final bytes = img.encodePng(frames);
      final source = File('${folder.path}/animation.apng')..writeAsBytesSync(bytes);
      bool? saved;
      var requests = 0;
      await ask(tester, (context) async {
        saved = await chooseCirclePicture(
          context, circle,
          choose: () async => [source.path],
          up: (_, _, _) async {
            requests++;
            return {};
          },
          change: (c, {picture, pictureFile, banner, bannerFile}) async {
            requests++;
            return true;
          },
        );
      });
      await until(tester, () => _key('picture-crop').evaluate().isNotEmpty, 'animation crop');
      await tester.tap(_key('picture-crop-use'));
      await until(tester, () => saved != null, 'animation warning');
      expect(saved, isFalse);
      expect(requests, 0);
      expect(find.textContaining('a smaller image or a shorter animation'), findsOneWidget);
      expect(source.readAsBytesSync(), orderedEquals(bytes));
      await tester.pump(const Duration(seconds: 8));
    });

    testWidgets('a small Circle APNG uploads intact, stays still at rest and plays on interaction unless motion is off', (tester) async {
      // This icon must already be square so choosing it with the default
      // crop preserves the original animated file byte for byte.
      final folder = Directory.systemTemp.createTempSync('circle-apng-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final frames = img.Image(width: 256, height: 256, numChannels: 4)..frameDuration = 100;
      frames.clear(img.ColorRgba8(25, 80, 230, 255));
      final second = frames.addFrame()..frameDuration = 100;
      second.clear(img.ColorRgba8(225, 85, 18, 255));
      final source = File('${folder.path}/avatar.apng')..writeAsBytesSync(img.encodePng(frames));
      final original = source.readAsBytesSync();
      Uint8List? uploaded;
      Circle? saved;
      await ask(tester, (context) async {
        await chooseCirclePicture(
          context,
          circle,
          choose: () async => [source.path],
          up: (c, file, name) async {
            expect(name, 'picture.apng');
            uploaded = file.readAsBytesSync();
            return {'id': 'ea' * 16, 'n': name, 'z': file.lengthSync(), 'm': 'image/apng',
              'k': base64Encode(Uint8List(32)), 'p': base64Encode(Uint8List(8)), 'u': 'Alpha', 'at': 1};
          },
          change: (c, {picture, pictureFile, banner, bannerFile}) async {
            saved = c.copyWith(manifest: c.manifest.next(picture: picture, extra: {
              'pf': {...pictureFile!, 'of': markOf(picture!)},
            }));
            return true;
          },
        );
      });
      await until(tester, () => _key('picture-crop').evaluate().isNotEmpty, 'crop');
      await tester.tap(_key('picture-crop-use'));
      await until(tester, () => saved != null, 'upload');
      expect(uploaded, orderedEquals(original));
      expect(CircleFace.sharpTo(saved!.picture!), greaterThan(44));
      final old = FilesStore.instance;
      final store = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: Directory.systemTemp, browser: true);
      final sink = HeldFiles.sink()..add(uploaded!);
      final url = sink.finish('image/apng');
      store.putHeld(SpaceFile.fromJson(saved!.pictureFile, by: '')!, url);
      FilesStore.instance = store;
      addTearDown(() {
        FilesStore.instance = old;
        HeldFiles.release(url);
      });
      final sheet = await loadSheet(tester);
      Future<void> showFace(bool reduced, {bool? playing}) => pumpScreen(tester, sheet, MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Center(child: CircleFace.of(saved!, size: 44, playAnimation: playing)),
      ), AppState(), size: const Size(400, 400), platform: 'desktop');
      await showFace(false);
      final raw = find.descendant(of: find.byType(CircleFace), matching: find.byType(RawImage));
      final images = find.descendant(of: find.byType(CircleFace), matching: find.byType(Image));
      expect(tester.widgetList<Image>(images).first.image, isA<MemoryImage>());
      await showFace(false, playing: true);
      expect(tester.widgetList<Image>(images).first.image, isA<ResizeImage>());
      ui.Image? frame() => raw.evaluate().length == 1 ? tester.widget<RawImage>(raw).image : null;
      // Some codecs return a full-resolution animation even when given a target width.
      await until(tester, () => frame() != null && images.evaluate().length == 1, 'decoded APNG');
      expect(tester.getSize(raw), const Size.square(44));
      final first = frame();
      await until(tester, () => frame() != null && frame() != first, 'next frame');
      await showFace(false, playing: false);
      expect(tester.widgetList<Image>(images).first.image, isA<MemoryImage>());
      await showFace(true, playing: true);
      expect(tester.widgetList<Image>(images).first.image, isA<MemoryImage>());
      await until(tester, () => frame()?.width == CircleFace.sharpTo(saved!.picture!), 'still preview');
    });

    testWidgets('the Alpha Testers APNG uploads intact with a still manifest preview', (tester) async {
      final source = File('test/fixtures/alpha-testers.apng');
      final original = source.readAsBytesSync();
      Uint8List? uploaded;
      String? poster;
      bool? set;
      await ask(tester, (context) async {
        set = await chooseCircleBanner(
          context,
          circle,
          choose: () async => [source.path],
          up: (c, file, name) async {
            expect(name, 'banner.apng');
            uploaded = file.readAsBytesSync();
            return {'id': 'ab' * 16, 'n': name, 'z': file.lengthSync()};
          },
          change: (c, {picture, pictureFile, banner, bannerFile}) async {
            poster = banner;
            return true;
          },
        );
      });
      await until(tester, () => _key('picture-crop').evaluate().isNotEmpty, 'crop');
      await tester.tap(_key('picture-crop-use'));
      await until(tester, () => set != null, 'upload');
      expect(set, isTrue);
      expect(uploaded, orderedEquals(original));
      expect(img.decodeImage(base64Decode(poster!))!.numFrames, 1);
      await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(uploaded!, targetWidth: 480);
        expect([codec.frameCount, codec.repetitionCount], [144, -1]);
        codec.dispose();
      });
    });

    testWidgets('a banner: positioned, sent whole from a copy of the app\'s own, and the picture chosen left as it was', (tester) async {
      final folder = (await tester.runAsync(() async => Directory.systemTemp.createTempSync('own-pictures-')))!;
      addTearDown(() => folder.deleteSync(recursive: true));
      final own = File('${folder.path}/Holiday banner.jpg')..writeAsBytesSync((await tester.runAsync(() async => art(2400, 1600)))!);
      final before = own.readAsBytesSync();
      final sent = <({String path, String name, int width, int height})>[];
      String? standIn;
      Map<String, Object?>? named;
      bool? set;
      await ask(tester, (context) async {
        set = await chooseCircleBanner(
          context,
          circle,
          choose: () async => [own.path],
          up: (c, file, name) async {
            final d = img.decodeImage(file.readAsBytesSync())!;
            sent.add((path: file.path, name: name, width: d.width, height: d.height));
            return {'id': 'ab' * 16, 'n': name, 'z': file.lengthSync()};
          },
          change: (c, {picture, pictureFile, banner, bannerFile}) async {
            standIn = banner;
            named = bannerFile;
            return true;
          },
        );
      });
      await until(tester, () => _key('picture-crop').evaluate().isNotEmpty, 'the window to position it under');
      expect(find.text('Position your banner'), findsOneWidget);
      await tester.tap(_key('picture-crop-use'));
      await until(tester, () => set != null, 'the banner to be set');

      expect(set, isTrue);
      expect(sent, hasLength(1));
      // The band chosen (the middle, three to one, of 2400 by 1600), every pixel of it.
      expect([sent.single.name, sent.single.width, sent.single.height], ['banner.jpg', 2400, 800]);
      expect(sent.single.path, isNot(own.path), reason: 'what goes up is a file the app made');
      expect(File(sent.single.path).existsSync(), isFalse, reason: 'and lets go of once it is up');
      expect(named, {'id': 'ab' * 16, 'n': 'banner.jpg', 'z': isA<int>()});
      expect(isJpeg(base64.decode(standIn!)), isTrue);
      expect(shown(standIn!).width, greaterThanOrEqualTo(300));
      // The person's own picture: still there, and not a byte of it changed.
      expect(own.existsSync(), isTrue);
      expect(own.readAsBytesSync(), before);
      expect(find.text('Banner set'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
    });

    testWidgets('a picture for its face: a round window, the square chosen whole, and the stand-in with its file', (tester) async {
      final folder = (await tester.runAsync(() async => Directory.systemTemp.createTempSync('own-pictures-')))!;
      addTearDown(() => folder.deleteSync(recursive: true));
      final own = File('${folder.path}/logo.png')..writeAsBytesSync((await tester.runAsync(() async => art(1500, 1000)))!);
      final sent = <({String name, int width, int height})>[];
      String? standIn;
      Map<String, Object?>? named;
      bool? set;
      await ask(tester, (context) async {
        set = await chooseCirclePicture(
          context,
          circle,
          choose: () async => [own.path],
          up: (c, file, name) async {
            final d = img.decodeImage(file.readAsBytesSync())!;
            sent.add((name: name, width: d.width, height: d.height));
            return {'id': 'cd' * 16, 'n': name};
          },
          change: (c, {picture, pictureFile, banner, bannerFile}) async {
            standIn = picture;
            named = pictureFile;
            return true;
          },
        );
      });
      await until(tester, () => _key('picture-crop').evaluate().isNotEmpty, 'the window to position it under');
      expect(find.text('Position your picture'), findsOneWidget);
      await tester.tap(_key('picture-crop-use'));
      await until(tester, () => set != null, 'the picture to be set');
      expect(set, isTrue);
      expect(sent.single, (name: 'picture.jpg', width: 1000, height: 1000), reason: 'the middle square, at the picture\'s own size');
      expect([shown(standIn!).width, named?['n']], [256, 'picture.jpg']);
      expect(own.existsSync(), isTrue);
      await tester.pump(const Duration(seconds: 8));
    });

    testWidgets('one that can\'t be used says why: not a picture, a full copy that didn\'t go up, a circle that can\'t be changed', (tester) async {
      final folder = (await tester.runAsync(() async => Directory.systemTemp.createTempSync('own-pictures-')))!;
      addTearDown(() => folder.deleteSync(recursive: true));
      final drawing = File('${folder.path}/drawing.svg')..writeAsStringSync('<svg xmlns="http://www.w3.org/2000/svg"/>');
      final photo = File('${folder.path}/photo.jpg')..writeAsBytesSync((await tester.runAsync(() async => art(1200, 800)))!);
      // Not a picture this device reads: named, and nothing is asked of the circle.
      var changed = 0;
      bool? set;
      await ask(tester, (context) async {
        set = await chooseCircleBanner(context, circle, choose: () async => [drawing.path], up: (c, f, n) async => {}, change: (c, {picture, pictureFile, banner, bannerFile}) async {
          changed++;
          return true;
        });
      });
      await until(tester, () => set != null, 'it to be turned away');
      expect([set, changed], [false, 0]);
      expect(find.text('drawing.svg isn\'t a picture this device can read. Try a JPEG or a PNG.'), findsOneWidget);
      expect(_key('picture-crop'), findsNothing);
      await tester.pump(const Duration(seconds: 8));

      // The full copy doesn't go up: the banner is still set, from its stand-in, and what the relay said is told.
      Map<String, Object?>? named = {'unset': 1};
      set = null;
      await ask(tester, (context) async {
        set = await chooseCircleBanner(context, circle, choose: () async => [photo.path], up: (c, f, n) async => throw StateError('This space is full.'), change: (c, {picture, pictureFile, banner, bannerFile}) async {
          named = bannerFile;
          return banner != null;
        });
      });
      await until(tester, () => _key('picture-crop').evaluate().isNotEmpty, 'the window');
      await tester.tap(_key('picture-crop-use'));
      await until(tester, () => set != null, 'the banner to be set');
      expect([set, named], [true, isNull]);
      expect(find.text('The banner is set, but its full-size copy didn\'t go up: This space is full.. Choose it again to try once more.'), findsNothing, reason: 'said once, without a doubled stop');
      expect(find.textContaining('its full-size copy didn\'t go up: This space is full'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));

      // The circle can't be changed from here: said, and why.
      set = null;
      await ask(tester, (context) async {
        set = await chooseCircleBanner(context, circle, choose: () async => [photo.path], up: (c, f, n) async => {'id': 'ab' * 16}, change: (c, {picture, pictureFile, banner, bannerFile}) async => false);
      });
      await until(tester, () => _key('picture-crop').evaluate().isNotEmpty, 'the window');
      await tester.tap(_key('picture-crop-use'));
      await until(tester, () => set != null, 'it to be refused');
      expect(set, isFalse);
      expect(find.textContaining('The banner couldn\'t be set:'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
    });

    testWidgets('thought better of at the window: nothing is sent and nothing changed', (tester) async {
      final folder = (await tester.runAsync(() async => Directory.systemTemp.createTempSync('own-pictures-')))!;
      addTearDown(() => folder.deleteSync(recursive: true));
      final own = File('${folder.path}/photo.jpg')..writeAsBytesSync((await tester.runAsync(() async => art(1200, 800)))!);
      var asked = 0;
      bool? set;
      await ask(tester, (context) async {
        set = await chooseCircleBanner(context, circle, choose: () async => [own.path], up: (c, f, n) async {
          asked++;
          return {};
        }, change: (c, {picture, pictureFile, banner, bannerFile}) async {
          asked++;
          return true;
        });
      });
      await until(tester, () => _key('picture-crop').evaluate().isNotEmpty, 'the window');
      await tester.tap(_key('picture-crop-cancel'));
      await until(tester, () => set != null, 'it to be let go');
      expect([set, asked], [false, 0]);
      expect(own.existsSync(), isTrue);
    });
  });
}
