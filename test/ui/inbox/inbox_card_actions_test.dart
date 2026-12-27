// Link and image cards inside messages from other networks (lib/ui/inbox/inbox_cards.dart): what a press or right-click does,
// and what shows when previews are off or fail.

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/claude/claude_network.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/chat/composer_box.dart';
import 'package:ghost_messaging/ui/inbox/inbox_cards.dart';

import '../../inbox/cards.dart';
import '../../support/list_harness.dart';

class _Assistant extends Fake implements ClaudeNetwork {
  final actions = <String>[];
  @override
  void act(String url) => actions.add(url);
}

void main() {
  late ListPhone phone;
  late List<String> opened;
  setUp(() {
    phone = ListPhone([])..install();
    opened = [];
    final initial = PluginRegistry.instance;
    final hub = Embeds.relayHub;
    Embeds.relayHub = () => 'wss://relay.invalid/hub';
    PluginRegistry.instance = PluginRegistry(const [EmbedsPlugin()]);
    addTearDown(() {
      PluginRegistry.instance = initial;
      Embeds.relayHub = hub;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        if (call.method == 'openLink') {
          opened.add((call.arguments as Map)['url'] as String);
          return true;
        }
        return null;
      },
    );
  });
  Future<void> open(WidgetTester t, InboxCard card, {AppState? app}) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(child: InboxCardView(card: card)),
      app ?? AppState(),
      size: const Size(366, 830),
    );
  }

  Future<void> press(WidgetTester t, String text) async {
    await t.tap(find.text(text).last);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  testWidgets('card title, actions and image keep their correct link and the context menu copies without opening', (
    t,
  ) async {
    const page = 'https://example.invalid/events/2';
    const help = 'https://example.invalid/events/help';
    await open(
      t,
      cardOf({
        'title': 'New activity',
        'link': page,
        'author': 'Notifications',
        'buttons': [
          {'text': 'Details', 'url': help},
        ],
        'images': [
          {'url': 'https://files.slack.com/private/team.png', 'alt': 'Team preview'},
        ],
      }),
    );
    expect(find.byType(Image), findsNothing);
    for (final text in ['New activity', 'Team preview']) {
      await t.tap(find.text(text), buttons: kSecondaryButton);
      await settle(t);
      await press(t, 'Copy link address');
      expect(phone.copied.last, page);
    }
    expect(opened, isEmpty);
    await press(t, 'New activity');
    await press(t, 'Team preview');
    await press(t, 'Details');
    expect(opened, [page, page, help]);
    await close(t);
  });

  testWidgets('a supplied local button is inert on regular cards and only a local assistant card can dispatch it', (
    t,
  ) async {
    const buttons = [(text: 'Stop task', url: 'uplink-claude:stop')];
    final assistant = _Assistant();
    await open(t, const InboxCard(buttons: buttons));
    await press(t, 'Stop task');
    expect(opened, isEmpty);
    expect(assistant.actions, isEmpty);
    await open(t, AssistantTaskCard(assistant, buttons: buttons));
    await press(t, 'Stop task');
    expect(assistant.actions, ['uplink-claude:stop']);
    expect(opened, isEmpty);
    await close(t);
  });

  testWidgets('disabled previews keep the standalone image link accessible without fetching it', (t) async {
    const image = 'https://example.invalid/photo.png';
    await open(t, const InboxCard(images: [(url: image, alt: '')]), app: AppState()..setFlag('plugin_embeds', false));
    expect(find.byType(Image), findsNothing);
    await press(t, 'Open image');
    expect(opened, [image]);
    await close(t);
  });

  testWidgets('a failed relay preview falls back to the image label and retains the original destination', (t) async {
    const image = 'https://example.invalid/preview.png';
    await open(t, const InboxCard(images: [(url: image, alt: 'Calendar preview')]));
    // The test binding returns HTTP 400 locally to an image provider.
    final preview = t.widget<Image>(find.byType(Image));
    final resized = preview.image as ResizeImage;
    final request = Uri.parse((resized.imageProvider as NetworkImage).url);
    expect(request.host, 'relay.invalid');
    expect(request.queryParameters['u'], image);
    for (var i = 0; i < 30 && find.text('Calendar preview').evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    await press(t, 'Calendar preview');
    expect(opened, [image]);
    await close(t);
  });

  testWidgets('Enter submits exactly once, and a focused composer restores its keyboard on resume', (t) async {
    final focus = FocusNode();
    final text = TextEditingController();
    addTearDown(focus.dispose);
    addTearDown(text.dispose);
    final sent = <String>[];
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: ComposerField(
          controller: text,
          focusNode: focus,
          hint: 'Message Ava',
          enterSends: true,
          onSubmitted: () => sent.add(text.text),
        ),
      ),
      AppState(),
    );
    await t.enterText(find.byType(EditableText), 'Hello');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await settle(t);
    expect(sent, ['Hello']);
    expect(focus.hasFocus, isTrue);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.testTextInput.hide();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t);
    expect(t.testTextInput.isVisible, isTrue);
    expect(text.text, 'Hello');
    await close(t);
  });
}
