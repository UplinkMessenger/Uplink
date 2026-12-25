// Checking a friend's safety number with the camera (lib/ui/account/safety_number_ui.dart). Only an exact match picks or marks
// someone, and a scan that ends after the page is closed changes nothing.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/safety_number.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/ui/account/safety_number_ui.dart';

import '../../support/list_harness.dart';
import '../../support/profile_actions.dart';

class _Directory extends ProfileFriends {
  final _device = NetKeys.generate();
  final choices = <(Buddy, String)>[];
  final candidates = [NetKeys.generate(), NetKeys.generate()];

  @override
  List<({String id, String key})> claimsFor(Buddy b) => [
    for (final candidate in candidates) (id: candidate.id, key: base64Encode(candidate.public)),
  ];

  @override
  Future<void> chooseMove(Buddy b, String newId) async => choices.add((b, newId));

  @override
  ({String id, String key}) get me => (id: _device.id, key: base64Encode(_device.public));
}

void main() {
  late _Directory directory;
  late Buddy friend;
  late AppState app;
  late Completer<Map<String, Object?>> camera;
  late int scans, changed, picked;

  setUp(() {
    final previous = Buddies.instance;
    directory = _Directory();
    Buddies.instance = directory;
    final remote = NetKeys.generate();
    friend = Buddy(username: 'luna', name: 'Luna', id: remote.id, key: base64Encode(remote.public));
    directory.all = [friend];
    app = AppState();
    scans = changed = picked = 0;
    ListPhone([]).install();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        if (call.method != 'deskScan') return null;
        scans++;
        return camera.future;
      },
    );
    addTearDown(() {
      Buddies.instance = previous;
      directory.dispose();
    });
  });

  bool verified() => SafetyNumber.verified(app, id: friend.id, key: friend.key);

  Future<String> scan(WidgetTester t, {bool choose = false}) async {
    camera = Completer<Map<String, Object?>>();
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: Builder(
          builder: (context) => GestureDetector(
            onTap: () => showFriendSafetyNumber(
              context,
              friend,
              onChanged: () => changed++,
              onPick: choose ? () => picked++ : null,
            ),
            child: const Text('Compare'),
          ),
        ),
      ),
      app,
      size: const Size(480, 980),
    );
    await t.tap(find.text('Compare'));
    await settle(t);
    expect(find.text('Safety number with Luna'), findsOneWidget);
    final code = t.widget<QrView>(find.byType(QrView)).data;
    await t.tap(find.text('Scan their code'));
    await settle(t);
    expect(scans, 1);
    expect(verified(), isFalse);
    return code;
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('A matching scan selects only the second candidate in the contact picker', (t) async {
    camera = Completer<Map<String, Object?>>();
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: Builder(
          builder: (context) =>
              GestureDetector(onTap: () => showContestedFriend(context, friend), child: const Text('Compare')),
        ),
      ),
      app,
      size: const Size(480, 980),
    );
    await t.tap(find.text('Compare'));
    await settle(t);
    await t.tap(find.text('Compare new keys 2'));
    await settle(t);
    final displayed = t.widget<QrView>(find.byType(QrView)).data;
    await t.tap(find.text('Scan their code'));
    await settle(t);
    expect(directory.choices, isEmpty);
    camera.complete({'text': displayed});
    await settle(t);
    expect(directory.choices, [(friend, directory.candidates.last.id)]);
    expect(find.textContaining('Luna is on the keys you compared'), findsOneWidget);
    expect(verified(), isFalse);
    await close(t);
  });

  for (final choose in [true, false]) {
    testWidgets('A matching scan ${choose ? "selects the claimant" : "marks the current friend"} only', (t) async {
      final code = await scan(t, choose: choose);
      camera.complete({'text': code});
      await settle(t);
      expect(picked, choose ? 1 : 0);
      expect(changed, choose ? 0 : 1);
      expect(verified(), !choose);
      if (!choose) expect(find.textContaining('Luna is verified'), findsOneWidget);
      await close(t);
    });
  }

  for (final result in ['denied', 'cancelled', 'other', 'invalid', 'error']) {
    testWidgets('A $result camera result does not approve or mark a friend', (t) async {
      await scan(t, choose: true);
      if (result == 'error') {
        camera.completeError(PlatformException(code: 'camera_unavailable'));
      } else {
        camera.complete(switch (result) {
          'denied' => {'denied': true},
          'other' => {'text': SafetyNumber.code('0123456789' * 6)},
          'invalid' => {'text': 'An unrelated QR code'},
          _ => {},
        });
      }
      await settle(t);
      final response = switch (result) {
        'denied' => 'camera was refused',
        'other' => "don't match",
        'invalid' => "isn't a safety number",
        'error' => "Couldn't open the camera",
        _ => null,
      };
      if (response != null) expect(find.textContaining(response), findsOneWidget);
      expect(changed, 0);
      expect(picked, 0);
      expect(verified(), isFalse);
      expect(t.takeException(), isNull);
      await close(t);
    });
  }

  testWidgets('A delayed camera result cannot choose a claimant after closing the page', (t) async {
    final code = await scan(t, choose: true);
    await close(t);
    camera.complete({'text': code});
    await settle(t);
    expect(changed, 0);
    expect(picked, 0);
    expect(verified(), isFalse);
    expect(t.takeException(), isNull);
  });
}
