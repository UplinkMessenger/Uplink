import { Hub, Keys, Space, SpaceChat, type ThreadNode } from '@uplinkmessenger/uplink-sdk';

const keys = Keys.fromHex(process.env.UPLINK_KEY ?? '');
const space = Space.fromLink(process.env.UPLINK_SPACE ?? '');
const hub = await Hub.connect('wss://satellite.im/hub', keys, 'acme-server');

// #region open
const chat = await SpaceChat.open(hub, space, 'Acme');
// #endregion

// #region history
for (const m of chat.messages) console.log(m.name, m.text, new Date(m.at));
// #endregion

// #region events
const stop = chat.on((e) => {
  switch (e.type) {
    case 'message': console.log(`${e.message.name}: ${e.message.text}`); break;
    case 'edited': console.log(`${e.id} now says ${e.text}`); break;
    case 'deleted': console.log(`${e.id} was taken away`); break;
    case 'hello': console.log(`${e.person.name} is here`); break;
    case 'left': console.log(`${e.id} left`); break;
    case 'reaction': console.log(`${e.from} ${e.on ? 'reacted' : 'took back'} ${e.emoji} on ${e.id}`); break;
    case 'pins': console.log(`${e.ids.length} pinned messages`); break;
    case 'comments': console.log(`comments on ${e.id} are ${e.open ? 'on' : 'off'}`); break;
    case 'removed': console.log(e.banned ? 'banned' : 'removed'); break;
    case 'closed': console.log('the connection closed'); break;
  }
});
// #endregion

// #region send
const hi = await chat.send('Hello, everyone');
await chat.send('Hello to you', { replyTo: hi.id });
await chat.send('A thread under it', { thread: hi.id });
// #endregion

// #region threads
const post = await chat.send('Long BTC into the close.');
const comment = await chat.send('In with you.', { thread: post.id }); // depth 1, a comment
const reply = await chat.send('Where is your stop?', { thread: comment.id }); // depth 2, a reply
const last = await chat.send('Under the 4h low.', { thread: reply.id }); // depth 3, the deepest
console.log(last.thread === post.id, last.parent === reply.id, last.depth); // true true 3
try {
  await chat.send('One more', { thread: last.id });
} catch (e) {
  console.log((e as Error).message); // too deep: replies nest 3 levels at most
}
// #endregion

// #region tree
const show = (n: ThreadNode) => {
  console.log('  '.repeat(n.depth) + (n.message?.text ?? '(deleted)'));
  n.children.forEach(show);
};
const tree = chat.tree(post.id); // null where the post isn't here
if (tree) show(tree);
console.log(chat.children(comment.id).map((m) => m.text)); // what is right under the comment
console.log(chat.childCount(comment.id), chat.replyCount(post.id)); // 1 3
// #endregion

// #region deleted
chat.delete(comment.id);
if (chat.childCount(comment.id) > 0) console.log('show a placeholder: its replies stay under it');
// #endregion

// #region reactions
chat.react(post.id, '🔥');
chat.react(post.id, '👍');
chat.unreact(post.id, '👍');
for (const r of chat.reactions(post.id)) console.log(r.emoji, r.count, r.by, r.mine); // 🔥 1 [ your id ] true
// #endregion

// #region pins
if (chat.mayPin) {
  const rules = await chat.send('Read the rules before you post.');
  chat.pin(post.id); // pinned message #1
  chat.pin(rules.id); // now #1, and the post #2
  chat.setPins([post.id, rules.id]); // or the whole list at once, #1 first
  chat.unpin(rules.id);
}
console.log(`${chat.pins.length} pinned messages`); // the ids, #1 first
chat.pinned.forEach((m, i) => console.log(`Pinned message #${i + 1}: ${m.text}`)); // the ones held
// #endregion

// #region comments
const call = await chat.send('Short ETH here. No comments on this one.', { comments: false });
console.log(chat.commentsOpen(call.id)); // false
try {
  await chat.send('In with you.', { thread: call.id });
} catch (e) {
  console.log((e as Error).message); // not allowed: comments are turned off on this post
}
if (chat.mayTurnComments(post.id)) chat.setComments(post.id, false); // off for everyone, from now
chat.setComments(call.id, true); // on again
// #endregion

// #region edit
chat.edit(hi.id, 'Hello, everyone!');
chat.delete(hi.id);
// #endregion

// #region typing
chat.typing(true);
// #endregion

// #region people
for (const p of chat.people) console.log(p.id, p.name, p.username ?? '');
// #endregion

// #region close
stop();
chat.close();
hub.close();
// #endregion
