/// Sentry's issues: what broke, where in the code, how often in the last day, and who has it.
/// https://docs.sentry.io/api/events/.
library;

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
  bool looksLikeToken(String s) => RegExp(r'^(?:sntryu_[A-Za-z0-9_=+/-]{20,400}|[0-9a-f]{64})$').hasMatch(s);

  @override
  WorkAsk ask(WorkSend send, String token) => WorkAsk(send, 'sentry.io', {'Authorization': 'Bearer $token'});

  /// An organization's data stays in the region it was made in, which has its own host. A token is given to a host of
  /// Sentry's and to no other, whatever an answer says.
  static String _region(Object? url) {
    final host = (url is String ? Uri.tryParse(url)?.host ?? '' : '').toLowerCase();
    return RegExp(r'^(?:[a-z0-9-]+\.)?sentry\.io$').hasMatch(host) ? host : 'sentry.io';
  }

  @override
  Future<WorkAccount> who(WorkAsk ask, String token) async {
    final orgs = workList(await ask.ask('GET', '/api/0/organizations/')).map(workMap).where((o) => o['slug'] is String).toList();
    if (orgs.isEmpty) throw const WorkError(WorkTrouble.hidden);
    // Whose token it is, for "Assign to me". One that may not say so still reads.
    var me = const <String, Object?>{};
    try {
      me = await ask.map('GET', '/api/0/users/me/');
    } on WorkError catch (_) {}
    final names = [for (final o in orgs) workWords(o['name'], most: 40).isEmpty ? '${o['slug']}' : workWords(o['name'], most: 40)];
    final whoId = workWords(me['id']);
    return WorkAccount(
      service: service, id: whoId.isEmpty ? '${orgs.first['slug']}' : whoId, token: token,
      name: names.length == 1 ? names.first : '{name} and {n} more'.tf({'name': names.first, 'n': names.length - 1}),
      who: workWords(me['name'], most: 60), whoId: whoId,
      places: {for (final o in orgs.take(60)) '${o['slug']}'.toLowerCase(): _region(workMap(o['links'])['regionUrl'])},
    );
  }

  static String _path(WorkLink link) => '/api/0/organizations/${link.place}/issues/${link.id}/';
  WorkAsk _there(WorkAsk ask, WorkAccount account, WorkLink link) => ask.at(account.places[link.place] ?? 'sentry.io');

  @override
  Future<WorkItem> read(WorkAsk ask, WorkAccount account, WorkLink link) async {
    // Another organization's issue is not asked about with this account.
    if (!account.places.containsKey(link.place)) throw const WorkError(WorkTrouble.hidden);
    final i = await _there(ask, account, link).map('GET', _path(link));
    final events = int.tryParse('${i['count'] ?? ''}') ?? 0, people = (i['userCount'] as num?)?.toInt() ?? 0;
    final resolved = i['status'] == 'resolved', ignored = i['status'] == 'ignored' || i['status'] == 'muted';
    final loud = i['level'] == 'error' || i['level'] == 'fatal';
    final to = workMap(i['assignedTo']);
    final owner = to.isEmpty ? null : WorkPerson(workWords(to['name'], most: 60), id: '${to['id'] ?? ''}');
    final open = !resolved && !ignored;
    final said = events == 1 ? '1 event'.t : '{n} events'.tf({'n': _short(events)});
    final whom = people == 1 ? '1 person'.t : '{n} people'.tf({'n': _short(people)});
    final release = workMap(i['firstRelease']);
    final version = workWords(release['shortVersion'] ?? release['version'], most: 40);
    final bars = [for (final b in workList(workMap(i['stats'])['24h'])) if (b is List && b.length > 1 && b[1] is num) (b[1] as num).toInt()];
    final url = workUrl(i['permalink']);
    return WorkItem(
      link: url.isEmpty ? link : link.opening(url),
      title: workWords(i['title'], most: 160).isEmpty ? link.id : workWords(i['title'], most: 160),
      where: workWords(workMap(i['project'])['name'], most: 60),
      note: people > 0 ? '$said, $whom' : said,
      code: workWords(i['culprit'], most: 140),
      state: resolved
          ? const WorkState('Resolved', WorkTone.good)
          : ignored
          ? const WorkState('Archived', WorkTone.quiet)
          : switch (i['substatus']) {
              'regressed' => const WorkState('Came back', WorkTone.bad),
              'escalating' => const WorkState('Getting worse', WorkTone.bad),
              'new' => WorkState('New', loud ? WorkTone.bad : WorkTone.attention),
              _ => WorkState('Unresolved', loud ? WorkTone.bad : WorkTone.attention),
            },
      facts: [
        said,
        if (people > 0) whom,
        if (version.isNotEmpty) 'Since {version}'.tf({'version': version}),
      ],
      bars: bars.length > 24 ? bars.sublist(bars.length - 24) : bars,
      owner: owner,
      ownable: true,
      at: workTime(i['lastSeen']),
      needs: open && loud && owner == null,
      acts: [
        if (open)
          const WorkAct('resolve', label: 'Resolve', icon: Lucide.circleCheck, done: 'Resolved in Sentry')
        else
          const WorkAct('unresolve', label: 'Reopen', icon: Lucide.undo2, done: 'Open again in Sentry'),
        if (open && account.whoId.isNotEmpty && owner?.id != account.whoId) const WorkAct('assign', label: 'Assign to me', icon: Lucide.userPlus, done: 'Assigned to you'),
      ],
    );
  }

  static String _short(int n) => n < 10000 ? '$n' : n < 1000000 ? '${n ~/ 1000}k' : '${(n / 1000000).toStringAsFixed(1)}m';

  @override
  Future<void> act(WorkAsk ask, WorkAccount account, WorkItem item, WorkAct act, String words) async {
    await _there(ask, account, item.link).ask('PUT', _path(item.link), body: switch (act.id) {
      'resolve' => {'status': 'resolved'},
      'unresolve' => {'status': 'unresolved'},
      _ => {'assignedTo': account.whoId},
    });
  }
}
