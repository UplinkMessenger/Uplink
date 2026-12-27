/// GitHub, whose accounts and reading are its plugin's (lib/github/github.dart), as a [WorkItem], so both looks draw it
/// as they draw the rest.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import '../github/github.dart';
import '../github/link.dart' show GitHubPreview;
import '../l10n/words.dart';
import 'work_item.dart';
import 'work_link.dart';
import 'work_net.dart';

// WorkState holds the English label until the card is drawn in the current language.
WorkState? _state(core.WorkGitDetails shown) {
  final status = shown.status;
  if (status == null) return null;
  final tone = WorkTone.values.byName(shown.tone!);
  return switch (status) {
    core.WorkGitStatus.open => WorkState('Open', tone),
    core.WorkGitStatus.merged => WorkState('Merged', tone),
    core.WorkGitStatus.closed => WorkState('Closed', tone),
    core.WorkGitStatus.draft => WorkState('Draft', tone),
    core.WorkGitStatus.archived => WorkState('Archived', tone),
  };
}

WorkItem workOfGitHub(WorkLink link, GitHubPreview p) {
  final g = link.github!;
  final shown = core.workGitDetails(
    repo: g.repo, kind: g.kind.name, reference: g.ref,
    preview: (title: p.title, summary: p.summary, facts: p.facts, visibility: p.visibility.t, state: p.state),
  );
  return WorkItem(
    link: link,
    title: shown.title,
    where: shown.place,
    note: shown.note,
    words: p.summary,
    state: _state(shown),
    facts: shown.facts,
    owner: shown.owner == null ? null : WorkPerson(shown.owner!),
    at: shown.date == null ? null : DateTime.tryParse(shown.date!),
    needs: false,
  );
}

/// A GitHub fault as one of ours, in its own words.
WorkError workGitHubError(Object? e) {
  final problem = e is GitHubProblem ? e : GitHubProblem.offline;
  return WorkError(WorkTrouble.values.byName(core.workPreviewTrouble('github', problem.name)), problem.message);
}
