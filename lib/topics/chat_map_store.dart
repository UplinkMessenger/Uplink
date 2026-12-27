/// Local chat map data. Folds are choices, so they outlive the bounded
/// summary cache and survive changes to the selected model.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../ai/summary_prompt.dart';
import '../ai/summary_sync.dart';
import '../app_state.dart';

abstract final class ChatMapStore {
  @visibleForTesting
  static int debugHashes = 0, debugDecodes = 0;

  static String? summary(AppState app, String chat, String lines) =>
      SummarySync.instance.cached(SummaryKind.chatMap, SummarySync.key(SummaryKind.chatMap, lines));

  static void saveSummary(AppState app, String chat, String lines, String answer) =>
      SummarySync.instance.save(SummaryKind.chatMap, SummarySync.key(SummaryKind.chatMap, lines), answer);

  static String foldKey(String chat) => 'map_folds_$chat';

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
