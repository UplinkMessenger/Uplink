# 18. Spaces, rosters and the chat

A space is where everything in the SDK happens. This chapter covers what a space is made of, how its link carries everything needed to join it, how its chat works when there is no server keeping the conversation, how each message proves who wrote it, how a signed roster decides who may do what, including the `comment` permission that turns a space into a feed of posts with talk under each, and how the automod reads what is said. Chapters 20 and 21 build on all of it. The rules are written down in the repository's `PROTOCOL.md`, and every library is held to them.

## The shape of a space

```
                  the space's seed: 32 random bytes
                               |
        +----------+-----------+-----------+-----------+
        |          |           |           |           |
   "voice room" "voice token" "voice key" "hangout   "hangout
        |          |           |          room"      token"
        v          v           v           v           v
    call room  call token  sealing key  chat room   chat token
    (16 bytes) (32 bytes)  (32 bytes)   (16 bytes)  (32 bytes)
        \__________/           |          \___________/
     what the relay sees  never leaves   what the relay sees
                          the members'
                            devices
```

A space is a 32-byte random seed, and everything else is derived from it. Each derived value is an HMAC-SHA256 of a fixed label under the seed, so the same seed gives the same room, token and key on every device, and knowing one derived value gives away nothing about another.[^1]

| Derived | Size | Used for |
|---|---|---|
| Chat room | 16 bytes | The room's name on the relay's hub |
| Chat token | 32 bytes | What lets a device into that room; the first to join sets it |
| Sealing key | 32 bytes | AES-256-GCM key for everything said in the space |
| Call room and token | 16 and 32 bytes | The space's call, for the app (the SDK does not join calls yet) |

> **Key idea.** Whoever holds a space's link holds its seed, so they hold the room, the token and the key. The relay holds none of the three until a device tells it the room name and token, and it never learns the key.

### Owner, kind and relay

Three more things describe a space:

- **The owner**, a public key. Its signature, or that of an admin it named, is what makes a roster believed. A space can have no owner, in which case everyone is a member and nobody can moderate.
- **The kind**: text (a chat; the SDK's default), voice (a call with a chat beside it), files (shared files with a chat beside them) or open (a floor people walk around). With the SDK today, every kind is reached through its chat; a files space's roles also carry the two file permissions.
- **The relay**, only when the space lives on a relay other than Uplink's own.

### The link

The link is the whole space, written down. Making a space needs no server call: a program generates a seed, writes the link, and the space exists once someone joins it.

```
https://satellite.im/join/#<seed>.<name>.<owner>.<kind>@<relay>

  seed    64 hex digits                       always
  name    the name, base64url                 optional
  owner   the owner's public key, 66 hex      left out when nobody owns it
  kind    text, files or open                 left out for voice
  relay   a host name                         only for another relay
```

Everything sits after the `#`, which a browser never sends to a server. Opening the link on the website tells the website nothing about the space; the page reads the fragment locally and joins in the browser.[^2]

> **Careful.** A link is a key. Anyone who has it can read everything said in the space, and a ban does not change that: it keeps a person's words out, but they still hold the seed. To start again without someone reading, make a new space and share the new link. For anything private, use a members-only space (Chapter 20), which has no link and turns its key when someone is removed.

> **Note.** Every message in a space is sealed with the one key derived from the seed. There is no per-message ratchet in a space, so a seed that leaks opens what the relay still keeps, past as well as future. Part Two compares this with the forward secrecy of direct messages, and Chapter 20 describes the members-only space, whose keys change by epoch.

## The chat without a server

There is no Uplink server that stores a space's conversation. The chat is a set of devices in one room on a relay, each sealing what it says with the space's key and each keeping its own copy of what it has heard. The relay helps in two ways: it keeps a room's newest kept packets for latecomers, and it says who came and went.

### What gets said

Every packet in a space's room is a small JSON document sealed with AES-256-GCM: twelve random bytes of nonce, then the ciphertext and its 16-byte tag, bound to the fixed associated data `ghost-net-v1`, exactly as the app seals.[^3] One field names its kind.

| Kind | Kept by the relay? | Signed? | What it says |
|---|---|---|---|
| Hello | No | No | "I'm here, and this is my name"; may ask the others to say hello back |
| Message | Yes | By its writer | A new message: its id (16 hex digits), words, time, the writer's chosen name, and optionally a reply, a thread (and the comment it answers), cards, and comments off |
| Edit | Yes | By its writer | New words for one of the writer's own messages |
| Delete | Yes | By whoever deletes | Take a message away |
| Typing | No | No | Started or stopped typing |
| Roster | Yes | By the owner or an admin | A new roster |
| Kick | No | By whoever removes | "You are out", to one id |
| Automod rules | Yes | By the owner or an admin | What the automod holds and blocks here |
| Automod approval | Yes | By a moderator | "Let this held message through" |
| Sync request | No | No | "I have messages up to this time, and the roster of this epoch and version; what did I miss?" |
| History | No | Each entry by its writer | An answer to a sync request, to one asker |

Chapter 21 adds reactions, pin lists, comment switches, and a group's channels and profile, each signed and kept. In a members-only space, Chapter 20 adds the member list, its pages, and the boxes that carry its keys.

### Who said it

A library signs each message, edit, deletion and kick with its writer's key. The signature covers the space's chat room, the kind of packet and every field in it, the writer's public key among them:

```
  signed:  ghost-hangout signed v1|<chat room>|<kind>|{"id":...,"k":<key>}
  said:    {"t":"<kind>","sg":"<signature>","id":...,"k":<key>}
```

A reader takes a signed packet only where the signature checks out over the exact bytes it received, and its writer is then the id of the key that signed, whatever the relay says. So neither the relay nor another member can make a signed message in someone's name or change a word of one, and a packet signed for one space is no use in another. A signed message is edited only by a signed edit from the same writer, later than the last one. The fields sit where they always did, so a reader that knows nothing of signing still reads the message.

A message carries a `signed` flag for a program to look at: true where its writer's signature was checked, false where its writer is the id the relay says sent it.

> **Not yet.** The libraries don't check the app's own signature. Since 0.13.64 the app signs what is written in it, in a form of its own (Chapter 7), and the libraries read such a message as unsigned: it shows, and who wrote it is the relay's word, which the relay checked when that id signed in. Two things from the app do carry the libraries' form as well: every deletion, and, in a circle's space opened to websites (since 0.13.65), every message and edit written there. Apps from before 0.13.64 send deletions unsigned. An unsigned deletion of a signed message counts only where the relay says it came from the owner, or from someone above the writer who may manage messages, and never against a message signed by the owner, an admin or a moderator. While older apps are about, a dishonest relay could use that to hide visitors' messages from those reading through it. It cannot change what anyone signed.

### Read the same way everywhere

Two devices that read the same bytes must reach the same answer, so the protocol is strict where languages differ. A number counts only as a plain whole number in its range. Trimming and the list of invisible characters are spelled out, not left to each language's version of Unicode. A message nests at most 48 objects and lists deep. Words are cut at 4,000 characters and names at 64. A message dated more than 5 minutes ahead of the reader's clock is dropped, and so is a reply that would sit more than three levels under its post (Chapter 21).

### Joining and catching up

```
  newcomer                relay's hub                  devices already there
     | -- join(room, token) -->|                                 |
     | <-- ok, who is here ----|                                 |
     | <-- the room's kept packets (messages, edits, roster) ---|
     | == hello (please answer) =================================> |
     | <================================ hello, to the newcomer == |
     | == sync request: "since T, roster version V" ============> |
     |                         |   the one with the lowest id answers
     | <======== history, in lots under 48,000 bytes, to me ====== |
     | <======== the roster, if theirs is newer, to me ========== |
```

1. The newcomer listens first, then joins the room with its token. The relay answers with who is there and replays the newest of the room's kept packets, 300 of them.[^4]
2. It says hello and asks the others to say hello back, each to it alone, so it learns who is present.
3. It sends a sync request naming the newest message it holds and its roster's epoch and version.
4. Of those present, only the device with the lowest id answers, so one copy of the history comes back instead of one from everyone. The answer lists up to 1,000 missed messages, cut into lots that each fit one packet, sent to the asker alone, with the moderators' approvals of any the automod held, then the reactions, pins and other marks on what it sent. Whoever holds a newer signed roster or newer automod rules sends those too. One asker's catching up is answered at most 3 times in 30 seconds.

Each library keeps up to 5,000 messages in memory and hands them to a program in time order. It holds at most 1,000 people as present, and at most 1,000 comments and replies waiting for a parent that has not come yet. In a members-only space, a history answer starts where the asker's history policy lets it (Chapter 20).

> **Why it's built this way.** With no server holding the conversation, history has to come from somewhere. The relay's kept packets cover a quiet space; members answering each other cover a busy one. Picking the lowest id as the single answerer is a rule every device can apply on its own, with no coordination.

A history answer cannot put words in somebody else's mouth. A signed message goes in it as the very packet its writer signed, with its latest signed edit after it, and the reader checks the signatures and the roster as if each had just been said live. An unsigned one is taken only where the answerer wrote it. What people wrote in the app, where it carries only the app's own signature, therefore reaches a newcomer to a library's chat from the relay's kept packets, or from the person who wrote it.[^5]

## The roster: signed roles, enforced by every reader

The relay checks nothing about who may write. A space's rules live in one document, its **roster**, and every device enforces it on what it hears.

### What a roster holds

| Part | Meaning |
|---|---|
| Owner | The space's owner's public key, as the link names it |
| Space | The space's chat room, so a roster is good in one space only |
| Epoch | A number only the owner can raise, with the owner's signature over it |
| Version | A number that goes up with each change; epochs are compared first, then versions |
| Roles | Each an id, a name, a rank, a set of permissions and an optional colour |
| Assignments | Which id holds which role |
| Admin grants | For each admin, the owner's own signature over "this id is an admin of this space" |
| Banned, muted | Sets of ids |
| Newcomer role | The role of anyone not assigned one |
| Signer | The id and public key that signed it, and the signature |

A new space starts with three roles:

| Role | Rank | Permissions |
|---|---|---|
| Admin | 30 | Everything the space's kind has, and changing the roster. Named by the owner alone |
| Moderator | 20 | Speak, video, send messages, invite, mute others, remove people, manage messages |
| Member | 10 | Speak, video, send messages, invite |

Newcomers are Members unless the roster says otherwise. In a files space, members can add files and moderators can manage them. The owner is above every role and may do everything.

### When a roster is believed

A device takes a roster only when all of these hold:

1. Its owner is the owner the space's link names, and its room is this space's.
2. Its epoch is later than the one held or, in the same epoch, its version is higher. An epoch carries the owner's signature.
3. The signer's public key hashes to the signer's id, and the signature verifies over the roster's exact bytes.
4. The signer may manage the space: the owner, or an admin who is not banned and whose grant carries the owner's valid signature. Within an epoch, the roster already held has to let that admin sign, too.
5. Every admin it names has such a grant, so nobody can make themselves an admin by writing it in.
6. It does not ban or mute the owner, and its newcomer role exists and is not Admin.

> **Key idea.** Because the owner's public key is in the link and every admin's standing is the owner's own signature, any device can check any roster with nothing but the link. A relay cannot forge one, and neither can a member.

### The owner always wins

In the form the libraries write, every roster the owner signs starts a new epoch, and a later epoch replaces an earlier one whatever their versions. An admin signs within the epoch they hold. So the owner's newest word stands over anything an admin signed before it. An admin's roster cannot name another admin or lift the owner's ban on one, and an admin the owner removed cannot sign their way back in with a device that has heard the owner's roster. A ban takes an admin's role and grant away with it.

> **Careful.** A device that has never heard the owner's newest roster has nothing to hold an older one against. Until it does, somebody who was once an admin can look like one to it, and can hide messages or shut that one visitor out there. They cannot write as the owner. So keep the newest roster between runs and open the chat with it, as the web component and the command line do, and have it said again now and then, as below.

### Two forms

A roster with its space and epoch in it is **form 2**, and is what the libraries write. The Uplink app and Uplink Admin write **form 1**, which has neither and goes by version alone. The libraries read both. In a space whose roster is already signed in form 1 they go on writing form 1, so everyone there can read it.

> **Not yet.** The app does not read form 2. In a space whose roles were first set by a library or the command line, the app goes on as if no roster had been signed: newcomers are Members, and it does not know the space's moderators, bans or roles. The one exception is a circle's space opened to websites: there the app goes by the circle's own list, and writes a form 2 roster from it for the pages. If people will use the Uplink app in your space, set its roles up in Uplink Admin first. The space then stays in form 1, and the app, the libraries and the web component all follow it.

### How the rules are applied

Each device applies the roster on both ends:

- **Writing.** A library refuses, before sending, anything the roster does not allow its own key, with a clear reason. The call fails and says nothing to the space.
- **Reading.** Every device drops a message from someone the roster says may not write, ignores packets from banned ids and what a banned id signed whoever passes it on, honours a deletion only from the writer or from someone allowed to manage messages who outranks the writer, and obeys a kick only straight from whoever said it, never passed on, and only where they may remove people and outrank it. A moderator's deletion heard before the roster that names them one is kept, and counts when that roster comes.

Every moderating action works only on someone ranked below the actor.

| Action | Effect | Who may |
|---|---|---|
| Ban | Written into the roster; the person is put out, and everyone's devices drop what they write | Owner and admins (it signs a roster) |
| Remove | A kick: out now, may come back | Those with "remove people", moderators up |
| Mute | Written into the roster; their microphone is off in the space's calls | Owner and admins |
| Delete | The message is taken away for everyone | Its writer; those with "manage messages", moderators up |
| Give a role | A new roster | Owner and admins; only the owner names admins |

> **Tip.** Change the roster from the newest one you have heard. A change made from an older roster carries a version everyone else is already past, and they will ignore it.

### What else the roster decides

The features of Chapters 20 and 21 added no field to the roster. Each reads what was already there:

| In the roster | Also decides |
|---|---|
| `comment` | Commenting and replying at every depth, and reacting |
| Send messages | Posting, which covers commenting |
| Manage messages | Pinning, and turning comments off or on for the posts of those ranked below |
| A role ranked above the newcomer role, with send messages | Being a **host**: posting in a group's channels for posts, and having a post shown as a notification on members' phones |
| The owner | Signing a group's channels and profile, and naming who may sign a member list |

A group's channels share the group's one roster, so a role given in any channel is given in all of them.

### Keeping the roster findable

A newcomer learns the roster from the relay's kept packets or from someone present. In a busy space the roster can fall out of the 300 packets a newcomer is handed, and a newcomer alone in the room would not know who the moderators are. A **keeper** fixes this: a program that stays in the space, answers history requests, and says the same signed roster again now and then. Re-sending it changes nothing, since it is the same signed document. The command line's keeper does this after every 150 messages, edits or deletions, or every six hours, whichever comes first. Libraries can also open a space with a roster saved from before, which is believed if its signatures check out.[^6]

## The `comment` permission and feeds

A **feed** is a space where a few people post and everyone else talks underneath each post, in its thread: a creator's updates, a newsroom's stories, a teacher's notices, a team lead's announcements, an analyst's calls. It is built entirely from the roster; the relay knows nothing of it.

The `comment` permission means: write in a thread, under a post, at any of its three levels, and nowhere else. "Send messages" covers it, so anyone who may send messages may also comment. To make a feed:

1. Add a role whose permissions include `comment` but not "send messages" (Uplink Admin calls it Commenter, rank 5, with invite and comment).
2. Make it the newcomer role.
3. Give those who post Member or higher.

```
                 post (by a host: needs "send messages")
                  |
                  +-- comment  (anyone with "comment")
                  |    +-- reply
                  |         +-- reply to the reply
                  +-- comment
                 post
                  +-- ...
```

Every reader holds writers to it: a top-level message from someone who may only comment is dropped, and a library refuses to send one with "this space's roles let you comment, not post".

```
// a commenter role for newcomers, hosts as members
chat.updateRoster((r) => {
  r.roles.push(new Role({ id: 'commenter', name: 'Commenter',
                          rank: 5, perms: ['invite', 'comment'] }));
  r.newcomer = 'commenter';
});
chat.setRole(hostId, 'member');
await chat.send('In with you.', { thread: post.id });   // a comment
```

> **Why it's built this way.** The new permission was added at the end of the list, and the default roles do not name it. A new space's roster therefore reads exactly as it did before, and an older build that does not know `comment` keeps it as an unknown permission and writes it back unchanged, so the roster's signature still verifies.

The Uplink app knows `comment` too. A commenter's box in the chat says they can reply in threads and not post, and is a full one in a post's thread. An app from before the permission leaves out what a commenter writes, until it is updated.[^7]

> **Tip.** For a feed that people will also read in the Uplink app, choose "Comments only" under Who may post in Uplink Admin, instead of running the code above on a new space. The app reads the roster Uplink Admin writes (form 1), and so does every library.

A common pattern is a feed beside a room anyone can talk in. That used to take two spaces, each with a roster; a group now does it with one roster and two channels, one for posts and one for chat (Chapter 21).

## The automod

Every space has an automod, on by default. The chat is sealed, so no server can read it: each reader's own device reads each message as it comes and decides whether to **show** it, **hold** it for a moderator, or **block** it. It is not a language model. It reads words, after undoing the usual ways of hiding them (look-alike letters, accents, digits for letters, letters spaced out or repeated), and weighs what it finds.

What it finds has a kind and a severity from 1 to 4. The space's level says what becomes of each severity:

| Level | Held | Blocked |
|---|---|---|
| Off | Nothing | Nothing |
| Relaxed | Nothing | 4 |
| Standard (the default) | 3 | 4 |
| Strict | 2 | 3 and up |

At Standard, slurs, hate, death threats and urging someone to hurt themselves are blocked. Other threats, abuse aimed at someone, sexual harassment and scams are held. Swearing on its own is shown. An owner or admin can set each of the eight kinds (slurs, hate, threats, self-harm, abuse, sexual, swearing, spam) to let through, hold or block whatever the level says, and add up to 200 words of the space's own to hold and 200 to block. An unfit name is shown as "Member" and four letters of the id. The owner, and whoever may manage messages, are never looked at.

- **Sending.** A library refuses to send what would be blocked, and says why. What would be held is sent, and its writer sees it marked as held.
- **The rules** are a signed document beside the roster, for everyone in the space. They have epochs as rosters do: only the owner starts one, so the owner can always set them.
- **Letting one through.** The owner, or someone who may manage messages and outranks the writer, signs an approval, and every device then shows the message. The approval covers the SHA-256 of what the automod read: the words, a poll's answers, the files' names, and what a card says. Other words under the same message id are looked at afresh.

```
chat.on((e) => { if (e.type === 'held') review(e.message, e.verdict); });
chat.approve(messageId);                                  // shown to everyone
chat.setAutomod({ ...chat.automod, level: 'strict' });    // signed, for the space
```

> **Why it's built this way.** Every device must reach the same verdict on its own, or two people would see two different chats. So there is one lexicon, carried alike by every library, the app and the relay (which reads only usernames with it), the reading of it is written out step by step, and one file of vectors holds them all to the same answers.

In the Uplink app a circle sets the rules once for all its spaces. The app can also have a model on the moderator's own computer take a second look at what is held; the SDK does not do that yet.

## In short

- A space is a 32-byte seed; its room, token and sealing key are all derived from it, and the link carries the seed after the `#`.
- The link is a key: anyone who has it can read the space, banned or not. Spaces have no per-message forward secrecy.
- The chat has no server: devices keep their own copies, the relay keeps the newest kept packets, and the lowest-id device answers each newcomer's request for history.
- A library signs every message, edit, deletion and kick, and checks every one it hears, live or in a history. It reads the app's messages as unsigned, except in a circle's space opened to websites, so for those who wrote them is the relay's word.
- The roster is a signed document every device checks against the owner key in the link; the relay enforces nothing. In the form the libraries write, it names its space and the owner's newest always wins.
- The app reads rosters in form 1 only: for a space shared with app users, set the roles up in Uplink Admin first.
- The `comment` permission makes a feed, in the libraries, the web component and the app. The same roster decides pins, comments off, who hosts a group's channels, and whose posts wake phones.
- The automod runs on each reader's device from one shared lexicon: shown, held or blocked, with rules and approvals that are signed.

[^1]: Each value is HMAC-SHA256 under the seed of the words "ghost-net" and the label, followed by a byte 1; rooms take the first 16 bytes of the result. The labels are the app's own, which is why a space made with the SDK opens in the app.
[^2]: The link's parts are separated by dots in that order, each optional after the seed.
[^3]: The same associated data binds every sealed packet in Uplink. Part Two covers the sealing in depth.
[^4]: A relay keeps more than that: up to 5,000 packets or 32 MB a room, for 30 days. A device that says when it last joined is handed everything since; the libraries do not say, and are handed the newest 300. Part Four covers how long a relay keeps a room's packets.
[^5]: For an unsigned packet the relay replays from what it kept, the relay names the sender, as it does live.
[^6]: The web component saves the newest signed roster in the site's storage for this reason, and the command line beside its key file, or in the folder given with `--state`.
[^7]: The app has known `comment` since 0.13.60. An app's roles carry permissions it does not know as unknown entries, written back in place; this is the same rule that let file permissions be added without breaking older builds.
