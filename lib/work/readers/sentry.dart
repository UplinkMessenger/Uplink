/// Sentry's issues: what broke, where in the code, how often in the last day, and who has it.
/// https://docs.sentry.io/api/events/.
library;

import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../l10n/words.dart';
import '../work_item.dart';
import '../work_link.dart';
import '../work_net.dart';
import '../work_reader.dart';

class SentryReader extends WorkReader {
  const SentryReader();

  @override
  WorkService get service => WorkService.sentry;
  @override
  String get tokenPage => 'https://sentry.io/settings/account/api/auth-tokens/';
  @override
  String get tokenStart => 'sntryu_…';
  @override
  String get tokenHelp => 'Make a personal token that may read your organization and read and write issues and events. Without write, issues can be read here and not resolved.'.t;
  @override
  Future<WorkAccount> who(WorkAsk ask, String token) async {
    final orgs = workList(await ask.ask('GET', '/api/0/organizations/')).map(workMap).where((o) => o['slug'] is String).toList();
    if (orgs.isEmpty) throw const WorkError(WorkTrouble.hidden);
    // Whose token it is, for "Assign to me". One that may not say so still reads.
    var me = const <String, Object?>{};
    try {
      me = await ask.map('GET', '/api/0/users/me/');
    } on WorkError catch (_) {}
    return identity(token, me, places: orgs, unavailable: WorkTrouble.hidden);
  }

  static String _path(WorkLink link) => '/api/0/organizations/${link.place}/issues/${link.id}/';
  WorkAsk _there(WorkAsk ask, WorkAccount account, WorkLink link) => ask.at(account.places[link.place] ?? 'sentry.io');

  @override
  Future<WorkItem> read(WorkAsk ask, WorkAccount account, WorkLink link) async {
    // Another organization's issue is not asked about with this account.
    if (!account.places.containsKey(link.place)) throw const WorkError(WorkTrouble.hidden);
    final i = await _there(ask, account, link).map('GET', _path(link));
    final card = core.workIssueCard(body: jsonEncode(i), who: account.whoId, id: link.id);
    final events = card.events, people = card.people, issue = card.status;
    final said = events == 1 ? '1 event'.t : '{n} events'.tf({'n': _short(events)});
    final whom = people == 1 ? '1 person'.t : '{n} people'.tf({'n': _short(people)});
    final version = card.version;
    return WorkItem(
      link: link.opening(card.url),
      title: card.title,
      where: card.project,
      note: people > 0 ? '$said, $whom' : said,
      code: card.culprit,
      state: WorkState(issue.name, WorkTone.values.byName(issue.tone)),
      facts: [
        said,
        if (people > 0) whom,
        if (version.isNotEmpty) 'Since {version}'.tf({'version': version}),
      ],
      bars: issue.bars,
      owner: card.owner == null ? null : WorkPerson(card.owner!, id: card.ownerId),
      ownable: true,
      at: workTime(i['lastSeen']),
      needs: issue.needs,
      acts: [
        if (issue.open)
          const WorkAct('resolve', label: 'Resolve', icon: Lucide.circleCheck, done: 'Resolved in Sentry')
        else
          const WorkAct('unresolve', label: 'Reopen', icon: Lucide.undo2, done: 'Open again in Sentry'),
        if (issue.assign) const WorkAct('assign', label: 'Assign to me', icon: Lucide.userPlus, done: 'Assigned to you'),
      ],
    );
  }

  static String _short(int n) => n < 10000 ? '$n' : n < 1000000 ? '${n ~/ 1000}k' : '${(n / 1000000).toStringAsFixed(1)}m';

  @override
  Future<void> act(WorkAsk ask, WorkAccount account, WorkItem item, WorkAct act, String words) async {
    final body = core.workIssueChange(act.id, account.whoId);
    if (body == null) throw const WorkError(WorkTrouble.readOnly);
    await _there(ask, account, item.link).ask('PUT', _path(item.link), body: jsonDecode(body));
  }
}
