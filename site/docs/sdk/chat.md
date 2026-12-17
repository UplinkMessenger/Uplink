# Chat

> Open a space's chat: its history, what happens in it, sending, replying, threads three levels deep, reactions, pinned messages, comments turned off, editing and typing.

> **TypeScript compatibility.** Nested threads, reactions, pins and controls for comments require a [newer source build](https://uplinkmessenger.com/docs/sdk/install/#source) than npm 0.1.0.

A space's chat, opened over a hub: what was said before you came, what is said while you are there, and everything you can do in it. The same chat the app shows, so people in Uplink see your program's messages as anyone's.

## Open it

```ts
const chat = await SpaceChat.open(hub, space, 'Acme');
```

```rust
let chat = SpaceChat::open(&hub, space, "Acme").await?;
```

```go
chat, err := uplink.OpenChat(ctx, hub, space, "Acme")
```

```dart
final chat = await SpaceChat.open(hub, space, 'Acme');
```

The last argument is the name your messages go under, as a person's display name does. Opening joins the space's room on the relay and waits until what the relay kept, and what the others there hand over, has come in.

## What was said before

```ts
for (const m of chat.messages) console.log(m.name, m.text, new Date(m.at));
```

```rust
for m in chat.messages() {
    println!("{} {} {}", m.name, m.text, m.at);
}
```

```go
for _, m := range chat.Messages() {
	fmt.Println(m.Name, m.Text, time.UnixMilli(int64(m.At)))
}
```

```dart
for (final m in chat.messages) {
  print('${m.name} ${m.text} ${DateTime.fromMillisecondsSinceEpoch(m.at)}');
}
```

The messages held, oldest first: what the relay kept (up to a month, the newest 300 packets), and what someone already there handed over, whether a person in Uplink or a keeper. The chat holds up to 5,000 and adds to them as messages come.

## What happens in it

```ts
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
```

```rust
let mut events = chat.events();
tokio::spawn(async move {
    while let Ok(e) = events.recv().await {
        match e {
            ChatEvent::Message(m) => println!("{}: {}", m.name, m.text),
            ChatEvent::Edited { id, text, .. } => println!("{id} now says {text}"),
            ChatEvent::Deleted { id, .. } => println!("{id} was taken away"),
            ChatEvent::Hello(p) => println!("{} is here", p.name),
            ChatEvent::Left { id } => println!("{id} left"),
            ChatEvent::Reaction { id, from, emoji, on } => {
                println!("{from} {} {emoji} on {id}", if on { "reacted" } else { "took back" })
            }
            ChatEvent::Pins(ids) => println!("{} pinned messages", ids.len()),
            ChatEvent::Comments { id, open } => {
                println!("comments on {id} are {}", if open { "on" } else { "off" })
            }
            ChatEvent::Removed { banned } => println!("{}", if banned { "banned" } else { "removed" }),
            ChatEvent::Closed { .. } => println!("the connection closed"),
            _ => {}
        }
    }
});
```

```go
stop := chat.On(func(e uplink.ChatEvent) {
	switch e := e.(type) {
	case uplink.MessageEvent:
		fmt.Printf("%s: %s\n", e.Message.Name, e.Message.Text)
	case uplink.EditedEvent:
		fmt.Printf("%s now says %s\n", e.ID, e.Text)
	case uplink.DeletedEvent:
		fmt.Printf("%s was taken away\n", e.ID)
	case uplink.HelloEvent:
		fmt.Printf("%s is here\n", e.Person.Name)
	case uplink.LeftEvent:
		fmt.Printf("%s left\n", e.ID)
	case uplink.ReactionEvent:
		fmt.Printf("%s reacted %s on %s (on: %v)\n", e.From, e.Emoji, e.ID, e.On)
	case uplink.PinsEvent:
		fmt.Printf("%d pinned messages\n", len(e.IDs))
	case uplink.CommentsEvent:
		fmt.Printf("comments on %s open: %v\n", e.ID, e.Open)
	case uplink.RemovedEvent:
		fmt.Println("put out; banned:", e.Banned)
	case uplink.ClosedEvent:
		fmt.Println("the connection closed")
	}
})
```

```dart
final listening = chat.events.listen((e) {
  switch (e) {
    case MessageEvent(:final message):
      print('${message.name}: ${message.text}');
    case EditedEvent(:final id, :final text):
      print('$id now says $text');
    case DeletedEvent(:final id):
      print('$id was taken away');
    case HelloEvent(:final person):
      print('${person.name} is here');
    case LeftEvent(:final id):
      print('$id left');
    case ReactionEvent(:final id, :final from, :final emoji, :final on):
      print('$from ${on ? 'reacted' : 'took back'} $emoji on $id');
    case PinsEvent(:final ids):
      print('${ids.length} pinned messages');
    case CommentsEvent(:final id, :final open):
      print('comments on $id are ${open ? 'on' : 'off'}');
    case RemovedEvent(:final banned):
      print(banned ? 'banned' : 'removed');
    case ChatClosed():
      print('the connection closed');
    default:
  }
});
```

| Event | When | Holds |
| --- | --- | --- |
| `message` | A message came, or one held came in late. | The message. |
| `edited` | A message was changed by its writer. | Its id and new text. |
| `deleted` | A message was taken away. | Its id. |
| `hello` | Someone is here: they came, or answered your hello. | The person: id, name, username if they have one. |
| `left` | Someone left. | Their id. |
| `typing` | Someone started or stopped typing. | Their id, and whether. |
| `roster` | A newer signed roster was heard: roles, bans or mutes changed. | The roster. |
| `reaction` | Someone reacted to a message, or took their reaction back ([Reactions](https://uplinkmessenger.com/docs/sdk/chat/#reactions)). | The message's id, who, the emoji, and whether it is on. |
| `pins` | The pinned messages changed ([Pinned messages](https://uplinkmessenger.com/docs/sdk/chat/#pins)). | Their ids, pinned message #1 first. |
| `comments` | Comments on a post were turned on or off ([Comments turned off](https://uplinkmessenger.com/docs/sdk/chat/#comments)). | The post's id, and whether they are open. |
| `members` | A members-only space's member list changed ([Members-only spaces](https://uplinkmessenger.com/docs/sdk/members-only/)). | The list. |
| `removed` | You were removed, or banned, or left off a members-only space's list. | Whether it was a ban. |
| `closed` | The connection closed ([Staying connected](https://uplinkmessenger.com/docs/sdk/hub/#stay)). |  |

In Go, a listener runs on the connection's own goroutine: do anything slow, sending included, in a goroutine of its own (`go chat.Send(…)`), or the connection waits for it.

## A message

| Field | What |
| --- | --- |
| `id` | 16 hex digits, made by its writer. |
| `from` | The writer's id: who they are, which the name is not. |
| `name` | The name they wrote under. |
| `text` | What they wrote: 4,000 characters at most. |
| `at` | When, in milliseconds since 1970. |
| `edited` | When it was last changed, or none. |
| `replyTo` | The id of the message it answers, or none. |
| `thread` | The id of the post whose thread it is in, at every depth, or none. |
| `parent` | What it answers in the thread: the post for a comment, the comment or reply for a reply. None for a post. |
| `depth` | 0 a post, 1 a comment, 2 a reply, 3 a reply to a reply. |
| `embeds` | Its cards, or none ([Cards in messages](https://uplinkmessenger.com/docs/sdk/embeds/)). |
| `noComments` | Whether it is a post sent with comments off ([Comments turned off](https://uplinkmessenger.com/docs/sdk/chat/#comments)). |

Names are chosen by whoever writes, so two people can share one. Act on `from`, never on `name`.

## Send, reply and thread

```ts
const hi = await chat.send('Hello, everyone');
await chat.send('Hello to you', { replyTo: hi.id });
await chat.send('A thread under it', { thread: hi.id });
```

```rust
let hi = chat.send("Hello, everyone").await?;
chat.send_with("Hello to you", Some(&hi.id), None).await?;
chat.send_with("A thread under it", None, Some(&hi.id)).await?;
```

```go
hi, err := chat.Send("Hello, everyone")
if err != nil {
	log.Fatal(err)
}
chat.SendWith("Hello to you", uplink.SendOptions{ReplyTo: hi.ID})
chat.SendWith("A thread under it", uplink.SendOptions{Thread: hi.ID})
```

```dart
final hi = await chat.send('Hello, everyone');
await chat.send('Hello to you', replyTo: hi.id);
await chat.send('A thread under it', thread: hi.id);
```

Sending answers the message as sent, with its id. Cards go under a message the same way ([Cards in messages](https://uplinkmessenger.com/docs/sdk/embeds/)). A reply shows the message it answers above it, in the app as here; a thread's messages hang from their first. Your role must have `chat` ([Roles and moderation](https://uplinkmessenger.com/docs/sdk/moderation/)), or in a thread `comment` ([a feed](https://uplinkmessenger.com/docs/sdk/moderation/#feed)); without it, sending fails.

## Threads, three levels deep

```ts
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
```

```rust
let post = chat.send("Long BTC into the close.").await?;
let comment = chat.send_with("In with you.", None, Some(&post.id)).await?; // depth 1, a comment
let reply = chat.send_with("Where is your stop?", None, Some(&comment.id)).await?; // depth 2, a reply
let last = chat.send_with("Under the 4h low.", None, Some(&reply.id)).await?; // depth 3, the deepest
println!("{:?} {:?} {}", last.thread, last.parent, last.depth); // Some(post) Some(reply) 3
if let Err(e) = chat.send_with("One more", None, Some(&last.id)).await {
    println!("{e}"); // too deep: replies nest 3 levels at most
}
```

```go
post, err := chat.Send("Long BTC into the close.")
if err != nil {
	log.Fatal(err)
}
comment, _ := chat.SendWith("In with you.", uplink.SendOptions{Thread: post.ID})         // depth 1, a comment
reply, _ := chat.SendWith("Where is your stop?", uplink.SendOptions{Thread: comment.ID}) // depth 2, a reply
last, _ := chat.SendWith("Under the 4h low.", uplink.SendOptions{Thread: reply.ID})      // depth 3, the deepest
fmt.Println(last.Thread == post.ID, last.Parent == reply.ID, last.Depth)                 // true true 3
if _, err := chat.SendWith("One more", uplink.SendOptions{Thread: last.ID}); err != nil {
	fmt.Println(err) // too deep: replies nest 3 levels at most
}
```

```dart
final post = await chat.send('Long BTC into the close.');
final comment = await chat.send('In with you.', thread: post.id); // depth 1, a comment
final reply = await chat.send('Where is your stop?', thread: comment.id); // depth 2, a reply
final last = await chat.send('Under the 4h low.', thread: reply.id); // depth 3, the deepest
print('${last.thread == post.id} ${last.parent == reply.id} ${last.depth}'); // true true 3
try {
  await chat.send('One more', thread: last.id);
} on ArgumentError catch (e) {
  print(e.message); // too deep: replies nest 3 levels at most
}
```

A thread hangs from a post. `thread` takes a post, a comment or a reply, and the new message goes one level under it: a comment on a post is 1 deep, a reply to the comment 2, a reply to that 3. The message's `thread` is always the post, and its `parent` is what it answers.

Three is the deepest. Sending under a message at depth 3 fails before anything is said, with "too deep: replies nest 3 levels at most": an `Error` in TypeScript, `Error::Other` in Rust, an `error` in Go, and an `ArgumentError` in Dart. Every reader drops a message deeper than that, so one made by hand is never shown. The deepest level is a named constant in each library: `THREAD_DEPTH_MOST`, `ThreadDepthMost` in Go, `threadDepthMost` in Dart.

A message whose parent hasn't come yet waits for it, at every depth, and is shown once it has. Its writer's role is checked then.

> **Older readers.** The Uplink app, and the libraries before this, show a reply as a plain comment on its post until they are updated: flattened, not lost. They pass over reactions.

## Reading a thread

```ts
const show = (n: ThreadNode) => {
  console.log('  '.repeat(n.depth) + (n.message?.text ?? '(deleted)'));
  n.children.forEach(show);
};
const tree = chat.tree(post.id); // null where the post isn't here
if (tree) show(tree);
console.log(chat.children(comment.id).map((m) => m.text)); // what is right under the comment
console.log(chat.childCount(comment.id), chat.replyCount(post.id)); // 1 3
```

```rust
fn show(n: &ThreadNode) {
    let text = n.message.as_ref().map_or("(deleted)", |m| m.text.as_str());
    println!("{}{text}", "  ".repeat(n.depth));
    n.children.iter().for_each(show);
}
if let Some(tree) = chat.tree(&post.id) {
    show(&tree);
}
let under: Vec<String> = chat.children(&comment.id).into_iter().map(|m| m.text).collect();
println!("{under:?}"); // what is right under the comment
println!("{} {}", chat.child_count(&comment.id), chat.reply_count(&post.id)); // 1 3
```

```go
var show func(n uplink.ThreadNode)
show = func(n uplink.ThreadNode) {
	text := "(deleted)"
	if n.Message != nil {
		text = n.Message.Text
	}
	fmt.Println(strings.Repeat("  ", n.Depth) + text)
	for _, c := range n.Children {
		show(c)
	}
}
if tree, ok := chat.Tree(post.ID); ok {
	show(tree)
}
for _, m := range chat.Children(comment.ID) {
	fmt.Println(m.Text) // what is right under the comment
}
fmt.Println(chat.ChildCount(comment.ID), chat.ReplyCount(post.ID)) // 1 3
```

```dart
void show(ThreadNode n) {
  print('${'  ' * n.depth}${n.message?.text ?? '(deleted)'}');
  n.children.forEach(show);
}

final tree = chat.tree(post.id); // null where the post isn't here
if (tree != null) show(tree);
print(chat.children(comment.id).map((m) => m.text)); // what is right under the comment
print('${chat.childCount(comment.id)} ${chat.replyCount(post.id)}'); // 1 3
```

| Call | Answers |
| --- | --- |
| `tree(id)` | The post, comment or reply `id` and everything under it, as nodes: an id, a depth, the message, and its children. None where `id` isn't here. |
| `children(id)` | The messages right under `id`. |
| `childCount(id)` | How many messages are right under `id`. |
| `replyCount(id)` | How many messages are under `id`, at every depth. |

Each level is oldest first, by when it was written and then by id, the same order in every library, so two programs show one thread alike.

## A deleted message with replies

```ts
chat.delete(comment.id);
if (chat.childCount(comment.id) > 0) console.log('show a placeholder: its replies stay under it');
```

```rust
chat.delete(&comment.id)?;
if chat.child_count(&comment.id) > 0 {
    println!("show a placeholder: its replies stay under it");
}
```

```go
chat.Delete(comment.ID)
if chat.ChildCount(comment.ID) > 0 {
	fmt.Println("show a placeholder: its replies stay under it")
}
```

```dart
chat.delete(comment.id);
if (chat.childCount(comment.id) > 0) print('show a placeholder: its replies stay under it');
```

When a post, comment or reply with replies under it is deleted, its words and writer go, and its replies stay where they were. In `tree` it is a node with no message: show a placeholder there. A deleted message with nothing under it goes, as before. The `deleted` event is the same either way, so check `childCount` to know which. A reply that comes late for a deleted parent is still taken, and the chat keeps up to 5,000 placeholders.

## Reactions

```ts
chat.react(post.id, '🔥');
chat.react(post.id, '👍');
chat.unreact(post.id, '👍');
for (const r of chat.reactions(post.id)) console.log(r.emoji, r.count, r.by, r.mine); // 🔥 1 [ your id ] true
```

```rust
chat.react(&post.id, "🔥")?;
chat.react(&post.id, "👍")?;
chat.unreact(&post.id, "👍")?;
for r in chat.reactions(&post.id) {
    println!("{} {} {:?} {}", r.emoji, r.count, r.by, r.mine); // 🔥 1 [your id] true
}
```

```go
chat.React(post.ID, "🔥")
chat.React(post.ID, "👍")
chat.Unreact(post.ID, "👍")
for _, r := range chat.Reactions(post.ID) {
	fmt.Println(r.Emoji, r.Count, r.By, r.Mine) // 🔥 1 [your id] true
}
```

```dart
chat.react(post.id, '🔥');
chat.react(post.id, '👍');
chat.unreact(post.id, '👍');
for (final r in chat.reactions(post.id)) {
  print('${r.emoji} ${r.count} ${r.by} ${r.mine}'); // 🔥 1 [your id] true
}
```

Anyone whose role may `comment` (which `chat` covers) can react to a post, a comment or a reply. A reaction is signed, as a message is, so nobody can react in your name. Each person has one of each emoji on a message, and 20 emoji on one message at most; reacting again with the same one changes nothing, and taking it back is kept, so an older reaction said again doesn't bring it back.

`reactions(id)` answers each emoji on a message, the most used first: how many, who, in the order they reacted, and whether you are among them. An emoji is 1 to 16 characters with no spaces; anything else fails at once. A reaction from a banned writer isn't counted. Each change comes as a `reaction` event.

## Pinned messages

```ts
if (chat.mayPin) {
  const rules = await chat.send('Read the rules before you post.');
  chat.pin(post.id); // pinned message #1
  chat.pin(rules.id); // now #1, and the post #2
  chat.setPins([post.id, rules.id]); // or the whole list at once, #1 first
  chat.unpin(rules.id);
}
console.log(`${chat.pins.length} pinned messages`); // the ids, #1 first
chat.pinned.forEach((m, i) => console.log(`Pinned message #${i + 1}: ${m.text}`)); // the ones held
```

```rust
if chat.may_pin() {
    let rules = chat.send("Read the rules before you post.").await?;
    chat.pin(&post.id)?; // pinned message #1
    chat.pin(&rules.id)?; // now #1, and the post #2
    chat.set_pins(&[post.id.clone(), rules.id.clone()])?; // or the whole list at once, #1 first
    chat.unpin(&rules.id)?;
}
println!("{} pinned messages", chat.pins().len()); // the ids, #1 first
for (i, m) in chat.pinned().iter().enumerate() {
    println!("Pinned message #{}: {}", i + 1, m.text); // the ones held
}
```

```go
if chat.MayPin() {
	rules, err := chat.Send("Read the rules before you post.")
	if err != nil {
		log.Fatal(err)
	}
	chat.Pin(post.ID)                         // pinned message #1
	chat.Pin(rules.ID)                        // now #1, and the post #2
	chat.SetPins([]string{post.ID, rules.ID}) // or the whole list at once, #1 first
	chat.Unpin(rules.ID)
}
fmt.Printf("%d pinned messages\n", len(chat.Pins())) // the ids, #1 first
for i, m := range chat.Pinned() {
	fmt.Printf("Pinned message #%d: %s\n", i+1, m.Text) // the ones held
}
```

```dart
if (chat.mayPin) {
  final rules = await chat.send('Read the rules before you post.');
  chat.pin(post.id); // pinned message #1
  chat.pin(rules.id); // now #1, and the post #2
  chat.setPins([post.id, rules.id]); // or the whole list at once, #1 first
  chat.unpin(rules.id);
}
print('${chat.pins.length} pinned messages'); // the ids, #1 first
for (final (i, m) in chat.pinned.indexed) {
  print('Pinned message #${i + 1}: ${m.text}'); // the ones held
}
```

A space has one list of pinned messages, up to 20, in order: the first is pinned message #1. `pin(id)` puts a message first and moves the rest down, the 21st going; `unpin(id)` takes one out; `setPins(ids)` sets the whole list at once, in the order given, and an empty list unpins everything. The list is signed, and every change says the whole list again, so nobody can pin in your name.

`pins` answers the ids, #1 first, and `pinned` the messages held, in the same order, leaving out any not here yet. So a banner reads "2 pinned messages" from `pins`, and a message's place in it is its number: "Pinned message #2". Each change comes as a `pins` event, with the ids.

The owner pins, and so does anyone not banned whose role has `manageMessages` ([Roles and moderation](https://uplinkmessenger.com/docs/sdk/moderation/#pins)); `mayPin` says whether you may. Pinning without it fails at once and says nothing to the space, and so does pinning a message that isn't here. Every reader holds the newest list from someone the roster held now lets pin, so everyone sees the same list, and a list from someone who has since lost `manageMessages` stops counting.

Someone joining gets the pins with the history, from whoever hands it over, each list read by its own signature.

## Comments turned off

```ts
const call = await chat.send('Short ETH here. No comments on this one.', { comments: false });
console.log(chat.commentsOpen(call.id)); // false
try {
  await chat.send('In with you.', { thread: call.id });
} catch (e) {
  console.log((e as Error).message); // not allowed: comments are turned off on this post
}
if (chat.mayTurnComments(post.id)) chat.setComments(post.id, false); // off for everyone, from now
chat.setComments(call.id, true); // on again
```

```rust
let off = SendOptions { comments_off: true, ..SendOptions::default() };
let call = chat.send_options("Short ETH here. No comments on this one.", &off).await?;
println!("{}", chat.comments_open(&call.id)); // false
if let Err(e) = chat.send_with("In with you.", None, Some(&call.id)).await {
    println!("{e}"); // not allowed: comments are turned off on this post
}
if chat.may_turn_comments(&post.id) {
    chat.set_comments(&post.id, false)?; // off for everyone, from now
}
chat.set_comments(&call.id, true)?; // on again
```

```go
call, err := chat.SendWith("Short ETH here. No comments on this one.", uplink.SendOptions{CommentsOff: true})
if err != nil {
	log.Fatal(err)
}
fmt.Println(chat.CommentsOpen(call.ID)) // false
if _, err := chat.SendWith("In with you.", uplink.SendOptions{Thread: call.ID}); err != nil {
	fmt.Println(err) // not allowed: comments are turned off on this post
}
if chat.MayTurnComments(post.ID) {
	chat.SetComments(post.ID, false) // off for everyone, from now
}
chat.SetComments(call.ID, true) // on again
```

```dart
final call = await chat.send('Short ETH here. No comments on this one.', comments: false);
print(chat.commentsOpen(call.id)); // false
try {
  await chat.send('In with you.', thread: call.id);
} on NotAllowed catch (e) {
  print(e); // not allowed: comments are turned off on this post
}
if (chat.mayTurnComments(post.id)) chat.setComments(post.id, open: false); // off for everyone, from now
chat.setComments(call.id, open: true); // on again
```

A post's comments can be off from the start, and turned off or on again later. To send a post with them off: `{ comments: false }` in TypeScript, `comments: false` in Dart, `SendOptions { comments_off: true, .. }` with `send_options` in Rust, and `uplink.SendOptions{CommentsOff: true}` in Go. `setComments(id, open)` turns them on or off for everyone, signed. It covers the whole thread under the post, at every depth, and only a post takes it.

`commentsOpen(id)` says whether they are on (true for a post that isn't here). Each change comes as a `comments` event, with the post's id and whether they are open. The post's writer turns them on or off, and so do the owner and anyone above the writer whose role has `manageMessages`, as for deleting it; `mayTurnComments(id)` says whether you may.

Sending under a post whose comments are off fails before anything is said, with "not allowed: comments are turned off on this post": an `Error` in TypeScript, `Error::NotAllowed` in Rust, `uplink.ErrNotAllowed` in Go, and `NotAllowed` in Dart. A comment someone else writes while they are off isn't shown: every reader sets it aside, up to 1,000, and shows it if they are turned on again. Turning them off takes what was written after that out of sight, and leaves no placeholder; what was written before stays.

Someone joining gets each post's switches with the history, as for pins. A comment is dated by its writer, so one whose clock is behind can still slip one in: turning comments off stops comments from then on, and a moderator deletes the rest.

> **Older readers.** An Uplink app or library from before pins and comment switches passes over them: it shows no pinned messages, and shows comments under a post whose comments are off.

## Edit and delete

```ts
chat.edit(hi.id, 'Hello, everyone!');
chat.delete(hi.id);
```

```rust
chat.edit(&hi.id, "Hello, everyone!")?;
chat.delete(&hi.id)?;
```

```go
chat.Edit(hi.ID, "Hello, everyone!")
chat.Delete(hi.ID)
```

```dart
chat.edit(hi.id, 'Hello, everyone!');
chat.delete(hi.id);
```

Only its writer can change a message. Its writer can take it away, and so can the owner and anyone whose role has `manageMessages` and ranks above the writer's.

## Typing

```ts
chat.typing(true);
```

```rust
chat.typing(true)?;
```

```go
chat.Typing(true)
```

```dart
chat.typing(true);
```

Shows the others you are writing, until you say `false` or send.

## Who is there

```ts
for (const p of chat.people) console.log(p.id, p.name, p.username ?? '');
```

```rust
for p in chat.people() {
    println!("{} {} {}", p.id, p.name, p.username.unwrap_or_default());
}
```

```go
for _, p := range chat.People() {
	fmt.Println(p.ID, p.Name, p.Username)
}
```

```dart
for (final p in chat.people) {
  print('${p.id} ${p.name} ${p.username ?? ''}');
}
```

Everyone in the space now, from their hellos. Kept up to date by `hello` and `left`.

## Close it

```ts
stop();
chat.close();
hub.close();
```

```rust
chat.close();
hub.close();
```

```go
stop()
chat.Close()
hub.Close()
```

```dart
await listening.cancel();
await chat.close();
await hub.close();
```

---

This page on the web: https://uplinkmessenger.com/docs/sdk/chat/
