// The Crystal Valley set of cosmetics (lib/me/cosmetics.dart): its three real animations and their stills, checked for
// size, length and looping, and swapped for the stills under reduced motion.
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/ui/look/cosmetics_ui.dart';
import 'package:ghost_messaging/ui/name_tags/name_tags.dart';

void main() {
  const id = 'crystal-valley';
  const name = 'Echo · Under the night sky';
  const roleInk = Color(0xffafffff);

  testWidgets(
    'Crystal Valley ships three five-second animations and matching stills',
    (tester) async {
      final pieces = CosmeticCatalog.forSale.where((c) => c.id == id);
      expect(pieces, hasLength(3));
      await tester.runAsync(() async {
        for (final piece in pieces) {
          expect(piece.topLevel, 1);
          final size = switch (piece.kind) {
            CosmeticKind.decoration => (384, 384),
            CosmeticKind.frame => (552, 696),
            CosmeticKind.nameplate => (460, 115),
            _ => fail('Unexpected slot ${piece.kind}'),
          };
          for (final path in [piece.animated, piece.asset]) {
            final bytes = await rootBundle.load(path);
            final codec = await ui.instantiateImageCodec(
              Uint8List.sublistView(bytes),
            );
            try {
              final moving = path == piece.animated;
              expect(codec.frameCount, moving ? 120 : 1, reason: path);
              if (moving) expect(codec.repetitionCount, -1);
              var duration = Duration.zero;
              for (var i = 0; i < codec.frameCount; i++) {
                final frame = await codec.getNextFrame();
                duration += frame.duration;
                expect(
                  (frame.image.width, frame.image.height),
                  size,
                  reason: path,
                );
                frame.image.dispose();
              }
              if (moving) expect(duration, const Duration(seconds: 5));
            } finally {
              codec.dispose();
            }
          }
        }
      });
    },
  );

  testWidgets(
    'Crystal Valley switches the whole look to stills and keeps the live name and role colour',
    (tester) async {
      final pieces = CosmeticCatalog.forSale.where((c) => c.id == id);
      CosmeticArt.instance.reset({
        for (final c in pieces) ...[c.asset, c.animated],
      });
      addTearDown(() => CosmeticArt.instance.reset());
      for (final reduced in [false, true]) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: const Center(
                child: SizedBox(
                  width: 180,
                  height: 260,
                  child: CardFrame(
                    id: id,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        DressedFace(
                          size: 64,
                          face: SizedBox.square(dimension: 64),
                          cosmetics: Cosmetics(decoration: id),
                        ),
                        SizedBox(height: 20),
                        NameTag(
                          name,
                          id: id,
                          style: TextStyle(fontSize: 14),
                          textColor: roleInk,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.widget<Text>(find.text(name)).style?.color, roleInk);
        final files = tester
            .widgetList<Image>(find.byType(Image))
            .map((i) => (i.image as AssetImage).assetName);
        expect(
          files,
          unorderedEquals(pieces.map((p) => reduced ? p.asset : p.animated)),
        );
        expect(tester.takeException(), isNull);
      }
    },
  );
}
