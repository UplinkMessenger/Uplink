import 'package:uplink_core/uplink_core.dart' as core;

import '../l10n/words.dart';
import 'summary_language.dart';

enum SummaryKind {
  conversation,
  message,
  tldr,
  chatMap,
  actions;

  bool get isRecap => this == tldr || this == chatMap || this == actions;

  static String get _language => Words.languages[SummaryLanguage.code] ?? '';
  static String get briefDashboard => core.recapShortPrompt(SummaryLanguage.code, _language);

  String? instructions(String transcript) => isRecap
      ? core.recapPrompt(kind: name, text: transcript, code: SummaryLanguage.code, language: _language)
      : null;

  static String? clean(String? answer) => answer == null ? null : core.recapClean(answer);
  bool allows(String transcript) => core.recapAllowed(transcript, isRecap);

  static String line({required bool mine, required String who, required String text}) =>
      core.recapTranscript([(mine: mine, who: who, text: text)]);

  static String bodyOf(String line) {
    final split = line.indexOf(': ');
    return (split == -1 ? line : line.substring(split + 2)).trim();
  }
}
