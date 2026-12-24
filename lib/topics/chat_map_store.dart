/// Local chat map data. Folds are choices, so they outlive the bounded
/// summary cache and survive changes to the selected model.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../ai/qwen.dart';
import '../ai/summary_language.dart';
import '../app_state.dart';

abstract final class ChatMapStore {
  // Hash the exact input instead of keeping a second copy of the transcript.
  // A new prompt or summarization format can invalidate this version.
  static String _key(String chat, String lines) {
    final made = (Qwen.instance.summaryModel?.name, Qwen.instance.usingOllama, SummaryLanguage.code);
    if (made != _keysFor) _keys.clear();
    _keysFor = made;
    final section = (chat, lines), kept = _keys.remove(section) ?? _hash(chat, lines);
    _keys[section] = kept;
    if (_keys.length > _mostKeys) _keys.remove(_keys.keys.first);
    return kept;
  }

  // The sections lately looked for, the last asked for at the end: a chat's are all looked for at every message, and
  // only the newest is another. A chat has fewer that are worth a summary ([ChatTopics.reach]), so going through them
  // in turn never lets go of one that is still to be asked for.
  static final _keys = <(String, String), String>{};
  static const _mostKeys = 256;
  static (String?, bool, String)? _keysFor;

  static String _hash(String chat, String lines) {
    debugHashes++;
    return sha256.convert(utf8.encode(jsonEncode([
      'chatMap-v3', Qwen.instance.summaryModel?.name ?? 'system', chat, lines,
      if (Qwen.instance.usingOllama) 'ollama', if (SummaryLanguage.code.isNotEmpty) SummaryLanguage.code,
    ]))).toString();
  }

  /// How many sections have been hashed for their key, and how many buckets read out of their string, for a test to
  /// count.
  @visibleForTesting
  static int debugHashes = 0, debugDecodes = 0;

  // Keep at most 512 answers across 16 small preference values. Writing one
  // answer never requires sending the entire cache over the platform channel.
  static String _bucket(String key) => 'map_summaries_${key[0]}';

  // Each bucket as it was last read, by its name, with the string it was read from.
  static final _read = <String, (String, Map<String, String>)>{};

  /// The answers [key] is among, to look at: whoever changes them takes a copy.
  static Map<String, String> _answers(AppState app, String key) {
    final bucket = _bucket(key), raw = app.choice(bucket, '');
    if (raw.isEmpty) return const {};
    if (_read[bucket] case (final from, final answers) when from == raw) return answers;
    final answers = _decode(raw);
    _read[bucket] = (raw, answers);
    return answers;
  }

  static Map<String, String> _decode(String raw) {
    debugDecodes++;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return {for (final e in decoded.entries) if (e.value is String && (e.value as String).isNotEmpty) e.key: e.value as String};
      }
    } on FormatException {
      // A damaged bucket is a cache miss.
    }
    return {};
  }

  static String? summary(AppState app, String chat, String lines) {
    final key = _key(chat, lines);
    return _answers(app, key)[key];
  }

  static void saveSummary(AppState app, String chat, String lines, String answer) {
    final key = _key(chat, lines);
    final answers = {..._answers(app, key)};
    if (answers[key] == answer) return;
    answers.remove(key);
    answers[key] = answer;
    while (answers.length > 32) {
      answers.remove(answers.keys.first);
    }
    app.keep(_bucket(key), jsonEncode(answers));
  }

  static String foldKey(String chat) => 'map_folds_$chat';

  /// Store every member, oldest first. Checking only the endpoints would
  /// silently hide a newly synced message in the middle of the exchange.
  static Map<String, List<String>> folds(String raw) {
    final saved = <String, List<String>>{};
    if (raw.isEmpty) return saved;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final ids in decoded) {
          if (ids is! List || ids.length < 2 || !ids.every((id) => id is String && id.isNotEmpty)) continue;
          final members = List<String>.from(ids);
          saved[members.first] = members;
        }
      }
    } on FormatException {
      // Prefer an expanded chat to hiding messages on invalid input.
    }
    return saved;
  }

  static Map<String, List<String>> foldsFor(AppState app, String chat) => folds(app.choice(foldKey(chat), ''));

  static void saveFolds(AppState app, String chat, Map<String, List<String>> saved) {
    app.keep(foldKey(chat), saved.isEmpty ? '' : jsonEncode(saved.values.toList()));
  }
}
