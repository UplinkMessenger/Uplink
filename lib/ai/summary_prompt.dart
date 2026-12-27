import 'package:uplink_core/uplink_core.dart' as core;

import '../l10n/words.dart';
import 'summary_language.dart';

enum SummaryKind {
  conversation,
  message,
  tldr,
  chatMap,
  actions;

  static final settings = core.recapLocalSettings();
  static final _policies = {for (final policy in settings.kinds) policy.name: policy};
  bool get isRecap => _policies[name]!.recap;

  /// Only changes which affect this kind of answer retire an in-flight request.
  String get outputCode => _policies[name]!.localized ? SummaryLanguage.code : '';

  static String get _language => Words.languages[SummaryLanguage.code] ?? '';
  static String get briefDashboard => core.recapShortPrompt(SummaryLanguage.code, _language);

  String? instructions(String transcript) => isRecap
      ? core.recapPrompt(kind: name, text: transcript, code: SummaryLanguage.code, language: _language)
      : null;

  static String? clean(String? answer) => answer == null ? null : core.recapClean(answer);
  bool allows(String transcript) => core.recapAllowed(transcript, isRecap);

  static String line({required bool mine, required String who, required String text}) =>
      core.recapTranscript([(mine: mine, who: who, text: text)]);

  static String bodyOf(String line) => core.recapBody(line);
}
