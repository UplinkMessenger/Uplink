import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/market/png_view.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/live/catalog.dart';
import 'package:ghost_messaging/plugins/live/page.dart';
import 'package:ghost_messaging/plugins/live/provider.dart';
import 'package:ghost_messaging/plugins/live/network.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';
import 'fixtures.dart';

const capture = ValueKey('native-connection');
Future<void> save(WidgetTester tester, String id) async {
  if (!const bool.fromEnvironment('LIVE_SHOTS')) return;
  await tester.runAsync(() async {
    final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(capture)).toImage(pixelRatio: 2);
    final png = cleanPng((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    expect(png[24], 8);
    expect(pngPixelsInDart(png), isNotNull);
    File('build/live-$id.png').writeAsBytesSync(png);
    image.dispose();
  });
}

void main() {
  for (final provider in liveProviders) {
    for (final width in [360.0, 520.0]) {
      testWidgets('${provider.id} native page on $width', (tester) async {
        final h = await SpaceHarness.load(tester);
        ListPhone([]).install();
        final f = Fixture();
        final bytes = File('test/fixtures/live/${provider.id}.uplinkplugin').readAsBytesSync();
        final pack = parsePack(bytes, appVersion: '0.17.2').pack!;
        final icon = pack.icon!;
        await tester.runAsync(() async {
          final key = MemoryImage(icon);
          final stream = key.resolve(ImageConfiguration.empty);
          final done = Completer<void>();
          final listener = ImageStreamListener((info, _) {
            info.dispose();
            done.complete();
          }, onError: (e, s) => done.completeError(e, s));
          stream.addListener(listener);
          await done.future;
          stream.removeListener(listener);
        });
        final job = f.runtime(
          provider,
          synchronous: true,
          oauth: provider.access == LiveAccess.post
              ? const LiveOAuth(loginUrl: 'https://id.twitch.tv/oauth2/authorize', tokenUrl: 'https://id.twitch.tv/oauth2/token', scope: '', clientId: 'test')
              : null,
        );
        await job.restore();
        await pumpScreen(
          tester,
          h.sheet,
          RepaintBoundary(
            key: capture,
            child: LivePage(runtime: job, icon: icon, offline: const SizedBox.shrink(), active: () => job.active),
          ),
          AppState(),
          size: Size(width, width == 360 ? 770 : 784),
          theme: 'dark',
        );
        await settle(tester);
        expect(find.text('Set up connection'), findsOneWidget);
        Future<void> press(String text) async {
          final item = find.text(text).last;
          await tester.ensureVisible(item);
          await settle(tester);
          await tester.tap(item);
          await settle(tester);
        }

        if (provider.access == LiveAccess.post) {
          await tester.enterText(find.byType(EditableText).first, 'studio');
          FocusManager.instance.primaryFocus?.unfocus();
          await press('Choose a Space');
          await press(destination.label);
          expect(find.text(destination.label), findsOneWidget);
          expect(f.calls, 0);
        } else if (provider.access == LiveAccess.moderate) {
          await press('Use an API key instead');
          await tester.enterText(find.byType(EditableText).first, video);
          await tester.enterText(find.byType(EditableText).last, 'sample-key');
          FocusManager.instance.primaryFocus?.unfocus();
          await press('Connect');
          expect(job.error, isNull);
          expect(job.view?.rows, hasLength(3), reason: 'connected ${job.connected}, ${job.view?.status}, ${job.working}, ${f.calls}');
          await press('Pick');
          expect(job.view?.rows.first.detail, 'Picked #3');
          expect(find.text('Mark answered'), findsOneWidget);
        } else {
          expect(find.text('WebSocket password'), findsOneWidget);
          expect(find.text('4455'), findsOneWidget);
        }
        await tester.ensureVisible(find.text(job.view?.status ?? 'Set up connection'));
        await settle(tester);
        if (width == 520) await save(tester, provider.id);
        if (provider.access == LiveAccess.moderate) {
          await press('Mark answered');
          expect(job.view?.rows.length, 2);
          await press('Disconnect');
          expect(f.saved, isEmpty);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        job.dispose();
      });
    }
  }
}
