# 5. Keys, primitives and the seal

Every protection in Uplink is built from a small set of standard algorithms and a short ladder of keys. This chapter sets out both, then follows one message from the moment it is sealed to the moment it is opened, and ends with the ways two people can check that nobody is sitting between them.

## The shape of it

An account is not one key but a family of them, each made for one job and kept apart from the others. Some last for the life of the account. Some last six hours. Some last for one packet and are never written down.

```
  twelve recovery words (128 bits)
        |
        +--> BIP-39 seed --> secp256k1 key --> account address (0x...)
        |                                      signs account records on the relay
        |
        +--> HKDF "identity" --> P-256 identity key --> install name (16 bytes)
        |                          |                 signs: relay sign-in, vouches,
        |                          |                 circle manifests, move statements
        |                          +--> ECDH with a friend's identity --> pair key
        |
        +--> HKDF "mine" --> key for copies between your own devices
        +--> HKDF --> My files drive, files sent to friends, backup seal

  per device, random, never from the words, never backed up:
        prekeys (P-256 + ML-KEM-768), new every 6 hours, deleted at 38 days
        circle inbox (P-256 + ML-KEM-768), new every 7 days

  per packet, never stored:
        one-off P-256 key pair, random 32-byte content key
```

The top half can be rebuilt from the words on any device. The bottom half can't, on purpose: that is what forward secrecy stands on (next chapter).

> **Key idea.** Long-lived keys say *who* you are. Short-lived keys protect *what* you say. A thief who gets the first can pretend to be you from then on, but cannot open what was recorded before.

## The primitives

Uplink uses no cipher of its own invention. Everything is a published standard, and the app's own implementations are held byte for byte to reference implementations and published test vectors.

| Job | Algorithm | Where it is used |
|---|---|---|
| Key agreement | ECDH on P-256 | pair keys, forward-secret one-off keys, circle key boxes, the paired computer's link |
| Post-quantum key agreement | ML-KEM-768 (FIPS 203) | beside P-256 for friends' messages and circle key boxes |
| Signatures | ECDSA on P-256 with SHA-256 | relay sign-in, vouches, signed statements, circle headers and manifests, move statements |
| Sealing | AES-256-GCM, 96-bit nonce, 128-bit tag | every message, file chunk and backup |
| Key derivation | HKDF-SHA256, HMAC-SHA256 | every key made from another |
| Hashing | SHA-256; SHA-512 for safety numbers | names, commitments, fingerprints |
| Password stretching | Argon2id | the account password, the app lock's PIN |
| Recovery words | BIP-39, BIP-32, secp256k1, Keccak-256 | the account's Ethereum-style address |
| Randomness | Fortuna, seeded from the system's secure random | every key, nonce and id |

### Why P-256

P-256 is the curve the platforms themselves support. On an Android phone the app's own key pair is the one its SMS encryption already keeps in Android's protected store, and the phone's native code and the shared Dart code are held to make the same pair key from the same two key pairs.[^1] P-256 signatures can also be checked natively on Monad, which is what lets a username record on the chain be changed only by the identity's own key (Part Six covers it).

### A faster AES-GCM

The first version of the app used a widely used Dart cryptography library for AES-GCM, and its GHASH (the part of GCM that computes the tag) ran at under 2 MB/s. Every file sent to a Files space went up and came down at that speed, whatever the connection. So the app carries its own GCM: the same bytes, with GHASH done by the 4-bit table method that most C libraries use, on two 64-bit halves. It is about ten times faster.

There is a catch. In a browser, Dart's integers are JavaScript's numbers, and bitwise operations keep only 32 bits of them. The fast code would run there and produce wrong tags with nothing to say so. So a browser build uses the library's own slower GCM instead. Tests hold each version to the other, to the library, and to the answers printed in the GCM paper.

> **Why it's built this way.** Writing your own implementation of a standard is risky; writing your own *algorithm* is reckless. Uplink does the first only where speed made it necessary, and only with a reference to be checked against at every build.

## Your identity

### Recovery words

A new account starts with **twelve BIP-39 words**: 128 bits from the system's secure random, with a 4-bit checksum. Twelve, not twenty-four, because 128 bits already matches the strength of the key they make, and every extra word written by hand is another chance to copy one wrong.

From the words come:

- **The account address.** BIP-39's seed, then BIP-32 down Ethereum's first account path, then the secp256k1 key's address in EIP-55 form. The same words in an Ethereum wallet show the same address.
- **The Uplink identity**, a P-256 key made from the same seed by HKDF with its own label, retried with a counter in the one-in-four-billion case that the result is not a valid key. So a device restored from the words alone is the same identity.
- **Keys for the account's own business**: the key your devices seal copies to each other with, the My files drive's seed and signer, the seed for files sent to friends, and the key the backup's second copy is sealed with. Each comes from HKDF with a label of its own, so knowing one says nothing about another.

An install's **name** on the network is the first 16 bytes of the SHA-256 of its compressed public key, written as 32 hex digits. Nothing of the key can be worked back from it.

### Signing in to a relay

A relay must never let anyone connect as an identity without its key, because the relay hands every packet addressed to a name to whoever is connected under it. So the sign-in is a challenge:

1. The relay sends a fresh random number.
2. The app signs a fixed greeting followed by that number with its identity key. The second form of the greeting (v2) also holds the host name the app dialled, so a signature made for one relay is worthless at another.
3. The relay checks the signature against the public key the app presents, that the key makes the name, and for v2 that the host is one of its own names.

```
  v1:  "ghost-hub v1 " | the relay's number (32)
  v2:  "ghost-hub v2 " | length of host (1) | host | the relay's number (32)
```

A relay that knows its own names offers v2 in its hello, and the app signs v2 wherever it is offered. All of Uplink's relays offer it. Once a key has signed in to a relay with v2, that relay takes no v1 from it again. A relay whose keeper has set no names offers v1 alone.

The relay then stamps every packet it passes on with the name it authenticated, and a receiving app drops any packet whose own "from" field disagrees with that stamp.

### The account backup

So that a new device can sign in with a username and password instead of the words, the relay keeps a backup of the account: the words, the identity key, the key for Uplink's own lists, and the friends and circles, as compressed JSON. It is sealed twice with AES-256-GCM:

| Copy | Key | Opens with |
|---|---|---|
| Password copy | Argon2id of the password: 64 MiB, 3 passes, 1 lane, 16-byte random salt | the password |
| Seed copy | HKDF of the words' seed | the recovery words |

Each sealed copy is bound, through GCM's additional data, to the account's address and to which copy it is, so a blob moved to another account or swapped between the two kinds does not open. The Argon2id settings travel with the blob, so they can be raised later without stranding old backups. They can't be lowered: the app refuses settings from a relay or a blob that are weaker than the ones in the table, before it makes anything from the password.

The relay never sees the password. Before it hands over the password copy, it asks for proof that the asker knows it: a value derived from the password's key by HKDF under a label of its own, which opens nothing. The relay keeps only the SHA-256 of that proof.[^2]

Guesses at the password are counted by where they come from. One place (a network address) has only a few an hour at an account, and after the first wrong ones it waits longer before each next one. The counts outlast a restart of the relay.

Beside the backup the relay keeps one more sealed blob for an account: what its devices share, such as synced sign-ins to other networks and the list of plugins. It is sealed with a key made from the words' seed. Each write puts a number inside it, one above the highest the device has seen, and a device refuses a copy whose number is lower than the highest it has seen. So a relay can't hand an older copy back to a device that has seen the newer one.

> **Careful.** The words open everything. A backup protects against losing a device; it does nothing against someone who has read your words. Write them down, keep them off screens, and never type them into anything but Uplink.

## Two kinds of seal

Every message between installs travels as an **envelope** inside a **packet**.

The envelope is a small JSON object: an id of eight random bytes, a kind (`text`, `ack`, `call`, `room`, `typing`, `group` and many more), the sender's clock time, a body, whether an answer is wanted, and, in most envelopes, the sending device's newest prekey offer. A kind a build doesn't know is passed over, not treated as an error, so newer builds can say more.

The packet wraps it:

```
  whole packet
  [1 byte: version (high 4 bits) | flags (low 4 bits)]
  [16 bytes: sender's install name]
  [the envelope, sealed]

  flags: 1 sealed   2 a part of a larger packet   4 sealed for forward secrecy
         8 with 4: passed on unopened by a sibling device
           without 4: pair-sealed with the key of its own direction

  a part (for routes that carry little at a time)
  [version | flags | 2][16: sender][4: which packet][1: part number][1: of how many][piece]
```

A packet too big for a route crosses in up to 255 parts. The receiver joins them in any order, but keeps an unfinished packet only 10 minutes and holds at most 64 unfinished ones, so a route anyone can send over (SMS) can't be used to fill the phone. Nothing vouches for a part until the whole is opened. So where two different pieces claim the same place, the receiver keeps both (up to four) and tries the ways of joining them (up to 16) until one opens.

### The pair seal

The simpler seal uses the **pair key**, which two installs both arrive at without ever sending it:

1. ECDH between my identity's private key and your identity's public key gives a shared 32-byte secret.
2. HKDF-SHA256, salted with both public keys in a fixed order (the lower first, so both ends agree), makes the conversation key.
3. A further HKDF step with the label "pair" makes the key packets are sealed with.

A packet sealed this way is 12 random bytes of nonce followed by AES-256-GCM's output and tag. Only the two of you can make the key, so only the two of you can make a packet that opens: the seal is also the proof of who sent it.

The pair key is the same at both ends. So that a packet also says *which* end sealed it, it goes under a key made for its direction:

```
  direction key = HMAC-SHA256(pair key, "ghost-net dir v2" | from | to | 1)
  packet body   = [12: nonce][AES-256-GCM output][16: tag]
                  additional data: "ghost-net-v2" | from | to

  from, to: install names, 16 bytes each
```

Under this key what one end seals only the other opens. Your own packet, handed back to you as your friend's, opens nothing.

A device says it reads this in the prekey offer inside its envelopes, with a small number: `v`, now 2. The direction keys are used once every device of the friend has said so. Until then, and for copies between your own devices, the pair key seals directly, with the fixed label `ghost-net-v1` as additional data. Both forms are read.

The pair seal is still used for things worth nothing to an eavesdropper (acknowledgements, and a device's request for fresh keys), for packets over routes too small for anything more (data texts over SMS), and for the first contact with someone whose devices have not offered a prekey yet.

### The forward-secret seal

Everything else between friends, and between your own devices, uses the forward-secret seal: a fresh key pair for the one packet, a random content key wrapped separately for each of the recipient's devices, and optionally a post-quantum secret mixed in. The pair key is still in it, as the salt of every wrapping, so the sender is still authenticated exactly as before. The next chapter takes it apart.

## Opening a packet

When bytes arrive by any route, the receiving app works through them in a fixed order, and gives up silently at the first thing that is wrong.

1. **Parse.** A packet of another version, or one cut short, is dropped.
2. **Check the stamp.** If the route vouches for a sender (the relay's stamp), the packet's own sender must match it, or for a packet a sibling passed on, the account's own name.
3. **Join parts**, if it came in pieces.
4. **Require a key.** A sealed packet from someone no key is held for is dropped. From a stranger, only a greeting is looked at at all.
5. **Open.** Forward-secret packets go to a worker that opens them off the screen's thread; pair-sealed packets are opened directly, under the key of their direction where the flag says so. A packet that fails to open is dropped, not answered.
6. **Refuse the unsealed.** From someone a key is held for, only what was sealed with it is believed: anything else could be anyone's. The one exception is a friend request the relay's stamp vouches for, which is checked as a stranger's is, so two people who add each other at the same moment become friends.
7. **Answer.** If the sender wants to know it arrived, an acknowledgement goes back, every time, because the first acknowledgement may be what was lost.
8. **Drop duplicates.** The same envelope id from the same sender is handed on once, across restarts.

Packets are handled one after another in the order they came, so a ring, its cancellation, or a message and its edit can't be reordered by one packet taking longer to open than the next.

### Replays

A relay can always resend old packets, so replay protection is layered:

| Layer | What it remembers | For how long |
|---|---|---|
| In-memory duplicate list | the last 2,000 envelope ids, by sender | until the app restarts |
| Envelopes seen | a tag of each message taken (8 bytes of a SHA-256 of its sender and id), in a file a day | 40 days, across restarts |
| Forward-secret replay list | a tag of each one-off key opened, the newest 5,000 | across restarts, until that prekey is deleted |
| Prekey deletion | nothing at all | after 38 days a packet sealed to that prekey can't be opened by anyone |

The 40 days are chosen to outlast anything that can still be opened. A forward-secret packet stops opening when its prekey is deleted at 38 days. A pair-sealed packet would open for as long as the friendship lasts, so its envelope is held to its date: one made more than 31 days ago, or more than a day ahead, is not taken. 31 days is the relay's longest hold and a day more, so what waited there for a closed phone still arrives. One dated outside those limits is dropped before it is answered, so its sender isn't told it arrived.

Two more rules close the gaps around the list. The pair's key reads the same from either end, so a device also remembers what it sealed itself under that key, and never takes its own envelope for the friend's when somebody hands it back. And what arrives in the moment after the app starts, before the list has been read, waits until it has.

A replayed packet is acknowledged again (so the sender stops resending) but never shown twice. Timing is also checked where a replay could change behaviour: an old-sealed packet counts as evidence that a friend has an old device only if its time is within 5 minutes of now, so a recorded packet can't be replayed to switch forward secrecy off.

> **Note.** Messages carry the sender's clock time, sealed inside the envelope. The relay adds no time of its own to room packets, which matters for circles (chapter after next).

## Checking who is on the other end

Everything above proves a message came from the key you hold for a friend. It can't prove that key is really your friend's. Someone who controlled the relay at the moment you first added a friend could hand you a key of their own. Software alone can't rule that out; people comparing numbers can.

### Safety numbers

Every pair of friends has a **safety number** of 60 digits, shown in twelve groups of five and as a QR code. It is built as Signal's is:

1. Each side's half is 30 digits, made from that side's identity key and name by 5,200 rounds of SHA-512, so finding another key with the same half costs that many hashes per guess.
2. The two halves are put in order, lower first, so both phones show the same sixty digits.

Compare them in person or on a call you trust, or scan the other phone's code. A match marks the friend as verified; if their key ever changes (they started over, or someone swapped it), the mark goes. Texts sealed with a phone number have their own 30-digit number over the phones' SMS keys.

> **Tip.** You need to compare a safety number only once per friend, and only for people you talk to about things that matter. Do it the first time you meet after adding them.

### Signed statements and vouches

An account's public key can be shown as a `did:key` (P-256's multicodec prefix, then the compressed key in base58), so anyone can check a statement without looking anything up. A statement signed in the app is a short text block carrying the signer's did:key, the time to the second, and an ECDSA signature over a fixed first line, the account, the time and the tidied statement. It can be checked with nothing but Node's built-in crypto.

A **vouch** is a signed "I have checked this friend's key": it names the voucher, the friend and the friend's exact key, says yes or no (a withdrawal), and carries the time. It is good for 365 days from that time, travels sealed to friends, and is counted by a viewer only when the voucher is the viewer's own friend. The relay sees only sealed envelopes and can forge none of it.

> **Key idea.** Every kind of thing an identity signs starts with words of its own: a sign-in, a statement, a vouch, a circle header, a move, the wallet a person tells their friends is theirs. A signature made for one can never be passed off as another.

## In short

- Uplink uses only standard algorithms: P-256, AES-256-GCM, HKDF-SHA256, Argon2id, ML-KEM-768, SHA-256 and SHA-512.
- Twelve recovery words make the account's address, its identity and every account-wide key; per-device keys are random and never backed up.
- A relay sign-in is a signed challenge, bound to the relay's host name on every one of Uplink's relays, and the relay stamps each packet with the sender it authenticated.
- The pair key both authenticates and seals, with a key for each direction once both sides read it; forward-secret sealing keeps it as the salt and adds keys that don't last.
- Replays are caught in memory, for 40 days across restarts, and finally by deleting the keys they would need.
- Safety numbers and vouches are how people, not software, rule out a key swapped at the start.

[^1]: The shared code and the Android code are tested against the same made-up key pair to produce identical bytes.
[^2]: The relay's account records are described in Part Four. What it stores for the password is a SHA-256 of a derived proof, never the password or the key that opens the backup.
