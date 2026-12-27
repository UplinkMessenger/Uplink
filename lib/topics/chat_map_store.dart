/// Local chat map data. Folds are choices, so they outlive the bounded
/// summary cache and survive changes to the selected model.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../ai/qwen.dart';
import '../ai/summary_language.dart';
import '../ai/summary_prompt.dart';
import '../ai/summary_sync.dart';
import '../app_state.dart';

abstract final class ChatMapStore {
  @visibleForTesting
  static int debugHashes = 0, debugDecodes = 0;

  // A standalone map has no account feed. Its preference cache is scoped to
  // the chat, transcript, language and model. Never consult it once bound.
  static final _addresses = <(String, String, String?, bool, String), core.ChatMapAddress>{};
  static final _buckets = <String, (String, List<core.ChatMapSaved>)>{};

  static core.ChatMapAddress _address(String chat, String lines) {
    final model = Qwen.instance.summaryModel?.name, ollama = Qwen.instance.usingOllama, language = SummaryLanguage.code;
    final input = (chat, lines, model, ollama, language);
    final cached = _addresses.remove(input);
    if (cached == null) debugHashes++;
    final result = _addresses[input] = cached ?? core.chatMapAddress(
      chat: chat, lines: lines, model: model, ollama: ollama, language: language,
    );
    if (_addresses.length > result.capacity) _addresses.remove(_addresses.keys.first);
    return result;
  }

  static List<core.ChatMapSaved> _read(AppState app, String bucket) {
    final raw = app.choice(bucket, '');
    if (_buckets[bucket] case (final source, final saved) when source == raw) return saved;
    debugDecodes++;
    final saved = core.chatMapSaved(raw);
    _buckets[bucket] = (raw, saved);
    return saved;
  }

  static String? summary(AppState app, String chat, String lines) {
    final sync = SummarySync.instance;
    if (sync.boundApp case final owner?) {
      if (!identical(owner, app)) return null;
      return sync.cached(SummaryKind.chatMap, SummarySync.key(SummaryKind.chatMap, lines));
    }
    final address = _address(chat, lines);
    return _read(app, address.bucket).where((row) => row.key == address.key).firstOrNull?.value;
  }

  static void saveSummary(AppState app, String chat, String lines, String answer) {
    final sync = SummarySync.instance;
    if (sync.boundApp case final owner?) {
      if (identical(owner, app)) sync.save(SummaryKind.chatMap, SummarySync.key(SummaryKind.chatMap, lines), answer);
      return;
    }
    final address = _address(chat, lines);
    final changed = core.chatMapSave(saved: _read(app, address.bucket), key: address.key, answer: answer);
    if (changed != null) app.keep(address.bucket, changed);
  }

  static String foldKey(String chat) => core.chatMapFoldKey(chat);

  /// Store every member, oldest first. Checking only the endpoints would
  /// silently hide a newly synced message in the middle of the exchange.
  static Map<String, List<String>> folds(String raw) => {
    for (final group in core.recapFolds(raw)) group.first: group,
  };

  static Map<String, List<String>> foldsFor(AppState app, String chat) => folds(app.choice(foldKey(chat), ''));

  static void saveFolds(AppState app, String chat, Map<String, List<String>> saved) {
    app.keep(foldKey(chat), core.recapFolded(saved.values.toList()));
  }
}
