import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../art/pixel_emoji.dart';
import '../../chat/effects.dart' show emojiOnly;
import '../../kit/graphite.dart';
import '../../kit/settings_type.dart';
import '../../sms.dart' show Sms;

/// Size the message itself, leaving quotes, edit marks and reactions at their
/// usual size. Callers exclude captions and service messages.
TextStyle? messageEmojiStyle(BuildContext context, String text) {
  final count = emojiOnly(text);
  if (count < 1 || count > 3 || AppState.maybeOf(context)?.bigEmoji == false) return null;
  final t = context.tokens;
  final size = t.lenOf(count == 1 ? '5rem' : '4rem') * (Sms.computer ? 0.88 : 1);
  return pageText(t, size, color: t.color('app-ink'), height: 1.2);
}

/// A bare emoji message, or null to use the ordinary text renderer.
Widget? largeMessageEmoji(BuildContext context, String text, {List<InlineSpan> after = const []}) {
  final style = messageEmojiStyle(context, text);
  if (style == null) return null;
  final t = context.tokens;
  final words = text.trim();
  final emoji = pixelEmojiOn(t)
      ? Text.rich(TextSpan(children: pixelEmojiSpans([TextSpan(text: words)], style)), style: style)
      : Text(words, style: style);
  if (after.isEmpty) return emoji;
  return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
    emoji,
    Text.rich(TextSpan(children: after), style: pageText(t, t.chatTextSize)),
  ]);
}
