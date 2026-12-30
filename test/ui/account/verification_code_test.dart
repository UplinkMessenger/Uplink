import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/account/verification_code.dart';

import '../../support/list_harness.dart';

void main() {
  for (final size in [const Size(320, 640), const Size(1100, 720)]) {
    for (final style in CodeStyle.values) {
      testWidgets('$style at $size submits once on completion, including keyboard autofill', (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        final digits = style == CodeStyle.connected ? 5 : 6;
        final expected = digits == 5 ? '01234' : '012345';
        final attempts = <String>[];
        await pumpScreen(tester, await loadSheet(tester), Center(
          child: VerificationCode(
            controller: controller,
            digits: digits,
            style: style,
            busy: false,
            invalid: false,
            onChanged: () {},
            onSubmit: () => attempts.add(controller.text),
          ),
        ), AppState(), size: size, direction: TextDirection.rtl);

        Finder slot(int i) => find.byKey(ValueKey('otp-digit-$i'));
        final field = find.byType(EditableText);
        expect(tester.widget<EditableText>(field).autofillHints, contains(AutofillHints.oneTimeCode));
        expect(tester.getCenter(slot(0)).dx, lessThan(tester.getCenter(slot(digits - 1)).dx));
        expect(slot(digits), findsNothing);
        final gap = tester.getTopLeft(slot(3)).dx - tester.getTopRight(slot(2)).dx;
        if (style == CodeStyle.connected) expect(gap, closeTo(0, .01));
        if (style == CodeStyle.split) expect(gap, greaterThan(tester.getTopLeft(slot(1)).dx - tester.getTopRight(slot(0)).dx));

        await tester.enterText(field, expected.substring(0, digits - 1));
        await tester.testTextInput.receiveAction(TextInputAction.done);
        expect(attempts, isEmpty);
        await tester.enterText(field, expected);
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        expect(attempts, [expected]);
        if (style == CodeStyle.private) {
          expect(find.text('3'), findsNothing);
          expect(tester.widget<EditableText>(field).obscureText, isTrue);
          await tester.tap(find.text('Show code'));
          await tester.pump();
          expect(find.text('3'), findsOneWidget);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          await tester.pump();
          expect(find.text('3'), findsNothing);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        }
        controller.clear();
        await tester.pump();
        await tester.enterText(field, '012345678901');
        expect(controller.text, isEmpty);
        expect(attempts, [expected], reason: 'never submit a truncated prefix');
        controller.text = expected;
        await tester.pump();
        expect(attempts, [expected], reason: 'the SMS reader handles programmatic changes');
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('pasting a full code replaces partially typed digits and retains the leading zero', (tester) async {
    final c = TextEditingController();
    addTearDown(c.dispose);
    final attempts = <String>[];
    await pumpScreen(tester, await loadSheet(tester), Center(
      child: VerificationCode(
        controller: c,
        digits: 6,
        busy: false,
        invalid: false,
        onChanged: () {},
        onSubmit: () => attempts.add(c.text),
      ),
    ), AppState());
    await tester.enterText(find.byType(EditableText), '23');
    tester.testTextInput.updateEditingValue(c.value.replaced(c.selection, '012-345'));
    await tester.pump();
    expect(c.text, '012345');
    expect(attempts, ['012345']);
  });
}
