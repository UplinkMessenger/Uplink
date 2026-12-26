// The sixth performance audit, batch "pictures": what each finding costs, counted.
//
// Each measurement prints one line, `PERF|<finding>|<what was counted>|<number>|<unit>`. The counts are exact; a line
// in milliseconds is a noisy timing on a busy machine and nothing is asserted of it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/me/picture_make.dart' show ProfilePicture;
import 'package:ghost_messaging/me/pictures.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys, NetCrypto;
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent, KeysSigner;
import 'package:uplink_crypto/packet.dart' show Envelope;
import 'package:ghost_messaging/ui/circles/circle_face.dart';
import 'package:ghost_messaging/files/ui/file_preview.dart' show FilePreviewScreen;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show SpacePicture;
import 'package:ghost_messaging/ui/shell/nav_bar.dart' show NavItem;
import 'package:ghost_messaging/ui/shell/nav_rail.dart';
import 'package:ghost_messaging/ui/people/picture_crop.dart';
import 'package:ghost_messaging/ui/chat/picture_overlay.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show GlacierContext;
import 'package:image/image.dart' as img;

import '../support/list_harness.dart';
import '../support/space_call_harness.dart';

void _perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// A PNG, [side] square, of one flat colour.
Uint8List _png(int side, [int colour = 0x336699]) {
  final im = img.Image(width: side, height: side, numChannels: 4);
  img.fill(im, color: img.ColorRgba8(colour >> 16 & 0xFF, colour >> 8 & 0xFF, colour & 0xFF, 255));
  return Uint8List.fromList(img.encodePng(im, level: 1));
}

final Uint8List _small = _png(256);

/// A circle's stand-in picture as long as one may be (24,000 characters of base64): a PNG 256 across, so a rail's face
/// is drawn from it alone, and after it bytes that differ with [i], as each circle's picture differs from the next.
String _standIn(int i) {
  final bytes = Uint8List(18000)..setRange(0, _small.length, _small);
  var x = 0x9E3779B9 ^ (i * 7919);
  for (var k = _small.length; k < bytes.length; k++) {
    x = (x * 1103515245 + 12345) & 0x7FFFFFFF;
    bytes[k] = (x >> 16) & 0xFF;
  }
  return base64Encode(bytes);
}

/// A full picture's entry as a manifest carries it (`pf`), belonging to [picture].
Map<String, Object?> _fullOf(String picture) => {
      'id': 'be' * 16,
      'n': 'badge.png',
      'z': 500,
      'm': 'image/png',
      'k': base64Encode(Uint8List(32)),
      'p': base64Encode(Uint8List(8)),
      'u': 'Someone',
      'at': 1,
      'of': CircleManifest.pictureMark(picture),
    };

/// A circle with a picture set since 0.12.52: a stand-in and its full picture's entry.
Circle _pictured(int i) {
  final picture = _standIn(i), n = i.toRadixString(16).padLeft(2, '0');
  return Circle(
    seed: n * 32,
    owner: '',
    manifest: CircleManifest(
      owner: '',
      version: 1,
      name: 'Circle $i',
      hue: 'indigo',
      icon: 'sparkles',
      picture: picture,
      spaces: [CircleSpace(seed: '${n}aa' * 16, name: 'General', kind: SpaceKind.text)],
      extra: {'pf': _fullOf(picture)},
    ),
  );
}

/// Lets a picture be decoded: real time for the engine, then a frame, until [done].
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'waited three seconds');
}

/// A page with one thing to press, which does [open], over [under].
Widget _presser(void Function(BuildContext context) open, {Widget? under}) => Builder(
      builder: (context) => Stack(children: [
        if (under != null) Align(alignment: Alignment.topLeft, child: under),
        Positioned.fill(child: GestureDetector(key: const ValueKey('open'), behavior: HitTestBehavior.opaque, onTap: () => open(context), child: const SizedBox.expand())),
      ]),
    );

class _KeptBuddies implements BuddiesPort {
  _KeptBuddies(this.list);
  final List<Buddy> list;
  @override
  Future<({String id, String key})> me() async => (id: 'me', key: 'k');
  @override
  String? get username => 'matt';
  @override
  String get displayName => 'Matt';
  @override
  String get bio => '';
  @override
  Future<({String id, String key})?> whois(String username) async => null;
  @override
  Future<void> keep(String json) async {}
  @override
  Future<String> kept() async => jsonEncode([for (final b in list) b.toJson()]);
  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async => true;
  @override
  Stream<({String from, Envelope envelope})> get received => const Stream.empty();
  @override
  Stream<({String from, Envelope envelope})> get greetings => const Stream.empty();
}

/// A room's route that keeps what was said in it, opened.
class _Route implements VoiceRoute {
  _Route(this.me, this.key);
  @override
  final String me;
  final List<int> key;
  final said = <Map<String, dynamic>>[];
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {
    final clear = NetCrypto.open(key, bytes);
    if (clear != null) said.add((jsonDecode(utf8.decode(clear)) as Map).cast<String, dynamic>());
  }

  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

/// Base64 of [length] characters that differs with [seed]: a profile picture's weight, not its looks.
String _weight(int length, int seed) {
  final bytes = Uint8List(length ~/ 4 * 3);
  var x = 0x2545F491 ^ (seed * 104729);
  for (var k = 0; k < bytes.length; k++) {
    x = (x * 1103515245 + 12345) & 0x7FFFFFFF;
    bytes[k] = (x >> 16) & 0xFF;
  }
  return base64Encode(bytes);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ---------------------------------------------------------------------------------------------------------------
  group('lens-images1: a circle\'s face and its picture\'s mark', () {
    test('reading a manifest\'s full picture 1,000 times', () {
      final picture = _standIn(1);
      expect(picture.length, 24000);
      final m = CircleManifest(owner: '', version: 1, name: 'Night Owls', picture: picture, extra: {'pf': _fullOf(picture)});
      CircleManifest.pictureMarksMade = 0;
      final clock = Stopwatch()..start();
      for (var i = 0; i < 1000; i++) {
        expect(m.pictureFile, isNotNull);
      }
      clock.stop();
      _perf('lens-images1', 'SHA-256 runs for 1,000 reads of one circle\'s pictureFile (24,000-character picture)', CircleManifest.pictureMarksMade, 'hashes');
      _perf('lens-images1', 'time for those 1,000 reads (noisy timing)', clock.elapsedMilliseconds, 'ms');
      expect(CircleManifest.pictureMarksMade, 1, reason: 'hashed the first time it is asked for, and kept (1,000 before)');
      // A manifest made from it has the mark to work out once more, for itself.
      final renamed = m.next(name: 'Owls');
      CircleManifest.pictureMarksMade = 0;
      for (var i = 0; i < 10; i++) {
        expect(renamed.pictureFile, isNotNull);
      }
      expect(CircleManifest.pictureMarksMade, 1);
      // One with no full picture's entry never hashes at all.
      final plain = CircleManifest(owner: '', version: 1, name: 'Plain', picture: picture);
      CircleManifest.pictureMarksMade = 0;
      expect(plain.pictureFile, isNull);
      expect(CircleManifest.pictureMarksMade, 0);
    });

    test('the full picture still belongs to its own stand-in alone', () {
      final picture = _standIn(1), other = _standIn(2);
      final m = CircleManifest(owner: '', version: 1, name: 'Night Owls', picture: picture, extra: {'pf': _fullOf(picture)});
      expect(m.pictureFile?['n'], 'badge.png');
      expect(m.pictureFile?['of'], CircleManifest.pictureMark(picture));
      // Renamed: a new manifest, the same picture, still its full one.
      expect(m.next(name: 'Owls').pictureFile, isNotNull);
      // The picture changed by a build that does not know of the entry: the entry is another picture's, so none.
      expect(m.next(picture: other).pictureFile, isNull);
      expect(CircleManifest(owner: '', version: 1, name: 'x', picture: other, extra: {'pf': _fullOf(picture)}).pictureFile, isNull);
      // Changed with its entry: the new one's.
      final changed = m.next(picture: other, extra: {'pf': {..._fullOf(other), 'n': 'new.png'}});
      expect(changed.pictureFile?['n'], 'new.png');
      // No picture, or no entry: none.
      expect(CircleManifest(owner: '', version: 1, name: 'x', extra: {'pf': _fullOf(picture)}).pictureFile, isNull);
      expect(CircleManifest(owner: '', version: 1, name: 'x', picture: picture).pictureFile, isNull);
      // Read back from what was written, it is the same.
      final back = CircleManifest.fromJson({'b': m.raw});
      expect(back?.pictureFile?['n'], 'badge.png');
    });

    testWidgets('the rail built again 20 times over 10 pictured circles', (tester) async {
      ListPhone(const []).install();
      final state = AppState();
      CircleManifest.pictureMarksMade = 0;
      final circles = [for (var i = 0; i < 10; i++) _pictured(i)];
      final sheet = await loadSheet(tester);
      final again = ValueNotifier(0);
      addTearDown(again.dispose);
      await pumpScreen(
        tester,
        sheet,
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Builder(
            builder: (context) => SizedBox(
              width: NavRail.width(context.tokens),
              // As the shell's is: a new rail, with new rings, each time anything it listens to says so.
              child: ListenableBuilder(
                listenable: again,
                builder: (context, _) => NavRail(
                  circles: circles,
                  openCircle: null,
                  home: const NavItem(id: 'messages', icon: Lucide.plus, label: 'Home'),
                  items: const [],
                  active: 'messages',
                  onSelect: (_) {},
                  onCircle: (_) {},
                  onCircleMenu: (_, _) {},
                  order: RailOrder.of(state),
                ),
              ),
            ),
          ),
        ),
        state,
        size: const Size(1000, 1000),
        platform: 'desktop',
      );
      final faces = find.byType(CircleFace).evaluate().length;
      expect(faces, 10, reason: 'every circle\'s ring is on the rail');
      expect(CircleManifest.pictureMarksMade, 10 * 2, reason: 'made for the test (10), then once for each circle as it is first drawn');
      CircleManifest.pictureMarksMade = 0;
      for (var i = 0; i < 20; i++) {
        again.value++;
        await tester.pump();
      }
      _perf('lens-images1', 'SHA-256 runs for 20 rebuilds of the rail with 10 pictured circles', CircleManifest.pictureMarksMade, 'hashes');
      expect(CircleManifest.pictureMarksMade, 0, reason: 'each circle\'s mark was kept at its first drawing (200 before)');
      expect(find.byType(CircleFace), findsNWidgets(10));
      expect(tester.takeException(), isNull);
    });
  });

  // ---------------------------------------------------------------------------------------------------------------
  group('lens-images2: a picture opened full screen, once it is closed', () {
    late Uint8List big;
    setUpAll(() => big = _png(1000));
    setUp(() {
      imageCache.clear();
      imageCache.clearLiveImages();
    });

    Future<void> close(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('picture-overlay-close')));
      await settle(tester);
      expect(find.byKey(const ValueKey('picture-overlay')), findsNothing);
    }

    testWidgets('from its bytes', (tester) async {
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, _presser((context) => showPictureOverlay(context, bytes: big, title: 'Maya Chen')), AppState(), size: const Size(1100, 760), platform: 'desktop');
      await tester.tap(find.byKey(const ValueKey('open')));
      await settle(tester);
      await _until(tester, () => imageCache.currentSizeBytes > 0);
      expect(imageCache.currentSizeBytes, 4000000, reason: 'decoded whole while it is looked at');
      final shown = find.descendant(of: find.byKey(const ValueKey('picture-overlay')), matching: find.byType(RawImage));
      expect(tester.widget<RawImage>(shown).image?.width, 1000, reason: 'drawn at its own size, to zoom into');
      await close(tester);
      _perf('lens-images2', 'decoded bytes left in the image cache after the full-screen picture closed (1000x1000, from bytes)', imageCache.currentSizeBytes, 'bytes');
      _perf('lens-images2', 'the picture still in the image cache after it closed (from bytes)', imageCache.containsKey(MemoryImage(big)) ? 1 : 0, 'entries');
      expect(imageCache.currentSizeBytes, 0, reason: 'let go of with the page (4,000,000 before)');
      expect(imageCache.containsKey(MemoryImage(big)), isFalse);
      expect(imageCache.liveImageCount, 0, reason: 'and nothing holds it any more');
    });

    testWidgets('from its file', (tester) async {
      final dir = Directory.systemTemp.createTempSync('perf-pictures-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/big.png';
      File(path).writeAsBytesSync(big);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, _presser((context) => showPictureOverlay(context, path: path, title: 'big.png')), AppState(), size: const Size(1100, 760), platform: 'desktop');
      await tester.tap(find.byKey(const ValueKey('open')));
      await settle(tester);
      await _until(tester, () => imageCache.currentSizeBytes > 0);
      expect(imageCache.currentSizeBytes, 4000000);
      await close(tester);
      _perf('lens-images2', 'decoded bytes left in the image cache after the full-screen picture closed (1000x1000, from a file)', imageCache.currentSizeBytes, 'bytes');
      _perf('lens-images2', 'the picture still in the image cache after it closed (from a file)', imageCache.containsKey(FileImage(File(path))) ? 1 : 0, 'entries');
      expect(imageCache.currentSizeBytes, 0, reason: 'let go of with the page (4,000,000 before)');
      expect(imageCache.containsKey(FileImage(File(path))), isFalse);
      expect(imageCache.liveImageCount, 0);
    });

    testWidgets('from a file that comes while it is open', (tester) async {
      final dir = Directory.systemTemp.createTempSync('perf-pictures-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/late.png';
      File(path).writeAsBytesSync(big);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, _presser((context) => showPictureOverlay(context, coming: Future<String?>.delayed(const Duration(milliseconds: 300), () => path), title: 'late.png')), AppState(), size: const Size(1100, 760), platform: 'desktop');
      await tester.tap(find.byKey(const ValueKey('open')));
      await settle(tester);
      await _until(tester, () => imageCache.currentSizeBytes > 0);
      expect(imageCache.currentSizeBytes, 4000000);
      await close(tester);
      _perf('lens-images2', 'decoded bytes left in the image cache after the full-screen picture closed (1000x1000, its file came late)', imageCache.currentSizeBytes, 'bytes');
      expect(imageCache.currentSizeBytes, 0, reason: 'the file it turned out to be, not the one it was opened with (4,000,000 before)');
      expect(imageCache.containsKey(FileImage(File(path))), isFalse);
    });

    testWidgets('closed before it was decoded, it is not kept once it is', (tester) async {
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, _presser((context) => showPictureOverlay(context, bytes: big)), AppState(), size: const Size(1100, 760), platform: 'desktop');
      await tester.tap(find.byKey(const ValueKey('open')));
      await settle(tester);
      expect(imageCache.currentSizeBytes, 0, reason: 'no time given to decode it yet');
      expect(imageCache.containsKey(MemoryImage(big)), isTrue, reason: 'asked for, and on its way');
      await close(tester);
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(imageCache.containsKey(MemoryImage(big)), isFalse);
      expect(imageCache.currentSizeBytes, 0, reason: 'decoded for nobody, and kept by nobody');
      expect(imageCache.liveImageCount, 0);
    });

    testWidgets('the row it was opened from keeps its own small picture', (tester) async {
      final sheet = await loadSheet(tester);
      // As a chat's row draws it: the same bytes, decoded at the row's width.
      await pumpScreen(tester, sheet, _presser((context) => showPictureOverlay(context, bytes: big), under: Image.memory(big, key: const ValueKey('row'), cacheWidth: 200, width: 100, height: 100)), AppState(), size: const Size(1100, 760), platform: 'desktop');
      await _until(tester, () => imageCache.currentSizeBytes > 0);
      late Object rowKey;
      ResizeImage(MemoryImage(big), width: 200).obtainKey(ImageConfiguration.empty).then((k) => rowKey = k);
      expect(imageCache.containsKey(rowKey), isTrue);
      expect(imageCache.currentSizeBytes, 200 * 200 * 4);
      final before = tester.widget<RawImage>(find.descendant(of: find.byKey(const ValueKey('row')), matching: find.byType(RawImage))).image!;
      await tester.tap(find.byKey(const ValueKey('open')));
      await settle(tester);
      await _until(tester, () => imageCache.currentSizeBytes > 200 * 200 * 4);
      expect(imageCache.currentSizeBytes, 200 * 200 * 4 + 4000000);
      await close(tester);
      expect(imageCache.containsKey(rowKey), isTrue, reason: 'the row\'s picture is another entry, and stays');
      final after = tester.widget<RawImage>(find.descendant(of: find.byKey(const ValueKey('row')), matching: find.byType(RawImage))).image;
      expect(after, isNotNull);
      expect(after!.isCloneOf(before), isTrue, reason: 'the row never let go of its picture');
      _perf('lens-images2', 'decoded bytes left in the image cache after the overlay closed over a row drawing the same picture small', imageCache.currentSizeBytes, 'bytes');
      expect(imageCache.currentSizeBytes, 200 * 200 * 4, reason: 'the row\'s alone (4,160,000 before)');
      expect(imageCache.containsKey(MemoryImage(big)), isFalse);
    });

    testWidgets('opened again after closing, it is shown again', (tester) async {
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, _presser((context) => showPictureOverlay(context, bytes: big)), AppState(), size: const Size(1100, 760), platform: 'desktop');
      for (var time = 0; time < 2; time++) {
        await tester.tap(find.byKey(const ValueKey('open')));
        await settle(tester);
        final shown = find.descendant(of: find.byKey(const ValueKey('picture-overlay')), matching: find.byType(RawImage));
        await _until(tester, () => shown.evaluate().isNotEmpty && tester.widget<RawImage>(shown).image != null);
        expect(tester.widget<RawImage>(shown).image!.width, 1000);
        await close(tester);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('a picture chosen for a profile, once the crop card is gone', (tester) async {
      final sheet = await loadSheet(tester);
      Object? got = 'unasked';
      await pumpScreen(tester, sheet, _presser((context) async => got = await showPictureCrop(context, big)), AppState(), size: const Size(800, 700), platform: 'desktop');
      await tester.tap(find.byKey(const ValueKey('open')));
      await _until(tester, () => find.byKey(const ValueKey('picture-crop')).evaluate().isNotEmpty);
      await settle(tester);
      await _until(tester, () => imageCache.currentSizeBytes > 0);
      expect(imageCache.currentSizeBytes, 4000000);
      await tester.tap(find.byKey(const ValueKey('picture-crop-use')));
      await settle(tester);
      expect(find.byKey(const ValueKey('picture-crop')), findsNothing);
      expect(got, isA<Rect>(), reason: 'the square chosen is still given back');
      _perf('lens-images2', 'decoded bytes left in the image cache after the crop card closed (1000x1000)', imageCache.currentSizeBytes, 'bytes');
      _perf('lens-images2', 'the picked picture still in the image cache after the crop card closed', imageCache.containsKey(MemoryImage(big)) ? 1 : 0, 'entries');
      expect(imageCache.currentSizeBytes, 0, reason: 'let go of with the card (4,000,000 before)');
      expect(imageCache.containsKey(MemoryImage(big)), isFalse);
      expect(imageCache.liveImageCount, 0);
    });

    testWidgets('a picture in a Files space, once its page is gone', (tester) async {
      const space = VoiceChannel(seed: '9191919191919191919191919191919191919191919191919191919191919191', name: 'Drop box', kind: SpaceKind.files);
      final dir = Directory.systemTemp.createTempSync('perf-pictures-files');
      final store = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: dir);
      addTearDown(() async {
        await tester.runAsync(store.clear);
        dir.deleteSync(recursive: true);
      });
      final f = SpaceFile(id: '1'.padLeft(32, '0'), name: 'big.png', size: big.length, mime: 'image/png', sha: '', key: Uint8List(32), prefix: Uint8List(8), by: 'maya', byName: 'Maya', at: 3);
      File(store.cachedPath(f))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(big);
      store.put(space, [f]);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, FilePreviewScreen(channel: space, file: f, store: store), AppState());
      await _until(tester, () => imageCache.currentSizeBytes > 0);
      expect(imageCache.currentSizeBytes, 4000000);
      expect(tester.widgetList<RawImage>(find.byType(RawImage)).any((r) => r.image?.width == 1000), isTrue, reason: 'the picture itself is on the page');
      // The window made narrower and back: each width is its own decoding.
      tester.view.physicalSize = const Size(700, 1784);
      await tester.pump();
      await _until(tester, () => imageCache.currentSizeBytes > 4000000);
      final narrow = imageCache.currentSizeBytes;
      tester.view.physicalSize = const Size(824, 1784);
      await tester.pump();
      await settle(tester);
      expect(tester.widgetList<RawImage>(find.byType(RawImage)).any((r) => r.image?.width == 1000), isTrue, reason: 'back at the first width, the picture decoded for it is still there to draw');
      _perf('lens-images2', 'decoded bytes in the image cache while a Files picture is open, after one change of width', narrow, 'bytes');
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
      _perf('lens-images2', 'decoded bytes left in the image cache after a Files picture\'s page closed (1000x1000, two widths)', imageCache.currentSizeBytes, 'bytes');
      expect(narrow, 8000000, reason: 'while the page is open, each width it had is kept, as before');
      expect(imageCache.currentSizeBytes, 0, reason: 'every width let go of with the page (8,000,000 before)');
      expect(imageCache.liveImageCount, 0);
    });

    testWidgets('a picture drawn at one size by a widget that stays is still that widget\'s when another page closes', (tester) async {
      // Two overlays could not be open on one picture, but a picture can be drawn whole elsewhere under the same name
      // in the cache: letting go of the page's must not take it from under a widget still drawing it.
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, _presser((context) => showPictureOverlay(context, bytes: big), under: Image.memory(big, key: const ValueKey('whole'), width: 100, height: 100)), AppState(), size: const Size(1100, 760), platform: 'desktop');
      await _until(tester, () => imageCache.currentSizeBytes > 0);
      final whole = find.descendant(of: find.byKey(const ValueKey('whole')), matching: find.byType(RawImage));
      final before = tester.widget<RawImage>(whole).image!;
      await tester.tap(find.byKey(const ValueKey('open')));
      await settle(tester);
      await close(tester);
      expect(tester.widget<RawImage>(whole).image!.isCloneOf(before), isTrue, reason: 'still drawn, from the same decoding');
      // Asked for again (as a rebuild under a changed screen asks), it is found, not decoded a second time.
      final stream = MemoryImage(big).resolve(ImageConfiguration.empty);
      ImageInfo? got;
      final listener = ImageStreamListener((info, _) => got = info);
      stream.addListener(listener);
      expect(got, isNotNull, reason: 'there at once');
      expect(got!.image.isCloneOf(before), isTrue);
      got!.dispose();
      stream.removeListener(listener);
    });

    testWidgets('a Files picture drawn again at a width it had before is there at once', (tester) async {
      const space = VoiceChannel(seed: '9292929292929292929292929292929292929292929292929292929292929292', name: 'Drop box', kind: SpaceKind.files);
      final dir = Directory.systemTemp.createTempSync('perf-pictures-files');
      final store = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: dir);
      addTearDown(() async {
        await tester.runAsync(store.clear);
        dir.deleteSync(recursive: true);
      });
      // Wider than any window here, so each window width decodes it at a size of its own.
      final wide = _png(2400);
      final f = SpaceFile(id: '2'.padLeft(32, '0'), name: 'wide.png', size: wide.length, mime: 'image/png', sha: '', key: Uint8List(32), prefix: Uint8List(8), by: 'maya', byName: 'Maya', at: 3);
      File(store.cachedPath(f))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(wide);
      store.put(space, [f]);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, FilePreviewScreen(channel: space, file: f, store: store), AppState());
      bool drawn(int width) => tester.widgetList<RawImage>(find.byType(RawImage)).any((r) => r.image?.width == width);
      await _until(tester, () => drawn(1648));
      tester.view.physicalSize = const Size(700, 1784);
      await tester.pump();
      await _until(tester, () => drawn(1400));
      tester.view.physicalSize = const Size(824, 1784);
      // No time given to decode anything: a frame, and it is drawn from what was kept.
      await tester.pump();
      await tester.pump();
      expect(drawn(1648), isTrue, reason: 'kept while the page is open, as before');
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
      expect(imageCache.currentSizeBytes, 0, reason: 'both widths let go of with the page');
    });
  });

  // ---------------------------------------------------------------------------------------------------------------
  group('lens-images4: faces in a space as pictures arrive', () {
    late int builds;
    late Map<String, String?> given;

    /// 40 faces of [room]: those of [ids].
    Widget faces(HangoutRoom room, List<String> ids) => Wrap(children: [
          for (final id in ids)
            SpacePicture(
              key: ValueKey('face-$id'),
              room: room,
              id: id,
              builder: (context, picture) {
                builds++;
                given[id] = picture;
                return SizedBox(width: 10, height: 10, child: picture == null ? null : const ColoredBox(color: Color(0xFF00FF00)));
              },
            ),
        ]);

    setUp(() {
      builds = 0;
      given = {};
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    });

    tearDown(() {
      for (var i = 0; i < 40; i++) {
        ProfilePictures.instance.keep('a$i', '');
        ProfilePictures.instance.keep('z$i', '');
      }
    });

    testWidgets('30 other people\'s pictures arrive under 40 faces; then one of the 40\'s own', (tester) async {
      final h = await SpaceHarness.load(tester);
      final buddies = Buddies(_KeptBuddies(const []));
      await tester.runAsync(buddies.start);
      Buddies.instance = buddies;
      addTearDown(() => Buddies.instance = null);
      final room = h.room();
      final ids = [for (var i = 0; i < 40; i++) 'a$i'];
      await pumpScreen(tester, h.sheet, faces(room, ids), AppState());
      expect(given.length, 40);
      expect(given.values.every((p) => p == null), isTrue);
      builds = 0;
      for (var i = 0; i < 30; i++) {
        ProfilePictures.instance.keep('z$i', _weight(400, i));
        await tester.pump();
      }
      _perf('lens-images4', 'face builder runs when 30 other people\'s pictures arrive under 40 mounted faces', builds, 'builds');
      expect(builds, 0, reason: 'none of the 40 has a new picture (1,200 before)');

      // One of the 40's own picture comes: that face has it.
      builds = 0;
      final picture = _weight(400, 99);
      ProfilePictures.instance.keep('a0', picture);
      await tester.pump();
      _perf('lens-images4', 'face builder runs when the picture of one of the 40 arrives', builds, 'builds');
      expect(builds, 1, reason: 'that face alone (40 before)');
      expect(given['a0'], picture, reason: 'their face is given their picture');
      expect(find.descendant(of: find.byKey(const ValueKey('face-a0')), matching: find.byType(ColoredBox)), findsOneWidget);
      expect(given['a1'], isNull);

      // Changed for another, and taken away: followed each time.
      final second = _weight(400, 100);
      ProfilePictures.instance.keep('a0', second);
      await tester.pump();
      expect(given['a0'], second);
      ProfilePictures.instance.keep('a0', '');
      await tester.pump();
      expect(given['a0'], isNull);
      expect(find.descendant(of: find.byKey(const ValueKey('face-a0')), matching: find.byType(ColoredBox)), findsNothing);
    });

    testWidgets('friends say something with their pictures unchanged; then a friend\'s picture comes', (tester) async {
      final h = await SpaceHarness.load(tester);
      final friendPicture = _weight(400, 7);
      final port = _KeptBuddies([Buddy(username: 'maya', id: 'a3', key: 'k', name: 'Maya Chen', picture: friendPicture)]);
      final buddies = Buddies(port);
      await tester.runAsync(buddies.start);
      // A friend's picture is kept for everyone's screens too (Buddies -> ProfilePictures); here the face is drawn from
      // the friend's own, as for one who is away.
      ProfilePictures.instance.keep('a3', '');
      Buddies.instance = buddies;
      addTearDown(() => Buddies.instance = null);
      final room = h.room();
      final ids = [for (var i = 0; i < 40; i++) 'a$i'];
      await pumpScreen(tester, h.sheet, faces(room, ids), AppState());
      expect(given['a3'], friendPicture, reason: 'a friend away: the picture they sent');
      builds = 0;
      for (var i = 0; i < 10; i++) {
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        buddies.notifyListeners();
        await tester.pump();
      }
      _perf('lens-images4', 'face builder runs for 10 friends\' notices with no picture changed, under 40 mounted faces', builds, 'builds');
      expect(builds, 0, reason: 'no face has a new picture (400 before)');

      // Her picture changes in the list: her face follows.
      final newer = _weight(400, 8);
      buddies.all = [Buddy(username: 'maya', id: 'a3', key: 'k', name: 'Maya Chen', picture: newer)];
      builds = 0;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      buddies.notifyListeners();
      await tester.pump();
      _perf('lens-images4', 'face builder runs when one friend\'s picture changes, under 40 mounted faces', builds, 'builds');
      expect(builds, 1, reason: 'her face alone (40 before)');
      expect(given['a3'], newer);
      // No longer a friend: no picture of theirs.
      buddies.all = [];
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      buddies.notifyListeners();
      await tester.pump();
      expect(given['a3'], isNull);
    });

    testWidgets('this person\'s own profile changes under 40 faces, one of them their own', (tester) async {
      final h = await SpaceHarness.load(tester);
      final buddies = Buddies(_KeptBuddies(const []));
      await tester.runAsync(buddies.start);
      Buddies.instance = buddies;
      addTearDown(() => Buddies.instance = null);
      await tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null));
      addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
      final room = h.room();
      final ids = [for (var i = 0; i < 39; i++) 'a$i', room.me];
      await pumpScreen(tester, h.sheet, faces(room, ids), AppState());
      expect(given[room.me], '', reason: 'their own, and they have none');
      builds = 0;
      final mine = _weight(400, 5);
      Me.instance.setPicture(ProfilePicture(sharp: mine, small: mine));
      await tester.pump();
      _perf('lens-images4', 'face builder runs when this person\'s own picture changes, under 40 mounted faces', builds, 'builds');
      expect(builds, 1, reason: 'their own face alone (40 before)');
      expect(given[room.me], mine, reason: 'their own face has the new picture');
      builds = 0;
      for (var i = 0; i < 10; i++) {
        Me.instance.setPicture(ProfilePicture(sharp: mine, small: mine));
        await tester.pump();
      }
      _perf('lens-images4', 'face builder runs for 10 notices from this person\'s profile with the picture unchanged', builds, 'builds');
      expect(builds, 0, reason: 'no face has a new picture (400 before)');
      Me.instance.setPicture(null);
      await tester.pump();
      expect(given[room.me], '', reason: 'taken away, their face is without it');
    });

    testWidgets('a face given another person draws that person', (tester) async {
      final h = await SpaceHarness.load(tester);
      final buddies = Buddies(_KeptBuddies(const []));
      await tester.runAsync(buddies.start);
      Buddies.instance = buddies;
      addTearDown(() => Buddies.instance = null);
      final room = h.room();
      final one = _weight(400, 1), two = _weight(400, 2);
      ProfilePictures.instance.keep('a1', one);
      ProfilePictures.instance.keep('a2', two);
      String? shown;
      Widget face(String id) => SpacePicture(room: room, id: id, builder: (context, picture) {
            shown = picture;
            return const SizedBox();
          });
      await pumpScreen(tester, h.sheet, face('a1'), AppState());
      expect(shown, one);
      await pumpScreen(tester, h.sheet, face('a2'), AppState());
      expect(shown, two);
      // Back to the first, whose picture has changed meanwhile.
      final newer = _weight(400, 3);
      ProfilePictures.instance.keep('a1', newer);
      await pumpScreen(tester, h.sheet, face('a1'), AppState());
      expect(shown, newer);
      // Someone here says in their greeting which picture they have: one this device has not got is not theirs.
      room.present['a1'] = const HangoutPerson('a1', name: 'Ann');
      ProfilePictures.instance.keep('z0', _weight(400, 4));
      await tester.pump();
      expect(shown, isNull, reason: 'here and saying they have none: noticed at the next arrival, as before');
      room.present.remove('a1');
    });

    testWidgets('a picture nobody answers for: asked for again at the next notice, and never by a window out of sight', (tester) async {
      final h = await SpaceHarness.load(tester);
      final buddies = Buddies(_KeptBuddies(const []));
      await tester.runAsync(buddies.start);
      Buddies.instance = buddies;
      addTearDown(() => Buddies.instance = null);
      final keys = NetKeys.generate();
      final channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'unanswered', owner: NetCrypto.hex(NetKeys.generate().public), kind: SpaceKind.text);
      final route = _Route(keys.id, channel.key);
      final room = HangoutRoom(channel: channel, route: route, name: 'Me', signer: KeysSigner(keys), store: MemoryHangoutStore()..keepRoster(channel.chatRoom, Roster.first(channel.owner)));
      await tester.runAsync(room.open);
      addTearDown(() => tester.runAsync(room.close));
      int asked() => route.said.where((m) => m['t'] == 'pic?' && m['to'] == 'a0').length;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      void notice() => buddies.notifyListeners();
      final picture = _weight(400, 31);
      room.present['a0'] = HangoutPerson('a0', name: 'Ann', pictureHash: ProfilePictures.hashOf(picture));
      await pumpScreen(tester, h.sheet, faces(room, ['a0']), AppState());
      expect(asked(), 1);
      // No answer within its six seconds: once more at the next notice, however many come together.
      await tester.pump(const Duration(seconds: 7));
      notice();
      notice();
      await tester.pump();
      expect(asked(), 2);
      await tester.pump(const Duration(seconds: 7));

      // The window covered, minimised, or a phone's app put away: no frame is drawn, and nobody is asked for anything.
      void sight(AppLifecycleState state) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(state);
      }

      addTearDown(() => sight(AppLifecycleState.resumed));
      sight(AppLifecycleState.hidden);
      for (var i = 0; i < 10; i++) {
        notice();
        await tester.binding.delayed(const Duration(seconds: 7));
      }
      _perf('lens-images4', 'times a picture nobody answers for is asked for by a window out of sight, over 10 notices 7 s apart', asked() - 2, 'requests');
      expect(asked(), 2, reason: 'as before the faces looked for themselves');
      // Seen again: asked for once, and its picture, come while it was out of sight the next time, is there at once.
      sight(AppLifecycleState.resumed);
      await tester.pump();
      expect(asked(), 3);
      expect(given['a0'], isNull);
      sight(AppLifecycleState.hidden);
      ProfilePictures.instance.keep('a0', picture);
      sight(AppLifecycleState.resumed);
      await tester.pump();
      expect(given['a0'], picture);
      await tester.pump(const Duration(seconds: 7));
    });
  });

  // ---------------------------------------------------------------------------------------------------------------
  group('lens-images6: a profile picture\'s mark', () {
    tearDown(() {
      ProfilePictures.instance.keep('f1', '');
    });

    test('a friend\'s unchanged picture kept 100 times more', () {
      final pictures = ProfilePictures.instance;
      final picture = _weight(48000, 1);
      expect(picture.length, 48000);
      var told = 0;
      void count() => told++;
      pictures.addListener(count);
      addTearDown(() => pictures.removeListener(count));
      pictures.keep('f1', picture);
      expect(told, 1);
      expect(pictures.of('f1', hash: ProfilePictures.hashOf(picture)), picture);
      ProfilePictures.hashesMade = 0;
      told = 0;
      final clock = Stopwatch()..start();
      for (var i = 0; i < 100; i++) {
        // As a friend's packet brings it: the same words in a new string (making it is part of the time below).
        pictures.keep('f1', String.fromCharCodes(picture.codeUnits));
      }
      clock.stop();
      _perf('lens-images6', 'SHA-256 runs for 100 friend packets with the same 48,000-character picture', ProfilePictures.hashesMade, 'hashes');
      _perf('lens-images6', 'time for those 100 packets (noisy timing)', clock.elapsedMilliseconds, 'ms');
      expect(ProfilePictures.hashesMade, 0, reason: 'the picture kept already, under its own mark (100 before)');
      expect(told, 0, reason: 'nothing changed, nobody told');

      // A changed picture: hashed once, told once, and named by its own mark.
      final other = _weight(48000, 2);
      ProfilePictures.hashesMade = 0;
      pictures.keep('f1', other);
      _perf('lens-images6', 'SHA-256 runs when a friend\'s picture really changes', ProfilePictures.hashesMade, 'hashes');
      expect(ProfilePictures.hashesMade, 1);
      expect(told, 1);
      expect(pictures.of('f1', hash: ProfilePictures.hashOf(other)), other);
      expect(pictures.of('f1', hash: ProfilePictures.hashOf(picture)), isNull);
    });

    test('one kept under its small one\'s mark, then kept without: marked again by itself, and told', () {
      final pictures = ProfilePictures.instance;
      final sharp = _weight(4000, 3), small = _weight(1200, 4);
      var told = 0;
      void count() => told++;
      pictures.addListener(count);
      addTearDown(() => pictures.removeListener(count));
      // A space's answer: the sharp one, named by the small one's mark.
      pictures.keep('f1', sharp, markOf: small);
      expect(told, 1);
      expect(pictures.of('f1', hash: ProfilePictures.hashOf(small)), sharp);
      expect(pictures.of('f1', hash: ProfilePictures.hashOf(sharp)), isNull);
      // The same answer again: nothing.
      pictures.keep('f1', sharp, markOf: small);
      expect(told, 1);
      // Then as a friend's profile brings it, with no mark: named by its own from here on.
      ProfilePictures.hashesMade = 0;
      pictures.keep('f1', sharp);
      _perf('lens-images6', 'SHA-256 runs when a picture kept under a mark is kept again without one', ProfilePictures.hashesMade, 'hashes');
      expect(ProfilePictures.hashesMade, 1);
      expect(told, 2);
      expect(pictures.of('f1', hash: ProfilePictures.hashOf(sharp)), sharp);
      expect(pictures.of('f1', hash: ProfilePictures.hashOf(small)), isNull);
      // And back under the mark.
      pictures.keep('f1', sharp, markOf: small);
      expect(told, 3);
      expect(pictures.of('f1', hash: ProfilePictures.hashOf(small)), sharp);
      // Forgotten, then kept again: told both times.
      pictures.keep('f1', '');
      expect(told, 4);
      expect(pictures.of('f1'), isNull);
      pictures.keep('f1', sharp);
      expect(told, 5);
    });

    test('someone whose one picture is the small one: kept again, by a space\'s answer or their packet, it is not hashed', () {
      final pictures = ProfilePictures.instance;
      final only = _weight(12000, 5);
      var told = 0;
      void count() => told++;
      pictures.addListener(count);
      addTearDown(() => pictures.removeListener(count));
      // They have no sharper one, so their answer in a space is the one picture, marked by itself.
      pictures.keep('f1', only, markOf: only);
      expect(told, 1);
      expect(pictures.of('f1', hash: ProfilePictures.hashOf(only)), only);
      ProfilePictures.hashesMade = 0;
      for (var i = 0; i < 20; i++) {
        pictures.keep('f1', String.fromCharCodes(only.codeUnits));
        pictures.keep('f1', String.fromCharCodes(only.codeUnits), markOf: String.fromCharCodes(only.codeUnits));
      }
      expect(ProfilePictures.hashesMade, 0, reason: 'the picture kept already, whose mark is its own (40 before)');
      expect(told, 1, reason: 'nothing changed, nobody told');
      expect(pictures.of('f1', hash: ProfilePictures.hashOf(only)), only);
      // Then a sharper one, named by the small one still.
      final sharp = _weight(30000, 6);
      pictures.keep('f1', sharp, markOf: only);
      expect(told, 2);
      expect(pictures.of('f1', hash: ProfilePictures.hashOf(only)), sharp);
      expect(pictures.of('f1', hash: ProfilePictures.hashOf(sharp)), isNull);
      // And the small one alone again.
      pictures.keep('f1', only, markOf: only);
      expect(told, 3);
      expect(pictures.of('f1', hash: ProfilePictures.hashOf(only)), only);
    });

    test('this person\'s own picture\'s mark is kept from one greeting to the next', () {
      final mine = _weight(14000, 21), newer = _weight(14000, 22);
      final mark = ProfilePictures.hashOf(mine);
      ProfilePictures.hashesMade = 0;
      for (var i = 0; i < 50; i++) {
        expect(ProfilePictures.ownHashOf(String.fromCharCodes(mine.codeUnits)), mark);
      }
      _perf('lens-images6', 'SHA-256 runs for 50 marks of this person\'s own unchanged picture (14,000 characters)', ProfilePictures.hashesMade, 'hashes');
      expect(ProfilePictures.hashesMade, 1);
      // Changed, changed back, and none: each as hashOf says.
      expect(ProfilePictures.ownHashOf(newer), ProfilePictures.hashOf(newer));
      expect(ProfilePictures.ownHashOf(mine), mark);
      expect(ProfilePictures.ownHashOf(''), '');
      expect(ProfilePictures.ownHashOf(mine), mark);
      // Someone else's picture kept meanwhile does not disturb it.
      ProfilePictures.instance.keep('f1', _weight(4000, 23));
      ProfilePictures.hashesMade = 0;
      expect(ProfilePictures.ownHashOf(mine), mark);
      expect(ProfilePictures.hashesMade, 0);
    });

    test('30 rooms greeted with one picture', () async {
      final mine = _weight(14000, 9);
      final store = MemoryMeStore()..set('me_picture', mine);
      await Me.instance.start(store, ValueNotifier(0), () => null);
      addTearDown(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null));
      expect(Me.instance.picture, mine);
      final mark = ProfilePictures.hashOf(mine);
      final rooms = <HangoutRoom>[];
      final routes = <_Route>[];
      for (var i = 0; i < 30; i++) {
        final keys = NetKeys.generate(), owner = NetKeys.generate();
        final channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'room $i', owner: NetCrypto.hex(owner.public), kind: SpaceKind.text);
        final kept = MemoryHangoutStore()..keepRoster(channel.chatRoom, Roster.first(channel.owner));
        final route = _Route(keys.id, channel.key);
        routes.add(route);
        rooms.add(HangoutRoom(channel: channel, route: route, name: 'Me', signer: KeysSigner(keys), store: kept));
      }
      ProfilePictures.hashesMade = 0;
      final clock = Stopwatch()..start();
      for (final r in rooms) {
        await r.open();
      }
      clock.stop();
      final greetings = [for (final r in routes) ...r.said.where((m) => m['t'] == 'hi')];
      _perf('lens-images6', 'SHA-256 runs for ${greetings.length} greetings from 30 rooms with one 14,000-character picture', ProfilePictures.hashesMade, 'hashes');
      expect(ProfilePictures.hashesMade, 1, reason: 'one picture, marked once (30 before)');
      expect(greetings.length, greaterThanOrEqualTo(30));
      expect(greetings.every((m) => m['ph'] == mark), isTrue, reason: 'each greeting names the picture by its mark');

      // The picture changed: the next greeting names the new one.
      final newer = _weight(14000, 10);
      store.set('me_picture', newer);
      final late = NetKeys.generate();
      final channel = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'later', owner: NetCrypto.hex(NetKeys.generate().public), kind: SpaceKind.text);
      final route = _Route(late.id, channel.key);
      final room = HangoutRoom(channel: channel, route: route, name: 'Me', signer: KeysSigner(late), store: MemoryHangoutStore()..keepRoster(channel.chatRoom, Roster.first(channel.owner)));
      await room.open();
      expect(route.said.firstWhere((m) => m['t'] == 'hi')['ph'], ProfilePictures.hashOf(newer));
      // And taken away: none named.
      store.set('me_picture', '');
      final gone = NetKeys.generate();
      final channel2 = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'last', owner: NetCrypto.hex(NetKeys.generate().public), kind: SpaceKind.text);
      final route2 = _Route(gone.id, channel2.key);
      final room2 = HangoutRoom(channel: channel2, route: route2, name: 'Me', signer: KeysSigner(gone), store: MemoryHangoutStore()..keepRoster(channel2.chatRoom, Roster.first(channel2.owner)));
      await room2.open();
      expect(route2.said.firstWhere((m) => m['t'] == 'hi').containsKey('ph'), isFalse);
      for (final r in [...rooms, room, room2]) {
        await r.close();
      }
    });
  });
}
