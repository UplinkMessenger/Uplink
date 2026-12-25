// The bundled sticker pack (lib/chat/stickers.dart): every picture animates, loops and is small enough for a picture
// message. Packs no longer offered must still draw in old messages.
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/chat/stickers.dart';

void main() {
  testWidgets('the picker offers only the 24 animated Uplink reactions', (tester) async {
    final packs = (await tester.runAsync(stickerPacks))!;
    expect(packs.map((p) => p.id), ['uplink']);
    const uplinkFrames = [48, 48, 48, 32, 28, 24, 32, 24, 32, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48];
    expect(packs.single.stickers, hasLength(uplinkFrames.length));
    for (final (index, asset) in packs.single.stickers.indexed) {
      final number = (index + 1).toString().padLeft(2, '0');
      expect(asset, 'assets/stickers/uplink/$number.png');
      final data = (await tester.runAsync(() => rootBundle.load(asset)))!;
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      // Keep the animation within the picture message budget.
      expect(bytes.sublist(1, 4), 'PNG'.codeUnits, reason: asset);
      expect(bytes.lengthInBytes, lessThan(280 * 1024), reason: asset);
      final codec = (await tester.runAsync(() => ui.instantiateImageCodec(bytes)))!;
      expect(codec.frameCount, uplinkFrames[index], reason: asset);
      expect(codec.repetitionCount, -1, reason: '$asset stops');
      await tester.runAsync(() async {
        for (var frame = 0; frame < codec.frameCount; frame++) {
          final decoded = await codec.getNextFrame();
          decoded.image.dispose();
          expect(decoded.duration, greaterThan(Duration.zero), reason: '$asset frame $frame');
        }
      });
      codec.dispose();
    }
  });

  testWidgets('past messages keep their original artwork for retired packs', (tester) async {
    final assets = (await tester.runAsync(() => stickerAssets))!;
    expect(assets['uplink-01'], 'assets/stickers/uplink/01.png');
    expect(assets['ghost-01'], 'assets/legacy/ghost/01.webp');
    for (final id in ['ghost', 'love', 'sweet', 'party', 'mischief']) {
      expect(assets.keys.where((key) => key.startsWith('$id-')), hasLength(16), reason: id);
    }
  });

  test('a sticker travels under its pack and number', () {
    expect(stickerName('assets/stickers/love/03.webp'), 'love-03');
    expect(stickerName('assets/stickers/sweet/16.webp'), 'sweet-16');
    expect(stickerName('assets/stickers/mischief/07.png'), 'mischief-07');
  });

  test('a picture part is a sticker by its name alone', () {
    expect(const Attachment(id: 1, type: 'image/png', name: 'ghost-sticker-love-03.png').isSticker, isTrue);
    expect(const Attachment(id: 1, type: 'image/png', name: 'parts/ghost-sticker-love-03.png').isSticker, isTrue);
    expect(const Attachment(id: 1, type: 'image/jpeg', name: 'image0.jpg').isSticker, isFalse);
    expect(const Attachment(id: 1, type: 'image/png').isSticker, isFalse);
    // Only a picture: a text part with the name is not drawn as one.
    expect(const Attachment(id: 1, type: 'text/plain', name: 'ghost-sticker-love-03.png').isSticker, isFalse);
  });
}
