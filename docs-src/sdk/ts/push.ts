import {
  Hub, Keys, type PushKind, Space, SpaceChat, hintShows, openHint, unregisterAllPush,
} from '@uplinkmessenger/uplink-sdk';

const keys = Keys.fromHex(process.env.UPLINK_KEY ?? '');
const space = Space.fromLink(process.env.UPLINK_SPACE ?? '');
const hub = await Hub.connect('wss://satellite.im/hub', keys, 'acme-phone');
const chat = await SpaceChat.open(hub, space, 'Ada');
const token = process.env.DEVICE_TOKEN ?? ''; // from APNs or FCM, as your app was given it
const data: Record<string, string> = {}; // a push's data, as your app is handed it: { u: '1', s, h }

// #region register
const wants: PushKind[] = ['leaderPost', 'replyToMe'];
await chat.registerPush({ platform: 'apns', token, wants, app: 'com.acme.app', env: 'production' });
// On Android: { platform: 'fcm', token, wants }. Again whenever the token changes.
// #endregion

// #region open
const chats = new Map([[chat.pushKeys.scope, chat]]); // every chat this device registered, by scope
const which = chats.get(data.s ?? '');
const hint = which && openHint(which.pushKeys, data.h ?? ''); // null unless sealed for that space and signed
const why = hint && hintShows(hint, { me: hub.id, roster: which.roster, wants });
if (hint && why) {
  console.log(why === 'replyToMe' ? `${hint.name} replied to you` : `${hint.name} posted`);
  console.log(hint.id, hint.thread); // open the chat at this message: its words are only there
}
// #endregion

// #region unregister
await chat.unregisterPush(); // this space
await unregisterAllPush(hub); // signing out: every space, on this device
// #endregion

chat.close();
hub.close();
