// The local API's page (lib/ui/settings/api_pane.dart): an example is copied exactly as written, and a method runs only with
// valid input, and one that changes something only once that is confirmed.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/api/api.dart';
import 'package:ghost_messaging/api/remote.dart';
import 'package:ghost_messaging/api/server.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/settings/api_pane.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppState app;
  late List<String> copies;
  final submitted = <String>[];
  var declineCopies = false;

  final sample = ApiMethod(
    name: 'sample.preview',
    summary: 'Preview text',
    params: const [ApiParam('text', 'string', 'Text', required: true)],
    example: const {'text': 'two  spaces'},
    danger: true,
    run: (p) async {
      submitted.add(p['text'] as String);
      return {'preview': submitted.last};
    },
  );

  setUpAll(() => Api.instance.register(sample));
  setUp(() {
    app = AppState();
    submitted.clear();
    copies = [];
    declineCopies = false;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        if (declineCopies) throw PlatformException(code: 'unavailable');
        copies.add(call.arguments['text'] as String);
      }
      return null;
    });
  });

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> methodPage(WidgetTester tester) async {
    await pumpScreen(tester, await loadSheet(tester), ApiMethodPage(method: sample, app: app), app);
    await settle(tester);
  }

  testWidgets('method examples preserve consecutive spaces through preview and copying', (tester) async {
    await methodPage(tester);
    final value = tester.widget<EditableText>(find.byType(EditableText)).controller.text;
    expect(jsonDecode(value), sample.example);
    await tap(tester, find.text('Run sample.preview'));
    expect(submitted, isEmpty);
    await tap(tester, find.text('Run it'));
    expect(submitted, ['two  spaces']);
    await tap(tester, find.text('Copy the answer'));
    expect(jsonDecode(copies.single), {'preview': 'two  spaces'});
    expect(find.text('Answer copied'), findsOneWidget);
  });

  testWidgets('invalid JSON, dismissed confirmations and rejected parameters never invoke the method', (tester) async {
    await methodPage(tester);
    await tester.enterText(find.byType(EditableText), '[]');
    await tap(tester, find.text('Run sample.preview'));
    expect(find.text('The parameters are not a JSON object.'), findsOneWidget);
    expect(find.text('Run it'), findsNothing);
    await tester.enterText(find.byType(EditableText), '{}');
    await tap(tester, find.text('Run sample.preview'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Run it'), findsNothing);
    expect(find.text('The parameters are not a JSON object.'), findsOneWidget);
    await tap(tester, find.text('Run sample.preview'));
    await tap(tester, find.text('Run it'));
    expect(find.textContaining('bad_params'), findsOneWidget);
    expect(submitted, isEmpty);
    declineCopies = true;
    await tap(tester, find.text('Copy the answer'));
    expect(find.text("Couldn't copy to the clipboard"), findsOneWidget);
    expect(find.text('Answer copied'), findsNothing);
    expect(copies, isEmpty);
  });

  testWidgets('API settings update the selected transport and offer only its current example', (tester) async {
    final settings = SettingsModel(app);
    addTearDown(settings.dispose);
    final local = <(bool, bool)>[];
    final remote = <bool>[];
    final status = ApiRemote.instance.state;
    final initial = status.value;
    addTearDown(() => status.value = initial);
    await pumpScreen(
      tester,
      await loadSheet(tester),
      ListenableBuilder(
        listenable: settings,
        builder: (context, _) => ListView(
          children: apiPane(
            context,
            settings,
            applyLocal: (state) => local.add((ApiServer.on(state), ApiServer.lan(state))),
            applyRemote: (state) => remote.add(ApiRemote.on(state)),
          ),
        ),
      ),
      app,
      size: const Size(760, 1500),
    );
    Finder toggle(String name) => find.byWidgetPredicate((w) => w is GlacierSwitch && w.ariaLabel == name);
    expect(tester.widget<GlacierSwitch>(toggle('Allow from Wi-Fi')).disabled, isTrue);
    await tap(tester, toggle('Serve the API'));
    await tap(tester, toggle('Allow from Wi-Fi'));
    expect(local, [(true, false), (true, true)]);
    await tap(tester, find.text('Copy the token'));
    final original = copies.single;
    expect(original, isNotEmpty);
    await tap(tester, find.text('Make a new token'));
    await tap(tester, find.text('Copy an example'));
    expect(copies.last, contains(ApiServer.token(app)));
    expect(copies.last, isNot(contains(original)));
    await tap(tester, toggle('Serve the API'));
    expect(local.last, (false, true));
    expect(ApiServer.serving(app).lan, isFalse, reason: 'the listener must not bind Wi-Fi while serving is off');
    final disabled = tester.widget<GlacierSwitch>(toggle('Allow from Wi-Fi'));
    expect(disabled.disabled, isTrue);
    expect(disabled.checked, isTrue, reason: 'the Wi-Fi choice survives the stop');
    await tap(tester, toggle('Serve the API'));
    expect(local.last, (true, true));
    expect(tester.widget<GlacierSwitch>(toggle('Allow from Wi-Fi')).checked, isTrue);
    await tap(tester, toggle('Serve the API'));
    expect(local.last, (false, true));
    expect(find.text('Copy the token'), findsNothing);

    await tap(tester, toggle('Through the relay'));
    for (final (state, label) in [
      ('connecting', 'Connecting to the relay…'),
      ('waiting', 'Ready: waiting for a client'),
      ('connected', 'A client is connected'),
      ('Unavailable', 'Unavailable'),
    ]) {
      status.value = state;
      await tester.pump();
      expect(find.text(label), findsOneWidget);
    }
    await tap(tester, find.text('Copy the connection string'));
    final previous = copies.last;
    expect(previous, isNotEmpty);
    await tap(tester, find.text('Make a new connection string'));
    await tap(tester, find.text('Copy an example'));
    expect(copies.last, contains(ApiRemote.connection(app)));
    expect(copies.last, isNot(contains(previous)));
    await tap(tester, toggle('Through the relay'));
    expect(remote, [true, true, false]);
    expect(find.text('Copy the connection string'), findsNothing);
    expect(copies, hasLength(4));
    await tester.pumpWidget(const SizedBox());
  });
}
