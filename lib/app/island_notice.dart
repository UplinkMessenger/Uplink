import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/foundation.dart';

import '../sms.dart' show Person;

/// A foreground notification, shared by the profile island and the banner
/// on layouts without an island. Its text has already passed preview policy.
@immutable
class IslandNotice {
  const IslandNotice({required this.key, required this.who, required this.said, this.thread, this.people, this.picture, this.unread = 1});
  final String key;
  final int? thread;
  final String who;
  final String said;
  final List<Person>? people;
  final Uint8List? picture;
  final int unread;
}

class IslandNotices {
  IslandNotices._();

  static final duration = Duration(milliseconds: placement().durationMs);

  static core.ForegroundNotice placement({int? thread, int? open, bool island = false, bool on = true, bool previews = true, bool locked = false}) =>
      core.foregroundNotice(thread: thread, open: open, hasIsland: island, on: on, previews: previews, locked: locked);
  static final latest = ValueNotifier<IslandNotice?>(null);

  static void say(int thread, String who, String said, {List<Person>? people, int unread = 1}) =>
      latest.value = IslandNotice(key: 'chat:$thread', thread: thread, who: who, said: said, people: people, unread: unread);

  /// Reading one conversation must not dismiss a newer alert for another.
  static void clear(String key) {
    if (latest.value?.key == key) latest.value = null;
  }
}
