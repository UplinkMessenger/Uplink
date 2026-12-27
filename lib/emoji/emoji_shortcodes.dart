/// Emoji by shortcode in the composer: a whole ":joy:" put in as 😂 as its closing colon is typed ([expandCode]), and those to
/// offer while a ":jo" is being written ([offeredEmoji]).
///
/// The names are the shortcodes in assets/emoji/emoji.tsv (lib/emoji/emoji_data.dart), the Slack and GitHub names among them:
/// joy, heart, thumbsup and +1, fire, sob, tada, 100, ok_hand and the rest. Nothing here draws anything:
/// lib/ui/chat/emoji_suggestions.dart puts it on the composer.
library;

import 'package:flutter/services.dart' show TextEditingValue, TextSelection, TextRange;
import 'package:uplink_core/uplink_core.dart' as core;

import '../app/finding.dart' show Writing;

export 'package:uplink_core/uplink_core.dart' show EmojiOffered;

/// The most offered at once.
const offeredMost = 6;

/// The emoji to offer for the start of a code, best first, each with the code of its that fits. Of those that fit alike the
/// ones in [recent] (newest first) are ahead.
List<core.EmojiOffered> offeredEmoji(String written, {List<String> recent = const []}) =>
    core.emojiOffered(written: written, lately: recent, most: offeredMost);

/// [now] with a whole ":name:" put in as its emoji, where the change from [was] has just typed the closing colon at
/// the cursor and the name is one this list knows; null otherwise. The cursor is left after the emoji. "hi :joy:"
/// becomes "hi 😂"; "10:30:" and ":nope:" stay as they are. Words put in whole (a draft, a message being edited, a
/// paste) keep their ":name:"s as written.
TextEditingValue? expandCode(TextEditingValue was, TextEditingValue now) {
  final s = now.selection;
  if (!s.isValid || !s.isCollapsed || now.text.length <= was.text.length || now.text.length - was.text.length > 2) return null;
  final text = now.text, cursor = s.baseOffset;
  if (cursor < 1 || cursor > text.length || text.codeUnitAt(cursor - 1) != 0x3A) return null;
  // The closing colon is new: it lies in what changed, not in the words that were there before.
  var head = 0;
  final most = was.text.length < text.length ? was.text.length : text.length;
  while (head < most && was.text.codeUnitAt(head) == text.codeUnitAt(head)) {
    head++;
  }
  if (head > cursor - 1) return null;
  final q = Writing.code(text, cursor - 1);
  if (q == null) return null;
  // The opening colon and the name were there already: only the end of it was typed.
  if (head <= q.start) return null;
  final emoji = core.emojiNamed(q.text);
  if (emoji == null) return null;
  final out = text.replaceRange(q.start, cursor, emoji);
  return TextEditingValue(text: out, selection: TextSelection.collapsed(offset: q.start + emoji.length), composing: TextRange.empty);
}
