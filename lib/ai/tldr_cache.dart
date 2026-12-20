import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../app_state.dart';
import '../net/net.dart';
import 'qwen.dart';

/// Keep one local recap per card. A changed transcript replaces the old
/// answer. Store neither the source messages nor a readable chat identifier.
class TldrCache {
  TldrCache(this.app, String card, this.input)
      : _key = sha256.convert(utf8.encode(jsonEncode([
          'tldr-v1', Net.instance.id, card, Qwen.instance.summaryModel?.name ?? 'system', Qwen.instance.usingOllama,
        ]))).toString();

  final AppState app;
  final String _key, input;
  String get _bucket => 'tldr_summaries_${_key[0]}';

  Map<String, dynamic> _entries() {
    final raw = app.choice(_bucket, '');
    if (raw.isNotEmpty) {
      try {
        final value = jsonDecode(raw);
        if (value is Map<String, dynamic>) return value;
      } on FormatException {
        // Replace a damaged bucket on the next successful generation.
      }
    }
    return {};
  }

  String? read() {
    if (_entries()[_key] case [String digest, String answer]) {
      if (digest == input && answer.trim().isNotEmpty) return answer;
    }
    return null;
  }

  void save(String? answer) {
    if (answer == null || answer.trim().isEmpty || answer.length > 2048) return;
    final entries = _entries()..remove(_key);
    entries[_key] = [input, answer];
    // Write just one small preference at a time, up to 16 × 12 answers.
    while (entries.length > 12) {
      entries.remove(entries.keys.first);
    }
    app.keep(_bucket, jsonEncode(entries));
  }
}
