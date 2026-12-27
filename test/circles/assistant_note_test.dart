import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/claude.dart';
import 'package:ghost_messaging/claude/assistant.dart';
import 'package:uplink_core/uplink_core.dart' as core;

void main() {
  for (final assistant in [Assistant.claude, Assistant.codex]) {
    final circle = AssistantCircle(assistant);
    test('${assistant.name} gives the plugin string details on every answer piece', () {
      const question = 'question "two" 🐾';
      for (final own in [false, true]) {
        final pieces = core.circleAnswerParts(words: 'a' * 4100, id: question, thread: 'original', private: own);
        expect(pieces.length, greaterThan(1));
        for (final (i, piece) in pieces.indexed) {
          final note = circle.answerNote(piece);
          expect(note.toJson(), {
            'p': assistant.name,
            'k': 'answer',
            'd': {'q': question},
          });
          expect(piece.thread, 'original');
          expect(piece.reply, own || i == 0);
        }
      }
    });
  }
}
