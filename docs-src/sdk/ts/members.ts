import { readFileSync, writeFileSync } from 'node:fs';
import { Hub, type Invite, Keys, Space, SpaceChat } from '@uplinkmessenger/uplink-sdk';

const owner = Keys.fromHex(process.env.UPLINK_KEY ?? '');
const alice = process.argv[2] ?? ''; // members' public keys (66 hex), as your platform knows them
const bob = process.argv[3] ?? '';
const bobId = process.argv[4] ?? '';
const hub = await Hub.connect('wss://satellite.im/hub', owner, 'acme-server');

// #region create
const space = Space.createMembersOnly('Acme Pro', owner);
// No link: keep the space itself. It holds the space's secret, so keep it as safe as the key.
writeFileSync('acme-pro.json', JSON.stringify({ space: space.toInviteJson() }));
const chat = await SpaceChat.open(hub, space, 'Acme');
chat.setHistoryPolicy('fromJoin'); // the first change signs the first list and makes the first key
// #endregion

// #region add
chat.addMember(alice); // signed, and an invite goes to her on the hub
chat.addMembers([alice, bob]); // many in one signed update; whoever is already a member is passed over
// #endregion

// #region list
const list = chat.memberList; // null until one has come
console.log(list?.version, list?.epoch, list?.count, list?.policy);
for (const m of chat.members ?? []) console.log(m.id, m.key, new Date(m.joinedAt)); // null until every page is here
// #endregion

// #region policy
chat.setHistoryPolicy('all'); // every key there has been
chat.setHistoryPolicy('fromJoin'); // nothing said before they joined
chat.setHistoryPolicy({ lastDays: 30 }); // and what was said in the 30 days before
// #endregion

// #region remove
chat.removeMember(bobId); // a new key, given to everyone but Bob
chat.removeMembers([bobId]); // many in one update: 1,000 at most
// #endregion

// #region events
const stop = chat.on((e) => {
  if (e.type === 'members') console.log('the list is now version', e.list.version);
  if (e.type === 'removed') console.log('this install was put out of the space'); // and the chat closes
});
console.log(chat.relayChecksMembers); // whether the relay keeps whoever isn't on the list out of the room
// #endregion

// #region keep
writeFileSync('acme-pro.json', JSON.stringify({ space: space.toInviteJson(), members: chat.membersState?.toJson() }));
// The next run:
const kept = JSON.parse(readFileSync('acme-pro.json', 'utf8'));
const again = await SpaceChat.open(hub, Space.fromInviteJson(kept.space)!, 'Acme', { members: kept.members });
// #endregion

// #region join
const me = Keys.fromHex(process.env.MEMBER_KEY ?? '');
console.log(me.publicHex); // what the owner adds
const memberHub = await Hub.connect('wss://satellite.im/hub', me, 'acme-app');
const invite = await new Promise<Invite>((resolve) => {
  const off = SpaceChat.onInvite(memberHub, (i) => {
    off();
    resolve(i);
  });
});
const pro = await SpaceChat.open(memberHub, invite.space, 'Ada', { members: invite.members });
// Keep invite.space and pro.membersState the same way, to open it again.
// #endregion

stop();
for (const c of [chat, again, pro]) c.close();
hub.close();
memberHub.close();
