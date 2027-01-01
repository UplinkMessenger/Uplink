import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/common/username_spotlight.dart';

import '../../support/list_harness.dart';

void main() {
  testWidgets('paste preserves the spelling and counts only the handle', (tester) async {
    final input = TextEditingController();
    addTearDown(input.dispose);
    await pumpScreen(
      tester,
      await loadSheet(tester),
      ListView(
        children: [UsernameField(controller: input, label: 'Username')],
      ),
      AppState(),
    );
    final field = find.byType(EditableText);
    await tester.enterText(field, ' @Maya.Chen_2 ');
    await settle(tester);
    expect(find.text('@'), findsNothing);
    expect(find.text('11 / 20'), findsOneWidget);
    expect(input.text, ' @Maya.Chen_2 ');
    await tester.enterText(field, 'a' * 21);
    await settle(tester);
    expect(find.text('@'), findsOneWidget);
    expect(find.text('21 / 20'), findsOneWidget);
    expect(tester.widget<UsernameMeter>(find.byType(UsernameMeter)).value, 20);
    expect(input.text, 'a' * 21);
  });

  testWidgets('large text, RTL and reduced motion keep the controls reachable at phone width', (tester) async {
    final name = 'w' * 20;
    final input = TextEditingController(text: name);
    addTearDown(input.dispose);
    var pressed = false;
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true, textScaler: TextScaler.linear(1.6)),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              UsernameField(controller: input, label: 'Register premium username'),
              UsernameTile(
                label: '@$name',
                status: 'Linked to your account',
                linked: true,
                action: 'Display as',
                onPressed: () => pressed = true,
              ),
              UsernameButton(label: 'Reserve for 10 minutes', onPressed: () {}),
            ],
          ),
        ),
      ),
      AppState(),
      size: const Size(320, 760),
      direction: TextDirection.rtl,
    );
    expect(tester.takeException(), isNull);
    final bars = find.descendant(of: find.byType(UsernameMeter), matching: find.byType(AnimatedContainer));
    expect(bars, findsNWidgets(20));
    expect(tester.widget<AnimatedContainer>(bars.first).duration, Duration.zero);
    await tester.tap(find.text('Display as'));
    await tester.pump();
    expect(pressed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('login does not apply registration limits to a numbered address', (tester) async {
    final input = TextEditingController(text: '@${'a' * 20}#1234');
    addTearDown(input.dispose);
    await pumpScreen(
      tester,
      await loadSheet(tester),
      ListView(
        children: [UsernameField(controller: input, label: 'Username', showLimit: false, autofill: 'username')],
      ),
      AppState(),
    );
    expect(find.byType(UsernameMeter), findsNothing);
    expect(find.text('@'), findsNothing);
    final editor = tester.widget<EditableText>(find.byType(EditableText));
    final config = editor.autofillClient!.textInputConfiguration.autofillConfiguration;
    expect(config.autofillHints, contains('username'));
    expect(config.currentEditingValue.text, input.text);
  });
}
