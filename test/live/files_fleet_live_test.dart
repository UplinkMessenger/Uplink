import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/ui/files_space/files_screen.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/list_harness.dart';
import '../support/relay_pairs.dart';
import '../support/request_journey.dart';
import 'files_live_test.dart' show signedFiles;
import 'live_kit.dart';

/// One private Files space per suite, regardless of fleet size. Each pair
/// has fresh signers and separate disk caches. The blob store is shared by
/// design. Notifications must travel over the pair's own hub connections.
void main() {
  if (!live) {
    test('Files across the fleet', () {}, skip: unlessLive);
    return;
  }
  final pairs = relayPairs(Platform.environment['UPLINK_LIVE_RELAYS'] ?? '');
  late Directory dir;
  late VoiceChannel space;

  Future<FilesStore> connect(LiveInstall device, {bool owner = false}) async {
    final route = HubVoiceRoute(device.hub);
    await route.join(space.chatRoom, space.chatToken);
    final store = FilesStore.forTest(
      base: FilesStore.baseOn(route)!,
      route: route,
      signer: device.signer,
      data: Directory('${dir.path}/${device.id}'),
      name: device.relay.code,
      poll: const Duration(hours: 1),
    );
    addTearDown(store.clear);
    if (owner) {
      final api = store.dealAccess(space)!;
      addTearDown(() async {
        // Creation failed before the server allocated a space. Preserve
        // the rate-limit failure without adding a misleading deletion 404.
        final state = store.of(space);
        if (state.info == null && state.error?.status == HttpStatus.tooManyRequests) return;
        final gone = await signedFiles(api.base, 'DELETE', '${api.base.path}/${api.space}', device.signer, token: api.token);
        expect(gone.status, 200, reason: 'The disposable Files space was not removed');
        expect(gone.json['ok'], isTrue);
      });
    }
    await store.open(space);
    expect(store.of(space).error, isNull, reason: device.relay.code);
    return store;
  }

  setUpAll(() async {
    openNetwork();
    dir = await Directory.systemTemp.createTemp('uplink-ab-');
    addTearDown(() => dir.delete(recursive: true));
    final owner = await LiveInstall.up(pairs.first.$1);
    space = VoiceChannel.make('A/B', kind: SpaceKind.files, owner: NetCrypto.hex(owner.keys.public));
    final store = await connect(owner, owner: true);
    store.close(space);
    await owner.stop();
  });

  for (final (left, right) in pairs) {
    testWidgets('${left.code} ↔ ${right.code} file appears in Files, search, exact download and removal', (tester) async {
      final a = await networkStep(tester, () => LiveInstall.up(left));
      final b = await networkStep(tester, () => LiveInstall.up(right));
      final one = await networkStep(tester, () => connect(a));
      final two = await networkStep(tester, () => connect(b));
      final sheet = await loadSheet(tester);
      try {
        for (final (from, to, sender, recipient) in [(a, b, one, two), (b, a, two, one)]) {
          final name = '${from.relay.code}-${to.relay.code}.bin';
          final bytes = NetCrypto.randomBytes(8193);
          final file = File('${dir.path}/$name')..writeAsBytesSync(bytes);
          await tester.runAsync(() async {
            sender.upload(space, [file.path]);
            await until(
              () => recipient.of(space).files.values.any((f) => f.name == name),
              () => '$name absent after upload: ${sender.of(space).error}, ${recipient.of(space).error}',
            );
          });
          final received = recipient.of(space).files.values.singleWhere((f) => f.name == name);
          expect(received.by, from.id);
          expect(recipient.canChange(space, received), isFalse);
          await pumpScreen(tester, sheet, FilesSpaceScreen(channel: space, store: recipient), AppState());
          final row = find.byKey(ValueKey('file-${received.id}'));
          expect(row, findsOneWidget);
          await tester.tap(find.byKey(const ValueKey('files-search-open')));
          await settle(tester);
          await tester.enterText(find.byType(EditableText).first, 'no-match');
          await settle(tester);
          expect(row, findsNothing);
          await tester.enterText(find.byType(EditableText).first, name);
          await settle(tester);
          expect(row, findsOneWidget);
          final saved = await networkStep(tester, () => recipient.fetch(space, received));
          expect(File(saved).readAsBytesSync(), bytes);
          await tester.runAsync(() async {
            expect(await sender.delete(space, sender.of(space).files[received.id]!), isTrue);
          });
          await waitForUi(tester, '$name removed from receiver', () => !recipient.of(space).files.containsKey(received.id) && row.evaluate().isEmpty);
          await tester.pumpWidget(const SizedBox());
        }
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => Future.wait([one.clear(), two.clear()]));
        await tester.pump(const Duration(seconds: 5));
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
