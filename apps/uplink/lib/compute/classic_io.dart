import 'package:glacier/glacier.dart' show CommandDescriptor, CommandMatch, commandKeywordSnippet;

import 'message_search.dart' show splitTerms;
import 'native_search.dart' show selectBatch;
import 'palette_types.dart';

/// Glacier still renders the keyword context and handles cursor movement.
List<CommandMatch<CommandDescriptor>> classicMatches(List<CommandDescriptor> commands, String query) {
  if (commands.isEmpty) return const [];
  final terms = splitTerms(query.trim());
  final rows = [
    for (final c in commands)
      MatchFields(c.label.trim().toLowerCase(), other: '${c.group ?? ''} ${c.keywords ?? ''}'.trim().toLowerCase(), group: c.band),
  ];
  try {
    final matches = selectBatch(rows, MatchMode.classic, query, terms, 0);
    return [
      for (final (index, slot) in matches.slots.indexed)
        CommandMatch(
          item: commands[slot],
          index: index,
          matchedKeyword: matches.keywords.contains(slot) ? commandKeywordSnippet(commands[slot].keywords ?? '', terms) : null,
        ),
    ];
  } on SearchUnavailable {
    return const [];
  }
}
