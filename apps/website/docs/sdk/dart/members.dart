import 'dart:convert';
import 'dart:io';

import 'package:uplink_sdk/uplink_sdk.dart';

Future<void> main(List<String> args) async {
  final owner = Keys.fromHex(Platform.environment['UPLINK_KEY'] ?? '');
  // Members' public keys (66 hex), as your platform knows them, and an id.
  final [alice, bob, bobId] = args;
  final hub = await Hub.connect('wss://satellite.im/hub', owner, 'acme-server');

  // #region create
  final space = Space.createMembersOnly('Acme Pro', owner);
  // No link: keep the space itself. It holds the space's secret, so keep it as safe as the key.
  File('acme-pro.json').writeAsStringSync(jsonEncode({'space': space.toInviteJson()}));
  final chat = await SpaceChat.open(hub, space, 'Acme');
  chat.setHistoryPolicy(HistoryPolicy.fromJoin); // the first change signs the first list and makes the first key
  // #endregion

  // #region add
  chat.addMember(alice); // signed, and an invite goes to her on the hub
  chat.addMembers([alice, bob]); // many in one signed update; whoever is already a member is passed over
  // #endregion

  // #region list
  final list = chat.memberList; // null until one has come
  print('${list?.version} ${list?.epoch} ${list?.count} ${list?.policy.kind}');
  for (final m in chat.members ?? <Member>[]) {
    print('${m.id} ${m.key} ${DateTime.fromMillisecondsSinceEpoch(m.joinedAt)}'); // null until every page is here
  }
  // #endregion

  // #region policy
  chat.setHistoryPolicy(HistoryPolicy.all); // every key there has been
  chat.setHistoryPolicy(HistoryPolicy.fromJoin); // nothing said before they joined
  chat.setHistoryPolicy(HistoryPolicy.lastDays(30)); // and what was said in the 30 days before
  // #endregion

  // #region remove
  chat.removeMember(bobId); // a new key, given to everyone but Bob
  chat.removeMembers([bobId]); // many in one update: 1,000 at most
  // #endregion

  // #region events
  final listening = chat.events.listen((e) {
    switch (e) {
      case MembersEvent(:final list):
        print('the list is now version ${list.version}');
      case RemovedEvent():
        print('this install was put out of the space'); // and the chat closes
      default:
    }
  });
  print(chat.relayChecksMembers); // whether the relay keeps whoever isn't on the list out of the room
  // #endregion

  // #region keep
  File('acme-pro.json').writeAsStringSync(jsonEncode({'space': space.toInviteJson(), 'members': chat.membersState}));
  // The next run:
  final kept = jsonDecode(File('acme-pro.json').readAsStringSync()) as Map<String, Object?>;
  final again = Space.fromInviteJson(kept['space'])!;
  final againChat = await SpaceChat.open(
    hub,
    again,
    'Acme',
    members: MembersState.fromJson(kept['members'], again.owner, again.chatRoom),
  );
  // #endregion

  // #region join
  final me = Keys.fromHex(Platform.environment['MEMBER_KEY'] ?? '');
  print(me.publicHex); // what the owner adds
  final memberHub = await Hub.connect('wss://satellite.im/hub', me, 'acme-app');
  final invite = await invitesFrom(memberHub).first;
  final pro = await SpaceChat.open(memberHub, invite.space, 'Ada', members: invite.members);
  // Keep invite.space and pro.membersState the same way, to open it again.
  // #endregion

  await listening.cancel();
  for (final c in [chat, againChat, pro]) {
    await c.close();
  }
  await hub.close();
  await memberHub.close();
}
