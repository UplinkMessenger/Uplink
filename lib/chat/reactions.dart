import 'package:uplink_core/uplink_core.dart' show reactionBare, reactionLine;

/// [emoji] without the mark that says "draw me in colour" (U+FE0F). With it or without, it is the same reaction, and
/// networks differ on it: Slack's 👍 comes with one, the picker's has none.
String bareEmoji(String emoji) => reactionBare(emoji);

/// The emoji offered on a long press, the six every phone knows first.
const reactionChoices = ['❤️', '👍', '👎', '😂', '‼️', '❓', '😮', '😢', '🙏', '🎉', '🔥'];

/// How many texts were looked at for a reaction: a test counts by it (test/ui/chat/perf_audit6_convlist_test.dart).
int reactionParses = 0;

/// What a reaction text says in a conversation's one-line preview: "Reacted ❤️ to “See you at 7”".
String? reactionSnippet(String text) {
  reactionParses++;
  return reactionLine(text);
}
