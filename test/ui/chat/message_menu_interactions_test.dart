// How a message's menu on a computer answers the mouse (lib/kit/message_menu.dart): one reaction lit at a time, and
// Delete in its own colour. test/kit/message_menu_test.dart has the whole menu, opened on a message.

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/kit/message_menu.dart';
import 'package:ghost_messaging/kit/semantic_colors.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:glacier/glacier.dart';

import '../../support/hover.dart';
import '../../support/list_harness.dart';

void main() {
  testWidgets('A desktop message menu highlights one reaction at a time and distinguishes destructive actions', (
    t,
  ) async {
    final actions = <String>[];
    final reactions = <String>[];
    Widget action(String label, {bool danger = false, bool tip = false}) => GlacierPressable(
      key: ValueKey(label),
      semanticLabel: label,
      onPressed: () => actions.add(label),
      builder: (context, state) => messageActionRow(
        context.tokens,
        state,
        label,
        icon: tip ? Lucide.sparkles : Lucide.x,
        hint: tip ? 'Inline tip' : 'Remove the message for everyone',
        danger: danger,
        tip: tip,
      ),
    );
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: MessageActionList(
          reactions: InboxReactionRow(choices: const ['👍', '👋'], mine: const {'👍'}, onPick: reactions.add),
          sections: [
            [action('Tip', tip: true)],
            [action('Delete', danger: true)],
          ],
        ),
      ),
      AppState(),
      platform: 'desktop',
    );
    final tip = find.byKey(const ValueKey('Tip'));
    final delete = find.byKey(const ValueKey('Delete'));
    final first = find.byKey(const ValueKey('react-👍'));
    final second = find.byKey(const ValueKey('react-👋'));
    final tokens = t.element(tip).tokens;
    BoxDecoration decoration(Finder item) =>
        t.widget<Container>(find.descendant(of: item, matching: find.byType(Container)).first).decoration!
            as BoxDecoration;
    expect(find.text('Remove the message for everyone'), findsOneWidget);
    expect(find.text('Inline tip'), findsNothing);
    expect(
      t.widget<AppIcon>(find.descendant(of: tip, matching: find.byType(AppIcon))).color,
      tokens.hueSwatch('amber'),
    );
    expect(decoration(first).color, tokens.chosenWash);
    expect(decoration(second).color, isNull);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(second));
    await settle(t);
    expect(hoverGrounds(), hasLength(1));
    expect(hoverGround(second), isNotNull);
    expect(decoration(second).color, isNull);
    await mouse.down(t.getCenter(second));
    await t.pump(const Duration(milliseconds: 200));
    expect(decoration(second).color, tokens.color('app-paper-3'), reason: 'held');
    await mouse.up();
    await settle(t);
    expect(reactions, ['👋']);
    await mouse.moveTo(t.getCenter(delete));
    await settle(t);
    expect(hoverGrounds(), hasLength(1));
    expect(hoverGround(delete), isNotNull);
    await mouse.down(t.getCenter(delete));
    await settle(t);
    expect(decoration(delete).color, tokens.failedGround, reason: 'held, it is of its own colour');
    await mouse.cancel();
    await settle(t);
    expect(actions, isEmpty);
    await mouse.removePointer();
    await t.tap(tip);
    await settle(t);
    expect(actions, ['Tip']);
  });
}
