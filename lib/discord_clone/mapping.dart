/// A Discord server as a circle (Matt, 2026-12-13: "add a 'discord cloner' plugin as well that allows us to quickly
/// clone a discord into uplink and port over all messages within a selected time range, setup the same roles and
/// permissions etc"): the helper's `clone_layout` (sidecar/discord/PROTOCOL.md, The Discord cloner) read into
/// [DiscordLayout], and [mapLayout] turning it into a circle's spaces, groupings, roles, everyone's permissions and
/// each space's overrides, with a [CloneReport] of what had no place.
///
/// - Categories are groupings; text, announcement, forum and media channels texting spaces; voice and stage channels
///   voice spaces. Discord's order is kept: channels in no category first, then each category in its place, a
///   category's text channels before its voice ones, as Discord's own list draws them.
/// - Roles keep their order and names, in the circle hue nearest their colour (none for a role with no colour).
///   @everyone is the circle's everyone; managed roles (bots', boosters', integrations') are left out; at most
///   [circleRolesMax] are kept, the highest.
/// - Each Discord permission maps to the nearest [CirclePerm] ([discordPermMap]); the rest are said in the report.
///   Nobody is given a role: Discord's members are not Uplink's accounts.
/// - A channel's role overwrites are the space's overrides ([CircleOverride]); a member's own are left out. Uplink
///   has no spaces hidden from members, so a channel closed to @everyone is said, and not picked unless chosen.
library;

import 'dart:convert';

import '../circles/circle.dart';
import '../circles/circles.dart' show capName;
import '../l10n/words.dart';
import '../voice/voice.dart' show SpaceKind;

// --- Discord's permission bits (discord.com/developers/docs/topics/permissions; discordgo names the same values, and
// sidecar/discord/clone_test.go TestPermissionBitsAreDiscords holds them) -----------------------------------------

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

/// Which [CirclePerm] each Discord permission is closest to, by its bit's place. ADMINISTRATOR is every one of them.
const discordPermMap = <int, CirclePerm>{
  DiscordPerm.manageGuild: CirclePerm.circle,
  DiscordPerm.manageChannels: CirclePerm.spaces,
  DiscordPerm.manageRoles: CirclePerm.roles,
  DiscordPerm.createInvite: CirclePerm.invite,
  DiscordPerm.sendMessages: CirclePerm.write,
  DiscordPerm.connect: CirclePerm.voice,
  DiscordPerm.speak: CirclePerm.voice,
  DiscordPerm.attachFiles: CirclePerm.files,
};

/// The Discord permissions a role may give that Uplink has nothing for, which the report names where a role kept
/// gives them: the ones a moderator would miss. Those every member has in Discord (reading history, reacting, links)
/// are Uplink's for everyone anyway, and are not said.
const discordUnmatched = [
  DiscordPerm.kick,
  DiscordPerm.ban,
  DiscordPerm.viewAuditLog,
  DiscordPerm.manageMessages,
  DiscordPerm.mentionEveryone,
  DiscordPerm.muteMembers,
  DiscordPerm.deafenMembers,
  DiscordPerm.moveMembers,
  DiscordPerm.manageNicknames,
  DiscordPerm.manageWebhooks,
  DiscordPerm.manageExpressions,
  DiscordPerm.manageEvents,
  DiscordPerm.manageThreads,
  DiscordPerm.moderateMembers,
];

/// The name of one of [discordUnmatched], as Discord's own settings call it.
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

/// [bits] as the circle's permissions: every one for ADMINISTRATOR (unless [admin] is false: a channel's overwrite,
/// where Discord gives it no meaning), else each bit's nearest.
Set<CirclePerm> circlePermsOf(BigInt bits, {bool admin = true}) {
  if (admin && DiscordPerm.has(bits, DiscordPerm.administrator)) return CirclePerm.values.toSet();
  return {for (final e in discordPermMap.entries) if (DiscordPerm.has(bits, e.key)) e.value};
}

/// A bit field as the helper writes it: a decimal string (a number from an older helper).
BigInt discordBits(Object? v) => v is int ? BigInt.from(v) : (v is num ? BigInt.from(v.toInt()) : BigInt.tryParse('${v ?? ''}') ?? BigInt.zero);

/// A small whole number the helper wrote (a place, a colour).
int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

// --- colours ------------------------------------------------------------------------------------------------------

/// Each circle hue's colour, as lib/kit/settings_css.dart's `data-hue` gives it on a light page.
const circleHueRgb = <String, int>{
  'blue': 0x0a6fe0,
  'purple': 0x9a45c9,
  'coral': 0xc8643f,
  'green': 0x2a9d4b,
  'amber': 0xc27c00,
  'indigo': 0x4f5bd5,
  'orange': 0xd9600d,
  'cyan': 0x0a86a8,
  'rose': 0xd6336c,
  'mint': 0x1f9e8f,
  'magenta': 0xb5279f,
  'slate': 0x4a5a70,
};

/// The circle hue nearest Discord's [color] (0xRRGGBB), by a distance weighted as the eye weighs red, green and blue
/// ("redmean"); [circleRoleNoHue] for 0, Discord's "no colour".
String nearestHue(int color) {
  if (color <= 0) return circleRoleNoHue;
  final r = (color >> 16) & 0xff, g = (color >> 8) & 0xff, b = color & 0xff;
  String? best;
  var bestD = double.infinity;
  for (final h in circleHues) {
    final c = circleHueRgb[h]!;
    final r2 = (c >> 16) & 0xff, g2 = (c >> 8) & 0xff, b2 = c & 0xff;
    final mean = (r + r2) / 2;
    final dr = r - r2, dg = g - g2, db = b - b2;
    final d = (2 + mean / 256) * dr * dr + 4 * dg * dg + (2 + (255 - mean) / 256) * db * db;
    if (d < bestD) {
      bestD = d;
      best = h;
    }
  }
  return best!;
}

// --- the layout, as the helper says it ----------------------------------------------------------------------------

class DiscordRole {
  DiscordRole({required this.id, required this.name, this.color = 0, this.position = 0, BigInt? permissions, this.managed = false, this.everyone = false}) : permissions = permissions ?? BigInt.zero;
  final String id, name;
  final int color, position;
  final BigInt permissions;
  final bool managed, everyone;

  static DiscordRole? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    return DiscordRole(
      id: j['id'] as String,
      name: '${j['name'] ?? ''}',
      color: _int(j['color']),
      position: _int(j['position']),
      permissions: discordBits(j['permissions']),
      managed: j['managed'] == true,
      everyone: j['everyone'] == true,
    );
  }
}

class DiscordOverwrite {
  DiscordOverwrite({required this.id, required this.member, BigInt? allow, BigInt? deny})
      : allow = allow ?? BigInt.zero,
        deny = deny ?? BigInt.zero;
  final String id;

  /// One member's own, not a role's.
  final bool member;
  final BigInt allow, deny;

  static DiscordOverwrite? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    return DiscordOverwrite(id: j['id'] as String, member: j['type'] == 'member', allow: discordBits(j['allow']), deny: discordBits(j['deny']));
  }
}

/// A category, channel or thread of the server. [type] is the helper's word (category, text, announce, forum, media,
/// voice, stage, thread, other).
class DiscordChannel {
  const DiscordChannel({required this.id, required this.name, required this.type, this.chat = '', this.position = 0, this.parent = '', this.topic = '', this.overwrites = const [], this.visible = true, this.private = false, this.archived = false});
  final String id, name, type, chat, parent, topic;
  final int position;
  final List<DiscordOverwrite> overwrites;
  final bool visible, private, archived;

  bool get isCategory => type == 'category';
  bool get isThread => type == 'thread';
  bool get isText => const {'text', 'announce', 'forum', 'media'}.contains(type);
  bool get isVoice => type == 'voice' || type == 'stage';

  /// What it becomes in the circle; null for one that becomes nothing (a category, a thread, a kind Uplink has none of).
  SpaceKind? get kind => isText ? SpaceKind.text : (isVoice ? SpaceKind.voice : null);

  static DiscordChannel? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    return DiscordChannel(
      id: j['id'] as String,
      name: '${j['name'] ?? ''}',
      type: '${j['type'] ?? 'other'}',
      chat: '${j['chat'] ?? ''}',
      position: _int(j['position']),
      parent: '${j['parent'] ?? ''}',
      topic: '${j['topic'] ?? ''}',
      overwrites: [for (final o in (j['overwrites'] is List ? j['overwrites'] as List : const [])) ?DiscordOverwrite.fromJson(o)],
      visible: j['visible'] != false,
      private: j['private'] == true,
      archived: j['archived'] == true,
    );
  }
}

/// A server as `clone_layout` says it.
class DiscordLayout {
  const DiscordLayout({required this.id, required this.name, this.icon = '', this.roles = const [], this.channels = const []});
  final String id, name, icon;
  final List<DiscordRole> roles;
  final List<DiscordChannel> channels;

  static DiscordLayout fromJson(Map<String, Object?> j) => DiscordLayout(
        id: '${j['id'] ?? ''}',
        name: '${j['name'] ?? ''}',
        icon: '${j['icon'] ?? ''}',
        roles: [for (final r in (j['roles'] is List ? j['roles'] as List : const [])) ?DiscordRole.fromJson(r)],
        channels: [for (final c in (j['channels'] is List ? j['channels'] as List : const [])) ?DiscordChannel.fromJson(c)],
      );

  DiscordChannel? channel(String id) => channels.where((c) => c.id == id).firstOrNull;

  /// The server's @everyone: the role marked so, or the one with the server's id.
  DiscordRole? get everyone => roles.where((r) => r.everyone || r.id == id).firstOrNull;

  /// Its categories, in their order.
  List<DiscordChannel> get categories => [for (final c in channels) if (c.isCategory) c]..sort(_byPlace);

  /// The channels that can become spaces, in Discord's own order: those in no category, then each category's, text
  /// before voice within each.
  List<DiscordChannel> get spaceChannels {
    final cats = {for (final c in categories) c.id};
    int byKind(DiscordChannel a, DiscordChannel b) => a.isVoice == b.isVoice ? _byPlace(a, b) : (a.isVoice ? 1 : -1);
    final loose = [for (final c in channels) if (c.kind != null && !cats.contains(c.parent)) c]..sort(byKind);
    return [
      ...loose,
      for (final cat in categories) ...[for (final c in channels) if (c.kind != null && c.parent == cat.id) c]..sort(byKind),
    ];
  }

  /// The threads Discord said of [channel], open ones and archived ones alike.
  List<DiscordChannel> threadsOf(String channel) => [for (final c in channels) if (c.isThread && c.parent == channel) c]..sort(_byPlace);

  /// Whether [c] would be picked where the person has not said: every channel they can see that is open to everyone.
  static bool pickedByDefault(DiscordChannel c) => c.visible && !c.private;
}

int _byPlace(DiscordChannel a, DiscordChannel b) => a.position != b.position ? a.position.compareTo(b.position) : (a.id.length != b.id.length ? a.id.length.compareTo(b.id.length) : a.id.compareTo(b.id));

// --- the circle it becomes ----------------------------------------------------------------------------------------

/// What had no place in the circle, for the plain report at the end ([CloneReport.lines]).
class CloneReport {
  /// Discord permissions kept roles give that Uplink has nothing for (by their bit's place: [discordPermName]), with
  /// the roles that give them.
  final Map<int, List<String>> unmatched = {};

  /// Channels closed to @everyone that were brought over anyway (everyone in the circle can see them), and those left
  /// out for it.
  final List<String> hiddenBrought = [], hiddenLeft = [];

  /// Roles past [circleRolesMax], and managed roles (bots', boosters', integrations').
  final List<String> rolesOver = [], rolesManaged = [];

  /// How many overwrites were for one member, which a circle has nothing like.
  int memberOverwrites = 0;

  /// Channels of a kind Uplink has no space for (a directory, a store page), channels not picked, and spaces past what
  /// the circle's signed page holds.
  final List<String> kindless = [], notPicked = [], spacesOver = [];

  /// Threads: how many open ones were folded into their channel's archive, and how many archived ones were left out.
  int threadsBrought = 0, threadsLeft = 0;
}

/// A server's layout as a circle: what [Circles.make] is given, and what the cloner needs to put each channel's
/// messages under its space.
class ClonePlan {
  ClonePlan({required this.name, required this.spaces, required this.roles, required this.everyone, required this.overrides, required this.groupings, required this.topics, required this.spaceOf, required this.report});

  final String name;

  /// The spaces, in Discord's order ([CircleSpace.order] counts up), each under its category's grouping.
  final List<CircleSpace> spaces;

  /// The roles, highest first; [roleOf] which Discord role each was.
  final List<CircleRole> roles;
  final Set<CirclePerm> everyone;

  /// Each space's overrides, by its seed, then by a role's id or [CircleManifest.everyoneId].
  final Map<String, Map<String, CircleOverride>> overrides;
  final List<String> groupings;

  /// What each space is for, by its seed: its channel's topic.
  final Map<String, String> topics;

  /// Which space each picked Discord channel became, by the channel's id.
  final Map<String, String> spaceOf;
  final CloneReport report;

  /// The first manifest's fields beside the spaces (roles, everyone, overrides, groupings), with [more] (a plugin's
  /// choices) under them.
  Map<String, Object?> extra({Map<String, Object?> more = const {}}) {
    var m = CircleManifest(owner: '', name: name, spaces: spaces, extra: more);
    m = CircleManifest(owner: '', name: name, spaces: spaces, extra: m.withRoles(roles: roles, everyone: everyone));
    m = CircleManifest(owner: '', name: name, spaces: spaces, extra: m.withOverrides(overrides, spaces: spaces, roles: roles));
    return m.withGroupings(groupings);
  }
}

/// About what a signed manifest's other parts take beside its body (the signature, the signer's id and key, the room
/// message round it), and what the plugin's own choices take: kept free when spaces are counted.
const _manifestRoom = 6000;

/// [layout] as a circle with the channels in [picked] (their ids; every one [DiscordLayout.pickedByDefault] says where
/// null). Spaces past what one manifest holds are left out from the end, and said.
ClonePlan mapLayout(DiscordLayout layout, {Set<String>? picked, bool threads = true}) {
  final report = CloneReport();
  final chosen = picked ?? {for (final c in layout.spaceChannels) if (DiscordLayout.pickedByDefault(c)) c.id};
  final cats = {for (final c in layout.categories) c.id: c};

  for (final c in layout.channels) {
    if (!c.isCategory && !c.isThread && c.kind == null) report.kindless.add(c.name);
  }

  // Roles, highest first: @everyone and managed ones out, then the highest [circleRolesMax].
  final everyoneRole = layout.everyone;
  final ordered = [...layout.roles.where((r) => r != everyoneRole)]..sort((a, b) => b.position.compareTo(a.position));
  final kept = <DiscordRole>[];
  for (final r in ordered) {
    if (r.managed) {
      report.rolesManaged.add(r.name);
    } else if (kept.length >= circleRolesMax) {
      report.rolesOver.add(r.name);
    } else {
      kept.add(r);
    }
  }
  final roleIdOf = <String, String>{};
  final roles = <CircleRole>[];
  for (final r in kept) {
    final name = r.name.trim().isEmpty ? 'Role' : r.name.trim();
    final role = CircleRole.make(name.length > 40 ? name.substring(0, 40).trim() : name, hue: nearestHue(r.color), perms: circlePermsOf(r.permissions));
    roles.add(role);
    roleIdOf[r.id] = role.id;
    if (!DiscordPerm.has(r.permissions, DiscordPerm.administrator)) {
      for (final place in discordUnmatched) {
        if (DiscordPerm.has(r.permissions, place)) (report.unmatched[place] ??= []).add(role.name);
      }
    }
  }
  // Everyone's: as @everyone's bits say, less what only a signer of the circle may do; Ask Claude as by default.
  final everyone = everyoneRole == null ? {...CirclePerm.everyoneDefault} : {...circlePermsOf(everyoneRole.permissions), CirclePerm.claude, CirclePerm.codex}
    ..removeWhere((p) => p.signs);

  // Spaces, in Discord's order.
  final spaces = <CircleSpace>[];
  final spaceOf = <String, String>{};
  final topics = <String, String>{};
  final overrides = <String, Map<String, CircleOverride>>{};
  for (final c in layout.spaceChannels) {
    if (!chosen.contains(c.id)) {
      report.notPicked.add(c.name);
      if (c.private) report.hiddenLeft.add(c.name);
      continue;
    }
    if (c.private) report.hiddenBrought.add(c.name);
    final cat = cats[c.parent];
    final name = capName(c.name.trim().isEmpty ? c.kind!.label : c.name)!;
    final space = CircleSpace.make(name, kind: c.kind!, order: spaces.length, section: cat == null ? null : capName(cat.name));
    spaces.add(space);
    spaceOf[c.id] = space.seed;
    if (c.topic.trim().isNotEmpty) topics[space.seed] = c.topic.trim();
    final open = CirclePerm.inSpace(c.kind!).toSet();
    final per = <String, CircleOverride>{};
    for (final o in c.overwrites) {
      if (o.member) {
        report.memberOverwrites++;
        continue;
      }
      final to = o.id == layout.id || o.id == everyoneRole?.id ? CircleManifest.everyoneId : roleIdOf[o.id];
      if (to == null) continue;
      final deny = circlePermsOf(o.deny, admin: false).intersection(open);
      final allow = circlePermsOf(o.allow, admin: false).intersection(open).difference(deny);
      final ov = CircleOverride(allow: allow, deny: deny);
      if (!ov.isEmpty) per[to] = ov;
    }
    if (per.isNotEmpty) overrides[space.seed] = per;
    for (final t in layout.threadsOf(c.id)) {
      if (t.archived || !threads) {
        report.threadsLeft++;
      } else {
        report.threadsBrought++;
      }
    }
  }

  // Groupings: every category a picked channel is in, and those Discord has with nothing in them, in their order.
  final used = {for (final s in spaces) ?s.section};
  final groupings = <String>[
    for (final cat in layout.categories)
      if (used.contains(capName(cat.name)) || !layout.channels.any((c) => c.parent == cat.id && !c.isThread)) ?capName(cat.name),
  ].where((g) => g.isNotEmpty).toSet().toList();

  var plan = ClonePlan(name: layout.name, spaces: spaces, roles: roles, everyone: everyone, overrides: overrides, groupings: groupings, topics: topics, spaceOf: spaceOf, report: report);
  // What one signed page holds: spaces left out from the end until it fits.
  while (plan.spaces.isNotEmpty && !_fits(plan)) {
    final last = plan.spaces.removeLast();
    plan.overrides.remove(last.seed);
    plan.topics.remove(last.seed);
    plan.spaceOf.removeWhere((_, seed) => seed == last.seed);
    report.spacesOver.insert(0, last.name);
  }
  return plan;
}

bool _fits(ClonePlan p) {
  final m = CircleManifest(owner: '0' * 66, name: p.name, version: 1, spaces: p.spaces, extra: p.extra());
  return m.raw.length + _manifestRoom <= 60000 && utf8.encode(m.raw).length + _manifestRoom <= 60000;
}
