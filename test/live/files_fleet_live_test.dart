import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/files/ui/files_screen.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../tool/ci/journey_step.dart';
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
      debugPrintSynchronously(JourneyStep.startSender.marker);
      final a = await networkStep(tester, () => LiveInstall.up(left));
      debugPrintSynchronously(JourneyStep.startReceiver.marker);
      final b = await networkStep(tester, () => LiveInstall.up(right));
      debugPrintSynchronously(JourneyStep.filesOpen.marker);
      final one = await networkStep(tester, () => connect(a));
      final two = await networkStep(tester, () => connect(b));
      final sheet = await loadSheet(tester);
      try {
        for (final (from, to, sender, recipient) in [(a, b, one, two), (b, a, two, one)]) {
          final name = '${from.relay.code}-${to.relay.code}.bin';
          final bytes = NetCrypto.randomBytes(8193);
          final file = File('${dir.path}/$name')..writeAsBytesSync(bytes);
          debugPrintSynchronously(JourneyStep.filesUpload.marker);
          await networkStep<void>(tester, () async => sender.upload(space, [file.path]));
          // On the return trip the sender was just mounted as the receiver.
          // Its Files refresh can still have callbacks on Flutter's clock.
          // Keep both clocks moving while the single upload is in flight.
          var waitingForPeer = false;
          await waitForUi(tester, '$name to appear after upload', () {
            final sent = sender.of(space).files;
            if (!waitingForPeer && sent.values.any((f) => f.name == name)) {
              waitingForPeer = true;
              debugPrintSynchronously(JourneyStep.filesNotification.marker);
            }
            // An early receiver notification does not guarantee the sender
            // has indexed the file needed by the delete action below.
            return recipient.of(space).files.values.any((f) => f.name == name && sent[f.id]?.name == name);
          }, within: const Duration(seconds: 30));
          final received = recipient.of(space).files.values.singleWhere((f) => f.name == name);
          final sent = sender.of(space).files[received.id]!;
          expect(sent.by, from.id);
          expect(received.by, from.id);
          expect(recipient.canChange(space, received), isFalse);
          debugPrintSynchronously(JourneyStep.filesSearch.marker);
          await pumpScreen(tester, sheet, FilesSpaceScreen(channel: space, store: recipient), AppState());
          final row = find.byKey(ValueKey('file-${received.id}'));
          // Opening the screen refreshes the log and asks the core for its
          // sorted page. The carrier can notify us before either has arrived.
          await waitForUi(tester, '$name in the Files list', () => row.evaluate().isNotEmpty);
          expect(row, findsOneWidget);
          await tester.tap(find.byKey(const ValueKey('files-search-open')));
          await settle(tester);
          await tester.enterText(find.byType(EditableText).first, 'no-match');
          await waitForUi(tester, 'hide $name for an unrelated query', () => row.evaluate().isEmpty);
          expect(row, findsNothing);
          await tester.enterText(find.byType(EditableText).first, name);
          await waitForUi(tester, 'find $name by its name', () => row.evaluate().isNotEmpty);
          expect(row, findsOneWidget);
          debugPrintSynchronously(JourneyStep.filesDownload.marker);
          final saved = await networkStep(tester, () => recipient.fetch(space, received));
          expect(File(saved).readAsBytesSync(), bytes);
          debugPrintSynchronously(JourneyStep.filesDelete.marker);
          final deleted = await networkStep(tester, () => sender.delete(space, sent));
          expect(deleted, isTrue);
          debugPrintSynchronously(JourneyStep.filesRemoval.marker);
          await waitForUi(tester, '$name removed from receiver', () => !recipient.of(space).files.containsKey(received.id) && row.evaluate().isEmpty);
          await tester.pumpWidget(const SizedBox());
        }
        debugPrintSynchronously(JourneyStep.filesCleanup.marker);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => Future.wait([one.clear(), two.clear()]));
        await tester.pump(const Duration(seconds: 5));
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
