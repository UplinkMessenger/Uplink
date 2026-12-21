import { readFileSync, writeFileSync } from 'node:fs';
import { Keys, MembersAdmin, Space } from '@uplinkmessenger/uplink-sdk';

const keys = Keys.fromHex(process.env.UPLINK_KEY ?? '');
const kept = JSON.parse(readFileSync('acme-pro.json', 'utf8')); // as the space's owner kept it
const space = Space.fromInviteJson(kept.space)!;
const subscribed: string[] = []; // public keys of who paid since the last run
const lapsed = new Set<string>(); // public keys of whose subscription ran out

// #region open
const admin = await MembersAdmin.open({ url: 'wss://satellite.im/hub', keys, space, state: kept.members });
const save = () => writeFileSync('acme-pro.json', JSON.stringify({ space: kept.space, members: admin.state() }));
// #endregion

// #region renewals
if (subscribed.length) admin.addMembers(subscribed); // one signed update; each gets an invite
const out = (admin.members() ?? []).filter((m) => lapsed.has(m.key)).map((m) => m.id);
for (let i = 0; i < out.length; i += 1000) admin.removeMembers(out.slice(i, i + 1000)); // 1,000 an update
save(); // after every change: it holds the space's keys
// #endregion

// #region tick
admin.setHistoryPolicy({ lastDays: 30 });
setInterval(() => admin.tick() && save(), 60 * 60 * 1000); // under lastDays, a new key once a day
// #endregion
