/// The helper's layout for the channel picker and the circle plan returned by the core.
library;

import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;

import '../circles/circle.dart';
import '../l10n/words.dart';
import '../voice/voice.dart' show SpaceKind;

/// Each permission by its bit's place (the bit is `1 << place`). A bit field is read as a [BigInt]: Discord's go past
/// 32 bits, which a browser's numbers lose under `&`.
abstract final class DiscordPerm {
  static const createInvite = 0;
  static const kick = 1;
  static const ban = 2;
  static const administrator = 3;
  static const manageChannels = 4;
  static const manageGuild = 5;
  static const viewAuditLog = 7;
  static const viewChannel = 10;
  static const sendMessages = 11;
  static const manageMessages = 13;
  static const attachFiles = 15;
  static const mentionEveryone = 17;
  static const connect = 20;
  static const speak = 21;
  static const muteMembers = 22;
  static const deafenMembers = 23;
  static const moveMembers = 24;
  static const manageNicknames = 27;
  static const manageRoles = 28;
  static const manageWebhooks = 29;
  static const manageExpressions = 30;
  static const manageEvents = 33;
  static const manageThreads = 34;
  static const moderateMembers = 40;

  /// Whether [bits] has the permission at [place].
  static bool has(BigInt bits, int place) => (bits >> place) & BigInt.one == BigInt.one;
}

/// The name of a permission in the report, as Discord's own settings call it.
String discordPermName(int place) => switch (place) {
      DiscordPerm.kick => 'Kick members'.t,
      DiscordPerm.ban => 'Ban members'.t,
      DiscordPerm.viewAuditLog => 'View audit log'.t,
      DiscordPerm.manageMessages => 'Manage messages'.t,
      DiscordPerm.mentionEveryone => 'Mention @everyone'.t,
      DiscordPerm.muteMembers => 'Mute members'.t,
      DiscordPerm.deafenMembers => 'Deafen members'.t,
      DiscordPerm.moveMembers => 'Move members'.t,
      DiscordPerm.manageNicknames => 'Manage nicknames'.t,
      DiscordPerm.manageWebhooks => 'Manage webhooks'.t,
      DiscordPerm.manageExpressions => 'Manage emoji and stickers'.t,
      DiscordPerm.manageEvents => 'Manage events'.t,
      DiscordPerm.manageThreads => 'Manage threads'.t,
      DiscordPerm.moderateMembers => 'Time out members'.t,
      _ => 'Permission {n}'.tf({'n': place}),
    };

Set<CirclePerm> circlePermsOf(BigInt bits, {bool admin = true}) => CirclePerm.ofBits(core.cloneGrants(bits.toString(), admin));

/// A bit field as the helper writes it: a decimal string (a number from an older helper).
BigInt discordBits(Object? v) => v is int ? BigInt.from(v) : (v is num ? BigInt.from(v.toInt()) : BigInt.tryParse('${v ?? ''}') ?? BigInt.zero);

final circleHueRgb = Map<String, int>.fromIterables(circleHues, core.clonePalette());

String nearestHue(int color) => core.cloneHue(color);

typedef DiscordMap = Map<String, Object?>;
typedef DiscordThread = ({String id, bool archived});

class DiscordChannel {
  DiscordChannel._(DiscordMap j)
      : id = j['id'] as String,
        name = j['name'] as String,
        isVoice = j['voice'] as bool,
        private = j['private'] as bool,
        visible = j['visible'] as bool,
        picked = j['picked'] as bool,
        threads = [for (final t in (j['threads'] as List).cast<DiscordMap>()) (id: t['id'] as String, archived: t['archived'] as bool)];

  final String id, name;
  final bool isVoice, private, visible, picked;
  final List<DiscordThread> threads;
}

class DiscordLayout {
  DiscordLayout._(this._body, DiscordMap preview)
      : name = preview['name'] as String,
        roleCount = preview['roles'] as int,
        spaceChannels = (preview['channels'] as List).cast<DiscordMap>().map(DiscordChannel._).toList();

  final String _body, name;
  final int roleCount;
  final List<DiscordChannel> spaceChannels;

  factory DiscordLayout.fromJson(DiscordMap source) {
    final body = jsonEncode(source);
    return DiscordLayout._(body, jsonDecode(core.clonePreview(body)) as DiscordMap);
  }

  List<DiscordThread> threadsOf(String channel) => spaceChannels.where((c) => c.id == channel).firstOrNull?.threads ?? const [];
  static bool pickedByDefault(DiscordChannel c) => c.picked;
}

class CloneReport {
  CloneReport._(DiscordMap j)
      : unmatched = {for (final e in (j['unmatched'] as DiscordMap).entries) int.parse(e.key): (e.value as List).cast<String>()},
        hiddenBrought = (j['hiddenBrought'] as List).cast<String>(),
        hiddenLeft = (j['hiddenLeft'] as List).cast<String>(),
        rolesOver = (j['rolesOver'] as List).cast<String>(),
        rolesManaged = (j['rolesManaged'] as List).cast<String>(),
        memberOverwrites = j['memberOverwrites'] as int,
        kindless = (j['kindless'] as List).cast<String>(),
        notPicked = (j['notPicked'] as List).cast<String>(),
        spacesOver = (j['spacesOver'] as List).cast<String>(),
        threadsBrought = j['threadsBrought'] as int,
        threadsLeft = j['threadsLeft'] as int;

  final Map<int, List<String>> unmatched;
  final List<String> hiddenBrought, hiddenLeft, rolesOver, rolesManaged;
  final List<String> kindless, notPicked, spacesOver;
  final int memberOverwrites, threadsBrought, threadsLeft;
}

/// Use the first manifest as it was planned, including the exact role ids and per-space exceptions.
class ClonePlan {
  ClonePlan.fromJson(DiscordMap j)
      : name = j['name'] as String,
        spaces = [
          for (final s in (j['spaces'] as List).cast<DiscordMap>())
            CircleSpace(seed: s['s'] as String, name: s['n'] as String, kind: SpaceKind.of(s['k']), order: s['o'] as int, section: s['g'] as String?),
        ],
        _extra = j['extra'] as DiscordMap,
        groupings = (j['groups'] as List).cast<String>(),
        topics = (j['topics'] as DiscordMap).cast<String, String>(),
        spaceOf = (j['spaceOf'] as DiscordMap).cast<String, String>(),
        report = CloneReport._(j['report'] as DiscordMap);

  final String name;
  final List<CircleSpace> spaces;
  final DiscordMap _extra;
  final List<String> groupings;
  final Map<String, String> topics, spaceOf;
  final CloneReport report;

  late final _manifest = CircleManifest(owner: '', name: name, spaces: spaces, extra: _extra);
  List<CircleRole> get roles => _manifest.roles;
  Set<CirclePerm> get everyone => _manifest.everyone;
  Map<String, Map<String, CircleOverride>> get overrides => _manifest.overrides;

  DiscordMap extra({DiscordMap more = const {}}) => {...more, ..._extra};
}

ClonePlan mapLayout(DiscordLayout layout, {Set<String>? picked, bool threads = true}) =>
    ClonePlan.fromJson(jsonDecode(core.clonePlan(body: layout._body, picked: picked?.toList(), threads: threads)) as DiscordMap);
