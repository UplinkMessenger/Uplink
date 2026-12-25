// What starts when Android wakes the app with no screen (startPhoneServices in lib/main.dart). Local services come up
// though the network fails, and friends do not see the person as online.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/sms_space.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/inbox/human_check.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/app/keys.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:ghost_messaging/main.dart' show startPhoneServices;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/topics/chat_map_warmup.dart';
import 'package:ghost_messaging/voice/space_groups.dart';

import '../support/list_harness.dart';

void main() {
  testWidgets('screenless phone startup keeps contacts offline and binds local services despite network failures', (t) async {
    final dir = Directory.systemTemp.createTempSync('uplink-screenless-');
    final oldFiles = FilesStore.instance;
    final oldAi = LocalAi.debugCalls;
    final noScreen = Sms.noScreen;
    ListPhone([]).install();
    Sms.noScreen = true;
    LocalAi.debugCalls = (_, _) async => 'unavailable';
    final previousCheck = HumanCheck.instance;
    final previousHolding = InboxNetwork.holding;
    HumanCheck.instance = null;
    InboxNetwork.holding = null;
    Inbox.instance = Inbox.of([]);
    FilesStore.instance = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: dir);
    Net.instance.setAway(false);
    addTearDown(() {
      ChatMapWarmup.instance.dispose();
      SmsSpaces.instance.reset();
      SpaceGroups.instance.reset();
      LocalAi.debugCalls = oldAi;
      Sms.noScreen = noScreen;
      Inbox.instance = null;
      HumanCheck.instance = previousCheck;
      InboxNetwork.holding = previousHolding;
      FilesStore.instance = oldFiles;
      Net.instance.setAway(false);
      dir.deleteSync(recursive: true);
    });
    final app = AppState()
      ..setFlag(Analytics.shareKey, false)
      ..setFlag('chat_map_summaries', false)
      ..setFlag('push_to_talk', true)
      ..set('space_groups', '{"groups":[{"id":"work","n":"Work"}]}');
    final calls = <String>[];
    bool? advertisedOnline;
    expect(onlineInUplink.value, isTrue);
    startPhoneServices(
      app,
      connectPeople: (state) {
        advertisedOnline = onlineInUplink.value;
        calls.add('people');
        throw StateError('offline');
      },
      pullSignIns: () async {
        calls.add('pull sign-ins');
        throw const SocketException('disconnected');
      },
    );
    await t.pump();
    expect(advertisedOnline, isFalse);
    expect(calls, ['people', 'pull sign-ins']);
    expect(HumanCheck.instance, isNotNull);
    expect(InboxNetwork.holding, HumanCheck.instance!.held);
    expect(Keys.instance.pushToTalk, isTrue);
    expect(SpaceGroups.instance.byId('work')?.name, 'Work');
    expect(Sms.instance.wakes.hasListener, isTrue);
    Sms.instance.wakes.add(null);
    await t.pump();
    expect(onlineInUplink.value, isFalse);
    const channel = MethodChannel('ghost_messaging/sms');
    final message = channel.codec.encodeMethodCall(const MethodCall('buddies', <String, dynamic>{'op': 'list'}));
    final response = await t.binding.defaultBinaryMessenger.handlePlatformMessage(channel.name, message, null);
    expect((channel.codec.decodeEnvelope(response!) as Map)['list'], isEmpty);
    expect(t.takeException(), isNull);
  });
}
