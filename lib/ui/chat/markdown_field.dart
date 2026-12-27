import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../chat/chat.dart';

/// The composer's words drawn as they will be when sent, as they are typed (GMFB-35, lib/chat/message_format.dart): the
/// "**" of **bold** and the "> " of a quote fainter than the words, and the words between markers bold, italic,
/// struck through or code. The words are the words: nothing is put in or taken out, the markers stay
/// in sight, and they go as written. A list's "- " and "1. " are drawn as typed: they are already what they will be.
///
/// MentionController (lib/ui/chat/mention_field.dart) is one, with its mentions drawn in theirs.
class MarkdownController extends TextEditingController {
  MarkdownController({super.text});

  /// Whether the markers are dimmed now: not where the words go somewhere that shows them as written (a text). Always
  /// where null.
  bool Function()? dims;

  /// The mentions drawn in [mentionLook] among the words; none here.
  List<Mention> get drawnMentions => const [];
  TextStyle? get mentionLook => null;

  /// [before] and [after] put round the selection (Bold, Italic, Code and the rest in the selection's menu), the selection kept on
  /// the same words; at a cursor, the two with the cursor between them.
  void wrapSelection(String before, [String? after]) {
    _mark(before, after ?? before, quote: false);
  }

  /// Quote or unquote the selected lines.
  void quoteSelection() => _mark('', '', quote: true);

  void _mark(String open, String close, {required bool quote}) {
    final s = selection.isValid ? selection : TextSelection.collapsed(offset: text.length);
    final marked = core.markSelection(text: text, start: s.start, end: s.end, open: open, close: close, quote: quote);
    if (marked == null) return;
    value = TextEditingValue(
      text: marked.text,
      selection: marked.start == marked.end
          ? TextSelection.collapsed(offset: marked.start)
          : TextSelection(baseOffset: marked.start, extentOffset: marked.end),
    );
  }

  MessageFormat? _format;
  List<Mention>? _names;

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final words = text;
    final look = mentionLook;
    final names = look == null ? const <Mention>[] : drawnMentions;
    final dim = dims?.call() ?? true;
    if (dim && (_format?.text != words || !identical(_names, names))) {
      _format = MessageFormat.of(words, names);
      _names = names;
    }
    final format = dim ? _format : null;
    final mentions = format?.mentions ?? Mention.checked(names, words);
    final runs = format?.runs ?? const <FormatRun>[];
    if ((format?.isPlain ?? true) && mentions.isEmpty) return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    final ink = style?.color ?? const Color(0xFF000000);
    final faint = TextStyle(color: ink.withValues(alpha: 0.4));
    // The word being composed on a phone's keyboard keeps its underline.
    final composing = withComposing && value.isComposingRangeValid ? value.composing : null;
    // The words are cut at every edge of a marker, a mention and the composing range; each piece between two cuts
    // then takes one style.
    final pieces = core.chatEditorSpans(
      length: words.length,
      runs: [for (final r in runs) (start: r.start, end: r.end)],
      mentions: [for (final m in mentions) (start: m.start, end: m.end)],
      composing: composing == null ? null : (start: composing.start, end: composing.end),
    );
    final spans = <InlineSpan>[];
    for (final part in pieces) {
      TextStyle? s;
      if (part.run case final i?) s = _look(runs[i], faint, ink);
      if (part.mention) s = look;
      if (part.composing) {
        final decoration = s?.decoration;
        s = (s ?? const TextStyle()).copyWith(
          decoration: decoration == null ? TextDecoration.underline : TextDecoration.combine([decoration, TextDecoration.underline]),
        );
      }
      spans.add(TextSpan(text: words.substring(part.start, part.end), style: s));
    }
    return TextSpan(style: style, children: spans);
  }

  /// How a run is drawn in the field: a marker faint, and the words between markers as they will be drawn when sent
  /// (bold, italic, struck through, code in the code's letters on its ground), at the size of the rest so the lines
  /// and the cursor stay where they are. A spoiler's words are on a ground, not hidden: they are being written.
  static TextStyle? _look(FormatRun r, TextStyle faint, Color ink) {
    if (r.marker || r.bar) return faint;
    if (r.flags & (Fmt.bold | Fmt.italic | Fmt.strike | Fmt.code | Fmt.spoiler) == 0) return null;
    return TextStyle(
      fontWeight: r.has(Fmt.bold) ? FontWeight.w700 : null,
      fontStyle: r.has(Fmt.italic) ? FontStyle.italic : null,
      decoration: r.has(Fmt.strike) ? TextDecoration.lineThrough : null,
      fontFamily: r.has(Fmt.code) ? 'JetBrains Mono Variable' : null,
      backgroundColor: r.has(Fmt.code)
          ? ink.withValues(alpha: 0.1)
          : r.has(Fmt.spoiler)
          ? ink.withValues(alpha: 0.18)
          : null,
    );
  }
}
