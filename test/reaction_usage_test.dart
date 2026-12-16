import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/reaction_usage.dart';
import 'package:ghost_messaging/reactions.dart' show reactionChoices;

/// GMFB-175 (kevin, Mac 0.13.63: "it would be cool to set preferred reactions to be under messages rather than just the
/// preset"; Matt, 2026-12-15: "it should follow what they use most with a + button to open the emoji picker").
void main() {
  test('nothing given yet: ❤️ 👍 👎, and every row as it was', () {
    final app = AppState();
    expect(ReactionUsage.quick(app, reactionChoices), ['❤️', '👍', '👎']);
    expect(ReactionUsage.ordered(app, reactionChoices), reactionChoices);
  });

  test('the most given first, of two as often the one given last; the row keeps its length and has no emoji twice', () {
    final app = AppState();
    final t = DateTime(2026, 12, 15, 12);
    for (var i = 0; i < 3; i++) {
      ReactionUsage.note(app, '🔥', now: t.add(Duration(minutes: i)));
    }
    ReactionUsage.note(app, '🦄', now: t.add(const Duration(minutes: 10)));
    ReactionUsage.note(app, '👍', now: t.add(const Duration(minutes: 5)));
    expect(ReactionUsage.quick(app, reactionChoices), ['🔥', '🦄', '👍'], reason: '🦄 and 👍 once each, 🦄 last');
    final row = ReactionUsage.ordered(app, reactionChoices);
    expect(row.length, reactionChoices.length);
    expect(row.take(3), ['🔥', '🦄', '👍']);
    expect(row.toSet().length, row.length);
    expect(row.skip(3).first, '❤️', reason: 'then the rest of the row in its own order');
  });

  test('a network that takes only some reactions is offered only those, the most given of them first', () {
    final app = AppState();
    ReactionUsage.note(app, '🦄');
    ReactionUsage.note(app, '🦄');
    ReactionUsage.note(app, '🔥');
    const telegram = ['❤️', '👍', '👎', '🤣', '😱', '😢', '🙏', '🔥', '🎉'];
    expect(ReactionUsage.quick(app, telegram, any: false), ['🔥', '❤️', '👍']);
    expect(ReactionUsage.ordered(app, telegram, any: false), isNot(contains('🦄')));
  });

  test('only so many are remembered', () {
    final app = AppState();
    final emoji = [for (var i = 0; i < ReactionUsage.most + 5; i++) String.fromCharCode(0x1F600 + i)];
    for (final e in emoji) {
      ReactionUsage.note(app, e);
    }
    expect(app.choice(ReactionUsage.key, '').split('\u001f').length, ReactionUsage.most);
  });
}
