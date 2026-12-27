import 'dart:convert';

/// The host holds a map for each keeper card. The core decides whether the card
/// is current and returns its complete text on every successful request.
class KeeperViews {
  final _views = <String, ({String text, Map<String, Object?> card})>{};

  Map<String, Object?> read(String relay, String text) {
    final previous = _views[relay];
    if (previous != null && previous.text == text) return previous.card;
    final card = Map<String, Object?>.unmodifiable(jsonDecode(text) as Map<String, Object?>);
    _views[relay] = (text: text, card: card);
    return card;
  }

  void clear() => _views.clear();
}
