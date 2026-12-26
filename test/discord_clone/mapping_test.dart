import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circle.dart';
import 'package:ghost_messaging/discord_clone/mapping.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind;
import '../support/circle_records.dart';

// The Discord cloner's mapping (lib/discord_clone/mapping.dart): a server's layout as `clone_layout` gives it, as a
// circle's spaces, groupings, roles and permissions, and the report of what has no place.

String bits(List<int> places) => places.fold(BigInt.zero, (BigInt b, p) => b | (BigInt.one << p)).toString();

Map<String, Object?> server({int extraRoles = 0}) => {
      'id': '100',
      'name': 'Ghost Club',
      'roles': [
        {'id': '100', 'name': '@everyone', 'position': 0, 'everyone': true, 'permissions': bits([DiscordPerm.viewChannel, DiscordPerm.sendMessages, DiscordPerm.connect, DiscordPerm.speak, DiscordPerm.createInvite])},
        {'id': '1', 'name': 'Admin', 'position': 5, 'color': 0xe91e63, 'permissions': bits([DiscordPerm.administrator])},
        {'id': '2', 'name': 'Mods', 'position': 4, 'color': 0x3498db, 'permissions': bits([DiscordPerm.manageChannels, DiscordPerm.kick, DiscordPerm.ban, DiscordPerm.manageMessages, DiscordPerm.moderateMembers])},
        {'id': '3', 'name': 'Artists', 'position': 3, 'color': 0, 'permissions': bits([DiscordPerm.attachFiles])},
        {'id': '4', 'name': 'MEE6', 'position': 6, 'managed': true, 'permissions': bits([DiscordPerm.administrator])},
        for (var i = 0; i < extraRoles; i++) {'id': 'x$i', 'name': 'Extra $i', 'position': 2, 'permissions': '0'},
      ],
      'channels': [
        {'id': 'c1', 'name': 'Text Channels', 'type': 'category', 'position': 0},
        {'id': 'c2', 'name': 'Voice', 'type': 'category', 'position': 1},
        {'id': 'c3', 'name': 'Empty', 'type': 'category', 'position': 2},
        {'id': 'rules', 'name': 'rules', 'type': 'text', 'position': 0, 'topic': 'Be kind.', 'chat': 'rules'},
        {'id': 'general', 'name': 'general', 'type': 'text', 'position': 1, 'parent': 'c1', 'chat': 'general', 'overwrites': [
          {'id': '100', 'type': 'role', 'deny': bits([DiscordPerm.attachFiles]), 'allow': '0'},
          {'id': '3', 'type': 'role', 'allow': bits([DiscordPerm.attachFiles]), 'deny': '0'},
          {'id': '999', 'type': 'member', 'allow': bits([DiscordPerm.sendMessages]), 'deny': '0'},
        ]},
        {'id': 'news', 'name': 'news', 'type': 'announce', 'position': 0, 'parent': 'c1', 'chat': 'news', 'overwrites': [
          {'id': '100', 'type': 'role', 'deny': bits([DiscordPerm.sendMessages]), 'allow': '0'},
        ]},
        {'id': 'ideas', 'name': 'ideas', 'type': 'forum', 'position': 2, 'parent': 'c1', 'chat': 'ideas'},
        {'id': 'staff', 'name': 'staff', 'type': 'text', 'position': 3, 'parent': 'c1', 'chat': 'staff', 'private': true},
        {'id': 'lounge', 'name': 'Lounge', 'type': 'voice', 'position': 0, 'parent': 'c2', 'chat': 'lounge'},
        {'id': 'stage', 'name': 'Town hall', 'type': 'stage', 'position': 1, 'parent': 'c2', 'chat': 'stage'},
        {'id': 'dir', 'name': 'directory', 'type': 'other', 'position': 9},
        {'id': 't1', 'name': 'Show your art', 'type': 'thread', 'parent': 'general', 'chat': 't1'},
        {'id': 't2', 'name': 'Old thread', 'type': 'thread', 'parent': 'general', 'chat': 't2', 'archived': true},
      ],
    };

void main() {
  test('the permission bits are Discord\'s', () {
    // From Discord's documentation of permissions (developers/topics/permissions), each as 1 << n.
    expect(DiscordPerm.createInvite, 0);
    expect(DiscordPerm.administrator, 3);
    expect(DiscordPerm.manageChannels, 4);
    expect(DiscordPerm.manageGuild, 5);
    expect(DiscordPerm.viewChannel, 10);
    expect(DiscordPerm.sendMessages, 11);
    expect(DiscordPerm.attachFiles, 15);
    expect(DiscordPerm.connect, 20);
    expect(DiscordPerm.speak, 21);
    expect(DiscordPerm.manageRoles, 28);
    expect(DiscordPerm.moderateMembers, 40);
    // A bit past 32 is read whole, as the helper writes it (a decimal string).
    expect(DiscordPerm.has(discordBits('1099511627776'), DiscordPerm.moderateMembers), isTrue);
    expect(DiscordPerm.has(discordBits('1099511627776'), DiscordPerm.sendMessages), isFalse);
  });

  test('each Discord permission is its nearest circle one, and ADMINISTRATOR is all', () {
    BigInt b(List<int> p) => BigInt.parse(bits(p));
    expect(circlePermsOf(b([DiscordPerm.administrator])), CirclePerm.values.toSet());
    expect(circlePermsOf(b([DiscordPerm.manageGuild])), {CirclePerm.circle});
    expect(circlePermsOf(b([DiscordPerm.manageChannels])), {CirclePerm.spaces});
    expect(circlePermsOf(b([DiscordPerm.manageRoles])), {CirclePerm.roles});
    expect(circlePermsOf(b([DiscordPerm.createInvite])), {CirclePerm.invite});
    expect(circlePermsOf(b([DiscordPerm.sendMessages])), {CirclePerm.write});
    expect(circlePermsOf(b([DiscordPerm.connect])), {CirclePerm.voice});
    expect(circlePermsOf(b([DiscordPerm.speak])), {CirclePerm.voice});
    expect(circlePermsOf(b([DiscordPerm.attachFiles])), {CirclePerm.files});
    expect(circlePermsOf(b([DiscordPerm.kick, DiscordPerm.ban])), isEmpty);
    // In a channel's overwrite ADMINISTRATOR means nothing.
    expect(circlePermsOf(b([DiscordPerm.administrator]), admin: false), isEmpty);
  });

  test('a colour is the nearest circle hue, and none is none', () {
    expect(nearestHue(0), circleRoleNoHue);
    expect(nearestHue(0x3498db), 'blue');
    expect(nearestHue(0xe91e63), 'rose');
    expect(nearestHue(0x1f8b4c), 'green');
    expect(nearestHue(0x9b59b6), 'purple');
    for (final h in circleHueRgb.keys) {
      expect(circleHues, contains(h));
      expect(nearestHue(circleHueRgb[h]!), h);
    }
  });

  group('a server as a circle', () {
    final layout = DiscordLayout.fromJson(server());
    final plan = mapLayout(layout);

    test('categories are groupings and channels spaces, in Discord\'s order, text before voice', () {
      expect([for (final s in plan.spaces) s.name], ['rules', 'news', 'general', 'ideas', 'Lounge', 'Town hall']);
      expect([for (final s in plan.spaces) s.kind], [SpaceKind.text, SpaceKind.text, SpaceKind.text, SpaceKind.text, SpaceKind.voice, SpaceKind.voice]);
      expect([for (final s in plan.spaces) s.section], [null, 'Text Channels', 'Text Channels', 'Text Channels', 'Voice', 'Voice']);
      expect([for (final s in plan.spaces) s.order], [0, 1, 2, 3, 4, 5]);
      expect(plan.groupings, ['Text Channels', 'Voice', 'Empty']);
      expect(plan.topics[plan.spaceOf['rules']], 'Be kind.');
    });

    test('roles keep their order, names and nearest hue; @everyone and bots\' roles are left out', () {
      expect([for (final r in plan.roles) r.name], ['Admin', 'Mods', 'Artists']);
      expect([for (final r in plan.roles) r.hue], ['rose', 'blue', circleRoleNoHue]);
      expect(plan.roles[0].perms, CirclePerm.values.toSet());
      expect(plan.roles[1].perms, {CirclePerm.spaces});
      expect(plan.roles[2].perms, {CirclePerm.files});
      expect(plan.report.rolesManaged, ['MEE6']);
    });

    test('@everyone\'s permissions are the circle\'s everyone set, less what signs', () {
      expect(plan.everyone, {CirclePerm.write, CirclePerm.voice, CirclePerm.invite, CirclePerm.claude, CirclePerm.codex});
      expect(plan.everyone.any((p) => p.signs), isFalse);
    });

    test('channel overwrites are the space\'s overrides, by @everyone and by role; a member\'s are counted', () {
      final general = plan.overrides[plan.spaceOf['general']]!;
      expect(general[CircleManifest.everyoneId]!.deny, {CirclePerm.files});
      expect(general[plan.roles[2].id]!.allow, {CirclePerm.files});
      final news = plan.overrides[plan.spaceOf['news']]!;
      expect(news[CircleManifest.everyoneId]!.deny, {CirclePerm.write});
      expect(plan.report.memberOverwrites, 1);
    });

    test('the report names what has no match, what was hidden, and the threads', () {
      expect(plan.report.unmatched.keys, containsAll([DiscordPerm.kick, DiscordPerm.ban, DiscordPerm.manageMessages, DiscordPerm.moderateMembers]));
      expect(plan.report.unmatched[DiscordPerm.kick], ['Mods']);
      expect(plan.report.hiddenLeft, ['staff']);
      expect(plan.report.hiddenBrought, isEmpty);
      expect(plan.report.kindless, ['directory']);
      expect(plan.report.threadsBrought, 1);
      expect(plan.report.threadsLeft, 1);
    });

    test('a private channel picked is brought and said', () {
      final all = mapLayout(layout, picked: {for (final c in layout.spaceChannels) c.id});
      expect(all.spaces.map((s) => s.name), contains('staff'));
      expect(all.report.hiddenBrought, ['staff']);
      expect(all.report.hiddenLeft, isEmpty);
    });

    test('the manifest\'s first page reads back as the plan, and nobody is given a role', () {
      final m = CircleManifest(owner: '', name: plan.name, spaces: plan.spaces, extra: plan.extra(more: {'pl': {'discordcloner': {'on': true, 's': 'ab' * 32}}}));
      expect([for (final r in m.roles) r.name], ['Admin', 'Mods', 'Artists']);
      expect(m.everyone, plan.everyone);
      expect(m.overrides[plan.spaceOf['general']]![CircleManifest.everyoneId]!.deny, {CirclePerm.files});
      expect(m.groupings, plan.groupings);
      expect(m.plugins['discordcloner']?['s'], 'ab' * 32);
      expect(m.extra.toString(), isNot(contains('Be kind.')), reason: 'no message data, nor topics, in the manifest');
      expect(m.roleAssignments, isEmpty, reason: 'nobody is given a role');
    });
  });

  test('roles past 30 are left out and said', () {
    final plan = mapLayout(DiscordLayout.fromJson(server(extraRoles: 40)));
    expect(plan.roles, hasLength(circleRolesMax));
    expect(plan.report.rolesOver, hasLength(3 + 40 - circleRolesMax));
  });
}
