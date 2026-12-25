import 'package:flutter/foundation.dart';

/// A sign-in to one of the services, whole, as the account's devices hand it to each other (lib/inbox/curl_sync.dart):
/// everything the next device needs to go on with the session as the one that made it does.
///
/// It is written as an entry of the account's sealed blob. Only [cookies] and [at] were there at first, and that is all
/// an older build and the browser extension read and write, so the rest is beside them and may be missing.
@immutable
class SyncedSignIn {
  const SyncedSignIn(this.cookies, {this.at = 0, this.agent = '', this.site = '', this.others = const []});

  /// The cookies, with Discord's and Slack's token among them as `token`.
  final Map<String, String> cookies;

  /// When it was made, in milliseconds; 0 where that is not known.
  final int at;

  /// The name of the browser the session was made in; '' where the helper goes by its own. A service may end a session
  /// that turns up under another name (X and Slack look for that), so it goes with the cookies.
  final String agent;

  /// Which of a service's sites it is of ('facebook'), where the service has more than one; '' where that isn't said.
  final String site;

  /// The sign-ins to the service's other workspaces (Slack's): each has a token of its own.
  final List<SyncedSignIn> others;

  /// This one and the [others], each on its own.
  Iterable<SyncedSignIn> get each sync* {
    yield others.isEmpty ? this : SyncedSignIn(cookies, at: at, agent: agent, site: site);
    yield* others;
  }

  /// The same sign-in, made at [at].
  SyncedSignIn made(int at) => SyncedSignIn(cookies, at: at, agent: agent, site: site, others: others);

  /// What the account keeps: null for anything that is no sign-in.
  static SyncedSignIn? read(Object? entry) {
    if (entry is! Map || entry['cookies'] is! Map) return null;
    final cookies = {for (final c in (entry['cookies'] as Map).entries) '${c.key}': '${c.value}'};
    if (cookies.isEmpty) return null;
    String words(String key) => entry[key] is String ? entry[key] as String : '';
    return SyncedSignIn(
      cookies,
      at: (entry['at'] as num?)?.toInt() ?? 0,
      agent: words('agent'),
      site: words('site'),
      others: [
        if (entry['others'] case final List more)
          for (final m in more) ?read(m),
      ],
    );
  }

  /// As it is kept, [from] the device of that name.
  Map<String, Object?> toJson({String? from}) => {
        'cookies': cookies,
        if (at > 0) 'at': at,
        'from': ?from,
        if (agent.isNotEmpty) 'agent': agent,
        if (site.isNotEmpty) 'site': site,
        if (others.isNotEmpty) 'others': [for (final o in others) o.toJson()],
      };

  /// Whether [other] signs in to the same as this one does, whenever each was made.
  bool same(SyncedSignIn other) =>
      mapEquals(cookies, other.cookies) &&
      agent == other.agent &&
      site == other.site &&
      others.length == other.others.length &&
      [for (var i = 0; i < others.length; i++) others[i].same(other.others[i])].every((s) => s);

  /// Whether this one, of the same session as [other], says everything that one does and something more: the browser it
  /// was made in, its site, or another workspace. Builds up to 0.16.3 kept the cookies alone.
  bool completes(SyncedSignIn other) {
    if (other.agent.isNotEmpty && other.agent != agent || other.site.isNotEmpty && other.site != site) return false;
    if (!other.others.every((o) => others.any((mine) => mine.cookies['token'] == o.cookies['token']))) return false;
    return agent != other.agent || site != other.site || others.length > other.others.length;
  }
}
