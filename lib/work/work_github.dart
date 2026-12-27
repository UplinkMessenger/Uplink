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
    state: shown.tone == null ? null : WorkState(p.state, WorkTone.values.byName(shown.tone!)),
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
