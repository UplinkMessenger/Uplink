/// GitHub, whose accounts and reading are its plugin's (lib/github/github.dart), as a [WorkItem], so both looks draw it
/// as they draw the rest.
library;

import '../github/github.dart';
import '../github/link.dart';
import '../l10n/words.dart';
import 'work_item.dart';
import 'work_link.dart';
import 'work_net.dart';

WorkItem workOfGitHub(WorkLink link, GitHubPreview p) {
  final g = link.github!;
  final by = p.facts.where((f) => f.startsWith('@')).firstOrNull;
  final lines = p.facts.where((f) => f.startsWith('+')).firstOrNull;
  final number = g.ref.isEmpty ? '' : g.kind == GitHubKind.commit ? g.ref.substring(0, 7) : '#${g.ref}';
  final dated = p.facts.where((f) => f.startsWith('Updated ')).firstOrNull;
  final repo = g.kind == GitHubKind.repository;
  return WorkItem(
    link: link,
    title: repo ? g.repo : p.title,
    where: repo ? p.visibility.t : g.repo,
    note: [if (repo) p.summary else '${g.repo.split('/').last} $number'.trim(), ?lines].where((w) => w.isNotEmpty).join(', '),
    words: p.summary,
    state: switch (p.state) {
      'Open' => const WorkState('Open', WorkTone.going),
      'Merged' => const WorkState('Merged', WorkTone.good),
      'Closed' => const WorkState('Closed', WorkTone.quiet),
      'Draft' => const WorkState('Draft', WorkTone.quiet),
      'Archived' => const WorkState('Archived', WorkTone.quiet),
      _ => null,
    },
    facts: [for (final f in p.facts) if (f != by && f != dated) f, if (!repo) p.visibility.t],
    owner: by == null ? null : WorkPerson(by.substring(1)),
    at: dated == null ? null : DateTime.tryParse(dated.substring('Updated '.length)),
    needs: false,
  );
}

/// A GitHub fault as one of ours, in its own words.
WorkError workGitHubError(Object? e) => WorkError(
      switch (e) {
        GitHubProblem.missing => WorkTrouble.hidden,
        GitHubProblem.limited => WorkTrouble.busy,
        GitHubProblem.refused => WorkTrouble.signedOut,
        GitHubProblem.cancelled => WorkTrouble.cancelled,
        _ => WorkTrouble.offline,
      },
      e is GitHubProblem ? e.message : GitHubProblem.offline.message,
    );
