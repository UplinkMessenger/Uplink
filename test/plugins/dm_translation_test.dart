// Translating direct messages (lib/plugins/translate_host.dart): on the device with Apple's translation, or through the
// paired phone. Only messages that came in are translated, never your own.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/platform_info.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/shown_store.dart';
import 'package:ghost_messaging/plugins/translate_host.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/chat/thread.dart' show LinkedText;

import '../inbox/inbox_screens_test.dart' show FakeNetwork;
import 'translate_test.dart' show FakeHost;
import '../support/list_harness.dart';

class _Phone implements SmsCalls {
  final requests = <String>[];
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    requests.add(method);
    return (switch (method) {
      'translate' => {'state': 'done', 'text': 'Good morning', 'from': 'es'},
      'translateLanguages' => [{'tag': 'es', 'downloaded': true}],
      'translateModel' => true,
      _ => throw UnsupportedError(method),
    }) as T;
  }
}

void main() {
  test('a standalone client can translate through its paired phone', () async {
    final previous = (Sms.calls, Sms.standalone, Sms.phoneTexts);
    addTearDown(() {
      Sms.calls = previous.$1;
      Sms.standalone = previous.$2;
      Sms.phoneTexts = previous.$3;
    });
    final phone = _Phone();
    Sms.calls = phone;
    Sms.standalone = true;
    Sms.phoneTexts = true;
    const host = DeviceTextHost.forTest(apple: false);
    expect((await host.translate('Buenos días', to: 'en')).text, 'Good morning');
    expect((await host.languages()).single.tag, 'es');
    expect(await host.model('es'), isTrue);
    expect(phone.requests, ['translate', 'translateLanguages', 'translateModel']);
  });

  testWidgets('standalone Apple translation passes the target and languages already read', (tester) async {
    const apple = MethodChannel('ghost/local_ai');
    final messenger = tester.binding.defaultBinaryMessenger;
    final previous = (Sms.standalone, Sms.phoneTexts);
    addTearDown(() {
      messenger.setMockMethodCallHandler(apple, null);
      Sms.standalone = previous.$1;
      Sms.phoneTexts = previous.$2;
    });
    Sms.standalone = true;
    Sms.phoneTexts = false;
    messenger.setMockMethodCallHandler(apple, (call) async {
      expect(call.method, 'translate');
      expect(call.arguments, {'text': 'Buenos días', 'to': 'en', 'known': ['fr']});
      return {'state': 'done', 'text': 'Good morning', 'from': 'es'};
    });
    final host = PlatformInfo.isMacOS || PlatformInfo.isIOS ? const DeviceTextHost() : const DeviceTextHost.forTest(apple: true);
    expect(host.canTranslate, isTrue);
    expect((await host.translate('Buenos días', to: 'en', known: ['fr'])).text, 'Good morning');
  });

  testWidgets('Apple translation stays on device even if a linked phone is available and the local service fails', (tester) async {
    const apple = MethodChannel('ghost/local_ai');
    final messenger = tester.binding.defaultBinaryMessenger;
    final previous = (Sms.calls, Sms.standalone, Sms.phoneTexts);
    addTearDown(() {
      messenger.setMockMethodCallHandler(apple, null);
      Sms.calls = previous.$1;
      Sms.standalone = previous.$2;
      Sms.phoneTexts = previous.$3;
    });
    final phone = _Phone();
    Sms.calls = phone;
    Sms.standalone = true;
    Sms.phoneTexts = true;
    const host = DeviceTextHost.forTest(apple: true);
    messenger.setMockMethodCallHandler(apple, (call) async => throw MissingPluginException());
    expect((await host.translate('Buongiorno', to: 'en')).state, 'unsupported');
    messenger.setMockMethodCallHandler(apple, (call) async => throw PlatformException(code: 'unavailable'));
    expect((await host.translate('Buongiorno', to: 'en')).state, 'failed');
    expect(await host.languages(), isEmpty);
    expect(await host.model('es'), isFalse);
    expect(phone.requests, isEmpty);
  });

  for (final id in ['signal', 'discord', 'telegram', 'another-network']) {
    testWidgets('$id automatically translates incoming DM text only', (tester) async {
      final oldHost = PluginRegistry.textHost;
      final oldStore = ShownStore.instance;
      addTearDown(() {
        PluginRegistry.textHost = oldHost;
        ShownStore.instance = oldStore;
        Inbox.instance = null;
      });
      ListPhone(const []).install();
      final host = FakeHost({'Buenos días': const DeviceTranslation('done', text: 'Good morning', from: 'es')});
      PluginRegistry.textHost = host;
      ShownStore.instance = ShownStore();
      final now = DateTime.now();
      final network = FakeNetwork(id, id, [
        InboxChat(network: id, id: '10', title: 'Jo Park', date: now, snippet: 'Buenos días'),
      ], {
        '10': [
          InboxMessage(id: '1', text: 'Buenos días', date: now, mine: false),
          InboxMessage(id: '2', text: '¿Cómo estás?', date: now, mine: true),
          InboxMessage(id: '3', text: 'Someone joined this chat', date: now, mine: false, event: true),
          InboxMessage(id: '4', text: 'Your verification code is 482913', date: now, mine: false),
        ],
      });
      Inbox.instance = Inbox.of([network]);
      await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: network, chatId: '10'), AppState()..set('plugin_translate', 'on'),
          size: id == 'signal' ? const Size(390, 844) : const Size(1200, 820));
      await settle(tester);
      expect(host.asked.map((a) => a.$1), ['Buenos días']);
      expect(find.byWidgetPredicate((w) => w is LinkedText && w.text == 'Good morning'), findsOneWidget);
    });
  }
}
