import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../l10n/words.dart';

/// Output language for generated recaps. An empty target preserves the
/// original conversation language and existing cache and sync identifiers.
abstract final class SummaryLanguage {
  static const key = 'summary_language';
  static const original = 'original';
  static const appLanguage = 'app';
  static final _target = ValueNotifier<String>('');
  static ValueListenable<String> get changes => _target;
  static String get code => _target.value;
  static String get output => code.isEmpty ? 'the language of the messages' : '${Words.languages[code]} ($code)';

  static AppState? _app;
  static void bind(AppState app) {
    if (!identical(_app, app)) {
      _app?.removeListener(_refresh);
      if (_app == null) Words.instance.addListener(_refresh);
      _app = app;
      app.addListener(_refresh);
    }
    _refresh();
  }

  static void _refresh() {
    final selected = _app?.choice(key, original);
    _target.value = core.recapLanguage(selected: selected ?? original, app: Words.instance.language, available: Words.languages.keys.toList());
  }
}
