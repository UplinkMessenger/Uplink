/// Expo's builds, updates and submissions. Expo has written no page about asking for these; the questions below are the
/// ones its own command line tool asks (github.com/expo/eas-cli), which it may change. A card then says it could not be
/// read, and the link still opens.
library;

import 'dart:convert';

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
  bool looksLikeToken(String s) => core.workToken('expo', s);

  @override
  WorkAsk ask(WorkSend send, String token) => WorkAsk(send, 'api.expo.dev', {'Authorization': 'Bearer $token'});

  @override
  Future<WorkAccount> who(WorkAsk ask, String token) async {
    final me = workMap((await ask.graph('/graphql', 'query { meActor { id displayName accounts { id name } } }'))['meActor']);
    return identity(token, me, unavailable: WorkTrouble.signedOut);
  }

  static const _app = 'app { name slug ownerAccount { name } }';

  @override
  Future<WorkItem> read(WorkAsk ask, WorkAccount account, WorkLink link) async {
    if (!account.places.containsKey(link.place)) throw const WorkError(WorkTrouble.hidden);
    switch (link.kind) {
      case WorkKind.build:
        final b = workMap(workMap((await ask.graph('/graphql', 'query (\$id: ID!) { builds { byId(buildId: \$id) { id status platform appVersion appBuildVersion buildProfile distribution createdAt completedAt workerStartedAt queuePosition gitCommitMessage message error { message } artifacts { applicationArchiveUrl } initiatingActor { displayName } $_app } } }', {'id': link.id}))['builds'])['byId']);
        return _build(link, b);
      case WorkKind.submission:
        final s = workMap(workMap((await ask.graph('/graphql', 'query (\$id: ID!) { submissions { byId(submissionId: \$id) { id status platform createdAt completedAt error { message } initiatingActor { displayName } submittedBuild { appVersion appBuildVersion } $_app } } }', {'id': link.id}))['submissions'])['byId']);
        return _submission(link, s);
      default:
        final list = workList((await ask.graph('/graphql', 'query (\$id: ID!) { updatesByGroup(group: \$id) { id message platform createdAt runtimeVersion actor { displayName } branch { name } $_app } }', {'id': link.id}))['updatesByGroup']).map(workMap).toList();
        if (list.isEmpty) throw const WorkError(WorkTrouble.hidden);
        return _update(link, list);
    }
  }

  static String _platform(Object? p) => core.workPlatforms(['$p']).firstOrNull ?? '';
  static String _version(Map<String, Object?> b) => core.workVersion(jsonEncode(b));

  static WorkItem _build(WorkLink link, Map<String, Object?> b) {
    if (b.isEmpty) throw const WorkError(WorkTrouble.hidden);
    final status = b['status'], app = workMap(b['app']);
    final from = workTime(b['workerStartedAt']), to = workTime(b['completedAt']), made = workTime(b['createdAt']);
    final took = from != null && to != null && to.isAfter(from) ? workSpan(to.difference(from)) : '';
    final wrong = workWords(workMap(b['error'])['message']);
    final profile = workWords(b['buildProfile'], most: 40), place = (b['queuePosition'] as num?)?.toInt();
    final state = core.workBuild('build', jsonEncode(b));
    final version = _version(b), platform = _platform(b['platform']);
    final by = workWords(workMap(b['initiatingActor'])['displayName'], most: 60);
    // Built for the team to install, and the file is there.
    final install = state.install;
    final about = workWords(b['message']).isNotEmpty ? workWords(b['message']) : workWords(b['gitCommitMessage']);
    return WorkItem(
      link: link,
      title: version.isEmpty ? '{platform} build'.tf({'platform': platform}) : '{platform} build {version}'.tf({'platform': platform, 'version': version}),
      where: workWords(app['name'], most: 60),
      note: [
        if (profile.isNotEmpty) profile,
        if (status == 'FINISHED' && took.isNotEmpty) 'built in {time}'.tf({'time': took}) else if (state.waiting && place != null && place > 0) '{n} in line'.tf({'n': place}) else if (status == 'ERRORED' && wrong.isNotEmpty) wrong,
      ].join(', '),
      words: status == 'ERRORED' ? wrong : about,
      state: WorkState(state.name, WorkTone.values.byName(state.tone)),
      facts: [if (profile.isNotEmpty) profile, if (took.isNotEmpty && status == 'FINISHED') 'Built in {time}'.tf({'time': took})],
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

  static WorkItem _submission(WorkLink link, Map<String, Object?> s) {
    if (s.isEmpty) throw const WorkError(WorkTrouble.hidden);
    final state = core.workBuild('submission', jsonEncode(s));
    final status = s['status'], platform = _platform(s['platform']);
    final wrong = workWords(workMap(s['error'])['message']), version = _version(workMap(s['submittedBuild']));
    final by = workWords(workMap(s['initiatingActor'])['displayName'], most: 60);
    return WorkItem(
      link: link,
      title: platform == 'Android' ? 'Sent to Google Play'.t : 'Sent to the App Store'.t,
      where: workWords(workMap(s['app'])['name'], most: 60),
      note: status == 'ERRORED' && wrong.isNotEmpty ? wrong : version,
      words: wrong,
      state: WorkState(state.name, WorkTone.values.byName(state.tone)),
      facts: [if (version.isNotEmpty) version],
      owner: by.isEmpty ? null : WorkPerson(by),
      at: workTime(s['completedAt']) ?? workTime(s['createdAt']),
      moving: state.moving,
      needs: state.needs,
      acts: [WorkAct('copy', label: 'Copy link', icon: Lucide.copy, does: WorkDoes.copy, url: link.url)],
    );
  }

  static WorkItem _update(WorkLink link, List<Map<String, Object?>> list) {
    final u = list.first, branch = workWords(workMap(u['branch'])['name'], most: 60);
    final platforms = core.workPlatforms([for (final x in list) '${x['platform']}']);
    final by = workWords(workMap(u['actor'])['displayName'], most: 60), message = workWords(u['message']);
    final runtime = workWords(u['runtimeVersion'], most: 30);
    return WorkItem(
      link: link,
      title: message.isEmpty ? 'Update'.t : message,
      where: workWords(workMap(u['app'])['name'], most: 60),
      note: [if (branch.isNotEmpty) branch, platforms.join(', ')].where((w) => w.isNotEmpty).join(', '),
      state: const WorkState('Published', WorkTone.good),
      facts: [if (branch.isNotEmpty) branch, ...platforms, if (runtime.isNotEmpty) 'Runs on {version}'.tf({'version': runtime})],
      owner: by.isEmpty ? null : WorkPerson(by),
      at: workTime(u['createdAt']),
      acts: [WorkAct('copy', label: 'Copy link', icon: Lucide.copy, does: WorkDoes.copy, url: link.url)],
    );
  }
}
