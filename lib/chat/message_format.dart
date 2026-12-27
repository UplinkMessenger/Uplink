import 'package:flutter/foundation.dart' show listEquals;
import 'package:uplink_core/uplink_core.dart' as core;

import 'links.dart';
import 'mentions.dart';

/// Style bits consumed by the composer and the message renderer.
abstract final class Fmt {
  static const bold = 1, italic = 2, strike = 4, code = 8, block = 16, quote = 32, spoiler = 64, link = 128;
}

class FormatRun {
  const FormatRun(
    this.start,
    this.end,
    this.flags, {
    this.marker = false,
    this.bar = false,
    this.mark,
    this.spoiler = -1,
    this.link = -1,
    this.address,
    this.named,
  });
  final int start, end, flags, spoiler, link;
  final bool marker, bar;
  final core.TextListMark? mark;
  final int? address, named;
  bool get item => mark != null;
  bool has(int f) => flags & f != 0;
}

/// A row's styles and tap targets. The core has already cut each run at the edges of links and names.
class MessageFormat {
  MessageFormat._(this.text, this.runs, this.spoilers, this.links, this.mentions);
  final String text;
  final List<FormatRun> runs;
  final int spoilers;
  final List<MessageLink> links;
  final List<Mention> mentions;

  bool get isPlain => runs.every((r) => r.flags == 0 && !r.marker && !r.bar && !r.item);
  bool get hasItems => runs.any((r) => r.item);
  static String plain(String text) => core.wordsPlain(text);

  static (String, int) itemMark(String mark) {
    final first = core.wordsFormat('${mark}a', const [])?.spans.first.mark;
    return (first?.mark ?? mark, first?.depth ?? 0);
  }

  static MessageFormat parse(String text, {List<(int, int)> keep = const [], List<(int, int)> links = const []}) =>
      _read(text, core.wordsFormat(text, [for (final (a, b) in keep) (start: a, length: b - a, id: 'kept')]));

  static MessageFormat _read(String text, core.Formatted? value) {
    if (value == null) return MessageFormat._(text, [if (text.isNotEmpty) FormatRun(0, text.length, 0)], 0, const [], const []);
    final runs = <FormatRun>[];
    var spoilers = 0;
    for (final span in value.spans) {
      final link = span.link;
      final masked = link != null && span.start < value.links[link].start;
      final flags =
          (span.bold ? Fmt.bold : 0) |
          (span.italic ? Fmt.italic : 0) |
          (span.strike ? Fmt.strike : 0) |
          (span.code ? Fmt.code : 0) |
          (span.block ? Fmt.block : 0) |
          (span.quote ? Fmt.quote : 0) |
          (span.spoiler != null ? Fmt.spoiler : 0) |
          (masked ? Fmt.link : 0);
      if (span.spoiler case final i? when i >= spoilers) spoilers = i + 1;
      runs.add(
        FormatRun(
          span.start,
          span.end,
          flags,
          marker: span.kind == core.WordsKind.hidden,
          bar: span.kind == core.WordsKind.bar,
          mark: span.mark,
          spoiler: span.spoiler ?? -1,
          link: masked ? link : -1,
          address: link,
          named: span.named,
        ),
      );
    }
    return MessageFormat._(
      text,
      runs,
      spoilers,
      [for (final l in value.links) MessageLink(l.start, l.end, l.address)],
      [for (final n in value.named) Mention(n.start, n.length, n.id)],
    );
  }

  static final _held = Expando<MessageFormat>();

  /// A page retains only the formatting of messages it still has.
  static void remember(Object message, String text, core.Formatted? value) => _held[message] = _read(text, value);

  static void prepare<T extends Object>(Iterable<T> messages, String Function(T) text, List<Mention> Function(T) names) {
    final changed = [
      for (final message in messages)
        if (_held[message]?.text != text(message)) message,
    ];
    if (changed.isEmpty) return;
    final rows = core.rowsFormat([for (final message in changed) (text: text(message), named: Mention.names(names(message)))]);
    for (final (i, message) in changed.indexed) {
      remember(message, text(message), rows[i]);
    }
  }

  static MessageFormat of(String text, List<Mention> names, {Object? source}) {
    final held = source == null ? null : _held[source];
    if (held != null && held.text == text && listEquals(names, held.mentions)) return held;
    return _read(text, core.wordsFormat(text, Mention.names(names)));
  }
}
