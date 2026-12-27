import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;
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

  /// What the account keeps: null for anything that is no sign-in.
  static SyncedSignIn? read(Object? entry) => _unpack(jsonEncode(entry));

  static SyncedSignIn? _unpack(String text) {
    final packet = core.signInUnpack(text);
    if (packet == null) return null;
    return SyncedSignIn(
      {for (final c in packet.cookies) c.name: c.value},
      at: packet.at, agent: packet.agent, site: packet.site,
      others: [for (final other in packet.others) ?_unpack(other)],
    );
  }

  String _pack(String? from) => core.signInPack((
    cookies: [for (final c in cookies.entries) (name: c.key, value: c.value)],
    at: at, agent: agent, site: site,
    others: [for (final other in others) other._pack(null)],
  ), from);

  Map<String, Object?> toJson({String? from}) => (jsonDecode(_pack(from)) as Map).cast<String, Object?>();
}
