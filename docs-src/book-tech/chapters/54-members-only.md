# 20. Members-only spaces and their keys

Chapter 18's spaces have one key, made from the seed in their link. Whoever once held the link can read everything said there for as long as the relay keeps it, and a ban keeps a person's words out but not their eyes. That is right for a public chat. It is wrong for a paid community, a class, a team's private room or a creator's subscribers, where someone who leaves, or stops paying, should stop reading.

A **members-only** space fixes this. It has no link. Its owner signs a list of members by public key, and what is said is sealed with an **epoch key** that each member is handed alone, sealed to their own key. Removing anyone starts a new epoch, with a key the removed person is never given. This chapter covers the list, the keys, which old messages a newcomer may read, running it from a server, and what the relay has to enforce. Every space that isn't members-only, a global chat among them, is unchanged byte for byte.[^1]

## The shape of it

```
   owner's key --signs--> member list: version, epoch, history policy,
        |                 how many, digest, who was removed, list admins
        |                     + pages of 400: [public key, join epoch, joined at]
        |
   seed --"hangout room"--> base --+
   owner's public key -------------+--> members room
                                         sha256("ghost-members|" base owner), 16 bytes
   seed --"voice key"-----> epoch 0 key: the list, its pages, key boxes, asking
   random, 32 bytes ------> epoch 1 key, epoch 2 key, ...: everything people say
                                 |
                                 v  one box per member and epoch, sealed under
                    derive(conversationKey(issuer, member), "members key|<room>|<epoch>")
```

| | Open space (Chapter 18) | Members-only space |
|---|---|---|
| How you get in | Its link | An invite to your public key |
| Who can read | Anyone with the link | Those on the signed list, from the epochs owed them |
| Key | One, from the seed | A new random key each epoch, boxed to each member |
| Removing someone | A ban: their words are dropped, they still read | A new epoch: they read nothing said after |
| History for a newcomer | Everything kept | What the space's history policy allows |
| Relay's part | Routes and keeps | The same, and, once built, lets only members into the room |

## No link, and a room bound to its owner

`Space.createMembersOnly(name, ownerKeys)` makes one (`CreateMembersOnlySpace` in Go, `Space::create_members_only` in Rust). Asked for its link, the TypeScript and Dart libraries throw and the Go and Rust ones give an empty string. There is nothing to paste into a group chat or a page, and nothing that, forwarded, opens the space.

It still has a seed, and from it the usual chat token and the key Chapter 18 calls the sealing key. Its room is different: the first 16 bytes of `sha256("ghost-members|" ‖ base ‖ owner)`, where `base` is the room an open space with that seed would have and `owner` is the owner's public key. A join to it carries both, as `"mo": {"base": …, "owner": …}`, so a relay can check that the room it is asked to open is this owner's. Nobody else can open the room first and claim it.

## The member list

The list is a signed JSON object of exactly these fields:

| Field | What it holds |
|---|---|
| `rm` | The room, so a list is good in one space only |
| `v` | Its version, greater with every change |
| `ke`, `ka` | The current epoch and when it began |
| `h`, `hd` | The history policy: `all`, `fromJoin`, or `lastDays` with a number of days |
| `n`, `d` | How many members (20,000 at most), and the SHA-256 of all their entries, sorted by key |
| `out` | The ids this update removed, up to 1,000 |
| `a` | Who besides the owner may sign the list: each an id and the owner's form-2 admin grant |
| `by`, `k`, `s` | The signer's id and key, and the signature over `ghost-hangout members v1|` and the rest |

The members themselves go in **pages** of 400 entries, each `[public key, join epoch, joined at]`. A reader knows who the members are once every page of a list is here, each entry whole, keys strictly ascending, as many as `n`, hashing to `d`. A bulk add or remove is one signed update, so a platform renewing a thousand subscriptions signs once.

A list is believed where its room is this one, its signer's key hashes to its id and signed it, every grant in `a` is the owner's, and the signer is the owner or named in `a`. It replaces the one held where its version is greater and its epoch no lower. An admin's list must also come from someone in the held list's `a`, keep `a` as it was, and stay at or below version 2^31 − 1. Only the owner changes who the admins are, and only the owner can always go higher, as with rosters.

> **Why it's built this way.** The admins who may sign the list are named in the list itself, each with the owner's signature, not looked up in the roster. So the relay, which never sees a roster, and a reader that hasn't heard one yet can both check a list with nothing but the owner's key.

## Epochs and the frame

Every packet in a members-only room starts with its epoch in the clear:

```
  +-----------+--------------------------------------------------+
  | epoch     | nonce (12) | ciphertext ...         | tag (16)    |
  | 4 bytes,  |  AES-256-GCM under that epoch's key,             |
  | big-endian|  associated data "ghost-net-v1", as any packet   |
  +-----------+--------------------------------------------------+
```

**Epoch 0** is sealed with the key made from the seed, and carries only five kinds: the list, its pages, key boxes, and the two ways to ask for them. Nothing else is read under epoch 0, and those five are read under no other. Every other epoch has a random 32-byte key, and carries what people say: messages, edits, comments at every depth, reactions, pins, rosters.

> **Key idea.** The seed opens only the packets about membership, and they hold no secret: keys, dates and sealed boxes. Everything people write is under a key that is handed out one member at a time.

## Boxes: one key, one member

An epoch's key reaches a member in a **box**: 40 bytes (the key, then the epoch's start in milliseconds) sealed under a key derived from the conversation key between the issuer and the member, the ECDH and HKDF key Chapter 17's vectors pin, with the label `members key|<room>|<epoch>`. Only the issuer and the member can make or open it, so a box needs no signature of its own. A reader takes a box only where its issuer may sign the list it holds. A packet of boxes carries 200 at most.

Letting someone in is an update of the list and an **invite**:

```
  owner (or a list admin)        relay                         Alice
     | sign list v+1, Alice in      |                              |
     | -- list + pages, epoch 0, kept --> room                     |
     | -- the list, for the relay's check --> hub                  |
     | -- invite, to Alice's id ------------------------------->   |
     |    (held by the relay while she is away)                    |
     |                              |    opens it with her key:    |
     |                              |    seed, name, owner, kind,  |
     |                              |    the list, her boxes       |
     |                              | <-- join(room, token, mo) -- |
```

The invite goes to the member's id like a direct message: the inviter's public key, then the invite sealed under a key from their conversation key with the label `members invite`. It holds the space (seed, name, owner, kind and relay), the list, and up to the newest 200 boxes owed to them. It is read only where its sender is the inviter's id, the list is believed, and the inviter may sign it. A member's app opens it with `SpaceChat.onInvite`, and opens the space with what the invite gave:

```
SpaceChat.onInvite(hub, (i) =>
  SpaceChat.open(hub, i.space, 'Alice', { members: i.members }));
```

The invite is the only way the seed travels, and it is sealed to one key. Copied, it opens for nobody else.

## Rotation

A new epoch starts with the first list, whenever anyone is removed, whenever the owner or a list admin asks for one (`rotateKeys`), and, where the policy is `fromJoin`, whenever anyone is added. Its key is boxed to everyone on the new list and to the owner. Someone added without a new epoch joins in the current one.

Two rules keep the edges tight:

- **No word under an old key.** A device that has taken a list naming a new epoch, but not yet that epoch's box, says nothing until the box comes: the old key is one the removed person holds. The call fails with "this install holds no key of the space's newest epoch yet".
- **Nothing from outside the list.** Under any epoch, a packet from somebody the full list doesn't hold, the owner aside, is not read.

A member who was away during a rotation asks for its boxes (`mkeys?`), and someone present who may sign the list answers to them alone, at most 3 times in 30 seconds an asker. Meanwhile the reader keeps up to 1,000 packets of an epoch whose key it hasn't got, and asks again at most every 10 seconds.

A device learns it was removed when a list it believes names it in `out`, or, once every page is here, leaves it out, or when the relay says it was put out of the room. It emits `removed` and leaves.

## The history policy

The policy decides which earlier epochs a newcomer is given. The owner or a list admin sets it (`setHistoryPolicy`), and it holds for whoever joins next.

| Policy | A newcomer is given |
|---|---|
| `all` | Every epoch there has been |
| `fromJoin` | Nothing before they joined. Adding them starts a new epoch, so nothing said earlier in the epoch they join is theirs either |
| `lastDays: N` | The epochs from their join on, and those that ended less than N days before they joined |

The owner and the list admins hold every epoch, so they can hand them on.

`lastDays` is only as fine as the epochs are short. An epoch is given whole or not at all, so the space should start a new one on a schedule: `tick()` starts one where the policy is `lastDays` and the current epoch is a day old or more.

```
  time  -------------------------------------------------------->
  epochs   | e1 day | e2 day | e3 day | e4 day | e5 ...        (daily ticks)
                                                  ^ Dana added, mid-e5
  all           e1  e2  e3  e4  e5 ...
  lastDays: 2           e3  e4  e5 ...    (e3 ended within 2 days of her join;
                                           its start is up to 3 days back)
  fromJoin                          e6 ...  (adding her started e6)
```

The policy is held on the answering side too. Chapter 18's history answers come from whoever is present, so a member's device answers a newcomer's `sync?` only with what was said from the start of the first epoch the newcomer is owed, and answers somebody not on the list with nothing. Without that, a `fromJoin` newcomer could have been handed earlier messages, opened, by a peer.[^2]

## Running it from a server

A platform usually decides membership on its own server: someone pays, someone's plan lapses. For that the TypeScript library has `MembersAdmin`, which signs in to a hub as the owner's key (or a list admin's), opens the space, and keeps its members. It uses nothing that is only Node's, so it runs on any runtime with a WebSocket.

```
const admin = await MembersAdmin.open({ url: 'wss://satellite.im/hub',
                                        keys: ownerKeys, space, state: await load() });
admin.addMembers([alicePublicKey, bobPublicKey]);  // one signed update, an invite each
admin.removeMembers(lapsedIds);                    // a new epoch, for everyone left
admin.setHistoryPolicy({ lastDays: 30 });
setInterval(() => admin.tick(), 60 * 60 * 1000);   // a new epoch a day, for lastDays
await save(admin.state());                         // after every change
```

The same calls are on `SpaceChat` in every library, for an admin's own device, with `rotateKeys` in place of `rotate`.[^3]

> **Careful.** What `state()` returns holds every epoch key the space has had. Keep it as you keep the owner's key: whoever reads it reads the space's whole history.

> **Tip.** Give the server a list admin's key rather than the owner's. The owner names it in the list's `a` once, and can take it out again with one signed list if the server is lost.

## What the relay must enforce

Without the relay's help, a members-only space already keeps its words from anyone removed. What it cannot do alone is keep a removed person out of the room. `PROTOCOL.md` sets out what the relay must do, and every rule it needs is a pure function in each library (`membersRoom`, `MemberList.fromJson`, `replaces`, `membersFrom`, `admits`), so the relay, which is written in Dart, can call the Dart package's own.

1. **The room.** A join carrying `mo` is refused unless the room is the one made from its base and owner. The room is then members-only, and that owner's, for good.
2. **The list.** A list handed to the hub (`{"members": <room>, "l": …}`, then its pages) is taken where it replaces the one held, by the rules above, once every page is here and checks out.
3. **Admission.** A join is admitted only from the owner or someone the held list holds; before any list, only from the owner. Anyone else is told "not a member".
4. **Putting out.** When a list is taken, every connection in the room it no longer admits is put out and told so, and no packet into the room is taken from anyone it doesn't admit.
5. **Saying so.** The answer to an admitted join carries `"mo": true`. A library sees it as `relayChecksMembers`, and hands the hub lists only where it was told this.
6. **Channels.** A members-only group's channels (next chapter) are admitted and put out by the group's list.

> **Not yet.** This is specified, not built: Uplink's relay doesn't check members yet. The TypeScript library's tests run against a relay of their own, in the tests' process, that does. The other libraries' tests check from the client's side that nothing said after a removal opens with anything the removed member holds.

## What holds, and what doesn't

| Who | Can | Can't |
|---|---|---|
| A removed member | Keep everything they read, and every epoch key they were given. Keep the seed. Until the relay checks members, stay in the room, read each later list there (who joins, who is removed, and when), and say packets nobody takes | Open anything said after their removal, at any depth, reactions and pins included. Register for the space's pushes again (next chapter). Once the relay checks members, come back into the room |
| A curious relay | See the room, who joins it, and the list in full, since it must check joins against it: every member's public key, when each joined, who was removed. Read each packet's epoch, so see when keys turn. Keep sealed packets for 30 days, as for any room | Open anything said: it holds no epoch key and no member's private key. Forge a list or a box. It can let in someone not on the list, who then reads nothing, or keep a member out |
| Someone with the seed, not on the list | Read the lists, as a removed member can. Say packets under epoch 0, which nobody believes unless signed as a list or sealed as a box | Read what people say. Once the relay checks members, join the room |
| A member who wants to share | Hand on what they read, or an epoch key they hold | Hand on an invite that opens for anyone else |

> **Key idea.** A members-only space protects words from anyone who is not, or no longer, a member. It does not hide who the members are from the relay or from the space's former members, and nothing in software stops a member from copying what they can read.

## In short

- A members-only space has no link. Its room is bound to its owner's key, and people are let in by public key, with an invite sealed to them.
- A signed list names the members, the current epoch, the history policy and the list's own admins. It is paged, digested, and checkable with the owner's key alone.
- Everything people say is sealed under an epoch's random key, boxed to each member. The seed opens only the packets about membership.
- Removing anyone starts a new epoch. Nothing is said under an old key once a newer list is held.
- The history policy (`all`, `fromJoin`, `lastDays`) decides which epochs a newcomer gets, and members' history answers follow it. Rotate daily for `lastDays`.
- `MembersAdmin` runs it from a server. Keep its state as you keep the owner's key.
- The relay's admission check is specified, not built. Without it, a removed member still reads nothing new, but can stay in the room and see the list.

[^1]: The SDK's `PROTOCOL.md`, "Members-only spaces" and "Members-only spaces: the hub", held by `vectors/members.json`.
[^2]: The SDK's write-up of this work names it as one of two holes found while building it. The other was the moment between a list and its key, closed by the "no word under an old key" rule above.
[^3]: Rust, Go and Dart also have `tick` on `SpaceChat` itself. In TypeScript it is on `MembersAdmin` alone.
