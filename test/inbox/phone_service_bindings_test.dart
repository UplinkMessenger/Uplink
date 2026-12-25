// What the Android phone answers for the computer over the platform channel (registerPhoneAnswers in lib/main.dart),
// and which messages and joins it raises a notification for (watchPhoneAlerts there).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/inbox/alerts.dart';
import 'package:ghost_messaging/inbox/human_check.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/telegram.dart';
import 'package:ghost_messaging/app/keep_running.dart';
import 'package:ghost_messaging/main.dart' show registerPhoneAnswers, watchPhoneAlerts;
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/voice/mention_alerts.dart';
import 'package:ghost_messaging/voice/voice.dart';

class _Notifications extends Fake implements Sms {
  final sent = <InboxAlert>[];
  final cancelled = <String>[];
  final kept = <(List<String>, bool)>[];

  @override
  Future<void> notifyInbox(
    String key, {
    required String network,
    required String title,
    required String body,
    bool group = false,
    int count = 1,
  }) async {
    sent.add(InboxAlert(key: key, network: network, title: title, body: body, group: group, count: count));
  }

  @override
  Future<void> cancelInbox(String key) async => cancelled.add(key);

  @override
  Future<void> keepNetworks(List<String> names, {bool calls = false}) async => kept.add((names, calls));
}

const _channel = MethodChannel('ghost_messaging/sms');

Future<Map> _fromDesktop(WidgetTester tester, String name, [Map<String, dynamic> args = const {}]) async {
  final message = _channel.codec.encodeMethodCall(MethodCall(name, args));
  final response = await tester.binding.defaultBinaryMessenger.handlePlatformMessage(_channel.name, message, null);
  return _channel.codec.decodeEnvelope(response!) as Map;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppState app;
  setUp(() {
    Inbox.instance = Inbox.of([]);
    app = AppState();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (c) async {
      if (c.method == 'gmWebState') return {'paired': true, 'connected': false, 'phone': '+15550000001'};
      return null;
    });
  });
  tearDown(() {
    _channel.setMethodCallHandler(null);
    Inbox.instance = null;
    app.dispose();
  });

  testWidgets('the phone answers desktop status requests through the platform channel without starting an account', (tester) async {
    final me = Me.instance;
    final oldLinks = me.links, oldReady = me.ready;
    me.seed(ready: true, links: {'phone': '+15550000001'});
    addTearDown(() => me.seed(ready: oldReady, links: oldLinks));
    app.setFlag('rcs_setup', true);
    registerPhoneAnswers(app);
    final state = await _fromDesktop(tester, 'me', {
      'what': {'dir': 'state'},
    });
    expect(state['links'], {'phone': '+15550000001'});
    expect(state['ready'], isTrue);
    expect(await _fromDesktop(tester, 'rcs'), {
      'webPaired': true,
      'webConnected': false,
      'setUp': true,
      'rcsOn': false,
      'phone': '+15550000001',
    });
    app.setFlag('rcs_on_chosen', true);
    expect((await _fromDesktop(tester, 'rcs'))['rcsOn'], isTrue);
    final voice = await _fromDesktop(tester, 'voice', {'op': 'list'});
    expect(voice['channels'], isEmpty);
    expect((await _fromDesktop(tester, 'voice', {'op': 'list', 'have': voice['stamp']}))['same'], 1);
    expect((await _fromDesktop(tester, 'buddies', {'op': 'list'}))['list'], isEmpty);
    expect((await _fromDesktop(tester, 'handover', {'only': 'buddies'}))['buddies'], '[]');
    expect((await _fromDesktop(tester, 'signins'))['entries'], isEmpty);
  });

  testWidgets('desktop Telegram status distinguishes an unavailable bridge from a signed out account', (tester) async {
    registerPhoneAnswers(app);
    Future<Map> status() => _fromDesktop(tester, 'telegram', {
      'what': {'dir': 'status'},
    });
    await expectLater(status(), throwsA(isA<PlatformException>().having((e) => e.message, 'message', contains("isn't in this build"))));
    Inbox.instance = Inbox.of([Telegram()]);
    expect((await status())['ready'], isFalse);
  });

  testWidgets('notifications follow the foreground and account settings and skip files when suggesting where to greet a new member', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final joins = StreamController<CircleJoin>.broadcast(sync: true);
    final phone = _Notifications();
    final alerts = watchPhoneAlerts(app, phone, joins.stream);
    addTearDown(() async {
      await alerts.cancel();
      await joins.close();
      KeepRunning.instance = null;
      MentionAlerts.instance = null;
      InboxAlerts.instance = null;
      HumanCheck.instance = null;
    });
    final chatter = InboxAlerts.instance!;
    final mentions = MentionAlerts.instance!;
    expect(chatter.quiet!(Telegram(), 'inbox'), isFalse);
    app.setFlag(KeepRunning.key, true);
    await tester.pump();
    chatter.keepAlive(['Signal']);
    expect(phone.kept.last.$1, ['Signal']);
    expect(phone.kept.last.$2, isTrue);
    expect(chatter.inFront(), isTrue);
    expect(mentions.inFront(), isTrue);
    app.setFlag('notif_mentions', false);
    expect(mentions.on(), isFalse);
    app.setFlag('notif_mentions', true);
    expect(mentions.on(), isTrue);
    final circle = Circle(
      seed: '01' * 32,
      owner: '',
      manifest: CircleManifest(
        owner: '',
        name: 'Friends',
        spaces: [
          CircleSpace.make('Storage', kind: SpaceKind.files),
          CircleSpace.make('Friday', order: 1),
        ],
      ),
    );
    final event = CircleJoin(circle, 'a', 'Maya');
    app.setFlag('notif_joins', true);
    joins.add(event);
    expect(phone.sent, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    expect(chatter.inFront(), isFalse);
    expect(mentions.inFront(), isFalse);
    app.setFlag('notif_joins', false);
    joins.add(event);
    expect(phone.sent, isEmpty);
    app.setFlag('notif_joins', true);
    joins.add(event);
    final hello = phone.sent.single;
    expect(hello.network, 'Friends');
    expect(hello.title, 'Maya joined Friends');
    expect(hello.body, 'Say hello in #Friday');
    expect(hello.group, isTrue);
    chatter.notify(const InboxAlert(key: 'inbox', network: 'Signal', title: 'New message', body: 'Hi', count: 4));
    mentions.notify(const MentionAlert(key: 'space', where: 'Friends', title: 'Jules', body: '@me hello'));
    expect(phone.sent[1].count, 4);
    expect(phone.sent.last.group, isTrue);
    expect(phone.sent.last.network, 'Friends');
    chatter.cancel('inbox');
    mentions.cancel('space');
    expect(phone.cancelled, ['inbox', 'space']);
  });
}
