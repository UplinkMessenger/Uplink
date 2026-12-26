/// What each app's reader does (lib/work/readers): say who a token is, read what a link names, and change it.
library;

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

  String get key => '${service.name}:$id';

  Map<String, Object?> toJson() => {
        'service': service.name, 'id': id, 'name': name, 'token': token,
        if (who.isNotEmpty) 'who': who, if (whoId.isNotEmpty) 'whoId': whoId, if (places.isNotEmpty) 'places': places,
      };

  static WorkAccount? of(Object? v) {
    if (v is! Map) return null;
    final service = WorkService.named('${v['service']}');
    final id = v['id'], name = v['name'], token = v['token'];
    if (service == null || id is! String || name is! String || token is! String || token.isEmpty) return null;
    return WorkAccount(
      service: service, id: id, name: name, token: token,
      who: v['who'] is String ? v['who'] as String : '', whoId: v['whoId'] is String ? v['whoId'] as String : '',
      places: {for (final e in workMap(v['places']).entries) if (e.value is String) e.key: e.value as String},
    );
  }
}

abstract class WorkReader {
  const WorkReader();
  WorkService get service;

  /// Where a token is made, and how it begins.
  String get tokenPage;
  String get tokenStart;

  /// What to choose there, in a line or two.
  String get tokenHelp;

  bool looksLikeToken(String s);

  /// How it is asked with [token].
  WorkAsk ask(WorkSend send, String token);

  /// Whose [token] is. Throws a [WorkError] where the app doesn't take it.
  Future<WorkAccount> who(WorkAsk ask, String token);

  /// What [link] names, as [account] sees it.
  Future<WorkItem> read(WorkAsk ask, WorkAccount account, WorkLink link);

  /// Does what the button [act] says. [words] are the ones written for it, where it takes some.
  Future<void> act(WorkAsk ask, WorkAccount account, WorkItem item, WorkAct act, String words) => throw const WorkError(WorkTrouble.readOnly);

  /// Changes [field] to [to].
  Future<void> change(WorkAsk ask, WorkAccount account, WorkItem item, WorkField field, WorkState to) => throw const WorkError(WorkTrouble.readOnly);
}
