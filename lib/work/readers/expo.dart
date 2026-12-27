/// Expo's builds, updates and submissions. Expo has written no page about asking for these. The core uses the
/// ones its own command line tool asks (github.com/expo/eas-cli), which it may change. A card then says it could not be
/// read, and the link still opens.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../l10n/words.dart';
import '../work_item.dart';
import '../work_link.dart';
import '../work_net.dart';
import '../work_reader.dart';

class ExpoReader extends WorkReader {
  const ExpoReader();

  @override
  WorkService get service => WorkService.expo;
  @override
  String get tokenPage => 'https://expo.dev/settings/access-tokens';
  @override
  String get tokenStart => '';
  @override
  String get tokenHelp => 'Make a personal access token. It opens the projects of every account you are in.'.t;

  @override
  WorkItem show(WorkAccount account, WorkLink link, core.WorkPlan plan) {
    final at = workTime(plan.at);
    if (plan.update case final update?) return _update(link, update, at);
    final card = plan.build!;
    final made = workTime(plan.made);
    if (link.kind == WorkKind.submission) return _submission(link, card, at ?? made);
    return _build(link, card, at, made, workTime(plan.started));
  }

  static WorkItem _build(WorkLink link, core.WorkExpoCard card, DateTime? to, DateTime? made, DateTime? from) {
    final state = card.status, version = card.version, platform = card.platform;
    final profile = card.profile, install = state.install, by = card.actor;
    final took = from != null && to != null && to.isAfter(from) ? workSpan(to.difference(from)) : '';
    return WorkItem(
      link: link,
      title: version.isEmpty ? '{platform} build'.tf({'platform': platform}) : '{platform} build {version}'.tf({'platform': platform, 'version': version}),
      where: card.app,
      note: [
        if (profile.isNotEmpty) profile,
        if (card.finished && took.isNotEmpty) 'built in {time}'.tf({'time': took}) else if (card.queue case final n?) '{n} in line'.tf({'n': n}) else if (card.error.isNotEmpty) card.error,
      ].join(', '),
      words: card.words,
      state: WorkState(state.name, WorkTone.values.byName(state.tone)),
      facts: [if (profile.isNotEmpty) profile, if (took.isNotEmpty && card.finished) 'Built in {time}'.tf({'time': took})],
      owner: by.isEmpty ? null : WorkPerson(by),
      at: to ?? made,
      moving: state.moving,
      needs: state.needs,
      scan: install ? link.url : '',
      acts: [
        if (install) WorkAct('install', label: 'Install', icon: Lucide.download, does: WorkDoes.open, url: link.url),
        WorkAct('copy', label: 'Copy link', icon: Lucide.copy, does: WorkDoes.copy, url: link.url),
      ],
    );
  }

  static WorkItem _submission(WorkLink link, core.WorkExpoCard card, DateTime? at) {
    final state = card.status, version = card.version, by = card.actor;
    return WorkItem(
      link: link,
      title: card.platform == 'Android' ? 'Sent to Google Play'.t : 'Sent to the App Store'.t,
      where: card.app,
      note: card.note,
      words: card.words,
      state: WorkState(state.name, WorkTone.values.byName(state.tone)),
      facts: [if (version.isNotEmpty) version],
      owner: by.isEmpty ? null : WorkPerson(by),
      at: at,
      moving: state.moving,
      needs: state.needs,
      acts: [WorkAct('copy', label: 'Copy link', icon: Lucide.copy, does: WorkDoes.copy, url: link.url)],
    );
  }

  static WorkItem _update(WorkLink link, core.WorkUpdate update, DateTime? at) {
    final branch = update.branch, platforms = update.platforms;
    final by = update.actor, message = update.message, runtime = update.runtime;
    return WorkItem(
      link: link,
      title: message.isEmpty ? 'Update'.t : message,
      where: update.app,
      note: [if (branch.isNotEmpty) branch, platforms.join(', ')].where((w) => w.isNotEmpty).join(', '),
      state: const WorkState('Published', WorkTone.good),
      facts: [if (branch.isNotEmpty) branch, ...platforms, if (runtime.isNotEmpty) 'Runs on {version}'.tf({'version': runtime})],
      owner: by.isEmpty ? null : WorkPerson(by),
      at: at,
      acts: [WorkAct('copy', label: 'Copy link', icon: Lucide.copy, does: WorkDoes.copy, url: link.url)],
    );
  }
}
