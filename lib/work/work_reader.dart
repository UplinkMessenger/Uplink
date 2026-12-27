/// What each app's reader does (lib/work/readers): say who a token is, read what a link names, and change it.
library;

import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;

import '../l10n/words.dart';
import 'work_item.dart';
import 'work_link.dart';
import 'work_net.dart';

/// Someone signed in to one of the apps, kept on this device alone.
class WorkAccount {
  const WorkAccount({required this.service, required this.id, required this.name, required this.token, this.who = '', this.whoId = '', this.places = const {}});

  final WorkService service;

  /// The app's own name for this account, the same however often its token is made anew.
  final String id;

  /// What the person knows it by: a workspace, an organization, a team.
  final String name;
  final String token;

  /// Who one is there, and the app's id for them: what "Assign to me" gives.
  final String who, whoId;

  /// The places it reaches, by their short name in an address, each with what the app has to be told to look there:
  /// Sentry's region, Vercel's team id.
  final Map<String, String> places;

  String get key => core.workAccountKey(service.name, id);

  Map<String, Object?> toJson() => jsonDecode(encode()) as Map<String, Object?>;

  String encode() => core.workKeepAccount((
    service: service.name, id: id, name: name, token: token, who: who, whoId: whoId, places: jsonEncode(places),
  ));

  static WorkAccount? of(Object? v) {
    try {
      final body = core.workAccount(jsonEncode(v));
      return body == null ? null : WorkAccount.fromVault(jsonDecode(body) as Map);
    } on JsonUnsupportedObjectError {
      return null;
    }
  }

  factory WorkAccount.fromVault(Map v) => WorkAccount(
    service: WorkService.values.byName(v['service'] as String),
    id: v['id'] as String,
    name: v['name'] as String,
    token: v['token'] as String,
    who: v['who'] as String? ?? '',
    whoId: v['whoId'] as String? ?? '',
    places: (v['places'] as Map? ?? const {}).cast<String, String>(),
  );
}

abstract class WorkReader {
  const WorkReader();
  WorkService get service;

  /// Where a token is made, and how it begins.
  String get tokenPage => core.workSetupLink(service.name)!.page;
  String get tokenStart => core.workSetupLink(service.name)!.example;

  /// What to choose there, in a line or two.
  String get tokenHelp;

  bool looksLikeToken(String s) => core.workToken(service.name, s);

  /// How it is asked with [token].
  WorkAsk ask(WorkSend send, String token) {
    final endpoint = core.workEndpoint(service.name);
    if (endpoint == null) throw const WorkError(WorkTrouble.hidden);
    return WorkAsk(send, endpoint.host, {
      endpoint.header: '${endpoint.prefix}$token',
      if (endpoint.version case final version?) version.name: version.value,
    });
  }

  core.WorkTarget _target(String operation, {WorkAccount? account, WorkLink? link, String key = '', String value = '', String label = '', String words = ''}) => (
    service: service.name,
    operation: operation,
    url: link?.source ?? '',
    who: account?.whoId ?? '',
    places: jsonEncode(account?.places ?? const {}),
    key: key,
    value: value,
    label: label,
    words: words,
  );

  /// Whose [token] is. Throws a [WorkError] where the app doesn't take it.
  Future<WorkAccount> who(WorkAsk ask, String token) async {
    final account = (await ask.run(_target('who'))).identity!;
    return WorkAccount(
      service: service, id: account.id, token: token, who: account.who, whoId: account.whoId,
      name: account.more == 0 ? account.name : '{name} and {n} more'.tf({'name': account.name, 'n': account.more}),
      places: (jsonDecode(account.places) as Map).cast<String, String>(),
    );
  }

  /// What [link] names, as [account] sees it.
  Future<WorkItem> read(WorkAsk ask, WorkAccount account, WorkLink link) async =>
      show(account, link, await ask.run(_target('read', account: account, link: link)));

  /// Give the core's card its local words and icons.
  WorkItem show(WorkAccount account, WorkLink link, core.WorkPlan card);

  Future<void> act(WorkAsk ask, WorkAccount account, WorkItem item, WorkAct act, String words) async {
    await ask.run(_target('act', account: account, link: item.link, key: act.id, label: item.title, words: words));
  }

  Future<void> change(WorkAsk ask, WorkAccount account, WorkItem item, WorkField field, WorkState to) async {
    await ask.run(_target('change', account: account, link: item.link, key: field.key, value: to.id, label: to.name));
  }
}
