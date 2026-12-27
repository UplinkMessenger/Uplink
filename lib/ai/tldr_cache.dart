import '../app_state.dart';
import 'summary_prompt.dart';
import 'summary_sync.dart';

/// The same transcript can occur on a day card and in a weekly batch.
class TldrCache {
  TldrCache(AppState app, String card, this.input, {bool week = false});
  final String input;

  String? read() => SummarySync.instance.cached(SummaryKind.tldr, input);
  void save(String? answer) => SummarySync.instance.save(SummaryKind.tldr, input, answer);
}
