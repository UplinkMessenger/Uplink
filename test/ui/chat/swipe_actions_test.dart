import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/chat/swipe_actions.dart';

import '../../support/list_harness.dart';

/// Where a row dragged sideways comes to. The dragging itself, with its ticks, is driven in
/// test/screens_test.dart, where the list is drawn.
void main() {
  for (final action in ['Cancel', 'Reverse', 'Pin', 'Delete']) {
    testWidgets('A plain row commits only a released, armed swipe ($action)', (t) async {
      final calls = <String>[];
      final feedback = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') feedback.add('${call.arguments}');
        return null;
      });
      await pumpScreen(
        t,
        await loadSheet(t),
        Center(
          child: SizedBox(
            width: 360,
            height: 72,
            child: SwipeActions(
              onArchive: () => calls.add('Archive'),
              onDelete: () => calls.add('Delete'),
              onPin: () => calls.add('Pin'),
              child: const Center(child: Text('Workshop')),
            ),
          ),
        ),
        AppState(),
      );
      final row = find.text('Workshop');
      final before = t.getCenter(row);
      final direction = action == 'Pin' ? 1.0 : -1.0;
      final drag = await t.startGesture(before - Offset(130 * direction, 0));
      await drag.moveBy(Offset(28 * direction, 0));
      await drag.moveBy(Offset(252 * direction, 0));
      await t.pump();
      expect(find.text(action == 'Pin' ? 'Pin' : 'Delete'), findsOneWidget);
      expect(calls, isEmpty);
      if (action == 'Cancel') {
        await drag.cancel();
      } else {
        if (action == 'Reverse') {
          await drag.moveBy(const Offset(244, 0));
          await t.pump();
          expect(feedback.last, 'HapticFeedbackType.selectionClick');
        }
        await drag.up();
      }
      await settle(t);
      expect(calls, [if (action == 'Pin' || action == 'Delete') action]);
      expect(t.getCenter(row), before);
    });
  }

  test('a little to the left is nothing, more is archive, far is delete', () {
    expect(SwipeActions.stageFor(-20, 400), SwipeStage.none);
    expect(SwipeActions.stageFor(-SwipeActions.archiveAt, 400), SwipeStage.archive);
    expect(SwipeActions.stageFor(-150, 400), SwipeStage.archive);
    expect(SwipeActions.stageFor(-SwipeActions.deleteAt(400), 400), SwipeStage.delete);
    expect(SwipeActions.stageFor(-400, 400), SwipeStage.delete);
  });

  test('to the right is pin, and never delete however far', () {
    expect(SwipeActions.stageFor(40, 400), SwipeStage.none);
    expect(SwipeActions.stageFor(SwipeActions.pinAt, 400), SwipeStage.pin);
    expect(SwipeActions.stageFor(400, 400), SwipeStage.pin);
  });

  test('delete is well past archive on a narrow screen and a wide one', () {
    for (final width in [320.0, 412.0, 900.0]) {
      expect(SwipeActions.deleteAt(width), greaterThan(SwipeActions.archiveAt * 2.5), reason: '$width');
      expect(SwipeActions.deleteAt(width), lessThan(width), reason: 'a row $width wide can be dragged that far');
    }
  });
}
