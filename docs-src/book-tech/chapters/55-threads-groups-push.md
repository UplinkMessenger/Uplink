# 21. Threads, reactions, pins, channels and pushes

Chapter 18's chat has messages, replies and a thread under each post. This chapter covers what has been built on it since: comments three levels deep, reactions, pinned messages, comments turned off, groups made of channels with a public profile, and push notifications that carry no words. All but the last are new kinds of signed, sealed packet that every device reads against the roster it holds, as it reads a message. The relay carries them as it carries anything else and changes nothing for them. Pushes are the exception, since waking a phone that isn't connected needs the relay's help, and the last part of this chapter says how little it is told.

A space that uses none of this is the same bytes as before, and an older reader passes over the new kinds.[^1]

## What is new on the wire

| Packet | Kept? | Signed by | Says |
|---|---|---|---|
| Message, with `pa` | Yes | Its writer | A reply under a comment or a reply, besides its thread |
| Message, with `nc` | Yes | Its writer | A post with comments off from the start |
| `react` | Yes | Its writer | An emoji on a message, on or off |
| `pins` | Yes | The owner, or one who may manage messages | The whole ordered list of pinned messages |
| `cmts` | Yes | The post's writer, the owner, or a moderator above the writer | Comments on one post on or off |
| `group` | Yes | The owner | A group's list of channels |
| `gprof` | Yes | The owner | What a group shows of itself to anyone |
| `reacts`, `marks` | No | Each entry by its own signer | Handed to a newcomer after a history: the reactions, then pins, comment switches, channels and profile |

The signed ones use the form Chapter 18 describes, over the space's chat room, the kind and every field, so none can be made in someone else's name or moved to another space. `reacts` and `marks` carry such packets whole, so whoever hands them on can leave one out but not change one.

## Threads three levels deep

A message's `th` still names the **post** its thread hangs from, at every depth. A reply under a comment adds `pa`, the comment or reply it answers. An ordinary comment has no `pa`, and is the same bytes as before.

```
  post                         depth 0   th: -         pa: -
   +-- comment                 depth 1   th: post      pa: -
   |    +-- reply              depth 2   th: post      pa: comment
   |    |    +-- reply         depth 3   th: post      pa: reply
   |    |         (a 4th level is refused by writers and dropped by readers)
   |    +-- reply              depth 2
   +-- comment                 depth 1
```

A message's parent is its `pa`, else its `th`. A reader drops a message whose parent is at depth 3, whose parent hangs from another post than its `th` names, or whose `pa` names a post. A message whose parent hasn't come yet, or is held by the automod, waits under the parent's id (1,000 at most, at every depth) and is looked at again, as if it had just come, once the parent is shown. A post needs the `chat` permission; a comment or reply at any depth needs `comment`, which `chat` covers. So in a feed, someone who may only comment can reply at every depth.

`send(text, { thread: id })` takes a post, a comment or a reply, and writes one level deeper, or refuses with "too deep" under a reply at depth 3. `tree(postId)` gives the whole thread as nodes, oldest first, in the same order in every library; `children`, `childCount` and `replyCount` give the parts.

A deleted message with replies under it stays as a placeholder, with no words and no writer, so one person deleting their comment doesn't take other people's answers with it. One with nothing under it goes, as before.

> **Why it's built this way.** `th` stays the post so that a reader from before this change, the Uplink app among them, still files every reply under the right post. It shows replies flat, as comments, instead of throwing them away. Had `th` named the parent, an older reader would have dropped every reply as a thread that hangs from a comment.

## Reactions

```
{"t":"react","sg":…,"id":<message id>,"e":"👍","on":true,"at":<ms>,"k":…}
```

A reaction is read only signed, from someone not banned who may comment. Its emoji is 1 to 16 characters with no white space, control or format character but the joiners and tags emoji are built from. Each message, writer and emoji holds one reaction: the one with the latest `at`, and of two as late, the one whose packet text sorts last, so every device picks the same. Taking one back is `on: false`, kept like any other, so an older "on" said again doesn't bring it back. One person has 20 emoji on a message at most, and a device keeps 50,000 reactions, the oldest heard going first. A reaction may come before its message and waits for it.

After a history, the answerer hands on the latest packet of each reaction on the messages it sent, 100 a packet (`reacts`). Each is read by its own signature, whoever hands it on.

> **Note.** The app's own reactions are another form, on the relay's small reaction frame. The SDK's go as ordinary kept packets in the room. The app doesn't read them yet, nor replies under comments.

## Pinned messages

A `pins` packet is the whole ordered list, up to 20 ids, the first being pinned message #1. An empty list unpins everything. `pin(id)` puts a message first and moves the rest down.

A device keeps the newest list from each signer, 64 signers at most. The list that counts is the newest from someone the roster held **now** lets pin: the owner, or someone not banned who may manage messages.

> **Why it's built this way.** Judging by the roster held now, not the one held when the list came, means a newcomer handed a moderator's list before the roster that names them one still gets the pins once the roster comes, and a moderator who is demoted stops counting at once.

## Comments turned off

A post can be sent with comments off (`nc: true`, or `send(text, { comments: false })`), and a `cmts` packet turns them on or off later. A switch counts where its signer is the post's writer, the owner, or someone above the writer who may manage messages, by the roster held now: the same people who may delete the post.

Each comment is judged by its own time:

```
  time  ---------------------------------------------------------->
          post (nc)        on (moderator)          off (writer)
             |                  |                       |
  comment:   x  not shown       ok  shown               x  set aside
```

A comment or reply, at any depth, is shown only where the latest switch that counts, no later than the comment's own `at`, is on, or where there is no switch. A comment that isn't shown is set aside, up to 1,000, and looked at again whenever the switches or the roster change. Turning comments on again brings back what was set aside. A writer refuses to send a comment where comments are off.

> **Careful.** A comment's time is its writer's word. A writer whose clock is behind, or who lies about it, can date a comment before the switch, and it is shown. Turning comments off stops comments being written in the ordinary way, not someone set on getting round it; a moderator deletes what they write.

## Groups and channels

A **group** is a space whose owner lists **channels**: rooms of their own that share the group's roster and, where the group is members-only, its member list and keys. A school uses one for a class with a channel a topic, a team for its projects, a creator for announcements and talk, a club for its events. One role, one ban, one invite and one removal cover every channel.

```
                 group seed                group's chat room
                     |                             |
   derive(seed, "channel|general")     sha256("ghost-channel|" room "general")
                     |                             |  first 16 bytes
                     v                             v
               channel seed  ---> token, key   channel's room
                     (as any space's seed)

   roster:  the group's, believed in every channel (its rm is the group's room)
   list:    {"t":"group","v":…,"ch":[…],"at":…}  signed by the owner, said in the group's room
```

A channel is an object in the list (50 at most):

| Field | Meaning |
|---|---|
| `id` | 1 to 32 of `a`–`z`, `0`–`9`, `_` and `-`. Its room is made from it, so it never changes |
| `n` | Its name, up to 64 characters |
| `k` | What it is for: `chat` or `posts` |
| `e`, `ds`, `o` | An emoji, a line about it (200 characters), and its place in the order |
| `nc` | Comments off on every post in it, until a post's own switch turns them on |

The list held is the one with the greatest version, then the latest time, then the packet text that sorts last. It is handed to newcomers in `marks`. Only the owner signs it for now.

**Who posts.** In a `chat` channel, anyone who may chat. In a `posts` channel (or a kind a reader doesn't know), only a **host**: the owner, or someone who may chat and whose role ranks above the role newcomers get. Everyone who may comment comments in either. So an announcements channel is a feed of hosts' posts with talk underneath, while a general channel is a chat, under one roster.

A channel has no link of its own. It is opened from its group's chat (`openChannel(id)`), and the roster is said in the group's room and handed to every open channel.

**In a members-only group**, each channel's key for an epoch is `derive(the group's key for that epoch, "channel|<id>")`, and nothing is read under epoch 0 in a channel: the list, its pages and boxes are said in the group's room. A join to a channel carries the group's room and the channel's id, so a relay that checks members admits and puts out by the group's list.

> **Careful.** A channel is a room, not a wall. Anyone with an open group's seed has every channel's seed, and every member of a members-only group can derive every channel's key. To keep something from some of a group's members, use another space.

## Group profiles

A `gprof` packet is what a group shows to anyone, member or not: its name, what it is (up to 1,000 characters), who runs it, a picture and a banner (`https://` links, read as a card's), up to 8 links, up to 16 topics, and up to 8 keys that a request to join goes to. Like the channel list, only the owner signs it, the newest counts, and it is handed on in `marks`.

Because it is signed and bound to the group's room, its packet text is the whole profile. A server can hand it to someone outside the group, for a directory or a page to join from, and they check it with `openGroupProfile(packet, groupRoom, ownerKey)`. It tells them nothing that opens the group.

> **Not yet.** Requests to join, to the keys a profile names, aren't built. The field is there for them.

## Push notifications with no words

A phone that isn't in the chat can be woken when a host posts or when someone answers it, without the relay, Apple or Google learning what was said. The libraries do the device's side, and `PROTOCOL.md` specifies the relay's.

```
  writer's device             relay                  APNs / FCM          phone
     |                          |                        |                 |
     | msg, sealed, to room --> |                        |                 |
     | hint: scope, token,      |                        |                 |
     |   kinds, buckets,        |                        |                 |
     |   sealed hint ---------> | match registrations    |                 |
     |                          | -- scope + hint -----> |                 |
     |                          |                        | -- wake app --> |
     |                          |                        |   open the hint,|
     |                          |                        |   check roster, |
     |                          |                        |   notify; open  |
     |                          |                        |   chat to read  |
```

### The keys

Everything comes from one key, `K`: the space's key, or in a members-only space the newest epoch's key the device holds.

| Made from `K` | Is |
|---|---|
| `derive(K, "push scope")`, 16 bytes | The scope: what the relay files registrations and hints under |
| `derive(K, "push token")` | Shown with every registration and hint, as a room's token is |
| `derive(K, "push hint")` | The key a hint is sealed with |
| `derive(K, "push reply")` | The key of an install's **bucket**: the first byte of HMAC-SHA256 of its id under it, 0 to 255 |

In a members-only space the names move with the key. A registered device that takes a newer epoch's key, or makes one, unregisters from the old scope and registers in the new; one told it is removed unregisters.

### The hint

Two things wake a phone, and the libraries name them `leaderPost` and `replyToMe` (`lp` and `rm` on the wire):

- **A host's post:** a message in no thread whose writer is the owner or ranks above the newcomer role and may chat. This is the same rule as who hosts a channel; the push code calls such a writer a leader. In a feed it is whoever posts; in an open chat, the moderators and admins, so that not every line buzzes every phone.
- **A reply:** a message that answers someone. The one woken is the writer of its parent: the message it replies to, else the comment or reply it is under, else its post.

Nothing is hinted for a message the automod holds. The hint itself is a signed packet of kind `push`, signed for the scope instead of a room, holding the message's id, time, the writer's name, the kinds, up to 8 ids it answers, and its thread and reply. It is padded with spaces to a multiple of 256 bytes and sealed with the hint key. The words are never in it.

A phone opens it with `openHint(pushKeys, h)` and asks `hintShows(hint, { me, roster, wants })` whether to show it. It shows a reply only where the hint names it, and a host's post only where the writer leads by the roster the phone holds; never its own, a banned writer's, or one dated more than 5 minutes ahead. To show the words, the app opens the chat at the message.

### What the relay does

A device registers with a JSON frame on its signed-in connection: the scope and token, `apns` or `fcm`, its device token, which kinds it wants, and its bucket if it wants replies. It registers again when its token changes, and a library unregisters by itself when its install is put out of the space. A sender's hint frame carries the scope, the token, the kinds and, for a reply, the buckets of those it answers.

The relay wakes every device registered in the scope that wants a kind the hint has, except the sender's own; for a reply, only those whose bucket is listed. The push carries the scope and the sealed hint and nothing else: an FCM data message, or an APNs background push, or, for an app with a notification service extension, an alert reading "New activity" for the extension to open and write over. It drops tokens Apple or Google say are gone and registrations not renewed in 30 days, limits hints, pushes and registrations a minute, and logs no device token, no hint and no buckets.

| | The relay sees | The relay doesn't see |
|---|---|---|
| Registration | The install and device, the scope, the APNs or FCM token, the kinds wanted, a bucket | The space, its name, its key |
| Hint | The scope, the sender, the kinds, the buckets of whoever is answered, a sealed blob, padded to a multiple of 256 bytes | The words, the message's id, the writer's name, exactly who is answered |

> **Careful.** A bucket hides who was answered only among those who share it. With *n* people registered for replies, about *n*/256 share each bucket: a dozen or more in a space of a few thousand, but **in a small space a bucket is often one person, and the relay can tell who was answered.** A bucket is keyed by the space's key, so it says nothing of the same person in another space.

> **Not yet.** Uplink's relay doesn't send these pushes yet. A library sends no push frame to a relay whose hello doesn't say it takes them. The libraries' tests check the frames against a stand-in hub.

## What each party can learn

| Who | Can | Can't |
|---|---|---|
| The relay | See packet sizes, times and who sends them, as for any message. For pushes, see who registered where, when hints go and their kinds, and the buckets | Tell a reaction or a pin from a message by its kind: all are sealed alike. Open a hint |
| Apple and Google | See that a device was woken, when, and a sealed blob of fixed size | Anything in it |
| A member put out of an open space | Keep `K`, so, unless they unregistered, go on being woken and open hints: ids, names and times | Read words from a hint: there are none |
| A member removed from a members-only space | Keep their old scope, where nobody hints any more | Open any hint said after, or register in the new scope, whose token comes from a key they never get |
| Anyone with an open group's link | Read every channel | Read a members-only group, which has no link |
| A member | Send hints that claim anything | Make a phone believe a host's post from a non-host, or a reply that doesn't name it; the relay's limits bound the noise |

## In short

- Every new feature but pushes is a signed packet read against the roster on each device; the relay changes nothing.
- Comments nest three deep: `th` names the post, `pa` the parent. Older readers show replies flat under the right post.
- Reactions are signed, one a person an emoji, latest wins, and handed to newcomers after a history.
- Pins are one ordered list of up to 20, from the owner or someone who may manage messages, judged by the roster held now.
- Comments turned off are judged by each comment's own time, which is its writer's word.
- A group's channels are rooms derived from its seed, under one roster and, if members-only, one member list. They are not walls between members.
- A group profile is a signed packet anyone can check with the owner's key.
- A push carries a sealed hint, never words. Its keys follow the epoch in a members-only space. In a small space, the relay can tell who was answered.

[^1]: The SDK's `PROTOCOL.md`: "Threads", "Reactions", "Pinned messages", "Comments turned off", "Groups and channels", "Group profiles" and "Push", held by `vectors/threads.json`, `pins.json`, `groups.json` and `push.json`.
