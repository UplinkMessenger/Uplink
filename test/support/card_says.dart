import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A card in a chat that says [words], whole, to whoever has it read out. A payment's amount is drawn large and by
/// itself (lib/ui/wallet/engraved.dart), so its sentence is no one text.
Finder cardSays(String words) => find.byWidgetPredicate((w) {
  if (w is! Semantics) return false;
  final said = w.properties.label ?? '';
  return said == words || said.startsWith('$words. ');
}, description: 'a card that says "$words"');
